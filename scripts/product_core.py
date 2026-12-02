"""Validate the explicitly selected local product core before packaging it.

This is a workspace build input, not a trust policy for a privileged helper.
The official Vendor release remains a separate, immutable comparison input.
"""
import hashlib
import json
from pathlib import Path
import re
import stat
import subprocess
from build_patched_core import COMMIT, TAGS


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def checked_file(root, relative, expected):
    if not isinstance(relative, str) or not isinstance(expected, str) or not re.fullmatch(r"[0-9a-f]{64}", expected):
        raise ValueError("invalid product core file declaration")
    value = Path(relative)
    if value.is_absolute() or value.parts[0:1] != ("Vendor",) or any(p in (".", "..") for p in value.parts):
        raise ValueError("product core file must be inside Vendor")
    path = root
    for part in value.parts:
        path = path / part
        if path.is_symlink():
            raise ValueError("product core input must not be a symbolic link")
    info = path.stat()
    if not stat.S_ISREG(info.st_mode) or info.st_size > 256 * 1024 * 1024 or digest(path) != expected:
        raise ValueError("product core input differs from its manifest")
    return path


def load_product_core(root):
    manifest_path = root / "Vendor/product-core.json"
    if manifest_path.is_symlink() or manifest_path.stat().st_size > 65536:
        raise ValueError("invalid product core manifest")
    metadata = json.loads(manifest_path.read_text())
    if metadata.get("schema") != 1 or metadata.get("baseCoreCommit") != COMMIT or metadata.get("baseVersion") != "1.14.0":
        raise ValueError("unsupported product core base")
    if metadata.get("distribution") not in {"sing-box-1.14.0+tideway.udp-source.1", "sing-box-1.14.0+tideway.process-owner.1"}:
        raise ValueError("unsupported local core distribution")
    core = checked_file(root, metadata["corePath"], metadata["coreSHA256"])
    patch = checked_file(root, metadata["patchPath"], metadata["patchSHA256"])
    receipt = checked_file(root, metadata["buildReceiptPath"], metadata["buildReceiptSHA256"])
    build = json.loads(receipt.read_text())
    if any(build.get(key) != metadata[key] for key in ("baseCoreCommit", "coreSHA256", "patchSHA256")):
        raise ValueError("product core build receipt mismatch")
    assets = {"sing-box-local.patch": patch, "sing-box-build-receipt.json": receipt}
    if metadata["distribution"] == "sing-box-1.14.0+tideway.process-owner.1":
        process_patch = checked_file(root, metadata.get("processPatchPath"), metadata.get("processPatchSHA256"))
        if build.get("processPatchSHA256") != metadata["processPatchSHA256"]:
            raise ValueError("product process patch receipt mismatch")
        assets["sing-box-process-owner.patch"] = process_patch
    declarations = metadata["assets"]
    if not isinstance(declarations, dict) or set(declarations) != {"sing-box-LICENSE", "sing-LICENSE", "sing-box-local-NOTICE.txt"}:
        raise ValueError("product core attribution assets missing")
    for name, entry in declarations.items():
        assets[name] = checked_file(root, entry["path"], entry["sha256"])
    expected = ["sing-box version 1.14.0", "Environment: go1.26.7 darwin/arm64", "Tags: " + TAGS, "CGO: enabled"]
    result = subprocess.run([str(core), "version"], capture_output=True, text=True, timeout=10, check=True)
    actual = [line for line in result.stdout.splitlines() if line.startswith(("sing-box version", "Environment:", "Tags:", "CGO:"))]
    if actual != expected:
        raise ValueError("product core version, toolchain, tags or CGO mismatch")
    return core, metadata, assets
