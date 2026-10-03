# ============================================================
# KALASETU - ORDER RESPONSE: CUSTOMER NAME (artisan "recent orders")
# ============================================================
# The artisan dashboard's recent orders show who placed each order. The
# order response carries it read-only as `customer_name` (from the order's
# existing user relationship) — order creation, stock and totals are
# unchanged. Real route functions + isolated in-memory SQLite; no network.
#
# Run (from Backend/, or /app inside the backend container):
#     python test_order_customer_name.py
# ============================================================

from decimal import Decimal

from app.routes import orders as order_routes
from app.schemas import OrderCreate, OrderResponse
from test_b2b_api import fresh_db, make_product, make_user


def as_json(order):
    return OrderResponse.model_validate(order).model_dump(mode="json")


def test_artisan_sees_each_orders_customer_name():
    db = fresh_db()
    artisan = make_user(db, "Asha")
    customer = make_user(db, "Meera", role="customer")
    product = make_product(db, artisan, price="1290.00", stock=5)

    order_routes.create_order(OrderCreate(product_id=product.id, quantity=2), db=db, current_user=customer)

    received = [as_json(o) for o in order_routes.get_orders(db=db, current_user=artisan)]
    assert len(received) == 1
    order = received[0]
    assert order["customer_name"] == "Meera"
    assert order["product_name"] == "Blue Pottery Mug"
    assert order["quantity"] == 2
    # Unchanged existing behaviour: backend-calculated total, sent as a
    # decimal string, and stock reduced by the order.
    assert Decimal(order["total_price"]) == Decimal("2580.00")
    assert isinstance(order["total_price"], str)
    db.refresh(product)
    assert product.stock == 3


def test_customer_name_is_optional_without_a_user():
    db = fresh_db()
    artisan = make_user(db, "Asha")
    customer = make_user(db, "Meera", role="customer")
    product = make_product(db, artisan)
    created = order_routes.create_order(OrderCreate(product_id=product.id, quantity=1), db=db, current_user=customer)

    created.user = None  # e.g. a deleted account
    assert as_json(created)["customer_name"] is None


if __name__ == "__main__":
    test_artisan_sees_each_orders_customer_name()
    test_customer_name_is_optional_without_a_user()
    print("All order customer-name tests passed.")
