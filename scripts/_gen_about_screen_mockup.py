"""Generate About dialog mockup using real setup UI assets (settings-dialog style)."""

from __future__ import annotations

import os

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SETUP = os.path.join(ROOT, "app", "assets", "images", "ui", "setup")
FAMILY = os.path.join(ROOT, "app", "assets", "images", "ui", "family")
LOGIN = os.path.join(ROOT, "app", "assets", "images", "ui", "login")
FONT_PATH = os.path.join(ROOT, "app", "assets", "fonts", "TsangerShuYuanW03.ttf")
OUT = os.path.join(ROOT, "generated", "marketing", "about_screen_mockup.png")

# Match settings_dialog.dart design space, taller for 4 rows + version line.
DESIGN_W = 441
DESIGN_H = 620
FRAME_SRC_W = 1024
FRAME_SRC_H = 1536
FRAME_CROP_L = 53
FRAME_CROP_T = 118
FRAME_CROP_W = 946
FRAME_CROP_H = 1159

# Output: phone frame showing modal over scene
PHONE_W = 780
PHONE_H = 1688
TEXT_COLOR = (0x30, 0x25, 0x1D)


def load(path: str) -> Image.Image:
    return Image.open(path).convert("RGBA")


def paste_scaled(
    base: Image.Image,
    asset: Image.Image,
    box: tuple[int, int, int, int],
) -> None:
    x0, y0, x1, y1 = box
    w, h = max(1, x1 - x0), max(1, y1 - y0)
    resized = asset.resize((w, h), Image.Resampling.LANCZOS)
    base.alpha_composite(resized, (x0, y0))


def main() -> None:
    os.makedirs(os.path.dirname(OUT), exist_ok=True)

    frame = load(os.path.join(SETUP, "frame.webp"))
    row = load(os.path.join(SETUP, "7 (1).webp"))
    arrow = load(os.path.join(SETUP, "5 (2)_transparent.webp"))
    close_btn = load(os.path.join(FAMILY, "12 (2).webp"))
    icons_dir = os.path.join(ROOT, "generated", "marketing", "about_icons")
    icon_privacy = load(os.path.join(icons_dir, "icon_privacy.png"))
    icon_terms = load(os.path.join(icons_dir, "icon_terms.png"))
    icon_support = load(os.path.join(icons_dir, "icon_support.png"))
    icon_delete = load(os.path.join(icons_dir, "icon_delete.png"))
    bg = load(os.path.join(LOGIN, "login-bg.webp"))

    font_title = ImageFont.truetype(FONT_PATH, 34)
    font_row = ImageFont.truetype(FONT_PATH, 26)
    font_ver = ImageFont.truetype(FONT_PATH, 18)

    # --- dialog panel in design coordinates ---
    panel = Image.new("RGBA", (DESIGN_W, DESIGN_H), (0, 0, 0, 0))

    # Frame draw math from settings_dialog.dart
    frame_draw_w = DESIGN_W * FRAME_SRC_W / FRAME_CROP_W
    frame_draw_h = DESIGN_H * FRAME_SRC_H / FRAME_CROP_H
    frame_draw_l = -FRAME_CROP_L * DESIGN_W / FRAME_CROP_W
    # Stretch crop height to taller panel so wooden frame fills the dialog.
    frame_draw_t = -FRAME_CROP_T * DESIGN_H / FRAME_CROP_H
    frame_resized = frame.resize(
        (int(round(frame_draw_w)), int(round(frame_draw_h))),
        Image.Resampling.LANCZOS,
    )
    panel.alpha_composite(
        frame_resized,
        (int(round(frame_draw_l)), int(round(frame_draw_t))),
    )

    draw = ImageDraw.Draw(panel)

    # Version header inside frame
    header = "拾星小宠  ·  版本 1.0.0"
    hb = draw.textbbox((0, 0), header, font=font_ver)
    hw = hb[2] - hb[0]
    draw.text(((DESIGN_W - hw) // 2, 58), header, font=font_ver, fill=TEXT_COLOR)

    # Action rows: same layout language as settings tiles
    # settings: left=34, width=373, height=100, tops 116/229/344 (≈113 gap)
    rows = [
        (108, "隐私政策", icon_privacy),
        (221, "用户协议", icon_terms),
        (334, "联系客服", icon_support),
        (447, "删除账号", icon_delete),
    ]

    for top, title, icon in rows:
        # row background
        paste_scaled(panel, row, (34, top, 34 + 373, top + 100))
        # icon over left side
        paste_scaled(panel, icon, (34, top - 1, 34 + 102, top - 1 + 102))
        # title text
        draw = ImageDraw.Draw(panel)
        draw.text((34 + 96, top + 34), title, font=font_row, fill=TEXT_COLOR)
        # arrow
        paste_scaled(panel, arrow, (34 + 373 - 23 - 24, top + 24, 34 + 373 - 23, top + 24 + 52))

    # Close button (settings: top-right 48x48 at right:2 top:0)
    paste_scaled(panel, close_btn, (DESIGN_W - 50, 2, DESIGN_W - 2, 50))

    # Soft drop shadow under panel
    shadow = Image.new("RGBA", (DESIGN_W + 80, DESIGN_H + 80), (0, 0, 0, 0))
    sd = ImageDraw.Draw(shadow)
    sd.rounded_rectangle(
        [20, 28, DESIGN_W + 60, DESIGN_H + 52],
        radius=40,
        fill=(60, 35, 20, 90),
    )
    shadow = shadow.filter(ImageFilter.GaussianBlur(22))

    # --- phone canvas: home scene + barrier + dialog ---
    # Cover phone with login bg (warm home style)
    phone = Image.new("RGBA", (PHONE_W, PHONE_H), (0, 0, 0, 255))
    bg_ratio = max(PHONE_W / bg.width, PHONE_H / bg.height)
    bg_w = int(bg.width * bg_ratio)
    bg_h = int(bg.height * bg_ratio)
    bg_fit = bg.resize((bg_w, bg_h), Image.Resampling.LANCZOS)
    bx = (PHONE_W - bg_w) // 2
    by = (PHONE_H - bg_h) // 2
    phone.alpha_composite(bg_fit, (bx, by))

    # Blur slightly so dialog is focus (settings uses blur barrier)
    phone = phone.filter(ImageFilter.GaussianBlur(4))

    # Dim barrier tint (warm dark)
    barrier = Image.new("RGBA", (PHONE_W, PHONE_H), (40, 28, 18, 120))
    phone = Image.alpha_composite(phone, barrier)

    # Scale panel to ~88% phone width
    panel_scale = (PHONE_W * 0.88) / DESIGN_W
    panel_w = int(DESIGN_W * panel_scale)
    panel_h = int(DESIGN_H * panel_scale)
    panel_scaled = panel.resize((panel_w, panel_h), Image.Resampling.LANCZOS)
    shadow_scaled = shadow.resize(
        (int(shadow.width * panel_scale), int(shadow.height * panel_scale)),
        Image.Resampling.LANCZOS,
    )

    px = (PHONE_W - panel_w) // 2
    py = (PHONE_H - panel_h) // 2 - 20
    sx = px - int(20 * panel_scale)
    sy = py - int(10 * panel_scale)
    phone.alpha_composite(shadow_scaled, (sx, sy))
    phone.alpha_composite(panel_scaled, (px, py))

    # Small caption under dialog (for mock clarity, not in product UI)
    cap_draw = ImageDraw.Draw(phone)
    font_cap = ImageFont.truetype(FONT_PATH, 22)
    cap = "设置 → 关于"
    cb = cap_draw.textbbox((0, 0), cap, font=font_cap)
    cw = cb[2] - cb[0]
    cap_draw.text(
        ((PHONE_W - cw) // 2, py + panel_h + 28),
        cap,
        font=font_cap,
        fill=(255, 245, 220, 200),
    )

    out = phone.convert("RGB")
    out.save(OUT, "PNG", optimize=True)
    print(f"saved {OUT} {out.size}")


if __name__ == "__main__":
    main()
