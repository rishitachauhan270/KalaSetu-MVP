# ============================================================
# KALASETU - B2B LISTING MODEL + CRUD TESTS
# ============================================================
# Runs the REAL route functions (routes/b2b.py, and the existing
# products/orders routes for regression) against an isolated in-memory
# SQLite database — never the development PostgreSQL database. No
# network, Groq, Bhashini, Flutter or image processing.
#
# Run (from Backend/, or /app inside the backend container):
#     python test_b2b_api.py
# ============================================================

from decimal import Decimal

from fastapi import HTTPException
from pydantic import ValidationError
from sqlalchemy import create_engine, inspect
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from app.database import Base
from app.models import Order, Product, ProductB2BListing, User
from app.routes import b2b as b2b_routes
from app.routes import orders as order_routes
from app.routes import products as product_routes
from app.schemas import (
    B2BListingCreate,
    B2BListingResponse,
    B2BListingUpdate,
    OrderCreate,
    ProductCreate,
    ProductResponse,
    ProductUpdate,
)
from app.services import search_index_service


# Product create/update index the product for semantic search. Every suite
# using these fixtures stays OFFLINE whatever GEMINI_API_KEY is set to:
# request-time indexing fails safely (product saved, no index row), exactly
# like a Gemini outage. Tests of indexing itself install their own fake.
def offline_embed(texts):
    raise search_index_service.EmbeddingError("tests run offline")


search_index_service.embed_texts_inline = offline_embed

# The products table's columns — B2B must never add one. (material_text and
# search_metadata_json are the material and search-metadata changes, not
# B2B or stock columns.)
ORIGINAL_PRODUCT_COLUMNS = {"id", "name", "description", "price", "category", "stock", "state", "seller_id",
                            "tags_json", "material_text", "search_metadata_json"}


# ------------------------------------------------------------
# FIXTURES
# ------------------------------------------------------------

def fresh_db():
    engine = create_engine(
        "sqlite://", connect_args={"check_same_thread": False}, poolclass=StaticPool
    )
    Base.metadata.create_all(bind=engine)
    return sessionmaker(bind=engine, autocommit=False, autoflush=False)()


def make_user(db, name, role="artisan"):
    user = User(name=name, email=f"{name.lower()}@test.local", role=role)
    db.add(user)
    db.commit()
    db.refresh(user)
    return user


def make_product(db, owner, price="300.00", stock=15):
    product = Product(name="Blue Pottery Mug", price=Decimal(price), stock=stock,
                      category="Pottery", seller_id=owner.id)
    db.add(product)
    db.commit()
    db.refresh(product)
    return product


def setup():
    db = fresh_db()
    owner = make_user(db, "Asha")
    other = make_user(db, "Ravi")
    product = make_product(db, owner)
    return db, owner, other, product


def body(**over):
    values = {"available_qty": 200, "min_order_qty": 25, "production_days": 15,
              "bulk_price": "250", "unit_cost_snapshot": "200"}
    values.update(over)
    return B2BListingCreate(**values)


def create(db, product, user, **over):
    return b2b_routes.create_b2b_listing(product.id, body(**over), db=db, current_user=user)


def update(db, product, user, **fields):
    return b2b_routes.update_b2b_listing(product.id, B2BListingUpdate(**fields), db=db, current_user=user)


def expect_http(status, fn, *args, **kwargs):
    try:
        fn(*args, **kwargs)
    except HTTPException as e:
        assert e.status_code == status, (e.status_code, e.detail)
        return e.detail
    raise AssertionError(f"expected HTTP {status}, call succeeded")


def error_fields(detail):
    return {(e["field"], e["error"]) for e in detail["errors"]}


def rejected(db, product, user, **over):
    detail = expect_http(400, create, db, product, user, **over)
    assert db.query(ProductB2BListing).count() == 0
    return error_fields(detail)


# ------------------------------------------------------------
# MODEL
# ------------------------------------------------------------

def test_table_created_with_expected_columns():
    db = fresh_db()
    columns = {c["name"] for c in inspect(db.get_bind()).get_columns("product_b2b_listings")}
    assert columns == {"id", "product_id", "is_active", "available_qty", "min_order_qty",
                       "production_days", "bulk_price", "unit_cost_snapshot",
                       "created_at", "updated_at"}, columns


def test_product_table_unchanged_and_no_second_product_table():
    assert {c.name for c in Product.__table__.columns} == ORIGINAL_PRODUCT_COLUMNS
    product_like = [t for t in Base.metadata.tables if "product" in t]
    # product_search_index is the semantic-search index (not a product copy).
    assert sorted(product_like) == ["product_b2b_listings", "product_media", "product_search_index",
                                    "products"], product_like


def test_product_id_is_unique():
    db, owner, _, product = setup()
    for _ in range(2):
        db.add(ProductB2BListing(product_id=product.id, available_qty=200, min_order_qty=25,
                                 production_days=15, bulk_price=Decimal("250")))
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        return
    raise AssertionError("duplicate product_id was accepted")


def test_relationship_and_available_qty_storage():
    db, owner, _, product = setup()
    create(db, product, owner)
    db.refresh(product)
    listing = product.b2b_listing
    assert listing is not None and listing.product is product
    assert listing.available_qty == 200          # stored on the listing...
    assert product.stock == 15                   # ...never on Product.stock
    assert not hasattr(product, "available_qty")


def test_is_active_defaults_true_and_timestamps_set():
    db, owner, _, product = setup()
    listing = create(db, product, owner)
    assert listing.is_active is True
    assert listing.created_at is not None and listing.updated_at is not None


# ------------------------------------------------------------
# CREATE
# ------------------------------------------------------------

def test_valid_create_succeeds():
    db, owner, _, product = setup()
    listing = create(db, product, owner)
    response = B2BListingResponse.model_validate(listing)
    assert (response.product_id, response.available_qty, response.min_order_qty,
            response.production_days, response.bulk_price, response.unit_cost_snapshot) == \
        (product.id, 200, 25, 15, Decimal("250.00"), Decimal("200.00"))


def test_create_product_not_found():
    db, owner, _, _ = setup()
    expect_http(404, b2b_routes.create_b2b_listing, 9999, body(), db=db, current_user=owner)


def test_create_by_non_owner_forbidden():
    db, _, other, product = setup()
    expect_http(403, create, db, product, other)
    assert db.query(ProductB2BListing).count() == 0


def test_duplicate_create_conflict():
    db, owner, _, product = setup()
    create(db, product, owner)
    expect_http(409, create, db, product, owner, bulk_price="260")
    assert db.query(ProductB2BListing).count() == 1


def test_request_body_cannot_carry_product_id():
    for extra in ({"product_id": 2}, {"id": 5}, {"is_active": False}):
        try:
            B2BListingCreate(available_qty=200, min_order_qty=25, production_days=15,
                             bulk_price="250", **extra)
        except ValidationError:
            continue
        raise AssertionError(f"accepted extra field {extra}")


def test_non_integer_counts_rejected_by_schema():
    for bad in ({"available_qty": 2.5}, {"available_qty": True}, {"production_days": "15"},
                {"bulk_price": "250.555"}):
        values = {"available_qty": 200, "min_order_qty": 25, "production_days": 15, "bulk_price": "250"}
        values.update(bad)
        try:
            B2BListingCreate(**values)
        except ValidationError:
            continue
        raise AssertionError(f"accepted {bad}")


# ------------------------------------------------------------
# VALIDATION
# ------------------------------------------------------------

def test_available_qty_zero_and_negative_rejected():
    db, owner, _, product = setup()
    assert ("available_qty", "zero") in rejected(db, product, owner, available_qty=0)
    assert ("available_qty", "negative") in rejected(db, product, owner, available_qty=-5)


def test_available_qty_one_rejected_by_moq_relationship():
    db, owner, _, product = setup()
    errors = rejected(db, product, owner, available_qty=1, min_order_qty=2)
    assert ("min_order_qty", "min_order_qty_exceeds_available") in errors, errors


def test_moq_rules():
    db, owner, _, product = setup()
    assert ("min_order_qty", "min_order_qty_below_minimum") in rejected(db, product, owner, min_order_qty=1)
    assert ("min_order_qty", "min_order_qty_exceeds_available") in \
        rejected(db, product, owner, available_qty=20, min_order_qty=25)


def test_production_days_zero_and_negative_rejected():
    db, owner, _, product = setup()
    assert ("production_days", "zero") in rejected(db, product, owner, production_days=0)
    assert ("production_days", "negative") in rejected(db, product, owner, production_days=-3)


def test_bulk_price_zero_and_negative_rejected():
    db, owner, _, product = setup()
    assert ("bulk_price", "invalid_bulk_price") in rejected(db, product, owner, bulk_price="0", unit_cost_snapshot=None)
    assert ("bulk_price", "invalid_bulk_price") in rejected(db, product, owner, bulk_price="-10", unit_cost_snapshot=None)


def test_negative_unit_cost_rejected():
    db, owner, _, product = setup()
    assert ("unit_cost_snapshot", "invalid_unit_cost") in rejected(db, product, owner, unit_cost_snapshot="-1")


def test_all_errors_reported_together():
    db, owner, _, product = setup()
    errors = rejected(db, product, owner, available_qty=0, production_days=0, bulk_price="999")
    assert {f for f, _ in errors} >= {"available_qty", "production_days", "bulk_price"}, errors


# ------------------------------------------------------------
# PRICE SAFETY (Product.price 300, unit cost 200)
# ------------------------------------------------------------

def test_price_within_cost_and_retail_accepted():
    for price in ("250", "200", "300"):
        db, owner, _, product = setup()
        assert create(db, product, owner, bulk_price=price).bulk_price == Decimal(price)


def test_price_outside_cost_or_retail_rejected():
    db, owner, _, product = setup()
    assert ("bulk_price", "bulk_price_below_unit_cost") in rejected(db, product, owner, bulk_price="199")
    assert ("bulk_price", "bulk_price_below_unit_cost") in rejected(db, product, owner, bulk_price="100")
    assert ("bulk_price", "bulk_price_above_retail") in rejected(db, product, owner, bulk_price="301")
    assert ("bulk_price", "bulk_price_above_retail") in rejected(db, product, owner, bulk_price="350")


def test_unknown_cost():
    for price in ("250", "300"):
        db, owner, _, product = setup()
        listing = create(db, product, owner, bulk_price=price, unit_cost_snapshot=None)
        assert listing.bulk_price == Decimal(price) and listing.unit_cost_snapshot is None
    db, owner, _, product = setup()
    assert ("bulk_price", "bulk_price_above_retail") in \
        rejected(db, product, owner, bulk_price="301", unit_cost_snapshot=None)


def test_supplied_bulk_price_is_stored_exactly_not_recalculated():
    # 250 is not the 10% suggestion (270); it must be kept as supplied.
    db, owner, _, product = setup()
    assert create(db, product, owner, bulk_price="251.50").bulk_price == Decimal("251.50")


# ------------------------------------------------------------
# UPDATE
# ------------------------------------------------------------

def test_valid_update_succeeds():
    db, owner, _, product = setup()
    listing = create(db, product, owner)
    created_at, first_updated = listing.created_at, listing.updated_at
    updated = update(db, product, owner, production_days=20, bulk_price="260")
    assert (updated.production_days, updated.bulk_price, updated.available_qty) == (20, Decimal("260.00"), 200)
    assert updated.created_at == created_at and updated.updated_at >= first_updated


def test_invalid_update_rejected_and_unchanged():
    db, owner, _, product = setup()
    create(db, product, owner)
    detail = expect_http(400, update, db, product, owner, min_order_qty=500)
    assert ("min_order_qty", "min_order_qty_exceeds_available") in error_fields(detail)
    db.expire_all()
    assert db.query(ProductB2BListing).one().min_order_qty == 25


def test_null_for_required_field_rejected():
    db, owner, _, product = setup()
    create(db, product, owner)
    expect_http(400, update, db, product, owner, bulk_price=None)


def test_unit_cost_can_be_cleared_to_unknown():
    db, owner, _, product = setup()
    create(db, product, owner)
    assert update(db, product, owner, unit_cost_snapshot=None).unit_cost_snapshot is None


def test_non_owner_update_forbidden():
    db, owner, other, product = setup()
    create(db, product, owner)
    expect_http(403, update, db, product, other, bulk_price="260")
    expect_http(403, update, db, product, other, is_active=False)


def test_update_missing_listing_404():
    db, owner, _, product = setup()
    expect_http(404, update, db, product, owner, bulk_price="260")
    expect_http(404, b2b_routes.update_b2b_listing, 9999, B2BListingUpdate(bulk_price="260"),
                db=db, current_user=owner)


def test_update_rechecks_current_product_price():
    db, owner, _, product = setup()
    create(db, product, owner, bulk_price="280")
    # Existing product price edit endpoint lowers retail below the bulk price.
    product_routes.update_product(product.id, ProductUpdate(price=Decimal("260")), db=db, current_user=owner)
    detail = expect_http(400, update, db, product, owner, production_days=20)
    assert ("bulk_price", "bulk_price_above_retail") in error_fields(detail)
    assert update(db, product, owner, bulk_price="255").bulk_price == Decimal("255.00")


def test_update_cannot_change_product_id():
    try:
        B2BListingUpdate(product_id=2)
    except ValidationError:
        return
    raise AssertionError("update accepted product_id")


# ------------------------------------------------------------
# DEACTIVATION / REACTIVATION
# ------------------------------------------------------------

def test_deactivate_keeps_row_and_stock():
    db, owner, _, product = setup()
    create(db, product, owner)
    listing = update(db, product, owner, is_active=False)
    assert listing.is_active is False
    assert db.query(ProductB2BListing).count() == 1
    db.refresh(product)
    assert product.stock == 15 and product.price == Decimal("300.00")
    assert b2b_routes.get_b2b_listing(product.id, db=db, current_user=owner).is_active is False


def test_reactivate_works_and_revalidates():
    db, owner, _, product = setup()
    create(db, product, owner, bulk_price="280")
    update(db, product, owner, is_active=False)
    assert update(db, product, owner, is_active=True).is_active is True
    # Deactivation is never blocked, but reactivating an invalid listing is.
    product_routes.update_product(product.id, ProductUpdate(price=Decimal("260")), db=db, current_user=owner)
    assert update(db, product, owner, is_active=False).is_active is False
    expect_http(400, update, db, product, owner, is_active=True)
    db.refresh(product)
    assert product.stock == 15


# ------------------------------------------------------------
# GET + DATA EXPOSURE
# ------------------------------------------------------------

def test_get_owner_only():
    db, owner, other, product = setup()
    expect_http(404, b2b_routes.get_b2b_listing, product.id, db=db, current_user=owner)
    create(db, product, owner)
    listing = B2BListingResponse.model_validate(
        b2b_routes.get_b2b_listing(product.id, db=db, current_user=owner))
    assert listing.unit_cost_snapshot == Decimal("200.00")
    expect_http(403, b2b_routes.get_b2b_listing, product.id, db=db, current_user=other)
    expect_http(404, b2b_routes.get_b2b_listing, 9999, db=db, current_user=owner)


def test_public_product_responses_never_expose_unit_cost():
    # Stage 6 adds a public `b2b` object; it must never carry internal data.
    db, owner, _, product = setup()
    create(db, product, owner)
    one = ProductResponse.model_validate(product_routes.get_product(product.id, db=db)).model_dump()
    everything = [ProductResponse.model_validate(p).model_dump() for p in product_routes.get_products(db=db)]
    for payload in [one, *everything]:
        assert "unit_cost" not in str(payload), payload
        assert set(payload) == set(ProductResponse.model_fields)
        assert set(payload["b2b"]) == {"is_active", "available_qty", "min_order_qty",
                                       "production_days", "bulk_price"}, payload


# ------------------------------------------------------------
# REGRESSION: existing products / orders / stock unchanged
# ------------------------------------------------------------

def test_existing_product_create_and_retrieval_unchanged():
    db = fresh_db()
    owner = make_user(db, "Asha")
    created = product_routes.create_product(
        ProductCreate(name="Vase", price=Decimal("499"), category="Pottery", stock=15), db=db, current_user=owner)
    assert (created.price, created.stock, created.b2b_listing) == (Decimal("499.00"), 15, None)
    fetched = ProductResponse.model_validate(product_routes.get_product(created.id, db=db))
    assert (fetched.price, fetched.stock) == (Decimal("499.00"), 15)


def test_retail_order_uses_product_price_and_decrements_stock_even_with_b2b():
    db, owner, _, product = setup()
    customer = make_user(db, "Meera", role="customer")
    create(db, product, owner, bulk_price="250")
    order = order_routes.create_order(OrderCreate(product_id=product.id, quantity=3), db=db, current_user=customer)
    db.refresh(product)
    assert order.total_price == Decimal("900.00")   # 3 x Product.price, never bulk_price
    assert product.stock == 12                      # retail stock only
    assert product.b2b_listing.available_qty == 200  # B2B supply untouched
    expect_http(400, order_routes.create_order, OrderCreate(product_id=product.id, quantity=13),
                db=db, current_user=customer)       # stock check unchanged (not 200)


# ------------------------------------------------------------
# STAGE 5: PUBLISH SEQUENCE (product first, then its B2B listing)
# ------------------------------------------------------------

def publish_product(db, owner):
    """What the app's existing publish does: stock is always sent as 15."""
    return product_routes.create_product(
        ProductCreate(name="Blue Vase", price=Decimal("300"), category="Pottery", stock=15),
        db=db, current_user=owner)


def test_publish_b2b_off_creates_no_listing():
    db = fresh_db()
    owner = make_user(db, "Asha")
    product = publish_product(db, owner)
    assert db.query(Product).count() == 1 and db.query(ProductB2BListing).count() == 0
    assert (product.stock, product.price) == (15, Decimal("300.00"))


def test_publish_b2b_on_persists_listing_and_keeps_retail_stock():
    db = fresh_db()
    owner = make_user(db, "Asha")
    product = publish_product(db, owner)
    listing = b2b_routes.create_b2b_listing(
        product.id, body(available_qty=200, production_days=15, min_order_qty=25,
                         bulk_price="270.00", unit_cost_snapshot="200.00"),
        db=db, current_user=owner)
    db.refresh(product)
    assert db.query(Product).count() == 1
    assert (listing.product_id, listing.available_qty, listing.production_days, listing.min_order_qty,
            listing.bulk_price, listing.unit_cost_snapshot, listing.is_active) == \
        (product.id, 200, 15, 25, Decimal("270.00"), Decimal("200.00"), True)
    assert product.stock == 15  # never replaced by available_qty (200)


def test_publish_b2b_failure_then_retry_never_duplicates_product():
    db = fresh_db()
    owner = make_user(db, "Asha")
    product = publish_product(db, owner)
    # First B2B attempt rejected (e.g. stale bulk price above Product.price)...
    expect_http(400, b2b_routes.create_b2b_listing, product.id, body(bulk_price="350"),
                db=db, current_user=owner)
    assert db.query(Product).count() == 1 and db.query(ProductB2BListing).count() == 0
    # ...retry for the SAME product id succeeds; still one product.
    b2b_routes.create_b2b_listing(product.id, body(bulk_price="250"), db=db, current_user=owner)
    # A repeated retry after success is a 409, never a second listing/product.
    expect_http(409, b2b_routes.create_b2b_listing, product.id, body(bulk_price="250"),
                db=db, current_user=owner)
    assert db.query(Product).count() == 1 and db.query(ProductB2BListing).count() == 1
    db.refresh(product)
    assert product.stock == 15


def test_existing_product_delete_still_works_with_listing():
    db, owner, _, product = setup()
    create(db, product, owner)
    product_routes.delete_product(product.id, db=db, current_user=owner)
    assert db.query(Product).count() == 0 and db.query(ProductB2BListing).count() == 0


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
