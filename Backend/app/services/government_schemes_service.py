# ============================================================
# KALASETU - GOVERNMENT SCHEMES KNOWLEDGE BASE (KalaSathi)
# ============================================================
# Local retrieval for KalaSathi's government-scheme questions:
#   1. is_scheme_question() — is the artisan asking about government
#      schemes/support? (Hindi, Hinglish or English)
#   2. find_schemes() — the matching entries of data/government_schemes.json
#   3. build_scheme_user_message() — only those entries, plus the Hindi-only,
#      data-only answer rules, for the EXISTING KalaSathi answer model.
# No model, network or web search here: deterministic, keyword-based.
# Scheme facts come only from the JSON file, never from model memory.
# ============================================================

import json
import re
from functools import lru_cache
from pathlib import Path

DATA_FILE = Path(__file__).resolve().parent.parent / "data" / "government_schemes.json"

# How many recent conversation messages a follow-up ("इसके लिए आवेदन कैसे
# करें?") may borrow a scheme name from.
HISTORY_LOOKBACK = 4

# Said when the question is about schemes but the data has nothing for it —
# a fixed reply, never a model's guess. KalaSathi speaks in the feminine.
NOT_FOUND_REPLY_HI = (
    "मुझे इस सवाल के लिए उपलब्ध सरकारी योजना जानकारी में पर्याप्त जानकारी नहीं मिली। "
    "आप योजना का नाम या अपनी ज़रूरत बताएं, मैं उपलब्ध जानकारी के आधार पर मदद करूँगी।"
)
NOT_FOUND_REPLY_EN = (
    "I did not find enough information for this question in the available government "
    "scheme information. Tell me the scheme's name or what you need, and I will help "
    "based on the available information."
)


@lru_cache(maxsize=1)
def load_schemes() -> tuple[dict, ...]:
    with open(DATA_FILE, encoding="utf-8") as f:
        return tuple(json.load(f)["schemes"])


# ------------------------------------------------------------
# DETECTION
# ------------------------------------------------------------

_SCHEME_WORD = re.compile(r"योजन|स्कीम|scheme|yojana|yojna|सब्सिडी|subsidy|अनुदान", re.IGNORECASE)
_GOVERNMENT = re.compile(r"सरकार|sarkar|government|govt", re.IGNORECASE)
_SUPPORT = re.compile(
    r"मदद|सहायता|सहयोग|लाभ|फायदा|फ़ायदा|लोन|ऋण|कर्ज|क़र्ज़"
    r"|madad|sahayata|help|support|assistance|benefit|loan",
    re.IGNORECASE,
)
# "योजना" also means "plan": "बिक्री की योजना बनाओ" is not a scheme question.
_MAKE_A_PLAN = re.compile(r"योजना\S*\s+(?:बना|तैयार)")
_COLOUR_SCHEME = re.compile(r"colou?r\s+scheme", re.IGNORECASE)


def _normalize(text: str) -> str:
    return " ".join((text or "").lower().split())


def _name_hits_detection(keyword: str) -> bool:
    """
    Multi-word names and short abbreviations (PMEGP, NHDP) mark a question
    as a scheme question on their own; a single long word does not —
    "विश्वकर्मा" is also a common surname ("मैं राम विश्वकर्मा हूँ").
    """
    return " " in keyword or (keyword.isascii() and len(keyword) <= 6)


def is_scheme_question(message: str) -> bool:
    text = _normalize(message)
    if not text:
        return False
    government = bool(_GOVERNMENT.search(text))
    if _SCHEME_WORD.search(text) and not _COLOUR_SCHEME.search(text):
        if government or not _MAKE_A_PLAN.search(text):
            return True
    if government and _SUPPORT.search(text):
        return True
    return any(
        keyword.lower() in text
        for scheme in load_schemes()
        for keyword in scheme["keywords"]
        if _name_hits_detection(keyword)
    )


# ------------------------------------------------------------
# RETRIEVAL
# ------------------------------------------------------------

_TOKEN = re.compile(r"[0-9a-zऀ-ॣ०-ॿ]+")  # Devanagari minus । ॥
_SCHEME_TOKEN = re.compile(r"^(?:योजन|स्कीम|scheme|yojana|yojna)")
# Small joining words skipped when looking at what comes before "योजना".
_FILLERS = {
    "सी", "सा", "से", "की", "के", "का", "को", "में", "लिए", "हेतु",
    "ki", "ke", "ka", "si", "se", "liye", "lie", "the", "a", "an", "of", "for", "to",
}
# Words before "योजना" that still make it a general question
# ("कौन सी सरकारी योजना", "government scheme", "कारीगरों के लिए योजना").
_GENERAL = {
    "सरकारी", "सरकार", "कोई", "कौन", "कौनसी", "क्या", "इस", "यह", "ये", "उस", "वो", "वह",
    "इसकी", "इसके", "उसकी", "उसके", "इन", "उन", "इनकी", "उनकी", "इनमें", "उनमें", "ऐसी",
    "किसी", "सभी", "सब", "नई", "नयी", "नए", "अच्छी", "मेरे", "मेरी", "हमारे", "हमारी",
    "कारीगरों", "कारीगर", "शिल्पकारों", "शिल्पकार", "अभी", "प्रधानमंत्री", "पीएम",
    "केंद्र", "केंद्रीय", "राज्य", "जो", "बताओ", "बताइए", "बताएं",
    "government", "govt", "sarkari", "sarkar", "koi", "kaun", "kon", "kya", "any", "which",
    "what", "new", "my", "our", "artisan", "artisans", "craft", "crafts", "craftsmen",
    "available", "current", "all", "these", "those", "some", "best", "good", "central",
    "state", "pm", "abhi", "mere", "hamare", "is", "are", "there",
}


def _strong_matches(text: str) -> list[dict]:
    return [s for s in load_schemes() if any(k.lower() in text for k in s["keywords"])]


def _topic_matches(text: str) -> list[dict]:
    scored = [(sum(t.lower() in text for t in s["topics"]), i, s) for i, s in enumerate(load_schemes())]
    return [s for score, _, s in sorted(scored, key=lambda x: (-x[0], x[1])) if score > 0]


def names_unknown_scheme(text: str) -> bool:
    """
    True when the question names a specific scheme the data does not have,
    e.g. "किसान सम्मान निधि योजना" or "PM Kisan scheme": the word before
    "योजना"/"scheme" (skipping joining words) is not a general word.
    """
    tokens = _TOKEN.findall(text)
    for i, token in enumerate(tokens):
        if not _SCHEME_TOKEN.match(token):
            continue
        j = i - 1
        while j >= 0 and tokens[j] in _FILLERS:
            j -= 1
        if j >= 0 and tokens[j] not in _GENERAL:
            return True
    return False


def find_schemes(message: str, history: list[dict] | None = None) -> list[dict]:
    """
    The schemes to answer from, in order of preference:
    1. schemes the question names ("विश्वकर्मा", "PMEGP");
    2. none, if it names a scheme the data does not have;
    3. schemes matching the need it describes ("लोन", "टूलकिट", "आदिवासी");
    4. a scheme named in the recent conversation (a follow-up);
    5. otherwise — a general question — every scheme in the data.
    """
    text = _normalize(message)
    named = _strong_matches(text)
    if named:
        return named
    if names_unknown_scheme(text):
        return []
    by_topic = _topic_matches(text)
    if by_topic:
        return by_topic
    for item in reversed((history or [])[-HISTORY_LOOKBACK:]):
        earlier = _strong_matches(_normalize(item.get("text_hi") or ""))
        if earlier:
            return earlier
    return list(load_schemes())


# ------------------------------------------------------------
# CONTEXT FOR THE EXISTING ANSWER MODEL
# ------------------------------------------------------------

def format_scheme(scheme: dict, number: int) -> str:
    benefits = "; ".join(scheme["benefits"]) or "इसकी जानकारी उपलब्ध नहीं है।"
    return "\n".join([
        f"योजना {number}: {scheme['name']}",
        f"- किसके लिए: {scheme['who_for']}",
        f"- सारांश: {scheme['summary']}",
        f"- लाभ: {benefits}",
        f"- पात्रता: {scheme['eligibility']}",
        f"- आवेदन: {scheme['application_info']}",
        f"- जानकारी का स्तर: {scheme['info_status']}",
    ])


# Repeated after the data, where the answering model follows it most reliably.
SCHEME_KB_RULES = """BEFORE YOU ANSWER (KalaSathi government-scheme rules):
1. Answer ONLY in simple spoken Hindi (Devanagari), even if the artisan asked in English or Hinglish.
2. Use ONLY the facts in <scheme_data> above. Nothing from memory: no other schemes, amounts, percentages, dates, deadlines, documents, eligibility conditions or websites.
3. Keep scheme names exactly as written in the data; an abbreviation such as PMEGP or CGTMSE may follow the Hindi name.
4. If the data does not answer what was asked, or a scheme's "जानकारी का स्तर" is "सीमित", say clearly that the available information about it is limited ("इसके बारे में उपलब्ध जानकारी सीमित है").
5. If the artisan asks about a scheme that is not in the data, say that information about it is not available, then mention what the data does have only if it is relevant.
6. Never say the artisan is eligible or will get a benefit. Say it may be relevant to their work ("यह आपके काम से जुड़ी हो सकती है") and that final eligibility depends on the official government rules.
7. This data is not live: never say a scheme is open for applications right now or confirmed to be running; you may say "उपलब्ध जानकारी के अनुसार ...".
8. Prefer the schemes most relevant to artisans and the artisan's own craft; mention at most 3, one short sentence each, then one sentence about eligibility and how to check it. No bullet points.
9. To check eligibility or apply, say only what the data's "आवेदन" line says (myscheme.gov.in or the nearest CSC). Never name any other website.
10. Talk only about the schemes: no product, design or selling advice."""


def build_scheme_user_message(message: str, schemes: list[dict]) -> str:
    data = "\n\n".join(format_scheme(s, i + 1) for i, s in enumerate(schemes))
    return (
        f"{message.strip()}\n\n"
        "<scheme_data>\n"
        "KalaSetu's local government-scheme information (the only factual source for this answer):\n\n"
        f"{data}\n"
        "</scheme_data>\n\n"
        f"{SCHEME_KB_RULES}"
    )
