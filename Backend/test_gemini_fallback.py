# ============================================================
# KALASETU - GROQ -> GEMINI FALLBACK TESTS
# ============================================================
# The catalogue/pricing AI call tries Groq first and Gemini ONCE only on a
# temporary provider failure (429, 5xx, timeout/connection). Both providers
# are faked at urllib (no network, fake keys); the real catalogue and
# deterministic pricing code runs on top.
#
# Run (from Backend/, or /app inside the backend container):
#     python test_gemini_fallback.py
# ============================================================

import contextlib
import io
import json
import os
import urllib.error
from unittest.mock import patch

from app.services import gemini_fallback
from app.services import gemini_service as gs
from test_pricing_flow import ANSWERS, DESC, KNOWN_TWO, Q_OTHER, llm

FAKE_GROQ_KEY = "gsk_FAKE_groq_key_never_printed_0123456789"
FAKE_GEMINI_KEY = "AIzaFAKE_gemini_key_never_printed_987654"
ENV = {"GROQ_API_KEY": FAKE_GROQ_KEY, "GEMINI_API_KEY": FAKE_GEMINI_KEY, "GEMINI_MODEL": "gemini-test-model"}

# Everything printed during every test, checked for keys at the end.
_ALL_OUTPUT: list[str] = []


class _Body(io.BytesIO):
    def __enter__(self):
        return self

    def __exit__(self, *exc):
        return False


def _http_error(url, code):
    return urllib.error.HTTPError(url, code, "error", {}, io.BytesIO(b'{"error": {"message": "x"}}'))


class FakeProviders:
    """urlopen stand-in: `groq` / `gemini` are lists of outcomes, consumed in
    order. An outcome is a JSON content string (success), an int (HTTP error)
    or an Exception instance (raised)."""

    def __init__(self, groq, gemini=()):
        self.groq = list(groq)
        self.gemini = list(gemini)
        self.groq_calls = []
        self.gemini_calls = []

    def __call__(self, req, timeout=None):
        url = req.full_url
        if "api.groq.com" in url:
            self.groq_calls.append(req)
            outcome = self.groq.pop(0)
            if isinstance(outcome, int):
                raise _http_error(url, outcome)
            if isinstance(outcome, Exception):
                raise outcome
            return _Body(json.dumps({"choices": [{"message": {"content": outcome}}]}).encode())
        if "generativelanguage.googleapis.com" in url:
            self.gemini_calls.append(req)
            outcome = self.gemini.pop(0)
            if isinstance(outcome, int):
                raise _http_error(url, outcome)
            if isinstance(outcome, Exception):
                raise outcome
            return _Body(json.dumps({"candidates": [{"content": {"parts": [{"text": outcome}]}}]}).encode())
        raise AssertionError(f"unexpected URL {url}")


def run(fake, **kw):
    """The real voice catalogue/pricing turn, both providers faked."""
    log = io.StringIO()
    with patch.dict(os.environ, ENV), patch("urllib.request.urlopen", fake), contextlib.redirect_stdout(log):
        result = gs._generate_voice_only_catalog(
            category="Pottery", voice_transcript=kw.pop("transcript", ANSWERS), voice_language="hi",
            craft_type="Pottery", estimated_cost=None, image_bytes=None, **kw)
    _ALL_OUTPUT.append(log.getvalue())
    return result, log.getvalue()


FINAL_OK = llm(other_cost=0, needs_more_info=False)  # market 300-400 (llm default)


# ------------------------------------------------------------
# 1 / 4. Groq succeeds -> Gemini never called, behaviour unchanged
# ------------------------------------------------------------

def test_01_groq_success_never_calls_gemini():
    fake = FakeProviders(groq=[FINAL_OK])
    r, log = run(fake, **KNOWN_TWO)
    assert len(fake.groq_calls) == 1 and fake.gemini_calls == []
    assert "Gemini" not in log


def test_04_groq_success_result_is_exactly_the_existing_one():
    fake = FakeProviders(groq=[FINAL_OK])
    via_http, _ = run(fake, **KNOWN_TWO)
    with patch.object(gs, "call_groq_catalog_generate", return_value=FINAL_OK):
        direct = gs._generate_voice_only_catalog(
            category="Pottery", voice_transcript=ANSWERS, voice_language="hi",
            craft_type="Pottery", estimated_cost=None, image_bytes=None, **KNOWN_TWO)
    assert via_http == direct
    assert (via_http["source"], via_http["suggested_price"], via_http["market_price_min"]) == ("groq_ai", 710, 300)


# ------------------------------------------------------------
# 2 / 3. Temporary Groq failures -> Gemini tried once
# ------------------------------------------------------------

def test_02_groq_429_calls_gemini_once():
    fake = FakeProviders(groq=[429], gemini=[FINAL_OK])
    r, log = run(fake, **KNOWN_TWO)
    assert (len(fake.groq_calls), len(fake.gemini_calls)) == (1, 1)  # no Groq retry, no loop
    assert "Groq request failed (HTTP 429); trying Gemini fallback." in log
    assert "Gemini fallback succeeded." in log
    assert r["source"] == "groq_ai" and r["needs_more_info"] is False


def test_03_groq_server_error_after_its_retry_calls_gemini():
    fake = FakeProviders(groq=[503, 503], gemini=[FINAL_OK])
    r, log = run(fake, **KNOWN_TWO)
    assert (len(fake.groq_calls), len(fake.gemini_calls)) == (2, 1)  # existing single Groq retry kept
    assert "HTTP 5xx" in log and r["needs_more_info"] is False


def test_03_groq_timeout_or_connection_failure_calls_gemini():
    for error in [TimeoutError("timed out"), urllib.error.URLError("connection refused")]:
        fake = FakeProviders(groq=[error], gemini=[FINAL_OK])
        r, log = run(fake, **KNOWN_TWO)
        assert len(fake.gemini_calls) == 1, error
        assert "timeout/connection error" in log and r["needs_more_info"] is False


def test_03_non_temporary_groq_failures_never_call_gemini():
    # Malformed request, auth/config problems: not hidden by another provider.
    for status in [400, 401, 403, 404]:
        fake = FakeProviders(groq=[status], gemini=[FINAL_OK])
        r, _ = run(fake, **KNOWN_TWO)
        assert fake.gemini_calls == [], status
        assert r["source"] == "unavailable", status
    # Groq answered but with unusable content: also not a provider failure.
    fake = FakeProviders(groq=[""], gemini=[FINAL_OK])
    run(fake, **KNOWN_TWO)
    assert fake.gemini_calls == []
    # No Groq key configured: existing behaviour, no Gemini.
    fake = FakeProviders(groq=[], gemini=[FINAL_OK])
    with patch.dict(os.environ, {**ENV, "GROQ_API_KEY": ""}), patch("urllib.request.urlopen", fake), \
            contextlib.redirect_stdout(io.StringIO()):
        gs.call_groq_catalog_generate(prompt="p", system_instruction="s", json_schema=gs._VOICE_ONLY_JSON_SCHEMA)
    assert fake.gemini_calls == []


# ------------------------------------------------------------
# 5 / 6. Normalisation and both-fail
# ------------------------------------------------------------

def test_05_gemini_answer_has_exactly_the_groq_response_structure():
    groq, _ = run(FakeProviders(groq=[FINAL_OK]), **KNOWN_TWO)
    gemini, _ = run(FakeProviders(groq=[429], gemini=[FINAL_OK]), **KNOWN_TWO)
    assert gemini == groq  # same keys AND values: Flutter cannot tell the difference
    # The Gemini request reused the same prompt, system instruction and schema.
    fake = FakeProviders(groq=[429], gemini=[FINAL_OK])
    run(fake, **KNOWN_TWO)
    groq_body = json.loads(fake.groq_calls[0].data)
    gemini_body = json.loads(fake.gemini_calls[0].data)
    assert gemini_body["contents"][0]["parts"][0]["text"] == groq_body["messages"][1]["content"]
    assert gemini_body["systemInstruction"]["parts"][0]["text"] == groq_body["messages"][0]["content"]
    config = gemini_body["generationConfig"]
    assert config["responseMimeType"] == "application/json"
    assert set(config["responseSchema"]["required"]) == set(gs._VOICE_ONLY_JSON_SCHEMA["schema"]["required"])
    assert config["responseSchema"]["properties"]["other_cost"] == {"type": "number", "nullable": True}
    assert config["maxOutputTokens"] == groq_body["max_completion_tokens"]


def test_05_typed_catalogue_flow_also_falls_back():
    full = json.dumps({
        "product_name": "Blue Vase", "description": "d", "materials": "Clay", "craft_type": "Pottery",
        "features": [], "keywords": ["#a"], "english_description": "d", "hindi_description": "द",
        "suggested_price": 900, "raw_material_cost": None, "labour_cost": None,
        "needs_more_info": False, "follow_up_question": None,
    })
    fake = FakeProviders(groq=[429], gemini=[full])
    with patch.dict(os.environ, ENV), patch("urllib.request.urlopen", fake), contextlib.redirect_stdout(io.StringIO()):
        r = gs.generate_product_catalog(category="Pottery", basic_info="blue clay vase")
    assert (r["source"], r["product_name"], len(fake.gemini_calls)) == ("groq_ai", "Blue Vase", 1)


def test_06_groq_429_and_gemini_failure_use_the_existing_fallback():
    for gemini_failure in [429, 500, TimeoutError("t"), "not json"]:
        fake = FakeProviders(groq=[429], gemini=[gemini_failure])
        r, log = run(fake, **KNOWN_TWO)
        assert len(fake.gemini_calls) == 1, gemini_failure                    # once, no loop
        assert len(fake.groq_calls) == 1, gemini_failure                      # Groq not retried
        assert "using existing fallback" in log, gemini_failure
        # Exactly the existing rate-limit fallback: parsed "शून्य" kept, priced.
        assert (r["source"], r["answer_accepted"], r["other_cost"], r["suggested_price"]) == \
            ("unavailable", True, 0, 710), (gemini_failure, r)


# ------------------------------------------------------------
# 7 / 8. Market range
# ------------------------------------------------------------

def test_07_groq_fails_gemini_market_range_is_used():
    gemini_answer = llm(other_cost=0, needs_more_info=False, market_price_min=600, market_price_max=800)
    r, _ = run(FakeProviders(groq=[429], gemini=[gemini_answer]), **KNOWN_TWO)
    assert (r["market_price_min"], r["market_price_max"]) == (600, 800), r
    # Through the same pricing engine as a Groq answer with that range.
    with patch.object(gs, "call_groq_catalog_generate", return_value=gemini_answer):
        groq_same = gs._generate_voice_only_catalog(
            category="Pottery", voice_transcript=ANSWERS, voice_language="hi",
            craft_type="Pottery", estimated_cost=None, image_bytes=None, **KNOWN_TWO)
    for f in ("suggested_price", "pricing_basis", "price_warnings", "total_cost", "fair_price"):
        assert r[f] == groq_same[f], f


def test_08_both_fail_keeps_the_earlier_market_range():
    r, _ = run(FakeProviders(groq=[429], gemini=[429]), **KNOWN_TWO,
               known_market_price_min=300, known_market_price_max=400)
    assert (r["source"], r["market_price_min"], r["market_price_max"]) == ("unavailable", 300, 400), r
    assert r["price_warnings"] == ["cost_above_market"], r


# ------------------------------------------------------------
# 9 / 10. Cost answers
# ------------------------------------------------------------

def test_09_shunya_is_zero_whichever_provider_answers():
    misread = llm(other_cost=50, needs_more_info=False)  # an LLM re-using the Rs50 material answer
    for groq, gemini in [([misread], []), ([429], [misread]), ([429], [429])]:
        r, _ = run(FakeProviders(groq=groq, gemini=gemini), **KNOWN_TWO)
        assert (r["other_cost"], r["total_cost"]) == (0, 590), (groq, gemini, r)


def test_10_unreadable_answer_is_still_reasked_with_gemini():
    unreadable = f"{DESC}. पचास रुपये. तीन घंटे. पता नहीं"
    gemini_answer = llm(other_cost=None, needs_more_info=True)
    r, _ = run(FakeProviders(groq=[429], gemini=[gemini_answer]), transcript=unreadable, **KNOWN_TWO)
    assert (r["needs_more_info"], r["expecting_field"], r["follow_up_question"], r["other_cost"]) == \
        (True, "other_cost", Q_OTHER, None), r
    # Both failing: the existing unreadable-answer re-ask.
    r, _ = run(FakeProviders(groq=[429], gemini=[503]), transcript=unreadable, **KNOWN_TWO)
    assert (r["answer_accepted"], r["expecting_field"], r["follow_up_question"]) == (False, "other_cost", Q_OTHER), r


# ------------------------------------------------------------
# Schema conversion and secrets
# ------------------------------------------------------------

def test_schema_conversion_keeps_every_field_and_nullability():
    for schema in (gs._VOICE_ONLY_JSON_SCHEMA, gs._FULL_CATALOG_JSON_SCHEMA):
        out = gemini_fallback.to_gemini_schema(schema["schema"])
        assert out["propertyOrdering"] == list(schema["schema"]["properties"])
        assert out["required"] == schema["schema"]["required"]
        for name, sub in schema["schema"]["properties"].items():
            kind = sub["type"]
            assert out["properties"][name].get("nullable", False) == (isinstance(kind, list) and "null" in kind), name
        assert "additionalProperties" not in json.dumps(out)


def test_gemini_not_configured_is_a_quiet_failure():
    with patch.dict(os.environ, {**ENV, "GEMINI_API_KEY": ""}), contextlib.redirect_stdout(io.StringIO()) as log:
        assert gemini_fallback.call_gemini_structured("p", "s", gs._VOICE_ONLY_JSON_SCHEMA) == ""
    assert "not configured" in log.getvalue()


def test_14_no_key_in_urls_logs_or_output():
    fake = FakeProviders(groq=[429], gemini=[FINAL_OK])
    run(fake, **KNOWN_TWO)
    gemini_req = fake.gemini_calls[0]
    assert FAKE_GEMINI_KEY not in gemini_req.full_url and "key=" not in gemini_req.full_url
    assert gemini_req.get_header("X-goog-api-key") == FAKE_GEMINI_KEY  # header only
    for output in _ALL_OUTPUT:
        assert FAKE_GEMINI_KEY not in output and FAKE_GROQ_KEY not in output
        assert "Authorization" not in output and "x-goog-api-key" not in output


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
