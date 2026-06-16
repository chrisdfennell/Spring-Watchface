#!/usr/bin/env python
"""
Generate the Bloom store/marketing image assets:

    assets/app_icon_24bit.png   128x128  spring-themed launcher-style icon (24-bit)
    assets/app_icon_64color.png 128x128  same icon, 64-color quantized
    assets/cover_image.png/.jpg 500x500  square promo (real screenshot on spring bg)
    assets/hero_image.png       1440x720 wide banner (screenshot + title)

The watch render (assets/screen_active.png) is composited in so the marketing art
matches the actual face. Run after capturing a fresh screenshot.

Run:  python tools/gen_assets.py
"""
import os, math
from PIL import Image, ImageDraw, ImageFont, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ASSETS = os.path.join(ROOT, "assets")
FONTS = os.path.join(ROOT, "fonts-src")

PETAL_COLORS = [(255, 192, 216), (255, 242, 246), (248, 176, 206), (255, 214, 228), (230, 168, 224)]


def lerp(a, b, t):
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))


def vgradient(size, top, bottom):
    w, h = size
    img = Image.new("RGB", size, top)
    px = img.load()
    for y in range(h):
        c = lerp(top, bottom, y / float(h - 1))
        for x in range(w):
            px[x, y] = c
    return img


def petal(draw, x, y, r, color, outline=None):
    """Stylized blossom petal matching the watch face (soft teardrop)."""
    if outline:
        for dx, dy in [(-2, -2), (2, -2), (-2, 2), (2, 2), (-2, 0), (2, 0), (0, -2), (0, 2)]:
            _petal_shape(draw, x + dx, y + dy, r, outline)
    _petal_shape(draw, x, y, r, color)


def _petal_shape(draw, x, y, r, body):
    rr = max(2, r * 0.6)
    draw.ellipse([x - rr - rr * 0.5, y - rr, x + rr - rr * 0.5, y + rr], fill=body)
    draw.ellipse([x - rr + rr * 0.5, y - rr, x + rr + rr * 0.5, y + rr], fill=body)
    draw.polygon([(x - rr, y), (x + rr, y), (x, y + r * 0.9)], fill=body)


def flower(draw, x, y, r, color):
    """Five-petal wildflower with a golden center."""
    pr = max(2, r * 0.5)
    for i in range(5):
        a = i * (2.0 * math.pi / 5.0) - math.pi / 2.0
        px = x + r * 0.6 * math.cos(a)
        py = y + r * 0.6 * math.sin(a)
        draw.ellipse([px - pr, py - pr, px + pr, py + pr], fill=color)
    draw.ellipse([x - pr, y - pr, x + pr, y + pr], fill=(255, 210, 74))


def rabbit(draw, x, y, s, color=(207, 194, 174)):
    """A little hopping rabbit silhouette facing right."""
    draw.ellipse([x - s, y - s * 0.9, x + s * 0.2, y + s * 0.9], fill=color)        # haunch
    draw.ellipse([x - s * 0.4, y - s * 0.85, x + s * 1.0, y + s * 0.65], fill=color)  # body
    draw.ellipse([x + s * 0.55, y - s * 0.9, x + s * 1.45, y], fill=color)          # head
    # ears
    draw.polygon([(x + s * 0.9, y - s * 0.7), (x + s * 0.95, y - s * 1.9), (x + s * 1.15, y - s * 0.7)], fill=color)
    draw.polygon([(x + s * 1.15, y - s * 0.7), (x + s * 1.35, y - s * 1.8), (x + s * 1.4, y - s * 0.6)], fill=color)
    # tail + eye
    draw.ellipse([x - s * 1.35, y - s * 0.3, x - s * 0.75, y + s * 0.3], fill=(255, 255, 255))
    draw.ellipse([x + s * 1.05, y - s * 0.55, x + s * 1.2, y - s * 0.4], fill=(32, 24, 16))


def hill_polygon(w, h, base_y, amp, wavelen, phase):
    pts = [(w, h), (0, h)]
    steps = 48
    for i in range(steps + 1):
        x = i * w / steps
        yy = base_y + amp * math.sin(x / wavelen + phase)
        pts.append((x, yy))
    return pts


def sun(draw, cx, cy, r):
    # layered glow from warm outer to pale core (fresh spring sun)
    layers = [(r * 1.9, (244, 200, 74)), (r * 1.5, (255, 214, 103)),
              (r * 1.2, (255, 226, 122)), (r, (255, 232, 154)), (r * 0.66, (255, 246, 204))]
    for rad, col in layers:
        draw.ellipse([cx - rad, cy - rad, cx + rad, cy + rad], fill=col)


def blossom_tree(draw, x, base_y, scale):
    """A green canopy speckled with pink/white blossoms over a brown trunk."""
    trunk_w = max(3, int(8 * scale))
    top_y = base_y - int(70 * scale)
    draw.rectangle([x - trunk_w // 2, top_y, x + trunk_w // 2, base_y], fill=(74, 51, 32))
    greens = [(78, 138, 54), (90, 154, 64), (107, 168, 78), (130, 192, 98)]
    blobs = [(0, -10, 26), (-22, 0, 20), (22, 2, 20), (-8, -22, 18), (12, -20, 18)]
    for i, (dx, dy, br) in enumerate(blobs):
        r = br * scale
        cx_, cy_ = x + dx * scale, top_y + dy * scale
        draw.ellipse([cx_ - r, cy_ - r, cx_ + r, cy_ + r], fill=greens[i % len(greens)])
    blossoms = [(-16, -8), (10, -14), (-2, 6), (20, -2), (-20, 4), (4, -22)]
    bcols = [(255, 192, 216), (255, 242, 246), (248, 176, 206)]
    for i, (dx, dy) in enumerate(blossoms):
        r = max(2, 4 * scale)
        cx_, cy_ = x + dx * scale, top_y + dy * scale
        draw.ellipse([cx_ - r, cy_ - r, cx_ + r, cy_ + r], fill=bcols[i % len(bcols)])


def load_font(name, size):
    try:
        return ImageFont.truetype(os.path.join(FONTS, name), size)
    except Exception:
        return ImageFont.load_default()


# ---------------------------------------------------------------- app icon
def gen_app_icon():
    S = 128
    img = Image.new("RGB", (S, S), (191, 228, 244))
    d = ImageDraw.Draw(img)
    d.rounded_rectangle([0, 0, S - 1, S - 1], radius=20, fill=(191, 228, 244))

    # spring sun
    sun(d, S * 0.74, S * 0.26, S * 0.10)

    # rolling green hills
    d.polygon(hill_polygon(S, S, S * 0.70, 6, 26, 0.0), fill=(94, 138, 58))
    d.polygon(hill_polygon(S, S, S * 0.80, 5, 22, 1.6), fill=(62, 107, 38))

    # blossom tree
    blossom_tree(d, int(S * 0.34), int(S * 0.82), 0.95)

    # a few drifting petals
    petal(d, S * 0.66, S * 0.42, 7, PETAL_COLORS[0])
    petal(d, S * 0.78, S * 0.52, 6, PETAL_COLORS[3])
    petal(d, S * 0.58, S * 0.56, 5, PETAL_COLORS[2])

    # meadow bar
    d.rounded_rectangle([S * 0.30, S * 0.85, S * 0.70, S * 0.85 + 6], radius=3, fill=(22, 48, 26))
    d.rounded_rectangle([S * 0.30, S * 0.85, S * 0.56, S * 0.85 + 6], radius=3, fill=(111, 184, 90))

    img.save(os.path.join(ASSETS, "app_icon_24bit.png"))
    img.convert("P", palette=Image.ADAPTIVE, colors=64).convert("RGB").save(
        os.path.join(ASSETS, "app_icon_64color.png"))
    print("app_icon_24bit.png / app_icon_64color.png  128x128")


def load_watch(target):
    p = os.path.join(ASSETS, "screen_active.png")
    if not os.path.exists(p):
        return None
    im = Image.open(p).convert("RGBA").resize((target, target), Image.LANCZOS)
    # ensure clean circular alpha
    mask = Image.new("L", (target, target), 0)
    ImageDraw.Draw(mask).ellipse([0, 0, target - 1, target - 1], fill=255)
    im.putalpha(mask)
    return im


def spring_backdrop(size):
    w, h = size
    bg = vgradient(size, (95, 160, 224), (191, 228, 244))
    # fresh green meadow band
    g = Image.new("RGB", (w, int(h * 0.24)), (74, 122, 44))
    bg.paste(g, (0, h - int(h * 0.24)))
    d = ImageDraw.Draw(bg)
    # rolling hills behind the meadow
    d.polygon(hill_polygon(w, h, h * 0.78, h * 0.02, w * 0.18, 0.0), fill=(94, 138, 58))
    d.polygon(hill_polygon(w, h, h * 0.84, h * 0.018, w * 0.15, 1.6), fill=(62, 107, 38))
    # a couple of little wildflowers in the grass
    for fx, fy in [(0.08, 0.93), (0.2, 0.9), (0.9, 0.92)]:
        flower(d, w * fx, h * fy, max(6, h * 0.016), PETAL_COLORS[0])
    # scattered drifting petals (the watch render carries its own sun)
    spots = [(0.10, 0.30), (0.22, 0.55), (0.32, 0.20), (0.62, 0.46),
             (0.70, 0.18), (0.88, 0.55), (0.46, 0.66), (0.14, 0.74)]
    for i, (fx, fy) in enumerate(spots):
        petal(d, w * fx, h * fy, max(8, h * 0.018), PETAL_COLORS[i % len(PETAL_COLORS)])
    return bg


# ---------------------------------------------------------------- cover (square)
def gen_cover():
    S = 500
    bg = spring_backdrop((S, S))
    watch = load_watch(int(S * 0.86))
    if watch is not None:
        # soft drop shadow
        shadow = Image.new("RGBA", bg.size, (0, 0, 0, 0))
        sd = ImageDraw.Draw(shadow)
        wsz = watch.size[0]
        ox = (S - wsz) // 2
        oy = int(S * 0.08)
        sd.ellipse([ox - 6, oy - 6, ox + wsz + 6, oy + wsz + 6], fill=(0, 0, 0, 110))
        shadow = shadow.filter(ImageFilter.GaussianBlur(10))
        bg = Image.alpha_composite(bg.convert("RGBA"), shadow).convert("RGB")
        bg.paste(watch, (ox, oy), watch)

    d = ImageDraw.Draw(bg)
    title_f = load_font("ExocetHeavy.ttf", 52)
    _text_center(d, S / 2, S * 0.95, "BLOOM", title_f, (255, 255, 255))
    bg.save(os.path.join(ASSETS, "cover_image.png"))
    bg.save(os.path.join(ASSETS, "cover_image.jpg"), quality=90)
    print("cover_image.png / cover_image.jpg  500x500")


# ---------------------------------------------------------------- hero (banner)
def gen_hero():
    W, H = 1440, 720
    bg = spring_backdrop((W, H))
    watch = load_watch(int(H * 0.84))
    if watch is not None:
        wsz = watch.size[0]
        ox = int(W * 0.66)
        oy = (H - wsz) // 2
        shadow = Image.new("RGBA", bg.size, (0, 0, 0, 0))
        sd = ImageDraw.Draw(shadow)
        sd.ellipse([ox - 10, oy - 10, ox + wsz + 10, oy + wsz + 10], fill=(0, 0, 0, 110))
        shadow = shadow.filter(ImageFilter.GaussianBlur(16))
        bg = Image.alpha_composite(bg.convert("RGBA"), shadow).convert("RGB")
        bg.paste(watch, (ox, oy), watch)

    # a little rabbit hopping along the meadow
    d = ImageDraw.Draw(bg)
    rabbit(d, int(W * 0.30), int(H * 0.88), max(10, H * 0.035))

    title_f = load_font("ExocetHeavy.ttf", 110)
    sub_f = load_font("SegoeUILight.ttf", 40)
    _text(d, W * 0.07, H * 0.30, "BLOOM", title_f, (255, 255, 255))
    _text(d, W * 0.075, H * 0.46, "A fresh spring meadow watch face", sub_f, (40, 60, 30))
    _text(d, W * 0.075, H * 0.53, "for Garmin Connect IQ round watches", sub_f, (40, 60, 30))
    bg.save(os.path.join(ASSETS, "hero_image.png"))
    print("hero_image.png  1440x720")


def _text(d, x, y, s, font, color):
    d.text((x + 2, y + 2), s, font=font, fill=(0, 0, 0))
    d.text((x, y), s, font=font, fill=color)


def _text_center(d, cx, cy, s, font, color):
    l, t, r, b = d.textbbox((0, 0), s, font=font)
    _text(d, cx - (r - l) / 2, cy - (b - t) / 2, s, font, color)


if __name__ == "__main__":
    gen_app_icon()
    gen_cover()
    gen_hero()
    print("Done.")
