# ============================================================
# KALASETU - AI & MULTILINGUAL ROUTES
# ============================================================
# Integrates:
# 1. Google Cloud Vision API (Visual Craft Understanding)
# 2. Google Gemini API (Cultural Product Listing & Pricing)
# 3. Bhashini ULCA API (Indian Language Voice & Speech)
# 4. KalaSathi AI Chatbot Assistant
# ============================================================

import base64
import re
from pathlib import Path
from typing import Literal
from uuid import uuid4

from fastapi import APIRouter, Depends, File, Form, UploadFile, HTTPException
from pydantic import BaseModel, Field, field_validator

from ..services.vision_service import analyze_image_with_vision
from ..services.gemini_service import digitize_craft_listing, kalasathi_chat_response, generate_product_catalog
from ..services.bhashini_service import speech_to_text, translate_text, text_to_speech, detect_language
from ..auth import get_optional_current_user
from ..models import User
from ..services.kalasathi_service import kalasathi_turn
from ..services.media_service import generate_storage_filename, get_general_directory, get_enhanced_directory
from ..services.image_enhancement_service import (
    enhance_product_image,
    attach_catalog_metadata,
    create_marketplace_image,
)

router = APIRouter(
    prefix="/api/ai",
    tags=["Artificial Intelligence"]
)


# ============================================================
# SCHEMAS
# ============================================================

class DigitizeProductRequest(BaseModel):
    image_url: str | None = None
    vision_labels: list[str] | None = None
    voice_transcript: str | None = None
    category_hint: str | None = None
    artisan_name: str | None = "Asha Devi"
    artisan_location: str | None = "Jaipur, Rajasthan"


class ChatRequest(BaseModel):
    query: str
    context: str | None = None


class KalaSathiHistoryItem(BaseModel):
    role: Literal["user", "assistant"]
    text_hi: str = Field(max_length=2000)


class KalaSathiTurnRequest(BaseModel):
    # The artisan's latest message, already transcribed by BHASHINI ASR.
    message_hi: str = Field(min_length=1, max_length=1000)
    # Recent conversation, owned and echoed back by the client every turn.
    # The service only uses the most recent few messages; this bound just
    # caps the request size.
    history: list[KalaSathiHistoryItem] = Field(default_factory=list, max_length=50)

    @field_validator("message_hi")
    @classmethod
    def _message_not_blank(cls, value: str) -> str:
        if not value.strip():
            raise ValueError("message_hi must not be blank")
        return value


class KalaSathiSource(BaseModel):
    title: str
    url: str
    official: bool


class KalaSathiTurnResponse(BaseModel):
    # "success" | "error"
    status: str
    reply_hi: str | None = None
    reply_en: str | None = None
    user_text_en: str | None = None
    model: str | None = None
    # Stage 4 live intelligence (debugging / future UI; not shown today).
    intent: str | None = None
    used_live_search: bool = False
    # "not_needed" | "success" | "failed"
    live_search_status: str | None = None
    # Server-extracted search sources, official government sites first.
    sources: list[KalaSathiSource] = []
    error: str | None = None
    message: str | None = None


class ASRRequest(BaseModel):
    audio_base64: str
    # Optional manual override. When omitted (the default — STAGE 1's green
    # mic never sends it), the spoken language is auto-detected via real
    # BHASHINI audio language detection before ASR runs.
    language: str | None = None


class TranslateRequest(BaseModel):
    text: str
    source_language: str = "hi"
    target_language: str = "en"


class TTSRequest(BaseModel):
    text: str
    language: str = "hi"


class CatalogGenerationRequest(BaseModel):
    category: str
    basic_info: str = ""
    craft_type: str | None = None
    # Optional artisan-provided raw material/labor cost hint, used by the
    # Dynamic Pricing Assistant to suggest a fair marketplace price.
    estimated_cost: float | None = None
    artisan_name: str | None = "Asha Devi"
    artisan_location: str | None = "Jaipur, Rajasthan"
    # Multilingual voice input (already transcribed via /bhashini/asr) — an
    # alternative/complement to typing basic_info.
    voice_transcript: str | None = None
    voice_language: str | None = None
    # Filename returned by /enhance-image's "enhanced_filename" — lets this
    # call reuse that already-processed image for multimodal understanding
    # without re-uploading it.
    enhanced_image_filename: str | None = None
    # STAGE 1 green-mic voice flow only: when true, generates ONLY
    # product_name/description/keywords/category/suggested_price, entirely
    # in `voice_language`, with no English/Hindi translation. Defaults to
    # False, so the existing typed-text "Generate Product with AI" flow
    # (which never sets this) is completely unaffected.
    voice_only: bool = False
    # Which pricing field the artisan's most recent voice answer (the last
    # sentence of voice_transcript) is expected to be answering — the exact
    # value this same endpoint returned as `expecting_field` on the previous
    # call. Without this, a bare "पचास रुपये" answering "what did materials
    # cost?" could be reinterpreted from scratch as a new standalone selling
    # price, ending the Q&A after just one answer instead of asking for
    # labour time and other costs too.
    expecting_field: str | None = None
    # Cost facts ALREADY established earlier in this same voice pricing
    # conversation, echoed straight back from a previous response's
    # raw_material_cost/labour_time_hours/other_cost. The LLM re-derives all
    # three from the whole accumulated transcript on every call — observed
    # live to be unreliable (e.g. correctly extracting raw_material_cost on
    # one turn, then losing track of it on the very next turn). Once a value
    # is known, it must never again depend on the LLM re-finding it: Python
    # carries it forward here instead, exactly like labour_cost is already
    # never trusted to LLM arithmetic.
    known_material_cost: float | None = None
    known_labour_time_hours: float | None = None
    known_other_cost: float | None = None
    # The most recent AI market estimate in this conversation (echoed back
    # from a previous groq_ai response's market_price_min/max). Used only
    # when the AI is unavailable on a later turn, so the final price is
    # still computed — by the same deterministic engine — with a market range.
    known_market_price_min: float | None = None
    known_market_price_max: float | None = None


class CatalogGenerationResponse(BaseModel):
    product_name: str
    description: str
    materials: str
    craft_type: str
    features: list[str] = []
    keywords: list[str] = []
    english_description: str
    hindi_description: str
    # Dynamic Pricing Assistant output. None when voice-only generation
    # found no stated/estimable price (the typed/manual flow below always
    # supplies a real number, same as before).
    suggested_price: float | None = None
    # Set when essential pricing info (cost) is still missing — the voice
    # follow-up loop should speak `follow_up_question` and listen again.
    needs_more_info: bool = False
    follow_up_question: str | None = None
    raw_material_cost: float | None = None
    # AI Dynamic Pricing Assistant (STAGE 1 voice flow only). labour_cost is
    # computed server-side from labour_time_hours * the configured hourly
    # rate — never asked of the LLM directly. market_price_min/max are an
    # LLM ESTIMATE (no live marketplace/data source exists in this
    # project) — must be labeled as an estimate wherever displayed, never
    # presented as real-time market data.
    labour_time_hours: float | None = None
    labour_cost: float | None = None
    other_cost: float | None = None
    market_price_min: float | None = None
    market_price_max: float | None = None
    # AI-inferred category (STAGE 1 voice flow), always safely mapped to one
    # of the existing fixed dropdown categories — never an arbitrary string.
    category: str | None = None
    # Place the artisan explicitly mentioned (STAGE 1 voice flow only).
    # None when nothing was said — never invented/guessed.
    origin: str | None = None
    source: str | None = None
    # Which pricing field is still missing and should be asked about next
    # ("raw_material_cost" / "labour_time_hours" / "other_cost"), computed
    # deterministically in Python from priority order — None once
    # needs_more_info is false. Pass this back as `expecting_field` on the
    # next call so the artisan's answer is attributed to the right field.
    expecting_field: str | None = None
    # AI unavailable mid-pricing, but this turn's cost answer was read
    # deterministically and kept (source stays "unavailable"; catalogue
    # text is empty) — the client applies only the pricing fields.
    answer_accepted: bool = False
    # Deterministic pricing breakdown (pricing_service; voice flow only —
    # null/empty elsewhere). suggested_price above is now always this
    # engine's output, never an LLM guess. price_warnings are codes (e.g.
    # "cost_above_market"); price_warning_message is the matching fixed
    # Hindi text for the ARTISAN (never shown to customers).
    total_cost: float | None = None
    fair_price: float | None = None
    margin_percent: float | None = None
    # "artisan_stated" | "fair_price" | "market_mid" | "market_capped"
    pricing_basis: str | None = None
    price_warnings: list[str] = []
    price_warning_message: str | None = None


# ============================================================
# 1. GOOGLE CLOUD VISION - ANALYZE CRAFT IMAGE
# ============================================================

@router.post("/vision-analyze")
async def vision_analyze(file: UploadFile = File(...)):
    """
    Upload an image to analyze via Google Cloud Vision API.
    Detects craft materials, colors, objects, and attributes.
    """
    if not file.filename:
        raise HTTPException(status_code=400, detail="Filename missing")

    contents = await file.read()
    if not contents:
        raise HTTPException(status_code=400, detail="Empty file uploaded")

    # Save to general uploads for preview
    general_dir = get_general_directory()
    saved_filename = generate_storage_filename(file.filename)
    file_path = general_dir / saved_filename
    with open(file_path, "wb") as f:
        f.write(contents)

    # Analyze with Vision
    vision_result = analyze_image_with_vision(image_bytes=contents, image_path=file_path)
    vision_result["image_url"] = f"/uploads/general/{saved_filename}"

    return vision_result


# ============================================================
# 2. GEMINI + VISION + BHASHINI - COMPLETE PRODUCT DIGITIZATION
# ============================================================

@router.post("/digitize-product")
def digitize_product(req: DigitizeProductRequest):
    """
    Synthesize visual information (Google Cloud Vision) and artisan voice
    (Bhashini) with Google Gemini LLM to auto-create rich cultural listings.
    """
    result = digitize_craft_listing(
        vision_labels=req.vision_labels,
        voice_transcript=req.voice_transcript,
        category_hint=req.category_hint,
        artisan_name=req.artisan_name or "Asha Devi",
        artisan_location=req.artisan_location or "Jaipur, Rajasthan",
    )
    if req.image_url:
        result["image_url"] = req.image_url

    return result


# ============================================================
# 2B. AI PRODUCT CATALOGUE GENERATION
# ============================================================

def _as_str_list(value) -> list[str]:
    """
    Coerces a Gemini-returned field into list[str], regardless of whether it
    came back as an actual JSON array, a comma-separated string, or missing.
    (Pydantic's list[str] validator rejects a plain string outright — it does
    NOT split it — so without this, a live Gemini response shaped slightly
    differently than asked would crash the endpoint with a 500.)
    """
    if isinstance(value, list):
        return [str(v) for v in value if str(v).strip()]
    if isinstance(value, str) and value.strip():
        return [v.strip() for v in value.split(",") if v.strip()]
    return []


def _as_price(value, fallback: float) -> float:
    """Coerces a Gemini-returned price into a float, tolerating currency symbols/commas."""
    if isinstance(value, (int, float)):
        return float(value)
    if isinstance(value, str):
        cleaned = re.sub(r"[^0-9.]", "", value)
        try:
            if cleaned:
                return float(cleaned)
        except ValueError:
            pass
    return float(fallback)


def _as_optional_price(value) -> float | None:
    """Like _as_price, but returns None instead of a fallback when the value is missing/unknown."""
    if value is None:
        return None
    if isinstance(value, (int, float)):
        return float(value)
    if isinstance(value, str):
        cleaned = re.sub(r"[^0-9.]", "", value)
        if cleaned:
            try:
                return float(cleaned)
            except ValueError:
                return None
    return None


# The only categories the existing Flutter dropdown supports. An
# AI-inferred category must never reach the client as anything else.
KNOWN_CATEGORIES = ["Pottery", "Baskets", "Textiles", "Jewellery", "Woodcraft"]


def _map_to_known_category(raw_category, fallback: str) -> str:
    """
    Safely maps a Gemini-guessed category string onto one of the existing
    fixed dropdown categories. Falls back to the artisan's own already-
    selected category (never an arbitrary/unmapped string) if there is no
    reasonable match.
    """
    if isinstance(raw_category, str) and raw_category.strip():
        normalized = raw_category.strip().lower()
        for known in KNOWN_CATEGORIES:
            known_lower = known.lower()
            if known_lower == normalized or known_lower in normalized or normalized in known_lower:
                return known
    return fallback


def _load_enhanced_image_bytes(enhanced_image_filename: str | None) -> bytes | None:
    """
    Safely reads back an already-enhanced image (by filename only) from the
    enhanced-uploads directory, so a catalogue-generation call can reuse it
    for multimodal understanding without a second image upload. Guards
    against path traversal since the filename is client-supplied.
    """
    if not enhanced_image_filename:
        return None

    enhanced_dir = get_enhanced_directory().resolve()
    candidate = (enhanced_dir / Path(enhanced_image_filename).name).resolve()

    if not candidate.is_relative_to(enhanced_dir) or not candidate.is_file():
        return None

    try:
        return candidate.read_bytes()
    except Exception as e:
        print(f"[KalaSetu AI] Failed to read enhanced image '{enhanced_image_filename}': {e}")
        return None


@router.post("/generate-catalog", response_model=CatalogGenerationResponse)
def generate_catalog(req: CatalogGenerationRequest):
    """
    Expands the artisan's basic product/material notes — typed and/or
    spoken (multilingual voice, already transcribed) and/or an attached
    enhanced product photo — into a complete structured catalogue listing:
    product name, description, materials, craft type, features, SEO
    keywords, English + Hindi descriptions, and a Dynamic Pricing Assistant
    suggested price. May also return a natural-language follow-up question
    when essential pricing information (cost) is still missing.
    """
    if not req.basic_info.strip() and not (req.voice_transcript or "").strip():
        raise HTTPException(
            status_code=400,
            detail="Please provide some product information via text or voice.",
        )

    image_bytes = _load_enhanced_image_bytes(req.enhanced_image_filename)

    result = generate_product_catalog(
        category=req.category,
        basic_info=req.basic_info,
        craft_type=req.craft_type,
        estimated_cost=req.estimated_cost,
        artisan_name=req.artisan_name or "Asha Devi",
        artisan_location=req.artisan_location or "Jaipur, Rajasthan",
        voice_transcript=req.voice_transcript,
        voice_language=req.voice_language,
        image_bytes=image_bytes,
        voice_only=req.voice_only,
        expecting_field=req.expecting_field,
        known_material_cost=req.known_material_cost,
        known_labour_time_hours=req.known_labour_time_hours,
        known_other_cost=req.known_other_cost,
        known_market_price_min=req.known_market_price_min,
        known_market_price_max=req.known_market_price_max,
    )

    # Always coerce into the exact response shape (rather than passing the
    # raw Gemini dict straight into the model) so a live response that is
    # missing a key or uses a slightly different type (e.g. a comma-separated
    # string instead of a JSON array for "features") can never crash this
    # endpoint with an unhandled 500.
    description = result.get("description") or ""

    # Voice-only (STAGE 1) must never paper over a missing AI-extracted value
    # with a generic placeholder — an empty materials string, or a null
    # price, means exactly that: nothing was actually said/determined. The
    # existing typed/manual catalogue flow's fallback behavior is left
    # completely unchanged below.
    if req.voice_only:
        materials = result.get("materials") or ""
        suggested_price = _as_optional_price(result.get("suggested_price"))
    else:
        materials = result.get("materials") or "Handcrafted Natural Material"
        suggested_price = _as_price(result.get("suggested_price"), req.estimated_cost or 999)

    return CatalogGenerationResponse(
        product_name=result.get("product_name") or "Handcrafted Product",
        description=description,
        materials=materials,
        craft_type=result.get("craft_type") or req.craft_type or req.category,
        features=_as_str_list(result.get("features")),
        keywords=_as_str_list(result.get("keywords")),
        english_description=result.get("english_description") or description,
        hindi_description=result.get("hindi_description") or "",
        suggested_price=suggested_price,
        needs_more_info=bool(result.get("needs_more_info")),
        follow_up_question=result.get("follow_up_question") or None,
        raw_material_cost=_as_optional_price(result.get("raw_material_cost")),
        labour_time_hours=_as_optional_price(result.get("labour_time_hours")),
        labour_cost=_as_optional_price(result.get("labour_cost")),
        other_cost=_as_optional_price(result.get("other_cost")),
        market_price_min=_as_optional_price(result.get("market_price_min")),
        market_price_max=_as_optional_price(result.get("market_price_max")),
        category=_map_to_known_category(result.get("category"), req.category),
        origin=result.get("origin") or None,
        source=result.get("source"),
        expecting_field=result.get("expecting_field"),
        answer_accepted=bool(result.get("answer_accepted")),
        total_cost=_as_optional_price(result.get("total_cost")),
        fair_price=_as_optional_price(result.get("fair_price")),
        margin_percent=result.get("margin_percent"),
        pricing_basis=result.get("pricing_basis"),
        price_warnings=_as_str_list(result.get("price_warnings")),
        price_warning_message=result.get("price_warning_message") or None,
    )


# ============================================================
# 3. KALASATHI AI ASSISTANT CHATBOT
# ============================================================

@router.post("/chat")
def kalasathi_chat(req: ChatRequest):
    """
    Conversational support chatbot powered by Google Gemini.
    Assists with craft packaging, pricing guidance, and order lifecycle.
    """
    if not req.query.strip():
        raise HTTPException(status_code=400, detail="Query cannot be empty")

    reply = kalasathi_chat_response(req.query)
    return {
        "query": req.query,
        "reply": reply,
        "assistant": "KalaSathi AI",
    }


@router.post("/kalasathi/turn", response_model=KalaSathiTurnResponse)
def kalasathi_conversation_turn(
    req: KalaSathiTurnRequest,
    current_user: User | None = Depends(get_optional_current_user),
):
    """
    One stateless KalaSathi voice-assistant turn: the artisan's Hindi
    message plus the recent conversation (sent by the client every turn,
    never stored) -> a Hindi reply with English reference transcripts.

    Questions needing current information (schemes, trends, demand) are
    researched live; everything else is answered without any search. Works
    signed-out; a valid bearer token personalises it with the artisan's
    craft/region.

    A failed/malformed AI response is returned as status "error" — never as
    a canned or invented answer.
    """
    result = kalasathi_turn(
        message_hi=req.message_hi,
        history=[item.model_dump() for item in req.history],
        artisan_context=_artisan_context(current_user),
    )
    return KalaSathiTurnResponse(**result)


def _artisan_context(user: User | None) -> dict | None:
    """
    Only the profile facts KalaSathi needs to tailor advice and searches.
    Name, phone, email, village, bio and IDs are never sent to the model.
    """
    profile = getattr(user, "artisan_profile", None) if user else None
    if profile is None:
        return None
    context = {
        "craft_type": profile.craft_type,
        "state": profile.state,
        "district": profile.district,
        "experience_years": profile.experience_years,
    }
    return {k: v for k, v in context.items() if v not in (None, "")} or None


# ============================================================
# 4. BHASHINI SPEECH RECOGNITION (ASR)
# ============================================================

@router.post("/bhashini/asr")
def bhashini_asr(req: ASRRequest):
    """
    Convert Indian spoken voice into text.

    If `language` is not supplied (the default — the green mic's STAGE 1
    flow never sends it), the spoken language is first identified via real
    BHASHINI audio language detection, and that detected language is then
    used for BHASHINI ASR. If `language` IS explicitly supplied, detection
    is skipped and that language is used directly (manual override).

    Detection failure is a real, distinct error — it is never silently
    swallowed into a guessed/default language.
    """
    target_language = req.language
    detection_extra: dict = {}

    if not target_language:
        detection_result = detect_language(req.audio_base64)

        if detection_result.get("status") != "success":
            return {
                "status": "error",
                "error": detection_result.get("error", "language_detection_failed"),
                "message": detection_result.get(
                    "message", "Unable to detect the spoken language."
                ),
                "transcript": None,
                "language": None,
            }

        target_language = detection_result["language"]
        detection_extra = {
            "detected_language": target_language,
            "detection_confidence": detection_result.get("confidence"),
        }

    asr_result = speech_to_text(
        audio_base64=req.audio_base64,
        source_language=target_language,
    )

    return {**asr_result, **detection_extra}


# ============================================================
# 5. BHASHINI TRANSLATION (NMT)
# ============================================================

@router.post("/bhashini/translate")
def bhashini_translate(req: TranslateRequest):
    """Translate between Indian regional languages and English."""
    return translate_text(
        text=req.text,
        source_language=req.source_language,
        target_language=req.target_language,
    )


# ============================================================
# 6. BHASHINI TEXT-TO-SPEECH (TTS)
# ============================================================

@router.post("/bhashini/tts")
def bhashini_tts(req: TTSRequest):
    """Convert text into spoken Indian language audio for accessibility."""
    return text_to_speech(
        text=req.text,
        language=req.language,
    )


# ============================================================
# 7. AI PRODUCT IMAGE ENHANCER (BACKGROUND REMOVAL + STUDIO FINISH)
# ============================================================

@router.post("/enhance-image")
async def enhance_image(
    file: UploadFile = File(...),
    # STAGE 2A/2B: Photo Intelligence — optional Stage 1 context (the
    # catalogue title / an explicitly-known origin). Never sent by any
    # pre-existing caller, so omitting them reproduces the exact prior
    # behavior. Never fed into the Stage 2A visual pipeline itself — see
    # image_enhancement_service.py's module docstring for why.
    title: str | None = Form(None),
    origin: str | None = Form(None),
    # When set, this call is a lightweight follow-up on an image that was
    # already Stage-2A-enhanced earlier (the voice flow enhances the photo
    # before Stage 1's title exists yet) — skips background removal
    # entirely and just composes Stage 2B's marketplace header on top of
    # that same file (or, with no title, just re-embeds EXIF metadata).
    enhanced_image_filename: str | None = Form(None),
):
    """
    Removes the messy background from an artisan's product photo using a
    pretrained background-removal model, places the product on a clean white
    background, improves brightness/contrast/sharpness, crops/centers the
    subject, and resizes it to an e-commerce-ready 1080x1080 image.
    """
    if not file.filename:
        raise HTTPException(status_code=400, detail="Filename missing")

    contents = await file.read()
    if not contents:
        raise HTTPException(status_code=400, detail="Empty file uploaded")

    existing_bytes = (
        _load_enhanced_image_bytes(enhanced_image_filename)
        if enhanced_image_filename
        else None
    )

    if existing_bytes is not None:
        # STAGE 2B: compose the marketplace header on top of the already
        # Stage-2A-enhanced photo. Deliberately NOT wrapped into an
        # HTTPException on failure — Stage 2A's own result must always
        # remain a working fallback, so any Stage 2B problem (a bad font
        # path, an unexpected title, etc.) just keeps that existing
        # Stage 2A file exactly as it was, never breaks the upload flow.
        try:
            if title:
                processed_bytes = create_marketplace_image(existing_bytes, title=title, origin=origin)
            else:
                processed_bytes = attach_catalog_metadata(existing_bytes, title=title, origin=origin)
        except Exception as e:
            print(f"[KalaSetu AI] Stage 2B marketplace composition failed, keeping Stage 2A image: {e}")
            processed_bytes = existing_bytes
        stored_filename = enhanced_image_filename
    else:
        try:
            processed_bytes = enhance_product_image(contents, title=title, origin=origin)
        except Exception as e:
            raise HTTPException(status_code=500, detail=f"Image enhancement failed: {e}")
        stored_filename = f"{uuid4()}.jpg"

    enhanced_directory = get_enhanced_directory()
    file_path = enhanced_directory / stored_filename

    with open(file_path, "wb") as f:
        f.write(processed_bytes)

    return {
        "status": "success",
        "original_filename": file.filename,
        "enhanced_filename": stored_filename,
        "enhanced_url": f"/uploads/enhanced/{stored_filename}",
        "width": 1080,
        "height": 1080,
    }
