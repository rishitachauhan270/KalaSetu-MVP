# ============================================================
# KALASETU - DETERMINISTIC SEARCH QUERY PARSER
# ============================================================
# Splits a customer's raw search query into the part that needs MEANING
# (semantic_text, for the future embedding search) and STRUCTURED price
# constraints (min_price / max_price, for a plain SQL filter):
#
#   "traditional Jaipur products under ₹500"
#       -> semantic_text "traditional Jaipur products", max_price 500
#   "under ₹500"            -> semantic_text "", max_price 500
#   "blue vase"             -> semantic_text "blue vase", no price filter
#
# A number is a price ONLY when price language says so — an English cue
# before it ("under", "below", "up to"…), a Hindi cue after it ("से कम",
# "तक", "के अंदर"…), a range form, and/or currency (₹ / Rs / रुपये). A bare
# number with no currency must also be followed by the end of the query
# or a connector word, so "500 year old craft", "under 3 hours" or
# "2-3 colours" never become prices. Approximate amounts ("around 500",
# "लगभग 500 तक") are left unfiltered rather than given a guessed boundary.
#
# Numbers (digits, Devanagari digits, Hindi number words) are read by the
# existing deterministic b2b_service.parse_hindi_number. No LLM, network,
# database or Flutter involvement.
# ============================================================

import re
import unicodedata
from decimal import Decimal

from pydantic import BaseModel

from .b2b_service import parse_hindi_number


class ParsedSearchQuery(BaseModel):
    # What is left for meaning-based search ("" = price-only query).
    semantic_text: str
    min_price: Decimal | None = None
    max_price: Decimal | None = None
    # A price was stated but cannot be used deterministically (e.g.
    # "₹800 to ₹300", or two different upper limits) — no filter applied.
    price_conflict: bool = False
    # "invalid_range" | "conflicting_constraints" | "invalid_amount" | None
    price_issue: str | None = None

    @property
    def has_price_filter(self) -> bool:
        return self.min_price is not None or self.max_price is not None


def _nfc(text: str) -> str:
    return unicodedata.normalize("NFC", text)


def _phrases(*phrases: str) -> list[tuple[str, ...]]:
    # Longest first, so "not more than" wins over "more than".
    return sorted((tuple(_nfc(p).split()) for p in phrases), key=len, reverse=True)


# Before the amount: "under 500", "less than ₹500".
_EN_MAX_CUES = _phrases(
    "under", "below", "less than", "lower than", "cheaper than", "up to", "upto",
    "within", "max", "maximum", "not more than", "no more than",
)
_EN_MIN_CUES = _phrases("above", "over", "more than", "greater than", "min", "minimum", "at least")

# After the amount (and optional currency): "500 से कम", "500 तक".
_HI_MAX_CUES = _phrases("से कम", "तक", "के अंदर", "के भीतर", "से नीचे")
_HI_MIN_CUES = _phrases("से ज़्यादा", "से ज्यादा", "से अधिक", "से ऊपर")

_RANGE_JOINERS = {"-", "to", "से"}
_BETWEEN = {"between"}
_BETWEEN_AND = {"and", "और", "-", "to"}

_CURRENCY_PREFIX = {"₹", "rs", "inr"}
_CURRENCY_SUFFIX = {_nfc(w) for w in (
    "रुपये", "रुपए", "रुपया", "रुपयों", "रूपये", "रूपए", "rupees", "rupee", "rs", "inr", "₹", "/-",
)}

# Approximate amounts are never turned into a precise boundary.
_HEDGES = {_nfc(w) for w in (
    "around", "about", "approx", "approximately", "roughly", "nearly", "maybe", "almost",
    "लगभग", "करीब", "क़रीब", "तकरीबन", "शायद",
)}

# Modifiers that only form a number together with the next word ("साढ़े तीन सौ").
_NUMBER_MODIFIERS = {_nfc(w) for w in ("साढ़े", "साढे", "सवा", "पौने")}

# What may follow a CURRENCY-LESS amount for it to still count as a price.
_ALLOWED_AFTER_BARE_AMOUNT = {_nfc(w) for w in (
    "for", "in", "with", "and", "or", "only", "on", "at",
    "के", "की", "का", "में", "वाले", "वाली", "वाला", "और",
)}

# Leftover connector words trimmed from the ENDS of semantic_text once the
# price phrase is removed ("gifts priced under ₹500" -> "gifts").
_DANGLING = {_nfc(w) for w in (
    "for", "at", "of", "in", "with", "and", "or", "from", "priced", "price", "costing", "cost",
    "budget", "के", "की", "का", "में", "और", "वाले", "वाली", "वाला", "कीमत", "दाम",
)}

_EDGE_PUNCTUATION = ".,!?।;:\"'()"
_DIGIT_DASH = re.compile(r"(?<=[\d₹])\s*-\s*(?=[\d₹]|rs\b)", re.IGNORECASE)
_RUPEE_SIGN = re.compile(r"₹\s*")
_RS_ABBREVIATION = re.compile(r"\b(rs)\.?\s*(?=\d)", re.IGNORECASE)
_DASHES = re.compile(r"[‐-―−]")


def _tokenize(query: str) -> tuple[list[str], list[str]]:
    """(original tokens, normalized matching cores). ₹ and numeric range
    dashes become separate tokens; hyphenated words ("blue-green") stay whole."""
    text = _nfc(query or "")
    text = _DASHES.sub("-", text)
    text = _RS_ABBREVIATION.sub(lambda m: m.group(1) + " ", text)
    text = _RUPEE_SIGN.sub("₹ ", text)
    text = _DIGIT_DASH.sub(" - ", text)
    originals = text.split()
    cores = []
    for token in originals:
        core = token.lower()
        if core not in ("-", "/-"):
            core = core.strip(_EDGE_PUNCTUATION)
        cores.append(core)
    return originals, cores


def _is_number_token(core: str) -> bool:
    if not core or core in ("-", "/-"):
        return False
    return core in _NUMBER_MODIFIERS or parse_hindi_number(core).parsed_ok


class _Amount(BaseModel):
    value: Decimal
    start: int
    end: int          # exclusive
    has_currency: bool


def _read_amount(cores: list[str], i: int) -> _Amount | None:
    """An amount starting exactly at token i: [₹|Rs] number-words [रुपये|rupees]."""
    n, j, currency = len(cores), i, False
    if j < n and cores[j] in _CURRENCY_PREFIX:
        currency, j = True, j + 1
    run_start = j
    while j < n and _is_number_token(cores[j]):
        j += 1
    if j == run_start:
        return None
    parsed = parse_hindi_number(" ".join(cores[run_start:j]))
    if not parsed.parsed_ok:
        return None
    if j < n and cores[j] in _CURRENCY_SUFFIX:
        currency, j = True, j + 1
    return _Amount(value=Decimal(str(parsed.value)), start=i, end=j, has_currency=currency)


def _match_phrase(cores: list[str], i: int, phrases: list[tuple[str, ...]]) -> int:
    """Length of the first phrase matching at token i, else 0."""
    for phrase in phrases:
        if tuple(cores[i:i + len(phrase)]) == phrase:
            return len(phrase)
    return 0


def _bare_amount_ok(cores: list[str], amount: _Amount) -> bool:
    """A currency-less amount must end the query, or be followed by a
    connector or by another price phrase ("above 300 under 800")."""
    if amount.has_currency:
        return True
    nxt = amount.end
    return (
        nxt >= len(cores)
        or cores[nxt] == ""
        or cores[nxt] in _ALLOWED_AFTER_BARE_AMOUNT
        or _match_at(cores, nxt) is not None
    )


def _hedged(cores: list[str], index: int) -> bool:
    return index - 1 >= 0 and cores[index - 1] in _HEDGES


_Constraint = tuple[int, int, Decimal | None, Decimal | None]   # (start, end, min, max)


def _match_at(cores: list[str], i: int) -> _Constraint | None:
    """The price constraint starting at token i, if any."""
    n = len(cores)

    # between A and B
    if cores[i] in _BETWEEN:
        a = _read_amount(cores, i + 1)
        if a and not _hedged(cores, a.start) and a.end < n and cores[a.end] in _BETWEEN_AND:
            b = _read_amount(cores, a.end + 1)
            if b and (a.has_currency or b.has_currency or _bare_amount_ok(cores, b)):
                return (i, b.end, a.value, b.value)
        return None

    # English cue before the amount: "under ₹500", "more than 300"
    for cues, is_max in ((_EN_MAX_CUES, True), (_EN_MIN_CUES, False)):
        length = _match_phrase(cores, i, cues)
        if length:
            a = _read_amount(cores, i + length)
            if a and not _hedged(cores, a.start) and _bare_amount_ok(cores, a):
                return (i, a.end, None, a.value) if is_max else (i, a.end, a.value, None)
            return None

    a = _read_amount(cores, i)
    if a is None or _hedged(cores, i):
        return None

    # Range: A - B / A to B / A से B   (optionally "from A to B")
    if a.end < n and cores[a.end] in _RANGE_JOINERS:
        b = _read_amount(cores, a.end + 1)
        if b and (a.has_currency or b.has_currency or _bare_amount_ok(cores, b)):
            start = i - 1 if i > 0 and cores[i - 1] == "from" else i
            return (start, b.end, a.value, b.value)

    # Hindi cue after the amount (and optional currency): "500 से कम", "₹500 तक"
    for cues, is_max in ((_HI_MAX_CUES, True), (_HI_MIN_CUES, False)):
        length = _match_phrase(cores, a.end, cues)
        if length:
            end = a.end + length
            return (i, end, None, a.value) if is_max else (i, end, a.value, None)

    return None


def _find_constraints(cores: list[str]) -> list[_Constraint]:
    """Every price constraint, left to right, never overlapping."""
    found, i = [], 0
    while i < len(cores):
        match = _match_at(cores, i)
        if match:
            found.append(match)
            i = match[1]
        else:
            i += 1
    return found


def _semantic_text(originals: list[str], cores: list[str], spans: list[tuple[int, int]]) -> str:
    removed = set()
    for start, end in spans:
        removed.update(range(start, end))
    kept = [(o, c) for k, (o, c) in enumerate(zip(originals, cores)) if k not in removed]
    while kept and (kept[-1][1] in _DANGLING or kept[-1][1] == ""):
        kept.pop()
    while kept and (kept[0][1] in _DANGLING or kept[0][1] == ""):
        kept.pop(0)
    text = " ".join(o for o, _ in kept).strip(" " + _EDGE_PUNCTUATION)
    # Undo the tokenizer's own spacing in text that was NOT a price phrase
    # ("₹ 500 vase" -> "₹500 vase", "2 - 3 colours" -> "2-3 colours").
    text = re.sub(r"₹\s+(?=\d)", "₹", text)
    return re.sub(r"(?<=[\d₹])\s+-\s+(?=[\d₹])", "-", text)


def parse_search_query(query: str | None) -> ParsedSearchQuery:
    """Deterministically separates price constraints from the meaning of the query."""
    originals, cores = _tokenize(query or "")
    constraints = _find_constraints(cores)
    semantic = _semantic_text(originals, cores, [(s, e) for s, e, _, _ in constraints])

    mins = {lo for _, _, lo, _ in constraints if lo is not None}
    maxs = {hi for _, _, _, hi in constraints if hi is not None}
    values = mins | maxs

    issue = None
    if any(v <= 0 for v in values):
        issue = "invalid_amount"
    elif any(lo is not None and hi is not None and lo > hi for _, _, lo, hi in constraints):
        issue = "invalid_range"          # "₹800 to ₹300" — never silently swapped
    elif len(mins) > 1 or len(maxs) > 1:
        issue = "conflicting_constraints"
    elif mins and maxs and next(iter(mins)) > next(iter(maxs)):
        issue = "conflicting_constraints"  # "above 800 under 300"

    if issue:
        return ParsedSearchQuery(semantic_text=semantic, price_conflict=True, price_issue=issue)
    return ParsedSearchQuery(
        semantic_text=semantic,
        min_price=next(iter(mins)) if mins else None,
        max_price=next(iter(maxs)) if maxs else None,
    )
