# ============================================================
# KALASETU - GOOGLE GEMINI NLP & LLM SERVICE
# ============================================================
# Connects to Google Gemini API for:
# 1. Product Digitization (craft title, storytelling description, tags, fair pricing)
# 2. KalaSathi Conversational AI Assistant
#
# CATALOG-GENERATION PROVIDER MIGRATION (Gemini -> Groq):
# _generate_voice_only_catalog() and generate_product_catalog()'s live LLM
# call now go through Groq (call_groq_catalog_generate(), below) instead of
# Gemini, using Groq's Structured Outputs (a JSON Schema) so a successful
# response is guaranteed to be valid, complete JSON — this is what actually
# fixes the "Unterminated string"/truncated-JSON failures previously seen.
# Everything else in this file (kalasathi_chat_response(), digitize_craft_
# listing(), call_gemini_generate() itself) is untouched and still uses
# Gemini via GEMINI_API_KEY/GEMINI_MODEL.
# ============================================================

import base64
import json
import os
import re
import urllib.error
import urllib.request

from . import gemini_fallback

def _get_gemini_key() -> str:
    return os.getenv("GEMINI_API_KEY", "").strip()


def _get_gemini_model() -> str:
    return os.getenv("GEMINI_MODEL", "gemini-1.5-flash").strip()


def _get_groq_key() -> str:
    return os.getenv("GROQ_API_KEY", "").strip()


def _get_groq_model() -> str:
    return os.getenv("GROQ_MODEL", "openai/gpt-oss-120b").strip()


# AI Dynamic Pricing Assistant: every price NUMBER (labour cost, total cost,
# fair price, suggested price, market-range validation) and the check of an
# artisan-stated selling price live in the deterministic pricing_service —
# the single source of truth, including the labour-rate configuration and
# the selling-price word list. This module only asks the LLM for catalogue
# text, the three raw cost facts, a market-range ESTIMATE and whether a
# selling price was stated; it never lets the LLM decide a price.
from .cost_answer_parser import current_answer, parse_cost_answer
from .pricing_service import (
    PricingResult,
    calculate_pricing,
    verify_stated_price,
)


def _plain_number(value):
    """Decimal -> int/float for the JSON response (the route's coercers take numbers)."""
    if value is None:
        return None
    return int(value) if value == value.to_integral_value() else float(value)


def _pricing_response_fields(pricing: PricingResult) -> dict:
    """The deterministic pricing result as response fields. market_price_*
    are the VALIDATED range the price was computed from (null if unusable)."""
    return {
        "labour_cost": _plain_number(pricing.labour_cost),
        "total_cost": _plain_number(pricing.total_cost),
        "fair_price": _plain_number(pricing.fair_price),
        "margin_percent": pricing.margin_percent,
        "market_price_min": _plain_number(pricing.market_min),
        "market_price_max": _plain_number(pricing.market_max),
        "suggested_price": _plain_number(pricing.suggested_price),
        "pricing_basis": pricing.pricing_basis,
        "price_warnings": pricing.warning_codes,
        "price_warning_message": " ".join(w.message for w in pricing.warnings) or None,
    }


# AI Dynamic Pricing Assistant — the ONE deterministic pricing state machine,
# shared by the live-AI path and the AI-unavailable fallback path of
# _generate_voice_only_catalog(). The fixed, Python-authored Hindi question
# for each cost field, asked strictly in this priority order.
_PRICING_QUESTIONS = {
    "raw_material_cost": "इस उत्पाद को बनाने में सामग्री पर कितने रुपये खर्च हुए?",
    "labour_time_hours": "इस उत्पाद को बनाने में कितना समय लगा? कृपया घंटे में बताएं।",
    "other_cost": "इसके अलावा कोई और खर्च हुआ है? अगर नहीं, तो शून्य बताएं।",
}


# Asked when the AI could not process the very first (description) turn.
_RETRY_DESCRIPTION_QUESTION = "माफ़ कीजिए, अभी AI से जवाब नहीं मिला। कृपया अपने उत्पाद के बारे में फिर से बताएं।"


def _next_missing_pricing_field(raw_material_cost, labour_time_hours, other_cost) -> str | None:
    """First still-unknown cost field in priority order, or None once all three are known."""
    def known(value) -> bool:
        return isinstance(value, (int, float)) and not isinstance(value, bool) and value >= 0

    if not known(raw_material_cost):
        return "raw_material_cost"
    if not known(labour_time_hours):
        return "labour_time_hours"
    if not known(other_cost):
        return "other_cost"
    return None


# Exact field set _generate_voice_only_catalog() (STAGE 1, voice-only) asks
# for. `strict: true` + `additionalProperties: false` + every property
# listed in `required` (nullable fields use a ["type", "null"] union rather
# than being omitted) is what makes a successful Groq response guaranteed
# to be complete, valid JSON matching this exact shape.
_VOICE_ONLY_JSON_SCHEMA = {
    "name": "voice_only_catalog",
    "strict": True,
    "schema": {
        "type": "object",
        "properties": {
            "product_name": {"type": "string"},
            "description": {"type": "string"},
            "materials": {"type": "string"},
            "features": {"type": "array", "items": {"type": "string"}},
            "keywords": {"type": "array", "items": {"type": "string"}},
            "category": {"type": "string"},
            "origin": {"type": "string"},
            # AI Dynamic Pricing Assistant fields. labour_cost is
            # deliberately NOT asked of Groq — the LLM is never asked to do
            # arithmetic; it extracts labour_time_hours (what the artisan
            # actually said), and labour_cost is computed in Python
            # (pricing_service: labour_time_hours x labour rate) after the
            # response is parsed, then injected into the returned dict so
            # existing callers reading "labour_cost" keep working unchanged.
            "labour_time_hours": {"type": ["number", "null"]},
            "other_cost": {"type": ["number", "null"]},
            # LLM-ESTIMATED comparable market price range for this specific
            # product — there is no live marketplace/pricing-data source in
            # this project. Never a live/verified figure; must be surfaced
            # to the artisan clearly labeled as an AI estimate, never as
            # real-time market data.
            "market_price_min": {"type": ["integer", "null"]},
            "market_price_max": {"type": ["integer", "null"]},
            # ONLY the selling price the artisan explicitly said, else null.
            # Never authoritative: pricing_service.verify_stated_price must
            # find that number in the artisan's own words. The LLM is never
            # asked to suggest a selling price at all.
            "stated_selling_price": {"type": ["integer", "null"]},
            "raw_material_cost": {"type": ["integer", "null"]},
            "needs_more_info": {"type": "boolean"},
            "follow_up_question": {"type": ["string", "null"]},
        },
        "required": [
            "product_name", "description", "materials", "features",
            "keywords", "category", "origin", "labour_time_hours",
            "other_cost", "market_price_min", "market_price_max",
            "stated_selling_price", "raw_material_cost", "needs_more_info",
            "follow_up_question",
        ],
        "additionalProperties": False,
    },
}

# Exact field set generate_product_catalog()'s non-voice-only (typed-text
# "Generate Product with AI") path asks for.
_FULL_CATALOG_JSON_SCHEMA = {
    "name": "full_catalog",
    "strict": True,
    "schema": {
        "type": "object",
        "properties": {
            "product_name": {"type": "string"},
            "description": {"type": "string"},
            "materials": {"type": "string"},
            "craft_type": {"type": "string"},
            "features": {"type": "array", "items": {"type": "string"}},
            "keywords": {"type": "array", "items": {"type": "string"}},
            "english_description": {"type": "string"},
            "hindi_description": {"type": "string"},
            "suggested_price": {"type": "integer"},
            "raw_material_cost": {"type": ["integer", "null"]},
            "labour_cost": {"type": ["integer", "null"]},
            "needs_more_info": {"type": "boolean"},
            "follow_up_question": {"type": ["string", "null"]},
        },
        "required": [
            "product_name", "description", "materials", "craft_type",
            "features", "keywords", "english_description", "hindi_description",
            "suggested_price", "raw_material_cost", "labour_cost",
            "needs_more_info", "follow_up_question",
        ],
        "additionalProperties": False,
    },
}


def call_groq_catalog_generate(
    prompt: str,
    system_instruction: str,
    json_schema: dict,
    max_completion_tokens: int = 2048,
) -> str:
    """
    Direct REST call to Groq's OpenAI-compatible chat completions endpoint
    (catalog generation ONLY — kalasathi_chat_response() and every other
    Gemini caller in this file are untouched and keep using
    call_gemini_generate()).

    Uses Structured Outputs (`response_format: json_schema`, `strict:
    true`) rather than relying on prompt instructions + a bare
    `json.loads()` — a successful response is guaranteed to be complete,
    valid JSON matching `json_schema`, which is what actually fixes the
    "Unterminated string"/truncated-JSON failures previously seen from
    free-form prompting.

    Text-only: never sends image bytes. Groq's selected model here has no
    vision input; pretending otherwise would let the prompt claim visual
    detail the model never actually saw.

    Returns "" on ANY failure (missing key, HTTP error, timeout, malformed
    response) so callers fall back exactly as they already do for a
    missing/failed Gemini call. Never logs the API key. At most one retry,
    and only for a transient 5xx/network failure — HTTP 429 (rate limit) is
    never retried on Groq. On a temporary provider failure (429, 5xx after
    that retry, timeout/connection) Gemini is tried ONCE with the same
    prompt and schema (gemini_fallback.py); "" only if that fails too.
    """
    content, failure = _call_groq_chat_with_status(
        messages=[
            {"role": "system", "content": system_instruction},
            {"role": "user", "content": prompt},
        ],
        json_schema=json_schema,
        max_completion_tokens=max_completion_tokens,
    )
    if content or failure not in GEMINI_FALLBACK_FAILURES:
        return content

    # Groq hit a temporary/provider failure: one attempt on Gemini with the
    # same prompt and JSON schema (same JSON shape for every caller). No
    # retry loop — if Gemini fails too, "" -> the existing fallback.
    print(f"[KalaSetu AI] Groq request failed ({GEMINI_FALLBACK_FAILURES[failure]}); trying Gemini fallback.")
    return gemini_fallback.call_gemini_structured(
        prompt=prompt,
        system_instruction=system_instruction,
        json_schema=json_schema,
        max_output_tokens=max_completion_tokens,
    )


# Groq failures for which another provider may answer: rate limit, server
# error (after the existing one retry), timeout/connection. Never a
# malformed request (400), auth/config problem or unparseable answer.
GEMINI_FALLBACK_FAILURES = {
    "rate_limited": "HTTP 429",
    "server_error": "HTTP 5xx",
    "network": "timeout/connection error",
}


def call_groq_chat(
    messages: list[dict],
    json_schema: dict,
    model: str | None = None,
    temperature: float = 0.2,
    max_completion_tokens: int = 2048,
    reasoning_effort: str | None = None,
) -> str:
    """
    The shared Groq Structured Outputs call behind
    call_groq_catalog_generate() and KalaSathi (kalasathi_service.py), for
    callers that need a full multi-turn `messages` list.

    Same contract as call_groq_catalog_generate(): returns the JSON content
    string, or "" on ANY failure. `model` defaults to GROQ_MODEL;
    `reasoning_effort` is only sent when given, so the catalogue payload is
    exactly what it was before this helper existed.
    """
    return _call_groq_chat_with_status(
        messages=messages,
        json_schema=json_schema,
        model=model,
        temperature=temperature,
        max_completion_tokens=max_completion_tokens,
        reasoning_effort=reasoning_effort,
    )[0]


def _call_groq_chat_with_status(
    messages: list[dict],
    json_schema: dict,
    model: str | None = None,
    temperature: float = 0.2,
    max_completion_tokens: int = 2048,
    reasoning_effort: str | None = None,
) -> tuple[str, str | None]:
    """
    call_groq_chat() plus WHY it failed: (content, None) on success, or
    ("", failure) with failure "rate_limited" / "server_error" / "network"
    (temporary provider failures) or "other" (not configured, bad request,
    auth, unparseable response...). Same request, retries and logs.
    """
    api_key = _get_groq_key()
    if not api_key:
        return "", "other"

    payload = {
        "model": model or _get_groq_model(),
        "messages": messages,
        "temperature": temperature,
        "max_completion_tokens": max_completion_tokens,
        "response_format": {
            "type": "json_schema",
            "json_schema": json_schema,
        },
    }
    if reasoning_effort:
        payload["reasoning_effort"] = reasoning_effort

    headers = {
        "Content-Type": "application/json",
        "Authorization": f"Bearer {api_key}",
        # Groq's endpoint sits behind Cloudflare, which blocks urllib's
        # default "Python-urllib/x.y" User-Agent outright (HTTP 403,
        # Cloudflare error 1010) before the request ever reaches Groq.
        "User-Agent": "KalaSetu-Backend/1.0",
    }

    def _attempt() -> str:
        req = urllib.request.Request(
            "https://api.groq.com/openai/v1/chat/completions",
            data=json.dumps(payload).encode("utf-8"),
            headers=headers,
            method="POST",
        )
        with urllib.request.urlopen(req, timeout=20) as response:
            res_data = json.loads(response.read().decode("utf-8"))
            choices = res_data.get("choices", [])
            if choices:
                return choices[0].get("message", {}).get("content", "") or ""
        return ""

    def _done(content: str) -> tuple[str, str | None]:
        return content, (None if content else "other")

    try:
        return _done(_attempt())
    except urllib.error.HTTPError as e:
        if e.code == 429:
            print("[KalaSetu Groq] API call exception: HTTP 429 rate limited — falling back, no retry")
            return "", "rate_limited"
        if e.code >= 500:
            print(f"[KalaSetu Groq] API call exception: HTTP {e.code}, retrying once")
            try:
                return _done(_attempt())
            except Exception as retry_e:
                print(f"[KalaSetu Groq] Retry also failed: {type(retry_e).__name__}: {retry_e}")
                return "", _failure_kind(retry_e)
        if e.code == 400 and _is_tool_use_failed(e):
            recovered = _recover_tool_use_failed(e, json_schema.get("name"))
            if recovered:
                print("[KalaSetu Groq] HTTP 400 tool_use_failed — recovered the structured answer")
                return recovered, None
            print("[KalaSetu Groq] HTTP 400 tool_use_failed — not recoverable, retrying once")
            try:
                return _done(_attempt())
            except Exception as retry_e:
                print(f"[KalaSetu Groq] Retry also failed: {type(retry_e).__name__}")
                return "", "other"
        print(f"[KalaSetu Groq] API call exception: HTTP {e.code} {e.reason}")
        return "", "other"
    except Exception as e:
        print(f"[KalaSetu Groq] API call exception: {type(e).__name__}: {e}")
        return "", _failure_kind(e)


def _failure_kind(e: Exception) -> str:
    """Temporary provider failure kind of an exception, else "other"."""
    if isinstance(e, urllib.error.HTTPError):
        if e.code == 429:
            return "rate_limited"
        return "server_error" if e.code >= 500 else "other"
    if isinstance(e, (urllib.error.URLError, TimeoutError, ConnectionError)):
        return "network"
    return "other"


def _groq_error_body(e: urllib.error.HTTPError) -> dict:
    """The parsed `error` object of a Groq HTTP error, read once and cached."""
    if not hasattr(e, "_kalasetu_error_body"):
        try:
            e._kalasetu_error_body = json.loads(e.read().decode("utf-8")).get("error") or {}
        except Exception:
            e._kalasetu_error_body = {}
    return e._kalasetu_error_body


def _is_tool_use_failed(e: urllib.error.HTTPError) -> bool:
    return _groq_error_body(e).get("code") == "tool_use_failed"


def _recover_tool_use_failed(e: urllib.error.HTTPError, schema_name: str | None) -> str:
    """
    gpt-oss sometimes emits its Structured Outputs answer as a tool call
    named after the schema; Groq then rejects it with HTTP 400
    `tool_use_failed` ("Tool choice is none, but model called a tool"),
    while `failed_generation` still holds the complete answer:
        {"name": "<schema name>", "arguments": {...}}
    Returns those arguments as a JSON string — only when the call is for
    this request's schema; callers validate the content as usual — or "".
    """
    raw = _groq_error_body(e).get("failed_generation")
    if not isinstance(raw, str) or not raw.strip():
        return ""
    try:
        generation = json.loads(raw)
    except ValueError:
        return ""
    if not isinstance(generation, dict) or generation.get("name") != schema_name:
        return ""
    arguments = generation.get("arguments")
    if isinstance(arguments, str):
        try:
            arguments = json.loads(arguments)
        except ValueError:
            return ""
    if not isinstance(arguments, dict):
        return ""
    return json.dumps(arguments, ensure_ascii=False)


def call_groq_browser_search(
    messages: list[dict],
    model: str,
    max_completion_tokens: int = 1200,
    reasoning_effort: str = "low",
    timeout: int = 35,
) -> dict | None:
    """
    One Groq request with the built-in `browser_search` tool (run on Groq's
    side), for KalaSathi's live research.

    Deliberately separate from call_groq_chat(): Groq rejects any
    `response_format` (json_schema OR json_object) combined with tools
    ("json mode cannot be combined with tool/function calling", verified
    live) — so this returns free text, never structured output.

    Returns {"content": str, "sources": [{"title", "url"}]} or None on ANY
    failure. Sources come from the tool's own `executed_tools` results, never
    from model-written text (the model was observed inventing URLs). No
    retry at all, not even on 5xx: one search costs ~20-40k tokens against
    an 8k tokens/minute free-tier limit. Never logs the API key.
    """
    api_key = _get_groq_key()
    if not api_key:
        return None

    payload = {
        "model": model,
        "messages": messages,
        "tools": [{"type": "browser_search"}],
        "tool_choice": "required",
        "temperature": 0.3,
        "max_completion_tokens": max_completion_tokens,
        "reasoning_effort": reasoning_effort,
    }
    req = urllib.request.Request(
        "https://api.groq.com/openai/v1/chat/completions",
        data=json.dumps(payload).encode("utf-8"),
        headers={
            "Content-Type": "application/json",
            "Authorization": f"Bearer {api_key}",
            "User-Agent": "KalaSetu-Backend/1.0",
        },
        method="POST",
    )

    try:
        with urllib.request.urlopen(req, timeout=timeout) as response:
            res_data = json.loads(response.read().decode("utf-8"))
    except urllib.error.HTTPError as e:
        print(f"[KalaSetu Groq] browser_search failed: HTTP {e.code}")
        return None
    except Exception as e:
        print(f"[KalaSetu Groq] browser_search failed: {type(e).__name__}")
        return None

    try:
        message = res_data["choices"][0]["message"]
    except (KeyError, IndexError, TypeError):
        return None

    content = (message.get("content") or "").strip()
    if not content:
        return None

    sources: list[dict] = []
    seen: set[str] = set()
    for tool in message.get("executed_tools") or []:
        results = ((tool or {}).get("search_results") or {}).get("results") or []
        for result in results:
            url = (result or {}).get("url")
            if isinstance(url, str) and url.startswith(("http://", "https://")) and url not in seen:
                seen.add(url)
                sources.append({"title": str(result.get("title") or "").strip(), "url": url})

    return {"content": content, "sources": sources}


def call_gemini_generate(
    prompt: str,
    system_instruction: str = "",
    image_bytes: bytes | None = None,
    image_mime_type: str = "image/jpeg",
) -> str:
    """
    Direct REST call to Google Gemini generateContent endpoint.
    Works without needing external binary SDK installations.

    When image_bytes is provided, the call is genuinely multimodal — Gemini
    receives both the text prompt and the image in the same request, so it
    can reason about them together rather than needing a separate vision step.
    """
    api_key = _get_gemini_key()
    if not api_key:
        return ""

    model = _get_gemini_model()
    url = f"https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent?key={api_key}"

    contents = []
    if system_instruction:
        contents.append({
            "role": "user",
            "parts": [{"text": f"SYSTEM INSTRUCTION: {system_instruction}"}],
        })
        contents.append({
            "role": "model",
            "parts": [{"text": "Understood. I will follow these instructions precisely."}],
        })

    user_parts = [{"text": prompt}]
    if image_bytes:
        user_parts.append({
            "inline_data": {
                "mime_type": image_mime_type,
                "data": base64.b64encode(image_bytes).decode("utf-8"),
            }
        })

    contents.append({
        "role": "user",
        "parts": user_parts,
    })

    payload = {
        "contents": contents,
        "generationConfig": {
            "temperature": 0.4,
            "maxOutputTokens": 1024,
        },
    }

    try:
        req = urllib.request.Request(
            url,
            data=json.dumps(payload).encode("utf-8"),
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        # A multimodal (image-attached) call needs a little more headroom
        # than a pure text call.
        timeout = 20 if image_bytes else 12
        with urllib.request.urlopen(req, timeout=timeout) as response:
            res_data = json.loads(response.read().decode("utf-8"))
            candidates = res_data.get("candidates", [])
            if candidates:
                parts = candidates[0].get("content", {}).get("parts", [])
                if parts:
                    return parts[0].get("text", "")
    except Exception as e:
        print(f"[KalaSetu Gemini] API call exception: {e}")

    return ""


def digitize_craft_listing(
    vision_labels: list[str] | None = None,
    voice_transcript: str | None = None,
    category_hint: str | None = None,
    artisan_name: str = "Asha Devi",
    artisan_location: str = "Jaipur, Rajasthan",
) -> dict:
    """
    Synthesize Vision AI + Bhashini voice transcript using Gemini
    to create a master handicraft product listing.
    """
    api_key = _get_gemini_key()

    prompt = f"""
You are KalaSetu's Master Cultural Curator & Handicraft Marketplace Expert.
An Indian artisan is digitizing a traditional craft item.

Artisan: {artisan_name} from {artisan_location}
Vision AI Detected Labels: {", ".join(vision_labels or [])}
Artisan Voice Description / Transcript: {voice_transcript or "None provided"}
Category Hint: {category_hint or "Traditional Indian Handicraft"}

Generate a complete, authentic JSON response with these exact keys:
1. "title": A concise, appealing product name honoring the craft (e.g. "Indigo Glaze Terracotta Serving Bowl").
2. "description": A captivating, authentic 2-3 paragraph cultural storytelling description. Mention the heritage technique, eco-friendly natural materials, and modern utility.
3. "category": One of ["Pottery", "Baskets", "Textiles", "Jewellery", "Woodcraft", "Painting"].
4. "tags": 4-6 relevant hashtags including craft type, location, and #handmade.
5. "suggested_price": A fair recommended marketplace price in INR (integer number between 400 and 4500).
6. "material": Specific authentic material (e.g. "Riverbed Terracotta Clay & Indigo Mineral Slip").
7. "made_in": Specific town & state in India (e.g. "Sanganer, Jaipur, Rajasthan").

Format ONLY as valid JSON without markdown fences.
"""

    if api_key:
        raw_text = call_gemini_generate(prompt)
        if raw_text:
            try:
                cleaned = re.sub(r"```(?:json)?", "", raw_text).strip()
                data = json.loads(cleaned)
                data["source"] = "gemini_ai"
                return data
            except Exception as e:
                print(f"[KalaSetu Gemini] JSON parse error: {e}, falling back to curated response.")

    # High-fidelity authentic fallback if Gemini key is pending
    labels_str = " ".join(vision_labels or []).lower()
    transcript_str = (voice_transcript or "").lower()
    combined = f"{labels_str} {transcript_str} {category_hint or ''}".lower()

    if "basket" in combined or "grass" in combined or "weave" in combined:
        return {
            "source": "kala_gemini_engine",
            "title": "Moonj & Kaasa Coiled Storage Basket",
            "description": (
                "Handcrafted using wild Moonj and Kaasa grass sustainably gathered along the riverbanks of eastern Uttar Pradesh. "
                "Woven intricately using ancient spiral coiling techniques passed down through matrilineal craft traditions. "
                "Naturally moisture-resistant, lightweight, and sturdy, this versatile basket brings warm earthy texture to any living space "
                "while providing breathable storage for fruits, textiles, or bedside keepsakes."
            ),
            "category": "Baskets",
            "tags": ["#moonjgrass", "#sustainablecraft", "#handmadebasket", "#riverreed", "#kalasetu"],
            "suggested_price": 1290,
            "material": "Sustainably Harvested Moonj & Kaasa Grass",
            "made_in": "Prayagraj, Uttar Pradesh",
        }
    elif "textile" in combined or "cotton" in combined or "print" in combined or "fabric" in combined:
        return {
            "source": "kala_gemini_engine",
            "title": "Dabu Hand-Block Printed Chanderi Dupatta",
            "description": (
                "Created using traditional mud-resist Dabu block printing and authentic fermentation indigo vats in Bagru. "
                "Each delicate motif is hand-stamped onto breathable cotton-silk blend fabric using carved teak wood blocks. "
                "Carries the soothing aroma of sun-cured earth and indigo, offering effortless elegance for both festive celebrations and everyday wear."
            ),
            "category": "Textiles",
            "tags": ["#dabupint", "#naturalindigo", "#handblockprint", "#chanderi", "#kalasetu"],
            "suggested_price": 1850,
            "material": "Desi Cotton-Silk with Organic Indigo",
            "made_in": "Bagru, Rajasthan",
        }
    else:
        return {
            "source": "kala_gemini_engine",
            "title": "Indigo Glaze Terracotta Serving Bowl",
            "description": (
                "Wheel-thrown by hand with riverbed clay and finished with a rich, mineral indigo slip glaze. "
                "Fired in a traditional wood-burning kiln, each piece displays subtle variations in earthy luster that celebrate the artisan's hand. "
                "Combines centuries-old Rajasthani Blue Pottery heritage with modern food-safe dining durability, perfect for serving warm curries, salads, or fresh fruits."
            ),
            "category": "Pottery",
            "tags": ["#terracotta", "#bluepottery", "#indigoglaze", "#handmade", "#kalasetu"],
            "suggested_price": 1499,
            "material": "Natural Riverbed Clay & Indigo Mineral Glaze",
            "made_in": "Sanganer, Jaipur, Rajasthan",
        }


def _estimate_price_from_cost(estimated_cost: float | None, default_price: int) -> int:
    """
    Dynamic Pricing Assistant fallback: applies a fair artisan markup over the
    artisan's own raw cost estimate (mirrors KalaSathi's fair-pricing formula:
    cost + margin), or falls back to a category-typical default price.
    """
    if estimated_cost and estimated_cost > 0:
        return int(round(estimated_cost * 1.6))
    return default_price


def _extract_cost_from_text(text: str | None) -> float | None:
    """
    Best-effort fallback cost extraction (plain digit sequences only) used
    ONLY when no Groq key is configured. Real natural-language number-word
    parsing (e.g. "पाँच सौ" -> 500) is handled by Groq itself in the live
    path via the prompt instructions below.
    """
    if not text:
        return None
    match = re.search(r"(\d{2,6})", text.replace(",", ""))
    if match:
        try:
            return float(match.group(1))
        except ValueError:
            return None
    return None


def _generate_voice_only_catalog(
    category: str,
    voice_transcript: str,
    voice_language: str,
    craft_type: str | None,
    estimated_cost: float | None,
    image_bytes: bytes | None,
    expecting_field: str | None = None,
    known_material_cost: float | None = None,
    known_labour_time_hours: float | None = None,
    known_other_cost: float | None = None,
    known_market_price_min: float | None = None,
    known_market_price_max: float | None = None,
) -> dict:
    """
    STAGE 1 of the green-mic voice catalogue flow.

    Generates ONLY product_name/description/keywords(hashtags)/category/
    suggested_price (plus the same missing-info fields the full catalogue
    flow already uses), with every text value written in `voice_language`
    (the artisan's own detected spoken language) — NOT translated to
    English or Hindi. Reuses the exact same Groq call infrastructure
    (`call_groq_catalog_generate`) as the full catalogue flow; this is not a
    second/duplicate catalogue-generation system, just a narrower prompt
    for this specific entry point.

    Explicitly instructed not to invent unsupported specific facts
    (materials, certifications, dimensions, origin, history, awards,
    production methods) beyond what was actually said or is visible.
    """
    cost_hint = (
        f"The artisan mentioned/typed an estimated cost of roughly INR {estimated_cost:.0f}."
        if estimated_cost and estimated_cost > 0
        else "No cost estimate was given — look for cost figures in the transcript instead."
    )

    # Disambiguates a bare short answer like "पचास रुपये" against whichever
    # specific pricing question was JUST asked (per `expecting_field`, echoed
    # back from this same function's previous response) — without this, the
    # model has to re-guess from the whole transcript each time whether such
    # an answer is the material-cost figure it asked for, or a brand new
    # standalone selling-price statement, and was observed live to guess
    # wrong (ending the Q&A after one answer instead of asking for labour
    # time and other costs too).
    _EXPECTING_FIELD_HINTS = {
        "raw_material_cost": (
            "You just asked the artisan for the MATERIAL COST, and the "
            "transcript above ends with their direct answer to that "
            "question. Interpret the number in that final answer as "
            "raw_material_cost, in INR — do NOT reinterpret a bare number "
            "followed by \"रुपये\"/\"rupees\" as a new standalone selling "
            "price. Only treat it as a selling price instead if the "
            "artisan's own words clearly say so (e.g. \"कीमत\", \"बेचूंगी\", "
            "\"price\", \"sell for\")."
        ),
        "labour_time_hours": (
            "You just asked the artisan how much TIME their labour took, "
            "and the transcript above ends with their direct answer to "
            "that question. Interpret the number in that final answer as "
            "labour_time_hours (hours) — not a cost or a price."
        ),
        "other_cost": (
            "You just asked the artisan about OTHER COSTS, and the "
            "transcript above ends with their direct answer to that "
            "question. Interpret that final answer as other_cost, in INR "
            "(0 if they said there were none) — not a new selling price."
        ),
    }
    expecting_hint = _EXPECTING_FIELD_HINTS.get(expecting_field or "", "")

    # DETERMINISTIC COST ANSWER — read BEFORE any LLM call. This turn's
    # answer to the cost question just asked ("पचास रुपये", "तीन घंटे",
    # "शून्य") is parsed in Python; the LLM is only a fallback for answers
    # this cannot read. Observed live: the LLM read an other-cost answer of
    # "शून्य" as Rs50 (re-using the earlier material answer).
    cost_answer = None
    if expecting_field in _PRICING_QUESTIONS:
        cost_answer = parse_cost_answer(expecting_field, current_answer(voice_transcript))
        print(f"[KalaSetu Pricing] {expecting_field} answer -> {cost_answer.status} "
              f"value={cost_answer.value!r} reason={cost_answer.reason!r}")

    prompt = f"""
You are KalaSetu's Cultural Curator and Dynamic Pricing Assistant, helping an Indian artisan list a handmade product by voice.

The artisan spoke in the language with code "{voice_language}". Every text value you write below MUST be written in that SAME language and script. Do NOT translate anything to English or Hindi unless "{voice_language}" already is English ("en") or Hindi ("hi").

Category hint: {category}
Craft/Type hint (may be empty): {craft_type or "Not specified"}
Artisan's spoken description (transcribed exactly): {voice_transcript}
No photo is visible to you for this step — rely only on the transcript above; never assume or invent any visual detail (colour, shape, pattern, finish) that was not explicitly spoken.
{cost_hint}

Do NOT invent or add any specific factual claim that was not stated by the artisan or clearly visible in the photo. In particular, never fabricate: certifications, exact materials beyond what's stated/visible, dimensions, geographic/origin details, historical claims, awards, or specific production methods. Distinguish three cases: EXPLICITLY SPOKEN (safe to extract as-is), STRONGLY IMPLIED (usable only when directly supported by what was said/shown), and NOT MENTIONED (never invent — leave empty/null instead).

STEP 1 — Check for essential pricing information (AI Dynamic Pricing Assistant).
{("IMPORTANT: " + expecting_hint) if expecting_hint else ""}
Look for THREE things actually stated by the artisan, in this priority order:
  a) raw_material_cost — what the material/ingredients cost, in INR.
  b) labour_time_hours — how much TIME the artisan's own labour took, in HOURS (a number — e.g. "6 घंटे" = 6). This is TIME, not a rupee amount. Do NOT convert it to a cost yourself; just extract the number of hours.
  c) other_cost — any other expense the artisan mentions (packaging, finishing, etc), in INR. If the artisan explicitly says there were no other costs (e.g. "कोई और खर्च नहीं", "no other cost"), treat other_cost as 0 (known, not missing) — only treat it as still-missing if NOTHING about other costs was said at all.
Separately, also check whether the artisan explicitly stated the SELLING PRICE they want for the finished product (e.g. "इसकी कीमत आठ सौ रुपये है") — this is different from the three production-cost items above; if present, report it as "stated_selling_price" (STEP 2).
Convert spoken number words to plain numbers. Do not confuse an unrelated number (like a number of days to make it) for a cost, a time, or a price. Do not invent any of these that was never stated.
If raw_material_cost, labour_time_hours, or other_cost is still unknown (in that priority order) AND no selling price was stated either, set "needs_more_info": true, and write "follow_up_question": one short, warm, natural spoken-style question — written in "{voice_language}" — asking ONLY for that one missing item. Otherwise set "needs_more_info": false and "follow_up_question": null.

STEP 2 — Generate the catalogue.

TITLE RULE for "product_name": it must be a SHORT, CONCISE product name only — roughly 2-8 words — naming the actual product (e.g. "सुंदर नीली फूलदान" for a blue vase). It must NOT be the transcript or any full spoken sentence. Before writing it, mentally strip out: greetings ("नमस्ते", "hello"), first-person narration ("मैं बना रही हूँ", "I am making"), manufacturing/process narration, filler words, and conversational phrasing. It should read like a listing name a buyer would see in a shop, never like something someone said out loud. Do NOT default to copying the first sentence.

MATERIALS RULE for "materials": include ONLY materials the artisan actually named (e.g. "प्राकृतिक मिट्टी"). If no material was explicitly mentioned, use an empty string "" — never invent a material (e.g. never add an unstated glaze/finish/treatment).

FEATURES RULE for "features": list 2-5 short, actual characteristics/highlights the artisan actually described (handmade, colour, design style, intended use, etc). If nothing concrete was described, return an empty list [] — never invent generic placeholder features.

HASHTAG RULE for "keywords": generate 3-6 unique hashtags/search terms that are SPECIFIC to this actual product — its type, colour, material, or style, derived only from what was actually said. Do not repeat the same tag twice. Never return only generic marketplace tags like "#handmade"/"#kalasetu" as filler — every tag should say something concrete about THIS product; a generic tag may appear at most once, in addition to (never instead of) product-specific tags.

ORIGIN RULE for "origin": include ONLY a place (city and/or state) if the artisan explicitly said where the product was made/is from (e.g. "राजस्थान के जयपुर में बनाया गया है" -> "जयपुर, राजस्थान"; "यह राजस्थान से है" -> "राजस्थान"; "जयपुर में बनाया गया है" -> "जयपुर"). Write it exactly as a short "City, State" or single place name, in {voice_language}. If no place was mentioned at all, use an empty string "" — never invent, assume, or guess a location.

MARKET RANGE RULE for "market_price_min"/"market_price_max" (AI Dynamic Pricing Assistant): estimate a plausible comparable-market INR price RANGE for THIS specific product, reasoning only from its own generated attributes (product_name/materials/features/category/description above) and your general knowledge of comparable handmade/handicraft pricing. This is an ESTIMATE, not real-time or verified marketplace data — never invent a specific competitor, listing, or citation; just a reasonable range. Use null for both if the product is too vaguely described to estimate anything.

STATED PRICE RULE for "stated_selling_price": ONLY if the artisan explicitly said the price they want to SELL the finished product for (identified in STEP 1), this is exactly that number. Otherwise it MUST be null. Never calculate, suggest, estimate or round a selling price yourself — KalaSetu calculates the suggested price separately from the artisan's costs.

Generate a JSON response with EXACTLY these keys:
1. "product_name": per the TITLE RULE above, written in {voice_language}.
2. "description": A clear, well-organized 2-3 sentence product description, written in {voice_language}, based only on what was actually said or is visible.
3. "materials": per the MATERIALS RULE above, written in {voice_language} (or "" if none stated).
4. "features": per the FEATURES RULE above — a JSON list of strings, written in {voice_language} (or [] if none described).
5. "keywords": per the HASHTAG RULE above — a JSON list of 3-6 strings.
6. "category": Your best guess, in English, matching EXACTLY one of: Pottery, Baskets, Textiles, Jewellery, Woodcraft.
7. "origin": per the ORIGIN RULE above, written in {voice_language} (or "" if no place was mentioned).
8. "labour_time_hours": number of hours if determined in STEP 1, else null. Time, NOT a rupee cost.
9. "other_cost": integer INR if determined in STEP 1 (0 if the artisan said there were none), else null.
10. "market_price_min": per the MARKET RANGE RULE above, integer INR, else null.
11. "market_price_max": per the MARKET RANGE RULE above, integer INR, else null.
12. "stated_selling_price": per the STATED PRICE RULE above, integer INR, else null.
13. "raw_material_cost": integer INR if determined in STEP 1, else null.
14. "needs_more_info": true or false, as decided in STEP 1.
15. "follow_up_question": string or null, as decided in STEP 1.

Format ONLY as valid JSON without markdown fences.
"""

    raw_text = call_groq_catalog_generate(
        prompt=prompt,
        system_instruction=(
            "You are KalaSetu's Cultural Curator and Dynamic Pricing Assistant. "
            "Respond with ONLY the JSON object described in the user message — "
            "no extra commentary."
        ),
        json_schema=_VOICE_ONLY_JSON_SCHEMA,
        # The Dynamic Pricing Assistant's added STEP 1/STEP 2 rules (labour
        # time, other cost, market range) made this prompt/schema noticeably
        # bigger than before. openai/gpt-oss-120b spends a large, variable
        # number of hidden "reasoning" tokens before writing the visible
        # JSON; at the previous 1024 cap it was consistently running out of
        # budget mid-document, which Groq's strict-schema validator then
        # rejects outright as HTTP 400 "json_validate_failed" (confirmed via
        # direct API calls returning failed_generation: "max completion
        # tokens reached before generating a valid document"). Raised to
        # give the larger response room to actually finish.
        max_completion_tokens=3072,
    )
    if raw_text:
        try:
            data = json.loads(raw_text)

            # AI Dynamic Pricing Assistant STATE MACHINE. Once a cost fact
            # is established, it must NEVER again depend on the LLM
            # re-finding it by re-deriving the whole accumulated transcript
            # from scratch on a later call — that was observed live to be
            # unreliable (it correctly extracted raw_material_cost on one
            # turn, then lost track of it entirely on the very next turn,
            # looping back to re-ask for material cost instead of
            # progressing to other_cost). Python now carries each known
            # fact forward via known_material_cost/known_labour_time_hours/
            # known_other_cost (echoed back by the client from this same
            # function's previous response), falling back to this turn's
            # fresh LLM extraction only for whichever fact isn't known yet.
            #
            # For the field just asked, the deterministic parse of this
            # turn's answer outranks the LLM: a parsed value is used as-is
            # (the LLM can never overwrite it, e.g. "शून्य" stays 0); an
            # ambiguous answer is discarded so the same question is asked
            # again; only an answer the parser could not read at all
            # ("not_parsed") leaves the LLM's extraction as the fallback.
            this_turn = {field: data.get(field) for field in _PRICING_QUESTIONS}
            if cost_answer is not None and cost_answer.status != "not_parsed":
                this_turn[expecting_field] = cost_answer.value if cost_answer.parsed else None
            raw_material_cost = (
                known_material_cost
                if known_material_cost is not None
                else this_turn["raw_material_cost"]
            )
            labour_time_hours = (
                known_labour_time_hours
                if known_labour_time_hours is not None
                else this_turn["labour_time_hours"]
            )
            other_cost = (
                known_other_cost
                if known_other_cost is not None
                else this_turn["other_cost"]
            )
            data["raw_material_cost"] = raw_material_cost
            data["labour_time_hours"] = labour_time_hours
            data["other_cost"] = other_cost

            data["source"] = "groq_ai"

            missing_field = _next_missing_pricing_field(
                raw_material_cost, labour_time_hours, other_cost
            )
            cost_known = missing_field is None

            # The LLM never decides a price. Any stray "suggested_price" a
            # model might still emit is discarded outright; its
            # "stated_selling_price" is only a HINT that the artisan stated
            # a price. That price is used only if the same number is also
            # found deterministically in the artisan's own words (their
            # words win on disagreement) — observed live, the LLM re-read a
            # material-cost answer ("पचास रुपये") as a selling price.
            data.pop("suggested_price", None)
            llm_stated_price = data.pop("stated_selling_price", None)
            stated_price = None
            if llm_stated_price is not None:
                stated_check = verify_stated_price(voice_transcript, llm_stated_price)
                if stated_check.verified:
                    stated_price = stated_check.price

            # Pricing is complete once all three costs are known (Python
            # decides — regardless of what the LLM guessed), or when the
            # artisan has verifiably stated their own selling price.
            if cost_known or stated_price is not None:
                data["needs_more_info"] = False
                data["follow_up_question"] = None
                next_expecting_field = None
            else:
                data["needs_more_info"] = True
                next_expecting_field = missing_field
                # The spoken/on-screen question is always this exact,
                # Python-authored Hindi text for the field actually still
                # missing — never the LLM's own phrasing.
                data["follow_up_question"] = _PRICING_QUESTIONS[next_expecting_field]

            data["expecting_field"] = next_expecting_field

            # The ONE deterministic pricing decision (cost + margin, a
            # validated market estimate capped at 1.5x, rounded up to Rs10 —
            # or the verified stated price). Until pricing is complete it
            # yields suggested_price=None, so no mid-conversation number can
            # ever reach the Suggested Price field.
            pricing = calculate_pricing(
                material_cost=raw_material_cost,
                labour_time_hours=labour_time_hours,
                other_cost=other_cost,
                market_min=data.get("market_price_min"),
                market_max=data.get("market_price_max"),
                stated_price=stated_price,
            )
            data.update(_pricing_response_fields(pricing))

            return data
        except Exception as e:
            print(f"[KalaSetu Groq] Voice-only catalog JSON parse error: {e}")

    # The AI call failed (e.g. Groq HTTP 429) or didn't parse IN THE MIDDLE of
    # the pricing Q&A. This must never end a partially-completed pricing
    # conversation: live, the generic fallback below returned
    # needs_more_info=false with every cost null, so Flutter treated pricing
    # as finished on the other-cost turn. Keep every already-known cost
    # exactly as the client sent it and re-ask the same still-missing field
    # with its fixed question, so the artisan simply answers again. Catalogue
    # text fields are left empty (never the raw transcript) so no client
    # overwrites the real catalogue already generated on earlier turns.
    pricing_in_progress = expecting_field is not None or any(
        v is not None
        for v in (known_material_cost, known_labour_time_hours, known_other_cost)
    )
    if pricing_in_progress:
        # This turn's answer was already read deterministically above (the
        # LLM is not needed for it): keep it instead of re-asking. Observed
        # live: "शून्य" for other_cost parsed as 0, then every retry hit Groq
        # HTTP 429 again and the same question was asked forever. Known costs
        # still win, exactly as on the live path.
        answer_accepted = cost_answer is not None and cost_answer.parsed
        if answer_accepted:
            if expecting_field == "raw_material_cost" and known_material_cost is None:
                known_material_cost = cost_answer.value
            elif expecting_field == "labour_time_hours" and known_labour_time_hours is None:
                known_labour_time_hours = cost_answer.value
            elif expecting_field == "other_cost" and known_other_cost is None:
                known_other_cost = cost_answer.value
        missing_field = _next_missing_pricing_field(
            known_material_cost, known_labour_time_hours, known_other_cost
        )
        # Same deterministic engine. No AI market estimate this turn, so the
        # most recent one from an earlier AI turn (echoed back by the client)
        # is used — validated there like any estimate, and returned as the
        # range the price was computed from. None -> "market_unavailable".
        # A price exists only if all three costs are already known.
        pricing = calculate_pricing(
            material_cost=known_material_cost,
            labour_time_hours=known_labour_time_hours,
            other_cost=known_other_cost,
            market_min=known_market_price_min,
            market_max=known_market_price_max,
        )
        print(f"[KalaSetu Groq] AI unavailable mid-pricing — preserving known costs, "
              f"answer_accepted={answer_accepted}, next expecting_field={missing_field!r}")
        return {
            "source": "unavailable",
            # True when this turn's cost answer was kept (the client then
            # moves on instead of showing "AI busy, answer again").
            "answer_accepted": answer_accepted,
            "product_name": "",
            "description": "",
            "materials": "",
            "features": [],
            "keywords": [],
            "category": category,
            "origin": "",
            "raw_material_cost": known_material_cost,
            "labour_time_hours": known_labour_time_hours,
            "other_cost": known_other_cost,
            **_pricing_response_fields(pricing),
            "needs_more_info": missing_field is not None,
            "follow_up_question": _PRICING_QUESTIONS.get(missing_field),
            "expecting_field": missing_field,
        }

    # No Groq key configured, or the live call failed/didn't parse: return
    # the raw transcript rather than inventing specific product claims in an
    # arbitrary Indian language (there's no safe curated-fallback text we can
    # write for every possible language, unlike the English/Hindi-only full
    # catalogue flow's fallback). "source" is deliberately NOT "gemini_ai" so
    # the existing Flutter fallback-content warning is shown honestly.
    #
    # Hashtags here are derived only from real, already-known values
    # (the category/craft-type hints actually passed in) — never a fixed
    # generic list — since there is no NLP available in this branch to
    # extract anything more specific from the transcript itself.
    #
    # PRICING: never a price here. This branch used to set suggested_price
    # to any 2-6 digit number found in the description ("25 साल से…" ->
    # Rs25). Instead the turn is simply retried: needs_more_info stays true
    # with a fixed question asking the artisan to describe the product
    # again, so pricing never "completes" from a failed turn.

    fallback_keywords: list[str] = []
    if category:
        slug = re.sub(r"[^a-zA-Z0-9]", "", category).lower()
        if slug:
            fallback_keywords.append(f"#{slug}")
    if craft_type:
        slug = re.sub(r"[^a-zA-Z0-9]", "", craft_type).lower()
        tag = f"#{slug}"
        if slug and tag not in fallback_keywords:
            fallback_keywords.append(tag)

    return {
        "source": "unavailable",
        "product_name": (voice_transcript or "").strip()[:60] or "Handcrafted Product",
        "description": voice_transcript or "",
        "materials": "",
        "features": [],
        "keywords": fallback_keywords,
        "category": category,
        "origin": "",
        "raw_material_cost": None,
        "labour_time_hours": None,
        "other_cost": None,
        **_pricing_response_fields(calculate_pricing()),
        "needs_more_info": True,
        "follow_up_question": _RETRY_DESCRIPTION_QUESTION,
        "expecting_field": None,
    }


def generate_product_catalog(
    category: str,
    basic_info: str,
    craft_type: str | None = None,
    estimated_cost: float | None = None,
    artisan_name: str = "Asha Devi",
    artisan_location: str = "Jaipur, Rajasthan",
    voice_transcript: str | None = None,
    voice_language: str | None = None,
    image_bytes: bytes | None = None,
    voice_only: bool = False,
    expecting_field: str | None = None,
    known_material_cost: float | None = None,
    known_labour_time_hours: float | None = None,
    known_other_cost: float | None = None,
    known_market_price_min: float | None = None,
    known_market_price_max: float | None = None,
) -> dict:
    """
    Expands the artisan's basic product/material notes — optionally combined
    with a spoken voice description (any Indian language, already
    transcribed via Bhashini) — into a complete, structured marketplace
    catalogue listing AND a Dynamic Pricing Assistant suggested price, all
    from a single Groq call. `image_bytes`/`enhanced_image_filename` are
    still accepted for signature/route compatibility and are used
    independently by the Stage 2A/2B photo pipeline, but are NOT sent to
    the (text-only) catalog-generation model.

    Also detects whether essential pricing information (raw material cost,
    labour cost) is still missing from what the artisan said/typed and, if
    so, returns a short natural follow-up question (in the artisan's own
    language) instead of guessing or fabricating a cost.

    When voice_only=True (STAGE 1 of the green-mic voice flow), delegates to
    _generate_voice_only_catalog() instead: only product_name/description/
    keywords/category/suggested_price are generated, entirely in
    `voice_language`, with no English/Hindi split. The default (voice_only
    omitted/False) path below is completely unchanged, so the existing
    typed-text "Generate Product with AI" flow's behavior is unaffected.
    """
    if voice_only:
        return _generate_voice_only_catalog(
            category=category,
            voice_transcript=voice_transcript or "",
            voice_language=voice_language or "hi",
            craft_type=craft_type,
            estimated_cost=estimated_cost,
            image_bytes=image_bytes,
            expecting_field=expecting_field,
            known_material_cost=known_material_cost,
            known_labour_time_hours=known_labour_time_hours,
            known_other_cost=known_other_cost,
            known_market_price_min=known_market_price_min,
            known_market_price_max=known_market_price_max,
        )

    cost_hint = (
        f"The artisan typed an estimated raw material + labour cost of roughly INR {estimated_cost:.0f}. "
        "The suggested price must fairly exceed this cost with a reasonable artisan margin."
        if estimated_cost and estimated_cost > 0
        else "No typed cost estimate was given — look for cost figures in the artisan's own notes/speech below instead."
    )

    prompt = f"""
You are KalaSetu's Master Cultural Curator, Handicraft Marketplace Expert, and Dynamic Pricing Assistant.
An Indian artisan is publishing a product using a mix of a typed note and a spoken voice description.

Artisan: {artisan_name} from {artisan_location}
Category: {category}
Craft/Type hint (may be empty): {craft_type or "Not specified"}
Artisan's typed notes: {basic_info or "None provided"}
Artisan's spoken description (transcribed from voice, may be in Hindi or another Indian language — understand its meaning regardless of language; it does not need translating first): {voice_transcript or "None provided"}
No photo is visible to you for this step — rely only on the text/speech above; never assume or invent any visual detail (colour, shape, pattern, finish) that was not explicitly stated.
Pricing context: {cost_hint}

STEP 1 — Check for essential pricing information.
Look through the typed notes AND the spoken description for two specific amounts, in INR:
- raw_material_cost: what the artisan spent on raw materials.
- labour_cost: what the artisan's own labour/time is worth.
Convert spoken number words to plain integers (e.g. "पाँच सौ" = 500, "एक हज़ार दो सौ" = 1200, "करीब आठ सौ" = approximately 800).
Do NOT confuse unrelated numbers for cost — e.g. "five days to make" is a duration, NOT a cost.
Do NOT invent a cost that was never actually stated.

If raw_material_cost OR labour_cost is still unknown after checking, set "needs_more_info": true, pick whichever ONE is still missing (prefer raw_material_cost first if both are missing), and write "follow_up_question": one short, warm, natural-sounding spoken question in {voice_language or "Hindi"} asking ONLY for that one missing amount. Otherwise set "needs_more_info": false and "follow_up_question": null.

STEP 2 — Generate the catalogue.
Base the catalogue entirely on the typed notes and spoken description above. Only state characteristics explicitly mentioned; do NOT invent visual details (colour, shape, pattern, finish), exact material composition, certifications, geographic origin, exact dimensions, or exact production cost beyond what was actually given.

Generate a complete, authentic JSON response with EXACTLY these keys:
1. "product_name": A concise, appealing product name honoring the craft.
2. "description": A captivating, professional 2-3 paragraph marketplace description in English. Mention the heritage technique, materials, and modern utility.
3. "materials": Specific materials, based only on what the artisan actually said (e.g. "Riverbed Terracotta Clay & Indigo Mineral Slip").
4. "craft_type": The specific craft/technique classification (e.g. "Wheel-thrown Blue Pottery").
5. "features": A list of 3-5 short, buyer-facing product features/highlights.
6. "keywords": A list of 5-8 SEO/search keywords or hashtags a buyer might search for.
7. "english_description": The same professional description written in English (may match "description").
8. "hindi_description": The same professional description translated into natural, fluent Hindi (Devanagari script).
9. "suggested_price": A fair recommended marketplace price in INR (integer), reasoned from category, materials, craft complexity, features, and (if known) raw_material_cost + labour_cost with a fair artisan margin — not simply cost + labour added together; use your general knowledge of comparable handicraft pricing to sanity-check it. Never present an invented number as a real competitor/market price.
10. "raw_material_cost": integer INR if determined in STEP 1, else null.
11. "labour_cost": integer INR if determined in STEP 1, else null.
12. "needs_more_info": true or false, as decided in STEP 1.
13. "follow_up_question": string or null, as decided in STEP 1.

Format ONLY as valid JSON without markdown fences.
"""

    raw_text = call_groq_catalog_generate(
        prompt=prompt,
        system_instruction=(
            "You are KalaSetu's Master Cultural Curator, Handicraft Marketplace Expert, "
            "and Dynamic Pricing Assistant. Respond with ONLY the JSON object described "
            "in the user message — no extra commentary."
        ),
        json_schema=_FULL_CATALOG_JSON_SCHEMA,
        max_completion_tokens=2048,
    )
    if raw_text:
        try:
            data = json.loads(raw_text)
            data["source"] = "groq_ai"
            return data
        except Exception as e:
            print(f"[KalaSetu Groq] Catalog JSON parse error: {e}, falling back to curated response.")

    # High-fidelity authentic fallback if Groq is unreachable/unconfigured.
    # NOTE: without a live LLM, the conversational missing-info follow-up
    # loop is skipped (there's no reasoning engine to hold a conversation
    # with), and this classifier only recognizes a handful of keywords
    # (English AND common Hindi terms) rather than truly understanding
    # arbitrary speech — it exists purely so the app still returns
    # *something* category-appropriate when Groq is unreachable. Real,
    # input-driven variation (any language, any craft) requires the live
    # Groq path above; this fallback is intentionally limited.
    combined = f"{category} {craft_type or ''} {basic_info} {voice_transcript or ''}".lower()

    fallback_cost = estimated_cost or _extract_cost_from_text(f"{basic_info} {voice_transcript or ''}")
    fallback_extras = {
        "raw_material_cost": None,
        "labour_cost": None,
        "needs_more_info": False,
        "follow_up_question": None,
    }

    basket_keywords = ["basket", "grass", "weave", "टोकरी", "घास", "बांस", "बुनाई"]
    textile_keywords = ["textile", "cotton", "print", "fabric", "कपड़ा", "साड़ी", "सूती", "बुना"]
    jewellery_keywords = ["jewellery", "jewelry", "silver", "gold", "bead", "गहने", "चांदी", "सोना", "मोती"]
    metal_keywords = ["brass", "metal", "copper", "bronze", "diya", "lamp", "पीतल", "धातु", "तांबा", "दीपक", "दीया"]

    if any(k in combined for k in basket_keywords):
        return {
            "source": "kala_gemini_engine",
            "product_name": "Moonj & Kaasa Coiled Storage Basket",
            "description": (
                "Handcrafted using wild Moonj and Kaasa grass sustainably gathered along the riverbanks of eastern "
                "Uttar Pradesh. Woven intricately using ancient spiral coiling techniques passed down through "
                "matrilineal craft traditions. Naturally moisture-resistant, lightweight, and sturdy, this versatile "
                "basket brings warm earthy texture to any living space."
            ),
            "materials": "Sustainably Harvested Moonj & Kaasa Grass",
            "craft_type": craft_type or "Hand-coiled Basket Weaving",
            "features": [
                "100% natural, biodegradable fibers",
                "Handwoven, one of a kind",
                "Lightweight yet sturdy",
                "Multi-purpose home storage",
            ],
            "keywords": ["#moonjgrass", "#sustainablecraft", "#handmadebasket", "#riverreed", "#kalasetu", "eco-friendly basket"],
            "english_description": (
                "Handcrafted using wild Moonj and Kaasa grass sustainably gathered along the riverbanks of eastern "
                "Uttar Pradesh, this basket brings warm earthy texture to any living space."
            ),
            "hindi_description": (
                "यह टोकरी पूर्वी उत्तर प्रदेश की नदी किनारों से प्राप्त मूंज और कासा घास से हाथ से बनाई गई है। "
                "यह पारंपरिक कुंडलित बुनाई तकनीक से तैयार की गई है और घर में गर्माहट भरी सजावट व भंडारण के लिए उपयुक्त है।"
            ),
            "suggested_price": _estimate_price_from_cost(fallback_cost, 1290),
            **fallback_extras,
        }
    elif any(k in combined for k in textile_keywords):
        return {
            "source": "kala_gemini_engine",
            "product_name": "Dabu Hand-Block Printed Chanderi Dupatta",
            "description": (
                "Created using traditional mud-resist Dabu block printing and authentic fermentation indigo vats in "
                "Bagru. Each delicate motif is hand-stamped onto breathable cotton-silk blend fabric using carved "
                "teak wood blocks, offering effortless elegance for festive and everyday wear."
            ),
            "materials": "Desi Cotton-Silk with Organic Indigo",
            "craft_type": craft_type or "Dabu Hand-Block Printing",
            "features": [
                "Natural indigo dye, chemical-free",
                "Hand-block printed by artisans",
                "Breathable cotton-silk blend",
                "Suitable for festive & daily wear",
            ],
            "keywords": ["#dabuprint", "#naturalindigo", "#handblockprint", "#chanderi", "#kalasetu", "handmade dupatta"],
            "english_description": (
                "Created using traditional mud-resist Dabu block printing and authentic fermentation indigo vats in "
                "Bagru, offering effortless elegance for festive and everyday wear."
            ),
            "hindi_description": (
                "यह दुपट्टा बगरू की पारंपरिक दाबू प्रिंटिंग और प्राकृतिक नील रंगाई तकनीक से हाथ से तैयार किया गया है। "
                "यह त्योहारों और रोज़मर्रा दोनों के लिए उपयुक्त एक सुंदर परिधान है।"
            ),
            "suggested_price": _estimate_price_from_cost(fallback_cost, 1850),
            **fallback_extras,
        }
    elif any(k in combined for k in metal_keywords):
        return {
            "source": "kala_gemini_engine",
            "product_name": "Hand-Carved Brass Diya",
            "description": (
                "A hand-worked brass piece, shaped and finished by the artisan's own hands. Brassware like this is "
                "traditionally used in home and worship settings, valued for its durability and warm metallic sheen."
            ),
            "materials": craft_type or "Brass",
            "craft_type": craft_type or "Hand-worked Brass Metalcraft",
            "features": [
                "Handcrafted metalwork",
                "Traditional design",
                "Durable brass construction",
                "Suitable for home or worship use",
            ],
            "keywords": ["#brass", "#metalcraft", "#handmade", "#kalasetu", "brass diya", "traditional lamp"],
            "english_description": (
                "A hand-worked brass piece, shaped and finished by the artisan's own hands, valued for its "
                "durability and traditional design."
            ),
            "hindi_description": (
                "यह पीतल की वस्तु कारीगर द्वारा हाथ से बनाई गई है। इसका पारंपरिक रूप से घर और पूजा में उपयोग होता है।"
            ),
            "suggested_price": _estimate_price_from_cost(fallback_cost, 950),
            **fallback_extras,
        }
    elif any(k in combined for k in jewellery_keywords):
        return {
            "source": "kala_gemini_engine",
            "product_name": "Handcrafted Jewellery Piece",
            "description": (
                "A handcrafted jewellery piece made by the artisan using traditional techniques. Each piece carries "
                "subtle individual variations that come from being shaped entirely by hand."
            ),
            "materials": craft_type or "Handcrafted Metal & Beadwork",
            "craft_type": craft_type or "Handcrafted Jewellery Making",
            "features": [
                "Handcrafted, one of a kind",
                "Traditional technique",
                "Lightweight and wearable",
            ],
            "keywords": ["#jewellery", "#handmade", "#kalasetu", "handcrafted jewellery"],
            "english_description": (
                "A handcrafted jewellery piece made by the artisan using traditional techniques, with subtle "
                "individual variations."
            ),
            "hindi_description": (
                "यह गहना कारीगर द्वारा पारंपरिक तकनीक से हाथ से बनाया गया है।"
            ),
            "suggested_price": _estimate_price_from_cost(fallback_cost, 1200),
            **fallback_extras,
        }
    else:
        return {
            "source": "kala_gemini_engine",
            "product_name": "Handcrafted Terracotta Bowl",
            "description": (
                "A hand-thrown terracotta piece, shaped by the artisan on a traditional potter's wheel. Terracotta "
                "craft like this is prized for its earthy texture and the subtle variations that come from being "
                "made entirely by hand."
            ),
            # Never a category-guessed material: only the artisan's own hint.
            "materials": craft_type or "",
            "craft_type": craft_type or "Wheel-thrown Pottery",
            "features": [
                "Handcrafted, one of a kind",
                "Wheel-thrown by hand",
                "Natural earthy finish",
            ],
            "keywords": ["#terracotta", "#pottery", "#handmade", "#kalasetu", "handmade pottery"],
            "english_description": (
                "A hand-thrown terracotta piece, shaped by the artisan on a traditional potter's wheel, with the "
                "subtle variations that come from being made entirely by hand."
            ),
            "hindi_description": (
                "यह टेराकोटा वस्तु कारीगर द्वारा पारंपरिक चाक पर हाथ से बनाई गई है।"
            ),
            "suggested_price": _estimate_price_from_cost(fallback_cost, 1499),
            **fallback_extras,
        }


def kalasathi_chat_response(query: str, chat_history: list[dict] | None = None) -> str:
    """
    Conversational assistant for artisans and buyers.
    Handles packaging, shipping, pricing explanations, order tracking, and cultural heritage.
    """
    api_key = _get_gemini_key()
    q = query.strip()

    if api_key:
        system_instruction = (
            "You are KalaSathi, a warm, knowledgeable AI companion for Indian artisans and buyers on KalaSetu. "
            "You speak fluent English, Hindi, or mixed Hinglish depending on what the user speaks. "
            "Help artisans with packaging fragile pottery/textiles, calculating fair prices, order fulfillment, "
            "and understanding digital commerce. Keep answers concise, helpful, culturally respectful, and clear."
        )
        answer = call_gemini_generate(q, system_instruction=system_instruction)
        if answer:
            return answer.strip()

    # Rich contextual fallback responses
    q_lower = q.lower()
    if any(k in q_lower for k in ["pack", "shipping", "fragile", "टुटना", "पैकिंग", "सुरक्षित"]):
        return (
            "For terracotta & pottery crafts, we recommend the 3-Layer Cushioning Method:\n\n"
            "1. Wrap piece in 2-3 layers of recycled honeycomb paper or bubble wrap.\n"
            "2. Place in a double-walled corrugated box with 2 inches of shredded paper or thermocol beads on all sides.\n"
            "3. Seal with reinforced paper tape and affix a 'Fragile / हैंडल विद केयर' label.\n\n"
            "Our courier partner picks up packages directly from your workshop!"
        )
    elif any(k in q_lower for k in ["price", "pricing", "कीमत", "दाम", "कैलकुलेटर"]):
        return (
            "KalaSetu's Fair Artisan Pricing formula guarantees you earn proper wages for your craft:\n\n"
            "• (Raw Materials Cost + Labor Hours × ₹180/hr) + 20% Heritage & Skill Margin.\n\n"
            "Our AI analyzes market demand for your category to ensure your products sell briskly while honoring your artistic labor."
        )
    elif any(k in q_lower for k in ["order", "track", "ऑर्डर", "ax1048", "ax1049"]):
        return (
            "Order #AX1048 for the Indigo Serving Bowl is in 'Processing'. "
            "The courier pickup from Jaipur is scheduled for tomorrow at 11:30 AM. "
            "Customer Meera Shah has already confirmed prepaid payment via Razorpay UPI."
        )
    elif any(k in q_lower for k in ["pgvector", "vector", "search", "खोज"]):
        return (
            "KalaSetu uses PostgreSQL pgvector hybrid search! "
            "When a buyer types 'eco-friendly basket for home', pgvector converts their words into mathematical semantic embeddings "
            "that match the meaning of your craft descriptions even if they don't know the exact product name."
        )
    else:
        return (
            "नमस्ते! I am KalaSathi, your craft companion. "
            "You can ask me how to upload new craft pieces, how to package delicate ceramics safely, "
            "how to set fair prices, or track incoming orders. You can speak to me in English or हिन्दी!"
        )
