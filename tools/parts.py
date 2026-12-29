"""Meshes with one texture for everything, for make_water_pump.py and make_chargers.py: the prints of the source keep their
place in it, every paint and metal gets a plain cell in a free corner.

  * Blender (x, y, z) is (x, z, -y) in the game: the front, -Y there, is +Z here.
"""
import math
import bpy
import numpy as np

from shapes import new_mesh

SMALL = 8                       # the map for the gloss is an eighth


def to_game(v):
    v = np.asarray(v, float)
    return np.stack([v[..., 0], v[..., 2], -v[..., 1]], -1)


def to_srgb(c):
    c = np.asarray(c, float)
    return np.where(c <= 0.0031308, c * 12.92, 1.055 * np.maximum(c, 0) ** (1 / 2.4) - 0.055)


class Atlas:
    def __init__(self, slot, printed, size, cells, cell):
        """printed: the material with the picture. size: of the picture, wide and high. cells: their corners, cell: their size."""
        self.slot, self.printed, self.size, self.cells, self.cell = slot, printed, size, cells, cell
        self.paints = {}        # material -> cell, color, smoothness, metal

    def get_paint(self, material):
        if material.name not in self.paints:
            shader = material.node_tree.nodes["Principled BSDF"]
            color = shader.inputs["Base Color"]
            value = color.default_value[:3]
            for link in color.links:                                # two shades of zinc, the middle of them
                if link.from_node.type == "VALTORGB":
                    value = np.mean([e.color[:3] for e in link.from_node.color_ramp.elements], 0)
            self.paints[material.name] = (len(self.paints), to_srgb(value), 1 - shader.inputs["Roughness"].default_value, shader.inputs["Metallic"].default_value)
        return self.paints[material.name][0]

    def get_uv(self, cell):
        (x, y), (wide, high) = self.cells[cell], self.size
        return (x + self.cell / 2) / wide, 1 - (y + self.cell / 2) / high

    def fill(self, diffuse, gloss):
        for cell, color, smooth, metal in self.paints.values():
            x, y = self.cells[cell]
            diffuse[y:y + self.cell, x:x + self.cell] = np.clip(color * 255, 0, 255).round()
            gloss[y // SMALL:(y + self.cell) // SMALL, x // SMALL:(x + self.cell) // SMALL] = (smooth, 1, metal)


class Part:
    """Faces with a corner of their own for every normal and texture coordinate, equal ones joined."""

    def __init__(self, atlas):
        self.atlas = atlas
        self.p, self.n, self.uv, self.faces = [], [], [], []

    def add(self, points, normals, uv, faces):
        start = sum(len(p) for p in self.p)
        self.p.append(np.asarray(points, float))
        self.n.append(np.asarray(normals, float))
        self.uv.append(np.broadcast_to(np.asarray(uv, float), (len(points), 2)))
        self.faces.append(np.asarray(faces, int) + start)

    def add_object(self, name, is_local=False, takes=lambda material: True, lift=0):
        """takes: which materials. lift: m that prints stand off what is behind them, so that they don't flicker."""
        ob = bpy.data.objects[name]
        mesh = ob.evaluated_get(bpy.context.evaluated_depsgraph_get()).to_mesh()
        mesh.calc_loop_triangles()
        matrix = np.eye(4) if is_local else np.array(ob.matrix_world)
        points = np.array([v.co[:] for v in mesh.vertices]) @ matrix[:3, :3].T + matrix[:3, 3]
        layer, p, n, uv = mesh.uv_layers.active.data, [], [], []
        for triangle in mesh.loop_triangles:
            material = mesh.materials[triangle.material_index]
            if not takes(material.name):
                continue
            for loop, vertex in zip(triangle.loops, triangle.vertices):
                is_print = material.name == self.atlas.printed
                n.append(matrix[:3, :3] @ np.array(mesh.corner_normals[loop].vector))
                p.append(points[vertex] + n[-1] * lift if is_print else points[vertex])
                uv.append(tuple(layer[loop].uv) if is_print else self.atlas.get_uv(self.atlas.get_paint(material)))
        self.add(to_game(p), to_game(n), uv, np.arange(len(p)).reshape(-1, 3))

    def revolve(self, profile, cell, count, center=(0, 0, 0), axis=1, smooth=True):
        """profile: (along the axis, radius). Smooth around, and along where smooth says so."""
        a = 2 * math.pi * np.arange(count + 1) / count
        around = np.zeros((count + 1, 3))
        around[:, (axis + 1) % 3], around[:, (axis + 2) % 3] = np.cos(a), np.sin(a)
        along = np.eye(3)[axis]
        steps = [np.array((q[0] - p[0], q[1] - p[1])) for p, q in zip(profile, profile[1:])]
        slopes = [np.array((-s[1], s[0])) / np.linalg.norm(s) for s in steps]        # along, outward
        for i, (p, q) in enumerate(zip(profile, profile[1:])):
            ends = []
            for j in (i, i + 1):
                s = slopes[i]
                if smooth and 0 < j < len(slopes) and slopes[j - 1] @ slopes[j] > 0.5:
                    s = slopes[j - 1] + slopes[j]
                ends.append(s / np.linalg.norm(s))
            points = np.concatenate([along * p[0] + around * p[1], along * q[0] + around * q[1]]) + np.array(center)
            normals = np.concatenate([along * e[0] + around * e[1] for e in ends])
            k = np.arange(count)
            self.add(points, normals, self.atlas.get_uv(cell), np.concatenate([np.stack([k, k + count + 1, k + 1], 1), np.stack([k + 1, k + count + 1, k + count + 2], 1)]))

    def disc(self, center, axis, radius, count, cell=None, uv=None):
        """Faces the direction of the axis. uv: middle and radius in the texture."""
        a = 2 * math.pi * np.arange(count) / count
        points = np.zeros((count, 3))
        points[:, (axis + 1) % 3], points[:, (axis + 2) % 3] = np.cos(a) * radius, np.sin(a) * radius
        coordinates = self.atlas.get_uv(cell) if uv is None else np.stack([uv[0] + points[:, 0] / radius * uv[2], uv[1] + points[:, 1] / radius * uv[3]], 1)
        faces = [(0, k, k + 1) for k in range(1, count - 1)]
        self.add(points + np.array(center), np.tile(np.eye(3)[axis], (count, 1)), coordinates, faces)

    def quad(self, corners, normals, uv):
        self.add(corners, normals, uv, [(0, 1, 2), (0, 2, 3)])

    def box(self, low, high, cell):
        for axis in range(3):
            for sign in (-1, 1):
                u, v = (axis + 1) % 3, (axis + 2) % 3
                corners = np.zeros((4, 3))
                corners[:, axis] = (low, high)[sign > 0][axis]
                for i, (a, b) in enumerate(((0, 0), (1, 0), (1, 1), (0, 1))):
                    corners[i, u], corners[i, v] = (low, high)[a][u], (low, high)[b][v]
                self.quad(corners, np.tile(np.eye(3)[axis] * sign, (4, 1)), self.atlas.get_uv(cell))

    def mesh(self, name, number, density):
        p, n, uv, faces = (np.concatenate(a) for a in (self.p, self.n, self.uv, self.faces))
        n = n / np.linalg.norm(n, axis=1, keepdims=True)
        # Same way round as the normals, no faces without an area
        cross = np.cross(p[faces[:, 1]] - p[faces[:, 0]], p[faces[:, 2]] - p[faces[:, 0]])
        turned = (cross * n[faces].sum(1)).sum(1) < 0
        faces[turned] = faces[turned][:, ::-1]
        faces = faces[np.linalg.norm(cross, axis=1) > 1e-10]
        key = np.concatenate([p.round(6), n.round(3), uv.round(6)], 1)[faces.reshape(-1)]
        _, first, index = np.unique(key, axis=0, return_index=True, return_inverse=True)
        use = faces.reshape(-1)[first]
        assert len(use) < 0x10000
        print("%-14s %5d faces %5d corners" % (name, len(faces), len(use)))
        return new_mesh(name, number, self.atlas.slot, p[use], n[use], np.stack([uv[use, 0], uv[use, 1]], 1), index.reshape(-1, 3), density)
