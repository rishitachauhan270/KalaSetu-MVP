# ============================================================
# KALASETU - SEARCH CALIBRATION TESTS (Stage 7)
# ============================================================
# The calibrated hybrid-search behaviour, on small SYNTHETIC index rows
# whose cosine with the (mocked) query embedding is exact. No live Gemini,
# no development-database product IDs.
#
# Run (from Backend/, or /app inside the backend container):
#     python test_search_calibration.py
# ============================================================

import inspect
import io
import json
import re
import tokenize
from decimal import Decimal
from pathlib import Path

from app.services import product_search_service as search
from app.services import search_index_service as sis
from test_product_search import FakeQueryEmbed, add, ids, run, setup

THRESHOLD = search.SEMANTIC_SEARCH_THRESHOLD
SERVICE_SOURCE = Path(inspect.getfile(search)).read_text(encoding="utf-8")


def code_only(source: str) -> str:
    """The source without comments and docstrings/strings."""
    out = []
    for tok in tokenize.generate_tokens(io.StringIO(source).readline):
        if tok.type not in (tokenize.COMMENT, tokenize.STRING):
            out.append(tok.string)
    return " ".join(out)


# ------------------------------------------------------------
# 1-3. THRESHOLD, RETENTION, ORDER
# ------------------------------------------------------------

def test_1_threshold_excludes_weak_results():
    db, owner = setup()
    kept = add(db, owner, "Kulhad Tea Cups", 849, THRESHOLD + 0.005)
    for i, sim in enumerate([THRESHOLD - 0.005, THRESHOLD - 0.03, 0.606, 0.58, 0.40]):
        add(db, owner, f"Weak {i}", 800, sim)
    outcome, _ = run(db, "tea cups")
    assert ids(outcome) == [kept.id]


def test_calibration_record_bounds():
    # Stage 7 evidence: the highest unrelated-query cosine observed was 0.606 and
    # the lowest sole-true-match cosine 0.666. A threshold outside that band
    # needs a new calibration run, not just an edit.
    assert 0.606 < THRESHOLD < 0.666
    assert THRESHOLD == 0.64


def test_2_3_relevant_results_kept_in_descending_order():
    db, owner = setup()
    sims = [0.78, 0.72, 0.70, 0.69, THRESHOLD + 0.01, THRESHOLD + 0.001]
    products = [add(db, owner, f"Item {i}", 800, s) for i, s in enumerate(sims)]
    outcome, _ = run(db, "zz")                 # no keyword overlap: pure cosine order
    assert ids(outcome) == [p.id for p in products]
    scores = [outcome.scores[i] for i in ids(outcome)]
    assert scores == sorted(scores, reverse=True)


# ------------------------------------------------------------
# 4. KEYWORD BOOST BOUNDED; CANNOT RESCUE OR DOMINATE
# ------------------------------------------------------------

def test_4_boost_bounded_and_cannot_dominate_semantics():
    assert search.MAX_KEYWORD_BOOST == 0.09
    db, owner = setup()
    # Strong semantics, different words (e.g. Hindi query vs English text).
    semantic = add(db, owner, "Earthen Pitcher", 800, 0.75)
    # Exact words, weak semantics: full boost, still below the threshold.
    keyword_only = add(db, owner, "Wooden Craft Wooden Craft", 800, THRESHOLD - 0.001)
    # Exact words AND strong semantics.
    both = add(db, owner, "Wooden Craft Stool", 800, 0.70)
    outcome, _ = run(db, "wooden craft")
    assert keyword_only.id not in ids(outcome)                         # boost never rescues
    assert ids(outcome) == [both.id, semantic.id]                      # 0.70+0.09 > 0.75+0
    assert outcome.scores[both.id] - 0.70 <= search.MAX_KEYWORD_BOOST + 1e-12
    # A boosted product can only pass a stronger one by less than the cap.
    db2, owner2 = setup()
    strong = add(db2, owner2, "Earthen Pitcher", 800, 0.80)
    add(db2, owner2, "Wooden Craft Item", 800, 0.70)                    # 0.70 + 0.09 < 0.80
    outcome, _ = run(db2, "wooden craft")
    assert ids(outcome)[0] == strong.id


# ------------------------------------------------------------
# 5-6. PRICE
# ------------------------------------------------------------

def test_5_price_only_is_deterministic_and_never_embeds():
    db, owner = setup()
    for price in [300, 499, 500, 500, 88, 1200]:
        add(db, owner, f"Item {price}", price, 0.9)
    embed = FakeQueryEmbed()
    results = [ids(run(db, q, embed)[0]) for q in ["under ₹500"] * 3 + ["below 500", "500 रुपये से कम"]]
    assert all(r == results[0] for r in results) and embed.calls == []
    prices = [p.price for p in run(db, "under ₹500", embed)[0].products]
    assert prices == sorted(prices) and max(prices) <= 500


def test_6_combined_filters_first_then_applies_the_threshold():
    db, owner = setup()
    good = add(db, owner, "Blue Vase", 700, 0.72)
    add(db, owner, "Blue Vase Weak", 600, THRESHOLD - 0.01)
    add(db, owner, "Blue Vase Pricey", 1499, 0.95)
    outcome, embed = run(db, "blue vase under 1000")
    assert ids(outcome) == [good.id] and embed.calls == ["blue vase"]


# ------------------------------------------------------------
# 7-9. FALLBACK, INVALID EMBEDDINGS, NO MATCH
# ------------------------------------------------------------

def test_7_fallback_requires_every_keyword_and_invents_no_scores():
    db, owner = setup()
    match = add(db, owner, "Blue Vase", 800, 0.9)
    add(db, owner, "Blue Bowl", 800, 0.9)
    for error in ["Gemini HTTP 503", "GEMINI_API_KEY is not configured"]:
        outcome, _ = run(db, "blue vase", FakeQueryEmbed(error=sis.EmbeddingError(error)))
        assert (outcome.mode, ids(outcome), outcome.scores) == ("keyword_fallback", [match.id], {})
    for bad_vector in [[0.0] * sis.EMBEDDING_DIMS, [1.0] * 3072, [float("nan")] * sis.EMBEDDING_DIMS]:
        outcome, _ = run(db, "blue vase", FakeQueryEmbed(result=bad_vector))
        assert outcome.mode == "keyword_fallback" and ids(outcome) == [match.id]
    outcome, _ = run(db, "sports shoes", FakeQueryEmbed(error=sis.EmbeddingError("x")))
    assert outcome.products == []                                       # nothing unrelated


def test_8_invalid_embeddings_ignored():
    db, owner = setup()
    good = add(db, owner, "Good", 800, 0.80)
    for bad in ["{oops", json.dumps([0.0] * sis.EMBEDDING_DIMS), json.dumps([0.5] * 100)]:
        add(db, owner, "Bad", 800, embedding_json=bad)
    assert ids(run(db, "vase")[0]) == [good.id]


def test_9_unrelated_query_returns_empty():
    db, owner = setup()
    for i, sim in enumerate([0.606, 0.576, 0.55, 0.50]):                # observed unrelated range
        add(db, owner, f"Craft {i}", 800, sim)
    outcome, _ = run(db, "car engine parts")
    assert outcome.products == [] and outcome.mode == "semantic"


# ------------------------------------------------------------
# 10. HINDI / MIXED
# ------------------------------------------------------------

def test_10_hindi_and_mixed_queries():
    db, owner = setup()
    hindi = add(db, owner, "नीला फूलदान", 800, 0.72, description="हाथ से बना नीला फूलदान")
    english = add(db, owner, "Blue Vase", 800, 0.72)
    add(db, owner, "Wooden Stool", 800, 0.50)
    outcome, embed = run(db, "नीला फूलदान")
    assert embed.calls == ["नीला फूलदान"]                              # sent unchanged
    assert ids(outcome) == [hindi.id, english.id]                       # cross-lingual match kept
    assert outcome.scores[hindi.id] > outcome.scores[english.id]       # exact Hindi words: small boost
    outcome, embed = run(db, "blue फूलदान 800 से कम")
    assert embed.calls[-1] == "blue फूलदान" and set(ids(outcome)) == {hindi.id, english.id}


# ------------------------------------------------------------
# 11-12. ONE THRESHOLD, NO SPECIAL CASES
# ------------------------------------------------------------

def test_11_threshold_defined_in_one_place():
    app_dir = Path(inspect.getfile(search)).parents[1]
    assignments, literal_uses = [], []
    for path in app_dir.rglob("*.py"):
        code = code_only(path.read_text(encoding="utf-8"))
        assignments += [path.name] * len(re.findall(r"\bSEMANTIC_SEARCH_THRESHOLD\s*=(?!=)", code))
        literal_uses += [path.name] * len(re.findall(r"(?<![\d.])0\.(?:58|64)\b", code))
    assert assignments == ["product_search_service.py"], assignments
    assert literal_uses == ["product_search_service.py"], literal_uses   # only the definition
    assert len(re.findall(r"\bSEMANTIC_SEARCH_THRESHOLD\b", code_only(SERVICE_SOURCE))) == 2  # define + compare


def test_12_no_query_or_product_specific_rules():
    code = code_only(SERVICE_SOURCE).lower()
    for word in ["jaipur", "bamboo", "diwali", "shillong", "meghalaya", "vase", "basket", "kulhad",
                 "फूलदान", "जयपुर", "बांस"]:
        assert word not in code, word
    assert not re.search(r"product\.id\s*(==|in)\s*[\[\({\d]", code)
    assert not re.search(r"(text|query|semantic_text)\s*==\s*", code)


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
