"""Writes the round figures of the mod onto the printed labels: 50 kWh a pack, and the weight of the cabinet.

  python relabel.py <png from extract_textures.py> <target folder>

The pictures in the .blend files stay as they are. Texts are found by their place, so the source has to be unchanged.
"""
import os, sys
import numpy as np
from PIL import Image, ImageDraw, ImageFont

source, target = sys.argv[1:3]
FONTS = [os.path.join(os.environ["WINDIR"], "Fonts", n) for n in ("arialbd.ttf", "ARIALNB.TTF")]
# file: (left, top, right, bottom) of the old text, old text, new text, side it is aligned to
TEXTS = {
    "Pack_markings.png": [((56, 250, 556, 342), "46.59 kWh", "50 kWh", "left")],
    "DC40_Markings.png": [((740, 162, 962, 205), "1 863.6 kWh", "2 000 kWh", "right"), ((740, 225, 962, 268), "46.59 kWh", "50 kWh", "right")],
    "ES250_Markings.png": [((1090, 1150, 1412, 1208), "279.55 kWh", "400 kWh", "left"), ((1660, 1258, 1858, 1299), "279.55 kWh", "400 kWh", "right"),
                           ((1660, 1390, 1858, 1431), "998.4 V DC", "1 331.2 V DC", "right"), ((1560, 1456, 1858, 1497), "873 – 1123.2 V DC", "1164 – 1497.6 V DC", "right"),
                           ((1700, 1522, 1858, 1563), "1P312S", "1P416S", "right"),
                           ((1700, 1720, 1858, 1761), "3 000 kg", "600 kg", "right")],
}
NUMBERS = {1: ("46.59", "50", 1230), 2: ("93.18", "100", 1230), 3: ("139.77", "150", 1308), 6: ("279.55", "400", 1308)}


def ink(image, box):
    part = np.asarray(image.crop(box).convert("RGB")).astype(int)
    mask = np.abs(part - part[0, 0]).sum(2) > 200
    rows, columns = np.where(mask.any(1))[0], np.where(mask.any(0))[0]
    far = part[np.unravel_index(np.abs(part - part[0, 0]).sum(2).argmax(), mask.shape)]
    return (box[0] + columns[0], box[1] + rows[0], box[0] + columns[-1] + 1, box[1] + rows[-1] + 1), tuple(int(c) for c in part[0, 0]), tuple(int(c) for c in far)


def replace(image, box, old, new, side):
    (x0, y0, x1, y1), paper, colour = ink(image, box)
    # The size that gives the height, the font that comes closest in width. The rest is squeezed, as in the original.
    fits = []
    for path in FONTS:
        size = min(range(10, 260), key=lambda s: abs(ImageFont.truetype(path, s).getbbox(old)[3] - ImageFont.truetype(path, s).getbbox(old)[1] - (y1 - y0)))
        left, _, right, _ = ImageFont.truetype(path, size).getbbox(old)
        fits.append((abs((x1 - x0) / (right - left) - 1), (x1 - x0) / (right - left), path, size))
    _, squeeze, path, size = min(fits)
    font = ImageFont.truetype(path, size)
    left, top, right, bottom = font.getbbox(new)
    mask = Image.new("L", (right - left, bottom - top), 0)
    ImageDraw.Draw(mask).text((-left, -top), new, font=font, fill=255)
    width = round(mask.width * squeeze)
    mask = mask.resize((width, mask.height), Image.LANCZOS)
    ImageDraw.Draw(image).rectangle((x0 - 3, y0 - 3, x1 + 2, y1 + 2), fill=paper + (255,))
    x = x0 if side == "left" else x1 - width
    image.paste(colour + (255,), (int(x), int(y0 + top - font.getbbox(old)[1])), mask)
    print(old, "->", new, os.path.basename(path), size, "squeezed to %.2f" % squeeze)
    return int(x + width), int(x1)


for name, texts in TEXTS.items():
    image = Image.open(os.path.join(source, name)).convert("RGBA")
    for box, old, new, side in texts:
        replace(image, box, old, new, side)
    if name == "DC40_Markings.png":     # the game writes charge and discharge on this screen
        image.paste(image.getpixel((1060, 1500)), (1054, 1319, 2010, 1616))
    image.save(os.path.join(target, name))
for count, (old, new, split) in NUMBERS.items():
    name = "ADS_label_%d.png" % count
    image = Image.open(os.path.join(source, name)).convert("RGBA")
    unit = image.crop((split, 300, 1580, 480))
    image.paste(image.getpixel((690, 300)), (split, 300, 1580, 480))
    end, old_end = replace(image, (700, 300, split, 480), old, new, "left")
    image.paste(unit, (split - old_end + end, 300))
    if count == 6:                      # the cabinet has eight packs in the game
        replace(image, (40, 300, 172, 480), "6", "8", "left")
        replace(image, (498, 712, 538, 772), "6", "8", "left")
    image.save(os.path.join(target, name))
