"""Loads a finished i3d with the FS25 importer and renders the shop picture.

  blender -b -P tools/render_store.py -- <models/x.i3d> <out.png> <nodes to hide, comma separated> [azimuth] [front|open] [size]

Camera, light and size as in the shop pictures of ADS: 40 degrees from the front (+Z in the game) toward +X. Their icon
generator is set to 20 degrees down; compared with its pictures of the same models, 15 degrees and a 35 degree lens fit.
"""
import bpy, math, os, sys
from mathutils import Matrix, Vector
args = sys.argv[sys.argv.index("--") + 1:]
source, target, hidden = args[0], args[1], [n for n in args[2].split(",") if n]
azimuth = float(args[3]) if len(args) > 3 else 40
is_open = len(args) > 4 and args[4] == "open"
size = int(args[5]) if len(args) > 5 else 512
for ob in list(bpy.data.objects):     # the start file; the importer is already enabled
    bpy.data.objects.remove(ob, do_unlink=True)
bpy.ops.import_scene.fs25_i3d(filepath=source)
scene = bpy.context.scene

def name(ob):
    return ob.name.split(":", 1)[-1]

for ob in list(bpy.data.objects):
    n = name(ob)
    if n.startswith(("col_", "floorCollision", "beltPackage", "exactFill")) or n.endswith(("Trigger", "Component", "Collision", "_lod1", "_lod2")):
        ob.hide_render = True
    if n in hidden:
        for child in [ob, *ob.children_recursive]:
            child.hide_render = True
    if n in os.environ.get("HIDE_ONLY", "").split(","):       # not what is linked to it
        ob.hide_render = True
    if is_open and (n.startswith("door") and n[4:].isdigit() or n in ("coolingDoor", "rackDoor")):
        turn = {"coolingDoor": -90, "rackDoor": 90}.get(n, 88 if n[-1] in "246" else -88)
        ob.matrix_world = ob.matrix_world @ Matrix.Rotation(math.radians(turn), 4, "Y" if os.environ.get("AXIS_Y") else "Z")
# The importer leaves out the transparency of lettering
for material in bpy.data.materials:
    if material.use_nodes and any(k in material.name for k in ("Print", "Handling")):
        for shader in [n for n in material.node_tree.nodes if n.type == "BSDF_PRINCIPLED"]:
            for link in shader.inputs["Base Color"].links:
                if link.from_node.type == "TEX_IMAGE":
                    material.node_tree.links.new(link.from_node.outputs["Alpha"], shader.inputs["Alpha"])
# PAINT="r g b": the paint chosen in the shop. The importer doesn't read the values of the vehicle shader.
for material in bpy.data.materials:
    if "psaPaint" in material.name:
        material.use_nodes = True
        shader = next(n for n in material.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
        for key, value in (("Base Color", [*map(float, os.environ.get("PAINT", "0.0725 0.0886 0.1128").split()), 1]), ("Roughness", 0.38), ("Metallic", 0)):
            for link in list(shader.inputs[key].links):
                material.node_tree.links.remove(link)
            shader.inputs[key].default_value = value
bpy.context.view_layer.update()
shown = [o for o in bpy.data.objects if o.type == "MESH" and not o.hide_render]
points = [o.matrix_world @ Vector(c) for o in shown for c in o.bound_box]
low = Vector([min(p[i] for p in points) for i in range(3)])
high = Vector([max(p[i] for p in points) for i in range(3)])
print("@@BOUNDS", [round(c, 3) for c in low], [round(c, 3) for c in high], len(shown))
a, e = math.radians(azimuth), math.radians(float(os.environ.get("HEIGHT_ANGLE", "15")))
direction = Vector((math.sin(a) * math.cos(e), -math.cos(a) * math.cos(e), math.sin(e)))
camera = bpy.data.objects.new("camera", bpy.data.cameras.new("camera"))
scene.collection.objects.link(camera)
camera.data.angle = math.radians(float(os.environ.get("FOV", "35")))
camera.rotation_euler = (-direction).to_track_quat("-Z", "Y").to_euler()
bpy.context.view_layer.update()
# As the icons of ADS: at most 85 % of the width and 65 % of the height, centred, standing near the lower edge
import numpy
vertices = []
for o in shown:
    v = numpy.empty(len(o.data.vertices) * 3); o.data.vertices.foreach_get("co", v)
    m = numpy.array(o.matrix_world); vertices.append(v.reshape(-1, 3) @ m[:3, :3].T + m[:3, 3])
vertices = numpy.concatenate(vertices)
WIDTH, HEIGHT, BOTTOM = map(float, os.environ.get("BOX", "0.846 0.646 0.985").split())
centre, rotation = (low + high) / 2, numpy.array(camera.rotation_euler.to_matrix())
local, tan = (vertices - numpy.array(centre)) @ rotation, math.tan(camera.data.angle / 2)
def box(distance):          # left, right, bottom, top as shares of the picture, 0 = its middle
    x, y = (local[:, k] / (distance - local[:, 2]) / tan / 2 for k in (0, 1))
    return x.min(), x.max(), y.min(), y.max()
near, far = local[:, 2].max() * 1.05, (high - low).length * 40
for _ in range(60):
    distance = (near + far) / 2
    x0, x1, y0, y1 = box(distance)
    if x1 - x0 > WIDTH or y1 - y0 > HEIGHT: near = distance
    else: far = distance
camera.location = centre + direction * distance
camera.data.shift_x, camera.data.shift_y = (x0 + x1) / 2, y0 + BOTTOM - 0.5
scene.camera = camera
world = bpy.data.worlds.new("world"); scene.world = world; world.use_nodes = True
background = world.node_tree.nodes["Background"]
def light(sky, suns):       # sky (r, g, b), suns (degrees to the right of the camera, height, strength)
    background.inputs[0].default_value = (*sky, 1); background.inputs[1].default_value = 1
    for ob in [o for o in scene.collection.objects if o.type == "LIGHT"]:
        bpy.data.objects.remove(ob, do_unlink=True)
    for angle, height, energy in suns:
        sun = bpy.data.objects.new("sun", bpy.data.lights.new("sun", "SUN")); sun.data.energy = energy; sun.data.angle = 0.2
        b, h = math.radians(azimuth + angle), math.radians(height)
        toward = Vector((math.sin(b) * math.cos(h), -math.cos(b) * math.cos(h), math.sin(h)))
        sun.rotation_euler = toward.to_track_quat("Z", "Y").to_euler()
        scene.collection.objects.link(sun)
scene.render.engine = "CYCLES"; scene.cycles.samples = int(os.environ.get("SAMPLES", "48")); scene.cycles.device = "CPU"; scene.cycles.use_denoising = True
scene.view_settings.view_transform = "Standard"
scene.render.film_transparent = True
scene.render.resolution_x = scene.render.resolution_y = size
SUNS = [(a, h) for h in (10, 45, 80) for a in (-120, -80, -40, 0, 40, 80, 120)]
if os.environ.get("CALIBRATE"):     # one picture for each light, to fit their strength to the icons of ADS
    scene.render.image_settings.color_depth = "16"
    for i, (sky, suns) in enumerate([((0.5, 0.5, 0.5), [])] + [((0, 0, 0), [(a, h, 1.5)]) for a, h in SUNS]):
        light(sky, suns); scene.render.filepath = "%s_%d.png" % (target[:-4], i); bpy.ops.render.render(write_still=True)
else:
    # Strengths fitted to the icons of the tri-wall box and the M60 of ADS, rendered with the same lights
    light((0.17, 0.17, 0.17), [(-80, 10, 0.92), (0, 10, 0.4), (80, 10, 0.5), (120, 10, 3.3)])
    scene.render.filepath = target
    bpy.ops.render.render(write_still=True)
print("@@DONE", target)
