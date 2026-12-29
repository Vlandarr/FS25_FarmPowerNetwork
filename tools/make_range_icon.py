"""Draws the picture of the marker that shows the range of an inverter: a bolt in a ring with waves, white on transparent.
python tools/make_range_icon.py <folder for range.png>, then tools/icons_dxt5.py <that folder> icons"""
import os, sys
from PIL import Image, ImageDraw
SIZE, SCALE = 256, 8
S = SIZE * SCALE
mask = Image.new("L", (S, S), 0)
draw = ImageDraw.Draw(mask)
c = S / 2


def ring(radius, width, value, dash=None):
    box = (c - radius * S, c - radius * S, c + radius * S, c + radius * S)
    if dash is None:
        draw.ellipse(box, outline=value, width=round(width * S))
        return
    for i in range(dash):
        draw.arc(box, 360 * i / dash, 360 * (i + 0.62) / dash, fill=value, width=round(width * S))


ring(0.44, 0.052, 255, 12)
ring(0.30, 0.040, 255)
BOLT = ((0.055, -0.19), (-0.115, 0.03), (-0.012, 0.03), (-0.055, 0.19), (0.115, -0.035), (0.012, -0.035))
draw.polygon([(c + x * S, c + y * S) for x, y in BOLT], fill=255)
image = Image.new("RGBA", (SIZE, SIZE), (255, 255, 255, 0))
image.putalpha(mask.resize((SIZE, SIZE), Image.LANCZOS))
image.save(os.path.join(sys.argv[1], "range.png"))
