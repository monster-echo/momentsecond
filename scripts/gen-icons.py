#!/usr/bin/env python3
"""生成 时光一秒 应用图标（分层图标 + 启动图）。

设计规范（docs/design-system v1.1 §1）：时光 MOMENT 系列 = 圆角相框角标，位于图标右下 1/4。
- background：暖橙渐变全幅
- foreground：白色圆角卡片「1s」+ 右下角系列角标（圆角相框），全部压在直径 0.76×画布的安全圆内

产物同时写入 AppScope 与 entry（module.json5 的 $media:layered_image 解析到 entry 自己的 media 目录，
只改 AppScope 不生效）。
"""
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parent.parent
S = 1024
CX = CY = S // 2
ORANGE_DEEP = (232, 96, 42)
ORANGE = (255, 122, 69)
CREAM = (255, 214, 178)
WHITE = (255, 255, 255)
FONT_CANDIDATES = [
    '/System/Library/Fonts/Supplemental/Arial Bold.ttf',
    '/System/Library/Fonts/Helvetica.ttc',
    '/Library/Fonts/Arial Unicode.ttf',
]


def font(size: int) -> ImageFont.FreeTypeFont:
    for p in FONT_CANDIDATES:
        if Path(p).exists():
            return ImageFont.truetype(p, size)
    return ImageFont.load_default()


def lerp(a: tuple, b: tuple, t: float) -> tuple:
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))


def background() -> Image.Image:
    """左上奶油 → 中部品牌橙 → 右下深橙的对角渐变。"""
    img = Image.new('RGB', (S, S))
    px = img.load()
    for y in range(S):
        for x in range(0, S, 4):
            t = (x + y) / (2 * S)
            c = lerp(CREAM, ORANGE, t / 0.6) if t < 0.6 else lerp(ORANGE, ORANGE_DEEP, (t - 0.6) / 0.4)
            for k in range(4):
                if x + k < S:
                    px[x + k, y] = c
    return img


def foreground() -> Image.Image:
    img = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    # 主卡片：白色圆角相纸，内容「1s」
    card = (245, 290, 715, 650)
    d.rounded_rectangle((card[0], card[1] + 14, card[2], card[3] + 14), radius=92, fill=(120, 40, 12, 70))
    d.rounded_rectangle(card, radius=92, fill=WHITE + (255,))
    f = font(236)
    label = '1s'
    box = d.textbbox((0, 0), label, font=f)
    tw, th = box[2] - box[0], box[3] - box[1]
    d.text(((card[0] + card[2] - tw) / 2 - box[0], (card[1] + card[3] - th) / 2 - box[1] - 6), label,
           font=f, fill=ORANGE_DEEP + (255,))
    # 卡片底部的一条「时间轴」：已走过的部分是实心橙
    bar_y = card[3] - 62
    d.rounded_rectangle((card[0] + 52, bar_y, card[2] - 52, bar_y + 22), radius=11, fill=(255, 231, 220, 255))
    d.rounded_rectangle((card[0] + 52, bar_y, card[0] + 300, bar_y + 22), radius=11, fill=ORANGE + (255,))

    # 系列角标：圆角相框（时光 MOMENT），先用底色描一圈把它们和卡片分开
    bx0, by0, bx1, by1 = 612, 618, 788, 794
    d.rounded_rectangle((bx0, by0, bx1, by1), radius=52, fill=ORANGE + (255,), outline=ORANGE_DEEP + (255,), width=74)
    d.rounded_rectangle((bx0, by0, bx1, by1), radius=52, outline=WHITE + (255,), width=30)
    # 相框里的小太阳与远山
    d.ellipse((708, 650, 748, 690), fill=WHITE + (255,))
    d.polygon([(bx0 + 24, by1 - 26), (bx0 + 74, by1 - 92), (bx0 + 118, by1 - 48), (bx0 + 140, by1 - 70),
               (bx1 - 24, by1 - 26)], fill=WHITE + (255,))
    return img


def main() -> None:
    bg = background()
    fg = foreground()
    app_media = ROOT / 'AppScope' / 'resources' / 'base' / 'media'
    entry_media = ROOT / 'entry' / 'src' / 'main' / 'resources' / 'base' / 'media'
    for m in (app_media, entry_media):
        m.mkdir(parents=True, exist_ok=True)
        bg.save(m / 'background.png', optimize=True)
        fg.save(m / 'foreground.png', optimize=True)
    start = bg.convert('RGBA')
    start.alpha_composite(fg)
    start.resize((256, 256), Image.LANCZOS).save(entry_media / 'startIcon.png', optimize=True)
    (app_media / 'layered_image.json').write_text(
        '{\n  "layered-image": {\n    "background": "$media:background",\n    "foreground": "$media:foreground"\n  }\n}\n')
    preview = start.resize((192, 192), Image.LANCZOS)
    out = ROOT / 'design' / 'shots'
    out.mkdir(parents=True, exist_ok=True)
    preview.save(out / 'icon-preview.png')
    print('icons written')


if __name__ == '__main__':
    main()
