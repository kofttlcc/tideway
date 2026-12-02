#!/usr/bin/env python3
"""Prepare Go module files for online CI builds when Vendor/go-modules/ is absent.

Strips ONLY local offline `=> ../Vendor/go-modules/...` and `=> ../../Vendor/go-modules/...`
replace directives from `NativeCoreWorker/go.mod` and `dependencies/*/go.mod`, while
strictly preserving all 7 in-repo patched `dependencies/*` replaces and all Go protocol
build tags.

Intended to run inside ephemeral CI runners (e.g., GitHub Actions macOS) so the
committed `go.mod` files remain 100% compatible with local offline macOS builds.
"""
from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
VENDOR_REPLACE_RE = re.compile(r"^\s*\S+\s+=>\s+(?:\.\./)+Vendor/go-modules/\S+\s*$")
SINGLE_LINE_VENDOR_REPLACE_RE = re.compile(r"^\s*replace\s+\S+\s+=>\s+(?:\.\./)+Vendor/go-modules/\S+\s*$")
EMPTY_REPLACE_BLOCK_RE = re.compile(r"\n?replace\s*\(\s*\)\n?", re.MULTILINE)


def target_go_mod_files() -> list[Path]:
    files: list[Path] = []
    worker_mod = ROOT / "NativeCoreWorker/go.mod"
    if worker_mod.is_file():
        files.append(worker_mod)
    deps_dir = ROOT / "dependencies"
    if deps_dir.is_dir():
        for mod_file in sorted(deps_dir.glob("*/go.mod")):
            if mod_file.is_file():
                files.append(mod_file)
    return files


def strip_vendor_replaces(text: str) -> tuple[str, int, int]:
    """Return (new_text, stripped_vendor_count, retained_replace_count)."""
    out_lines: list[str] = []
    stripped = 0
    retained = 0
    in_replace_block = False

    for line in text.splitlines(keepends=True):
        stripped_line = line.strip()
        if SINGLE_LINE_VENDOR_REPLACE_RE.match(stripped_line):
            stripped += 1
            continue
        if stripped_line.startswith("replace ("):
            in_replace_block = True
            out_lines.append(line)
            continue
        if in_replace_block:
            if stripped_line == ")":
                in_replace_block = False
                out_lines.append(line)
                continue
            if VENDOR_REPLACE_RE.match(stripped_line):
                stripped += 1
                continue
            if "=>" in stripped_line:
                retained += 1
            out_lines.append(line)
            continue
        if stripped_line.startswith("replace ") and "=>" in stripped_line:
            retained += 1
        out_lines.append(line)

    new_text = "".join(out_lines)
    new_text = EMPTY_REPLACE_BLOCK_RE.sub("\n", new_text)
    if not new_text.endswith("\n"):
        new_text += "\n"
    return new_text, stripped, retained


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--check", action="store_true", help="Dry-run audit without modifying files")
    mode.add_argument("--apply", action="store_true", help="Rewrite go.mod files in place for online CI")
    parser.add_argument("--json", action="store_true", help="Emit JSON summary")
    args = parser.parse_args()

    summary: list[dict[str, object]] = []
    total_stripped = 0
    total_retained = 0
    worker_retained = 0

    for mod_file in target_go_mod_files():
        rel = mod_file.relative_to(ROOT).as_posix()
        original = mod_file.read_text(encoding="utf-8")
        updated, stripped, retained = strip_vendor_replaces(original)
        total_stripped += stripped
        total_retained += retained
        if rel == "NativeCoreWorker/go.mod":
            worker_retained = retained
        if args.apply and updated != original:
            mod_file.write_text(updated, encoding="utf-8")
        summary.append(
            {
                "file": rel,
                "strippedVendorReplaces": stripped,
                "retainedInRepoReplaces": retained,
                "changed": updated != original,
            }
        )

    if worker_retained != 7:
        print(
            f"ERROR: NativeCoreWorker/go.mod expected 7 retained in-repo dependencies/* replaces, found {worker_retained}",
            file=sys.stderr,
        )
        return 1

    payload = {
        "mode": "apply" if args.apply else "check",
        "filesChecked": len(summary),
        "totalStrippedVendorReplaces": total_stripped,
        "totalRetainedInRepoReplaces": total_retained,
        "files": summary,
    }
    if args.json:
        print(json.dumps(payload, ensure_ascii=False, indent=2))
    else:
        print(
            f"[OK] prepare_ci_go_modules ({payload['mode']}): "
            f"files={len(summary)} stripped_vendor={total_stripped} retained_in_repo={total_retained}"
        )
        for row in summary:
            print(
                f"  - {row['file']}: stripped={row['strippedVendorReplaces']} retained={row['retainedInRepoReplaces']}"
            )
    return 0


if __name__ == "__main__":
    sys.exit(main())
