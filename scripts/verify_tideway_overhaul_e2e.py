#!/usr/bin/env python3
"""Opaque-box E2E verifier for the Tideway (v20.11 -> v20.14) Overhaul Track.

Covers repository structural invariants (F1-F4, F15), zero banned-brand scan (F17),
Go core receipt/binary/build-tag/check verification (F14), fixture integrity (F5/F8/F9/F10),
isolated /tmp stock-data upgrade with optional real APFS sparseimage st_dev boundary
verification (F16 / [exp-inv-stateful-upgrade-001]), signed .app / expanded .pkg dual
read-only verification (F18), and serialized Swift test execution (--run-swift).

Uses Python 3 stdlib only. Never modifies ~/Library/Application Support/TidewayNativeEditor
or ~/Library/LaunchAgents/.
"""

from __future__ import annotations

import argparse
import ast
import base64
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
import time
from pathlib import Path
from typing import Any

if str(Path(__file__).resolve().parent) not in sys.path:
    sys.path.insert(0, str(Path(__file__).resolve().parent))
from _apfs_cow import clone_file

ROOT = Path(__file__).resolve().parents[1]
SCRATCH_ROOT = Path("/tmp/tideway-shared-scratch")
DEFAULT_STOCK_SOURCE = Path.home() / "Library/Application Support/TidewayNativeEditor"
FIXTURES_ROOT = ROOT / "Tests/Fixtures/OverhaulE2E"
CANONICAL_SCHEMA_SIZE = 452948
CANONICAL_SCHEMA_SHA256 = "792d4a6e7e64f1cd71c2c3b41461d322261abcc0794d4badc699dbbe24926557"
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


def _resolve_developer_dir() -> str:
    env_dir = os.environ.get("DEVELOPER_DIR", "").strip()
    if env_dir and Path(env_dir).is_dir():
        return env_dir
    preferred = Path("/Applications/Xcode-27.2.0.app/Contents/Developer")
    if preferred.is_dir():
        return str(preferred)
    try:
        selected = subprocess.check_output(["xcode-select", "-p"], text=True, stderr=subprocess.DEVNULL, timeout=5).strip()
        if selected and Path(selected).is_dir():
            return selected
    except Exception:
        pass
    return ""


DEFAULT_EXPECTED_TEAM = _resolve_default_team()
DEVELOPER_DIR = _resolve_developer_dir()

MILESTONE_ORDER = {
    "pre-m1": 0,
    "m1": 1,
    "m2": 2,
    "m3": 3,
    "m4": 4,
}

REQUIRED_CORE_TAGS = (
    "with_gvisor",
    "with_quic",
    "with_dhcp",
    "with_wireguard",
    "with_utls",
    "with_clash_api",
)

PRUNED_CORE_TAGS = (
    "with_ccm",
    "with_ocm",
    "with_usbip",
    "with_openvpn",
    "with_openconnect",
    "with_cloudflared",
)

NATIVETUN_REQUIRED_KEYS = (
    "format",
    "coreSHA256",
    "coreCDHash",
    "agentSHA256",
    "agentCDHash",
    "agentIdentifier",
    "helperSHA256",
    "helperCDHash",
)


def banned_brand_token() -> str:
    return bytes.fromhex("7375726765").decode("ascii")


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        while True:
            chunk = fh.read(1024 * 1024)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest()


def strip_jsonc_comments(text: str) -> str:
    out: list[str] = []
    i = 0
    n = len(text)
    in_str = False
    esc = False
    while i < n:
        c = text[i]
        if in_str:
            out.append(c)
            if esc:
                esc = False
            elif c == "\\":
                esc = True
            elif c == '"':
                in_str = False
            i += 1
            continue
        if c == '"':
            in_str = True
            out.append(c)
            i += 1
        elif c == "/" and i + 1 < n and text[i + 1] == "/":
            i += 2
            while i < n and text[i] != "\n":
                i += 1
        elif c == "/" and i + 1 < n and text[i + 1] == "*":
            i += 2
            while i + 1 < n and not (text[i] == "*" and text[i + 1] == "/"):
                if text[i] == "\n":
                    out.append("\n")
                i += 1
            i += 2
        else:
            out.append(c)
            i += 1
    return "".join(out)


def safe_rmtree(path: Path) -> None:
    if not path.exists() and not path.is_symlink():
        return

    def _onerror(func: Any, p: str, _exc_info: Any) -> None:
        target = Path(p)
        try:
            parent = target.parent
            if parent.exists():
                os.chmod(parent, 0o700)
            if target.is_dir() and not target.is_symlink():
                os.chmod(target, 0o700)
            else:
                os.chmod(target, 0o600)
            func(p)
        except OSError:
            pass

    shutil.rmtree(path, onerror=_onerror)


def clone_tree_safe(
    src: Path,
    dst: Path,
    exclude_dirs: set[str] | None = None,
) -> int:
    """Copy a directory tree into /tmp safely, handling 0400 files and skipping sockets/FIFOs."""
    copied_files = 0
    excl = exclude_dirs or set()
    dst.mkdir(parents=True, exist_ok=True)
    os.chmod(dst, 0o700)
    for cur_root, dirs, files in os.walk(src, followlinks=False):
        dirs[:] = [d for d in dirs if d not in excl]
        rel = Path(cur_root).relative_to(src)
        target_dir = dst / rel
        target_dir.mkdir(parents=True, exist_ok=True)
        os.chmod(target_dir, 0o700)
        for d in dirs:
            d_src = Path(cur_root) / d
            if d_src.is_symlink():
                continue
            d_dst = target_dir / d
            d_dst.mkdir(parents=True, exist_ok=True)
            os.chmod(d_dst, 0o700)
        for f in files:
            f_src = Path(cur_root) / f
            try:
                st = f_src.lstat()
            except OSError:
                continue
            if stat.S_ISLNK(st.st_mode) or stat.S_ISSOCK(st.st_mode) or stat.S_ISFIFO(st.st_mode):
                continue
            if not stat.S_ISREG(st.st_mode):
                continue
            f_dst = target_dir / f
            clone_file(f_src, f_dst, mode=stat.S_IMODE(st.st_mode))
            copied_files += 1
    return copied_files


def run_cmd(
    cmd: list[str],
    cwd: Path | None = None,
    env: dict[str, str] | None = None,
    timeout: int = 120,
) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        cmd,
        cwd=str(cwd) if cwd else None,
        env=env,
        capture_output=True,
        text=True,
        timeout=timeout,
        check=False,
    )


class VerifierReport:
    def __init__(self, milestone: str) -> None:
        self.milestone = milestone
        self.started_at = datetime.datetime.now(datetime.timezone.utc).isoformat()
        self.checks: list[dict[str, Any]] = []
        self.artifacts: dict[str, Any] = {}

    def record(
        self,
        check_id: str,
        feature: str,
        tier: str,
        status: str,
        detail: str,
        observed: Any = None,
    ) -> None:
        entry: dict[str, Any] = {
            "id": check_id,
            "feature": feature,
            "tier": tier,
            "status": status,
            "detail": detail,
        }
        if observed is not None:
            entry["observed"] = observed
        self.checks.append(entry)

    def add_bool(
        self,
        check_id: str,
        feature: str,
        tier: str,
        ok: bool,
        detail_pass: str,
        detail_fail: str,
        observed: Any = None,
    ) -> None:
        self.record(
            check_id=check_id,
            feature=feature,
            tier=tier,
            status="pass" if ok else "fail",
            detail=detail_pass if ok else detail_fail,
            observed=observed,
        )

    def skip(self, check_id: str, feature: str, tier: str, reason: str) -> None:
        self.record(check_id=check_id, feature=feature, tier=tier, status="skip", detail=reason)

    def summary(self) -> dict[str, Any]:
        passed = sum(1 for c in self.checks if c["status"] == "pass")
        failed = sum(1 for c in self.checks if c["status"] == "fail")
        skipped = sum(1 for c in self.checks if c["status"] == "skip")
        return {
            "schema": 1,
            "milestone": self.milestone,
            "startedAt": self.started_at,
            "finishedAt": datetime.datetime.now(datetime.timezone.utc).isoformat(),
            "overallPassed": failed == 0,
            "counts": {
                "total": len(self.checks),
                "passed": passed,
                "failed": failed,
                "skipped": skipped,
            },
            "artifacts": self.artifacts,
            "checks": self.checks,
        }


def check_fixtures_integrity(rep: VerifierReport, tmp_dir: Path) -> None:
    expected_files = [
        "rulesets/sample-domain-list.txt",
        "rulesets/sample-classical.list",
        "rulesets/sample-clash-payload.yaml",
        "rulesets/sample-singbox-v3.json",
        "rulesets/sample-srs-header.srs",
        "rulesets/invalid-magic.srs",
        "rulesets/malformed-html-error.html",
        "rulesets/malformed-yaml.yaml",
        "rulesets/invalid-rule-line.list",
        "rulesets/oversized-empty.txt",
        "subscriptions/multi-uri.txt",
        "subscriptions/base64-uris.txt",
        "subscriptions/clash-mihomo-proxies.yaml",
        "subscriptions/userinfo-headers.json",
        "subscriptions/malformed-subscription.txt",
        "subscriptions/corrupt-base64.txt",
        "jsonc/commented-with-unknown-fields.jsonc",
        "jsonc/invalid-schema.jsonc",
        "jsonc/pure-tun-gaming-profile.jsonc",
        "stock_upgrade/synthetic_store/documents.json",
        "stock_upgrade/synthetic_store/documents/11111111-2222-3333-4444-555555555555/current.json",
        "stock_upgrade/synthetic_store/ui-form-selections-v1.json",
        "stock_upgrade/synthetic_store/tideway-traffic-stats-v1.json",
        "stock_upgrade/synthetic_store/guardian-preferences.json",
        "stock_upgrade/synthetic_store/native-version-selection-v1.json",
        "stock_upgrade/synthetic_store/native-catalog.json.zlib",
    ]
    missing = [rel for rel in expected_files if not (FIXTURES_ROOT / rel).is_file()]
    rep.add_bool(
        "fixtures.layout",
        "F15",
        "T1",
        len(missing) == 0,
        f"All {len(expected_files)} OverhaulE2E fixtures present",
        f"Missing fixtures: {missing}",
        observed={"total": len(expected_files), "missing": missing},
    )
    if missing:
        return

    # Validate SRS binary header & invalid-magic.srs
    srs_bytes = (FIXTURES_ROOT / "rulesets/sample-srs-header.srs").read_bytes()
    srs_ok = len(srs_bytes) >= 4 and srs_bytes[:3] == b"SRS" and srs_bytes[3] in (1, 2, 3, 4)
    rep.add_bool(
        "fixtures.ruleset.srs_magic",
        "F8",
        "T1",
        srs_ok,
        f"Valid SRS binary header ({srs_bytes[:4]!r}, {len(srs_bytes)} B)",
        f"Invalid SRS header in sample-srs-header.srs: {srs_bytes[:8]!r}",
    )

    bad_srs = (FIXTURES_ROOT / "rulesets/invalid-magic.srs").read_bytes()
    rep.add_bool(
        "fixtures.ruleset.invalid_srs_magic",
        "F8",
        "T2",
        not bad_srs.startswith(b"SRS"),
        "invalid-magic.srs does not start with SRS magic",
        "invalid-magic.srs unexpectedly starts with SRS magic",
    )

    # Validate sample-singbox-v3.json compiles via sing-box rule-set compile
    rs_json = json.loads((FIXTURES_ROOT / "rulesets/sample-singbox-v3.json").read_text(encoding="utf-8"))
    rep.add_bool(
        "fixtures.ruleset.v3_json",
        "F8",
        "T1",
        rs_json.get("version") == 3 and isinstance(rs_json.get("rules"), list) and len(rs_json["rules"]) > 0,
        "sample-singbox-v3.json has version=3 and non-empty rules",
        "sample-singbox-v3.json invalid structure",
    )
    singbox_bin = ROOT / "Vendor/tideway-core-1.14.2/sing-box"
    if singbox_bin.is_file():
        compiled_out = tmp_dir / "compiled-ruleset.srs"
        proc = run_cmd(
            [str(singbox_bin), "rule-set", "compile", str(FIXTURES_ROOT / "rulesets/sample-singbox-v3.json"), "-o", str(compiled_out)]
        )
        compiled_ok = proc.returncode == 0 and compiled_out.is_file() and compiled_out.read_bytes().startswith(b"SRS")
        rep.add_bool(
            "fixtures.ruleset.singbox_compile",
            "F8",
            "T3",
            compiled_ok,
            "sing-box rule-set compile succeeded on sample-singbox-v3.json",
            f"sing-box rule-set compile failed: rc={proc.returncode} err={proc.stderr.strip()}",
        )

    # Validate subscriptions multi-uri schemes & base64 parity & userinfo JSON
    multi_text = (FIXTURES_ROOT / "subscriptions/multi-uri.txt").read_text(encoding="utf-8")
    required_schemes = (
        "vless://",
        "vmess://",
        "trojan://",
        "ss://",
        "hy2://",
        "hysteria2://",
        "tuic://",
        "anytls://",
        "wireguard://",
        "socks://",
    )
    missing_schemes = [s for s in required_schemes if s not in multi_text]
    rep.add_bool(
        "fixtures.subscription.schemes",
        "F9",
        "T1",
        len(missing_schemes) == 0,
        f"multi-uri.txt covers all {len(required_schemes)} scheme tokens",
        f"multi-uri.txt missing schemes: {missing_schemes}",
    )

    b64_raw = (FIXTURES_ROOT / "subscriptions/base64-uris.txt").read_text(encoding="utf-8").strip()
    try:
        decoded_b64 = base64.b64decode(b64_raw, validate=True).decode("utf-8")
        b64_ok = decoded_b64 == multi_text
    except Exception as exc:
        decoded_b64 = str(exc)
        b64_ok = False
    rep.add_bool(
        "fixtures.subscription.base64",
        "F9",
        "T1",
        b64_ok,
        "base64-uris.txt decodes cleanly to multi-uri.txt",
        "base64-uris.txt decode mismatch",
    )

    userinfo_cases = json.loads((FIXTURES_ROOT / "subscriptions/userinfo-headers.json").read_text(encoding="utf-8"))
    rep.add_bool(
        "fixtures.subscription.userinfo_cases",
        "F10",
        "T1",
        isinstance(userinfo_cases, list) and len(userinfo_cases) >= 5,
        f"userinfo-headers.json has {len(userinfo_cases)} test cases",
        "userinfo-headers.json insufficient test cases",
    )

    # Validate JSONC syntax & comments preservation
    commented_raw = (FIXTURES_ROOT / "jsonc/commented-with-unknown-fields.jsonc").read_text(encoding="utf-8")
    try:
        commented_obj = json.loads(strip_jsonc_comments(commented_raw))
        commented_ok = (
            "//" in commented_raw
            and "/*" in commented_raw
            and "x-tideway-note" in commented_obj
            and any(o.get("type") == "hysteria2" and "server_ports" in o and "hop_interval" in o for o in commented_obj.get("outbounds", []))
        )
    except Exception as exc:
        commented_ok = False
        commented_obj = {"error": str(exc)}
    rep.add_bool(
        "fixtures.jsonc.commented_unknown",
        "F5",
        "T1",
        commented_ok,
        "commented-with-unknown-fields.jsonc contains comments, x-tideway-note, and Hy2 port-hopping",
        "commented-with-unknown-fields.jsonc validation failed",
    )


def check_banned_brand_scan(rep: VerifierReport) -> None:
    token = banned_brand_token()
    excl_dirs = {
        ".git",
        ".build",
        ".backups",
        "_cold_archive_20261114",
        "Catalog",
        "evidence",
        "go-modules",
        "DerivedData",
    }
    skip_exts = {".zlib", ".png", ".icns", ".car", ".pkg", ".app", ".srs"}
    hits: list[str] = []
    scanned_files = 0

    for sub in ("Sources", "Tests", "scripts"):
        base = ROOT / sub
        if not base.exists():
            continue
        for dp, dns, fns in os.walk(base, followlinks=False):
            dns[:] = [d for d in dns if d not in excl_dirs]
            for fn in fns:
                p = Path(dp) / fn
                if p.suffix.lower() in skip_exts:
                    continue
                scanned_files += 1
                if token in fn.lower():
                    hits.append(f"FILENAME:{p.relative_to(ROOT).as_posix()}")
                try:
                    txt = p.read_text(encoding="utf-8")
                except (UnicodeDecodeError, OSError):
                    continue
                for idx, line in enumerate(txt.splitlines(), 1):
                    if token in line.lower():
                        hits.append(f"{p.relative_to(ROOT).as_posix()}:{idx}")
                        if len(hits) >= 50:
                            break
            if len(hits) >= 50:
                break

    rep.add_bool(
        "brand.zero_hits",
        "F17",
        "T4",
        len(hits) == 0,
        f"Zero banned-brand hits across {scanned_files} files in Sources/, Tests/, scripts/",
        f"Found {len(hits)} banned-brand hits: {hits[:20]}",
        observed={"scannedFiles": scanned_files, "hitCount": len(hits), "sampleHits": hits[:20]},
    )


def check_canonical_schema_and_repo_invariants(rep: VerifierReport, milestone: str) -> None:
    m_level = MILESTONE_ORDER[milestone]

    # Canonical sing-box.schema.json (checked in all milestones, catalog-manifest parity)
    schema_path = ROOT / "Resources/Catalog/sing-box.schema.json"
    manifest_path = ROOT / "Resources/Catalog/catalog-manifest.json"
    if schema_path.is_file() and manifest_path.is_file():
        actual_size = schema_path.stat().st_size
        actual_sha = sha256_file(schema_path)
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        schema_ok = (
            actual_size == CANONICAL_SCHEMA_SIZE
            and actual_sha == CANONICAL_SCHEMA_SHA256
            and manifest.get("schemaSHA256") == CANONICAL_SCHEMA_SHA256
        )
        rep.add_bool(
            "repo.canonical_schema",
            "F4",
            "T1",
            schema_ok,
            f"Canonical sing-box.schema.json verified ({actual_size} B, SHA-256 matched)",
            f"Canonical schema mismatch: size={actual_size} sha={actual_sha} manifest={manifest.get('schemaSHA256')}",
            observed={"size": actual_size, "sha256": actual_sha},
        )
    else:
        rep.add_bool("repo.canonical_schema", "F4", "T1", False, "", "Missing Resources/Catalog/sing-box.schema.json or catalog-manifest.json")

    if m_level < MILESTONE_ORDER["m1"]:
        rep.skip("repo.agents_dual_layer", "F1", "T1", "skipped in pre-m1 (expected in m1+)")
        rep.skip("repo.build_lock_and_backups", "F2", "T1", "skipped in pre-m1 (expected in m1+)")
        rep.skip("repo.zero_show_expert_window", "F3", "T1", "skipped in pre-m1 (expected in m1+)")
        rep.skip("repo.m1_deleted_files_absent", "F4", "T1", "skipped in pre-m1 (expected in m1+)")
        rep.skip("repo.m1_m3_feature_files", "F5", "T1", "skipped in pre-m1 (expected in m1+)")
        return

    # F1: AGENTS.md updated for dual-layer JSONC architecture (or TidewayNativeDocument JSONC CST in isolated CI)
    agents_path = ROOT / "AGENTS.md"
    if agents_path.is_file():
        agents_text = agents_path.read_text(encoding="utf-8")
        f1_ok = "JSONC" in agents_text and ("雙層" in agents_text or "TidewayConfigTextEditorSheet" in agents_text or "無損" in agents_text)
        f1_ok_msg = "AGENTS.md updated for dual-layer JSONC architecture"
        f1_err_msg = "AGENTS.md missing dual-layer JSONC architecture update"
    else:
        doc_dir = ROOT / "Sources/TidewayNativeDocument"
        f1_ok = doc_dir.is_dir() and any(doc_dir.glob("*.swift"))
        f1_ok_msg = "Dual-layer JSONC CST module present in Sources/TidewayNativeDocument (AGENTS.md isolated locally)"
        f1_err_msg = "Missing Sources/TidewayNativeDocument Swift sources"
    rep.add_bool(
        "repo.agents_dual_layer",
        "F1",
        "T1",
        f1_ok,
        f1_ok_msg,
        f1_err_msg,
    )

    # F2: Build lock & backup hygiene
    lock_script = SCRATCH_ROOT / "with_build_lock.sh"
    backups_dir = ROOT / ".backups"
    lock_ok = lock_script.is_file() and os.access(lock_script, os.X_OK) and backups_dir.is_dir()
    rep.add_bool(
        "repo.build_lock_and_backups",
        "F2",
        "T1",
        lock_ok,
        "with_build_lock.sh executable and .backups/ directory present",
        f"Build lock or .backups missing (lock={lock_script.is_file()}, backups={backups_dir.is_dir()})",
    )

    # F3: Zero showExpertWindow references in Sources/TidewayApp/
    expert_hits: list[str] = []
    app_dir = ROOT / "Sources/TidewayApp"
    for swift_file in app_dir.rglob("*.swift"):
        txt = swift_file.read_text(encoding="utf-8", errors="ignore")
        if "showExpertWindow" in txt:
            expert_hits.append(swift_file.relative_to(ROOT).as_posix())
    rep.add_bool(
        "repo.zero_show_expert_window",
        "F3",
        "T1",
        len(expert_hits) == 0,
        "Zero showExpertWindow references in Sources/TidewayApp/",
        f"Residual showExpertWindow references: {expert_hits}",
    )

    # F4: Deleted M1 files absent
    forbidden_paths = [
        "Sources/TidewayApp/NativeProductView.swift",
        "Sources/TidewayApp/NativeAppSubscriptions.swift",
        "Sources/TidewayApp/NativeAppVersions.swift",
        "Sources/TidewayNativeUI/Catalog.swift",
        "Sources/TidewayNativeUI/TypedFormsView.swift",
        "Sources/TidewayCore/BackupArchive.swift",
        "Sources/TidewayCore/ProfileHistory.swift",
        "Sources/TidewayCore/ImportVault.swift",
        "Sources/TidewayCore/ModuleComposer.swift",
        "scripts/package_product.py",
        "Sources/TidewayNativeUI/Resources/Catalog",
        "Resources/Catalog/native-catalog.json.zlib",
    ]
    present = [rel for rel in forbidden_paths if (ROOT / rel).exists()]
    rep.add_bool(
        "repo.m1_deleted_files_absent",
        "F4",
        "T1",
        len(present) == 0,
        "All deprecated M1 files and native-catalog.json.zlib removed",
        f"Deprecated M1 paths still exist: {present}",
    )

    # Milestone feature file presence
    expected_feature_files = [
        ("m1", "F5", "Sources/TidewayApp/TidewayConfigTextEditorSheet.swift"),
        ("m1", "F8", "Sources/TidewayCore/TidewayRuleSetConverter.swift"),
        ("m2", "F9", "Sources/TidewayCore/TidewaySubscriptionImporter.swift"),
        ("m3", "F11", "Sources/TidewayApp/TidewayRuleTesterSheet.swift"),
    ]
    missing_ff: list[str] = []
    for req_m, _feat, rel in expected_feature_files:
        if m_level >= MILESTONE_ORDER[req_m] and not (ROOT / rel).is_file():
            missing_ff.append(rel)
    rep.add_bool(
        "repo.m1_m3_feature_files",
        "F5",
        "T1",
        len(missing_ff) == 0,
        f"Required milestone ({milestone}) feature files present",
        f"Missing expected feature files for {milestone}: {missing_ff}",
    )

    if m_level >= MILESTONE_ORDER["m4"]:
        tier_files = [
            f"Tests/TidewayE2ESuite/Tests/TidewayE2ESuiteTests/OverhaulTier{i}Tests.swift"
            for i in range(1, 5)
        ]
        missing_tiers = [rel for rel in tier_files if not (ROOT / rel).is_file()]
        rep.add_bool(
            "repo.e2e_overhaul_tiers_present",
            "F15",
            "T1",
            len(missing_tiers) == 0,
            "All OverhaulTier1..4Tests.swift files present",
            f"Missing OverhaulTier test files: {missing_tiers}",
        )
    else:
        rep.skip("repo.e2e_overhaul_tiers_present", "F15", "T1", f"deferred to m4 (current={milestone})")


def strip_swift_comments(text: str) -> str:
    """Strip // and nested /* */ Swift comments while preserving string literals."""
    out: list[str] = []
    i = 0
    n = len(text)
    in_str = False
    esc = False
    block_depth = 0
    while i < n:
        c = text[i]
        if block_depth > 0:
            if c == "/" and i + 1 < n and text[i + 1] == "*":
                block_depth += 1
                i += 2
            elif c == "*" and i + 1 < n and text[i + 1] == "/":
                block_depth -= 1
                i += 2
            else:
                if c == "\n":
                    out.append("\n")
                i += 1
            continue
        if in_str:
            out.append(c)
            if esc:
                esc = False
            elif c == "\\":
                esc = True
            elif c == '"':
                in_str = False
            i += 1
            continue
        if c == '"':
            in_str = True
            out.append(c)
            i += 1
        elif c == "/" and i + 1 < n and text[i + 1] == "/":
            i += 2
            while i < n and text[i] != "\n":
                i += 1
        elif c == "/" and i + 1 < n and text[i + 1] == "*":
            block_depth = 1
            i += 2
        else:
            out.append(c)
            i += 1
    return "".join(out)


def extract_swift_function_body(stripped_text: str, func_name: str) -> str | None:
    """Extract balanced {...} body of a Swift function from comment-stripped source."""
    match = re.search(rf"\bfunc\s+{re.escape(func_name)}\s*\(", stripped_text)
    if not match:
        return None
    i = match.end()
    n = len(stripped_text)
    in_str = False
    esc = False
    depth = 0
    body_start: int | None = None
    while i < n:
        c = stripped_text[i]
        if in_str:
            if esc:
                esc = False
            elif c == "\\":
                esc = True
            elif c == '"':
                in_str = False
            i += 1
            continue
        if c == '"':
            in_str = True
        elif c == "{":
            if depth == 0:
                body_start = i
            depth += 1
        elif c == "}":
            if depth > 0:
                depth -= 1
                if depth == 0 and body_start is not None:
                    return stripped_text[body_start : i + 1]
        i += 1
    return None


def _inspect_packager_daemon_plist(script_path: Path) -> tuple[bool, str, dict[str, Any]]:
    """Inspect generated LaunchDaemon plist dict/template in a packaging script."""
    if not script_path.is_file():
        return False, f"Missing script: {script_path.relative_to(ROOT)}", {}

    raw = script_path.read_text(encoding="utf-8")
    raw_bg_hits = len(re.findall(r"<key>ProcessType</key>\s*<string>Background</string>", raw))

    tree = ast.parse(raw, filename=str(script_path))
    found_process_types: list[str] = []
    unresolved_dicts = 0

    for node in ast.walk(tree):
        if not isinstance(node, ast.Dict):
            continue
        kv: dict[str, ast.AST] = {}
        for k_node, v_node in zip(node.keys, node.values):
            if isinstance(k_node, ast.Constant) and isinstance(k_node.value, str):
                kv[k_node.value] = v_node
        if "ProcessType" in kv and ("Label" in kv or "MachServices" in kv or "ProgramArguments" in kv):
            pt_node = kv["ProcessType"]
            if isinstance(pt_node, ast.Constant) and isinstance(pt_node.value, str):
                found_process_types.append(pt_node.value)
            else:
                unresolved_dicts += 1

    # Also check raw XML plist templates if present
    xml_process_types = re.findall(r"<key>ProcessType</key>\s*<string>([^<]+)</string>", raw)
    all_values = found_process_types + xml_process_types

    if not all_values:
        return (
            False,
            f"{script_path.name}: no helper LaunchDaemon ProcessType definition found (unresolved={unresolved_dicts})",
            {"found": [], "rawBackgroundXMLHits": raw_bg_hits, "unresolved": unresolved_dicts},
        )

    rendered_xmls = [plistlib.dumps({"ProcessType": val}).decode("utf-8") for val in found_process_types]
    interactive_xml_ok = all(
        re.search(r"<key>ProcessType</key>\s*<string>Interactive</string>", xml)
        and not re.search(r"<key>ProcessType</key>\s*<string>Background</string>", xml)
        for xml in rendered_xmls
    ) and all(val == "Interactive" for val in xml_process_types)

    ok = interactive_xml_ok and raw_bg_hits == 0 and unresolved_dicts == 0 and all(v == "Interactive" for v in all_values)
    obs = {
        "processTypes": all_values,
        "rawBackgroundXMLHits": raw_bg_hits,
        "unresolved": unresolved_dicts,
    }
    if ok:
        return (
            True,
            f"{script_path.name} helper daemon plist generates <key>ProcessType</key><string>Interactive</string> with 0 Background templates",
            obs,
        )
    return (
        False,
        f"{script_path.name} helper daemon plist ProcessType={all_values!r} rawBackgroundXMLHits={raw_bg_hits} (expected 'Interactive')",
        obs,
    )


def check_tun_qos_and_lifecycle_contracts(rep: VerifierReport, milestone: str) -> None:
    """Verify F19-F23 LaunchDaemon Interactive QoS & runtime/lifecycle fix contracts (m2+)."""
    m_level = MILESTONE_ORDER[milestone]
    pre_m2_checks = [
        ("launchdaemon.helper_plist_interactive", "F19", "T1"),
        ("launchdaemon.package_self_use_interactive", "F23", "T1"),
        ("launchdaemon.package_update_interactive", "F23", "T1"),
        ("runtime.prio_darwin_process_reset", "F19", "T1"),
        ("runtime.tun_link_sleep_assertion", "F19", "T1"),
        ("runtime.tun_service_heartbeat_timeout", "F20", "T1"),
        ("runtime.tun_service_peer_liveness_guard", "F20", "T1"),
        ("runtime.rsi_xpc_daemon_safety_boundary", "F20", "T2"),
        ("lifecycle.pre_dispatch_failure_stages", "F22", "T1"),
        ("lifecycle.ensure_pure_tun_fully_healthy", "F21", "T1"),
    ]
    if m_level < MILESTONE_ORDER["m2"]:
        for cid, feat, tier in pre_m2_checks:
            rep.skip(cid, feat, tier, f"skipped_pre_m2 (enforced in m2+; current={milestone})")
        return

    # 1. Packaging/AppleDevelopment/local.tideway.native.tunhelper.plist
    helper_plist_path = ROOT / "Packaging/AppleDevelopment/local.tideway.native.tunhelper.plist"
    if not helper_plist_path.is_file():
        rep.add_bool(
            "launchdaemon.helper_plist_interactive",
            "F19",
            "T1",
            False,
            "",
            f"Missing {helper_plist_path.relative_to(ROOT)}",
        )
    else:
        try:
            with helper_plist_path.open("rb") as fh:
                plist_data = plistlib.load(fh)
            proc_type = plist_data.get("ProcessType")
            plist_ok = proc_type == "Interactive" and proc_type != "Background"
            rep.add_bool(
                "launchdaemon.helper_plist_interactive",
                "F19",
                "T1",
                plist_ok,
                "local.tideway.native.tunhelper.plist ProcessType == 'Interactive'",
                f"local.tideway.native.tunhelper.plist ProcessType={proc_type!r} (expected 'Interactive')",
                observed={"ProcessType": proc_type},
            )
        except Exception as exc:
            rep.add_bool(
                "launchdaemon.helper_plist_interactive",
                "F19",
                "T1",
                False,
                "",
                f"Failed parsing local.tideway.native.tunhelper.plist: {exc}",
            )

    # 2. scripts/package_local_self_use.py & scripts/package_local_update.py
    for cid, script_rel in (
        ("launchdaemon.package_self_use_interactive", "scripts/package_local_self_use.py"),
        ("launchdaemon.package_update_interactive", "scripts/package_local_update.py"),
    ):
        ok, msg, obs = _inspect_packager_daemon_plist(ROOT / script_rel)
        rep.add_bool(cid, "F23", "T1", ok, msg, msg, observed=obs)

    # 3. PRIO_DARWIN_PROCESS priority reset in NativeTUNHelper/main.swift & CoreLifecycleCoordinator.swift
    prio_targets = [
        ROOT / "Sources/NativeTUNHelper/main.swift",
        ROOT / "Sources/TidewayNativeTransport/CoreLifecycleCoordinator.swift",
    ]
    prio_results: dict[str, bool] = {}
    for path in prio_targets:
        rel = path.relative_to(ROOT).as_posix()
        if not path.is_file():
            prio_results[rel] = False
            continue
        stripped = strip_swift_comments(path.read_text(encoding="utf-8", errors="ignore"))
        has_prio = bool(re.search(r"\bsetpriority\s*\(\s*(?:Darwin\.)?PRIO_DARWIN_PROCESS\s*,[^,\n]+,\s*0\s*\)", stripped))
        prio_results[rel] = has_prio
    missing_prio = [k for k, v in prio_results.items() if not v]
    rep.add_bool(
        "runtime.prio_darwin_process_reset",
        "F19",
        "T1",
        len(missing_prio) == 0,
        "PRIO_DARWIN_PROCESS setpriority reset present in NativeTUNHelper/main.swift and CoreLifecycleCoordinator.swift",
        f"Missing PRIO_DARWIN_PROCESS setpriority reset in: {missing_prio}",
        observed=prio_results,
    )

    # 4. NativeTUNLink.swift userInitiatedAllowingIdleSystemSleep
    tun_link_path = ROOT / "Sources/TidewayNativeTransport/NativeTUNLink.swift"
    if tun_link_path.is_file():
        link_stripped = strip_swift_comments(tun_link_path.read_text(encoding="utf-8", errors="ignore"))
        has_sleep_assertion = "userInitiatedAllowingIdleSystemSleep" in link_stripped
    else:
        has_sleep_assertion = False
    rep.add_bool(
        "runtime.tun_link_sleep_assertion",
        "F19",
        "T1",
        has_sleep_assertion,
        "NativeTUNLink.swift holds userInitiatedAllowingIdleSystemSleep activity",
        "NativeTUNLink.swift missing userInitiatedAllowingIdleSystemSleep assertion",
    )

    # 5. NativeTUNService.swift heartbeat timeout >= 45 (not 15.0) & peer NativeRuntimeAgent liveness check before teardown
    tun_service_path = ROOT / "Sources/TidewayNativeTransport/NativeTUNService.swift"
    if tun_service_path.is_file():
        svc_stripped = strip_swift_comments(tun_service_path.read_text(encoding="utf-8", errors="ignore"))
        tick_body = extract_swift_function_body(svc_stripped, "tick") or ""

        legacy_15_match = bool(re.search(r"lastHeartbeatUptime\)\s*>\s*15(?:\.0)?\b", tick_body))
        inline_match = re.search(r"lastHeartbeatUptime\)\s*(?:>|>=)\s*(\d+(?:\.\d+)?)\b", tick_body)
        ident_match = re.search(r"lastHeartbeatUptime\)\s*(?:>|>=)\s*([A-Za-z_][A-Za-z0-9_.]*)", tick_body)

        timeout_val: float | None = None
        if inline_match:
            timeout_val = float(inline_match.group(1))
        elif ident_match:
            ident_name = ident_match.group(1).split(".")[-1]
            const_match = re.search(
                rf"\b(?:let|var)\s+{re.escape(ident_name)}\b(?:\s*:\s*[A-Za-z0-9_]+)?\s*=\s*(\d+(?:\.\d+)?)",
                svc_stripped,
            )
            if const_match:
                timeout_val = float(const_match.group(1))

        hb_ok = (not legacy_15_match) and (timeout_val is not None and timeout_val >= 45.0)
        rep.add_bool(
            "runtime.tun_service_heartbeat_timeout",
            "F20",
            "T1",
            hb_ok,
            f"NativeTUNService.tick() heartbeat timeout >= 45s (observed={timeout_val}s)",
            f"NativeTUNService.tick() heartbeat timeout invalid (observed={timeout_val}, legacy15={legacy_15_match}, expected >= 45)",
            observed={"timeoutSeconds": timeout_val, "legacy15Present": legacy_15_match},
        )

        # Peer NativeRuntimeAgent liveness check before stopLease(reason: "agent heartbeat lost")
        hb_block_match = re.search(
            r"lastHeartbeatUptime.*?(?:stopLease\s*\(\s*reason:\s*\"agent heartbeat lost\"|\"tunHeartbeatLost\")",
            tick_body,
            re.DOTALL,
        )
        hb_region = hb_block_match.group(0) if hb_block_match else tick_body
        liveness_tokens = (
            "lossMonitors",
            "isLost",
            "matchesCurrentProcess",
            "proc_pidinfo",
            "kill(",
            "revalidateForBoundConnection",
            "AgentAlive",
            "agentAlive",
            "PeerAlive",
            "peerAlive",
            "isOwnerAgentAlive",
            "isPeerAgentAlive",
            "peerProcessAlive",
        )
        matched_tokens = [tok for tok in liveness_tokens if tok in hb_region]
        liveness_ok = bool(hb_block_match) and len(matched_tokens) > 0
        rep.add_bool(
            "runtime.tun_service_peer_liveness_guard",
            "F20",
            "T1",
            liveness_ok,
            f"NativeTUNService.tick() checks peer NativeRuntimeAgent liveness before heartbeat-lost teardown ({matched_tokens})",
            "NativeTUNService.tick() lacks peer NativeRuntimeAgent liveness guard before stopLease(reason: \"agent heartbeat lost\")",
            observed={"matchedTokens": matched_tokens},
        )
    else:
        rep.add_bool("runtime.tun_service_heartbeat_timeout", "F20", "T1", False, "", "Missing NativeTUNService.swift")
        rep.add_bool("runtime.tun_service_peer_liveness_guard", "F20", "T1", False, "", "Missing NativeTUNService.swift")

    # 6. NativeScriptLifecycleTransfer.swift preDispatchFailureStages
    transfer_path = ROOT / "Sources/TidewayNativeTransport/NativeScriptLifecycleTransfer.swift"
    required_stages = ("restoring", "recoveryRequired", "beforeStop", "starting")
    if transfer_path.is_file():
        transfer_stripped = strip_swift_comments(transfer_path.read_text(encoding="utf-8", errors="ignore"))
        arr_match = re.search(r"preDispatchFailureStages\b[^=]*=\s*\[([^\]]+)\]", transfer_stripped, re.DOTALL)
        stages = re.findall(r'"([^"]+)"', arr_match.group(1)) if arr_match else []
        missing_stages = [s for s in required_stages if s not in stages]
        rep.add_bool(
            "lifecycle.pre_dispatch_failure_stages",
            "F22",
            "T1",
            len(missing_stages) == 0,
            f"preDispatchFailureStages includes all required stages: {list(required_stages)}",
            f"preDispatchFailureStages missing {missing_stages} (found={stages})",
            observed={"stages": stages, "missing": missing_stages},
        )
    else:
        rep.add_bool("lifecycle.pre_dispatch_failure_stages", "F22", "T1", False, "", "Missing NativeScriptLifecycleTransfer.swift")

    # 7. TidewayConfigCoordinator.swift isFullyHealthy in ensurePureTUNConfigurationAndStart
    coord_path = ROOT / "Sources/TidewayApp/TidewayConfigCoordinator.swift"
    if coord_path.is_file():
        coord_stripped = strip_swift_comments(coord_path.read_text(encoding="utf-8", errors="ignore"))
        fn_body = extract_swift_function_body(coord_stripped, "ensurePureTUNConfigurationAndStart") or ""
        healthy_ok = "isFullyHealthy" in fn_body
        rep.add_bool(
            "lifecycle.ensure_pure_tun_fully_healthy",
            "F21",
            "T1",
            healthy_ok,
            "ensurePureTUNConfigurationAndStart() checks isFullyHealthy",
            "ensurePureTUNConfigurationAndStart() missing isFullyHealthy check",
        )
    else:
        rep.add_bool("lifecycle.ensure_pure_tun_fully_healthy", "F21", "T1", False, "", "Missing TidewayConfigCoordinator.swift")

    # 8. RSI XPC/Daemon safety boundary check on Sources/NativeTUNHelper/, Sources/NativeRuntimeAgent/,
    # and daemon/helper transport files in Sources/TidewayNativeTransport/ (client-side NativeAPITLS.swift excluded).
    forbidden_api_tokens = (
        "DispatchSemaphore",
        "UNUserNotificationCenter",
        "SecItemAdd",
        "SecItemCopyMatching",
        "SecItemDelete",
        "KeychainVault",
    )
    forbidden_api_re = re.compile(r"\b(" + "|".join(re.escape(t) for t in forbidden_api_tokens) + r")\b")
    boundary_dirs = [
        ROOT / "Sources/NativeTUNHelper",
        ROOT / "Sources/NativeRuntimeAgent",
    ]
    daemon_transport_files = [
        ROOT / "Sources/TidewayNativeTransport/NativeTUNService.swift",
        ROOT / "Sources/TidewayNativeTransport/NativeTUNLink.swift",
        ROOT / "Sources/TidewayNativeTransport/CoreLifecycleCoordinator.swift",
        ROOT / "Sources/TidewayNativeTransport/NativeTUNAdmission.swift",
        ROOT / "Sources/TidewayNativeTransport/NativeTUNPlan.swift",
        ROOT / "Sources/TidewayNativeTransport/NativeLocalServiceAdmin.swift",
        ROOT / "Sources/TidewayNativeTransport/NativeLocalInstallation.swift",
    ]
    boundary_violations: list[str] = []
    scanned_boundary_files: list[str] = []
    target_swift_files: list[Path] = []
    for bdir in boundary_dirs:
        if not bdir.is_dir():
            boundary_violations.append(f"MISSING_DIR:{bdir.relative_to(ROOT).as_posix()}")
            continue
        swift_files = sorted(p for p in bdir.rglob("*.swift") if not p.is_symlink() and p.is_file())
        if not swift_files:
            boundary_violations.append(f"EMPTY_DIR:{bdir.relative_to(ROOT).as_posix()}")
            continue
        target_swift_files.extend(swift_files)

    for df in daemon_transport_files:
        if not df.is_file() or df.is_symlink():
            boundary_violations.append(f"MISSING_FILE:{df.relative_to(ROOT).as_posix()}")
        else:
            target_swift_files.append(df)

    for sf in target_swift_files:
        rel = sf.relative_to(ROOT).as_posix()
        scanned_boundary_files.append(rel)
        stripped_src = strip_swift_comments(sf.read_text(encoding="utf-8", errors="ignore"))
        for line_no, line in enumerate(stripped_src.splitlines(), 1):
            for match in forbidden_api_re.finditer(line):
                boundary_violations.append(f"{rel}:{line_no}:{match.group(1)}")

    rep.add_bool(
        "runtime.rsi_xpc_daemon_safety_boundary",
        "F20",
        "T2",
        len(boundary_violations) == 0,
        f"Zero forbidden blocking/UI/login-Keychain calls across {len(scanned_boundary_files)} daemon/agent/transport files",
        f"RSI XPC/Daemon safety boundary violations: {boundary_violations}",
        observed={
            "scannedFiles": scanned_boundary_files,
            "forbiddenTokens": list(forbidden_api_tokens),
            "violations": boundary_violations,
        },
    )

    # 9. Scenario 11 P1 fault-injection regression suite presence & symbol contract
    p1_suite_specs = [
        (
            ROOT / "Tests/TidewayAppTests/TidewayWatchdogAndLaunchAgentTests.swift",
            ("ProcessType=Interactive", "isFullyHealthy", "ensurePureTUNConfigurationAndStart"),
        ),
        (
            ROOT / "Tests/TidewayAppTests/AppReloadAndLogbookTests.swift",
            ("startTUNWorker", "reconcileStop", "lifecyclePreparationRetained"),
        ),
        (
            ROOT / "Tests/TidewayNativeTransportTests/V20TransportHotReloadAndScriptTests.swift",
            ("startTUNWorker", "reconcileStop", "failedBeforeDispatch"),
        ),
    ]
    p1_missing: list[str] = []
    p1_checked: list[str] = []
    for p1_path, required_tokens in p1_suite_specs:
        rel = p1_path.relative_to(ROOT).as_posix()
        if not p1_path.is_file():
            p1_missing.append(f"MISSING:{rel}")
            continue
        p1_checked.append(rel)
        txt = p1_path.read_text(encoding="utf-8", errors="ignore")
        for tok in required_tokens:
            if tok not in txt:
                p1_missing.append(f"{rel}:missing:{tok}")
    rep.add_bool(
        "lifecycle.p1_fault_injection_suite",
        "F23",
        "T4",
        len(p1_missing) == 0,
        f"Scenario 11 P1 watchdog/transport fault-injection regression suites verified ({len(p1_checked)} files)",
        f"Scenario 11 P1 fault-injection suite check failed: {p1_missing}",
        observed={"checkedFiles": p1_checked, "missing": p1_missing},
    )


def check_go_core(rep: VerifierReport, milestone: str, tmp_dir: Path) -> None:
    m_level = MILESTONE_ORDER[milestone]
    product_core_path = ROOT / "Vendor/product-core.json"
    receipt_path = ROOT / "Vendor/tideway-core-1.14.2/build-receipt.json"
    singbox_bin = ROOT / "Vendor/tideway-core-1.14.2/sing-box"
    worker_bin = ROOT / "Vendor/tideway-core-1.14.2/NativeCoreWorker"

    if not (product_core_path.is_file() and receipt_path.is_file() and singbox_bin.is_file() and worker_bin.is_file()):
        rep.add_bool("core.artifacts_present", "F14", "T1", False, "", "Missing Vendor core binaries or manifests")
        return

    product_core = json.loads(product_core_path.read_text(encoding="utf-8"))
    receipt = json.loads(receipt_path.read_text(encoding="utf-8"))
    actual_core_sha = sha256_file(singbox_bin)
    actual_worker_sha = sha256_file(worker_bin)
    actual_receipt_sha = sha256_file(receipt_path)

    parity_ok = (
        product_core.get("coreSHA256") == actual_core_sha
        and product_core.get("workerSHA256") == actual_worker_sha
        and product_core.get("buildReceiptSHA256") == actual_receipt_sha
        and receipt.get("singBox", {}).get("sha256") == actual_core_sha
        and receipt.get("nativeCoreWorker", {}).get("sha256") == actual_worker_sha
    )
    rep.add_bool(
        "core.manifest_sha_parity",
        "F14",
        "T1",
        parity_ok,
        "Vendor/product-core.json, build-receipt.json, sing-box, and NativeCoreWorker SHA-256 match",
        "SHA-256 mismatch across product-core.json, build-receipt.json, and Go binaries",
        observed={"coreSHA256": actual_core_sha, "workerSHA256": actual_worker_sha},
    )

    # sing-box version & tags
    ver_proc = run_cmd([str(singbox_bin), "version"])
    tags: list[str] = []
    for line in ver_proc.stdout.splitlines():
        if line.startswith("Tags:"):
            tags = [t.strip() for t in line.split(":", 1)[1].split(",") if t.strip()]
            break
    missing_req_tags = [t for t in REQUIRED_CORE_TAGS if t not in tags]
    ver_ok = ver_proc.returncode == 0 and "sing-box version 1.14.2" in ver_proc.stdout and len(missing_req_tags) == 0
    rep.add_bool(
        "core.singbox_version_and_required_tags",
        "F14",
        "T1",
        ver_ok,
        f"sing-box 1.14.2 verified with all {len(REQUIRED_CORE_TAGS)} required build tags",
        f"sing-box version/tags check failed: rc={ver_proc.returncode} missing={missing_req_tags}",
        observed={"tags": tags},
    )

    if m_level >= MILESTONE_ORDER["m3"]:
        residual_pruned = [t for t in PRUNED_CORE_TAGS if t in tags]
        rep.add_bool(
            "core.pruned_tags_absent",
            "F14",
            "T1",
            len(residual_pruned) == 0,
            f"All {len(PRUNED_CORE_TAGS)} pruned build tags absent in {milestone}",
            f"Pruned build tags still present in {milestone}: {residual_pruned}",
            observed={"prunedChecked": list(PRUNED_CORE_TAGS), "residual": residual_pruned},
        )
    else:
        rep.skip("core.pruned_tags_absent", "F14", "T1", f"pruned tags enforced in m3+ (current={milestone})")

    # NativeCoreWorker --version
    wk_proc = run_cmd([str(worker_bin), "--version"])
    try:
        wk_json = json.loads(wk_proc.stdout)
        wk_ok = (
            wk_proc.returncode == 0
            and wk_json.get("worker") == "NativeCoreWorker"
            and wk_json.get("coreVersion") == "1.14.2"
        )
    except Exception:
        wk_json = {}
        wk_ok = False
    rep.add_bool(
        "core.worker_version",
        "F14",
        "T1",
        wk_ok,
        "NativeCoreWorker --version reports valid 1.14.2 metadata",
        f"NativeCoreWorker --version failed: rc={wk_proc.returncode} out={wk_proc.stdout[:200]}",
    )

    # sing-box check on pure-tun-gaming-profile.jsonc (valid) & invalid-schema.jsonc (invalid)
    valid_jsonc = FIXTURES_ROOT / "jsonc/pure-tun-gaming-profile.jsonc"
    invalid_jsonc = FIXTURES_ROOT / "jsonc/invalid-schema.jsonc"
    if valid_jsonc.is_file() and invalid_jsonc.is_file():
        valid_tmp = tmp_dir / "pure-tun-gaming-profile.json"
        invalid_tmp = tmp_dir / "invalid-schema.json"
        valid_tmp.write_text(strip_jsonc_comments(valid_jsonc.read_text(encoding="utf-8")), encoding="utf-8")
        invalid_tmp.write_text(strip_jsonc_comments(invalid_jsonc.read_text(encoding="utf-8")), encoding="utf-8")

        chk_ok_proc = run_cmd([str(singbox_bin), "check", "-c", str(valid_tmp)])
        rep.add_bool(
            "core.singbox_check_valid_jsonc",
            "F5",
            "T4",
            chk_ok_proc.returncode == 0,
            "sing-box check -c passed on stripped pure-tun-gaming-profile.jsonc",
            f"sing-box check failed on valid fixture: {(chk_ok_proc.stderr or chk_ok_proc.stdout).strip()}",
        )

        chk_bad_proc = run_cmd([str(singbox_bin), "check", "-c", str(invalid_tmp)])
        rep.add_bool(
            "core.singbox_check_invalid_jsonc_rejected",
            "F5",
            "T2",
            chk_bad_proc.returncode != 0,
            "sing-box check -c rejected stripped invalid-schema.jsonc",
            "sing-box check -c unexpectedly accepted invalid-schema.jsonc",
        )


def _verify_stock_store_contents(store_dir: Path) -> tuple[bool, list[str], dict[str, Any]]:
    errors: list[str] = []
    stats_summary: dict[str, Any] = {}

    docs_file = store_dir / "documents.json"
    if not docs_file.is_file():
        errors.append("Missing documents.json")
    else:
        try:
            docs = json.loads(docs_file.read_text(encoding="utf-8"))
            if not isinstance(docs, list) or len(docs) == 0:
                errors.append("documents.json is empty or not a JSON array")
            else:
                stats_summary["documentCount"] = len(docs)
                for entry in docs:
                    doc_id = entry.get("id") if isinstance(entry, dict) else None
                    if not doc_id:
                        errors.append(f"Document entry missing id: {entry!r}")
                        continue
                    cur_file = store_dir / "documents" / str(doc_id) / "current.json"
                    if cur_file.is_file():
                        cur_obj = json.loads(cur_file.read_text(encoding="utf-8"))
                        if not isinstance(cur_obj, dict) or "commit" not in cur_obj:
                            errors.append(f"Invalid current.json structure for {doc_id}")
        except Exception as exc:
            errors.append(f"Failed parsing documents.json/current.json: {exc}")

    traffic_file = store_dir / "tideway-traffic-stats-v1.json"
    if not traffic_file.is_file():
        errors.append("Missing tideway-traffic-stats-v1.json")
    else:
        try:
            traffic = json.loads(traffic_file.read_text(encoding="utf-8"))
            for key in ("allTime", "dailyBuckets", "schemaVersion"):
                if key not in traffic:
                    errors.append(f"tideway-traffic-stats-v1.json missing key: {key}")
            stats_summary["trafficSchemaVersion"] = traffic.get("schemaVersion")
            stats_summary["allTimeConnections"] = traffic.get("allTime", {}).get("connectionCount")
        except Exception as exc:
            errors.append(f"Failed parsing tideway-traffic-stats-v1.json: {exc}")

    guardian_file = store_dir / "guardian-preferences.json"
    if not guardian_file.is_file():
        errors.append("Missing guardian-preferences.json")
    else:
        try:
            guardian = json.loads(guardian_file.read_text(encoding="utf-8"))
            if not isinstance(guardian, dict):
                errors.append("guardian-preferences.json is not a JSON object")
        except Exception as exc:
            errors.append(f"Failed parsing guardian-preferences.json: {exc}")

    # Verify stock user files do not contain hardcoded bundle digest/CDHash pins
    pin_terms = ("cdhash", "agentcdhash", "helpercdhash", "corecdhash")
    for fname in ("documents.json", "guardian-preferences.json", "tideway-traffic-stats-v1.json"):
        fp = store_dir / fname
        if fp.is_file():
            raw_low = fp.read_text(encoding="utf-8", errors="ignore").lower()
            for term in pin_terms:
                if term in raw_low:
                    errors.append(f"Unexpected bundle pin key {term!r} in stock user file {fname}")

    return len(errors) == 0, errors, stats_summary


def _run_swift_stdev_probe(mounted_store: Path, tmp_dir: Path) -> tuple[bool, str, dict[str, Any]]:
    suite_pkg = ROOT / "Tests/TidewayE2ESuite"
    if not (suite_pkg / "Package.swift").is_file():
        return False, f"Missing E2E suite package at {suite_pkg}", {}

    lock_wrapper = SCRATCH_ROOT / "with_build_lock.sh"
    base_cmd = [
        "swift",
        "test",
        "--package-path",
        str(suite_pkg),
        "--scratch-path",
        str(SCRATCH_ROOT / "e2e-scratch"),
        "--no-parallel",
        "--filter",
        "isolatedTmpStockDataUpgradeCompatibility",
    ]
    cmd = [str(lock_wrapper), *base_cmd] if (lock_wrapper.is_file() and os.access(lock_wrapper, os.X_OK)) else base_cmd
    env = dict(os.environ, TIDEWAY_E2E_STOCK_DIR=str(mounted_store))
    if DEVELOPER_DIR:
        env["DEVELOPER_DIR"] = DEVELOPER_DIR

    log_file = tmp_dir / "swift-ot4-03-stdev.log"
    with log_file.open("w", encoding="utf-8") as lf:
        proc = subprocess.run(cmd, env=env, stdout=lf, stderr=subprocess.STDOUT, text=True, timeout=180, check=False)

    log_text = log_file.read_text(encoding="utf-8", errors="ignore")
    tail_lines = log_text.splitlines()[-20:]
    # Check both exit code 0 and explicit OT4-03 pass marker so --filter mismatch cannot silently pass 0 tests
    ot4_03_passed = (
        proc.returncode == 0
        and "OT4-03:" in log_text
        and "with 1 test" in log_text
    )
    obs = {
        "returncode": proc.returncode,
        "mountedStore": str(mounted_store),
        "ot403PassedMarker": ot4_03_passed,
        "tail": tail_lines[-8:],
    }
    if ot4_03_passed:
        return True, "Swift OT4-03 opened, mutated, flushed, and re-opened stock store directly across st_dev boundary", obs
    return False, f"Swift OT4-03 st_dev probe failed (rc={proc.returncode}, marker={ot4_03_passed}): {' | '.join(tail_lines[-5:])}", obs


def check_stock_upgrade(
    rep: VerifierReport,
    milestone: str,
    stock_source: Path,
    synthetic_stock: bool,
    check_stdev: bool,
    skip_swift_stdev: bool,
    app_path: Path | None,
    tmp_dir: Path,
) -> None:
    src = FIXTURES_ROOT / "stock_upgrade/synthetic_store" if synthetic_stock else stock_source
    if not src.is_dir():
        rep.add_bool(
            "stock.source_available",
            "F16",
            "T4",
            False,
            "",
            f"Stock source directory not found: {src}",
        )
        return

    clone_dir = tmp_dir / "stock_clone"
    copied = clone_tree_safe(src, clone_dir)
    rep.add_bool(
        "stock.isolated_tmp_clone",
        "F16",
        "T4",
        copied > 0,
        f"Cloned {copied} files read-only from {src} into isolated /tmp store",
        f"Failed to clone files from {src}",
        observed={"source": str(src), "synthetic": synthetic_stock, "copiedFiles": copied},
    )

    # Simulate overwrite upgrade: remove deprecated ui-form-selections-v1.json & native-catalog.json.zlib
    for deprecated_name in ("ui-form-selections-v1.json", "native-catalog.json.zlib"):
        dep = clone_dir / deprecated_name
        if dep.exists():
            os.chmod(dep, 0o600)
            dep.unlink()

    ok_overwrite, err_overwrite, summary_overwrite = _verify_stock_store_contents(clone_dir)
    rep.add_bool(
        "stock.overwrite_upgrade",
        "F16",
        "T4",
        ok_overwrite,
        "Overwrite upgrade simulation succeeded without ui-form-selections-v1.json or native-catalog.json.zlib",
        f"Overwrite upgrade verification errors: {err_overwrite}",
        observed=summary_overwrite,
    )

    # Real st_dev change check via temporary 16 MB APFS sparseimage
    if check_stdev or milestone == "m4":
        sparse_base = tmp_dir / "e2e-stdev-vol"
        sparse_img = tmp_dir / "e2e-stdev-vol.sparseimage"
        mount_dir = tmp_dir / "stdev-mount"
        mount_dir.mkdir(parents=True, exist_ok=True)
        attached = False
        try:
            create_proc = run_cmd(
                [
                    "/usr/bin/hdiutil",
                    "create",
                    "-size",
                    "16m",
                    "-fs",
                    "APFS",
                    "-volname",
                    "TidewayE2EStDev",
                    "-type",
                    "SPARSE",
                    str(sparse_base),
                ],
                timeout=30,
            )
            if create_proc.returncode != 0 or not sparse_img.is_file():
                rep.add_bool(
                    "stock.stdev_boundary",
                    "F16",
                    "T4",
                    False,
                    "",
                    f"hdiutil create failed: {(create_proc.stderr or create_proc.stdout).strip()}",
                )
            else:
                attach_proc = None
                for attempt in range(3):
                    attach_proc = run_cmd(
                        [
                            "/usr/bin/hdiutil",
                            "attach",
                            "-nobrowse",
                            "-noverify",
                            "-noautoopen",
                            "-mountpoint",
                            str(mount_dir),
                            str(sparse_img),
                        ],
                        timeout=30,
                    )
                    if attach_proc.returncode == 0:
                        break
                    if attempt < 2:
                        time.sleep(1.5 * (attempt + 1))
                assert attach_proc is not None
                if attach_proc.returncode != 0:
                    rep.add_bool(
                        "stock.stdev_boundary",
                        "F16",
                        "T4",
                        False,
                        "",
                        f"hdiutil attach failed: {(attach_proc.stderr or attach_proc.stdout).strip()}",
                    )
                else:
                    attached = True
                    mounted_store = mount_dir / "TidewayNativeEditor"
                    # Copy all core stock state & documents onto the 16 MB APFS volume
                    # (skipping multi-tens-of-MB historical log/trace artifact directories)
                    bulky_history_dirs = {
                        "native-logbook-v1",
                        "native-automation-trace-v1",
                        "native-observation-artifacts-v1",
                        "native-automation-v1",
                        "operations",
                        "revisions",
                        "sync-proofs",
                        "work",
                    }
                    copied_mounted = clone_tree_safe(clone_dir, mounted_store, exclude_dirs=bulky_history_dirs)
                    src_dev = os.stat(clone_dir).st_dev
                    dst_dev = os.stat(mounted_store).st_dev
                    ok_mounted, err_mounted, mounted_summary = _verify_stock_store_contents(mounted_store)

                    if skip_swift_stdev:
                        swift_stdev_ok = True
                        rep.skip("stock.swift_stdev_open", "F16", "T4", "skipped (--skip-swift-stdev specified)")
                    else:
                        swift_stdev_ok, swift_stdev_msg, swift_stdev_obs = _run_swift_stdev_probe(mounted_store, tmp_dir)
                        rep.add_bool(
                            "stock.swift_stdev_open",
                            "F16",
                            "T4",
                            swift_stdev_ok,
                            swift_stdev_msg,
                            swift_stdev_msg,
                            observed=swift_stdev_obs,
                        )

                    stdev_ok = src_dev != dst_dev and ok_mounted and swift_stdev_ok
                    rep.add_bool(
                        "stock.stdev_boundary",
                        "F16",
                        "T4",
                        stdev_ok,
                        f"Cross-volume st_dev change verified ({src_dev} -> {dst_dev}, 16m APFS, {copied_mounted} files) + Swift OT4-03 store reopening intact",
                        f"Cross-volume st_dev check failed: src_dev={src_dev} dst_dev={dst_dev} swift_ok={swift_stdev_ok} errs={err_mounted}",
                        observed={"src_st_dev": src_dev, "dst_st_dev": dst_dev, "mountedFiles": copied_mounted, "swiftStDevOK": swift_stdev_ok, **mounted_summary},
                    )
        except Exception as exc:
            rep.add_bool(
                "stock.stdev_boundary",
                "F16",
                "T4",
                False,
                "",
                f"Cross-volume st_dev check exception: {exc}",
            )
        finally:
            if attached:
                run_cmd(["/usr/bin/hdiutil", "detach", str(mount_dir), "-force"], timeout=30)
            if sparse_img.exists():
                sparse_img.unlink(missing_ok=True)
            safe_rmtree(mount_dir)
    else:
        rep.skip("stock.swift_stdev_open", "F16", "T4", "skipped (pass --check-stdev or --milestone m4)")
        rep.skip("stock.stdev_boundary", "F16", "T4", "skipped (pass --check-stdev or --milestone m4)")

    # Re-sign digest tolerance check against candidate --app (if provided)
    if app_path is not None:
        res_dir = app_path / "Contents/Resources"
        tun_ok = (res_dir / "NativeTUN.json").is_file()
        policy_ok = (res_dir / "NativeSigningPolicy.json").is_file()
        pt_ok = (res_dir / "NativeParentTrust.json").is_file()
        rep.add_bool(
            "stock.resign_digest_tolerance",
            "F16",
            "T4",
            tun_ok and policy_ok and pt_ok and ok_overwrite,
            "Stock user store contains zero hardcoded bundle digests; bundle pins live solely inside signed app Resources",
            "Candidate app missing NativeTUN/NativeSigningPolicy/NativeParentTrust manifests",
        )
    else:
        rep.skip("stock.resign_digest_tolerance", "F16", "T4", "skipped (--app not supplied)")


def check_packaging_and_signing(
    rep: VerifierReport,
    milestone: str,
    app_path: Path | None,
    pkg_path: Path | None,
    expected_team: str,
    tmp_dir: Path,
) -> None:
    m_level = MILESTONE_ORDER[milestone]
    validator = ROOT / "scripts/validate_signed_app.py"

    def _validate_app_bundle(bundle: Path, prefix: str) -> None:
        proc = run_cmd(
            [
                sys.executable,
                str(validator),
                "--app",
                str(bundle),
                "--mode",
                "signed",
                "--expected-team",
                expected_team,
                "--json",
            ]
        )
        try:
            vjson = json.loads(proc.stdout)
            v_passed = proc.returncode == 0 and vjson.get("passed") is True
        except Exception:
            vjson = {"rawStdout": proc.stdout[:300], "rawStderr": proc.stderr[:300]}
            v_passed = False

        rep.add_bool(
            f"{prefix}.validate_signed_app",
            "F18",
            "T4",
            v_passed,
            f"validate_signed_app.py passed (team={expected_team})",
            f"validate_signed_app.py failed: rc={proc.returncode} errors={vjson.get('errors')}",
            observed={"passed": vjson.get("passed"), "teams": vjson.get("observedTeams")},
        )

        # Info.plist version
        info_plist = bundle / "Contents/Info.plist"
        if info_plist.is_file():
            plist_data = plistlib.loads(info_plist.read_bytes())
            short_ver = str(plist_data.get("CFBundleShortVersionString", ""))
            if milestone == "m4":
                rep.add_bool(
                    f"{prefix}.bundle_version",
                    "F18",
                    "T1",
                    short_ver == "20.14",
                    "CFBundleShortVersionString == 20.14",
                    f"CFBundleShortVersionString={short_ver!r}, expected '20.14'",
                )
            else:
                rep.add_bool(
                    f"{prefix}.bundle_version",
                    "F18",
                    "T1",
                    bool(short_ver),
                    f"CFBundleShortVersionString={short_ver!r}",
                    "Missing CFBundleShortVersionString",
                )

        # Catalog check inside bundle
        bundle_catalog = bundle / "Contents/Resources/Catalog"
        zlib_exists = (bundle_catalog / "native-catalog.json.zlib").exists()
        if m_level >= MILESTONE_ORDER["m1"]:
            rep.add_bool(
                f"{prefix}.no_legacy_catalog_zlib",
                "F4",
                "T1",
                not zlib_exists,
                "native-catalog.json.zlib absent in bundle Contents/Resources/Catalog/",
                "native-catalog.json.zlib unexpectedly present in bundle",
            )
        schema_file = bundle_catalog / "sing-box.schema.json"
        schema_ok = schema_file.is_file() and sha256_file(schema_file) == CANONICAL_SCHEMA_SHA256
        rep.add_bool(
            f"{prefix}.canonical_schema",
            "F4",
            "T1",
            schema_ok,
            "Bundle Contents/Resources/Catalog/sing-box.schema.json SHA-256 matches canonical schema",
            "Bundle sing-box.schema.json missing or SHA-256 mismatch",
        )

        # NativeTUN.json 5-component schema
        tun_path = bundle / "Contents/Resources/NativeTUN.json"
        if tun_path.is_file():
            tun_data = json.loads(tun_path.read_text(encoding="utf-8"))
            missing_keys = [k for k in NATIVETUN_REQUIRED_KEYS if not tun_data.get(k)]
            tun_ok = tun_data.get("format") == 1 and len(missing_keys) == 0
            rep.add_bool(
                f"{prefix}.nativetun_manifest",
                "F14",
                "T4",
                tun_ok,
                "NativeTUN.json format=1 with all 5-component identity keys",
                f"NativeTUN.json invalid: missing={missing_keys} format={tun_data.get('format')}",
            )
        else:
            rep.add_bool(f"{prefix}.nativetun_manifest", "F14", "T4", False, "", "Missing Contents/Resources/NativeTUN.json")

        helper_plist_in_app = bundle / "Contents/Library/LaunchDaemons/local.tideway.native.tunhelper.plist"
        if m_level >= MILESTONE_ORDER["m2"]:
            if helper_plist_in_app.is_file():
                try:
                    with helper_plist_in_app.open("rb") as fh:
                        hp_data = plistlib.load(fh)
                    hp_type = hp_data.get("ProcessType")
                    rep.add_bool(
                        f"{prefix}.app_helper_plist_interactive",
                        "F19",
                        "T4",
                        hp_type == "Interactive" and hp_type != "Background",
                        f"{prefix} helper LaunchDaemon plist ProcessType == 'Interactive'",
                        f"{prefix} helper LaunchDaemon plist ProcessType={hp_type!r} (expected 'Interactive')",
                        observed={"ProcessType": hp_type},
                    )
                except Exception as exc:
                    rep.add_bool(f"{prefix}.app_helper_plist_interactive", "F19", "T4", False, "", f"Failed parsing {helper_plist_in_app.name}: {exc}")
            else:
                rep.add_bool(
                    f"{prefix}.app_helper_plist_interactive",
                    "F19",
                    "T4",
                    False,
                    "",
                    "Missing Contents/Library/LaunchDaemons/local.tideway.native.tunhelper.plist",
                )
        else:
            rep.skip(f"{prefix}.app_helper_plist_interactive", "F19", "T4", f"skipped_pre_m2 (current={milestone})")

    if app_path is not None:
        if app_path.is_dir():
            _validate_app_bundle(app_path.resolve(), "packaging.app")
        else:
            rep.add_bool("packaging.app.exists", "F18", "T4", False, "", f"--app directory does not exist: {app_path}")
    else:
        rep.skip("packaging.app.validate_signed_app", "F18", "T4", "skipped (--app not supplied)")

    def _inspect_expanded_pkg_helper_plists(expand_root: Path) -> None:
        if m_level < MILESTONE_ORDER["m2"]:
            rep.skip("packaging.pkg.helper_plist_interactive", "F23", "T4", f"skipped_pre_m2 (current={milestone})")
            rep.skip("packaging.pkg.installation_daemon_sha256", "F18", "T4", f"skipped_pre_m2 (current={milestone})")
            return

        expand_root = expand_root.resolve()
        plist_candidates = sorted(expand_root.rglob("local.tideway.native.tunhelper.plist"))
        plist_files: list[Path] = []
        template_hits: list[dict[str, Any]] = []
        errors: list[str] = []

        for p in plist_candidates:
            rel = p.relative_to(expand_root).as_posix()
            if p.is_symlink():
                errors.append(f"{rel}: unexpected symlink for helper LaunchDaemon plist")
                continue
            if p.is_file():
                plist_files.append(p.resolve())

        for pf in sorted(set(plist_files)):
            rel = pf.relative_to(expand_root).as_posix()
            try:
                with pf.open("rb") as fh:
                    pdata = plistlib.load(fh)
                pt = pdata.get("ProcessType")
                template_hits.append({"path": rel, "kind": "plist", "ProcessType": pt})
                if pt != "Interactive":
                    errors.append(f"{rel}: ProcessType={pt!r} (expected 'Interactive')")
            except Exception as exc:
                errors.append(f"{rel}: plistlib.load failed ({exc})")

        # Inspect Scripts/ and Resources/ inside expanded .pkg for helper plist templates
        skip_bin_exts = {".png", ".icns", ".car", ".srs", ".zlib", ".dylib", ".a", ".o"}
        for candidate in sorted(expand_root.rglob("*")):
            if candidate.is_symlink() or not candidate.is_file():
                continue
            if "Scripts" not in candidate.parts and "Resources" not in candidate.parts:
                continue
            if candidate.suffix.lower() in skip_bin_exts:
                continue
            if candidate.resolve() in plist_files:
                continue
            try:
                if candidate.stat().st_size > 2 * 1024 * 1024:
                    continue
                raw_bytes = candidate.read_bytes()
            except OSError:
                continue
            rel = candidate.relative_to(expand_root).as_posix()
            if candidate.suffix.lower() == ".plist":
                try:
                    pdata = plistlib.loads(raw_bytes)
                except Exception:
                    pdata = {}
                if isinstance(pdata, dict) and (
                    pdata.get("Label") == "local.tideway.native.tunhelper"
                    or "local.tideway.native.tunhelper" in candidate.name
                ):
                    pt = pdata.get("ProcessType")
                    template_hits.append({"path": rel, "kind": "resources_plist", "ProcessType": pt})
                    if pt != "Interactive":
                        errors.append(f"{rel}: ProcessType={pt!r} (expected 'Interactive')")
                continue
            try:
                txt = raw_bytes.decode("utf-8")
            except UnicodeDecodeError:
                continue
            if "local.tideway.native.tunhelper" in txt and "ProcessType" in txt:
                bg_hits = len(re.findall(r"<key>ProcessType</key>\s*<string>Background</string>", txt))
                xml_vals = re.findall(r"<key>ProcessType</key>\s*<string>([^<]+)</string>", txt)
                template_hits.append({"path": rel, "kind": "script_template", "xmlValues": xml_vals, "bgHits": bg_hits})
                if bg_hits > 0 or (xml_vals and not all(v == "Interactive" for v in xml_vals)):
                    errors.append(f"{rel}: helper plist template ProcessType={xml_vals!r} bgHits={bg_hits}")

        if not template_hits and not errors:
            errors.append("No local.tideway.native.tunhelper.plist or helper plist template found inside expanded .pkg")

        rep.add_bool(
            "packaging.pkg.helper_plist_interactive",
            "F23",
            "T4",
            len(errors) == 0,
            f"Expanded .pkg helper LaunchDaemon plist/templates enforce ProcessType == 'Interactive' ({len(template_hits)} inspected)",
            f"Expanded .pkg helper LaunchDaemon plist check failed: {errors}",
            observed={"inspected": template_hits, "errors": errors},
        )

        # Verify Installation.json daemonSHA256 matches packaged Service/local.tideway.native.tunhelper.plist
        # and that the packaged Service plist itself enforces ProcessType == 'Interactive'.
        inst_manifests = sorted(
            p for p in expand_root.rglob("Installation.json") if not p.is_symlink() and p.is_file()
        )
        daemon_errors: list[str] = []
        daemon_observed: list[dict[str, Any]] = []
        if not inst_manifests:
            daemon_errors.append("No Installation.json found inside expanded .pkg")
        else:
            for inst_path in inst_manifests:
                inst_rel = inst_path.relative_to(expand_root).as_posix()
                try:
                    inst_data = json.loads(inst_path.read_text(encoding="utf-8"))
                except Exception as exc:
                    daemon_errors.append(f"{inst_rel}: failed parsing JSON ({exc})")
                    continue

                daemon_sha = inst_data.get("daemonSHA256")
                if not isinstance(daemon_sha, str) or not re.fullmatch(r"[0-9a-f]{64}", daemon_sha):
                    daemon_errors.append(f"{inst_rel}: invalid or missing daemonSHA256={daemon_sha!r}")
                    continue

                service_plist = inst_path.parent / "Service/local.tideway.native.tunhelper.plist"
                service_rel = service_plist.relative_to(expand_root).as_posix()
                if service_plist.is_symlink() or not service_plist.is_file():
                    daemon_errors.append(f"{service_rel}: missing or symlinked Service LaunchDaemon plist")
                    continue

                actual_daemon_sha = sha256_file(service_plist)
                try:
                    with service_plist.open("rb") as fh:
                        svc_plist_data = plistlib.load(fh)
                    svc_proc_type = svc_plist_data.get("ProcessType")
                except Exception as exc:
                    daemon_errors.append(f"{service_rel}: failed parsing plist ({exc})")
                    continue

                files_entry = (
                    inst_data.get("files", {}).get("Service/local.tideway.native.tunhelper.plist")
                    if isinstance(inst_data.get("files"), dict)
                    else None
                )
                files_sha = files_entry.get("sha256") if isinstance(files_entry, dict) else None

                postinstall_path = expand_root / "Scripts/postinstall"
                postinstall_manifest_sha: str | None = None
                actual_inst_sha = sha256_file(inst_path)
                if postinstall_path.is_file() and not postinstall_path.is_symlink():
                    post_txt = postinstall_path.read_text(encoding="utf-8", errors="ignore")
                    m_post = re.search(
                        r"shasum\s+-a\s+256\s+[^;\n]*Installation\.json[^\n]*=\s*'([0-9a-f]{64})'",
                        post_txt,
                    )
                    if m_post:
                        postinstall_manifest_sha = m_post.group(1)
                        if postinstall_manifest_sha != actual_inst_sha:
                            daemon_errors.append(
                                f"Scripts/postinstall Installation.json pin {postinstall_manifest_sha} != {actual_inst_sha}"
                            )

                if actual_daemon_sha != daemon_sha:
                    daemon_errors.append(
                        f"{inst_rel}: daemonSHA256={daemon_sha} != actual {service_rel} SHA-256={actual_daemon_sha}"
                    )
                if files_sha is not None and files_sha != actual_daemon_sha:
                    daemon_errors.append(
                        f"{inst_rel}: files['Service/local.tideway.native.tunhelper.plist'].sha256={files_sha} != {actual_daemon_sha}"
                    )
                if svc_proc_type != "Interactive":
                    daemon_errors.append(
                        f"{service_rel}: ProcessType={svc_proc_type!r} (expected 'Interactive')"
                    )

                daemon_observed.append(
                    {
                        "installationManifest": inst_rel,
                        "installationSHA256": actual_inst_sha,
                        "postinstallManifestPin": postinstall_manifest_sha,
                        "servicePlist": service_rel,
                        "declaredDaemonSHA256": daemon_sha,
                        "actualDaemonSHA256": actual_daemon_sha,
                        "filesEntrySHA256": files_sha,
                        "ProcessType": svc_proc_type,
                    }
                )

        rep.add_bool(
            "packaging.pkg.installation_daemon_sha256",
            "F18",
            "T4",
            len(daemon_errors) == 0,
            f"Expanded .pkg Installation.json daemonSHA256 matches packaged Service/local.tideway.native.tunhelper.plist (ProcessType == 'Interactive')",
            f"Expanded .pkg Installation.json daemonSHA256 check failed: {daemon_errors}",
            observed={"manifests": daemon_observed, "errors": daemon_errors},
        )

    if pkg_path is not None:
        resolved_pkg = pkg_path.resolve()
        if not resolved_pkg.is_file():
            rep.add_bool("packaging.pkg.exists", "F18", "T4", False, "", f"--pkg file does not exist: {resolved_pkg}")
        else:
            pkg_sha = sha256_file(resolved_pkg)
            rep.artifacts["pkgPath"] = str(resolved_pkg)
            rep.artifacts["pkgSHA256"] = pkg_sha
            expand_dir = tmp_dir / "pkg-expanded"
            try:
                exp_proc = run_cmd(["/usr/sbin/pkgutil", "--expand-full", str(resolved_pkg), str(expand_dir)])
                if exp_proc.returncode != 0:
                    rep.add_bool(
                        "packaging.pkg.expand",
                        "F18",
                        "T4",
                        False,
                        "",
                        f"pkgutil --expand-full failed: {(exp_proc.stderr or exp_proc.stdout).strip()}",
                    )
                else:
                    found_apps = [p for p in expand_dir.rglob("Tideway.app") if p.is_dir()]
                    if not found_apps:
                        found_apps = [p for p in expand_dir.rglob("TidewayApp.app") if p.is_dir()]
                    if not found_apps:
                        rep.add_bool(
                            "packaging.pkg.locate_app",
                            "F18",
                            "T4",
                            False,
                            "",
                            "Could not locate Tideway.app inside expanded .pkg",
                        )
                    else:
                        _validate_app_bundle(found_apps[0], "packaging.pkg")
                    _inspect_expanded_pkg_helper_plists(expand_dir.resolve())
            finally:
                safe_rmtree(expand_dir)
    else:
        rep.skip("packaging.pkg.validate_signed_app", "F18", "T4", "skipped (--pkg not supplied)")
        if m_level < MILESTONE_ORDER["m2"]:
            rep.skip("packaging.pkg.helper_plist_interactive", "F23", "T4", f"skipped_pre_m2 (--pkg not supplied; current={milestone})")
            rep.skip("packaging.pkg.installation_daemon_sha256", "F18", "T4", f"skipped_pre_m2 (--pkg not supplied; current={milestone})")
        else:
            rep.skip("packaging.pkg.helper_plist_interactive", "F23", "T4", "skipped (--pkg not supplied)")
            rep.skip("packaging.pkg.installation_daemon_sha256", "F18", "T4", "skipped (--pkg not supplied)")


def run_swift_suites(rep: VerifierReport, tmp_dir: Path) -> None:
    lock_wrapper = SCRATCH_ROOT / "with_build_lock.sh"
    pty_wrapper = Path.home() / ".gemini/config/skills/antigravity-io-guard/scripts/pty-safe-run.sh"
    env = dict(os.environ)
    if DEVELOPER_DIR:
        env["DEVELOPER_DIR"] = DEVELOPER_DIR

    steps = [
        (
            "swift.build_scriptworker",
            "F15",
            [
                "swift",
                "build",
                "--package-path",
                str(ROOT),
                "--product",
                "ScriptWorker",
                "--scratch-path",
                str(SCRATCH_ROOT / "scratch"),
            ],
        ),
        (
            "swift.root_tests",
            "F15",
            [
                "swift",
                "test",
                "--package-path",
                str(ROOT),
                "--scratch-path",
                str(SCRATCH_ROOT / "spm-overhaul"),
                "--no-parallel",
            ],
        ),
        (
            "swift.e2e_overhaul_tests",
            "F15",
            [
                "swift",
                "test",
                "--package-path",
                str(ROOT / "Tests/TidewayE2ESuite"),
                "--scratch-path",
                str(SCRATCH_ROOT / "e2e-scratch"),
                "--no-parallel",
                "--filter",
                "OverhaulTier",
            ],
        ),
    ]

    for check_id, feat, base_cmd in steps:
        if lock_wrapper.is_file() and os.access(lock_wrapper, os.X_OK):
            cmd = [str(lock_wrapper), *base_cmd]
        elif pty_wrapper.is_file() and os.access(pty_wrapper, os.X_OK):
            cmd = [str(pty_wrapper), *base_cmd]
        else:
            cmd = base_cmd

        log_file = tmp_dir / f"{check_id}.log"
        with log_file.open("w", encoding="utf-8") as lf:
            proc = subprocess.run(cmd, env=env, stdout=lf, stderr=subprocess.STDOUT, text=True, check=False)
        tail_lines = log_file.read_text(encoding="utf-8", errors="ignore").splitlines()[-25:]
        rep.add_bool(
            check_id,
            feat,
            "T4",
            proc.returncode == 0,
            f"{' '.join(base_cmd[:3])} passed (rc=0)",
            f"{' '.join(base_cmd[:3])} failed (rc={proc.returncode}): {' | '.join(tail_lines[-5:])}",
            observed={"returncode": proc.returncode, "tail": tail_lines[-10:]},
        )


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Opaque-box E2E verifier for Tideway (v20.11 -> v20.14) Overhaul Track.",
    )
    parser.add_argument(
        "--milestone",
        choices=("pre-m1", "m1", "m2", "m3", "m4"),
        default="m4",
        help="Target milestone gating level (default: m4)",
    )
    parser.add_argument("--app", type=Path, default=None, help="Optional candidate TidewayApp.app path")
    parser.add_argument("--pkg", type=Path, default=None, help="Optional Tideway-local-install.pkg path")
    parser.add_argument(
        "--expected-team",
        default=DEFAULT_EXPECTED_TEAM,
        help=f"Expected 10-char Apple Development Team ID (default: {DEFAULT_EXPECTED_TEAM})",
    )
    parser.add_argument(
        "--stock-source",
        type=Path,
        default=DEFAULT_STOCK_SOURCE,
        help="Read-only host stock store path (default: ~/Library/Application Support/TidewayNativeEditor)",
    )
    parser.add_argument(
        "--synthetic-stock",
        action="store_true",
        help="Use Tests/Fixtures/OverhaulE2E/stock_upgrade/synthetic_store instead of host stock path",
    )
    parser.add_argument(
        "--check-stdev",
        action="store_true",
        help="Exercise real cross-mount st_dev change via temporary 16 MB APFS sparseimage in /tmp/tideway-shared-scratch/",
    )
    parser.add_argument(
        "--skip-swift-stdev",
        action="store_true",
        help="Skip invoking Swift OT4-03 inside the mounted APFS sparseimage during --check-stdev",
    )
    parser.add_argument(
        "--run-swift",
        action="store_true",
        help="Build ScriptWorker and run root swift test + TidewayE2ESuite --filter OverhaulTier under build lock",
    )
    parser.add_argument("--json", action="store_true", help="Emit structured JSON report to stdout")
    parser.add_argument("--output", type=Path, default=None, help="Optional path to write JSON report")
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    SCRATCH_ROOT.mkdir(parents=True, exist_ok=True)
    os.chmod(SCRATCH_ROOT, 0o700)
    tmp_dir = SCRATCH_ROOT / f"e2e-verify-{os.getpid()}"
    tmp_dir.mkdir(parents=True, exist_ok=True)
    os.chmod(tmp_dir, 0o700)

    rep = VerifierReport(milestone=args.milestone)
    try:
        check_fixtures_integrity(rep, tmp_dir)
        check_banned_brand_scan(rep)
        check_canonical_schema_and_repo_invariants(rep, args.milestone)
        check_tun_qos_and_lifecycle_contracts(rep, args.milestone)
        check_go_core(rep, args.milestone, tmp_dir)
        check_stock_upgrade(
            rep=rep,
            milestone=args.milestone,
            stock_source=args.stock_source,
            synthetic_stock=args.synthetic_stock,
            check_stdev=args.check_stdev,
            skip_swift_stdev=args.skip_swift_stdev,
            app_path=args.app,
            tmp_dir=tmp_dir,
        )
        check_packaging_and_signing(
            rep=rep,
            milestone=args.milestone,
            app_path=args.app,
            pkg_path=args.pkg,
            expected_team=args.expected_team,
            tmp_dir=tmp_dir,
        )
        if args.run_swift:
            run_swift_suites(rep, tmp_dir)
        else:
            rep.skip("swift.suite", "F15", "T4", "skipped (--run-swift not specified)")
    finally:
        safe_rmtree(tmp_dir)

    summary = rep.summary()
    if args.output is not None:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(summary, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    if args.json:
        print(json.dumps(summary, ensure_ascii=False, indent=2))
    else:
        status_label = "PASS" if summary["overallPassed"] else "FAIL"
        c = summary["counts"]
        print(
            f"[{status_label}] verify_tideway_overhaul_e2e.py milestone={args.milestone} "
            f"passed={c['passed']} failed={c['failed']} skipped={c['skipped']}"
        )
        for chk in summary["checks"]:
            tag = chk["status"].upper()
            print(f"  [{tag}] {chk['id']} ({chk['feature']}/{chk['tier']}): {chk['detail']}")
        if summary["artifacts"].get("pkgSHA256"):
            print(f"  pkgSHA256={summary['artifacts']['pkgSHA256']}")

    return 0 if summary["overallPassed"] else 1


if __name__ == "__main__":
    sys.exit(main())
