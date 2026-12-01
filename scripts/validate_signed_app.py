#!/usr/bin/env python3
"""Read-only validator for unsigned pre-packaged or Xcode-signed XiliuApp.app bundles.

Performs strictly read-only structural, manifest, plist, entitlement, and
Apple Development codesign checks (`codesign -dvvv`, `--verify --deep --strict`).
Never accesses the Keychain, never uses private keys, and never modifies the bundle.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import plistlib
import re
import subprocess
import sys
from pathlib import Path
from typing import Any

TEAM_ID_RE = re.compile(r"^[A-Z0-9]{10}$")
SHA256_RE = re.compile(r"^[0-9a-f]{64}$")
MACHO_MAGICS = (
    b"\xcf\xfa\xed\xfe",  # 64-bit little-endian Mach-O
    b"\xfe\xed\xfa\xcf",  # 64-bit big-endian Mach-O
    b"\xca\xfe\xba\xbe",  # Universal Mach-O
    b"\xbe\xba\xfe\xca",
)

FORBIDDEN_ENTITLEMENTS = (
    "com.apple.developer.networking.networkextension",
    "com.apple.developer.system-extension.install",
    "com.apple.developer.networking.vpn.api",
    "com.apple.security.cs.disable-library-validation",
)

SCRIPTWORKER_FORBIDDEN_ENTITLEMENTS = (
    "com.apple.security.network.client",
    "com.apple.security.network.server",
    "com.apple.security.files.user-selected.read-write",
)

FORBIDDEN_METADATA_PATTERNS = (
    "--sandbox" + "-probe",
    "XILIU_" + "FIXTURE",
    "fixture" + "Mode",
    "Team" + "=NONE",
    "/" + "Users/",
    "/" + "Volumes/",
    "1.14." + "0",
)

EXPECTED_COMPONENTS: tuple[tuple[str, str, str, bool], ...] = (
    ("XiliuApp", ".", "local.xiliu.app.native.development", False),
    ("NativeRuntimeAgent", "Contents/XPCServices/NativeRuntimeAgent.xpc", "local.xiliu.native.runtime.development", False),
    ("NativeTUNHelper", "Contents/Library/LaunchServices/NativeTUNHelper", "local.xiliu.native.tunhelper", False),
    ("NativeCoreWorker", "Contents/Helpers/NativeCoreWorker", "local.xiliu.native.coreworker", False),
    ("native-sing-box", "Contents/Resources/native-sing-box", "local.xiliu.native.core", False),
    ("ScriptWorker", "Contents/Resources/ScriptWorker.app", "local.xiliu.scriptworker", True),
)

LAUNCHDAEMON_PLIST_REL = "Contents/Library/LaunchDaemons/local.xiliu.native.tunhelper.plist"
LAUNCHDAEMON_PROGRAM = "/Library/Application Support/XiliuLocal/versions/current/Xiliu.app/Contents/Library/LaunchServices/NativeTUNHelper"
EXPECTED_LICENSES = (
    "sing-box-LICENSE",
    "sing-LICENSE",
    "bine-LICENSE",
    "bbolt-LICENSE",
    "NOTICE.txt",
)


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        while True:
            chunk = fh.read(1024 * 1024)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest()


def is_regular_non_symlink(path: Path, directory: bool = False) -> bool:
    if path.is_symlink():
        return False
    return path.is_dir() if directory else path.is_file()


def normalize_non_symlink_app_path(raw: str | Path) -> Path:
    raw_str = str(raw)
    if not raw_str:
        raise ValueError("Refusing empty app path")
    if raw_str.startswith("//"):
        raise ValueError(f"Refusing noncanonical leading '//' in app path: {raw}")
    if ".." in Path(raw_str).parts:
        raise ValueError(f"Refusing noncanonical '..' in app path: {raw}")
    absp = os.path.abspath(raw_str)
    if absp == "/tmp" or absp.startswith("/tmp/"):
        absp = "/private" + absp
    elif absp == "/var" or absp.startswith("/var/"):
        absp = "/private" + absp
    path = Path(absp)
    for item in [path, *path.parents]:
        if item.is_symlink():
            raise ValueError(f"Refusing symlink in app path/ancestor: {item}")
    return path


def check_macho(path: Path) -> bool:
    if not is_regular_non_symlink(path, directory=False) or not os.access(path, os.X_OK):
        return False
    with path.open("rb") as fh:
        magic = fh.read(4)
    return magic in MACHO_MAGICS


def run_readonly(cmd: list[str]) -> subprocess.CompletedProcess[str]:
    return subprocess.run(cmd, capture_output=True, text=True, check=False)


def parse_team_from_xcconfig(path: Path) -> str | None:
    if not path.is_file():
        raise ValueError(f"Team xcconfig not found: {path}")
    for line in path.read_text(encoding="utf-8").splitlines():
        stripped = line.strip()
        if not stripped or stripped.startswith("//"):
            continue
        match = re.match(r"^DEVELOPMENT_TEAM\s*=\s*([A-Za-z0-9_]+)\s*$", stripped)
        if match:
            candidate = match.group(1).strip()
            if candidate.upper() == "NONE":
                raise ValueError(f"{path} contains forbidden 'NONE' team placeholder")
            if not TEAM_ID_RE.match(candidate):
                raise ValueError(f"Invalid DEVELOPMENT_TEAM in {path}: {candidate!r}")
            return candidate
    return None


def parse_codesign_dvvv(path: Path) -> dict[str, Any]:
    proc = run_readonly(["/usr/bin/codesign", "-dvvv", str(path)])
    combined = proc.stdout + "\n" + proc.stderr
    if proc.returncode != 0:
        return {"signed": False, "error": combined.strip()}

    fields: dict[str, Any] = {"signed": True, "authorities": []}
    for line in combined.splitlines():
        if "=" not in line:
            continue
        key, val = line.split("=", 1)
        key = key.strip()
        val = val.strip()
        if key == "Identifier":
            fields["identifier"] = val
        elif key == "TeamIdentifier":
            fields["teamIdentifier"] = val
        elif key == "Signature":
            fields["signatureKind"] = val
        elif key == "Authority":
            fields["authorities"].append(val)
        elif key == "CDHash":
            fields["cdhash"] = val
        elif key.startswith("CodeDirectory"):
            fields["codeDirectory"] = val
            fields["hardenedRuntime"] = "runtime" in val or "0x10000" in val
    return fields


def read_codesign_entitlements(path: Path) -> dict[str, Any]:
    proc = subprocess.run(
        ["/usr/bin/codesign", "-d", "--entitlements", ":-", "--xml", str(path)],
        capture_output=True,
        check=False,
    )
    if proc.returncode != 0 or not proc.stdout.strip():
        return {}
    return plistlib.loads(proc.stdout)


def scan_forbidden_metadata(app: Path, errors: list[str]) -> None:
    targets = [
        app / "Contents/Info.plist",
        app / "Contents/XPCServices/NativeRuntimeAgent.xpc/Contents/Info.plist",
        app / "Contents/Resources/ScriptWorker.app/Contents/Info.plist",
        app / LAUNCHDAEMON_PLIST_REL,
        app / "Contents/Library/LaunchAgents/local.xiliu.native.runtime.development.plist",
        app / "Contents/Resources/NativeRuntime.json",
        app / "Contents/Resources/NativeTUN.json",
        app / "Contents/Resources/sing-box-distribution.json",
    ]
    for path in targets:
        if not path.exists():
            continue
        raw = path.read_bytes()
        try:
            text = raw.decode("utf-8")
        except UnicodeDecodeError:
            text = plistlib.dumps(plistlib.loads(raw), fmt=plistlib.FMT_XML).decode("utf-8")
        for needle in FORBIDDEN_METADATA_PATTERNS:
            if needle in text:
                errors.append(f"Forbidden metadata pattern {needle!r} found in {path.relative_to(app)}")


def validate_bundle(app: Path | str, mode: str, expected_team: str | None) -> dict[str, Any]:
    errors: list[str] = []
    warnings: list[str] = []
    components: dict[str, Any] = {}

    app = normalize_non_symlink_app_path(app)
    if not app.exists() or not is_regular_non_symlink(app, directory=True):
        raise ValueError(f"App bundle directory does not exist or is a symlink: {app}")

    contents = app / "Contents"
    if not is_regular_non_symlink(contents, directory=True):
        errors.append("Missing or symlinked Contents directory")

    # 1. Structure & Mach-O binaries
    macho_paths = {
        "XiliuApp": contents / "MacOS/XiliuApp",
        "NativeRuntimeAgent": contents / "XPCServices/NativeRuntimeAgent.xpc/Contents/MacOS/NativeRuntimeAgent",
        "NativeTUNHelper": contents / "Library/LaunchServices/NativeTUNHelper",
        "NativeCoreWorker": contents / "Helpers/NativeCoreWorker",
        "native-sing-box": contents / "Resources/native-sing-box",
        "ScriptWorker": contents / "Resources/ScriptWorker.app/Contents/MacOS/ScriptWorker",
    }
    for name, bin_path in macho_paths.items():
        if not check_macho(bin_path):
            errors.append(f"Missing or non-executable Mach-O binary for {name}: {bin_path.relative_to(app)}")

    # 2. Bundle Info.plists & LaunchDaemon template
    info_checks = [
        (contents / "Info.plist", "local.xiliu.app.native.development", "XiliuApp", "APPL"),
        (contents / "XPCServices/NativeRuntimeAgent.xpc/Contents/Info.plist", "local.xiliu.native.runtime.development", "NativeRuntimeAgent", "XPC!"),
        (contents / "Resources/ScriptWorker.app/Contents/Info.plist", "local.xiliu.scriptworker", "ScriptWorker", "APPL"),
    ]
    for plist_path, exp_id, exp_exec, exp_pkg in info_checks:
        if not is_regular_non_symlink(plist_path):
            errors.append(f"Missing Info.plist: {plist_path.relative_to(app)}")
            continue
        info = plistlib.loads(plist_path.read_bytes())
        if info.get("CFBundleIdentifier") != exp_id:
            errors.append(f"{plist_path.relative_to(app)} CFBundleIdentifier={info.get('CFBundleIdentifier')!r}, want {exp_id!r}")
        if info.get("CFBundleExecutable") != exp_exec:
            errors.append(f"{plist_path.relative_to(app)} CFBundleExecutable={info.get('CFBundleExecutable')!r}, want {exp_exec!r}")
        if info.get("CFBundlePackageType") != exp_pkg:
            errors.append(f"{plist_path.relative_to(app)} CFBundlePackageType={info.get('CFBundlePackageType')!r}, want {exp_pkg!r}")
        if exp_exec == "XiliuApp":
            if info.get("XiliuComposition") != "native":
                errors.append(f"{plist_path.relative_to(app)} XiliuComposition={info.get('XiliuComposition')!r}, want 'native'")
            if info.get("XiliuTUNInstallationMode") != "local":
                errors.append(f"{plist_path.relative_to(app)} XiliuTUNInstallationMode={info.get('XiliuTUNInstallationMode')!r}, want 'local'")
            if info.get("CFBundleIconFile") != "AppIcon":
                errors.append(f"{plist_path.relative_to(app)} CFBundleIconFile={info.get('CFBundleIconFile')!r}, want 'AppIcon'")

    app_icon_path = contents / "Resources/AppIcon.icns"
    if not is_regular_non_symlink(app_icon_path):
        errors.append("Missing app icon asset: Contents/Resources/AppIcon.icns")
    else:
        with app_icon_path.open("rb") as fh:
            if fh.read(4) != b"icns":
                errors.append("Invalid Apple ICNS header in Contents/Resources/AppIcon.icns")

    daemon_plist_path = app / LAUNCHDAEMON_PLIST_REL
    if not is_regular_non_symlink(daemon_plist_path):
        errors.append(f"Missing LaunchDaemon plist template: {LAUNCHDAEMON_PLIST_REL}")
    else:
        daemon = plistlib.loads(daemon_plist_path.read_bytes())
        if daemon.get("Label") != "local.xiliu.native.tunhelper":
            errors.append("LaunchDaemon plist Label must equal 'local.xiliu.native.tunhelper'")
        if daemon.get("ProgramArguments") != [LAUNCHDAEMON_PROGRAM]:
            errors.append(f"LaunchDaemon ProgramArguments mismatch: {daemon.get('ProgramArguments')!r}")
        if daemon.get("MachServices") != {"local.xiliu.native.tunhelper": True}:
            errors.append("LaunchDaemon MachServices must map 'local.xiliu.native.tunhelper' -> true")
        if daemon.get("UserName") != "root":
            errors.append("LaunchDaemon UserName must be 'root'")
        if "BundleProgram" in daemon:
            errors.append("LaunchDaemon plist must not contain BundleProgram")

    # 3. Runtime/TUN manifests & Catalog & Licenses
    runtime_manifest_path = contents / "Resources/NativeRuntime.json"
    runtime_json: dict[str, Any] | None = None
    if not is_regular_non_symlink(runtime_manifest_path):
        errors.append("Missing Contents/Resources/NativeRuntime.json")
    else:
        runtime_json = json.loads(runtime_manifest_path.read_text(encoding="utf-8"))
        if runtime_json.get("serviceName") != "local.xiliu.native.runtime.development":
            errors.append(f"NativeRuntime.json serviceName mismatch: {runtime_json.get('serviceName')!r}")
        if runtime_json.get("adapterVersion") != "native-executable-1":
            errors.append(f"NativeRuntime.json adapterVersion mismatch: {runtime_json.get('adapterVersion')!r}")
        if not str(runtime_json.get("coreVersion", "")).startswith("1.14."):
            errors.append(f"NativeRuntime.json coreVersion must be 1.14.x, got {runtime_json.get('coreVersion')!r}")
        if is_regular_non_symlink(macho_paths["native-sing-box"]):
            actual_core_sha = sha256_file(macho_paths["native-sing-box"])
            if runtime_json.get("coreSHA256") != actual_core_sha:
                errors.append("NativeRuntime.json coreSHA256 does not match Contents/Resources/native-sing-box")
        if is_regular_non_symlink(macho_paths["NativeCoreWorker"]):
            actual_worker_sha = sha256_file(macho_paths["NativeCoreWorker"])
            if runtime_json.get("workerSHA256") != actual_worker_sha:
                errors.append("NativeRuntime.json workerSHA256 does not match Contents/Helpers/NativeCoreWorker")
        if is_regular_non_symlink(macho_paths["ScriptWorker"]):
            actual_sw_sha = sha256_file(macho_paths["ScriptWorker"])
            if mode == "signed":
                if runtime_json.get("scriptWorkerSHA256") != actual_sw_sha:
                    errors.append("NativeRuntime.json scriptWorkerSHA256 does not match ScriptWorker binary")
            elif runtime_json.get("scriptWorkerSHA256") != actual_sw_sha:
                errors.append("NativeRuntime.json scriptWorkerSHA256 does not match ScriptWorker binary")

    tun_manifest_path = contents / "Resources/NativeTUN.json"
    tun_json: dict[str, Any] | None = None
    if not is_regular_non_symlink(tun_manifest_path):
        errors.append("Missing Contents/Resources/NativeTUN.json")
    else:
        tun_json = json.loads(tun_manifest_path.read_text(encoding="utf-8"))
        if tun_json.get("format") != 1:
            errors.append(f"NativeTUN.json format must be 1, got {tun_json.get('format')!r}")
        if tun_json.get("agentIdentifier") != "local.xiliu.native.runtime.development":
            errors.append(f"NativeTUN.json agentIdentifier mismatch: {tun_json.get('agentIdentifier')!r}")
        if is_regular_non_symlink(macho_paths["native-sing-box"]):
            actual_core_sha = sha256_file(macho_paths["native-sing-box"])
            if tun_json.get("coreSHA256") != actual_core_sha:
                errors.append("NativeTUN.json coreSHA256 does not match Contents/Resources/native-sing-box")
        if mode == "signed":
            if is_regular_non_symlink(macho_paths["NativeRuntimeAgent"]):
                if tun_json.get("agentSHA256") != sha256_file(macho_paths["NativeRuntimeAgent"]):
                    errors.append("NativeTUN.json agentSHA256 does not match NativeRuntimeAgent binary")
            if is_regular_non_symlink(macho_paths["NativeTUNHelper"]):
                if tun_json.get("helperSHA256") != sha256_file(macho_paths["NativeTUNHelper"]):
                    errors.append("NativeTUN.json helperSHA256 does not match NativeTUNHelper binary")

    catalog_dir = contents / "Resources/Catalog"
    if not is_regular_non_symlink(catalog_dir / "sing-box.schema.json"):
        errors.append("Missing schema resource: Contents/Resources/Catalog/sing-box.schema.json")
    if (catalog_dir / "native-catalog.json.zlib").exists() or (catalog_dir / "native-catalog.json").exists():
        errors.append("Deprecated native-catalog payload must not be bundled: Contents/Resources/Catalog/native-catalog.json(.zlib)")
    if (catalog_dir / "sing-box.schema.json").is_file():
        schema_sha = sha256_file(catalog_dir / "sing-box.schema.json")
        if runtime_json is not None and runtime_json.get("schemaSHA256") != schema_sha:
            errors.append("NativeRuntime.json schemaSHA256 does not match Contents/Resources/Catalog/sing-box.schema.json")
        if (catalog_dir / "catalog-manifest.json").exists():
            if not is_regular_non_symlink(catalog_dir / "catalog-manifest.json"):
                errors.append("Invalid symlink for Contents/Resources/Catalog/catalog-manifest.json")
            else:
                cmanifest = json.loads((catalog_dir / "catalog-manifest.json").read_text(encoding="utf-8"))
                if cmanifest.get("schemaSHA256") != schema_sha:
                    errors.append("Contents/Resources/Catalog/sing-box.schema.json SHA-256 mismatch with catalog-manifest.json")

    for lic in EXPECTED_LICENSES:
        if not is_regular_non_symlink(contents / "Resources" / lic):
            errors.append(f"Missing license/notice asset: Contents/Resources/{lic}")

    # 4. Forbidden flags, old versions, private paths
    scan_forbidden_metadata(app, errors)

    # 5. Read-only codesign & entitlements verification
    observed_teams: set[str] = set()
    if mode == "signed":
        deep_verify = run_readonly(["/usr/bin/codesign", "--verify", "--deep", "--strict", "--verbose=4", str(app)])
        if deep_verify.returncode != 0:
            errors.append(f"codesign --verify --deep --strict failed: {(deep_verify.stderr or deep_verify.stdout).strip()}")

    for name, rel_path, expected_id, require_sandbox in EXPECTED_COMPONENTS:
        target = app if rel_path == "." else app / rel_path
        info = parse_codesign_dvvv(target)
        ent = read_codesign_entitlements(target) if info.get("signed") else {}

        for key in FORBIDDEN_ENTITLEMENTS:
            if key in ent:
                errors.append(f"{name} contains forbidden paid/unsafe entitlement: {key}")

        if require_sandbox and ent:
            if mode == "signed" and ent.get("com.apple.security.app-sandbox") is not True:
                errors.append(f"{name} missing required com.apple.security.app-sandbox=true")
            for bad_key in SCRIPTWORKER_FORBIDDEN_ENTITLEMENTS:
                if ent.get(bad_key) is True:
                    errors.append(f"{name} contains forbidden sandbox entitlement: {bad_key}")

        if require_sandbox and mode == "unsigned":
            sw_ent_tpl = contents / "Resources/Packaging/ScriptWorker.entitlements"
            if not is_regular_non_symlink(sw_ent_tpl):
                warnings.append("ScriptWorker App Sandbox entitlement is templated in Packaging/ScriptWorker.entitlements")
            else:
                tpl = plistlib.loads(sw_ent_tpl.read_bytes())
                if tpl.get("com.apple.security.app-sandbox") is not True:
                    errors.append("Bundled ScriptWorker.entitlements template missing com.apple.security.app-sandbox=true")

        if mode == "signed":
            strict_comp = run_readonly(["/usr/bin/codesign", "--verify", "--strict", "--verbose=4", str(target)])
            if strict_comp.returncode != 0:
                errors.append(f"{name} codesign --verify --strict failed: {(strict_comp.stderr or strict_comp.stdout).strip()}")
            if not info.get("signed"):
                errors.append(f"{name} is not code signed")
            else:
                if info.get("signatureKind") == "adhoc" or not info.get("authorities"):
                    errors.append(f"{name} is ad-hoc signed; Apple Development signature with Authority is required")
                if info.get("identifier") != expected_id:
                    errors.append(f"{name} Identifier={info.get('identifier')!r}, want {expected_id!r}")
                team = info.get("teamIdentifier", "")
                if not TEAM_ID_RE.match(team):
                    errors.append(f"{name} invalid or missing TeamIdentifier: {team!r}")
                else:
                    observed_teams.add(team)
                    if expected_team and team != expected_team:
                        errors.append(f"{name} TeamIdentifier {team!r} != expected {expected_team!r}")
                if not info.get("hardenedRuntime"):
                    errors.append(f"{name} missing Hardened Runtime flag (0x10000 / runtime)")
                if require_sandbox and not ent:
                    errors.append(f"{name} missing embedded App Sandbox entitlements after signing")
        else:
            if require_sandbox:
                warnings.append("Unsigned pre-package mode: ScriptWorker App Sandbox entitlement is templated in Packaging/ScriptWorker.entitlements and applied at Xcode signing time")

        components[name] = {
            "path": rel_path,
            "expectedIdentifier": expected_id,
            "codesign": info,
            "entitlementKeys": sorted(ent.keys()),
        }

    if mode == "signed" and len(observed_teams) > 1:
        errors.append(f"Inconsistent TeamIdentifier across components: {sorted(observed_teams)}")

    if mode == "signed":
        if tun_json is not None:
            for tun_key, comp_key in (("coreCDHash", "native-sing-box"), ("agentCDHash", "NativeRuntimeAgent"), ("helperCDHash", "NativeTUNHelper")):
                actual_cdhash = components.get(comp_key, {}).get("codesign", {}).get("cdhash")
                if not actual_cdhash or tun_json.get(tun_key) != actual_cdhash:
                    errors.append(f"NativeTUN.json {tun_key}={tun_json.get(tun_key)!r} != {comp_key} CDHash {actual_cdhash!r}")

        signing_policy_path = contents / "Resources/NativeSigningPolicy.json"
        if not is_regular_non_symlink(signing_policy_path):
            errors.append("Missing Contents/Resources/NativeSigningPolicy.json")
        else:
            policy_json = json.loads(signing_policy_path.read_text(encoding="utf-8"))
            if policy_json.get("format") != 1 or policy_json.get("mode") != "development":
                errors.append("NativeSigningPolicy.json must have format=1 and mode='development'")
            policy_team = policy_json.get("team")
            if not isinstance(policy_team, str) or not TEAM_ID_RE.match(policy_team):
                errors.append(f"NativeSigningPolicy.json invalid team: {policy_team!r}")
            elif expected_team and policy_team != expected_team:
                errors.append(f"NativeSigningPolicy.json team {policy_team!r} != expected {expected_team!r}")
            elif len(observed_teams) == 1 and policy_team not in observed_teams:
                errors.append(f"NativeSigningPolicy.json team {policy_team!r} != observed {sorted(observed_teams)}")

            policy_components = policy_json.get("components")
            expected_policy_layout = {
                "core": ("Contents/Resources/native-sing-box", "local.xiliu.native.core", "native-sing-box"),
                "coreworker": ("Contents/Helpers/NativeCoreWorker", "local.xiliu.native.coreworker", "NativeCoreWorker"),
                "agent": ("Contents/XPCServices/NativeRuntimeAgent.xpc/Contents/MacOS/NativeRuntimeAgent", "local.xiliu.native.runtime.development", "NativeRuntimeAgent"),
                "helper": ("Contents/Library/LaunchServices/NativeTUNHelper", "local.xiliu.native.tunhelper", "NativeTUNHelper"),
                "worker": ("Contents/Resources/ScriptWorker.app/Contents/MacOS/ScriptWorker", "local.xiliu.scriptworker", "ScriptWorker"),
            }
            if not isinstance(policy_components, dict):
                errors.append("NativeSigningPolicy.json missing components mapping")
            else:
                for role, (rel_bin, exp_id, comp_key) in expected_policy_layout.items():
                    entry = policy_components.get(role)
                    if not isinstance(entry, dict):
                        errors.append(f"NativeSigningPolicy.json missing component role: {role}")
                        continue
                    if entry.get("path") != rel_bin or entry.get("identifier") != exp_id:
                        errors.append(f"NativeSigningPolicy.json {role} path/identifier mismatch: {entry!r}")
                    bin_file = app / rel_bin
                    if is_regular_non_symlink(bin_file):
                        actual_sha = sha256_file(bin_file)
                        if entry.get("sha256") != actual_sha:
                            errors.append(f"NativeSigningPolicy.json {role} sha256 mismatch")
                    actual_cdhash = components.get(comp_key, {}).get("codesign", {}).get("cdhash")
                    if not actual_cdhash or entry.get("cdhash") != actual_cdhash:
                        errors.append(f"NativeSigningPolicy.json {role} cdhash mismatch")

        parent_trust_path = contents / "Resources/NativeParentTrust.json"
        if not is_regular_non_symlink(parent_trust_path):
            errors.append("Missing Contents/Resources/NativeParentTrust.json")
        else:
            pt_json = json.loads(parent_trust_path.read_text(encoding="utf-8"))
            if pt_json.get("format") != 1 or pt_json.get("mode") != "development":
                errors.append("NativeParentTrust.json must have format=1 and mode='development'")
            workers = pt_json.get("workers")
            cw_entry = workers.get("NativeCoreWorker") if isinstance(workers, dict) else None
            cw_bin = app / "Contents/Helpers/NativeCoreWorker"
            cw_cdhash = components.get("NativeCoreWorker", {}).get("codesign", {}).get("cdhash")
            if not isinstance(cw_entry, dict) or not is_regular_non_symlink(cw_bin) or cw_entry.get("sha256") != sha256_file(cw_bin) or not cw_cdhash or cw_entry.get("cdhash") != cw_cdhash:
                errors.append("NativeParentTrust.json workers.NativeCoreWorker pin mismatch")
            expected_parents = {
                "XPCServices/NativeRuntimeAgent.xpc/Contents/MacOS/NativeRuntimeAgent": ("local.xiliu.native.runtime.development", "NativeRuntimeAgent"),
                "Library/LaunchServices/NativeTUNHelper": ("local.xiliu.native.tunhelper", "NativeTUNHelper"),
            }
            pt_parents = pt_json.get("parents")
            if not isinstance(pt_parents, list):
                errors.append("NativeParentTrust.json missing parents list")
            else:
                by_path = {e.get("path"): e for e in pt_parents if isinstance(e, dict)}
                for rel_contents, (exp_id, comp_key) in expected_parents.items():
                    pe = by_path.get(rel_contents)
                    full_bin = contents / rel_contents
                    exp_cdhash = components.get(comp_key, {}).get("codesign", {}).get("cdhash")
                    if not pe or pe.get("identifier") != exp_id or not is_regular_non_symlink(full_bin) or pe.get("sha256") != sha256_file(full_bin) or not exp_cdhash or pe.get("cdhash") != exp_cdhash:
                        errors.append(f"NativeParentTrust.json parent pin mismatch: {rel_contents}")
            origin_agent = pt_json.get("originAgent")
            agent_bin = contents / "XPCServices/NativeRuntimeAgent.xpc/Contents/MacOS/NativeRuntimeAgent"
            agent_cdhash = components.get("NativeRuntimeAgent", {}).get("codesign", {}).get("cdhash")
            if not isinstance(origin_agent, dict) or origin_agent.get("identifier") != "local.xiliu.native.runtime.development" or not is_regular_non_symlink(agent_bin) or origin_agent.get("sha256") != sha256_file(agent_bin) or not agent_cdhash or origin_agent.get("cdhash") != agent_cdhash:
                errors.append("NativeParentTrust.json originAgent pin mismatch")

    return {
        "schema": 1,
        "mode": mode,
        "appPath": str(app),
        "readOnly": True,
        "keychainTouched": False,
        "privateKeysTouched": False,
        "passed": len(errors) == 0,
        "observedTeams": sorted(observed_teams),
        "errors": errors,
        "warnings": warnings,
        "components": components,
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Read-only validator for XiliuApp.app (unsigned pre-package or Xcode Apple Development signed).",
    )
    parser.add_argument("--app", required=True, type=str, help="Path to XiliuApp.app bundle to inspect")
    parser.add_argument(
        "--mode",
        choices=("signed", "unsigned"),
        default="signed",
        help="Validation mode: 'signed' checks full Apple Development codesign + entitlements (default); 'unsigned' verifies pre-packaged bundle structure, hashes, plists, and catalog",
    )
    parser.add_argument(
        "--allow-unsigned",
        action="store_true",
        help="Alias for --mode unsigned (pre-packaging validation before human Xcode signing)",
    )
    parser.add_argument("--expected-team", type=str, default=None, help="Expected 10-character Apple Development Team ID")
    parser.add_argument(
        "--team-xcconfig",
        type=Path,
        default=None,
        help="Optional xcconfig path (e.g., Packaging/AppleDevelopment/Team.xcconfig) from which to read DEVELOPMENT_TEAM",
    )
    parser.add_argument("--json", action="store_true", help="Emit full JSON report to stdout")
    args = parser.parse_args(argv)

    mode = "unsigned" if args.allow_unsigned else args.mode
    expected_team = args.expected_team
    if expected_team is not None and not TEAM_ID_RE.match(expected_team):
        parser.error(f"Invalid --expected-team {expected_team!r}: expected 10 alphanumeric uppercase chars")
    if args.team_xcconfig is not None:
        xcconfig_team = parse_team_from_xcconfig(args.team_xcconfig)
        if expected_team and xcconfig_team and expected_team != xcconfig_team:
            parser.error(f"--expected-team ({expected_team}) conflicts with {args.team_xcconfig} ({xcconfig_team})")
        expected_team = expected_team or xcconfig_team

    app_path = normalize_non_symlink_app_path(args.app)
    report = validate_bundle(app_path, mode=mode, expected_team=expected_team)

    if args.json:
        print(json.dumps(report, ensure_ascii=False, indent=2))
    else:
        status = "PASS" if report["passed"] else "FAIL"
        print(f"[{status}] validate_signed_app.py mode={report['mode']} app={report['appPath']}")
        if report["observedTeams"]:
            print(f"  TeamIdentifier: {', '.join(report['observedTeams'])}")
        for w in report["warnings"]:
            print(f"  WARN: {w}")
        for err in report["errors"]:
            print(f"  ERROR: {err}")

    return 0 if report["passed"] else 1


if __name__ == "__main__":
    sys.exit(main())
