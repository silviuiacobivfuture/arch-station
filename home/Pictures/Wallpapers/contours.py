# /// script
# dependencies = ["numpy", "pillow"]
# ///
"""Topographic contour wallpaper: domain-warped noise heightfield, analytic anti-aliased isolines."""
import sys
import numpy as np
from PIL import Image

W, H = 1920, 1080
SEED = int(sys.argv[2]) if len(sys.argv) > 2 else 7
OUT = sys.argv[1]
rng = np.random.default_rng(SEED)


def value_noise(x, y, grid):
    """Smooth value noise sampled at float coords x, y (in grid cells)."""
    gx, gy = np.floor(x).astype(int), np.floor(y).astype(int)
    fx, fy = x - gx, y - gy
    sx, sy = fx * fx * fx * (fx * (fx * 6 - 15) + 10), fy * fy * fy * (fy * (fy * 6 - 15) + 10)
    n = grid.shape[0]
    g = lambda i, j: grid[i % n, j % n]
    a, b = g(gy, gx), g(gy, gx + 1)
    c, d = g(gy + 1, gx), g(gy + 1, gx + 1)
    return (a + (b - a) * sx) + ((c + (d - c) * sx) - (a + (b - a) * sx)) * sy


def fbm(x, y, octaves=6):
    total, amp, freq, norm = 0.0, 1.0, 1.0, 0.0
    for _ in range(octaves):
        grid = rng.random((256, 256))
        total = total + amp * value_noise(x * freq, y * freq, grid)
        norm += amp
        amp *= 0.42
        freq *= 2.03
    return total / norm


yy, xx = np.mgrid[0:H, 0:W].astype(np.float64)
s = 1 / 640.0
u, v = xx * s, yy * s

# Domain warp for flowing, organic terrain
wx = fbm(u + 1.7, v + 9.2, 3)
wy = fbm(u + 8.3, v + 2.8, 3)
h = fbm(u + 1.6 * wx, v + 1.6 * wy, 4)

# A gentle rise toward the lower-right so the "summit" sits off-centre (rule of thirds)
cx, cy = 0.68 * W, 0.62 * H
r = np.hypot((xx - cx) / W, (yy - cy) / H)
h = h + 0.45 * np.exp(-(r / 0.28) ** 2)
h = (h - h.min()) / (h.max() - h.min())

LEVELS = 30
f = h * LEVELS
gy_, gx_ = np.gradient(f)
fw = np.hypot(gx_, gy_) + 1e-6               # level change per pixel
dist = np.abs(f - np.round(f)) / fw          # distance to nearest isoline, in pixels
major = (np.round(f).astype(int) % 5) == 0
width = np.where(major, 1.05, 0.55)
line = np.clip(1.0 - (dist - width) / 0.9, 0, 1) * np.where(major, 1.0, 0.55)

# Palette
bg_top = np.array([0x0b, 0x10, 0x16], float)
bg_bot = np.array([0x11, 0x17, 0x20], float)
cool = np.array([0x4a, 0x6b, 0x7c], float)    # slate teal
warm = np.array([0xe0, 0x7a, 0x4f], float)    # ember, echoing the old wallpaper

t = (yy / H)[..., None]
bg = bg_top * (1 - t) + bg_bot * t
# faint hypsometric tint so valleys and peaks read differently
bg = bg + (h[..., None] ** 2) * np.array([6, 7, 9], float)

warmth = np.clip((h - 0.62) / 0.3, 0, 1) ** 1.6
lc = cool * (1 - warmth[..., None]) + warm * warmth[..., None]
alpha = (line * (0.5 + 0.5 * warmth))[..., None]
img = bg * (1 - alpha) + lc * alpha

# Vignette + fine grain to avoid banding
vx, vy = (xx / W - 0.5) * 1.1, (yy / H - 0.5)
vig = 1 - 0.45 * np.clip(vx * vx + vy * vy, 0, 1) ** 1.2
img = img * vig[..., None]
img = img + rng.normal(0, 1.1, img.shape)

Image.fromarray(np.clip(img, 0, 255).astype(np.uint8)).save(OUT, optimize=True)
print("wrote", OUT)
