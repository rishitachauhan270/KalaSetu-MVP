# ============================================================
# KALASETU - PRODUCT CRUD
# ============================================================

import json

from fastapi import APIRouter, Depends, HTTPException, Query
from sqlalchemy.orm import Session

from ..database import get_db
from ..models import Product, User
from ..schemas import (
    ProductCreate,
    ProductUpdate,
    ProductResponse,
    ProductSearchMetadata,
)
from ..auth import get_current_user
from ..services import product_search_service, search_index_service


router = APIRouter(
    prefix="/api/products",
    tags=["Products"]
)


def _clean_material(value: str | None) -> str | None:
    """Blank/whitespace material means "not stated" -> NULL (never a default)."""
    cleaned = (value or "").strip()
    return cleaned or None


def _tags_json(tags: list[str] | None) -> str | None:
    """Already normalized by the schema; empty means "none stored"."""
    return json.dumps(tags) if tags else None


def _search_metadata_json(metadata: ProductSearchMetadata | dict | None) -> str | None:
    """Internal search metadata as JSON, or NULL when there is nothing to store."""
    if metadata is None:
        return None
    if isinstance(metadata, dict):
        metadata = ProductSearchMetadata(**metadata)
    if metadata.is_empty():
        return None
    return json.dumps(metadata.model_dump(), ensure_ascii=False)


def _refresh_search_index(db: Session, product: Product) -> None:
    """
    Creates/updates the product's semantic-search index row via the Stage 3
    service, AFTER the product itself is committed. Unchanged search text
    (e.g. a price- or stock-only edit) makes no Gemini call. Never raises:
    an indexing failure is logged and leaves the saved product and any
    existing index row as they were (the backfill script or the next edit
    retries it).
    """
    try:
        report = search_index_service.index_products(
            db, [product], embed=search_index_service.embed_texts_inline)
    except Exception as e:  # noqa: BLE001 — indexing must never fail the request
        db.rollback()
        print(f"[KalaSetu search-index] product {product.id}: indexing error ({type(e).__name__}); "
              "product saved, index unchanged")
        return
    for product_id, reason in report.failed:
        print(f"[KalaSetu search-index] product {product_id}: indexing failed ({reason}); "
              "product saved, index unchanged")


# ============================================================
# CREATE PRODUCT
# ============================================================

@router.post(
    "/",
    response_model=ProductResponse
)
def create_product(
    product: ProductCreate,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user)
):

    # Only authenticated users can create products
    new_product = Product(
        name=product.name,
        description=product.description,
        price=product.price,
        category=product.category,
        stock=product.stock,
        state=product.state or "Rajasthan",
        seller_id=current_user.id,
        tags_json=_tags_json(product.tags),
        material_text=_clean_material(product.material),
        search_metadata_json=_search_metadata_json(product.search_metadata),
    )

    db.add(new_product)
    db.commit()
    db.refresh(new_product)

    # Searchable immediately: index the persisted product (has its id now).
    _refresh_search_index(db, new_product)

    return new_product


# ============================================================
# GET ALL PRODUCTS
# ============================================================

@router.get(
    "/",
    response_model=list[ProductResponse]
)
def get_products(
    db: Session = Depends(get_db)
):

    # Public endpoint
    return db.query(Product).all()


# ============================================================
# SEARCH PRODUCTS (hybrid: price filter + semantic ranking)
# ============================================================
# Declared before "/{product_id}" so "/search" is not read as an id.

@router.get(
    "/search",
    response_model=list[ProductResponse]
)
def search_products(
    q: str = Query("", max_length=product_search_service.MAX_QUERY_CHARS),
    db: Session = Depends(get_db)
):

    # Public endpoint. Same customer-safe ProductResponse list as GET
    # /api/products/ — no scores, search text or embeddings. Read-only.
    return product_search_service.search_products(db, q).products


# ============================================================
# GET ONE PRODUCT
# ============================================================

@router.get(
    "/{product_id}",
    response_model=ProductResponse
)
def get_product(
    product_id: int,
    db: Session = Depends(get_db)
):

    # Public endpoint
    product = db.query(Product).filter(
        Product.id == product_id
    ).first()

    if not product:
        raise HTTPException(
            status_code=404,
            detail="Product not found"
        )

    return product


# ============================================================
# UPDATE PRODUCT
# ============================================================

@router.put(
    "/{product_id}",
    response_model=ProductResponse
)
def update_product(
    product_id: int,
    product_data: ProductUpdate,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user)
):

    product = db.query(Product).filter(
        Product.id == product_id
    ).first()

    if not product:
        raise HTTPException(
            status_code=404,
            detail="Product not found"
        )

    # Only the product owner can update it
    if product.seller_id != current_user.id:
        raise HTTPException(
            status_code=403,
            detail="You can only update your own products"
        )

    update_data = product_data.model_dump(
        exclude_unset=True
    )

    # Prevent changing the seller
    update_data.pop("seller_id", None)

    # Public "material" is stored in the material_text column.
    if "material" in update_data:
        update_data["material_text"] = _clean_material(update_data.pop("material"))
    # Tags and internal search metadata are stored as JSON columns
    # (the `tags` / `search_metadata` names are read-only properties).
    if "tags" in update_data:
        update_data["tags_json"] = _tags_json(update_data.pop("tags"))
    if "search_metadata" in update_data:
        update_data["search_metadata_json"] = _search_metadata_json(update_data.pop("search_metadata"))

    for key, value in update_data.items():
        setattr(product, key, value)

    db.commit()
    db.refresh(product)

    # Re-embeds only if the search text changed (hash check); a price- or
    # stock-only edit reuses the existing index row with no Gemini call.
    _refresh_search_index(db, product)

    return product


# ============================================================
# DELETE PRODUCT
# ============================================================

@router.delete(
    "/{product_id}"
)
def delete_product(
    product_id: int,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user)
):

    product = db.query(Product).filter(
        Product.id == product_id
    ).first()

    if not product:
        raise HTTPException(
            status_code=404,
            detail="Product not found"
        )

    # Only the product owner can delete it
    if product.seller_id != current_user.id:
        raise HTTPException(
            status_code=403,
            detail="You can only delete your own products"
        )

    db.delete(product)
    db.commit()

    return {
        "message": "Product deleted successfully"
    }