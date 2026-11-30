"""Bend one straight tail drawing (base left, tip right) along the centreline of each Kittington tail frame."""

from collections import deque

import numpy as np
from PIL import Image
from scipy.ndimage import binary_closing, distance_transform_edt, gaussian_filter1d, map_coordinates
from scipy.spatial import cKDTree
from skimage.morphology import disk, skeletonize

STEP = 0.5
TANGENT_WINDOW = 41
PATH_WINDOW = 31
STILL_WINDOW = 7
GAP_RADIUS = 5
BASE_FADE = 0.07  # share of the tail at the base that fades in, so it blends into the body
CURL_TURN = np.deg2rad(230)
FRAME_RADIUS = 3
FRAME_SIGMA = 1.5
FIXED_PART = 0.6  # share of the tail (from the base) whose bands stay at a fixed distance from the base
DESTRIPE = 0.75  # how much of the strip's ring pattern (column brightness swings) to flatten
DESTRIPE_SIGMA = 0.12  # brightness trend kept, as a share of the strip length
TIP_DARK = (0.8, 0.6)  # darkening starts at this share of the length and reaches this factor at the tip
TAPER = (0.35, 0.7)  # narrowing starts at this share of the length and reaches this width at the tip


def strip_profile(strip: Image.Image):
    """Crop to the drawing; return RGBA array plus per-column centre row and half height."""
    strip = strip.crop(strip.getchannel("A").point(lambda a: 255 if a > 32 else 0).getbbox())
    rgba = np.asarray(strip, dtype=np.float32).copy()
    alpha = rgba[..., 3] > 32
    rgba[..., :3] *= _shade(rgba, alpha)[None, :, None]
    rows = np.arange(alpha.shape[0])[:, None]
    has = alpha.any(axis=0)
    top = np.where(has, np.where(alpha, rows, alpha.shape[0]).min(axis=0), 0)
    bot = np.where(has, np.where(alpha, rows, -1).max(axis=0), 0)
    return rgba, (top + bot) / 2, np.maximum((bot - top) / 2, 0)


def _shade(rgba: np.ndarray, alpha: np.ndarray) -> np.ndarray:
    """Per-column brightness factor: flattens ring bands toward a smooth trend and darkens the tip."""
    w = rgba.shape[1]
    lum = rgba[..., :3].mean(axis=2)
    count = alpha.sum(axis=0)
    mean = np.where(count > 0, (lum * alpha).sum(axis=0) / np.maximum(count, 1), np.nan)
    cols = np.arange(w)
    mean = np.interp(cols, cols[count > 0], mean[count > 0])
    trend = gaussian_filter1d(mean, DESTRIPE_SIGMA * w, mode="nearest")
    factor = (trend / np.maximum(mean, 1)) ** DESTRIPE
    t = np.clip((cols / (w - 1) - TIP_DARK[0]) / (1 - TIP_DARK[0]), 0, 1)
    return factor * (1 - (1 - TIP_DARK[1]) * t * t)


def _skeleton_path(mask: np.ndarray, pivot) -> np.ndarray:
    pts = {tuple(p) for p in np.argwhere(skeletonize(mask))}
    if not pts:
        return np.empty((0, 2))
    nbrs = {p: [(p[0] + dy, p[1] + dx) for dy in (-1, 0, 1) for dx in (-1, 0, 1)
                if (dy or dx) and (p[0] + dy, p[1] + dx) in pts] for p in pts}  # fmt: skip

    def farthest(src):
        parent, dist, q = {src: None}, {src: 0}, deque([src])
        while q:
            p = q.popleft()
            for n in nbrs[p]:
                if n not in dist:
                    dist[n], parent[n] = dist[p] + 1, p
                    q.append(n)
        return max(dist, key=dist.get), parent

    a, _ = farthest(next(iter(pts)))
    b, parent = farthest(a)
    p, path = b, []
    while p is not None:
        path.append((p[1], p[0]))
        p = parent[p]
    if np.hypot(path[0][0] - pivot[0], path[0][1] - pivot[1]) < np.hypot(
        path[-1][0] - pivot[0], path[-1][1] - pivot[1]
    ):
        path.reverse()
    return np.array(path[::-1], dtype=np.float64)


def centreline(mask: np.ndarray, pivot, window: int = PATH_WINDOW) -> np.ndarray:
    """Ordered (x, y) points from the base (nearest the pivot) to the tip, resampled every STEP px."""
    path = _skeleton_path(mask, pivot)
    if len(path) < 4:
        return path
    k = min(window, len(path) // 2 * 2 - 1)
    pad = np.pad(path, ((k // 2, k // 2), (0, 0)), mode="edge")
    path = np.stack([np.convolve(pad[:, i], np.ones(k) / k, mode="valid") for i in (0, 1)], axis=1)
    edt = distance_transform_edt(mask)
    for end in (0, -1):
        p = path[end]
        t = p - path[end + 3 if end == 0 else end - 3]
        t /= np.linalg.norm(t) or 1
        r = edt[int(round(p[1])), int(round(p[0]))]
        ext = p + t * r
        path = np.vstack([ext, path]) if end == 0 else np.vstack([path, ext])
    seg = np.linalg.norm(np.diff(path, axis=0), axis=1)
    cum = np.concatenate([[0], np.cumsum(seg)])
    s = np.arange(0, cum[-1], STEP)
    return np.stack([np.interp(s, cum, path[:, 0]), np.interp(s, cum, path[:, 1])], axis=1)


def part_centreline(part: Image.Image, pivot, animated: bool = True) -> np.ndarray:
    mask = np.asarray(part.getchannel("A")) > 128
    return centreline(mask, np.asarray(pivot, dtype=np.float64), PATH_WINDOW if animated else STILL_WINDOW)


def curl_base(line: np.ndarray, pivot, length: float, turn: float = CURL_TURN) -> np.ndarray:
    """Prepend a hook at the base bending toward the anchor, so the tail reads as coming from behind the body."""
    p0 = line[0]
    d = p0 - line[min(10, len(line) - 1)]
    d /= np.linalg.norm(d) or 1
    to_pivot = np.asarray(pivot, dtype=np.float64) - p0
    sign = 1.0 if d[0] * to_pivot[1] - d[1] * to_pivot[0] > 0 else -1.0
    n = int(length / STEP)
    ang = np.arctan2(d[1], d[0]) + sign * turn * np.arange(1, n + 1) / n
    pts = p0 + np.cumsum(STEP * np.stack([np.cos(ang), np.sin(ang)], axis=1), axis=0)
    return np.vstack([pts[::-1], line])


def fixed_length(line: np.ndarray, length: float) -> np.ndarray:
    """Cut or extend (along the end direction) a centreline to exactly `length`."""
    n = int(round(length / STEP)) + 1
    if len(line) >= n:
        return line[:n]
    t = line[-1] - line[-min(len(line), 10)]
    t /= np.linalg.norm(t) or 1
    extra = line[-1] + t * STEP * np.arange(1, n - len(line) + 1)[:, None]
    return np.vstack([line, extra])


def smooth_frames(lines: list[np.ndarray]) -> list[np.ndarray]:
    """Gaussian-average each centreline with its neighbours in frame order, wrapping around (the anims loop)."""
    offsets = np.arange(-FRAME_RADIUS, FRAME_RADIUS + 1)
    weights = np.exp(-0.5 * (offsets / FRAME_SIGMA) ** 2)
    weights /= weights.sum()
    n = len(lines)
    return [sum(w * lines[(i + o) % n] for o, w in zip(offsets, weights, strict=True)) for i in range(n)]


def close_gaps(rgba: np.ndarray) -> np.ndarray:
    """Fill notches narrower than GAP_RADIUS (inner side of tight curls) with the nearest fur colour."""
    solid = rgba[..., 3] > 128
    closed = binary_closing(solid, structure=disk(GAP_RADIUS))
    holes = closed & ~solid
    if not holes.any():
        return rgba
    _, (iy, ix) = distance_transform_edt(~solid, return_indices=True)
    out = rgba.copy()
    out[holes, :3] = rgba[iy[holes], ix[holes], :3]
    out[holes, 3] = 255
    return out


def skin(line: np.ndarray, strip, puff: float, ref_len: float):
    """Tail drawn along `line` plus its (x0, y0) offset; width from `ref_len`, so equal in every frame."""
    rgba, centre, half = strip
    if len(line) < 4:
        return None
    length = STEP * (len(line) - 1)
    sw = rgba.shape[1]
    arc = STEP * np.arange(len(line))
    s1 = FIXED_PART * min(length, ref_len)
    u1 = (sw - 1) * s1 / ref_len
    sx = np.where(arc <= s1, arc * (sw - 1) / ref_len, u1 + (arc - s1) * (sw - 1 - u1) / max(length - s1, 1e-6))
    du = np.gradient(sx) / STEP
    taper = np.interp(sx / (sw - 1), [0, TAPER[0], 1], [1, 1, TAPER[1]])
    hw = np.interp(sx, np.arange(sw), half) / sw * ref_len * puff * taper
    k = min(TANGENT_WINDOW, len(line) // 2 * 2 - 1)
    padded = np.pad(line, ((k // 2, k // 2), (0, 0)), mode="edge")
    line = np.stack([np.convolve(padded[:, i], np.ones(k) / k, mode="valid") for i in (0, 1)], axis=1)
    tang = np.gradient(line, axis=0)
    tang /= np.linalg.norm(tang, axis=1, keepdims=True)
    norm = np.stack([-tang[:, 1], tang[:, 0]], axis=1)
    pad = hw.max() + 2
    x0, y0 = np.floor(line.min(axis=0) - pad).astype(int)
    x1, y1 = np.ceil(line.max(axis=0) + pad).astype(int)
    gy, gx = np.mgrid[y0:y1, x0:x1]
    pts = np.stack([gx.ravel(), gy.ravel()], axis=1).astype(np.float64)
    _, idx = cKDTree(line).query(pts)
    rel = pts - line[idx]
    d = (rel * norm[idx]).sum(axis=1)
    along = (rel * tang[idx]).sum(axis=1)
    h = hw[idx]
    cap = (idx == len(line) - 1) & (along > 0)
    inside = (h > 0.5) & ~((idx == 0) & (along < 0)) & np.where(cap, np.hypot(along, d) <= h, np.abs(d) <= h)
    col = sx[idx] + np.where(cap, -along, along) * du[idx]
    row = np.interp(col, np.arange(sw), centre) + np.divide(d, h, out=np.zeros_like(d), where=h > 0) * np.interp(
        col, np.arange(sw), half
    )
    out = np.zeros((len(pts), 4), dtype=np.float32)
    for c in range(4):
        out[:, c] = map_coordinates(rgba[..., c], [row, col], order=1, mode="constant", cval=0.0)
    out[~inside, 3] = 0
    fade = np.clip(col / (BASE_FADE * (sw - 1)), 0, 1)
    out[:, 3] *= fade * fade * (3 - 2 * fade)
    img = Image.fromarray(close_gaps(out.reshape(y1 - y0, x1 - x0, 4)).clip(0, 255).astype(np.uint8), "RGBA")
    box = img.getchannel("A").getbbox()
    if not box:
        return None
    return img.crop(box), (x0 + box[0], y0 + box[1])
