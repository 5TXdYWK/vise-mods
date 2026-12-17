"""Extend a GTA VI texture pool (`.ttpf`, RDS5) with extra 2D textures.

The game's drawables name textures by 64-bit keys; the pixels live in the
`.ttpf` pools under data/ttdb. This module reads an existing small pool,
keeps every stock texture intact, and appends new 2D textures into the same
pool using the GPU's Gfx10 tile layout (the inverse of OpenRAGE's untiler).

Supported formats: BC1_UNORM / BC1_UNORM_SRGB (71/72), BC3_UNORM (77),
BC5_UNORM (83) and BC7_UNORM / BC7_UNORM_SRGB (98/99) as input descriptors.
PNG encoding uses Pillow's DXT1/DXT5/BC5 compressors for BC1/BC3/BC5.
"""
import argparse
import math
import struct
import zlib
from pathlib import Path

from PIL import Image

# Gfx10 patterns from Mesa addrlib (same tables as OpenRAGE ttpfs layout.rs)
PATTERNS_4K = [
    [1, 2, 3, 4, -1, -2, -3, -4, -5, 5, -6, 6],
    [0, 1, 2, 3, -1, -2, -3, 4, -4, 5, -5, 6],
    [0, 0, 1, 2, -1, -2, -3, 3, -4, 4, -5, 5],
    [0, 0, 0, 1, -1, -2, 2, 3, -3, 4, -4, 5],
    [0, 0, 0, 0, -1, -2, 1, 2, -3, 3, -4, 4],
]
PATTERNS_64K = [
    [1, 2, 3, -2, -1, -3, 4, -4, -5, 5, -6, 6, -7, 7, -8, 8],
    [0, 1, 2, 3, -1, -2, -3, 4, -4, 5, -5, 6, -6, 7, -7, 8],
    [0, 0, 1, 2, -1, -2, 3, -3, -4, 4, -5, 5, -6, 6, -7, 7],
    [0, 0, 0, 1, -1, 2, 3, -2, -3, 4, -4, 5, -5, 6, -6, 7],
    [0, 0, 0, 0, 1, -1, 2, -2, -3, 3, -4, 4, -5, 5, -6, 6],
]
TAIL_GRID = [(16, 16), (16, 8), (8, 8), (8, 4), (4, 4)]

ELEMENT_BYTES = {
    71: 8, 72: 8,       # BC1
    77: 8, 78: 8,       # BC3? BC3 is 16 bytes; fixed below
    80: 8, 81: 8,       # BC4
    83: 16, 84: 16,     # BC5
    98: 16, 99: 16,     # BC7
}
ELEMENT_BYTES[77] = 16
ELEMENT_BYTES[78] = 16
BLOCK_FORMATS = set(range(70, 85)) | {95, 96, 98, 99}


def element_bytes(fmt: int) -> int:
    if fmt not in ELEMENT_BYTES:
        raise ValueError(f"unsupported format {fmt}")
    return ELEMENT_BYTES[fmt]


def _part(pattern, v: int, from_x: bool) -> int:
    acc = 0
    for bit, s in enumerate(pattern):
        if from_x and s > 0:
            acc |= ((v >> (s - 1)) & 1) << bit
        elif not from_x and s < 0:
            acc |= ((v >> (-s - 1)) & 1) << bit
    return acc


class Level:
    __slots__ = ("across", "down", "stored_across", "tile_x", "tile_y", "offset", "region", "tail")

    def __init__(self, across, down, stored_across, tile_x, tile_y, region, tail=False):
        self.across = across
        self.down = down
        self.stored_across = stored_across
        self.tile_x = tile_x
        self.tile_y = tile_y
        self.offset = 0
        self.region = region
        self.tail = tail


class Layout:
    """Ported from OpenRAGE rage-formats texture/ttpf/layout.rs."""

    def __init__(self, width: int, height: int, mips: int, fmt: int, tile: int):
        element = element_bytes(fmt)
        log = element.bit_length() - 1
        block = 4 if fmt in BLOCK_FORMATS else 1
        across = (width + block - 1) // block
        down = (height + block - 1) // block
        if mips < 1:
            raise ValueError("mips must be >= 1")
        half_bits, max_tail = (6, 8) if tile == 4096 else (8, 12)
        self.tile = tile
        self.element = element
        self.tile_across = 1 << (half_bits - log // 2)
        self.tile_down = 1 << (half_bits - (log + 1) // 2)

        def size_of(i):
            return max(1, (across + (1 << i) - 1) >> i), max(1, (down + (1 << i) - 1) >> i)

        levels = []
        tail = mips
        for i in range(mips):
            w, h = size_of(i)
            if mips > 1 and w <= self.tile_across // 2 and h <= self.tile_down and mips - i <= max_tail:
                tail = i
                break
            stored_across = ((w + self.tile_across - 1) // self.tile_across) * self.tile_across
            stored_down = ((h + self.tile_down - 1) // self.tile_down) * self.tile_down
            levels.append(Level(w, h, stored_across, 0, 0, stored_across * stored_down * element, tail=False))
        offset = tile if tail < mips else 0
        for lv in reversed(levels):
            lv.offset = offset
            offset += lv.region
        # small levels sharing the tail tile
        grid_x, grid_y = TAIL_GRID[log]
        for i in range(tail, mips):
            entry = max_tail - 1 - (i - tail)
            place = (16 << entry) if entry > 6 else (entry << 8)
            x = y = 0
            for bit in range(6):
                x |= ((place >> (9 + 2 * bit)) & 1) << bit
                y |= ((place >> (8 + 2 * bit)) & 1) << bit
            w, h = size_of(i)
            levels.append(Level(w, h, self.tile_across, x * grid_x, y * grid_y, tile, tail=True))
        self.levels = levels
        self.tail = tail
        self.size = offset

    def encode_level(self, level_index: int, data: bytes, out: bytearray, tail_buf: bytearray):
        lv = self.levels[level_index]
        element = self.element
        expect = lv.across * lv.down * element
        if len(data) != expect:
            raise ValueError(f"level {level_index}: expected {expect} bytes, got {len(data)}")
        pattern = PATTERNS_4K if self.tile == 4096 else PATTERNS_64K
        pat = pattern[element.bit_length() - 1]
        tiles_across = lv.stored_across // self.tile_across
        xparts = [_part(pat, x + lv.tile_x, True) for x in range(lv.across)]
        src = 0
        if lv.tail:
            for y in range(lv.down):
                ypart = _part(pat, y + lv.tile_y, False)
                for x in range(lv.across):
                    at = xparts[x] | ypart
                    tail_buf[at:at + element] = data[src:src + element]
                    src += element
        else:
            base = out
            for y in range(lv.down):
                row = (y // self.tile_down) * tiles_across
                ypart = _part(pat, y, False)
                for x in range(lv.across):
                    tile = row + x // self.tile_across
                    at = lv.offset + tile * self.tile + (xparts[x] | ypart)
                    base[at:at + element] = data[src:src + element]
                    src += element

    def tiled(self, levels: list[bytes]) -> bytes:
        """Tile level payloads (largest first, linear 4x4-block rows) into a GPU allocation."""
        if len(levels) != len(self.levels):
            raise ValueError(f"expected {len(self.levels)} mip levels, got {len(levels)}")
        out = bytearray(self.size)
        tail_buf = bytearray(self.tile) if self.tail < len(self.levels) else None
        for i, data in enumerate(levels):
            self.encode_level(i, data, out, tail_buf)
        if tail_buf is not None:
            out[0:self.tile] = tail_buf
        return bytes(out)

    def untile(self, level_index: int, allocation: bytes) -> bytes:
        """Inverse of encode_level, for self-checks."""
        lv = self.levels[level_index]
        element = self.element
        pattern = PATTERNS_4K if self.tile == 4096 else PATTERNS_64K
        pat = pattern[element.bit_length() - 1]
        out = bytearray(lv.across * lv.down * element)
        tiles_across = lv.stored_across // self.tile_across
        xparts = [_part(pat, x + lv.tile_x, True) for x in range(lv.across)]
        dst = 0
        for y in range(lv.down):
            if lv.tail:
                ypart = _part(pat, y + lv.tile_y, False)
                for x in range(lv.across):
                    at = xparts[x] | ypart
                    out[dst:dst + element] = allocation[at:at + element]
                    dst += element
            else:
                row = (y // self.tile_down) * tiles_across
                ypart = _part(pat, y, False)
                for x in range(lv.across):
                    tile = row + x // self.tile_across
                    at = lv.offset + tile * self.tile + (xparts[x] | ypart)
                    out[dst:dst + element] = allocation[at:at + element]
                    dst += element
        return bytes(out)


# ---- reading/writing RDS5 pools ---------------------------------------------------------------

def _chunk_words(d: bytes):
    if d[:4] != b"RDS5":
        raise ValueError("not an RDS5 texture pool")
    count = struct.unpack_from("<I", d, 4)[0]
    size_word = struct.unpack_from("<Q", d, 8)[0]
    virtual_size = size_word & 0x00FFFFFFFFFFFFFF
    words = [struct.unpack_from("<Q", d, 24 + i * 8)[0] for i in range(count - 1)]
    chunks = []
    for w, nxt in zip(words, words[1:]):
        off = (w & 0x3FFFFFF) * 256
        end = (nxt & 0x3FFFFFF) * 256
        va = ((w >> 30) & 0x3FFFFF) * 4096
        va_end = ((nxt >> 30) & 0x3FFFFF) * 4096
        pad = w >> 52
        codec = (w >> 26) & 15
        packed = d[off:end - pad]
        chunks.append((va, va_end - va, codec, packed))
    return virtual_size, chunks


def parse_pool(d: bytes):
    """Return (virtual_size, chunks, descriptors, keys); descriptors are raw 12-byte fields."""
    virtual_size, chunks = _chunk_words(d)
    count = struct.unpack_from("<I", d, 4)[0]
    # RDS5 row 0 is the stored ETPF directory body (normally at file offset 0x100).
    row0 = struct.unpack_from("<Q", d, 16)[0]
    etpf = (row0 & 0x3FFFFFF) * 256
    if d[etpf:etpf + 4] != b"ETPF":
        raise ValueError("pool has no ETPF table")
    version, nt, recsize = struct.unpack_from("<III", d, etpf + 4)
    if version != 634 or recsize < nt * 16:
        raise ValueError(f"unsupported ETPF version {version}")
    descs = [struct.unpack_from("<III", d, etpf + 16 + i * 16) for i in range(nt)]
    keys_at = etpf + 16 + nt * 16
    keys = [struct.unpack_from("<Q", d, keys_at + i * 8)[0] for i in range(nt)]
    return virtual_size, chunks, descs, keys


def descriptor_fields(desc):
    a, b, c = desc
    return {
        "width": (a & 0x3FFF) + 1,
        "height": ((a >> 14) & 0x3FFF) + 1,
        "mips": (a >> 28) + (b & 7),
        "format": (b >> 3) & 0x7F,
        "depth": ((b >> 10) & 0x7FF) + 1,
        "dimension": (b >> 21) & 3,
        "mode": b >> 23,
        "earlier_copies": b & 7,
        "base": (((c & 0x1FFFFF) * 4096) if (c & 0x1FFFFF) not in (0, 0x1FFFFF) else None),
    }


def make_descriptor(width, height, mips, fmt, base, mode=0, dimension=1, depth=1):
    if not (1 <= width <= 16384 and 1 <= height <= 16384 and 1 <= mips <= 15):
        raise ValueError("dimensions or mips out of range")
    a = (width - 1) | ((height - 1) << 14) | (mips << 28)
    b = (fmt << 3) | ((depth - 1) << 10) | (dimension << 21) | (mode << 23)
    c = (base // 4096) & 0x1FFFFF
    return (a, b, c)


def raw_allocation_of(chunks, base, span):
    """Contiguous raw bytes of [base, base+span) after decompressing pool chunks."""
    out = bytearray()
    pos = base
    end = base + span
    for va, size, codec, packed in sorted(chunks, key=lambda c: c[0]):
        cend = va + size
        if cend <= pos or va >= end:
            continue
        if codec == 0:
            raw = packed
        elif codec == 8:
            raw = zlib.decompress(packed)
        else:
            raise ValueError(f"cannot decompress pool codec {codec}")
        if len(raw) != size:
            raise ValueError(f"chunk at {va:#x} unpacked to {len(raw)}, expected {size}")
        if va <= pos:
            out += raw[pos - va:pos - va + min(end, cend) - pos]
            pos += min(end, cend) - pos
        else:
            raise ValueError(f"gap in pool coverage before {pos:#x}")
    if pos < end:
        raise ValueError(f"pool chunks do not cover {base:#x}..{end:#x}")
    return bytes(out)


def build_pool(records: list[dict]) -> bytes:
    """Build a standalone RDS5 pool from records:
    {width,height,mips,format,mode,raw,key} where raw is the tiled allocation.
    The ETPF key list is sorted ascending (as every stock pool is); the game looks
    keys up by binary search, so appending out of order makes textures unresolved."""
    records = sorted(records, key=lambda r: r["key"])
    for a, b in zip(records, records[1:]):
        if a["key"] == b["key"]:
            raise ValueError(f"duplicate texture key {a['key']:#x}")
    n = len(records)
    n_chunks = n
    # RDS5 rows: row 0 = stored ETPF directory, rows 1..n = texture bodies, last = sentinel.
    count = n_chunks + 2
    etpf = (16 + count * 8 + 255) // 256 * 256
    table_end = etpf + 16 + n * 16 + n * 8
    # Row 0's decoded allocation (VA 0..4096) is the ETPF directory padded to 4 KiB;
    # body allocations start at VA 4096 and the first body begins after the directory.
    first_va = 4096
    chunk_start = etpf + first_va
    if table_end > chunk_start:
        raise ValueError("ETPF table does not fit in the first 4 KiB directory allocation")
    if chunk_start % 256:
        raise ValueError("first body offset is not 256-byte aligned")

    # Assign virtual pages starting at page 1 (page 0 is the directory).
    va = first_va
    for rec in records:
        if len(rec["raw"]) % 4096:
            raise ValueError("texture allocation size must be page aligned")
        rec["base"] = va
        va += len(rec["raw"])
    virtual_size = va

    # Compress each allocation into one zlib chunk, padding the file range to 256 bytes.
    file_parts = []
    cur = chunk_start
    chunk_words = []
    for rec in records:
        raw = rec["raw"]
        packed = zlib.compress(raw, 9)
        pad = (- (cur + len(packed))) % 256
        chunk_words.append(
            ((cur // 256) & 0x3FFFFFF)
            | (8 << 26)
            | (((rec["base"] // 4096) & 0x3FFFFF) << 30)
            | ((pad & 0xFFF) << 52)
        )
        file_parts.append(packed + bytes(pad))
        cur += len(packed) + pad
    file_size = cur
    chunk_words.append(
        ((file_size // 256) & 0x3FFFFFF)
        | (((virtual_size // 4096) & 0x3FFFFF) << 30)
    )

    out = bytearray(etpf)
    out[0:4] = b"RDS5"
    struct.pack_into("<I", out, 4, count)
    struct.pack_into("<Q", out, 8, (22 << 56) | virtual_size)
    # Row 0: ETPF directory at etpf, stored (codec 0), virtual address 0, no padding.
    struct.pack_into("<Q", out, 16, (etpf // 256) & 0x3FFFFFF)
    for i, w in enumerate(chunk_words):
        struct.pack_into("<Q", out, 24 + i * 8, w)
    out += b"ETPF"
    out += struct.pack("<III", 634, n, n * 16)
    for rec in records:
        desc = make_descriptor(rec["width"], rec["height"], rec["mips"], rec["format"], rec["base"], rec.get("mode", 0))
        out += struct.pack("<IIII", *desc, 0)  # 16-byte ETPF record (last word unused)
    for rec in records:
        out += struct.pack("<Q", rec["key"])
    out += bytes(chunk_start - len(out))
    for part in file_parts:
        out += part
    return bytes(out)


# Runtime add path (gta6-texture-swap): the ETPF header's 4th number grows by 256 per added texture.
APPEND_POOL_BYTES = 256


def extend_pool(base_data: bytes, additions: list[dict]) -> bytes:
    """Append 2D textures to `base_data` without touching any stock texture.

    Each addition: {key, width, height, mips, format, mode, raw}. Stock records,
    keys, chunk bytes and virtual addresses stay untouched (index 0 preserved).
    Added keys must sort after the stock pool's last key and are appended in key
    order. The ETPF header's 4th number grows by 256 per add and the sentinel
    repeats the last body's codec/pad, matching the proven append-only layout.
    """
    if not additions:
        return bytes(base_data)
    if base_data[:4] != b"RDS5":
        raise ValueError("not an RDS5 texture pool")
    cc = struct.unpack_from("<I", base_data, 4)[0]
    size_word = struct.unpack_from("<Q", base_data, 8)[0]
    vsize = size_word & 0x00FFFFFFFFFFFFFF
    rows = list(struct.unpack_from(f"<{cc}Q", base_data, 16))
    etpf = (rows[0] & 0x3FFFFFF) * 256
    if etpf != (24 + (cc - 1) * 8 + 255) // 256 * 256:
        raise ValueError("pool ETPF offset does not follow the chunk table")
    if base_data[etpf:etpf + 4] != b"ETPF":
        raise ValueError("pool has no ETPF table")
    _, version, stock_n, stock_pool = struct.unpack_from("<4sIII", base_data, etpf)
    if version != 634:
        raise ValueError(f"unsupported ETPF version {version}")
    stock_recs = base_data[etpf + 16:etpf + 16 + 16 * stock_n]
    keys_at = etpf + 16 + 16 * stock_n
    stock_keys = list(struct.unpack_from(f"<{stock_n}Q", base_data, keys_at))
    if stock_keys != sorted(stock_keys) or len(set(stock_keys)) != stock_n:
        raise ValueError("stock pool keys are not strictly ascending")
    end = (rows[-1] & 0x3FFFFFF) * 256
    if end != len(base_data):
        raise ValueError("stock pool sentinel offset is not the file length")
    if ((rows[-1] >> 30) & 0x3FFFFF) * 4096 != vsize:
        raise ValueError("stock pool sentinel virtual address does not match header")

    additions = sorted(additions, key=lambda a: a["key"])
    taken = set(stock_keys)
    last_key = stock_keys[-1] if stock_keys else -1
    for add in additions:
        key = add["key"]
        if key <= last_key or key in taken:
            raise ValueError(f"added texture key {key:#x} must be unique and sort after stock last key {last_key:#x}")
        if len(add["raw"]) % 4096:
            raise ValueError("texture allocation size must be page aligned")
        taken.add(key)
    n_add = len(additions)
    new_cc = cc + n_add
    if (24 + (new_cc - 1) * 8 + 255) // 256 * 256 != etpf:
        raise ValueError("ETPF directory would relocate when appending textures")

    out = bytearray(base_data)
    rows = rows[:-1]  # keep stock directory + stock body rows, replace stock sentinel
    va = vsize
    last_pad = 0
    new_recs = []
    for add in additions:
        raw = add["raw"]
        packed = zlib.compress(raw, 9)
        off = len(out)
        pad = (-(off + len(packed))) % 256
        if off % 256 or pad > 0xFFF:
            raise ValueError("texture chunk offset/padding out of range")
        rows.append(
            ((off // 256) & 0x3FFFFFF)
            | (8 << 26)
            | (((va // 4096) & 0x3FFFFF) << 30)
            | ((pad & 0xFFF) << 52)
        )
        out += packed + bytes(pad)
        rec = make_descriptor(add["width"], add["height"], add["mips"], add["format"], va, mode=add.get("mode", 0))
        new_recs.append(struct.pack("<IIII", *rec, 0))
        va += len(raw)
        last_pad = pad
    new_vsize = va
    rows.append(
        ((len(out) // 256) & 0x3FFFFFF)
        | (8 << 26)
        | (((new_vsize // 4096) & 0x3FFFFF) << 30)
        | ((last_pad & 0xFFF) << 52)
    )
    assert len(rows) == new_cc

    out[0:4] = b"RDS5"
    struct.pack_into("<I", out, 4, new_cc)
    struct.pack_into("<Q", out, 8, (size_word & 0xFF00000000000000) | new_vsize)
    for i, w in enumerate(rows):
        struct.pack_into("<Q", out, 16 + i * 8, w)

    n_new = stock_n + n_add
    pool_new = stock_pool + APPEND_POOL_BYTES * n_add
    stated = 16 + 32 * n_new + pool_new
    row1_off = (rows[1] & 0x3FFFFFF) * 256
    dir_end = etpf + 16 + 16 * n_new + 8 * n_new
    if stated > row1_off - etpf or dir_end > row1_off:
        raise ValueError("ETPF directory does not fit in the first allocation")
    struct.pack_into("<4sIII", out, etpf, b"ETPF", 634, n_new, pool_new)
    out[etpf + 16:etpf + 16 + 16 * stock_n] = stock_recs
    out[etpf + 16 + 16 * stock_n:etpf + 16 + 16 * n_new] = b"".join(new_recs)
    kp = etpf + 16 + 16 * n_new
    keys_bytes = struct.pack(f"<{stock_n}Q", *stock_keys) + b"".join(
        struct.pack("<Q", a["key"]) for a in additions
    )
    out[kp:kp + 8 * n_new] = keys_bytes
    out[dir_end:row1_off] = bytes(row1_off - dir_end)
    return bytes(out)


# ---- PNG -> BC mip payloads -------------------------------------------------------------------

def _compress_bc(im: Image.Image, kind: str) -> bytes:
    """Compress one mip level with Pillow's bcn encoder; returns raw block rows."""
    import io
    if kind == "BC1":
        buf = io.BytesIO()
        im.convert("RGB").save(buf, format="DDS", pixel_format="DXT1")
        return buf.getvalue()[128:]
    if kind == "BC3":
        buf = io.BytesIO()
        im.convert("RGBA").save(buf, format="DDS", pixel_format="DXT5")
        return buf.getvalue()[128:]
    if kind == "BC5":
        buf = io.BytesIO()
        im.convert("RGB").save(buf, format="DDS", pixel_format="BC5")
        return buf.getvalue()[148:]
    raise ValueError(kind)


def mip_chain(im: Image.Image, mips: int | None = None):
    """Generate PIL mip levels, largest first."""
    w, h = im.size
    n = (int(math.floor(math.log2(max(w, h)))) + 1) if mips is None else mips
    levels = [im]
    for _ in range(1, n):
        levels.append(levels[-1].resize((max(1, levels[-1].width // 2), max(1, levels[-1].height // 2)), Image.LANCZOS))
    return levels


def encode_texture(path: Path, fmt: int, mips: int | None = 9, normal_map: bool = False, mode: int = 0):
    """Return (width, height, mips, format, mode, raw_allocation) for a PNG + DXGI BC format.
    GTA VI stock 1K textures use 9 mip levels (down to 4x4); BC1 sRGB uses mode 4
    (4 KiB tiles) while BC3/BC5 use mode 0 (64 KiB tiles)."""
    im = Image.open(path)
    w, h = im.size
    if fmt in (71, 72):
        kind = "BC1"
    elif fmt in (77, 78):
        kind = "BC3"
    elif fmt in (83, 84):
        kind = "BC5"
    else:
        raise ValueError(f"PNG encoder does not support format {fmt}")
    levels = mip_chain(im, mips)
    payloads = []
    for lv in levels:
        if normal_map and kind == "BC5":
            # Renormalise the RGB normal after each downsample so the encoded XY stays unit length.
            import numpy as np
            a = np.asarray(lv.convert("RGB"), dtype=np.float32) / 127.5 - 1.0
            ln = np.sqrt((a * a).sum(axis=2, keepdims=True))
            ln = np.where(ln > 1e-6, ln, 1.0)
            a = a / ln
            lv = Image.fromarray(np.round((a * 0.5 + 0.5) * 255.0).clip(0, 255).astype("uint8"), "RGB")
        payloads.append(_compress_bc(lv, kind))
    tile = 65536 if ((mode >> 1) & 0xF) == 0 else 4096
    layout = Layout(w, h, len(levels), fmt, tile)
    return w, h, len(levels), fmt, mode, layout.tiled(payloads)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--base", required=True, help="stock small .ttpf pool to extend")
    ap.add_argument("--out", required=True, help="output .ttpf path")
    ap.add_argument("--texture", action="append", default=[], metavar="KEY:FORMAT:PNG",
                    help="texture key (hex), DXGI format (71/72/77/78/83/98/99), PNG path; repeatable")
    ap.add_argument("--mips", type=int, default=9, help="mip levels to encode (stock 1K pools use 9)")
    ap.add_argument("--mode", type=int, default=0, help="pool surface mode (0 = 64 KiB tiles, 4 = 4 KiB tiles)")
    ap.add_argument("--normal-map", action="store_true", help="renormalise BC5 normal maps during mip generation")
    a = ap.parse_args()
    adds = []
    for spec in a.texture:
        key_s, fmt_s, path = spec.split(":", 2)
        key = int(key_s, 16)
        fmt = int(fmt_s, 0)
        w, h, mips, _, mode, raw = encode_texture(Path(path), fmt, a.mips, normal_map=a.normal_map and fmt in (83, 84), mode=a.mode)
        adds.append({"key": key, "width": w, "height": h, "mips": mips, "format": fmt, "mode": mode, "raw": raw})
    base = Path(a.base).read_bytes()
    out = extend_pool(base, adds)
    Path(a.out).write_bytes(out)
    print(f"wrote {a.out}: {len(out)} bytes, {len(adds)} added texture(s), base {len(parse_pool(base)[2])} kept")


if __name__ == "__main__":
    main()
