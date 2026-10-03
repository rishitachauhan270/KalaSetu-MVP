# ============================================================
# KALASETU - HYBRID PRODUCT SEARCH (read-only)
# ============================================================
# GET /api/products/search?q=... is answered here, in this order:
#
#   1. Stage 1 parser   price constraints + the text that needs meaning
#   2. SQL              price filter (min/max) BEFORE any ranking
#   3a. price-only      no Gemini call; lowest price first
#   3b. semantic        Gemini query embedding (same model/dims as the
#                       Stage 3 index) -> NumPy cosine vs the candidates'
#                       stored embeddings -> SEMANTIC_SEARCH_THRESHOLD on
#                       the cosine -> + small capped keyword boost -> rank
#   3c. fallback        Gemini unavailable: deterministic keyword match on
#                       the stored search_text (no scores are invented)
#
# Read-only: never writes products or ProductSearchIndex rows, never
# (re)indexes. Scores, search_text and embeddings never leave this module —
# the route returns plain Product rows serialised as ProductResponse.
# ============================================================

import json
import math
import re
import unicodedata
from dataclasses import dataclass, field
from typing import Callable

import numpy as np
from sqlalchemy.orm import Session

from ..models import Product, ProductSearchIndex
from . import search_index_service as sis
from .search_query_parser import parse_search_query

# Minimum cosine similarity for a semantic result. Applied to the cosine
# alone, so the keyword boost can never lift a semantically weak product
# into results.
#
# Stage 7 calibration (gemini-embedding-001 / 768 dims, RETRIEVAL_QUERY vs
# RETRIEVAL_DOCUMENT; 44-product development catalogue, 28 English/Hindi/
# mixed queries, manual relevance labels): unrelated queries scored at most
# 0.606 (0.576 English-only); the lowest-scoring sole true match of a
# specific query scored 0.666. 0.64 sits between the two and kept 97% of
# relevant results (no query lost all of them) while cutting not-relevant
# results from 317 to 27; the previous provisional 0.58 returned 30-44
# products for single-intent queries such as "tea cups". Calibrated for the
# CURRENT small, repetitive catalogue only — not universally optimal;
# recalibrate as the catalogue grows.
SEMANTIC_SEARCH_THRESHOLD = 0.64

# Upper bound of the keyword boost added to the cosine similarity; kept
# small so meaning stays the primary ranking signal.
MAX_KEYWORD_BOOST = 0.09

# Longer queries are rejected by the route (HTTP 422).
MAX_QUERY_CHARS = 200

# Words that carry no product meaning on their own (English + Hindi).
_STOPWORDS = frozenset("""
    a an and any are as at be by for from i in is it me of on or show some something
    the to with want need looking find give me my products product items item things thing stuff
    के की का को में से और या लिए वाला वाली वाले कुछ चीज़ें चीजें चीज़ चीज उत्पाद सामान है हैं दिखाओ चाहिए
""".split())

# Token separators: whitespace and punctuation (incl. "_" from hashtags and
# the Devanagari danda). Not \\w, which would split Devanagari vowel signs.
_SEPARATORS = re.compile(r"[\s.,;:!?()\[\]{}\"'“”‘’/\\|_#₹+*=<>~`@$%^&\-–—।॥]+")


# ------------------------------------------------------------
# KEYWORDS
# ------------------------------------------------------------

def tokenize(text: str | None) -> list[str]:
    """NFC, case-folded, punctuation-split tokens, in order."""
    normalized = unicodedata.normalize("NFC", text or "").casefold()
    return [t for t in _SEPARATORS.split(normalized) if t]


def query_keywords(text: str | None) -> list[str]:
    """Distinct meaningful query tokens (stopwords and 1-letter tokens dropped)."""
    seen, keywords = set(), []
    for token in tokenize(text):
        if token not in _STOPWORDS and len(token) > 1 and token not in seen:
            seen.add(token)
            keywords.append(token)
    return keywords


def _token_matches(keyword: str, document_tokens: set[str]) -> bool:
    """Exact token, or a simple plural/suffix variant ("basket" ~ "baskets")."""
    if keyword in document_tokens:
        return True
    for token in document_tokens:
        short, long_ = (keyword, token) if len(keyword) <= len(token) else (token, keyword)
        if len(short) >= 4 and len(long_) - len(short) <= 2 and long_.startswith(short):
            return True
    return False


def keyword_match_fraction(keywords: list[str], search_text: str | None) -> float:
    """Share (0..1) of the query keywords found in the product's search_text."""
    if not keywords:
        return 0.0
    document_tokens = set(tokenize(search_text))
    return sum(_token_matches(k, document_tokens) for k in keywords) / len(keywords)


def keyword_boost(keywords: list[str], search_text: str | None) -> float:
    """MAX_KEYWORD_BOOST x match fraction — never above MAX_KEYWORD_BOOST."""
    return min(MAX_KEYWORD_BOOST, MAX_KEYWORD_BOOST * keyword_match_fraction(keywords, search_text))


# ------------------------------------------------------------
# EMBEDDINGS + COSINE
# ------------------------------------------------------------

def candidate_vector(row: ProductSearchIndex | None) -> np.ndarray | None:
    """The row's embedding as a unit vector, or None when it cannot be
    compared with a query (missing/NULL/malformed JSON, non-list,
    non-numeric, NaN/inf, wrong dims, zero norm, other model)."""
    if row is None or row.model != sis.EMBEDDING_MODEL or row.dims != sis.EMBEDDING_DIMS:
        return None
    try:
        values = json.loads(row.embedding_json) if row.embedding_json else None
        vector = np.asarray(sis.validate_embedding(values), dtype=float)
    except (sis.EmbeddingError, TypeError, ValueError):
        return None
    norm = float(np.linalg.norm(vector))
    if not math.isfinite(norm) or norm == 0.0:
        return None
    return vector / norm


def query_vector(values) -> np.ndarray:
    """Validated unit query vector; raises EmbeddingError if unusable."""
    vector = np.asarray(sis.validate_embedding(values), dtype=float)
    norm = float(np.linalg.norm(vector))
    if not math.isfinite(norm) or norm == 0.0:
        raise sis.EmbeddingError("query embedding has zero norm")
    return vector / norm


def cosine_similarities(query: np.ndarray, candidates: np.ndarray) -> np.ndarray:
    """Cosine of a unit query vector against a matrix of unit row vectors."""
    return candidates @ query


# ------------------------------------------------------------
# SEARCH
# ------------------------------------------------------------

@dataclass
class SearchOutcome:
    """Internal only — never serialised. `mode` and `scores` exist for
    logging/tests; the API returns `products` alone."""
    products: list[Product]
    mode: str          # empty | invalid_price | price_only | semantic | keyword_fallback
    scores: dict[int, float] = field(default_factory=dict)
    fallback_reason: str | None = None


def _price_filtered(query, parsed):
    if parsed.min_price is not None:
        query = query.filter(Product.price >= parsed.min_price)
    if parsed.max_price is not None:
        query = query.filter(Product.price <= parsed.max_price)
    return query


def search_products(db: Session, raw_query: str | None,
                    embed_query: Callable[[str], list] = sis.embed_query) -> SearchOutcome:
    text = (raw_query or "").strip()[:MAX_QUERY_CHARS]
    if not text:
        return SearchOutcome([], "empty")

    parsed = parse_search_query(text)
    semantic_text = parsed.semantic_text.strip()

    # Stage 1 conflict ("₹800 to ₹300"): no price filter is applied — and a
    # query that was nothing BUT that conflicting price has nothing to search.
    if not semantic_text:
        if parsed.has_price_filter:
            products = (_price_filtered(db.query(Product), parsed)
                        .order_by(Product.price.asc(), Product.id.asc()).all())
            return SearchOutcome(products, "price_only")
        return SearchOutcome([], "invalid_price" if parsed.price_conflict else "empty")

    # Deterministic SQL price filter FIRST; only indexed products remain.
    candidates = (_price_filtered(db.query(Product, ProductSearchIndex)
                                  .join(ProductSearchIndex, ProductSearchIndex.product_id == Product.id), parsed)
                  .order_by(Product.id.asc()).all())
    if not candidates:
        return SearchOutcome([], "semantic")

    keywords = query_keywords(semantic_text)
    try:
        query = query_vector(embed_query(semantic_text))
    except sis.EmbeddingError as e:
        return _keyword_fallback(candidates, keywords, str(e))

    usable = [(product, row, vector) for product, row in candidates
              if (vector := candidate_vector(row)) is not None]
    if not usable:
        return SearchOutcome([], "semantic")
    similarities = cosine_similarities(query, np.vstack([v for _, _, v in usable]))

    ranked = []
    for (product, row, _), similarity in zip(usable, similarities.tolist()):
        if similarity < SEMANTIC_SEARCH_THRESHOLD:
            continue
        ranked.append((similarity + keyword_boost(keywords, row.search_text), product))
    ranked.sort(key=lambda item: (-item[0], item[1].id))
    return SearchOutcome([p for _, p in ranked], "semantic", {p.id: s for s, p in ranked})


def _keyword_fallback(candidates, keywords: list[str], reason: str) -> SearchOutcome:
    """Gemini unavailable: products whose search_text contains EVERY query
    keyword, lowest price first. Deterministic; no similarity scores."""
    # Never log the query or the key — only why semantic search was skipped.
    print(f"[KalaSetu search] semantic search unavailable ({reason}); using keyword fallback")
    matches = [product for product, row in candidates
               if keywords and keyword_match_fraction(keywords, row.search_text) == 1.0]
    matches.sort(key=lambda p: (p.price, p.id))
    return SearchOutcome(matches, "keyword_fallback", fallback_reason=reason)
