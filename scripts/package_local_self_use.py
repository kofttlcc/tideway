#!/usr/bin/env python3
"""Prepare a local Installer delivery for Tideway. Never installs or registers it."""

from __future__ import annotations

import argparse
import datetime
import hashlib
import importlib.util
import json
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

if str(Path(__file__).resolve().parent) not in sys.path:
    sys.path.insert(0, str(Path(__file__).resolve().parent))
from _apfs_cow import clone_file, clone_tree, safe_rmtree

ROOT = Path(__file__).resolve().parents[1]
BASE = "/Library/Application Support/TidewayLocal"
SERVICE = "local.tideway.native.tunhelper"
DAEMON = "/Library/LaunchDaemons/" + SERVICE + ".plist"

LEGACY_BASE = "/Library/Application Support/XiliuLocal"
LEGACY_SERVICE = "local.xiliu.native.tunhelper"
LEGACY_DAEMON = "/Library/LaunchDaemons/" + LEGACY_SERVICE + ".plist"
LEGACY_APP_LINK = "/Applications/Xiliu.app"
LEGACY_PF_ANCHORS = ("xiliu.tun", "com.apple/xiliu.tun")
LEGACY_APP_PROCESS_PATTERN = "^/Library/Application Support/XiliuLocal/.*/Contents/MacOS/XiliuApp$"
LEGACY_HELPER_REL = "/versions/current/Xiliu.app/Contents/Library/LaunchServices/NativeTUNHelper"
RELEASE_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{1,63}$")


def default_release() -> str:
    return "current"


def validate_release(value: str) -> str:
    if not RELEASE_RE.fullmatch(value):
        raise ValueError(f"invalid --release identifier: {value!r}")
    return value


def version_paths(release: str) -> tuple[str, str]:
    version_root = BASE + "/versions/" + release
    helper = version_root + "/Tideway.app/Contents/Library/LaunchServices/NativeTUNHelper"
    return version_root, helper


def run(*argv: str) -> str:
    result = subprocess.run(list(argv), capture_output=True, text=True)
    if result.returncode:
        raise RuntimeError({"argv": list(argv), "exit": result.returncode, "stderr": result.stderr})
    return result.stdout


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def pin(path: Path) -> dict[str, object]:
    return {"path": str(path), "bytes": path.stat().st_size, "sha256": digest(path)}


def identity(path: Path, signing_mode: str = "ad-hoc", expected_team: str | None = None) -> dict[str, object]:
    raw = subprocess.run(["/usr/bin/codesign", "-d", "--verbose=4", str(path)], capture_output=True, text=True, check=True)
    values = dict(line.split("=", 1) for line in raw.stderr.splitlines() if "=" in line)
    if signing_mode == "development":
        from signing_policy import context, inspect

        policy = context(signing_mode, expected_team)
        return inspect(path, values["Identifier"], policy)
    match = re.search(r"flags=(0x[0-9a-f]+\([^)]*\))", raw.stderr)
    flags = match.group(1) if match else ""
    if "runtime" not in flags:
        raise ValueError(f"hardened runtime flag required on {path}")
    return {
        "sha256": digest(path),
        "cdhash": values["CDHash"],
        "identifier": values["Identifier"],
        "flags": flags,
        "mode": signing_mode,
        "team": expected_team,
    }


def shell_literal(value: str) -> str:
    assert "'" not in value and "\n" not in value
    return "'" + value + "'"


def prelude() -> str:
    return """#!/bin/sh
set -eu
umask 022
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
unset CDPATH ENV BASH_ENV DYLD_LIBRARY_PATH DYLD_INSERT_LIBRARIES
[ "$(/usr/bin/id -u)" = 0 ] || exit 70
[ "${3:-/}" = / ] || exit 71
protect_directory() {
    [ -d "$1" ] && [ ! -L "$1" ] || exit 72
    [ "$(/usr/bin/stat -f %u "$1")" = 0 ] || exit 73
    permission=$(/usr/bin/stat -f %Lp "$1")
    case "$permission" in *[!0-7]*|'') exit 74 ;; esac
    [ $((0$permission & 0022)) = 0 ] && [ $((0$permission & 06000)) = 0 ] || exit 75
    first=$(/bin/ls -lde "$1")
    case "$first" in *+*) exit 76 ;; esac
}
protect_file() {
    [ -f "$1" ] && [ ! -L "$1" ] || exit 80
    [ "$(/usr/bin/stat -f %u "$1")" = 0 ] && [ "$(/usr/bin/stat -f %l "$1")" = 1 ] || exit 81
    permission=$(/usr/bin/stat -f %Lp "$1")
    case "$permission" in *[!0-7]*|'') exit 82 ;; esac
    [ $((0$permission & 0022)) = 0 ] && [ $((0$permission & 06000)) = 0 ] || exit 82
    first=$(/bin/ls -lde "$1")
    case "$first" in *+*) exit 76 ;; esac
}
"""


def installer_scripts(
    directory: Path,
    release: str,
    helper_identity: dict[str, object],
    manifest_sha: str | None,
    operation: str,
    initial: bool = False,
) -> None:
    version_root, helper = version_paths(release)
    directory.mkdir(parents=True)
    parents = ["/", "/Library", "/Library/Application Support", "/Library/LaunchDaemons"]
    if not initial:
        parents += [
            BASE,
            BASE + "/versions",
            version_root,
            version_root + "/Tideway.app",
            version_root + "/Tideway.app/Contents",
            version_root + "/Tideway.app/Contents/Library",
            version_root + "/Tideway.app/Contents/Library/LaunchServices",
        ]
    pre = prelude() + "".join("protect_directory " + shell_literal(path) + "\n" for path in parents)
    if operation == "finalize":
        if initial:
            state_dir = BASE + "/State"
            snapshot_file = state_dir + "/tun-recovery-snapshot.json"
            old_helper = version_root + "/Tideway.app/Contents/Library/LaunchServices/NativeTUNHelper"
            legacy_dir = "/Library/Application Support/Tideway/NativeTUN"
            pre += "export LANG=C LC_ALL=C\n"
            pre += "# === Safe Legacy Upgrade Cleanup (isolated migration block) ===\n"
            pre += "legacy_base=" + shell_literal(LEGACY_BASE) + "\n"
            pre += "legacy_service=" + shell_literal(LEGACY_SERVICE) + "\n"
            pre += "legacy_daemon=" + shell_literal(LEGACY_DAEMON) + "\n"
            pre += 'legacy_helper="$legacy_base' + LEGACY_HELPER_REL + '"\n'
            pre += 'legacy_state="$legacy_base/State"\n'
            pre += 'set +e\nlegacy_svc_out=$(/bin/launchctl print "system/$legacy_service" 2>&1)\nlegacy_svc_rc=$?\nset -e\n'
            pre += 'if [ -e "$legacy_base" ] || [ -L "$legacy_base" ] || [ -e "$legacy_daemon" ] || [ -L "$legacy_daemon" ] || [ "$legacy_svc_rc" != 113 ]; then\n'
            pre += "    /usr/bin/pkill -TERM -f " + shell_literal(LEGACY_APP_PROCESS_PATTERN) + " 2>/dev/null || true\n"
            pre += "    legacy_wait=0\n"
            pre += '    while [ "$legacy_wait" -lt 25 ]; do\n'
            pre += "        if ! /usr/bin/pgrep -f " + shell_literal(LEGACY_APP_PROCESS_PATTERN) + " >/dev/null 2>&1; then break; fi\n"
            pre += "        /bin/sleep 0.2\n"
            pre += "        legacy_wait=$((legacy_wait + 1))\n"
            pre += "    done\n"
            pre += '    if [ -d "$legacy_state" ] && [ ! -L "$legacy_state" ] && [ -f "$legacy_helper" ] && [ ! -L "$legacy_helper" ] && [ "$(/usr/bin/stat -f %u "$legacy_helper")" = 0 ]; then\n'
            pre += '        "$legacy_helper" --local-service-disable >/dev/null 2>&1 || /bin/launchctl bootout "system/$legacy_service" >/dev/null 2>&1 || true\n'
            pre += "    else\n"
            pre += '        /bin/launchctl bootout "system/$legacy_service" >/dev/null 2>&1 || true\n'
            pre += "    fi\n"
            for legacy_anchor in LEGACY_PF_ANCHORS:
                pre += "    /sbin/pfctl -a " + shell_literal(legacy_anchor) + " -F all >/dev/null 2>&1 || true\n"
            pre += "    legacy_backup=" + shell_literal(LEGACY_BASE + ".backup-") + '"$(/bin/date +%Y%m%d-%H%M%S)"\n'
            pre += '    if [ -e "$legacy_backup" ] || [ -L "$legacy_backup" ]; then\n'
            pre += "        legacy_idx=1\n"
            pre += '        while [ -e "${legacy_backup}-${legacy_idx}" ] || [ -L "${legacy_backup}-${legacy_idx}" ]; do legacy_idx=$((legacy_idx + 1)); done\n'
            pre += '        legacy_backup="${legacy_backup}-${legacy_idx}"\n'
            pre += "    fi\n"
            pre += '    /bin/mkdir -m 0755 "$legacy_backup"\n'
            pre += '    if [ -e "$legacy_base" ] || [ -L "$legacy_base" ]; then\n'
            pre += '        /bin/mv "$legacy_base" "$legacy_backup/XiliuLocal"\n'
            pre += "    fi\n"
            pre += '    if [ -e "$legacy_daemon" ] || [ -L "$legacy_daemon" ]; then\n'
            pre += '        /bin/mv "$legacy_daemon" "$legacy_backup/' + LEGACY_SERVICE + '.plist.bak"\n'
            pre += "    fi\n"
            pre += "fi\n"
            pre += "if [ -L " + shell_literal(LEGACY_APP_LINK) + " ]; then\n"
            pre += "    /bin/rm -f " + shell_literal(LEGACY_APP_LINK) + " >/dev/null 2>&1 || true\n"
            pre += "fi\n"
            pre += "[ ! -e " + shell_literal(legacy_dir) + " ] && [ ! -L " + shell_literal(legacy_dir) + " ] || exit 77\n"
            pre += "set +e\nservice_check=$(/bin/launchctl print " + shell_literal("system/" + SERVICE) + " 2>&1)\nservice_rc=$?\nset -e\n"
            pre += (
                "if [ -e "
                + shell_literal(BASE)
                + " ] || [ -L "
                + shell_literal(BASE)
                + " ] || [ -e "
                + shell_literal(DAEMON)
                + " ] || [ -L "
                + shell_literal(DAEMON)
                + ' ] || [ "$service_rc" != 113 ]; then\n'
            )
            pre += "    /usr/bin/pkill -TERM -f '^/Library/Application Support/TidewayLocal/.*/Contents/MacOS/TidewayApp$' 2>/dev/null || true\n"
            pre += "    wait_tries=0\n"
            pre += '    while [ "$wait_tries" -lt 25 ]; do\n'
            pre += "        if ! /usr/bin/pgrep -f '^/Library/Application Support/TidewayLocal/.*/Contents/MacOS/TidewayApp$' >/dev/null 2>&1; then break; fi\n"
            pre += "        /bin/sleep 0.2\n"
            pre += "        wait_tries=$((wait_tries + 1))\n"
            pre += "    done\n"
            pre += "    old_helper=" + shell_literal(old_helper) + "\n"
            pre += (
                "    if [ -d "
                + shell_literal(state_dir)
                + " ] && [ ! -L "
                + shell_literal(state_dir)
                + ' ] && [ -f "$old_helper" ] && [ ! -L "$old_helper" ] && [ "$(/usr/bin/stat -f %u "$old_helper")" = 0 ]; then\n'
            )
            pre += '        "$old_helper" --local-service-disable || exit 87\n'
            pre += "    else\n"
            pre += "        if [ -f " + shell_literal(snapshot_file) + " ]; then\n"
            pre += '            /usr/bin/grep -q \'"cleaned"[[:space:]]*:[[:space:]]*true\' ' + shell_literal(snapshot_file) + " || exit 87\n"
            pre += "        fi\n"
            pre += "        /bin/launchctl bootout " + shell_literal("system/" + SERVICE) + " >/dev/null 2>&1 || true\n"
            pre += "    fi\n"
            pre += "    backup_dir=" + shell_literal(BASE + ".backup-") + '"$(/bin/date +%Y%m%d-%H%M%S)"\n'
            pre += '    if [ -e "$backup_dir" ] || [ -L "$backup_dir" ]; then\n'
            pre += "        idx=1\n"
            pre += '        while [ -e "${backup_dir}-${idx}" ] || [ -L "${backup_dir}-${idx}" ]; do idx=$((idx + 1)); done\n'
            pre += '        backup_dir="${backup_dir}-${idx}"\n'
            pre += "    fi\n"
            pre += '    /bin/mkdir -m 0755 "$backup_dir"\n'
            pre += "    if [ -e " + shell_literal(BASE) + " ] || [ -L " + shell_literal(BASE) + " ]; then\n"
            pre += "        /bin/mv " + shell_literal(BASE) + ' "$backup_dir/TidewayLocal"\n'
            pre += "    fi\n"
            pre += "    if [ -e " + shell_literal(DAEMON) + " ] || [ -L " + shell_literal(DAEMON) + " ]; then\n"
            pre += "        /bin/mv " + shell_literal(DAEMON) + ' "$backup_dir/' + SERVICE + '.plist.bak"\n'
            pre += "    fi\n"
            pre += "    /bin/launchctl enable " + shell_literal("system/" + SERVICE) + " >/dev/null 2>&1 || true\n"
            pre += "fi\n"
            pre += "# Prune combined TidewayLocal.backup-* and legacy backups so at most 1 latest backup remains\n"
            pre += "kept_backups=0\n"
            pre += '(/bin/ls -1dt ' + shell_literal(BASE + ".backup-") + '* ' + shell_literal(LEGACY_BASE + ".backup-") + '* 2>/dev/null || true) | while IFS= read -r old_backup; do\n'
            pre += '    [ -n "$old_backup" ] || continue\n'
            pre += '    [ -d "$old_backup" ] && [ ! -L "$old_backup" ] || continue\n'
            pre += '    kept_backups=$((kept_backups + 1))\n'
            pre += '    if [ "$kept_backups" -le 1 ]; then continue; fi\n'
            pre += '    case "$old_backup" in\n'
            pre += '        ' + shell_literal(BASE + ".backup-") + '?*|' + shell_literal(LEGACY_BASE + ".backup-") + '?*)\n'
            pre += '            /bin/chmod -RN "$old_backup" >/dev/null 2>&1 || true\n'
            pre += '            /bin/rm -rf "$old_backup" >/dev/null 2>&1 || true\n'
            pre += '            ;;\n'
            pre += '    esac\n'
            pre += 'done\n'
            pre += "[ ! -e " + shell_literal(BASE) + " ] && [ ! -L " + shell_literal(BASE) + " ] || exit 77\n"
        pre += "[ ! -e " + shell_literal(DAEMON) + " ] && [ ! -L " + shell_literal(DAEMON) + " ] || exit 78\n"
        pre += "set +e\nservice_result=$(/bin/launchctl print " + shell_literal("system/" + SERVICE) + " 2>&1)\nservice_exit=$?\nset -e\n"
        pre += '[ "$service_exit" = 113 ] || exit 79\ncase "$service_result" in *' + shell_literal('Could not find service "' + SERVICE + '" in domain for system') + "*) ;; *) exit 79 ;; esac\n"
        if initial:
            pre += "/bin/mkdir -m 0755 " + shell_literal(BASE) + "\n"
    else:
        pre += "[ -f " + shell_literal(helper) + " ] && [ ! -L " + shell_literal(helper) + " ] || exit 80\n"
    (directory / "preinstall").write_text(pre, encoding="utf-8")

    post = prelude() + "".join(
        "protect_directory " + shell_literal(path) + "\n"
        for path in parents + [BASE, BASE + "/versions", version_root]
    )
    if initial and operation == "finalize":
        target_app = version_root + "/Tideway.app"
        post += "# Apply Apple File System Compression (AFSC) BEFORE helper service finalization\n"
        post += "apply_afsc_compression() {\n"
        post += "    src_app=" + shell_literal(target_app) + "\n"
        post += "    stage_root=" + shell_literal(BASE) + "/.afsc-stage-$$\n"
        post += '    staged_app="$stage_root/Tideway.app"\n'
        post += '    old_app="$stage_root/Tideway.app.uncompressed"\n'
        post += '    /bin/rm -rf "$stage_root" >/dev/null 2>&1 || true\n'
        post += '    /bin/mkdir -m 0700 "$stage_root" || return 1\n'
        post += '    if ! (/usr/bin/ditto -c --norsrc "$src_app" - | /usr/bin/ditto -x --hfsCompression - "$staged_app"); then\n'
        post += '        /bin/rm -rf "$stage_root" >/dev/null 2>&1 || true\n'
        post += '        return 1\n'
        post += '    fi\n'
        post += '    /usr/sbin/chown -Rh 0:0 "$staged_app" || { /bin/rm -rf "$stage_root" >/dev/null 2>&1 || true; return 1; }\n'
        post += '    /bin/chmod -RN "$staged_app" >/dev/null 2>&1 || true\n'
        post += '    /usr/bin/find "$staged_app" -type d -exec /bin/chmod 0755 {} + || { /bin/rm -rf "$stage_root" >/dev/null 2>&1 || true; return 1; }\n'
        post += '    /usr/bin/find "$staged_app" -type f -perm +0111 -exec /bin/chmod 0755 {} + || { /bin/rm -rf "$stage_root" >/dev/null 2>&1 || true; return 1; }\n'
        post += '    /usr/bin/find "$staged_app" -type f ! -perm +0111 -exec /bin/chmod 0644 {} + || { /bin/rm -rf "$stage_root" >/dev/null 2>&1 || true; return 1; }\n'
        post += '    staged_helper="$staged_app/Contents/Library/LaunchServices/NativeTUNHelper"\n'
        post += '    staged_sha=$(/usr/bin/shasum -a 256 "$staged_helper" 2>/dev/null || true)\n'
        post += '    if [ "${staged_sha%% *}" != ' + shell_literal(str(helper_identity["sha256"])) + ' ]; then\n'
        post += '        /bin/rm -rf "$stage_root" >/dev/null 2>&1 || true\n'
        post += '        return 1\n'
        post += '    fi\n'
        post += '    if ! /usr/bin/codesign --verify --deep --strict "$staged_app" >/dev/null 2>&1; then\n'
        post += '        /bin/rm -rf "$stage_root" >/dev/null 2>&1 || true\n'
        post += '        return 1\n'
        post += '    fi\n'
        post += '    if /bin/mv "$src_app" "$old_app"; then\n'
        post += '        if /bin/mv "$staged_app" "$src_app"; then\n'
        post += '            /bin/rm -rf "$stage_root" >/dev/null 2>&1 || true\n'
        post += '            return 0\n'
        post += '        else\n'
        post += '            /bin/mv "$old_app" "$src_app" >/dev/null 2>&1 || true\n'
        post += '        fi\n'
        post += '    fi\n'
        post += '    /bin/rm -rf "$stage_root" >/dev/null 2>&1 || true\n'
        post += '    return 1\n'
        post += "}\n"
        post += "apply_afsc_compression || true\n"
    post += "".join(
        "protect_directory " + shell_literal(path) + "\n"
        for path in [
            version_root + "/Tideway.app",
            version_root + "/Tideway.app/Contents",
            version_root + "/Tideway.app/Contents/Library",
            version_root + "/Tideway.app/Contents/Library/LaunchServices",
        ]
    )
    post += "protect_file " + shell_literal(helper) + "\n"
    post += 'actual=$(/usr/bin/shasum -a 256 ' + shell_literal(helper) + '); [ "${actual%% *}" = ' + shell_literal(str(helper_identity["sha256"])) + " ] || exit 83\n"
    from signing_policy import context, requirement as code_requirement

    requirement = "=" + code_requirement(SERVICE, str(helper_identity["cdhash"]), context(str(helper_identity.get("mode", "ad-hoc")), helper_identity.get("team")))
    post += "/usr/bin/codesign --verify --strict -R " + shell_literal(requirement) + " " + shell_literal(helper) + " || exit 84\n"
    if manifest_sha:
        post += "protect_file " + shell_literal(version_root + "/Installation.json") + "\n"
        post += 'actual=$(/usr/bin/shasum -a 256 ' + shell_literal(version_root + "/Installation.json") + '); [ "${actual%% *}" = ' + shell_literal(manifest_sha) + " ] || exit 86\n"
    if initial:
        app_link = "/Applications/Tideway.app"
        target_app = version_root + "/Tideway.app"
        post += shell_literal(helper) + " " + shell_literal("--local-service-" + operation) + "\n"
        post += "if [ ! -e " + shell_literal(app_link) + " ] || [ -L " + shell_literal(app_link) + " ]; then\n"
        post += "    /bin/ln -sfn " + shell_literal(target_app) + " " + shell_literal(app_link) + "\n"
        post += "fi\n"
        post += "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f " + shell_literal(target_app) + " >/dev/null 2>&1 || true\n"
    else:
        post += "exec " + shell_literal(helper) + " " + shell_literal("--local-service-" + operation) + "\n"
    (directory / "postinstall").write_text(post, encoding="utf-8")
    for path in directory.iterdir():
        path.chmod(0o755)
        run("/bin/sh", "-n", str(path))


PROTECTED_PREFIXES = ("/library/", "/applications/", "/system/")


def _normalize_macos_alias(raw: str | Path, label: str) -> Path:
    raw_str = str(raw)
    if raw_str.startswith("//"):
        raise ValueError(f"Refusing noncanonical leading '//' in {label}: {raw}")
    raw_path = Path(raw_str)
    if ".." in raw_path.parts:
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


def _validate_destination(raw: str) -> Path:
    dest_norm = _normalize_macos_alias(raw, "destination")
    if _is_protected_path(dest_norm):
        raise ValueError(f"Refusing protected destination path: {dest_norm}")
    _ensure_no_symlinks_in_chain(dest_norm, "destination")
    dest_resolved = dest_norm.resolve()
    if _is_protected_path(dest_resolved):
        raise ValueError(f"Refusing protected destination path: {dest_resolved}")
    if dest_norm.exists() or dest_resolved.exists():
        raise ValueError(f"Destination already exists (refusing overwrite): {dest_resolved}")
    return dest_resolved


def _validate_input_path(raw: str, label: str) -> Path:
    norm = _normalize_macos_alias(raw, label)
    _ensure_no_symlinks_in_chain(norm, label)
    if norm.is_symlink():
        raise ValueError(f"Refusing symlink in {label}: {norm}")
    return norm.resolve()


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--products")
    p.add_argument("--destination", required=True)
    p.add_argument("--release", default=default_release(), help="Versioned release folder name under TidewayLocal/versions/")
    p.add_argument("--signing-mode", choices=["ad-hoc", "development"], default="ad-hoc")
    p.add_argument("--expected-team")
    p.add_argument("--signed-app")
    p.add_argument("--workflow")
    p.add_argument("--final-package")
    p.add_argument("--script-worker")
    p.add_argument("--native-core-worker")
    args = p.parse_args()

    release = validate_release(args.release)
    version_root, helper_path = version_paths(release)

    if args.signing_mode == "development":
        if not (args.signed_app and args.expected_team):
            p.error("development mode requires --signed-app and --expected-team")
        if args.products:
            p.error("development mode consumes a validated signed app, not raw --products")
        spec_val = importlib.util.spec_from_file_location("validate_signed_app", ROOT / "scripts/validate_signed_app.py")
        val_mod = importlib.util.module_from_spec(spec_val)
        assert spec_val is not None and spec_val.loader is not None
        spec_val.loader.exec_module(val_mod)
        app_src = _validate_input_path(args.signed_app, "signed-app")
        delivery = _validate_destination(args.destination)
        report = val_mod.validate_bundle(
            app_src,
            mode="signed",
            expected_team=args.expected_team,
        )
        if not report["passed"]:
            raise ValueError(f"signed app failed validation: {report['errors']}")
        delivery.mkdir(parents=True, exist_ok=False)
        app = delivery / "Tideway.app"
        clone_tree(app_src, app, symlinks=False)
    else:
        if not args.products or args.expected_team or args.signed_app or args.workflow or args.final_package:
            p.error("ad-hoc requires --products only; signed inputs require --signing-mode development")
        products = _validate_input_path(args.products, "products")
        if not products.is_dir():
            raise ValueError(f"Expected non-symlink products directory: {products}")
        script_worker = _validate_input_path(args.script_worker, "script-worker") if args.script_worker else None
        delivery = _validate_destination(args.destination)
        product_sources: dict[str, Path] = {}
        for name in ("TidewayApp", "NativeRuntimeAgent", "NativeTUNHelper", "ScriptWorker"):
            src = script_worker if (name == "ScriptWorker" and script_worker is not None) else (products / name)
            if src.is_symlink() or not src.is_file():
                raise ValueError(f"Expected regular non-symlink build product: {src}")
            product_sources[name] = src
        delivery.mkdir(parents=True, exist_ok=False)
        spec = importlib.util.spec_from_file_location("release_packager", ROOT / "scripts/package_release_candidate.py")
        module = importlib.util.module_from_spec(spec)
        assert spec is not None and spec.loader is not None
        spec.loader.exec_module(module)
        staged_products = delivery / "_products_stage"
        candidate_stage = delivery / "_candidate_stage"
        try:
            staged_products.mkdir(parents=True)
            for name, src in product_sources.items():
                clone_file(src, staged_products / name, mode=0o755)
            staging_team = os.environ.get("TIDEWAY_DEVELOPMENT_TEAM", "").strip()
            if not staging_team:
                xcconfig = ROOT / "Packaging/AppleDevelopment/Team.xcconfig"
                if xcconfig.is_file():
                    m = re.search(r"^\s*DEVELOPMENT_TEAM\s*=\s*([A-Z0-9]{10})\b", xcconfig.read_text(encoding="utf-8", errors="ignore"), re.MULTILINE)
                    if m:
                        staging_team = m.group(1)
            module.build_candidate(
                products_dir=staged_products,
                destination=candidate_stage,
                expected_team=staging_team or "LOCALADHOC",
                release=release,
                previous_release="current",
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
                {
                    "release": release,
                    "installedApp": version_root + "/Tideway.app",
                    "service": SERVICE,
                    "installerFile": "Tideway-local-install.pkg",
                    "requiresDeveloperCertificate": False,
                    "initialTUNApply": False,
                },
                indent=2,
            )
            + "\n",
            encoding="utf-8",
        )
        run("/usr/bin/codesign", "--force", "--sign", "-", "--identifier", info["CFBundleIdentifier"], "--options", "runtime", "--timestamp=none", str(app))
        run("/usr/bin/codesign", "--verify", "--deep", "--strict", str(app))

    relative = {
        "app": "Contents/MacOS/TidewayApp",
        "coreworker": "Contents/Helpers/NativeCoreWorker",
        "agent": "Contents/XPCServices/NativeRuntimeAgent.xpc/Contents/MacOS/NativeRuntimeAgent",
        "helper": "Contents/Library/LaunchServices/NativeTUNHelper",
    }
    if not (app / "Contents/Helpers/NativeCoreWorker").is_file():
        raise ValueError("Missing required unified NativeCoreWorker at Contents/Helpers/NativeCoreWorker")
    identities = {}
    for name, rel in relative.items():
        inspected = dict(identity(app / rel, args.signing_mode, args.expected_team))
        inspected["path"] = "Tideway.app/" + rel
        identities[name] = inspected

    work = delivery / "installer-work"
    payload = work / "payload"
    stage_version = payload / "versions" / release
    stage_version.mkdir(parents=True)
    clone_tree(app, stage_version / "Tideway.app", symlinks=False)
    management = stage_version / "Management"
    management.mkdir()
    for operation in ["disable", "enable", "finalize"]:
        scripts = work / ("scripts-" + operation)
        installer_scripts(scripts, release, identities["helper"], None, operation)
        run(
            "/usr/bin/pkgbuild",
            "--nopayload",
            "--scripts",
            str(scripts),
            "--install-location",
            "/",
            "--identifier",
            f"local.tideway.native.service.{operation}.{release}",
            "--version",
            "1",
            str(management / (operation + ".pkg")),
        )
        clone_file(management / (operation + ".pkg"), delivery / ("Tideway-local-service-" + operation + ".pkg"), preserve_stat=True)

    daemon = stage_version / "Service" / (SERVICE + ".plist")
    daemon.parent.mkdir(parents=True)
    definition = {
        "Label": SERVICE,
        "ProgramArguments": [helper_path],
        "UserName": "root",
        "MachServices": {SERVICE: True},
        "RunAtLoad": True,
        "ProcessType": "Interactive",
        "ExitTimeOut": 35,
        "Umask": 0o077,
    }
    daemon.write_bytes(plistlib.dumps(definition))
    for path in payload.rglob("*"):
        assert not path.is_symlink(), str(path)
        if path.is_dir():
            path.chmod(0o755)
        else:
            path.chmod(0o755 if path.stat().st_mode & 0o111 else 0o644)

    files = {str(path.relative_to(stage_version)): {"bytes": path.stat().st_size, "sha256": digest(path), "mode": path.stat().st_mode & 0o777} for path in stage_version.rglob("*") if path.is_file()}
    directories = {str(path.relative_to(stage_version)): path.stat().st_mode & 0o777 for path in stage_version.rglob("*") if path.is_dir()}
    manifest = {
        "format": 1,
        "release": release,
        "service": SERVICE,
        "files": files,
        "directories": directories,
        "components": {
            name: {
                "path": item["path"],
                "identifier": str(item["identifier"]),
                "sha256": str(item["sha256"]),
                "cdhash": str(item["cdhash"]),
            }
            for name, item in identities.items()
        },
        "daemonSHA256": digest(daemon),
    }
    manifest_path = stage_version / "Installation.json"
    manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    manifest_path.chmod(0o644)

    scripts = work / "scripts-install"
    installer_scripts(scripts, release, identities["helper"], digest(manifest_path), "finalize", initial=True)
    components = work / "components.plist"
    run("/usr/bin/pkgbuild", "--analyze", "--root", str(payload), str(components))
    definitions = plistlib.loads(components.read_bytes())
    for item in definitions:
        item["BundleIsRelocatable"] = False
        item["BundleHasStrictIdentifier"] = True
        item["BundleIsVersionChecked"] = True
    components.write_bytes(plistlib.dumps(definitions))
    installer = delivery / "Tideway-local-install.pkg"
    run(
        "/usr/bin/pkgbuild",
        "--root",
        str(payload),
        "--scripts",
        str(scripts),
        "--component-plist",
        str(components),
        "--install-location",
        BASE,
        "--ownership",
        "recommended",
        "--min-os-version",
        "13.0",
        "--compression",
        "latest",
        "--identifier",
        f"local.tideway.native.local-install.{release}",
        "--version",
        "1",
        str(installer),
    )
    with tempfile.TemporaryDirectory(prefix="tideway-pkg-expand-") as expand_tmp:
        expanded = Path(expand_tmp) / "expanded"
        run("/usr/sbin/pkgutil", "--expand-full", str(installer), str(expanded))
        expanded_app = expanded / "Payload" / "versions" / release / "Tideway.app"
        if not expanded_app.is_dir():
            raise RuntimeError(f"expanded installer missing expected app bundle: {expanded_app}")
    receipt = {
        "packet": "LOCAL-SELF-USE-TUN",
        "release": release,
        "app": str(app),
        "identities": identities,
        "installer": pin(installer),
        "managementPackages": {name: pin(delivery / ("Tideway-local-service-" + name + ".pkg")) for name in ["disable", "enable", "finalize"]},
        "manifest": pin(manifest_path),
        "daemonTemplate": pin(daemon),
        "installLocation": BASE,
        "exactPaths": {"installationRoot": BASE, "versionRoot": version_root, "App": version_root + "/Tideway.app", "stateRoot": BASE + "/State", "daemon": DAEMON, "service": SERVICE},
        "expanded": None,
        "expandedVerified": True,
        "pkgCompression": "latest-pbzx-min-macos-13.0",
        "backupRetentionMax": 1,
        "postinstallAFSCEnabled": True,
        "signingMode": args.signing_mode,
        "installerSigned": False,
        "privateKeyOperations": False,
        "installed": False,
        "registered": False,
    }
    (delivery / "local-package.json").write_text(json.dumps(receipt, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(receipt, ensure_ascii=False))


if __name__ == "__main__":
    main()
