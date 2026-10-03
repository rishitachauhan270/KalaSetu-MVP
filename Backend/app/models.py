# ============================================================
# KALASETU - DATABASE MODELS
# ============================================================

import json
import re
from datetime import datetime, timezone
from enum import Enum

from sqlalchemy import (
    Column,
    Integer,
    String,
    Text,
    ForeignKey,
    Numeric,
    DateTime,
    Boolean
)

from sqlalchemy.orm import relationship

from .database import Base


# ============================================================
# USER ROLES
# ============================================================

class UserRole(str, Enum):
    CUSTOMER = "customer"
    ARTISAN = "artisan"
    ADMIN = "admin"


# ============================================================
# 1. HERITAGE SITE
# ============================================================

class HeritageSite(Base):

    __tablename__ = "heritage_sites"

    id = Column(
        Integer,
        primary_key=True,
        index=True
    )

    name = Column(
        String(200),
        nullable=False
    )

    description = Column(
        Text,
        nullable=True
    )

    location = Column(
        String(200),
        nullable=True
    )

    state = Column(
        String(100),
        nullable=True
    )

    category = Column(
        String(100),
        nullable=True
    )


# ============================================================
# 2. USER MODEL
# ============================================================

class User(Base):

    __tablename__ = "users"

    id = Column(
        Integer,
        primary_key=True,
        index=True
    )

    name = Column(
        String(150),
        nullable=False
    )

    email = Column(
        String(255),
        unique=True,
        nullable=False,
        index=True
    )

    phone = Column(
        String(20),
        nullable=True
    )

    role = Column(
        String(50),
        default=UserRole.CUSTOMER.value,
        nullable=False
    )

    products = relationship(
        "Product",
        back_populates="seller"
    )

    orders = relationship(
        "Order",
        back_populates="user"
    )

    # One user can have one artisan profile
    artisan_profile = relationship(
        "ArtisanProfile",
        back_populates="user",
        uselist=False
    )


# ============================================================
# 3. ARTISAN PROFILE MODEL
# ============================================================

class ArtisanProfile(Base):

    __tablename__ = "artisan_profiles"

    id = Column(
        Integer,
        primary_key=True,
        index=True
    )

    # Connect artisan profile to the existing User
    user_id = Column(
        Integer,
        ForeignKey("users.id"),
        unique=True,
        nullable=False
    )

    full_name = Column(
        String(150),
        nullable=False
    )

    bio = Column(
        Text,
        nullable=True
    )

    craft_type = Column(
        String(100),
        nullable=False
    )

    experience_years = Column(
        Integer,
        nullable=True
    )

    state = Column(
        String(100),
        nullable=True
    )

    district = Column(
        String(100),
        nullable=True
    )

    village = Column(
        String(100),
        nullable=True
    )

    profile_image = Column(
        String(500),
        nullable=True
    )

    # Relationship back to User
    user = relationship(
        "User",
        back_populates="artisan_profile"
    )


# ============================================================
# 4. PRODUCT MODEL
# ============================================================

class Product(Base):

    __tablename__ = "products"

    id = Column(
        Integer,
        primary_key=True,
        index=True
    )

    name = Column(
        String(200),
        nullable=False
    )

    description = Column(
        Text,
        nullable=True
    )

    price = Column(
        Numeric(10, 2),
        nullable=False
    )

    category = Column(
        String(100),
        nullable=True
    )

    stock = Column(
        Integer,
        default=0,
        nullable=False
    )

    state = Column(
        String(100),
        nullable=True
    )

    seller_id = Column(
        Integer,
        ForeignKey("users.id"),
        nullable=False
    )

    seller = relationship(
        "User",
        back_populates="products"
    )

    orders = relationship(
        "Order",
        back_populates="product"
    )

    media = relationship(
        "ProductMedia",
        back_populates="product",
        cascade="all, delete-orphan"
    )

    # Optional B2B / bulk-selling listing (at most one per product). Lives
    # in its own table — no B2B column is added to products. Cascades like
    # `media` so the existing product DELETE keeps working when a listing
    # exists (its product_id is NOT NULL).
    b2b_listing = relationship(
        "ProductB2BListing",
        back_populates="product",
        uselist=False,
        cascade="all, delete-orphan",
        # Loaded in one batched query for product lists (the public
        # ProductResponse reads it via `b2b` below) instead of one query
        # per product.
        lazy="selectin"
    )

    # Semantic-search index row (at most one per product), in its own table
    # — no column is added to products. Cascades like `b2b_listing` so the
    # existing product DELETE also removes the index row. Default lazy
    # loading: product lists never need it.
    search_index = relationship(
        "ProductSearchIndex",
        back_populates="product",
        uselist=False,
        cascade="all, delete-orphan"
    )

    # Stores the artisan/AI-generated hashtags as a JSON-encoded list.
    # Nullable so existing rows (created before this column existed) are
    # completely unaffected — the `tags` property below falls back to the
    # original category-derived tags whenever this is empty, preserving
    # exact prior behavior for old products.
    tags_json = Column(
        Text,
        nullable=True
    )

    # The product's material in English as published by the artisan (e.g.
    # "Natural Clay"). Nullable: products created before this column
    # existed, or whose artisan never named a material, stay NULL — no
    # material is ever invented for them. Exposed publicly as `material`.
    material_text = Column(
        String(200),
        nullable=True
    )

    # Internal search-only facts, JSON-encoded like tags_json:
    # {"origin": "Jaipur, Rajasthan", "features": [...]}. Nullable — older
    # products have none and nothing is invented for them. Deliberately NOT
    # part of ProductResponse: customers never receive it.
    search_metadata_json = Column(
        Text,
        nullable=True
    )

    @property
    def search_metadata(self) -> dict | None:
        """The stored search metadata as a dict, or None (never raises)."""
        if not self.search_metadata_json:
            return None
        try:
            parsed = json.loads(self.search_metadata_json)
        except (TypeError, ValueError):
            return None
        return parsed if isinstance(parsed, dict) else None

    @property
    def b2b(self):
        """
        The B2B listing customers may see, or None. Hidden when inactive,
        and also when its bulk price is above the CURRENT retail price
        (Product.price can be edited after the listing was created) — a
        customer must never be shown a bulk price higher than retail.
        """
        listing = self.b2b_listing
        if listing is None or not listing.is_active:
            return None
        if self.price is not None and listing.bulk_price > self.price:
            return None
        return listing

    @property
    def seller_name(self) -> str:
        if self.seller:
            return self.seller.name
        return "Asha Devi"

    @property
    def seller_location(self) -> str:
        return self.state or "Jaipur, Rajasthan"

    @property
    def image_url(self) -> str:
        if self.media:
            for m in self.media:
                if m.is_primary:
                    return f"/uploads/products/{self.id}/{m.stored_filename}"
            if len(self.media) > 0:
                return f"/uploads/products/{self.id}/{self.media[0].stored_filename}"
        if self.category == "Baskets":
            return "https://images.unsplash.com/photo-1584589167171-541ce45f1eea?w=800&q=80"
        return "https://images.unsplash.com/photo-1610701596007-11502861dcfa?w=800&q=80"

    @property
    def tags(self) -> list:
        if self.tags_json:
            try:
                parsed = json.loads(self.tags_json)
                if isinstance(parsed, list) and parsed:
                    return [str(t) for t in parsed]
            except (TypeError, ValueError):
                pass
        cat = self.category.lower() if self.category else "craft"
        return [f"#{cat}", "#handmade", "#kalasetu"]

    @property
    def material(self) -> str | None:
        """
        The customer-facing material: exactly what the artisan's product
        actually stored, or None. Never guessed from the category — this
        used to return "Terracotta Clay" for every non-basket product
        (including woodcraft), whatever the artisan had said.
        """
        stored = (self.material_text or "").strip()
        return stored or None

    @property
    def made_in(self) -> str:
        """
        The customer-facing "Made in": the artisan's real origin (the
        canonical English/Bhashini value stored in search_metadata, e.g.
        "Shillong, Meghalaya") whenever one exists. Only the origin string
        is exposed — never the rest of the search metadata. Products with
        no stored origin keep the previous behaviour: "<state>, India".
        """
        origin = (self.search_metadata or {}).get("origin")
        if isinstance(origin, str):
            # Tolerate a phrase-style translation ("Made in Shillong, Meghalaya").
            origin = re.sub(r"^\s*made\s+in\s*:?\s*", "", origin, flags=re.IGNORECASE)
            origin = re.sub(r"\s+", " ", origin).strip(" ,.;")
            if origin:
                return origin
        return f"{self.state or 'Rajasthan'}, India"

    @property
    def rating(self) -> float:
        return 4.9

    @property
    def review_count(self) -> int:
        return 18


# ============================================================
# 5. PRODUCT MEDIA
# ============================================================

class ProductMedia(Base):

    __tablename__ = "product_media"

    id = Column(
        Integer,
        primary_key=True,
        index=True
    )

    product_id = Column(
        Integer,
        ForeignKey("products.id"),
        nullable=False,
        index=True
    )

    # Original uploaded filename
    original_filename = Column(
        String(255),
        nullable=False
    )

    # UUID-based stored filename
    stored_filename = Column(
        String(255),
        nullable=False,
        unique=True
    )

    # Path used by the backend/storage system
    file_path = Column(
        String(500),
        nullable=False
    )

    # image / video
    media_type = Column(
        String(20),
        nullable=False
    )

    # image/jpeg, image/png, video/mp4, etc.
    mime_type = Column(
        String(100),
        nullable=False
    )

    # File size in bytes
    file_size = Column(
        Integer,
        nullable=False
    )

    # Order in which media should be displayed
    display_order = Column(
        Integer,
        default=0,
        nullable=False
    )

    # Main product image
    is_primary = Column(
        Boolean,
        default=False,
        nullable=False
    )

    # Reserved for future AI pipeline
    ai_status = Column(
        String(30),
        default="pending",
        nullable=False
    )

    # Future AI-generated/processed media
    processed_file_path = Column(
        String(500),
        nullable=True
    )

    created_at = Column(
        DateTime(timezone=True),
        default=lambda: datetime.now(timezone.utc),
        nullable=False
    )

    product = relationship(
        "Product",
        back_populates="media"
    )


# ============================================================
# 5B. PRODUCT B2B / BULK-SELLING LISTING
# ============================================================

class ProductB2BListing(Base):

    __tablename__ = "product_b2b_listings"

    id = Column(
        Integer,
        primary_key=True,
        index=True
    )

    # UNIQUE: a product has at most one B2B listing.
    product_id = Column(
        Integer,
        ForeignKey("products.id"),
        unique=True,
        nullable=False,
        index=True
    )

    # Deactivation keeps the row (recoverable) instead of deleting it.
    is_active = Column(
        Boolean,
        default=True,
        nullable=False
    )

    # B2B SUPPLY CAPACITY: how many pieces the artisan says they can supply
    # for bulk orders. Deliberately NOT Product.stock (retail inventory) —
    # the two are not linked, and no B2B operation ever changes stock.
    available_qty = Column(
        Integer,
        nullable=False
    )

    min_order_qty = Column(
        Integer,
        nullable=False
    )

    production_days = Column(
        Integer,
        nullable=False
    )

    # Per-piece bulk price, validated server-side against the product's
    # CURRENT Product.price (ceiling) and unit_cost_snapshot (floor).
    bulk_price = Column(
        Numeric(10, 2),
        nullable=False
    )

    # Per-piece cost (material + labour + other) from the Dynamic Pricing
    # Assistant at listing time — the bulk-price floor. NULL = cost unknown
    # (e.g. product priced by an explicitly stated selling price). Internal
    # only: never part of any public/customer response.
    unit_cost_snapshot = Column(
        Numeric(10, 2),
        nullable=True
    )

    created_at = Column(
        DateTime(timezone=True),
        default=lambda: datetime.now(timezone.utc),
        nullable=False
    )

    updated_at = Column(
        DateTime(timezone=True),
        default=lambda: datetime.now(timezone.utc),
        onupdate=lambda: datetime.now(timezone.utc),
        nullable=False
    )

    product = relationship(
        "Product",
        back_populates="b2b_listing"
    )


# ============================================================
# 5C. PRODUCT SEMANTIC-SEARCH INDEX
# ============================================================
# One row per indexed product: the exact text that was embedded and its
# Gemini embedding. Retrieval-only data — never prices, costs, B2B data or
# anything customer-private. Written only by services/search_index_service.py
# and only after a valid embedding was obtained (no placeholder vectors).
# New table: created by create_all(); no existing table is altered.

class ProductSearchIndex(Base):

    __tablename__ = "product_search_index"

    product_id = Column(
        Integer,
        ForeignKey("products.id", ondelete="CASCADE"),
        primary_key=True
    )

    # The exact text the embedding was generated from.
    search_text = Column(
        Text,
        nullable=False
    )

    # JSON-encoded list of `dims` floats (Text like tags_json, so it works
    # on PostgreSQL and SQLite alike; no pgvector).
    embedding_json = Column(
        Text,
        nullable=False
    )

    # Embedding model identifier, e.g. "gemini-embedding-001".
    model = Column(
        String(100),
        nullable=False
    )

    dims = Column(
        Integer,
        nullable=False
    )

    # SHA-256 hex of search_text: unchanged text -> no re-embedding.
    text_hash = Column(
        String(64),
        nullable=False
    )

    updated_at = Column(
        DateTime(timezone=True),
        default=lambda: datetime.now(timezone.utc),
        onupdate=lambda: datetime.now(timezone.utc),
        nullable=False
    )

    product = relationship(
        "Product",
        back_populates="search_index"
    )

    @property
    def embedding(self) -> list | None:
        """The stored vector as a list, or None if missing/corrupt (never raises)."""
        if not self.embedding_json:
            return None
        try:
            parsed = json.loads(self.embedding_json)
        except (TypeError, ValueError):
            return None
        return parsed if isinstance(parsed, list) else None


# ============================================================
# 6. ORDER MODEL
# ============================================================

class Order(Base):

    __tablename__ = "orders"

    id = Column(
        Integer,
        primary_key=True,
        index=True
    )

    user_id = Column(
        Integer,
        ForeignKey("users.id"),
        nullable=False
    )

    product_id = Column(
        Integer,
        ForeignKey("products.id"),
        nullable=False
    )

    quantity = Column(
        Integer,
        nullable=False
    )

    total_price = Column(
        Numeric(10, 2),
        nullable=False
    )

    status = Column(
        String(50),
        default="pending",
        nullable=False
    )

    created_at = Column(
        DateTime(timezone=True),
        default=lambda: datetime.now(timezone.utc),
        nullable=False
    )

    user = relationship(
        "User",
        back_populates="orders"
    )

    product = relationship(
        "Product",
        back_populates="orders"
    )

    @property
    def product_name(self) -> str:
        if self.product:
            return self.product.name
        return "Indigo Glaze Serving Bowl"

    @property
    def artisan_name(self) -> str:
        if self.product and self.product.seller:
            return self.product.seller.name
        return "Asha Devi"

    @property
    def order_code(self) -> str:
        return f"#AX{1040 + (self.id or 1)}"

    @property
    def customer_name(self) -> str | None:
        """Name of the user who placed the order (read-only, for display)."""
        if self.user:
            return self.user.name
        return None