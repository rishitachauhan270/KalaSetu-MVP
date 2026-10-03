# ============================================================
# KALASETU - API SCHEMAS
# ============================================================

from datetime import datetime
from decimal import Decimal
from typing import Annotated, Literal

from pydantic import BaseModel, BeforeValidator, ConfigDict, Field, field_validator

from .models import UserRole
from .services.b2b_service import B2BTurnResult


# ============================================================
# HERITAGE SITE
# ============================================================

class HeritageSiteCreate(BaseModel):

    name: str
    description: str | None = None
    location: str | None = None
    state: str | None = None
    category: str | None = None


class HeritageSiteResponse(BaseModel):

    id: int
    name: str
    description: str | None = None
    location: str | None = None
    state: str | None = None
    category: str | None = None

    model_config = ConfigDict(
        from_attributes=True
    )


# ============================================================
# USER
# ============================================================

class UserCreate(BaseModel):

    name: str
    email: str
    phone: str | None = None

    # Default role is CUSTOMER
    role: UserRole = UserRole.CUSTOMER


class UserUpdate(BaseModel):

    name: str | None = None
    email: str | None = None
    phone: str | None = None
    role: str | None = None


class UserResponse(BaseModel):

    id: int
    name: str
    email: str
    phone: str | None = None
    role: str

    model_config = ConfigDict(
        from_attributes=True
    )


# ============================================================
# ARTISAN PROFILE
# ============================================================

class ArtisanProfileCreate(BaseModel):

    full_name: str
    bio: str | None = None

    craft_type: str
    experience_years: int | None = None

    state: str | None = None
    district: str | None = None
    village: str | None = None

    profile_image: str | None = None


class ArtisanProfileResponse(BaseModel):

    id: int
    user_id: int

    full_name: str
    bio: str | None = None

    craft_type: str
    experience_years: int | None = None

    state: str | None = None
    district: str | None = None
    village: str | None = None

    profile_image: str | None = None

    model_config = ConfigDict(
        from_attributes=True
    )


# ============================================================
# PRODUCT
# ============================================================

# --- Internal search metadata (never part of ProductResponse) -------------
# Lenient by design: a malformed OPTIONAL field must never block publishing
# a product, so wrong types become empty/None instead of a 422.

_MAX_TAGS, _MAX_TAG_LENGTH = 20, 60
_MAX_FEATURES, _MAX_FEATURE_LENGTH = 20, 120
_MAX_ORIGIN_LENGTH = 200


def _clean_text(value, max_length: int) -> str | None:
    """Whitespace collapsed and trimmed; None when empty or not a string."""
    if not isinstance(value, str):
        return None
    text = " ".join(value.split())
    return text[:max_length] or None


def _clean_list(value, max_items: int, max_length: int) -> list[str]:
    """A list (or comma-separated string) of non-empty, de-duplicated
    (case-insensitive, first spelling kept) strings; [] when malformed."""
    if isinstance(value, str):
        items = value.split(",")
    elif isinstance(value, (list, tuple)):
        items = value
    else:
        return []
    cleaned, seen = [], set()
    for item in items:
        if isinstance(item, bool) or not isinstance(item, (str, int, float)):
            continue
        text = _clean_text(str(item), max_length)
        if text and text.casefold() not in seen:
            seen.add(text.casefold())
            cleaned.append(text)
        if len(cleaned) >= max_items:
            break
    return cleaned


def _tags_before(value):
    return None if value is None else _clean_list(value, _MAX_TAGS, _MAX_TAG_LENGTH)


class ProductSearchMetadata(BaseModel):
    """
    Product facts used ONLY for (future) search — never shown to customers.
    SEO keywords are not repeated here: in this app they ARE the product's
    hashtags (one list, stored in the existing `tags` field).
    """

    # The real place the product was made, e.g. "Jaipur, Rajasthan".
    origin: str | None = None
    # The product's features as generated/edited on the artisan screen.
    features: list[str] = []

    @field_validator("origin", mode="before")
    @classmethod
    def _origin(cls, value):
        return _clean_text(value, _MAX_ORIGIN_LENGTH)

    @field_validator("features", mode="before")
    @classmethod
    def _features(cls, value):
        return _clean_list(value, _MAX_FEATURES, _MAX_FEATURE_LENGTH)

    def is_empty(self) -> bool:
        return not self.origin and not self.features


def _metadata_before(value):
    return value if value is None or isinstance(value, (dict, ProductSearchMetadata)) else None


ProductTags = Annotated[list[str] | None, BeforeValidator(_tags_before)]
SearchMetadataField = Annotated[ProductSearchMetadata | None, BeforeValidator(_metadata_before)]


class ProductCreate(BaseModel):

    name: str
    description: str | None = None
    price: Decimal
    category: str | None = None
    stock: int = 0
    state: str | None = None
    # Artisan/AI-generated hashtags (= the SEO/search keywords). Optional —
    # omitted/empty falls back to the existing category-derived default
    # tags (Product.tags property). Normalized: trimmed, no empty entries,
    # no duplicates.
    tags: ProductTags = None
    # The product's material in English (e.g. "Natural Clay"). Optional —
    # omitted/blank means "not stated", stored as NULL, never defaulted.
    material: str | None = Field(default=None, max_length=200)
    # Internal search-only facts (origin, features). Never returned.
    search_metadata: SearchMetadataField = None


class ProductUpdate(BaseModel):

    name: str | None = None
    description: str | None = None
    price: Decimal | None = None
    category: str | None = None
    stock: int | None = None
    state: str | None = None
    material: str | None = Field(default=None, max_length=200)
    tags: ProductTags = None
    search_metadata: SearchMetadataField = None


class ProductB2BPublic(BaseModel):
    """
    Customer-facing view of a product's ACTIVE B2B listing. An explicit
    allow-list: unit_cost_snapshot, ids and timestamps are simply not
    declared here, so they can never be serialized to customers.
    """

    is_active: bool
    # The artisan's stated B2B supply capacity — NOT retail Product.stock.
    available_qty: int
    min_order_qty: int
    production_days: int
    bulk_price: Decimal

    model_config = ConfigDict(
        from_attributes=True
    )


class ProductResponse(BaseModel):

    id: int
    name: str
    description: str | None = None
    price: Decimal
    category: str | None = None
    stock: int
    state: str | None = None
    seller_id: int
    seller_name: str | None = None
    seller_location: str | None = None
    image_url: str | None = None
    tags: list[str] = []
    material: str | None = None
    made_in: str | None = None
    rating: float = 4.9
    review_count: int = 14
    # Present only for an active, currently-valid B2B listing (see
    # Product.b2b); null for every other product.
    b2b: ProductB2BPublic | None = None

    model_config = ConfigDict(
        from_attributes=True
    )


# ============================================================
# PRODUCT B2B LISTING (owner/artisan-only — no public schema yet)
# ============================================================

# Whole numbers only (a JSON true/false or "25.5" is rejected, never coerced).
B2BCount = Annotated[int, Field(strict=True)]
# Matches the Numeric(10, 2) columns exactly, so nothing is silently rounded.
B2BMoney = Annotated[Decimal, Field(max_digits=10, decimal_places=2)]


class B2BListingCreate(BaseModel):

    # extra="forbid": product_id (or anything else) in the body is a 422 —
    # the product always comes from the URL path.
    model_config = ConfigDict(extra="forbid")

    available_qty: B2BCount
    min_order_qty: B2BCount
    production_days: B2BCount
    bulk_price: B2BMoney
    unit_cost_snapshot: B2BMoney | None = None


class B2BListingUpdate(BaseModel):

    model_config = ConfigDict(extra="forbid")

    available_qty: B2BCount | None = None
    min_order_qty: B2BCount | None = None
    production_days: B2BCount | None = None
    bulk_price: B2BMoney | None = None
    unit_cost_snapshot: B2BMoney | None = None
    is_active: Annotated[bool, Field(strict=True)] | None = None


class B2BListingResponse(BaseModel):

    id: int
    product_id: int
    is_active: bool
    available_qty: int
    min_order_qty: int
    production_days: int
    bulk_price: Decimal
    # Internal: only ever returned to the product's owner.
    unit_cost_snapshot: Decimal | None = None
    created_at: datetime
    updated_at: datetime

    model_config = ConfigDict(
        from_attributes=True
    )


class B2BVoiceTurnRequest(BaseModel):
    """
    ONE B2B voice turn. The server keeps no conversation state: the client
    echoes back the previous response's expecting_field and known values.
    """

    model_config = ConfigDict(extra="forbid")

    # This turn's transcript ONLY — never the accumulated conversation.
    # Empty/omitted = "just give me the current question" (e.g. first turn).
    answer: str | None = Field(default=None, max_length=500)
    expecting_field: Literal["available_qty", "production_days", "min_order_qty"] | None = None

    known_available_qty: B2BCount | None = None
    known_production_days: B2BCount | None = None
    known_min_order_qty: B2BCount | None = None

    # When given, the caller must own this product and its CURRENT
    # Product.price from the database is the retail ceiling; retail_price
    # below is then ignored.
    product_id: int | None = None
    # Only used when there is no product_id yet (voice setup before the
    # product is published): the bulk price is then only a preview — the
    # Stage 2 create/update endpoints re-validate against the real
    # Product.price before anything is saved.
    retail_price: B2BMoney | None = None
    # Per-piece cost from the Dynamic Pricing Assistant; None = unknown.
    unit_cost: B2BMoney | None = None


class B2BVoiceTurnResponse(B2BTurnResult):

    # "product" = retail ceiling read from the database (authoritative);
    # "client_preview" = client-supplied retail price (preview only);
    # None = no bulk price computed (incomplete, or no retail price given).
    price_source: Literal["product", "client_preview"] | None = None


# ============================================================
# ORDER
# ============================================================

class OrderCreate(BaseModel):

    product_id: int
    quantity: int
    user_id: int | None = None


class OrderUpdate(BaseModel):

    status: str


class OrderResponse(BaseModel):

    id: int
    user_id: int
    product_id: int
    quantity: int
    total_price: Decimal
    status: str
    created_at: datetime
    product_name: str | None = None
    artisan_name: str | None = None
    order_code: str | None = None
    customer_name: str | None = None

    model_config = ConfigDict(
        from_attributes=True
    )