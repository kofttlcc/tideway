#!/usr/bin/env python3
"""Prepare a turnkey Xcode 27.2 human-signing workspace for XiliuApp.app.

Never accesses the Keychain, never uses private keys, and never executes signing.
Generates a clean isolated bundle copy, Team.xcconfig / Human.xcconfig,
entitlements, shell driver, post-sign manifest pin refresher, and
HumanSigning.xcodeproj with 7 chained inside-out PBXLegacyTarget build steps.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import plistlib
import shutil
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

if str(Path(__file__).resolve().parent) not in sys.path:
    sys.path.insert(0, str(Path(__file__).resolve().parent))
from _apfs_cow import clone_file, clone_tree, safe_rmtree
from signing_policy import is_protected_path, require_output, safe_path


STEPS: list[tuple[str, str]] = [
    ("1-Sign-ScriptWorker", "scriptworker"),
    ("2-Sign-SingBox", "singbox"),
    ("3-Sign-NativeCoreWorker", "coreworker"),
    ("4-Sign-NativeTUNHelper", "tunhelper"),
    ("5-Sign-NativeRuntimeAgent", "runtimeagent"),
    ("6-Refresh-Manifest-Pins", "refresh-pins"),
    ("7-Sign-Outer-XiliuApp", "outer-app"),
]


REFRESH_PINS_SCRIPT = '''#!/usr/bin/env python3
"""Refresh NativeRuntime.json, NativeTUN.json, and NativeSigningPolicy.json after inner Apple Development signing."""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import subprocess
from pathlib import Path

TEAM_RE = re.compile(r"^[A-Z0-9]{10}$")
CDHASH_RE = re.compile(r"^[0-9a-f]{40}$")
FLAGS_RE = re.compile(r"flags=(0x[0-9a-f]+\\([^)]*\\))")

INNER_SPECS = (
    ("worker", "Contents/Resources/ScriptWorker.app", "Contents/Resources/ScriptWorker.app/Contents/MacOS/ScriptWorker", "local.xiliu.scriptworker"),
    ("core", "Contents/Resources/native-sing-box", "Contents/Resources/native-sing-box", "local.xiliu.native.core"),
    ("coreworker", "Contents/Helpers/NativeCoreWorker", "Contents/Helpers/NativeCoreWorker", "local.xiliu.native.coreworker"),
    ("helper", "Contents/Library/LaunchServices/NativeTUNHelper", "Contents/Library/LaunchServices/NativeTUNHelper", "local.xiliu.native.tunhelper"),
    ("agent", "Contents/XPCServices/NativeRuntimeAgent.xpc", "Contents/XPCServices/NativeRuntimeAgent.xpc/Contents/MacOS/NativeRuntimeAgent", "local.xiliu.native.runtime.development"),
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


def inspect_codesign(target: Path, expected_id: str) -> tuple[str, str]:
    proc = subprocess.run(["/usr/bin/codesign", "-d", "--verbose=4", str(target)], capture_output=True, text=True, check=False)
    combined = proc.stdout + "\\n" + proc.stderr
    if proc.returncode != 0:
        raise RuntimeError(f"codesign -d failed for {target}: {combined.strip()}")
    values = {}
    authorities = []
    for line in combined.splitlines():
        if "=" not in line:
            continue
        k, v = line.split("=", 1)
        k = k.strip()
        v = v.strip()
        if k == "Authority":
            authorities.append(v)
        else:
            values[k] = v
    if values.get("Signature") == "adhoc" or not any(a.startswith("Apple Development:") for a in authorities):
        raise RuntimeError(f"{target} is not signed with an Apple Development certificate (authorities={authorities!r})")
    flags_match = FLAGS_RE.search(combined)
    flags = flags_match.group(1) if flags_match else ""
    if "runtime" not in flags:
        raise RuntimeError(f"{target} missing Hardened Runtime flag: {flags!r}")
    if values.get("Identifier") != expected_id:
        raise RuntimeError(f"{target} Identifier={values.get('Identifier')!r} != {expected_id!r}")
    team = values.get("TeamIdentifier", "")
    if not TEAM_RE.match(team):
        raise RuntimeError(f"{target} invalid TeamIdentifier={team!r}")
    cdhash = values.get("CDHash", "")
    if not CDHASH_RE.match(cdhash):
        raise RuntimeError(f"{target} invalid CDHash={cdhash!r}")
    return team, cdhash


def refresh_app(app: Path) -> None:
    app = app.resolve()
    contents = app / "Contents"
    observed_teams: set[str] = set()
    components: dict[str, dict[str, str]] = {}

    for role, sign_rel, bin_rel, exp_id in INNER_SPECS:
        team, cdhash = inspect_codesign(app / sign_rel, exp_id)
        observed_teams.add(team)
        bin_path = app / bin_rel
        bin_team, bin_cdhash = inspect_codesign(bin_path, exp_id)
        observed_teams.add(bin_team)
        if bin_cdhash != cdhash:
            raise RuntimeError(f"{role} executable CDHash {bin_cdhash} != bundle CDHash {cdhash}")
        components[role] = {
            "path": bin_rel,
            "identifier": exp_id,
            "sha256": sha256_file(bin_path),
            "cdhash": cdhash,
        }

    if len(observed_teams) != 1:
        raise RuntimeError(f"Expected single consistent TeamIdentifier across inner components, got {sorted(observed_teams)}")
    team = next(iter(observed_teams))

    runtime_path = contents / "Resources/NativeRuntime.json"
    runtime_json = json.loads(runtime_path.read_text(encoding="utf-8"))
    runtime_json["coreSHA256"] = components["core"]["sha256"]
    runtime_json["workerSHA256"] = components["coreworker"]["sha256"]
    runtime_json["scriptWorkerSHA256"] = components["worker"]["sha256"]
    runtime_path.write_text(json.dumps(runtime_json, ensure_ascii=False, indent=2) + "\\n", encoding="utf-8")

    tun_path = contents / "Resources/NativeTUN.json"
    tun_json = json.loads(tun_path.read_text(encoding="utf-8"))
    tun_json["coreSHA256"] = components["core"]["sha256"]
    tun_json["coreCDHash"] = components["core"]["cdhash"]
    tun_json["agentSHA256"] = components["agent"]["sha256"]
    tun_json["agentCDHash"] = components["agent"]["cdhash"]
    tun_json["helperSHA256"] = components["helper"]["sha256"]
    tun_json["helperCDHash"] = components["helper"]["cdhash"]
    tun_path.write_text(json.dumps(tun_json, ensure_ascii=False, indent=2) + "\\n", encoding="utf-8")

    signing_policy_path = contents / "Resources/NativeSigningPolicy.json"
    signing_policy = {
        "format": 1,
        "mode": "development",
        "team": team,
        "components": {
            role: components[role]
            for role in ("core", "coreworker", "agent", "helper", "worker")
        },
    }
    signing_policy_path.write_text(json.dumps(signing_policy, ensure_ascii=False, indent=2) + "\\n", encoding="utf-8")

    def content_rel(entry: dict[str, str]) -> dict[str, str]:
        rel = entry["path"]
        if rel.startswith("Contents/"):
            rel = rel[len("Contents/"):]
        return {
            "path": rel,
            "identifier": entry["identifier"],
            "sha256": entry["sha256"],
            "cdhash": entry["cdhash"],
        }

    parent_trust_path = contents / "Resources/NativeParentTrust.json"
    parent_trust = {
        "format": 1,
        "mode": "development",
        "workers": {
            "NativeCoreWorker": {
                "sha256": components["coreworker"]["sha256"],
                "cdhash": components["coreworker"]["cdhash"],
            }
        },
        "parents": [
            content_rel(components["agent"]),
            content_rel(components["helper"]),
        ],
        "originAgent": content_rel(components["agent"]),
        "bindings": [],
    }
    parent_trust_path.write_text(json.dumps(parent_trust, ensure_ascii=False, indent=2) + "\\n", encoding="utf-8")
    print(json.dumps({"team": team, "refreshed": ["NativeRuntime.json", "NativeTUN.json", "NativeSigningPolicy.json", "NativeParentTrust.json"]}, ensure_ascii=False))


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", required=True, type=Path)
    args = parser.parse_args()
    refresh_app(args.app)


if __name__ == "__main__":
    main()
'''


SIGN_STEP_SH = '''#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
    echo "Usage: $0 <step>" >&2
    exit 64
fi
STEP="$1"

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
PROJECT_DIR="${PROJECT_DIR:-$SCRIPT_DIR}"
APP="$PROJECT_DIR/Candidate/XiliuApp.app"

if [ ! -d "$APP" ]; then
    echo "Missing candidate bundle: $APP" >&2
    exit 66
fi

IDENTITY="${XILIU_SIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ] && [ -f "$PROJECT_DIR/Team.xcconfig" ]; then
    IDENTITY=$(/usr/bin/awk -F= '/^[[:space:]]*XILIU_SIGN_IDENTITY[[:space:]]*=/{sub(/^[^=]*=/,""); gsub(/^[[:space:]]+|[[:space:]]+$/,""); print; exit}' "$PROJECT_DIR/Team.xcconfig")
fi
if [ -z "$IDENTITY" ]; then
    IDENTITY="Apple Development"
fi
IDENTITY="${IDENTITY#\\"}"
IDENTITY="${IDENTITY%\\"}"

sign_target() {
    local identifier="$1"
    local entitlements="$2"
    local target="$3"
    /usr/bin/codesign --force --sign "$IDENTITY" --identifier "$identifier" --options runtime,expires --timestamp=none --entitlements "$entitlements" "$target"
    /usr/bin/codesign --verify --strict --verbose=2 "$target"
}

case "$STEP" in
    scriptworker)
        sign_target "local.xiliu.scriptworker" "$PROJECT_DIR/ScriptWorker.entitlements" "$APP/Contents/Resources/ScriptWorker.app"
        ;;
    singbox)
        sign_target "local.xiliu.native.core" "$PROJECT_DIR/Minimal.entitlements" "$APP/Contents/Resources/native-sing-box"
        ;;
    coreworker)
        sign_target "local.xiliu.native.coreworker" "$PROJECT_DIR/Minimal.entitlements" "$APP/Contents/Helpers/NativeCoreWorker"
        ;;
    tunhelper)
        sign_target "local.xiliu.native.tunhelper" "$PROJECT_DIR/Minimal.entitlements" "$APP/Contents/Library/LaunchServices/NativeTUNHelper"
        ;;
    runtimeagent)
        sign_target "local.xiliu.native.runtime.development" "$PROJECT_DIR/Minimal.entitlements" "$APP/Contents/XPCServices/NativeRuntimeAgent.xpc"
        ;;
    refresh-pins)
        /usr/bin/python3 "$PROJECT_DIR/refresh_candidate_pins.py" --app "$APP"
        ;;
    outer-app)
        /usr/bin/codesign --force --sign "$IDENTITY" --identifier "local.xiliu.app.native.development" --options runtime,expires --timestamp=none --entitlements "$PROJECT_DIR/Minimal.entitlements" "$APP"
        /usr/bin/codesign --verify --deep --strict --verbose=2 "$APP"
        ;;
    *)
        echo "Unknown signing step: $STEP" >&2
        exit 64
        ;;
esac
'''


def pbx(value: object) -> str:
    if isinstance(value, dict):
        return "{ " + " ".join(pbx(str(k)) + " = " + pbx(v) + ";" for k, v in value.items()) + " }"
    if isinstance(value, list):
        return "( " + ", ".join(pbx(v) for v in value) + ", )" if value else "()"
    if isinstance(value, int):
        return str(value)
    return json.dumps(str(value), ensure_ascii=False)


def uid(name: str) -> str:
    return hashlib.sha256(("xiliu-xcode-signing:" + name).encode("utf-8")).hexdigest()[:24].upper()


def prepare_bundle(app_source: Path | str, destination: Path | str, overwrite: bool = False) -> Path:
    source = safe_path(app_source)
    if not (source.is_dir() and (source / "Contents/Info.plist").is_file()):
        raise ValueError(f"Expected pre-packaged app bundle at {source}")

    dest = safe_path(destination)
    if is_protected_path(dest) or is_protected_path(dest.resolve()):
        raise ValueError(f"Refusing to write protected path: {dest}")
    if dest.exists() or dest.is_symlink():
        if dest.is_symlink():
            raise ValueError(f"Refusing symlink destination: {dest}")
        if not overwrite:
            require_output(dest)
        if not dest.is_dir():
            raise ValueError(f"Expected directory at {dest}")
        candidate_parent = dest / "Candidate"
        if candidate_parent.is_symlink():
            raise ValueError(f"Refusing symlink in candidate parent directory: {candidate_parent}")
        if candidate_parent.exists() and not candidate_parent.is_dir():
            raise ValueError(f"Expected directory at {candidate_parent}")
        old_candidate = candidate_parent / "XiliuApp.app"
        if old_candidate.is_symlink():
            raise ValueError(f"Refusing symlink at candidate bundle: {old_candidate}")
        if old_candidate.exists():
            safe_rmtree(old_candidate)
        for rel in (
            "Minimal.entitlements",
            "ScriptWorker.entitlements",
            "Team.xcconfig",
            "Human.xcconfig",
            "refresh_candidate_pins.py",
            "xcode_sign_step.sh",
            "HumanSigning.xcodeproj",
            "HumanSigning.xcodeproj/project.pbxproj",
            "HumanSigning.xcodeproj/xcshareddata",
            "HumanSigning.xcodeproj/xcshareddata/xcschemes",
            "HumanSigning.xcodeproj/xcshareddata/xcschemes/Sign-XiliuApp.xcscheme",
        ):
            target = dest / rel
            if target.is_symlink():
                raise ValueError(f"Refusing symlink at generated output path: {target}")
    else:
        dest = require_output(dest)
    dest.mkdir(parents=True, exist_ok=True)

    candidate_app = dest / "Candidate/XiliuApp.app"
    candidate_app.parent.mkdir(parents=True, exist_ok=True)
    clone_tree(source, candidate_app, symlinks=False)

    info_plist_path = candidate_app / "Contents/Info.plist"
    info = plistlib.loads(info_plist_path.read_bytes())
    info["XiliuComposition"] = "native"
    info.setdefault("XiliuTUNInstallationMode", "local")
    info.setdefault("NSPrincipalClass", "NSApplication")
    info.setdefault("CFBundleDisplayName", "汐流")
    info.setdefault("CFBundleIconFile", "AppIcon")
    info.setdefault("CFBundleIconName", "AppIcon")
    info.setdefault("XiliuCoreDistribution", "sing-box-1.14.2+xiliu.local.1")
    info_plist_path.write_bytes(plistlib.dumps(info))

    app_icon_dst = candidate_app / "Contents/Resources/AppIcon.icns"
    if not app_icon_dst.is_file():
        brand_icon = Path(__file__).resolve().parents[1] / "Resources/Branding/AppIcon.icns"
        if brand_icon.is_file() and not brand_icon.is_symlink():
            app_icon_dst.parent.mkdir(parents=True, exist_ok=True)
            clone_file(brand_icon, app_icon_dst, mode=0o644)

    (dest / "Minimal.entitlements").write_bytes(plistlib.dumps({}))
    (dest / "ScriptWorker.entitlements").write_bytes(plistlib.dumps({"com.apple.security.app-sandbox": True}))

    (dest / "Team.xcconfig").write_text(
        "// 若本機 Xcode -> Settings -> Accounts 僅有一張個人免費 Apple Development 憑證，保持預設即可直接按 Cmd+B。\n"
        "// 若有多張憑證，可填入完整名稱，例如：Apple Development: your@email.com (TEAMID1234)\n"
        "XILIU_SIGN_IDENTITY = Apple Development\n",
        encoding="utf-8",
    )
    (dest / "Human.xcconfig").write_text(
        '#include "Team.xcconfig"\n'
        "CODE_SIGN_STYLE = Manual\n"
        "CODE_SIGN_INJECT_BASE_ENTITLEMENTS = NO\n"
        "ENABLE_HARDENED_RUNTIME = YES\n"
        "ENABLE_APP_SANDBOX = NO\n"
        "DISABLE_MANUAL_TARGET_ORDER_BUILD_WARNING = YES\n",
        encoding="utf-8",
    )

    refresh_path = dest / "refresh_candidate_pins.py"
    refresh_path.write_text(REFRESH_PINS_SCRIPT, encoding="utf-8")
    refresh_path.chmod(0o755)

    step_sh_path = dest / "xcode_sign_step.sh"
    step_sh_path.write_text(SIGN_STEP_SH, encoding="utf-8")
    step_sh_path.chmod(0o755)

    project_dir = dest / "HumanSigning.xcodeproj"
    project_dir.mkdir(exist_ok=True)

    objects: dict[str, dict[str, object]] = {}

    def add(key: str, val: dict[str, object]) -> str:
        ident = uid(key)
        objects[ident] = val
        return ident

    project_id = uid("project")
    human_cfg_ref = add(
        "file-human-xcconfig",
        {"isa": "PBXFileReference", "lastKnownFileType": "text.xcconfig", "path": "Human.xcconfig", "sourceTree": "<group>"},
    )
    team_cfg_ref = add(
        "file-team-xcconfig",
        {"isa": "PBXFileReference", "lastKnownFileType": "text.xcconfig", "path": "Team.xcconfig", "sourceTree": "<group>"},
    )
    min_ent_ref = add(
        "file-minimal-ent",
        {"isa": "PBXFileReference", "lastKnownFileType": "text.plist.entitlements", "path": "Minimal.entitlements", "sourceTree": "<group>"},
    )
    sw_ent_ref = add(
        "file-sw-ent",
        {"isa": "PBXFileReference", "lastKnownFileType": "text.plist.entitlements", "path": "ScriptWorker.entitlements", "sourceTree": "<group>"},
    )
    sh_ref = add(
        "file-step-sh",
        {"isa": "PBXFileReference", "lastKnownFileType": "text.script.sh", "path": "xcode_sign_step.sh", "sourceTree": "<group>"},
    )
    py_ref = add(
        "file-refresh-py",
        {"isa": "PBXFileReference", "lastKnownFileType": "text.script.python", "path": "refresh_candidate_pins.py", "sourceTree": "<group>"},
    )
    group_id = add(
        "main-group",
        {
            "isa": "PBXGroup",
            "children": [team_cfg_ref, human_cfg_ref, min_ent_ref, sw_ent_ref, sh_ref, py_ref],
            "sourceTree": "<group>",
        },
    )

    proj_cfg = add(
        "project-cfg-dev",
        {
            "isa": "XCBuildConfiguration",
            "name": "HumanDevelopment",
            "baseConfigurationReference": human_cfg_ref,
            "buildSettings": {"SDKROOT": "macosx"},
        },
    )
    proj_cfgs = add(
        "project-cfgs",
        {
            "isa": "XCConfigurationList",
            "buildConfigurations": [proj_cfg],
            "defaultConfigurationIsVisible": 0,
            "defaultConfigurationName": "HumanDevelopment",
        },
    )

    targets: list[str] = []
    target_meta: list[tuple[str, str]] = []
    prev_tid: str | None = None
    prev_name: str | None = None

    for target_name, step_arg in STEPS:
        t_cfg = add(
            f"cfg-{target_name}",
            {
                "isa": "XCBuildConfiguration",
                "name": "HumanDevelopment",
                "baseConfigurationReference": human_cfg_ref,
                "buildSettings": {"SDKROOT": "macosx"},
            },
        )
        t_cfgs = add(
            f"cfgs-{target_name}",
            {
                "isa": "XCConfigurationList",
                "buildConfigurations": [t_cfg],
                "defaultConfigurationIsVisible": 0,
                "defaultConfigurationName": "HumanDevelopment",
            },
        )
        deps: list[str] = []
        if prev_tid is not None and prev_name is not None:
            proxy_id = add(
                f"proxy-{target_name}-dep-{prev_name}",
                {
                    "isa": "PBXContainerItemProxy",
                    "containerPortal": project_id,
                    "proxyType": "1",
                    "remoteGlobalIDString": prev_tid,
                    "remoteInfo": prev_name,
                },
            )
            dep_id = add(
                f"dep-{target_name}-on-{prev_name}",
                {
                    "isa": "PBXTargetDependency",
                    "target": prev_tid,
                    "targetProxy": proxy_id,
                },
            )
            deps.append(dep_id)

        tid = uid(f"target-{target_name}")
        objects[tid] = {
            "isa": "PBXLegacyTarget",
            "name": target_name,
            "productName": target_name,
            "buildToolPath": "/bin/sh",
            "buildArgumentsString": f"./xcode_sign_step.sh {step_arg}",
            "buildWorkingDirectory": "$(PROJECT_DIR)",
            "passBuildSettingsInEnvironment": 1,
            "buildConfigurationList": t_cfgs,
            "buildPhases": [],
            "dependencies": deps,
        }
        targets.append(tid)
        target_meta.append((tid, target_name))
        prev_tid = tid
        prev_name = target_name

    objects[project_id] = {
        "isa": "PBXProject",
        "attributes": {"BuildIndependentTargetsInParallel": "NO", "LastUpgradeCheck": "2720"},
        "buildConfigurationList": proj_cfgs,
        "compatibilityVersion": "Xcode 14.0",
        "developmentRegion": "zh-Hant",
        "hasScannedForEncodings": 0,
        "knownRegions": ["zh-Hant", "en", "Base"],
        "mainGroup": group_id,
        "projectDirPath": "",
        "projectRoot": "",
        "targets": targets,
    }

    pbxproj = {"archiveVersion": 1, "classes": {}, "objectVersion": 56, "objects": objects, "rootObject": project_id}
    (project_dir / "project.pbxproj").write_text("// !$*UTF8*$!\n" + pbx(pbxproj) + "\n", encoding="utf-8")

    shared = project_dir / "xcshareddata/xcschemes"
    shared.mkdir(parents=True, exist_ok=True)
    scheme = ET.Element("Scheme", {"LastUpgradeVersion": "2720", "version": "1.7"})
    build_action = ET.SubElement(scheme, "BuildAction", {"parallelizeBuildables": "YES", "buildImplicitDependencies": "YES"})
    entries = ET.SubElement(build_action, "BuildActionEntries")
    for tid, target_name in target_meta:
        entry = ET.SubElement(
            entries,
            "BuildActionEntry",
            {
                "buildForTesting": "NO",
                "buildForRunning": "YES",
                "buildForProfiling": "NO",
                "buildForArchiving": "NO",
                "buildForAnalyzing": "YES",
            },
        )
        ET.SubElement(
            entry,
            "BuildableReference",
            {
                "BuildableIdentifier": "primary",
                "BlueprintIdentifier": tid,
                "BuildableName": target_name,
                "BlueprintName": target_name,
                "ReferencedContainer": "container:HumanSigning.xcodeproj",
            },
        )
    ET.SubElement(scheme, "TestAction", {"buildConfiguration": "HumanDevelopment", "selectedDebuggerIdentifier": "", "selectedLauncherIdentifier": "Xcode.IDEFoundation.Launcher.PosixSpawn", "shouldUseLaunchSchemeArgsEnv": "YES"})
    ET.SubElement(scheme, "LaunchAction", {"buildConfiguration": "HumanDevelopment", "selectedDebuggerIdentifier": "", "selectedLauncherIdentifier": "Xcode.IDEFoundation.Launcher.PosixSpawn", "launchStyle": "0", "useCustomWorkingDirectory": "NO", "ignoresPersistentStateOnLaunch": "NO", "debugDocumentVersioning": "YES", "debugServiceExtension": "internal", "allowLocationSimulation": "YES"})
    ET.SubElement(scheme, "ProfileAction", {"buildConfiguration": "HumanDevelopment", "shouldUseLaunchSchemeArgsEnv": "YES", "savedToolIdentifier": "", "useCustomWorkingDirectory": "NO", "debugDocumentVersioning": "YES"})
    ET.SubElement(scheme, "AnalyzeAction", {"buildConfiguration": "HumanDevelopment"})
    ET.SubElement(scheme, "ArchiveAction", {"buildConfiguration": "HumanDevelopment", "revealArchiveInOrganizer": "YES"})
    ET.indent(scheme, space="   ")
    ET.ElementTree(scheme).write(shared / "Sign-XiliuApp.xcscheme", encoding="utf-8", xml_declaration=True)

    return dest


def main() -> None:
    root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=str, default=str(root / ".build/release-candidate/XiliuApp.app"))
    parser.add_argument("--destination", type=str, default=str(root / ".build/xcode-human-signing"))
    parser.add_argument("--overwrite", action="store_true")
    args = parser.parse_args()
    app = safe_path(args.app)
    out = prepare_bundle(app, args.destination, overwrite=args.overwrite)
    print(json.dumps({"destination": str(out), "project": str(out / "HumanSigning.xcodeproj"), "scheme": "Sign-XiliuApp", "candidate": str(out / "Candidate/XiliuApp.app"), "privateKeyOperations": False}, ensure_ascii=False))


if __name__ == "__main__":
    main()
