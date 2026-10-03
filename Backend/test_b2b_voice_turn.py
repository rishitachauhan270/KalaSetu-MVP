# ============================================================
# KALASETU - B2B VOICE-TURN API TESTS
# ============================================================
# Runs the REAL POST /api/ai/b2b-voice-turn route function against an
# isolated in-memory SQLite database (fixtures shared with
# test_b2b_api.py). No network, Groq, Bhashini or Flutter.
#
# Run (from Backend/, or /app inside the backend container):
#     python test_b2b_voice_turn.py
# ============================================================

from decimal import Decimal
from unittest.mock import patch

from pydantic import ValidationError

from app.models import ProductB2BListing
from app.routes import b2b as b2b_routes
from app.schemas import B2BVoiceTurnRequest, B2BVoiceTurnResponse
from app.services import b2b_service
from app.services.b2b_service import B2B_QUESTIONS, suggest_bulk_price
from test_b2b_api import expect_http, fresh_db, make_product, make_user

Q_QTY = B2B_QUESTIONS["available_qty"]
Q_DAYS = B2B_QUESTIONS["production_days"]
Q_MOQ = B2B_QUESTIONS["min_order_qty"]


def setup():
    db = fresh_db()
    owner = make_user(db, "Asha")
    other = make_user(db, "Ravi")
    product = make_product(db, owner, price="300.00", stock=15)
    return db, owner, other, product


def turn(db, user, **request):
    response = b2b_routes.b2b_voice_turn(B2BVoiceTurnRequest(**request), db=db, current_user=user)
    assert isinstance(response, B2BVoiceTurnResponse)
    return response


def echo(prev):
    """What the Flutter client sends back on the next turn."""
    return {
        "expecting_field": prev.expecting_field,
        "known_available_qty": prev.available_qty,
        "known_production_days": prev.production_days,
        "known_min_order_qty": prev.min_order_qty,
    }


# ------------------------------------------------------------
# SUCCESSFUL FLOW
# ------------------------------------------------------------

def test_start_turn_returns_first_question():
    db, owner, _, _ = setup()
    r = turn(db, owner)
    assert (r.status, r.expecting_field, r.follow_up_question, r.parsed_ok) == \
        ("needs_more_info", "available_qty", Q_QTY, None)


def test_three_turn_flow():
    db, owner, _, _ = setup()
    price = {"retail_price": "300", "unit_cost": "200"}

    t1 = turn(db, owner, answer="दो सौ पीस", expecting_field="available_qty", **price)
    assert (t1.status, t1.parsed_ok, t1.validation_ok, t1.available_qty) == ("needs_more_info", True, True, 200)
    assert (t1.expecting_field, t1.needs_more_info, t1.follow_up_question) == ("production_days", True, Q_DAYS)
    assert t1.bulk_price is None  # not complete yet

    t2 = turn(db, owner, answer="पंद्रह दिन", **echo(t1), **price)
    assert (t2.available_qty, t2.production_days, t2.min_order_qty) == (200, 15, None)
    assert (t2.expecting_field, t2.needs_more_info, t2.follow_up_question) == ("min_order_qty", True, Q_MOQ)

    t3 = turn(db, owner, answer="पच्चीस पीस", **echo(t2), **price)
    assert (t3.status, t3.available_qty, t3.production_days, t3.min_order_qty) == ("complete", 200, 15, 25)
    assert (t3.expecting_field, t3.needs_more_info, t3.follow_up_question) == (None, False, None)
    assert (t3.bulk_price, t3.price_floor, t3.price_ceiling, t3.price_source) == \
        (Decimal("270"), Decimal("200"), Decimal("300"), "client_preview")


# ------------------------------------------------------------
# INVALID ANSWERS
# ------------------------------------------------------------

def test_unparseable_answer_repeats_question():
    db, owner, _, _ = setup()
    r = turn(db, owner, answer="मुझे नहीं पता", expecting_field="available_qty")
    assert (r.status, r.parsed_ok, r.needs_more_info, r.expecting_field, r.follow_up_question) == \
        ("parse_failed", False, True, "available_qty", Q_QTY)
    assert r.error == "no_number" and r.error_message


def test_conflicting_numbers_rejected():
    db, owner, _, _ = setup()
    r = turn(db, owner, answer="पच्चीस या पचास पीस", expecting_field="available_qty")
    assert (r.status, r.parsed_ok, r.needs_more_info, r.expecting_field, r.available_qty) == \
        ("parse_failed", False, True, "available_qty", None)
    assert r.error == "conflicting_numbers"


def test_moq_above_available_fails_validation():
    db, owner, _, _ = setup()
    r = turn(db, owner, answer="पचास पीस", expecting_field="min_order_qty",
             known_available_qty=20, known_production_days=15)
    assert (r.status, r.parsed_ok, r.validation_ok, r.needs_more_info, r.expecting_field) == \
        ("validation_failed", True, False, True, "min_order_qty")
    assert (r.error, r.min_order_qty, r.parsed_value, r.follow_up_question) == \
        ("min_order_qty_exceeds_available", None, 50, Q_MOQ)
    assert r.error_message


# ------------------------------------------------------------
# STATE PRESERVATION
# ------------------------------------------------------------

def test_failed_turn_keeps_known_state():
    db, owner, _, _ = setup()
    r = turn(db, owner, answer="पता नहीं", expecting_field="production_days", known_available_qty=200)
    assert (r.available_qty, r.production_days, r.min_order_qty) == (200, None, None)
    assert (r.expecting_field, r.needs_more_info, r.follow_up_question) == ("production_days", True, Q_DAYS)

    r = turn(db, owner, answer="शून्य", expecting_field="min_order_qty",
             known_available_qty=200, known_production_days=15)
    assert (r.status, r.available_qty, r.production_days, r.min_order_qty) == ("validation_failed", 200, 15, None)


def test_endpoint_is_stateless_and_writes_nothing():
    db, owner, _, product = setup()
    turn(db, owner, product_id=product.id, answer="पच्चीस", expecting_field="min_order_qty",
         known_available_qty=200, known_production_days=15, unit_cost="200")
    db.refresh(product)
    assert db.query(ProductB2BListing).count() == 0
    assert (product.stock, product.price) == (15, Decimal("300.00"))


# ------------------------------------------------------------
# PRICE
# ------------------------------------------------------------

def complete_turn(db, owner, **price):
    return turn(db, owner, answer="पच्चीस", expecting_field="min_order_qty",
                known_available_qty=200, known_production_days=15, **price)


def test_bulk_price_is_the_stage1_calculation():
    db, owner, _, _ = setup()
    r = complete_turn(db, owner, retail_price="300", unit_cost="200")
    assert Decimal("200") <= r.bulk_price <= Decimal("300")
    assert r.bulk_price == suggest_bulk_price(Decimal("300"), Decimal("200")).bulk_price


def test_unknown_cost_invents_nothing():
    db, owner, _, _ = setup()
    r = complete_turn(db, owner, retail_price="300")
    assert (r.bulk_price, r.price_floor, r.price_ceiling, r.unit_cost_known) == \
        (Decimal("300"), None, Decimal("300"), False)
    assert "unit_cost_unknown_no_discount" in r.price_warnings


def test_no_retail_price_means_no_bulk_price():
    db, owner, _, _ = setup()
    r = complete_turn(db, owner, unit_cost="200")
    assert (r.status, r.bulk_price, r.price_source) == ("complete", None, None)


def test_product_id_uses_database_price_not_client_price():
    db, owner, _, product = setup()
    r = complete_turn(db, owner, product_id=product.id, retail_price="5000", unit_cost="200")
    assert (r.price_ceiling, r.bulk_price, r.price_source) == (Decimal("300.00"), Decimal("270"), "product")
    assert "client_retail_price_ignored" in r.price_warnings


def test_cost_above_retail_gives_no_suggestion():
    db, owner, _, product = setup()
    r = complete_turn(db, owner, product_id=product.id, unit_cost="400")
    assert (r.bulk_price, r.price_error, r.price_source) == (None, "retail_below_unit_cost", None)


def test_suggestion_is_dropped_if_it_would_fail_listing_validation():
    # Defence in depth: even a (hypothetically) broken suggestion is never offered.
    db, owner, _, _ = setup()
    broken = b2b_service.BulkPriceResult(ok=True, bulk_price=Decimal("999"), price_ceiling=Decimal("300"),
                                         price_floor=Decimal("200"), unit_cost_known=True)
    with patch.object(b2b_service, "suggest_bulk_price", return_value=broken):
        r = complete_turn(db, owner, retail_price="300", unit_cost="200")
    assert (r.bulk_price, r.price_error) == (None, "suggestion_failed_listing_validation")


# ------------------------------------------------------------
# AUTHORIZATION
# ------------------------------------------------------------

def test_owner_with_product_succeeds():
    db, owner, _, product = setup()
    r = turn(db, owner, product_id=product.id, answer="दो सौ", expecting_field="available_qty")
    assert (r.available_qty, r.expecting_field) == (200, "production_days")


def test_non_owner_and_missing_product_rejected():
    db, owner, other, product = setup()
    expect_http(403, turn, db, other, product_id=product.id, answer="दो सौ", expecting_field="available_qty")
    expect_http(404, turn, db, owner, product_id=9999, answer="दो सौ", expecting_field="available_qty")


# ------------------------------------------------------------
# REQUEST SCHEMA
# ------------------------------------------------------------

def test_malformed_requests_rejected_by_schema():
    bad_requests = [
        {"expecting_field": "bulk_price"},       # not a B2B question field
        {"answer": "x" * 501},                    # one turn, not a transcript dump
        {"known_available_qty": True},            # strict integers
        {"known_available_qty": 2.5},
        {"retail_price": "300.555"},              # money precision
        {"voice_transcript": "दो सौ"},            # unknown field (extra="forbid")
    ]
    for bad in bad_requests:
        try:
            B2BVoiceTurnRequest(**bad)
        except ValidationError:
            continue
        raise AssertionError(f"accepted {bad}")


def test_response_serializes_status_and_question():
    db, owner, _, _ = setup()
    payload = turn(db, owner, answer="दो सौ पीस", expecting_field="available_qty").model_dump(mode="json")
    assert payload["status"] == "needs_more_info" and payload["follow_up_question"] == Q_DAYS
    assert payload["available_qty"] == 200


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
