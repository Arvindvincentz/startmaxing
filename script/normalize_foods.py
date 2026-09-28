import sqlite3
import os

db_path = "train_libre_base_foods.db"

if not os.path.exists(db_path):
    print(f"❌ {db_path} nicht gefunden.")
    exit()

print(f"🔧 Normalisiere {db_path}...")
conn = sqlite3.connect(db_path)
cursor = conn.cursor()

# 1. Rename columns (mapping: old -> new)
# Drift expects: calories, protein, carbs, fat, sugar, fiber, salt, category
column_map = {
    "calories_100g": "calories",
    "protein_100g": "protein",
    "carbs_100g": "carbs",
    "fat_100g": "fat",
    "sugar_100g": "sugar",
    "fiber_100g": "fiber",
    "salt_100g": "salt",
    "category_key": "category"  # Important.
}

# Each rename is issued as a fully literal statement: SQLite does not support
# bound parameters for identifiers, so no SQL text is ever built by
# interpolation.
try:
    # Check which columns exist
    cursor.execute("PRAGMA table_info(products)")
    existing_cols = [row[1] for row in cursor.fetchall()]

    for old_col, new_col in column_map.items():
        if old_col not in existing_cols:
            if new_col in existing_cols:
                print(f"  - {new_col} existiert bereits.")
            else:
                print(f"  ⚠️ Spalte {old_col} nicht gefunden (übersprungen).")
            continue

        print(f"  - Benenne um: {old_col} -> {new_col}")
        if old_col == "calories_100g":
            cursor.execute("ALTER TABLE products RENAME COLUMN calories_100g TO calories")
        elif old_col == "protein_100g":
            cursor.execute("ALTER TABLE products RENAME COLUMN protein_100g TO protein")
        elif old_col == "carbs_100g":
            cursor.execute("ALTER TABLE products RENAME COLUMN carbs_100g TO carbs")
        elif old_col == "fat_100g":
            cursor.execute("ALTER TABLE products RENAME COLUMN fat_100g TO fat")
        elif old_col == "sugar_100g":
            cursor.execute("ALTER TABLE products RENAME COLUMN sugar_100g TO sugar")
        elif old_col == "fiber_100g":
            cursor.execute("ALTER TABLE products RENAME COLUMN fiber_100g TO fiber")
        elif old_col == "salt_100g":
            cursor.execute("ALTER TABLE products RENAME COLUMN salt_100g TO salt")
        elif old_col == "category_key":
            cursor.execute("ALTER TABLE products RENAME COLUMN category_key TO category")

    # 2. Update the version so the app detects the change.
    cursor.execute('CREATE TABLE IF NOT EXISTS metadata (key TEXT PRIMARY KEY, value TEXT)')
    # Use a future date.
    cursor.execute("INSERT OR REPLACE INTO metadata (key, value) VALUES ('version', '202512312359')")

    conn.commit()
    print("✅ Datenbank erfolgreich angepasst!")

except Exception as e:
    print(f"❌ Fehler: {e}")
finally:
    conn.close()
