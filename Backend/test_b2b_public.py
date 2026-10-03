# ============================================================
# KALASETU - CUSTOMER-FACING (PUBLIC) B2B DISPLAY TESTS
# ============================================================
# The optional `b2b` object on the existing public product responses
# (GET /api/products/ and GET /api/products/{id}). Real route functions,
# isolated in-memory SQLite (fixtures shared with test_b2b_api.py).
#
# Run (from Backend/, or /app inside the backend container):
#     python test_b2b_public.py
# ============================================================

import json
from decimal import Decimal

from app.models import ProductB2BListing
from app.routes import b2b as b2b_routes
from app.routes import products as product_routes
from app.schemas import B2BListingCreate, B2BListingUpdate, ProductResponse, ProductUpdate
from test_b2b_api import fresh_db, make_product, make_user

PUBLIC_B2B_KEYS = {"is_active", "available_qty", "min_order_qty", "production_days", "bulk_price"}


def setup(price="300.00"):
    db = fresh_db()
    owner = make_user(db, "Asha")
    product = make_product(db, owner, price=price, stock=15)
    return db, owner, product


def add_listing(db, owner, product, **over):
    values = {"available_qty": 200, "min_order_qty": 25, "production_days": 15,
              "bulk_price": "250", "unit_cost_snapshot": "200"}
    values.update(over)
    return b2b_routes.create_b2b_listing(product.id, B2BListingCreate(**values), db=db, current_user=owner)


def public_detail(db, product):
    """Exactly what the customer's app receives as JSON."""
    return ProductResponse.model_validate(product_routes.get_product(product.id, db=db)).model_dump(mode="json")


def public_list(db):
    return [ProductResponse.model_validate(p).model_dump(mode="json") for p in product_routes.get_products(db=db)]


def test_case_a_no_listing_gives_null_b2b():
    db, owner, product = setup()
    body = public_detail(db, product)
    assert body["b2b"] is None
    assert (body["price"], body["stock"]) == ("300.00", 15)


def test_case_b_active_listing_is_public_without_unit_cost():
    db, owner, product = setup()
    add_listing(db, owner, product)
    body = public_detail(db, product)
    assert body["b2b"] == {"is_active": True, "available_qty": 200, "min_order_qty": 25,
                           "production_days": 15, "bulk_price": "250.00"}, body["b2b"]
    assert set(body["b2b"]) == PUBLIC_B2B_KEYS
    text = json.dumps(body)
    for private in ("unit_cost", "unit_cost_snapshot", "200.00", "created_at", "updated_at"):
        assert private not in text, private


def test_screenshot_values_are_persisted_and_returned_in_list_and_detail():
    # The values of the working product in the screenshot (product 42) and
    # of a product created through the current voice B2B flow.
    db, owner, product = setup(price="1180.00")
    add_listing(db, owner, product, available_qty=200, min_order_qty=15, production_days=15,
                bulk_price="1180", unit_cost_snapshot=None)
    stored = db.query(ProductB2BListing).filter_by(product_id=product.id).one()
    assert (stored.is_active, stored.available_qty, stored.min_order_qty, stored.production_days,
            stored.bulk_price) == (True, 200, 15, 15, Decimal("1180.00"))
    expected = {"is_active": True, "available_qty": 200, "min_order_qty": 15,
                "production_days": 15, "bulk_price": "1180.00"}
    assert public_detail(db, product)["b2b"] == expected
    assert [p["b2b"] for p in public_list(db) if p["id"] == product.id] == [expected]


def test_case_c_inactive_listing_is_hidden():
    db, owner, product = setup()
    add_listing(db, owner, product)
    b2b_routes.update_b2b_listing(product.id, B2BListingUpdate(is_active=False), db=db, current_user=owner)
    assert public_detail(db, product)["b2b"] is None
    assert db.query(ProductB2BListing).count() == 1  # still stored, just not public
    b2b_routes.update_b2b_listing(product.id, B2BListingUpdate(is_active=True), db=db, current_user=owner)
    assert public_detail(db, product)["b2b"]["min_order_qty"] == 25


def test_case_d_and_e_retail_price_and_stock_unchanged():
    db, owner, product = setup()
    add_listing(db, owner, product)
    body = public_detail(db, product)
    assert body["price"] == "300.00"                 # retail price, not the bulk price
    assert body["stock"] == 15                        # retail stock, not available_qty
    assert body["b2b"]["available_qty"] == 200


def test_bulk_price_above_current_retail_is_never_shown():
    # Product.price edited below the stored bulk price after listing creation.
    db, owner, product = setup()
    add_listing(db, owner, product, bulk_price="280")
    product_routes.update_product(product.id, ProductUpdate(price=Decimal("260")), db=db, current_user=owner)
    assert public_detail(db, product)["b2b"] is None
    product_routes.update_product(product.id, ProductUpdate(price=Decimal("300")), db=db, current_user=owner)
    assert public_detail(db, product)["b2b"]["bulk_price"] == "280.00"


def test_list_and_detail_are_consistent():
    db, owner, product = setup()
    plain = make_product(db, owner, price="150.00")
    add_listing(db, owner, product)
    by_id = {p["id"]: p for p in public_list(db)}
    assert by_id[product.id]["b2b"] == public_detail(db, product)["b2b"]
    assert by_id[plain.id]["b2b"] is None
    assert "unit_cost" not in json.dumps(list(by_id.values()))


def test_create_and_update_product_responses_still_valid():
    db = fresh_db()
    owner = make_user(db, "Asha")
    from app.schemas import ProductCreate
    created = ProductResponse.model_validate(product_routes.create_product(
        ProductCreate(name="Vase", price=Decimal("499"), stock=15), db=db, current_user=owner)).model_dump(mode="json")
    assert created["b2b"] is None and created["stock"] == 15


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
