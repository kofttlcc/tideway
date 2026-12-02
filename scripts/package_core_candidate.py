#!/usr/bin/env python3
"""Copy a verified existing App and replace only its core for isolated checks."""
import datetime
import hashlib
import json
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys

if str(Path(__file__).resolve().parent) not in sys.path:
    sys.path.insert(0, str(Path(__file__).resolve().parent))
from _apfs_cow import clone_file, clone_tree


def run(*arguments):
    return subprocess.check_output(arguments, stderr=subprocess.STDOUT, text=True)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    root = Path(__file__).resolve().parents[1]
    base, core, build_receipt = map(lambda value: Path(value).resolve(), sys.argv[1:4])
    metadata = json.loads(build_receipt.read_text())
    if metadata["coreSHA256"] != digest(core):
        raise ValueError("candidate does not match its build receipt")
    if not base.is_dir() or base.suffix != ".app":
        raise ValueError("a packaged base App is required")
    run("/usr/bin/codesign", "--verify", "--deep", "--strict", str(base))
    official = root / "Vendor/sing-box-1.14.0-darwin-arm64/sing-box"
    expected, actual = run(str(official), "version"), run(str(core), "version")
    def features(text):
        return [line for line in text.splitlines()
                if line.startswith(("sing-box version", "Environment:", "Tags:", "CGO:"))]
    if features(expected) != features(actual):
        raise ValueError("candidate version, toolchain, tags or CGO differs from the fixed product core")
    stamp = datetime.datetime.now().astimezone()
    app = root / ".build" / ("Tideway-core-candidate-" + stamp.strftime("%Y%m%d-%H%M%S-%f") + ".app")
    clone_tree(base, app, symlinks=True)
    target = app / "Contents/Resources/sing-box"
    target.unlink()
    clone_file(core, target, preserve_stat=True)
    launch_file = app / "Contents/Resources/RuntimeAgent.plist"
    launch = plistlib.loads(launch_file.read_bytes())
    launch["ProgramArguments"][0] = str(app / "Contents/Resources/RuntimeAgent")
    launch_file.write_bytes(plistlib.dumps(launch))
    run("/usr/bin/codesign", "--force", "--sign", "-", "--identifier", "local.tideway.core.development",
        "--options", "runtime", "--timestamp=none", str(target))
    run("/usr/bin/codesign", "--force", "--sign", "-", "--identifier", "local.tideway.app.development",
        "--options", "runtime", "--timestamp=none", str(app))
    run("/usr/bin/codesign", "--verify", "--deep", "--strict", str(app))
    receipt = {"createdAt": stamp.isoformat(), "bundle": str(app), "baseBundle": str(base),
               "coreBuildReceipt": str(build_receipt), "sourceCoreSHA256": digest(core),
               "packagedCoreSHA256": digest(target), "coreVersionOutput": actual,
               "signing": "ad-hoc isolated candidate", "registered": False,
               "networkSettingsChanged": False, "mainProductPackageReplaced": False,
               "files": {str(p.relative_to(app)): digest(p) for p in app.rglob("*") if p.is_file()}}
    (root / "docs/evidence/product-process-candidate-package.json").write_text(
        json.dumps(receipt, ensure_ascii=False, indent=2) + "\n")
    print(app)


if __name__ == "__main__":
    main()
