#!/usr/bin/env python3
"""Build NeonDL launcher icons from the user's artwork (v1.5).

Inputs (committed):
  android/app/src/main/res/mipmap-*/ic_launcher.png  -- his legacy square icons (opaque RGB,
      rounded dark tile drawn on black corners)
  tool/icons/src/app-icon-glass-arrow-512.png        -- his transparent glass arrow (512x512 original;
      the bundled assets/icons copy is a downsized version for the drawer)

Outputs:
  mipmap-*/ic_launcher.png          legacy icons with the black corners made transparent (API 24-25)
  mipmap-*/ic_launcher_round.png    legacy round icons (android:roundIcon, API 25 launchers)
  mipmap-*/ic_launcher_foreground.png   adaptive-icon foreground (108 dp canvas, arrow inside 66 dp safe zone)
  mipmap-*/ic_launcher_monochrome.png   themed-icon layer (Android 13+), white silhouette of the arrow
  values/ic_launcher_background.xml     adaptive background colour (sampled from his tile)
  mipmap-anydpi-v26/ic_launcher.xml, ic_launcher_round.xml
Idempotent: legacy icons whose corners are already transparent are left alone.
"""
import os, sys
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
RES = os.path.join(ROOT, 'android/app/src/main/res')
ART = os.path.join(ROOT, 'tool/icons/src/app-icon-glass-arrow-512.png')  # his original 512 px art
DENS = {'mdpi': 1.0, 'hdpi': 1.5, 'xhdpi': 2.0, 'xxhdpi': 3.0, 'xxxhdpi': 4.0}
BG = '#0E111D'  # tile colour at the edge of his icon (14,17,29)


def legacy_fix(path, size):
    im = Image.open(path).convert('RGBA')
    assert im.size == (size, size), (path, im.size)
    a = np.asarray(im).copy()
    if a[0, 0, 3] == 0:
        return im  # already processed
    # Rounded-rect mask, radius 25 % (measured on his art: 48 px black run on the 192 px top row).
    ss = 4
    m = Image.new('L', (size * ss, size * ss), 0)
    ImageDraw.Draw(m).rounded_rectangle([0, 0, size * ss - 1, size * ss - 1], radius=int(size * ss * 0.25), fill=255)
    m = m.resize((size, size), Image.LANCZOS)
    im.putalpha(m)
    im.save(path, optimize=True)
    return im


def round_icon(legacy, size):
    ss = 4
    m = Image.new('L', (size * ss, size * ss), 0)
    ImageDraw.Draw(m).ellipse([0, 0, size * ss - 1, size * ss - 1], fill=255)
    m = m.resize((size, size), Image.LANCZOS)
    # Circle of the tile: fill corners with the tile colour first so no black shows.
    base = Image.new('RGBA', (size, size), BG)
    base.alpha_composite(legacy)
    out = base.copy()
    out.putalpha(m)
    return out


def main():
    art = Image.open(ART).convert('RGBA')
    A = np.asarray(art).astype(float)
    alpha = A[:, :, 3]
    ys, xs = np.nonzero(alpha > 128)  # the solid glass body (halo excluded)
    cx, cy = (xs.min() + xs.max()) / 2, (ys.min() + ys.max()) / 2
    r = np.sqrt((xs - cx) ** 2 + (ys - cy) ** 2).max()
    # 108 dp canvas; safe zone is a 66 dp circle (radius 33 dp). Keep the body inside 28 dp (same visual weight as his legacy tile).
    scale_dp = 28.0 / r  # dp per source px
    print(f'art body bbox x {xs.min()}-{xs.max()} y {ys.min()}-{ys.max()}, radius {r:.1f}px, {scale_dp*512:.1f} dp for 512 px')

    for d, f in DENS.items():
        legacy_size = int(48 * f)
        p = os.path.join(RES, f'mipmap-{d}', 'ic_launcher.png')
        leg = legacy_fix(p, legacy_size)
        round_icon(leg, legacy_size).save(os.path.join(RES, f'mipmap-{d}', 'ic_launcher_round.png'), optimize=True)

        canvas = int(108 * f)
        px = scale_dp * f  # output px per source px
        w = int(round(art.size[0] * px))
        a2 = art.resize((w, w), Image.LANCZOS)
        fg = Image.new('RGBA', (canvas, canvas), (0, 0, 0, 0))
        ox = int(round(canvas / 2 - cx * px))
        oy = int(round(canvas / 2 - cy * px))
        fg.paste(a2, (ox, oy), a2)
        fg.save(os.path.join(RES, f'mipmap-{d}', 'ic_launcher_foreground.png'), optimize=True)

        # Monochrome: solid white silhouette of the arrow body (halo dropped,
        # see-through glass interior filled so the themed icon is a clean shape).
        al = np.asarray(fg)[:, :, 3]
        body = Image.fromarray(np.where(al > 100, 255, 0).astype(np.uint8), 'L')
        filled = body.copy()
        ImageDraw.floodfill(filled, (0, 0), 128)  # mark the outside
        sil = Image.fromarray(np.where(np.asarray(filled) == 128, 0, 255).astype(np.uint8), 'L')
        sil = sil.filter(ImageFilter.GaussianBlur(0.6 * f))
        mono = Image.new('RGBA', (canvas, canvas), (255, 255, 255, 0))
        mono.putalpha(sil)
        mono.save(os.path.join(RES, f'mipmap-{d}', 'ic_launcher_monochrome.png'), optimize=True)

    os.makedirs(os.path.join(RES, 'mipmap-anydpi-v26'), exist_ok=True)
    xml = '''<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background"/>
    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>
    <monochrome android:drawable="@mipmap/ic_launcher_monochrome"/>
</adaptive-icon>
'''
    for n in ('ic_launcher', 'ic_launcher_round'):
        open(os.path.join(RES, 'mipmap-anydpi-v26', n + '.xml'), 'w').write(xml)
    open(os.path.join(RES, 'values', 'ic_launcher_background.xml'), 'w').write(
        f'<?xml version="1.0" encoding="utf-8"?>\n<resources>\n    <color name="ic_launcher_background">{BG}</color>\n</resources>\n')


if __name__ == '__main__':
    main()
