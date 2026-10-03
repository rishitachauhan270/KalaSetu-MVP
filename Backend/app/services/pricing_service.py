# ============================================================
# KALASETU - DETERMINISTIC DYNAMIC PRICING SERVICE
# ============================================================
# Pure business logic for the AI Dynamic Pricing Assistant's numbers:
#
#   total_cost = material + labour_time_hours x labour rate + other
#   fair_price = total_cost x (1 + margin)            margin default 20%
#   suggested  = min(max(fair_price, market_mid), fair_price x 1.5)
#                rounded UP to the next Rs 10
#   ...or exactly the artisan's own stated selling price, once verified.
#
# This is KalaSathi's stated "Fair Artisan Pricing" formula ((raw materials
# + labour hours x Rs 180/hr) + 20% Heritage & Skill Margin) applied for
# real. The LLM's only pricing input here is its market-range ESTIMATE; an
# LLM-suggested selling price is not an input at all. No LLM calls, no
# database — callers pass plain values in and get structured results.
# ============================================================

import os
import re
from decimal import Decimal, ROUND_CEILING, ROUND_HALF_UP

from pydantic import BaseModel, Field

from .b2b_service import parse_hindi_number


# ------------------------------------------------------------
# CONFIGURATION
# ------------------------------------------------------------

DEFAULT_LABOUR_RATE_PER_HOUR = 180.0
DEFAULT_MARGIN_PERCENT = 20.0

# A market estimate may lift the suggestion above the fair price, but never
# beyond this multiple of it — the range is an unverified AI estimate.
MARKET_UPLIFT_CAP = Decimal("1.5")

# The computed suggestion is rounded UP to this many rupees.
ROUND_UP_TO = Decimal("10")

# A market range wider than max/min > this is treated as unusable.
MAX_MARKET_RANGE_RATIO = Decimal("5")


def get_labour_rate_per_hour() -> float:
    """
    Rs per hour of the artisan's labour, from DEFAULT_LABOUR_RATE_PER_HOUR
    (default 180). Same env variable and default as the existing voice flow
    in gemini_service.py; an MVP assumption, not an official wage.
    """
    try:
        rate = float(os.getenv("DEFAULT_LABOUR_RATE_PER_HOUR", str(DEFAULT_LABOUR_RATE_PER_HOUR)))
    except ValueError:
        return DEFAULT_LABOUR_RATE_PER_HOUR
    return rate if rate >= 0 else DEFAULT_LABOUR_RATE_PER_HOUR


def get_margin_percent() -> float:
    """
    The fair artisan margin added on top of total production cost, from
    DEFAULT_MARGIN_PERCENT (default 20 — KalaSathi's "Heritage & Skill
    Margin"). Values outside [0, 100] fall back to the default.
    """
    try:
        value = float(os.getenv("DEFAULT_MARGIN_PERCENT", str(DEFAULT_MARGIN_PERCENT)))
    except ValueError:
        return DEFAULT_MARGIN_PERCENT
    return value if 0 <= value <= 100 else DEFAULT_MARGIN_PERCENT


# ------------------------------------------------------------
# RESULT MODELS
# ------------------------------------------------------------

class PricingWarning(BaseModel):
    code: str
    # Short, fixed, artisan-facing Hindi explanation (never shown to customers).
    message: str


class PricingResult(BaseModel):
    cost_known: bool
    labour_cost: Decimal | None = None
    total_cost: Decimal | None = None
    margin_percent: float | None = None
    fair_price: Decimal | None = None

    # "valid" | "missing" | "invalid" — the AI estimate as received.
    market_status: str = "missing"
    market_min: Decimal | None = None
    market_max: Decimal | None = None
    market_mid: Decimal | None = None

    # None = no suggestion possible yet (e.g. costs still unknown).
    suggested_price: Decimal | None = None
    # "artisan_stated" | "fair_price" | "market_mid" | "market_capped" | None
    pricing_basis: str | None = None
    stated_price: Decimal | None = None

    warnings: list[PricingWarning] = Field(default_factory=list)

    @property
    def warning_codes(self) -> list[str]:
        return [w.code for w in self.warnings]


class StatedPriceCheck(BaseModel):
    verified: bool
    price: Decimal | None = None
    # Why it could not be verified, e.g. "no_price_statement".
    reason: str | None = None
    # The LLM reported a different number than the artisan's own words.
    llm_mismatch: bool = False


# ------------------------------------------------------------
# HELPERS
# ------------------------------------------------------------

def _to_money(value) -> Decimal | None:
    """A finite, non-negative number as Decimal; anything else is None."""
    if value is None or isinstance(value, bool):
        return None
    try:
        amount = Decimal(str(value))
    except (ArithmeticError, ValueError):
        return None
    if not amount.is_finite() or amount < 0:
        return None
    return amount


def round_up_to_ten(amount: Decimal) -> Decimal:
    """Rs 708 -> 710, Rs 1131 -> 1140, Rs 710 -> 710 (never rounds down)."""
    return (amount / ROUND_UP_TO).to_integral_value(rounding=ROUND_CEILING) * ROUND_UP_TO


def _money2(amount: Decimal) -> Decimal:
    return amount.quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)


def _rupees(amount: Decimal) -> str:
    """"₹590" for whole rupees, "₹590.50" otherwise — for the Hindi messages."""
    if amount == amount.to_integral_value():
        return f"₹{int(amount)}"
    return f"₹{_money2(amount)}"


def validate_market_range(market_min, market_max) -> tuple[str, Decimal | None, Decimal | None]:
    """
    The AI market range is used only when it is sane: both positive,
    min <= max, and not absurdly wide (max <= 5 x min). Never "fixed up".
    Returns (status, min, max) with status "valid" / "missing" / "invalid".
    """
    if market_min is None and market_max is None:
        return "missing", None, None
    low, high = _to_money(market_min), _to_money(market_max)
    if low is None or high is None or low <= 0 or high <= 0:
        return "invalid", None, None
    if low > high or high > low * MAX_MARKET_RANGE_RATIO:
        return "invalid", None, None
    return "valid", low, high


# ------------------------------------------------------------
# ARTISAN-STATED SELLING PRICE VERIFICATION
# ------------------------------------------------------------

# Words an artisan uses for their SELLING price — matched per word, never as
# a substring ("बहुमूल्य" = precious contains "मूल्य").
_SELLING_PRICE_WORDS = {"दाम", "दामों", "मूल्य", "mrp"}
_SELLING_PRICE_WORD_PREFIXES = ("कीमत", "क़ीमत", "बेच", "price", "sell")

# "कीमत" also describes a COST ("मिट्टी की कीमत पचास रुपये थी"); a sentence
# that also talks about spending/materials/labour is never read as a selling
# price.
_COST_WORD_PREFIXES = (
    "खर्च", "लागत", "सामग्री", "सामान", "मटेरियल", "मिट्टी", "कच्च",
    "मजदूरी", "मज़दूरी", "पैकिंग", "पैकेजिंग", "cost", "material",
)

_SENTENCE_BREAK = re.compile(r"(?<!\d)\.|\.(?!\d)|[।!?\n|;]")
_WORD_SPLIT = re.compile(r"[\s,:\"'()\-/]+")


def _words(text: str) -> list[str]:
    return [w for w in _WORD_SPLIT.split(text.lower()) if w]


def _is_selling_price_sentence(sentence: str) -> bool:
    words = _words(sentence)
    mentions_price = any(
        w in _SELLING_PRICE_WORDS or w.startswith(_SELLING_PRICE_WORD_PREFIXES) for w in words
    )
    mentions_cost = any(w.startswith(_COST_WORD_PREFIXES) for w in words)
    return mentions_price and not mentions_cost


def verify_stated_price(transcript: str | None, llm_claimed_price=None) -> StatedPriceCheck:
    """
    Deterministically reads the artisan's OWN stated selling price from the
    transcript: every sentence that uses selling-price language (and isn't
    about a cost) must contain exactly one number, and all such sentences
    must agree. Verified only then — the LLM's number is never trusted on
    its own. If the LLM reported a different number, the artisan's words
    win and `llm_mismatch` is set.
    """
    sentences = [s for s in _SENTENCE_BREAK.split(transcript or "") if s.strip()]
    price_sentences = [s for s in sentences if _is_selling_price_sentence(s)]
    if not price_sentences:
        return StatedPriceCheck(verified=False, reason="no_price_statement")

    values = set()
    for sentence in price_sentences:
        parsed = parse_hindi_number(sentence)
        if not parsed.parsed_ok:
            return StatedPriceCheck(verified=False, reason="price_number_unclear")
        values.add(parsed.value)
    if len(values) != 1:
        return StatedPriceCheck(verified=False, reason="conflicting_prices")

    price = _to_money(values.pop())
    if price is None or price <= 0:
        return StatedPriceCheck(verified=False, reason="price_not_positive")

    claimed = _to_money(llm_claimed_price)
    return StatedPriceCheck(
        verified=True,
        price=price,
        llm_mismatch=claimed is not None and claimed != price,
    )


# ------------------------------------------------------------
# PRICING
# ------------------------------------------------------------

def _market_warnings(total_cost: Decimal, fair_price: Decimal | None, market_max: Decimal) -> list[PricingWarning]:
    if total_cost > market_max:
        return [PricingWarning(
            code="cost_above_market",
            message=(
                f"आपकी लागत {_rupees(total_cost)} है, जो AI के अनुमानित बाज़ार दाम "
                f"(अधिकतम {_rupees(market_max)}) से ज़्यादा है। बाज़ार दाम सिर्फ़ AI का "
                "अनुमान है, असली दाम अलग हो सकते हैं।"
            ),
        )]
    if fair_price is not None and fair_price > market_max:
        return [PricingWarning(
            code="fair_price_above_market",
            message="उचित मुनाफ़े के साथ आपका दाम AI के बाज़ार अनुमान से थोड़ा ऊपर है।",
        )]
    return []


def calculate_pricing(
    material_cost=None,
    labour_time_hours=None,
    other_cost=None,
    market_min=None,
    market_max=None,
    stated_price=None,
    labour_rate_per_hour=None,
    margin_percent=None,
) -> PricingResult:
    """
    The single deterministic pricing decision.

    `stated_price` must already be VERIFIED from the artisan's own words
    (see verify_stated_price) — it is then respected exactly, never rounded
    or replaced, with a loss warning if it is below total cost.

    Otherwise, once all three costs are known:
        fair_price = total_cost x (1 + margin%)
        with a valid market range:
            suggested = min(max(fair_price, market_mid), fair_price x 1.5)
        without one:
            suggested = fair_price
        suggested is rounded UP to the next Rs 10.

    There is deliberately no parameter for an LLM-suggested price.
    """
    rate = _to_money(get_labour_rate_per_hour() if labour_rate_per_hour is None else labour_rate_per_hour)
    margin = get_margin_percent() if margin_percent is None else float(margin_percent)
    if rate is None or not 0 <= margin <= 100:
        raise ValueError("labour rate must be >= 0 and margin within [0, 100]")

    material, hours, other = _to_money(material_cost), _to_money(labour_time_hours), _to_money(other_cost)
    labour_cost = _money2(hours * rate) if hours is not None else None
    cost_known = material is not None and labour_cost is not None and other is not None

    status, low, high = validate_market_range(market_min, market_max)
    result = PricingResult(
        cost_known=cost_known,
        labour_cost=labour_cost,
        margin_percent=margin,
        market_status=status,
        market_min=low,
        market_max=high,
        market_mid=(low + high) / 2 if status == "valid" else None,
    )

    if cost_known:
        result.total_cost = _money2(material + labour_cost + other)
        result.fair_price = _money2(result.total_cost * (Decimal(1) + Decimal(str(margin)) / 100))

    # 1. The artisan's own (verified) selling price is respected exactly.
    stated = _to_money(stated_price)
    if stated is not None and stated > 0:
        result.stated_price = stated
        result.suggested_price = stated
        result.pricing_basis = "artisan_stated"
        if cost_known:
            if stated < result.total_cost:
                result.warnings.append(PricingWarning(
                    code="stated_price_below_cost",
                    message=(
                        f"आपका बताया दाम {_rupees(stated)} आपकी लागत "
                        f"{_rupees(result.total_cost)} से कम है — इससे घाटा होगा।"
                    ),
                ))
            if status == "valid" and result.total_cost > high:
                result.warnings += _market_warnings(result.total_cost, None, high)
        return result

    # 2. No verified price and costs still unknown: nothing to suggest yet.
    if not cost_known:
        return result

    if result.total_cost <= 0:
        result.warnings.append(PricingWarning(
            code="cost_zero_no_suggestion",
            message="लागत शून्य है, इसलिए दाम का सुझाव नहीं दिया जा सकता — कृपया अपना दाम खुद लिखें।",
        ))
        return result

    # 3. Cost + margin, optionally lifted towards the market (capped).
    fair = result.fair_price
    if status == "valid":
        cap = fair * MARKET_UPLIFT_CAP
        market_adjusted = max(fair, result.market_mid)
        raw = min(market_adjusted, cap)
        if result.market_mid <= fair:
            result.pricing_basis = "fair_price"
        elif result.market_mid <= cap:
            result.pricing_basis = "market_mid"
        else:
            result.pricing_basis = "market_capped"
            result.warnings.append(PricingWarning(
                code="market_capped",
                message=(
                    "AI का बाज़ार अनुमान बहुत ऊँचा था, इसलिए सुझाया दाम आपकी उचित कीमत "
                    "के डेढ़ गुना तक ही रखा गया है।"
                ),
            ))
        result.warnings = _market_warnings(result.total_cost, fair, high) + result.warnings
    else:
        raw = fair
        result.pricing_basis = "fair_price"
        result.warnings.append(PricingWarning(
            code="market_unavailable",
            message=(
                f"बाज़ार का भरोसेमंद अनुमान नहीं मिला — दाम आपकी लागत + "
                f"{margin:g}% उचित मुनाफ़े पर आधारित है।"
            ),
        ))

    result.suggested_price = round_up_to_ten(raw)
    return result
