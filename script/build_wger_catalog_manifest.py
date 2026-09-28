import hashlib
import json
import math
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


def sha256_file(path: str) -> str:
    # Reject any explicit .. traversal in the raw path before touching disk.
    if ".." in Path(os.path.expanduser(path)).parts:
        raise ValueError(f"Path must not contain '..': {path}")
    h = hashlib.sha256()
    with Path(os.path.abspath(os.path.expanduser(path))).open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def main() -> int:
    build_path = os.environ["BUILD_REPORT_PATH"]
    diff_path = os.environ["DIFF_REPORT_PATH"]
    manifest_path = safe_output_path(os.environ["MANIFEST_PATH"])
    release_base = os.environ["RELEASE_DOWNLOAD_BASE"]

    build_report = json.loads(Path(build_path).read_text(encoding="utf-8"))

    diff_report = {}
    if os.path.exists(diff_path):
        diff_report = json.loads(Path(diff_path).read_text(encoding="utf-8"))

    build = build_report.get("build", {})
    summary = build_report.get("summary", {})

    db_file = os.path.basename(os.environ["GENERATED_DB_PATH"])
    build_report_file = os.path.basename(build_path)
    diff_report_file = os.path.basename(diff_path)

    db_sha256 = sha256_file(os.environ["GENERATED_DB_PATH"])
    build_report_sha256 = sha256_file(build_path)
    diff_report_sha256 = sha256_file(diff_path) if os.path.exists(diff_path) else None

    imported_count = int(summary.get("imported_count", 0) or 0)
    min_exercise_count = max(50, math.floor(imported_count * 0.85))

    manifest = {
        "source_id": "wger_catalog",
        "channel": os.environ.get("RELEASE_CHANNEL", "stable"),
        "release_tag": os.environ.get("RELEASE_TAG", ""),
        "release_page_url": os.environ.get("RELEASE_PAGE_URL", ""),
        "asset_base_url": release_base,
        "version": build.get("db_version", ""),
        "generated_at": build.get("generated_at"),
        "db_file": db_file,
        "db_url": f"{release_base}{db_file}",
        "db_sha256": db_sha256,
        "build_report_file": build_report_file,
        "build_report_url": f"{release_base}{build_report_file}",
        "build_report_sha256": build_report_sha256,
        "diff_report_file": diff_report_file,
        "diff_report_url": f"{release_base}{diff_report_file}",
        "diff_report_sha256": diff_report_sha256,
        "expected_exercise_count": imported_count,
        "min_exercise_count": int(min_exercise_count),
        "safety": {
            "diff_skipped": bool(diff_report.get("skipped", False)),
            "diff_removed_count": diff_report.get("summary", {}).get("removed_count"),
            "diff_added_count": diff_report.get("summary", {}).get("added_count"),
        },
    }

    Path(manifest_path).write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf-8"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
