#!/usr/bin/env python3
"""Shared APFS Copy-on-Write (`clonefile`) staging and safe cleanup helpers for Tideway scripts.

Design invariants:
- Same-volume APFS file and directory copies use `libSystem.B.dylib`'s `clonefile(2)`
  (0 B physical disk write, zero `fsync`).
- Cross-volume copies (e.g., VirtioFS shared workspace -> local APFS `/tmp` or staging dir,
  where `clonefile` returns `EXDEV`) cache large source files once atomically inside
  `/private/tmp/tideway-apfs-cow-cache/` keyed by `(st_dev, st_ino, st_mtime_ns, st_size)` and
  `clonefile` from that local APFS seed on every subsequent copy.
- When the destination itself resides on a non-APFS volume (e.g., VirtioFS `.build/`),
  gracefully falls back to streaming file copies without raising `EXDEV`.
"""

from __future__ import annotations

import ctypes
import errno
import hashlib
import os
import shutil
import stat
import subprocess
import uuid
from pathlib import Path

COW_CACHE_ROOT = Path(os.environ.get("TIDEWAY_APFS_COW_CACHE", "/private/tmp/tideway-apfs-cow-cache"))
# Files smaller than 64 KiB are trivial and not worth extra seed-cache metadata entries.
SEED_CACHE_THRESHOLD_BYTES = 64 * 1024

_LIBSYSTEM = ctypes.CDLL("/usr/lib/libSystem.B.dylib", use_errno=True)
_CLONEFILE = _LIBSYSTEM.clonefile
_CLONEFILE.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint32]
_CLONEFILE.restype = ctypes.c_int


def _try_clonefile(src: Path, dst: Path) -> int:
    """Invoke Darwin `clonefile(src, dst, 0)`. Returns 0 on success or POSIX errno on failure."""
    rc = _CLONEFILE(os.fsencode(src), os.fsencode(dst), 0)
    if rc == 0:
        return 0
    return ctypes.get_errno() or errno.EIO


def _ensure_cache_root() -> Path:
    COW_CACHE_ROOT.mkdir(parents=True, exist_ok=True)
    try:
        os.chmod(COW_CACHE_ROOT, 0o700)
    except OSError:
        pass
    return COW_CACHE_ROOT


def _seed_for_file(src: Path, st: os.stat_result) -> Path:
    cache_root = _ensure_cache_root()
    fp = f"pybin-v1|{st.st_dev}:{st.st_ino}:{st.st_mtime_ns}:{st.st_size}|{src.name}"
    digest = hashlib.sha256(fp.encode("utf-8")).hexdigest()[:24]
    safe_name = "".join(c if (c.isalnum() or c in "._-") else "-" for c in src.name)[:40] or "blob"
    seed = cache_root / f"pybin-{digest}-{safe_name}"
    try:
        sst = seed.stat()
        if stat.S_ISREG(sst.st_mode) and sst.st_size == st.st_size:
            return seed
    except OSError:
        pass

    tmp = cache_root / f"pybin-{digest}.tmp.{os.getpid()}.{uuid.uuid4().hex[:8]}"
    try:
        shutil.copyfile(src, tmp)
        os.chmod(tmp, stat.S_IMODE(st.st_mode) or 0o644)
        os.replace(tmp, seed)
    finally:
        if tmp.exists():
            try:
                tmp.unlink()
            except OSError:
                pass
    return seed


def safe_rmtree(path: Path | str) -> None:
    """Recursively remove a directory tree even when sealed files/dirs are read-only (`0400`/`0500`)."""
    p = Path(path)
    if not p.exists() and not p.is_symlink():
        return
    if p.is_symlink() or p.is_file():
        try:
            p.unlink()
        except OSError:
            pass
        return

    def _onerror(func, target, _exc_info):
        try:
            parent = os.path.dirname(target)
            if parent:
                os.chmod(parent, 0o700)
            st = os.lstat(target)
            if stat.S_ISDIR(st.st_mode):
                os.chmod(target, 0o700)
            elif stat.S_ISREG(st.st_mode):
                os.chmod(target, 0o600)
            func(target)
        except OSError:
            pass

    shutil.rmtree(p, onerror=_onerror)


def clone_file(
    src: Path | str,
    dst: Path | str,
    *,
    preserve_stat: bool = False,
    mode: int | None = None,
) -> Path:
    """Copy a single regular file using APFS CoW `clonefile` (two-stage seed cache across mounts).

    Never calls `fsync`. Replaces `dst` if it already exists.
    """
    src_p = Path(src)
    dst_p = Path(dst)
    dst_p.parent.mkdir(parents=True, exist_ok=True)
    if dst_p.exists() or dst_p.is_symlink():
        dst_p.unlink()

    err = _try_clonefile(src_p, dst_p)
    if err != 0:
        st = src_p.stat()
        if err in (errno.EXDEV, errno.ENOTSUP) and stat.S_ISREG(st.st_mode) and st.st_size >= SEED_CACHE_THRESHOLD_BYTES:
            seed = _seed_for_file(src_p, st)
            err2 = _try_clonefile(seed, dst_p)
            if err2 != 0:
                shutil.copyfile(seed, dst_p)
        else:
            shutil.copyfile(src_p, dst_p)

    if preserve_stat:
        shutil.copystat(src_p, dst_p, follow_symlinks=True)
    if mode is not None:
        os.chmod(dst_p, mode)
    return dst_p


def _tree_has_symlinks(root: Path) -> bool:
    for cur, dirs, files in os.walk(root, followlinks=False):
        base = Path(cur)
        for name in dirs:
            if (base / name).is_symlink():
                return True
        for name in files:
            if (base / name).is_symlink():
                return True
    return False


def clone_tree(
    src: Path | str,
    dst: Path | str,
    *,
    symlinks: bool = False,
) -> Path:
    """Copy a directory tree using APFS CoW (`clonefile` / `cp -cR` on same volume,
    two-stage APFS seed cache across VirtioFS -> APFS mounts).

    Matches `shutil.copytree` contract: raises `FileExistsError` if `dst` already exists.
    """
    src_p = Path(src)
    dst_p = Path(dst)
    if dst_p.exists() or dst_p.is_symlink():
        raise FileExistsError(errno.EEXIST, os.strerror(errno.EEXIST), str(dst_p))
    dst_p.parent.mkdir(parents=True, exist_ok=True)

    same_volume = False
    try:
        same_volume = src_p.stat().st_dev == dst_p.parent.stat().st_dev
    except OSError:
        same_volume = False

    if same_volume and (symlinks or not _tree_has_symlinks(src_p)):
        if _try_clonefile(src_p, dst_p) == 0:
            return dst_p
        proc = subprocess.run(["/bin/cp", "-cR", str(src_p), str(dst_p)], capture_output=True, text=True)
        if proc.returncode == 0:
            return dst_p
        if dst_p.exists():
            safe_rmtree(dst_p)

    # Cross-volume or dereferencing symlinks: walk and CoW-clone each regular file via local APFS seed cache.
    dst_p.mkdir(parents=True, exist_ok=False)
    for cur_root, dir_names, file_names in os.walk(src_p, followlinks=False):
        cur = Path(cur_root)
        rel = cur.relative_to(src_p)
        target_dir = dst_p if rel == Path(".") else (dst_p / rel)
        target_dir.mkdir(parents=True, exist_ok=True)

        kept_dirs: list[str] = []
        for dname in dir_names:
            d_src = cur / dname
            d_dst = target_dir / dname
            if d_src.is_symlink():
                if symlinks:
                    os.symlink(os.readlink(d_src), d_dst)
                else:
                    shutil.copytree(d_src.resolve(), d_dst, symlinks=False)
            else:
                d_dst.mkdir(parents=True, exist_ok=True)
                shutil.copystat(d_src, d_dst, follow_symlinks=False)
                kept_dirs.append(dname)
        dir_names[:] = kept_dirs

        for fname in file_names:
            f_src = cur / fname
            f_dst = target_dir / fname
            if f_src.is_symlink():
                if symlinks:
                    os.symlink(os.readlink(f_src), f_dst)
                else:
                    clone_file(f_src.resolve(), f_dst, preserve_stat=True)
            else:
                clone_file(f_src, f_dst, preserve_stat=True)

    shutil.copystat(src_p, dst_p, follow_symlinks=False)
    return dst_p
