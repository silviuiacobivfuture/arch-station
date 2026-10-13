# /// script
# dependencies = ["numpy", "pillow"]
# ///
"""Wallpaper series built on a domain-warped terrain. Usage: series.py <mode> <out.png> [seed]
Modes: signal, abyss, sonar, aurora"""
import sys
import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

W, H = 1920, 1080
MODE, OUT = sys.argv[1], sys.argv[2]
SEED = int(sys.argv[3]) if len(sys.argv) > 3 else 7
rng = np.random.default_rng(SEED)
FONT = "/usr/share/fonts/TTF/JetBrainsMonoNLNerdFont-Regular.ttf"

yy, xx = np.mgrid[0:H, 0:W].astype(np.float64)


def value_noise(x, y, grid):
    gx, gy = np.floor(x).astype(int), np.floor(y).astype(int)
    fx, fy = x - gx, y - gy
    sx, sy = fx**3 * (fx * (fx * 6 - 15) + 10), fy**3 * (fy * (fy * 6 - 15) + 10)
    n = grid.shape[0]
    g = lambda i, j: grid[i % n, j % n]
    top = g(gy, gx) + (g(gy, gx + 1) - g(gy, gx)) * sx
    bot = g(gy + 1, gx) + (g(gy + 1, gx + 1) - g(gy + 1, gx)) * sx
    return top + (bot - top) * sy


def fbm(x, y, octaves, gain=0.42):
    total, amp, freq, norm = 0.0, 1.0, 1.0, 0.0
    for _ in range(octaves):
        total = total + amp * value_noise(x * freq, y * freq, rng.random((256, 256)))
        norm += amp
        amp *= gain
        freq *= 2.03
    return total / norm


def terrain(scale=640.0, warp=1.6, peak=(0.68, 0.62), peak_amp=0.45, peak_r=0.28):
    u, v = xx / scale, yy / scale
    wx, wy = fbm(u + 1.7, v + 9.2, 3), fbm(u + 8.3, v + 2.8, 3)
    h = fbm(u + warp * wx, v + warp * wy, 4)
    r = np.hypot((xx - peak[0] * W) / W, (yy - peak[1] * H) / H)
    h = h + peak_amp * np.exp(-(r / peak_r) ** 2)
    return (h - h.min()) / (h.max() - h.min())


def isolines(h, levels, minor_w=0.55, major_w=1.1, every=5):
    f = h * levels
    gy, gx = np.gradient(f)
    dist = np.abs(f - np.round(f)) / (np.hypot(gx, gy) + 1e-6)
    major = (np.round(f).astype(int) % every) == 0
    width = np.where(major, major_w, minor_w)
    return np.clip(1.0 - (dist - width) / 0.9, 0, 1) * np.where(major, 1.0, 0.5), f


def ramp(t, stops):
    """Piecewise-linear colour ramp; stops = [(pos, (r,g,b)), ...]."""
    pos = np.array([p for p, _ in stops])
    cols = np.array([c for _, c in stops], float)
    return np.stack([np.interp(t, pos, cols[:, k]) for k in range(3)], -1)


def bloom(rgb, radius, strength):
    im = Image.fromarray(np.clip(rgb, 0, 255).astype(np.uint8))
    return np.asarray(im.filter(ImageFilter.GaussianBlur(radius)), float) * strength


def vignette(img, amount, power=1.2):
    vx, vy = (xx / W - 0.5) * 1.1, (yy / H - 0.5)
    return img * (1 - amount * np.clip(vx * vx + vy * vy, 0, 1) ** power)[..., None]


def finish(img, grain=1.2):
    img = img + rng.normal(0, grain, img.shape)
    return Image.fromarray(np.clip(img, 0, 255).astype(np.uint8))


def bg_grad(top, bot):
    t = (yy / H)[..., None]
    return np.array(top, float) * (1 - t) + np.array(bot, float) * t


def font(size):
    return ImageFont.truetype(FONT, size)


# ---------------------------------------------------------------- signal: neon survey HUD
def signal():
    h = terrain()
    line, _ = isolines(h, 32)
    bg = bg_grad((6, 8, 18), (12, 8, 24))
    col = ramp(h, [(0, (20, 70, 120)), (0.45, (0, 200, 230)), (0.75, (150, 80, 255)), (1, (255, 60, 170))])
    lines = col * line[..., None] * (0.35 + 0.65 * h[..., None])
    img = bg + lines + bloom(lines, 6, 0.9) + bloom(lines, 22, 0.6)
    img = vignette(img, 0.55)
    return finish(img)


# ---------------------------------------------------------------- abyss: red pit that looks back
def abyss():
    h = terrain(scale=560, warp=2.0, peak=(0.5, 0.52), peak_amp=0.9, peak_r=0.22)
    depth = h  # treat as depth: centre is the pit
    line, f = isolines(depth, 44, minor_w=0.5, major_w=1.0, every=6)
    bg = bg_grad((4, 2, 3), (8, 3, 4))
    col = ramp(depth, [(0, (60, 10, 14)), (0.55, (140, 18, 24)), (0.85, (230, 40, 30)), (1, (255, 170, 120))])
    inten = line * (0.25 + 0.75 * depth**2.2)
    lines = col * inten[..., None]
    # ember glow at the bottom of the pit
    r = np.hypot(xx - W * 0.5, yy - H * 0.52)
    py, px = np.unravel_index(np.argmax(h), h.shape)
    r = np.hypot(xx - px, yy - py)
    core = np.exp(-(r / 26) ** 2)[..., None] * np.array([255, 120, 70]) * 0.9
    halo = np.exp(-(r / 220) ** 2)[..., None] * np.array([90, 8, 10]) * 0.6
    img = bg + halo + lines + bloom(lines, 5, 1.0) + bloom(lines, 30, 0.8) + core
    img = vignette(img, 0.85, 1.0)
    return finish(img, 1.6)


# ---------------------------------------------------------------- sonar: phosphor radar over terrain
def sonar():
    h = terrain(scale=520, warp=1.8)
    line, _ = isolines(h, 26)
    cx, cy = W * 0.5, H * 0.5
    r = np.hypot(xx - cx, yy - cy)
    ang = (np.arctan2(yy - cy, xx - cx) + np.pi) / (2 * np.pi)  # 0..1
    sweep_at = 0.83
    trail = ((sweep_at - ang) % 1.0)
    sweep = np.exp(-trail / 0.09) * np.clip((1 - trail) / 0.02, 0, 1) * np.clip((760 - r) / 160, 0, 1)
    green = np.array([60, 255, 170], float)
    bg = bg_grad((2, 10, 9), (3, 14, 12))
    terr = green * (line * (0.12 + 0.88 * sweep))[..., None]
    wedge = green * (0.10 * sweep)[..., None]
    img = bg + wedge + terr
    img = img + bloom(terr, 6, 0.9) + bloom(terr, 24, 0.5)
    img = vignette(img, 0.7)
    return finish(img)


# ---------------------------------------------------------------- aurora: iridescent glowing strata
def aurora():
    h = terrain(scale=700, warp=2.2, peak=(0.32, 0.45), peak_amp=0.35, peak_r=0.3)
    line, f = isolines(h, 46, minor_w=0.6, major_w=1.2)
    bg = bg_grad((5, 6, 16), (10, 6, 20))
    # hue cycles with elevation band and drifts across the screen
    t = (h * 1.4 + xx / W * 0.35) % 1.0
    col = ramp(t, [(0, (40, 220, 200)), (0.25, (90, 120, 255)), (0.5, (200, 80, 230)), (0.75, (255, 150, 90)), (1, (40, 220, 200))])
    inten = line * (0.3 + 0.7 * np.clip(1 - np.abs(yy / H - 0.45) * 1.3, 0.15, 1))
    lines = col * inten[..., None]
    glow = bloom(lines, 8, 1.0) + bloom(lines, 40, 1.1)
    img = bg + lines + glow
    img = vignette(img, 0.6)
    return finish(img)


Image.Image.save({"signal": signal, "abyss": abyss, "sonar": sonar, "aurora": aurora}[MODE](), OUT, optimize=True)
print("wrote", OUT)
