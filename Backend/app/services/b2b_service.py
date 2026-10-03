# ============================================================
# KALASETU - B2B / BULK SELLING SERVICE (deterministic core)
# ============================================================
# Pure business logic for the "💼 Sell in Bulk?" voice setup:
#
#   A. Hindi number parsing (Bhashini STT answers -> numbers)
#   B. the B2B question state machine
#        available_qty -> production_days -> min_order_qty -> complete
#   C. validation
#   D. bulk-price suggestion within  unit_cost <= bulk <= retail
#
# Deliberately NO LLM/Groq calls, NO database access, and NO knowledge of
# Product.stock / Product.price persistence — callers pass plain values in
# and get structured results back, so this module is fully deterministic
# and independently testable. It is also fully separate from the retail
# Dynamic Pricing Assistant in gemini_service.py: the unit cost that
# pricing flow computes (material + labour + other) is an INPUT here,
# never recalculated.
# ============================================================

import os
import re
import unicodedata
from decimal import Decimal, ROUND_HALF_UP
from typing import Literal

from pydantic import BaseModel, Field, computed_field


# ------------------------------------------------------------
# FIELDS, FIXED QUESTIONS, LIMITS
# ------------------------------------------------------------

# Asked strictly in this order, one at a time.
B2B_FIELDS = ("available_qty", "production_days", "min_order_qty")

# Fixed, Python-authored, artisan-friendly Hindi — never LLM phrasing and
# never B2B jargon ("MOQ", "lead time", "wholesale").
B2B_QUESTIONS = {
    "available_qty": "आप कुल कितने पीस दे सकते हैं?",
    "production_days": "इतने पीस तैयार करने में कितने दिन लगेंगे?",
    "min_order_qty": "एक ऑर्डर में कम से कम कितने पीस लेंगे?",
}

# A bulk order is at least 2 pieces. Because min_order_qty must also be
# <= available_qty, fewer than 2 available pieces could never satisfy any
# minimum-order answer (the Q&A would re-ask forever), so available_qty
# shares the same lower bound.
MIN_BULK_QTY = 2

# Sanity upper bounds that reject absurd/misheard input (e.g. an STT
# "दो लाख" for "दो सौ"), not real business limits.
MAX_AVAILABLE_QTY = 100_000
MAX_PRODUCTION_DAYS = 365

# Short, fixed Hindi explanations a caller can speak BEFORE re-asking the
# same question after a failed parse/validation.
ERROR_MESSAGES = {
    "no_number": "माफ़ कीजिए, संख्या समझ नहीं आई।",
    "conflicting_numbers": "कृपया सिर्फ़ एक संख्या बताएं।",
    "ambiguous_number": "कृपया सिर्फ़ एक संख्या बताएं।",
    "not_whole_number": "कृपया पूरी संख्या बताएं।",
    "negative": "संख्या शून्य से ज़्यादा होनी चाहिए।",
    "zero": "संख्या शून्य से ज़्यादा होनी चाहिए।",
    "available_qty_below_bulk_minimum": "थोक में बेचने के लिए कम से कम दो पीस होने चाहिए।",
    "available_qty_too_large": "यह संख्या बहुत बड़ी है।",
    "production_days_too_large": "यह बहुत ज़्यादा दिन हैं।",
    "min_order_qty_below_minimum": "एक ऑर्डर में कम से कम दो पीस होने चाहिए।",
    "min_order_qty_exceeds_available": "यह आपके कुल पीस से ज़्यादा है।",
}


# ------------------------------------------------------------
# CONFIGURATION
# ------------------------------------------------------------

DEFAULT_BULK_DISCOUNT_PERCENT = 10.0


def _get_bulk_discount_percent() -> float:
    """
    B2B bulk pricing: the percentage taken off the artisan's retail price
    (Product.price) to suggest a per-piece bulk price, before clamping to
    [unit_cost, retail_price]. Configurable via B2B_BULK_DISCOUNT_PERCENT;
    defaults to 10.

    Like DEFAULT_LABOUR_RATE_PER_HOUR, this is an MVP assumption, not a
    researched market rate. Values outside [0, 100) are rejected (falling
    back to the default) — a negative "discount" would price bulk above
    retail, and 100% would price it at zero.
    """
    try:
        value = float(os.getenv("B2B_BULK_DISCOUNT_PERCENT", str(DEFAULT_BULK_DISCOUNT_PERCENT)))
    except ValueError:
        return DEFAULT_BULK_DISCOUNT_PERCENT
    if not 0 <= value < 100:
        return DEFAULT_BULK_DISCOUNT_PERCENT
    return value


# ------------------------------------------------------------
# RESULT MODELS
# ------------------------------------------------------------

class NumberParseResult(BaseModel):
    parsed_ok: bool
    # int when whole, float for fractional speech like "डेढ़" (1.5).
    value: int | float | None = None
    # Every distinct number found — lets a caller show/explain a conflict.
    candidates: list[int | float] = Field(default_factory=list)
    error: str | None = None
    error_message: str | None = None


class ValidationResult(BaseModel):
    ok: bool
    error: str | None = None
    error_message: str | None = None


class BulkPriceResult(BaseModel):
    ok: bool
    bulk_price: Decimal | None = None
    # unit_cost when known, else None (NEVER invented — see suggest_bulk_price).
    price_floor: Decimal | None = None
    price_ceiling: Decimal | None = None
    discount_percent: float | None = None
    unit_cost_known: bool = False
    # "floor" / "ceiling" when the discounted value had to be clamped.
    clamped_to: str | None = None
    error: str | None = None
    warnings: list[str] = Field(default_factory=list)


class B2BTurnResult(BaseModel):
    # None = no answer was processed this turn (e.g. just starting).
    parsed_ok: bool | None = None
    validation_ok: bool | None = None
    answered_field: str | None = None
    parsed_value: int | float | None = None

    available_qty: int | None = None
    production_days: int | None = None
    min_order_qty: int | None = None

    expecting_field: str | None = None
    needs_more_info: bool = True
    follow_up_question: str | None = None

    error: str | None = None
    error_message: str | None = None
    warnings: list[str] = Field(default_factory=list)

    # Every stored value came from the artisan's own answer.
    value_sources: dict[str, str] = Field(default_factory=dict)

    # Filled only once complete AND a retail_price was supplied.
    bulk_price: Decimal | None = None
    price_floor: Decimal | None = None
    price_ceiling: Decimal | None = None
    unit_cost_known: bool | None = None
    price_error: str | None = None
    price_warnings: list[str] = Field(default_factory=list)

    @computed_field
    @property
    def status(self) -> Literal["parse_failed", "validation_failed", "needs_more_info", "complete"]:
        """One-word outcome of this turn, derived from the fields above:
        couldn't parse / parsed but invalid / valid, ask next / all done."""
        if self.parsed_ok is False:
            return "parse_failed"
        if self.validation_ok is False:
            return "validation_failed"
        return "needs_more_info" if self.needs_more_info else "complete"


# ------------------------------------------------------------
# A. HINDI NUMBER PARSING
# ------------------------------------------------------------

def _normalize_text(text: str) -> str:
    """
    Unifies spelling variants Bhashini STT produces for the same word:
    NFC (so a precomposed nukta letter like 'ड़' U+095C equals 'ड' + '़'),
    chandrabindu -> anusvara ("पाँच" == "पांच"), Devanagari digits -> ASCII,
    thousands separators inside digit groups, and "छ:" (ASCII colon) ->
    "छः" (visarga).
    """
    text = unicodedata.normalize("NFC", text or "")
    text = text.replace("ँ", "ं")
    text = text.translate(str.maketrans("०१२३४५६७८९", "0123456789"))
    text = re.sub(r"(?<=\d),(?=\d)", "", text)
    text = text.replace("छ:", "छः")
    return text


def _key(word: str) -> str:
    return _normalize_text(word)


# Hindi 0-99 (standard spellings + common STT variants).
_UNIT_WORDS_RAW = {
    0: ["शून्य", "जीरो", "ज़ीरो"],
    1: ["एक"], 2: ["दो"], 3: ["तीन"], 4: ["चार"], 5: ["पाँच", "पांच"],
    6: ["छह", "छः", "छे", "छै"], 7: ["सात"], 8: ["आठ"], 9: ["नौ"], 10: ["दस"],
    11: ["ग्यारह"], 12: ["बारह"], 13: ["तेरह"], 14: ["चौदह"], 15: ["पंद्रह", "पन्द्रह"],
    16: ["सोलह"], 17: ["सत्रह", "सत्तरह"], 18: ["अठारह", "अट्ठारह"], 19: ["उन्नीस"], 20: ["बीस"],
    21: ["इक्कीस"], 22: ["बाईस", "बाइस"], 23: ["तेईस", "तेइस"], 24: ["चौबीस"], 25: ["पच्चीस"],
    26: ["छब्बीस"], 27: ["सत्ताईस", "सत्ताइस"], 28: ["अट्ठाईस", "अट्ठाइस", "अठाईस"], 29: ["उनतीस", "उन्तीस"], 30: ["तीस"],
    31: ["इकतीस", "इकत्तीस"], 32: ["बत्तीस"], 33: ["तैंतीस", "तेंतीस"], 34: ["चौंतीस", "चौतीस"], 35: ["पैंतीस"],
    36: ["छत्तीस"], 37: ["सैंतीस"], 38: ["अड़तीस"], 39: ["उनतालीस", "उनचालीस"], 40: ["चालीस"],
    41: ["इकतालीस"], 42: ["बयालीस"], 43: ["तैंतालीस", "तेंतालीस"], 44: ["चवालीस", "चौवालीस"], 45: ["पैंतालीस"],
    46: ["छियालीस", "छयालीस"], 47: ["सैंतालीस"], 48: ["अड़तालीस"], 49: ["उनचास"], 50: ["पचास"],
    51: ["इक्यावन"], 52: ["बावन"], 53: ["तिरेपन", "तिरपन"], 54: ["चौवन", "चव्वन"], 55: ["पचपन"],
    56: ["छप्पन"], 57: ["सत्तावन"], 58: ["अट्ठावन", "अठावन"], 59: ["उनसठ"], 60: ["साठ"],
    61: ["इकसठ"], 62: ["बासठ"], 63: ["तिरसठ"], 64: ["चौंसठ"], 65: ["पैंसठ"],
    66: ["छियासठ"], 67: ["सड़सठ", "सरसठ"], 68: ["अड़सठ"], 69: ["उनहत्तर"], 70: ["सत्तर"],
    71: ["इकहत्तर"], 72: ["बहत्तर"], 73: ["तिहत्तर"], 74: ["चौहत्तर"], 75: ["पचहत्तर"],
    76: ["छिहत्तर"], 77: ["सतहत्तर"], 78: ["अठहत्तर"], 79: ["उन्यासी", "उनासी"], 80: ["अस्सी"],
    81: ["इक्यासी"], 82: ["बयासी"], 83: ["तिरासी"], 84: ["चौरासी"], 85: ["पचासी"],
    86: ["छियासी"], 87: ["सत्तासी"], 88: ["अट्ठासी", "अठासी"], 89: ["नवासी", "नवासि"], 90: ["नब्बे"],
    91: ["इक्यानवे"], 92: ["बानवे"], 93: ["तिरानवे"], 94: ["चौरानवे"], 95: ["पचानवे"],
    96: ["छियानवे"], 97: ["सत्तानवे"], 98: ["अट्ठानवे", "अठानवे"], 99: ["निन्यानवे"],
}
_UNIT_WORDS = {_key(w): n for n, words in _UNIT_WORDS_RAW.items() for w in words}

# (value, rank): larger multipliers must come first, each at most once.
_MULTIPLIERS = {
    _key("सौ"): (100, 1),
    _key("हज़ार"): (1_000, 2), _key("हजार"): (1_000, 2),
    _key("लाख"): (100_000, 3),
}

# Standalone fractions ("डेढ़ सौ" = 150, "ढाई सौ" = 250).
_FRACTION_WORDS = {_key("डेढ़"): 1.5, _key("डेढ"): 1.5, _key("ढाई"): 2.5}

# Modifiers applied to the NEXT number ("साढ़े तीन सौ" = 350).
_MODIFIERS = {
    _key("साढ़े"): 0.5, _key("साढे"): 0.5,
    _key("सवा"): 0.25,
    _key("पौने"): -0.25,
}

_NEGATIVE_WORDS = {_key("माइनस"), _key("ऋण")}

# "एक" is also the Hindi indefinite article. The min-order question itself
# says "एक ऑर्डर में ...", and an artisan echoing it ("एक ऑर्डर में पच्चीस
# पीस") must not look like the two conflicting numbers 1 and 25. "एक"
# immediately followed by one of these words is read as "a/one order",
# "at once", "together" — never as a quantity.
_EK_ARTICLE_NEXT_WORDS = {_key("ऑर्डर"), _key("आर्डर"), _key("बार"), _key("साथ")}
_EK = _key("एक")

_DIGIT_TOKEN = re.compile(r"-?\d+(?:\.\d+)?$")
_TOKEN_PATTERN = re.compile(r"-?\d+(?:\.\d+)?|[^\s\d.,!?।|:;\"'()\-/]+")
_SEGMENT_BREAK = re.compile(r"(?<!\d)\.|\.(?!\d)|[,!?।|;:]")


class _Malformed(Exception):
    pass


def _tokenize(text: str) -> list[str]:
    tokens = []
    for m in _TOKEN_PATTERN.finditer(text):
        token = m.group(0)
        # A leading "-" only means negative at the start of a word;
        # "25-30" is two numbers, never 25 and -30.
        if token.startswith("-") and m.start() > 0 and not text[m.start() - 1].isspace():
            token = token[1:]
        # "छह्" -> "छह": drop a trailing virama STT sometimes emits.
        tokens.append(token.rstrip("्"))
    return tokens


def _is_numberish(tokens: list[str], i: int) -> bool:
    t = tokens[i]
    if t == _EK and i + 1 < len(tokens) and tokens[i + 1] in _EK_ARTICLE_NEXT_WORDS:
        return False
    return (
        bool(_DIGIT_TOKEN.match(t))
        or t in _UNIT_WORDS or t in _MULTIPLIERS or t in _FRACTION_WORDS
        or t in _MODIFIERS or t in _NEGATIVE_WORDS
    )


def _has_numeric_content(run: list[str]) -> bool:
    return any(
        _DIGIT_TOKEN.match(t) or t in _UNIT_WORDS or t in _MULTIPLIERS or t in _FRACTION_WORDS
        for t in run
    )


def _read_small(run: list[str], i: int) -> tuple[float | None, int]:
    """One 'small' number at run[i]: a digit token, 0-99 word, fraction
    word, or modifier + 0-99 word. (None, i) if run[i] is a multiplier."""
    t = run[i]
    if t in _MULTIPLIERS:
        return None, i
    if _DIGIT_TOKEN.match(t):
        return float(t), i + 1
    if t in _FRACTION_WORDS:
        return _FRACTION_WORDS[t], i + 1
    if t in _MODIFIERS:
        if i + 1 < len(run) and run[i + 1] in _UNIT_WORDS:
            return _UNIT_WORDS[run[i + 1]] + _MODIFIERS[t], i + 2
        # Directly before a multiplier the modifier applies to one of it:
        # "सवा सौ" = 125, "पौने सौ" = 75.
        if i + 1 < len(run) and run[i + 1] in _MULTIPLIERS:
            return 1 + _MODIFIERS[t], i + 1
        raise _Malformed
    if t in _UNIT_WORDS:
        return float(_UNIT_WORDS[t]), i + 1
    raise _Malformed


def _evaluate_run(run: list[str]) -> float:
    """
    Strictly evaluates ONE run of consecutive number tokens as a single
    Indian-system number:  [N लाख] [N हज़ार] [N सौ] [units]  — descending,
    each part at most once, units (0-99) only last. Anything else ("दो
    तीन", "दो सौ तीन सौ") is malformed: a caller must never guess which
    number the artisan meant.
    """
    i, negative = 0, False
    if run and run[0] in _NEGATIVE_WORDS:
        negative, i = True, 1
    if i >= len(run):
        raise _Malformed

    total, last_rank, n = 0.0, 99, len(run)
    while i < n:
        small, j = _read_small(run, i)
        if j < n and run[j] in _MULTIPLIERS:
            multiplier, rank = _MULTIPLIERS[run[j]]
            if rank >= last_rank:
                raise _Malformed
            if small is None:
                small = 1.0  # bare "सौ" / "हज़ार"
            if small <= 0 or small >= 100:
                raise _Malformed
            total += small * multiplier
            last_rank, i = rank, j + 1
        else:
            if small is None or last_rank == 0 or j != n:
                raise _Malformed
            if total and small >= 100:
                raise _Malformed
            total += small
            last_rank, i = 0, j
    return -total if negative else total


def _as_number(value: float) -> int | float:
    return int(value) if float(value).is_integer() else value


def parse_hindi_number(text: str | None) -> NumberParseResult:
    """
    Deterministically extracts THE number from a short spoken answer
    ("दो सौ पीस" -> 200, "पच्चीस" -> 25, "२५" -> 25, "15 दिन" -> 15).

    Consecutive number words form one candidate; non-number words
    ("पीस", "दिन", "लगभग") separate candidates. Succeeds only when exactly
    one distinct number is present — "20 से 25", "दो-तीन दिन" and "25-30"
    all fail with an explicit error instead of silently picking one.
    """
    runs: list[list[str]] = []
    # Punctuation ends a candidate too ("पच्चीस, पच्चीस" = the same number
    # twice; "दो सौ, पच्चीस" = two numbers) — except a decimal point.
    for segment in _SEGMENT_BREAK.split(_normalize_text(text or "")):
        tokens = _tokenize(segment)
        current: list[str] = []
        for i in range(len(tokens)):
            if _is_numberish(tokens, i):
                current.append(tokens[i])
            elif current:
                runs.append(current)
                current = []
        if current:
            runs.append(current)

    values: list[int | float] = []
    for run in runs:
        if not _has_numeric_content(run):
            continue  # e.g. a lone "सवा" / "ऋण" (debt) — not a number
        try:
            value = _as_number(_evaluate_run(run))
        except _Malformed:
            return NumberParseResult(
                parsed_ok=False, error="ambiguous_number",
                error_message=ERROR_MESSAGES["ambiguous_number"],
            )
        if value not in values:
            values.append(value)

    if not values:
        return NumberParseResult(
            parsed_ok=False, error="no_number", error_message=ERROR_MESSAGES["no_number"],
        )
    if len(values) > 1:
        return NumberParseResult(
            parsed_ok=False, candidates=values, error="conflicting_numbers",
            error_message=ERROR_MESSAGES["conflicting_numbers"],
        )
    return NumberParseResult(parsed_ok=True, value=values[0], candidates=values)


# ------------------------------------------------------------
# C. VALIDATION  (never clamps — invalid values are rejected)
# ------------------------------------------------------------

def _fail(error: str) -> ValidationResult:
    return ValidationResult(ok=False, error=error, error_message=ERROR_MESSAGES.get(error))


def _whole_number_error(value) -> str | None:
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return "not_whole_number"
    if not float(value).is_integer():
        return "not_whole_number"
    if value < 0:
        return "negative"
    if value == 0:
        return "zero"
    return None


def validate_available_qty(value) -> ValidationResult:
    error = _whole_number_error(value)
    if error:
        return _fail(error)
    if value < MIN_BULK_QTY:
        return _fail("available_qty_below_bulk_minimum")
    if value > MAX_AVAILABLE_QTY:
        return _fail("available_qty_too_large")
    return ValidationResult(ok=True)


def validate_production_days(value) -> ValidationResult:
    error = _whole_number_error(value)
    if error:
        return _fail(error)
    if value > MAX_PRODUCTION_DAYS:
        return _fail("production_days_too_large")
    return ValidationResult(ok=True)


def validate_min_order_qty(value, available_qty) -> ValidationResult:
    error = _whole_number_error(value)
    if error:
        return _fail(error)
    if value < MIN_BULK_QTY:
        return _fail("min_order_qty_below_minimum")
    if available_qty is not None and value > available_qty:
        return _fail("min_order_qty_exceeds_available")
    return ValidationResult(ok=True)


def _validate_field(field: str, value, available_qty) -> ValidationResult:
    if field == "available_qty":
        return validate_available_qty(value)
    if field == "production_days":
        return validate_production_days(value)
    return validate_min_order_qty(value, available_qty)


# ------------------------------------------------------------
# D. BULK PRICE
# ------------------------------------------------------------

def _to_money(value) -> Decimal | None:
    if value is None or isinstance(value, bool):
        return None
    try:
        amount = Decimal(str(value))
    except (ArithmeticError, ValueError):
        return None
    return amount if amount.is_finite() else None


def _clamp_to_bounds(candidate: Decimal, floor: Decimal | None, ceiling: Decimal) -> tuple[Decimal, str | None]:
    """floor <= price <= ceiling, reporting which bound (if any) applied."""
    if candidate > ceiling:
        return ceiling, "ceiling"
    if floor is not None and candidate < floor:
        return floor, "floor"
    return candidate, None


def suggest_bulk_price(retail_price, unit_cost=None, discount_percent: float | None = None) -> BulkPriceResult:
    """
    Suggested per-piece bulk price:

        candidate = retail_price x (1 - discount%), rounded to whole rupees
        bulk      = clamp(candidate, floor=unit_cost, ceiling=retail_price)

    retail_price is the artisan's final Product.price. unit_cost is the
    existing Dynamic Pricing Assistant's total cost per piece (material +
    labour + other) when known. The AI market-range estimate is
    deliberately NOT an input — it is an estimate, not a bound.

    UNKNOWN UNIT COST (unit_cost=None): the current pricing flow keeps
    material/labour/other only in the upload screen's state — Product.price
    is the only persisted price — and a product priced by an explicitly
    stated selling price never has a cost at all. Without a cost, no
    discount can be proven to stay above it, so NO discount is applied:
    bulk_price = retail_price, price_floor = None, unit_cost_known = False,
    plus the "unit_cost_unknown_no_discount" warning. Nothing is invented
    (not from the market range, not from stock). The caller (later stages)
    decides whether to collect the cost or accept the no-discount price.

    Retail below cost cannot satisfy both bounds; that is returned as an
    explicit error rather than silently violating one of them.
    """
    retail = _to_money(retail_price)
    if retail is None or retail <= 0:
        return BulkPriceResult(ok=False, error="invalid_retail_price")

    cost = _to_money(unit_cost)
    if unit_cost is not None and (cost is None or cost < 0):
        return BulkPriceResult(ok=False, price_ceiling=retail, error="invalid_unit_cost")

    if cost is None:
        return BulkPriceResult(
            ok=True, bulk_price=retail, price_floor=None, price_ceiling=retail,
            discount_percent=0.0, unit_cost_known=False,
            warnings=["unit_cost_unknown_no_discount"],
        )

    if cost > retail:
        return BulkPriceResult(
            ok=False, price_floor=cost, price_ceiling=retail, unit_cost_known=True,
            error="retail_below_unit_cost",
        )

    percent = _get_bulk_discount_percent() if discount_percent is None else float(discount_percent)
    if not 0 <= percent < 100:
        return BulkPriceResult(ok=False, price_floor=cost, price_ceiling=retail,
                               unit_cost_known=True, error="invalid_discount_percent")

    candidate = (retail * (Decimal(1) - Decimal(str(percent)) / 100)).quantize(
        Decimal("1"), rounding=ROUND_HALF_UP
    )
    bulk, clamped_to = _clamp_to_bounds(candidate, cost, retail)
    warnings = ["no_room_for_bulk_discount"] if cost == retail else []
    return BulkPriceResult(
        ok=True, bulk_price=bulk, price_floor=cost, price_ceiling=retail,
        discount_percent=percent, unit_cost_known=True, clamped_to=clamped_to,
        warnings=warnings,
    )


def validate_bulk_price(bulk_price, retail_price, unit_cost=None) -> ValidationResult:
    """For a bulk price the ARTISAN sets/edits (later stages): rejected, never clamped."""
    price, retail, cost = _to_money(bulk_price), _to_money(retail_price), _to_money(unit_cost)
    if retail is None or retail <= 0:
        return ValidationResult(ok=False, error="invalid_retail_price")
    if price is None or price <= 0:
        return ValidationResult(ok=False, error="invalid_bulk_price")
    if price > retail:
        return ValidationResult(ok=False, error="bulk_price_above_retail")
    if cost is not None and price < cost:
        return ValidationResult(ok=False, error="bulk_price_below_unit_cost")
    return ValidationResult(ok=True)


def validate_b2b_listing(
    available_qty,
    min_order_qty,
    production_days,
    bulk_price,
    unit_cost_snapshot,
    retail_price,
) -> list[dict]:
    """
    Whole-listing validation for persisting a B2B listing (Stage 2 CRUD),
    built only from the validators above so the voice flow and the API can
    never disagree. `retail_price` must be the product's CURRENT
    Product.price as read from the database — never a client value.

    Returns EVERY problem found as {"field", "error", "message"} (empty
    list = valid), e.g. available_qty=1 with min_order_qty=2 reports both
    the bulk minimum on available_qty and min_order_qty > available_qty.
    Nothing is clamped, rounded, or recalculated: an artisan-supplied
    bulk_price is either accepted as-is or rejected.
    """
    errors: list[dict] = []

    def add(field: str, result: ValidationResult):
        if not result.ok:
            errors.append({"field": field, "error": result.error, "message": result.error_message})

    add("available_qty", validate_available_qty(available_qty))
    add("production_days", validate_production_days(production_days))
    # The min-order relationship is checked against any whole, positive
    # available_qty — including 1, which no min_order_qty (>= 2) can fit.
    comparable_available = available_qty if _whole_number_error(available_qty) is None else None
    add("min_order_qty", validate_min_order_qty(min_order_qty, comparable_available))

    cost = _to_money(unit_cost_snapshot)
    if unit_cost_snapshot is not None and (cost is None or cost < 0):
        errors.append({"field": "unit_cost_snapshot", "error": "invalid_unit_cost", "message": None})
        cost = None

    price_check = validate_bulk_price(bulk_price, retail_price, cost)
    if not price_check.ok:
        field = "product_price" if price_check.error == "invalid_retail_price" else "bulk_price"
        errors.append({"field": field, "error": price_check.error, "message": None})

    return errors


# ------------------------------------------------------------
# B. B2B STATE MACHINE
# ------------------------------------------------------------

def _known_value(field: str, value, available_qty) -> int | None:
    """Carried-forward facts are re-validated; an invalid one is dropped (re-asked)."""
    if value is None or not _validate_field(field, value, available_qty).ok:
        return None
    return int(value)


def _next_missing_field(state: dict) -> str | None:
    for field in B2B_FIELDS:
        if state[field] is None:
            return field
    return None


def process_b2b_turn(
    expecting_field: str | None,
    answer: str | None,
    known_available_qty=None,
    known_production_days=None,
    known_min_order_qty=None,
    retail_price=None,
    unit_cost=None,
) -> B2BTurnResult:
    """
    One B2B voice turn. `answer` is ONLY this turn's transcript (never an
    accumulated conversation) and is attributed to `expecting_field` — the
    value this function returned last turn. known_* are the facts already
    established, echoed back by the caller; they are only ever changed by
    an explicit, valid answer to that field.

    A failed parse or validation keeps the same expecting_field with
    needs_more_info=True and the same fixed question, plus an error code
    and a short Hindi explanation — the caller just asks again. Answering
    an already-known field (a correction) overwrites it; if a corrected
    available_qty drops below a known min_order_qty, that min_order_qty is
    cleared and asked again.
    """
    state = {
        "available_qty": _known_value("available_qty", known_available_qty, None),
        "production_days": _known_value("production_days", known_production_days, None),
        "min_order_qty": None,
    }
    state["min_order_qty"] = _known_value("min_order_qty", known_min_order_qty, state["available_qty"])
    warnings: list[str] = []
    if known_min_order_qty is not None and state["min_order_qty"] is None:
        warnings.append("known_min_order_qty_invalid")

    target = expecting_field if expecting_field in B2B_FIELDS else _next_missing_field(state)

    result = B2BTurnResult(warnings=warnings)

    if target is not None and answer is not None and answer.strip():
        result.answered_field = target
        parsed = parse_hindi_number(answer)
        result.parsed_ok = parsed.parsed_ok
        if not parsed.parsed_ok:
            result.error, result.error_message = parsed.error, parsed.error_message
            return _finish(result, state, expecting=target, retail_price=retail_price, unit_cost=unit_cost)

        result.parsed_value = parsed.value
        check = _validate_field(target, parsed.value, state["available_qty"])
        result.validation_ok = check.ok
        if not check.ok:
            result.error, result.error_message = check.error, check.error_message
            return _finish(result, state, expecting=target, retail_price=retail_price, unit_cost=unit_cost)

        state[target] = int(parsed.value)
        if (
            target == "available_qty"
            and state["min_order_qty"] is not None
            and state["min_order_qty"] > state["available_qty"]
        ):
            state["min_order_qty"] = None
            result.warnings.append("min_order_qty_cleared_exceeds_new_available_qty")

    return _finish(result, state, expecting=_next_missing_field(state),
                   retail_price=retail_price, unit_cost=unit_cost)


def _finish(result: B2BTurnResult, state: dict, expecting: str | None, retail_price, unit_cost) -> B2BTurnResult:
    result.available_qty = state["available_qty"]
    result.production_days = state["production_days"]
    result.min_order_qty = state["min_order_qty"]
    result.value_sources = {f: "artisan" for f in B2B_FIELDS if state[f] is not None}
    result.expecting_field = expecting
    result.needs_more_info = expecting is not None
    result.follow_up_question = B2B_QUESTIONS.get(expecting) if expecting else None

    if not result.needs_more_info and retail_price is not None:
        price = suggest_bulk_price(retail_price, unit_cost)
        result.bulk_price = price.bulk_price
        result.price_floor = price.price_floor
        result.price_ceiling = price.price_ceiling
        result.unit_cost_known = price.unit_cost_known
        result.price_error = price.error
        result.price_warnings = price.warnings
    return result
