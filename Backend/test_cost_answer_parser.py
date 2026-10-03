# ============================================================
# KALASETU - DETERMINISTIC COST-ANSWER PARSER TESTS
# ============================================================
# Covers app/services/cost_answer_parser.py only. No network, LLM or DB.
#
# Run (from Backend/, or /app inside the backend container):
#     python test_cost_answer_parser.py
# ============================================================

import ast
from pathlib import Path

from app.services import cost_answer_parser as cap
from app.services.cost_answer_parser import current_answer, parse_cost_answer

MATERIAL, LABOUR, OTHER = "raw_material_cost", "labour_time_hours", "other_cost"


def parsed(field, text):
    r = parse_cost_answer(field, text)
    assert r.status == "parsed", (field, text, r)
    return r.value


def status(field, text):
    return parse_cost_answer(field, text).status


# ------------------------------------------------------------
# MATERIAL COST (money)
# ------------------------------------------------------------

def test_material_cost_answers():
    for text, value in [("पचास", 50), ("पचास रुपये", 50), ("पचास रूपये", 50), ("₹50", 50),
                        ("50 रुपये", 50), ("रु 50", 50), ("Rs. 50", 50), ("एक सौ पचास रुपये", 150),
                        ("डेढ़ सौ रुपये", 150), ("२५० रुपये", 250), ("शून्य", 0), ("0 रुपये", 0)]:
        assert parsed(MATERIAL, text) == value, text


# ------------------------------------------------------------
# LABOUR TIME (hours, never rupees)
# ------------------------------------------------------------

def test_labour_hour_answers():
    for text, value in [("तीन घंटे", 3), ("3 घंटे", 3), ("तीन", 3), ("तीन घंटे लगते हैं", 3),
                        ("साढ़े तीन घंटे", 3.5), ("ढाई घंटे", 2.5), ("डेढ़ घंटा", 1.5), ("2.5 घंटे", 2.5),
                        ("लगभग ढाई घंटे के आसपास लग जाते हैं", 2.5)]:
        assert parsed(LABOUR, text) == value, text


def test_hours_and_rupees_never_cross():
    assert status(MATERIAL, "तीन घंटे") == "ambiguous"       # not Rs3
    assert status(OTHER, "दो घंटे") == "ambiguous"
    assert status(LABOUR, "पचास रुपये") == "ambiguous"       # not 50 hours
    assert status(LABOUR, "₹50") == "ambiguous"


# ------------------------------------------------------------
# OTHER COST, and ZERO as a first-class answer
# ------------------------------------------------------------

def test_other_cost_answers():
    for text, value in [("दस रुपये", 10), ("पचास", 50), ("शून्य", 0), ("जीरो", 0), ("0", 0),
                        ("0 रुपये", 0), ("शून्य रुपये", 0)]:
        assert parsed(OTHER, text) == value, text


def test_no_other_cost_phrases_mean_zero():
    for text in ["कोई खर्च नहीं", "कोई और खर्च नहीं", "कोई और खर्च नहीं है", "कुछ नहीं",
                 "नहीं है", "नहीं", "कुछ भी नहीं", "और कोई खर्च नहीं हुआ"]:
        r = parse_cost_answer(OTHER, text)
        assert (r.status, r.value) == ("parsed", 0), (text, r)


def test_negation_is_not_zero_outside_its_context():
    assert status(OTHER, "नहीं पता") == "not_parsed"          # "don't know" is not zero
    assert status(OTHER, "मुझे नहीं पता") == "not_parsed"
    assert status(MATERIAL, "कुछ नहीं") == "not_parsed"       # zero phrases only for other cost
    assert status(LABOUR, "कुछ नहीं") == "not_parsed"


# ------------------------------------------------------------
# CONSERVATIVE: never pick a number that answers something else
# ------------------------------------------------------------

def test_unrelated_numbers_are_refused():
    assert status(MATERIAL, "मैं 25 साल से यह काम कर रही हूं") == "ambiguous"
    assert status(LABOUR, "तीन दिन पहले मैंने") == "ambiguous"
    assert status(MATERIAL, "मेरे पास 200 ग्राम कपड़ा था") == "ambiguous"
    assert status(LABOUR, "30 मिनट") == "ambiguous"          # the question asks for hours


def test_conflicting_numbers_are_ambiguous():
    assert status(OTHER, "बीस से पच्चीस रुपये") == "ambiguous"
    assert status(LABOUR, "दो-तीन घंटे") == "ambiguous"


def test_selling_price_statement_is_not_a_cost():
    r = parse_cost_answer(OTHER, "इसकी कीमत पाँच सौ रुपये है")
    assert (r.status, r.reason) == ("ambiguous", "selling_price_statement")


def test_unreadable_answers_are_not_parsed():
    for field, text in [(LABOUR, "आधा घंटा"), (MATERIAL, "पता नहीं"), (OTHER, ""), (OTHER, None),
                        (MATERIAL, "हाँ जी")]:
        assert status(field, text) == "not_parsed", (field, text)


def test_long_narratives_are_left_to_the_fallback():
    long_answer = "मैंने बाज़ार से मिट्टी और रंग लाया था और कुल मिलाकर उसमें पचास रुपये लगे थे जी"
    assert parse_cost_answer(MATERIAL, long_answer).reason == "too_long"


def test_out_of_range_values_are_refused():
    assert status(LABOUR, "दो हज़ार घंटे") == "ambiguous"
    assert status(MATERIAL, "-50") == "ambiguous"
    assert status("stated_selling_price", "पचास") == "not_parsed"   # not a cost field


# ------------------------------------------------------------
# CURRENT ANSWER EXTRACTION (the app joins turns with ". ")
# ------------------------------------------------------------

def test_current_answer_is_the_latest_turn():
    assert current_answer("विवरण यहाँ. पचास रुपये. तीन घंटे. शून्य") == "शून्य"
    assert current_answer("विवरण. पचास रुपये") == "पचास रुपये"
    assert current_answer("  सिर्फ़ जवाब  ") == "सिर्फ़ जवाब"
    assert current_answer("") == "" and current_answer(None) == ""


# ------------------------------------------------------------
# STAGE 5 HARDENING
# ------------------------------------------------------------

STORY = "मैं 25 साल से यह काम कर रही हूं"   # a description with a trap number


def test_h1_current_answer_tolerates_spacing_and_punctuation():
    for transcript, expected in [
        (f"{STORY}. पचास रुपये. तीन घंटे. शून्य", "शून्य"),
        (f"{STORY}.  पचास रुपये.   शून्य  ", "शून्य"),          # multiple / trailing spaces
        (f"{STORY}. पचास रुपये. शून्य।", "शून्य"),              # Hindi full stop
        (f"{STORY}. पचास रुपये. शून्य. ", "शून्य"),             # trailing punctuation
        (f"{STORY}. पचास रुपये. शून्य...", "शून्य"),
        (f"{STORY}. पचास रुपये. शून्य!", "शून्य"),
        (f"{STORY}। पचास रुपये", "पचास रुपये"),                  # "।" as a break
        (f"{STORY} . शून्य", "शून्य"),
        (f"{STORY}. 2.5 घंटे", "2.5 घंटे"),                     # decimal point is not a break
        (f"{STORY}. 50.00 रुपये", "50.00 रुपये"),
    ]:
        assert current_answer(transcript) == expected, (transcript, current_answer(transcript))


def test_h1_current_answer_never_merges_description_or_earlier_answers():
    # Before hardening, a non-breaking space / tab / newline after the full
    # stop returned the WHOLE transcript — description numbers included.
    for sep in [" ", "\t", "\n", " \n "]:
        assert current_answer(f"{STORY}.{sep}शून्य") == "शून्य", repr(sep)
    assert current_answer(f"{STORY}. पचास रुपये.शून्य") == "शून्य"   # no space after "."
    for transcript in [f"{STORY}. शून्य", f"{STORY}. पचास रुपये.शून्य"]:
        assert "25" not in current_answer(transcript) and "पचास" not in current_answer(transcript)


def test_h1_currency_abbreviation_is_not_a_break():
    assert parse_cost_answer(MATERIAL, current_answer(f"{STORY}. Rs. 50")).value == 50
    assert parse_cost_answer(MATERIAL, current_answer(f"{STORY}. रु. 50")).value == 50
    # ...and "Rs." still marks money, so it can never become 50 hours.
    assert status(LABOUR, current_answer(f"{STORY}. Rs. 50")) == "ambiguous"


def test_h3_selling_price_vs_cost():
    r = parse_cost_answer(MATERIAL, "इसकी कीमत पाँच सौ रुपये है")
    assert (r.status, r.value, r.reason) == ("ambiguous", None, "selling_price_statement")
    assert parsed(MATERIAL, "पाँच सौ रुपये का कपड़ा लगता है") == 500
    assert parsed(MATERIAL, "सामग्री की कीमत पचास रुपये") == 50        # a cost that uses "कीमत"


def test_h4_zero_stays_conservative():
    for text in ["शून्य", "जीरो", "0", "कोई और खर्च नहीं है", "कोई खर्च नहीं है", "कुछ भी नहीं"]:
        assert parsed(OTHER, text) == 0, text
    for text in ["नहीं पता", "मुझे नहीं मालूम", "अभी नहीं पता", "पता नहीं जी", "यह नहीं है",
                 "हाँ है", "नहीं, अभी बताती हूं"]:
        r = parse_cost_answer(OTHER, text)
        assert r.value is None, (text, r)


def test_h5_ambiguous_numbers_are_never_guessed():
    for field, text in [(LABOUR, "दो-तीन घंटे"), (LABOUR, "लगभग 3 से 4 घंटे"),
                        (OTHER, "पचास या साठ रुपये"), (MATERIAL, "₹100–₹200"), (MATERIAL, "₹100-₹200"),
                        (LABOUR, "तीन दिन"), (MATERIAL, "200 ग्राम"), (MATERIAL, "25 साल"), (LABOUR, "25 साल")]:
        r = parse_cost_answer(field, text)
        assert (r.status, r.value) == ("ambiguous", None), (field, text, r)


def test_parser_has_no_llm_network_or_database_imports():
    tree = ast.parse(Path(cap.__file__).read_text(encoding="utf-8"))
    imported = set()
    for node in ast.walk(tree):
        if isinstance(node, ast.Import):
            imported.update(alias.name for alias in node.names)
        elif isinstance(node, ast.ImportFrom):
            imported.add(("." * node.level) + (node.module or ""))
    assert imported == {"re", "unicodedata", "pydantic", ".b2b_service", ".pricing_service"}, imported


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
