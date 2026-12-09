"""Compose a Xiaohongshu-style phone-mockup promo poster for 拾星小宠.

Layout mirrors the reference app-store / 小红书 style:
  stars → subtitle → bold title → large phone mockup → floating stickers
Phone content is the provided home-screen screenshot (full device frame).
"""

from __future__ import annotations

import math
import shutil
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent
OUT_PNG = ROOT / "xhs_phone_promo.png"
OUT_JPG = ROOT / "xhs_phone_promo.jpg"

# Source assets
PHONE_SRC = Path(
    r"E:\xwechat_files\wxid_9196571967112_0f6a\temp\RWTemp\2026-08"
    r"\82d7c11f5769b60b9caa29a87b33b95b.jpg"
)
# Local copy so the promo remains reproducible if WeChat temp is cleared
PHONE_LOCAL = ROOT / "phone_home_source.jpg"

# Tall portrait close to App Store / 小红书 feature graphic
W, H = 1242, 2208

BG_TOP = (214, 245, 200)
BG_MID = (236, 252, 222)
BG_BOT = (255, 255, 250)
LIME = (168, 230, 92)
LIME_DEEP = (120, 200, 70)
TEXT = (28, 28, 30)
SUBTLE = (95, 115, 90)
STAR = (255, 200, 55)
STAR_EDGE = (255, 175, 30)

FONT_BOLD = r"C:\Windows\Fonts\msyhbd.ttc"
FONT_REG = r"C:\Windows\Fonts\msyh.ttc"
if not Path(FONT_BOLD).exists():
    FONT_BOLD = FONT_REG


def lerp(a: tuple[int, int, int], b: tuple[int, int, int], t: float) -> tuple[int, int, int]:
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))  # type: ignore[return-value]


def load_font(path: str, size: int) -> ImageFont.FreeTypeFont:
    try:
        return ImageFont.truetype(path, size=size, index=0)
    except OSError:
        return ImageFont.truetype(FONT_REG, size=size)


def make_background(w: int, h: int) -> Image.Image:
    img = Image.new("RGB", (w, h), BG_BOT)
    px = img.load()
    for y in range(h):
        t = y / (h - 1)
        if t < 0.38:
            c = lerp(BG_TOP, BG_MID, t / 0.38)
        else:
            c = lerp(BG_MID, BG_BOT, (t - 0.38) / 0.62)
        for x in range(w):
            px[x, y] = c

    # Soft lime fan rays (reference style)
    overlay = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(overlay)
    cx, cy = w // 2, int(h * 0.06)
    for i, (angle, length, width, alpha) in enumerate(
        [
            (-52, 980, 220, 68),
            (-28, 1040, 240, 82),
            (-6, 1080, 260, 92),
            (14, 1060, 240, 82),
            (36, 1000, 220, 68),
            (56, 900, 190, 52),
        ]
    ):
        rad = math.radians(angle)
        x2 = cx + math.sin(rad) * length
        y2 = cy + math.cos(rad) * length
        perp = rad + math.pi / 2
        hw = width / 2
        pts = [
            (cx + math.cos(perp) * hw * 0.3, cy + math.sin(perp) * hw * 0.3),
            (cx - math.cos(perp) * hw * 0.3, cy - math.sin(perp) * hw * 0.3),
            (x2 - math.cos(perp) * hw, y2 - math.sin(perp) * hw),
            (x2 + math.cos(perp) * hw, y2 + math.sin(perp) * hw),
        ]
        color = LIME if i % 2 == 0 else LIME_DEEP
        d.polygon(pts, fill=(*color, alpha))

    overlay = overlay.filter(ImageFilter.GaussianBlur(30))
    return Image.alpha_composite(img.convert("RGBA"), overlay)


def draw_star(
    draw: ImageDraw.ImageDraw,
    cx: float,
    cy: float,
    r_outer: float,
    r_inner: float,
    fill: tuple[int, int, int],
) -> None:
    pts: list[tuple[float, float]] = []
    for i in range(10):
        ang = math.radians(-90 + i * 36)
        r = r_outer if i % 2 == 0 else r_inner
        pts.append((cx + math.cos(ang) * r, cy + math.sin(ang) * r))
    draw.polygon(pts, fill=fill)


def draw_centered_text(
    draw: ImageDraw.ImageDraw,
    text: str,
    y: int,
    font: ImageFont.FreeTypeFont,
    fill: tuple[int, int, int],
    canvas_w: int,
) -> int:
    """Draw centered text; return baseline y + line height."""
    bbox = draw.textbbox((0, 0), text, font=font)
    tw = bbox[2] - bbox[0]
    th = bbox[3] - bbox[1]
    x = (canvas_w - tw) // 2
    draw.text((x + 1, y + 2), text, font=font, fill=(0, 0, 0, 28))
    draw.text((x, y), text, font=font, fill=fill)
    return y + th + 8


def sticker_chip(
    text: str,
    fill: tuple[int, int, int],
    text_color: tuple[int, int, int] = (255, 255, 255),
    font_size: int = 30,
) -> Image.Image:
    f = load_font(FONT_BOLD, font_size)
    tmp = Image.new("RGBA", (1, 1))
    td = ImageDraw.Draw(tmp)
    bb = td.textbbox((0, 0), text, font=f)
    tw, th = bb[2] - bb[0], bb[3] - bb[1]
    pad_x, pad_y = 24, 14
    chip = Image.new("RGBA", (tw + pad_x * 2, th + pad_y * 2), (0, 0, 0, 0))
    cd = ImageDraw.Draw(chip)
    # soft outer ring
    cd.rounded_rectangle(
        (0, 0, chip.width - 1, chip.height - 1),
        radius=24,
        fill=(*fill, 240),
    )
    # thin highlight edge
    cd.rounded_rectangle(
        (1, 1, chip.width - 2, chip.height - 2),
        radius=23,
        outline=(255, 255, 255, 90),
        width=2,
    )
    cd.text((pad_x - bb[0], pad_y - bb[1]), text, font=f, fill=text_color)
    return chip


def paste_rotated(
    base: Image.Image,
    layer: Image.Image,
    center: tuple[int, int],
    angle: float,
) -> None:
    rot = layer.rotate(angle, resample=Image.Resampling.BICUBIC, expand=True)
    x = int(center[0] - rot.width / 2)
    y = int(center[1] - rot.height / 2)
    base.alpha_composite(rot, (x, y))


def _is_near_white(r: int, g: int, b: int, thresh: int = 235) -> bool:
    """True for pure white / light silver phone bezel & studio backdrop."""
    return r >= thresh and g >= thresh and b >= thresh and abs(r - g) < 18 and abs(g - b) < 18


def make_white_transparent(img: Image.Image, thresh: int = 235) -> Image.Image:
    """Flood-fill near-white from edges → alpha 0, so green bg shows through.

    Avoids punching holes in light UI pixels that are fully enclosed.
    Soft-feathers the cutout edge so no hard white rim remains.
    """
    img = img.convert("RGBA")
    w, h = img.size
    px = img.load()

    visited = bytearray(w * h)
    stack: list[tuple[int, int]] = []

    def push(x: int, y: int) -> None:
        if 0 <= x < w and 0 <= y < h and not visited[y * w + x]:
            r, g, b, a = px[x, y]
            if a > 0 and _is_near_white(r, g, b, thresh):
                visited[y * w + x] = 1
                stack.append((x, y))

    # Seed from all four edges
    for x in range(w):
        push(x, 0)
        push(x, h - 1)
    for y in range(h):
        push(0, y)
        push(w - 1, y)

    while stack:
        x, y = stack.pop()
        px[x, y] = (0, 0, 0, 0)
        push(x + 1, y)
        push(x - 1, y)
        push(x, y + 1)
        push(x, y - 1)

    # Soften cutout edge: slight alpha blur then restore fully-opaque interior
    alpha = img.getchannel("A")
    soft = alpha.filter(ImageFilter.GaussianBlur(1.2))
    # Keep fully opaque pixels that were never background
    solid = alpha.point(lambda v: 255 if v > 200 else 0)
    solid = solid.filter(ImageFilter.MaxFilter(3))
    # Combine: soft edge + hard interior
    blended = ImageChops.lighter(soft, solid)
    img.putalpha(blended)
    return img


def extract_screen_only(img: Image.Image) -> Image.Image:
    """Keep only the app screen: drop studio white + dark device bezel.

    Detects the near-black phone chassis via edge flood, then insets a
    rounded-rect mask to the display so no white/silver rim remains.
    """
    img = img.convert("RGBA")
    w, h = img.size
    px = img.load()

    # 1) Knock out pure studio white from edges
    img = make_white_transparent(img, thresh=240)
    bbox = img.getbbox()
    if not bbox:
        return img
    img = img.crop(bbox)
    w, h = img.size
    px = img.load()

    # 2) Find dark bezel thickness by sampling mid-edges (after white gone)
    def dark(r: int, g: int, b: int, a: int) -> bool:
        return a > 0 and r < 55 and g < 55 and b < 55

    def bezel_inset_x(x_start: int, step: int) -> int:
        y = h // 2
        x = x_start
        count = 0
        while 0 <= x < w and count < w // 4:
            r, g, b, a = px[x, y]
            if not dark(r, g, b, a):
                break
            count += 1
            x += step
        return count

    def bezel_inset_y(y_start: int, step: int) -> int:
        x = w // 2
        y = y_start
        count = 0
        while 0 <= y < h and count < h // 6:
            r, g, b, a = px[x, y]
            if not dark(r, g, b, a):
                break
            count += 1
            y += step
        return count

    left_in = bezel_inset_x(0, 1)
    right_in = bezel_inset_x(w - 1, -1)
    top_in = bezel_inset_y(0, 1)
    bot_in = bezel_inset_y(h - 1, -1)

    # Safety floors: iPhone mockups usually have thin side bezels
    left_in = max(left_in, int(w * 0.025))
    right_in = max(right_in, int(w * 0.025))
    top_in = max(top_in, int(h * 0.012))
    bot_in = max(bot_in, int(h * 0.012))

    # Nudge slightly inward so residual anti-aliased rim is gone
    pad = max(2, int(w * 0.008))
    l = left_in + pad
    t = top_in + pad
    r = w - right_in - pad
    b = h - bot_in - pad
    if r <= l + 20 or b <= t + 20:
        # fallback: modest uniform inset
        m = int(min(w, h) * 0.03)
        l, t, r, b = m, m, w - m, h - m

    screen = img.crop((l, t, r, b))
    sw, sh = screen.size

    # 3) Rounded-rect alpha mask (iPhone-like corners) + soft edge
    radius = max(28, int(min(sw, sh) * 0.09))
    mask = Image.new("L", (sw, sh), 0)
    md = ImageDraw.Draw(mask)
    md.rounded_rectangle((0, 0, sw - 1, sh - 1), radius=radius, fill=255)
    # Soft outer edge so it sits into the green bg without a hard rim
    mask = mask.filter(ImageFilter.GaussianBlur(1.4))

    out = Image.new("RGBA", (sw, sh), (0, 0, 0, 0))
    out.paste(screen, (0, 0))
    # Multiply existing alpha with rounded mask
    ra = out.getchannel("A")
    out.putalpha(ImageChops.multiply(ra, mask))
    return out


def prepare_phone(max_h: int, max_w: int) -> Image.Image:
    """Load phone screenshot, extract transparent screen, scale to fit."""
    if not PHONE_LOCAL.exists():
        if not PHONE_SRC.exists():
            raise SystemExit(f"Missing phone image: {PHONE_SRC}")
        shutil.copy2(PHONE_SRC, PHONE_LOCAL)

    phone = extract_screen_only(Image.open(PHONE_LOCAL))

    ratio = phone.width / phone.height
    ph = max_h
    pw = int(ph * ratio)
    if pw > max_w:
        pw = max_w
        ph = int(pw / ratio)
    return phone.resize((pw, ph), Image.Resampling.LANCZOS)


def drop_shadow(
    base: Image.Image,
    layer: Image.Image,
    xy: tuple[int, int],
    blur: int = 24,
    offset: tuple[int, int] = (0, 16),
) -> None:
    """Soft shadow from the phone alpha (no white box silhouette)."""
    x, y = xy
    # Build shadow from layer alpha only
    alpha = layer.getchannel("A")
    shadow_layer = Image.new("RGBA", layer.size, (30, 55, 35, 0))
    # Dimmer alpha for soft green-tinted shadow
    sh_alpha = alpha.point(lambda v: int(v * 0.28) if v > 0 else 0)
    shadow_layer.putalpha(sh_alpha)
    # Expand slightly then blur
    expanded = Image.new("RGBA", (layer.width + 40, layer.height + 40), (0, 0, 0, 0))
    expanded.alpha_composite(shadow_layer, (20 + offset[0], 20 + offset[1]))
    expanded = expanded.filter(ImageFilter.GaussianBlur(blur))
    base.alpha_composite(expanded, (x - 20, y - 20))
    base.alpha_composite(layer, (x, y))


def main() -> None:
    bg = make_background(W, H)
    draw = ImageDraw.Draw(bg)

    # —— Stars ——
    star_y = 78
    star_gap = 52
    total_stars_w = 4 * star_gap
    star_start = (W - total_stars_w) // 2
    for i in range(5):
        sx = star_start + i * star_gap
        draw_star(draw, sx, star_y, 18, 8, STAR)

    # —— Subtitle + enlarged main title (brand name removed) ——
    sub_font = load_font(FONT_REG, 36)
    title_font = load_font(FONT_BOLD, 72)

    sub = "完成小任务，就能喂养宠物长大"
    y = 130
    y = draw_centered_text(draw, sub, y, sub_font, SUBTLE, W)

    y += 22
    # Enlarged: was small tagline, now the hero line
    title = "亲子互动，宠物喂养"
    y = draw_centered_text(draw, title, y, title_font, TEXT, W)

    # —— Phone mockup (white border knocked out) ——
    header_bottom = y + 28
    footer_space = 100
    phone_max_h = H - header_bottom - footer_space
    phone_max_w = int(W * 0.80)
    phone = prepare_phone(phone_max_h, phone_max_w)
    px = (W - phone.width) // 2
    py = header_bottom + (phone_max_h - phone.height) // 2 - 10
    drop_shadow(bg, phone, (px, py))

    # —— Floating stickers (reference style: rotated chips) ——
    chips = [
        # text, color, center, angle
        ("持续成长", (120, 196, 110), (px + 40, py + 80), -14),
        ("亲子互动", (255, 168, 90), (px + phone.width - 30, py + 160), 12),
        ("习惯养成", (110, 170, 230), (px + 20, py + phone.height - 220), -10),
        ("全家一起养", (240, 130, 145), (px + phone.width - 10, py + phone.height - 280), 9),
    ]
    for text, color, center, ang in chips:
        chip = sticker_chip(text, color)
        paste_rotated(bg, chip, center, ang)

    # Soft sparkle dots
    for cx, cy, r, col in [
        (160, header_bottom + 40, 7, (255, 220, 80, 190)),
        (1080, header_bottom + 90, 6, (255, 180, 200, 170)),
        (200, H - 160, 8, (255, 210, 90, 180)),
        (1040, H - 180, 7, (180, 230, 140, 170)),
        (90, H // 2, 5, (255, 255, 255, 150)),
        (1160, H // 2 + 80, 5, (255, 255, 255, 150)),
    ]:
        spark = Image.new("RGBA", (r * 4, r * 4), (0, 0, 0, 0))
        sd = ImageDraw.Draw(spark)
        sd.ellipse((r, r, r * 3, r * 3), fill=col)
        spark = spark.filter(ImageFilter.GaussianBlur(2))
        bg.alpha_composite(spark, (cx - r * 2, cy - r * 2))

    # Footer CTA
    foot_font = load_font(FONT_BOLD, 30)
    foot = "拾星小宠内测中送永久会员"
    fb = draw.textbbox((0, 0), foot, font=foot_font)
    fw = fb[2] - fb[0]
    draw.text(((W - fw) // 2, H - 78), foot, font=foot_font, fill=(70, 110, 70))

    final = bg.convert("RGB")
    final.save(OUT_PNG, "PNG", optimize=True)
    final.save(OUT_JPG, "JPEG", quality=93, optimize=True)
    print(f"Saved {OUT_PNG} ({final.size[0]}x{final.size[1]})")
    print(f"Saved {OUT_JPG}")



if __name__ == "__main__":
    main()
