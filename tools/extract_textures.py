"""Saves the images packed in a source .blend: blender -b <file> -P extract_textures.py -- <folder>

Pack_markings.png exists in two versions. Run the pack pallets last, theirs is the newer one.
"""
import bpy, os, sys
folder = sys.argv[sys.argv.index("--") + 1]
for image in bpy.data.images:
    if image.packed_file is not None:
        with open(os.path.join(folder, image.name), "wb") as file:
            file.write(image.packed_file.data)
        print("@@IMG", image.name, tuple(image.size), image.file_format)
