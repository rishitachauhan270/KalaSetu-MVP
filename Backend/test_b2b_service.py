# ============================================================
# KALASETU - B2B DETERMINISTIC CORE TESTS
# ============================================================
# Covers app/services/b2b_service.py only: Hindi number parsing, the
# available_qty -> production_days -> min_order_qty state machine,
# validation, and bulk-price calculation. No network, database or LLM.
#
# Run (from Backend/, or /app inside the backend container):
#     python test_b2b_service.py
# ============================================================

import ast
import os
from decimal import Decimal
from pathlib import Path
from unittest.mock import patch

from app.services import b2b_service as b2b
from app.services.b2b_service import (
    parse_hindi_number,
    process_b2b_turn,
    suggest_bulk_price,
    validate_available_qty,
    validate_bulk_price,
    validate_min_order_qty,
    validate_production_days,
)

Q_QTY = b2b.B2B_QUESTIONS["available_qty"]
Q_DAYS = b2b.B2B_QUESTIONS["production_days"]
Q_MOQ = b2b.B2B_QUESTIONS["min_order_qty"]


def value_of(text):
    result = parse_hindi_number(text)
    assert result.parsed_ok, (text, result)
    return result.value


def parse_error(text):
    result = parse_hindi_number(text)
    assert not result.parsed_ok, (text, result)
    return result.error


# ------------------------------------------------------------
# NUMBER PARSING
# ------------------------------------------------------------

def test_arabic_numerals():
    assert value_of("25") == 25
    assert value_of("200") == 200
    assert value_of("15") == 15
    assert value_of("25 पीस") == 25
    assert value_of("1,000 पीस") == 1000


def test_hindi_digits():
    assert value_of("२५") == 25
    assert value_of("२००") == 200
    assert value_of("१५ दिन") == 15


def test_hindi_words_required_examples():
    assert value_of("पच्चीस") == 25
    assert value_of("दो सौ") == 200
    assert value_of("पंद्रह") == 15
    assert value_of("पच्चीस पीस") == 25
    assert value_of("दो सौ पीस") == 200
    assert value_of("पंद्रह दिन") == 15


def test_zero():
    assert value_of("शून्य") == 0
    assert value_of("0") == 0


def test_basic_words_and_spelling_variants():
    expected = {
        "एक": 1, "दो": 2, "तीन": 3, "चार": 4, "पाँच": 5, "पांच": 5,
        "छह": 6, "छः": 6, "छ:": 6, "छह्": 6, "सात": 7, "आठ": 8, "नौ": 9, "दस": 10,
        "पन्द्रह": 15, "अड़तीस": 38, "निन्यानवे": 99,
    }
    for text, number in expected.items():
        assert value_of(text) == number, text


def test_vocabulary_covers_0_to_99_uniquely():
    covered = set(b2b._UNIT_WORDS.values())
    assert covered == set(range(100)), sorted(set(range(100)) - covered)
    for number, words in b2b._UNIT_WORDS_RAW.items():
        for word in words:
            assert value_of(word) == number, (word, number)


def test_nukta_composed_and_decomposed_forms_match():
    precomposed = "अड़तीस"      # ड़ as one code point
    decomposed = "अड़तीस"  # ड + nukta
    assert value_of(precomposed) == value_of(decomposed) == 38


def test_compound_numbers():
    assert value_of("एक सौ पच्चीस") == 125
    assert value_of("सौ") == 100
    assert value_of("दो हज़ार पाँच सौ") == 2500
    assert value_of("दो हजार") == 2000
    assert value_of("पच्चीस सौ") == 2500
    assert value_of("2 सौ पीस") == 200
    assert value_of("डेढ़ सौ") == 150
    assert value_of("ढाई सौ") == 250
    assert value_of("साढ़े तीन सौ") == 350
    assert value_of("सवा सौ") == 125
    assert value_of("पौने सौ") == 75
    assert value_of("सवा दो सौ") == 225
    assert value_of("पौने दो हज़ार") == 1750


def test_answer_echoing_question_article_ek():
    # "एक ऑर्डर में ..." echoes the min-order question: "एक" is the article.
    assert value_of("एक ऑर्डर में कम से कम पच्चीस पीस") == 25
    assert value_of("एक बार में दस पीस") == 10
    # ...but a genuine "एक" is still one.
    assert value_of("एक दिन") == 1


def test_invalid_text():
    assert parse_error("हाँ जी ठीक है") == "no_number"
    assert parse_error("") == "no_number"
    assert parse_error(None) == "no_number"
    assert parse_error("पता नहीं") == "no_number"


def test_conflicting_numbers_never_guessed():
    assert parse_error("बीस से पच्चीस पीस") == "conflicting_numbers"
    assert parse_error("20 से 25") == "conflicting_numbers"
    assert parse_error("दो सौ, पच्चीस") == "conflicting_numbers"
    assert parse_error("दो-तीन दिन") == "ambiguous_number"
    assert parse_error("25-30") == "ambiguous_number"
    assert parse_error("दो सौ तीन सौ") == "ambiguous_number"
    result = parse_hindi_number("बीस से पच्चीस पीस")
    assert result.value is None and result.candidates == [20, 25]


def test_same_number_repeated_is_not_a_conflict():
    assert value_of("पच्चीस, पच्चीस पीस") == 25
    assert value_of("25 यानी पच्चीस") == 25


def test_negative_and_fractional_are_parsed_not_hidden():
    assert value_of("-5") == -5
    assert value_of("माइनस पाँच") == -5
    assert value_of("डेढ़") == 1.5
    assert value_of("2.5") == 2.5


# ------------------------------------------------------------
# VALIDATION
# ------------------------------------------------------------

def test_available_qty_validation():
    assert validate_available_qty(0).error == "zero"
    assert validate_available_qty(-5).error == "negative"
    assert validate_available_qty(1).error == "available_qty_below_bulk_minimum"
    assert validate_available_qty(2.5).error == "not_whole_number"
    assert validate_available_qty(b2b.MAX_AVAILABLE_QTY + 1).error == "available_qty_too_large"
    assert validate_available_qty(True).error == "not_whole_number"
    assert validate_available_qty(200).ok
    assert validate_available_qty(200.0).ok


def test_production_days_validation():
    assert validate_production_days(0).error == "zero"
    assert validate_production_days(-3).error == "negative"
    assert validate_production_days(1.5).error == "not_whole_number"
    assert validate_production_days(b2b.MAX_PRODUCTION_DAYS + 1).error == "production_days_too_large"
    assert validate_production_days(1).ok
    assert validate_production_days(15).ok


def test_min_order_qty_validation():
    assert validate_min_order_qty(1, 200).error == "min_order_qty_below_minimum"
    assert validate_min_order_qty(0, 200).error == "zero"
    assert validate_min_order_qty(201, 200).error == "min_order_qty_exceeds_available"
    assert validate_min_order_qty(25, 200).ok
    assert validate_min_order_qty(200, 200).ok  # boundary: equal is allowed


def test_validation_errors_have_hindi_messages():
    for error in ["zero", "negative", "min_order_qty_exceeds_available", "available_qty_below_bulk_minimum"]:
        assert b2b.ERROR_MESSAGES[error]


# ------------------------------------------------------------
# STATE MACHINE
# ------------------------------------------------------------

def test_start_turn_asks_available_qty():
    r = process_b2b_turn(expecting_field=None, answer=None)
    assert (r.expecting_field, r.needs_more_info, r.follow_up_question) == ("available_qty", True, Q_QTY)
    assert r.parsed_ok is None and r.error is None


def test_three_turn_conversation():
    t1 = process_b2b_turn("available_qty", "दो सौ पीस")
    assert (t1.parsed_ok, t1.validation_ok, t1.available_qty) == (True, True, 200)
    assert (t1.expecting_field, t1.needs_more_info, t1.follow_up_question) == ("production_days", True, Q_DAYS)

    t2 = process_b2b_turn(t1.expecting_field, "पंद्रह दिन", known_available_qty=t1.available_qty)
    assert (t2.available_qty, t2.production_days) == (200, 15)
    assert (t2.expecting_field, t2.needs_more_info, t2.follow_up_question) == ("min_order_qty", True, Q_MOQ)

    t3 = process_b2b_turn(t2.expecting_field, "पच्चीस पीस",
                          known_available_qty=t2.available_qty, known_production_days=t2.production_days)
    assert (t3.available_qty, t3.production_days, t3.min_order_qty) == (200, 15, 25)
    assert (t3.expecting_field, t3.needs_more_info, t3.follow_up_question) == (None, False, None)
    assert t3.value_sources == {"available_qty": "artisan", "production_days": "artisan", "min_order_qty": "artisan"}


def test_unparseable_answer_keeps_same_question():
    r = process_b2b_turn("production_days", "पता नहीं", known_available_qty=200)
    assert (r.parsed_ok, r.error, r.available_qty) == (False, "no_number", 200)
    assert (r.expecting_field, r.needs_more_info, r.follow_up_question) == ("production_days", True, Q_DAYS)
    assert r.error_message


def test_conflicting_answer_keeps_same_question():
    r = process_b2b_turn("available_qty", "बीस से पच्चीस")
    assert (r.parsed_ok, r.error, r.available_qty, r.expecting_field) == (False, "conflicting_numbers", None, "available_qty")


def test_invalid_values_rejected_not_clamped():
    zero = process_b2b_turn("available_qty", "शून्य")
    assert (zero.parsed_ok, zero.validation_ok, zero.error, zero.available_qty, zero.expecting_field) == \
        (True, False, "zero", None, "available_qty")
    neg = process_b2b_turn("production_days", "-3", known_available_qty=200)
    assert (neg.error, neg.production_days, neg.expecting_field) == ("negative", None, "production_days")


def test_moq_greater_than_available_is_rejected_and_reasked():
    r = process_b2b_turn("min_order_qty", "तीन सौ", known_available_qty=200, known_production_days=15)
    assert (r.parsed_ok, r.validation_ok, r.error) == (True, False, "min_order_qty_exceeds_available")
    assert (r.min_order_qty, r.expecting_field, r.needs_more_info, r.follow_up_question) == \
        (None, "min_order_qty", True, Q_MOQ)
    assert r.parsed_value == 300  # reported, but never stored


def test_moq_one_is_rejected():
    r = process_b2b_turn("min_order_qty", "एक", known_available_qty=200, known_production_days=15)
    assert (r.error, r.min_order_qty, r.expecting_field) == ("min_order_qty_below_minimum", None, "min_order_qty")


def test_correcting_available_qty_below_moq_clears_moq():
    r = process_b2b_turn("available_qty", "बीस", known_available_qty=200,
                         known_production_days=15, known_min_order_qty=25)
    assert (r.available_qty, r.min_order_qty, r.expecting_field) == (20, None, "min_order_qty")
    assert "min_order_qty_cleared_exceeds_new_available_qty" in r.warnings


def test_invalid_known_values_are_dropped_and_reasked():
    r = process_b2b_turn(None, None, known_available_qty=-4, known_production_days=15)
    assert (r.available_qty, r.production_days, r.expecting_field) == (None, 15, "available_qty")


def test_complete_turn_attaches_bulk_price():
    r = process_b2b_turn("min_order_qty", "पच्चीस", known_available_qty=200, known_production_days=15,
                         retail_price=300, unit_cost=200)
    assert r.needs_more_info is False
    assert (r.bulk_price, r.price_floor, r.price_ceiling, r.unit_cost_known) == \
        (Decimal("270"), Decimal("200"), Decimal("300"), True)


def test_incomplete_turn_has_no_bulk_price():
    r = process_b2b_turn("available_qty", "दो सौ", retail_price=300, unit_cost=200)
    assert r.needs_more_info and r.bulk_price is None


def test_service_never_calls_the_llm():
    # Only stdlib/pydantic imports: no LLM service, no HTTP client, no database.
    tree = ast.parse(Path(b2b.__file__).read_text(encoding="utf-8"))
    imported = set()
    for node in ast.walk(tree):
        if isinstance(node, ast.Import):
            imported.update(alias.name for alias in node.names)
        elif isinstance(node, ast.ImportFrom):
            imported.add(("." * node.level) + (node.module or ""))
    assert imported == {"os", "re", "unicodedata", "decimal", "typing", "pydantic"}, imported


# ------------------------------------------------------------
# BULK PRICE
# ------------------------------------------------------------

def test_bulk_price_within_cost_and_retail():
    r = suggest_bulk_price(retail_price=300, unit_cost=200)
    assert r.ok and Decimal("200") <= r.bulk_price <= Decimal("300")
    assert (r.bulk_price, r.price_floor, r.price_ceiling, r.clamped_to) == \
        (Decimal("270"), Decimal("200"), Decimal("300"), None)


def test_discounted_price_below_cost_becomes_unit_cost():
    r = suggest_bulk_price(retail_price=300, unit_cost=290)  # 10% off = 270 < 290
    assert (r.bulk_price, r.clamped_to) == (Decimal("290"), "floor")


def test_calculated_price_above_retail_becomes_retail():
    price, bound = b2b._clamp_to_bounds(Decimal("350"), Decimal("200"), Decimal("300"))
    assert (price, bound) == (Decimal("300"), "ceiling")
    zero_discount = suggest_bulk_price(retail_price=300, unit_cost=200, discount_percent=0)
    assert zero_discount.bulk_price == Decimal("300")


def test_unit_cost_equal_to_retail():
    r = suggest_bulk_price(retail_price=300, unit_cost=300)
    assert r.bulk_price == Decimal("300")
    assert "no_room_for_bulk_discount" in r.warnings


def test_unknown_unit_cost_invents_nothing():
    r = suggest_bulk_price(retail_price=300, unit_cost=None)
    assert r.ok and r.unit_cost_known is False
    assert (r.price_floor, r.bulk_price, r.price_ceiling) == (None, Decimal("300"), Decimal("300"))
    assert "unit_cost_unknown_no_discount" in r.warnings


def test_paise_cost_floor_is_exact():
    r = suggest_bulk_price(retail_price="200.40", unit_cost="200.40")
    assert r.bulk_price == Decimal("200.40")


def test_invalid_price_inputs():
    assert suggest_bulk_price(0, 100).error == "invalid_retail_price"
    assert suggest_bulk_price(-10, None).error == "invalid_retail_price"
    assert suggest_bulk_price(None, None).error == "invalid_retail_price"
    assert suggest_bulk_price(300, -1).error == "invalid_unit_cost"
    assert suggest_bulk_price(300, 200, discount_percent=100).error == "invalid_discount_percent"
    below = suggest_bulk_price(retail_price=500, unit_cost=590)
    assert (below.ok, below.error, below.bulk_price) == (False, "retail_below_unit_cost", None)


def test_discount_percent_config():
    with patch.dict(os.environ, {"B2B_BULK_DISCOUNT_PERCENT": "20"}):
        assert suggest_bulk_price(300, 200).bulk_price == Decimal("240")
    for bad in ["abc", "-5", "100", "150"]:
        with patch.dict(os.environ, {"B2B_BULK_DISCOUNT_PERCENT": bad}):
            assert b2b._get_bulk_discount_percent() == b2b.DEFAULT_BULK_DISCOUNT_PERCENT, bad


def test_validate_artisan_edited_bulk_price():
    assert validate_bulk_price(250, 300, 200).ok
    assert validate_bulk_price(300, 300, 200).ok
    assert validate_bulk_price(200, 300, 200).ok
    assert validate_bulk_price(199, 300, 200).error == "bulk_price_below_unit_cost"
    assert validate_bulk_price(301, 300, 200).error == "bulk_price_above_retail"
    assert validate_bulk_price(0, 300, None).error == "invalid_bulk_price"
    assert validate_bulk_price(150, 300, None).ok


if __name__ == "__main__":
    failures = 0
    for name, fn in list(globals().items()):
        if name.startswith("test_") and callable(fn):
            try:
                fn()
                print("PASSED", name)
            except AssertionError as e:
                failures += 1
                print("FAILED", name, e)
    print(f"\n{failures} failure(s)")
    raise SystemExit(1 if failures else 0)
