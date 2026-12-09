#!/usr/bin/env python3
"""Generate 钱迹-style product promo slides for 拾星小宠 (Xiaohongshu 3:4)."""

from __future__ import annotations

from pathlib import Path

from PIL import Image, ImageDraw, ImageFont, ImageFilter

ROOT = Path(__file__).resolve().parent
ASSETS = Path(r"F:\homepets\website\assets")
APP_ICON = ASSETS / "app-icon.png"
MASCOT = ASSETS / "mascot-cat.png"
LOGIN_SHOT = Path(r"F:\homepets\run\homepets_running_20260609.png")
HOME_SHOT = Path(r"F:\homepets\app\tmp\p3.png")

W, H = 1080, 1440  # 3:4
BG = (255, 248, 240)  # #FFF8F0
INK = (45, 52, 58)
INK2 = (90, 98, 105)
MINT = (86, 184, 140)
MINT_SOFT = (214, 240, 226)
CORAL = (244, 140, 148)
CORAL_SOFT = (255, 230, 232)
ORANGE = (245, 166, 72)
ORANGE_SOFT = (255, 236, 210)
BLUE = (110, 168, 220)
BLUE_SOFT = (222, 236, 250)
WHITE = (255, 255, 255)
CARD = (255, 255, 255)

FONT_REG = r"C:\Windows\Fonts\msyh.ttc"
FONT_BOLD = r"C:\Windows\Fonts\msyhbd.ttc"


def font(size: int, bold: bool = False) -> ImageFont.FreeTypeFont:
    path = FONT_BOLD if bold else FONT_REG
    try:
        return ImageFont.truetype(path, size, index=0)
    except OSError:
        return ImageFont.truetype(FONT_REG, size)


def rounded_rect(draw: ImageDraw.ImageDraw, box, radius: int, fill, outline=None, width=1):
    draw.rounded_rectangle(box, radius=radius, fill=fill, outline=outline, width=width)


def blob_bg(img: Image.Image) -> None:
    """Soft pastel corner blobs like brand deck."""
    overlay = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(overlay)
    # top-right mint
    d.ellipse((620, -180, 1180, 380), fill=(*MINT_SOFT, 180))
    # top-left peach
    d.ellipse((-200, -120, 420, 360), fill=(*ORANGE_SOFT, 160))
    # bottom-left blue
    d.ellipse((-180, 1100, 420, 1580), fill=(*BLUE_SOFT, 170))
    # bottom-right pink
    d.ellipse((700, 1120, 1280, 1600), fill=(*CORAL_SOFT, 170))
    # small dots
    d.ellipse((900, 220, 940, 260), fill=(*ORANGE, 200))
    d.ellipse((120, 1180, 160, 1220), fill=(*BLUE, 180))
    d.ellipse((980, 980, 1010, 1010), fill=(*MINT, 160))
    img.alpha_composite(overlay)


def pill(draw, xy, text, bg, fg, f, pad_x=22, pad_y=10):
    x, y = xy
    bbox = draw.textbbox((0, 0), text, font=f)
    tw, th = bbox[2] - bbox[0], bbox[3] - bbox[1]
    box = (x, y, x + tw + pad_x * 2, y + th + pad_y * 2)
    rounded_rect(draw, box, radius=999, fill=bg)
    # green dot
    cy = y + (th + pad_y * 2) // 2
    draw.ellipse((x + 14, cy - 6, x + 26, cy + 6), fill=MINT)
    draw.text((x + pad_x + 10, y + pad_y - 1), text, font=f, fill=fg)
    return box


def footer(draw, page: str, brand_alpha_ink=INK2):
    f = font(24)
    draw.text((48, H - 58), "拾星小宠  |  家庭任务养成", font=f, fill=brand_alpha_ink)
    draw.text((W - 48, H - 58), page, font=f, fill=brand_alpha_ink, anchor="ra")


def draw_title_block(draw, lines, y, sizes=None, colors=None, bold=True, gap=12):
    """Draw multi-line title; each line can have own size/color."""
    if sizes is None:
        sizes = [72] * len(lines)
    if colors is None:
        colors = [INK] * len(lines)
    cy = y
    for line, sz, col in zip(lines, sizes, colors):
        f = font(sz, bold=bold)
        draw.text((56, cy), line, font=f, fill=col)
        bbox = draw.textbbox((0, 0), line, font=f)
        cy += (bbox[3] - bbox[1]) + gap
    return cy


def load_icon_round(size: int = 160) -> Image.Image:
    icon = Image.open(APP_ICON).convert("RGBA")
    icon = icon.resize((size, size), Image.Resampling.LANCZOS)
    # round corners
    mask = Image.new("L", (size, size), 0)
    md = ImageDraw.Draw(mask)
    md.rounded_rectangle((0, 0, size, size), radius=size // 5, fill=255)
    out = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    out.paste(icon, (0, 0), mask)
    return out


def phone_frame(shot_path: Path, max_h: int = 720, max_w: int = 380) -> Image.Image:
    shot = Image.open(shot_path).convert("RGBA")
    # crop top status if needed - keep full
    ratio = shot.width / shot.height
    h = max_h
    w = int(h * ratio)
    if w > max_w:
        w = max_w
        h = int(w / ratio)
    shot = shot.resize((w, h), Image.Resampling.LANCZOS)
    # phone bezel
    pad = 14
    r = 36
    frame = Image.new("RGBA", (w + pad * 2, h + pad * 2), (0, 0, 0, 0))
    fd = ImageDraw.Draw(frame)
    fd.rounded_rectangle((0, 0, w + pad * 2 - 1, h + pad * 2 - 1), radius=r, fill=(40, 44, 48, 255))
    # screen
    mask = Image.new("L", (w, h), 0)
    md = ImageDraw.Draw(mask)
    md.rounded_rectangle((0, 0, w - 1, h - 1), radius=r - 8, fill=255)
    screen = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    screen.paste(shot, (0, 0), mask)
    frame.paste(screen, (pad, pad), screen)
    return frame


def shadow_card(base: Image.Image, card: Image.Image, xy, blur=12, offset=(0, 8)):
    x, y = xy
    shadow = Image.new("RGBA", base.size, (0, 0, 0, 0))
    sd = ImageDraw.Draw(shadow)
    w, h = card.size
    sd.rounded_rectangle(
        (x + offset[0], y + offset[1], x + w + offset[0], y + h + offset[1]),
        radius=28,
        fill=(0, 0, 0, 40),
    )
    shadow = shadow.filter(ImageFilter.GaussianBlur(blur))
    base.alpha_composite(shadow)
    base.paste(card, (x, y), card)


# ─── Slides ───────────────────────────────────────────────────────────

def slide_01_cover() -> Image.Image:
    img = Image.new("RGBA", (W, H), (*BG, 255))
    blob_bg(img)
    draw = ImageDraw.Draw(img)

    pill(draw, (56, 56), "任务喂养 · 宠物成长", WHITE, MINT, font(26, True))

    y = draw_title_block(
        draw,
        ["完成小任务", "就能喂养宠物长大"],
        y=130,
        sizes=[68, 58],
        colors=[INK, MINT],
        gap=10,
    )

    draw.text((56, y + 20), "习惯养成 + 宠物喂养，家庭一起养", font=font(30), fill=INK2)

    # product card
    card_w, card_h = 968, 520
    card = Image.new("RGBA", (card_w, card_h), (0, 0, 0, 0))
    cd = ImageDraw.Draw(card)
    rounded_rect(cd, (0, 0, card_w - 1, card_h - 1), 36, WHITE)

    icon = load_icon_round(148)
    card.paste(icon, (56, 56), icon)

    cd.text((230, 72), "拾星小宠", font=font(48, True), fill=INK)
    cd.text((230, 140), "做完能喂 · 喂了能长 · 全家一起养", font=font(26), fill=INK2)

    # three chips
    chips = [
        ("完成小任务", MINT_SOFT, MINT),
        ("喂食加餐", ORANGE_SOFT, ORANGE),
        ("看着长大", BLUE_SOFT, BLUE),
    ]
    cx, cy = 56, 250
    for text, bg, fg in chips:
        f = font(28, True)
        bb = cd.textbbox((0, 0), text, font=f)
        tw, th = bb[2] - bb[0], bb[3] - bb[1]
        rounded_rect(cd, (cx, cy, cx + tw + 40, cy + th + 24), 999, bg)
        cd.text((cx + 20, cy + 10), text, font=f, fill=fg)
        cx += tw + 56
        if cx > 700:
            cx = 56
            cy += th + 40

    # mascot
    if MASCOT.exists():
        cat = Image.open(MASCOT).convert("RGBA")
        cat = cat.resize((220, 160), Image.Resampling.LANCZOS)
        card.paste(cat, (card_w - 260, card_h - 190), cat)

    shadow_card(img, card, (56, 620))
    draw = ImageDraw.Draw(img)
    footer(draw, "01/07")
    return img.convert("RGB")


def slide_02_positioning() -> Image.Image:
    img = Image.new("RGBA", (W, H), (*BG, 255))
    blob_bg(img)
    draw = ImageDraw.Draw(img)

    pill(draw, (56, 56), "产品定位", WHITE, MINT, font(26, True))
    draw_title_block(
        draw,
        ["两件事", "绑在一起"],
        y=130,
        sizes=[72, 72],
        colors=[INK, MINT],
    )
    draw.text((56, 320), "家庭小任务 + 宠物喂养成长", font=font(30), fill=INK2)
    draw.text((56, 368), "不是只打卡，也不是只养宠物——是一起转", font=font(28), fill=INK2)

    # three feature rows
    rows = [
        ("01", "做任务", "收玩具、刷牙、阅读……先从一个小目标开始", MINT),
        ("02", "去喂养", "完成后给小宠物加餐、喂食，马上有反馈", ORANGE),
        ("03", "看成长", "宠物长大升级，全家一起照顾、一起开心", BLUE),
    ]
    y = 460
    for num, title, desc, accent in rows:
        rounded_rect(draw, (56, y, W - 56, y + 150), 28, WHITE)
        # num circle
        draw.ellipse((80, y + 40, 150, y + 110), fill=accent)
        tb = draw.textbbox((0, 0), num, font=font(28, True))
        tw = tb[2] - tb[0]
        draw.text((115 - tw // 2, y + 58), num, font=font(28, True), fill=WHITE)
        draw.text((180, y + 38), title, font=font(36, True), fill=INK)
        draw.text((180, y + 90), desc, font=font(26), fill=INK2)
        y += 170

    footer(draw, "02/07")
    return img.convert("RGB")


def slide_03_philosophy() -> Image.Image:
    """对标钱迹「三无」——产品哲学页。"""
    img = Image.new("RGBA", (W, H), (*BG, 255))
    blob_bg(img)
    draw = ImageDraw.Draw(img)

    pill(draw, (56, 56), "产品闭环", WHITE, MINT, font(26, True))
    draw_title_block(
        draw,
        ["任务喂养", "双循环"],
        y=130,
        sizes=[68, 68],
        colors=[INK, ORANGE],
    )
    draw.text((56, 320), "做完能喂 · 喂了能长 · 全家一起养", font=font(28), fill=INK2)

    items = [
        ("做完能喂", "任务完成不是终点，而是去喂小宠物的起点", CORAL_SOFT, CORAL),
        ("喂了能长", "加餐、喂食之后，成长升级看得见", MINT_SOFT, MINT),
        ("全家一起养", "协作照顾，而不是大人单向催促", ORANGE_SOFT, ORANGE),
    ]
    y = 400
    for title, desc, bg, accent in items:
        rounded_rect(draw, (56, y, W - 56, y + 180), 28, WHITE)
        # left accent bar card
        rounded_rect(draw, (56, y, 72, y + 180), 28, accent)
        rounded_rect(draw, (68, y, W - 56, y + 180), 28, WHITE)
        # tag
        f = font(24, True)
        bb = draw.textbbox((0, 0), title, font=f)
        tw, th = bb[2] - bb[0], bb[3] - bb[1]
        rounded_rect(draw, (100, y + 28, 100 + tw + 36, y + 28 + th + 18), 999, bg)
        draw.text((118, y + 34), title, font=f, fill=accent)
        draw.text((100, y + 100), desc, font=font(30), fill=INK)
        y += 200

    footer(draw, "03/07")
    return img.convert("RGB")


def slide_04_how() -> Image.Image:
    img = Image.new("RGBA", (W, H), (*BG, 255))
    blob_bg(img)
    draw = ImageDraw.Draw(img)

    pill(draw, (56, 56), "上手 4 步闭环", WHITE, MINT, font(26, True))
    draw_title_block(
        draw,
        ["怎么用？", "任务连着喂养，喂养连着成长"],
        y=120,
        sizes=[64, 30],
        colors=[INK, INK2],
        bold=True,
        gap=14,
    )

    steps = [
        ("1", "设一个小任务", "例如：收玩具 10 分钟", MINT),
        ("2", "孩子完成打卡", "标准清楚，做到就算完成", ORANGE),
        ("3", "给小宠物喂食", "加餐 / 喂食，马上有反馈", BLUE),
        ("4", "看着它长大", "成长、升级，成就看得见", CORAL),
    ]
    y = 300
    for num, title, desc, accent in steps:
        if num != "1":
            draw.rectangle((118, y - 18, 126, y + 4), fill=MINT_SOFT)
        rounded_rect(draw, (56, y, W - 56, y + 140), 24, WHITE)
        draw.ellipse((80, y + 35, 150, y + 105), fill=accent)
        fnum = font(36, True)
        bb = draw.textbbox((0, 0), num, font=fnum)
        tw = bb[2] - bb[0]
        draw.text((115 - tw // 2, y + 52), num, font=fnum, fill=WHITE)
        draw.text((180, y + 32), title, font=font(34, True), fill=INK)
        draw.text((180, y + 82), desc, font=font(26), fill=INK2)
        y += 160

    footer(draw, "04/07")
    return img.convert("RGB")


def slide_05_scenes() -> Image.Image:
    img = Image.new("RGBA", (W, H), (*BG, 255))
    blob_bg(img)
    draw = ImageDraw.Draw(img)

    pill(draw, (56, 56), "任务 & 喂养", WHITE, MINT, font(26, True))
    draw_title_block(
        draw,
        ["左边做小事", "右边去喂养"],
        y=130,
        sizes=[60, 60],
        colors=[INK, ORANGE],
    )
    draw.text((56, 300), "每天 1～2 个任务，完成后立刻喂一次", font=font(28), fill=INK2)

    scenes = [
        ("任", "收玩具 10 分钟", "做完就能去喂宠物", MINT),
        ("喂", "给小宠加餐", "任务完成后的奖励动作", ORANGE),
        ("任", "自己刷牙 / 阅读", "日常习惯也能换喂养", BLUE),
        ("喂", "看宠物长大", "升级画面，成就看得见", CORAL),
        ("任", "放书包 / 碗筷", "小参与，大坚持", MINT),
        ("养", "全家一起照顾", "不是单向催，是一起养", ORANGE),
    ]
    # 2-col grid
    card_w = 460
    card_h = 160
    start_y = 390
    for i, (num, title, desc, accent) in enumerate(scenes):
        col = i % 2
        row = i // 2
        x = 56 + col * (card_w + 28)
        y = start_y + row * (card_h + 24)
        rounded_rect(draw, (x, y, x + card_w, y + card_h), 24, WHITE)
        draw.ellipse((x + 24, y + 48, x + 72, y + 96), fill=accent)
        fn = font(22, True)
        bb = draw.textbbox((0, 0), num, font=fn)
        tw = bb[2] - bb[0]
        draw.text((x + 48 - tw // 2, y + 58), num, font=fn, fill=WHITE)
        draw.text((x + 90, y + 36), title, font=font(30, True), fill=INK)
        draw.text((x + 90, y + 90), desc, font=font(24), fill=INK2)

    footer(draw, "05/07")
    return img.convert("RGB")


def slide_06_why() -> Image.Image:
    img = Image.new("RGBA", (W, H), (*BG, 255))
    blob_bg(img)
    draw = ImageDraw.Draw(img)

    pill(draw, (56, 56), "为什么有效", WHITE, MINT, font(26, True))
    draw_title_block(
        draw,
        ["做完能喂", "喂了还在长"],
        y=130,
        sizes=[60, 40],
        colors=[INK, ORANGE],
        gap=14,
    )

    # left text + right phone
    points = [
        ("愿意做任务", "因为做完能去喂宠物", "比空口催促有动力"),
        ("愿意再喂养", "因为宠物真的在长大", "成就感看得见"),
        ("关系更柔软", "全家一起照顾小宠", "不是单向监督"),
    ]
    y = 340
    for title, line1, line2 in points:
        rounded_rect(draw, (56, y, 520, y + 150), 24, WHITE)
        draw.ellipse((80, y + 55, 110, y + 85), fill=MINT)
        draw.text((130, y + 28), title, font=font(32, True), fill=INK)
        draw.text((130, y + 80), line1, font=font(24), fill=INK2)
        draw.text((130, y + 112), line2, font=font(24), fill=INK2)
        y += 170

    # phone with home or login
    phone_src = HOME_SHOT if HOME_SHOT.exists() else LOGIN_SHOT
    if phone_src.exists():
        phone = phone_frame(phone_src, max_h=780, max_w=360)
        px = W - phone.width - 40
        py = 340
        # soft shadow
        sh = Image.new("RGBA", img.size, (0, 0, 0, 0))
        sd = ImageDraw.Draw(sh)
        sd.rounded_rectangle(
            (px + 6, py + 12, px + phone.width + 6, py + phone.height + 12),
            radius=40,
            fill=(0, 0, 0, 45),
        )
        sh = sh.filter(ImageFilter.GaussianBlur(14))
        img.alpha_composite(sh)
        img.paste(phone, (px, py), phone)

    draw = ImageDraw.Draw(img)
    footer(draw, "06/07")
    return img.convert("RGB")


def slide_07_cta() -> Image.Image:
    img = Image.new("RGBA", (W, H), (*BG, 255))
    blob_bg(img)
    draw = ImageDraw.Draw(img)

    pill(draw, (56, 56), "任务喂养一起开始", WHITE, MINT, font(26, True))
    draw_title_block(
        draw,
        ["应用商店搜", "拾星小宠"],
        y=130,
        sizes=[68, 72],
        colors=[INK, CORAL],
    )
    draw.text((56, 320), "完成小任务 · 喂养宠物 · 看着长大", font=font(28), fill=INK2)
    draw.text((56, 365), "先从 1 个任务 + 喂 1 次开始", font=font(28), fill=INK2)

    # big product card
    card_w, card_h = 968, 520
    card = Image.new("RGBA", (card_w, card_h), (0, 0, 0, 0))
    cd = ImageDraw.Draw(card)
    rounded_rect(cd, (0, 0, card_w - 1, card_h - 1), 36, WHITE)

    icon = load_icon_round(180)
    card.paste(icon, ((card_w - 180) // 2, 48), icon)

    # center texts
    name = "拾星小宠"
    f = font(44, True)
    bb = cd.textbbox((0, 0), name, font=f)
    tw = bb[2] - bb[0]
    cd.text(((card_w - tw) // 2, 250), name, font=f, fill=INK)

    sub = "任务喂养 · 宠物成长 · 家庭一起养"
    f2 = font(28)
    bb2 = cd.textbbox((0, 0), sub, font=f2)
    tw2 = bb2[2] - bb2[0]
    cd.text(((card_w - tw2) // 2, 315), sub, font=f2, fill=INK2)

    # CTA button
    btn = "应用商店搜索「拾星小宠」"
    fb = font(30, True)
    bb3 = cd.textbbox((0, 0), btn, font=fb)
    tw3, th3 = bb3[2] - bb3[0], bb3[3] - bb3[1]
    bw, bh = tw3 + 80, th3 + 36
    bx = (card_w - bw) // 2
    by = 390
    rounded_rect(cd, (bx, by, bx + bw, by + bh), 999, MINT)
    cd.text((bx + 40, by + 14), btn, font=fb, fill=WHITE)

    shadow_card(img, card, (56, 440))

    draw = ImageDraw.Draw(img)
    draw.text(
        (W // 2, 1020),
        "你更想先从「任务」还是「养宠物」开始？",
        font=font(26),
        fill=INK2,
        anchor="mt",
    )
    footer(draw, "07/07")
    return img.convert("RGB")


def main() -> None:
    ROOT.mkdir(parents=True, exist_ok=True)
    slides = [
        ("xhs_01_cover.png", slide_01_cover),
        ("xhs_02_positioning.png", slide_02_positioning),
        ("xhs_03_philosophy.png", slide_03_philosophy),
        ("xhs_04_how.png", slide_04_how),
        ("xhs_05_scenes.png", slide_05_scenes),
        ("xhs_06_why.png", slide_06_why),
        ("xhs_07_cta.png", slide_07_cta),
    ]
    for name, fn in slides:
        out = ROOT / name
        im = fn()
        im.save(out, "PNG", optimize=True)
        print(f"saved {out} {im.size}")


if __name__ == "__main__":
    main()
