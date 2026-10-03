# ============================================================
# KALASETU - PRODUCT SEMANTIC-SEARCH INDEX SERVICE
# ============================================================
# Product -> deterministic search text -> Gemini embedding -> one
# ProductSearchIndex row. Indexing only: no search, ranking, similarity or
# price parsing lives here (those belong to the search stage).
#
#   build_search_text(product)   labelled, deterministic, retrieval-only text
#   hash_search_text(text)       SHA-256 hex of that exact text
#   embed_texts(texts)           Gemini batchEmbedContents, validated vectors
#   index_products(db, products) create/update rows; skips unchanged text
#
# Never in the search text or the index: price, cost/labour breakdown,
# pricing warnings, B2B data, customer data, API keys. Origin is used
# exactly as Stage 2 persisted it — never re-translated here.
#
# Embedding failures never fabricate a vector: the product is reported as
# failed and any existing row is left as it was.
# ============================================================

import hashlib
import json
import math
import re
import urllib.error
import urllib.request
from dataclasses import dataclass, field
from typing import Callable, Iterable

from sqlalchemy.orm import Session

from ..models import Product, ProductSearchIndex
from .gemini_service import _get_gemini_key

EMBEDDING_MODEL = "gemini-embedding-001"
EMBEDDING_DIMS = 768
# Products are documents; the later search stage embeds queries with
# RETRIEVAL_QUERY against these.
EMBEDDING_TASK_TYPE = "RETRIEVAL_DOCUMENT"
QUERY_TASK_TYPE = "RETRIEVAL_QUERY"
# batchEmbedContents accepts up to 100 requests per call.
BATCH_SIZE = 50
_TIMEOUT_SECONDS = 30
# A customer is waiting on a search query: fail fast to the keyword fallback.
_QUERY_TIMEOUT_SECONDS = 8
# Product create/update index inline while the artisan's app waits (its
# publish request gives up after 3 s): a slow Gemini fails the INDEXING
# fast — the product itself is already saved — instead of the publish.
_INLINE_TIMEOUT_SECONDS = 2
_DESCRIPTION_MAX_CHARS = 2000

_GEMINI_BASE_URL = "https://generativelanguage.googleapis.com/v1beta/models"


# ------------------------------------------------------------
# SEARCH TEXT
# ------------------------------------------------------------

def _clean(value) -> str:
    """Trimmed, whitespace-collapsed text ('' for None/non-text)."""
    if value is None or isinstance(value, (dict, list, bool)):
        return ""
    return re.sub(r"\s+", " ", str(value)).strip()


def _clean_items(values, strip_hash: bool = False) -> list[str]:
    """Cleaned, non-empty, case-insensitively de-duplicated, order kept."""
    if not isinstance(values, list):
        return []
    items, seen = [], set()
    for value in values:
        item = _clean(value)
        if strip_hash:
            item = item.lstrip("#").strip()
        if item and item.casefold() not in seen:
            seen.add(item.casefold())
            items.append(item)
    return items


def _stored_tags(product: Product) -> list[str]:
    """The artisan's stored hashtags/keywords only — NOT Product.tags, whose
    category-derived fallback ("#pottery", "#handmade", "#kalasetu") is not
    real product data."""
    if not product.tags_json:
        return []
    try:
        parsed = json.loads(product.tags_json)
    except (TypeError, ValueError):
        return []
    return _clean_items(parsed, strip_hash=True)


def build_search_text(product: Product) -> str:
    """
    One labelled line per available field, in a fixed order; empty fields
    are omitted. Multilingual text is kept as written. Example:

        Title: Beautiful Blue Vase
        Description: Handmade blue pottery vase.
        Category: Pottery
        Material: Natural Clay
        Made in: Rajasthan, India
        Origin: Jaipur, Rajasthan
        Features: Handmade; Blue glaze
        Tags: pottery; handmade; jaipur
    """
    metadata = product.search_metadata or {}
    description = _clean(product.description)[:_DESCRIPTION_MAX_CHARS].strip()
    # made_in falls back to "Rajasthan" when no state is stored; only a
    # real stored state is indexed.
    made_in = product.made_in if _clean(product.state) else ""

    fields = [
        ("Title", _clean(product.name)),
        ("Description", description),
        ("Category", _clean(product.category)),
        ("Material", _clean(product.material)),
        ("Made in", _clean(made_in)),
        ("Origin", _clean(metadata.get("origin"))),
        ("Features", "; ".join(_clean_items(metadata.get("features")))),
        # Keywords and hashtags are one list in KalaSetu (Product.tags_json).
        ("Tags", "; ".join(_stored_tags(product))),
    ]
    return "\n".join(f"{label}: {value}" for label, value in fields if value)


def hash_search_text(search_text: str) -> str:
    return hashlib.sha256(search_text.encode("utf-8")).hexdigest()


# ------------------------------------------------------------
# GEMINI EMBEDDINGS
# ------------------------------------------------------------

class EmbeddingError(Exception):
    """Embedding failed. Messages never contain the API key or payloads.
    `per_item_retry` is True for a request-level 4xx rejection (e.g. one bad
    input in a batch), where embedding the texts one by one may succeed."""

    def __init__(self, message: str, per_item_retry: bool = False):
        super().__init__(message)
        self.per_item_retry = per_item_retry


def validate_embedding(values) -> list[float]:
    """Exactly EMBEDDING_DIMS finite numbers, else EmbeddingError."""
    if not isinstance(values, list):
        raise EmbeddingError("embedding missing")
    if len(values) != EMBEDDING_DIMS:
        raise EmbeddingError(f"embedding has {len(values)} dimensions, expected {EMBEDDING_DIMS}")
    vector = []
    for v in values:
        if isinstance(v, bool) or not isinstance(v, (int, float)) or not math.isfinite(v):
            raise EmbeddingError("embedding contains a non-numeric value")
        vector.append(float(v))
    if not any(vector):
        raise EmbeddingError("embedding is all zeros")
    return vector


def _post_json(url: str, payload: dict, api_key: str, timeout: float = _TIMEOUT_SECONDS) -> dict:
    """POST to Gemini. The key travels in a header, never in the URL, so it
    cannot appear in any error message or log line."""
    req = urllib.request.Request(
        url,
        data=json.dumps(payload).encode("utf-8"),
        headers={"Content-Type": "application/json", "x-goog-api-key": api_key},
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout) as response:
            return json.loads(response.read().decode("utf-8"))
    except urllib.error.HTTPError as e:
        retryable_singly = 400 <= e.code < 500 and e.code not in (401, 403, 429)
        raise EmbeddingError(f"Gemini HTTP {e.code}", per_item_retry=retryable_singly) from None
    except (urllib.error.URLError, TimeoutError, OSError) as e:
        raise EmbeddingError(f"Gemini unreachable ({type(e).__name__})") from None
    except ValueError:
        raise EmbeddingError("Gemini returned non-JSON") from None


def embed_texts(texts: list[str], post: Callable[[str, dict, str], dict] = _post_json,
                task_type: str = EMBEDDING_TASK_TYPE) -> list:
    """
    Embeds `texts` in ONE batchEmbedContents call. Returns one entry per
    text, in order: a validated vector, or an EmbeddingError for that text
    (a malformed vector fails only its own product). Raises EmbeddingError
    when the whole call fails (no key, HTTP/network error, wrong shape).
    """
    if not texts:
        return []
    api_key = _get_gemini_key()
    if not api_key:
        raise EmbeddingError("GEMINI_API_KEY is not configured")

    model_path = f"models/{EMBEDDING_MODEL}"
    payload = {"requests": [{
        "model": model_path,
        "content": {"parts": [{"text": text}]},
        "taskType": task_type,
        "outputDimensionality": EMBEDDING_DIMS,
    } for text in texts]}
    body = post(f"{_GEMINI_BASE_URL}/{EMBEDDING_MODEL}:batchEmbedContents", payload, api_key)

    embeddings = body.get("embeddings") if isinstance(body, dict) else None
    if not isinstance(embeddings, list) or len(embeddings) != len(texts):
        raise EmbeddingError("Gemini response has the wrong number of embeddings")

    results = []
    for item in embeddings:
        try:
            results.append(validate_embedding(item.get("values") if isinstance(item, dict) else None))
        except EmbeddingError as e:
            results.append(e)
    return results


def embed_texts_inline(texts: list[str]) -> list:
    """embed_texts() with the short inline timeout, for request-time indexing."""
    return embed_texts(texts, post=lambda url, payload, api_key:
                       _post_json(url, payload, api_key, timeout=_INLINE_TIMEOUT_SECONDS))


def embed_query(text: str, post: Callable[[str, dict, str], dict] | None = None) -> list[float]:
    """
    One customer search query -> a validated vector from the SAME model and
    dimensionality as the product index (RETRIEVAL_QUERY task type, short
    timeout). Raises EmbeddingError on any failure — never a fake vector.
    """
    if post is None:
        def post(url, payload, api_key):
            return _post_json(url, payload, api_key, timeout=_QUERY_TIMEOUT_SECONDS)
    result = embed_texts([text], post=post, task_type=QUERY_TASK_TYPE)[0]
    if isinstance(result, EmbeddingError):
        raise result
    return result


# ------------------------------------------------------------
# INDEXING
# ------------------------------------------------------------

def is_current(row: ProductSearchIndex | None, text_hash: str) -> bool:
    """True when `row` already holds a valid embedding of exactly this text
    from the current model/dimensions — no Gemini call needed."""
    if row is None or row.text_hash != text_hash:
        return False
    if row.model != EMBEDDING_MODEL or row.dims != EMBEDDING_DIMS:
        return False
    try:
        validate_embedding(row.embedding)
    except EmbeddingError:
        return False
    return True


@dataclass
class IndexReport:
    indexed: list[int] = field(default_factory=list)
    skipped: list[int] = field(default_factory=list)
    failed: list[tuple[int, str]] = field(default_factory=list)


def _embed_batch(texts: list[str], embed) -> list:
    """One result per text. A request-level 4xx rejection of a multi-text
    batch is retried text by text so one bad input fails only itself; any
    other whole-call failure (429, 5xx, network) fails the whole batch
    without further calls."""
    try:
        return embed(texts)
    except EmbeddingError as e:
        if not (e.per_item_retry and len(texts) > 1):
            return [e] * len(texts)
    results = []
    for text in texts:
        try:
            results.extend(embed([text]))
        except EmbeddingError as single_error:
            results.append(single_error)
    return results


def index_products(db: Session, products: Iterable[Product], embed=embed_texts,
                   batch_size: int = BATCH_SIZE) -> IndexReport:
    """
    Creates/updates the index row of each product whose search text changed
    (or whose row is missing/invalid); unchanged products make no Gemini
    call. Only ProductSearchIndex rows are written — never a product field.
    Each batch is committed on its own, so a later failure never undoes
    earlier successes.
    """
    report = IndexReport()
    pending: list[tuple[Product, str, str]] = []
    for product in products:
        search_text = build_search_text(product)
        text_hash = hash_search_text(search_text)
        if is_current(product.search_index, text_hash):
            report.skipped.append(product.id)
        else:
            pending.append((product, search_text, text_hash))

    for start in range(0, len(pending), batch_size):
        batch = pending[start:start + batch_size]
        results = _embed_batch([search_text for _, search_text, _ in batch], embed)
        for (product, search_text, text_hash), result in zip(batch, results):
            if isinstance(result, EmbeddingError):
                report.failed.append((product.id, str(result)))
                continue
            try:
                vector = validate_embedding(result)
            except EmbeddingError as e:
                report.failed.append((product.id, str(e)))
                continue
            row = product.search_index or ProductSearchIndex(product_id=product.id)
            row.search_text = search_text
            row.embedding_json = json.dumps(vector)
            row.model = EMBEDDING_MODEL
            row.dims = EMBEDDING_DIMS
            row.text_hash = text_hash
            product.search_index = row
            report.indexed.append(product.id)
        db.commit()
    return report


def index_product(db: Session, product: Product, embed=embed_texts) -> str:
    """Indexes one product: returns "indexed", "skipped" or "failed"."""
    report = index_products(db, [product], embed=embed)
    if report.indexed:
        return "indexed"
    return "skipped" if report.skipped else "failed"
