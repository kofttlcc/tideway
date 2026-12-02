#!/usr/bin/env python3
"""Reproducibly build offline sing-box v1.14.2 and NativeCoreWorker binaries.

Outputs binaries, license/notice files, and a relative-path build-receipt.json
into Vendor/tideway-core-1.14.2/ (or --output-dir) using the workspace offline Go
toolchain and Vendor/go-modules/. Optionally updates Vendor/product-core.json.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

if str(Path(__file__).resolve().parent) not in sys.path:
    sys.path.insert(0, str(Path(__file__).resolve().parent))
from _apfs_cow import clone_file

ROOT = Path(__file__).resolve().parents[1]
VERSION = "1.14.2"
COMMIT = "af6e64c3b69e6132ebaee0e1a3d24e93903f6709"
TAGS = (
    "with_gvisor,with_quic,with_dhcp,with_wireguard,with_utls,with_acme,"
    "with_clash_api,with_tailscale,with_naive_outbound,"
    "badlinkname,tfogo_checklinkname0"
)
DISTRIBUTION = f"sing-box-{VERSION}+tideway.local.1"
BUILD_REVISION = f"tideway-{VERSION}"


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        while True:
            chunk = f.read(1024 * 1024)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest()


def ensure_inside_root(path: Path) -> Path:
    resolved = path.resolve()
    root_resolved = ROOT.resolve()
    if not resolved.is_relative_to(root_resolved):
        raise ValueError(f"path escapes workspace root: {path}")
    return resolved


def go_environment(online: bool = False) -> tuple[Path, dict[str, str], bool]:
    goroot = ROOT / ".build/toolchains/go1.26.7/go"
    bundled_go = goroot / "bin/go"
    use_bundled = bundled_go.is_file()
    if use_bundled:
        go_bin = bundled_go
    else:
        which_go = shutil.which("go")
        if not which_go:
            raise FileNotFoundError(
                f"Go toolchain missing at {bundled_go} and no `go` executable found on PATH"
            )
        go_bin = Path(which_go)

    build_dir = ROOT / ".build"
    local_scratch = Path(os.environ.get("TIDEWAY_SCRATCH_ROOT") or "/tmp/tideway-shared-scratch")
    go_cache = Path(os.environ.get("GOCACHE") or str(local_scratch / "go-build-cache"))
    go_tmp = Path(os.environ.get("GOTMPDIR") or str(local_scratch / "go-tmp"))
    go_cache.mkdir(parents=True, exist_ok=True)
    go_tmp.mkdir(parents=True, exist_ok=True)

    env = dict(os.environ)
    if use_bundled:
        env["GOROOT"] = str(goroot)
        env["PATH"] = f"{goroot / 'bin'}:{os.environ.get('PATH', '')}"
    else:
        env.pop("GOROOT", None)

    env.update(
        GOENV="off",
        GOTOOLCHAIN="local",
        GOWORK="off",
        CGO_ENABLED="1",
        GOTELEMETRY="off",
        GOCACHE=str(go_cache),
        GOTMPDIR=str(go_tmp),
    )
    if "GOPATH" not in env:
        env["GOPATH"] = str(build_dir / "go-work")
    if online:
        env.setdefault("GOPROXY", "https://proxy.golang.org,direct")
        env.setdefault("GOSUMDB", "sum.golang.org")
        env.setdefault("GOMEMLIMIT", "4GiB")
    else:
        env["GOPROXY"] = "off"
        env["GOSUMDB"] = "off"
    return go_bin, env, online


def write_notice(target: Path, version: str, team: str) -> None:
    team_note = f"Expected signing team marker: {team}" if team else "Signing team: none (ad-hoc / user-configured at packaging)"
    text = (
        f"Tideway Local Core Distribution ({DISTRIBUTION})\n"
        f"Base version: sing-box {version} (commit {COMMIT})\n"
        f"Components included:\n"
        f"- Unified NativeCoreWorker (`NativeCoreWorker/`, embedding sing-box {version} runtime and `--mode cli` tools)\n"
        f"- Incorporated Go module dependencies under `dependencies/` and `Vendor/go-modules/`\n"
        f"{team_note}\n"
        f"Built completely offline via Vendor/go-modules and workspace Go 1.26.7 toolchain.\n"
        f"Licensed under GPL-3.0-or-later where applicable (see sing-box-LICENSE) and component licenses.\n"
    )
    target.write_text(text, encoding="utf-8")


def copy_licenses(out_dir: Path, version: str, team: str) -> dict[str, dict[str, object]]:
    sources = {
        "sing-box-LICENSE": ROOT / "dependencies/sing-box/LICENSE",
        "sing-LICENSE": ROOT / "dependencies/sing/LICENSE",
        "bine-LICENSE": ROOT / "dependencies/bine/LICENSE",
        "bbolt-LICENSE": ROOT / "dependencies/bbolt/LICENSE",
    }
    assets: dict[str, dict[str, object]] = {}
    for name, src in sources.items():
        if not src.is_file():
            raise FileNotFoundError(f"missing dependency license file: {src}")
        dst = out_dir / name
        clone_file(src, dst, mode=0o644)
        assets[name] = {
            "path": dst.relative_to(ROOT).as_posix(),
            "sha256": sha256_file(dst),
            "bytes": dst.stat().st_size,
        }
    notice_dst = out_dir / "NOTICE.txt"
    write_notice(notice_dst, version, team)
    notice_dst.chmod(0o644)
    assets["NOTICE.txt"] = {
        "path": notice_dst.relative_to(ROOT).as_posix(),
        "sha256": sha256_file(notice_dst),
        "bytes": notice_dst.stat().st_size,
    }
    return assets


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--output-dir",
        default=f"Vendor/tideway-core-{VERSION}",
        help="Destination directory relative to workspace root (default: Vendor/tideway-core-1.14.2)",
    )
    parser.add_argument("--version", default=VERSION, help="Core version string (default: 1.14.2)")
    parser.add_argument(
        "--team",
        default="",
        help="Optional 10-char Apple Team ID compiled into NativeCoreWorker (never 'NONE')",
    )
    parser.add_argument(
        "--update-product-core",
        action="store_true",
        help="Update Vendor/product-core.json with the newly built unified NativeCoreWorker and real SHA-256 digest",
    )
    parser.add_argument(
        "--legacy-standalone-sing-box",
        action="store_true",
        help="Optional test-only flag to also build standalone sing-box binary (disabled by default)",
    )
    parser.add_argument(
        "--online",
        action="store_true",
        help="Allow downloading third-party Go modules via GOPROXY before compiling (auto-enabled when Vendor/go-modules/ is absent)",
    )
    args = parser.parse_args()

    if args.team:
        if args.team.upper() == "NONE" or not re.fullmatch(r"[A-Z0-9]{10}", args.team):
            raise ValueError("--team must be a 10-character Apple Team ID ([A-Z0-9]{10}), never 'NONE'")

    out_dir = Path(args.output_dir)
    if not out_dir.is_absolute():
        out_dir = ROOT / out_dir
    out_dir = ensure_inside_root(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)

    online_mode = args.online or not (ROOT / "Vendor/go-modules").is_dir()
    go_bin, env, online_mode = go_environment(online=online_mode)
    toolchain_version = subprocess.check_output([str(go_bin), "version"], env=env, text=True).strip()

    sing_box_src = ROOT / "dependencies/sing-box"
    worker_src = ROOT / "NativeCoreWorker"
    worker_bin = out_dir / "NativeCoreWorker"

    if online_mode:
        # Pre-fetch modules into GOMODCACHE with proxy enabled, then compile strictly offline from cache.
        subprocess.run([str(go_bin), "mod", "download"], cwd=worker_src, env=env, check=True, timeout=600)
        if args.legacy_standalone_sing_box:
            subprocess.run([str(go_bin), "mod", "download"], cwd=sing_box_src, env=env, check=True, timeout=600)

    build_env = dict(env, GOPROXY="off", GOSUMDB="off")

    sing_box_entry: dict[str, object] | None = None
    if args.legacy_standalone_sing_box:
        sing_box_bin = out_dir / "sing-box"
        sing_box_ldflags = (
            f"-X github.com/sagernet/sing-box/constant.Version={args.version} "
            f"-X runtime.godebugDefault=multipathtcp=0,tlssha1=1 -checklinkname=0 -s -w -buildid="
        )
        sing_box_cmd_rel = [
            "go",
            "build",
            "-mod=readonly",
            "-trimpath",
            "-tags",
            TAGS,
            "-ldflags",
            sing_box_ldflags,
            "-o",
            sing_box_bin.relative_to(ROOT).as_posix(),
            "./cmd/sing-box",
        ]
        subprocess.run(
            [str(go_bin), *sing_box_cmd_rel[1:-2], str(sing_box_bin), "./cmd/sing-box"],
            cwd=sing_box_src,
            env=build_env,
            check=True,
            timeout=900,
        )
        sing_box_bin.chmod(0o755)
        sb_version_out = subprocess.check_output([str(sing_box_bin), "version"], text=True, timeout=15)
        sing_box_entry = {
            "path": sing_box_bin.relative_to(ROOT).as_posix(),
            "sha256": sha256_file(sing_box_bin),
            "bytes": sing_box_bin.stat().st_size,
            "buildCommand": sing_box_cmd_rel,
            "versionOutput": sb_version_out.strip(),
        }

    worker_ldflags_parts = [
        f"-X github.com/sagernet/sing-box/constant.Version={args.version}",
        f"-X local.tideway/nativeworker/internal/platform.CoreCommit={COMMIT}",
        f"-X local.tideway/nativeworker/internal/platform.BuildRevision={BUILD_REVISION}",
        "-X local.tideway/nativeworker/internal/platform.SourceKind=local-vendor",
        "-X runtime.godebugDefault=multipathtcp=0,tlssha1=1",
    ]
    if args.team:
        worker_ldflags_parts.append(f"-X local.tideway/nativeworker/internal/parent.ExpectedTeam={args.team}")
    worker_ldflags_parts.extend(["-checklinkname=0", "-s", "-w", "-buildid="])
    worker_ldflags = " ".join(worker_ldflags_parts)

    worker_cmd_rel = [
        "go",
        "build",
        "-mod=readonly",
        "-trimpath",
        "-tags",
        TAGS,
        "-ldflags",
        worker_ldflags,
        "-o",
        worker_bin.relative_to(ROOT).as_posix(),
        "./cmd/NativeCoreWorker",
    ]
    subprocess.run(
        [str(go_bin), *worker_cmd_rel[1:-2], str(worker_bin), "./cmd/NativeCoreWorker"],
        cwd=worker_src,
        env=build_env,
        check=True,
        timeout=900,
    )
    worker_bin.chmod(0o755)

    cli_version_out = subprocess.check_output([str(worker_bin), "--mode", "cli", "version"], text=True, timeout=15)
    worker_version_out = subprocess.check_output([str(worker_bin), "--version"], text=True, timeout=15)
    worker_rel = worker_bin.relative_to(ROOT).as_posix()
    worker_sha = sha256_file(worker_bin)
    worker_bytes = worker_bin.stat().st_size

    assets = copy_licenses(out_dir, args.version, args.team)

    if sing_box_entry is None:
        sing_box_entry = {
            "path": worker_rel,
            "sha256": worker_sha,
            "bytes": worker_bytes,
            "buildCommand": worker_cmd_rel,
            "versionOutput": cli_version_out.strip(),
        }

    receipt_path = out_dir / "build-receipt.json"
    receipt = {
        "schema": 2,
        "unifiedCoreWorker": not args.legacy_standalone_sing_box,
        "distribution": DISTRIBUTION,
        "baseVersion": args.version,
        "baseCoreCommit": COMMIT,
        "toolchain": toolchain_version,
        "offline": True,
        "buildMode": "online-cached" if online_mode else "offline-vendor",
        "tags": TAGS,
        "expectedTeam": args.team or None,
        "singBox": sing_box_entry,
        "nativeCoreWorker": {
            "path": worker_rel,
            "sha256": worker_sha,
            "bytes": worker_bytes,
            "buildCommand": worker_cmd_rel,
            "versionOutput": json.loads(worker_version_out),
        },
        "assets": assets,
    }
    receipt_path.write_text(json.dumps(receipt, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    if args.update_product_core:
        product_core = {
            "schema": 1,
            "distribution": DISTRIBUTION,
            "baseVersion": args.version,
            "baseCoreCommit": COMMIT,
            "corePath": str(sing_box_entry["path"]),
            "coreSHA256": str(sing_box_entry["sha256"]),
            "workerPath": worker_rel,
            "workerSHA256": worker_sha,
            "buildReceiptPath": receipt_path.relative_to(ROOT).as_posix(),
            "buildReceiptSHA256": sha256_file(receipt_path),
            "assets": {
                name: {"path": info["path"], "sha256": info["sha256"]}
                for name, info in assets.items()
            },
        }
        (ROOT / "Vendor/product-core.json").write_text(
            json.dumps(product_core, ensure_ascii=False, indent=2) + "\n",
            encoding="utf-8",
        )

    print(json.dumps(receipt, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
