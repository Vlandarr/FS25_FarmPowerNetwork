"""The two fast chargers out of EVDS_CCS2_55.blend and EVDC_ULTRA_800.blend: models, collisions, distance models, one texture for both.

  blender -b --disable-autoexec -P tools/make_chargers.py -- <folder of the .blend files> [<folder of blender_i3d_importer>]
  (or with a Python that has bpy; numpy and Pillow are needed)

Writes models/chargerFast.i3d and models/chargerUltra.i3d with their .shapes, and textures/charger_*.dds. The .blend files
are only read.

  * The green lights are a part of their own with the material of the game's charging station, whose script switches and
    colours them (PlaceableChargingStation). They stay on when the rest changes to a coarser model.
  * From 24 m on without small parts and with fewer faces, from 70 m on boxes and thin cables.
  * Prints are flat pieces with see-through corners in the source. Here the corners get the colour of what lies behind them.
  * Coordinates and the shared texture: see parts.py.
"""
import math, os, sys
import bpy, bmesh
import numpy as np
from PIL import Image

sys.dont_write_bytecode = True
ARGS = sys.argv[sys.argv.index("--") + 1:]
MOD = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if len(ARGS) > 1:
    os.environ["I3D_IMPORTER"] = ARGS[1]
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from dds import write_dds
from parts import SMALL, Atlas, Part
from shapes import solid_box, trigger_box, write_shapes

SEED = 0x57                     # of the cipher
SIZE, CELL = 2048, 64           # pixels
CELLS = [(768 + 96 * i, 1312 + 96 * j) for j in range(2) for i in range(8)]     # nothing is printed there
LIGHT, PRINT = "EV | Ready light", "EV | Surface details"
WHITE, FRONT, BLACK = "EV | Porcelain powder coat", "EV | Charcoal enamel", "EV | Black polymer"
# What lies behind the prints: (left, top, right, bottom) in the picture
BEHIND = (((1024, 0, 2048, 2048), WHITE), ((1030, 700, 1410, 900), FRONT), ((0, 1030, 760, 2048), BLACK))
MESH, SLATS = (7, 7, 1017, 1017), (1038, 14, 2036, 116)                         # grille and louvre in the picture
SMALLEST = 0.05                 # m, what is smaller is gone from 24 m on
FEWER = {"cable": 0.3, "grip": 0.22, "housing": 0.6, "externalHardware": 0.4, "indicators": 0.4, "cableGlands": 0.3, "cableBridge": 0.3}
PRODUCTS = (
    dict(name="chargerFast", file="EVDS_CCS2_55.blend", prefix="EVDS_", solids=[((-0.225, 0, -0.4), (0.225, 2.1, 0.4))], reach=3),
    dict(name="chargerUltra", file="EVDC_ULTRA_800.blend", prefix="EVDC_", solids=[((-0.495, 0, -0.495), (0.495, 2.0, 0.495)),
        ((-0.632, 2.0, -0.319), (0.632, 2.174, 0.319))], reach=3.5))

atlas = Atlas("psaCharger", PRINT, (SIZE, SIZE), CELLS, CELL)


def make_coarser(ob, share):
    """Without the small pieces, and with this share of the faces of the round ones. Flat prints stay as they are."""
    mesh = bmesh.new()
    mesh.from_mesh(ob.data)
    printed = [i for i, m in enumerate(ob.data.materials) if m.name == PRINT]
    mesh.faces.ensure_lookup_table()
    seen, dropped = set(), []
    for face in mesh.faces:
        if face in seen:
            continue
        piece, stack = [], [face]
        seen.add(face)
        while stack:
            f = stack.pop()
            piece.append(f)
            for edge in f.edges:
                for other in edge.link_faces:
                    if other not in seen:
                        seen.add(other)
                        stack.append(other)
        points = np.array([v.co[:] for f in piece for v in f.verts])
        if np.linalg.norm(np.ptp(points, 0)) < SMALLEST:
            dropped += piece
    bmesh.ops.delete(mesh, geom=dropped, context="FACES")
    # Corners that only the shading keeps apart
    bmesh.ops.remove_doubles(mesh, verts=[v for v in mesh.verts if not any(f.material_index in printed for f in v.link_faces)], dist=1e-5)
    copy = ob.copy()
    copy.data = ob.data.copy()
    mesh.to_mesh(copy.data)
    mesh.free()
    copy.name = ob.name + "_coarse"
    bpy.context.scene.collection.objects.link(copy)
    if share < 1:
        group = copy.vertex_groups.new(name="round")
        flat = {v for p in copy.data.polygons if p.material_index in printed for v in p.vertices}
        group.add([v.index for v in copy.data.vertices if v.index not in flat], 1, "REPLACE")
        step = copy.modifiers.new("fewer", "DECIMATE")
        step.ratio, step.vertex_group = share, "round"
    return copy.name


def get_share(name):
    return next((share for key, share in FEWER.items() if name.startswith(key)), 1)


def print_uv(crop, corners):
    a, b, c, d = crop
    return [((a + (c - a) * u) / SIZE, 1 - (d + (b - d) * v) / SIZE) for u, v in corners]


SQUARE = ((0, 0), (1, 0), (1, 1), (0, 1))


def add_side(part, x, low, high, crop):
    """A print on the side at x, between two points (height, depth)."""
    corners = [(x, low[0] + (high[0] - low[0]) * v, low[1] + (high[1] - low[1]) * (u if x < 0 else 1 - u)) for u, v in SQUARE]
    part.quad(corners, np.tile((math.copysign(1.0, x), 0.0, 0.0), (4, 1)), print_uv(crop, SQUARE))


def add_far_body(part, name):
    white, front, black = (atlas.paints[n][0] for n in (WHITE, FRONT, BLACK))
    if name == "chargerFast":
        part.box((-0.225, 0.0, -0.395), (0.225, 2.03, 0.385), white)
        part.box((-0.183, 0.104, 0.3), (0.183, 2.1, 0.399), front)
        part.box((-0.183, 2.0, -0.299), (0.183, 2.1, 0.3), front)
        for x in (-0.23, 0.23):
            add_side(part, x, (0.45, -0.32), (1.2, 0.18), MESH)
        for x in (-0.094, 0.094):
            part.box((x - 0.065, 0.71, 0.38), (x + 0.065, 0.87, 0.413), black)
            part.box((x - 0.035, 0.72, 0.41), (x + 0.035, 0.85, 0.6), black)
    else:
        part.box((-0.495, 0.0, -0.495), (0.495, 2.0, 0.495), white)
        part.box((-0.183, 2.0, -0.315), (0.183, 2.174, 0.315), white)
        part.box((-0.632, 2.09, 0.249), (0.632, 2.16, 0.319), white)
        for x in (-0.5, 0.5):
            for i in range(5):
                y = 0.25 + 0.29 * i
                add_side(part, x, (y, -0.4), (y + 0.16, 0.2), SLATS)
        for x in (-0.168, 0.168):
            part.box((x - 0.085, 0.70, 0.49), (x + 0.085, 0.92, 0.512), black)
            part.box((x - 0.04, 0.73, 0.51), (x + 0.04, 0.87, 0.73), black)


HELPER = 'castsShadows="false" receiveShadows="false" nonRenderable="true" materialIds="3"'
SOLID = 'static="true" collisionFilterGroup="0x1034" collisionFilterMask="0xfffffbff"'
SHOWN = 'castsShadows="true" receiveShadows="true" materialIds="1"'


class Header:
    seed = SEED


def make(product):
    name, prefix, reach = product["name"], product["prefix"], product["reach"]
    bpy.ops.wm.open_mainfile(filepath=os.path.join(os.path.abspath(ARGS[0]), product["file"]), load_ui=False)
    bpy.context.view_layer.update()
    names = sorted(o.name for o in bpy.data.objects if o.type == "MESH" and o.name.startswith(prefix) and not o.name.startswith(prefix + "collision"))
    print("==", name, names)
    near, middle, far, light = (Part(atlas) for _ in range(4))
    coarse = {n: make_coarser(bpy.data.objects[n], get_share(n[len(prefix):])) for n in names}
    bpy.context.view_layer.update()
    for n in names:
        near.add_object(n, takes=lambda m: m != LIGHT, lift=0.001)
        middle.add_object(coarse[n], takes=lambda m: m != LIGHT, lift=0.004)
    light.add_object(prefix + "indicators", takes=lambda m: m == LIGHT)
    add_far_body(far, name)
    for port in "AB":
        ob = bpy.data.objects[coarse[prefix + "cable" + port]]
        ob.modifiers["fewer"].ratio = 0.1
        bpy.context.view_layer.update()
        far.add_object(ob.name)
    everything = np.concatenate(near.p)
    low, high = everything.min(0), everything.max(0)
    print("from", low.round(3), "to", high.round(3))
    lamp = np.concatenate(light.p)
    middle_of_light = (lamp.min(0) + lamp.max(0)) / 2

    meshes = [near.mesh(name + "Lod0", 1, 0.5), middle.mesh(name + "Lod1", 2, 0.5), far.mesh(name + "Lod2", 3, 0.5), light.mesh("readyLight", 4, 0.5),
        trigger_box("chargeTrigger", 5, "psaHelper", (-reach, 0, -reach), (reach, 3, reach)),
        solid_box("tipCollision", 6, "psaHelper", low, high)]
    solids = []
    for i, (a, b) in enumerate(product["solids"]):
        meshes.append(solid_box("collision%d" % (i + 1), 7 + i, "psaHelper", a, b))
        solids.append('        <Shape name="collision%d" shapeId="%d" %s nodeId="%d" %s />' % (i + 1, 7 + i, SOLID, 51 + i, HELPER))
    write_shapes(os.path.join(MOD, "models", name + ".i3d.shapes"), bytes((10, 0, SEED, 0)), Header, meshes)

    x, z = (math.ceil(max(-low[i], high[i]) * 10 + 0.5) / 10 for i in (0, 2))        # half of the ground it needs
    text = lambda *v: " ".join("%.6g" % c for c in v)
    values = dict(name=name, helper=HELPER, shown=SHOWN, solids="\n".join(solids), start=text(-x, 0, -z), width=text(0, 0, 2 * z), height=text(2 * x, 0, 0),
        level=text(-x - 0.5, 0, -z - 0.5), levelWidth=text(0, 0, 2 * z + 1), levelHeight=text(2 * x + 1, 0, 0), end=text(2 * x, 2.2, 2 * z), flat=text(2 * x, 0, 2 * z),
        light=text(0, middle_of_light[1], high[2] + 0.3), ai=text(0, 0, 2.6), marker=text(0, 0, z + 0.4), teleport=text(-x - 0.8, 0, z + 0.8))
    open(os.path.join(MOD, "models", name + ".i3d"), "w", encoding="iso-8859-1", newline="\n").write("""<?xml version='1.0' encoding='iso-8859-1'?>
<i3D xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" name="%(name)s" version="1.6" xsi:noNamespaceSchemaLocation="http://i3d.giants.ch/schema/i3d-1.6.xsd">
  <Asset>
    <Export program="i3dConverter" version="1.0" />
  </Asset>
  <Files>
    <File fileId="1" filename="../textures/charger_diffuse.dds" />
    <File fileId="2" filename="../textures/charger_specular.dds" />
    <File fileId="3" filename="$data/shared/default_normal.png" />
    <File fileId="4" filename="$data/shaders/glowShader.xml" />
  </Files>
  <Materials>
    <Material name="psaCharger" materialId="1">
      <Texture fileId="1" />
      <Glossmap fileId="2" />
    </Material>
    <Material name="psaChargerLight" materialId="2" diffuseColor="0.5 0.5 0.5 1" customShaderId="4" customShaderVariation="baseMap_colorScale_blink">
      <CustomParameter name="colorScale" value="0.0 1.0 0.0" />
      <CustomParameter name="lightControl" value="1.0" />
      <Normalmap fileId="3" />
      <Glossmap fileId="2" />
    </Material>
    <Material name="psaHelper" materialId="3" />
  </Materials>
  <Shapes externalShapesFile="%(name)s.i3d.shapes">
  </Shapes>
  <Scene>
    <TransformGroup name="%(name)s" nodeId="10">
      <TransformGroup name="clearArea" translation="%(start)s" nodeId="11">
        <TransformGroup name="clearAreaWidth" translation="%(width)s" nodeId="12" />
        <TransformGroup name="clearAreaHeight" translation="%(height)s" nodeId="13" />
      </TransformGroup>
      <TransformGroup name="levelArea" translation="%(level)s" nodeId="14">
        <TransformGroup name="levelAreaWidth" translation="%(levelWidth)s" nodeId="15" />
        <TransformGroup name="levelAreaHeight" translation="%(levelHeight)s" nodeId="16" />
      </TransformGroup>
      <TransformGroup name="testArea" translation="%(start)s" nodeId="17">
        <TransformGroup name="testAreaEnd" translation="%(end)s" nodeId="18" />
      </TransformGroup>
      <TransformGroup name="tipOcclusionArea" translation="%(start)s" nodeId="19">
        <TransformGroup name="tipOcclusionAreaEnd" translation="%(flat)s" nodeId="20" />
      </TransformGroup>
      <TransformGroup name="charging" nodeId="21">
        <Shape name="chargeTrigger" shapeId="5" static="true" trigger="true" collisionFilterGroup="0x20000000" collisionFilterMask="0x40000000" nodeId="22" %(helper)s />
        <Light name="chargeLight" translation="%(light)s" type="point" color="0 1 0" emitDiffuse="true" emitSpecular="true" range="2" clipDistance="75" nodeId="23" />
        <TransformGroup name="aiNode" translation="%(ai)s" rotation="0 90 0" nodeId="24" />
        <TransformGroup name="hotspotNode" translation="%(marker)s" nodeId="25" />
        <TransformGroup name="teleportNode" translation="%(teleport)s" rotation="0 90 0" nodeId="26" />
      </TransformGroup>
      <TransformGroup name="charger" nodeId="30">
        <TransformGroup name="body" lodDistance="0 24 70" clipDistance="250" nodeId="31">
          <Shape name="body_lod0" shapeId="1" nodeId="32" %(shown)s />
          <Shape name="body_lod1" shapeId="2" nodeId="33" %(shown)s />
          <Shape name="body_lod2" shapeId="3" nodeId="34" %(shown)s />
        </TransformGroup>
        <Shape name="readyLight" shapeId="4" nodeId="35" castsShadows="false" receiveShadows="true" materialIds="2" clipDistance="150" />
      </TransformGroup>
      <TransformGroup name="collisions" nodeId="50">
%(solids)s
        <Shape name="tipCollision" shapeId="6" static="true" collisionFilterGroup="0x8" collisionFilterMask="0x1" nodeId="60" %(helper)s />
      </TransformGroup>
    </TransformGroup>
  </Scene>
</i3D>
""" % values)


for product in PRODUCTS:
    make(product)

# ---------------------------------------------------------------- textures, the picture is the same in both files
image = bpy.data.images["EV_Panels.png"]
values = np.empty(SIZE * SIZE * 4, "f4")
image.pixels.foreach_get(values)
values = values.reshape(SIZE, SIZE, 4)[::-1]
behind = np.zeros((SIZE, SIZE, 3), "f4")
behind[:] = atlas.paints[BLACK][1]
for (a, b, c, d), paint in BEHIND:
    behind[b:d, a:c] = atlas.paints[paint][1]
diffuse = np.clip((values[..., :3] * values[..., 3:] + behind * (1 - values[..., 3:])) * 255, 0, 255).round().astype("uint8")
gloss = np.empty((SIZE // SMALL, SIZE // SMALL, 3))
gloss[:] = (1 - 0.49, 1, 0.12)
atlas.fill(diffuse, gloss)
write_dds(Image.fromarray(diffuse), os.path.join(MOD, "textures", "charger_diffuse.dds"), "DXT1")
write_dds(Image.fromarray(np.clip(gloss * 255, 0, 255).round().astype("uint8")), os.path.join(MOD, "textures", "charger_specular.dds"), "DXT1")
print({k: v[0] for k, v in atlas.paints.items()})
