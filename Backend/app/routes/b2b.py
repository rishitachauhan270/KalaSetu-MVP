# ============================================================
# KALASETU - PRODUCT B2B / BULK-SELLING LISTING CRUD
# ============================================================
# One optional ProductB2BListing per product, managed only by the
# product's owner. Every endpoint here is owner-only because the listing
# carries internal data (unit_cost_snapshot); a customer-facing B2B view
# will be a separate, cost-free response in a later stage.
#
# Never touches Product.price, Product.stock or orders: available_qty is
# the artisan's B2B supply capacity, stored only on the listing.
# ============================================================

from datetime import datetime, timezone

from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from ..auth import get_current_user
from ..database import get_db
from ..models import Product, ProductB2BListing, User
from ..schemas import (
    B2BListingCreate,
    B2BListingUpdate,
    B2BListingResponse,
    B2BVoiceTurnRequest,
    B2BVoiceTurnResponse,
)
from ..services.b2b_service import process_b2b_turn, validate_b2b_listing, validate_bulk_price


router = APIRouter(
    prefix="/api/products",
    tags=["Product B2B Listings"]
)

# The stateless B2B voice-turn endpoint lives under /api/ai next to the
# other voice endpoints, but in this module — it shares nothing with the
# catalogue/dynamic-pricing voice flow in routes/ai.py.
ai_router = APIRouter(
    prefix="/api/ai",
    tags=["B2B Voice Setup"]
)

_LISTING_FIELDS = ("available_qty", "min_order_qty", "production_days", "bulk_price", "unit_cost_snapshot")


def _get_owned_product(product_id: int, db: Session, current_user: User) -> Product:
    product = db.query(Product).filter(
        Product.id == product_id
    ).first()

    if not product:
        raise HTTPException(
            status_code=404,
            detail="Product not found"
        )

    if product.seller_id != current_user.id:
        raise HTTPException(
            status_code=403,
            detail="You can only manage B2B listings for your own products"
        )

    return product


def _get_listing(product: Product, db: Session) -> ProductB2BListing:
    listing = db.query(ProductB2BListing).filter(
        ProductB2BListing.product_id == product.id
    ).first()

    if not listing:
        raise HTTPException(
            status_code=404,
            detail="B2B listing not found"
        )

    return listing


def _reject_if_invalid(values: dict, product: Product) -> None:
    # retail ceiling = the product's CURRENT price, read from the database.
    errors = validate_b2b_listing(
        available_qty=values["available_qty"],
        min_order_qty=values["min_order_qty"],
        production_days=values["production_days"],
        bulk_price=values["bulk_price"],
        unit_cost_snapshot=values["unit_cost_snapshot"],
        retail_price=product.price,
    )
    if errors:
        raise HTTPException(
            status_code=400,
            detail={
                "message": "Invalid B2B listing data",
                "errors": errors,
            }
        )


# ============================================================
# CREATE B2B LISTING
# ============================================================

@router.post(
    "/{product_id}/b2b",
    response_model=B2BListingResponse
)
def create_b2b_listing(
    product_id: int,
    listing_data: B2BListingCreate,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user)
):

    product = _get_owned_product(product_id, db, current_user)

    existing = db.query(ProductB2BListing).filter(
        ProductB2BListing.product_id == product.id
    ).first()

    if existing:
        raise HTTPException(
            status_code=409,
            detail="A B2B listing already exists for this product"
        )

    values = listing_data.model_dump()
    _reject_if_invalid(values, product)

    new_listing = ProductB2BListing(
        product_id=product.id,
        is_active=True,
        **values,
    )

    db.add(new_listing)

    try:
        db.commit()
    except IntegrityError:
        # A concurrent create won the UNIQUE(product_id) race.
        db.rollback()
        raise HTTPException(
            status_code=409,
            detail="A B2B listing already exists for this product"
        )

    db.refresh(new_listing)

    return new_listing


# ============================================================
# GET B2B LISTING (owner only)
# ============================================================

@router.get(
    "/{product_id}/b2b",
    response_model=B2BListingResponse
)
def get_b2b_listing(
    product_id: int,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user)
):

    product = _get_owned_product(product_id, db, current_user)

    return _get_listing(product, db)


# ============================================================
# UPDATE / DEACTIVATE / REACTIVATE B2B LISTING
# ============================================================

@router.put(
    "/{product_id}/b2b",
    response_model=B2BListingResponse
)
def update_b2b_listing(
    product_id: int,
    listing_data: B2BListingUpdate,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user)
):

    product = _get_owned_product(product_id, db, current_user)
    listing = _get_listing(product, db)

    update_data = listing_data.model_dump(exclude_unset=True)

    # Only unit_cost_snapshot may be explicitly cleared (cost unknown).
    null_fields = [
        key for key, value in update_data.items()
        if value is None and key != "unit_cost_snapshot"
    ]
    if null_fields:
        raise HTTPException(
            status_code=400,
            detail={
                "message": "Invalid B2B listing data",
                "errors": [
                    {"field": key, "error": "cannot_be_null", "message": None}
                    for key in null_fields
                ],
            }
        )

    # A pure deactivation is always allowed — even when the stored values
    # have since become invalid (e.g. Product.price was lowered below the
    # bulk price), turning the listing OFF must never be blocked. Any other
    # change (including reactivation) re-validates the whole resulting
    # listing against the product's CURRENT Product.price.
    is_pure_deactivation = update_data == {"is_active": False}

    if not is_pure_deactivation:
        merged = {field: getattr(listing, field) for field in _LISTING_FIELDS}
        merged.update({k: v for k, v in update_data.items() if k in _LISTING_FIELDS})
        _reject_if_invalid(merged, product)

    for key, value in update_data.items():
        setattr(listing, key, value)

    listing.updated_at = datetime.now(timezone.utc)

    db.commit()
    db.refresh(listing)

    return listing


# ============================================================
# B2B VOICE TURN (stateless, deterministic — no LLM)
# ============================================================

@ai_router.post(
    "/b2b-voice-turn",
    response_model=B2BVoiceTurnResponse,
    responses={
        401: {"description": "Missing or invalid bearer token"},
        403: {"description": "product_id belongs to another user"},
        404: {"description": "product_id does not exist"},
    },
)
def b2b_voice_turn(
    req: B2BVoiceTurnRequest,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user)
):
    """
    Processes ONE spoken B2B answer through the deterministic Stage 1 state
    machine (available_qty -> production_days -> min_order_qty -> complete)
    and returns the next fixed Hindi question. An unparseable or invalid
    answer is a normal 200 response (status "parse_failed" /
    "validation_failed") that keeps every known value and repeats the same
    question — never an HTTP error.

    Once complete, a bulk price is suggested (10% default discount, kept
    within unit_cost <= bulk <= retail). With product_id, the retail
    ceiling is that product's CURRENT Product.price from the database;
    without one, the client's retail_price is used as a preview only.
    Nothing is saved here — persisting goes through POST/PUT
    /api/products/{product_id}/b2b, which re-validates everything.
    """
    price_warnings: list[str] = []

    if req.product_id is not None:
        product = _get_owned_product(req.product_id, db, current_user)
        retail_price, price_source = product.price, "product"
        if req.retail_price is not None and req.retail_price != product.price:
            price_warnings.append("client_retail_price_ignored")
    elif req.retail_price is not None:
        retail_price, price_source = req.retail_price, "client_preview"
    else:
        retail_price, price_source = None, None

    result = process_b2b_turn(
        expecting_field=req.expecting_field,
        answer=req.answer,
        known_available_qty=req.known_available_qty,
        known_production_days=req.known_production_days,
        known_min_order_qty=req.known_min_order_qty,
        retail_price=retail_price,
        unit_cost=req.unit_cost,
    )

    response = B2BVoiceTurnResponse(
        **result.model_dump(exclude={"status"}),
        price_source=price_source if result.bulk_price is not None else None,
    )
    response.price_warnings = response.price_warnings + price_warnings

    # Defence in depth: the suggestion must satisfy exactly the rule the
    # Stage 2 create endpoint will enforce, or it is not offered at all.
    if response.bulk_price is not None and not validate_bulk_price(
        response.bulk_price, retail_price, req.unit_cost
    ).ok:
        response.bulk_price = None
        response.price_source = None
        response.price_error = "suggestion_failed_listing_validation"

    return response
