# ============================================================
# KALASETU - DETERMINISTIC COST-ANSWER PARSER
# ============================================================
# Reads the artisan's short answer to ONE pricing question (material cost,
# labour time or other cost) without an LLM. The number itself comes from
# the existing B2B Hindi number parser (b2b_service.parse_hindi_number);
# this module only adds what that parser does not know about: which
# question is being answered, whether the answer's UNITS fit it (rupees vs
# hours — "25 साल", "तीन दिन", "200 ग्राम" are not answers), and plain
# "no other cost" phrases.
#
#   parsed      -> use this value; it is authoritative (never overwritten)
#   not_parsed  -> no usable number here; the LLM may try (fallback)
#   ambiguous   -> conflicting numbers or units that contradict the
#                  question; do NOT guess (not even via the LLM) — re-ask
# ============================================================

import re
import unicodedata

from pydantic import BaseModel

from .b2b_service import parse_hindi_number
# The single selling-price word check (shared with stated-price verification).
from .pricing_service import _is_selling_price_sentence

MONEY_FIELDS = ("raw_material_cost", "other_cost")
TIME_FIELD = "labour_time_hours"

# Sanity bounds against misheard/garbled speech — not business limits.
MAX_MONEY = 1_000_000
MAX_HOURS = 1_000

# Longer answers are narratives, not a direct answer: left to the LLM.
MAX_ANSWER_WORDS = 12

_MONEY_WORDS = {
    "रुपये", "रुपए", "रुपया", "रुपयों", "रूपये", "रूपए", "रूपया", "रु", "₹",
    "rs", "rupee", "rupees", "inr",
}
_HOUR_PREFIXES = ("घंट", "घण्ट", "hour", "hr")
_OTHER_TIME_PREFIXES = (
    "मिनट", "दिन", "साल", "वर्ष", "महीन", "हफ्त", "हफ़्त", "सप्ताह",
    "minute", "min", "day", "year", "month", "week",
)
_QUANTITY_PREFIXES = (
    "ग्राम", "किलो", "मीटर", "लीटर", "पीस", "दर्जन", "नग",
    "gram", "kg", "kilo", "meter", "metre", "litre", "liter", "piece", "dozen",
)

# "No other cost" — accepted as 0 ONLY for the other-cost question (which
# itself says "अगर नहीं, तो शून्य बताएं"), and only when the WHOLE answer is
# made of these words and contains a negation. "नहीं पता" (don't know) is
# therefore not zero: "पता" is not in the list.
_ZERO_PHRASE_WORDS = {
    "कोई", "कुछ", "भी", "और", "खर्च", "खर्चा", "खर्चे", "नहीं", "नही", "है", "हैं",
    "हुआ", "हुए", "था", "थे", "जी", "बस", "लगा", "लगी", "लगे", "अलग", "अतिरिक्त",
    "दूसरा", "इसके", "अलावा", "तो", "बाकी", "बाक़ी", "हां", "हाँ",
}
_NEGATIONS = {"नहीं", "नही"}

_WORD_SPLIT = re.compile(r"[\s.,!?।|:;\"'()\-/]+")


class CostAnswerParse(BaseModel):
    # "parsed" | "not_parsed" | "ambiguous"
    status: str
    value: int | float | None = None
    # Why it was not parsed, e.g. "unit_mismatch", "no_number".
    reason: str | None = None

    @property
    def parsed(self) -> bool:
        return self.status == "parsed"


# A turn/sentence break: "." or "।" followed by any whitespace (including
# non-breaking spaces, tabs and newlines), or directly by a non-digit
# character ("पचास रुपये.शून्य"). A decimal point ("2.5 घंटे") never breaks.
_TURN_BREAK = re.compile(r"[.।]+(?:\s+|(?=[^\d\s.।]))")
# "Rs. 50" / "रु. 50": the abbreviation's period is not a break.
_CURRENCY_ABBREVIATION = re.compile(r"(?:^|(?<=\s))(rs|रु)\.", re.IGNORECASE)
_TRAILING_PUNCTUATION = re.compile(r"[\s.।!?]+$")


def current_answer(voice_transcript: str | None) -> str:
    """
    The latest turn's answer from the accumulated voice transcript. The
    app joins turns as "<description>. <answer 1>. <answer 2>", so the
    current answer is the last non-empty segment after a sentence break —
    never merged with an earlier answer or the description.
    """
    text = _CURRENCY_ABBREVIATION.sub(r"\1 ", voice_transcript or "")
    text = _TRAILING_PUNCTUATION.sub("", text.strip())
    segments = [s.strip() for s in _TURN_BREAK.split(text) if s.strip()]
    return segments[-1] if segments else ""


def _words(text: str) -> list[str]:
    text = unicodedata.normalize("NFC", text).replace("ँ", "ं").lower()
    # "₹50" / "रु50": separate the currency sign from the digits.
    text = re.sub(r"(₹|रु)(?=\d)", r"\1 ", text)
    return [w for w in _WORD_SPLIT.split(text) if w]


def _has(words: list[str], prefixes: tuple[str, ...]) -> bool:
    return any(w.startswith(prefixes) for w in words)


def _is_zero_phrase(words: list[str]) -> bool:
    return bool(words) and all(w in _ZERO_PHRASE_WORDS for w in words) and any(
        w in _NEGATIONS for w in words
    )


def parse_cost_answer(field: str, answer: str | None) -> CostAnswerParse:
    """
    Deterministically reads `answer` as the value for pricing `field`
    ("raw_material_cost" / "labour_time_hours" / "other_cost").
    """
    words = _words(answer or "")
    if not words:
        return CostAnswerParse(status="not_parsed", reason="empty")
    if len(words) > MAX_ANSWER_WORDS:
        return CostAnswerParse(status="not_parsed", reason="too_long")

    money_unit = any(w in _MONEY_WORDS for w in words)
    hour_unit = _has(words, _HOUR_PREFIXES)
    other_time_unit = _has(words, _OTHER_TIME_PREFIXES)
    quantity_unit = _has(words, _QUANTITY_PREFIXES)

    # The answer's units must fit the question: an hour/day/year/weight
    # answers something else ("मैं 25 साल से…", "200 ग्राम"), and rupees
    # are never hours ("पचास रुपये" -> not 50 hours).
    # A selling-price statement ("इसकी कीमत पाँच सौ रुपये है") is never a
    # cost answer — that is left to the separate stated-price verification.
    if _is_selling_price_sentence(answer or ""):
        return CostAnswerParse(status="ambiguous", reason="selling_price_statement")

    if field in MONEY_FIELDS:
        if hour_unit or other_time_unit or quantity_unit:
            return CostAnswerParse(status="ambiguous", reason="unit_mismatch")
    elif field == TIME_FIELD:
        if money_unit or other_time_unit or quantity_unit:
            return CostAnswerParse(status="ambiguous", reason="unit_mismatch")
    else:
        return CostAnswerParse(status="not_parsed", reason="unknown_field")

    number = parse_hindi_number(answer)
    if not number.parsed_ok:
        if number.error in ("conflicting_numbers", "ambiguous_number"):
            return CostAnswerParse(status="ambiguous", reason=number.error)
        if field == "other_cost" and _is_zero_phrase(words):
            return CostAnswerParse(status="parsed", value=0, reason="zero_phrase")
        return CostAnswerParse(status="not_parsed", reason="no_number")

    value = number.value
    limit = MAX_HOURS if field == TIME_FIELD else MAX_MONEY
    if value < 0 or value > limit:
        return CostAnswerParse(status="ambiguous", reason="out_of_range")
    return CostAnswerParse(status="parsed", value=value)
