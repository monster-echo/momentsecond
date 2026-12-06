#!/usr/bin/env python3
"""从 AGC 商店图标生成时光一秒的桌面 / 启动图标。

唯一素材：design/app-icon-appgallery.png（与 AppGallery 上架资料同一张图）。
应用安装后的图标必须与商店图标一致，所以这里不再单独绘制「1s」卡片。

用法：python3 scripts/gen-icons.py
"""
from __future__ import annotations

import os

from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
APP_MEDIA = os.path.join(ROOT, "AppScope", "resources", "base", "media")
ENTRY_MEDIA = os.path.join(ROOT, "entry", "src", "main", "resources", "base", "media")
SOURCE = os.path.join(ROOT, "design", "app-icon-appgallery.png")
SIZE = 1024
FG_SAFE = 900
RADIUS_RATIO = 13 / 44
LAYERED_JSON = '{\n  "layered-image": {\n    "background": "$media:background",\n    "foreground": "$media:foreground"\n  }\n}\n'


def rounded(im: Image.Image, size: int) -> Image.Image:
    out = im.resize((size, size), Image.LANCZOS).convert("RGBA")
    mask = Image.new("L", (size, size), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        (0, 0, size - 1, size - 1), radius=int(size * RADIUS_RATIO), fill=255)
    out.putalpha(mask)
    return out


def main() -> None:
    src = Image.open(SOURCE).convert("RGB")
    icon = src.resize((SIZE, SIZE), Image.LANCZOS)
    icon = icon.filter(ImageFilter.UnsharpMask(radius=2, percent=70, threshold=2))
    background = Image.new("RGB", (SIZE, SIZE), src.getpixel((0, 0)))
    foreground = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    safe = icon.resize((FG_SAFE, FG_SAFE), Image.LANCZOS).convert("RGBA")
    foreground.alpha_composite(safe, ((SIZE - FG_SAFE) // 2, (SIZE - FG_SAFE) // 2))

    os.makedirs(APP_MEDIA, exist_ok=True)
    os.makedirs(ENTRY_MEDIA, exist_ok=True)
    for name, im in (("foreground.png", foreground), ("background.png", background)):
        im.save(os.path.join(APP_MEDIA, name))
        im.save(os.path.join(ENTRY_MEDIA, name))
    for d in (APP_MEDIA, ENTRY_MEDIA):
        with open(os.path.join(d, "layered_image.json"), "w", encoding="utf-8") as f:
            f.write(LAYERED_JSON)

    composed = background.convert("RGBA")
    composed.alpha_composite(foreground)
    rounded(composed, 256).save(os.path.join(ENTRY_MEDIA, "startIcon.png"))
    print("icons written")


if __name__ == "__main__":
    main()
