"""The pieces of the ring that shows how far an inverter reaches (scripts/RangeRing.lua): models/rangeRing.i3d with its .shapes.

  python tools/make_range_ring.py <folder of blender_i3d_importer>        (numpy is needed)

  * A piece is 1 m long, from its origin along +Z, and is stretched to its length in the game: a see-through wall that begins
    BELOW the ground, with a band on top. The band is a box around the wall, so it is seen through more layers and looks
    brighter with the same material. That way a piece is one draw call.
  * Three colours, in the order in which the script picks them: small, medium, large range.
  * No collision and no shadows. Coloured like the previews in materials/ghostMaterials.i3d, with light of its own for the night.
"""
import os, sys
import numpy as np

sys.dont_write_bytecode = True
os.environ["I3D_IMPORTER"] = sys.argv[1]
MOD = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from shapes import Blocks, new_mesh, write_shapes

SEED = 0x57                     # of the cipher
BELOW, HEIGHT = -1.0, 3.0       # m, from the ground
BAND, THICK = 0.22, 0.06        # m, the band: height, half of its thickness
COLORS = (("Small", "1 0.5 0.05", "0.6 0.26 0.02"), ("Medium", "0.15 0.9 0.3", "0.05 0.5 0.14"), ("Large", "0.1 0.55 1", "0.03 0.28 0.6"))
ALPHA = 0.3


class Header:
    seed = SEED


def make_piece(name, number, slot):
    piece = Blocks()
    uv = [(0, 0), (0, 1), (1, 1), (1, 0)]

    def wall(x, low, high, side):
        piece.square([(x, low, 0), (x, high, 0), (x, high, 1), (x, low, 1)], (side, 0, 0), list(uv))

    def lid(y, side):
        piece.square([(-THICK, y, 0), (THICK, y, 0), (THICK, y, 1), (-THICK, y, 1)], (0, side, 0), list(uv))

    for side in (-1, 1):
        wall(0, BELOW, HEIGHT, side)
        wall(side * THICK, HEIGHT - BAND, HEIGHT, side)
    lid(HEIGHT, 1)
    lid(HEIGHT - BAND, -1)
    return new_mesh(name, number, slot, piece.p, piece.n, piece.uv, piece.faces, 1.0)


meshes = [make_piece("ring" + name, i + 1, "psaRing" + name) for i, (name, *_) in enumerate(COLORS)]
write_shapes(os.path.join(MOD, "models", "rangeRing.i3d.shapes"), bytes((10, 0, SEED, 0)), Header, meshes)
materials = "\n".join('    <Material name="psaRing%s" materialId="%d" diffuseColor="%s %g" alphaBlending="true" emissiveColor="%s 1" specularColor="0.1 1 0" />'
    % (name, i + 1, color, ALPHA, light) for i, (name, color, light) in enumerate(COLORS))
shapes = "\n".join('    <Shape name="ring%s" shapeId="%d" nodeId="%d" castsShadows="false" receiveShadows="false" materialIds="%d" />' % (name, i + 1, i + 1, i + 1)
    for i, (name, *_) in enumerate(COLORS))
open(os.path.join(MOD, "models", "rangeRing.i3d"), "w", encoding="iso-8859-1", newline="\n").write("""<?xml version='1.0' encoding='iso-8859-1'?>
<i3D xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" name="rangeRing" version="1.6" xsi:noNamespaceSchemaLocation="http://i3d.giants.ch/schema/i3d-1.6.xsd">
  <Asset>
    <Export program="i3dConverter" version="1.0" />
  </Asset>
  <Files />
  <Materials>
%s
  </Materials>
  <Shapes externalShapesFile="rangeRing.i3d.shapes">
  </Shapes>
  <Scene>
%s
  </Scene>
</i3D>
""" % (materials, shapes))
print("rangeRing:", len(meshes), "pieces")
