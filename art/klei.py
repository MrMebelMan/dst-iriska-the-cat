"""Readers/writers for Klei KTEX textures, build.bin and anim.bin (layouts per dstmodders/ktools)."""

import io
import struct
from dataclasses import dataclass, field

from PIL import Image


def strhash(s: str) -> int:
    h = 0
    for ch in s.lower():
        h = (ord(ch) + (h << 6) + (h << 16) - h) & 0xFFFFFFFF
    return h


class Reader:
    def __init__(self, data: bytes):
        self.data = data
        self.pos = 0

    def u32(self) -> int:
        (v,) = struct.unpack_from("<I", self.data, self.pos)
        self.pos += 4
        return v

    def u8(self) -> int:
        v = self.data[self.pos]
        self.pos += 1
        return v

    def f32(self, n: int = 1):
        v = struct.unpack_from(f"<{n}f", self.data, self.pos)
        self.pos += 4 * n
        return v if n > 1 else v[0]

    def string(self) -> str:
        n = self.u32()
        s = self.data[self.pos : self.pos + n].decode()
        self.pos += n
        return s

    def eof(self) -> bool:
        return self.pos >= len(self.data)


# KTEX


DXT5 = 2


def read_ktex(data: bytes) -> Image.Image:
    """Decode mip 0 to RGBA, rows in file order (bottom-up, i.e. UV v grows downwards in this image)."""
    if data[:4] != b"KTEX":
        raise ValueError("not a KTEX file")
    (hdr,) = struct.unpack_from("<I", data, 4)
    compression = (hdr >> 4) & 0x1F
    mips = (hdr >> 13) & 0x1F
    if compression != DXT5:
        raise ValueError(f"unsupported KTEX compression {compression}")
    w, h, _pitch, size = struct.unpack_from("<HHHI", data, 8)
    start = 8 + 10 * mips
    return Image.frombytes("RGBA", (w, h), data[start : start + size], "bcn", 3)


def _dxt5(img: Image.Image) -> bytes:
    buf = io.BytesIO()
    img.save(buf, "DDS", pixel_format="DXT5")
    return buf.getvalue()[128:]


def write_ktex(img: Image.Image) -> bytes:
    """Encode RGBA (same row order as read_ktex returns) as a PC DXT5 2D KTEX with a full mip chain."""
    img = img.convert("RGBA")
    levels = []
    w, h = img.size
    level = img
    while True:
        levels.append(level)
        if w == 1 and h == 1:
            break
        w, h = max(1, w // 2), max(1, h // 2)
        level = img.resize((w, h), Image.Resampling.LANCZOS)
    hdr = 0 | (DXT5 << 4) | (1 << 9) | (len(levels) << 13) | (3 << 18) | (0xFFF << 20)
    head = [b"KTEX", struct.pack("<I", hdr)]
    blobs = []
    for lv in levels:
        lw, lh = lv.size
        padded = lv
        if lw % 4 or lh % 4:
            padded = Image.new("RGBA", ((lw + 3) // 4 * 4, (lh + 3) // 4 * 4))
            padded.paste(lv)
        blob = _dxt5(padded)
        head.append(struct.pack("<HHHI", lw, lh, ((lw + 3) // 4) * 16, len(blob)))
        blobs.append(blob)
    return b"".join(head + blobs)


# build.bin


@dataclass
class Vertex:
    x: float
    y: float
    z: float
    u: float
    v: float
    w: float


@dataclass
class BuildFrame:
    framenum: int
    duration: int
    bbox: tuple[float, float, float, float]  # x, y, w, h (centre-based, build pixels)
    alphaidx: int
    alphacount: int
    verts: list[Vertex] = field(default_factory=list)

    def atlas_rect(self, aw: int, ah: int) -> tuple[int, int, int, int]:
        """Pixel box (left, top, right, bottom) of this frame in the decoded atlas."""
        us = [min(max(v.u, 0.0), 1.0) for v in self.verts]
        vs = [min(max(v.v, 0.0), 1.0) for v in self.verts]
        x0, y0 = int(min(us) * aw), int(min(vs) * ah)
        return x0, y0, x0 + int((max(us) - min(us)) * aw + 0.5), y0 + int((max(vs) - min(vs)) * ah + 0.5)

    def triangles_px(self, aw: int, ah: int):
        x0, y0, _, _ = self.atlas_rect(aw, ah)
        pts = [(v.u * aw - x0, v.v * ah - y0) for v in self.verts]
        return [pts[i : i + 3] for i in range(0, len(pts), 3)]


@dataclass
class Build:
    version: int
    name: str
    atlases: list[str]
    symbols: dict[int, list[BuildFrame]]  # hash -> frames, in file order
    names: dict[int, str]

    def frame_at(self, symbol_hash: int, animframe: int) -> BuildFrame | None:
        frames = self.symbols.get(symbol_hash)
        if not frames:
            return None
        for f in frames:
            if f.framenum <= animframe < f.framenum + max(f.duration, 1):
                return f
        return frames[0] if animframe < frames[0].framenum else frames[-1]


def read_build(data: bytes) -> Build:
    r = Reader(data)
    if data[:4] != b"BILD":
        raise ValueError("not a build file")
    r.pos = 4
    version = r.u32()
    numsymbols = r.u32()
    r.u32()  # total frame count
    name = r.string()
    atlases = [r.string() for _ in range(r.u32())]
    symbols: dict[int, list[BuildFrame]] = {}
    for _ in range(numsymbols):
        h = r.u32()
        frames = []
        for _ in range(r.u32()):
            framenum, duration = r.u32(), r.u32()
            bbox = r.f32(4)
            frames.append(BuildFrame(framenum, duration, bbox, r.u32(), r.u32()))
        symbols[h] = frames
    numverts = r.u32()
    verts = [Vertex(*r.f32(6)) for _ in range(numverts)]
    for frames in symbols.values():
        for f in frames:
            f.verts = verts[f.alphaidx : f.alphaidx + f.alphacount]
    names = {}
    if not r.eof():
        for _ in range(r.u32()):
            h = r.u32()
            names[h] = r.string()
    return Build(version, name, atlases, symbols, names)


def write_build(b: Build) -> bytes:
    def string(s: str) -> bytes:
        enc = s.encode()
        return struct.pack("<I", len(enc)) + enc

    out = [b"BILD", struct.pack("<III", b.version, len(b.symbols), sum(len(fs) for fs in b.symbols.values()))]
    out += [string(b.name), struct.pack("<I", len(b.atlases))] + [string(a) for a in b.atlases]
    verts: list[Vertex] = []
    for h, fs in b.symbols.items():
        out.append(struct.pack("<II", h, len(fs)))
        for f in fs:
            out.append(struct.pack("<II4fII", f.framenum, f.duration, *f.bbox, len(verts), len(f.verts)))
            verts += f.verts
    out.append(struct.pack("<I", len(verts)))
    out += [struct.pack("<6f", v.x, v.y, v.z, v.u, v.v, v.w) for v in verts]
    if b.names:
        out.append(struct.pack("<I", len(b.names)))
        out += [struct.pack("<I", h) + string(n) for h, n in b.names.items()]
    return b"".join(out)


# anim.bin


@dataclass
class Element:
    symbol: int
    frame: int
    layer: int
    matrix: tuple[float, float, float, float, float, float]  # a, b, c, d, tx, ty
    z: float


@dataclass
class AnimFrame(list):
    bbox: tuple[float, float, float, float] = (0.0, 0.0, 0.0, 0.0)
    events: list[int] = field(default_factory=list)

    def __hash__(self):
        return id(self)


@dataclass
class Anim:
    name: str
    facing: int
    bank: int
    framerate: float
    frames: list[AnimFrame]


@dataclass
class AnimFile:
    version: int
    anims: list[Anim]
    names: dict[int, str]


FACINGS = {
    1: "right", 2: "up", 4: "left", 8: "down",
    16: "upright", 32: "upleft", 64: "downright", 128: "downleft",
    5: "side", 48: "upside", 192: "downside", 240: "45s", 15: "90s", 255: "any",
}  # fmt: skip


def read_anims(data: bytes) -> list[Anim]:
    return read_anim_file(data).anims


def read_anim_file(data: bytes) -> AnimFile:
    if data[:4] != b"ANIM":
        raise ValueError("not an anim file")
    r = Reader(data)
    r.pos = 4
    version = r.u32()
    r.u32(), r.u32(), r.u32()  # element, frame, event totals
    anims = []
    for _ in range(r.u32()):
        name = r.string()
        facing = r.u8()
        bank = r.u32()
        framerate = r.f32()
        frames = []
        for _ in range(r.u32()):
            fr = AnimFrame()
            fr.bbox = r.f32(4)
            fr.events = [r.u32() for _ in range(r.u32())]
            for _ in range(r.u32()):
                sym, frame, layer = r.u32(), r.u32(), r.u32()
                matrix = r.f32(6)
                fr.append(Element(sym, frame, layer, matrix, r.f32()))
            frames.append(fr)
        anims.append(Anim(name, facing, bank, framerate, frames))
    names = {}
    if not r.eof():
        for _ in range(r.u32()):
            h = r.u32()
            names[h] = r.string()
    return AnimFile(version, anims, names)


def write_anim_file(af: AnimFile) -> bytes:
    def string(s: str) -> bytes:
        enc = s.encode()
        return struct.pack("<I", len(enc)) + enc

    frames = [fr for a in af.anims for fr in a.frames]
    out = [b"ANIM", struct.pack("<I", af.version)]
    out.append(struct.pack("<III", sum(len(fr) for fr in frames), len(frames), sum(len(fr.events) for fr in frames)))
    out.append(struct.pack("<I", len(af.anims)))
    for a in af.anims:
        out += [string(a.name), struct.pack("<BIfI", a.facing, a.bank, a.framerate, len(a.frames))]
        for fr in a.frames:
            out.append(struct.pack("<4fI", *fr.bbox, len(fr.events)))
            out += [struct.pack("<I", ev) for ev in fr.events]
            out.append(struct.pack("<I", len(fr)))
            out += [struct.pack("<III7f", e.symbol, e.frame, e.layer, *e.matrix, e.z) for e in fr]
    if af.names:
        out.append(struct.pack("<I", len(af.names)))
        out += [struct.pack("<I", h) + string(n) for h, n in af.names.items()]
    return b"".join(out)
