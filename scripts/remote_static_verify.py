#!/usr/bin/env python3
"""Cross-platform static verification gate runnable on Linux ARM64 VPS and macOS.

Checks:
1. Python syntax (`py_compile`) across all `scripts/**/*.py`.
2. JSON and XML `.plist` / `.entitlements` syntax across `Packaging/`, `Resources/`, `Vendor/`.
3. `Package.swift` target/directory existence and macOS 13.0 platform floor.
4. Forbidden macOS 14+ APIs (`@Observable`, `import Observation`) in `Sources/` & `Tests/`.
5. Forbidden `DispatchSemaphore` usage inside `async` Swift functions/actors.
6. Forbidden GUI imports (`import AppKit`, `import SwiftUI`, `import UserNotifications`) in headless targets
   (`NativeRuntimeAgent`, `NativeTUNHelper`, `ScriptWorker`, `TidewayDaemonCore`, `TidewayTUNCore`,
   `XiliuCore`/`TidewayCore`, `XiliuNativeDocument`/`TidewayNativeDocument`,
   `XiliuNativeValidation`/`TidewayNativeValidation`, `XiliuNativeTransport`/`TidewayNativeTransport`).
7. Zero forbidden legacy brand references across `Sources/`, `Tests/`, `NativeCoreWorker/`, `scripts/`, `Packaging/`.
8. Cross-file packaging & manifest consistency (no duplicate `Resources/native-sing-box`, `pbzx` flags,
   AFSC before `--local-service-finalize`, backup cap, `ProcessType=Interactive`, no `disable-library-validation`).
9. Optional `--post-rebrand` gate (enabled in WP-14): zero `xiliu`/`Xiliu` references outside the
   explicit legacy-migration shim, historical docs, and upgrade-migration tests.
"""
from __future__ import annotations

import argparse
import json
import plistlib
import py_compile
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SKIP_DIRS = {".git", ".build", ".backups", "_cold_archive_20261114", "_local_only", "go-modules", "evidence", "__pycache__"}

HEADLESS_SOURCE_TARGETS = {
    "NativeRuntimeAgent",
    "NativeTUNHelper",
    "ScriptWorker",
    "TidewayDaemonCore",
    "TidewayTUNCore",
    "XiliuCore",
    "TidewayCore",
    "XiliuNativeDocument",
    "TidewayNativeDocument",
    "XiliuNativeValidation",
    "TidewayNativeValidation",
    "XiliuNativeTransport",
    "TidewayNativeTransport",
}

FORBIDDEN_GUI_IMPORTS_RE = re.compile(r"^\s*import\s+(AppKit|SwiftUI|UserNotifications)\b", re.MULTILINE)
FORBIDDEN_MACOS14_RE = re.compile(r"(^\s*import\s+Observation\b|@Observable\b)", re.MULTILINE)
FORBIDDEN_LEGACY_BRAND_RE = re.compile(r"\b" + "sur" + r"ge\b", re.IGNORECASE)
FORBIDDEN_PERSONAL_PATH_RE = re.compile(r"/Users/[A-Za-z0-9_][A-Za-z0-9._-]*/")
XILIU_RE = re.compile(r"xiliu", re.IGNORECASE)

# Explicit allowlist for --post-rebrand legacy migration shim and tests
POST_REBRAND_ALLOW_SUBSTRINGS = (
    "LegacyXiliuMigration.swift",
    "LegacyXiliuMigrationTests.swift",
    "remote_static_verify.py",
)


def iter_files(base: Path, suffixes: tuple[str, ...]) -> list[Path]:
    if not base.exists():
        return []
    out: list[Path] = []
    for path in sorted(base.rglob("*")):
        if any(part in SKIP_DIRS for part in path.parts):
            continue
        if path.is_file() and path.suffix in suffixes:
            out.append(path)
    return out


def check_python_scripts(errors: list[str]) -> int:
    files = iter_files(ROOT / "scripts", (".py",))
    for f in files:
        try:
            py_compile.compile(str(f), doraise=True)
        except py_compile.PyCompileError as exc:
            errors.append(f"py_compile failed for {f.relative_to(ROOT)}: {exc}")
    return len(files)


def check_json_and_plists(errors: list[str]) -> tuple[int, int]:
    json_count = 0
    for directory in ("Packaging", "Resources", "Vendor"):
        for f in iter_files(ROOT / directory, (".json",)):
            json_count += 1
            try:
                json.loads(f.read_text(encoding="utf-8"))
            except Exception as exc:
                errors.append(f"Invalid JSON {f.relative_to(ROOT)}: {exc}")

    plist_count = 0
    for f in iter_files(ROOT / "Packaging", (".plist", ".entitlements")):
        plist_count += 1
        try:
            data = plistlib.loads(f.read_bytes())
        except Exception as exc:
            errors.append(f"Invalid plist {f.relative_to(ROOT)}: {exc}")
            continue
        if f.name.endswith("tunhelper.plist"):
            if data.get("ProcessType") != "Interactive":
                errors.append(f"{f.relative_to(ROOT)} ProcessType must be 'Interactive', got {data.get('ProcessType')!r}")
        if f.suffix == ".entitlements" and "com.apple.security.cs.disable-library-validation" in data:
            errors.append(f"Forbidden disable-library-validation in {f.relative_to(ROOT)}")
    return json_count, plist_count


def check_package_swift(errors: list[str]) -> None:
    pkg_path = ROOT / "Package.swift"
    if not pkg_path.is_file():
        errors.append("Missing Package.swift")
        return
    text = pkg_path.read_text(encoding="utf-8")
    if ".macOS(.v13)" not in text:
        errors.append("Package.swift must keep platforms: [.macOS(.v13)]")
    if "-Osize" not in text or "-Wl,-dead_strip" not in text:
        errors.append("Package.swift missing Release -Osize or -Wl,-dead_strip settings")

    for match in re.finditer(r'\.(?:target|executableTarget|testTarget)\s*\(\s*name:\s*"([^"]+)"([^)]*)\)', text, re.DOTALL):
        name, body = match.group(1), match.group(2)
        path_match = re.search(r'path:\s*"([^"]+)"', body)
        if path_match:
            target_dir = ROOT / path_match.group(1)
        elif ".testTarget" in match.group(0):
            target_dir = ROOT / "Tests" / name
        else:
            target_dir = ROOT / "Sources" / name
        if not target_dir.is_dir():
            errors.append(f"Package.swift target {name!r} directory missing: {target_dir.relative_to(ROOT)}")


def check_swift_invariants(errors: list[str]) -> int:
    swift_files = iter_files(ROOT / "Sources", (".swift",)) + iter_files(ROOT / "Tests", (".swift",))
    for f in swift_files:
        rel = f.relative_to(ROOT).as_posix()
        text = f.read_text(encoding="utf-8", errors="replace")
        if FORBIDDEN_MACOS14_RE.search(text):
            errors.append(f"Forbidden macOS 14+ Observation/@Observable API in {rel}")

        parts = f.relative_to(ROOT).parts
        if len(parts) >= 2 and parts[0] == "Sources" and parts[1] in HEADLESS_SOURCE_TARGETS:
            m = FORBIDDEN_GUI_IMPORTS_RE.search(text)
            if m:
                errors.append(f"Forbidden GUI import {m.group(1)!r} in headless target file {rel}")

        if parts[0] == "Sources" and "DispatchSemaphore" in text:
            for m in re.finditer(r"func\s+[A-Za-z0-9_]+\s*\([^)]*\)\s*(?:async\s*(?:throws\s*)?(?:->[^\n{]*)?)\{", text):
                # Extract brace-balanced async function body
                depth = 1
                idx = m.end()
                end = min(len(text), idx + 8000)
                while idx < end and depth > 0:
                    ch = text[idx]
                    if ch == "{":
                        depth += 1
                    elif ch == "}":
                        depth -= 1
                    idx += 1
                body = text[m.end() : idx]
                if "DispatchSemaphore" in body and re.search(r"\.wait\s*\((?!\s*timeout:\s*\.now\(\)\s*\))", body):
                    errors.append(f"Potential blocking DispatchSemaphore.wait inside async function in {rel}")
                    break
    return len(swift_files)


def check_zero_legacy_brand(errors: list[str]) -> None:
    scan_roots = ("Sources", "Tests", "NativeCoreWorker", "scripts", "Packaging")
    exts = (".swift", ".go", ".h", ".m", ".c", ".py", ".plist", ".entitlements", ".xcconfig")
    for root_name in scan_roots:
        for f in iter_files(ROOT / root_name, exts):
            rel = f.relative_to(ROOT).as_posix()
            if rel == "scripts/remote_static_verify.py":
                continue
            text = f.read_text(encoding="utf-8", errors="replace")
            for idx, line in enumerate(text.splitlines(), 1):
                if FORBIDDEN_LEGACY_BRAND_RE.search(line):
                    errors.append(f"Forbidden legacy brand reference at {rel}:{idx}")
                    break
            for idx, line in enumerate(text.splitlines(), 1):
                if FORBIDDEN_PERSONAL_PATH_RE.search(line):
                    errors.append(f"Hardcoded personal /Users/<name>/ path at {rel}:{idx}")
                    break


def check_manifest_and_pkg_consistency(errors: list[str]) -> None:
    for rel in (
        "scripts/package_release_candidate.py",
        "scripts/prepare_xcode_signing_bundle.py",
        "scripts/package_local_self_use.py",
        "Sources/XiliuNativeTransport/Server.swift",
        "Sources/TidewayNativeTransport/Server.swift",
    ):
        p = ROOT / rel
        if p.is_file() and "Resources/native-sing-box" in p.read_text(encoding="utf-8"):
            errors.append(f"Stale Resources/native-sing-box reference remains in {rel}")

    pkg_script = ROOT / "scripts/package_local_self_use.py"
    if pkg_script.is_file():
        src = pkg_script.read_text(encoding="utf-8")
        for token in ('"--min-os-version"', '"13.0"', '"--compression"', '"latest"', "ditto -x --hfsCompression", "kept_backups"):
            if token not in src:
                errors.append(f"scripts/package_local_self_use.py missing required WP-12 token: {token}")
        if "apply_afsc_compression" in src and '"--local-service-" + operation' in src:
            if src.index("apply_afsc_compression") > src.index('"--local-service-" + operation'):
                errors.append("AFSC compression block must appear BEFORE --local-service-finalize in package_local_self_use.py")


def check_post_rebrand(errors: list[str]) -> None:
    scan_roots = ("Package.swift", "Sources", "Tests", "NativeCoreWorker", "scripts", "Packaging")
    exts = (".swift", ".go", ".mod", ".h", ".m", ".c", ".py", ".plist", ".entitlements", ".xcconfig")
    files: list[Path] = []
    for item in scan_roots:
        p = ROOT / item
        if p.is_file():
            files.append(p)
        else:
            files.extend(iter_files(p, exts))

    for parent in ("Sources", "Tests"):
        p = ROOT / parent
        if p.is_dir():
            for child in sorted(p.iterdir()):
                if child.is_dir() and "xiliu" in child.name.lower():
                    errors.append(f"Legacy Xiliu directory still exists: {child.relative_to(ROOT)}")

    for f in files:
        rel = f.relative_to(ROOT).as_posix()
        if any(rel.endswith(allow) for allow in POST_REBRAND_ALLOW_SUBSTRINGS):
            continue
        text = f.read_text(encoding="utf-8", errors="replace")
        for idx, line in enumerate(text.splitlines(), 1):
            if not XILIU_RE.search(line):
                continue
            if rel == "scripts/package_local_self_use.py" and ("LEGACY_" in line or "legacy_" in line or ("XiliuLocal" in line and "pre" in line) or ("Xiliu.app" in line and "pre" in line)):
                continue
            if rel == "NativeCoreWorker/internal/session/fakeip_storage.go" and "legacyFakeIPStateFileName" in line:
                continue
            errors.append(f"Post-rebrand leftover 'xiliu' at {rel}:{idx}: {line.strip()[:120]}")
            break


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--post-rebrand", action="store_true", help="Enable WP-14 strict zero-xiliu gate")
    parser.add_argument("--json", action="store_true", help="Emit JSON report")
    args = parser.parse_args()

    errors: list[str] = []
    py_count = check_python_scripts(errors)
    json_count, plist_count = check_json_and_plists(errors)
    check_package_swift(errors)
    swift_count = check_swift_invariants(errors)
    check_zero_legacy_brand(errors)
    check_manifest_and_pkg_consistency(errors)
    if args.post_rebrand:
        check_post_rebrand(errors)

    report = {
        "passed": len(errors) == 0,
        "postRebrand": args.post_rebrand,
        "checked": {
            "pythonScripts": py_count,
            "jsonFiles": json_count,
            "plistFiles": plist_count,
            "swiftFiles": swift_count,
        },
        "errorCount": len(errors),
        "errors": errors,
    }
    if args.json:
        print(json.dumps(report, ensure_ascii=False, indent=2))
    else:
        status = "PASS" if report["passed"] else "FAIL"
        print(f"[{status}] remote_static_verify.py (post_rebrand={args.post_rebrand}) checked={report['checked']}")
        for e in errors:
            print(f"  ERROR: {e}")
    return 0 if report["passed"] else 1


if __name__ == "__main__":
    sys.exit(main())
