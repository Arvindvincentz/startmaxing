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


def main() -> int:
    build_path = os.environ["BUILD_REPORT_PATH"]
    diff_path = os.environ["DIFF_REPORT_PATH"]
    out_path = safe_output_path(os.environ["RELEASE_NOTES_PATH"])

    build = json.loads(Path(build_path).read_text(encoding="utf-8"))

    diff = {}
    if os.path.exists(diff_path):
        diff = json.loads(Path(diff_path).read_text(encoding="utf-8"))

    bmeta = build.get("build", {})
    bsum = build.get("summary", {})
    dsum = diff.get("summary", {}) if isinstance(diff, dict) else {}

    lines = [
        "# Wger Catalog Data Refresh",
        "",
        f"- Version: `{bmeta.get('db_version', 'n/a')}`",
        f"- Generated at: `{bmeta.get('generated_at', 'n/a')}`",
        f"- Imported exercises: `{bsum.get('imported_count', 'n/a')}`",
        f"- Rejected exercises: `{bsum.get('rejected_count', 'n/a')}`",
    ]

    if diff.get("skipped"):
        lines.append("- Diff: skipped (published reference DB missing)")
    elif dsum:
        dex = diff.get("examples", {}) if isinstance(diff, dict) else {}
        lines.append(f"- Diff removed IDs: `{dsum.get('removed_count', 'n/a')}`")
        lines.append(
            "- Diff fail-on-removed threshold: "
            f"`{dsum.get('fail_on_removed_threshold', 'n/a')}`"
        )
        lines.append(
            "- Diff removed threshold exceeded: "
            f"`{dsum.get('removed_threshold_exceeded', 'n/a')}`"
        )
        lines.append(
            "- Diff removed ID examples: "
            f"`{', '.join(dex.get('removed_ids', [])) if dex.get('removed_ids') else 'none'}`"
        )
        lines.append(f"- Diff added IDs: `{dsum.get('added_count', 'n/a')}`")
    else:
        lines.append("- Diff summary unavailable")

    lines.append("")
    lines.append("This is a data-artifact release channel used by app-side catalog refresh.")

    Path(out_path).write_text("\n".join(lines) + "\n", encoding="utf-8")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
