"""The water pump out of WellPressureTank.blend: model, collisions, distance models and textures.

  blender -b --disable-autoexec -P tools/make_water_pump.py -- <WellPressureTank.blend> [<folder of blender_i3d_importer>]
  (or with a Python that has bpy; numpy and Pillow are needed)

Writes models/waterPump.i3d, its .shapes and textures/waterPump_*.dds. The .blend is only read.

  * One texture for everything: the prints of the source, and one plain cell for each paint and metal in the free corners
    around the dial.
  * The valve wheel and the needle of the gauge are parts of their own, WaterPump.lua moves them. Their axis is local Z.
  * From 24 m on few faces, from 70 m on the bare shape. Collisions: four boxes, turned by 45 degrees each, make the tank.
  * Coordinates and the shared texture: see parts.py.
"""
import math, os, sys
import bpy
import numpy as np
from PIL import Image

sys.dont_write_bytecode = True
ARGS = sys.argv[sys.argv.index("--") + 1:]
MOD = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if len(ARGS) > 1:
    os.environ["I3D_IMPORTER"] = ARGS[1]
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from dds import write_dds
from parts import SMALL, Atlas, Part, to_game
from shapes import solid_box, trigger_box, write_shapes

SEED = 0x57                     # of the cipher
WHEEL, NEEDLE = "WT_Handwheel", "WT_DialPointer"
PARTS = ("WT_Vessel", "WT_Identification", "WT_AirValveCover", "WT_VentilatedFoot", "WT_GroundPipe", "WT_ServiceValve", "WT_PressureGauge", WHEEL, NEEDLE)
CELL = 64                       # pixels
# Free squares around the dial, which fills the right half of the picture
CELLS = [(x + i * CELL, y + j * CELL) for x in (1024, 2048 - 2 * CELL) for y in (0, 1024 - 2 * CELL) for i in (0, 1) for j in (0, 1)]


# ---------------------------------------------------------------- source
bpy.ops.wm.open_mainfile(filepath=os.path.abspath(ARGS[0]), load_ui=False)
bpy.context.view_layer.update()
atlas = Atlas("psaWaterPump", "Water | Rating plate and gauge", (2048, 1024), CELLS, CELL)
get_uv = atlas.get_uv

# ---------------------------------------------------------------- the three levels
near = Part(atlas)
for part in PARTS:
    if part not in (WHEEL, NEEDLE):
        near.add_object(part)
wheel, needle = Part(atlas), Part(atlas)
wheel.add_object(WHEEL, True)
needle.add_object(NEEDLE, True)
# Both turn around local Z. The wheel's axis is Blender's local Z (up in the game), the needle's is -Y (already Z in the game).
wheel.p[0], wheel.n[0] = (np.stack([a[:, 0], -a[:, 2], a[:, 1]], 1) for a in (wheel.p[0], wheel.n[0]))

BLUE, DARK, FOOT, IRON, BRASS, RED, ZINC, RUBBER = (atlas.paints["Water | " + n][0] for n in
    ("Deep blue enamel", "Recess", "Graphite skirt", "Malleable iron", "Forged brass", "Vermilion enamel", "Galvanized tube", "Seal and grip"))
ends = [math.radians(a) for a in (80, 58, 36, 16, 0)]
vessel = [(0.388 - 0.224 * math.sin(a), 0.375 * math.cos(a)) for a in ends] + [(1.724 + 0.224 * math.sin(a), 0.375 * math.cos(a)) for a in ends[::-1]]
port, gauge = (-0.651, 0.465, 0.0), np.array(to_game(bpy.data.objects["WT_PressureGauge"].matrix_world.translation))


def make_label(part, angle, z, arc, crop, count):
    """The plate on the round wall, as in the source."""
    a, b, c, d = crop
    height, half = arc * (d - b) / (c - a), arc / 0.75
    turns = np.linspace(-half, half, count + 1)
    for q, r in zip(turns, turns[1:]):
        corners, normals, uv = [], [], []
        for t, up in ((q, 0), (r, 0), (r, 1), (q, 1)):
            normal = (math.sin(t + angle), 0, math.cos(t + angle))
            corners.append((normal[0] * 0.381, z + height * (up - 0.5), normal[2] * 0.381))
            normals.append(normal)
            uv.append(((a + (0.5 + 0.5 * t / half) * (c - a)) / 2048, 1 - (d + (b - d) * up) / 1024))
        part.quad(corners, normals, uv)


middle = Part(atlas)
middle.revolve(vessel, BLUE, 24)
middle.revolve([(0, 0.336), (0.02, 0.336), (0.03, 0.312), (0.27, 0.316), (0.275, 0.26)], FOOT, 20)
middle.revolve([(1.944, 0.055), (1.953, 0.041), (1.991, 0.041), (2.0, 0.024), (2.0, 0.0001)], RUBBER, 10)
make_label(middle, 0, 1.435, 0.247, (3, 3, 1021, 757), 2)
make_label(middle, math.pi, 1.230, 0.158, (4, 789, 1020, 1020), 2)
for sign in (-1, 1):
    middle.revolve([(0.36, 0.055), (0.408, 0.048), (0.408, 0.0001)] if sign > 0 else [(-0.408, 0.0001), (-0.408, 0.048), (-0.36, 0.055)], BLUE, 10, (0, 0.465, 0), 0)
middle.revolve([(0.405, 0.044), (0.57, 0.04)], IRON, 8, (0, 0.465, 0), 0)
turns = [k * math.pi / 6 for k in range(4)]
for a, b in zip(turns, turns[1:]):
    ring = []
    for t in (a, b):
        c, out = np.array((0.566 + 0.074 * math.sin(t), 0.391 + 0.074 * math.cos(t), 0)), np.array((math.sin(t), math.cos(t), 0))
        s = 2 * math.pi * np.arange(9) / 8
        normal = np.cos(s)[:, None] * out + np.sin(s)[:, None] * np.array((0, 0, 1))
        ring.append((c + normal * 0.036, normal))
    k = np.arange(8)
    middle.add(np.concatenate([ring[0][0], ring[1][0]]), np.concatenate([ring[0][1], ring[1][1]]), get_uv(IRON),
        np.concatenate([np.stack([k, k + 9, k + 1], 1), np.stack([k + 1, k + 9, k + 10], 1)]))
middle.revolve([(0, 0.031), (0.391, 0.031)], ZINC, 8, (0.64, 0, 0))
middle.revolve([(-0.67, 0.0001), (-0.665, 0.032), (-0.61, 0.037), (-0.57, 0.029), (-0.41, 0.031)], BRASS, 8, (0, 0.465, 0), 0)
middle.revolve([(0.482, 0.02), (0.56, 0.014)], BRASS, 6, (gauge[0], 0, 0))
middle.box((-0.735, 0.405, -0.024), (-0.65, 0.462, 0.024), BRASS)
spindle = bpy.data.objects[WHEEL].matrix_world
axis = to_game(np.array(spindle)[:3, 2])
hub = to_game(spindle.translation)
side = np.array((1.0, 0, 0)) - axis * axis[0]
side /= np.linalg.norm(side)
up = np.cross(axis, side)
turns = 2 * math.pi * np.arange(13) / 12
rim = [hub + (np.cos(turns)[:, None] * side + np.sin(turns)[:, None] * up) * r for r in (0.057, 0.073)]
k = np.arange(12)
for sign in (-1, 1):                    # the rim from both sides, two spokes across
    middle.add(np.concatenate(rim) + axis * 0.004 * sign, np.tile(axis * sign, (26, 1)), get_uv(RED),
        np.concatenate([np.stack([k, k + 13, k + 1], 1), np.stack([k + 1, k + 13, k + 14], 1)]))
    for a, b in ((side, up), (up, side)):
        middle.quad([hub + a * 0.058 * i + b * 0.007 * j + axis * 0.003 * sign for i, j in ((-1, -1), (1, -1), (1, 1), (-1, 1))], np.tile(axis * sign, (4, 1)), get_uv(RED))
middle.revolve([(-0.023, 0.05), (0.018, 0.053)], RUBBER, 12, gauge, 2)
middle.disc(gauge + np.array((0, 0, 0.0185)), 2, 0.053, 12, None, (0.75, 0.5, 0.25 * 0.053 / 0.0487 * 0.985, 0.5 * 0.053 / 0.0487 * 0.985))
middle.disc(gauge + np.array((0, 0, -0.023)), 2, 0.05, 8, RUBBER)

far = Part(atlas)
far.revolve([(0.17, 0.2), (0.32, 0.36), (1.72, 0.375), (1.9, 0.23), (1.945, 0.0001)], BLUE, 10)
far.revolve([(0, 0.33), (0.27, 0.31)], FOOT, 8)
far.box((-0.66, 0.43, -0.035), (-0.37, 0.5, 0.035), BRASS)
far.box((0.37, 0.43, -0.035), (0.675, 0.5, 0.035), IRON)
far.box((0.608, 0, -0.032), (0.672, 0.43, 0.032), ZINC)

meshes = [near.mesh("pumpLod0", 1, 0.4), wheel.mesh("handwheel", 2, 0.4), needle.mesh("needle", 3, 0.4), middle.mesh("pumpLod1", 4, 0.4), far.mesh("pumpLod2", 5, 0.4),
    solid_box("tankCollision", 6, "psaHelper", (-0.365, 0, -0.152), (0.365, 1.95, 0.152)),
    solid_box("valveCollision", 7, "psaHelper", (-0.73, 0.4, -0.06), (-0.34, 0.66, 0.14)),
    solid_box("pipeCollision", 8, "psaHelper", (0.34, 0, -0.05), (0.68, 0.515, 0.05)),
    trigger_box("fillTrigger", 9, "psaHelper", (-4, 0, -4), (4, 3, 4)),
    solid_box("tipCollision", 10, "psaHelper", (-0.73, 0, -0.38), (0.68, 1.95, 0.38))]


class Header:
    seed = SEED


write_shapes(os.path.join(MOD, "models", "waterPump.i3d.shapes"), bytes((10, 0, SEED, 0)), Header, meshes)

# ---------------------------------------------------------------- textures
image = bpy.data.images["WellTank_Markings.png"]
values = np.empty(2048 * 1024 * 4, "f4")
image.pixels.foreach_get(values)
diffuse = np.clip(values.reshape(1024, 2048, 4)[::-1, :, :3] * 255, 0, 255).round().astype("uint8").copy()
gloss = np.empty((128, 256, 3))
gloss[:] = (1 - 0.435, 1, 0.06)                                                # smooth, open to the sky, metal
atlas.fill(diffuse, gloss)
write_dds(Image.fromarray(diffuse), os.path.join(MOD, "textures", "waterPump_diffuse.dds"), "DXT1")
write_dds(Image.fromarray(np.clip(gloss * 255, 0, 255).round().astype("uint8")), os.path.join(MOD, "textures", "waterPump_specular.dds"), "DXT1")

# ---------------------------------------------------------------- scene
turn = math.degrees(math.atan2(axis[0], axis[2])), -math.degrees(math.asin(axis[1]))
text = lambda v: " ".join("%.6g" % c for c in v)
HELPER = 'castsShadows="false" receiveShadows="false" nonRenderable="true" materialIds="2"'
SOLID = 'static="true" collisionFilterGroup="0x1034" collisionFilterMask="0xfffffbff"'
SHOWN = 'castsShadows="true" receiveShadows="true" materialIds="1"'
tank = "\n".join('        <Shape name="tankCollision%d" rotation="0 %d 0" shapeId="6" %s nodeId="%d" %s />' % (i + 1, 45 * i, SOLID, 60 + i, HELPER) for i in range(4))
open(os.path.join(MOD, "models", "waterPump.i3d"), "w", encoding="iso-8859-1", newline="\n").write("""<?xml version='1.0' encoding='iso-8859-1'?>
<i3D xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" name="waterPump" version="1.6" xsi:noNamespaceSchemaLocation="http://i3d.giants.ch/schema/i3d-1.6.xsd">
  <Asset>
    <Export program="i3dConverter" version="1.0" />
  </Asset>
  <Files>
    <File fileId="1" filename="../textures/waterPump_diffuse.dds" />
    <File fileId="2" filename="../textures/waterPump_specular.dds" />
  </Files>
  <Materials>
    <Material name="psaWaterPump" materialId="1">
      <Texture fileId="1" />
      <Glossmap fileId="2" />
    </Material>
    <Material name="psaHelper" materialId="2" />
  </Materials>
  <Shapes externalShapesFile="waterPump.i3d.shapes">
  </Shapes>
  <Scene>
    <TransformGroup name="waterPump" nodeId="10">
      <TransformGroup name="clearArea" translation="-1.1 0 -0.8" nodeId="11">
        <TransformGroup name="clearAreaWidth" translation="0 0 1.6" nodeId="12" />
        <TransformGroup name="clearAreaHeight" translation="2.2 0 0" nodeId="13" />
      </TransformGroup>
      <TransformGroup name="levelArea" translation="-1.1 0 -0.8" nodeId="14">
        <TransformGroup name="levelAreaWidth" translation="0 0 1.6" nodeId="15" />
        <TransformGroup name="levelAreaHeight" translation="2.2 0 0" nodeId="16" />
      </TransformGroup>
      <TransformGroup name="testArea" translation="-0.75 0 -0.4" nodeId="17">
        <TransformGroup name="testAreaEnd" translation="1.45 2 0.8" nodeId="18" />
      </TransformGroup>
      <TransformGroup name="tipOcclusionArea" translation="-0.75 0 -0.4" nodeId="19">
        <TransformGroup name="tipOcclusionAreaEnd" translation="1.45 0 0.8" nodeId="20" />
      </TransformGroup>
      <TransformGroup name="loading" nodeId="21">
        <Shape name="fillTrigger" shapeId="9" static="true" trigger="true" collisionFilterGroup="0x20000000" collisionFilterMask="0x40000000" nodeId="22" %(helper)s />
        <TransformGroup name="aiNode" translation="0 0 2.8" rotation="0 90 0" nodeId="23" />
        <TransformGroup name="loadingMarker" translation="0 0 1.2" nodeId="24" />
        <TransformGroup name="teleportNode" translation="-1.4 0 1.4" rotation="0 90 0" nodeId="25" />
        <TransformGroup name="soundNode" translation="0 1 0" nodeId="26" />
      </TransformGroup>
      <TransformGroup name="pump" lodDistance="0 24 70" clipDistance="250" nodeId="30">
        <TransformGroup name="pump_lod0" nodeId="31">
          <Shape name="tank" shapeId="1" nodeId="32" %(shown)s />
          <TransformGroup name="spindle" translation="%(hub)s" rotation="0 %(yaw).6g 0" nodeId="33">
            <TransformGroup name="spindleTilt" rotation="%(tilt).6g 0 0" nodeId="34">
              <Shape name="handwheel" shapeId="2" nodeId="35" %(shown)s />
            </TransformGroup>
          </TransformGroup>
          <Shape name="needle" translation="%(needle)s" rotation="0 0 24.3" shapeId="3" nodeId="36" clipDistance="30" %(shown)s />
        </TransformGroup>
        <Shape name="pump_lod1" shapeId="4" nodeId="37" %(shown)s />
        <Shape name="pump_lod2" shapeId="5" nodeId="38" %(shown)s />
      </TransformGroup>
      <TransformGroup name="collisions" nodeId="50">
%(tank)s
        <Shape name="valveCollision" shapeId="7" %(solid)s nodeId="64" %(helper)s />
        <Shape name="pipeCollision" shapeId="8" %(solid)s nodeId="65" %(helper)s />
        <Shape name="tipCollision" shapeId="10" static="true" collisionFilterGroup="0x8" collisionFilterMask="0x1" nodeId="66" %(helper)s />
      </TransformGroup>
    </TransformGroup>
  </Scene>
</i3D>
""" % dict(helper=HELPER, shown=SHOWN, solid=SOLID, tank=tank, hub=text(hub), yaw=turn[0], tilt=turn[1],
    needle=text(to_game(bpy.data.objects[NEEDLE].matrix_world.translation))))
print("wheel axis", axis.round(4), "turned", np.round(turn, 3), "paints", {k: v[0] for k, v in atlas.paints.items()})
