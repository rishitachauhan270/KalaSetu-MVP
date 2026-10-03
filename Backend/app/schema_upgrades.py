# ============================================================
# KALASETU - MINIMAL IN-PLACE SCHEMA UPGRADES
# ============================================================
# This project has no migration framework: tables are created by
# Base.metadata.create_all(), which creates MISSING TABLES but never adds
# columns to a table that already exists. Each entry below adds one
# nullable column to an existing table if (and only if) it is missing.
#
#   - idempotent: safe on every startup, and on fresh databases (where
#     create_all already created the column, so nothing happens);
#   - additive only: ADD COLUMN ... NULL — no existing row, value, index
#     or table is modified or dropped;
#   - portable: plain ALTER TABLE ADD COLUMN works on PostgreSQL and
#     SQLite alike.
#
# Applied automatically at application startup (main.py lifespan), right
# after create_all(). To apply: restart the backend.
# ============================================================

from sqlalchemy import inspect, text
from sqlalchemy.engine import Engine

# (table, column, SQL column type) — nullable columns only.
_ADDED_COLUMNS = [
    ("products", "material_text", "VARCHAR(200)"),
    ("products", "search_metadata_json", "TEXT"),
]


def apply_schema_upgrades(engine: Engine) -> list[str]:
    """Adds each missing column; returns "table.column" for every column added."""
    added: list[str] = []
    inspector = inspect(engine)
    existing_tables = set(inspector.get_table_names())

    for table, column, sql_type in _ADDED_COLUMNS:
        if table not in existing_tables:
            continue  # create_all() creates the whole table, with the column
        columns = {c["name"] for c in inspector.get_columns(table)}
        if column in columns:
            continue
        with engine.begin() as connection:
            connection.execute(text(f"ALTER TABLE {table} ADD COLUMN {column} {sql_type} NULL"))
        added.append(f"{table}.{column}")
        print(f"[KalaSetu DB] Schema upgrade: added nullable column {table}.{column}")

    return added
