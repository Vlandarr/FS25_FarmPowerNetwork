"""Writes what build_models.py has built as <product>.i3d and .i3d.shapes, in place of the GIANTS exporter, which only runs
inside Blender on Windows. finish_models.py takes either.

  * Meshes: one part (subset) for each material, normals, tangents (MikkTSpace) and one set of texture coordinates.
  * Boxes with a collision get what the physics needs from shapes.py: solid_box for what stands still, trigger_box for
    triggers and for the parts of something that moves.
  * Nodes may be moved, not turned. Blender (x, y, z) is (x, z, -y) in the game.
"""
import os, struct
import xml.etree.ElementTree as ET
import numpy as np
from mathutils import Matrix

from shapes import Mesh, solid_box, trigger_box, write_shapes

SEED = 0x57                     # of the cipher
CPU_MESH = 0x1000000
FLAGS = ("static", "dynamic", "kinematic", "compound", "compoundChild", "trigger")


def to_game(v):
    v = np.asarray(v, float)
    return np.stack([v[..., 0], v[..., 2], -v[..., 1]], -1)


def number(value):
    text = ("%.6f" % value).rstrip("0").rstrip(".")
    return "0" if text == "-0" else text


def read_corners(ob):
    """Every corner of every triangle: point, normal, tangent and texture coordinates, and the material of the triangle."""
    mesh = ob.data
    mesh.calc_loop_triangles()
    mesh.calc_tangents()
    loops = len(mesh.loops)
    vertex, normal, tangent, sign = np.empty(loops, "i4"), np.empty(loops * 3, "f4"), np.empty(loops * 3, "f4"), np.empty(loops, "f4")
    mesh.loops.foreach_get("vertex_index", vertex)
    mesh.loops.foreach_get("normal", normal)
    mesh.loops.foreach_get("tangent", tangent)
    mesh.loops.foreach_get("bitangent_sign", sign)
    points, uv = np.empty(len(mesh.vertices) * 3, "f4"), np.empty(loops * 2, "f4")
    mesh.vertices.foreach_get("co", points)
    mesh.uv_layers.active.data.foreach_get("uv", uv)
    corners, slots = np.empty(len(mesh.loop_triangles) * 3, "i4"), np.empty(len(mesh.loop_triangles), "i4")
    mesh.loop_triangles.foreach_get("loops", corners)
    mesh.loop_triangles.foreach_get("material_index", slots)
    row = np.concatenate([to_game(points.reshape(-1, 3)[vertex]), to_game(normal.reshape(-1, 3)),
        to_game(tangent.reshape(-1, 3)), sign[:, None], uv.reshape(-1, 2)], 1)
    return row[corners].reshape(-1, 3, 12), slots


def get_density(rows):
    """How dense the texture lies on the part, 1 at the most: a hint for loading textures. Close to what the exporter writes."""
    a, b, c = (rows[:, i] for i in range(3))
    area = np.linalg.norm(np.cross(b[:, :3] - a[:, :3], c[:, :3] - a[:, :3]), axis=1)
    u, v = b[:, 10:] - a[:, 10:], c[:, 10:] - a[:, 10:]
    ratio = np.sqrt(np.abs(u[:, 0] * v[:, 1] - u[:, 1] * v[:, 0]) / np.maximum(area, 1e-12))
    order = np.argsort(ratio)
    share = np.cumsum(area[order])
    return min(1.0, float(ratio[order][np.searchsorted(share, share[-1] * 0.2)]))


def make_mesh(name, ident, ob):
    rows, slots = read_corners(ob)
    parts, vertices, faces, start = [], [], [], 0
    for slot in sorted(set(slots.tolist())):
        part = rows[slots == slot]
        solid = np.linalg.norm(np.cross(part[:, 1, :3] - part[:, 0, :3], part[:, 2, :3] - part[:, 0, :3]), axis=1) > 1e-10
        part = part[solid]
        if not len(part):
            continue
        flat = part.reshape(-1, 12)
        _, first, index = np.unique(np.concatenate([flat[:, :3].round(6), flat[:, 3:10].round(3), flat[:, 10:].round(6)], 1), axis=0, return_index=True, return_inverse=True)
        # In the order in which they come up, which is easier on the graphics card
        order = np.argsort(first)
        place = np.empty(len(order), int)
        place[order] = np.arange(len(order))
        vertices.append(flat[first[order]])
        faces.append(place[index.reshape(-1)] + start)
        parts.append((ob.data.materials[slot], start, len(order), len(flat), get_density(part)))
        start += len(order)
    assert start <= 0x10000, (name, start)
    vertex, index = np.concatenate(vertices), np.concatenate(faces)
    text = name.encode()
    data = struct.pack("<i", len(text)) + text + b"\0" * (-len(text) % 4) + struct.pack("<I", ident) + b"\0" * 16
    data += struct.pack("<5I", len(index), len(parts), len(vertex), 0x83 | (CPU_MESH if ob.get("i3D_cpuMesh") else 0), 0)
    at = 0
    for _, first, count, corners, density in parts:
        data += struct.pack("<4If", first, count, at, corners, density)
        at += corners
    labels = b""
    for material, *_ in parts:
        slot = material.get("materialSlotName", material.name).encode()
        labels += struct.pack("<H", len(slot)) + slot + b"\0" * (len(slot) % 2)
    data += labels + b"\0" * (-len(labels) % 4)
    packed = index.astype("<u2").tobytes()
    data += packed + b"\0" * (-len(packed) % 4)
    for columns in (slice(0, 3), slice(3, 6), slice(6, 10), slice(10, 12)):
        data += vertex[:, columns].astype("<f4").tobytes()
    low, high = vertex[:, :3].min(0), vertex[:, :3].max(0)
    middle = (low + high) / 2
    data = bytearray(data + struct.pack("<I", 0))
    struct.pack_into("<4f", data, 4 + (len(text) + 3) // 4 * 4 + 4, *middle, np.linalg.norm(vertex[:, :3] - middle, axis=1).max())
    result = Mesh()
    result.data, result.n = data, None
    return result, [p[0] for p in parts]


def make_box(name, ident, ob):
    points = to_game([v.co[:] for v in ob.data.vertices])
    material = ob.data.materials[0]
    is_still = ob.get("i3D_static") and not ob.get("i3D_trigger")
    return (solid_box if is_still else trigger_box)(name, ident, material.name, points.min(0), points.max(0)), [material]


def write(path, objects):
    """All of the objects, in the order of their names below each parent."""
    product = os.path.splitext(os.path.basename(path))[0]
    root = ET.Element("i3D", {"xmlns:xsi": "http://www.w3.org/2001/XMLSchema-instance", "name": product, "version": "1.6",
        "xsi:noNamespaceSchemaLocation": "http://i3d.giants.ch/schema/i3d-1.6.xsd"})
    ET.SubElement(ET.SubElement(root, "Asset"), "Export", program="export_i3d.py", version="1.0")
    ET.SubElement(root, "Files")
    materials = ET.SubElement(root, "Materials")
    ET.SubElement(root, "Shapes", externalShapesFile=product + ".i3d.shapes")
    scene = ET.SubElement(root, "Scene")
    ids, meshes, nodes = {}, [], [0]

    def material_id(material):
        if material.name not in ids:
            ids[material.name] = str(len(ids) + 1)
            ET.SubElement(materials, "Material", name=material.name, materialId=ids[material.name])
        return ids[material.name]

    def add(ob, parent):
        nodes[0] += 1
        ident = str(nodes[0])
        local = ob.matrix_basis if ob.parent is None else ob.matrix_parent_inverse @ ob.matrix_basis
        assert all(abs(local[i][j] - Matrix.Identity(3)[i][j]) < 1e-5 for i in range(3) for j in range(3)), ob.name
        node = ET.SubElement(parent, "TransformGroup" if ob.type == "EMPTY" else "Shape", name=ob.name)
        position = to_game(local.translation[:])
        if np.abs(position).max() > 1e-6:
            node.set("translation", " ".join(number(c) for c in position))
        if ob.type == "MESH":
            has_body = bool(ob.get("i3D_collision"))
            mesh, used = (make_box if has_body else make_mesh)(ob.name, len(meshes) + 1, ob)
            meshes.append(mesh)
            node.set("shapeId", str(len(meshes)))
            for flag in FLAGS if has_body else ():
                if ob.get("i3D_" + flag):
                    node.set(flag, "true")
            if has_body:
                node.attrib.update(collisionFilterGroup=ob["i3D_collisionFilterGroup"], collisionFilterMask=ob["i3D_collisionFilterMask"])
            for key in ("castsShadows", "receiveShadows"):
                node.set(key, "true" if ob.get("i3D_" + key, True) else "false")
            if ob.get("i3D_nonRenderable"):
                node.set("nonRenderable", "true")
            if ob.get("i3D_decalLayer"):
                node.set("decalLayer", str(ob["i3D_decalLayer"]))
            node.set("materialIds", ",".join(material_id(m) for m in used))
        node.set("nodeId", ident)
        for child in sorted((o for o in objects if o.parent == ob), key=lambda o: o.name):
            add(child, node)

    for ob in sorted((o for o in objects if o.parent is None), key=lambda o: o.name):
        add(ob, scene)

    class Header:
        seed = SEED

    ET.indent(root, "  ")
    ET.ElementTree(root).write(path, encoding="iso-8859-1", xml_declaration=True)
    write_shapes(path + ".shapes", bytes((10, 0, SEED, 0)), Header, meshes)
    print("@@EXPORT", product, len(meshes), "shapes", nodes[0], "nodes")
