#!/usr/bin/env python3
"""Rebuild Resources/Branding/AppIcon.icns with stripped, compressed Retina PNG chunks (~200 KiB)."""
from __future__ import annotations

import argparse
import shutil
import struct
import subprocess
import tempfile
import zlib
from pathlib import Path

ICNS_CHUNKS: tuple[tuple[bytes, int], ...] = (
    (b"icp4", 16),
    (b"ic11", 32),
    (b"icp5", 32),
    (b"ic12", 64),
    (b"ic07", 128),
    (b"ic13", 256),
    (b"ic08", 256),
    (b"ic14", 512),
    (b"ic09", 512),
    (b"ic10", 1024),
)

KEEP_PNG_CHUNKS = {b"IHDR", b"PLTE", b"tRNS", b"IDAT", b"IEND"}


def strip_png_ancillary_chunks(raw: bytes) -> bytes:
    if not raw.startswith(b"\x89PNG\r\n\x1a\n"):
        raise ValueError("Invalid PNG header")
    out = bytearray(b"\x89PNG\r\n\x1a\n")
    pos = 8
    idat_payloads: list[bytes] = []
    ihdr_done = False
    while pos + 8 <= len(raw):
        length = struct.unpack(">I", raw[pos : pos + 4])[0]
        ctype = raw[pos + 4 : pos + 8]
        cdata = raw[pos + 8 : pos + 8 + length]
        pos += 12 + length
        if ctype not in KEEP_PNG_CHUNKS:
            continue
        if ctype == b"IDAT":
            idat_payloads.append(cdata)
            continue
        if ctype == b"IEND" and idat_payloads:
            decompressed = zlib.decompress(b"".join(idat_payloads))
            recompressed = zlib.compress(decompressed, level=9)
            crc = zlib.crc32(b"IDAT" + recompressed) & 0xFFFFFFFF
            out += struct.pack(">I", len(recompressed)) + b"IDAT" + recompressed + struct.pack(">I", crc)
            idat_payloads.clear()
        crc = zlib.crc32(ctype + cdata) & 0xFFFFFFFF
        out += struct.pack(">I", len(cdata)) + ctype + cdata + struct.pack(">I", crc)
        if ctype == b"IHDR":
            ihdr_done = True
    if not ihdr_done:
        raise ValueError("PNG missing IHDR")
    return bytes(out)


def render_png_at_size(src_png: Path, size: int, workdir: Path) -> bytes:
    out_png = workdir / f"icon_{size}.png"
    if shutil.which("sips"):
        subprocess.run(
            ["/usr/bin/sips", "-z", str(size), str(size), "-s", "format", "png", str(src_png), "--out", str(out_png)],
            check=True,
            capture_output=True,
        )
    else:
        from PIL import Image  # type: ignore

        with Image.open(src_png) as img:
            resized = img.convert("RGBA").resize((size, size), Image.Resampling.LANCZOS)
            quantized = resized.quantize(colors=256, method=Image.Quantize.FASTOCTREE)
            quantized.save(out_png, format="PNG", optimize=True, compress_level=9)

    if shutil.which("pngquant"):
        q_png = workdir / f"icon_{size}_q.png"
        proc = subprocess.run(
            ["pngquant", "--force", "--quality=82-96", "--speed=1", "--strip", "--output", str(q_png), str(out_png)],
            capture_output=True,
        )
        if proc.returncode == 0 and q_png.is_file() and q_png.stat().st_size < out_png.stat().st_size:
            out_png = q_png

    return strip_png_ancillary_chunks(out_png.read_bytes())


def build_icns(src_png: Path, dst_icns: Path) -> int:
    with tempfile.TemporaryDirectory(prefix="tideway-icns-") as tmp:
        workdir = Path(tmp)
        size_cache: dict[int, bytes] = {}
        body = bytearray()
        for tag, size in ICNS_CHUNKS:
            if size not in size_cache:
                size_cache[size] = render_png_at_size(src_png, size, workdir)
            png_bytes = size_cache[size]
            body += tag + struct.pack(">I", 8 + len(png_bytes)) + png_bytes
        icns_bytes = b"icns" + struct.pack(">I", 8 + len(body)) + bytes(body)
        dst_icns.write_bytes(icns_bytes)
        return len(icns_bytes)


def main() -> None:
    root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--src", type=Path, default=root / "Resources/Branding/AppIcon-1024.png")
    parser.add_argument("--dst", type=Path, default=root / "Resources/Branding/AppIcon.icns")
    parser.add_argument("--max-bytes", type=int, default=350 * 1024)
    args = parser.parse_args()
    before = args.dst.stat().st_size if args.dst.exists() else 0
    after = build_icns(args.src, args.dst)
    print(f"AppIcon.icns optimized: {before} -> {after} bytes ({after / 1024:.1f} KiB)")
    if after > args.max_bytes:
        raise SystemExit(f"AppIcon.icns still exceeds max-bytes ({after} > {args.max_bytes})")


if __name__ == "__main__":
    main()
