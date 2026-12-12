"""
Makes every app and web icon from the owner's artwork, Design/AppIcon-3E-source.webp (the "3E" over a house plan, a
scan beam and a dimension line, drawn with its own rounded corners on black).

- iPhone (AppIcon.appiconset, 1024x1024, no transparency): the system rounds the corners itself, so the blue is carried
  out into the corners first. Light = the artwork; dark = the same on a dark background; tinted = grey on black.
- Web (web/site/public): icon.png (512, full square), icon-maskable.png (512, the drawing smaller inside the safe
  circle for Android) and favicon.png (64, rounded, without the scan corners and the dimension line, which are lost
  at tab size).

Needs Pillow and NumPy. Usage: python Design/make_icons.py
"""

import os

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
SOURCE = os.path.join(HERE, "AppIcon-3E-source.webp")
ICONSET = os.path.join(ROOT, "ThreeEPlan", "Assets.xcassets", "AppIcon.appiconset")
WEB = os.path.join(ROOT, "web", "site", "public")

# The source's outermost pixels carry the edge of its own rounded corners: they are cut off first
CROP = 8
# The rounded corners (after the crop): centre of each corner circle, measured from its own corner, where the blue is
# taken from (a little inside the edge), and how far from the corner pixels are filled
CORNER_CENTRE = 252
TAKE_AT = 228
REACH = 330

# Parts of the drawing (source pixels) that are left out of the small icon: the four scan corners and the dimension line
SCAN_CORNERS = [(135, 140, 290, 295), (965, 140, 1120, 295), (135, 1000, 290, 1140), (965, 1000, 1120, 1140)]
DIMENSION_LINE = (240, 975, 1015, 1060)
# What the small icon shows: the house and the letters
HOUSE = (140, 180, 1112, 975)


def load():
    a = np.asarray(Image.open(SOURCE).convert("RGB")).astype(np.float64)
    return a[CROP:-CROP, CROP:-CROP]


def shifted(box):
    return tuple(v - CROP for v in box)


def fill_corners(a):
    """Carries the blue out into the four rounded corners, along lines from each corner circle's centre"""
    out = a.copy()
    n = a.shape[0]
    ys, xs = np.mgrid[0:REACH, 0:REACH]
    for flip_x in (False, True):
        for flip_y in (False, True):
            cx = n - 1 - CORNER_CENTRE if flip_x else CORNER_CENTRE
            cy = n - 1 - CORNER_CENTRE if flip_y else CORNER_CENTRE
            px = (n - 1 - xs) if flip_x else xs
            py = (n - 1 - ys) if flip_y else ys
            dx, dy = px - cx, py - cy
            d = np.hypot(dx, dy)
            far = d > TAKE_AT
            k = np.where(d > 0, TAKE_AT / np.maximum(d, 1e-9), 0)
            qx = np.clip(np.rint(cx + dx * k), 0, n - 1).astype(int)
            qy = np.clip(np.rint(cy + dy * k), 0, n - 1).astype(int)
            out[py[far], px[far]] = a[qy[far], qx[far]]
    return out


def background_model(a):
    """A smooth fit of the blue behind the drawing (cubic in x and y), from places where there is nothing drawn"""
    n = a.shape[0]
    mask = np.zeros((n, n), bool)
    mask[:, :120] = mask[:, -120:] = True
    mask[:120, :] = mask[-100:, :] = True
    mask[60:170, 320:760] = True
    for x0, y0, x1, y1 in map(shifted, SCAN_CORNERS):
        mask[y0:y1, x0:x1] = False
    ys, xs = np.nonzero(mask[::4, ::4])
    ys, xs = ys * 4, xs * 4
    u, v = xs / n, ys / n
    terms = lambda u, v: np.stack([u ** i * v ** j for i in range(4) for j in range(4 - i)], -1)
    coef, *_ = np.linalg.lstsq(terms(u, v), a[ys, xs], rcond=None)
    gy, gx = np.mgrid[0:n, 0:n] / n
    model = terms(gx, gy) @ coef
    err = np.abs(model[ys, xs] - a[ys, xs]).mean()
    print(f"background fit: mean error {err:.1f} of 255")
    return np.clip(model, 0, 255)


def blueness(a, bg):
    """1 where a pixel is the plain blue background, 0 where something is drawn"""
    d = np.linalg.norm(a - bg, axis=-1)
    return np.clip(1 - d / 110, 0, 1) ** 1.5


def image(a):
    return Image.fromarray(np.clip(np.rint(a), 0, 255).astype(np.uint8), "RGB")


def vertical(n, top, bottom):
    t = np.linspace(0, 1, n)[:, None, None]
    top, bottom = np.array(top, float), np.array(bottom, float)
    return np.broadcast_to(top + (bottom - top) * t, (n, n, 3))


def hexrgb(h):
    return tuple(int(h[i:i + 2], 16) for i in (1, 3, 5))


def rounded_mask(size, radius):
    big = Image.new("L", (size * 4, size * 4), 0)
    ImageDraw.Draw(big).rounded_rectangle((0, 0, size * 4 - 1, size * 4 - 1), radius * 4, fill=255)
    return big.resize((size, size), Image.LANCZOS)


def save(img, *path):
    p = os.path.join(*path)
    img.save(p, optimize=True)
    print("wrote", os.path.relpath(p, ROOT))


def main():
    a = load()
    n = a.shape[0]
    full = fill_corners(a)
    bg = background_model(full)
    t = blueness(full, bg)[..., None]

    # iPhone
    light = image(full).resize((1024, 1024), Image.LANCZOS)
    save(light, ICONSET, "AppIcon-light.png")
    dark_bg = vertical(n, hexrgb("#16213A"), hexrgb("#020617"))
    dark = full * (1 - t) + dark_bg * t
    save(image(dark).resize((1024, 1024), Image.LANCZOS), ICONSET, "AppIcon-dark.png")
    grey = (0.2126 * full[..., 0] + 0.7152 * full[..., 1] + 0.0722 * full[..., 2])[..., None]
    tinted = np.repeat(grey * (1 - t), 3, -1)
    save(image(tinted).resize((1024, 1024), Image.LANCZOS), ICONSET, "AppIcon-tinted.png")

    # Web: the full square, the page rounds it where it shows it
    save(light.resize((512, 512), Image.LANCZOS), WEB, "icon.png")

    # Android crops to a circle 80% wide: the drawing goes smaller, on the same blue
    canvas = image(bg)
    inner = int(n * 0.8)
    art = image(full).resize((inner, inner), Image.LANCZOS)
    feather = Image.new("L", (inner, inner), 0)
    ImageDraw.Draw(feather).rectangle((40, 40, inner - 41, inner - 41), fill=255)
    feather = feather.filter(ImageFilter.GaussianBlur(18))
    canvas.paste(art, ((n - inner) // 2, (n - inner) // 2), feather)
    save(canvas.resize((512, 512), Image.LANCZOS), WEB, "icon-maskable.png")

    # Tab icon: the house and the letters only, close up, with rounded corners
    small = full.copy()
    for x0, y0, x1, y1 in map(shifted, SCAN_CORNERS + [DIMENSION_LINE]):
        small[y0:y1, x0:x1] = bg[y0:y1, x0:x1]
    x0, y0, x1, y1 = shifted(HOUSE)
    side = max(x1 - x0, y1 - y0) + 40
    cx, cy = (x0 + x1) // 2, (y0 + y1) // 2
    box = (cx - side // 2, cy - side // 2, cx + side // 2, cy + side // 2)
    padded = np.pad(small, ((side, side), (side, side), (0, 0)), mode="edge")
    crop = image(padded[box[1] + side:box[3] + side, box[0] + side:box[2] + side]).resize((64, 64), Image.LANCZOS)
    tab = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    tab.paste(crop, (0, 0), rounded_mask(64, 14))
    save(tab, WEB, "favicon.png")


if __name__ == "__main__":
    main()
