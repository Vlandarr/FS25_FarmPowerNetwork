# Draws the options for the mod icon. usage: make_mod_icon.py <folder with store dds> <output folder>
import sys, math, numpy as np
from PIL import Image, ImageDraw, ImageFont, ImageFilter
src, out = sys.argv[1], sys.argv[2]
S = 1024
rng = np.random.default_rng(7)
F = "/usr/share/fonts/opentype/inter/Inter-Black.otf"

def noise(cell):
    n = S // cell + 2
    a = Image.fromarray((rng.random((n, n)) * 255).astype('uint8')).resize((n * cell, n * cell), Image.BICUBIC)
    return np.asarray(a, float)[:S, :S] / 255

def background():
    v = 40 + 10 * (noise(128) - .5) + 9 * (noise(4) - .5) + 7 * (noise(2) - .5)
    y, x = np.mgrid[0:S, 0:S]
    v *= 1.12 - .5 * (np.hypot(x - S / 2, y - S / 2) / S) ** 1.5
    im = Image.fromarray(np.clip(np.dstack([v, v, v * 1.01]), 0, 255).astype('uint8')).convert('RGBA')
    l = Image.new('RGBA', (S, S)); d = ImageDraw.Draw(l)     # faint circuit traces
    for i in range(46):
        px, py = [int(t) * 32 for t in rng.integers(0, 33, 2)]
        pts = [(px, py)]
        for _ in range(3):
            dx, dy = [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, 1)][rng.integers(0, 6)]
            k = int(rng.integers(1, 5)) * 32
            px, py = px + dx * k, py + dy * k; pts.append((px, py))
        d.line(pts, fill=(255, 255, 255, 17), width=3)
        d.ellipse([px - 7, py - 7, px + 7, py + 7], outline=(255, 255, 255, 22), width=3)
    return Image.alpha_composite(im, l)

def metal(mask, top, bottom, wear=1.0, bevel=7):
    """Coloured metal with a bevelled edge in the shape of mask."""
    m = np.asarray(mask, float) / 255
    h = np.asarray(mask.filter(ImageFilter.GaussianBlur(bevel)), float) / 255
    gy, gx = np.gradient(h)
    light = np.clip(1 + (-(gx + gy)) * -bevel * 1.9, .35, 1.7)
    t = np.linspace(0, 1, S)[:, None, None]
    col = np.array(top) * (1 - t) + np.array(bottom) * t
    col = np.broadcast_to(col, (S, S, 3)) * light[..., None]
    grain = 1 + wear * (.22 * (noise(24) - .5) + .24 * (noise(5) - .5) + .12 * (noise(2) - .5))
    col = col * grain[..., None]
    rust = np.clip((noise(40) * .6 + noise(9) * .4 - .62) * 5, 0, 1)[..., None] * .5 * wear
    col = col * (1 - rust) + np.array([70, 34, 14]) * rust
    return Image.fromarray(np.dstack([np.clip(col, 0, 255), m * 255]).astype('uint8'))

def shadow(im, layer, r=14, off=10, a=.85):
    s = Image.new('RGBA', (S, S)); s.putalpha(layer.getchannel('A').point(lambda v: int(v * a)))
    im.alpha_composite(Image.fromarray(np.roll(np.asarray(s.filter(ImageFilter.GaussianBlur(r))), off, 0)))
    im.alpha_composite(layer)

def text(im, words, cy, size, top, bottom, width=None):
    f = ImageFont.truetype(F, size)
    if width:
        f = ImageFont.truetype(F, int(size * width / f.getlength(words)))
    m = Image.new('L', (S, S)); d = ImageDraw.Draw(m)
    d.text((S / 2, cy), words, font=f, fill=255, anchor='mm')
    o = m.filter(ImageFilter.MaxFilter(13))
    edge = Image.new('RGBA', (S, S), (14, 14, 15, 255)); edge.putalpha(o)
    shadow(im, edge, 9, 6); im.alpha_composite(metal(m, top, bottom, .45, 3))

def bolt(cx, cy, s):
    p = [(.16, -1), (-.56, .14), (-.08, .14), (-.2, 1), (.56, -.24), (.08, -.24), (.36, -1)]
    m = Image.new('L', (S, S)); ImageDraw.Draw(m).polygon([(cx + x * s, cy + y * s) for x, y in p], fill=255)
    return m.filter(ImageFilter.GaussianBlur(3)).point(lambda v: max(0, min(255, (v - 110) * 8)))

GOLD, GOLD2 = (222, 150, 30), (168, 92, 14)
WHITE, WHITE2, ORANGE, ORANGE2 = (246, 246, 246), (188, 190, 192), (255, 128, 26), (222, 78, 8)

def title(im, y, w=800):
    text(im, "FARM POWER", y, 120, WHITE, WHITE2, w)
    text(im, "NETWORK", y + 128, 120, ORANGE, ORANGE2, w * .82)

def network():                                  # ring with six connection points, bolt in the middle
    im = background(); m = Image.new('L', (S, S)); d = ImageDraw.Draw(m); c, cy, r = S / 2, 400, 268
    d.ellipse([c - r, cy - r, c + r, cy + r], outline=255, width=44)
    for i in range(6):
        a = math.radians(60 * i - 90); x, y = c + (r - 22) * math.cos(a), cy + (r - 22) * math.sin(a)
        d.ellipse([x - 62, y - 62, x + 62, y + 62], fill=255)
    for i in range(6):
        a = math.radians(60 * i - 90); x, y = c + (r - 22) * math.cos(a), cy + (r - 22) * math.sin(a)
        d.ellipse([x - 26, y - 26, x + 26, y + 26], fill=0)
    shadow(im, metal(m, GOLD, GOLD2)); shadow(im, metal(bolt(c, cy, 165), (255, 176, 40), ORANGE2, .5))
    title(im, 788); return im

def battery():                                  # battery with charge bars and bolt
    im = background(); m = Image.new('L', (S, S)); d = ImageDraw.Draw(m)
    d.rounded_rectangle([150, 170, 826, 610], 60, fill=255); d.rounded_rectangle([194, 214, 782, 566], 30, fill=0)
    d.rounded_rectangle([838, 300, 890, 480], 20, fill=255)
    shadow(im, metal(m, GOLD, GOLD2))
    b = Image.new('L', (S, S)); d = ImageDraw.Draw(b)
    for i in range(4): d.rounded_rectangle([220 + i * 137, 240, 340 + i * 137, 540], 14, fill=255)
    shadow(im, metal(b, (120, 170, 48), (62, 104, 24), .7), 6, 4)
    k = bolt(488, 390, 275); e = Image.new('RGBA', (S, S), (16, 16, 17, 255)); e.putalpha(k.filter(ImageFilter.MaxFilter(25)))
    im.alpha_composite(e); im.alpha_composite(metal(k, (255, 250, 235), (225, 214, 190), .3))
    title(im, 760); return im

def skid():                                     # the battery skid itself
    im = background(); g = Image.new('L', (S, S)); ImageDraw.Draw(g).ellipse([90, 90, 934, 640], fill=95)
    glow = Image.new('RGBA', (S, S), (255, 140, 40, 255)); glow.putalpha(g.filter(ImageFilter.GaussianBlur(110))); im.alpha_composite(glow)
    def put(name, w, x, y):
        s = Image.open(f"{src}/{name}.dds").convert('RGBA'); s = s.crop(s.getbbox())
        s = s.resize((w, s.height * w // s.width), Image.LANCZOS); l = Image.new('RGBA', (S, S)); l.paste(s, (x, y)); shadow(im, l, 16, 14)
    put("batterySkid", 880, 72, 60)
    title(im, 790); return im

sheet = Image.new('RGB', (3 * 540 + 28, 720), (24, 24, 26)); d = ImageDraw.Draw(sheet)
for n, (k, fn) in enumerate([("A", network), ("B", battery), ("C", skid)]):
    im = fn().convert('RGB').resize((512, 512), Image.LANCZOS); im.save(f"{out}/icon_{k}.png")
    x = 28 + n * 540; sheet.paste(im, (x, 28)); sheet.paste(im.resize((96, 96), Image.LANCZOS), (x + 416, 580))
    d.text((x, 590), k, font=ImageFont.truetype(F, 64), fill=(240, 240, 240)); d.text((x + 270, 615), "small:", font=ImageFont.truetype(F, 26), fill=(150, 150, 150))
sheet.save(f"{out}/icon_options.png")
