#!/usr/bin/env python3
"""Assemble an ad-hoc PENDING candidate bundle from explicit build products.

Elevates SwiftPM / offline Go build products into a structured candidate bundle
(Tideway.app) with Hardened Runtime (--options runtime) and canonical bundle IDs,
producing a workflow receipt for subsequent human Xcode signing.
Zero Keychain access, zero private key operations.
"""

from __future__ import annotations

import argparse
import importlib.util
import json
import os
import plistlib
import shutil
import sys
from pathlib import Path

if str(Path(__file__).resolve().parent) not in sys.path:
    sys.path.insert(0, str(Path(__file__).resolve().parent))
from _apfs_cow import clone_file, safe_rmtree
from package_local_update import default_release, metadata_template
from signing_policy import context, require, require_output, run, safe_path
from signing_workflow import preparation


def _normalize_macos_alias(raw: str, label: str = "path") -> str:
    raw_str = str(raw)
    require(not raw_str.startswith("//"), f"noncanonical {label} path")
    require(".." not in Path(raw_str).parts, f"noncanonical {label} path")
    absp = os.path.abspath(raw_str)
    if absp == "/tmp" or absp.startswith("/tmp/"):
        return "/private" + absp
    if absp == "/var" or absp.startswith("/var/"):
        return "/private" + absp
    return absp


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__)
    for name in ["products", "destination", "expected-team"]:
        p.add_argument("--" + name, required=True)
    p.add_argument("--release", default=default_release(), help="Target release identifier written into LocalInstallPreparation.json")
    p.add_argument("--previous-release", help="Optional previous release identifier when preparing an update bundle")
    p.add_argument("--script-worker", help="Optional isolated ScriptWorker executable path")
    p.add_argument("--native-core-worker", help="Optional NativeCoreWorker binary path (defaults to Vendor/product-core.json)")
    a = p.parse_args()

    context("development", a.expected_team)
    root = Path(__file__).resolve().parents[1]
    products = safe_path(_normalize_macos_alias(a.products, "products"))
    require(products.is_dir(), f"Expected non-symlink products directory: {products}")
    script_worker = safe_path(_normalize_macos_alias(a.script_worker, "script-worker")) if a.script_worker else None

    delivery = require_output(_normalize_macos_alias(a.destination, "destination"))
    product_sources: dict[str, Path] = {}
    for name in ("TidewayApp", "NativeRuntimeAgent", "NativeTUNHelper", "ScriptWorker"):
        src = script_worker if (name == "ScriptWorker" and script_worker is not None) else (products / name)
        if src.is_symlink() or not src.is_file():
            raise ValueError(f"Expected regular non-symlink build product: {src}")
        product_sources[name] = src

    delivery.mkdir(parents=True)
    spec = importlib.util.spec_from_file_location("release_packager", root / "scripts/package_release_candidate.py")
    module = importlib.util.module_from_spec(spec)
    assert spec is not None and spec.loader is not None
    spec.loader.exec_module(module)

    staged_products = delivery / "_products_stage"
    candidate_stage = delivery / "_candidate_stage"
    try:
        staged_products.mkdir(parents=True)
        for name, src in product_sources.items():
            clone_file(src, staged_products / name, mode=0o755)

        module.build_candidate(
            products_dir=staged_products,
            destination=candidate_stage,
            expected_team=a.expected_team,
            release=a.release,
            previous_release=a.previous_release or "current",
        )
        app = delivery / "Tideway.app"
        shutil.move(str(candidate_stage / "TidewayApp.app"), str(app))
    finally:
        safe_rmtree(candidate_stage)
        safe_rmtree(staged_products)

    info_path = app / "Contents/Info.plist"
    info = plistlib.loads(info_path.read_bytes())
    info["TidewayTUNInstallationMode"] = "local"
    info_path.write_bytes(plistlib.dumps(info))
    (app / "Contents/Resources/LocalInstallPreparation.json").write_text(
        json.dumps(
            metadata_template("development", a.expected_team, release=a.release, previous_release=a.previous_release),
            indent=2,
        )
        + "\n",
        encoding="utf-8",
    )
    run("/usr/bin/codesign", "--force", "--sign", "-", "--identifier", info["CFBundleIdentifier"], "--options", "runtime", "--timestamp=none", str(app))
    preparation(app, a.expected_team, delivery / "workflow.json")
    print(json.dumps({"pendingApp": str(app), "release": a.release, "phase": "human-inner-sign-required", "privateKeyOperations": False, "signedDevelopment": False}))


if __name__ == "__main__":
    main()
