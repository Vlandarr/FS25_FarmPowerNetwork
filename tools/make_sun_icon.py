"""Draws the wheel's picture for the limit of production, wind and sun: a sun with a bolt, white on transparent.
python tools/make_sun_icon.py <folder for sun.png>, then tools/icons_dxt5.py <that folder> icons"""
import math, os, sys
from PIL import Image, ImageDraw
SIZE, SCALE = 256, 8
S = SIZE * SCALE
mask = Image.new("L", (S, S), 0)
draw = ImageDraw.Draw(mask)
c, disc = S / 2, 0.235 * S
draw.ellipse((c - disc, c - disc, c + disc, c + disc), fill=255)
inner, outer, half = 0.31 * S, 0.43 * S, 0.036 * S
for i in range(8):
    a = i * math.pi / 4
    ends = [(c + math.cos(a) * r, c + math.sin(a) * r) for r in (inner, outer)]
    draw.line(ends, fill=255, width=round(2 * half))
    for x, y in ends:
        draw.ellipse((x - half, y - half, x + half, y + half), fill=255)
BOLT = ((0.055, -0.175), (-0.105, 0.03), (-0.012, 0.03), (-0.055, 0.175), (0.105, -0.035), (0.012, -0.035))
draw.polygon([(c + x * S, c + y * S) for x, y in BOLT], fill=0)
image = Image.new("RGBA", (SIZE, SIZE), (255, 255, 255, 0))
image.putalpha(mask.resize((SIZE, SIZE), Image.LANCZOS))
image.save(os.path.join(sys.argv[1], "sun.png"))
