"""Builds one game model from the source .blend files and exports it with the GIANTS exporter.

  blender -b --disable-autoexec -P tools/build_models.py -- <folder with copies of the .blend files> <work folder> <product>
  product: pack, packPallet, cabinet, cabinetTransport, skid, skidTransport, inverter, inverterTransport,
           inverterLarge, inverterLargeTransport, heizoEPower, usedOilGenerator
           and those of SMALL: written by export_i3d.py, so any Python with bpy will do, without the exporter

The source files are only read. finish_models.py turns the export into models/<product>.i3d.

  * Materials without a texture share one small palette texture, so a pack is drawn with
    two materials instead of twelve. The palette is written to <work folder>/palette.json.
  * Lettering is a separate mesh (<name>Print), it is drawn as a decal.
  * <name>_lod0.._lod2 are grouped by finish_models.py.
  * One pack mesh serves all slots. It is exported once (packSource), the slots are empty nodes.
  * Blender (x, y, z) is (x, z, -y) in the game: the front, -Y here, is +Z there.
"""
import bpy, json, math, os, sys, addon_utils
from importlib import import_module
from mathutils import Matrix, Vector

SRC, WORK, PRODUCT = sys.argv[sys.argv.index("--") + 1:][:3]
SMALL = ("packSmall", "packPalletSmall", "cabinetSmall", "cabinetSmallTransport", "hybridInverter", "hybridInverterGround", "hybridInverterTransport")
PALETTE = "psaPaletteSmall" if PRODUCT in SMALL else "psaPalette"      # those came later and have a palette of their own
PALETTE_CELLS = 16
SCREEN_REPEAT = 4      # holes of the screens: the texture shows this many repeats of the original

TEXTURED = {   # source material -> material in the game
    "Storage | BP-50 casing": "psaCasing", "Storage | 52S pressed lid": "psaLid",
    "Shipping | kiln-dried spruce": "psaWood", "Shipping | Kraft fibreboard": "psaFibreboard",
    "Storage | Air intake screen": "psaScreenLight", "Storage | Equipment mesh": "psaScreenDark",
    "Storage | Perforated steel": "psaScreenSteel",
    "PV | Equipment mesh": "psaScreenDark", "PV | Fan": "psaFan", "Shipping | Inverter ticket 100 kW": "psaTicket", "Shipping | Inverter ticket 350 kW": "psaTicketLarge",
    "Storage | BP-15 casing": "psaCasingSmall", "Storage | BP-15 pressed lid": "psaLidSmall",
    "PV | Pearl arc": "psaHybridCover", "PV | Silver arc": "psaHybridCover", "Shipping | Inverter ticket 12 kW": "psaTicketSmall",
    "psaLampGreen": "psaLampGreen", "psaLampRed": "psaLampRed",
}
DECALS = {"Shipping | Handling print": "psaHandling", "Storage | 52S module data": "psaPackPrint", "Storage | 52S pack print": "psaPackPrint", "CHP | Labels": "psaHeizoPrint", "Oil unit | Equipment labels": "psaOilPrint",
    "Storage | Cabinet 90 kWh legends": "psaCabinetSmallPrint", "PV | Hybrid labels": "psaHybridPrint"}
LABELS = ("Shipping | Load identification", "Shipping | BP-15 load identification")
GROUP_PALLET, MASK_PALLET = "0x10004", "0xfe3ffb83"
GROUP_FLOOR, MASK_FLOOR = "0x10000", "0xfe3dfb83"
GROUP_BUILDING, MASK_BUILDING = "0x1034", "0xfffffbff"
GROUP_TRIGGER = "0x20000000"

palette_file = os.path.join(WORK, "paletteSmall.json" if PRODUCT in SMALL else "palette.json")
palette = json.load(open(palette_file)) if os.path.exists(palette_file) else []
created = []


def open_source(name):
    bpy.ops.wm.open_mainfile(filepath=os.path.join(SRC, name + ".blend"), load_ui=False)


def base_name(material):
    head, _, tail = material.name.rpartition(".")
    return head if tail.isdigit() and len(tail) == 3 else material.name


def game_material(name):
    material = bpy.data.materials.get(name)
    if material is None:
        # finish_models.py replaces the contents. The exporter would merge materials that look
        # the same, so each has its own colour until then.
        material = bpy.data.materials.new(name)
        material["materialSlotName"] = name     # by this the game finds what takes a chosen colour
        material.use_nodes = True
        node = next(n for n in material.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
        node.inputs["Base Color"].default_value = [*((sum(map(ord, name)) * k % 97) / 97 for k in (1, 7, 31)), 1]
    return material


def palette_index(material):
    node = next(n for n in material.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    entry = [round(c, 4) for c in node.inputs["Base Color"].default_value[:3]] + \
        [round(node.inputs["Metallic"].default_value, 3), round(node.inputs["Roughness"].default_value, 3)]
    if entry not in palette:
        palette.append(entry)
    return palette.index(entry)


def target_material(material, print_name, label_name):
    """Material in the game, whether it is lettering, and the palette cell."""
    name = base_name(material)
    if name in DECALS:
        return DECALS[name], True, None
    if name in ("Storage | Screen print", "PV | Screen print"):
        return print_name, True, None
    if name in LABELS:
        return label_name, False, None
    if name in TEXTURED:
        return TEXTURED[name], False, None
    if name.startswith(OIL) and name[len(OIL):] in OIL_PAINT:
        return "psaPaint", False, None
    assert not any(n.type == "TEX_IMAGE" for n in material.node_tree.nodes), name
    return PALETTE, False, palette_index(material)


def link(ob):
    bpy.context.scene.collection.objects.link(ob)
    created.append(ob)
    return ob


def attach(ob, parent):
    if parent is not None:
        bpy.context.view_layer.update()
        matrix = ob.matrix_world.copy()
        ob.parent = parent
        ob.matrix_parent_inverse = Matrix()
        ob.matrix_world = matrix


def empty(name, parent, position=(0, 0, 0)):
    ob = link(bpy.data.objects.new(name, None))
    ob.matrix_world = Matrix.Translation(position)
    attach(ob, parent)
    return ob


def sticker_boxes(ob, mesh):
    """World boxes of the two unreadable paper stickers in the cooling compartment. Vlandarr wants them gone."""
    if not ob.name.endswith(("_liquidChiller", "_highVoltageControl")):
        return []
    boxes = []
    for polygon in mesh.polygons:
        if base_name(mesh.materials[polygon.material_index]) == "Storage | Paper" and polygon.area > (0.0014 if PRODUCT in SMALL else 0.003):
            points = [ob.matrix_world @ mesh.vertices[v].co for v in polygon.vertices]
            boxes.append([(min(p[i] for p in points) - 0.002, max(p[i] for p in points) + 0.002) for i in range(3)])
    assert len(boxes) == 1, (ob.name, len(boxes))
    return boxes


def on_sticker(points, boxes):
    return any(all(low <= p[i] <= high for p in points for i, (low, high) in enumerate(box)) for box in boxes)


def visual(name, sources, parent, origin=(0, 0, 0), print_name=None, label_name=None, lods=(), instance_of=None):
    """Joins the sources into <name>_lod0 (and coarser copies) and <name>Print."""
    import bmesh
    depsgraph = bpy.context.evaluated_depsgraph_get()
    parts = {False: [], True: []}        # (vertices, normals, uvs, material) of every triangle
    for ob in sources:
        mesh = bpy.data.meshes.new_from_object(ob.evaluated_get(depsgraph), preserve_all_data_layers=True, depsgraph=depsgraph)
        matrix = Matrix.Translation([-c for c in origin]) @ ob.matrix_world
        mirrored = matrix.determinant() < 0
        normal_matrix = matrix.to_3x3().inverted().transposed()
        mesh.calc_loop_triangles()
        uv = mesh.uv_layers.active.data
        screen = [uv[i].uv for t in mesh.loop_triangles for i in t.loops if mesh.materials[t.material_index] is not None
                  and TEXTURED.get(base_name(mesh.materials[t.material_index]), "").startswith("psaScreen")]
        uv_origin = [round((min(c[i] for c in screen) + max(c[i] for c in screen)) / 2) for i in (0, 1)] if screen else (0, 0)
        if screen:
            print("@@SCREEN", ob.name, [round(max(c[i] for c in screen) - min(c[i] for c in screen), 1) for i in (0, 1)])
        targets = [target_material(s, print_name, label_name) for s in mesh.materials]
        low = Vector([min(v.co[i] for v in mesh.vertices) for i in range(3)])
        size = [max(max(v.co[i] for v in mesh.vertices) - low[i], 1e-6) for i in range(3)]
        stickers, removed = sticker_boxes(ob, mesh), 0
        for triangle in mesh.loop_triangles:
            if stickers and base_name(mesh.materials[triangle.material_index]) in ("Storage | Paper", "Storage | Ink") \
                    and on_sticker([ob.matrix_world @ mesh.vertices[v].co for v in triangle.vertices], stickers):
                removed += 1
                continue
            material, is_decal, cell = targets[triangle.material_index]
            loops = list(triangle.loops)
            if mirrored:
                loops.reverse()
            axis = max(range(3), key=lambda i: abs(triangle.normal[i]))
            u, v = [i for i in range(3) if i != axis]
            corners = []
            for loop in loops:
                co = mesh.vertices[mesh.loops[loop].vertex_index].co
                if cell is None:
                    coord = tuple(uv[loop].uv)
                    if material.startswith("psaScreen"):
                        coord = tuple((c - o) / SCREEN_REPEAT for c, o in zip(coord, uv_origin))
                else:   # anywhere inside the palette cell, but not all in one point
                    coord = ((cell % PALETTE_CELLS + 0.3 + 0.4 * (co[u] - low[u]) / size[u]) / PALETTE_CELLS,
                             1 - (cell // PALETTE_CELLS + 0.3 + 0.4 * (co[v] - low[v]) / size[v]) / PALETTE_CELLS)
                corners.append((matrix @ co, (normal_matrix @ mesh.corner_normals[loop].vector).normalized(), coord))
            parts[is_decal].append((material, corners))
        if stickers:
            print("@@STICKER", ob.name, removed)
        bpy.data.meshes.remove(mesh)

    result = []
    for is_decal, triangles in parts.items():
        if not triangles:
            continue
        # Shared corners are welded, otherwise the coarser meshes would fall apart.
        index, vertices, faces, coords, normals, slots, names = {}, [], [], [], [], [], []
        for material, corners in triangles:
            face = []
            for co, normal, coord in corners:
                key = tuple(round(c, 5) for c in co)
                if key not in index:
                    index[key] = len(vertices)
                    vertices.append(co)
                face.append(index[key])
            if len(set(face)) < 3:
                continue
            if material not in names:
                names.append(material)
            faces.append(face)
            slots.append(names.index(material))
            coords += [c[2] for c in corners]
            normals += [c[1] for c in corners]
        mesh = bpy.data.meshes.new(name)
        mesh.from_pydata(vertices, [], faces)
        layer = mesh.uv_layers.new(name="UVMap")
        for i, coord in enumerate(coords):
            layer.data[i].uv = coord
        for material in names:
            mesh.materials.append(game_material(material))
        for polygon, slot in zip(mesh.polygons, slots):
            polygon.material_index = slot
            polygon.use_smooth = True
        mesh.normals_split_custom_set([tuple(n) for n in normals])
        ob = link(bpy.data.objects.new(name + ("Print" if is_decal else "_lod0"), mesh))
        ob.matrix_world = Matrix.Translation(origin)
        attach(ob, parent)
        ob["i3D_castsShadows"] = ob["i3D_receiveShadows"] = not is_decal
        if is_decal:
            ob["i3D_decalLayer"] = 1
        result.append(ob)
        print("@@MESH", ob.name, len(faces), names)
        for level, count in enumerate(lods if not is_decal else (), 1):
            copy = link(bpy.data.objects.new("%s_lod%d" % (name, level), mesh.copy()))
            copy.matrix_world = Matrix.Translation(origin)
            attach(copy, parent)
            modifier = copy.modifiers.new("decimate", "DECIMATE")
            modifier.ratio = min(1, count / len(faces))
            modifier.use_collapse_triangulate = True
            with bpy.context.temp_override(object=copy, active_object=copy):
                bpy.ops.object.modifier_apply(modifier=modifier.name)
            # The normals of the full mesh no longer fit and would shade flat sheets like barrels
            if "custom_normal" in copy.data.attributes:
                copy.data.attributes.remove(copy.data.attributes["custom_normal"])
            copy.data.set_sharp_from_angle(angle=math.radians(30))
            print("@@LOD", copy.name, len(copy.data.polygons))
    return result


def box(name, parent, low, high, group=None, mask=None, **flags):
    corners = [(x, y, z) for x in (low[0], high[0]) for y in (low[1], high[1]) for z in (low[2], high[2])]
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(corners, [], [(0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3)])
    mesh.uv_layers.new(name="UVMap")
    mesh.materials.append(game_material("psaHelper"))
    ob = link(bpy.data.objects.new(name, mesh))
    attach(ob, parent)
    for key in ("static", "dynamic", "kinematic", "compound", "compoundChild", "trigger"):
        ob["i3D_" + key] = flags.get(key, False)
    ob["i3D_collision"] = group is not None
    if group is not None:
        ob["i3D_collisionFilterGroup"], ob["i3D_collisionFilterMask"] = group, mask
    ob["i3D_nonRenderable"] = True
    ob["i3D_castsShadows"] = ob["i3D_receiveShadows"] = False
    ob["i3D_cpuMesh"] = flags.get("cpuMesh", False)
    return ob


def body(name, low, high):
    return box(name, None, low, high, GROUP_PALLET, MASK_PALLET, dynamic=True, compound=True)


def solid(name, parent, low, high):
    return box(name, parent, low, high, GROUP_PALLET, MASK_PALLET, compoundChild=True)


def world(ob):
    """matrix_world is not kept up to date for hidden objects."""
    matrix = ob.matrix_basis if ob.parent is None else world(ob.parent) @ ob.matrix_parent_inverse @ ob.matrix_basis
    return matrix.copy()


def bounds(ob):
    points = [world(ob) @ Vector(c) for c in ob.bound_box]
    return [min(p[i] for p in points) for i in range(3)], [max(p[i] for p in points) for i in range(3)]


def belt_mesh(name, parent, boxes):
    """Tension belts read this mesh: one box around everything they go over. A narrow load on a wide deck needs one for each."""
    low = [min(b[0][i] for b in boxes) for i in range(3)]
    high = [max(b[1][i] for b in boxes) for i in range(3)]
    return box(name, parent, low, high, cpuMesh=True)


def areas(root, half_x, half_y, margin, height):
    """Areas for placing: clearing, leveling, free space. Named as in the placeable XMLs."""
    x, y = half_x + margin, half_y + margin
    for name in ("clearArea", "levelArea"):
        start = empty(name, root, (-x, y, 0))
        empty(name + "Width", start, (x, y, 0))
        empty(name + "Height", start, (-x, -y, 0))
    start = empty("testArea", root, (-half_x, half_y, 0))
    empty("testAreaEnd", start, (half_x, -half_y, height))
    start = empty("tipOcclusionArea", root, (-half_x, half_y, 0))
    empty("tipOcclusionAreaEnd", start, (half_x, -half_y, 0))


def triggers(root, half_x, half_y):
    box("infoTrigger", root, (-half_x - 1.5, -half_y - 1.5, 0), (half_x + 1.5, half_y + 1.5, 2.5), GROUP_TRIGGER, "0x100000", static=True, trigger=True)


def shown_meshes(prefix=""):
    """Meshes of the model itself: no collision guides, no studio, nothing made here."""
    return [o for o in bpy.data.objects if o.type == "MESH" and not o.hide_render and o not in created
            and not o.name.startswith("Studio") and o.name.startswith(prefix)]


def objects(*names):
    return [bpy.data.objects[n] for n in names]


def load_pack():
    """The BP-50 or BP-15 as on the pallets, the newest of the pack models."""
    before = set(bpy.data.objects)
    with bpy.data.libraries.load(os.path.join(SRC, PACK_FILES % 1 + ".blend")) as (source, target):
        target.objects = [PACK_NAME]
    pack = target.objects[0]
    bpy.context.scene.collection.objects.link(pack)
    pack.parent = None
    pack.matrix_world = Matrix()
    bpy.context.view_layer.update()
    for ob in set(bpy.data.objects) - before - {pack}:
        ob.hide_render = True
    return pack


def pack_visual(parent, name="visual"):
    visual(name, [load_pack()], parent, print_name="psaPackSmallPrint" if PRODUCT in SMALL else "psaPackPrint", lods=(700, 60))


def slots(root, positions):
    pack_visual(empty("packSource", root), "packMesh")
    for i, position in enumerate(positions, 1):
        empty("pack%02d" % i, root, position)


def pallet_body(name, deck_low, deck_high):
    """The top of the deck. As on the game's own pallets it is well above the forks: they carry the
    pallet with the joint (dynamicMount#jointTransY) and must not press against its collision."""
    return body(name, (deck_low[0], deck_low[1], deck_high[2] - FORK_GAP), deck_high)


def pallet_parts(root, deck_low, deck_high):
    """Everything below is solid for all but forks, over the full width as on the game's own pallets.
    With solid blocks most forks of the game do not fit in, they are wider apart than the openings.
    The trigger is smaller than the pallet: it is only mounted once the forks are well inside."""
    middle = (deck_low[0] + deck_high[0]) / 2
    top = deck_high[2] - FORK_GAP
    for i, (x1, x2) in enumerate(((deck_low[0], middle), (middle, deck_high[0])), 1):
        box("floorCollision%02d" % i, root, (x1, deck_low[1], 0), (x2, deck_high[1], top), GROUP_FLOOR, MASK_FLOOR, compoundChild=True)
    inset_x, inset_y = (deck_high[0] - deck_low[0]) * 0.125, (deck_high[1] - deck_low[1]) * 0.125
    box("dynamicMountTrigger", root, (deck_low[0] + inset_x, deck_low[1] + inset_y, deck_low[2] * 0.55),
        (deck_high[0] - inset_x, deck_high[1] - inset_y, deck_low[2]), GROUP_TRIGGER, "0x20000", kinematic=True, trigger=True)


# ---------------------------------------------------------------- products
PACK_FILES, PACK_NAME = ("BatteryPack_BP15_Pallet_%d", "batteryPack16S") if PRODUCT in SMALL else ("BatteryPack_52S_Pallet_%d", "batteryPack52S")
# Solid part of the pack, and with its handles and plugs
PACK_SOLID = ((-0.264, -0.282, 0), (0.264, 0.282, 0.176)) if PRODUCT in SMALL else ((-0.396, -0.5, 0), (0.396, 0.462, 0.224))
PACK_WHOLE = ((-0.27, -0.352, 0), (0.27, 0.287, 0.176)) if PRODUCT in SMALL else ((-0.4, -0.54, 0), (0.4, 0.47, 0.224))
PACK_WRAPPED = ((-0.29, -0.37), (0.29, 0.306)) if PRODUCT in SMALL else ((-0.41, -0.57), (0.41, 0.49))


def build_pack():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    root = body("batteryPackComponent", *PACK_SOLID)
    pack_visual(root)
    belt_mesh("beltPackage", root, [PACK_WHOLE])


def build_pack_pallet():
    open_source(PACK_FILES % 3)
    deck = bounds(bpy.data.objects["palletCollision_deck"])
    root = pallet_body("packPalletComponent", *deck)
    positions = [tuple(bpy.data.objects[PACK_NAME + n].matrix_world.translation) for n in ("", "_02", "_03")]
    pads = [o for o in bpy.data.objects if o.name.startswith("shipping_basePad")]       # the pack on the pallet stands on it
    visual("pallet", objects("euroPallet") + pads, root, lods=(400, 120))
    pallet_parts(root, *deck)
    slots(root, positions)
    (x1, y1, _), (x2, y2, height) = PACK_SOLID
    gap = positions[1][2] - positions[0][2] - height
    for i, (x, y, z) in enumerate(positions, 1):
        solid("col_pack%d" % i, root, (x1, y1, z), (x2, y2, z + height + (gap if i < 3 else 0)))
        belt_mesh("beltPackage%d" % i, root, [((*PACK_WRAPPED[0], deck[0][2]), (*PACK_WRAPPED[1], z + height + 0.026))])
    for count in (1, 2, 3):
        if count != 3:
            # The packaging of the smaller pallets comes from their own files
            names = []
            with bpy.data.libraries.load(os.path.join(SRC, PACK_FILES % count + ".blend")) as (source, target):
                target.objects = [n for n in source.objects if n.startswith("shipping_")]
            kit = [o for o in target.objects if o.type == "MESH"]
            for ob in kit:
                bpy.context.scene.collection.objects.link(ob)
            bpy.context.view_layer.update()
        else:
            kit = [o for o in bpy.data.objects if o.name.startswith("shipping_") and o.type == "MESH" and o.name in ALL_AT_START]
        kit = [o for o in kit if not o.name.startswith("shipping_basePad")]
        spacers = [o for o in kit if "separators" in o.name]
        if spacers:
            visual("spacers%d" % count, spacers, root, lods=(100 * (count - 1), 24 * (count - 1)))
        # Its lettering is a mesh of its own, so the packaging is a group
        label = ("psaLabelSmall%d" if PRODUCT in SMALL else "psaLabel%d") % count
        visual("wrapMesh%d" % count, [o for o in kit if o not in spacers], empty("wrap%d" % count, root), label_name=label, lods=(800, 450))


def far_visuals(root, sources, print_name, count, blocks):
    """What is left of a cabinet or skid from afar: farShell, the closed outside in one mesh without anything behind the doors,
    and farBox, a few plain blocks in its colours. finish_models.py puts them beside everything that is seen up close.
    blocks: (low, high, source material)"""
    for ob in visual("farShell", sources, root, print_name=print_name, lods=(count,)):
        if ob.name == "farShell_lod0":
            created.remove(ob)
            bpy.data.objects.remove(ob)
    bpy.data.objects["farShell_lod1"].name = "farShell"
    far_box("farBox", root, blocks)


def far_box(name, root, blocks):
    parts = []
    for low, high, material in blocks:
        corners = [(x, y, z) for x in (low[0], high[0]) for y in (low[1], high[1]) for z in (low[2], high[2])]
        mesh = bpy.data.meshes.new("block")
        # No bottom, it is never seen
        mesh.from_pydata(corners, [], [(0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (1, 5, 7, 3)])
        mesh.uv_layers.new(name="UVMap")
        mesh.materials.append(bpy.data.materials[material])
        ob = bpy.data.objects.new("block", mesh)
        bpy.context.scene.collection.objects.link(ob)
        parts.append(ob)
    bpy.context.view_layer.update()
    visual(name, parts, root)
    for ob in parts:
        bpy.data.objects.remove(ob)


def inverter_blocks(low, high, front, offset=(0, 0, 0), deck=None):
    """Dark case with the light cover on its front; on a pallet with tray and lid."""
    def moved(low, high, material):
        return [c + o for c, o in zip(low, offset)], [c + o for c, o in zip(high, offset)], material
    blocks = [moved(low, high, "PV | Basalt"), moved((front[0], low[1] - 0.02, front[1]), (front[2], low[1], front[3]), "PV | Powder")]
    if deck is not None:
        wood, board = "Shipping | kiln-dried spruce", "Shipping | Kraft fibreboard"
        x, y = deck
        blocks += [((-x, -0.4, 0), (x, 0.4, 0.14), wood), ((low[0] - 0.02, -y, 0.14), (high[0] + 0.02, y, 0.18), board),
                   ((low[0] - 0.02, -y, high[2]), (high[0] + 0.02, y, high[2] + 0.04), board)]
    return blocks


def split_cables(ob, packs):
    """Cuts the joined cables of one stack into the parts that come and go with the packs.
    Returns {(first, last): object}, counted from 1, and None: what belongs to the rack and always stays."""
    import bmesh
    from mathutils.bvhtree import BVHTree
    mesh = bpy.data.meshes.new_from_object(ob.evaluated_get(bpy.context.evaluated_depsgraph_get()))
    bm = bmesh.new()
    bm.from_mesh(mesh)
    bm.transform(ob.matrix_world)
    islands, seen = [], set()
    for face in bm.faces:
        if face in seen:
            continue
        island, stack = [], [face]
        seen.add(face)
        while stack:
            current = stack.pop()
            island.append(current)
            for edge in current.edges:
                for other in edge.link_faces:
                    if other not in seen:
                        seen.add(other)
                        stack.append(other)
        islands.append(island)

    heights = [(bounds(p)[0][2], bounds(p)[1][2]) for p in packs]
    cables, small = [], []
    for island in islands:
        verts = list({v for f in island for v in f.verts})
        low, high = min(v.co.z for v in verts), max(v.co.z for v in verts)
        if len(verts) < 48 and high - low < 1:
            small.append((island, verts))       # plug, clip or tag
            continue
        touched = [i for i, (a, b) in enumerate(heights, 1) if low < b and high > a]
        if len(verts) < 48:
            key = None                          # conduit on the rack
        elif high - low > 1:
            key = (len(packs), len(packs))      # from the controller past all packs to the top one
        else:
            key = (touched[0], touched[-1])
            assert touched[-1] - touched[0] <= 1, (ob.name, low, high)
        tree = BVHTree.FromPolygons([v.co for v in verts], [[verts.index(v) for v in f.verts] for f in island])
        cables.append([key, island, tree])
    groups = {}
    for key, island, _ in cables:
        groups.setdefault(key, []).extend(f.index for f in island)
    for island, verts in small:
        nearest = min(cables, key=lambda c: min(c[2].find_nearest(v.co)[3] for v in verts))
        groups[nearest[0]].extend(f.index for f in island)

    result = {}
    for key, faces in groups.items():
        part = bm.copy()
        part.faces.ensure_lookup_table()
        keep = set(faces)
        bmesh.ops.delete(part, geom=[f for f in part.faces if f.index not in keep], context="FACES")
        data = mesh.copy()
        part.to_mesh(data)
        part.free()
        result[key] = link(bpy.data.objects.new("cablePart", data))
    bm.free()
    bpy.context.view_layer.update()
    print("@@CABLES", ob.name, sorted((k or (0, 0), len(v)) for k, v in groups.items()))
    return result


def panel_visuals(root, ob, chiller_front):
    """The blue rotary switch as a node of its own, and a node on the front of the climate control.
    Returns the parts of the control panel that stay."""
    import bmesh
    mesh = bpy.data.meshes.new_from_object(ob.evaluated_get(bpy.context.evaluated_depsgraph_get()))
    is_switch = [base_name(m) in ("Storage | Blue", "Storage | Cyan") for m in mesh.materials]
    result = []
    name, ob.name = ob.name, ob.name + "_source"
    for wanted, part_name in ((True, "switchPart"), (False, "part" + name)):
        part = bmesh.new()
        part.from_mesh(mesh)
        bmesh.ops.delete(part, geom=[f for f in part.faces if is_switch[f.material_index] != wanted], context="FACES")
        data = mesh.copy()
        part.to_mesh(data)
        part.free()
        new = link(bpy.data.objects.new(part_name, data))
        new.matrix_world = ob.matrix_world
        result.append(new)
    bpy.context.view_layer.update()
    low, high = bounds(result[0])
    assert high[0] - low[0] < 0.07 and high[2] - low[2] < 0.07, (low, high)
    origin = ((low[0] + high[0]) / 2, high[1], (low[2] + high[2]) / 2)
    pivot = empty("powerSwitch", root, origin)
    visual("powerSwitchVisual", [result[0]], pivot, origin)
    bpy.data.objects.remove(result[0])
    empty("climatePanel", root, chiller_front)
    return result[1]


def cable_visuals(root, stacks):
    """One node for every link: packCables<first>_<last>, slots counted over all stacks. Returns the parts that stay."""
    fixed, before = [], 0
    for ob, packs in stacks:
        parts = split_cables(ob, packs)
        fixed += [parts.pop(None)] if None in parts else []
        for (first, last), part in sorted(parts.items()):
            visual("packCables%02d_%02d" % (before + first, before + last), [part], root)
            bpy.data.objects.remove(part)
        before += len(packs)
    return fixed


CABINET_BODY = ((-0.645, -0.634, 0), (0.645, 0.634, 2.28))


CABINET_PITCH, CABINET_MORE = 0.251, 2       # from pack to pack; two more than in the source


def islands_of(bm):
    seen, result = set(), []
    for vertex in bm.verts:
        if vertex in seen:
            continue
        island, stack = [], [vertex]
        seen.add(vertex)
        while stack:
            current = stack.pop()
            island.append(current)
            for edge in current.link_edges:
                other = edge.other_vert(current)
                if other not in seen:
                    seen.add(other)
                    stack.append(other)
        result.append(island)
    return result


def extend_cabinet():
    """Two more packs on the free rails at the top. The fire protection there makes room, and the pads on the free
    rails. The links go on in the same way, and the upper end of the cables moves up with its gland."""
    import bmesh
    bpy.data.objects.remove(bpy.data.objects["A_fireProtection"])
    top = bpy.data.objects["A_lfpPack06"]
    below = bpy.data.objects["A_lfpPack05"]
    assert abs(world(top).translation.z - world(below).translation.z - CABINET_PITCH) < 1e-3
    for i in range(1, CABINET_MORE + 1):
        copy = top.copy()
        copy.name = "A_lfpPack%02d" % (6 + i)
        bpy.context.scene.collection.objects.link(copy)
        copy.matrix_world = Matrix.Translation((0, 0, i * CABINET_PITCH)) @ world(top)
    for name in ("A_rackRails", "A_packJumpers"):
        ob = bpy.data.objects[name]
        ob.data = ob.data.copy()
        matrix = world(ob)
        bm = bmesh.new()
        bm.from_mesh(ob.data)
        bm.transform(matrix)
        for island in islands_of(bm):
            low, high = min(v.co.z for v in island), max(v.co.z for v in island)
            materials = {base_name(ob.data.materials[f.material_index]) for v in island for f in v.link_faces}
            if name == "A_rackRails":
                if low > 1.6 and materials == {"Storage | Seal rubber"}:
                    bmesh.ops.delete(bm, geom=island, context="VERTS")
            elif low > 1.55:        # upper end
                for vertex in island:
                    vertex.co.z += CABINET_MORE * CABINET_PITCH
            elif low > 1.3:         # link from pack 5 to 6, with its tag
                faces = list({f for v in island for f in v.link_faces})
                for i in range(1, CABINET_MORE + 1):
                    new = bmesh.ops.duplicate(bm, geom=faces)["geom"]
                    bmesh.ops.translate(bm, vec=(0, 0, i * CABINET_PITCH), verts=[g for g in new if isinstance(g, bmesh.types.BMVert)])
        bm.transform(matrix.inverted())
        bm.to_mesh(ob.data)
        bm.free()
    bpy.context.view_layer.update()


def build_cabinet():
    open_source("BatteryCabinet_LFP")
    extend_cabinet()
    root = empty("batteryCabinet", None)
    areas(root, 0.65, 0.65, 0.15, 2.3)
    box("cabinetCollision", root, *CABINET_BODY, GROUP_BUILDING, MASK_BUILDING, static=True)
    triggers(root, 0.65, 0.65)
    meshes = shown_meshes("A_")
    door_parts = [o for o in meshes if "Door_" in o.name]
    packs = sorted((o for o in meshes if o.name.startswith("A_lfpPack")), key=lambda o: o.name)
    inside = [o for o in meshes if any(c.name.endswith("Rack and cooling") for c in o.users_collection) and o not in packs and o.name != "A_packJumpers"]
    visual("housing", [o for o in meshes if o not in door_parts + packs + inside and o.name != "A_packJumpers"], root, print_name="psaCabinetPrint", lods=(3000, 500))
    fixed = cable_visuals(root, [(bpy.data.objects["A_packJumpers"], packs)])
    control = next(o for o in inside if o.name.endswith("_highVoltageControl"))
    inside.remove(control)
    fixed.append(panel_visuals(root, control, (-0.495, -0.545, 1.655)))
    visual("interior", inside + fixed, root, print_name="psaCabinetPrint", lods=(1500, 300))
    for part in fixed:
        bpy.data.objects.remove(part)
    light = "Storage | Light grey powder coat"
    far_visuals(root, [o for o in meshes if o not in packs + inside and o.name != "A_packJumpers"], "psaCabinetPrint", 3000,
        [((-0.64, -0.56, 0.1), (0.64, 0.56, 2.24), light), ((-0.645, -0.6, 0.02), (0.645, 0.56, 0.1), light), ((-0.645, -0.634, 2.24), (0.645, 0.634, 2.28), light)])
    for name, node in (("coolingDoor", "A_coolingDoor"), ("rackDoor", "A_rackDoor")):
        origin = tuple(bpy.data.objects[node].matrix_world.translation)
        pivot = empty(name, root, origin)
        visual(name + "Visual", [o for o in door_parts if o.name.startswith(node)], pivot, origin, print_name="psaCabinetPrint", lods=(900, 60))
    slots(root, [tuple(o.matrix_world.translation) for o in packs])


def build_cabinet_transport():
    open_source("BatteryCabinet_LFP_Palletized")
    deck = bounds(bpy.data.objects["palletCollision_deck"])
    root = pallet_body("cabinetTransportComponent", *deck)
    pallet_parts(root, *deck)
    solid("col_load", root, (-0.66, -0.66, deck[1][2]), (0.66, 0.66, 2.57))
    belt_mesh("beltPackage", root, [deck, ((-0.68, -0.68, 0.2), (0.68, 0.68, 2.577))])
    empty("mountPoint", root, (0, deck[0][1] - 0.02, 1.25))
    meshes = shown_meshes()
    visual("transport", meshes, root, print_name="psaCabinetPrint", label_name="psaLabel6", lods=(4500,))
    board, light = "Shipping | Kraft fibreboard", "Storage | Light grey powder coat"
    far_box("transportBox", root, [((-0.72, -0.72, 0), (0.72, 0.72, 0.2), "Shipping | kiln-dried spruce"), ((-0.65, -0.63, 0.2), (0.65, 0.63, 2.45), light),
        ((-0.68, -0.68, 2.43), (0.68, 0.68, 2.57), board)] + [((min(x, x + 0.13 * s), min(y, y + 0.13 * t), 0.2), (max(x, x + 0.13 * s), max(y, y + 0.13 * t), 2.45), board)
        for x, s in ((-0.665, 1), (0.665, -1)) for y, t in ((-0.665, 1), (0.665, -1))])


FORK_GAP = 0.02         # thickness of the deck's collision: above it is solid for forks
SKID_FORK_HALF = 1.4    # forks fit in this far from the middle, as on the game's 20 ft container
SKID_HALF = (3.029, 1.219)


def skid_visuals(root):
    meshes = shown_meshes()
    packs = sorted((o for o in meshes if o.name.endswith("_52S")), key=lambda o: o.name)
    assert len(packs) == 40
    doors = [o for o in meshes if o.name.startswith("DC_FrontDoor")]
    cables = [o for o in meshes if o.name.endswith("_PackJumpers")]
    inside = [o for o in meshes if o.name.startswith(("rack", "DC_A_")) and o not in packs + cables]
    visual("housing", [o for o in meshes if o not in packs + doors + cables + inside], root, print_name="psaSkidPrint", lods=(12000, 1800))
    fixed = cable_visuals(root, [(bpy.data.objects["rack%02d_PackJumpers" % i], packs[i * 8 - 8:i * 8]) for i in range(1, 6)])
    control = next(o for o in inside if o.name.endswith("_highVoltageControl"))
    inside.remove(control)
    fixed.append(panel_visuals(root, control, (-1.985, -1.065, 1.8)))
    visual("interior", inside + fixed, root, print_name="psaSkidPrint", lods=(4000, 800))
    for part in fixed:
        bpy.data.objects.remove(part)
    light = "Storage | Light grey powder coat"
    far_visuals(root, [o for o in meshes if o not in packs + cables + inside], "psaSkidPrint", 9000,
        [((-3.0, -1.17, 0.17), (3.0, 1.19, 2.86), light), ((-3.029, -1.2, 0), (3.029, 1.219, 0.17), light), ((-3.029, -1.2, 2.8), (3.029, 1.219, 2.896), light)])
    for i in range(1, 7):
        node = "DC_FrontDoor%02d" % i
        origin = tuple(bpy.data.objects[node].matrix_world.translation)
        pivot = empty("door%d" % i, root, origin)
        visual("door%dVisual" % i, [o for o in doors if o.name.startswith(node)], pivot, origin, print_name="psaSkidPrint", lods=(700, 60))
    slots(root, [tuple(o.matrix_world.translation) for o in packs])
    # Below the title of the supervisory panel, on the end of the skid. In the game Z faces the reader, Y is up.
    screen = empty("screen", root, (-2.9535, -0.591, 1.863))
    screen.rotation_euler = (0, 0, -math.pi / 2)
    bpy.context.view_layer.update()


def build_skid():
    open_source("EnergyStorage_40Pack")
    root = empty("batterySkid", None)
    areas(root, *SKID_HALF, 0.2, 2.9)
    box("skidCollision", root, (-3.029, -1.2, 0), (3.029, 1.219, 2.896), GROUP_BUILDING, MASK_BUILDING, static=True)
    triggers(root, *SKID_HALF)
    skid_visuals(root)


def build_skid_transport():
    open_source("EnergyStorage_40Pack")
    hulls = {o.name: bounds(o) for o in bpy.data.objects if o.name.startswith("DC_COL_")}
    for name, (low, high) in hulls.items():
        print("@@HULL", name, [round(c, 3) for c in low], [round(c, 3) for c in high])
    root = body("skidTransportComponent", *hulls.pop("DC_COL_housing"))
    # Like the game's 20 ft container: the ends are solid, the middle is closed for everything but forks
    low, high = hulls["DC_COL_deck"]
    top = high[2] - FORK_GAP
    solid("col_deck", root, (low[0], low[1], top), high)
    solid("col_endL", root, (low[0], low[1], 0), (-SKID_FORK_HALF, high[1], top))
    solid("col_endR", root, (SKID_FORK_HALF, low[1], 0), (high[0], high[1], top))
    # A little off the ground: like the container it stands on its ends, also on a trailer
    box("floorCollision01", root, (-SKID_FORK_HALF, low[1], 0.02), (SKID_FORK_HALF, high[1], top), GROUP_FLOOR, MASK_FLOOR, compoundChild=True)
    box("dynamicMountTrigger", root, (-1.3, low[1] + 0.12, 0.09), (1.3, high[1] - 0.12, low[2]), GROUP_TRIGGER, "0x20000", kinematic=True, trigger=True)
    belt_mesh("beltPackage", root, [((-3.029, -1.219, 0), (3.029, 1.219, 2.896))])
    empty("mountPoint", root, (0, -1.26, 1.3))
    # Charging spot for the skid on a trailer, down to the ground
    skid_visuals(root)


INVERTER_BACK, INVERTER_MIDDLE = 0.163, 0.3205     # rear of the brackets, half of the height
LENSES = {"PV | Lens  /  green": "psaLampGreen", "PV | Offred": "psaLampRed"}


def lamps(root, ob):
    """The four lenses: lit ones as nodes of their own just in front, and dark ones in the housing."""
    import bmesh
    mesh = bpy.data.meshes.new_from_object(ob.evaluated_get(bpy.context.evaluated_depsgraph_get()))
    names = [base_name(m) for m in mesh.materials]
    centers = {}
    for polygon in mesh.polygons:
        if names[polygon.material_index] in LENSES:
            x = (ob.matrix_world @ polygon.center).x
            key = next((k for k in centers if abs(k - x) < 0.02), x)
            centers.setdefault(key, []).append(polygon.index)
    assert len(centers) == 4, list(centers)
    for name, key in zip(("lampPower", "lampRun", "lampGrid", "lampFault"), sorted(centers)):
        part = bmesh.new()
        part.from_mesh(mesh)
        part.faces.ensure_lookup_table()
        keep = set(centers[key])
        lens = LENSES[names[mesh.polygons[centers[key][0]].material_index]]
        assert (lens == "psaLampRed") == (name == "lampFault")
        bmesh.ops.delete(part, geom=[f for f in part.faces if f.index not in keep], context="FACES")
        data = mesh.copy()
        part.to_mesh(data)
        part.free()
        for i in range(len(data.materials)):
            data.materials[i] = game_material(lens)
        new = link(bpy.data.objects.new(name + "Part", data))
        new.matrix_world = Matrix.Translation((0, -0.0004, 0)) @ ob.matrix_world
        bpy.context.view_layer.update()
        visual(name, [new], root)
        bpy.data.objects.remove(new)
    for material in bpy.data.materials:      # switched off
        if base_name(material) in LENSES:
            node = next(n for n in material.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
            color = node.inputs["Base Color"].default_value
            node.inputs["Base Color"].default_value = [c * 0.12 for c in color[:3]] + [1]


def build_inverter():
    open_source("StringInverter_100kW_240V")
    bpy.data.objects["stringInverter100"].location = (0, -INVERTER_BACK, -INVERTER_MIDDLE)
    bpy.context.view_layer.update()
    root = empty("inverter", None)
    box("inverterCollision", root, (-0.575, -0.297, -0.3), (0.575, 0, 0.321), GROUP_BUILDING, MASK_BUILDING, static=True)
    box("infoTrigger", root, (-2, -3, -3), (2, 0, 1.5), GROUP_TRIGGER, "0x100000", static=True, trigger=True)
    lamps(root, bpy.data.objects["PV100_faceHardware"])
    visual("housing", shown_meshes(), root, print_name="psaInverterPrint", lods=(1500,))
    far_box("housingBox", root, inverter_blocks((-0.57, -0.1, 0.02), (0.6, 0.13, 0.64), (-0.58, 0.03, 0.58, 0.64), (0, -INVERTER_BACK, -INVERTER_MIDDLE)))


def build_inverter_transport():
    open_source("StringInverter_100kW_240V_Palletized")
    deck = bounds(bpy.data.objects["palletCollision_deck"])
    root = pallet_body("inverterTransportComponent", *deck)
    pallet_parts(root, *deck)
    solid("col_load", root, (-0.637, -0.181, deck[1][2]), (0.637, 0.181, 0.838))
    belt_mesh("beltPackage", root, [((-0.637, -0.23, 0.1), (0.637, 0.23, 0.843))])
    belt_mesh("beltDeck", root, [((-0.65, -0.4, 0.1), (0.65, 0.4, 0.2))])
    empty("mountPoint", root, (0, -0.21, 0.55))
    visual("transport", shown_meshes(), root, print_name="psaInverterPrint", lods=(2000,))
    far_box("transportBox", root, inverter_blocks((-0.61, -0.12, 0.18), (0.58, 0.13, 0.8), (-0.61, 0.19, 0.54, 0.8), deck=(0.65, 0.18)))


def build_inverter_large():
    open_source("StringInverter_350kW_800V")
    bpy.data.objects["stringInverter350"].location = (0, -0.2, -0.405)
    bpy.context.view_layer.update()
    root = empty("inverterLarge", None)
    box("inverterCollision", root, (-0.53, -0.4, -0.405), (0.53, 0, 0.405), GROUP_BUILDING, MASK_BUILDING, static=True)
    box("infoTrigger", root, (-2, -3, -3), (2, 0, 1.5), GROUP_TRIGGER, "0x100000", static=True, trigger=True)
    lamps(root, bpy.data.objects["PV350_faceHardware"])
    visual("housing", shown_meshes(), root, print_name="psaInverterLargePrint", lods=(1500,))
    far_box("housingBox", root, inverter_blocks((-0.51, -0.17, 0.02), (0.52, 0.18, 0.81), (-0.45, 0.07, 0.53, 0.81), (0, -0.2, -0.405)))


def build_inverter_large_ground():
    """The inverter as in Vlandarr's model, on its own four feet. Until 0.1.0.28 it hung on a frame made here."""
    open_source("StringInverter_350kW_800V")
    root = empty("inverterLargeGround", None)
    areas(root, 0.54, 0.22, 0.1, 0.82)
    box("inverterCollision", root, (-0.53, -0.2, 0), (0.53, 0.2, 0.81), GROUP_BUILDING, MASK_BUILDING, static=True)
    triggers(root, 0.54, 0.22)
    lamps(root, bpy.data.objects["PV350_faceHardware"])
    visual("housing", shown_meshes(), root, print_name="psaInverterLargePrint", lods=(1500,))
    far_box("housingBox", root, inverter_blocks((-0.51, -0.17, 0.02), (0.52, 0.18, 0.81), (-0.45, 0.07, 0.53, 0.81)))


def build_inverter_large_transport():
    open_source("StringInverter_350kW_800V_Palletized")
    deck = bounds(bpy.data.objects["palletCollision_deck"])
    root = pallet_body("inverterLargeTransportComponent", *deck)
    pallet_parts(root, *deck)
    solid("col_load", root, (-0.556, -0.22, deck[1][2]), (0.556, 0.22, 1.009))
    belt_mesh("beltPackage", root, [((-0.556, -0.235, 0.1), (0.556, 0.235, 1.015))])
    belt_mesh("beltDeck", root, [((-0.6, -0.4, 0.1), (0.6, 0.4, 0.2))])
    empty("mountPoint", root, (0, -0.24, 0.6))
    visual("transport", shown_meshes(), root, print_name="psaInverterLargePrint", lods=(2000,))
    far_box("transportBox", root, inverter_blocks((-0.51, -0.17, 0.18), (0.52, 0.18, 0.97), (-0.45, 0.24, 0.53, 0.97), deck=(0.6, 0.22)))


def build_heizo():
    """Service side to the front (-Y here), receiving grate at the back. The doors do not open."""
    open_source("Heizo_ePower_50_120")
    for ob in list(bpy.data.objects):   # the nodes made here get the same names
        ob.name = "source_" + ob.name
    names = {o: o.name[7:] for o in bpy.data.objects}
    # The cover strips between the panels lie in the same plane as the posts behind them and would flicker
    panels, moved = bpy.data.objects["source_HP_InsulatedPanels"], 0
    for vertex in panels.data.vertices:
        point = panels.matrix_world @ vertex.co
        if -0.862 < point.x < -0.668 and abs(point.y) > 1.368:
            point.y += math.copysign(0.004, point.y)
            vertex.co = panels.matrix_world.inverted() @ point
            moved += 1
    assert moved > 0
    root = empty("heizoEPower", None)
    low, high = (-3.88, -2.55, 0), (3.88, 4.35, 5)          # with ash bin and grate
    for name, margin in (("clearArea", 0.4), ("levelArea", 0.8)):
        start = empty(name, root, (low[0] - margin, high[1] + margin, 0))
        empty(name + "Width", start, (high[0] + margin, high[1] + margin, 0))
        empty(name + "Height", start, (low[0] - margin, low[1] - margin, 0))
    for name in ("testArea", "tipOcclusionArea"):
        start = empty(name, root, (low[0], high[1], 0))
        empty(name + "End", start, (high[0], low[1], high[2] if name == "testArea" else 0))
    guides = [o for o in bpy.data.objects if o.parent is not None and names.get(o.parent) == "collisions"]
    assert len(guides) == 13, len(guides)
    for guide in guides:
        flags = ("0x8", "0x1") if names[guide] == "tipCollision" else (GROUP_BUILDING, MASK_BUILDING)
        name = names[guide] if names[guide].endswith("Collision") else names[guide] + "Collision"
        if names[guide] == "ashTubeCollision":        # lies at an angle
            points = [Vector(c) for c in guide.bound_box]
            ob = box(name, root, [min(p[i] for p in points) for i in range(3)], [max(p[i] for p in points) for i in range(3)], *flags, static=True)
            ob.matrix_world = world(guide)
        else:
            box("bodyCollision" if names[guide] == "collision" else name, root, *bounds(guide), *flags, static=True)
    box("infoTrigger", root, (low[0] - 1.5, low[1] - 1.5, 0), (high[0] + 1.5, high[1] + 1.5, 2.5), GROUP_TRIGGER, "0x100000", static=True, trigger=True)
    station = empty("sellingStation", root)
    box("exactFillRootNode", station, *bounds(bpy.data.objects["source_exactFillRootNode"]), "0x40000000", "0x20000000", kinematic=True, compound=True)
    for name, mask in (("baleTrigger", "0x40000"), ("palletTrigger", "0x10000")):
        box(name, station, (-1.5, 1.75, 0), (1.5, 4.25, 2), GROUP_TRIGGER, mask, kinematic=True, compound=True, trigger=True)
    for name in ("unloadTriggerMarker", "unloadTriggerAINode"):
        empty(name, station, world(bpy.data.objects["source_" + name]).translation)
    empty("teleportNode", root, (0, 7, 0))
    box("playerTrigger", root, (2.0, -3.4, 0), (4.0, -1.4, 2), GROUP_TRIGGER, "0x100000", static=True, trigger=True)
    empty("playerTriggerMarker", root, (2.98, -2.2, 0))
    empty("soundNode", root, (0, 0, 1.7))
    empty("smoke", root, world(bpy.data.objects["source_exhaustOutlet"]).translation)
    for ob in visual("warningStripes", shown_meshes("source_warningStripes"), root):
        ob["i3D_castsShadows"], ob["i3D_decalLayer"] = False, 1
    visual("housing", shown_meshes("source_HP_"), root, lods=(9000,))
    dark, green = "CHP | Graphite surround", "CHP | Leaf green cabinet"
    far_box("housingBox", root, [((-3.75, -1.37, 0), (3.75, 1.37, 3.46), dark), ((-3.6, -1.385, 0.2), (-0.88, 1.385, 3.25), green), ((-0.65, -1.385, 0.2), (2.3, 1.385, 3.25), green),
        ((3, -1.2, 0.2), (3.765, 1.2, 3.25), green), ((-0.62, -2.45, 0), (0.72, -1.5, 1.18), dark), ((-0.35, 0.2, 3.45), (-0.02, 0.53, 5), dark), ((0.35, -1.6, 2.8), (0.64, -1.37, 4), dark)])


# Vlandarr's oil burner. Everything red takes the paint chosen in the shop (psaPaint), the rest gets the tones of ADS's equipment
# (objects/fieldServiceSkid): colour, metalness, roughness.
OIL = "Oil unit | "
OIL_PAINT = ("Powder coat", "Tank enamel", "Furnace enamel", "Welded seams", "Dark red seams")
OIL_TONES = {
    "Oxide steel": ((0.0431, 0.0549, 0.0627), 0.45, 0.36), "Black enamel": ((0.0157, 0.0235, 0.0275), 0.45, 0.36),
    "Black rubber": ((0.0118, 0.0157, 0.0157), 0.03, 0.46), "Louver shadow": ((0.0157, 0.0235, 0.0275), 0, 0.8),
    "Anodized aluminium": ((0.251, 0.3294, 0.3804), 0.56, 0.38), "Galvanized hardware": ((0.35, 0.37, 0.38), 0.6, 0.46),
    "Plated fasteners": ((0.35, 0.37, 0.38), 0.7, 0.33), "Stainless": ((0.4196, 0.451, 0.4588), 0.71, 0.29),
    "Natural brass": ((0.5412, 0.3412, 0.1216), 0.66, 0.36), "Copper pipe": ((0.5412, 0.3412, 0.1216), 0.66, 0.36),
    "Safety yellow": ((0.8118, 0.3412, 0.0314), 0.26, 0.36), "Line cover": ((0.0235, 0.0275, 0.0314), 0.05, 0.39),
}
OIL_LOW, OIL_HIGH = (-1.537, -0.458, 0), (1.537, 0.457, 3.327)
OIL_NECK = (1.124, -0.13, 1.102)            # top of the neck, under the cap and its sealing ring
OIL_POCKET = 0.145                          # top of the fork openings


def open_oil_unit():
    open_source("OilRecyclingCenter_250Gal")
    for ob in list(bpy.data.objects):       # the nodes made here get the same names
        ob.name = "source_" + ob.name
    for name, (color, metal, rough) in OIL_TONES.items():
        node = next(n for n in bpy.data.materials[OIL + name].node_tree.nodes if n.type == "BSDF_PRINCIPLED")
        node.inputs["Base Color"].default_value = [*color, 1]
        node.inputs["Metallic"].default_value, node.inputs["Roughness"].default_value = metal, rough


def oil_visuals(root):
    """The body, and the cap by itself, so that it can come off."""
    import bmesh
    whole = bpy.data.objects["source_RC_TankFillCap"]
    cap = whole.copy()
    cap.data = whole.data.copy()
    cap.name = "source_cap"
    bpy.context.scene.collection.objects.link(cap)
    counts = []
    for ob, keeps_cap in ((whole, False), (cap, True)):
        mesh, matrix = bmesh.new(), world(whole)
        mesh.from_mesh(ob.data)
        todo, doomed = set(mesh.faces), []
        while todo:
            piece, stack = set(), [todo.pop()]
            while stack:
                face = stack.pop()
                piece.add(face)
                for edge in face.edges:
                    for other in edge.link_faces:
                        if other in todo:
                            todo.discard(other)
                            stack.append(other)
            is_cap = min((matrix @ v.co).z for f in piece for v in f.verts) > OIL_NECK[2] - 0.0055
            if is_cap != keeps_cap:
                doomed += piece
        bmesh.ops.delete(mesh, geom=doomed, context="FACES")
        counts.append(len(mesh.faces))
        mesh.to_mesh(ob.data)
        mesh.free()
    print("@@CAP", counts)
    # The neck is closed in the model, the cap was never meant to come off: a dark round on it is the opening
    points = [world(whole) @ v.co for v in whole.data.vertices]
    top = max(p.z for p in points)
    radius = max(math.dist(p[:2], OIL_NECK[:2]) for p in points if p.z > top - 0.002)
    print("@@NECK", round(top, 4), round(radius, 4))
    bpy.ops.mesh.primitive_circle_add(vertices=32, radius=radius * 0.8, fill_type="NGON", location=(OIL_NECK[0], OIL_NECK[1], top + 0.0006))
    opening = bpy.context.object
    opening.name = "source_RC_Opening"
    opening.data.materials.append(bpy.data.materials[OIL + "Louver shadow"])
    bpy.context.view_layer.update()
    visual("oilCap", [cap], root, origin=OIL_NECK, lods=(200, 50))
    visual("housing", [o for o in shown_meshes("source_RC_") if o != cap], root, lods=(6000,))
    paint = OIL + "Powder coat"
    far_box("housingBox", root, [((-1.53, -0.39, 2.5), (1.53, 0.45, 3.27), paint), ((-1.39, -0.3, 0.16), (1.39, 0.38, 1.06), OIL + "Tank enamel"), ((-1.39, -0.28, 0), (1.39, 0.36, 0.16), paint)]
        + [((x, y, 0), (x + 0.13, y + 0.12, 2.5), paint) for x in (-1.48, 1.35) for y in (-0.36, 0.32)])
    empty("oilFiller", root, OIL_NECK)


def oil_guides():
    guides = {o.name[len("source_RC_"):]: bounds(o) for o in bpy.data.objects if o.parent is not None and o.parent.name == "source_collisions"}
    assert len(guides) == 17, len(guides)
    return guides


def build_used_oil():
    """Front to -Y with the filler on its right, the metering pump on its left. The menu is at the pump, away from the filler."""
    open_oil_unit()
    root = empty("usedOilGenerator", None)
    for name, margin in (("clearArea", 0.4), ("levelArea", 0.8)):
        start = empty(name, root, (OIL_LOW[0] - margin, OIL_HIGH[1] + margin, 0))
        empty(name + "Width", start, (OIL_HIGH[0] + margin, OIL_HIGH[1] + margin, 0))
        empty(name + "Height", start, (OIL_LOW[0] - margin, OIL_LOW[1] - margin, 0))
    for name in ("testArea", "tipOcclusionArea"):
        start = empty(name, root, (OIL_LOW[0], OIL_HIGH[1], 0))
        empty(name + "End", start, (OIL_HIGH[0], OIL_LOW[1], OIL_HIGH[2] if name == "testArea" else 0))
    for name, (low, high) in oil_guides().items():
        if not name.endswith("Sleeve"):
            box(name if name.endswith("Collision") else name + "Collision", root, low, high, GROUP_BUILDING, MASK_BUILDING, static=True)
    box("infoTrigger", root, (OIL_LOW[0] - 1.5, OIL_LOW[1] - 1.5, 0), (OIL_HIGH[0] + 1.5, OIL_HIGH[1] + 1.5, 2.5), GROUP_TRIGGER, "0x100000", static=True, trigger=True)
    station = empty("sellingStation", root)
    box("exactFillRootNode", station, (-0.2, -0.32, 0.4), (0.2, -0.3, 0.8), "0x40000000", "0x20000000", kinematic=True, compound=True)
    empty("teleportNode", root, (0, -3, 0))
    box("playerTrigger", root, (-2.0, -2.1, 0), (-0.55, -0.46, 2), GROUP_TRIGGER, "0x100000", static=True, trigger=True)
    empty("playerTriggerMarker", root, (-1.11, -1.3, 0))
    empty("soundNode", root, (0, 0, 2.9))
    empty("smoke", root, world(bpy.data.objects["source_heatOutlet"]).translation)
    oil_visuals(root)


def build_used_oil_transport():
    open_oil_unit()
    guides = oil_guides()
    # As on the skid: solid from a little above the forks, the space they use is closed for everything else
    low, high = guides["tankCollision"]
    root = body("usedOilGeneratorTransportComponent", (low[0], low[1], OIL_POCKET + FORK_GAP), high)
    solid("col_heater", root, *guides["heaterCollision"])
    solid("col_support", root, *guides["upperSupport"])
    for name in ("leftPost0", "leftPost1", "rightPost0", "rightPost1", "leftEnd", "rightEnd", "meteringPump"):
        solid("col_" + name, root, *guides[name])
    foot, other = guides["leftFoot"], guides["rightFoot"]
    box("floorCollision01", root, (foot[0][0], foot[0][1], 0.02), (other[1][0], other[1][1], OIL_POCKET + FORK_GAP), GROUP_FLOOR, MASK_FLOOR, compoundChild=True)
    box("dynamicMountTrigger", root, (-1.2, foot[0][1] + 0.05, 0.03), (1.2, foot[1][1] - 0.05, OIL_POCKET), GROUP_TRIGGER, "0x20000", kinematic=True, trigger=True)
    belt_mesh("beltPackage", root, [(OIL_LOW, OIL_HIGH)])
    empty("mountPoint", root, (0, -0.45, 1.35))
    oil_visuals(root)


# ---------------------------------------------------------------- the small set: BP-15, its cabinet and the 12 kW inverter
def rename_source():
    """The nodes made here get the same names."""
    for ob in list(bpy.data.objects):
        if not ob.name.startswith("Studio"):
            ob.name = "source_" + ob.name


def build_cabinet_small():
    """Unlike in the large cabinet, cables and switch are parts of their own already."""
    open_source("BatteryCabinet_BP15_90kWh")
    rename_source()
    root = empty("batteryCabinetSmall", None)
    areas(root, 0.45, 0.43, 0.15, 1.45)
    box("cabinetCollision", root, (-0.45, -0.42, 0), (0.45, 0.425, 1.41), GROUP_BUILDING, MASK_BUILDING, static=True)
    triggers(root, 0.45, 0.43)
    meshes = shown_meshes("source_")
    packs = sorted((o for o in meshes if o.name.startswith("source_pack0")), key=lambda o: o.name)
    cables = [o for o in meshes if o.name.startswith("source_packCables")]
    switch = bpy.data.objects["source_powerSwitch"]
    assert len(packs) == 6 and len(cables) == 7
    door_parts = [o for o in meshes if "Door_" in o.name]
    inside = [o for o in meshes if any(c.name.endswith("Rack and cooling") for c in o.users_collection) and o != switch]
    outside = [o for o in meshes if o not in packs + cables + door_parts + inside + [switch]]
    legends = "psaCabinetSmallPrint"
    visual("housing", outside, root, print_name=legends, lods=(3000, 500))
    visual("interior", inside, root, print_name=legends, lods=(1500, 300))
    for ob in cables:
        visual(ob.name[7:], [ob], root)
    low, high = bounds(switch)
    origin = ((low[0] + high[0]) / 2, high[1], (low[2] + high[2]) / 2)
    visual("powerSwitchVisual", [switch], empty("powerSwitch", root, origin), origin)
    empty("climatePanel", root, (-0.341, -0.352, 1.2))
    light = "Storage | Light grey powder coat"
    far_visuals(root, outside + door_parts, legends, 2500,
        [((-0.446, -0.41, 0.08), (0.446, 0.42, 1.37), light), ((-0.45, -0.33, 0), (0.45, 0.39, 0.08), light), ((-0.45, -0.425, 1.37), (0.45, 0.425, 1.41), light)])
    for name in ("coolingDoor", "rackDoor"):
        origin = tuple(bpy.data.objects["source_" + name].matrix_world.translation)
        visual(name + "Visual", [o for o in door_parts if o.name.startswith("source_A_" + name)], empty(name, root, origin), origin, print_name=legends, lods=(900, 60))
    slots(root, [tuple(o.matrix_world.translation) for o in packs])


def build_cabinet_small_transport():
    open_source("BatteryCabinet_BP15_90kWh_Palletized")
    deck = bounds(bpy.data.objects["palletCollision_deck"])
    root = pallet_body("cabinetSmallTransportComponent", *deck)
    pallet_parts(root, *deck)
    solid("col_load", root, (-0.47, -0.445, deck[1][2]), (0.47, 0.445, 1.672))
    belt_mesh("beltPackage", root, [deck, ((-0.478, -0.453, 0.2), (0.478, 0.453, 1.681))])
    empty("mountPoint", root, (0, deck[0][1] - 0.02, 1.1))
    visual("transport", shown_meshes(), root, print_name="psaCabinetSmallPrint", label_name="psaLabelSmall6", lods=(4000,))
    board, light = "Shipping | Kraft fibreboard", "Storage | Light grey powder coat"
    far_box("transportBox", root, [((-0.5, -0.48, 0), (0.5, 0.48, 0.2), "Shipping | kiln-dried spruce"), ((-0.446, -0.42, 0.2), (0.446, 0.42, 1.57), light),
        ((-0.475, -0.45, 1.56), (0.475, 0.45, 1.672), board)] + [((min(x, x + 0.09 * s), min(y, y + 0.09 * t), 0.2), (max(x, x + 0.09 * s), max(y, y + 0.09 * t), 1.6), board)
        for x, s in ((-0.462, 1), (0.462, -1)) for y, t in ((-0.437, 1), (0.437, -1))])


HYBRID_BACK, HYBRID_MIDDLE = 0.117, 0.304       # rear of the brackets, half of the height
STAND_LIFT, STAND_DEPTH = 0.85, 0.04            # the inverter on its stand, thickness of the posts
STAND_FORWARD = 0.06                            # so that it stands over the middle of its feet


def hybrid_lamps(root, offset):
    """Three light pipes: over the battery (stored power), over the power sign (on) and over the third one (grid). The one over the
    power sign turns red when something is wrong, that one lies in front of the green one."""
    ob = bpy.data.objects["HYB12_indicatorStrip"]
    mesh = ob.data
    pipes = sorted((p for p in mesh.polygons if base_name(mesh.materials[p.material_index]) == "PV | Frosted light pipe"), key=lambda p: (ob.matrix_world @ p.center).x)
    assert len(pipes) == 3
    for name, pipe, lens, gap in (("lampRun", 0, "psaLampGreen", 0.0004), ("lampPower", 1, "psaLampGreen", 0.0004), ("lampGrid", 2, "psaLampGreen", 0.0004), ("lampFault", 1, "psaLampRed", 0.0009)):
        points = [ob.matrix_world @ mesh.vertices[v].co + Vector((0, -gap, 0)) for v in pipes[pipe].vertices]
        data = bpy.data.meshes.new(name)
        data.from_pydata(points, [], [range(len(points))])
        data.uv_layers.new(name="UVMap")
        data.materials.append(game_material(lens))
        new = link(bpy.data.objects.new(name + "Part", data))
        bpy.context.view_layer.update()
        visual(name, [new], root)
        bpy.data.objects.remove(new)
    material = bpy.data.materials["PV | Frosted light pipe"]        # switched off
    next(n for n in material.node_tree.nodes if n.type == "BSDF_PRINCIPLED").inputs["Base Color"].default_value = (0.1, 0.12, 0.115, 1)


def hybrid_blocks(offset, deck=False):
    def moved(low, high, material):
        return [c + o for c, o in zip(low, offset)], [c + o for c, o in zip(high, offset)], material
    blocks = [moved((-0.154, -0.092, 0.059), (0.154, 0.117, 0.605), "PV | Basalt"), moved((-0.162, -0.116, 0.246), (0.162, -0.092, 0.608), "PV | White cover"),
        moved((-0.162, -0.116, 0.057), (0.162, -0.092, 0.244), "PV | Silver cover")]
    if deck:
        wood, board = "Shipping | kiln-dried spruce", "Shipping | Kraft fibreboard"
        blocks += [((-0.4, -0.3, 0), (0.4, 0.3, 0.145), wood), ((-0.202, -0.145, 0.145), (0.202, 0.145, 0.219), board), ((-0.203, -0.146, 0.76), (0.203, 0.146, 0.804), board)]
        blocks += [((min(x, x + 0.05 * s), min(y, y + 0.05 * t), 0.2), (max(x, x + 0.05 * s), max(y, y + 0.05 * t), 0.77), board) for x, s in ((-0.192, 1), (0.192, -1)) for y, t in ((-0.136, 1), (0.136, -1))]
    return blocks


def steel_part(name, blocks, bevel=0.002):
    """Zinc coated profiles made here: (low, high) of each."""
    import bmesh
    bm = bmesh.new()
    for low, high in blocks:
        part = bmesh.ops.create_cube(bm, size=1)["verts"]
        for vertex in part:
            vertex.co = Vector([(a + b) / 2 + c * (b - a) for a, b, c in zip(low, high, vertex.co)])
    if bevel:
        bmesh.ops.bevel(bm, geom=list(bm.edges), offset=bevel, segments=1, affect="EDGES")
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    mesh.uv_layers.new(name="UVMap")
    mesh.materials.append(bpy.data.materials["PV | Zinc coated steel"])
    ob = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(ob)
    bpy.context.view_layer.update()
    return ob


def stand_blocks():
    """Vlandarr's model hangs on a wall. For the ground it gets a stand: two posts of two pieces each, on feet with ground bolts."""
    back = HYBRID_BACK - STAND_FORWARD
    middle, top = back + STAND_DEPTH / 2, STAND_LIFT + 0.615
    blocks = []
    for x in (-0.115, 0.115):
        blocks += [((x - 0.02, back, 0.04), (x + 0.02, back + STAND_DEPTH, top)),
            ((x - 0.025, back - 0.005, 0.68), (x + 0.025, back + STAND_DEPTH + 0.005, 0.8)),           # where the two pieces meet
            ((x - 0.03, middle - 0.24, 0), (x + 0.03, middle + 0.24, 0.04)),                              # foot
            ((x - 0.012, middle - 0.11, 0.04), (x + 0.012, middle + 0.11, 0.1))]
        blocks += [((x - 0.011, middle + y - 0.011, 0.04), (x + 0.011, middle + y + 0.011, 0.055)) for y in (-0.205, 0.205)]
    blocks += [((-0.095, back + 0.005, z), (0.095, back + 0.035, z + 0.04)) for z in (0.3, STAND_LIFT + 0.11, STAND_LIFT + 0.55)]
    return blocks


def place_hybrid(position):
    bpy.data.objects["hybridInverter12"].location = position
    bpy.context.view_layer.update()


def build_hybrid():
    open_source("HybridInverter_12kW")
    offset = (0, -HYBRID_BACK, -HYBRID_MIDDLE)
    place_hybrid(offset)
    root = empty("hybridInverter", None)
    box("inverterCollision", root, (-0.165, -0.234, -0.25), (0.165, 0, 0.304), GROUP_BUILDING, MASK_BUILDING, static=True)
    box("infoTrigger", root, (-2, -3, -3), (2, 0, 1.5), GROUP_TRIGGER, "0x100000", static=True, trigger=True)
    hybrid_lamps(root, offset)
    visual("housing", shown_meshes(), root, lods=(1200,))
    far_box("housingBox", root, hybrid_blocks(offset))


def build_hybrid_ground():
    open_source("HybridInverter_12kW")
    offset = (0, -STAND_FORWARD, STAND_LIFT)
    place_hybrid(offset)
    root = empty("hybridInverterGround", None)
    areas(root, 0.18, 0.24, 0.1, 1.48)
    box("inverterCollision", root, (-0.165, -STAND_FORWARD - 0.117, STAND_LIFT + 0.05), (0.165, 0.097, STAND_LIFT + 0.615), GROUP_BUILDING, MASK_BUILDING, static=True)
    box("standCollision", root, (-0.145, 0.05, 0), (0.145, 0.105, STAND_LIFT + 0.05), GROUP_BUILDING, MASK_BUILDING, static=True)
    box("footCollision", root, (-0.145, -0.163, 0), (0.145, 0.317, 0.05), GROUP_BUILDING, MASK_BUILDING, static=True)
    triggers(root, 0.18, 0.24)
    hybrid_lamps(root, offset)
    stand = steel_part("stand", stand_blocks())
    visual("housing", shown_meshes(), root, lods=(1500,))
    bpy.data.objects.remove(stand)
    zinc = "PV | Zinc coated steel"
    far_box("housingBox", root, hybrid_blocks(offset) + [(low, high, zinc) for low, high in stand_blocks() if high[2] - low[2] > 0.9 or high[1] - low[1] > 0.4])


def build_hybrid_transport():
    open_source("HybridInverter_12kW_Palletized")
    deck = bounds(bpy.data.objects["palletCollision_deck"])
    root = pallet_body("hybridInverterTransportComponent", *deck)
    pallet_parts(root, *deck)
    solid("col_load", root, (-0.2, -0.145, deck[1][2]), (0.2, 0.145, 0.804))
    belt_mesh("beltPackage", root, [((-0.21, -0.172, 0.1), (0.21, 0.172, 0.811))])
    belt_mesh("beltDeck", root, [((-0.4, -0.3, 0.1), (0.4, 0.3, 0.2))])
    empty("mountPoint", root, (0, -0.19, 0.5))
    # Its stand, taken apart, beside it on the deck: only there when it is bought with one
    top, blocks = deck[1][2], []
    for i in range(4):
        blocks.append(((-0.37, 0.18 + i % 2 * 0.045, top + i // 2 * 0.045), (0.37, 0.22 + i % 2 * 0.045, top + 0.04 + i // 2 * 0.045)))
    blocks += [((-0.33, -0.27, top + z), (-0.27, 0.15, top + z + 0.04)) for z in (0, 0.045)]
    parts = steel_part("standParts", blocks)
    straps = steel_part("standStraps", [((x - 0.012, 0.176, top), (x + 0.012, 0.269, top + 0.0885)) for x in (-0.25, 0.25)]
        + [((-0.334, y - 0.012, top), (-0.266, y + 0.012, top + 0.0885)) for y in (-0.2, 0.08)], 0)
    straps.data.materials[0] = bpy.data.materials["Shipping | Spruce green PET"]
    visual("standKit", [parts, straps], root)
    bpy.data.objects.remove(parts)
    bpy.data.objects.remove(straps)
    visual("transport", shown_meshes(), root, lods=(2500,))
    far_box("transportBox", root, hybrid_blocks((0, 0, 0.168), True))


BUILD = {"usedOilGenerator": build_used_oil, "usedOilGeneratorTransport": build_used_oil_transport, "inverterLarge": build_inverter_large, "inverterLargeGround": build_inverter_large_ground, "inverterLargeTransport": build_inverter_large_transport, "heizoEPower": build_heizo, "inverter": build_inverter, "inverterTransport": build_inverter_transport, "pack": build_pack, "packPallet": build_pack_pallet, "cabinet": build_cabinet,
         "cabinetTransport": build_cabinet_transport, "skid": build_skid, "skidTransport": build_skid_transport,
         "packSmall": build_pack, "packPalletSmall": build_pack_pallet, "cabinetSmall": build_cabinet_small, "cabinetSmallTransport": build_cabinet_small_transport,
         "hybridInverter": build_hybrid, "hybridInverterGround": build_hybrid_ground, "hybridInverterTransport": build_hybrid_transport}

# Names in the largest pallet, so that the packaging loaded later is not mistaken for it
ALL_AT_START = set()
if PRODUCT in ("packPallet", "packPalletSmall"):
    open_source(PACK_FILES % 3)
    ALL_AT_START = {o.name for o in bpy.data.objects}
BUILD[PRODUCT]()
if not os.path.exists(palette_file) or json.load(open(palette_file)) != palette:
    json.dump(palette, open(palette_file, "w"))

for ob in list(bpy.data.objects):
    if ob not in created:
        bpy.data.objects.remove(ob, do_unlink=True)

if PRODUCT in SMALL or "--own-exporter" in sys.argv:
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import export_i3d
    export_i3d.write(os.path.join(WORK, PRODUCT + ".i3d"), list(bpy.data.objects))
    sys.exit(0)

addon_utils.enable("io_export_i3d_10_0_2", default_set=True)
dcc = import_module("io_export_i3d_10_0_2.dcc.dccBlender")
def log(tag):
    return lambda message: print(tag, message)
dcc.UIShowError, dcc.UIShowWarning, dcc.UIAddMessage = log("@@ERR"), log("@@WARN"), log("MSG")
dcc.isNodeVisible = lambda node: True      # no 3D viewport in background mode
settings = bpy.context.scene.I3D_UIexportSettings
settings.i3D_exportUseSoftwareFileName = False
settings.i3D_exportFileLocation = os.path.join(WORK, PRODUCT + ".i3d")
settings.i3D_exportRelativePaths = True
settings.i3D_gameLocationDisplay = "C:/Program Files (x86)/Steam/steamapps/common/Farming Simulator 25/"
import_module("io_export_i3d_10_0_2.i3d_export").I3DExportAll()
print("@@DONE", PRODUCT)
