# ============================================================
# KALASETU - DETERMINISTIC PRICING SERVICE TESTS
# ============================================================
# Covers app/services/pricing_service.py only. No network, LLM or DB.
#
# Run (from Backend/, or /app inside the backend container):
#     python test_pricing_service.py
# ============================================================

import ast
import os
from decimal import Decimal
from pathlib import Path
from unittest.mock import patch

from app.services import pricing_service as ps
from app.services.pricing_service import calculate_pricing, round_up_to_ten, validate_market_range, verify_stated_price

D = Decimal
DESC = "नमस्ते मैंने एक सुंदर नीली फूलदान बनाई है यह प्राकृतिक मिट्टी से बनी है इसे जयपुर राजस्थान में बनाया गया है"


def price(market=(None, None), stated=None, material=50, hours=3, other=0):
    """The canonical test product: 50 + 3h x Rs180 + 0 = Rs590, fair Rs708."""
    return calculate_pricing(
        material_cost=material, labour_time_hours=hours, other_cost=other,
        market_min=market[0], market_max=market[1], stated_price=stated,
        labour_rate_per_hour=180, margin_percent=20,
    )


# ------------------------------------------------------------
# CONFIGURATION
# ------------------------------------------------------------

def test_defaults_match_kalasathi_formula():
    with patch.dict(os.environ, {}, clear=False):
        os.environ.pop("DEFAULT_MARGIN_PERCENT", None)
        os.environ.pop("DEFAULT_LABOUR_RATE_PER_HOUR", None)
        assert ps.get_margin_percent() == 20.0
        assert ps.get_labour_rate_per_hour() == 180.0


def test_margin_is_configurable_and_invalid_values_fall_back():
    with patch.dict(os.environ, {"DEFAULT_MARGIN_PERCENT": "25"}):
        assert ps.get_margin_percent() == 25.0
        r = calculate_pricing(50, 3, 0, labour_rate_per_hour=180)
        assert r.fair_price == D("737.50") and r.margin_percent == 25.0
    for bad in ["abc", "-5", "150"]:
        with patch.dict(os.environ, {"DEFAULT_MARGIN_PERCENT": bad}):
            assert ps.get_margin_percent() == 20.0, bad


def test_labour_rate_env_matches_existing_flow():
    with patch.dict(os.environ, {"DEFAULT_LABOUR_RATE_PER_HOUR": "200"}):
        r = calculate_pricing(50, 3, 0, margin_percent=20)
        assert (r.labour_cost, r.total_cost) == (D("600.00"), D("650.00"))


# ------------------------------------------------------------
# COSTS + FAIR PRICE
# ------------------------------------------------------------

def test_canonical_costs_and_fair_price():
    r = price()
    assert (r.cost_known, r.labour_cost, r.total_cost, r.fair_price) == \
        (True, D("540.00"), D("590.00"), D("708.00"))


def test_missing_or_invalid_cost_means_no_suggestion():
    for kwargs in ({"material": None}, {"hours": None}, {"other": None},
                   {"material": -5}, {"hours": True}, {"other": "abc"}):
        r = price(market=(300, 400), **kwargs)
        assert (r.cost_known, r.total_cost, r.suggested_price, r.pricing_basis) == \
            (False, None, None, None), kwargs


def test_zero_hours_is_zero_labour_not_unknown():
    r = price(hours=0)
    assert (r.labour_cost, r.total_cost, r.fair_price, r.suggested_price) == \
        (D("0.00"), D("50.00"), D("60.00"), D("60"))


def test_zero_total_cost_gives_no_suggestion():
    r = price(material=0, hours=0, other=0, market=(300, 400))
    assert r.suggested_price is None and "cost_zero_no_suggestion" in r.warning_codes


# ------------------------------------------------------------
# SUGGESTED PRICE RULE
# ------------------------------------------------------------

def test_market_below_cost_uses_fair_price_and_warns():
    # The reported contradiction: cost 590, AI market 300-400. LLM said 1100.
    r = price(market=(300, 400))
    assert (r.suggested_price, r.pricing_basis) == (D("710"), "fair_price")
    assert r.warning_codes == ["cost_above_market"]
    assert "₹590" in r.warnings[0].message and "₹400" in r.warnings[0].message


def test_market_above_fair_price_lifts_to_midpoint():
    r = price(market=(700, 900))          # mid 800, between 708 and cap 1062
    assert (r.market_mid, r.suggested_price, r.pricing_basis, r.warning_codes) == \
        (D("800"), D("800"), "market_mid", [])


def test_market_uplift_is_capped_at_1_5x_fair_price():
    r = price(market=(800, 1500))         # mid 1150 > cap 708 x 1.5 = 1062
    assert (r.suggested_price, r.pricing_basis) == (D("1070"), "market_capped")
    assert r.warning_codes == ["market_capped"]


def test_market_mid_below_fair_price_keeps_fair_price():
    r = price(market=(600, 800))          # mid 700 < 708
    assert (r.suggested_price, r.pricing_basis, r.warning_codes) == (D("710"), "fair_price", [])


def test_cost_inside_market_but_fair_price_above_it():
    r = price(market=(500, 650))          # 590 <= 650 < 708
    assert (r.suggested_price, r.warning_codes) == (D("710"), ["fair_price_above_market"])


def test_no_market_range_uses_fair_price_with_notice():
    r = price()
    assert (r.market_status, r.suggested_price, r.pricing_basis) == ("missing", D("710"), "fair_price")
    assert r.warning_codes == ["market_unavailable"]
    assert "20%" in r.warnings[0].message


def test_suggestion_never_below_fair_price_or_cost():
    for market in [(None, None), (100, 200), (300, 400), (600, 800), (700, 900), (800, 1500), (1, 5)]:
        r = price(market=market)
        assert r.suggested_price >= r.fair_price >= r.total_cost, market
        assert r.suggested_price % 10 == 0, market


# ------------------------------------------------------------
# MARKET RANGE VALIDATION (AI estimate is never "fixed up")
# ------------------------------------------------------------

def test_valid_market_range():
    assert validate_market_range(300, 400) == ("valid", D("300"), D("400"))
    assert validate_market_range(400, 400)[0] == "valid"
    assert validate_market_range(100, 500)[0] == "valid"        # exactly 5x


def test_invalid_market_ranges_are_ignored():
    for low, high in [(400, 300), (0, 400), (-100, 400), (300, None), (None, 300),
                      (100, 600), (True, 400), ("abc", 400), (float("nan"), 400)]:
        assert validate_market_range(low, high)[0] == "invalid", (low, high)
        r = price(market=(low, high))
        assert (r.market_status, r.suggested_price, r.pricing_basis) == ("invalid", D("710"), "fair_price")
        assert "market_unavailable" in r.warning_codes


def test_market_values_as_strings_from_json():
    assert validate_market_range("300", "400.00") == ("valid", D("300"), D("400.00"))


# ------------------------------------------------------------
# ROUNDING (always UP to the next Rs 10)
# ------------------------------------------------------------

def test_round_up_to_ten():
    for amount, expected in [("708", "710"), ("1131", "1140"), ("710", "710"),
                             ("700.01", "710"), ("0.5", "10"), ("1062", "1070")]:
        assert round_up_to_ten(D(amount)) == D(expected), amount


# ------------------------------------------------------------
# ARTISAN-STATED SELLING PRICE
# ------------------------------------------------------------

def test_stated_price_above_cost_is_respected_exactly():
    r = price(stated=805, market=(300, 400))
    assert (r.suggested_price, r.pricing_basis, r.stated_price) == (D("805"), "artisan_stated", D("805"))
    assert "stated_price_below_cost" not in r.warning_codes


def test_stated_price_below_cost_warns_of_loss_but_is_not_replaced():
    r = price(stated=500)
    assert (r.suggested_price, r.pricing_basis) == (D("500"), "artisan_stated")
    assert "stated_price_below_cost" in r.warning_codes
    assert "₹500" in r.warnings[0].message and "₹590" in r.warnings[0].message


def test_stated_price_equal_to_cost_is_accepted_without_loss_warning():
    r = price(stated=590)
    assert r.suggested_price == D("590") and "stated_price_below_cost" not in r.warning_codes


def test_stated_price_without_known_cost_is_accepted():
    r = price(stated=800, material=None)
    assert (r.cost_known, r.suggested_price, r.pricing_basis, r.warning_codes) == \
        (False, D("800"), "artisan_stated", [])


def test_invalid_stated_price_is_ignored():
    for bad in [0, -10, "abc", True]:
        r = price(stated=bad)
        assert r.pricing_basis == "fair_price" and r.suggested_price == D("710"), bad


# ------------------------------------------------------------
# STATED-PRICE VERIFICATION (the LLM's number is never trusted alone)
# ------------------------------------------------------------

def test_verified_stated_prices():
    for transcript, expected in [
        (f"{DESC}. इसकी कीमत आठ सौ रुपये है", 800),
        ("इसकी क़ीमत 800 रुपये है", 800),
        ("मैं इसे पाँच सौ रुपये में बेचूंगी", 500),
        ("इसका दाम साढ़े तीन सौ है", 350),
        ("इसकी कीमत आठ सौ है। हाँ, कीमत आठ सौ", 800),   # repeated, same number
    ]:
        check = verify_stated_price(transcript)
        assert check.verified and check.price == D(expected), (transcript, check)


def test_llm_number_that_disagrees_with_the_artisan_is_flagged():
    check = verify_stated_price("इसकी कीमत आठ सौ रुपये है", llm_claimed_price=850)
    assert (check.verified, check.price, check.llm_mismatch) == (True, D("800"), True)
    assert verify_stated_price("इसकी कीमत आठ सौ रुपये है", llm_claimed_price=800).llm_mismatch is False


def test_unverifiable_statements_are_not_trusted():
    for transcript, reason in [
        (f"{DESC}. पचास रुपये. तीन घंटे. शून्य", "no_price_statement"),   # cost Q&A answers
        ("मिट्टी की कीमत पचास रुपये थी", "no_price_statement"),           # a COST, not a price
        ("सामग्री का दाम पचास रुपये", "no_price_statement"),
        ("यह बहुमूल्य फूलदान है. आठ सौ", "no_price_statement"),            # not a price word
        ("दो फूलदान की कीमत आठ सौ", "price_number_unclear"),                # 2 and 800
        ("इसकी कीमत पता नहीं", "price_number_unclear"),
        ("इसकी कीमत आठ सौ है। नहीं, कीमत नौ सौ", "conflicting_prices"),
        ("इसकी कीमत शून्य", "price_not_positive"),
        ("", "no_price_statement"),
        (None, "no_price_statement"),
    ]:
        check = verify_stated_price(transcript, llm_claimed_price=800)
        assert (check.verified, check.price, check.reason) == (False, None, reason), (transcript, check)


# ------------------------------------------------------------
# ISOLATION
# ------------------------------------------------------------

def test_service_has_no_llm_network_or_database_imports():
    tree = ast.parse(Path(ps.__file__).read_text(encoding="utf-8"))
    imported = set()
    for node in ast.walk(tree):
        if isinstance(node, ast.Import):
            imported.update(alias.name for alias in node.names)
        elif isinstance(node, ast.ImportFrom):
            imported.add(("." * node.level) + (node.module or ""))
    assert imported == {"os", "re", "decimal", "pydantic", ".b2b_service"}, imported


def test_there_is_no_way_to_pass_an_llm_suggested_price():
    import inspect
    params = set(inspect.signature(calculate_pricing).parameters)
    assert not any("suggest" in p or "llm" in p for p in params), params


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
