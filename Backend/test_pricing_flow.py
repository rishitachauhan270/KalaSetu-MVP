# ============================================================
# KALASETU - AI DYNAMIC PRICING REGRESSION TESTS
# ============================================================
# Exercises the real voice pricing flow end to end: the cost Q&A state
# machine, the deterministic pricing engine (pricing_service) that now owns
# the suggested price, stated-selling-price verification, and AI-failure
# fallbacks. Only the Groq HTTP call is mocked; mocked LLM outputs mirror
# shapes observed in live phone tests — including deliberately bad prices.
#
# Run (inside the backend container):  python test_pricing_flow.py
# ============================================================

import json
from unittest.mock import patch

from app.routes.ai import CatalogGenerationRequest, generate_catalog
from app.services import gemini_service as gs

DESC = "नमस्ते मैंने एक सुंदर नीली फूलदान बनाई है यह प्राकृतिक मिट्टी से बनी है इसे जयपुर राजस्थान में बनाया गया है"
ANSWERS = f"{DESC}. पचास रुपये. तीन घंटे. शून्य"   # 50 material, 3 hours, 0 other
Q_MATERIAL = gs._PRICING_QUESTIONS["raw_material_cost"]
Q_LABOUR = gs._PRICING_QUESTIONS["labour_time_hours"]
Q_OTHER = gs._PRICING_QUESTIONS["other_cost"]

# Canonical product: 50 + 3h x Rs180 + 0 = Rs590; fair price Rs708 -> Rs710.
KNOWN_TWO = {"expecting_field": "other_cost", "known_material_cost": 50.0, "known_labour_time_hours": 3.0}


def llm(**over) -> str:
    """A mocked Groq response in the NEW schema (stated_selling_price, no
    suggested_price). Passing suggested_price=... simulates a misbehaving
    model that still emits a price — it must be ignored."""
    base = {
        "product_name": "नीली फूलदान", "description": "d", "materials": "मिट्टी",
        "features": [], "keywords": ["#a", "#b", "#c"], "category": "Pottery",
        "origin": "जयपुर, राजस्थान", "labour_time_hours": None, "other_cost": None,
        "market_price_min": 300, "market_price_max": 400, "stated_selling_price": None,
        "raw_material_cost": None, "needs_more_info": True, "follow_up_question": "q",
    }
    base.update(over)
    return json.dumps(base, ensure_ascii=False)


GROQ_FAILED = ""  # what call_groq_catalog_generate returns on HTTP 429 etc.


def turn(transcript, llm_output, **kw) -> dict:
    with patch.object(gs, "call_groq_catalog_generate", return_value=llm_output):
        return gs._generate_voice_only_catalog(
            category="Pottery", voice_transcript=transcript, voice_language="hi",
            craft_type="Pottery", estimated_cost=None, image_bytes=None, **kw)


def final_turn(**llm_over) -> dict:
    """The other-cost answer ("शून्य") completing the canonical product."""
    return turn(ANSWERS, llm(other_cost=0, needs_more_info=False, **llm_over), **KNOWN_TWO)


def echo(prev: dict) -> dict:
    """What Flutter sends back on the next turn, from the previous response."""
    return {
        "expecting_field": prev["expecting_field"],
        "known_material_cost": prev["raw_material_cost"],
        "known_labour_time_hours": prev["labour_time_hours"],
        "known_other_cost": prev["other_cost"],
    }


# ------------------------------------------------------------
# Clean 50 / 3 hours / 0 conversation
# ------------------------------------------------------------

def test_clean_flow_50_3h_0_gives_deterministic_710():
    t1 = turn(DESC, llm(market_price_min=800, market_price_max=1500))
    assert (t1["needs_more_info"], t1["expecting_field"], t1["follow_up_question"]) == (True, "raw_material_cost", Q_MATERIAL)
    assert t1["suggested_price"] is None

    t2 = turn(f"{DESC}. पचास रुपये", llm(raw_material_cost=50, suggested_price=300), **echo(t1))
    assert (t2["raw_material_cost"], t2["expecting_field"], t2["follow_up_question"]) == (50, "labour_time_hours", Q_LABOUR)
    assert t2["suggested_price"] is None  # no mid-conversation price, even from a stray LLM number

    # Live-observed LLM output: re-reads "पचास रुपये" as a stated selling price.
    t3 = turn(f"{DESC}. पचास रुपये. तीन घंटे",
              llm(raw_material_cost=50, labour_time_hours=3, stated_selling_price=50,
                  needs_more_info=False, follow_up_question=None), **echo(t2))
    assert t3["needs_more_info"] is True, t3
    assert (t3["expecting_field"], t3["follow_up_question"]) == ("other_cost", Q_OTHER)
    assert (t3["raw_material_cost"], t3["labour_time_hours"], t3["labour_cost"], t3["suggested_price"]) == (50, 3, 540, None)

    t4 = turn(ANSWERS, llm(other_cost=0, needs_more_info=False), **echo(t3))
    assert (t4["needs_more_info"], t4["expecting_field"]) == (False, None)
    assert (t4["raw_material_cost"], t4["labour_cost"], t4["other_cost"]) == (50, 540, 0)
    assert (t4["total_cost"], t4["fair_price"], t4["suggested_price"], t4["pricing_basis"]) == (590, 708, 710, "fair_price")
    assert t4["price_warnings"] == ["cost_above_market"]


# ------------------------------------------------------------
# A-C: the LLM's own price never matters
# ------------------------------------------------------------

def test_a_llm_high_suggestion_1100_has_no_effect():
    r = final_turn(suggested_price=1100)
    assert (r["total_cost"], r["fair_price"], r["suggested_price"], r["pricing_basis"]) == (590, 708, 710, "fair_price"), r
    assert "cost_above_market" in r["price_warnings"]
    assert 1100 not in r.values()


def test_b_llm_low_suggestion_50_has_no_effect():
    assert final_turn(suggested_price=50)["suggested_price"] == 710


def test_c_llm_returns_no_price():
    r = final_turn()
    assert (r["suggested_price"], r["pricing_basis"]) == (710, "fair_price")


# ------------------------------------------------------------
# D-F: market range is only a validated, capped input
# ------------------------------------------------------------

def test_d_market_midpoint_above_fair_price():
    r = final_turn(market_price_min=700, market_price_max=900)
    assert (r["suggested_price"], r["pricing_basis"], r["price_warnings"]) == (800, "market_mid", [])


def test_e_market_midpoint_capped_at_1_5x_fair():
    r = final_turn(market_price_min=800, market_price_max=1500)
    assert (r["suggested_price"], r["pricing_basis"], r["price_warnings"]) == (1070, "market_capped", ["market_capped"])


def test_f_invalid_market_range_uses_fair_price():
    r = final_turn(market_price_min=400, market_price_max=300)
    assert (r["suggested_price"], r["pricing_basis"]) == (710, "fair_price")
    assert (r["market_price_min"], r["market_price_max"]) == (None, None)  # invalid estimate not passed on
    assert r["price_warnings"] == ["market_unavailable"]


def test_zero_labour_hours_does_not_crash():
    r = turn(f"{DESC}. पचास रुपये. शून्य घंटे. शून्य",
             llm(other_cost=0, needs_more_info=False),
             expecting_field="other_cost", known_material_cost=50.0, known_labour_time_hours=0.0)
    # cost 50, fair 60; market mid 350 capped at 90.
    assert (r["source"], r["labour_cost"], r["total_cost"], r["suggested_price"]) == ("groq_ai", 0, 50, 90), r


# ------------------------------------------------------------
# G-J: artisan-stated selling price (verified from their own words)
# ------------------------------------------------------------

def test_g_explicit_selling_price_800_respected():
    r = turn(f"{DESC}. इसकी कीमत आठ सौ रुपये है",
             llm(stated_selling_price=800, needs_more_info=False, follow_up_question=None))
    assert (r["needs_more_info"], r["suggested_price"], r["pricing_basis"], r["expecting_field"]) == \
        (False, 800, "artisan_stated", None), r


def test_g_llm_claimed_price_not_in_artisan_words_is_ignored():
    r = turn(DESC, llm(stated_selling_price=800, needs_more_info=False, follow_up_question=None))
    assert (r["needs_more_info"], r["expecting_field"], r["suggested_price"]) == (True, "raw_material_cost", None), r


def test_h_stated_price_below_cost_kept_with_loss_warning():
    # Costs and a selling price stated together in the description.
    story = f"{DESC}. सामग्री पचास रुपये, तीन घंटे लगे, और कोई खर्च नहीं. इसकी कीमत पाँच सौ रुपये है"
    r = turn(story, llm(raw_material_cost=50, labour_time_hours=3, other_cost=0,
                        stated_selling_price=500, needs_more_info=False))
    assert (r["suggested_price"], r["pricing_basis"], r["total_cost"]) == (500, "artisan_stated", 590), r
    assert "stated_price_below_cost" in r["price_warnings"]
    assert "घाटा" in r["price_warning_message"]


def test_i_artisan_words_win_over_llm_number():
    r = turn(f"{DESC}. इसकी कीमत आठ सौ रुपये है",
             llm(stated_selling_price=850, needs_more_info=False, follow_up_question=None))
    assert (r["suggested_price"], r["pricing_basis"]) == (800, "artisan_stated"), r


def test_j_number_in_description_is_never_a_selling_price():
    story = "मैं 25 साल से यह काम कर रही हूं, यह मिट्टी का फूलदान है"
    r = turn(story, llm(stated_selling_price=25, needs_more_info=False, follow_up_question=None))
    assert (r["needs_more_info"], r["expecting_field"], r["suggested_price"]) == (True, "raw_material_cost", None), r


def test_price_word_inside_description_word_is_not_a_stated_price():
    # "बहुमूल्य" (precious) contains "मूल्य" but states no selling price.
    r = turn("यह एक बहुमूल्य फूलदान है. पचास रुपये",
             llm(raw_material_cost=50, stated_selling_price=50, needs_more_info=False, follow_up_question=None),
             expecting_field="raw_material_cost")
    assert (r["needs_more_info"], r["expecting_field"], r["suggested_price"]) == (True, "labour_time_hours", None), r


# ------------------------------------------------------------
# K: AI failures never invent a price and never end pricing early
# ------------------------------------------------------------

def test_k_first_turn_failure_retries_and_invents_no_price():
    for story in [DESC, "मैं 25 साल से यह काम कर रही हूं"]:
        r = turn(story, GROQ_FAILED)
        assert r["source"] == "unavailable"
        assert (r["needs_more_info"], r["expecting_field"], r["follow_up_question"]) == \
            (True, None, gs._RETRY_DESCRIPTION_QUESTION), r
        assert (r["suggested_price"], r["total_cost"], r["pricing_basis"]) == (None, None, None), r
        assert r["product_name"] == story[:60]  # existing transcript fallback text unchanged


def test_ai_failure_on_other_cost_turn_keeps_the_parsed_zero_and_completes():
    # Groq 429 on the "शून्य" turn: the answer was already read
    # deterministically, so it is kept and pricing completes — no re-ask loop.
    r = turn(ANSWERS, GROQ_FAILED, **KNOWN_TWO)
    assert (r["source"], r["answer_accepted"]) == ("unavailable", True)
    assert (r["needs_more_info"], r["expecting_field"], r["follow_up_question"]) == (False, None, None), r
    assert (r["raw_material_cost"], r["labour_time_hours"], r["labour_cost"], r["other_cost"]) == (50.0, 3.0, 540, 0)
    assert (r["total_cost"], r["suggested_price"], r["pricing_basis"]) == (590, 710, "fair_price"), r
    assert r["price_warnings"] == ["market_unavailable"]  # no market estimate without the AI
    assert r["product_name"] == "" and r["description"] == ""  # never overwrites the real catalogue


def test_ai_failure_on_other_cost_turn_accepts_every_spoken_zero_and_amounts():
    for answer, value in [("शून्य", 0), ("जीरो", 0), ("0", 0), ("कोई और खर्च नहीं हुआ", 0),
                          ("नहीं", 0), ("पांच सौ रुपये", 500)]:
        r = turn(f"{DESC}. पचास रुपये. तीन घंटे. {answer}", GROQ_FAILED, **KNOWN_TWO)
        assert (r["answer_accepted"], r["other_cost"], r["needs_more_info"]) == (True, value, False), (answer, r)
        assert r["total_cost"] == 590 + value, (answer, r)


def test_ai_failure_with_an_unreadable_answer_still_keeps_state_and_reasks():
    # "पता नहीं" (don't know) is no number: nothing is invented, same question.
    r = turn(f"{DESC}. पचास रुपये. तीन घंटे. पता नहीं", GROQ_FAILED, **KNOWN_TWO)
    assert (r["source"], r["answer_accepted"]) == ("unavailable", False)
    assert (r["needs_more_info"], r["expecting_field"], r["follow_up_question"]) == (True, "other_cost", Q_OTHER), r
    assert (r["raw_material_cost"], r["labour_time_hours"], r["other_cost"], r["suggested_price"]) == (50.0, 3.0, None, None)


def test_ai_failure_on_labour_turn_keeps_the_hours_and_asks_other_cost():
    r = turn(f"{DESC}. पचास रुपये. तीन घंटे", GROQ_FAILED,
             expecting_field="labour_time_hours", known_material_cost=50.0)
    assert r["answer_accepted"] is True
    assert (r["needs_more_info"], r["expecting_field"], r["follow_up_question"]) == (True, "other_cost", Q_OTHER), r
    assert (r["raw_material_cost"], r["labour_time_hours"], r["suggested_price"]) == (50.0, 3, None)


def test_ai_failure_on_material_turn_keeps_the_cost_and_asks_labour():
    r = turn(f"{DESC}. पचास रुपये", GROQ_FAILED, expecting_field="raw_material_cost")
    assert r["answer_accepted"] is True
    assert (r["needs_more_info"], r["expecting_field"], r["follow_up_question"]) == (True, "labour_time_hours", Q_LABOUR), r
    assert r["raw_material_cost"] == 50
    # Unreadable -> still the same question.
    r = turn(f"{DESC}. पता नहीं", GROQ_FAILED, expecting_field="raw_material_cost")
    assert (r["answer_accepted"], r["expecting_field"], r["follow_up_question"]) == (False, "raw_material_cost", Q_MATERIAL), r


def test_ai_failure_after_all_costs_known_uses_deterministic_price():
    r = turn(ANSWERS, GROQ_FAILED, expecting_field=None, known_material_cost=50.0,
             known_labour_time_hours=3.0, known_other_cost=0.0)
    assert (r["needs_more_info"], r["suggested_price"], r["pricing_basis"]) == (False, 710, "fair_price"), r
    assert r["price_warnings"] == ["market_unavailable"]


def test_recovery_after_ai_failure_completes_at_710():
    failed = turn(ANSWERS, GROQ_FAILED, **KNOWN_TWO)
    # Flutter rolls the unprocessed answer back out, then the artisan re-answers.
    ok = turn(ANSWERS, llm(other_cost=0, needs_more_info=False, suggested_price=200), **echo(failed))
    assert (ok["needs_more_info"], ok["suggested_price"]) == (False, 710), ok


# ------------------------------------------------------------
# Stage 4: deterministic cost answers outrank the LLM
# ------------------------------------------------------------

def test_9_zero_other_cost_is_never_overwritten_by_llm():
    # The exact live bug: "शून्य" answered, the LLM said other_cost=50.
    r = turn(ANSWERS, llm(other_cost=50, needs_more_info=False), **KNOWN_TWO)
    assert (r["other_cost"], r["total_cost"], r["suggested_price"]) == (0, 590, 710), r


def test_10_material_answer_beats_llm_misread():
    r = turn(f"{DESC}. पचास रुपये", llm(raw_material_cost=500), expecting_field="raw_material_cost")
    assert (r["raw_material_cost"], r["expecting_field"]) == (50, "labour_time_hours"), r


def test_11_labour_answer_beats_llm_misread():
    r = turn(f"{DESC}. पचास रुपये. तीन घंटे", llm(raw_material_cost=50, labour_time_hours=8),
             expecting_field="labour_time_hours", known_material_cost=50.0)
    assert (r["labour_time_hours"], r["labour_cost"], r["expecting_field"]) == (3, 540, "other_cost"), r


def test_12_unreadable_answer_falls_back_to_llm():
    # "आधा घंटा" is beyond the deterministic parser -> the LLM's 0.5 is used.
    r = turn(f"{DESC}. पचास रुपये. आधा घंटा", llm(labour_time_hours=0.5),
             expecting_field="labour_time_hours", known_material_cost=50.0)
    assert (r["labour_time_hours"], r["labour_cost"], r["expecting_field"]) == (0.5, 90, "other_cost"), r


def test_12_contradicting_answer_is_reasked_not_guessed_by_llm():
    # "25 साल" is not a rupee amount; the LLM's 25 must not be used either.
    r = turn(f"{DESC}. मैं 25 साल से यह काम कर रही हूं", llm(raw_material_cost=25),
             expecting_field="raw_material_cost")
    assert (r["raw_material_cost"], r["expecting_field"], r["follow_up_question"]) == \
        (None, "raw_material_cost", Q_MATERIAL), r


def test_13_both_parser_and_llm_fail_reasks():
    r = turn(f"{DESC}. पचास रुपये. पता नहीं", llm(labour_time_hours=None),
             expecting_field="labour_time_hours", known_material_cost=50.0)
    assert (r["labour_time_hours"], r["expecting_field"], r["follow_up_question"], r["suggested_price"]) == \
        (None, "labour_time_hours", Q_LABOUR, None), r


def test_14_rate_limit_after_deterministic_parse_keeps_the_answer():
    # Groq 429 on the "शून्य" turn: the parsed 0 is kept (answer_accepted),
    # so the conversation advances instead of re-asking the same question.
    failed = turn(ANSWERS, GROQ_FAILED, **KNOWN_TWO)
    assert (failed["raw_material_cost"], failed["labour_time_hours"], failed["other_cost"]) == (50.0, 3.0, 0)
    assert (failed["answer_accepted"], failed["needs_more_info"], failed["expecting_field"],
            failed["suggested_price"]) == (True, False, None, 710), failed
    # A later turn with the AI back keeps that 0 (a known cost is never re-derived).
    later = turn(ANSWERS, llm(other_cost=50, needs_more_info=False), **echo(failed))
    assert (later["other_cost"], later["total_cost"], later["suggested_price"]) == (0, 590, 710), later


def test_15_full_canonical_flow_with_a_misreading_llm():
    t1 = turn(DESC, llm())
    t2 = turn(f"{DESC}. पचास रुपये", llm(raw_material_cost=500), **echo(t1))
    t3 = turn(f"{DESC}. पचास रुपये. तीन घंटे", llm(raw_material_cost=500, labour_time_hours=8), **echo(t2))
    t4 = turn(ANSWERS, llm(raw_material_cost=500, labour_time_hours=8, other_cost=50,
                           needs_more_info=False), **echo(t3))
    assert (t4["raw_material_cost"], t4["labour_time_hours"], t4["other_cost"]) == (50, 3, 0), t4
    assert (t4["total_cost"], t4["fair_price"], t4["suggested_price"], t4["pricing_basis"]) == \
        (590, 708, 710, "fair_price"), t4
    assert t4["price_warnings"] == ["cost_above_market"]


def test_no_other_cost_phrase_completes_pricing():
    r = turn(f"{DESC}. पचास रुपये. तीन घंटे. कोई और खर्च नहीं है",
             llm(other_cost=None, needs_more_info=True), **KNOWN_TWO)
    assert (r["other_cost"], r["needs_more_info"], r["suggested_price"]) == (0, False, 710), r


def test_selling_price_as_other_cost_answer_is_not_a_cost():
    r = turn(f"{ANSWERS[:-len('शून्य')]}इसकी कीमत पाँच सौ रुपये है",
             llm(other_cost=500, needs_more_info=False), **KNOWN_TWO)
    assert r["other_cost"] is None and r["total_cost"] is None, r   # never "other cost Rs500"


# ------------------------------------------------------------
# Stage 5 hardening
# ------------------------------------------------------------

def test_h2_first_turn_description_numbers_are_never_cost_answers():
    # The deterministic cost parser only runs on a cost-answer turn; the
    # first (description) turn keeps the normal catalogue extraction.
    for story in ["मैं 25 साल से यह काम कर रही हूं",
                  "इसमें 200 ग्राम कपड़ा लगता है",
                  "यह काम 3 दिन में बनता है"]:
        r = turn(story, llm())
        assert (r["raw_material_cost"], r["labour_time_hours"], r["other_cost"]) == (None, None, None), (story, r)
        assert (r["needs_more_info"], r["expecting_field"], r["follow_up_question"]) == \
            (True, "raw_material_cost", Q_MATERIAL), (story, r)


def test_h1_description_is_not_merged_into_the_cost_answer():
    story = "मैं 25 साल से यह काम कर रही हूं"
    # A non-breaking space after the full stop used to make the WHOLE
    # transcript the "answer"; now only "पचास रुपये" is read (LLM says 25).
    r = turn(f"{story}. पचास रुपये", llm(raw_material_cost=25), expecting_field="raw_material_cost")
    assert (r["raw_material_cost"], r["expecting_field"]) == (50, "labour_time_hours"), r


def test_h3_selling_price_answer_to_material_question_is_not_material_cost():
    r = turn(f"{DESC}. इसकी कीमत पाँच सौ रुपये है",
             llm(raw_material_cost=500, stated_selling_price=500, needs_more_info=False, follow_up_question=None),
             expecting_field="raw_material_cost")
    assert r["raw_material_cost"] is None, r                          # never material = Rs500
    assert (r["suggested_price"], r["pricing_basis"]) == (500, "artisan_stated"), r   # existing handling


def test_h6_rate_limit_on_an_unreadable_other_cost_then_retry_zero():
    failed = turn(f"{DESC}. पचास रुपये. तीन घंटे. पता नहीं", GROQ_FAILED, **KNOWN_TWO)
    assert (failed["raw_material_cost"], failed["labour_time_hours"], failed["other_cost"]) == (50.0, 3.0, None)
    assert (failed["needs_more_info"], failed["expecting_field"], failed["follow_up_question"]) == \
        (True, "other_cost", Q_OTHER), failed                           # same question, not advanced
    retried = turn(ANSWERS, llm(other_cost=None, needs_more_info=True), **echo(failed))
    assert (retried["other_cost"], retried["needs_more_info"]) == (0, False), retried
    assert (retried["total_cost"], retried["suggested_price"], retried["pricing_basis"]) == (590, 710, "fair_price")


# ------------------------------------------------------------
# Market range carried forward from an earlier AI turn
# ------------------------------------------------------------

PRICE_FIELDS = ("market_price_min", "market_price_max", "total_cost", "fair_price",
                "suggested_price", "pricing_basis", "price_warnings", "price_warning_message")


def test_m_a_rate_limited_final_turn_keeps_the_earlier_market_range():
    # A: the AI gave 300-400 earlier; the final "शून्य" turn gets HTTP 429.
    r = turn(ANSWERS, GROQ_FAILED, **KNOWN_TWO, known_market_price_min=300, known_market_price_max=400)
    assert (r["source"], r["answer_accepted"], r["needs_more_info"]) == ("unavailable", True, False), r
    assert (r["market_price_min"], r["market_price_max"]) == (300, 400), r
    assert r["price_warnings"] == ["cost_above_market"], r      # not "market_unavailable"
    assert (r["other_cost"], r["total_cost"]) == (0, 590), r   # C: "शून्य" is still Rs0


def test_m_a_carried_range_gives_exactly_the_live_pricing_for_that_range():
    # Same existing engine: market range, price and warnings match what the
    # live AI turn produces when the AI itself returns that range.
    for low, high in [(300, 400), (900, 1400), (600, 800)]:
        live = turn(ANSWERS, llm(other_cost=0, needs_more_info=False,
                                 market_price_min=low, market_price_max=high), **KNOWN_TWO)
        carried = turn(ANSWERS, GROQ_FAILED, **KNOWN_TWO,
                       known_market_price_min=low, known_market_price_max=high)
        assert {f: carried[f] for f in PRICE_FIELDS} == {f: live[f] for f in PRICE_FIELDS}, (low, high, carried, live)


def test_m_b_no_market_range_on_any_turn_still_says_market_unavailable():
    r = turn(ANSWERS, GROQ_FAILED, **KNOWN_TWO)
    assert (r["market_price_min"], r["market_price_max"]) == (None, None), r
    assert (r["suggested_price"], r["pricing_basis"], r["price_warnings"]) == (710, "fair_price", ["market_unavailable"]), r


def test_m_b_an_invalid_carried_range_is_treated_like_any_invalid_estimate():
    live = turn(ANSWERS, llm(other_cost=0, needs_more_info=False, market_price_min=500, market_price_max=100), **KNOWN_TWO)
    carried = turn(ANSWERS, GROQ_FAILED, **KNOWN_TWO, known_market_price_min=500, known_market_price_max=100)
    assert {f: carried[f] for f in PRICE_FIELDS} == {f: live[f] for f in PRICE_FIELDS}, (carried, live)


def test_m_d_the_live_ai_turn_still_uses_its_own_estimate():
    # D: with the AI available nothing changes — its fresh estimate is used.
    r = turn(ANSWERS, llm(other_cost=0, needs_more_info=False, market_price_min=300, market_price_max=400),
             **KNOWN_TWO, known_market_price_min=900, known_market_price_max=1400)
    assert (r["source"], r["market_price_min"], r["market_price_max"]) == ("groq_ai", 300, 400), r
    assert (r["suggested_price"], r["price_warnings"]) == (710, ["cost_above_market"]), r


def test_m_e_unreadable_answer_while_rate_limited_is_still_reasked():
    # E: a carried range never completes pricing on its own.
    r = turn(f"{DESC}. पचास रुपये. तीन घंटे. पता नहीं", GROQ_FAILED, **KNOWN_TWO,
             known_market_price_min=300, known_market_price_max=400)
    assert (r["answer_accepted"], r["needs_more_info"], r["expecting_field"], r["follow_up_question"]) == \
        (False, True, "other_cost", Q_OTHER), r
    assert (r["other_cost"], r["suggested_price"]) == (None, None), r


def test_m_route_accepts_and_uses_the_known_market_range():
    body = route(GROQ_FAILED, expecting_field="other_cost", known_material_cost=50, known_labour_time_hours=3,
                 known_market_price_min=300, known_market_price_max=400)
    assert (body["answer_accepted"], body["market_price_min"], body["market_price_max"]) == (True, 300, 400), body
    assert (body["suggested_price"], body["price_warnings"]) == (710, ["cost_above_market"]), body


# ------------------------------------------------------------
# Route level: the real /api/ai/generate-catalog response model
# ------------------------------------------------------------

def route(llm_output, **request) -> dict:
    with patch.object(gs, "call_groq_catalog_generate", return_value=llm_output):
        return generate_catalog(CatalogGenerationRequest(
            category="Pottery", voice_transcript=ANSWERS, voice_language="hi", voice_only=True,
            **request)).model_dump()


def test_route_canonical_590_market_300_400_llm_1100():
    body = route(llm(other_cost=0, needs_more_info=False, suggested_price=1100),
                 expecting_field="other_cost", known_material_cost=50, known_labour_time_hours=3)
    assert (body["needs_more_info"], body["raw_material_cost"], body["labour_cost"], body["other_cost"]) == \
        (False, 50, 540, 0), body
    assert (body["total_cost"], body["fair_price"], body["margin_percent"], body["suggested_price"],
            body["pricing_basis"]) == (590, 708, 20.0, 710, "fair_price"), body
    assert (body["market_price_min"], body["market_price_max"]) == (300, 400)
    assert body["price_warnings"] == ["cost_above_market"]
    assert "₹590" in body["price_warning_message"]
    assert body["suggested_price"] != 1100


def test_route_keeps_every_existing_field_for_flutter():
    body = route(llm(other_cost=0, needs_more_info=False),
                 expecting_field="other_cost", known_material_cost=50, known_labour_time_hours=3)
    for field in ["product_name", "description", "materials", "craft_type", "features", "keywords",
                  "english_description", "hindi_description", "suggested_price", "needs_more_info",
                  "follow_up_question", "raw_material_cost", "labour_time_hours", "labour_cost",
                  "other_cost", "market_price_min", "market_price_max", "category", "origin",
                  "source", "expecting_field"]:
        assert field in body, field
    assert isinstance(body["suggested_price"], float)  # Flutter: `suggestedPrice is num`


def test_route_completes_pricing_on_ai_failure_with_a_parsed_answer():
    body = route(GROQ_FAILED, expecting_field="other_cost", known_material_cost=50, known_labour_time_hours=3)
    assert (body["source"], body["answer_accepted"], body["needs_more_info"], body["expecting_field"]) == \
        ("unavailable", True, False, None), body
    assert (body["raw_material_cost"], body["labour_time_hours"], body["labour_cost"], body["other_cost"],
            body["suggested_price"]) == (50, 3, 540, 0, 710), body


def test_route_returns_preserved_state_on_ai_failure():
    # An answer the backend cannot read itself ("पता नहीं") is still re-asked.
    with patch.object(gs, "call_groq_catalog_generate", return_value=GROQ_FAILED):
        body = generate_catalog(CatalogGenerationRequest(
            category="Pottery", voice_transcript=f"{DESC}. पचास रुपये. तीन घंटे. पता नहीं",
            voice_language="hi", voice_only=True, expecting_field="other_cost",
            known_material_cost=50, known_labour_time_hours=3)).model_dump()
    assert body["answer_accepted"] is False
    assert (body["needs_more_info"], body["expecting_field"], body["follow_up_question"]) == (True, "other_cost", Q_OTHER), body
    assert (body["raw_material_cost"], body["labour_time_hours"], body["labour_cost"], body["suggested_price"]) == \
        (50, 3, 540, None), body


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
