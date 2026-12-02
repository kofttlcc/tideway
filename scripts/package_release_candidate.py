#!/usr/bin/env python3
"""Assemble the unsigned/ad-hoc SOP Phase E1.1 TidewayApp.app release candidate.

Produces a clean candidate bundle under .build/release-candidate/TidewayApp.app
with normalized permissions, inside-out ad-hoc runtime signatures, verified
Vendor/Schema/License assets, LocalInstallPreparation.json, NativeRuntime.json,
and NativeTUN.json. Never touches Keychain or private keys, never triggers XPC or
privileged installation, and never steals foreground focus.
"""

from __future__ import annotations

import argparse
import datetime
import hashlib
import json
import os
import plistlib
import re
import shutil
import stat
import subprocess
import sys
from pathlib import Path

if str(Path(__file__).resolve().parent) not in sys.path:
    sys.path.insert(0, str(Path(__file__).resolve().parent))
from _apfs_cow import clone_file
from package_local_update import metadata_template

ROOT = Path(__file__).resolve().parents[1]
SHA256_RE = re.compile(r"^[0-9a-f]{64}$")
CDHASH_RE = re.compile(r"CDHash=([0-9a-f]{40})")


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        while True:
            chunk = fh.read(1024 * 1024)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest()


def ensure_regular_non_symlink(path: Path, expected_sha: str | None = None, anchor: Path | None = ROOT) -> Path:
    if anchor is not None:
        if anchor.is_symlink():
            raise ValueError(f"Refusing symlink in anchor path: {anchor}")
        cur = anchor
        for part in path.relative_to(anchor).parts:
            cur = cur / part
            if cur.is_symlink():
                raise ValueError(f"Refusing symlink in source path: {cur}")
    else:
        for item in [path, *path.parents]:
            if item.is_symlink():
                raise ValueError(f"Refusing symlink in source path: {item}")
    st = path.lstat()
    if not stat.S_ISREG(st.st_mode):
        raise ValueError(f"Expected regular file: {path}")
    if expected_sha is not None:
        if not SHA256_RE.fullmatch(expected_sha):
            raise ValueError(f"Invalid expected SHA-256 declaration: {expected_sha!r}")
        actual = sha256_file(path)
        if actual != expected_sha:
            raise ValueError(f"SHA-256 mismatch for {path}: got {actual}, want {expected_sha}")
    return path


def load_verified_vendor_and_catalog() -> tuple[dict, Path, Path, Path, dict[str, Path], Path]:
    product_core_path = ensure_regular_non_symlink(ROOT / "Vendor/product-core.json")
    core_meta = json.loads(product_core_path.read_text(encoding="utf-8"))
    if core_meta.get("schema") != 1 or not str(core_meta.get("baseVersion", "")).startswith("1.14."):
        raise ValueError(f"Unsupported Vendor/product-core.json schema or version: {core_meta!r}")

    worker_bin = ensure_regular_non_symlink(ROOT / core_meta["workerPath"], core_meta["workerSHA256"])
    core_bin = (
        worker_bin
        if core_meta["corePath"] == core_meta["workerPath"] and core_meta["coreSHA256"] == core_meta["workerSHA256"]
        else ensure_regular_non_symlink(ROOT / core_meta["corePath"], core_meta["coreSHA256"])
    )
    receipt_file = ensure_regular_non_symlink(ROOT / core_meta["buildReceiptPath"], core_meta["buildReceiptSHA256"])
    receipt_json = json.loads(receipt_file.read_text(encoding="utf-8"))
    if receipt_json.get("nativeCoreWorker", {}).get("sha256") != core_meta["workerSHA256"]:
        raise ValueError("Vendor build-receipt.json nativeCoreWorker.sha256 differs from product-core.json")
    if receipt_json.get("singBox", {}).get("sha256") not in (None, core_meta["coreSHA256"], core_meta["workerSHA256"]):
        raise ValueError("Vendor build-receipt.json singBox.sha256 differs from product-core.json")

    assets: dict[str, Path] = {}
    for asset_name, entry in core_meta.get("assets", {}).items():
        assets[asset_name] = ensure_regular_non_symlink(ROOT / entry["path"], entry["sha256"])

    catalog_dir = ROOT / "Resources/Catalog"
    manifest_file = ensure_regular_non_symlink(catalog_dir / "catalog-manifest.json")
    catalog_manifest = json.loads(manifest_file.read_text(encoding="utf-8"))
    schema_file = ensure_regular_non_symlink(catalog_dir / "sing-box.schema.json", catalog_manifest["schemaSHA256"])
    _ = schema_file

    return core_meta, core_bin, worker_bin, receipt_file, assets, catalog_dir


def run_cmd(*args: str) -> subprocess.CompletedProcess[str]:
    proc = subprocess.run(args, capture_output=True, text=True, check=False)
    if proc.returncode != 0:
        detail = (proc.stderr or proc.stdout).strip()
        raise RuntimeError(f"Command failed ({proc.returncode}): {' '.join(args)}\n{detail}")
    return proc


def strip_swift_executable(target: Path) -> None:
    """Strip local & debug symbols from a Swift Mach-O executable BEFORE codesign.

    Uses `strip -S -x` which removes STABS/DWARF debug symbols and non-global
    symbols while preserving dynamic loader symbols and Swift runtime metadata.
    Must NEVER be called on Go binaries (already linked with `-s -w`) or after
    code signing (which would invalidate LC_CODE_SIGNATURE).
    """
    if target.is_symlink() or not target.is_file():
        raise ValueError(f"Expected regular Mach-O executable for strip: {target}")
    # Run strip directly on the linker-signed arm64 Mach-O; calling
    # `codesign --remove-signature` beforehand leaves trailing zero-padded
    # slack in __LINKEDIT that Xcode 16's strip rejects. Subsequent
    # `codesign --force` immediately replaces the invalidated ad-hoc signature.
    run_cmd("/usr/bin/strip", "-S", "-x", str(target))


def codesign_adhoc(target: Path, identifier: str, entitlements: Path) -> str:
    run_cmd(
        "/usr/bin/codesign",
        "--force",
        "--sign",
        "-",
        "--identifier",
        identifier,
        "--options",
        "runtime",
        "--timestamp=none",
        "--entitlements",
        str(entitlements),
        str(target),
    )
    info = run_cmd("/usr/bin/codesign", "-d", "--verbose=4", str(target))
    combined = info.stdout + "\n" + info.stderr
    match = CDHASH_RE.search(combined)
    if not match:
        raise RuntimeError(f"Could not read CDHash after codesign for {target}:\n{combined}")
    return match.group(1)


def copy_regular(src: Path, dst: Path, mode: int) -> None:
    if src.is_symlink() or not src.is_file():
        raise ValueError(f"Source must be a regular non-symlink file: {src}")
    clone_file(src, dst, mode=mode)


def normalize_permissions(app_path: Path, executable_files: set[Path]) -> None:
    for current_dir, dir_names, file_names in os.walk(app_path, followlinks=False):
        cur = Path(current_dir)
        cur.chmod(0o755)
        for dname in dir_names:
            dpath = cur / dname
            if dpath.is_symlink():
                raise ValueError(f"Unexpected symlink directory in bundle: {dpath}")
            dpath.chmod(0o755)
        for fname in file_names:
            fpath = cur / fname
            if fpath.is_symlink():
                raise ValueError(f"Unexpected symlink file in bundle: {fpath}")
            fpath.chmod(0o755 if fpath in executable_files else 0o644)


def verify_safe_permissions(app_path: Path) -> None:
    for current_dir, dir_names, file_names in os.walk(app_path, followlinks=False):
        cur = Path(current_dir)
        for path in [cur, *(cur / d for d in dir_names), *(cur / f for f in file_names)]:
            st = path.lstat()
            if stat.S_ISLNK(st.st_mode):
                raise ValueError(f"Bundle contains forbidden symlink: {path}")
            if st.st_mode & 0o6022 != 0:
                raise ValueError(f"Unsafe POSIX permissions {oct(stat.S_IMODE(st.st_mode))} on {path}")


DEFAULT_APP_VERSION = "21.0"
DEFAULT_APP_BUILD = "20261202"
PROTECTED_PREFIXES = ("/library/", "/applications/", "/system/")


def _normalize_macos_alias(raw: Path | str, label: str) -> Path:
    raw_str = str(raw)
    if raw_str.startswith("//"):
        raise ValueError(f"Refusing noncanonical leading '//' in {label}: {raw}")
    if ".." in Path(raw_str).parts:
        raise ValueError(f"Refusing noncanonical '..' in {label}: {raw}")
    absp = os.path.abspath(raw_str)
    if absp == "/tmp" or absp.startswith("/tmp/"):
        absp = "/private" + absp
    elif absp == "/var" or absp.startswith("/var/"):
        absp = "/private" + absp
    return Path(absp)


def _ensure_no_symlinks_in_chain(path: Path, label: str) -> None:
    for item in [path, *path.parents]:
        if item.is_symlink():
            raise ValueError(f"Refusing symlink in {label} path/ancestor: {item}")


def _is_protected_path(path: Path) -> bool:
    s = str(path).lower()
    return s in ("/library", "/applications", "/system") or s.startswith(PROTECTED_PREFIXES)


def build_candidate(
    products_dir: Path | str,
    destination: Path | str,
    expected_team: str,
    release: str,
    previous_release: str,
    app_version: str = DEFAULT_APP_VERSION,
    app_build: str = DEFAULT_APP_BUILD,
    strip_swift_binaries: bool = True,
) -> dict[str, object]:
    dest_norm = _normalize_macos_alias(destination, "destination")
    if _is_protected_path(dest_norm):
        raise ValueError(f"Refusing protected destination path: {dest_norm}")
    _ensure_no_symlinks_in_chain(dest_norm, "destination")
    dest_resolved = dest_norm.resolve()
    if _is_protected_path(dest_resolved):
        raise ValueError(f"Refusing protected destination path: {dest_resolved}")
    if dest_norm.exists() or dest_resolved.exists():
        raise ValueError(f"Destination already exists (refusing overwrite): {dest_resolved}")

    products_norm = _normalize_macos_alias(products_dir, "products")
    _ensure_no_symlinks_in_chain(products_norm, "products")
    if not products_norm.is_dir():
        raise ValueError(f"Expected non-symlink products directory: {products_norm}")
    products_resolved = products_norm.resolve()
    if products_resolved.is_symlink() or not products_resolved.is_dir():
        raise ValueError(f"Expected non-symlink products directory: {products_resolved}")
    prod_app = ensure_regular_non_symlink(products_resolved / "TidewayApp", anchor=products_resolved)
    prod_agent = ensure_regular_non_symlink(products_resolved / "NativeRuntimeAgent", anchor=products_resolved)
    prod_helper = ensure_regular_non_symlink(products_resolved / "NativeTUNHelper", anchor=products_resolved)
    prod_scriptworker = ensure_regular_non_symlink(products_resolved / "ScriptWorker", anchor=products_resolved)

    core_meta, core_bin, worker_bin, receipt_file, assets, catalog_dir = load_verified_vendor_and_catalog()

    packaging_dir = ROOT / "Packaging"
    apple_dev_dir = packaging_dir / "AppleDevelopment"
    sw_ent = ensure_regular_non_symlink(packaging_dir / "ScriptWorker.entitlements")
    min_ent = ensure_regular_non_symlink(apple_dev_dir / "Minimal.entitlements")
    common_xcconfig = ensure_regular_non_symlink(apple_dev_dir / "Common.xcconfig")
    daemon_plist_src = ensure_regular_non_symlink(apple_dev_dir / "local.tideway.native.tunhelper.plist")
    agent_plist_src = ensure_regular_non_symlink(apple_dev_dir / "local.tideway.native.runtime.development.plist")
    app_icon_src = ensure_regular_non_symlink(ROOT / "Resources/Branding/AppIcon.icns")

    dest_resolved.mkdir(parents=True, exist_ok=False)
    app_path = dest_resolved / "TidewayApp.app"
    contents = app_path / "Contents"
    resources = contents / "Resources"

    (contents / "MacOS").mkdir(parents=True)
    (contents / "Helpers").mkdir(parents=True)
    (contents / "Library/LaunchServices").mkdir(parents=True)
    (contents / "Library/LaunchDaemons").mkdir(parents=True)
    (contents / "Library/LaunchAgents").mkdir(parents=True)
    (contents / "XPCServices/NativeRuntimeAgent.xpc/Contents/MacOS").mkdir(parents=True)
    (resources / "ScriptWorker.app/Contents/MacOS").mkdir(parents=True)
    (resources / "Catalog").mkdir(parents=True)
    (resources / "Packaging/AppleDevelopment").mkdir(parents=True)

    app_info = {
        "CFBundleDevelopmentRegion": "zh-Hant",
        "CFBundleDisplayName": "汐流",
        "CFBundleExecutable": "TidewayApp",
        "CFBundleIconFile": "AppIcon",
        "CFBundleIconName": "AppIcon",
        "CFBundleIdentifier": "local.tideway.app.native.development",
        "CFBundleInfoDictionaryVersion": "6.0",
        "CFBundleName": "Tideway",
        "CFBundlePackageType": "APPL",
        "CFBundleShortVersionString": app_version,
        "CFBundleVersion": app_build,
        "LSMinimumSystemVersion": "13.0",
        "NSHighResolutionCapable": True,
        "NSPrincipalClass": "NSApplication",
        "TidewayComposition": "native",
        "TidewayCoreDistribution": core_meta["distribution"],
        "TidewayTUNInstallationMode": "local",
    }
    (contents / "Info.plist").write_bytes(plistlib.dumps(app_info))

    agent_info = {
        "CFBundleExecutable": "NativeRuntimeAgent",
        "CFBundleIdentifier": "local.tideway.native.runtime.development",
        "CFBundleInfoDictionaryVersion": "6.0",
        "CFBundleName": "NativeRuntimeAgent",
        "CFBundlePackageType": "XPC!",
        "CFBundleShortVersionString": app_version,
        "CFBundleVersion": app_build,
        "XPCService": {"ServiceType": "Application"},
    }
    (contents / "XPCServices/NativeRuntimeAgent.xpc/Contents/Info.plist").write_bytes(plistlib.dumps(agent_info))

    sw_info = {
        "CFBundleExecutable": "ScriptWorker",
        "CFBundleIdentifier": "local.tideway.scriptworker",
        "CFBundleInfoDictionaryVersion": "6.0",
        "CFBundleName": "ScriptWorker",
        "CFBundlePackageType": "APPL",
        "CFBundleShortVersionString": app_version,
        "CFBundleVersion": app_build,
        "LSBackgroundOnly": True,
    }
    (resources / "ScriptWorker.app/Contents/Info.plist").write_bytes(plistlib.dumps(sw_info))

    dst_app_bin = contents / "MacOS/TidewayApp"
    dst_coreworker = contents / "Helpers/NativeCoreWorker"
    dst_helper = contents / "Library/LaunchServices/NativeTUNHelper"
    dst_agent_bin = contents / "XPCServices/NativeRuntimeAgent.xpc/Contents/MacOS/NativeRuntimeAgent"
    dst_sw_bin = resources / "ScriptWorker.app/Contents/MacOS/ScriptWorker"

    copy_regular(prod_app, dst_app_bin, 0o755)
    copy_regular(worker_bin, dst_coreworker, 0o755)
    copy_regular(prod_helper, dst_helper, 0o755)
    copy_regular(prod_agent, dst_agent_bin, 0o755)
    copy_regular(prod_scriptworker, dst_sw_bin, 0o755)

    if strip_swift_binaries:
        for swift_bin in (dst_app_bin, dst_helper, dst_agent_bin, dst_sw_bin):
            strip_swift_executable(swift_bin)

    copy_regular(daemon_plist_src, contents / "Library/LaunchDaemons/local.tideway.native.tunhelper.plist", 0o644)
    copy_regular(agent_plist_src, contents / "Library/LaunchAgents/local.tideway.native.runtime.development.plist", 0o644)
    copy_regular(app_icon_src, resources / "AppIcon.icns", 0o644)

    for fname in ("catalog-manifest.json", "sing-box.schema.json"):
        copy_regular(catalog_dir / fname, resources / "Catalog" / fname, 0o644)

    for asset_name, asset_src in assets.items():
        copy_regular(asset_src, resources / asset_name, 0o644)
    copy_regular(receipt_file, resources / "sing-box-distribution.json", 0o644)

    copy_regular(sw_ent, resources / "Packaging/ScriptWorker.entitlements", 0o644)
    for fname, fpath in (
        ("Common.xcconfig", common_xcconfig),
        ("Minimal.entitlements", min_ent),
        ("local.tideway.native.runtime.development.plist", agent_plist_src),
        ("local.tideway.native.tunhelper.plist", daemon_plist_src),
    ):
        copy_regular(fpath, resources / "Packaging/AppleDevelopment" / fname, 0o644)

    local_prep = metadata_template("development", expected_team, release=release, previous_release=previous_release)
    (resources / "LocalInstallPreparation.json").write_text(
        json.dumps(local_prep, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )

    executable_files = {dst_app_bin, dst_coreworker, dst_helper, dst_agent_bin, dst_sw_bin}
    normalize_permissions(app_path, executable_files)

    # Inside-out ad-hoc codesign for the 4 inner binaries/sub-bundles (never touches private keys)
    _sw_cdhash = codesign_adhoc(resources / "ScriptWorker.app", "local.tideway.scriptworker", sw_ent)
    coreworker_cdhash = codesign_adhoc(dst_coreworker, "local.tideway.native.coreworker", min_ent)
    helper_cdhash = codesign_adhoc(dst_helper, "local.tideway.native.tunhelper", min_ent)
    agent_cdhash = codesign_adhoc(contents / "XPCServices/NativeRuntimeAgent.xpc", "local.tideway.native.runtime.development", min_ent)

    schema_sha = sha256_file(resources / "Catalog/sing-box.schema.json")
    packaged_worker_sha = sha256_file(dst_coreworker)
    packaged_core_sha = packaged_worker_sha
    packaged_sw_sha = sha256_file(dst_sw_bin)
    packaged_agent_sha = sha256_file(dst_agent_bin)
    packaged_helper_sha = sha256_file(dst_helper)

    runtime_manifest = {
        "serviceName": "local.tideway.native.runtime.development",
        "distribution": core_meta["distribution"],
        "coreOriginalSHA256": core_meta["workerSHA256"],
        "coreSHA256": packaged_core_sha,
        "workerOriginalSHA256": core_meta["workerSHA256"],
        "workerSHA256": packaged_worker_sha,
        "coreVersion": core_meta["baseVersion"],
        "coreBuild": core_meta["baseCoreCommit"],
        "schemaSHA256": schema_sha,
        "adapterVersion": "native-executable-1",
        "fileDescriptorBudget": 4096,
        "scriptWorkerSHA256": packaged_sw_sha,
    }
    (resources / "NativeRuntime.json").write_text(
        json.dumps(runtime_manifest, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )

    tun_manifest = {
        "format": 1,
        "coreSHA256": packaged_worker_sha,
        "coreCDHash": coreworker_cdhash,
        "agentSHA256": packaged_agent_sha,
        "agentCDHash": agent_cdhash,
        "agentIdentifier": "local.tideway.native.runtime.development",
        "helperSHA256": packaged_helper_sha,
        "helperCDHash": helper_cdhash,
    }
    (resources / "NativeTUN.json").write_text(
        json.dumps(tun_manifest, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )

    normalize_permissions(app_path, executable_files)

    # Outer ad-hoc codesign (without --deep so inner signatures remain intact)
    _outer_cdhash = codesign_adhoc(app_path, "local.tideway.app.native.development", min_ent)
    normalize_permissions(app_path, executable_files)
    verify_safe_permissions(app_path)
    run_cmd("/usr/bin/codesign", "--verify", "--deep", "--strict", str(app_path))

    app_sha = sha256_file(dst_app_bin)
    app_bytes = dst_app_bin.stat().st_size
    receipt = {
        "schema": 1,
        "createdAt": datetime.datetime.now().astimezone().isoformat(),
        "bundle": str(app_path),
        "appVersion": app_version,
        "appBuild": app_build,
        "composition": "native",
        "signing": "ad-hoc development pre-package (SOP Phase E1.1); human Xcode Apple Development signing pending",
        "keychainTouched": False,
        "privateKeysTouched": False,
        "registered": False,
        "networkSettingsChanged": False,
        "swiftBinariesStripped": strip_swift_binaries,
        "binaries": {
            "TidewayApp": {"sha256": app_sha, "bytes": app_bytes},
            "NativeRuntimeAgent": {"sha256": packaged_agent_sha, "bytes": dst_agent_bin.stat().st_size},
            "NativeTUNHelper": {"sha256": packaged_helper_sha, "bytes": dst_helper.stat().st_size},
            "NativeCoreWorker": {"sha256": packaged_worker_sha, "bytes": dst_coreworker.stat().st_size},
            "ScriptWorker": {"sha256": packaged_sw_sha, "bytes": dst_sw_bin.stat().st_size},
        },
        "localInstallPreparation": local_prep,
    }
    receipt_out = dest_resolved / "package-receipt.json"
    with receipt_out.open("x", encoding="utf-8") as fh:
        json.dump(receipt, fh, ensure_ascii=False, indent=2)
        fh.write("\n")

    return {
        "bundle": str(app_path),
        "receipt": str(receipt_out),
        "appVersion": app_version,
        "appBuild": app_build,
        "TidewayAppSHA256": app_sha,
        "TidewayAppBytes": app_bytes,
        "release": release,
        "expectedTeam": expected_team,
        "keychainTouched": False,
        "privateKeysTouched": False,
    }


def _resolve_default_team() -> str:
    env_team = os.environ.get("TIDEWAY_DEVELOPMENT_TEAM", "").strip()
    if env_team:
        return env_team
    xcconfig = ROOT / "Packaging/AppleDevelopment/Team.xcconfig"
    if xcconfig.is_file():
        m = re.search(r"^\s*DEVELOPMENT_TEAM\s*=\s*([A-Z0-9]{10})\b", xcconfig.read_text(encoding="utf-8", errors="ignore"), re.MULTILINE)
        if m:
            return m.group(1)
    return ""


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--products", default=str(ROOT / ".build/release"))
    parser.add_argument("--destination", default=str(ROOT / ".build/release-candidate"))
    parser.add_argument("--expected-team", default=_resolve_default_team())
    parser.add_argument("--release", default="1.14.2-local-20261123-tideway")
    parser.add_argument("--previous-release", default="current")
    parser.add_argument("--app-version", default=DEFAULT_APP_VERSION)
    parser.add_argument("--app-build", default=DEFAULT_APP_BUILD)
    parser.add_argument(
        "--no-strip",
        action="store_true",
        help="Debug-only override: skip pre-sign `strip -S -x` on the 4 Swift executables",
    )
    args = parser.parse_args()

    result = build_candidate(
        products_dir=args.products,
        destination=args.destination,
        expected_team=args.expected_team,
        release=args.release,
        previous_release=args.previous_release,
        app_version=args.app_version,
        app_build=args.app_build,
        strip_swift_binaries=not args.no_strip,
    )
    print(json.dumps(result, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
