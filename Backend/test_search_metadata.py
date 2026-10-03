# ============================================================
# KALASETU - PRODUCT SEARCH METADATA PERSISTENCE TESTS
# ============================================================
# Internal search-only facts (products.search_metadata_json: origin,
# features) and the hashtags/SEO keywords (existing products.tags_json).
# Real route functions + isolated SQLite databases; never the development
# database. No network, Gemini, Groq or Bhashini calls.
#
# Run (from Backend/, or /app inside the backend container):
#     python test_search_metadata.py
# ============================================================

import json
import os
import tempfile
from decimal import Decimal

from sqlalchemy import create_engine, inspect, text

from app.routes import products as product_routes
from app.schema_upgrades import apply_schema_upgrades
from app.schemas import ProductCreate, ProductResponse, ProductUpdate
from test_b2b_api import fresh_db, make_product, make_user

JAIPUR = {"origin": "Jaipur, Rajasthan", "features": ["Handmade", "Blue glaze", "Traditional design"]}
TAGS = ["#pottery", "#handmade", "#indigo", "#jaipur"]


def create(db, owner, **fields):
    values = {"name": "Beautiful Blue Vase", "description": "Handmade blue pottery vase.",
              "price": Decimal("450"), "category": "Pottery", "stock": 15, "material": "Natural Clay"}
    values.update(fields)
    return product_routes.create_product(ProductCreate(**values), db=db, current_user=owner)


def stored(db, product):
    db.refresh(product)
    return product.search_metadata, json.loads(product.tags_json) if product.tags_json else None


def public(db, product_id):
    return ProductResponse.model_validate(product_routes.get_product(product_id, db=db)).model_dump(mode="json")


# ------------------------------------------------------------
# 1-2. SCHEMA UPGRADE
# ------------------------------------------------------------

def test_1_2_schema_upgrade_adds_column_safely_and_is_repeatable():
    path = os.path.join(tempfile.mkdtemp(), "legacy.db")
    engine = create_engine(f"sqlite:///{path}")
    with engine.begin() as conn:   # the products table as it existed before this stage
        conn.execute(text("""CREATE TABLE products (id INTEGER PRIMARY KEY, name VARCHAR(200) NOT NULL,
            description TEXT, price NUMERIC(10,2) NOT NULL, category VARCHAR(100), stock INTEGER NOT NULL,
            state VARCHAR(100), seller_id INTEGER NOT NULL, tags_json TEXT, material_text VARCHAR(200))"""))
        conn.execute(text("""INSERT INTO products VALUES
            (1,'Old Vase','d',590,'Pottery',15,'Rajasthan',1,'["#old"]','Natural Clay')"""))

    assert apply_schema_upgrades(engine) == ["products.search_metadata_json"]
    assert "search_metadata_json" in {c["name"] for c in inspect(engine).get_columns("products")}
    for _ in range(3):
        assert apply_schema_upgrades(engine) == []          # repeatable, no error
    with engine.connect() as conn:
        row = conn.execute(text("SELECT id, name, price, stock, tags_json, material_text, search_metadata_json "
                                "FROM products")).one()
    assert (row[0], row[1], row[3], row[4], row[5], row[6]) == (1, "Old Vase", 15, '["#old"]', "Natural Clay", None)


def test_fresh_database_already_has_the_column():
    db = fresh_db()
    assert "search_metadata_json" in {c["name"] for c in inspect(db.get_bind()).get_columns("products")}
    assert apply_schema_upgrades(db.get_bind()) == []


# ------------------------------------------------------------
# 3, 5-9. PERSISTENCE ON CREATE
# ------------------------------------------------------------

def test_3_6_7_8_metadata_and_tags_persist_on_create():
    db = fresh_db()
    owner = make_user(db, "Asha")
    product = create(db, owner, tags=TAGS, search_metadata=JAIPUR)
    metadata, tags = stored(db, product)
    assert metadata == JAIPUR, metadata                       # origin + features survive
    assert tags == TAGS, tags                                 # hashtags/keywords via the existing field
    assert public(db, product.id)["tags"] == TAGS


def test_7_hindi_origin_and_features_survive_unchanged():
    db = fresh_db()
    owner = make_user(db, "Asha")
    product = create(db, owner, search_metadata={"origin": "जयपुर, राजस्थान", "features": ["हाथ से बना"]})
    assert stored(db, product)[0] == {"origin": "जयपुर, राजस्थान", "features": ["हाथ से बना"]}


def test_5_missing_metadata_is_valid():
    db = fresh_db()
    owner = make_user(db, "Asha")
    for fields in ({}, {"search_metadata": None}, {"search_metadata": {}},
                   {"search_metadata": {"origin": "  ", "features": [" ", ""]}}, {"tags": []}, {"tags": None}):
        product = create(db, owner, **fields)
        db.refresh(product)
        assert product.search_metadata_json is None and product.search_metadata is None, fields
        assert public(db, product.id)["name"] == "Beautiful Blue Vase"


def test_9_whitespace_normalized_empties_and_duplicates_removed():
    db = fresh_db()
    owner = make_user(db, "Asha")
    product = create(db, owner,
                     tags=["  #pottery ", "", "#Pottery", "#jaipur", "   ", "#jaipur"],
                     search_metadata={"origin": "  Jaipur,   Rajasthan ",
                                      "features": [" Handmade ", "", "handmade", "Blue   glaze"]})
    metadata, tags = stored(db, product)
    assert tags == ["#pottery", "#jaipur"], tags
    assert metadata == {"origin": "Jaipur, Rajasthan", "features": ["Handmade", "Blue glaze"]}, metadata


def test_10_malformed_optional_metadata_never_blocks_publishing():
    db = fresh_db()
    owner = make_user(db, "Asha")
    for bad in ["not an object", 42, ["list"], {"origin": 123, "features": "a, b,, a"},
                {"features": [1, True, None, {"x": 1}, " ok "]}, {"unexpected": "field"}]:
        product = create(db, owner, search_metadata=bad, tags="#a, #b")   # tags as a string, too
        metadata, tags = stored(db, product)
        assert public(db, product.id)["name"] == "Beautiful Blue Vase", bad
        assert tags == ["#a", "#b"], (bad, tags)
        assert metadata in (None, {"origin": None, "features": ["a", "b"]},
                            {"origin": None, "features": ["1", "ok"]}), (bad, metadata)


def test_stored_metadata_never_contains_unrelated_fields():
    db = fresh_db()
    owner = make_user(db, "Asha")
    product = create(db, owner, search_metadata={**JAIPUR, "unit_cost": 590, "password": "x"})
    assert set(stored(db, product)[0]) == {"origin", "features"}


def test_over_long_values_are_bounded():
    db = fresh_db()
    owner = make_user(db, "Asha")
    product = create(db, owner, tags=[f"#t{i}" for i in range(50)],
                     search_metadata={"origin": "J" * 500, "features": [f"f{i}" for i in range(50)]})
    metadata, tags = stored(db, product)
    assert len(tags) == 20 and len(metadata["features"]) == 20 and len(metadata["origin"]) == 200


# ------------------------------------------------------------
# 4. UPDATE
# ------------------------------------------------------------

def test_4_metadata_and_tags_update():
    db = fresh_db()
    owner = make_user(db, "Asha")
    product = create(db, owner, tags=TAGS, search_metadata=JAIPUR)
    product_routes.update_product(product.id, ProductUpdate(
        search_metadata={"origin": "Sanganer, Jaipur", "features": ["Hand-painted"]}, tags=["#blue"]),
        db=db, current_user=owner)
    assert stored(db, product) == ({"origin": "Sanganer, Jaipur", "features": ["Hand-painted"]}, ["#blue"])
    # Updating other fields leaves them alone.
    product_routes.update_product(product.id, ProductUpdate(price=Decimal("500")), db=db, current_user=owner)
    assert stored(db, product) == ({"origin": "Sanganer, Jaipur", "features": ["Hand-painted"]}, ["#blue"])
    # Explicitly clearing them works.
    product_routes.update_product(product.id, ProductUpdate(search_metadata=None, tags=None),
                                  db=db, current_user=owner)
    assert stored(db, product) == (None, None)


# ------------------------------------------------------------
# 11-12. PRIVACY + BACKWARD COMPATIBILITY
# ------------------------------------------------------------

def test_11_public_response_never_exposes_internal_metadata():
    db = fresh_db()
    owner = make_user(db, "Asha")
    product = create(db, owner, tags=TAGS, search_metadata=JAIPUR)
    for body in [public(db, product.id),
                 *[ProductResponse.model_validate(p).model_dump(mode="json") for p in product_routes.get_products(db=db)]]:
        dumped = json.dumps(body, ensure_ascii=False)
        assert "search_metadata" not in body and "search_metadata_json" not in dumped
        assert "Blue glaze" not in dumped and "Traditional design" not in dumped   # features stay private
        assert set(body) == set(ProductResponse.model_fields)


def test_12_visible_fields_unchanged_and_legacy_products_still_work():
    db = fresh_db()
    owner = make_user(db, "Asha")
    product = create(db, owner, tags=TAGS, search_metadata=JAIPUR)
    body = public(db, product.id)
    assert (body["made_in"], body["seller_location"], body["price"], body["stock"], body["material"]) == \
        ("Jaipur, Rajasthan", "Rajasthan", "450.00", 15, "Natural Clay")   # "Made in" = the real origin
    legacy = make_product(db, owner)                                   # row with no tags/metadata
    legacy_body = public(db, legacy.id)
    assert legacy_body["tags"] == ["#pottery", "#handmade", "#kalasetu"]  # existing default behaviour
    assert legacy.search_metadata is None


def test_corrupt_stored_metadata_reads_as_none():
    db = fresh_db()
    owner = make_user(db, "Asha")
    product = make_product(db, owner)
    for bad in ["{not json", "[1, 2]", '"text"']:
        product.search_metadata_json = bad
        db.commit()
        assert product.search_metadata is None, bad
        assert public(db, product.id)["name"]   # still served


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
