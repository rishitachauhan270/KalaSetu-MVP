# ============================================================
# KALASETU - KALASATHI GOVERNMENT SCHEMES KNOWLEDGE BASE TESTS
# ============================================================
# Scheme questions are answered from data/government_schemes.json through
# the existing KalaSathi answer model (Groq mocked); everything else takes
# the unchanged normal path. No network, no web search.
#
# Run (from Backend/, or /app inside the backend container):
#     python test_government_schemes.py
# ============================================================

import json

from app.services import government_schemes_service as kb
from app.services import kalasathi_service as ks
from test_kalasathi_service import TODAY, model_json, no_search, plan_json, run_turn

VISHWAKARMA = "प्रधानमंत्री विश्वकर्मा योजना"
PMEGP = "प्रधानमंत्री रोजगार सृजन कार्यक्रम (PMEGP)"
ALL_NAMES = [s["name"] for s in kb.load_schemes()]

SCHEME_REPLY = model_json(
    reply_hi="उपलब्ध जानकारी के अनुसार प्रधानमंत्री विश्वकर्मा योजना पारंपरिक कारीगरों के लिए है। "
             "आपकी पात्रता आधिकारिक नियमों पर निर्भर करेगी।",
    reply_en="According to the available information, PM Vishwakarma is for traditional artisans. "
             "Your eligibility depends on the official rules.",
    user_text_en="Which government schemes are there?",
)


def planner_must_not_run(messages):
    raise AssertionError("a scheme question found by keywords skips the planner")


def names(schemes):
    return [s["name"] for s in schemes]


def scheme_turn(message, history=None, output=SCHEME_REPLY):
    return run_turn(output, message, history, plan=planner_must_not_run, search=no_search)


def sent_to_model(fake):
    return fake.calls[-1]["messages"][-1]["content"]


# ------------------------------------------------------------
# THE DATA
# ------------------------------------------------------------

def test_data_has_the_five_schemes_with_every_field():
    assert ALL_NAMES == [
        VISHWAKARMA, PMEGP, "क्रेडिट गारंटी योजना (CGTMSE)",
        "राष्ट्रीय हस्तशिल्प विकास कार्यक्रम (NHDP)", "प्रधानमंत्री जनजातीय विकास मिशन (PMJVM)",
    ]
    for s in kb.load_schemes():
        for field in ("name", "keywords", "topics", "who_for", "summary", "benefits",
                      "eligibility", "application_info", "info_status", "source"):
            assert field in s, (s["id"], field)
        # Never promises eligibility.
        assert "आधिकारिक" in s["eligibility"]
    # CGTMSE, NHDP and PMJVM are filled from official sources, each cited.
    by_id = {s["id"]: s for s in kb.load_schemes()}
    for scheme_id in ("cgtmse", "nhdp", "pmjvm"):
        s = by_id[scheme_id]
        assert s["info_status"] == "आधिकारिक स्रोत पर आधारित", scheme_id
        assert s["benefits"], scheme_id
        assert "https://" in s["source"] and (".gov.in" in s["source"] or "cgtmse.in" in s["source"]), scheme_id
        # Only the approved places to check/apply are named to the artisan.
        assert "myscheme.gov.in" in s["application_info"], scheme_id
        assert "https://" not in s["application_info"], scheme_id
    assert not [s["id"] for s in kb.load_schemes() if s["info_status"] == "सीमित"]


# ------------------------------------------------------------
# 1. DETECTION
# ------------------------------------------------------------

SCHEME_QUESTIONS = [
    "अभी कौन सी सरकारी योजनाएं चल रही हैं?",
    "मेरे लिए कौन सी सरकारी योजना है?",
    "कारीगरों के लिए सरकारी योजना कौन सी है?",
    "सरकार से मुझे क्या मदद मिल सकती है?",
    "क्या कारीगरों के लिए कोई योजना है?",
    "सरकारी योजना बताओ",
    "government scheme for artisans",
    "artisan ke liye government scheme kya hai?",
    "Which government schemes are available for artisans?",
    "PMEGP के बारे में बताइए",
    "प्रधानमंत्री रोजगार सृजन कार्यक्रम क्या है?",
    "sarkar se loan milega kya?",
]

NOT_SCHEME_QUESTIONS = [
    "नमस्ते",
    "मैं मिट्टी के बर्तन बनाती हूँ।",
    "दिवाली के लिए क्या बनाऊँ?",
    "मिट्टी के दीयों को पैक कैसे करूँ?",
    "मेरे उत्पाद की फोटो अच्छी कैसे लूँ?",
    "मेरी बिक्री बढ़ाने की योजना बनाओ",      # योजना = a plan
    "मैं राम विश्वकर्मा हूँ, लकड़ी का काम करता हूँ।",  # a surname, not the scheme
    "What colour scheme suits my pottery?",
]


def test_detects_scheme_questions_in_hindi_hinglish_and_english():
    for q in SCHEME_QUESTIONS:
        assert kb.is_scheme_question(q), q


def test_other_questions_are_not_scheme_questions():
    for q in NOT_SCHEME_QUESTIONS:
        assert not kb.is_scheme_question(q), q


# ------------------------------------------------------------
# 2-4. RETRIEVAL
# ------------------------------------------------------------

def test_retrieves_vishwakarma_by_name():
    assert names(kb.find_schemes("प्रधानमंत्री विश्वकर्मा योजना क्या है?")) == [VISHWAKARMA]
    assert names(kb.find_schemes("PM Vishwakarma yojana kya hai")) == [VISHWAKARMA]


def test_retrieves_pmegp_by_abbreviation_or_hindi_name():
    assert names(kb.find_schemes("PMEGP के बारे में बताइए")) == [PMEGP]
    assert names(kb.find_schemes("रोज़गार सृजन कार्यक्रम में क्या मिलता है?")) == [PMEGP]


def test_general_question_retrieves_the_artisan_schemes():
    assert names(kb.find_schemes("अभी कौन सी सरकारी योजनाएं चल रही हैं?")) == ALL_NAMES


def test_retrieves_by_need():
    assert names(kb.find_schemes("सरकार से लोन कैसे मिलेगा?")) == [VISHWAKARMA, "क्रेडिट गारंटी योजना (CGTMSE)"]
    assert names(kb.find_schemes("नया व्यवसाय शुरू करने के लिए कोई योजना?")) == [PMEGP]
    assert names(kb.find_schemes("आदिवासी कारीगरों के लिए सरकारी योजना")) == ["प्रधानमंत्री जनजातीय विकास मिशन (PMJVM)"]


def test_follow_up_uses_the_scheme_named_earlier():
    history = [
        {"role": "user", "text_hi": "PMEGP क्या है?"},
        {"role": "assistant", "text_hi": "प्रधानमंत्री रोजगार सृजन कार्यक्रम नया सूक्ष्म व्यवसाय शुरू करने से जुड़ा है।"},
    ]
    assert names(kb.find_schemes("इसकी योजना में आवेदन कैसे करें?", history)) == [PMEGP]


def test_a_scheme_not_in_the_data_retrieves_nothing():
    for q in ["किसान सम्मान निधि योजना के बारे में बताओ", "What is the PM Kisan scheme?", "मुद्रा योजना क्या है?"]:
        assert kb.find_schemes(q) == [], q


# ------------------------------------------------------------
# END TO END THROUGH THE EXISTING KALASATHI TURN
# ------------------------------------------------------------

def test_general_scheme_question_sends_only_the_retrieved_data_to_the_existing_model():
    result, fake = scheme_turn("अभी कौन सी सरकारी योजनाएं चल रही हैं?")
    assert result["status"] == "success"
    assert result["reply_hi"] == json.loads(SCHEME_REPLY)["reply_hi"]
    assert result["intent"] == "government_scheme"
    assert result["used_live_search"] is False and result["live_search_status"] == "not_needed"
    assert result["sources"] == []

    call = fake.calls[-1]
    assert call["model"] == ks.KALASATHI_MODEL  # the existing model, unchanged
    assert len(fake.calls) == 1 and fake.plan_calls == []
    user = sent_to_model(fake)
    assert user.startswith("अभी कौन सी सरकारी योजनाएं चल रही हैं?")
    assert "<scheme_data>" in user
    for name in ALL_NAMES:
        assert name in user
    assert "Use ONLY the facts in <scheme_data>" in user
    assert "Answer ONLY in simple spoken Hindi" in user
    assert "Never say the artisan is eligible" in user
    system = call["messages"][0]["content"]
    assert "GOVERNMENT SCHEME INFORMATION FOR THIS TURN" in system
    assert "LIVE RESEARCH" not in system


def test_specific_question_sends_only_that_scheme():
    _, fake = scheme_turn("PMEGP के बारे में बताइए")
    user = sent_to_model(fake)
    assert PMEGP in user and "नया सूक्ष्म व्यवसाय शुरू करने के लिए वित्तीय सहायता" in user
    for other in ALL_NAMES:
        if other != PMEGP:
            assert other not in user, other


def test_official_details_reach_the_model_but_not_the_source_links():
    _, fake = scheme_turn("CGTMSE क्या है?")
    user = sent_to_model(fake)
    assert "क्रेडिट गारंटी योजना (CGTMSE)" in user
    assert "जानकारी का स्तर: आधिकारिक स्रोत पर आधारित" in user
    assert "बिना गिरवी" in user and "कृषि" in user
    assert "जानकारी का स्तर: सीमित" not in user
    assert "https://" not in user  # source links stay in the data file


def test_hinglish_question_is_answered_from_the_data_in_hindi():
    result, fake = scheme_turn("artisan ke liye government scheme kya hai?")
    assert result["status"] == "success" and result["intent"] == "government_scheme"
    assert "<scheme_data>" in sent_to_model(fake)
    assert "Answer ONLY in simple spoken Hindi" in sent_to_model(fake)


def test_english_question_still_requires_a_hindi_answer():
    _, fake = scheme_turn("Which government schemes are available for artisans?")
    user = sent_to_model(fake)
    assert "even if the artisan asked in English or Hinglish" in user
    assert VISHWAKARMA in user
    # An English-only reply_hi is rejected by the existing Hindi check.
    english_only = model_json(reply_hi="PM Vishwakarma is for artisans.", reply_en="x", user_text_en="x")
    result, _ = scheme_turn("Which government schemes are available for artisans?", output=english_only)
    assert result["status"] == "error"


def test_unknown_scheme_gets_the_honest_reply_without_any_model_call():
    result, fake = scheme_turn("किसान सम्मान निधि योजना के बारे में बताओ")
    assert result["status"] == "success"
    assert result["reply_hi"] == kb.NOT_FOUND_REPLY_HI
    assert result["reply_hi"].startswith("मुझे इस सवाल के लिए उपलब्ध सरकारी योजना जानकारी में पर्याप्त जानकारी नहीं मिली।")
    assert result["model"] is None
    assert fake.calls == [] and fake.plan_calls == []


def test_scheme_answer_names_no_other_website():
    reply = model_json(reply_hi="प्रधानमंत्री विश्वकर्मा योजना के लिए pmvishwakarma.gov.in पर जाएँ या myscheme.gov.in देखें।",
                       reply_en="Visit pmvishwakarma.gov.in or check myscheme.gov.in.", user_text_en="x")
    result, _ = scheme_turn("विश्वकर्मा योजना में आवेदन कैसे करें?", output=reply)
    assert "pmvishwakarma.gov.in" not in result["reply_hi"]
    assert "myscheme.gov.in" in result["reply_hi"]


def test_planner_scheme_intent_also_uses_the_data_never_web_search():
    # A follow-up the keywords miss; the planner calls it a scheme question.
    history = [{"role": "assistant", "text_hi": "प्रधानमंत्री विश्वकर्मा योजना कारीगरों के लिए है।"}]
    result, fake = run_turn(SCHEME_REPLY, "इसके लिए आवेदन कैसे करें?", history,
                            plan=plan_json("government_scheme", True, "PM Vishwakarma apply"), search=no_search)
    assert result["status"] == "success" and result["intent"] == "government_scheme"
    assert VISHWAKARMA in sent_to_model(fake)
    assert result["used_live_search"] is False


def test_rate_limited_scheme_answer_falls_back_once_to_the_existing_fallback_model():
    replies = iter([None, SCHEME_REPLY])
    result, fake = run_turn(lambda m: next(replies), "सरकारी योजना बताओ", plan=planner_must_not_run, search=no_search)
    assert result["status"] == "success" and result["model"] == ks.KALASATHI_FALLBACK_MODEL
    assert [c["model"] for c in fake.calls] == [ks.KALASATHI_MODEL, ks.KALASATHI_FALLBACK_MODEL]


# ------------------------------------------------------------
# 8-9. EVERYTHING ELSE IS UNCHANGED
# ------------------------------------------------------------

def test_non_scheme_questions_take_the_unchanged_normal_path():
    for q in NOT_SCHEME_QUESTIONS:
        result, fake = run_turn(model_json(), q, search=no_search)
        assert result["status"] == "success", q
        assert len(fake.plan_calls) == 1, q  # the planner runs as before
        messages = fake.calls[-1]["messages"]
        assert messages[-1]["content"] == q.strip(), q  # nothing added to the question
        assert messages[0]["content"] == ks.build_system_prompt(TODAY), q
        assert "<scheme_data>" not in json.dumps(messages, ensure_ascii=False), q


def test_trend_questions_still_use_live_research():
    from test_kalasathi_service import FakeSearch
    search = FakeSearch({"content": "- CURRENT (Sept 2026): diyas in demand", "sources": []})
    result, _ = run_turn(model_json(reply_hi="हाल की जानकारी के अनुसार दीयों की मांग है।"),
                         "दिवाली के लिए क्या बनाऊँ?",
                         plan=plan_json("market_trend", True, "pottery diwali demand"), search=search)
    assert len(search.calls) == 1
    assert result["live_search_status"] == "success"


def test_knowledge_base_section_only_on_scheme_turns():
    assert "GOVERNMENT SCHEME INFORMATION" not in ks.build_system_prompt(TODAY)
    assert "GOVERNMENT SCHEME INFORMATION" not in ks.build_system_prompt(TODAY, live_status="success")
    assert "GOVERNMENT SCHEME INFORMATION" in ks.build_system_prompt(TODAY, live_status="knowledge_base")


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
