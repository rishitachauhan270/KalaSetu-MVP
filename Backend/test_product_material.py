# ============================================================
# KALASETU - PRODUCT MATERIAL STORAGE / DISPLAY TESTS
# ============================================================
# The stored product material (products.material_text, public `material`)
# that replaced the old category-guessed "Terracotta Clay". Real route
# functions + isolated SQLite databases; never the development database.
#
# Run (from Backend/, or /app inside the backend container):
#     python test_product_material.py
# ============================================================

import json
import os
import tempfile
from decimal import Decimal

from pydantic import ValidationError
from sqlalchemy import create_engine, inspect, text

from app.models import Product
from app.routes import products as product_routes
from app.schema_upgrades import apply_schema_upgrades
from app.schemas import ProductCreate, ProductResponse, ProductUpdate
from test_b2b_api import fresh_db, make_product, make_user


def create(db, owner, **fields):
    values = {"name": "Vase", "price": Decimal("710"), "category": "Pottery", "stock": 15}
    values.update(fields)
    return product_routes.create_product(ProductCreate(**values), db=db, current_user=owner)


def public(db, product_id):
    return ProductResponse.model_validate(product_routes.get_product(product_id, db=db)).model_dump(mode="json")


# ------------------------------------------------------------
# STORAGE + SCHEMAS (G, H, I, J)
# ------------------------------------------------------------

def test_g_h_material_is_stored_on_create():
    db = fresh_db()
    owner = make_user(db, "Asha")
    product = create(db, owner, material="Natural Clay")
    db.refresh(product)
    assert product.material_text == "Natural Clay" and product.material == "Natural Clay"


def test_h_product_create_material_is_optional_and_bounded():
    assert ProductCreate(name="x", price=1).material is None
    assert ProductCreate(name="x", price=1, material="Bamboo").material == "Bamboo"
    try:
        ProductCreate(name="x", price=1, material="x" * 201)
    except ValidationError:
        return
    raise AssertionError("over-long material accepted")


def test_i_product_update_changes_material():
    db = fresh_db()
    owner = make_user(db, "Asha")
    product = create(db, owner, material="Natural Clay")
    product_routes.update_product(product.id, ProductUpdate(material="Wood"), db=db, current_user=owner)
    assert public(db, product.id)["material"] == "Wood"
    product_routes.update_product(product.id, ProductUpdate(material="  "), db=db, current_user=owner)
    assert public(db, product.id)["material"] is None
    # Updating other fields leaves the material alone.
    product_routes.update_product(product.id, ProductUpdate(material="Jute"), db=db, current_user=owner)
    product_routes.update_product(product.id, ProductUpdate(price=Decimal("800")), db=db, current_user=owner)
    assert public(db, product.id)["material"] == "Jute"


def test_j_missing_or_blank_material_is_null_never_terracotta():
    db = fresh_db()
    owner = make_user(db, "Asha")
    for fields in ({}, {"material": None}, {"material": ""}, {"material": "   "}):
        product = create(db, owner, **fields)
        body = public(db, product.id)
        assert body["material"] is None, (fields, body)
        assert "Terracotta" not in json.dumps(body), body


# ------------------------------------------------------------
# PUBLIC API (K, L, M)
# ------------------------------------------------------------

def test_k_customer_api_returns_stored_material():
    db = fresh_db()
    owner = make_user(db, "Asha")
    for material in ["Natural Clay", "Bamboo", "Wood", "Cotton Fabric"]:
        product = create(db, owner, material=material)
        assert public(db, product.id)["material"] == material
    listed = {p.material for p in product_routes.get_products(db=db)}
    assert listed == {"Natural Clay", "Bamboo", "Wood", "Cotton Fabric"}


def test_l_public_api_does_not_expose_internal_field_names():
    db = fresh_db()
    owner = make_user(db, "Asha")
    body = public(db, create(db, owner, material="Natural Clay").id)
    assert "material" in body and "material_text" not in body
    assert set(body) == set(ProductResponse.model_fields)


def test_m_category_no_longer_decides_material():
    db = fresh_db()
    owner = make_user(db, "Asha")
    for category in ["Pottery", "Woodcraft", "Baskets", "Textiles", None]:
        product = make_product(db, owner)  # legacy-style row: no material stored
        product.category = category
        db.commit()
        assert public(db, product.id)["material"] is None, category


# ------------------------------------------------------------
# MIGRATION: existing database gains the column, keeps every row
# ------------------------------------------------------------

def test_schema_upgrade_adds_column_to_existing_table_without_data_loss():
    path = os.path.join(tempfile.mkdtemp(), "legacy.db")
    engine = create_engine(f"sqlite:///{path}")
    with engine.begin() as conn:  # the pre-fix products table, with data
        conn.execute(text("""CREATE TABLE products (id INTEGER PRIMARY KEY, name VARCHAR(200) NOT NULL,
            description TEXT, price NUMERIC(10,2) NOT NULL, category VARCHAR(100), stock INTEGER NOT NULL,
            state VARCHAR(100), seller_id INTEGER NOT NULL, tags_json TEXT)"""))
        conn.execute(text("INSERT INTO products VALUES (1,'Old Vase','d',590,'Pottery',15,'Rajasthan',1,NULL)"))
        conn.execute(text("INSERT INTO products VALUES (2,'Old Stool','d',900,'Woodcraft',8,'Rajasthan',1,NULL)"))

    assert "products.material_text" in apply_schema_upgrades(engine)
    assert "material_text" in {c["name"] for c in inspect(engine).get_columns("products")}
    with engine.connect() as conn:
        rows = conn.execute(text("SELECT id, name, price, stock, material_text FROM products ORDER BY id")).all()
    assert [(r[0], r[1], r[3], r[4]) for r in rows] == [(1, "Old Vase", 15, None), (2, "Old Stool", 8, None)]
    assert apply_schema_upgrades(engine) == []  # idempotent: second start does nothing


def test_schema_upgrade_is_a_no_op_on_a_fresh_database():
    db = fresh_db()  # create_all already includes the column
    assert apply_schema_upgrades(db.get_bind()) == []


# ------------------------------------------------------------
# REGRESSIONS (O, R)
# ------------------------------------------------------------

def test_o_r_publishing_price_and_stock_unchanged():
    db = fresh_db()
    owner = make_user(db, "Asha")
    product = create(db, owner, material="Natural Clay")
    body = public(db, product.id)
    assert (body["price"], body["stock"], body["category"], body["name"]) == ("710.00", 15, "Pottery", "Vase")
    assert body["b2b"] is None
    assert db.query(Product).count() == 1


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
