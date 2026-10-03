# ============================================================
# KALASETU - ONE-OFF SEMANTIC-SEARCH BACKFILL
# ============================================================
# Builds/refreshes the ProductSearchIndex row of every existing product.
# Safe to run repeatedly: products whose search text is unchanged (and
# whose stored embedding is valid) are skipped without a Gemini call.
#
# Writes ONLY product_search_index rows. Never deletes products, never
# changes price, stock, B2B listings, media or images. One failed product
# does not stop the others.
#
# Run (from Backend/, or /app inside the backend container):
#     python scripts/reindex_search.py            # index what needs it
#     python scripts/reindex_search.py --dry-run  # report only, no API calls
# Exit code 1 if any product failed.
# ============================================================

import argparse
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from dotenv import load_dotenv  # noqa: E402

load_dotenv()

from app.database import Base, SessionLocal, engine  # noqa: E402
from app.models import Product  # noqa: E402
from app.schema_upgrades import apply_schema_upgrades  # noqa: E402
from app.services import search_index_service as sis  # noqa: E402


def run(db, embed=sis.embed_texts, dry_run: bool = False) -> sis.IndexReport:
    products = db.query(Product).order_by(Product.id).all()
    if dry_run:
        report = sis.IndexReport()
        for product in products:
            text_hash = sis.hash_search_text(sis.build_search_text(product))
            (report.skipped if sis.is_current(product.search_index, text_hash) else report.indexed).append(product.id)
        return report
    return sis.index_products(db, products, embed=embed)


def main() -> int:
    parser = argparse.ArgumentParser(description="Backfill the product semantic-search index.")
    parser.add_argument("--dry-run", action="store_true", help="report what would be indexed; no Gemini calls")
    args = parser.parse_args()

    # Same idempotent steps as application startup: creates the index table
    # if missing; never alters or drops existing data.
    Base.metadata.create_all(bind=engine)
    apply_schema_upgrades(engine)

    db = SessionLocal()
    try:
        total = db.query(Product).count()
        report = run(db, dry_run=args.dry_run)
    finally:
        db.close()

    verb = "would index" if args.dry_run else "indexed"
    print(f"[reindex_search] model={sis.EMBEDDING_MODEL} dims={sis.EMBEDDING_DIMS} products={total}")
    print(f"[reindex_search] {verb}={len(report.indexed)} skipped={len(report.skipped)} "
          f"failed={len(report.failed)}")
    for product_id, reason in report.failed:
        print(f"[reindex_search]   product {product_id} failed: {reason}")
    return 1 if report.failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
