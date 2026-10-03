# ============================================================
# KALASETU - HYBRID PRODUCT SEARCH TESTS (Stage 4)
# ============================================================
# services/product_search_service.py + GET /api/products/search (the real
# route function) against isolated in-memory SQLite databases — never the
# development database. Gemini is ALWAYS mocked: query embeddings come from
# a fake whose vectors have exactly the cosine similarity each test needs.
#
# Run (from Backend/, or /app inside the backend container):
#     python test_product_search.py
# ============================================================

import json
import math
import os
from decimal import Decimal

import numpy as np

from app.models import Product, ProductB2BListing, ProductSearchIndex
from app.routes import products as product_routes
from app.schemas import ProductResponse
from app.services import product_search_service as search
from app.services import search_index_service as sis
from test_b2b_api import fresh_db, make_user

DIMS = sis.EMBEDDING_DIMS
THRESHOLD = search.SEMANTIC_SEARCH_THRESHOLD
QUERY_AXIS = np.eye(DIMS)[0]          # every fake query embedding


def with_similarity(similarity: float) -> list[float]:
    """A product vector whose cosine with QUERY_AXIS is exactly `similarity`."""
    v = np.zeros(DIMS)
    v[0], v[1] = similarity, math.sqrt(max(0.0, 1 - similarity ** 2))
    v[2:] = 1e-6   # keep every value non-zero
    return v.tolist()


_DEFAULT = object()


class FakeQueryEmbed:
    """Stands in for sis.embed_query. Records every call."""

    def __init__(self, result=_DEFAULT, error=None):
        self.calls: list[str] = []
        self.result = QUERY_AXIS.tolist() if result is _DEFAULT else result
        self.error = error

    def __call__(self, text):
        self.calls.append(text)
        if self.error:
            raise self.error
        return self.result


def add(db, owner, name, price, similarity=None, description=None, category="Pottery",
        embedding_json=None, model=sis.EMBEDDING_MODEL, dims=DIMS, origin=None, stock=10):
    """A product plus (unless similarity and embedding_json are both None)
    its Stage 3 index row, built with the real Stage 3 search-text builder."""
    product = Product(name=name, price=Decimal(str(price)), stock=stock, category=category,
                      description=description, state="Rajasthan", seller_id=owner.id,
                      search_metadata_json=json.dumps({"origin": origin, "features": []}) if origin else None)
    db.add(product)
    db.commit()
    if similarity is not None or embedding_json is not None:
        text = sis.build_search_text(product)
        db.add(ProductSearchIndex(
            product_id=product.id, search_text=text, text_hash=sis.hash_search_text(text), model=model, dims=dims,
            embedding_json=embedding_json if embedding_json is not None else json.dumps(with_similarity(similarity))))
        db.commit()
    return product


def setup():
    db = fresh_db()
    return db, make_user(db, "Asha")


def run(db, query, embed=None):
    embed = embed or FakeQueryEmbed()
    return search.search_products(db, query, embed_query=embed), embed


def ids(outcome):
    return [p.id for p in outcome.products]


# ------------------------------------------------------------
# 1-3, 8. SEMANTIC RANKING
# ------------------------------------------------------------

def test_1_8_semantic_query_returns_relevant_products_descending():
    db, owner = setup()
    best = add(db, owner, "Blue Vase", 800, 0.91)
    good = add(db, owner, "Indigo Bowl", 900, 0.74)
    okay = add(db, owner, "Clay Pot", 700, THRESHOLD + 0.03)      # just above the threshold
    add(db, owner, "Wooden Stool", 600, 0.20)
    outcome, embed = run(db, "blue vase")
    assert outcome.mode == "semantic" and embed.calls == ["blue vase"]
    assert ids(outcome) == [best.id, good.id, okay.id]
    scores = [outcome.scores[i] for i in ids(outcome)]
    assert scores == sorted(scores, reverse=True)


def test_2_bamboo_baskets_matches_related_wording():
    db, owner = setup()
    basket = add(db, owner, "Moonj Storage Basket", 1290, 0.77, category="Baskets",
                 description="Woven by hand from wild Moonj and Kaasa grass.")
    add(db, owner, "Blue Vase", 800, 0.31)
    outcome, _ = run(db, "bamboo baskets")
    assert ids(outcome) == [basket.id]
    assert "bamboo" not in sis.build_search_text(basket).lower()      # matched on meaning, not the word


def test_3_traditional_jaipur_uses_persisted_origin():
    db, owner = setup()
    jaipur = add(db, owner, "Blue Vase", 800, 0.70, origin="Jaipur, Rajasthan",
                 description="A traditional hand-painted vase.")
    shillong = add(db, owner, "Bamboo Vase", 800, 0.70, origin="Shillong, Meghalaya")
    assert "Origin: Jaipur, Rajasthan" in db.get(ProductSearchIndex, jaipur.id).search_text
    outcome, embed = run(db, "something traditional from Jaipur")
    assert embed.calls == ["something traditional from Jaipur"]
    # Equal similarity: the keyword boost (traditional + jaipur) ranks the Jaipur product first.
    assert ids(outcome) == [jaipur.id, shillong.id]
    assert outcome.scores[jaipur.id] > outcome.scores[shillong.id]


# ------------------------------------------------------------
# 4-6, 23. PRICE-ONLY
# ------------------------------------------------------------

def price_catalogue():
    db, owner = setup()
    prices = [250, 300, 499, 500, 501, 700, 701, 1000, 1499]
    products = {p: add(db, owner, f"Item {p}", p, 0.9 if p % 2 else None) for p in prices}   # some unindexed
    return db, products


def test_4_23_price_only_queries_make_zero_gemini_calls():
    db, _ = price_catalogue()
    embed = FakeQueryEmbed()
    for query in ["under 500", "below ₹1000", "₹300 to ₹700", "500 से कम", "₹500 तक", "above 700"]:
        outcome, _ = run(db, query, embed)
        assert outcome.mode == "price_only" and outcome.products, query
    assert embed.calls == []


def test_5_under_500_filters_inclusive_lowest_price_first():
    db, products = price_catalogue()
    outcome, _ = run(db, "under 500")
    assert [p.price for p in outcome.products] == [Decimal(x) for x in (250, 300, 499, 500)]


def test_6_price_range_filters():
    db, _ = price_catalogue()
    for query in ["₹300 to ₹700", "300 से 700 रुपये"]:
        outcome, _ = run(db, query)
        assert [int(p.price) for p in outcome.products] == [300, 499, 500, 501, 700], query


# ------------------------------------------------------------
# 7, 22. COMBINED: FILTER FIRST, RANK SECOND
# ------------------------------------------------------------

def test_7_22_combined_query_filters_then_ranks():
    db, owner = setup()
    cheap_best = add(db, owner, "Blue Vase A", 590, 0.88)
    cheap_ok = add(db, owner, "Blue Vase B", 900, THRESHOLD + 0.02)
    add(db, owner, "Cheap Unrelated", 300, 0.10)
    pricey_perfect = add(db, owner, "Blue Vase Deluxe", 1499, 0.99)   # best match, wrong price
    outcome, embed = run(db, "traditional blue vase under 1000")
    assert embed.calls == ["traditional blue vase"]                  # price phrase removed before embedding
    assert ids(outcome) == [cheap_best.id, cheap_ok.id]
    assert pricey_perfect.id not in outcome.scores                    # never even ranked
    assert all(p.price <= 1000 for p in outcome.products)


def test_combined_with_no_candidates_in_range_makes_no_gemini_call():
    db, owner = setup()
    add(db, owner, "Blue Vase", 1499, 0.95)
    outcome, embed = run(db, "blue vase under 100")
    assert outcome.products == [] and embed.calls == []


# ------------------------------------------------------------
# 9-10, 24-25. KEYWORD BOOST + THRESHOLD
# ------------------------------------------------------------

def test_9_25_keyword_boost_small_and_capped():
    assert 0 < search.MAX_KEYWORD_BOOST <= 0.09
    text = "Title: Blue Vase\nOrigin: Jaipur, Rajasthan\nTags: pottery; blue"
    for keywords in [[], ["blue"], ["blue", "vase"], ["blue", "vase", "jaipur", "pottery"],
                     ["blue"] * 50, ["unrelated"], ["vases", "potteries"]]:
        assert 0 <= search.keyword_boost(keywords, text) <= search.MAX_KEYWORD_BOOST, keywords
    assert search.keyword_boost(["blue", "vase"], text) == search.MAX_KEYWORD_BOOST
    assert search.keyword_boost(["blue", "kettle"], text) == search.MAX_KEYWORD_BOOST / 2
    assert search.keyword_boost(["kettle"], text) == 0


def test_keyword_tokens_handle_plurals_hindi_and_stopwords():
    assert search.query_keywords("Something traditional from Jaipur") == ["traditional", "jaipur"]
    assert search.query_keywords("नीली फूलदान के लिए कुछ") == ["नीली", "फूलदान"]
    assert search.keyword_match_fraction(["baskets"], "Title: Storage Basket") == 1.0
    assert search.keyword_match_fraction(["नीला"], "Tags: नीला_फूलदान") == 1.0     # hashtag underscore split
    assert search.keyword_match_fraction(["art"], "Title: Artisan bowl") == 0.0      # short tokens: exact only


def test_10_24_threshold_applies_to_cosine_before_boost():
    db, owner = setup()
    above = add(db, owner, "Plain Item", 800, THRESHOLD + 0.01)
    # Full keyword match (+MAX_KEYWORD_BOOST) would lift this above the
    # threshold — but the threshold is on the cosine, so it stays out.
    add(db, owner, "Blue Vase", 800, THRESHOLD - 0.01)
    outcome, _ = run(db, "blue vase")
    assert ids(outcome) == [above.id]


# ------------------------------------------------------------
# 11-12, 17. EMPTY / INVALID / NO MATCH
# ------------------------------------------------------------

def test_11_empty_queries_safe_and_no_gemini_call():
    db, owner = setup()
    add(db, owner, "Blue Vase", 800, 0.9)
    embed = FakeQueryEmbed()
    for query in [None, "", "   ", "\n\t", "!!!", "  ,  "]:
        outcome, _ = run(db, query, embed)
        assert outcome.products == [], query
    assert embed.calls == []
    assert product_routes.search_products(q="   ", db=db) == []


def test_12_conflicting_price_follows_stage_1():
    db, owner = setup()
    mid = add(db, owner, "Blue Vase", 500, 0.80)
    high = add(db, owner, "Blue Vase Large", 1500, 0.70)
    embed = FakeQueryEmbed()
    # Price-only conflict: nothing usable, no Gemini call.
    for query in ["₹800 to ₹300", "under 0", "above 800 under 300"]:
        outcome, _ = run(db, query, embed)
        assert outcome.products == [] and outcome.mode == "invalid_price", query
    assert embed.calls == []
    # With meaning left over: Stage 1 applies NO price filter (never swapped into 300-800).
    outcome, _ = run(db, "blue vase ₹800 to ₹300", embed)
    assert ids(outcome) == [mid.id, high.id] and embed.calls == ["blue vase"]


def test_17_no_match_returns_empty_list():
    db, owner = setup()
    for name in ["Blue Vase", "Indigo Bowl"]:
        add(db, owner, name, 800, 0.30)
    outcome, _ = run(db, "laptop charger")
    assert outcome.products == [] and outcome.mode == "semantic"
    outcome, _ = run(db, "laptop charger", FakeQueryEmbed(error=sis.EmbeddingError("Gemini HTTP 503")))
    assert outcome.products == [] and outcome.mode == "keyword_fallback"


# ------------------------------------------------------------
# 13-14, 26. INVALID CANDIDATE EMBEDDINGS
# ------------------------------------------------------------

def test_13_14_26_invalid_embeddings_skipped_valid_still_returned():
    db, owner = setup()
    valid = add(db, owner, "Good Vase", 800, 0.80)
    bad = ["", "{bad json", '"text"', '{"values": [1]}', "null", json.dumps(["x"] * DIMS),
           json.dumps([True] * DIMS), json.dumps([float("nan")] * DIMS), json.dumps([float("inf")] * DIMS),
           json.dumps([0.0] * DIMS), json.dumps(with_similarity(0.9)[:767])]
    for i, embedding_json in enumerate(bad):
        add(db, owner, f"Bad {i}", 800, embedding_json=embedding_json or "[]")
    # Dimension mismatches: a 3072-dim vector (dims column 3072, or lying 768) and another model.
    add(db, owner, "Big dims", 800, embedding_json=json.dumps([0.5] * 3072), dims=3072)
    add(db, owner, "Lying dims", 800, embedding_json=json.dumps([0.5] * 3072))
    add(db, owner, "Other model", 800, 0.95, model="text-embedding-004")
    outcome, _ = run(db, "vase")
    assert ids(outcome) == [valid.id]


def test_invalid_query_embedding_triggers_fallback():
    db, owner = setup()
    match = add(db, owner, "Blue Vase", 800, 0.9)
    for result in [[0.0] * DIMS, [1.0] * 10, [float("nan")] * DIMS, None, "junk", [1.0] * 3072]:
        outcome, _ = run(db, "blue vase", FakeQueryEmbed(result=result))
        assert outcome.mode == "keyword_fallback" and ids(outcome) == [match.id], result


# ------------------------------------------------------------
# 15-16. GEMINI FAILURE -> KEYWORD FALLBACK
# ------------------------------------------------------------

def test_15_16_gemini_failure_uses_deterministic_keyword_fallback():
    db, owner = setup()
    both = add(db, owner, "Blue Vase", 900, 0.9)
    both_cheaper = add(db, owner, "Blue Vase Small", 400, 0.9)
    add(db, owner, "Blue Bowl", 300, 0.9)        # only one of two keywords
    add(db, owner, "Blue Vase Huge", 2000, 0.9)  # outside the price filter
    for error in ["Gemini HTTP 429", "Gemini HTTP 500", "Gemini unreachable (TimeoutError)",
                  "GEMINI_API_KEY is not configured", "Gemini response has the wrong number of embeddings"]:
        outcome, _ = run(db, "blue vases under 1000", FakeQueryEmbed(error=sis.EmbeddingError(error)))
        assert outcome.mode == "keyword_fallback" and outcome.fallback_reason == error
        assert ids(outcome) == [both_cheaper.id, both.id], error      # every keyword; lowest price first
        assert outcome.scores == {}                                   # no fabricated semantic scores


def test_real_embed_query_without_key_falls_back_without_network():
    db, owner = setup()
    match = add(db, owner, "Blue Vase", 800, 0.9)
    old = os.environ.pop("GEMINI_API_KEY", None)
    try:
        outcome = search.search_products(db, "blue vase")      # the real sis.embed_query
    finally:
        if old is not None:
            os.environ["GEMINI_API_KEY"] = old
    assert outcome.mode == "keyword_fallback" and ids(outcome) == [match.id]


def test_query_embedding_reuses_stage_3_model_and_dims():
    sent = []

    def fake_post(url, payload, api_key):
        sent.append((url, payload))
        return {"embeddings": [{"values": QUERY_AXIS.tolist()}]}

    old = os.environ.get("GEMINI_API_KEY")
    os.environ["GEMINI_API_KEY"] = "test-key-not-real"      # set explicitly: the env may hold a blank key
    try:
        vector = sis.embed_query("blue vase", post=fake_post)
    finally:
        if old is None:
            os.environ.pop("GEMINI_API_KEY", None)
        else:
            os.environ["GEMINI_API_KEY"] = old
    (url, payload), = sent
    request, = payload["requests"]
    assert url.endswith(f"/{sis.EMBEDDING_MODEL}:batchEmbedContents") and len(vector) == DIMS
    assert (request["model"], request["outputDimensionality"], request["taskType"]) == \
        ("models/gemini-embedding-001", 768, "RETRIEVAL_QUERY")
    assert request["content"]["parts"][0]["text"] == "blue vase"


# ------------------------------------------------------------
# 18-19, 27. RESPONSE SAFETY + READ-ONLY
# ------------------------------------------------------------

def test_18_27_route_returns_customer_safe_product_response():
    db, owner = setup()
    product = add(db, owner, "Blue Vase", 800, 0.9, origin="Shillong, Meghalaya")
    db.add(ProductB2BListing(product_id=product.id, available_qty=200, min_order_qty=25, production_days=15,
                             bulk_price=Decimal("700"), unit_cost_snapshot=Decimal("555")))
    db.commit()
    original = search.search_products
    search.search_products = lambda db_, q: original(db_, q, embed_query=FakeQueryEmbed())
    try:
        results = product_routes.search_products(q="blue vase", db=db)
    finally:
        search.search_products = original
    bodies = [ProductResponse.model_validate(p).model_dump(mode="json") for p in results]
    assert [b["id"] for b in bodies] == [product.id]
    body = bodies[0]
    assert set(body) == set(ProductResponse.model_fields)
    assert body["made_in"] == "Shillong, Meghalaya"                   # Made-in fix intact
    dumped = json.dumps(bodies)
    for internal in ["embedding", "search_text", "text_hash", "score", "similarity", "boost",
                     "gemini", "dims", "search_metadata", "unit_cost", "555"]:
        assert internal not in dumped, internal
    assert not {"embedding_json", "search_text", "text_hash", "score", "search_metadata_json"} & \
        set(ProductResponse.model_fields)


def test_19_search_is_read_only():
    db, owner = setup()
    for i in range(4):
        add(db, owner, f"Blue Vase {i}", 300 + 200 * i, 0.6 + i / 10)
    db.add(ProductB2BListing(product_id=1, available_qty=200, min_order_qty=25, production_days=15,
                             bulk_price=Decimal("250"), unit_cost_snapshot=Decimal("200")))
    db.commit()

    def snapshot():
        db.expire_all()
        return [[{c.name: getattr(r, c.name) for c in m.__table__.columns} for r in db.query(m).all()]
                for m in (Product, ProductB2BListing, ProductSearchIndex)]

    before = snapshot()
    for query in ["blue vase", "under 500", "blue vase under 800", "₹800 to ₹300", ""]:
        run(db, query)
    run(db, "blue vase", FakeQueryEmbed(error=sis.EmbeddingError("x")))
    assert snapshot() == before


def test_search_route_is_declared_before_product_id_route():
    paths = [r.path for r in product_routes.router.routes if "GET" in getattr(r, "methods", set())]
    assert paths.index("/api/products/search") < paths.index("/api/products/{product_id}")


if __name__ == "__main__":
    failures = 0
    for name, fn in list(globals().items()):
        if name.startswith("test_") and callable(fn):
            try:
                fn()
                print("PASSED", name)
            except Exception as e:  # noqa: BLE001 — report and keep going
                failures += 1
                print("FAILED", name, type(e).__name__, e)
    print(f"\n{failures} failure(s)")
    raise SystemExit(1 if failures else 0)
