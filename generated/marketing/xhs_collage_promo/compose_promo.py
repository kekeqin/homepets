"""Compose a Xiaohongshu-style collage promo poster using real app screenshots."""

from __future__ import annotations

import math
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent
SHOTS = ROOT / "app_shots"
OUT = ROOT / "xhs_collage_promo.png"
OUT_JPG = ROOT / "xhs_collage_promo.jpg"
ICON = Path(__file__).resolve().parents[3] / "website" / "assets" / "app-icon.png"

# Xiaohongshu-friendly 3:4 portrait
W, H = 1242, 1660

BG_TOP = (214, 245, 200)
BG_MID = (232, 250, 220)
BG_BOT = (255, 255, 252)
LIME = (168, 230, 92)
LIME_DEEP = (120, 200, 70)
TEXT = (28, 28, 30)
SUBTLE = (90, 100, 90)

FONT_BOLD = r"C:\Windows\Fonts\msyhbd.ttc"
FONT_REG = r"C:\Windows\Fonts\msyh.ttc"
if not Path(FONT_BOLD).exists():
    FONT_BOLD = r"C:\Windows\Fonts\msyh.ttc"


def lerp(a: tuple[int, int, int], b: tuple[int, int, int], t: float) -> tuple[int, int, int]:
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))  # type: ignore[return-value]


def make_background(w: int, h: int) -> Image.Image:
    img = Image.new("RGB", (w, h), BG_BOT)
    px = img.load()
    for y in range(h):
        t = y / (h - 1)
        if t < 0.45:
            c = lerp(BG_TOP, BG_MID, t / 0.45)
        else:
            c = lerp(BG_MID, BG_BOT, (t - 0.45) / 0.55)
        for x in range(w):
            px[x, y] = c

    overlay = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(overlay)
    cx, cy = w // 2, int(h * 0.06)
    for i, (angle, length, width, alpha) in enumerate(
        [
            (-55, 900, 200, 70),
            (-30, 960, 220, 85),
            (-8, 1000, 240, 95),
            (12, 980, 220, 85),
            (38, 920, 200, 70),
            (58, 840, 170, 55),
        ]
    ):
        rad = math.radians(angle)
        x2 = cx + math.sin(rad) * length
        y2 = cy + math.cos(rad) * length
        perp = rad + math.pi / 2
        hw = width / 2
        pts = [
            (cx + math.cos(perp) * hw * 0.35, cy + math.sin(perp) * hw * 0.35),
            (cx - math.cos(perp) * hw * 0.35, cy - math.sin(perp) * hw * 0.35),
            (x2 - math.cos(perp) * hw, y2 - math.sin(perp) * hw),
            (x2 + math.cos(perp) * hw, y2 + math.sin(perp) * hw),
        ]
        color = LIME if i % 2 == 0 else LIME_DEEP
        d.polygon(pts, fill=(*color, alpha))

    overlay = overlay.filter(ImageFilter.GaussianBlur(28))
    return Image.alpha_composite(img.convert("RGBA"), overlay).convert("RGB")


def rounded_rect_mask(size: tuple[int, int], radius: int) -> Image.Image:
    mask = Image.new("L", size, 0)
    d = ImageDraw.Draw(mask)
    d.rounded_rectangle((0, 0, size[0] - 1, size[1] - 1), radius=radius, fill=255)
    return mask


def cover_crop(src: Image.Image, size: tuple[int, int], focus: str = "center") -> Image.Image:
    """Scale-cover crop. focus: center | top | upper | lower."""
    iw, ih = size
    photo = src.convert("RGB")
    sw, sh = photo.size
    scale = max(iw / sw, ih / sh)
    nw, nh = int(sw * scale + 0.5), int(sh * scale + 0.5)
    photo = photo.resize((nw, nh), Image.Resampling.LANCZOS)
    left = (nw - iw) // 2
    if focus == "top":
        top = 0
    elif focus == "upper":
        top = max(0, int((nh - ih) * 0.15))
    elif focus == "lower":
        top = max(0, nh - ih)
    else:
        top = (nh - ih) // 2
    # clamp
    top = min(max(0, top), max(0, nh - ih))
    left = min(max(0, left), max(0, nw - iw))
    return photo.crop((left, top, left + iw, top + ih))


def make_polaroid(
    src: Image.Image,
    size: tuple[int, int],
    radius: int = 36,
    border: int = 12,
    focus: str = "center",
) -> Image.Image:
    """White-bordered rounded frame with soft shadow."""
    iw, ih = size
    outer_w, outer_h = iw + border * 2, ih + border * 2 + 8
    photo = cover_crop(src, (iw, ih), focus=focus)

    frame = Image.new("RGBA", (outer_w, outer_h), (255, 255, 255, 255))
    mask = rounded_rect_mask((iw, ih), max(8, radius - 6))
    frame.paste(photo, (border, border), mask)

    outer_mask = rounded_rect_mask((outer_w, outer_h), radius)
    framed = Image.new("RGBA", (outer_w, outer_h), (0, 0, 0, 0))
    framed.paste(frame, (0, 0), outer_mask)

    shadow = Image.new("RGBA", (outer_w + 40, outer_h + 40), (0, 0, 0, 0))
    sd = ImageDraw.Draw(shadow)
    sd.rounded_rectangle(
        (12, 16, outer_w + 20, outer_h + 24),
        radius=radius + 4,
        fill=(40, 60, 40, 55),
    )
    shadow = shadow.filter(ImageFilter.GaussianBlur(12))
    canvas = Image.new("RGBA", shadow.size, (0, 0, 0, 0))
    canvas = Image.alpha_composite(canvas, shadow)
    canvas.paste(framed, (8, 6), framed)
    return canvas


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


def load_font(path: str, size: int) -> ImageFont.FreeTypeFont:
    try:
        return ImageFont.truetype(path, size=size, index=0)
    except OSError:
        return ImageFont.truetype(FONT_REG, size=size)


def draw_centered_text(
    draw: ImageDraw.ImageDraw,
    text: str,
    y: int,
    font: ImageFont.FreeTypeFont,
    fill: tuple[int, int, int],
    canvas_w: int,
) -> None:
    bbox = draw.textbbox((0, 0), text, font=font)
    tw = bbox[2] - bbox[0]
    x = (canvas_w - tw) // 2
    draw.text((x + 2, y + 3), text, font=font, fill=(0, 0, 0, 40))
    draw.text((x, y), text, font=font, fill=fill)


def main() -> None:
    # Real app screenshots only (full screens from emulator/device).
    tile_paths = [
        SHOTS / "home_with_pets_phone.png",  # 0 hero — home room with pets
        SHOTS / "login_full.png",            # 1 login
        SHOTS / "paywall_full.png",          # 2 membership paywall
        SHOTS / "settings_full.png",         # 3 settings
        SHOTS / "about_full.png",            # 4 about
        SHOTS / "home_guide_full.png",       # 5 family guide on home
        SHOTS / "home_pets_full.png",        # 6 home with cat
        SHOTS / "home_cat_full.png",         # 7 home cat peek
    ]
    for p in tile_paths:
        if not p.exists():
            raise SystemExit(f"Missing screenshot tile: {p}")

    tiles = [Image.open(p) for p in tile_paths]
    bg = make_background(W, H).convert("RGBA")

    # Portrait phone-like frames (w, h) — reads as app screenshots
    sizes = {
        "hero": (300, 540),
        "tall": (230, 410),
        "mid": (210, 370),
        "sm": (185, 320),
    }

    # Fan cluster of real app UI
    # (tile_index, size_key, center_xy, rotation, focus)
    layout = [
        (6, "sm", (170, 270), -13, "upper"),     # home + cat
        (1, "mid", (335, 200), -7, "upper"),     # login
        (0, "hero", (620, 355), -2, "center"),   # home pets hero
        (2, "mid", (920, 200), 8, "upper"),      # paywall
        (4, "sm", (1090, 290), 14, "center"),    # about
        (5, "tall", (245, 535), -9, "upper"),    # family guide
        (3, "mid", (990, 525), 7, "center"),     # settings
    ]

    for idx, size_key, center, angle, focus in layout:
        frame = make_polaroid(
            tiles[idx],
            sizes[size_key],
            radius=42 if size_key == "hero" else 34,
            border=11,
            focus=focus,
        )
        paste_rotated(bg, frame, center, angle)

    draw = ImageDraw.Draw(bg)

    def sticker_chip(
        text: str,
        fill: tuple[int, int, int],
        text_color: tuple[int, int, int] = (255, 255, 255),
    ) -> Image.Image:
        f = load_font(FONT_BOLD, 28)
        tmp = Image.new("RGBA", (1, 1))
        td = ImageDraw.Draw(tmp)
        bb = td.textbbox((0, 0), text, font=f)
        tw, th = bb[2] - bb[0], bb[3] - bb[1]
        pad_x, pad_y = 22, 12
        chip = Image.new("RGBA", (tw + pad_x * 2, th + pad_y * 2), (0, 0, 0, 0))
        cd = ImageDraw.Draw(chip)
        cd.rounded_rectangle((0, 0, chip.width - 1, chip.height - 1), radius=22, fill=(*fill, 235))
        cd.text((pad_x - bb[0], pad_y - bb[1]), text, font=f, fill=text_color)
        return chip

    stickers = [
        (sticker_chip("完成任务", (120, 196, 110)), (90, 130), -10),
        (sticker_chip("喂养成长", (255, 168, 90)), (1000, 110), 9),
        (sticker_chip("亲子打卡", (110, 170, 230)), (95, 700), -7),
        (sticker_chip("家庭一起养", (240, 120, 140)), (960, 690), 7),
    ]
    for layer, pos, ang in stickers:
        paste_rotated(bg, layer, (pos[0] + layer.width // 2, pos[1] + layer.height // 2), ang)

    for cx, cy, r, col in [
        (180, 740, 8, (255, 220, 80, 200)),
        (1060, 750, 7, (255, 180, 200, 180)),
        (620, 730, 10, (255, 210, 90, 210)),
        (90, 430, 6, (255, 255, 255, 160)),
        (1160, 450, 6, (255, 255, 255, 160)),
    ]:
        spark = Image.new("RGBA", (r * 4, r * 4), (0, 0, 0, 0))
        sd = ImageDraw.Draw(spark)
        sd.ellipse((r, r, r * 3, r * 3), fill=col)
        spark = spark.filter(ImageFilter.GaussianBlur(2))
        bg.alpha_composite(spark, (cx - r * 2, cy - r * 2))

    title_font = load_font(FONT_BOLD, 78)
    line1 = "还在每天催孩子？"
    line2 = "试试「宠物任务法」"
    y1 = 920
    draw_centered_text(draw, line1, y1, title_font, TEXT, W)
    y2 = y1 + 100
    draw_centered_text(draw, line2, y2, title_font, TEXT, W)

    sub_font = load_font(FONT_REG, 34)
    sub = "完成小任务 · 喂养小宠 · 习惯慢慢养成"
    bbox = draw.textbbox((0, 0), sub, font=sub_font)
    tw = bbox[2] - bbox[0]
    draw.text(((W - tw) // 2, y2 + 100), sub, font=sub_font, fill=SUBTLE)

    icon_size = 88
    brand_y = 1260
    if ICON.exists():
        icon = Image.open(ICON).convert("RGBA")
        icon = icon.resize((icon_size, icon_size), Image.Resampling.LANCZOS)
        imask = rounded_rect_mask((icon_size, icon_size), 20)
        icon_layer = Image.new("RGBA", (icon_size, icon_size), (0, 0, 0, 0))
        icon_layer.paste(icon, (0, 0), imask)
        plate = Image.new("RGBA", (icon_size + 8, icon_size + 8), (0, 0, 0, 0))
        pd = ImageDraw.Draw(plate)
        pd.rounded_rectangle((0, 0, icon_size + 7, icon_size + 7), radius=22, fill=(255, 255, 255, 255))
        name_font = load_font(FONT_BOLD, 44)
        name = "拾星小宠"
        nb = draw.textbbox((0, 0), name, font=name_font)
        nw = nb[2] - nb[0]
        gap = 18
        total = icon_size + 8 + gap + nw
        start_x = (W - total) // 2
        bg.alpha_composite(plate, (start_x, brand_y))
        bg.alpha_composite(icon_layer, (start_x + 4, brand_y + 4))
        draw.text((start_x + icon_size + 8 + gap, brand_y + 22), name, font=name_font, fill=TEXT)
    else:
        name_font = load_font(FONT_BOLD, 44)
        draw_centered_text(draw, "拾星小宠", brand_y + 20, name_font, TEXT, W)

    foot_font = load_font(FONT_REG, 26)
    foot = "亲子习惯养成  ·  家庭一起养"
    fb = draw.textbbox((0, 0), foot, font=foot_font)
    fw = fb[2] - fb[0]
    draw.text(((W - fw) // 2, 1420), foot, font=foot_font, fill=(140, 150, 140))

    final = bg.convert("RGB")
    final.save(OUT, "PNG", optimize=True)
    final.save(OUT_JPG, "JPEG", quality=92, optimize=True)
    print(f"Saved {OUT}")
    print(f"Saved {OUT_JPG}")


if __name__ == "__main__":
    main()
