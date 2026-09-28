#!/usr/bin/env python3
import argparse
import json
import os
import sqlite3
import sys
from pathlib import Path
from typing import Any, Dict, List

REQUIRED_TABLES = ("products", "metadata")
REQUIRED_PRODUCT_COLUMNS = (
    "barcode",
    "name",
    "brand",
    "calories",
    "protein",
    "carbs",
    "fat",
    "sugar",
    "fiber",
    "salt",
)
COMPARE_FIELDS = REQUIRED_PRODUCT_COLUMNS[1:]


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Compare two generated Hypertrack OFF SQLite catalogs by barcode."
    )
    parser.add_argument("--old", required=True, help="Path to previous OFF DB")
    parser.add_argument("--new", required=True, help="Path to new OFF DB")
    parser.add_argument(
        "--json-out", help="Optional path to machine-readable JSON diff"
    )
    parser.add_argument(
        "--examples",
        type=int,
        default=20,
        help="Example sample count for removed/added/changed barcode lists (default: 20)",
    )
    parser.add_argument(
        "--row-drop-warn-percent",
        type=float,
        default=10.0,
        help="Warn when total row count drop is at least this percent (default: 10)",
    )
    parser.add_argument(
        "--row-drop-severe-percent",
        type=float,
        default=35.0,
        help="Severe when total row count drop is at least this percent (default: 35)",
    )
    parser.add_argument(
        "--fail-on-breaking",
        action="store_true",
        help="Exit non-zero when severe or disallowed breaking changes are detected",
    )
    parser.add_argument(
        "--fail-on-removed-threshold",
        type=int,
        default=100,
        help="Maximum allowed removed product count before the diff is treated as breaking when --fail-on-breaking is enabled (default: 100)",
    )
    return parser.parse_args()


def require_file(path: str) -> None:
    if not os.path.exists(path):
        raise FileNotFoundError(f"Database not found: {path}")


def ensure_schema(conn: sqlite3.Connection, alias: str, db_path: str) -> None:
    # Attached-database aliases are fixed ("olddb"/"newdb"); each gets its own
    # literal statement so no SQL text is ever assembled at runtime.
    if alias == "olddb":
        table_rows = conn.execute(
            "SELECT name FROM olddb.sqlite_master WHERE type='table'"
        ).fetchall()
        pragma_rows = conn.execute("PRAGMA olddb.table_info(products)").fetchall()
    elif alias == "newdb":
        table_rows = conn.execute(
            "SELECT name FROM newdb.sqlite_master WHERE type='table'"
        ).fetchall()
        pragma_rows = conn.execute("PRAGMA newdb.table_info(products)").fetchall()
    else:
        raise ValueError(f"Unknown database alias: {alias}")
    tables = {row[0] for row in table_rows}

    missing_tables = [table for table in REQUIRED_TABLES if table not in tables]
    if missing_tables:
        raise ValueError(f"Missing tables in {db_path}: {', '.join(missing_tables)}")

    columns = {row[1] for row in pragma_rows}
    missing_columns = [col for col in REQUIRED_PRODUCT_COLUMNS if col not in columns]
    if missing_columns:
        raise ValueError(
            f"Missing required product columns in {db_path}: {', '.join(missing_columns)}"
        )


def read_version(conn: sqlite3.Connection, alias: str) -> str:
    if alias == "olddb":
        row = conn.execute(
            "SELECT value FROM olddb.metadata WHERE key = 'version' LIMIT 1"
        ).fetchone()
    elif alias == "newdb":
        row = conn.execute(
            "SELECT value FROM newdb.metadata WHERE key = 'version' LIMIT 1"
        ).fetchone()
    else:
        raise ValueError(f"Unknown database alias: {alias}")
    if not row:
        return ""
    return (row[0] or "").strip()


def safe_output_path(raw: str) -> str:
    # Restrict outputs to the current working directory tree: reject escapes
    # via .., absolute paths elsewhere, and directories.
    base = os.path.abspath(os.getcwd())
    path = os.path.abspath(os.path.join(base, os.path.expanduser(raw)))
    if os.path.commonpath([base, path]) != base:
        raise ValueError(f"Output path escapes the allowed directory: {raw}")
    if os.path.isdir(path):
        raise ValueError(f"Output path is a directory: {path}")
    return path


# Per-field change counts: literal SQL per COMPARE_FIELDS entry, so no query
# text is assembled at runtime.
FIELD_CHANGE_COUNT_QUERIES = {
    "name": lambda c: c.execute(
        "SELECT COUNT(*) FROM olddb.products o JOIN newdb.products n ON n.barcode = o.barcode "
        "WHERE COALESCE(CAST(o.name AS TEXT), '') != COALESCE(CAST(n.name AS TEXT), '')"
    ).fetchone()[0],
    "brand": lambda c: c.execute(
        "SELECT COUNT(*) FROM olddb.products o JOIN newdb.products n ON n.barcode = o.barcode "
        "WHERE COALESCE(CAST(o.brand AS TEXT), '') != COALESCE(CAST(n.brand AS TEXT), '')"
    ).fetchone()[0],
    "calories": lambda c: c.execute(
        "SELECT COUNT(*) FROM olddb.products o JOIN newdb.products n ON n.barcode = o.barcode "
        "WHERE COALESCE(CAST(o.calories AS TEXT), '') != COALESCE(CAST(n.calories AS TEXT), '')"
    ).fetchone()[0],
    "protein": lambda c: c.execute(
        "SELECT COUNT(*) FROM olddb.products o JOIN newdb.products n ON n.barcode = o.barcode "
        "WHERE COALESCE(CAST(o.protein AS TEXT), '') != COALESCE(CAST(n.protein AS TEXT), '')"
    ).fetchone()[0],
    "carbs": lambda c: c.execute(
        "SELECT COUNT(*) FROM olddb.products o JOIN newdb.products n ON n.barcode = o.barcode "
        "WHERE COALESCE(CAST(o.carbs AS TEXT), '') != COALESCE(CAST(n.carbs AS TEXT), '')"
    ).fetchone()[0],
    "fat": lambda c: c.execute(
        "SELECT COUNT(*) FROM olddb.products o JOIN newdb.products n ON n.barcode = o.barcode "
        "WHERE COALESCE(CAST(o.fat AS TEXT), '') != COALESCE(CAST(n.fat AS TEXT), '')"
    ).fetchone()[0],
    "sugar": lambda c: c.execute(
        "SELECT COUNT(*) FROM olddb.products o JOIN newdb.products n ON n.barcode = o.barcode "
        "WHERE COALESCE(CAST(o.sugar AS TEXT), '') != COALESCE(CAST(n.sugar AS TEXT), '')"
    ).fetchone()[0],
    "fiber": lambda c: c.execute(
        "SELECT COUNT(*) FROM olddb.products o JOIN newdb.products n ON n.barcode = o.barcode "
        "WHERE COALESCE(CAST(o.fiber AS TEXT), '') != COALESCE(CAST(n.fiber AS TEXT), '')"
    ).fetchone()[0],
    "salt": lambda c: c.execute(
        "SELECT COUNT(*) FROM olddb.products o JOIN newdb.products n ON n.barcode = o.barcode "
        "WHERE COALESCE(CAST(o.salt AS TEXT), '') != COALESCE(CAST(n.salt AS TEXT), '')"
    ).fetchone()[0],
}


def compare_catalogs(
    old_path: str, new_path: str, args: argparse.Namespace
) -> Dict[str, Any]:
    conn = sqlite3.connect(":memory:")
    try:
        conn.execute("ATTACH DATABASE ? AS olddb", (old_path,))
        conn.execute("ATTACH DATABASE ? AS newdb", (new_path,))

        ensure_schema(conn, "olddb", old_path)
        ensure_schema(conn, "newdb", new_path)

        old_version = read_version(conn, "olddb")
        new_version = read_version(conn, "newdb")

        old_count = conn.execute(
            "SELECT COUNT(*) FROM olddb.products"
        ).fetchone()[0]
        new_count = conn.execute(
            "SELECT COUNT(*) FROM newdb.products"
        ).fetchone()[0]

        removed_count = conn.execute(
            """
            SELECT COUNT(*)
            FROM olddb.products o
            LEFT JOIN newdb.products n ON n.barcode = o.barcode
            WHERE n.barcode IS NULL
            """
        ).fetchone()[0]
        added_count = conn.execute(
            """
            SELECT COUNT(*)
            FROM newdb.products n
            LEFT JOIN olddb.products o ON o.barcode = n.barcode
            WHERE o.barcode IS NULL
            """
        ).fetchone()[0]

        changed_count = conn.execute(
            """
            SELECT COUNT(*)
            FROM olddb.products o
            JOIN newdb.products n ON n.barcode = o.barcode
            WHERE
              COALESCE(o.name, '') != COALESCE(n.name, '') OR
              COALESCE(o.brand, '') != COALESCE(n.brand, '') OR
              COALESCE(CAST(o.calories AS TEXT), '') != COALESCE(CAST(n.calories AS TEXT), '') OR
              COALESCE(CAST(o.protein AS TEXT), '') != COALESCE(CAST(n.protein AS TEXT), '') OR
              COALESCE(CAST(o.carbs AS TEXT), '') != COALESCE(CAST(n.carbs AS TEXT), '') OR
              COALESCE(CAST(o.fat AS TEXT), '') != COALESCE(CAST(n.fat AS TEXT), '') OR
              COALESCE(CAST(o.sugar AS TEXT), '') != COALESCE(CAST(n.sugar AS TEXT), '') OR
              COALESCE(CAST(o.fiber AS TEXT), '') != COALESCE(CAST(n.fiber AS TEXT), '') OR
              COALESCE(CAST(o.salt AS TEXT), '') != COALESCE(CAST(n.salt AS TEXT), '')
            """
        ).fetchone()[0]

        field_change_counts = {
            field: query(conn) for field, query in FIELD_CHANGE_COUNT_QUERIES.items()
        }
        field_change_counts = {
            key: value for key, value in field_change_counts.items() if value > 0
        }

        removed_samples = [
            str(row[0])
            for row in conn.execute(
                """
                SELECT o.barcode
                FROM olddb.products o
                LEFT JOIN newdb.products n ON n.barcode = o.barcode
                WHERE n.barcode IS NULL
                ORDER BY o.barcode
                LIMIT ?
                """,
                (args.examples,),
            )
            if row and row[0] is not None
        ]
        added_samples = [
            str(row[0])
            for row in conn.execute(
                """
                SELECT n.barcode
                FROM newdb.products n
                LEFT JOIN olddb.products o ON o.barcode = n.barcode
                WHERE o.barcode IS NULL
                ORDER BY n.barcode
                LIMIT ?
                """,
                (args.examples,),
            )
            if row and row[0] is not None
        ]
        changed_samples = [
            str(row[0])
            for row in conn.execute(
                """
            SELECT o.barcode
            FROM olddb.products o
            JOIN newdb.products n ON n.barcode = o.barcode
            WHERE
              COALESCE(o.name, '') != COALESCE(n.name, '') OR
              COALESCE(o.brand, '') != COALESCE(n.brand, '') OR
              COALESCE(CAST(o.calories AS TEXT), '') != COALESCE(CAST(n.calories AS TEXT), '') OR
              COALESCE(CAST(o.protein AS TEXT), '') != COALESCE(CAST(n.protein AS TEXT), '') OR
              COALESCE(CAST(o.carbs AS TEXT), '') != COALESCE(CAST(n.carbs AS TEXT), '') OR
              COALESCE(CAST(o.fat AS TEXT), '') != COALESCE(CAST(n.fat AS TEXT), '') OR
              COALESCE(CAST(o.sugar AS TEXT), '') != COALESCE(CAST(n.sugar AS TEXT), '') OR
              COALESCE(CAST(o.fiber AS TEXT), '') != COALESCE(CAST(n.fiber AS TEXT), '') OR
              COALESCE(CAST(o.salt AS TEXT), '') != COALESCE(CAST(n.salt AS TEXT), '')
                ORDER BY o.barcode
                LIMIT ?
                """,
                (args.examples,),
            )
            if row and row[0] is not None
        ]

        row_drop_percent = 0.0
        if old_count > 0 and new_count < old_count:
            row_drop_percent = ((old_count - new_count) / old_count) * 100.0

        warnings: List[Dict[str, Any]] = []

        if removed_count > 0:
            warnings.append(
                {
                    "code": "REMOVED_BARCODES",
                    "severity": "warning",
                    "value": removed_count,
                    "message": f"Products removed: {removed_count}",
                }
            )

        if removed_count > args.fail_on_removed_threshold:
            warnings.append(
                {
                    "code": "REMOVED_BARCODES_THRESHOLD_EXCEEDED",
                    "severity": "severe" if args.fail_on_breaking else "warning",
                    "value": removed_count,
                    "message": (
                        "Removed product count exceeds allowed breaking threshold "
                        f"({removed_count} > {args.fail_on_removed_threshold})"
                    ),
                }
            )

        if row_drop_percent >= args.row_drop_warn_percent:
            severity = (
                "severe"
                if row_drop_percent >= args.row_drop_severe_percent
                else "warning"
            )
            warnings.append(
                {
                    "code": "ROW_COUNT_DROP",
                    "severity": severity,
                    "value": row_drop_percent,
                    "message": (
                        f"Row count dropped by {row_drop_percent:.2f}% "
                        f"({old_count} -> {new_count})"
                    ),
                }
            )

        severe_warning_count = len([w for w in warnings if w["severity"] == "severe"])
        breaking = severe_warning_count > 0

        report: Dict[str, Any] = {
            "old": {
                "path": old_path,
                "version": old_version,
                "product_count": old_count,
            },
            "new": {
                "path": new_path,
                "version": new_version,
                "product_count": new_count,
            },
            "summary": {
                "removed_count": removed_count,
                "added_count": added_count,
                "changed_count": changed_count,
                "old_product_count": old_count,
                "new_product_count": new_count,
                "count_delta": new_count - old_count,
                "row_drop_percent": row_drop_percent,
                "severe_warning_count": severe_warning_count,
                "fail_on_removed_threshold": args.fail_on_removed_threshold,
            },
            "changed_field_counts": field_change_counts,
            "samples": {
                "removed_barcodes": removed_samples,
                "added_barcodes": added_samples,
                "changed_barcodes": changed_samples,
            },
            "warnings": warnings,
            "breaking": breaking,
        }

        return report
    finally:
        conn.close()


def print_report(report: Dict[str, Any], args: argparse.Namespace) -> None:
    old = report["old"]
    new = report["new"]
    summary = report["summary"]

    print("OFF catalog diff summary")
    print(
        f"- old version={old.get('version') or 'n/a'} rows={old.get('product_count', 0)}"
    )
    print(
        f"- new version={new.get('version') or 'n/a'} rows={new.get('product_count', 0)}"
    )
    print(
        f"- removed={summary['removed_count']} added={summary['added_count']} "
        f"changed={summary['changed_count']}"
    )

    if summary.get("row_drop_percent", 0) > 0:
        print(f"- row drop: {summary['row_drop_percent']:.2f}%")

    warnings = report.get("warnings", [])
    if warnings:
        print("- warnings:")
        for warning in warnings[: args.examples]:
            print(
                f"  - [{warning['severity']}] {warning['code']}: {warning['message']}"
            )


def main() -> int:
    args = parse_args()

    try:
        require_file(args.old)
        require_file(args.new)
        report = compare_catalogs(args.old, args.new, args)
        print_report(report, args)

        if args.json_out:
            out_path = safe_output_path(args.json_out)
            out_dir = os.path.dirname(out_path)
            if out_dir:
                os.makedirs(out_dir, exist_ok=True)
            Path(out_path).write_text(
                json.dumps(report, indent=2, ensure_ascii=False), encoding="utf-8"
            )

        if args.fail_on_breaking and report.get("breaking"):
            print(
                "Breaking changes detected with --fail-on-breaking enabled.",
                file=sys.stderr,
            )
            return 1

        return 0
    except Exception as exc:
        print(f"OFF catalog diff failed: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
