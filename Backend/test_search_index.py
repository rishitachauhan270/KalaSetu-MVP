# ============================================================
# KALASETU - PRODUCT SEMANTIC-SEARCH INDEX TESTS
# ============================================================
# services/search_index_service.py + scripts/reindex_search.py against
# isolated in-memory SQLite databases — never the development database.
# Gemini is ALWAYS mocked: no network, Gemini, Groq or Bhashini calls.
#
# Run (from Backend/, or /app inside the backend container):
#     python test_search_index.py
# ============================================================

import contextlib
import io
import json
import os
import urllib.error
import urllib.request
from decimal import Decimal

from sqlalchemy import inspect

from app.models import Product, ProductB2BListing, ProductMedia, ProductSearchIndex
from app.routes import products as product_routes
from app.schemas import ProductCreate
from app.services import search_index_service as sis
from scripts import reindex_search
from test_b2b_api import fresh_db, make_user

DIMS = sis.EMBEDDING_DIMS
FAKE_KEY = "test-gemini-key-NOT-REAL-7f3a"


def vector(seed: float = 0.5, dims: int = DIMS) -> list[float]:
    return [seed + i / 10000 for i in range(dims)]


class FakeEmbed:
    """Stands in for sis.embed_texts: records every call, never touches the network."""

    def __init__(self, result=None, fail_texts=(), raise_error=None):
        self.calls: list[list[str]] = []
        self.result = result
        self.fail_texts = fail_texts
        self.raise_error = raise_error

    def __call__(self, texts):
        self.calls.append(list(texts))
        if self.raise_error:
            raise self.raise_error
        out = []
        for i, text in enumerate(texts):
            if any(marker in text for marker in self.fail_texts):
                out.append(sis.EmbeddingError("embedding missing"))
            else:
                out.append(self.result if self.result is not None else vector(0.1 + len(text) / 1000 + i))
        return out

    @property
    def texts(self):
        return [t for call in self.calls for t in call]


def publish(db, owner, **fields):
    values = {"name": "Beautiful Blue Vase", "description": "Handmade blue pottery vase.",
              "price": Decimal("710"), "category": "Pottery", "stock": 15, "state": "Rajasthan",
              "material": "Natural Clay", "tags": ["#pottery", "#handmade", "#indigo", "#jaipur"],
              "search_metadata": {"origin": "Jaipur, Rajasthan",
                                  "features": ["Handmade", "Blue glaze", "Traditional design"]}}
    values.update(fields)
    return product_routes.create_product(ProductCreate(**values), db=db, current_user=owner)


def setup(**fields):
    db = fresh_db()
    owner = make_user(db, "Asha")
    return db, owner, publish(db, owner, **fields)


def row(db, product_id):
    db.expire_all()
    return db.get(ProductSearchIndex, product_id)


# ------------------------------------------------------------
# TABLE
# ------------------------------------------------------------

def test_table_schema():
    db = fresh_db()
    columns = {c["name"]: c for c in inspect(db.get_bind()).get_columns("product_search_index")}
    assert set(columns) == {"product_id", "search_text", "embedding_json", "model", "dims",
                            "text_hash", "updated_at"}, set(columns)
    assert inspect(db.get_bind()).get_pk_constraint("product_search_index")["constrained_columns"] == ["product_id"]
    assert not columns["search_text"]["nullable"] and not columns["embedding_json"]["nullable"]


# ------------------------------------------------------------
# 1-14. SEARCH TEXT
# ------------------------------------------------------------

def test_1_to_10_all_available_fields_appear_labelled():
    db, _, product = setup()
    assert sis.build_search_text(product) == (
        "Title: Beautiful Blue Vase\n"
        "Description: Handmade blue pottery vase.\n"
        "Category: Pottery\n"
        "Material: Natural Clay\n"
        "Made in: Jaipur, Rajasthan\n"
        "Origin: Jaipur, Rajasthan\n"
        "Features: Handmade; Blue glaze; Traditional design\n"
        "Tags: pottery; handmade; indigo; jaipur"
    )


def test_6_persisted_origin_used_exactly_never_retranslated():
    for origin in ["Jaipur, Rajasthan", "जयपुर, राजस्थान"]:
        db, _, product = setup(search_metadata={"origin": origin})
        text = sis.build_search_text(product)
        assert f"Origin: {origin}" in text, text


def test_7_multilingual_text_preserved():
    db, _, product = setup(name="नीला फूलदान", description="हाथ से बना  नीला\nफूलदान",
                           search_metadata={"features": ["हाथ से बना"]}, tags=["#मिट्टी", "#नीला रंग"])
    text = sis.build_search_text(product)
    for expected in ["Title: नीला फूलदान", "Description: हाथ से बना नीला फूलदान",
                     "Features: हाथ से बना", "Tags: मिट्टी; नीला रंग"]:
        assert expected in text, (expected, text)


def test_11_missing_optional_metadata_does_not_break():
    db = fresh_db()
    owner = make_user(db, "Asha")
    bare = Product(name="Old Mug", price=Decimal("300"), stock=5, seller_id=owner.id)
    db.add(bare)
    db.commit()
    # No description/category/material/state/metadata/tags: only the title.
    # The category-derived fallback tags and default "Made in" are NOT indexed.
    assert sis.build_search_text(bare) == "Title: Old Mug"
    bare.search_metadata_json = "{corrupt"
    bare.tags_json = "not json"
    assert sis.build_search_text(bare) == "Title: Old Mug"


def test_12_13_price_cost_labour_b2b_never_in_search_text():
    db, owner, product = setup(price=Decimal("1234"),
                               search_metadata={"origin": "Jaipur", "features": ["Handmade"],
                                                "unit_cost": 987, "labour_cost": 456})
    db.add(ProductB2BListing(product_id=product.id, available_qty=200, min_order_qty=25, production_days=15,
                             bulk_price=Decimal("777"), unit_cost_snapshot=Decimal("654")))
    db.commit()
    db.refresh(product)
    text = sis.build_search_text(product)
    for forbidden in ["1234", "987", "456", "777", "654", "price", "Price", "cost", "B2B", "bulk", "₹"]:
        assert forbidden not in text, (forbidden, text)


def test_14_deterministic():
    db, _, product = setup()
    texts = {sis.build_search_text(product) for _ in range(5)}
    db.expire_all()
    texts.add(sis.build_search_text(db.get(Product, product.id)))
    assert len(texts) == 1


def test_whitespace_empties_and_duplicates_normalized():
    db = fresh_db()
    owner = make_user(db, "Asha")
    product = Product(name="  Blue   Vase ", description="\n\n", category=" ", price=Decimal("1"), stock=1,
                      seller_id=owner.id, tags_json='["#Blue", "blue", " ", "#jaipur", 7]',
                      search_metadata_json='{"origin": "  ", "features": ["A", " a ", "", "B"]}')
    db.add(product)
    db.commit()
    assert sis.build_search_text(product) == "Title: Blue Vase\nFeatures: A; B\nTags: Blue; jaipur; 7"


# ------------------------------------------------------------
# 15-16. HASHING
# ------------------------------------------------------------

def test_15_16_hash():
    assert sis.hash_search_text("Title: Vase") == sis.hash_search_text("Title: Vase")
    assert sis.hash_search_text("Title: Vase") != sis.hash_search_text("Title: Vase ")
    assert len(sis.hash_search_text("नीला")) == 64


# ------------------------------------------------------------
# 17-21. EMBEDDING SERVICE (Gemini mocked)
# ------------------------------------------------------------

@contextlib.contextmanager
def gemini_key(value=FAKE_KEY):
    old = os.environ.get("GEMINI_API_KEY")
    os.environ["GEMINI_API_KEY"] = value
    try:
        yield
    finally:
        if old is None:
            os.environ.pop("GEMINI_API_KEY", None)
        else:
            os.environ["GEMINI_API_KEY"] = old


def test_17_18_request_shape_and_valid_768_vector_accepted():
    sent = []

    def fake_post(url, payload, api_key):
        sent.append((url, payload, api_key))
        return {"embeddings": [{"values": vector(0.2)}, {"values": vector(0.3)}]}

    with gemini_key():
        result = sis.embed_texts(["Title: A", "Title: B"], post=fake_post)
    assert [len(v) for v in result] == [DIMS, DIMS] and result[0][0] == 0.2
    url, payload, api_key = sent[0]
    assert len(sent) == 1                                         # one batched call
    assert url.endswith("/gemini-embedding-001:batchEmbedContents")
    assert api_key == FAKE_KEY and FAKE_KEY not in url and FAKE_KEY not in json.dumps(payload)
    assert [r["outputDimensionality"] for r in payload["requests"]] == [768, 768]
    assert [r["content"]["parts"][0]["text"] for r in payload["requests"]] == ["Title: A", "Title: B"]
    assert {r["model"] for r in payload["requests"]} == {"models/gemini-embedding-001"}


def test_19_invalid_vectors_rejected_per_item():
    bad_items = [{"values": vector(dims=3072)}, {"values": vector(dims=767)}, {}, {"values": None},
                 {"values": ["x"] * DIMS}, {"values": [0.0] * DIMS}, {"values": [float("nan")] * DIMS}, "junk"]
    with gemini_key():
        result = sis.embed_texts(["t"] * (len(bad_items) + 1),
                                 post=lambda *a: {"embeddings": bad_items + [{"values": vector()}]})
    assert all(isinstance(r, sis.EmbeddingError) for r in result[:-1]), result[:-1]
    assert len(result[-1]) == DIMS


def test_19_wrong_embedding_count_or_shape_rejects_call():
    for body in [{"embeddings": [{"values": vector()}]}, {}, {"embeddings": "x"}, []]:
        with gemini_key():
            try:
                sis.embed_texts(["a", "b"], post=lambda *a, body=body: body)
            except sis.EmbeddingError:
                continue
        raise AssertionError(body)


def test_20_gemini_failures_handled_safely_without_leaking_key():
    captured = []

    def fail_with(exc):
        def urlopen(req, timeout=None):
            captured.append(req)
            raise exc
        return urlopen

    original = urllib.request.urlopen
    failures = [
        urllib.error.HTTPError("https://x", 429, "Too Many Requests", {}, None),
        urllib.error.HTTPError("https://x", 503, "Unavailable", {}, None),
        urllib.error.HTTPError("https://x", 400, "Bad Request", {}, None),
        urllib.error.URLError("no route"),
        TimeoutError(),
    ]
    try:
        with gemini_key():
            for exc in failures:
                urllib.request.urlopen = fail_with(exc)
                try:
                    sis.embed_texts(["Title: A"])
                except sis.EmbeddingError as e:
                    assert FAKE_KEY not in str(e), e
                    assert e.per_item_retry == (getattr(exc, "code", None) == 400), (exc, e.per_item_retry)
                    continue
                raise AssertionError(exc)
    finally:
        urllib.request.urlopen = original
    for req in captured:   # the key travels only in a header, never in the URL
        assert FAKE_KEY not in req.full_url and req.get_header("X-goog-api-key") == FAKE_KEY

    with gemini_key(""):
        try:
            sis.embed_texts(["Title: A"], post=lambda *a: {"embeddings": [{"values": vector()}]})
        except sis.EmbeddingError as e:
            assert "not configured" in str(e)
        else:
            raise AssertionError("embedded without a key")


def test_20_failed_embedding_stores_nothing_and_never_fakes_a_vector():
    db, _, product = setup()
    for embed in [FakeEmbed(raise_error=sis.EmbeddingError("Gemini HTTP 503")),
                  FakeEmbed(fail_texts=["Title"]), FakeEmbed(result=[0.0] * DIMS),
                  FakeEmbed(result=vector(dims=10))]:
        assert sis.index_product(db, product, embed=embed) == "failed"
        assert row(db, product.id) is None
    assert db.query(ProductSearchIndex).count() == 0


def test_21_api_key_never_logged_or_stored():
    db, _, product = setup()

    def fake_post(url, payload, api_key):
        assert api_key == FAKE_KEY
        return {"embeddings": [{"values": vector()} for _ in payload["requests"]]}

    out = io.StringIO()
    with gemini_key(), contextlib.redirect_stdout(out), contextlib.redirect_stderr(out):
        report = sis.index_products(db, [product], embed=lambda texts: sis.embed_texts(texts, post=fake_post))
        reindex_search.run(db, embed=lambda texts: sis.embed_texts(texts, post=fake_post))
    assert report.indexed == [product.id]
    assert FAKE_KEY not in out.getvalue()
    stored = row(db, product.id)
    assert FAKE_KEY not in " ".join(str(getattr(stored, c.name)) for c in ProductSearchIndex.__table__.columns)


# ------------------------------------------------------------
# 22-27. INDEXING
# ------------------------------------------------------------

def test_22_26_new_product_creates_row_with_model_and_dims():
    db, _, product = setup()
    embed = FakeEmbed()
    assert sis.index_product(db, product, embed=embed) == "indexed"
    stored = row(db, product.id)
    assert stored.search_text == sis.build_search_text(product) == embed.texts[0]
    assert stored.text_hash == sis.hash_search_text(stored.search_text)
    assert (stored.model, stored.dims, len(stored.embedding)) == ("gemini-embedding-001", 768, 768)
    assert stored.updated_at is not None


def test_23_unchanged_product_skips_embedding():
    db, _, product = setup()
    sis.index_product(db, product, embed=FakeEmbed())
    embed = FakeEmbed()
    for _ in range(3):
        assert sis.index_product(db, product, embed=embed) == "skipped"
    assert embed.calls == []


def test_24_changed_search_text_regenerates():
    db, owner, product = setup()
    sis.index_product(db, product, embed=FakeEmbed(result=vector(0.1)))
    old_hash = row(db, product.id).text_hash
    product.description = "Hand-painted indigo vase from Sanganer."
    db.commit()
    embed = FakeEmbed(result=vector(0.9))
    assert sis.index_product(db, product, embed=embed) == "indexed"
    stored = row(db, product.id)
    assert len(embed.calls) == 1 and "Sanganer" in stored.search_text
    assert stored.text_hash != old_hash and stored.embedding[0] == 0.9
    assert db.query(ProductSearchIndex).count() == 1      # updated in place


def test_24_price_or_stock_change_does_not_reembed():
    db, _, product = setup()
    sis.index_product(db, product, embed=FakeEmbed())
    product.price, product.stock = Decimal("999"), 1
    db.commit()
    embed = FakeEmbed()
    assert sis.index_product(db, product, embed=embed) == "skipped" and embed.calls == []


def test_25_missing_or_invalid_stored_embedding_regenerates():
    db, _, product = setup()
    sis.index_product(db, product, embed=FakeEmbed())
    for corrupt in ["", "{bad", "[1, 2, 3]", json.dumps([0.0] * DIMS)]:
        stored = row(db, product.id)
        stored.embedding_json = corrupt
        db.commit()
        embed = FakeEmbed()
        assert sis.index_product(db, product, embed=embed) == "indexed", corrupt
        assert len(embed.calls) == 1 and len(row(db, product.id).embedding) == DIMS
    for field, value in [("model", "text-embedding-004"), ("dims", 3072)]:
        stored = row(db, product.id)
        setattr(stored, field, value)
        db.commit()
        embed = FakeEmbed()
        assert sis.index_product(db, product, embed=embed) == "indexed", field
        assert (row(db, product.id).model, row(db, product.id).dims) == ("gemini-embedding-001", 768)


def test_failed_reembed_keeps_previous_valid_row():
    db, _, product = setup()
    sis.index_product(db, product, embed=FakeEmbed(result=vector(0.1)))
    before = row(db, product.id).text_hash
    product.description = "changed"
    db.commit()
    assert sis.index_product(db, product, embed=FakeEmbed(raise_error=sis.EmbeddingError("x"))) == "failed"
    assert row(db, product.id).text_hash == before          # retried on the next run


def test_27_product_deletion_removes_index_row():
    db, owner, product = setup()
    sis.index_product(db, product, embed=FakeEmbed())
    assert db.query(ProductSearchIndex).count() == 1
    product_routes.delete_product(product.id, db=db, current_user=owner)   # the existing DELETE route
    assert db.query(ProductSearchIndex).count() == 0 and db.query(Product).count() == 0


# ------------------------------------------------------------
# 28-31. BACKFILL (scripts/reindex_search.py)
# ------------------------------------------------------------

def catalogue():
    db = fresh_db()
    owner = make_user(db, "Asha")
    products = [publish(db, owner, name=f"Vase {i}", price=Decimal(300 + i), stock=i) for i in range(5)]
    products.append(publish(db, owner, name="नीला फूलदान", search_metadata=None, tags=None))
    db.add(ProductB2BListing(product_id=products[0].id, available_qty=200, min_order_qty=25,
                             production_days=15, bulk_price=Decimal("250"), unit_cost_snapshot=Decimal("200")))
    db.add(ProductMedia(product_id=products[0].id, original_filename="v.jpg", stored_filename="abc.jpg",
                        file_path="uploads/products/1/abc.jpg", media_type="image", mime_type="image/jpeg",
                        file_size=1234, is_primary=True))
    db.commit()
    return db, products


def snapshot(db):
    db.expire_all()
    def rows(model):
        return [{c.name: getattr(r, c.name) for c in model.__table__.columns} for r in db.query(model).all()]
    return rows(Product), rows(ProductB2BListing), rows(ProductMedia)


def test_28_existing_products_indexed_in_one_batched_call():
    db, products = catalogue()
    embed = FakeEmbed()
    report = reindex_search.run(db, embed=embed)
    assert sorted(report.indexed) == sorted(p.id for p in products) and not report.failed
    assert len(embed.calls) == 1 and len(embed.calls[0]) == len(products)
    assert db.query(ProductSearchIndex).count() == len(products)


def test_29_rerun_skips_unchanged_and_dry_run_makes_no_calls():
    db, products = catalogue()
    reindex_search.run(db, embed=FakeEmbed())
    embed = FakeEmbed()
    report = reindex_search.run(db, embed=embed)
    assert embed.calls == [] and len(report.skipped) == len(products) and not report.indexed
    products[2].name = "Renamed Vase"
    db.commit()
    dry = reindex_search.run(db, embed=embed, dry_run=True)
    assert dry.indexed == [products[2].id] and embed.calls == []
    report = reindex_search.run(db, embed=embed)
    assert report.indexed == [products[2].id] and embed.calls == [[row(db, products[2].id).search_text]]


def test_30_one_failed_product_does_not_block_others():
    db, products = catalogue()
    report = reindex_search.run(db, embed=FakeEmbed(fail_texts=["Vase 3"]))
    assert [pid for pid, _ in report.failed] == [products[3].id]
    assert len(report.indexed) == len(products) - 1
    assert db.query(ProductSearchIndex).count() == len(products) - 1
    # The failed product is retried (alone) on the next run.
    embed = FakeEmbed()
    report = reindex_search.run(db, embed=embed)
    assert report.indexed == [products[3].id] and len(embed.calls) == 1 and len(embed.calls[0]) == 1


def test_30_batch_rejection_retries_items_individually_but_outage_does_not():
    db, products = catalogue()

    class RejectBatch(FakeEmbed):
        def __call__(self, texts):
            if len(texts) > 1:
                self.calls.append(list(texts))
                raise sis.EmbeddingError("Gemini HTTP 400", per_item_retry=True)
            return super().__call__(texts)

    embed = RejectBatch(fail_texts=["Vase 1"])
    report = reindex_search.run(db, embed=embed)
    assert [pid for pid, _ in report.failed] == [products[1].id] and len(report.indexed) == len(products) - 1

    db2, products2 = catalogue()
    outage = FakeEmbed(raise_error=sis.EmbeddingError("Gemini HTTP 429"))
    report = reindex_search.run(db2, embed=outage)
    assert len(outage.calls) == 1 and len(report.failed) == len(products2) and not report.indexed


def test_31_backfill_never_touches_products_b2b_or_media():
    db, products = catalogue()
    before = snapshot(db)
    reindex_search.run(db, embed=FakeEmbed(fail_texts=["Vase 2"]))
    reindex_search.run(db, embed=FakeEmbed())
    assert snapshot(db) == before


def test_batches_respect_batch_size():
    db, products = catalogue()
    embed = FakeEmbed()
    report = sis.index_products(db, db.query(Product).order_by(Product.id).all(), embed=embed, batch_size=4)
    assert [len(c) for c in embed.calls] == [4, 2] and len(report.indexed) == len(products)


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
