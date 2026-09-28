import sqlite3
import os
import sys

# List of files to check by default.
default_files = ["train_libre_base_foods.db", "train_libre_training.db"]

# Per-table row-count queries. Each entry is a fully literal SQL string inside
# its own handler, so no query text is ever assembled at runtime. Tables
# outside this map (schema drift, foreign DBs) are reported as skipped.
COUNT_QUERIES = {
    "products": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM products").fetchone()[0],
    "metadata": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM metadata").fetchone()[0],
    "profiles": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM profiles").fetchone()[0],
    "app_settings": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM app_settings").fetchone()[0],
    "exercises": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM exercises").fetchone()[0],
    "muscles": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM muscles").fetchone()[0],
    "muscle_translations": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM muscle_translations").fetchone()[0],
    "equipment": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM equipment").fetchone()[0],
    "equipment_translations": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM equipment_translations").fetchone()[0],
    "exercise_muscles": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM exercise_muscles").fetchone()[0],
    "exercise_equipment": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM exercise_equipment").fetchone()[0],
    "exercise_tags": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM exercise_tags").fetchone()[0],
    "catalog_languages": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM catalog_languages").fetchone()[0],
    "exercise_aliases": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM exercise_aliases").fetchone()[0],
    "exercise_translations": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM exercise_translations").fetchone()[0],
    "routines": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM routines").fetchone()[0],
    "routine_exercises": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM routine_exercises").fetchone()[0],
    "routine_set_templates": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM routine_set_templates").fetchone()[0],
    "workout_logs": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM workout_logs").fetchone()[0],
    "set_logs": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM set_logs").fetchone()[0],
    "cardio_activities": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM cardio_activities").fetchone()[0],
    "cardio_samples": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM cardio_samples").fetchone()[0],
    "off_products_archive": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM off_products_archive").fetchone()[0],
    "meal_entries": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM meal_entries").fetchone()[0],
    "nutrition_logs": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM nutrition_logs").fetchone()[0],
    "supplements": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM supplements").fetchone()[0],
    "supplement_logs": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM supplement_logs").fetchone()[0],
    "fluid_logs": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM fluid_logs").fetchone()[0],
    "measurements": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM measurements").fetchone()[0],
    "posts": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM posts").fetchone()[0],
    "social_interactions": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM social_interactions").fetchone()[0],
    "meals": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM meals").fetchone()[0],
    "meal_items": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM meal_items").fetchone()[0],
    "food_categories": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM food_categories").fetchone()[0],
    "favorites": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM favorites").fetchone()[0],
    "daily_goals_history": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM daily_goals_history").fetchone()[0],
    "supplement_settings_history": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM supplement_settings_history").fetchone()[0],
    "health_step_segments": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM health_step_segments").fetchone()[0],
    "workout_exercise_logs": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM workout_exercise_logs").fetchone()[0],
    "user_food_overrides": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM user_food_overrides").fetchone()[0],
    "user_food_override_translations": lambda c: c.execute("SELECT COUNT(*) AS cnt FROM user_food_override_translations").fetchone()[0],
}

def inspect_db(db_path):
    print(f"\n{'='*60}")
    print(f"🔍 INSPEKTION: {db_path}")
    print(f"{'='*60}")

    if not os.path.exists(db_path):
        print(f"❌ Datei existiert nicht: {db_path}")
        return

    conn = None
    try:
        conn = sqlite3.connect(db_path)
        # Show column names instead of only indexes (optional, but helpful).
        conn.row_factory = sqlite3.Row
        cursor = conn.cursor()

        # 1. List all tables except internal SQLite tables.
        cursor.execute("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%';")
        tables = cursor.fetchall()

        if not tables:
            print("⚠️  LEER: Keine Tabellen gefunden!")
            conn.close()
            return

        print(f"📂 Gefundene Tabellen: {[t['name'] for t in tables]}\n")

        # 2. Analyze each table in detail.
        for table in tables:
            table_name = table['name']
            print(f"--- Tabelle: [{table_name}] ---")

            # A) Fetch the column structure. pragma_table_info is a
            # table-valued function, so the identifier is a bound parameter.
            cursor.execute("SELECT name, type FROM pragma_table_info(?)", (table_name,))
            columns = cursor.fetchall()
            print(f"  🛠  Spalten ({len(columns)}):")
            for col in columns:
                print(f"      - {col[0]} ({col[1]})")

            # B) Count the rows via the literal query handlers above.
            count_query = COUNT_QUERIES.get(table_name)
            if count_query is None:
                print("  📊 Einträge: (übersprungen – Tabelle nicht im Schema-Verzeichnis)")
            else:
                try:
                    print(f"  📊 Einträge: {count_query(cursor)}")
                except Exception as e:
                    print(f"  ❌ Fehler beim Lesen: {e}")

            print("") # Blank line separator

    except Exception as e:
        print(f"🔥 KRITISCHER FEHLER: {e}")
    finally:
        if conn:
            conn.close()

if __name__ == "__main__":
    # When arguments are passed (for example: python check_database.py my_file.db).
    if len(sys.argv) > 1:
        for f in sys.argv[1:]:
            inspect_db(f)
    else:
        # Otherwise check all known DBs in the folder.
        print("Keine Datei angegeben, prüfe Standard-Dateien...")
        for f in default_files:
            inspect_db(f)
