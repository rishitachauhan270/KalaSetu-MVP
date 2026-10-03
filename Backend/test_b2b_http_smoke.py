# ============================================================
# KALASETU - B2B LISTING HTTP SMOKE TEST
# ============================================================
# Exercises the real FastAPI app over HTTP (routing, bearer auth, request
# parsing, response models) using only the standard library.
#
# SAFETY: refuses to run unless DATABASE_URL is a throwaway SQLite
# database, so it can never write test users/products into the
# development PostgreSQL database. The target server must be started with
# that SAME DATABASE_URL, e.g. inside the backend container — and with
# GEMINI_API_KEY blanked, so the products it creates are never sent to
# Gemini for search indexing (indexing then fails safely, as offline):
#
#   GEMINI_API_KEY= DATABASE_URL=sqlite:////tmp/b2b_smoke.db uvicorn app.main:app --port 8765 &
#   DATABASE_URL=sqlite:////tmp/b2b_smoke.db \
#       B2B_SMOKE_BASE_URL=http://127.0.0.1:8765 python test_b2b_http_smoke.py
# ============================================================

import json
import os
import urllib.error
import urllib.request
from decimal import Decimal
from uuid import uuid4

if not os.getenv("DATABASE_URL", "").startswith("sqlite"):
    raise SystemExit("Refusing to run: DATABASE_URL must point at a throwaway SQLite database.")

from app.auth import create_access_token  # noqa: E402
from app.database import SessionLocal  # noqa: E402
from app.models import Product, User  # noqa: E402

BASE = os.environ["B2B_SMOKE_BASE_URL"].rstrip("/")


def call(method, path, token=None, payload=None):
    data = json.dumps(payload).encode("utf-8") if payload is not None else None
    request = urllib.request.Request(BASE + path, data=data, method=method)
    request.add_header("Content-Type", "application/json")
    if token:
        request.add_header("Authorization", f"Bearer {token}")
    try:
        with urllib.request.urlopen(request, timeout=10) as response:
            return response.status, json.loads(response.read() or b"null")
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read() or b"null")


def seed():
    db = SessionLocal()
    tag = uuid4().hex[:8]
    owner = User(name="Smoke Owner", email=f"owner-{tag}@smoke.local", role="artisan")
    other = User(name="Smoke Other", email=f"other-{tag}@smoke.local", role="artisan")
    db.add_all([owner, other])
    db.commit()
    product = Product(name="Smoke Mug", price=Decimal("300"), stock=15, seller_id=owner.id)
    db.add(product)
    db.commit()
    ids = owner.id, other.id, product.id
    db.close()
    return ids


VALID = {"available_qty": 200, "min_order_qty": 25, "production_days": 15,
         "bulk_price": 250, "unit_cost_snapshot": 200}


def main():
    owner_id, other_id, pid = seed()
    owner = create_access_token({"sub": str(owner_id)})
    other = create_access_token({"sub": str(other_id)})
    path = f"/api/products/{pid}/b2b"
    checks = []

    def check(name, condition, detail=""):
        checks.append((name, bool(condition), detail))

    status, _ = call("POST", path, None, VALID)
    check("no token -> rejected", status in (401, 403), status)

    status, body = call("POST", path, other, VALID)
    check("non-owner create -> 403", status == 403, (status, body))

    status, body = call("POST", "/api/products/999999/b2b", owner, VALID)
    check("missing product -> 404", status == 404, (status, body))

    status, body = call("POST", path, owner, {**VALID, "product_id": 1})
    check("product_id in body -> 422", status == 422, (status, body))

    status, body = call("POST", path, owner, {**VALID, "bulk_price": 301})
    check("bulk 301 > retail 300 -> 400", status == 400 and
          any(e["error"] == "bulk_price_above_retail" for e in body["detail"]["errors"]), (status, body))

    status, body = call("POST", path, owner, VALID)
    check("owner create -> 200", status == 200 and body["product_id"] == pid and
          Decimal(str(body["bulk_price"])) == 250 and body["is_active"] is True, (status, body))

    status, body = call("POST", path, owner, VALID)
    check("duplicate -> 409", status == 409, (status, body))

    status, body = call("GET", path, owner)
    check("owner GET includes unit cost", status == 200 and
          Decimal(str(body["unit_cost_snapshot"])) == 200, (status, body))

    status, body = call("GET", path, other)
    check("non-owner GET -> 403", status == 403, (status, body))

    public_b2b_keys = {"is_active", "available_qty", "min_order_qty", "production_days", "bulk_price"}

    status, body = call("GET", f"/api/products/{pid}")
    check("public product: public B2B fields only, no unit cost", status == 200 and
          "unit_cost" not in json.dumps(body) and set(body["b2b"]) == public_b2b_keys and
          body["b2b"]["available_qty"] == 200 and body["stock"] == 15, body)

    status, body = call("GET", "/api/products/")
    check("public product list: no unit cost anywhere", status == 200 and
          "unit_cost" not in json.dumps(body) and
          all(p["b2b"] is None or set(p["b2b"]) == public_b2b_keys for p in body), status)

    status, body = call("PUT", path, owner, {"is_active": False})
    check("deactivate -> 200", status == 200 and body["is_active"] is False, (status, body))

    status, body = call("GET", f"/api/products/{pid}")
    check("inactive listing hidden from customers (b2b null)", status == 200 and body["b2b"] is None, body)

    status, body = call("PUT", path, owner, {"is_active": True})
    check("reactivate -> 200", status == 200 and body["is_active"] is True, (status, body))

    status, body = call("GET", f"/api/products/{pid}")
    check("reactivated listing visible again", status == 200 and body["b2b"] is not None, body)

    status, body = call("PUT", path, owner, {"product_id": 1})
    check("PUT product_id -> 422", status == 422, (status, body))

    status, body = call("GET", f"/api/products/{pid}")
    check("Product.stock and price unchanged", body["stock"] == 15 and
          Decimal(str(body["price"])) == 300, body)

    # ---------------- Stage 3: POST /api/ai/b2b-voice-turn ----------------
    voice = "/api/ai/b2b-voice-turn"

    status, _ = call("POST", voice, None, {"answer": "दो सौ पीस", "expecting_field": "available_qty"})
    check("voice turn without token -> 401", status == 401, status)

    status, body = call("POST", voice, owner, {"expecting_field": "stock"})
    check("voice turn bad expecting_field -> 422", status == 422, status)

    status, t1 = call("POST", voice, owner, {"answer": "दो सौ पीस", "expecting_field": "available_qty",
                                             "product_id": pid, "unit_cost": 200})
    check("voice turn 1 -> production_days", status == 200 and t1["available_qty"] == 200 and
          t1["expecting_field"] == "production_days" and t1["status"] == "needs_more_info", (status, t1))

    status, t2 = call("POST", voice, owner, {"answer": "पंद्रह दिन", "expecting_field": t1["expecting_field"],
                                             "known_available_qty": t1["available_qty"],
                                             "product_id": pid, "unit_cost": 200})
    check("voice turn 2 -> min_order_qty", status == 200 and t2["production_days"] == 15 and
          t2["expecting_field"] == "min_order_qty", (status, t2))

    status, t3 = call("POST", voice, owner, {"answer": "पच्चीस पीस", "expecting_field": t2["expecting_field"],
                                             "known_available_qty": 200, "known_production_days": 15,
                                             "product_id": pid, "unit_cost": 200})
    check("voice turn 3 -> complete with bulk price", status == 200 and t3["status"] == "complete" and
          t3["min_order_qty"] == 25 and t3["needs_more_info"] is False and
          Decimal(str(t3["bulk_price"])) == 270 and t3["price_source"] == "product", (status, t3))
    print("  (turn-3 JSON money types:", {k: type(t3[k]).__name__ for k in ("bulk_price", "price_floor", "price_ceiling")}, ")")

    status, bad = call("POST", voice, owner, {"answer": "मुझे नहीं पता", "expecting_field": "production_days",
                                              "known_available_qty": 200})
    check("voice unparseable -> 200 parse_failed, state kept", status == 200 and
          bad["status"] == "parse_failed" and bad["available_qty"] == 200 and
          bad["expecting_field"] == "production_days", (status, bad))

    status, body = call("POST", voice, other, {"answer": "दो सौ", "expecting_field": "available_qty", "product_id": pid})
    check("voice turn non-owner product -> 403", status == 403, (status, body))

    status, body = call("POST", voice, owner, {"answer": "दो सौ", "expecting_field": "available_qty", "product_id": 999999})
    check("voice turn missing product -> 404", status == 404, (status, body))

    status, body = call("GET", path, owner)
    check("voice turns saved nothing (listing unchanged)", status == 200 and body["min_order_qty"] == 25 and
          Decimal(str(body["bulk_price"])) == 250, body)

    # ---------------- Product material (stored, never category-guessed) ----------------
    base_product = {"name": "Smoke Material Vase", "price": 710, "category": "Pottery", "stock": 15}

    status, created = call("POST", "/api/products/", owner, {**base_product, "material": "Natural Clay"})
    check("POST product with material -> stored", status == 200 and created["material"] == "Natural Clay", (status, created))
    status, body = call("GET", f"/api/products/{created['id']}")
    check("GET product returns stored material only", status == 200 and body["material"] == "Natural Clay" and
          "material_text" not in body and body["stock"] == 15, body)

    status, bare = call("POST", "/api/products/", owner, {**base_product, "category": "Woodcraft"})
    check("product without material -> null, not Terracotta", status == 200 and bare["material"] is None, (status, bare))

    status, body = call("GET", "/api/products/")
    check("product list: no Terracotta guess, no internal field", status == 200 and
          "material_text" not in json.dumps(body) and
          all(p["material"] in (None, "Natural Clay") for p in body), status)

    failures = 0
    for name, ok, detail in checks:
        print("PASSED" if ok else "FAILED", name, "" if ok else detail)
        failures += not ok
    print(f"\n{failures} failure(s)")
    raise SystemExit(1 if failures else 0)


if __name__ == "__main__":
    main()
