# ============================================================
# KALASETU - AI PRODUCT IMAGE ENHANCER SERVICE
# ============================================================
# Pipeline:
# 1. Remove the messy background using the pretrained rembg (U^2-Net) model.
# 2. Composite the product onto a clean white background.
# 3. Auto-crop/center the product subject.
# 4. Improve brightness, contrast, and sharpness.
# 5. Resize to an e-commerce-ready square format (1080x1080).
# ============================================================

import io
from threading import Lock

from PIL import Image, ImageDraw, ImageEnhance, ImageFont, ImageOps

try:
    from rembg import remove as rembg_remove, new_session as rembg_new_session
    _REMBG_AVAILABLE = True
except Exception as _rembg_import_error:
    _REMBG_AVAILABLE = False
    print(f"[KalaSetu Image Enhancer] rembg unavailable, background removal will be skipped: {_rembg_import_error}")


TARGET_SIZE = 1080

# Extra breathing room kept around the detected product when cropping.
SUBJECT_PADDING_RATIO = 0.08

BRIGHTNESS_FACTOR = 1.08
CONTRAST_FACTOR = 1.12
SHARPNESS_FACTOR = 1.5

# ------------------------------------------------------------------
# BACKGROUND REMOVAL PERFORMANCE SETTINGS
# ------------------------------------------------------------------
# Explicitly pin the lightweight U^2-Net model rather than relying on
# whichever model the installed rembg version treats as its default —
# some rembg releases default to much heavier models (e.g. BRIA RMBG 2.0 /
# BiRefNet-class), which can take 80-130+ seconds per image on CPU.
REMBG_MODEL_NAME = "u2net"

# rembg.remove() without an explicit session builds a brand-new onnxruntime
# session (model load + graph setup) on every call. That cost is paid once,
# lazily, and the session is cached here for reuse by every request.
_rembg_session = None
_rembg_session_lock = Lock()

# Background removal runs on a downscaled copy of the image — the final
# output is always resized to TARGET_SIZE anyway, so running the model at
# full phone-camera resolution (often 3000-4000px+) only adds inference
# time without improving the visible result.
REMBG_MAX_INFERENCE_DIMENSION = 1024


def _get_rembg_session():
    """Lazily creates and caches a single rembg session for the process lifetime."""
    global _rembg_session
    if _rembg_session is None:
        with _rembg_session_lock:
            if _rembg_session is None:
                _rembg_session = rembg_new_session(REMBG_MODEL_NAME)
    return _rembg_session


def _downscale_for_inference(image: Image.Image, max_dimension: int) -> Image.Image:
    """Returns a resized copy capped at max_dimension on the longest side (or the original if already smaller)."""
    width, height = image.size
    largest_side = max(width, height)

    if largest_side <= max_dimension:
        return image

    scale = max_dimension / float(largest_side)
    new_size = (max(1, round(width * scale)), max(1, round(height * scale)))
    return image.resize(new_size, Image.LANCZOS)


def enhance_product_image(
    image_bytes: bytes,
    title: str | None = None,
    origin: str | None = None,
) -> bytes:
    """
    Runs the full AI enhancement pipeline on a raw uploaded product photo and
    returns the processed image as JPEG bytes, ready to be saved to disk.

    `title`/`origin` (STAGE 2: Photo Intelligence) are optional, purely
    descriptive context — e.g. a Stage 1 catalogue title. They are never fed
    into the visual pipeline above (which has no text/prompt input at all);
    they are only embedded as EXIF metadata on the final saved image, so
    they can never alter a single pixel or cause the product's actual
    appearance to be "hallucinated" — they just describe what's already
    there. Omit them (leave as None) whenever nothing real is known yet.
    """
    source_image = Image.open(io.BytesIO(image_bytes)).convert("RGBA")

    foreground = _remove_background(source_image)

    composed = _compose_on_white(foreground)

    subject = _crop_to_subject(composed, foreground)

    enhanced = _apply_enhancements(subject)

    final_image = _fit_to_square_canvas(enhanced, TARGET_SIZE)

    return _save_as_jpeg(final_image.convert("RGB"), title=title, origin=origin)


def attach_catalog_metadata(
    image_bytes: bytes,
    title: str | None,
    origin: str | None,
) -> bytes:
    """
    STAGE 2: lightweight follow-up step for when Stage 1's catalogue title
    (and, if ever available, origin) becomes known only AFTER an image has
    already been enhanced — e.g. the voice flow enhances the photo first so
    Gemini can see it, and the title is only produced afterwards.

    Re-embeds that descriptive metadata onto the ALREADY-enhanced image
    without re-running background removal/cropping/enhancement (no rembg
    call at all) — so this is fast, and, like the metadata step in
    `enhance_product_image()`, purely descriptive: it never touches a pixel
    and so can never invent or alter what the photo actually shows.
    """
    if not title and not origin:
        return image_bytes

    try:
        image = Image.open(io.BytesIO(image_bytes)).convert("RGB")
    except Exception as e:
        print(f"[KalaSetu Image Enhancer] Could not reopen image for metadata: {e}")
        return image_bytes

    return _save_as_jpeg(image, title=title, origin=origin)


def _save_as_jpeg(image: Image.Image, title: str | None, origin: str | None) -> bytes:
    """
    Saves as JPEG, embedding title/origin as EXIF UserComment when given.

    UserComment (EXIF tag 0x9286), NOT ImageDescription — ImageDescription
    is defined as ASCII-only by the EXIF/TIFF spec and silently mangles any
    non-ASCII character (e.g. every Devanagari/Tamil/Bengali Stage 1 title,
    which is the common case here) into "?". UserComment has a defined
    Unicode encoding path (an 8-byte "UNICODE\\0" character-code prefix
    followed by UTF-16LE text) that round-trips real regional-script text
    correctly.
    """
    exif = None
    description_parts = [p.strip() for p in (title, origin) if p and p.strip()]
    if description_parts:
        try:
            text = " — ".join(description_parts)
            exif = image.getexif()
            exif[0x9286] = b"UNICODE\x00" + text.encode("utf-16-le")  # UserComment
        except Exception as e:
            print(f"[KalaSetu Image Enhancer] EXIF metadata write failed, saving without it: {e}")
            exif = None

    output_buffer = io.BytesIO()
    save_kwargs = {"format": "JPEG", "quality": 92, "optimize": True}
    if exif is not None:
        save_kwargs["exif"] = exif
    image.save(output_buffer, **save_kwargs)
    return output_buffer.getvalue()


def _remove_background(source_image: Image.Image) -> Image.Image:
    """Removes the background using a cached, lightweight rembg session, with a safe fallback."""
    if not _REMBG_AVAILABLE:
        return source_image

    try:
        session = _get_rembg_session()

        inference_input = _downscale_for_inference(source_image, REMBG_MAX_INFERENCE_DIMENSION)
        result = rembg_remove(inference_input, session=session)

        if result.mode != "RGBA":
            result = result.convert("RGBA")

        # Match the original resolution so cropping/compositing below still
        # operates on full-size coordinates.
        if result.size != source_image.size:
            result = result.resize(source_image.size, Image.LANCZOS)

        return result
    except Exception as e:
        print(f"[KalaSetu Image Enhancer] Background removal failed, using original image: {e}")
        return source_image


def _compose_on_white(foreground: Image.Image) -> Image.Image:
    """Places the (possibly transparent) foreground onto a clean white canvas."""
    white_background = Image.new("RGBA", foreground.size, (255, 255, 255, 255))
    white_background.alpha_composite(foreground)
    return white_background.convert("RGB")


def _crop_to_subject(composed: Image.Image, foreground: Image.Image) -> Image.Image:
    """Crops to the detected product bounding box (from the alpha mask), with padding."""
    if foreground.mode != "RGBA":
        return composed

    alpha_channel = foreground.split()[-1]
    bounding_box = alpha_channel.getbbox()

    if bounding_box is None:
        return composed

    left, top, right, bottom = bounding_box
    width, height = right - left, bottom - top

    pad_x = int(width * SUBJECT_PADDING_RATIO)
    pad_y = int(height * SUBJECT_PADDING_RATIO)

    left = max(0, left - pad_x)
    top = max(0, top - pad_y)
    right = min(composed.width, right + pad_x)
    bottom = min(composed.height, bottom + pad_y)

    return composed.crop((left, top, right, bottom))


def _apply_enhancements(image: Image.Image) -> Image.Image:
    """Improves brightness, contrast, and sharpness for a professional studio look."""
    image = ImageEnhance.Brightness(image).enhance(BRIGHTNESS_FACTOR)
    image = ImageEnhance.Contrast(image).enhance(CONTRAST_FACTOR)
    image = ImageEnhance.Sharpness(image).enhance(SHARPNESS_FACTOR)
    return image


def _fit_to_square_canvas(image: Image.Image, target_size: int) -> Image.Image:
    """Centers the product on a square white canvas and resizes to the target size."""
    return ImageOps.pad(
        image,
        (target_size, target_size),
        method=Image.LANCZOS,
        color=(255, 255, 255),
        centering=(0.5, 0.5),
    )


# ============================================================
# STAGE 2B - MARKETPLACE IMAGE HEADER
# ============================================================
# Adds a small, clean header (Stage 1's catalogue title, plus origin only
# when one is actually known) ABOVE the Stage 2A enhanced photo — never on
# top of it. The enhanced image itself is pasted in completely unchanged,
# so this step can only ever add header pixels; it can never alter,
# recrop, recolor, or regenerate a single pixel of the product photo.
# Deterministic PIL composition only — no AI/generative call of any kind.
# ============================================================

# Matches the app's real theme (lib/theme/app_theme.dart) rather than
# arbitrary colors, so the header looks native to the rest of the app.
_HEADER_BACKGROUND = (244, 239, 234)  # AppTheme.surfaceWarm
_TITLE_COLOR = (35, 35, 35)           # AppTheme.textDark
_ORIGIN_COLOR = (122, 117, 112)       # AppTheme.textMuted
_SEPARATOR_COLOR = (235, 228, 220)    # AppTheme.borderLight

_FONT_DIR = "/usr/share/fonts/truetype/noto"
# One font file per script Stage 1 can currently produce a title in (the
# app's own supported languages: Hindi, English, Tamil, Bengali). A single
# font file cannot render every script, so the dominant script of the
# actual text picks which file to use.
_FONT_FILES = {
    "devanagari": f"{_FONT_DIR}/NotoSansDevanagari-Regular.ttf",
    "bengali": f"{_FONT_DIR}/NotoSansBengali-Regular.ttf",
    "tamil": f"{_FONT_DIR}/NotoSansTamil-Regular.ttf",
    "latin": f"{_FONT_DIR}/NotoSans-Regular.ttf",
}

TITLE_FONT_SIZE = 42
TITLE_FONT_MIN_SIZE = 26
ORIGIN_FONT_SIZE = 26

_HEADER_SIDE_MARGIN = 48
_HEADER_TOP_PADDING = 28
_HEADER_BOTTOM_PADDING = 28
_TITLE_ORIGIN_GAP = 6

_font_cache: dict = {}


def _dominant_script(text: str) -> str:
    """
    Picks a font file by checking the FIRST script-specific character found
    (Devanagari/Bengali/Tamil Unicode block), defaulting to Latin/English.
    Good enough for a short product title, which is realistically written
    in a single script/language throughout.
    """
    for ch in text:
        code_point = ord(ch)
        if 0x0900 <= code_point <= 0x097F:
            return "devanagari"
        if 0x0980 <= code_point <= 0x09FF:
            return "bengali"
        if 0x0B80 <= code_point <= 0x0BFF:
            return "tamil"
    return "latin"


def _get_font(script: str, size: int) -> ImageFont.FreeTypeFont:
    """Lazily loads and caches one font file+size combination for reuse."""
    cache_key = (script, size)
    if cache_key not in _font_cache:
        font_path = _FONT_FILES.get(script, _FONT_FILES["latin"])
        try:
            _font_cache[cache_key] = ImageFont.truetype(font_path, size)
        except Exception as e:
            print(f"[KalaSetu Image Enhancer] Could not load font '{font_path}': {e}")
            _font_cache[cache_key] = ImageFont.load_default()
    return _font_cache[cache_key]


def _fit_single_line(
    draw: ImageDraw.ImageDraw,
    text: str,
    script: str,
    starting_size: int,
    min_size: int,
    max_width: int,
) -> tuple[str, ImageFont.FreeTypeFont]:
    """
    Returns (text, font) such that `text` rendered in `font` fits within
    `max_width` on one line — shrinking the font size first, then
    truncating with an ellipsis as a last resort, so a header line can
    never overflow onto/beyond the product image below it.
    """
    size = starting_size
    while size >= min_size:
        font = _get_font(script, size)
        if draw.textlength(text, font=font) <= max_width:
            return text, font
        size -= 2

    font = _get_font(script, min_size)
    truncated = text
    while len(truncated) > 1 and draw.textlength(truncated + "…", font=font) > max_width:
        truncated = truncated[:-1]
    if truncated != text:
        truncated += "…"
    return truncated, font


def create_marketplace_image(
    enhanced_image_bytes: bytes,
    title: str,
    origin: str | None = None,
) -> bytes:
    """
    STAGE 2B: composes the final marketplace-ready image — a small header
    (Stage 1's catalogue title, and origin only if one is actually known)
    placed ABOVE the already Stage-2A-enhanced product photo, which is
    pasted in verbatim and therefore pixel-for-pixel unchanged.

    Raises on any failure (caller decides the Stage 2A-only fallback);
    never silently returns a half-composed image.

    Idempotent / safely re-callable: if `enhanced_image_bytes` already has a
    header from a PREVIOUS call to this function (e.g. re-compositing with
    a translated title at publish time), that header is stripped first, so
    the result always has exactly one header — never two stacked ones.
    Stage 2A's product photo is always exactly TARGET_SIZE square; any
    extra height above that is a previously-drawn header band, and the
    bottom TARGET_SIZE rows are that unmodified original product photo.
    """
    title = (title or "").strip()
    if not title:
        raise ValueError("create_marketplace_image requires a non-empty title")
    origin = (origin or "").strip() or None

    enhanced_image = Image.open(io.BytesIO(enhanced_image_bytes)).convert("RGB")
    if enhanced_image.height > TARGET_SIZE:
        enhanced_image = enhanced_image.crop((
            0,
            enhanced_image.height - TARGET_SIZE,
            enhanced_image.width,
            enhanced_image.height,
        ))
    width = enhanced_image.width
    max_text_width = width - (2 * _HEADER_SIDE_MARGIN)

    # A throwaway 1x1 canvas purely to measure text extents before the
    # real header is drawn (PIL requires a draw context to measure text).
    measurer = ImageDraw.Draw(Image.new("RGB", (1, 1)))

    title_text, title_font = _fit_single_line(
        measurer, title, _dominant_script(title),
        TITLE_FONT_SIZE, TITLE_FONT_MIN_SIZE, max_text_width,
    )
    title_bbox = measurer.textbbox((0, 0), title_text, font=title_font)
    title_height = title_bbox[3] - title_bbox[1]

    origin_text = None
    origin_font = None
    origin_height = 0
    if origin:
        origin_text, origin_font = _fit_single_line(
            measurer, origin, _dominant_script(origin),
            ORIGIN_FONT_SIZE, ORIGIN_FONT_SIZE, max_text_width,
        )
        origin_bbox = measurer.textbbox((0, 0), origin_text, font=origin_font)
        origin_height = origin_bbox[3] - origin_bbox[1]

    header_height = (
        _HEADER_TOP_PADDING
        + title_height
        + (_TITLE_ORIGIN_GAP + origin_height if origin_text else 0)
        + _HEADER_BOTTOM_PADDING
    )
    # Rounded up to a multiple of JPEG's 8px block size, so the photo
    # region below stays aligned to the same block grid it would use on
    # its own — keeping the re-encode as close to the original as possible.
    header_height = ((header_height + 7) // 8) * 8

    final_image = Image.new("RGB", (width, enhanced_image.height + header_height), _HEADER_BACKGROUND)
    draw = ImageDraw.Draw(final_image)

    cursor_y = _HEADER_TOP_PADDING
    title_x = (width - measurer.textlength(title_text, font=title_font)) / 2
    draw.text((title_x, cursor_y - title_bbox[1]), title_text, font=title_font, fill=_TITLE_COLOR)
    cursor_y += title_height

    if origin_text:
        cursor_y += _TITLE_ORIGIN_GAP
        origin_x = (width - measurer.textlength(origin_text, font=origin_font)) / 2
        draw.text((origin_x, cursor_y - origin_bbox[1]), origin_text, font=origin_font, fill=_ORIGIN_COLOR)

    draw.line(
        [(0, header_height - 1), (width, header_height - 1)],
        fill=_SEPARATOR_COLOR,
        width=1,
    )

    # The enhanced photo is pasted in exactly as-is — this is the only
    # place it's touched, and it's a verbatim copy, not a redraw/recrop.
    final_image.paste(enhanced_image, (0, header_height))

    output_buffer = io.BytesIO()
    final_image.save(output_buffer, format="JPEG", quality=92, optimize=True)
    return output_buffer.getvalue()
