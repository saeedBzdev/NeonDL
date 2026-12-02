#!/usr/bin/env python3
"""Render a launcher-icon preview sheet: legacy sizes per density (1:1 and 2x),
adaptive icon under common launcher masks on light and dark wallpaper, themed
(monochrome) icon, and the status-bar small icon."""
import os, sys
from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
RES = os.path.join(ROOT, 'android/app/src/main/res')
OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, 'screenshots/v1.5/icon_preview.png')
DENS = [('mdpi', 48), ('hdpi', 72), ('xhdpi', 96), ('xxhdpi', 144), ('xxxhdpi', 192)]
BG = (0x0E, 0x11, 0x1D, 255)


def font(sz):
    for p in ['/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf']:
        if os.path.exists(p):
            return ImageFont.truetype(p, sz)
    return ImageFont.load_default()


def adaptive(mask, size=192):
    fg = Image.open(os.path.join(RES, 'mipmap-xxxhdpi/ic_launcher_foreground.png')).convert('RGBA')  # 432 = 108 dp
    full = Image.new('RGBA', fg.size, BG)
    full.alpha_composite(fg)
    # Launchers show the centre 72 of 108 dp.
    c = fg.size[0] * 18 // 108
    vis = full.crop((c, c, fg.size[0] - c, fg.size[0] - c)).resize((size, size), Image.LANCZOS)
    ss = 4
    m = Image.new('L', (size * ss, size * ss), 0)
    d = ImageDraw.Draw(m)
    S = size * ss - 1
    if mask == 'circle':
        d.ellipse([0, 0, S, S], fill=255)
    elif mask == 'squircle':
        d.rounded_rectangle([0, 0, S, S], radius=int(S * 0.38), fill=255)
    elif mask == 'rounded':
        d.rounded_rectangle([0, 0, S, S], radius=int(S * 0.18), fill=255)
    elif mask == 'teardrop':
        d.rounded_rectangle([0, 0, S, S], radius=int(S * 0.5), fill=255)
        d.rectangle([S // 2, S // 2, S, S], fill=255)
    m = m.resize((size, size), Image.LANCZOS)
    vis.putalpha(m)
    return vis


def themed(size=192, dark=True):
    mono = Image.open(os.path.join(RES, 'mipmap-xxxhdpi/ic_launcher_monochrome.png')).convert('RGBA')
    c = mono.size[0] * 18 // 108
    mono = mono.crop((c, c, mono.size[0] - c, mono.size[0] - c)).resize((size, size), Image.LANCZOS)
    bgc, fgc = ((0x30, 0x3A, 0x45, 255), (0xC5, 0xE7, 0xFF)) if dark else ((0xD3, 0xE4, 0xF5, 255), (0x0B, 0x33, 0x52))
    tile = Image.new('RGBA', (size, size), bgc)
    tint = Image.new('RGBA', (size, size), fgc + (255,))
    tile.paste(tint, (0, 0), mono.getchannel('A'))
    m = Image.new('L', (size * 4, size * 4), 0)
    ImageDraw.Draw(m).ellipse([0, 0, size * 4 - 1, size * 4 - 1], fill=255)
    tile.putalpha(m.resize((size, size), Image.LANCZOS))
    return tile


def main():
    W, H = 1400, 1020
    sheet = Image.new('RGBA', (W, H), (245, 246, 250, 255))
    dr = ImageDraw.Draw(sheet)
    f, fb = font(18), font(24)
    dr.text((24, 16), 'NeonDL v1.5 launcher icon preview', fill=(20, 20, 30), font=fb)

    # Row 1: legacy per density at 1:1 on light + dark strip.
    y = 64
    dr.text((24, y), 'Legacy ic_launcher.png at 1:1 (mdpi 48 … xxxhdpi 192) — light and dark wallpaper', fill=(40, 40, 50), font=f)
    y += 30
    dr.rectangle([0, y, W // 2 - 1, y + 230], fill=(236, 240, 245))
    dr.rectangle([W // 2, y, W, y + 230], fill=(24, 26, 34))
    for half in (0, 1):
        x = 20 + half * (W // 2)
        for d, s in DENS:
            im = Image.open(os.path.join(RES, f'mipmap-{d}/ic_launcher.png')).convert('RGBA')
            sheet.alpha_composite(im, (x, y + 10 + (192 - s)))
            dr.text((x, y + 206), f'{d} {im.size[0]}', fill=(90, 90, 100) if half == 0 else (190, 190, 200), font=font(13))
            x += s + 14
    y += 250

    # Row 2: adaptive masks on light / dark.
    dr.text((24, y), 'Adaptive icon (API 26+): circle · squircle · rounded square · teardrop (MIUI/Pixel/Samsung style masks)', fill=(40, 40, 50), font=f)
    y += 30
    dr.rectangle([0, y, W // 2 - 1, y + 170], fill=(236, 240, 245))
    dr.rectangle([W // 2, y, W, y + 170], fill=(24, 26, 34))
    for half in (0, 1):
        x = 24 + half * (W // 2)
        for mk in ('circle', 'squircle', 'rounded', 'teardrop'):
            sheet.alpha_composite(adaptive(mk, 144), (x, y + 13))
            x += 166
    y += 190

    # Row 3: home-screen size (48 dp at 2.75x ≈ 132 px) vs 1x, round legacy, themed.
    dr.text((24, y), 'Round legacy icon · themed (monochrome) icon, Android 13+ dark/light · small sizes', fill=(40, 40, 50), font=f)
    y += 30
    x = 24
    for d, s in DENS[2:]:
        im = Image.open(os.path.join(RES, f'mipmap-{d}/ic_launcher_round.png')).convert('RGBA')
        sheet.alpha_composite(im, (x, y + 192 - s))
        x += s + 16
    sheet.alpha_composite(themed(144, True), (x + 20, y + 48))
    sheet.alpha_composite(themed(144, False), (x + 184, y + 48))
    x += 360
    for sz in (24, 32, 48, 64):
        sheet.alpha_composite(adaptive('circle', sz), (x, y + 192 - sz))
        x += sz + 14
    y += 214

    # Row 4: status-bar small icon (white on dark).
    dr.text((24, y), 'Notification small icon (ic_stat_neondl, monochrome) on status bar / shade', fill=(40, 40, 50), font=f)
    y += 30
    dr.rectangle([0, y, W, y + 90], fill=(24, 26, 34))
    # Same geometry as res/drawable/ic_stat_neondl.xml (24 dp viewport):
    # arrow M9,3h6v6h4l-7,7 -7,-7h4z + tray M5,18h14v2H5z
    x = 24
    for sz in (24, 36, 48, 72):
        k = sz / 24 * 4
        im = Image.new('L', (sz * 4, sz * 4), 0)
        d2 = ImageDraw.Draw(im)
        d2.polygon([(9 * k, 3 * k), (15 * k, 3 * k), (15 * k, 9 * k), (19 * k, 9 * k), (12 * k, 16 * k), (5 * k, 9 * k), (9 * k, 9 * k)], fill=255)
        d2.rectangle([5 * k, 18 * k, 19 * k, 20 * k], fill=255)
        a = im.resize((sz, sz), Image.LANCZOS)
        w = Image.new('RGBA', (sz, sz), (255, 255, 255, 255))
        w.putalpha(a)
        sheet.alpha_composite(w, (x, y + 80 - sz))
        x += sz + 24
    sheet.convert('RGB').save(OUT, optimize=True)
    print('wrote', OUT)


if __name__ == '__main__':
    main()
