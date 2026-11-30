"""Iriska art pipeline: extract Kittington parts, redraw them with the OpenAI image API, preview, pack."""

import argparse
import base64
import bisect
import copy
import html
import io
import math
import mimetypes
import os
import shutil
import sys
import time
import zipfile
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter
from PIL.PngImagePlugin import PngInfo

import klei

ROOT = Path(__file__).resolve().parent
WORK = ROOT / "work"
ORIG_PARTS = WORK / "kittington" / "parts"
NEW_PARTS = WORK / "iriska" / "parts"
PHOTOS = ROOT / "photos"
SOUNDS = ROOT.parent / "sounds"
PROMPT = ROOT / "prompt.txt"
PART_NOTES = ROOT / "prompts"
VARIANTS = WORK / "iriska" / "variants"
EXTRA = WORK / "iriska" / "extra"
EXTRA_SYMBOLS = {"leg_up": (135.0, 0.92)}  # new parts: drawn height in build px, anchor height (0 top, 1 bottom)
MOD_ANIM = ROOT.parent / "mod" / "anim"

SRC_BUILD = "kittington_build.zip"
PREVIEW_LOOPS = 2
PREVIEW_CANVAS = 700
PREVIEW_ANIMS = ["kittington_basic.zip", "kittington_emotes.zip", "kittington_traits.zip", "kittington_jump.zip"]
RECOLOUR_FROM = "body"
RECOLOUR_WINDOW = 200
LUT_SMOOTH = 12
NEW_BUILD_NAME = "iriska_build"
NEW_BANK = "iriska"
ICON_SIZE, ICON_PAD = 128, 4
HOBA_HIP = (44.0, -4.0)  # where the raised hind leg joins her, in the sitting front pose
HOBA_DOWN_DEG, HOBA_UP_DEG = 90.0, 8.0  # leg unfolds from sideways to straight up
HOBA_GROW = 0.45  # leg length at the start of the raise, relative to full
HOBA_SIT, HOBA_RAISE, HOBA_HOLD = 8, 6, 54
ANIM_NUDGE = {"emote_lick": {"catcoon_tail_flick": (8.0, -15.0)}}  # tail base hung below her sitting body
EAR_FOLLOW_HEAD = {"sleep_pre", "sleep_loop", "sleep_pst"}  # Iriska keeps her ears upright when she sleeps
SLEEP_EAR_RAISE = 14.0  # anim units along the head's up axis, so the round head doesn't hide them
DEFAULT_GAME = Path.home() / ".local/share/Steam/steamapps/common/Don't Starve Together"
CANVAS = 1024
FILL = 0.8
FIT_ALPHA = 32
ATLAS1_WIDTH = 2048
PACK_PAD = 4
FREE_SHAPE = {"head"}  # drawn in its own shape (round head), not fitted to Kittington's outline
FREE_FILL = 0.55
CORE_ALPHA = 200
SYMBOL_SCALE = {
    "head": 0.85,
    "nose": 1.2,
    "ear": 0.75,
    "catcoon_tail": 1.0,
    "catcoon_tail_flick": 1.0,
}  # around each part's anchor
FRAME_SCALE = {("nose", 1): 0.8 / 1.2}  # one symbol frame, on top of SYMBOL_SCALE; side nose at 0.8x Kittington's
FRAME_OFFSET = {("nose", 1): (0.0, 8.0)}  # one symbol frame, build units; side nose lower on the snout
FACE_SYMBOLS = (
    "eye",
    "nose",
    "mask",
    "ear",
)  # placed closer to the head anchor by the head's scale, in every anim frame
TAIL_SYMBOLS = ("catcoon_tail", "catcoon_tail_flick")
TAIL_WRAPPED = {("catcoon_tail", 3)}  # sleep_loop: tail wrapped around the front, base hooks back onto the body
TAIL_PUFF = {("catcoon_tail", 1): 1.3}  # bristled combat tail, drawn by Kittington as a wide brush overlapping the body
TAIL_TRIM = {
    ("catcoon_tail", 1): 0.12
}  # share of the traced tail cut from the base so it starts at the body, not the ground
TAIL_HOLD = {0: 1}  # frame 0 is the long idle hold; draw it exactly like frame 1 so the swish starts without a jump
TAIL_ANIMATED = {
    "catcoon_tail_flick"
}  # frame-by-frame swish: fixed length, smoothed across frames; catcoon_tail (sleep curl) keeps its own shape
TAIL_STRIP = WORK / "iriska" / "tail_strip.png"
TAIL_PROMPT = ROOT / "tail_prompt.txt"
STRIP_SIZE = (1536, 1024)
PRICE_IN, PRICE_OUT = 8.0, 30.0  # USD per 1M image tokens (gpt-image-2.x pricing page)
CORE_ONLY = {"eye"}  # Kittington's glow halo is not part of the shape
PHOTO_EXT = {".png", ".jpg", ".jpeg", ".webp"}
MAX_API_IMAGES = 16


def game_anim_dir(args) -> Path:
    d = Path(args.game or os.environ.get("DST_GAME_DIR") or DEFAULT_GAME) / "data" / "anim"
    if not d.is_dir():
        sys.exit(f"game anim dir not found: {d} (pass --game or set DST_GAME_DIR)")
    return d


def load_build(args):
    z = zipfile.ZipFile(game_anim_dir(args) / SRC_BUILD)
    raw = z.read("build.bin")
    build = klei.read_build(raw)
    if build.atlases != ["atlas-0.tex"]:
        sys.exit(f"expected a single atlas-0.tex, got {build.atlases}")
    return raw, build, klei.read_ktex(z.read("atlas-0.tex"))


def local_rect(rel: Path, override: dict | None = None):
    """Part box (x0, y0, x1, y1) in build space for parts drawn outside Kittington's outline, else None."""
    src = part_file(rel, override)
    if not src.exists():
        return None
    text = Image.open(src).text.get("local_rect")
    return tuple(float(c) for c in text.split(",")) if text else None


def requad(f, rect, region, size):
    """Replace a frame's triangles with one quad drawn at `rect`, textured from `region` (x, y, w, h) of atlas-1."""
    aw, ah = size
    u0, u1 = region[0] / aw, (region[0] + region[2]) / aw
    v0, v1 = region[1] / ah, (region[1] + region[3]) / ah
    x0, y0, x1, y1 = rect
    z, w = f.verts[0].z, 1.0
    tl, tr = klei.Vertex(x0, y0, z, u0, v1, w), klei.Vertex(x1, y0, z, u1, v1, w)
    bl, br = klei.Vertex(x0, y1, z, u0, v0, w), klei.Vertex(x1, y1, z, u1, v0, w)
    f.verts = [tl, tr, bl, copy.copy(tr), br, copy.copy(bl)]
    f.bbox = ((x0 + x1) / 2, (y0 + y1) / 2, x1 - x0, y1 - y0)


def reshape(build, place: dict, atlas1_size, override: dict | None = None):
    """Copy of the build with free-shape parts re-quadded onto atlas-1 and per-symbol/frame scale and offset applied."""
    out = copy.deepcopy(build)
    out.name = NEW_BUILD_NAME
    if place:
        out.atlases = ["atlas-0.tex", "atlas-1.tex"]
    for _, f, rel in frames(out):
        if rel in place:
            requad(f, local_rect(rel, override), place[rel], atlas1_size)
    for h, fs in out.symbols.items():
        name = out.names.get(h)
        for f in fs:
            s = SYMBOL_SCALE.get(name, 1.0) * FRAME_SCALE.get((name, f.framenum), 1.0)
            dx, dy = FRAME_OFFSET.get((name, f.framenum), (0.0, 0.0))
            if dx or dy:
                f.bbox = (f.bbox[0] + dx, f.bbox[1] + dy, f.bbox[2], f.bbox[3])
                for v in f.verts:
                    v.x, v.y = v.x + dx, v.y + dy
            f.bbox = tuple(c * s for c in f.bbox)
            for v in f.verts:
                v.x, v.y = v.x * s, v.y * s
    return out


def frames(build):
    """Yield (symbol name, frame, part file name) for every symbol frame."""
    for h, fs in build.symbols.items():
        name = build.names.get(h, f"symbol_{h:x}")
        for f in fs:
            yield name, f, Path(name) / f"{name}-{f.framenum}.png"


def part_size(f) -> tuple[int, int]:
    return max(1, round(f.bbox[2])), max(1, round(f.bbox[3]))


def clip_mask(f, aw, ah) -> Image.Image:
    x0, y0, x1, y1 = f.atlas_rect(aw, ah)
    m = Image.new("L", (x1 - x0, y1 - y0), 0)
    d = ImageDraw.Draw(m)
    for tri in f.triangles_px(aw, ah):
        d.polygon(tri, fill=255)
    return m


def cut_part(atlases, f) -> Image.Image:
    """Upright, straight-alpha part image at build size, clipped like the game draws it."""
    atlas = atlases if isinstance(atlases, Image.Image) else atlases[round(f.verts[0].w)]
    aw, ah = atlas.size
    rect = f.atlas_rect(aw, ah)
    region = Image.frombytes("RGBa", (rect[2] - rect[0], rect[3] - rect[1]), atlas.crop(rect).tobytes())
    out = Image.new("RGBA", region.size)
    out.paste(region.convert("RGBA"), mask=clip_mask(f, aw, ah))
    return out.resize(part_size(f), Image.Resampling.LANCZOS).transpose(Image.Transpose.FLIP_TOP_BOTTOM)


def opaque_mask(img: Image.Image, thresh: int) -> Image.Image:
    return img.getchannel("A").point(lambda a: 255 if a > thresh else 0)


def opaque_box(img: Image.Image, thresh: int = FIT_ALPHA):
    return opaque_mask(img, thresh).getbbox()


def fit_to(new: Image.Image, orig: Image.Image, thresh: int = FIT_ALPHA) -> Image.Image:
    """Stretch the drawn area of `new` onto the area of `orig` more opaque than `thresh`."""
    src, dst = opaque_box(new), opaque_box(orig, thresh)
    if not src or not dst:
        return new
    out = Image.new("RGBA", orig.size)
    out.paste(new.crop(src).resize((dst[2] - dst[0], dst[3] - dst[1]), Image.Resampling.LANCZOS), dst[:2])
    return out


def part_file(rel: Path, override: dict | None = None) -> Path:
    return (override or {}).get(rel, NEW_PARTS / rel)


def assemble_atlas(build, atlas: Image.Image, override: dict | None = None) -> tuple[Image.Image, int]:
    """Copy of the atlas with every generated part pasted over its original region."""
    out = atlas.copy()
    aw, ah = atlas.size
    n = 0
    for sym, f, rel in frames(build):
        src = part_file(rel, override)
        if not src.exists():
            continue
        if local_rect(rel, override) is not None:
            continue
        x0, y0, x1, y1 = f.atlas_rect(aw, ah)
        img = Image.open(src).convert("RGBA")
        orig = cut_part(atlas, f)
        if sym in CORE_ONLY:
            img = fit_to(img, orig, CORE_ALPHA)
            core = opaque_mask(orig, CORE_ALPHA).filter(ImageFilter.GaussianBlur(1))
            img.putalpha(ImageChops.multiply(img.getchannel("A"), core))
        else:
            img = fit_to(img, orig)
        img = img.transpose(Image.Transpose.FLIP_TOP_BOTTOM)
        img = img.resize((x1 - x0, y1 - y0), Image.Resampling.LANCZOS)
        premult = Image.frombytes("RGBA", img.size, img.convert("RGBa").tobytes())
        out.paste(premult, (x0, y0), clip_mask(f, aw, ah))
        n += 1
    return out, n


def premultiplied(img: Image.Image) -> Image.Image:
    return Image.frombytes("RGBA", img.size, img.convert("RGBa").tobytes())


def pack_free(build, override: dict | None = None, extras: dict | None = None):
    """Shelf-pack every free-shape part (own `local_rect`) and every extra part into a separate atlas-1."""
    imgs = dict(extras or {})
    for _, _, rel in frames(build):
        if local_rect(rel, override) is not None:
            imgs[rel] = Image.open(part_file(rel, override)).convert("RGBA")
    place, x, y, row = {}, 0, 0, 0
    for rel, img in sorted(imgs.items(), key=lambda kv: -kv[1].height):
        if x + img.width + PACK_PAD > ATLAS1_WIDTH:
            x, y, row = 0, y + row + PACK_PAD, 0
        place[rel] = (x, y, img.width, img.height)
        x, row = x + img.width + PACK_PAD, max(row, img.height)
    height = 1 << max(0, (y + row) - 1).bit_length()
    atlas1 = Image.new("RGBA", (ATLAS1_WIDTH, max(height, 4)))
    for rel, (px, py, _, _) in place.items():
        atlas1.paste(premultiplied(imgs[rel].transpose(Image.Transpose.FLIP_TOP_BOTTOM)), (px, py))
    return place, atlas1


def assemble(build, atlas: Image.Image, override: dict | None = None):
    """Iriska build plus its atlases: Kittington's atlas with fitted parts, and atlas-1 with free-shape parts."""
    atlas0, n = assemble_atlas(build, atlas, override)
    extras = {Path("extra") / name: Image.open(EXTRA / f"{name}.png").convert("RGBA")
              for name in EXTRA_SYMBOLS if (EXTRA / f"{name}.png").exists()}  # fmt: skip
    place, atlas1 = pack_free(build, override, extras)
    out = reshape(build, {k: v for k, v in place.items() if k not in extras}, atlas1.size, override)
    out.atlases = ["atlas-0.tex", "atlas-1.tex"]
    for rel, img in extras.items():
        height, anchor_y = EXTRA_SYMBOLS[rel.name]
        k = height / img.height
        rect = (-img.width * k / 2, -img.height * k * anchor_y, img.width * k / 2, img.height * k * (1 - anchor_y))
        f = klei.BuildFrame(0, 1, (0.0, 0.0, 0.0, 0.0), 0, 6, [klei.Vertex(0, 0, 0, 0, 0, 1)])
        requad(f, rect, place[rel], atlas1.size)
        h = klei.strhash(rel.name)
        out.symbols[h] = [f]
        out.names[h] = rel.name
    return out, [atlas0, atlas1], n + len(place)


def render(build, atlas, elements, cache, size=420, bg="white") -> Image.Image:
    """Compose one anim frame on `bg`; first element is drawn on top. `cache` holds cut parts for this atlas."""
    out = Image.new("RGBA", (size, size), bg)
    cx, cy = size / 2, size * 0.8
    for e in reversed(elements):
        f = build.frame_at(e.symbol, e.frame)
        if f is None:
            continue
        key = id(f)
        if key not in cache:
            cache[key] = cut_part(atlas, f)
        p = cache[key]
        w, h = p.size
        a, b, c, d, tx, ty = e.matrix
        ox, oy = f.bbox[0] - w / 2, f.bbox[1] - h / 2
        fa, fb, fc = a, c, a * ox + c * oy + tx + cx
        fd, fe, ff = b, d, b * ox + d * oy + ty + cy
        det = fa * fe - fb * fd
        if abs(det) < 1e-9:
            continue
        ia, ib, id_, ie = fe / det, -fb / det, -fd / det, fa / det
        inv = (ia, ib, -(ia * fc + ib * ff), id_, ie, -(id_ * fc + ie * ff))
        out.alpha_composite(p.transform((size, size), Image.Transform.AFFINE, inv, Image.Resampling.BILINEAR))
    return out


def cmd_extract(args):
    _, build, atlas = load_build(args)
    n = 0
    for _, f, rel in frames(build):
        dst = ORIG_PARTS / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        cut_part(atlas, f).save(dst)
        n += 1
    print(f"wrote {n} parts to {ORIG_PARTS}")


def photos() -> list[Path]:
    ps = sorted(p for p in PHOTOS.iterdir() if p.suffix.lower() in PHOTO_EXT) if PHOTOS.is_dir() else []
    if len(ps) > MAX_API_IMAGES - 1:
        sys.exit(f"{len(ps)} photos in {PHOTOS}; the API takes at most {MAX_API_IMAGES - 1} next to the part")
    return ps


def to_canvas(part: Image.Image, fill: float = FILL) -> tuple[Image.Image, tuple[int, int, int, int]]:
    """Centre the part on a square transparent canvas; return it and the box the part occupies."""
    scale = fill * CANVAS / max(part.size)
    w, h = max(1, round(part.width * scale)), max(1, round(part.height * scale))
    box = ((CANVAS - w) // 2, (CANVAS - h) // 2, (CANVAS - w) // 2 + w, (CANVAS - h) // 2 + h)
    canvas = Image.new("RGBA", (CANVAS, CANVAS))
    canvas.paste(part.resize((w, h), Image.Resampling.LANCZOS), box[:2])
    return canvas, box


def png_bytes(img: Image.Image) -> bytes:
    buf = io.BytesIO()
    img.save(buf, "PNG")
    return buf.getvalue()


def photo_payload(refs) -> list:
    if not refs:
        sys.exit(f"no photos in {PHOTOS}")
    if not os.environ.get("OPENAI_API_KEY"):
        sys.exit("OPENAI_API_KEY is not set")
    return [(p.name, p.read_bytes(), mimetypes.guess_type(p.name)[0]) for p in refs]


def api_edit(args, first: Image.Image, photo_files, prompt: str, size) -> Image.Image:
    from openai import OpenAI

    res = OpenAI().images.edit(
        model=args.model,
        image=[("part.png", png_bytes(first), "image/png")] + photo_files,
        prompt=prompt,
        size=f"{size[0]}x{size[1]}",
        background="transparent",
        quality=args.quality,
        output_format="png",
    )
    u = res.usage
    if u:
        cost = (u.input_tokens * PRICE_IN + u.output_tokens * PRICE_OUT) / 1e6
        print(f"    tokens in {u.input_tokens}, out {u.output_tokens}, about ${cost:.3f}", flush=True)
    return Image.open(io.BytesIO(base64.b64decode(res.data[0].b64_json))).convert("RGBA")


def cmd_tail_strip(args):
    _, build, atlas = load_build(args)
    ref = cut_part(atlas, build.symbols[klei.strhash("catcoon_tail_flick")][0])
    canvas = Image.new("RGBA", STRIP_SIZE)
    ref.thumbnail((STRIP_SIZE[0] // 3, STRIP_SIZE[1] - 64))
    canvas.paste(ref, (32, (STRIP_SIZE[1] - ref.height) // 2))
    refs = photos()
    print(f"1 API call, model {args.model}, quality {args.quality}, {len(refs)} photos")
    if args.dry_run:
        return
    out = api_edit(args, canvas, photo_payload(refs), TAIL_PROMPT.read_text().format(nphotos=len(refs)), STRIP_SIZE)
    TAIL_STRIP.parent.mkdir(parents=True, exist_ok=True)
    out.save(TAIL_STRIP)
    print(f"wrote {TAIL_STRIP}")


def cmd_extra(args):
    """Draw a part Kittington doesn't have (prompts/extra/<name>.txt) -> work/iriska/extra/<name>.png."""
    _, build, atlas = load_build(args)
    ref = cut_part(atlas, build.symbols[klei.strhash("leg")][0])
    canvas, _ = to_canvas(ref, 0.5)
    refs = photos()
    print(f"1 API call, model {args.model}, quality {args.quality}, {len(refs)} photos")
    if args.dry_run:
        return
    prompt = (PART_NOTES / "extra" / f"{args.name}.txt").read_text().format(nphotos=len(refs))
    out = api_edit(args, canvas, photo_payload(refs), prompt, (CANVAS, CANVAS))
    EXTRA.mkdir(parents=True, exist_ok=True)
    out.crop(opaque_box(out)).save(EXTRA / f"{args.name}.png")
    print(f"wrote {EXTRA / args.name}.png")


def cmd_tail(args):
    import numpy as np

    import tail

    if not TAIL_STRIP.exists():
        sys.exit("run tail-strip first")
    _, build, atlas = load_build(args)
    prof = tail.strip_profile(Image.open(TAIL_STRIP).convert("RGBA"))
    lines = {}
    for symbol in TAIL_SYMBOLS:
        fs = sorted(build.symbols[klei.strhash(symbol)], key=lambda f: f.framenum)
        raw = []
        for f in fs:
            part = cut_part(atlas, f)
            origin = np.array((f.bbox[0] - part.width / 2, f.bbox[1] - part.height / 2))
            ln = tail.part_centreline(part, -origin, symbol in TAIL_ANIMATED)
            trim = TAIL_TRIM.get((symbol, f.framenum))
            if trim and len(ln) >= 4:
                ln = ln[int(trim * len(ln)) :]
            if len(ln) >= 4 and (symbol, f.framenum) in TAIL_WRAPPED:
                cut = int(0.3 * len(ln))
                ln = tail.curl_base(ln[cut:], -origin, 0.4 * tail.STEP * len(ln))
                print(f"  curled base of {symbol}-{f.framenum}")
            raw.append(ln + origin if len(ln) else ln)
        lines[symbol] = (fs, raw)
    ref_len = float(np.median([tail.STEP * (len(ln) - 1) for ln in lines["catcoon_tail_flick"][1] if len(ln) >= 4]))
    n = 0
    for symbol, (fs, raw) in lines.items():
        if symbol in TAIL_ANIMATED:
            ok = [i for i, ln in enumerate(raw) if len(ln) >= 4]
            fixed = [tail.fixed_length(raw[i], ref_len) for i in ok]
            for i, ln in zip(ok, tail.smooth_frames(fixed), strict=True):
                raw[i] = ln
            pos = {f.framenum: i for i, f in enumerate(fs)}
            for hold, src in TAIL_HOLD.items():
                raw[pos[hold]] = raw[pos[src]]
        for f, line in zip(fs, raw, strict=True):
            rel = Path(symbol) / f"{symbol}-{f.framenum}.png"
            res = tail.skin(line, prof, args.puff * TAIL_PUFF.get((symbol, f.framenum), 1.0), ref_len)
            if res is None:
                print(f"  no centreline for {rel}, left as is")
                continue
            img, (x0, y0) = res
            info = PngInfo()
            info.add_text("local_rect", f"{x0},{y0},{x0 + img.width},{y0 + img.height}")
            (NEW_PARTS / rel).parent.mkdir(parents=True, exist_ok=True)
            img.save(NEW_PARTS / rel, pnginfo=info)
            n += 1
    print(f"bent the tail strip onto {n} frames")


def save_free_shape(out: Image.Image, box, size, f, dst: Path):
    """Keep the whole drawing at the part's scale and record where it sits in build space."""
    sx, sy = size[0] / (box[2] - box[0]), size[1] / (box[3] - box[1])
    full = out.resize((round(out.width * sx), round(out.height * sy)), Image.Resampling.LANCZOS)
    crop = opaque_box(full)
    x0 = f.bbox[0] - size[0] / 2 + crop[0] - box[0] * sx
    y0 = f.bbox[1] - size[1] / 2 + crop[1] - box[1] * sy
    img = full.crop(crop)
    info = PngInfo()
    info.add_text("local_rect", f"{x0},{y0},{x0 + img.width},{y0 + img.height}")
    img.save(dst, pnginfo=info)


def cmd_generate(args):
    if not ORIG_PARTS.is_dir():
        sys.exit("run extract first")
    wanted = set(args.symbols.split(",")) if args.symbols else None
    frame_nums = {int(n) for n in args.frames.split(",")} if args.frames else None
    out_root = VARIANTS / args.variant if args.variant else NEW_PARTS
    todo = []
    for src in sorted(ORIG_PARTS.glob("*/*.png")):
        if wanted and src.parent.name not in wanted:
            continue
        if frame_nums is not None and int(src.stem.rsplit("-", 1)[1]) not in frame_nums:
            continue
        dst = out_root / src.relative_to(ORIG_PARTS)
        if dst.exists() and not args.force:
            continue
        todo.append((src, dst))
    if args.limit:
        todo = todo[: args.limit]
    refs = photos()
    print(f"{len(todo)} API calls, model {args.model}, quality {args.quality}, {len(refs)} photos")
    if args.dry_run:
        for src, _ in todo:
            print(" ", src.relative_to(ORIG_PARTS))
        return
    photo_files = photo_payload(refs)
    template = PROMPT.read_text()
    _, build, _ = load_build(args)
    by_rel = {rel: f for _, f, rel in frames(build)}
    for i, (src, dst) in enumerate(todo, 1):
        part = Image.open(src).convert("RGBA")
        free = src.parent.name in FREE_SHAPE
        canvas, box = to_canvas(part, FREE_FILL if free else FILL)
        prompt = template.format(symbol=src.parent.name, nphotos=len(refs))
        notes = PART_NOTES / f"{src.parent.name}.txt"
        if notes.exists():
            prompt += "\nInstructions for this part (these override the ones above):\n" + notes.read_text()
        if args.variant:
            prompt += (
                "\nVariant (overrides everything above where it differs):\n"
                + (PART_NOTES / "variants" / f"{args.variant}.txt").read_text()
            )
        print(f"[{i}/{len(todo)}] {src.relative_to(ORIG_PARTS)}", flush=True)
        out = api_edit(args, canvas, photo_files, prompt, (CANVAS, CANVAS))
        if out.size != (CANVAS, CANVAS):
            out = out.resize((CANVAS, CANVAS), Image.Resampling.LANCZOS)
        dst.parent.mkdir(parents=True, exist_ok=True)
        if free:
            save_free_shape(out, box, part.size, by_rel[src.relative_to(ORIG_PARTS)], dst)
        else:
            out.crop(box).resize(part.size, Image.Resampling.LANCZOS).save(dst)
        (dst.parent / f"{dst.stem}.raw.png").write_bytes(png_bytes(out))


def luminance_lut(build, atlas, symbol: str) -> list[tuple[int, int, int]]:
    """Map Kittington luminance to Iriska colour by matching quantiles over a symbol's generated frames."""
    lo, hi = [], []
    for sym, f, rel in frames(build):
        if sym != symbol or not (NEW_PARTS / rel).exists():
            continue
        orig = cut_part(atlas, f)
        new = fit_to(Image.open(NEW_PARTS / rel).convert("RGBA"), orig)
        lums = orig.convert("L").get_flattened_data()
        lo += [lum for lum, px in zip(lums, orig.get_flattened_data(), strict=True) if px[3] > 200]
        hi += [px[:3] for px in new.get_flattened_data() if px[3] > 200]
    if not lo or not hi:
        sys.exit(f"no generated '{symbol}' parts to take colours from")
    lo.sort()
    hi.sort(key=lambda c: 0.299 * c[0] + 0.587 * c[1] + 0.114 * c[2])
    lut = []
    for v in range(256):
        q = bisect.bisect_right(lo, v) / len(lo)
        i = min(int(q * len(hi)), len(hi) - 1)
        win = hi[max(0, i - RECOLOUR_WINDOW) : i + RECOLOUR_WINDOW + 1]
        lut.append(tuple(sum(c[k] for c in win) / len(win) for k in range(3)))
    return [
        tuple(
            round(
                sum(c[k] for c in lut[max(0, v - LUT_SMOOTH) : v + LUT_SMOOTH + 1])
                / len(lut[max(0, v - LUT_SMOOTH) : v + LUT_SMOOTH + 1])
            )
            for k in range(3)
        )
        for v in range(256)
    ]


def cmd_recolour(args):
    _, build, atlas = load_build(args)
    lut = luminance_lut(build, atlas, args.source)
    wanted = set(args.symbols.split(","))
    n = 0
    for sym, f, rel in frames(build):
        dst = NEW_PARTS / rel
        if sym not in wanted or (dst.exists() and not args.force):
            continue
        orig = cut_part(atlas, f)
        lum = orig.convert("L")
        rgb = [lum.point([c[k] for c in lut]) for k in range(3)]
        dst.parent.mkdir(parents=True, exist_ok=True)
        Image.merge("RGBA", (*rgb, orig.getchannel("A"))).save(dst)
        n += 1
    print(f"recoloured {n} parts using '{args.source}' colours")


def cmd_blank(args):
    _, build, atlas = load_build(args)
    wanted = set(args.symbols.split(","))
    n = 0
    for sym, f, rel in frames(build):
        if sym in wanted:
            (NEW_PARTS / rel).parent.mkdir(parents=True, exist_ok=True)
            Image.new("RGBA", part_size(f)).save(NEW_PARTS / rel)
            n += 1
    print(f"blanked {n} parts")


def cmd_variants(args):
    _, build, atlas = load_build(args)
    anims = klei.read_anims(zipfile.ZipFile(game_anim_dir(args) / "kittington_basic.zip").read("anim.bin"))
    poses = [next(a for a in anims if a.name == "idle_loop" and a.facing == fc).frames[0] for fc in (192, 5)]
    out = WORK / "preview"
    out.mkdir(parents=True, exist_ok=True)
    names = ["current"] + sorted(p.name for p in VARIANTS.iterdir() if p.is_dir()) if VARIANTS.is_dir() else ["current"]
    cells = ""
    for name in names:
        override = (
            {}
            if name == "current"
            else {p.relative_to(VARIANTS / name): p for p in (VARIANTS / name).glob("*/*.png") if ".raw" not in p.name}
        )
        bd, at, _ = assemble(build, atlas, override)
        imgs = ""
        for i, els in enumerate(poses):
            render(bd, at, els, {}).crop((60, 100, 360, 400)).save(out / f"variant-{name}-{i}.png")
            imgs += f'<img src="preview/variant-{name}-{i}.png?v={int(time.time())}">'
        cells += f"<figure><figcaption>{html.escape(name)}</figcaption><div class=pair>{imgs}</div></figure>"
    page = WORK / "variants.html"
    page.write_text(f"""<!doctype html><html><head><meta charset=utf-8><title>Iriska variants</title><style>
:root{{color-scheme:light dark;--bg:#f4f1ea;--fg:#222;--card:#fff;--muted:#888}}
@media (prefers-color-scheme:dark){{:root{{--bg:#1d1c1a;--fg:#eee;--card:#2a2926;--muted:#999}}}}
body{{background:var(--bg);color:var(--fg);font:14px system-ui,sans-serif;margin:16px}}
.grid{{display:flex;flex-wrap:wrap;gap:12px}} figure{{background:var(--card);margin:0;padding:8px;border-radius:6px}}
figcaption{{font-size:14px;margin-bottom:4px}} .pair{{display:flex;gap:6px}} img{{max-width:300px;background:#fff}}
</style></head><body><h1>Iriska variants</h1><p>Apply one with <code>use-variant NAME</code>.</p>
<div class=grid>{cells}</div></body></html>""")
    print(f"open {page}")


def cmd_use_variant(args):
    src = VARIANTS / args.name
    if not src.is_dir():
        sys.exit(f"no variant {src}")
    n = 0
    for p in src.glob("*/*.png"):
        dst = NEW_PARTS / p.relative_to(src)
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(p, dst)
        n += ".raw" not in p.name
    print(f"applied {n} parts from {args.name}")


def cmd_copy_frame(args):
    """Draw Kittington's frame `src` wherever frame `dst` of the same symbol is used."""
    _, build, atlas = load_build(args)
    sym, a = args.src.rsplit("-", 1)
    _, b = args.dst.rsplit("-", 1)
    fs = {f.framenum: f for f in build.symbols[klei.strhash(sym)]}
    f = fs[int(a)]
    img = cut_part(atlas, f)
    x0, y0 = f.bbox[0] - img.width / 2, f.bbox[1] - img.height / 2
    info = PngInfo()
    info.add_text("local_rect", f"{x0},{y0},{x0 + img.width},{y0 + img.height}")
    dst = NEW_PARTS / sym / f"{sym}-{b}.png"
    dst.parent.mkdir(parents=True, exist_ok=True)
    img.save(dst, pnginfo=info)
    print(f"{args.dst} now draws {args.src}")


def iriska_anims(args, anim_zip: str) -> klei.AnimFile:
    """Kittington's animations under the `iriska` bank, with ears following the head in EAR_FOLLOW_HEAD anims."""
    af = klei.read_anim_file(zipfile.ZipFile(game_anim_dir(args) / anim_zip).read("anim.bin"))
    bank = klei.strhash(NEW_BANK)
    af.names[bank] = NEW_BANK
    head, ear = klei.strhash("head"), klei.strhash("ear")
    face = {klei.strhash(n) for n in FACE_SYMBOLS}
    k = SYMBOL_SCALE["head"]
    for a in af.anims:
        a.bank = bank
        nudge = {klei.strhash(sym): d for sym, d in ANIM_NUDGE.get(a.name, {}).items()}
        for fr in a.frames:
            for e in fr:
                if e.symbol in nudge:
                    dx, dy = nudge[e.symbol]
                    e.matrix = (*e.matrix[:4], e.matrix[4] + dx, e.matrix[5] + dy)
            h = next((e for e in fr if e.symbol == head), None)
            if h is None:
                continue
            hx, hy = h.matrix[4], h.matrix[5]
            up = math.atan2(h.matrix[3], h.matrix[2])
            for e in fr:
                if e.symbol in face:
                    m = e.matrix
                    e.matrix = (*m[:4], hx + (m[4] - hx) * k, hy + (m[5] - hy) * k)
                if e.symbol == ear and a.name in EAR_FOLLOW_HEAD:
                    e.matrix = rotate_matrix(e.matrix, up - math.atan2(e.matrix[3], e.matrix[2]))
                    ux, uy = h.matrix[2], h.matrix[3]
                    n = math.hypot(ux, uy) or 1.0
                    m = e.matrix
                    e.matrix = (*m[:4], m[4] - ux / n * SLEEP_EAR_RAISE, m[5] - uy / n * SLEEP_EAR_RAISE)
    if any(a.name == "emote_lick" for a in af.anims):
        af.anims.append(hoba(af, bank))
        af.names[klei.strhash("emote_hoba")] = "emote_hoba"
        af.names[klei.strhash("leg_up")] = "leg_up"
    return af


def hoba(af: klei.AnimFile, bank: int) -> klei.Anim:
    """emote_hoba: sitting front pose (emote_lick frame 0) with one hind leg swung straight up, held, lowered."""
    base = next(a for a in af.anims if a.name == "emote_lick").frames[0]
    leg, foot = klei.strhash("leg"), klei.strhash("foot")
    legs = [e for e in base if e.symbol == leg]
    feet = [e for e in base if e.symbol == foot]
    hind_leg = min(legs, key=lambda e: (e.matrix[5], -e.matrix[4]))
    hind_foot = min(feet, key=lambda e: (e.matrix[5], -e.matrix[4]))
    rest = [e for e in base if e is not hind_leg and e is not hind_foot]
    hx, hy = HOBA_HIP
    down, up = math.radians(HOBA_DOWN_DEG), math.radians(HOBA_UP_DEG)
    ease = [(i + 1) / HOBA_RAISE for i in range(HOBA_RAISE)]
    raised = [1 - (1 - t) ** 2 for t in ease]
    steps = raised + [1.0] * HOBA_HOLD + raised[::-1]
    sit = klei.AnimFrame(bbox=base.bbox)
    sit.extend(base)
    frames = [sit] * HOBA_SIT
    for t in steps:
        ang = down + (up - down) * t
        k = HOBA_GROW + (1 - HOBA_GROW) * t
        cs, sn = math.cos(ang) * k, math.sin(ang) * k
        el = klei.Element(klei.strhash("leg_up"), 0, hind_leg.layer, (cs, sn, -sn, cs, hx, hy), hind_leg.z)
        fr = klei.AnimFrame(bbox=base.bbox)
        fr.extend([el, *rest])
        frames.append(fr)
    frames += [sit] * HOBA_SIT
    return klei.Anim("emote_hoba", 255, bank, 30.0, frames)


def rotate_matrix(m, angle: float):
    """Rotate an element's 2x2 part (a, b, c, d) by `angle` around its own anchor."""
    a, b, c, d, tx, ty = m
    cs, sn = math.cos(angle), math.sin(angle)
    return (cs * a - sn * b, sn * a + cs * b, cs * c - sn * d, sn * c + cs * d, tx, ty)


def preview_clips(args):
    """(name, facing, anims) per clip; X_pre/X_loop/X_pst of one facing are joined as pre, loop x PREVIEW_LOOPS, pst."""
    clips, groups = [], {}
    for anim_zip in PREVIEW_ANIMS:
        for a in iriska_anims(args, anim_zip).anims:
            stem, _, part = a.name.rpartition("_")
            if part in ("pre", "loop", "pst"):
                groups.setdefault((stem, a.facing), {})[part] = a
            elif len(a.frames) > 4:
                clips.append((a.name, a.facing, [a]))
    for (stem, facing), g in groups.items():
        seq = ([g["pre"]] if "pre" in g else []) + ([g["loop"]] * PREVIEW_LOOPS if "loop" in g else [])
        seq += [g["pst"]] if "pst" in g else []
        clips.append((stem, facing, seq))
    return sorted(clips, key=lambda c: (c[0], c[1]))


def cmd_preview(args):
    _, build, atlas = load_build(args)
    new_build, new_atlas, n = assemble(build, atlas)
    out = WORK / "preview"
    out.mkdir(parents=True, exist_ok=True)
    rows = []
    cache = {}
    for name, facing, seq in preview_clips(args):
        imgs = [render(new_build, new_atlas, els, cache, size=PREVIEW_CANVAS) for a in seq for els in a.frames]
        box = None
        for im in imgs:
            b = ImageChops.difference(im.convert("RGB"), Image.new("RGB", im.size, "white")).getbbox()
            box = (
                b
                if box is None or b is None
                else (min(box[0], b[0]), min(box[1], b[1]), max(box[2], b[2]), max(box[3], b[3]))
            )
        pad = 10
        box = (
            (box[0] - pad, box[1] - pad, box[2] + pad, box[3] + pad) if box else (0, 0, PREVIEW_CANVAS, PREVIEW_CANVAS)
        )
        imgs = [im.crop(box) for im in imgs]
        fname = f"{name}-{facing}"
        imgs[0].save(
            out / f"{fname}.webp",
            save_all=True,
            append_images=imgs[1:],
            duration=round(1000 / seq[0].framerate),
            loop=0,
        )
        rows.append((f"{name} {klei.FACINGS.get(facing, facing)}", f"preview/{fname}.webp"))
    parts = []
    for sym, f, rel in frames(new_build):
        stem = f"{sym}-{f.framenum}"
        cut_part(new_atlas, f).save(out / f"part-{stem}.png")
        raw = NEW_PARTS / rel.parent / f"{rel.stem}.raw.png"
        raw_src = f"iriska/parts/{rel.parent}/{raw.name}" if raw.exists() else None
        parts.append((stem, f"preview/part-{stem}.png", raw_src, (NEW_PARTS / rel).exists()))
    page = WORK / "preview.html"
    page.write_text(preview_html(rows, parts, n))
    print(f"{n} generated parts applied; open {page}")


def preview_html(rows, parts, n) -> str:
    e = html.escape
    v = f"?v={int(time.time())}"
    comp = "".join(f"<figure><figcaption>{e(lbl)}</figcaption><img src='{w}{v}'></figure>" for lbl, w in rows)
    cells = ""
    for s, w, r, done in parts:
        raw = f'<img src="{r}{v}">' if r else ""
        cls = "" if done else "todo"
        cells += (
            f'<figure class="{cls}"><figcaption>{e(s)}</figcaption><div class=pair>'
            f'<img src="{w}{v}">{raw}</div></figure>'
        )
    return f"""<!doctype html><html><head><meta charset=utf-8><title>Iriska art preview</title><style>
:root{{color-scheme:light dark;--bg:#f4f1ea;--fg:#222;--card:#fff;--muted:#888}}
@media (prefers-color-scheme:dark){{:root{{--bg:#1d1c1a;--fg:#eee;--card:#2a2926;--muted:#999}}}}
body{{background:var(--bg);color:var(--fg);font:14px system-ui,sans-serif;margin:16px}}
h2{{margin-top:32px}} .grid{{display:flex;flex-wrap:wrap;gap:12px}}
figure{{background:var(--card);margin:0;padding:8px;border-radius:6px}} figure.todo{{opacity:.45}}
figcaption{{font-size:12px;color:var(--muted);margin-bottom:4px}}
.pair{{display:flex;gap:6px;align-items:flex-end}}
img{{max-width:420px;background:repeating-conic-gradient(#ccc 0 25%,#fff 0 50%) 0 0/16px 16px}}
</style></head><body>
<h1>Iriska art preview</h1>
<p>{n} generated parts applied, drawn as the game will draw them.
Part cards also show the raw API output; faded cards are still Kittington's.</p>
<h2>Animations</h2><div class=grid>{comp}</div>
<h2>Parts</h2><div class=grid>{cells}</div>
</body></html>"""


def cmd_icon(args):
    """Mod icon: her front idle face, 128x128 KTEX + atlas xml in the mod folder."""
    _, build, atlas = load_build(args)
    new_build, new_atlas, _ = assemble(build, atlas)
    anims = iriska_anims(args, "kittington_basic.zip").anims
    idle = next(a for a in anims if a.name == "idle_loop" and a.facing == 192)
    img = render(new_build, new_atlas, idle.frames[0], {}, size=600, bg=(0, 0, 0, 0))
    x0, y0, x1, y1 = opaque_box(img)
    side = x1 - x0
    top = max(0, y0 - side // 20)
    img = img.crop((x0, top, x1, top + side)).resize((ICON_SIZE - 2 * ICON_PAD,) * 2, Image.Resampling.LANCZOS)
    icon = Image.new("RGBA", (ICON_SIZE, ICON_SIZE))
    icon.paste(img, (ICON_PAD, ICON_PAD))
    icon.save(WORK / "modicon.png")
    tex = premultiplied(icon.transpose(Image.Transpose.FLIP_TOP_BOTTOM))
    (MOD_ANIM.parent / "modicon.tex").write_bytes(klei.write_ktex(tex))
    m = 0.5 / ICON_SIZE
    (MOD_ANIM.parent / "modicon.xml").write_text(
        f'<Atlas><Texture filename="modicon.tex" /><Elements><Element name="modicon.tex" '
        f'u1="{m}" u2="{1 - m}" v1="{m}" v2="{1 - m}" /></Elements></Atlas>\n'
    )
    print(f"wrote {MOD_ANIM.parent / 'modicon.tex'} and modicon.xml (preview: {WORK / 'modicon.png'})")


def cmd_sound(args):
    """../sounds/*.mp3 -> WAV -> FMOD project -> ../mod/sound/iriska.fev + .fsb (needs ffmpeg and wine)."""
    import subprocess

    import sound

    wav_dir = WORK / "sound"
    wav_dir.mkdir(parents=True, exist_ok=True)
    for mp3 in sorted(SOUNDS.glob("*.mp3")):
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", str(mp3), "-ac", "1", "-ar", "44100", "-sample_fmt", "s16",
                        str(wav_dir / f"{mp3.stem}.wav")], check=True)  # fmt: skip
    fdp = wav_dir / f"{sound.PROJECT}.fdp"
    for ev, stems in sound.build_project(ROOT / "sound_template.fdp", wav_dir, fdp).items():
        print(f"  {ev}: {', '.join(stems)}")
    sound.compile_project(fdp, MOD_ANIM.parent / "sound")
    print(f"wrote {MOD_ANIM.parent / 'sound'}")


def cmd_build(args):
    _, build, atlas = load_build(args)
    new_build, atlases, n = assemble(build, atlas)
    MOD_ANIM.mkdir(parents=True, exist_ok=True)
    dst = MOD_ANIM / f"{NEW_BUILD_NAME}.zip"
    with zipfile.ZipFile(dst, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr("build.bin", klei.write_build(new_build))
        for name, img in zip(new_build.atlases, atlases, strict=False):
            z.writestr(name, klei.write_ktex(img))
    for anim_zip in PREVIEW_ANIMS:
        out = MOD_ANIM / anim_zip.replace("kittington", NEW_BANK)
        with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
            z.writestr("anim.bin", klei.write_anim_file(iriska_anims(args, anim_zip)))
        print(f"wrote {out}")
    print(f"{n} generated parts applied; wrote {dst}")


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--game", help="DST install dir (default: Steam library under ~/.local/share/Steam)")
    sub = p.add_subparsers(required=True)
    sub.add_parser("extract", help="cut Kittington parts into work/kittington/parts").set_defaults(fn=cmd_extract)
    g = sub.add_parser("generate", help="redraw parts from photos via the OpenAI image API")
    g.add_argument("--symbols", help="comma-separated symbol names, e.g. head,ear")
    g.add_argument("--frames", help="comma-separated frame numbers, e.g. 0,4")
    g.add_argument("--variant", help="write to work/iriska/variants/<name>/ with prompts/variants/<name>.txt added")
    g.add_argument("--limit", type=int, help="stop after this many calls")
    g.add_argument("--model", default="gpt-image-2.6-sunburst")
    g.add_argument("--quality", default="high", choices=["low", "medium", "high", "xhigh", "max"])
    g.add_argument("--force", action="store_true", help="regenerate parts that already exist")
    g.add_argument("--dry-run", action="store_true", help="list the calls without making them")
    g.set_defaults(fn=cmd_generate)
    r = sub.add_parser("recolour", help="recolour Kittington parts with colours from generated parts (no API)")
    r.add_argument(
        "--symbols", required=True, help="comma-separated symbol names, e.g. catcoon_tail,catcoon_tail_flick"
    )
    r.add_argument("--source", default=RECOLOUR_FROM, help="symbol whose generated frames supply the colours")
    r.add_argument("--force", action="store_true", help="overwrite parts that already exist")
    r.set_defaults(fn=cmd_recolour)
    ts = sub.add_parser("tail-strip", help="draw one straight Iriska tail via the OpenAI image API (1 call)")
    ts.add_argument("--model", default="gpt-image-2.6-sunburst")
    ts.add_argument("--quality", default="high", choices=["low", "medium", "high", "xhigh", "max"])
    ts.add_argument("--dry-run", action="store_true")
    ts.set_defaults(fn=cmd_tail_strip)
    ex = sub.add_parser("extra", help="draw a new part Kittington doesn't have (1 API call)")
    ex.add_argument("name")
    ex.add_argument("--model", default="gpt-image-2.6-sunburst")
    ex.add_argument("--quality", default="high", choices=["low", "medium", "high", "xhigh", "max"])
    ex.add_argument("--dry-run", action="store_true")
    ex.set_defaults(fn=cmd_extra)
    tl = sub.add_parser("tail", help="bend the tail strip along every Kittington tail frame (no API)")
    tl.add_argument("--puff", type=float, default=1.0, help="tail thickness relative to the strip's proportions")
    tl.set_defaults(fn=cmd_tail)
    bl = sub.add_parser("blank", help="replace parts with transparent images (part not drawn)")
    bl.add_argument("--symbols", required=True, help="comma-separated symbol names, e.g. mask")
    bl.set_defaults(fn=cmd_blank)
    sub.add_parser("variants", help="write work/variants.html comparing variant sets").set_defaults(fn=cmd_variants)
    uv = sub.add_parser("use-variant", help="copy a variant's parts into work/iriska/parts")
    uv.add_argument("name")
    uv.set_defaults(fn=cmd_use_variant)
    cf = sub.add_parser("copy-frame", help="draw one Kittington frame in place of another, e.g. nose-7 nose-0")
    cf.add_argument("src")
    cf.add_argument("dst")
    cf.set_defaults(fn=cmd_copy_frame)
    sub.add_parser("preview", help="write work/preview.html").set_defaults(fn=cmd_preview)
    sub.add_parser("sound", help="build ../mod/sound/iriska.fev + .fsb from ../sounds/*.mp3").set_defaults(fn=cmd_sound)
    sub.add_parser("icon", help="write ../mod/modicon.tex + modicon.xml from her front idle frame").set_defaults(
        fn=cmd_icon
    )
    sub.add_parser("build", help=f"write mod/anim/{NEW_BUILD_NAME}.zip").set_defaults(fn=cmd_build)
    args = p.parse_args()
    args.fn(args)


if __name__ == "__main__":
    main()
