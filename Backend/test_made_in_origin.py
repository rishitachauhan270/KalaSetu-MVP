# ============================================================
# KALASETU - CUSTOMER-FACING "MADE IN" / ORIGIN TESTS
# ============================================================
# The public `made_in` (ProductResponse, shown as "MADE IN" on the customer
# product page) comes from the artisan's real stored origin, never a
# hard-coded "Rajasthan, India" when a real origin exists. Real route
# functions + isolated in-memory SQLite; no network calls.
#
# Run (from Backend/, or /app inside the backend container):
#     python test_made_in_origin.py
# ============================================================

import json
from decimal import Decimal

from app.models import Product
from app.routes import products as product_routes
from app.schemas import ProductCreate, ProductResponse, ProductUpdate
from test_b2b_api import fresh_db, make_product, make_user


def publish(db, owner, **fields):
    # Exactly what the Flutter upload screen sends: state is always
    # "Rajasthan" there, the real origin travels in search_metadata.
    values = {"name": "Beautiful Blue Vase", "description": "Handmade vase.", "price": Decimal("770"),
              "category": "Pottery", "stock": 15, "state": "Rajasthan", "material": "Natural Clay"}
    values.update(fields)
    return product_routes.create_product(ProductCreate(**values), db=db, current_user=owner)


def public(db, product_id):
    return ProductResponse.model_validate(product_routes.get_product(product_id, db=db)).model_dump(mode="json")


def listed(db):
    return [ProductResponse.model_validate(p).model_dump(mode="json") for p in product_routes.get_products(db=db)]


def setup():
    db = fresh_db()
    return db, make_user(db, "Asha")


def test_1_3_shillong_origin_is_shown_not_rajasthan():
    db, owner = setup()
    product = publish(db, owner, search_metadata={"origin": "Shillong, Meghalaya",
                                                  "features": ["नीला रंग", "मेघालय में निर्मित"]})
    for body in [public(db, product.id), listed(db)[0]]:
        assert body["made_in"] == "Shillong, Meghalaya", body["made_in"]
        assert "Rajasthan" not in body["made_in"]


def test_2_jaipur_origin_is_shown():
    db, owner = setup()
    product = publish(db, owner, search_metadata={"origin": "Jaipur, Rajasthan"})
    assert public(db, product.id)["made_in"] == "Jaipur, Rajasthan"


def test_translation_fallback_hindi_origin_is_still_the_real_origin():
    db, owner = setup()
    product = publish(db, owner, search_metadata={"origin": "शिलांग, मेघालय"})
    assert public(db, product.id)["made_in"] == "शिलांग, मेघालय"


def test_phrase_style_origin_is_trimmed():
    db, owner = setup()
    for origin in ["Made in Shillong, Meghalaya", "made in: Shillong, Meghalaya.", "  Shillong,  Meghalaya "]:
        product = publish(db, owner, search_metadata={"origin": origin})
        assert public(db, product.id)["made_in"] == "Shillong, Meghalaya", origin


def test_4_missing_origin_keeps_the_existing_state_fallback():
    db, owner = setup()
    for metadata in [None, {}, {"features": ["Handmade"]}, {"origin": "   "}]:
        product = publish(db, owner, search_metadata=metadata)
        assert public(db, product.id)["made_in"] == "Rajasthan, India", metadata
    product = publish(db, owner, state="Gujarat")
    assert public(db, product.id)["made_in"] == "Gujarat, India"
    for bad in ["{corrupt", '{"origin": 42}', '{"origin": "made in"}']:
        product.search_metadata_json = bad
        db.commit()
        assert public(db, product.id)["made_in"] == "Gujarat, India", bad


def test_origin_update_changes_made_in():
    db, owner = setup()
    product = publish(db, owner, search_metadata={"origin": "Jaipur, Rajasthan"})
    product_routes.update_product(product.id, ProductUpdate(search_metadata={"origin": "Shillong, Meghalaya"}),
                                  db=db, current_user=owner)
    assert public(db, product.id)["made_in"] == "Shillong, Meghalaya"


def test_5_internal_metadata_stays_private():
    db, owner = setup()
    product = publish(db, owner, search_metadata={"origin": "Shillong, Meghalaya",
                                                  "features": ["Secret glaze recipe"]})
    for body in [public(db, product.id), *listed(db)]:
        dumped = json.dumps(body, ensure_ascii=False)
        assert set(body) == set(ProductResponse.model_fields)
        assert "search_metadata" not in dumped and "Secret glaze recipe" not in dumped
        assert dumped.count("Shillong, Meghalaya") == 1           # only as made_in


def test_6_legacy_products_unchanged():
    db, owner = setup()
    legacy = make_product(db, owner)                    # no state, no metadata
    assert public(db, legacy.id)["made_in"] == "Rajasthan, India"
    legacy.state = "Rajasthan"
    db.commit()
    body = public(db, legacy.id)
    assert (body["made_in"], body["state"], body["seller_location"]) == ("Rajasthan, India", "Rajasthan", "Rajasthan")
    # seller_location / state are the seller's, unaffected by a product origin.
    product = publish(db, owner, search_metadata={"origin": "Shillong, Meghalaya"})
    body = public(db, product.id)
    assert (body["state"], body["seller_location"]) == ("Rajasthan", "Rajasthan")
    assert db.query(Product).count() == 2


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
