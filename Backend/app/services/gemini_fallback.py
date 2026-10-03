# ============================================================
# KALASETU - GEMINI FALLBACK FOR STRUCTURED CATALOGUE CALLS
# ============================================================
# Used ONLY when the primary Groq call fails with a temporary/provider
# error (HTTP 429, 5xx, timeout/connection) — see
# gemini_service.call_groq_catalog_generate(). Same prompt, same JSON
# schema: Gemini returns the same JSON text Groq would, so every caller
# (catalogue parsing, the deterministic pricing engine, Flutter) is
# unchanged and never sees which provider answered.
#
# One attempt, no retry. The key is read from GEMINI_API_KEY and sent only
# in the x-goog-api-key header — never in the URL, never logged.
# ============================================================

import json
import os
import urllib.error
import urllib.request

GEMINI_ENDPOINT = "https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent"
GEMINI_TIMEOUT_SECONDS = 30


def _gemini_key() -> str:
    return os.getenv("GEMINI_API_KEY", "").strip()


def _gemini_model() -> str:
    # The configured GEMINI_MODEL (verified available on this key's free tier).
    return os.getenv("GEMINI_MODEL", "").strip()


def to_gemini_schema(schema: dict) -> dict:
    """
    The JSON Schema used for Groq Structured Outputs, as a Gemini
    responseSchema (OpenAPI subset): ["integer", "null"] -> integer +
    nullable; no additionalProperties/strict/name; property order kept.
    """
    out: dict = {}
    kind = schema.get("type")
    if isinstance(kind, list):
        non_null = [t for t in kind if t != "null"]
        out["type"] = non_null[0] if non_null else "string"
        if "null" in kind:
            out["nullable"] = True
    elif kind:
        out["type"] = kind
    if "enum" in schema:
        out["enum"] = schema["enum"]
    if "items" in schema:
        out["items"] = to_gemini_schema(schema["items"])
    if "properties" in schema:
        out["properties"] = {name: to_gemini_schema(sub) for name, sub in schema["properties"].items()}
        out["propertyOrdering"] = list(schema["properties"])
    if "required" in schema:
        out["required"] = list(schema["required"])
    return out


def call_gemini_structured(
    prompt: str,
    system_instruction: str,
    json_schema: dict,
    max_output_tokens: int = 2048,
) -> str:
    """
    One Gemini generateContent call with the same system instruction, prompt
    and JSON schema as the Groq call it replaces. Returns the JSON text
    (validated to be a JSON object), or "" on ANY failure.
    """
    api_key, model = _gemini_key(), _gemini_model()
    if not api_key or not model:
        print("[KalaSetu AI] Gemini fallback not configured; using existing fallback.")
        return ""

    payload = {
        "systemInstruction": {"parts": [{"text": system_instruction}]},
        "contents": [{"role": "user", "parts": [{"text": prompt}]}],
        "generationConfig": {
            "temperature": 0.2,
            "maxOutputTokens": max_output_tokens,
            "responseMimeType": "application/json",
            "responseSchema": to_gemini_schema(json_schema.get("schema") or {}),
        },
    }
    req = urllib.request.Request(
        GEMINI_ENDPOINT.format(model=model),
        data=json.dumps(payload).encode("utf-8"),
        headers={"Content-Type": "application/json", "x-goog-api-key": api_key},
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=GEMINI_TIMEOUT_SECONDS) as response:
            data = json.loads(response.read().decode("utf-8"))
    except urllib.error.HTTPError as e:
        print(f"[KalaSetu AI] Gemini fallback failed with HTTP {e.code}; using existing fallback.")
        return ""
    except Exception as e:  # timeout, connection error, bad body
        print(f"[KalaSetu AI] Gemini fallback failed ({type(e).__name__}); using existing fallback.")
        return ""

    try:
        candidate = data["candidates"][0]
        text = "".join(part.get("text", "") for part in candidate["content"]["parts"])
        parsed = json.loads(text)
    except (KeyError, IndexError, TypeError, ValueError):
        print("[KalaSetu AI] Gemini fallback returned no usable JSON; using existing fallback.")
        return ""
    if not isinstance(parsed, dict):
        print("[KalaSetu AI] Gemini fallback returned no usable JSON; using existing fallback.")
        return ""

    print("[KalaSetu AI] Gemini fallback succeeded.")
    return json.dumps(parsed, ensure_ascii=False)
