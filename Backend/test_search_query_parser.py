# ============================================================
# KALASETU - DETERMINISTIC SEARCH QUERY PARSER TESTS
# ============================================================
# Covers app/services/search_query_parser.py only. No network, LLM, DB.
#
# Run (from Backend/, or /app inside the backend container):
#     python test_search_query_parser.py
# ============================================================

import ast
from decimal import Decimal
from pathlib import Path

from app.services import search_query_parser as sqp
from app.services.search_query_parser import parse_search_query

D = Decimal


def parsed(query):
    return parse_search_query(query)


def price(query):
    r = parsed(query)
    return (r.semantic_text, r.min_price, r.max_price)


def assert_no_filter(query):
    r = parsed(query)
    assert (r.min_price, r.max_price, r.has_price_filter, r.price_conflict) == (None, None, False, False), (query, r)
    return r


# ------------------------------------------------------------
# UPPER LIMITS (1-6)
# ------------------------------------------------------------

def test_1_6_english_and_hindi_upper_limits():
    for query in ["under 500", "under ₹500", "below 500", "below ₹500", "below 500 rupees",
                  "less than 500", "less than ₹500", "up to 500", "up to ₹500", "upto 500", "within ₹500",
                  "500 से कम", "500 रुपये से कम", "500 रुपए से कम", "₹500 से कम",
                  "500 तक", "₹500 तक", "500 के अंदर", "₹500 के अंदर"]:
        assert price(query) == ("", None, D(500)), (query, parsed(query))


def test_currency_forms():
    for query in ["under ₹ 500", "under Rs 500", "under Rs. 500", "under Rs.500", "under rs500",
                  "under 500 rupees", "under 500 रुपये", "under 500 रुपए", "under INR 500", "Rs 500 तक"]:
        assert parsed(query).max_price == D(500), query


def test_18_rs_abbreviation_is_not_a_sentence_break():
    assert price("vases under Rs. 500") == ("vases", None, D(500))
    assert price("Rs. 300 to Rs. 800") == ("", D(300), D(800))


def test_19_hindi_number_words():
    assert parsed("पाँच सौ रुपये से कम").max_price == D(500)
    assert parsed("पांच सौ तक").max_price == D(500)
    assert parsed("साढ़े तीन सौ तक").max_price == D(350)
    assert parsed("एक हज़ार के अंदर").max_price == D(1000)
    assert parsed("under डेढ़ सौ").max_price == D(150)
    assert parsed("५०० से कम").max_price == D(500)          # Devanagari digits


def test_lower_limits():
    assert price("above ₹300") == ("", D(300), None)
    assert price("more than 300 rupees") == ("", D(300), None)
    assert price("300 से ज़्यादा") == ("", D(300), None)
    assert price("300 रुपये से अधिक") == ("", D(300), None)


# ------------------------------------------------------------
# RANGES (7-9)
# ------------------------------------------------------------

def test_7_9_ranges():
    for query in ["between ₹300 and ₹800", "between 300 and 800", "between 300 और 800",
                  "₹300-₹800", "₹300–₹800", "₹300 — ₹800", "300-800", "300–800", "300 - 800",
                  "₹300 to ₹800", "from ₹300 to ₹800", "300 से 800 रुपये", "300 से 800"]:
        assert price(query) == ("", D(300), D(800)), (query, parsed(query))


def test_two_separate_limits_combine():
    assert price("above 300 under 800") == ("", D(300), D(800))
    assert price("above 300 and under 800") == ("", D(300), D(800))


# ------------------------------------------------------------
# COMBINED QUERIES (10-12) — meaning kept intact
# ------------------------------------------------------------

def test_10_11_combined_queries_keep_the_meaning():
    assert price("traditional Jaipur products under ₹500") == ("traditional Jaipur products", None, D(500))
    assert price("handmade pottery between ₹300 and ₹800") == ("handmade pottery", D(300), D(800))
    assert price("something blue for my home under 500") == ("something blue for my home", None, D(500))
    assert price("under ₹500 traditional Jaipur products") == ("traditional Jaipur products", None, D(500))
    assert price("जयपुर के उत्पाद 500 तक") == ("जयपुर के उत्पाद", None, D(500))
    assert price("blue pottery ₹300-₹800 for diwali") == ("blue pottery for diwali", D(300), D(800))


def test_removing_price_leaves_no_dangling_words():
    for query, expected in [("traditional Jaipur products under ₹500", "traditional Jaipur products"),
                            ("gifts priced under ₹500", "gifts"),
                            ("vases for under 500", "vases"),
                            ("products below 500 rupees", "products"),
                            ("handmade pottery between ₹300 and ₹800", "handmade pottery")]:
        text = parsed(query).semantic_text
        assert text == expected, (query, text)
        assert not text.endswith(("under", "below", "between", "and", "for")), text


def test_12_20_no_price_information():
    for query in ["blue vase", "traditional things from Jaipur", "indigo products", "bamboo products",
                  "Diwali products", "जयपुर की पारंपरिक कला", "blue-green vase", ""]:
        r = assert_no_filter(query)
        assert r.semantic_text == query.strip(), (query, r)


def test_13_price_only_query_has_empty_semantic_text():
    for query in ["under ₹500", "₹300 to ₹800", "500 से कम", "between 300 and 800"]:
        r = parsed(query)
        assert r.semantic_text == "" and r.has_price_filter, (query, r)


# ------------------------------------------------------------
# FALSE-POSITIVE PROTECTION (14-16)
# ------------------------------------------------------------

def test_14_16_ordinary_numbers_are_not_prices():
    for query in ["500 year old craft", "25 साल पुरानी कला", "3 दिन में बना हुआ", "200 ग्राम मिट्टी",
                  "three hours", "under 3 hours", "over 50 years old", "within 2 days",
                  "2-3 colours", "more than 3 colours", "set of 6 glasses", "3 से 4 दिन",
                  "25 साल तक", "2.5 घंटे", "₹500 vase"]:
        r = assert_no_filter(query)
        assert r.semantic_text, (query, r)   # nothing silently removed


def test_unmatched_text_keeps_its_original_form():
    assert parsed("2-3 colours").semantic_text == "2-3 colours"
    assert parsed("₹500 vase").semantic_text == "₹500 vase"
    assert parsed("blue-green vase").semantic_text == "blue-green vase"


# ------------------------------------------------------------
# AMBIGUOUS / CONFLICTING (17)
# ------------------------------------------------------------

def test_approximate_amounts_are_left_unfiltered():
    for query in ["around 500", "maybe 500", "approximately ₹500", "about ₹500", "under around 500",
                  "लगभग 500 तक", "करीब 500 से कम"]:
        r = assert_no_filter(query)
        assert r.semantic_text == query.strip(), (query, r)


def test_17_impossible_range_is_never_swapped():
    for query in ["₹800 to ₹300", "₹800–₹300", "800-300", "between 800 and 300", "800 से 300 रुपये"]:
        r = parsed(query)
        assert (r.min_price, r.max_price, r.price_conflict, r.price_issue) == \
            (None, None, True, "invalid_range"), (query, r)
        assert not r.has_price_filter


def test_conflicting_limits_produce_no_filter():
    for query in ["under 500 under 800", "above 800 under 300"]:
        r = parsed(query)
        assert (r.has_price_filter, r.price_conflict, r.price_issue) == \
            (False, True, "conflicting_constraints"), (query, r)
    assert parsed("under 0").price_issue == "invalid_amount"


def test_conflict_still_keeps_the_meaning():
    r = parsed("blue vase ₹800 to ₹300")
    assert (r.semantic_text, r.has_price_filter, r.price_conflict) == ("blue vase", False, True)


# ------------------------------------------------------------
# CONTRACT + ISOLATION
# ------------------------------------------------------------

def test_result_contract():
    r = parsed("handmade pottery under ₹500")
    assert set(type(r).model_fields) == {"semantic_text", "min_price", "max_price", "price_conflict", "price_issue"}
    assert isinstance(r.max_price, Decimal) and r.has_price_filter is True


def test_parser_has_no_llm_network_or_database_imports():
    tree = ast.parse(Path(sqp.__file__).read_text(encoding="utf-8"))
    imported = set()
    for node in ast.walk(tree):
        if isinstance(node, ast.Import):
            imported.update(alias.name for alias in node.names)
        elif isinstance(node, ast.ImportFrom):
            imported.add(("." * node.level) + (node.module or ""))
    assert imported == {"re", "unicodedata", "decimal", "pydantic", ".b2b_service"}, imported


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
