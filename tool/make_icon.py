# Generates the NeonDL launcher icon (neon download arrow on navy).
from PIL import Image, ImageDraw, ImageFilter
import os
S = 1024
def icon(size_px):
    img = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    d.rounded_rectangle([0, 0, S - 1, S - 1], radius=230, fill=(10, 15, 31, 255))
    # glow layer
    glow = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    g = ImageDraw.Draw(glow)
    cyan, purple = (34, 211, 238, 255), (167, 139, 250, 255)
    def arrow(dr, col, w):
        dr.line([(512, 210), (512, 610)], fill=col, width=w)
        dr.line([(330, 450), (512, 632), (694, 450)], fill=col, width=w, joint='curve')
        dr.line([(280, 780), (744, 780)], fill=col, width=w)
    arrow(g, cyan, 120)
    glow = glow.filter(ImageFilter.GaussianBlur(40))
    img.alpha_composite(glow)
    a = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    ad = ImageDraw.Draw(a)
    arrow(ad, cyan, 92)
    # purple tint on the base bar
    ad.line([(280, 780), (744, 780)], fill=purple, width=92)
    for p in [(512, 210), (330, 450), (694, 450), (280, 780), (744, 780)]:
        ad.ellipse([p[0] - 46, p[1] - 46, p[0] + 46, p[1] + 46], fill=purple if p[1] == 780 else cyan)
    img.alpha_composite(a)
    return img.resize((size_px, size_px), Image.LANCZOS)

base = 'android/app/src/main/res'
for name, px in [('mdpi', 48), ('hdpi', 72), ('xhdpi', 96), ('xxhdpi', 144), ('xxxhdpi', 192)]:
    icon(px).save(f'{base}/mipmap-{name}/ic_launcher.png')
icon(512).save('icon-512.png')
print('ok')
