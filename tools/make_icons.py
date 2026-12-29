"""Draws the marker icons of this mod in ADS's style: plain white shapes on nothing. python tools/make_icons.py <folder for the .png>
door_a to door_d are the choices for the door marker; the game uses icons/door.dds (tools/icons_dxt5.py makes the .dds)."""
import math, os, sys
from PIL import Image, ImageDraw
OUT, SIZE, S = sys.argv[1], 256, 8          # drawn eight times larger


class Icon:
    def __init__(self):
        self.mask = Image.new("L", (SIZE * S, SIZE * S), 0)
        self.draw = ImageDraw.Draw(self.mask)

    def poly(self, points, fill=255, width=None):
        points = [(x * S, y * S) for x, y in points]
        if width is None:
            self.draw.polygon(points, fill=fill)
            return
        points = points + points[:2]
        self.line([(x / S, y / S) for x, y in points], width, fill)

    def line(self, points, width, fill=255):
        points = [(x * S, y * S) for x, y in points]
        self.draw.line(points, fill=fill, width=round(width * S), joint="curve")
        for x, y in points:
            r = width * S / 2
            self.draw.ellipse((x - r, y - r, x + r, y + r), fill=fill)

    def rect(self, x0, y0, x1, y1, radius=0, fill=255, width=None):
        box = [c * S for c in (x0, y0, x1, y1)]
        if width is None:
            self.draw.rounded_rectangle(box, radius * S, fill=fill)
        else:
            self.draw.rounded_rectangle(box, radius * S, outline=fill, width=round(width * S))

    def circle(self, x, y, r, fill=255):
        self.draw.ellipse([c * S for c in (x - r, y - r, x + r, y + r)], fill=fill)

    def bolt(self, x, y, h, fill=255):
        shape = [(0.12, -0.5), (-0.3, 0.08), (-0.03, 0.08), (-0.12, 0.5), (0.3, -0.1), (0.03, -0.1)]
        self.poly([(x + a * h, y + b * h) for a, b in shape], fill)

    def save(self, name):
        mask = self.mask.resize((SIZE, SIZE), Image.LANCZOS)
        image = Image.new("RGBA", (SIZE, SIZE), (255, 255, 255, 0))
        image.putalpha(mask)
        image.save(os.path.join(OUT, name + ".png"))


# A: frame with the door standing open toward the viewer
i = Icon()
i.rect(44, 28, 172, 228, 10, width=16)
i.poly([(60, 28), (142, 58), (142, 252), (60, 226)], 0)
i.poly([(58, 34), (130, 62), (130, 240), (58, 214)])
i.circle(113, 150, 9, 0)
i.save("door_a")

# B: closed cabinet door with hinges and a lever handle
i = Icon()
i.rect(52, 24, 204, 232, 14, width=16)
for y in (62, 170):
    i.rect(36, y, 58, y + 26, 5)
i.rect(150, 92, 176, 164, 11)
i.circle(163, 112, 6, 0)
i.line([(163, 146), (108, 146)], 16)
i.save("door_b")

# C: door leaf seen from above, with the arc and arrow of its swing
i = Icon()
i.rect(28, 196, 60, 228, 5)
i.rect(196, 196, 228, 228, 5)
i.line([(50, 196), (50, 48)], 20)
arc = [(50 + 148 * math.sin(math.radians(a)), 196 - 148 * math.cos(math.radians(a))) for a in range(22, 91, 3)]
for a, b in zip(arc[::1], arc[1::1]):
    i.line([a, b], 13)
i.poly([(66, 46), (118, 32), (106, 88)])
i.save("door_c")

# D: electrical cabinet: closed leaf with a bolt beside the opened one
i = Icon()
i.rect(30, 34, 134, 222, 12)
i.bolt(82, 128, 112, 0)
i.poly([(146, 40), (222, 18), (222, 238), (146, 216)])
i.poly([(160, 58), (208, 44), (208, 212), (160, 198)], 0)
i.rect(166, 112, 176, 146, 5)
i.save("door_d")

# The four settings: gear with a bolt
i = Icon()
for k in range(8):
    a = math.radians(45 * k)
    dx, dy, w = math.cos(a), math.sin(a), 19
    i.poly([(128 + dx * 70 - dy * (w + 5), 128 + dy * 70 + dx * (w + 5)), (128 + dx * 108 - dy * w, 128 + dy * 108 + dx * w),
            (128 + dx * 108 + dy * w, 128 + dy * 108 - dx * w), (128 + dx * 70 + dy * (w + 5), 128 + dy * 70 - dx * (w + 5))])
i.circle(128, 128, 84)
i.circle(128, 128, 60, 0)
i.bolt(128, 128, 100)
i.save("settings")

# The category in the construction menu
i = Icon()
i.bolt(128, 128, 216)
i.save("power")
