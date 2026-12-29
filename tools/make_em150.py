"""The EM-150 power monitor out of ADS's EM-100: 50 % taller and wider, same depth, with a screen for this mod.

  python tools/make_em150.py <folder of the unpacked ADS> [<folder of blender_i3d_importer>]

Writes models/em150.i3d, models/em150Transport.i3d (its carton), their .shapes, textures/em150*.dds and copies of
ADS's two shaders to materials/. ADS is only read. Run it again when the EM-100 changes.

  * The meshes keep every vertex, only x and y grow, and normals and tangents follow. Printed on both: EM-150.
  * Collisions are ADS's own boxes, four of them side by side: their file holds data worked out for that size.
  * Screen: the EM-100's display four times, two columns of four rows. Digits and labels are switched by ADS's shader.
    Each mesh has room for three sets of labels ("pages"), which set is where: LABELS. On the left the label is in front of
    its number, on the right behind the unit (put_labels_right), so that TODAY isn't read with the kW of the left column.
  * From 24 m on a closed box with the meter behind the window, from 70 m on a plain one.
  * The .i3d.shapes are read and written by shapes.py, which needs the importer for Blender.
"""
import copy, os, shutil, struct, sys
import numpy as np
from PIL import Image, ImageDraw, ImageFont

sys.dont_write_bytecode = True
ADS = sys.argv[1]
MOD = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if len(sys.argv) > 2:
    os.environ["I3D_IMPORTER"] = sys.argv[2]
from dds import write_dds
from shapes import Blocks, read_shapes, write_shapes

GROW = np.array((1.5, 1.5, 1.0))
OBJECTS, TEXTURES = os.path.join(ADS, "objects", "electricityMeter"), os.path.join(ADS, "images", "textures", "electricityMeter")


# ---------------------------------------------------------------- models
def fit(mesh, normal, low, high):
    """Texture coordinates of a flat part as a linear function of the position. The largest face says how, and those that agree help."""
    good = (mesh.p >= np.array(low) - 1e-4).all(1) & (mesh.p <= np.array(high) + 1e-4).all(1)
    inside = [f for f in mesh.faces if (mesh.n[f] @ np.array(normal) > 0.98).all() and good[f].any()]
    area = lambda f: np.linalg.norm(np.cross(mesh.p[f[1]] - mesh.p[f[0]], mesh.p[f[2]] - mesh.p[f[0]]))
    use, solution = max(inside, key=area), None
    for _ in range(3):
        a = np.concatenate([mesh.p[use], np.ones((len(use), 1))], 1)
        solution = np.linalg.lstsq(a, mesh.uv[use], rcond=None)[0]
        points = np.unique(np.concatenate(inside))
        off = np.abs(np.concatenate([mesh.p[points], np.ones((len(points), 1))], 1) @ solution - mesh.uv[points]).max(1)
        use = points[off < 0.004]
    return lambda point: tuple(np.array([*point, 1.0]) @ solution)


def outer_uv(mesh, normal):
    """The largest face that looks this way: a point in its middle."""
    best, result = 0, None
    for face in mesh.faces:
        a, b, c = mesh.p[face]
        cross = np.cross(b - a, c - a)
        area = np.linalg.norm(cross)
        if area > best and cross @ np.array(normal) > 0.98 * area:
            best, result = area, tuple(mesh.uv[face].mean(0))
    return result


def make_display(mesh):
    """All three sets of labels in the places of the first. The box for the tariff becomes a line below the lower row."""
    group = np.where(mesh.uv[:, 0] < 0.5, -1, np.floor((mesh.uv[:, 0] - 0.5) * 16)).astype(int)
    row = np.floor(mesh.uv[:, 1] * 4).astype(int)
    for number in (1, 2):
        for r in range(4):
            source, target = (np.where((group == g) & (row == r))[0] for g in (0, number))
            assert len(source) == len(target) == 4
            for i in target:
                same = [j for j in source if (mesh.uv[j, 0] > mesh.uv[source, 0].mean()) == (mesh.uv[i, 0] > mesh.uv[target, 0].mean())
                        and (mesh.uv[j, 1] > mesh.uv[source, 1].mean()) == (mesh.uv[i, 1] > mesh.uv[target, 1].mean())]
                mesh.p[i] = mesh.p[same[0]]
    line = mesh.p[group == 3]
    for i in np.where(group == 4)[0]:
        box = mesh.p[group == 4]
        mesh.p[i, 0] = line[:, 0].min() if mesh.p[i, 0] < box[:, 0].mean() else line[:, 0].max()
    high = mesh.p[group == 4, 1].mean()
    for i in np.where(group == 4)[0]:
        mesh.p[i, 1] = line[:, 1].mean() - 0.028 + (0.0002 if mesh.p[i, 1] > high else -0.0002)
    return mesh


RIGHT_SHIFT = 0.033             # how far numbers and units move left in the right column. Eight digits still fit in front of the unit


def put_labels_right(mesh):
    """A second display with the labels behind the units. The shader has a fixed place for the digits, so the whole display is
    moved to the left (DISPLAYS), and what is to stay where it was, to the right in here."""
    mesh = copy.deepcopy(mesh)
    struct.pack_into("<I", mesh.data, mesh.head, 11)
    mesh.data[4:11] = b"sumsLcd"
    group = np.where(mesh.uv[:, 0] < 0.5, -1, np.floor((mesh.uv[:, 0] - 0.5) * 16)).astype(int)
    is_label = (group >= 0) & (group <= 2) & (mesh.p[:, 0] < 0)
    end = mesh.p[group == 3, 0].max()
    mesh.p[is_label, 0] += end - mesh.p[is_label, 0].max()
    mesh.p[is_label | (group > 2), 0] += RIGHT_SHIFT
    return mesh


HEADER = """<?xml version='1.0' encoding='iso-8859-1'?>
<i3D xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" name="%s" version="1.6" xsi:noNamespaceSchemaLocation="http://i3d.giants.ch/schema/i3d-1.6.xsd">
  <Asset>
    <Export program="i3dConverter" version="1.0" />
  </Asset>
"""
# Window of the screen in the housing of the EM-100, and what the display fills of it
WINDOW = ((-0.0766, 0.0489), (0.0767, 0.1092))
DISPLAY_SCALE = 0.76
ROWS = 0.028                    # from row to row in the display
DISPLAY_Y, DISPLAY_Z = 0.079, 0.0003


def make_monitor():
    first, header, meshes = read_shapes(os.path.join(OBJECTS, "em100.i3d.shapes"))
    cabinet, door = meshes[1], meshes[2]
    paint, front = outer_uv(cabinet, (-1, 0, 0)), outer_uv(door, (0, 0, 1))
    meter = fit(cabinet, (0, 0, 1), (-0.078, 0.047, 0.1321), (0.078, 0.111, 0.1325))        # the board of the LCD
    for number in range(1, 7):
        meshes[number].grow(GROW)
    make_display(meshes[7])

    hinge = np.array((-0.155, 0, 0.152)) * GROW
    glass = meshes[4].p + hinge
    low, high = np.array((-0.155, -0.1975, 0.0)) * GROW, np.array((0.155, 0.1975, 0.148)) * GROW
    near = Blocks()
    near.box(low, high, paint, skip={(2, -1)})
    panel = door.p[np.abs(door.n[:, 2]) > 0.98] + hinge
    panel_front = float(np.percentile(panel[:, 2], 90))
    x0, x1, y0, y1 = glass[:, 0].min(), glass[:, 0].max(), glass[:, 1].min(), glass[:, 1].max()
    a, b = door.p.min(0) + hinge, door.p.max(0) + hinge
    for box in (((a[0], a[1]), (x0, b[1])), ((x1, a[1]), (b[0], b[1])), ((x0, a[1]), (x1, y0)), ((x0, y1), (x1, b[1]))):
        near.box((*box[0], high[2]), (*box[1], panel_front), front, skip={(2, -1)})
    corners = [(x0, y0, high[2] + 0.001), (x1, y0, high[2] + 0.001), (x1, y1, high[2] + 0.001), (x0, y1, high[2] + 0.001)]
    near.square(corners, (0.0, 0.0, 1.0), [meter((x, y, 0.1323)) for x, y in ((-0.0775, 0.0475), (0.0775, 0.0475), (0.0775, 0.1105), (-0.0775, 0.1105))])
    far = Blocks()
    far.box(low, (high[0], high[1], panel_front), paint, skip={(2, -1)})
    levels = [near.mesh("em150Lod1", 9, "ads_em100"), far.mesh("em150Lod2", 10, "ads_em100")]
    write_shapes(os.path.join(MOD, "models", "em150.i3d.shapes"), first, header, [meshes[i] for i in sorted(meshes)] + levels + [put_labels_right(meshes[7])])

    def at(*point):
        return " ".join("%.6g" % c for c in np.array(point) * GROW)
    middle = ((WINDOW[0][0] + WINDOW[1][0]) / 2 * 1.5, (WINDOW[0][1] + WINDOW[1][1]) / 2 * 1.5)
    column = (WINDOW[1][0] - WINDOW[0][0]) * 1.5 / 4
    displays, node = [], 40
    for name, side, up, material in (("displayNow", -1, 1, 4), ("displayMore", -1, -1, 4), ("displayLevel", 1, 1, 5), ("displaySums", 1, -1, 6)):
        node += 1
        displays.append('          <Shape name="%s" translation="%.5f %.5f %.5f" scale="%g %g 1" shapeId="%d" nodeId="%d" castsShadows="false" receiveShadows="true" clipDistance="12" materialIds="%d" />'
            % (name, middle[0] + side * column - (RIGHT_SHIFT * DISPLAY_SCALE if side > 0 else 0), middle[1] + (up * ROWS - DISPLAY_Y) * DISPLAY_SCALE, DISPLAY_Z, DISPLAY_SCALE, DISPLAY_SCALE, 11 if side > 0 else 7, node, material))
    boxes = []
    for i, (x, y) in enumerate(((-1, -1), (1, -1), (-1, 1), (1, 1))):
        boxes.append('      <Shape name="em150Selection%d" translation="%g %g 0" shapeId="8" static="true" collisionFilterGroup="0x1002" collisionFilterMask="0x1" density="0.0001" nodeId="%d" castsShadows="false" receiveShadows="false" nonRenderable="true" materialIds="7" />'
            % (i + 1, x * 0.0775, y * 0.09875, 50 + i))
    open(os.path.join(MOD, "models", "em150.i3d"), "w", encoding="iso-8859-1", newline="\n").write(HEADER % "em150" + """  <Files>
    <File fileId="1" filename="../textures/em150_diffuse.dds" />
    <File fileId="2" filename="../textures/em150_normal.dds" />
    <File fileId="3" filename="../textures/em150_specular.dds" />
    <File fileId="4" filename="../textures/em150_paintMask.dds" />
    <File fileId="5" filename="../materials/adsPaintMaskShader.xml" />
    <File fileId="6" filename="../materials/em100LcdShader.xml" />
    <File fileId="7" filename="../textures/em150LcdNow_diffuse.dds" />
    <File fileId="8" filename="../textures/em150LcdLevel_diffuse.dds" />
    <File fileId="9" filename="../textures/em150LcdSum_diffuse.dds" />
  </Files>
  <Materials>
    <Material name="ads_em100" materialId="1" customShaderId="5">
      <Texture fileId="1" />
      <Normalmap fileId="2" />
      <Glossmap fileId="3" />
      <Custommap name="mPaintMask" fileId="4" />
      <CustomParameter name="colorScale" value="0.047 0.054 0.067" />
    </Material>
    <Material name="em150Glass" materialId="3" diffuseColor="0.619608 0.768628 0.831373 0.0588235" specularColor="0.721569 1 0" alphaBlending="true" />
    <Material name="em150LcdNow" materialId="4" specularColor="0.0901961 1 0" alphaBlending="true" customShaderId="6">
      <Texture fileId="7" />
    </Material>
    <Material name="em150LcdLevel" materialId="5" specularColor="0.0901961 1 0" alphaBlending="true" customShaderId="6">
      <Texture fileId="8" />
    </Material>
    <Material name="em150LcdSum" materialId="6" specularColor="0.0901961 1 0" alphaBlending="true" customShaderId="6">
      <Texture fileId="9" />
    </Material>
    <Material name="psaHelper" materialId="7" />
  </Materials>
  <Shapes externalShapesFile="em150.i3d.shapes">
  </Shapes>
  <Scene>
    <TransformGroup name="em150" nodeId="14">
      <TransformGroup name="monitor" lodDistance="0 24 70" clipDistance="150" nodeId="30">
        <TransformGroup name="monitor_lod0" nodeId="31">
          <Shape name="cabinet" shapeId="1" nodeId="15" castsShadows="true" receiveShadows="true" materialIds="1" />
          <Shape name="doorPivot" translation="%s" shapeId="2" nodeId="16" castsShadows="true" receiveShadows="true" materialIds="1">
            <Shape name="latchPivot" translation="%s" shapeId="3" nodeId="17" castsShadows="true" receiveShadows="true" materialIds="1" />
            <Shape name="glass" shapeId="4" nodeId="18" castsShadows="false" receiveShadows="true" materialIds="3" />
          </Shape>
          <Shape name="menuButton" translation="%s" shapeId="5" nodeId="19" castsShadows="true" receiveShadows="true" materialIds="1" />
          <Shape name="resetButton" translation="%s" shapeId="6" nodeId="20" castsShadows="true" receiveShadows="true" materialIds="1" />
%s
        </TransformGroup>
        <Shape name="monitor_lod1" shapeId="9" nodeId="32" castsShadows="true" receiveShadows="true" materialIds="1" />
        <Shape name="monitor_lod2" shapeId="10" nodeId="33" castsShadows="true" receiveShadows="true" materialIds="1" />
      </TransformGroup>
%s
    </TransformGroup>
  </Scene>
</i3D>
""" % (at(-0.155, 0, 0.152), at(0.278, -0.012, -0.002), at(0.068, 0.011, 0.1315), at(0.029, 0.011, 0.1315), "\n".join(displays), "\n".join(boxes)))


def make_carton():
    first, header, meshes = read_shapes(os.path.join(OBJECTS, "em100Box.i3d.shapes"))
    carton = meshes[2].grow(GROW)
    meshes[3].grow(GROW)
    low, high = np.array((-0.1775, 0, -0.1)) * GROW, np.array((0.1775, 0.47, 0.1)) * GROW
    sides = {}
    for axis in range(3):
        for sign in (-1, 1):
            normal = [0.0] * 3
            normal[axis] = float(sign)
            facing = carton.n @ np.array(normal) > 0.98
            outer = carton.p[facing, axis]
            plane = np.median(outer[np.abs(outer - (outer.max() if sign > 0 else outer.min())) < 0.004])
            a, b = low - 0.01, high + 0.01
            a[axis], b[axis] = plane - 0.002, plane + 0.002
            sides[axis, sign] = fit(carton, normal, a, b)
    far = Blocks()
    far.box(low, high, lambda axis, sign, point: sides[axis, sign](point))
    level = far.mesh("em150CartonLod1", 4, "ads_cartonPrint")
    write_shapes(os.path.join(MOD, "models", "em150Transport.i3d.shapes"), first, header, [meshes[i] for i in sorted(meshes)] + [level])
    boxes = []
    for i, (x, y) in enumerate(((-1, 0), (1, 0), (-1, 1), (1, 1))):
        boxes.append('      <Shape name="cartonCollision%d" translation="%g %g 0" shapeId="1" compoundChild="true" collisionFilterGroup="0x10004" collisionFilterMask="0xfe3ffb83" nodeId="%d" castsShadows="false" receiveShadows="false" nonRenderable="true" materialIds="1" density="0.001" staticFriction="0.85" dynamicFriction="0.72" />'
            % (i + 1, x * 0.08875, y * 0.235, 20 + i))
    open(os.path.join(MOD, "models", "em150Transport.i3d"), "w", encoding="iso-8859-1", newline="\n").write(HEADER % "em150Transport" + """  <Files>
    <File fileId="1" filename="../textures/em150Box_diffuse.dds" />
    <File fileId="2" filename="../materials/adsPaintMaskShader.xml" />
    <File fileId="3" filename="../textures/em150Box_paintMask.dds" />
  </Files>
  <Materials>
    <Material name="psaHelper" materialId="1" />
    <Material name="ads_cartonPrint" materialId="2" specularColor="0.219608 1 0" customShaderId="2">
      <Texture fileId="1" />
      <Custommap name="mPaintMask" fileId="3" />
      <CustomParameter name="colorScale" value="0.047 0.054 0.067" />
    </Material>
  </Materials>
  <Shapes externalShapesFile="em150Transport.i3d.shapes">
  </Shapes>
  <Scene>
    <Shape name="em150Transport" shapeId="1" dynamic="true" compound="true" ccd="true" collisionFilterGroup="0x10004" collisionFilterMask="0xfe3ffb83" staticFriction="0.85" dynamicFriction="0.72" solverIterationCount="10" clipDistance="150" nodeId="7" castsShadows="false" receiveShadows="false" nonRenderable="true" materialIds="1">
      <TransformGroup name="mountPoint" translation="0 0.705 0" nodeId="8" />
      <Shape name="beltBox" collision="false" shapeId="3" nodeId="10" castsShadows="false" receiveShadows="false" nonRenderable="true" materialIds="1" />
%s
      <TransformGroup name="carton" lodDistance="0 24" clipDistance="150" nodeId="30">
        <Shape name="carton_lod0" collision="false" shapeId="2" nodeId="9" castsShadows="true" receiveShadows="true" materialIds="2" />
        <Shape name="carton_lod1" collision="false" shapeId="4" nodeId="31" castsShadows="true" receiveShadows="true" materialIds="2" />
      </TransformGroup>
    </Shape>
  </Scene>
</i3D>
""" % "\n".join(boxes))


# ---------------------------------------------------------------- textures
def font(size, name=("arialbd.ttf", "LiberationSans-Bold.ttf")):
    for file in name:
        try:
            return ImageFont.truetype(file, size)
        except OSError:
            pass
    raise SystemExit("no font: %s" % (name,))


def draw_text(box, text):
    """The text as a mask, stretched to fill the box exactly."""
    big = font(200)
    left, top, right, bottom = big.getbbox(text)
    mask = Image.new("L", (right - left, bottom - top), 0)
    ImageDraw.Draw(mask).text((-left, -top), text, 255, big)
    return mask.resize((box[2] - box[0], box[3] - box[1]), Image.LANCZOS)


def reprint(image, box, text, wipe=None, mirrored=False):
    """Replaces what is printed in the box by text of the same color, on the color around it."""
    a = np.asarray(image.convert("RGB")).astype(float)
    x0, y0, x1, y1 = wipe or (box[0] - 2, box[1] - 2, box[2] + 2, box[3] + 2)
    part = a[y0:y1, x0:x1]
    edge = np.concatenate([part[:1].reshape(-1, 3), part[-1:].reshape(-1, 3), part[:, :1].reshape(-1, 3), part[:, -1:].reshape(-1, 3)])
    back = np.median(edge, 0)
    ink = part.reshape(-1, 3)
    ink = ink[np.abs(ink - back).sum(1).argsort()[-max(len(ink) // 50, 1):]].mean(0)
    clean = edge[np.random.default_rng(1).integers(0, len(edge), (y1 - y0, x1 - x0))]      # the grain of the board
    alpha = np.zeros((y1 - y0, x1 - x0))
    mask = draw_text(box, text)
    if mirrored:
        mask = mask.transpose(Image.FLIP_LEFT_RIGHT)
    alpha[box[1] - y0:box[3] - y0, box[0] - x0:box[2] - x0] = np.asarray(mask) / 255
    a[y0:y1, x0:x1] = clean * (1 - alpha[..., None]) + ink * alpha[..., None]
    result = np.asarray(image).copy()
    result[..., :3] = np.clip(a.round(), 0, 255)
    return Image.fromarray(result, image.mode)


def load(name):
    return Image.open(os.path.join(TEXTURES, name + ".dds")).convert("RGBA")


LABELS = {  # by texture and page: upper and lower label, upper and lower unit
    "em150LcdNow": (("STORED", "IN", "kWh", "kW"), ("OUT", "SOLD", "kW", "kW"), ("", "", "", "")),
    "em150LcdLevel": tuple(("LEVEL", period, "%", "kWh") for period in ("TODAY", "YESTERDAY", "MONTH")),
    "em150LcdSum": tuple((period, period, "kWh", "kWh") for period in ("TODAY", "YESTERDAY", "MONTH")),
}
PRINTS = {  # box in the texture, text
    "em100_diffuse": (((231, 62, 348, 83), "EM-150"), ((879, 31, 927, 43), "EM-150", None, True), ((793, 176, 814, 181), "EM150", None, True)),
    "em100Box_diffuse": (((82, 141, 303, 203), "EM-150"), ((81, 243, 265, 263), "POWER MONITOR", (78, 241, 268, 265)), ((85, 385, 120, 393), "EM-150")),
}
WIDEST = {"IN": 0.34, "OUT": 0.58, "SOLD": 0.74, "%": 0.42, "kW": 0.62, "MONTH": 0.95, "LEVEL": 0.92, "TODAY": 0.92}     # share of the cell, by the look


def make_textures():
    for source, target in (("em100_diffuse", "em150_diffuse"), ("em100Box_diffuse", "em150Box_diffuse")):
        image = load(source)
        for entry in PRINTS[source]:
            image = reprint(image, *entry)
        write_dds(image, os.path.join(MOD, "textures", target + ".dds"))
    for name in ("em100_normal", "em100_specular", "em100_paintMask", "em100Box_paintMask"):
        shutil.copyfile(os.path.join(TEXTURES, name + ".dds"), os.path.join(MOD, "textures", name.replace("em100", "em150") + ".dds"))
    lcd = np.asarray(load("em100Lcd_diffuse"))
    ink = lcd[4:120, 4:120, :3].reshape(-1, 3).mean(0).round()
    for name, pages in LABELS.items():
        image = lcd.copy()
        for page, texts in enumerate(pages):
            x = 1032 + 128 * page
            image[:, x - 8:x + 120] = (*ink, 0)
            for row, text in enumerate(texts):
                if text != "":
                    width, y = int(112 * WIDEST.get(text, 1)), 8 + 64 * row
                    image[y:y + 48, x:x + width, 3] = np.asarray(draw_text((0, 0, width, 48), text))
        image[:, 1536:1792] = (*ink, 0)
        image[:64, 1536:1664] = image[:64, 1408:1536]           # the box for the tariff is a line here
        write_dds(Image.fromarray(image, "RGBA"), os.path.join(MOD, "textures", name + "_diffuse.dds"))


if __name__ == "__main__":
    os.makedirs(os.path.join(MOD, "textures"), exist_ok=True)
    shutil.copyfile(os.path.join(ADS, "objects", "adsPaintMaskShader.xml"), os.path.join(MOD, "materials", "adsPaintMaskShader.xml"))
    shutil.copyfile(os.path.join(OBJECTS, "em100LcdShader.xml"), os.path.join(MOD, "materials", "em100LcdShader.xml"))
    make_monitor()
    make_carton()
    make_textures()
