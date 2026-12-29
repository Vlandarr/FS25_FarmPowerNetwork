"""Turns the shop icons in store/ into DXT5 with mipmaps: the game complains about ours in BC7.
python tools/icons_dxt5.py <folder with the present icons> <folder to write to>"""
import glob, os, sys
from PIL import Image
from dds import write_dds

for file in sorted(f for f in glob.glob(os.path.join(sys.argv[1], "*")) if f.endswith((".dds", ".png"))):
    write_dds(Image.open(file), os.path.join(sys.argv[2], os.path.splitext(os.path.basename(file))[0] + ".dds"))
