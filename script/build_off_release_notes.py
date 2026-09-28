#!/usr/bin/env python3
import json
import os
from pathlib import Path


def safe_output_path(raw: str) -> str:
    base = os.path.abspath(os.getcwd())
    out_path = os.path.abspath(os.path.join(base, os.path.expanduser(raw)))
    if os.path.commonpath([base, out_path]) != base:
        raise ValueError(f"Output path escapes working directory: {raw}")
    if os.path.isdir(out_path):
        raise ValueError(f"Output path is a directory: {raw}")
    return out_path


def load_json(path: str):
    return json.loads(Path(path).read_text(encoding="utf-8"))


def main() -> int:
    build_path = os.environ["BUILD_REPORT_PATH"]
    diff_path = os.environ["DIFF_REPORT_PATH"]
    out_path = safe_output_path(os.environ["RELEASE_NOTES_PATH"])
    country_code = os.environ.get("COUNTRY_CODE", "").strip().lower()

    build = load_json(build_path)
    diff = load_json(diff_path) if os.path.exists(diff_path) else {}

    bmeta = build.get("build", {})
    bsum = build.get("summary", {})
    dsum = diff.get("summary", {}) if isinstance(diff, dict) else {}

    lines = [
        f"# OFF Food Catalog Refresh ({country_code.upper()})",
        "",
        f"- Version: `{bmeta.get('db_version', 'n/a')}`",
        f"- Generated at: `{bmeta.get('generated_at', 'n/a')}`",
        f"- Country code: `{country_code}`",
        f"- Country filter tags: `{', '.join(bmeta.get('country_tags', []))}`",
        f"- Imported products: `{bsum.get('imported_count', 'n/a')}`",
        f"- Rejected rows: `{bsum.get('rejected_count', 'n/a')}`",
        f"- Duplicate barcodes skipped: `{bsum.get('duplicate_barcode_skipped', 'n/a')}`",
    ]

    if diff.get("skipped"):
        lines.append("- Diff: skipped (published reference DB missing)")
    elif dsum:
        lines.append(f"- Diff removed barcodes: `{dsum.get('removed_count', 'n/a')}`")
        lines.append(f"- Diff added barcodes: `{dsum.get('added_count', 'n/a')}`")
        lines.append(f"- Diff changed barcodes: `{dsum.get('changed_count', 'n/a')}`")
    else:
        lines.append("- Diff summary unavailable")

    lines.append("")
    lines.append(
        "This is a data-artifact release channel used by app-side Open Food Facts catalog refresh."
    )

    out_dir = os.path.dirname(out_path)
    if out_dir:
        os.makedirs(out_dir, exist_ok=True)

    Path(out_path).write_text("\n".join(lines) + "\n", encoding="utf-8")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
