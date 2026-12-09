"""Generate a side-by-side mockup: current home scene vs Finch-style layout.

Left: current home (scene objects as entry points, tasks hidden behind sticker).
Right: proposal (top status bar, scene + pets, always-visible task sheet).
"""

from __future__ import annotations

import os

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ASSETS = os.path.join(ROOT, "app", "assets")
IMG = os.path.join(ASSETS, "images")
FONT_PATH = os.path.join(ASSETS, "fonts", "TsangerShuYuanW03.ttf")
OUT_DIR = os.path.join(ROOT, "generated", "marketing")

PHONE_W = 780
PHONE_H = 1688
TEXT = (0x30, 0x25, 0x1D)
TEXT_SOFT = (0x7A, 0x5E, 0x48)
PAPER = (0xFF, 0xF4, 0xE0)
WOOD = (0x8A, 0x5A, 0x3B)
WOOD_LIGHT = (0xC9, 0x9A, 0x6B)
GREEN = (0x7F, 0xB0, 0x5A)

# Sprite rects from assets/images/ui/home/home_scene_layout.json (mobile profile).
SCENE_SPRITES = {
    "taskSticker": ("ui/home/home_task_sticker_add.webp", 0.2955, 0.177, 0.181, 0.09),
    "familyPhoto": ("ui/home/home_family_photo_frame.webp", 0.882, 0.3645, 0.124, 0.065),
    "paywall": ("ui/home/home_paywall.webp", 0.567, 0.1665, 0.138, 0.089),
    "shop": ("ui/home/home_shop.webp", 0.815, 0.17, 0.162, 0.104),
    "settings": ("ui/19.webp", 0.6795, 0.3365, 0.113, 0.043),
}

# Pet seats from home_pet_positions.json.
PETS = [
    ("pets/grow/cat/growing/sitting.webp", 0.315, 0.515, 0.20),
    ("pets/grow/dog/growing/sitting.webp", 0.76, 0.525, 0.17),
]


def load(rel: str) -> Image.Image:
    return Image.open(os.path.join(IMG, rel)).convert("RGBA")


def font(size: int) -> ImageFont.FreeTypeFont:
    return ImageFont.truetype(FONT_PATH, size)


def paste_fit(
    base: Image.Image, asset: Image.Image, cx: float, cy: float, w: float, h: float
) -> None:
    """Paste asset contained (aspect kept) in a box centered at (cx, cy)."""
    scale = min(w / asset.width, h / asset.height)
    rw, rh = max(1, int(asset.width * scale)), max(1, int(asset.height * scale))
    resized = asset.resize((rw, rh), Image.Resampling.LANCZOS)
    base.alpha_composite(resized, (int(cx - rw / 2), int(cy - rh / 2)))


def paste_box(base: Image.Image, asset: Image.Image, box: tuple[int, int, int, int]) -> None:
    x0, y0, x1, y1 = box
    resized = asset.resize((x1 - x0, y1 - y0), Image.Resampling.LANCZOS)
    base.alpha_composite(resized, (x0, y0))


def text_w(draw: ImageDraw.ImageDraw, s: str, f: ImageFont.FreeTypeFont) -> int:
    b = draw.textbbox((0, 0), s, font=f)
    return b[2] - b[0]


def draw_scene(include_sticker: bool) -> tuple[Image.Image, int, int]:
    """Draw background + scene sprites + pets. Returns (canvas, scene_top, scene_h)."""
    phone = Image.new("RGBA", (PHONE_W, PHONE_H), (0, 0, 0, 255))
    bg = Image.open(os.path.join(ASSETS, "scenes", "home.webp")).convert("RGBA")
    scale = max(PHONE_W / bg.width, PHONE_H / bg.height)
    sw, sh = int(bg.width * scale), int(bg.height * scale)
    top = (PHONE_H - sh) // 2
    phone.alpha_composite(bg.resize((sw, sh), Image.Resampling.LANCZOS), ((PHONE_W - sw) // 2, top))

    for key, (rel, cx, cy, w, h) in SCENE_SPRITES.items():
        if key == "taskSticker" and not include_sticker:
            continue
        paste_fit(phone, load(rel), cx * sw, top + cy * sh, w * sw, h * sh)

    for rel, cx, cy, wf in PETS:
        pet = load(rel)
        pw = wf * sw
        ph = pw * pet.height / pet.width
        # soft contact shadow
        shadow = Image.new("RGBA", (PHONE_W, PHONE_H), (0, 0, 0, 0))
        ImageDraw.Draw(shadow).ellipse(
            [cx * sw - pw * 0.36, top + cy * sh + ph * 0.42, cx * sw + pw * 0.36, top + cy * sh + ph * 0.52],
            fill=(60, 30, 10, 60),
        )
        phone.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(6)))
        paste_fit(phone, pet, cx * sw, top + cy * sh, pw, ph)
    return phone, top, sh


WALL_TOP = (0xFC, 0xEB, 0xD2)
WALL_BOTTOM = (0xF7, 0xDA, 0xB8)
FLOOR = (0xE9, 0xC2, 0x96)
RUG = (0xF3, 0xA8, 0x8E)


def draw_simple_scene() -> Image.Image:
    """Minimal Finch-style room: gradient wall, one window, floor band, rug, pets."""
    phone = Image.new("RGBA", (PHONE_W, PHONE_H), (*WALL_TOP, 255))
    d = ImageDraw.Draw(phone)
    floor_y = 860
    for y in range(floor_y):
        t = y / floor_y
        c = tuple(int(WALL_TOP[i] + (WALL_BOTTOM[i] - WALL_TOP[i]) * t) for i in range(3))
        d.line([(0, y), (PHONE_W, y)], fill=c)
    d.rectangle([0, floor_y, PHONE_W, PHONE_H], fill=FLOOR)
    d.line([(0, floor_y), (PHONE_W, floor_y)], fill=(0xD9, 0xAE, 0x82), width=4)

    # single arched window with soft sky
    wx0, wy0, wx1, wy1 = 250, 230, 530, 540
    d.rounded_rectangle([wx0 - 14, wy0 - 14, wx1 + 14, wy1 + 14], radius=150, fill=(0xFF, 0xF8, 0xEC))
    sky = Image.new("RGBA", (wx1 - wx0, wy1 - wy0))
    sd = ImageDraw.Draw(sky)
    for y in range(wy1 - wy0):
        t = y / (wy1 - wy0)
        sd.line([(0, y), (wx1 - wx0, y)], fill=(int(0xB9 + 0x3C * t), int(0xE0 + 0x10 * t), int(0xF4 - 0x10 * t), 255))
    sd.ellipse([40, 80, 140, 120], fill=(255, 255, 255, 230))
    sd.ellipse([150, 150, 250, 185], fill=(255, 255, 255, 200))
    mask = Image.new("L", sky.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, sky.width - 1, sky.height - 1], radius=136, fill=255)
    phone.paste(sky, (wx0, wy0), mask)
    d.line([((wx0 + wx1) // 2, wy0 + 20), ((wx0 + wx1) // 2, wy1)], fill=(0xFF, 0xF8, 0xEC), width=10)
    d.line([(wx0, wy0 + 200), (wx1, wy0 + 200)], fill=(0xFF, 0xF8, 0xEC), width=10)

    # one small plant on the floor line, left
    d.rounded_rectangle([70, floor_y - 70, 140, floor_y + 10], radius=12, fill=(0xD8, 0x8A, 0x5E))
    for dx, dy in [(-30, -150), (0, -180), (30, -150), (-12, -120), (16, -118)]:
        d.ellipse([105 + dx - 26, floor_y + dy - 14, 105 + dx + 26, floor_y + dy + 40], fill=(0x8B, 0xBF, 0x6A))

    # round rug centered under pets
    d.ellipse([140, 880, PHONE_W - 140, 1000], fill=RUG)
    d.ellipse([170, 895, PHONE_W - 170, 985], outline=(0xFF, 0xE4, 0xD6), width=4)

    pets = [("pets/grow/cat/growing/sitting.webp", 300, 845, 220),
            ("pets/grow/dog/growing/sitting.webp", 490, 855, 200)]
    for rel, cx, bottom, pw in pets:
        pet = load(rel)
        ph = pw * pet.height / pet.width
        sh = Image.new("RGBA", phone.size, (0, 0, 0, 0))
        ImageDraw.Draw(sh).ellipse([cx - pw * 0.34, bottom + 70, cx + pw * 0.34, bottom + 100], fill=(120, 60, 30, 70))
        phone.alpha_composite(sh.filter(ImageFilter.GaussianBlur(6)))
        paste_fit(phone, pet, cx, bottom + 90 - ph / 2, pw, ph)
    return phone


def round_icon_button(phone: Image.Image, cx: int, cy: int, rel: str, label: str) -> None:
    d = ImageDraw.Draw(phone)
    r = 42
    d.ellipse([cx - r, cy - r + 4, cx + r, cy + r + 4], fill=(0xD9, 0xAE, 0x82))
    d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=(0xFF, 0xF8, 0xEC), outline=WOOD_LIGHT, width=3)
    paste_fit(phone, load(rel), cx, cy, 60, 60)
    f = font(20)
    d = ImageDraw.Draw(phone)
    d.text((cx - text_w(d, label, f) // 2, cy + r + 8), label, font=f, fill=TEXT_SOFT)


def speech_bubble(phone: Image.Image, anchor: tuple[int, int], msg: str) -> None:
    d = ImageDraw.Draw(phone)
    f = font(24)
    tw = text_w(d, msg, f)
    ax, ay = anchor
    x0, y1 = ax - 40, ay
    x1, y0 = x0 + tw + 40, ay - 64
    layer = Image.new("RGBA", phone.size, (0, 0, 0, 0))
    ld = ImageDraw.Draw(layer)
    ld.rounded_rectangle([x0 + 3, y0 + 5, x1 + 3, y1 + 5], radius=26, fill=(60, 30, 10, 50))
    ld.rounded_rectangle([x0, y0, x1, y1], radius=26, fill=(255, 252, 244, 255), outline=WOOD, width=3)
    ld.polygon([(ax - 6, y1 - 2), (ax + 18, y1 - 2), (ax + 2, y1 + 22)], fill=(255, 252, 244, 255))
    ld.line([(ax - 6, y1), (ax + 2, y1 + 22), (ax + 18, y1)], fill=WOOD, width=3)
    phone.alpha_composite(layer)
    d = ImageDraw.Draw(phone)
    d.text((x0 + 20, y0 + 16), msg, font=f, fill=TEXT)


def callout(phone: Image.Image, xy: tuple[int, int], label: str) -> None:
    """Red annotation tag (mockup only, not product UI)."""
    d = ImageDraw.Draw(phone)
    f = font(20)
    x, y = xy
    tw = text_w(d, label, f)
    d.rounded_rectangle([x, y, x + tw + 24, y + 36], radius=18, fill=(214, 64, 52, 235))
    d.text((x + 12, y + 6), label, font=f, fill=(255, 255, 255))


def build_current() -> Image.Image:
    phone, _, _ = draw_scene(include_sticker=True)
    callout(phone, (60, 210), "① 任务藏在贴纸里，需点开")
    callout(phone, (420, 330), "② 商店 / 会员 / 设置都是物件")
    callout(phone, (470, 680), "③ 无进度、无连续打卡")
    return phone


def build_status_bar(phone: Image.Image) -> None:
    d = ImageDraw.Draw(phone)
    bar_y0, bar_y1 = 70, 160
    layer = Image.new("RGBA", phone.size, (0, 0, 0, 0))
    ld = ImageDraw.Draw(layer)
    ld.rounded_rectangle([24, bar_y0 + 4, PHONE_W - 24, bar_y1 + 6], radius=45, fill=(60, 30, 10, 60))
    ld.rounded_rectangle([24, bar_y0, PHONE_W - 24, bar_y1], radius=45, fill=(*PAPER, 240), outline=WOOD, width=3)
    phone.alpha_composite(layer.filter(ImageFilter.GaussianBlur(0.6)))

    # member switcher: two kids + "全家"
    avatars = [("ui/family/8.webp", "哥哥", True), ("ui/family/11.webp", "妹妹", False)]
    x = 44
    cy = (bar_y0 + bar_y1) // 2
    for rel, _, selected in avatars:
        r = 32
        if selected:
            d.ellipse([x - 5, cy - r - 5, x + 2 * r + 5, cy + r + 5], fill=(255, 200, 70))
        d.ellipse([x, cy - r, x + 2 * r, cy + r], fill=(255, 250, 238), outline=WOOD, width=3)
        av = load(rel)
        mask = Image.new("L", (2 * r - 6, 2 * r - 6), 0)
        ImageDraw.Draw(mask).ellipse([0, 0, 2 * r - 7, 2 * r - 7], fill=255)
        av = av.resize((2 * r - 6, 2 * r - 6), Image.Resampling.LANCZOS)
        clipped = Image.new("RGBA", av.size, (0, 0, 0, 0))
        clipped.paste(av, (0, 0), mask)
        phone.alpha_composite(clipped, (x + 3, cy - r + 3))
        x += 2 * r + 18
    d = ImageDraw.Draw(phone)
    d.text((x - 4, cy - 15), "哥哥的今天", font=font(26), fill=TEXT)

    # streak pill
    f = font(24)
    streak = "连续 7 天"
    sx = 440
    d.rounded_rectangle([sx, cy - 24, sx + 150, cy + 24], radius=24, fill=(255, 226, 190), outline=WOOD_LIGHT, width=2)
    # tiny flame
    d.polygon([(sx + 22, cy + 13), (sx + 14, cy), (sx + 24, cy - 16), (sx + 28, cy - 4), (sx + 36, cy - 10), (sx + 36, cy + 13)], fill=(238, 110, 60))
    d.text((sx + 44, cy - 14), streak, font=f, fill=TEXT)

    # star balance pill
    tx = 606
    d.rounded_rectangle([tx, cy - 24, tx + 130, cy + 24], radius=24, fill=(255, 238, 180), outline=WOOD_LIGHT, width=2)
    paste_fit(phone, load("ui/task/13.webp"), tx + 28, cy, 34, 34)
    d.text((tx + 52, cy - 14), "128", font=f, fill=TEXT)


def build_task_sheet(phone: Image.Image, sheet_top: int) -> None:
    layer = Image.new("RGBA", phone.size, (0, 0, 0, 0))
    ld = ImageDraw.Draw(layer)
    ld.rounded_rectangle([0, sheet_top - 10, PHONE_W, PHONE_H + 60], radius=48, fill=(60, 30, 10, 90))
    phone.alpha_composite(layer.filter(ImageFilter.GaussianBlur(14)))
    d = ImageDraw.Draw(phone)
    d.rounded_rectangle([0, sheet_top, PHONE_W, PHONE_H + 60], radius=48, fill=PAPER, outline=WOOD, width=4)
    # drag handle
    d.rounded_rectangle([PHONE_W // 2 - 44, sheet_top + 16, PHONE_W // 2 + 44, sheet_top + 26], radius=5, fill=WOOD_LIGHT)

    # header + progress
    hy = sheet_top + 44
    d.text((40, hy), "今日任务", font=font(34), fill=TEXT)
    d.text((196, hy + 8), "3 / 5", font=font(26), fill=TEXT_SOFT)
    add_btn = load("ui/task/10.webp")
    paste_fit(phone, add_btn, PHONE_W - 40 - 95, hy + 20, 190, 58)
    py = hy + 62
    d.rounded_rectangle([40, py, PHONE_W - 40, py + 22], radius=11, fill=(238, 222, 196), outline=WOOD_LIGHT, width=2)
    d.rounded_rectangle([42, py + 2, 42 + int((PHONE_W - 84) * 0.6), py + 20], radius=10, fill=GREEN)
    d.text((40, py + 32), "再完成 2 个，小橘就能升级啦", font=font(20), fill=TEXT_SOFT)

    rows = [
        ("ui/task/4.webp", "刷牙洗脸", 5, True),
        ("ui/task/3.webp", "读绘本 20 分钟", 10, False),
        ("ui/task/5.webp", "收拾玩具", 5, False),
        ("ui/task/6.webp", "跳绳 100 下", 8, False),
    ]
    checkbox = load("ui/task/9.webp")
    star = load("ui/task/13.webp")
    ry = py + 80
    row_h = 104
    for rel, title, reward, done in rows:
        if ry > PHONE_H:
            break
        paste_box(phone, load(rel), (32, ry, PHONE_W - 32, ry + row_h))
        cb_cx, cb_cy = 90, ry + row_h // 2
        paste_fit(phone, checkbox, cb_cx, cb_cy, 58, 58)
        d = ImageDraw.Draw(phone)
        if done:
            d.line([(cb_cx - 14, cb_cy), (cb_cx - 3, cb_cy + 12), (cb_cx + 17, cb_cy - 14)], fill=GREEN, width=8, joint="curve")
        f = font(30)
        color = TEXT_SOFT if done else TEXT
        d.text((140, cb_cy - 19), title, font=f, fill=color)
        if done:
            tw = text_w(d, title, f)
            d.line([(138, cb_cy + 2), (142 + tw, cb_cy + 2)], fill=TEXT_SOFT, width=3)
        paste_fit(phone, star, PHONE_W - 130, cb_cy, 40, 40)
        d.text((PHONE_W - 104, cb_cy - 16), f"+{reward}", font=font(28), fill=color)
        ry += row_h + 10

    # fade bottom to hint scroll / pull-up
    fade = Image.new("RGBA", (PHONE_W, 90), (0, 0, 0, 0))
    fd = ImageDraw.Draw(fade)
    for i in range(90):
        fd.line([(4, i), (PHONE_W - 4, i)], fill=(*PAPER, int(255 * i / 90)))
    phone.alpha_composite(fade, (0, PHONE_H - 90))


def build_proposal() -> Image.Image:
    phone = draw_simple_scene()
    build_status_bar(phone)
    round_icon_button(phone, PHONE_W - 70, 230, "ui/home/home_shop.webp", "商店")
    round_icon_button(phone, PHONE_W - 70, 360, "ui/19.webp", "设置")
    speech_bubble(phone, (270, 630), "今天还有 2 个任务哦~")
    sheet_top = int(PHONE_H * 0.62)
    build_task_sheet(phone, sheet_top)
    return phone


def compose(left: Image.Image, right: Image.Image) -> Image.Image:
    pad, head = 60, 140
    scale = 0.75
    lw, lh = int(PHONE_W * scale), int(PHONE_H * scale)
    W = pad * 3 + lw * 2
    H = head + lh + pad
    canvas = Image.new("RGBA", (W, H), (0xF6, 0xEE, 0xE3, 255))
    d = ImageDraw.Draw(canvas)
    for i, (img, title) in enumerate([(left, "现在 · 场景物件入口"), (right, "方案 · 借鉴 Finch 布局")]):
        x = pad + i * (lw + pad)
        frame = img.resize((lw, lh), Image.Resampling.LANCZOS)
        mask = Image.new("L", (lw, lh), 0)
        ImageDraw.Draw(mask).rounded_rectangle([0, 0, lw - 1, lh - 1], radius=48, fill=255)
        sh = Image.new("RGBA", (lw + 60, lh + 60), (0, 0, 0, 0))
        ImageDraw.Draw(sh).rounded_rectangle([30, 38, lw + 30, lh + 38], radius=48, fill=(60, 35, 20, 80))
        canvas.alpha_composite(sh.filter(ImageFilter.GaussianBlur(18)), (x - 30, head - 30))
        rounded = Image.new("RGBA", (lw, lh), (0, 0, 0, 0))
        rounded.paste(frame, (0, 0), mask)
        canvas.alpha_composite(rounded, (x, head))
        f = font(40)
        d.text((x + (lw - text_w(d, title, f)) // 2, 50), title, font=f, fill=TEXT)
    return canvas


def main() -> None:
    os.makedirs(OUT_DIR, exist_ok=True)
    current = build_current()
    proposal = build_proposal()
    proposal.convert("RGB").save(os.path.join(OUT_DIR, "home_finch_layout_proposal.png"), optimize=True)
    out = os.path.join(OUT_DIR, "home_finch_layout_compare.png")
    compose(current, proposal).convert("RGB").save(out, optimize=True)
    print(f"saved {out}")


if __name__ == "__main__":
    main()
