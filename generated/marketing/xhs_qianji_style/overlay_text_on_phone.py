#!/usr/bin/env python3
"""
把小红书文案叠到「真机框 + 实机界面」截图上。

推荐做法（比 AI 直接写字稳）：
  1. 准备一张干净的手机界面图（本脚本用 ref_phone_home.jpg）
  2. 新建 3:4 画布（小红书竖图 1080×1440）
  3. 用 Pillow 画背景 + 标题 + 卡片文案
  4. 把手机图缩放后贴上去

用法：
  python overlay_text_on_phone.py
"""

from __future__ import annotations

from pathlib import Path

from PIL import Image, ImageDraw, ImageFont, ImageFilter

ROOT = Path(__file__).resolve().parent
PHONE = ROOT / "ref_phone_home.jpg"

W, H = 1080, 1440
BG = (255, 248, 240)
INK = (45, 52, 58)
INK2 = (90, 98, 105)
MINT = (86, 184, 140)
MINT_SOFT = (214, 240, 226)
CORAL = (244, 140, 148)
ORANGE = (245, 166, 72)
ORANGE_SOFT = (255, 236, 210)
BLUE_SOFT = (222, 236, 250)
WHITE = (255, 255, 255)

FONT_REG = r"C:\Windows\Fonts\msyh.ttc"
FONT_BOLD = r"C:\Windows\Fonts\msyhbd.ttc"


def font(size: int, bold: bool = False) -> ImageFont.FreeTypeFont:
    path = FONT_BOLD if bold else FONT_REG
    try:
        return ImageFont.truetype(path, size, index=0)
    except OSError:
        return ImageFont.truetype(FONT_REG, size)


def soft_bg(img: Image.Image) -> None:
    ov = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(ov)
    d.ellipse((620, -180, 1180, 380), fill=(*MINT_SOFT, 180))
    d.ellipse((-200, -120, 420, 360), fill=(*ORANGE_SOFT, 160))
    d.ellipse((-180, 1100, 420, 1580), fill=(*BLUE_SOFT, 170))
    d.ellipse((700, 1120, 1280, 1600), fill=(255, 230, 232, 170))
    d.ellipse((900, 200, 940, 240), fill=(*ORANGE, 200))
    img.alpha_composite(ov)


def fit_phone(max_h: int, max_w: int) -> Image.Image:
    """缩放手机图，尽量塞进给定框。"""
    phone = Image.open(PHONE).convert("RGBA")
    # 若原图已是带边框的整机，直接等比缩放
    ratio = phone.width / phone.height
    h = max_h
    w = int(h * ratio)
    if w > max_w:
        w = max_w
        h = int(w / ratio)
    return phone.resize((w, h), Image.Resampling.LANCZOS)


def drop_shadow(base: Image.Image, layer: Image.Image, xy, blur=18, offset=(0, 14)):
    x, y = xy
    sh = Image.new("RGBA", base.size, (0, 0, 0, 0))
    sd = ImageDraw.Draw(sh)
    w, h = layer.size
    sd.rounded_rectangle(
        (x + offset[0] + 8, y + offset[1] + 8, x + w + offset[0] - 8, y + h + offset[1] - 8),
        radius=48,
        fill=(0, 0, 0, 50),
    )
    sh = sh.filter(ImageFilter.GaussianBlur(blur))
    base.alpha_composite(sh)
    base.paste(layer, (x, y), layer)


def layout_cover_top_text() -> Image.Image:
    """
    布局 A（封面最常用）：
    上方大标题 + 副文案，下方居中放手机图。
    文字不压在屏幕内容上，可读性最好。
    """
    img = Image.new("RGBA", (W, H), (*BG, 255))
    soft_bg(img)
    draw = ImageDraw.Draw(img)

    # 顶部标签
    tag = "亲子任务 · 宠物成长"
    ftag = font(26, True)
    bb = draw.textbbox((0, 0), tag, font=ftag)
    tw, th = bb[2] - bb[0], bb[3] - bb[1]
    draw.rounded_rectangle((48, 40, 48 + tw + 48, 40 + th + 22), radius=999, fill=WHITE)
    draw.ellipse((62, 40 + (th + 22) // 2 - 6, 74, 40 + (th + 22) // 2 + 6), fill=MINT)
    draw.text((84, 48), tag, font=ftag, fill=MINT)

    # 主标题（短、大、分行）— 任务 + 喂养双主线
    lines = [
        ("完成小任务", INK),
        ("就能喂养宠物长大", MINT),
    ]
    y = 100
    for text, color in lines:
        f = font(54, True)
        draw.text((48, y), text, font=f, fill=color)
        bb = draw.textbbox((0, 0), text, font=f)
        y += bb[3] - bb[1] + 8

    draw.text((48, y + 8), "习惯养成 + 宠物喂养，家庭一起养", font=font(28), fill=INK2)

    # 手机：下方居中
    phone = fit_phone(max_h=900, max_w=520)
    px = (W - phone.width) // 2
    py = H - phone.height - 36
    drop_shadow(img, phone, (px, py))

    # 页脚
    draw = ImageDraw.Draw(img)
    draw.text((48, H - 42), "拾星小宠", font=font(22), fill=INK2)
    return img.convert("RGB")


def layout_bottom_caption_card() -> Image.Image:
    """
    布局 B（内页常用）：
    手机几乎铺满，底部叠半透明/白卡片写卖点。
    适合「看界面 + 一句结论」。
    """
    img = Image.new("RGBA", (W, H), (*BG, 255))
    soft_bg(img)

    phone = fit_phone(max_h=1180, max_w=680)
    px = (W - phone.width) // 2
    py = 40
    drop_shadow(img, phone, (px, py), blur=16, offset=(0, 10))

    draw = ImageDraw.Draw(img)

    # 底部白卡片（盖住手机下沿一点，像钱迹截图推）
    card_top = H - 360
    draw.rounded_rectangle((40, card_top, W - 40, H - 36), radius=32, fill=WHITE)

    # 小标签
    draw.rounded_rectangle((64, card_top + 28, 220, card_top + 68), radius=999, fill=MINT_SOFT)
    draw.text((84, card_top + 36), "核心闭环", font=font(24, True), fill=MINT)

    draw.text((64, card_top + 90), "做任务 → 喂宠物 → 看着长大", font=font(32, True), fill=INK)
    draw.text((64, card_top + 150), "不是只打卡，也是真的在养宠物", font=font(26), fill=INK2)

    # 三个小胶囊
    chips = ["完成能喂", "喂了能长", "全家一起养"]
    cx = 64
    cy = card_top + 220
    for t in chips:
        f = font(22, True)
        bb = draw.textbbox((0, 0), t, font=f)
        tw, th = bb[2] - bb[0], bb[3] - bb[1]
        draw.rounded_rectangle((cx, cy, cx + tw + 28, cy + th + 16), radius=999, fill=MINT_SOFT)
        draw.text((cx + 14, cy + 6), t, font=f, fill=MINT)
        cx += tw + 40

    return img.convert("RGB")


def layout_side_text() -> Image.Image:
    """
    布局 C（功能说明页）：
    左侧文案卡片，右侧手机图。
    """
    img = Image.new("RGBA", (W, H), (*BG, 255))
    soft_bg(img)
    draw = ImageDraw.Draw(img)

    draw.rounded_rectangle((48, 48, 280, 92), radius=999, fill=WHITE)
    draw.ellipse((64, 62, 76, 74), fill=MINT)
    draw.text((88, 58), "为什么有效", font=font(24, True), fill=MINT)

    draw.text((48, 120), "做完能喂", font=font(52, True), fill=INK)
    draw.text((48, 190), "喂了还在长", font=font(34, True), fill=MINT)

    points = [
        ("愿意做任务", "因为做完能去喂"),
        ("愿意再喂养", "因为宠物在长大"),
        ("关系更柔软", "全家一起照顾"),
    ]
    y = 280
    for title, desc in points:
        draw.rounded_rectangle((48, y, 480, y + 120), radius=24, fill=WHITE)
        draw.ellipse((72, y + 45, 102, y + 75), fill=MINT)
        draw.text((120, y + 28), title, font=font(30, True), fill=INK)
        draw.text((120, y + 72), desc, font=font(24), fill=INK2)
        y += 140

    phone = fit_phone(max_h=980, max_w=480)
    px = W - phone.width - 28
    py = 160
    drop_shadow(img, phone, (px, py))

    draw = ImageDraw.Draw(img)
    draw.text((48, H - 48), "拾星小宠  |  家庭任务养成", font=font(22), fill=INK2)
    return img.convert("RGB")


def main() -> None:
    if not PHONE.exists():
        raise SystemExit(f"缺少手机底图: {PHONE}")

    demos = [
        ("demo_A_cover_top_text.png", layout_cover_top_text),
        ("demo_B_bottom_caption.png", layout_bottom_caption_card),
        ("demo_C_side_text.png", layout_side_text),
    ]
    for name, fn in demos:
        out = ROOT / name
        im = fn()
        im.save(out, "PNG", optimize=True)
        print(f"saved {out}")


if __name__ == "__main__":
    main()
