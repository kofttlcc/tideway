#!/usr/bin/env python3
"""Manifest-driven local version update packager; never installs or runs helpers.

Computes and verifies live SHA-256 and CDHash pins against Vendor/product-core.json,
the inspected signed package receipt, and (when provided) the previous release's
Installation.json manifest.
"""

from __future__ import annotations

import argparse
import datetime
import hashlib
import json
import os
import plistlib
import re
import stat
import subprocess
import sys
from pathlib import Path

if str(Path(__file__).resolve().parent) not in sys.path:
    sys.path.insert(0, str(Path(__file__).resolve().parent))
from _apfs_cow import clone_file
from package_local_self_use import prelude, shell_literal
from signing_policy import context, inspect, requirement as signing_requirement

BASE = "/Library/Application Support/XiliuLocal"
SERVICE = "local.xiliu.native.tunhelper"
DAEMON = "/Library/LaunchDaemons/" + SERVICE + ".plist"
RELEASE_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{1,63}$")
RELATIVE = {
    "app": "Contents/MacOS/XiliuApp",
    "core": "Contents/Resources/native-sing-box",
    "agent": "Contents/XPCServices/NativeRuntimeAgent.xpc/Contents/MacOS/NativeRuntimeAgent",
    "helper": "Contents/Library/LaunchServices/NativeTUNHelper",
}
PREPARATION_ROOT = Path(__file__).resolve().parents[1]


def require(condition: bool, message: str) -> None:
    if not condition:
        raise ValueError(message)


def sha(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def canonical_path(value: str) -> Path:
    path = Path(os.path.abspath(value))
    require(str(path) == os.path.normpath(str(value)) and ".." not in Path(value).parts, "noncanonical path")
    for parent in [path, *path.parents]:
        require(not parent.is_symlink(), "symlink path or ancestor")
    return path


def stamp(value: os.stat_result) -> tuple:
    return (
        value.st_dev,
        value.st_ino,
        value.st_uid,
        value.st_gid,
        value.st_mode,
        value.st_nlink,
        value.st_size,
        value.st_mtime_ns,
        value.st_ctime_ns,
    )


def read_regular(path: Path | str, limit: int | None = None) -> bytes:
    path = canonical_path(str(path))
    require(path.suffix.lower() not in {".key", ".pem", ".p12", ".pfx"}, "key material excluded before read")
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    try:
        before = os.fstat(fd)
        require(stat.S_ISREG(before.st_mode) and before.st_nlink == 1, "regular single-link file required")
        require(before.st_mode & 0o6022 == 0, "writable or special file mode")
        if limit is not None:
            require(0 <= before.st_size <= limit, "file exceeds bound")
        parts = []
        while True:
            block = os.read(fd, 1024 * 1024)
            if not block:
                break
            parts.append(block)
        data = b"".join(parts)
        require(len(data) == before.st_size and stamp(before) == stamp(os.fstat(fd)), "file changed during read")
        require(stamp(before) == stamp(os.stat(path, follow_symlinks=False)), "file path replaced during read")
        return data
    finally:
        os.close(fd)


def inventory(root: Path | str) -> tuple[dict, dict]:
    root = canonical_path(str(root))
    before = root.lstat()
    require(stat.S_ISDIR(before.st_mode) and before.st_mode & 0o6022 == 0, "unsafe inventory directory")
    files, directories = {}, {}
    for directory, names, leaves in os.walk(root, followlinks=False):
        names.sort()
        leaves.sort()
        base = Path(directory)
        for name in names:
            path = base / name
            require(not path.is_symlink(), "inventory directory symlink")
            value = path.lstat()
            require(stat.S_ISDIR(value.st_mode) and value.st_mode & 0o6022 == 0, "unsafe child directory")
            relative = str(path.relative_to(root))
            require(relative not in {"State", "Updates"} and not relative.startswith(("State/", "Updates/")), "mutable State/update payload prohibited")
            directories[relative] = stat.S_IMODE(value.st_mode)
        for name in leaves:
            path = base / name
            data = read_regular(path)
            files[str(path.relative_to(root))] = {"bytes": len(data), "sha256": sha(data), "mode": stat.S_IMODE(path.lstat().st_mode)}
            require(len(files) < 2000, "inventory file count exceeded")
    after = root.lstat()
    require(stamp(before) == stamp(after), "inventory root changed")
    return files, directories


def default_release() -> str:
    return "1.14.2-local-" + datetime.datetime.now().strftime("%Y%m%d")


def metadata_template(
    mode: str = "ad-hoc",
    team: str | None = None,
    release: str | None = None,
    previous_release: str | None = None,
) -> dict[str, object]:
    context(mode, team)
    rel = release or default_release()
    require(RELEASE_RE.fullmatch(rel) is not None, f"invalid release: {rel!r}")
    if previous_release:
        require(RELEASE_RE.fullmatch(previous_release) is not None, f"invalid previousRelease: {previous_release!r}")
    version_root = BASE + "/versions/" + rel
    tmpl: dict[str, object] = {
        "release": rel,
        "installedApp": version_root + "/Xiliu.app",
        "service": SERVICE,
        "installerFile": "Xiliu-local-update.pkg",
        "requiresDeveloperCertificate": mode == "development",
        "initialTUNApply": False,
        "updateOnly": True,
    }
    if previous_release:
        tmpl["previousRelease"] = previous_release
    return tmpl


def validate_preparation(value: dict, mode: str = "ad-hoc", team: str | None = None) -> tuple[str, str | None]:
    rel = value.get("release")
    prev = value.get("previousRelease")
    require(isinstance(rel, str) and RELEASE_RE.fullmatch(rel) is not None, "LocalInstallPreparation missing valid release")
    expected = metadata_template(mode, team, release=rel, previous_release=prev)
    require(value == expected, "LocalInstallPreparation does not match dynamic release metadata")
    return rel, prev


def validate_final_pins(package: dict, expected: dict, app: Path, mode: str = "ad-hoc", team: str | None = None) -> dict:
    context(mode, team)
    identities = package.get("identities")
    require(isinstance(identities, dict), "final component pins required")
    if "App" in package:
        require(package.get("App") == str(app), "final package App path mismatch")
    layouts = dict(RELATIVE)
    if (app / "Contents/Helpers/NativeCoreWorker").is_file() or "worker" in identities:
        layouts["worker"] = "Contents/Helpers/NativeCoreWorker"
    if "scriptWorker" in identities or (app / "Contents/Resources/ScriptWorker.app/Contents/MacOS/ScriptWorker").is_file():
        if "worker" not in layouts and "scriptWorker" in identities:
            layouts["scriptWorker"] = "Contents/Resources/ScriptWorker.app/Contents/MacOS/ScriptWorker"
    for key in list(layouts):
        require(key in identities, f"missing component identity {key}")
    for name, relative in layouts.items():
        pin = identities[name]
        require(pin.get("path") == str(app / relative), f"final component exact path mismatch: {name}")
        require(re.fullmatch("[0-9a-f]{64}", pin.get("sha256", "")) is not None, "SHA pin missing")
        require(re.fullmatch("[0-9a-f]{40}", pin.get("cdhash", "")) is not None, "CDHash pin missing")
        require(type(pin.get("bytes")) is int and pin["bytes"] > 0, "final byte count missing")
        if name in expected and expected[name].get("sha256"):
            require(
                pin["sha256"] == expected[name]["sha256"] and pin["cdhash"] == expected[name]["cdhash"],
                f"mandatory final pins differ from package: {name}",
            )
        if mode == "development":
            require(pin.get("mode") == mode and pin.get("team") == team, "mixed signing policy in final package")
    require(identities["app"].get("identifier") == "local.xiliu.app.native.development", "fixed App identifier")
    require(identities["core"].get("identifier") == "local.xiliu.native.core", "fixed core identifier")
    require(identities["helper"].get("identifier") == SERVICE, "fixed helper identifier")
    if "agent" in expected and expected["agent"].get("identifier"):
        require(identities["agent"]["identifier"] == expected["agent"]["identifier"], "mandatory agent identifier mismatch")
    if mode == "development":
        require(package.get("phase") == "validated-final" and package.get("mode") == mode and package.get("team") == team, "final development validation required")
    return identities


def validate_runtime(runtime: dict, tun: dict, identities: dict, product_core: dict) -> None:
    require(runtime.get("coreSHA256") == identities["core"]["sha256"], "runtime coreSHA256 differs from packaged core")
    require(runtime.get("coreOriginalSHA256") == product_core["coreSHA256"], "runtime coreOriginalSHA256 differs from Vendor/product-core.json")
    require(runtime.get("serviceName") == identities["agent"]["identifier"], "runtime agent identifier mismatch")
    require(runtime.get("coreVersion") == product_core["baseVersion"], "runtime coreVersion differs from Vendor/product-core.json")
    require(runtime.get("adapterVersion") == "native-executable-1" and runtime.get("fixtureMode") is False, "ordinary native runtime profile required")
    require(tun.get("format") == 1 and tun.get("agentIdentifier") == identities["agent"]["identifier"], "TUN metadata identity mismatch")
    for name in ["core", "agent", "helper"]:
        require(tun.get(name + "SHA256") == identities[name]["sha256"] and tun.get(name + "CDHash") == identities[name]["cdhash"], f"TUN {name} pairing changed")
    if "worker" in identities and "workerSHA256" in tun:
        require(tun.get("workerSHA256") == identities["worker"]["sha256"] and tun.get("workerCDHash") == identities["worker"]["cdhash"], "TUN worker pairing changed")


def run(*arguments: str) -> str:
    result = subprocess.run(arguments, capture_output=True, text=True)
    require(result.returncode == 0, "delivery tool failed: " + arguments[0] + ": " + result.stderr)
    return result.stdout


def check_code(path: Path, pin: dict, mode: str = "ad-hoc", team: str | None = None) -> None:
    actual = inspect(path, pin["identifier"], context(mode, team))
    require(all(actual[key] == pin[key] for key in ["bytes", "sha256", "identifier", "cdhash"]), "final executable identity changed")


def hash_guard(path: str, digest_hex: str) -> str:
    return 'protect_file ' + shell_literal(path) + '\nactual=$(/usr/bin/shasum -a 256 ' + shell_literal(path) + '); [ "${actual%% *}" = ' + shell_literal(digest_hex) + ' ] || exit 83\n'


def scripts_text(
    operation: str,
    release: str,
    helper: dict,
    manifest_sha: str | None = None,
    payload: bool = False,
    prev_release: str | None = None,
    prev_manifest_path: Path | None = None,
) -> dict[str, str]:
    require(operation in {"update", "rollback", "disable", "enable"}, "fixed operation only")
    version_root = BASE + "/versions/" + release
    helper_bin = version_root + "/Xiliu.app/Contents/Library/LaunchServices/NativeTUNHelper"
    parents = ["/", "/Library", "/Library/Application Support", "/Library/LaunchDaemons", BASE, BASE + "/versions"]
    common = prelude() + "".join("protect_directory " + shell_literal(path) + "\n" for path in parents)
    pre = common
    if payload:
        require(operation == "update", "payload only for update operation")
        pre += "[ ! -e " + shell_literal(version_root) + " ] && [ ! -L " + shell_literal(version_root) + " ] || exit 88\n"
        if prev_release:
            old_version = BASE + "/versions/" + prev_release
            pre += "protect_directory " + shell_literal(old_version) + "\n"
            if prev_manifest_path is not None:
                prev_raw = read_regular(prev_manifest_path, 4 * 1024 * 1024)
                prev_manifest = json.loads(prev_raw)
                old_helper = prev_manifest["components"]["helper"]
                old_helper_path = old_version + "/" + old_helper["path"]
                pre += hash_guard(old_version + "/Installation.json", sha(prev_raw))
                pre += hash_guard(DAEMON, prev_manifest["daemonSHA256"])
                pre += hash_guard(old_helper_path, old_helper["sha256"])
                old_req = f'=identifier "{SERVICE}" and cdhash H"{old_helper["cdhash"]}"'
                pre += "/usr/bin/codesign --verify --strict -R " + shell_literal(old_req) + " " + shell_literal(old_helper_path) + " || exit 84\n"
    else:
        pre += "protect_directory " + shell_literal(version_root) + "\n"

    post = common + "".join(
        "protect_directory " + shell_literal(path) + "\n"
        for path in [
            version_root,
            version_root + "/Xiliu.app",
            version_root + "/Xiliu.app/Contents",
            version_root + "/Xiliu.app/Contents/Library",
            version_root + "/Xiliu.app/Contents/Library/LaunchServices",
        ]
    )
    post += hash_guard(helper_bin, helper["sha256"])
    requirement = "=" + signing_requirement(SERVICE, helper["cdhash"], context(helper.get("mode", "ad-hoc"), helper.get("team")))
    post += "/usr/bin/codesign --verify --strict -R " + shell_literal(requirement) + " " + shell_literal(helper_bin) + " || exit 84\n"
    if manifest_sha:
        post += hash_guard(version_root + "/Installation.json", manifest_sha)
    post += "exec " + shell_literal(helper_bin) + " " + shell_literal("--local-service-" + operation) + "\n"
    return {"preinstall": pre, "postinstall": post}


def write_scripts(directory: Path, texts: dict[str, str]) -> None:
    directory.mkdir(parents=True, exist_ok=False)
    for name, text in texts.items():
        path = directory / name
        path.write_text(text, encoding="utf-8")
        path.chmod(0o755)
        run("/bin/sh", "-n", str(path))


def copy_inventory(source: Path, destination: Path, files: dict, directories: dict) -> None:
    destination.mkdir(parents=True, exist_ok=False)
    for relative, mode in sorted(directories.items(), key=lambda item: (item[0].count("/"), item[0])):
        path = destination / relative
        path.mkdir(exist_ok=False)
        path.chmod(mode)
    for relative, record in sorted(files.items()):
        src_file = source / relative
        raw = read_regular(src_file)
        require(sha(raw) == record["sha256"] and len(raw) == record["bytes"], "source changed before payload copy")
        path = destination / relative
        require(not path.exists() and not path.is_symlink(), "payload destination file already exists")
        clone_file(src_file, path, mode=record["mode"])
    require(inventory(destination) == (files, directories), "copied payload inventory mismatch")


def build_delivery(args: argparse.Namespace) -> dict[str, object]:
    app = canonical_path(args.sealed_app)
    package_path = canonical_path(args.final_package)
    require(app.name == "Xiliu.app" and app.is_relative_to(PREPARATION_ROOT) and package_path.is_relative_to(PREPARATION_ROOT), "owned candidate inputs inside workspace required")

    mode = getattr(args, "signing_mode", "ad-hoc")
    team = getattr(args, "expected_team", None)
    policy = context(mode, team)

    expected = {name: {"sha256": getattr(args, name + "_sha256"), "cdhash": getattr(args, name + "_cdhash")} for name in ["app", "agent", "helper"]}
    if getattr(args, "core_sha256", None) and getattr(args, "core_cdhash", None):
        expected["core"] = {"sha256": args.core_sha256, "cdhash": args.core_cdhash}
    expected["agent"]["identifier"] = args.agent_identifier

    package_bytes = read_regular(package_path, 8 * 1024 * 1024)
    package = json.loads(package_bytes)
    identities = validate_final_pins(package, expected, app, mode, team)

    resources = app / "Contents/Resources"
    prep = json.loads(read_regular(resources / "LocalInstallPreparation.json", 16 * 1024))
    new_release, prep_prev = validate_preparation(prep, mode, team)
    if args.release:
        require(args.release == new_release, "--release differs from LocalInstallPreparation.json")
    prev_release = args.previous_release or prep_prev

    require(plistlib.loads(read_regular(app / "Contents/Info.plist", 1024 * 1024)).get("XiliuTUNInstallationMode") == "local", "local installation mode required")

    product_core = json.loads(read_regular(PREPARATION_ROOT / "Vendor/product-core.json", 1024 * 1024))
    runtime = json.loads(read_regular(resources / "NativeRuntime.json", 1024 * 1024))
    tun = json.loads(read_regular(resources / "NativeTUN.json", 16 * 1024))
    validate_runtime(runtime, tun, identities, product_core)

    files, directories = inventory(app)
    for name, pin_item in identities.items():
        if name in RELATIVE:
            check_code(app / RELATIVE[name], pin_item, mode, team)
        elif name == "worker":
            check_code(app / "Contents/Helpers/NativeCoreWorker", pin_item, mode, team)
    run("/usr/bin/codesign", "--verify", "--deep", "--strict", str(app))

    delivery = canonical_path(args.destination)
    require(delivery.is_relative_to(PREPARATION_ROOT), "isolated preparation output inside workspace required")
    require(not str(delivery).startswith(("/Library/", "/Applications/", "/System/")), "delivery must be isolated preparation output")
    delivery.mkdir(parents=True, exist_ok=False)

    version_root = BASE + "/versions/" + new_release
    helper_bin = version_root + "/Xiliu.app/Contents/Library/LaunchServices/NativeTUNHelper"
    prev_manifest_path = canonical_path(args.previous_manifest) if args.previous_manifest else None

    work = delivery / "installer-work"
    version = work / "payload"
    version.mkdir(parents=True)
    copy_inventory(app, version / "Xiliu.app", files, directories)
    management = version / "Management"
    management.mkdir(mode=0o755)
    for operation in ["disable", "enable", "update", "rollback"]:
        scripts = work / ("scripts-" + operation)
        write_scripts(scripts, scripts_text(operation, new_release, identities["helper"]))
        run(
            "/usr/bin/pkgbuild",
            "--nopayload",
            "--scripts",
            str(scripts),
            "--install-location",
            "/",
            "--identifier",
            f"local.xiliu.native.service.{operation}.{new_release}",
            "--version",
            "1",
            str(management / (operation + ".pkg")),
        )

    daemon = version / "Service" / (SERVICE + ".plist")
    daemon.parent.mkdir(mode=0o755)
    daemon.write_bytes(
        plistlib.dumps(
            {
                "Label": SERVICE,
                "ProgramArguments": [helper_bin],
                "UserName": "root",
                "MachServices": {SERVICE: True},
                "RunAtLoad": True,
                "ProcessType": "Interactive",
                "ExitTimeOut": 35,
                "Umask": 0o077,
            }
        )
    )
    daemon.chmod(0o644)

    payload_files, payload_directories = inventory(version)
    comp_map = {}
    for name, pin_item in identities.items():
        if name in RELATIVE:
            comp_path = "Xiliu.app/" + RELATIVE[name]
        elif name == "worker":
            comp_path = "Xiliu.app/Contents/Helpers/NativeCoreWorker"
        else:
            continue
        comp_map[name] = {"path": comp_path, **{key: pin_item[key] for key in ["identifier", "sha256", "cdhash"]}}

    manifest = {
        "format": 1,
        "release": new_release,
        "service": SERVICE,
        "files": payload_files,
        "directories": payload_directories,
        "signing": policy,
        "components": comp_map,
        "daemonSHA256": sha(read_regular(daemon)),
    }
    manifest_path = version / "Installation.json"
    manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    manifest_path.chmod(0o644)

    installer_scripts = work / "scripts-update-payload"
    write_scripts(
        installer_scripts,
        scripts_text(
            "update",
            new_release,
            identities["helper"],
            sha(read_regular(manifest_path)),
            payload=True,
            prev_release=prev_release,
            prev_manifest_path=prev_manifest_path,
        ),
    )
    components_path = work / "components.plist"
    run("/usr/bin/pkgbuild", "--analyze", "--root", str(version), str(components_path))
    components = plistlib.loads(read_regular(components_path))
    for component in components:
        component["BundleIsRelocatable"] = False
        component["BundleHasStrictIdentifier"] = True
        component["BundleIsVersionChecked"] = True
    components_path.write_bytes(plistlib.dumps(components))

    installer = delivery / "Xiliu-local-update.pkg"
    run(
        "/usr/bin/pkgbuild",
        "--root",
        str(version),
        "--scripts",
        str(installer_scripts),
        "--component-plist",
        str(components_path),
        "--install-location",
        version_root,
        "--ownership",
        "recommended",
        "--identifier",
        f"local.xiliu.native.local-update.{new_release}",
        "--version",
        "1",
        str(installer),
    )
    receipt = {
        "format": 2,
        "packet": "LOCAL-VERSION-UPDATE",
        "from": prev_release,
        "to": new_release,
        "finalPackage": {"path": str(package_path), "sha256": sha(package_bytes)},
        "identities": identities,
        "manifest": {"path": str(manifest_path), "sha256": sha(read_regular(manifest_path))},
        "installer": {"path": str(installer), "sha256": sha(read_regular(installer))},
        "daemonTemplate": {"path": str(daemon), "sha256": manifest["daemonSHA256"]},
        "installLocation": version_root,
        "signing": policy,
        "installed": False,
        "registered": False,
        "privateKeyOperations": False,
    }
    (delivery / "local-update-package.json").write_text(json.dumps(receipt, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    return receipt


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)

    template = commands.add_parser("metadata-template")
    template.add_argument("--output", required=True)
    template.add_argument("--release", default=default_release())
    template.add_argument("--previous-release")
    template.add_argument("--signing-mode", choices=["ad-hoc", "development"], default="ad-hoc")
    template.add_argument("--expected-team")

    build = commands.add_parser("build")
    for option in ["final-package", "sealed-app", "destination", "app-sha256", "app-cdhash", "agent-sha256", "agent-cdhash", "agent-identifier", "helper-sha256", "helper-cdhash"]:
        build.add_argument("--" + option, required=True)
    build.add_argument("--release")
    build.add_argument("--previous-release")
    build.add_argument("--previous-manifest")
    build.add_argument("--signing-mode", choices=["ad-hoc", "development"], default="ad-hoc")
    build.add_argument("--expected-team")
    build.add_argument("--workflow")
    build.add_argument("--core-sha256")
    build.add_argument("--core-cdhash")

    args = parser.parse_args()
    if args.command == "metadata-template":
        target = canonical_path(args.output)
        require(target.is_relative_to(PREPARATION_ROOT), "isolated template output inside workspace required")
        require(not str(target).startswith(("/Library/", "/Applications/", "/System/")), "template output must be isolated")
        with target.open("x", encoding="utf-8") as stream:
            json.dump(metadata_template(args.signing_mode, args.expected_team, args.release, args.previous_release), stream, ensure_ascii=False, indent=2)
            stream.write("\n")
    else:
        print(json.dumps(build_delivery(args), ensure_ascii=False))


if __name__ == "__main__":
    main()
