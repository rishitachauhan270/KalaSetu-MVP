# ============================================================
# KALASETU - AUTOMATIC SEARCH INDEXING TESTS (Stage 5)
# ============================================================
# Product create/update (the real route functions) automatically keep the
# product's ProductSearchIndex row current through the real Stage 3 service
# and embedding code. Only Gemini's HTTP call is faked (search_index_service
# ._post_json): deterministic "concept" vectors, no network. Isolated
# in-memory SQLite databases — never the development database.
#
# Run (from Backend/, or /app inside the backend container):
#     python test_auto_indexing.py
# ============================================================

import contextlib
import io
import json
import os
from decimal import Decimal

import numpy as np

from app.services import search_index_service as sis

REAL_EMBED_INLINE = sis.embed_texts_inline      # captured before the offline guard below
from test_b2b_api import body as b2b_body, fresh_db, make_user  # noqa: E402  (installs the offline guard)

from app.models import Product, ProductB2BListing, ProductSearchIndex  # noqa: E402
from app.routes import b2b as b2b_routes  # noqa: E402
from app.routes import products as product_routes  # noqa: E402
from app.schemas import B2BListingUpdate, ProductCreate, ProductResponse, ProductUpdate  # noqa: E402

DIMS = sis.EMBEDDING_DIMS
CONCEPTS = ["vase", "bowl", "basket", "stool", "blue", "indigo", "clay", "wood", "shillong", "jaipur",
            "meghalaya", "bamboo", "handmade", "traditional"]


def concept_vector(text: str) -> list[float]:
    """Deterministic stand-in for a Gemini embedding: one axis per concept word."""
    v = np.full(DIMS, 1e-4)
    lowered = text.lower()
    for i, concept in enumerate(CONCEPTS):
        if concept in lowered:
            v[i] = 1.0
    return v.tolist()


class FakeGemini:
    """Replaces sis._post_json (Gemini's HTTP call). Records every request."""

    def __init__(self, mode="ok"):
        self.mode = mode
        self.requests: list[dict] = []

    def __call__(self, url, payload, api_key, timeout=None):
        texts = [r["content"]["parts"][0]["text"] for r in payload["requests"]]
        self.requests.append({"task": payload["requests"][0]["taskType"], "texts": texts, "timeout": timeout})
        if self.mode == "http_429":
            raise sis.EmbeddingError("Gemini HTTP 429")
        if self.mode == "timeout":
            raise sis.EmbeddingError("Gemini unreachable (TimeoutError)")
        if self.mode == "crash":
            raise RuntimeError("unexpected bug")
        if self.mode == "malformed":
            return {"unexpected": "shape"}
        if self.mode == "wrong_dims":
            return {"embeddings": [{"values": [0.5] * 3072} for _ in texts]}
        if self.mode == "nan":
            return {"embeddings": [{"values": [float("nan")] * DIMS} for _ in texts]}
        return {"embeddings": [{"values": concept_vector(t)} for t in texts]}

    def index_calls(self):
        return [r for r in self.requests if r["task"] == sis.EMBEDDING_TASK_TYPE]


@contextlib.contextmanager
def gemini(mode="ok", key="test-key-not-real"):
    """Real request-time indexing + real embed code, fake Gemini HTTP."""
    fake = FakeGemini(mode)
    saved = (sis._post_json, sis.embed_texts_inline, os.environ.get("GEMINI_API_KEY"))
    sis._post_json, sis.embed_texts_inline = fake, REAL_EMBED_INLINE
    os.environ["GEMINI_API_KEY"] = key
    try:
        yield fake
    finally:
        sis._post_json, sis.embed_texts_inline = saved[0], saved[1]
        if saved[2] is None:
            os.environ.pop("GEMINI_API_KEY", None)
        else:
            os.environ["GEMINI_API_KEY"] = saved[2]


SHILLONG = {"name": "Blue Bamboo Vase", "description": "Handmade blue vase woven around bamboo.",
            "price": Decimal("770"), "category": "Pottery", "stock": 15, "state": "Rajasthan",
            "material": "Natural Clay", "tags": ["#vase", "#meghalaya"],
            "search_metadata": {"origin": "Shillong, Meghalaya", "features": ["Handmade", "Blue glaze"]}}


def create(db, owner, **over):
    return product_routes.create_product(ProductCreate(**{**SHILLONG, **over}), db=db, current_user=owner)


def update(db, owner, product_id, **fields):
    return product_routes.update_product(product_id, ProductUpdate(**fields), db=db, current_user=owner)


def row(db, product_id):
    db.expire_all()
    return db.get(ProductSearchIndex, product_id)


def row_state(db, product_id):
    r = row(db, product_id)
    return None if r is None else (r.search_text, r.text_hash, r.embedding_json, r.model, r.dims, r.updated_at)


def setup():
    db = fresh_db()
    return db, make_user(db, "Asha")


def quiet(fn, *args, **kwargs):
    """Runs fn capturing stdout; returns (result, captured log)."""
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        result = fn(*args, **kwargs)
    return result, out.getvalue()


# ------------------------------------------------------------
# 1-3. CREATE
# ------------------------------------------------------------

def test_1_2_3_create_indexes_with_one_gemini_call():
    db, owner = setup()
    with gemini() as fake:
        product = create(db, owner)
    r = row(db, product.id)
    assert r is not None and r.product_id == product.id
    assert r.search_text == sis.build_search_text(db.get(Product, product.id))
    for expected in ["Title: Blue Bamboo Vase", "Origin: Shillong, Meghalaya", "Features: Handmade; Blue glaze",
                     "Tags: vase; meghalaya", "Material: Natural Clay", "Made in: Shillong, Meghalaya"]:
        assert expected in r.search_text, expected
    assert (r.model, r.dims, len(r.embedding)) == ("gemini-embedding-001", 768, 768)
    assert r.text_hash == sis.hash_search_text(r.search_text)
    assert len(fake.requests) == 1 and fake.requests[0]["texts"] == [r.search_text]
    assert fake.requests[0]["timeout"] == sis._INLINE_TIMEOUT_SECONDS          # bounded inline call


# ------------------------------------------------------------
# 4-5, 13-14. FAILURES NEVER FAIL THE PRODUCT
# ------------------------------------------------------------

def test_4_5_13_14_gemini_failure_never_fails_create():
    db, owner = setup()
    for mode in ["http_429", "timeout", "crash", "malformed", "wrong_dims", "nan"]:
        with gemini(mode):
            product, log = quiet(create, db, owner, name=f"Vase {mode}")
        assert ProductResponse.model_validate(product).name == f"Vase {mode}", mode   # normal response
        db.expire_all()
        persisted = db.get(Product, product.id)
        assert persisted is not None and persisted.price == Decimal("770"), mode       # product kept
        assert row(db, product.id) is None, mode                                       # no fake index
        assert f"product {product.id}: indexing" in log and "product saved" in log, (mode, log)
    with gemini(key=""):
        product, log = quiet(create, db, owner, name="No key")
    assert row(db, product.id) is None and "GEMINI_API_KEY is not configured" in log
    assert "test-key-not-real" not in log


def test_13_failed_regeneration_keeps_the_existing_valid_row():
    db, owner = setup()
    with gemini():
        product = create(db, owner)
    before = row_state(db, product.id)
    for mode in ["malformed", "wrong_dims", "nan", "http_429", "crash"]:
        with gemini(mode):
            updated, log = quiet(update, db, owner, product.id, description=f"Changed ({mode})")
        assert updated.description == f"Changed ({mode})"                 # the edit itself is saved
        assert row_state(db, product.id) == before, mode                  # old valid row untouched
        assert "indexing" in log and "index unchanged" in log


def test_14_missing_index_is_recovered_by_the_next_edit():
    db, owner = setup()
    with gemini("wrong_dims"):
        product, _ = quiet(create, db, owner)
    assert row(db, product.id) is None
    with gemini() as fake:
        update(db, owner, product.id, price=Decimal("800"))
    assert row(db, product.id) is not None and len(fake.requests) == 1   # filled in, once


# ------------------------------------------------------------
# 6-7. SEARCHABLE CHANGES RE-EMBED (ONCE)
# ------------------------------------------------------------

def test_6_7_each_searchable_field_change_reembeds_once():
    db, owner = setup()
    with gemini():
        product = create(db, owner)
    changes = [
        {"description": "Indigo glaze over Meghalaya clay."},
        {"name": "Indigo Shillong Vase"},
        {"category": "Home Decor"},
        {"material": "Bamboo"},
        {"tags": ["#bamboo", "#shillong"]},                                   # SEO keywords / hashtags
        {"search_metadata": {"origin": "Jaipur, Rajasthan", "features": ["Handmade"]}},   # origin
        {"search_metadata": {"origin": "Jaipur, Rajasthan", "features": ["Hand-painted"]}},  # features
        {"state": "Gujarat", "search_metadata": None},                       # made_in falls back to state
    ]
    for change in changes:
        before = row(db, product.id).text_hash
        with gemini() as fake:
            update(db, owner, product.id, **change)
        r = row(db, product.id)
        assert len(fake.index_calls()) == 1, change
        assert r.text_hash != before and r.text_hash == sis.hash_search_text(r.search_text), change
        assert r.search_text == sis.build_search_text(db.get(Product, product.id)), change
    assert "Made in: Gujarat, India" in row(db, product.id).search_text


# ------------------------------------------------------------
# 8-11. NON-SEARCHABLE / UNCHANGED -> ZERO GEMINI CALLS
# ------------------------------------------------------------

def test_8_9_10_11_price_stock_and_unchanged_edits_make_no_gemini_call():
    db, owner = setup()
    with gemini():
        product = create(db, owner)
    before = row_state(db, product.id)
    edits = [{"price": Decimal("990")}, {"stock": 3}, {"price": Decimal("500"), "stock": 40},
             {"name": SHILLONG["name"]},                                     # same value re-sent
             {"description": SHILLONG["description"], "tags": SHILLONG["tags"],
              "search_metadata": SHILLONG["search_metadata"]},
             {}]
    for edit in edits:
        with gemini() as fake:
            update(db, owner, product.id, **edit)
        assert fake.requests == [], edit
        assert row_state(db, product.id) == before, edit                     # hash, vector, timestamp kept
    db.expire_all()
    assert (db.get(Product, product.id).price, db.get(Product, product.id).stock) == (Decimal("500"), 40)
    assert "990" not in before[0] and "500" not in before[0]                # price never in the text


def test_17_b2b_changes_make_no_gemini_call_and_leave_the_index_alone():
    db, owner = setup()
    with gemini():
        product = create(db, owner)
    before = row_state(db, product.id)
    with gemini() as fake:
        b2b_routes.create_b2b_listing(product.id, b2b_body(bulk_price="700", unit_cost_snapshot="600"),
                                      db=db, current_user=owner)
        b2b_routes.update_b2b_listing(product.id, B2BListingUpdate(available_qty=500, bulk_price="650"),
                                      db=db, current_user=owner)
    assert fake.requests == [] and row_state(db, product.id) == before
    listing = db.query(ProductB2BListing).one()
    assert (listing.available_qty, listing.bulk_price) == (500, Decimal("650"))
    assert "650" not in before[0] and "B2B" not in before[0]


# ------------------------------------------------------------
# 12. DELETE
# ------------------------------------------------------------

def test_12_delete_leaves_no_orphan_index_row():
    db, owner = setup()
    with gemini():
        keep = create(db, owner, name="Keep Vase")
        gone = create(db, owner, name="Gone Vase")
    product_routes.delete_product(gone.id, db=db, current_user=owner)
    db.expire_all()
    assert db.get(ProductSearchIndex, gone.id) is None and db.get(Product, gone.id) is None
    assert db.get(ProductSearchIndex, keep.id) is not None
    assert db.query(ProductSearchIndex).count() == db.query(Product).count() == 1


# ------------------------------------------------------------
# 15-16. RESPONSES + PRICING UNCHANGED
# ------------------------------------------------------------

def test_15_16_create_and_update_responses_unchanged():
    db, owner = setup()
    with gemini():
        created = create(db, owner)
        created_body = ProductResponse.model_validate(created).model_dump(mode="json")
        updated = update(db, owner, created.id, price=Decimal("880"))
        updated_body = ProductResponse.model_validate(updated).model_dump(mode="json")
    fetched = ProductResponse.model_validate(product_routes.get_product(created.id, db=db)).model_dump(mode="json")
    assert set(created_body) == set(ProductResponse.model_fields) and updated_body == fetched
    assert (created_body["price"], created_body["stock"], created_body["made_in"]) == \
        ("770.00", 15, "Shillong, Meghalaya")
    assert updated_body["price"] == "880.00"                                 # exactly the price sent
    dumped = json.dumps([created_body, updated_body])
    for internal in ["embedding", "search_text", "text_hash", "search_metadata", "Blue glaze"]:
        assert internal not in dumped, internal


# ------------------------------------------------------------
# 18 / L. NEW PRODUCT IS SEARCHABLE WITHOUT A BACKFILL
# ------------------------------------------------------------

def test_18_new_product_found_by_stage_4_search_without_backfill():
    db, owner = setup()
    with gemini() as fake:
        # Something already in the catalogue, unrelated to the query.
        product_routes.create_product(ProductCreate(name="Wooden Stool", description="Teak wood stool.",
                                                    price=Decimal("900"), category="Woodcraft", stock=3),
                                      db=db, current_user=owner)
        new = create(db, owner)                                     # 1. publish; 2. auto-indexed
        assert row(db, new.id) is not None                          # 3. index exists — no backfill run
        results = product_routes.search_products(q="blue vase from Shillong under 1000", db=db)   # 4-5
    assert [p.id for p in results] == [new.id]                      # 6. found; the stool is not
    query_calls = [r for r in fake.requests if r["task"] == sis.QUERY_TASK_TYPE]
    assert len(fake.index_calls()) == 2 and len(query_calls) == 1
    assert query_calls[0]["texts"] == ["blue vase from Shillong"]   # price filtered, not embedded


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
