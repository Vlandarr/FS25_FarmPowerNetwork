"""Reads and writes .i3d.shapes, version 10, for the scripts that make models: meshes, and boxes to run into or to trigger.

  * The cipher is in the importer for Blender (blender_i3d_importer), looked for where Blender keeps its extensions.
  * Boxes hold what the exporter works out for the physics (Bullet). Written again from their size, the twelve boxes of the
    Heizo-ePower come out as the exporter made them, but for bytes it leaves undefined.
"""
import glob, os, struct, sys
import numpy as np

IMPORTER = os.environ.get("I3D_IMPORTER") or (glob.glob(os.path.join(os.environ.get("APPDATA", ""), "Blender Foundation", "Blender", "*",
    "extensions", "user_default", "blender_i3d_importer")) or [""])[-1]
sys.path.append(IMPORTER)
import i3d_shapes_reader as reader


# ---------------------------------------------------------------- meshes
class Mesh:
    """One shape: the bytes of ADS's file with other numbers in them."""

    def __init__(self, data=None):
        if data is None:
            return
        self.data = bytearray(data)
        size = struct.unpack_from("<i", data)[0]
        self.name = data[4:4 + size].decode()
        self.head = (4 + size + 3) // 4 * 4
        at = self.head + 4 + 16                 # id, sphere around it
        corners, subsets, count, options = struct.unpack_from("<4I", data, at)
        assert subsets == 1 and options & 0xFF in (0, 3, 0x83), (self.name, subsets, hex(options))
        at += 20
        at += 16 + (4 if options & 2 else 0)    # the subset, with one density when there are texture coordinates
        size = struct.unpack_from("<H", data, at)[0]
        self.slot = data[at + 2:at + 2 + size].decode()
        at = (at + 2 + size + 3) // 4 * 4
        assert count <= 0x10000
        self.faces = np.frombuffer(data, "<u2", corners, at).reshape(-1, 3).astype(int)
        at = (at + corners * 2 + 3) // 4 * 4
        self.points = at
        self.p = np.frombuffer(data, "<f4", count * 3, at).reshape(-1, 3).astype(float)
        at += count * 12
        self.n = self.t = self.uv = None
        if options & 1:
            self.n = np.frombuffer(data, "<f4", count * 3, at).reshape(-1, 3).astype(float)
            at += count * 12
        if options & 0x80:
            self.t = np.frombuffer(data, "<f4", count * 4, at).reshape(-1, 4).astype(float)
            at += count * 16
        if options & 2:
            self.uv = np.frombuffer(data, "<f4", count * 2, at).reshape(-1, 2).astype(float)
            at += count * 8
        self.end = at

    @property
    def id(self):
        return struct.unpack_from("<I", self.data, self.head)[0]

    def grow(self, factor):
        self.p = self.p * factor
        if self.n is not None:
            self.n = self.n / factor
            self.n /= np.linalg.norm(self.n, axis=1, keepdims=True)
        if self.t is not None:
            self.t[:, :3] *= factor
            self.t[:, :3] /= np.linalg.norm(self.t[:, :3], axis=1, keepdims=True)
        return self

    def sphere(self):
        middle = (self.p.min(0) + self.p.max(0)) / 2
        return [*middle, np.linalg.norm(self.p - middle, axis=1).max()]

    def to_bytes(self):
        data = self.data
        struct.pack_into("<4f", data, self.head + 4, *self.sphere())
        parts = [self.p] + [a for a in (self.n, self.t, self.uv) if a is not None]
        block = b"".join(a.astype("<f4").tobytes() for a in parts)
        assert len(block) == self.end - self.points
        data[self.points:self.end] = block
        return bytes(data)


def new_mesh(name, number, slot, p, n, uv, faces, density):
    """A mesh of our own, laid out like those of the exporter with normals, tangents and one set of texture coordinates."""
    def text(value):
        value = value.encode()
        return value + b"\0" * (-len(value) % 4)
    p, n, uv, faces = (np.array(a) for a in (p, n, uv, faces))
    side = np.where(np.abs(n[:, :1]) > 0.9, np.array([[0.0, 0.0, 1.0]]), np.array([[1.0, 0.0, 0.0]]))
    tangent = np.concatenate([side, np.ones((len(p), 1))], 1)
    data = struct.pack("<i", len(name)) + text(name) + struct.pack("<I", number) + b"\0" * 16
    data += struct.pack("<4If", faces.size, 1, len(p), 0x83, 0)
    data += struct.pack("<4If", 0, len(p), 0, faces.size, density)
    label = struct.pack("<H", len(slot)) + slot.encode()
    data += label + b"\0" * (-len(label) % 4)
    index = faces.astype("<u2").tobytes()
    data += index + b"\0" * (-len(index) % 4)
    data += b"".join(a.astype("<f4").tobytes() for a in (p, n, tangent, uv)) + struct.pack("<I", 0)
    return Mesh(data)


# ---------------------------------------------------------------- boxes of the physics
CORNERS = ((-1, -1, -1), (-1, -1, 1), (-1, 1, -1), (-1, 1, 1), (1, -1, -1), (1, -1, 1), (1, 1, -1), (1, 1, 1))
FACES = ((3, 6, 2), (1, 4, 5), (0, 6, 4), (1, 7, 3), (5, 6, 7), (1, 2, 0), (3, 7, 6), (1, 0, 4), (0, 2, 6), (1, 5, 7), (5, 4, 6), (1, 3, 2))
F = np.float32


def make_tree(points, faces):
    """btQuantizedBvh::buildInternal of Bullet, in its precision: limits, steps and nodes of the tree over the triangles."""
    points, one = np.asarray(points, F), np.ones(3, F)
    low, high = points.min(0) - one, points.max(0) + one

    def get_steps():
        return (np.full(3, 65533, F) / (high - low)).astype(F)

    def pack(point, is_top):
        values = ((point - low) * steps).astype(F)
        return [int(F(v + F(1))) | 1 if is_top else int(v) & 0xFFFE for v in values]

    def unpack(values):
        return (np.array(values, F) / steps + low).astype(F)

    steps = get_steps()
    low = np.minimum(low, unpack(pack(low, False)) - one)
    steps = get_steps()
    high = np.maximum(high, unpack(pack(high, True)) + one)
    steps = get_steps()
    leaves = []
    for number, face in enumerate(faces):
        a, b = points[list(face)].min(0), points[list(face)].max(0)
        flat = b - a < F(0.002)
        leaves.append((pack(np.where(flat, a - F(0.001), a).astype(F), False), pack(np.where(flat, b + F(0.001), b).astype(F), True), number))
    nodes = []

    def center(leaf):
        return (F(0.5) * (unpack(leaf[1]) + unpack(leaf[0]))).astype(F)

    def build(start, end):
        count = end - start
        if count == 1:
            nodes.append((*leaves[start][0], *leaves[start][1], leaves[start][2]))
            return
        centers, mean, spread = [center(leaf) for leaf in leaves[start:end]], np.zeros(3, F), np.zeros(3, F)
        for c in centers:
            mean = (mean + c).astype(F)
        mean = (mean * F(1 / count)).astype(F)
        for c in centers:
            spread = (spread + (c - mean) * (c - mean)).astype(F)
        axis = (2 if spread[1] < spread[2] else 1) if spread[0] < spread[1] else (2 if spread[0] < spread[2] else 0)
        split = start
        for i in range(start, end):
            if center(leaves[i])[axis] > mean[axis]:
                leaves[i], leaves[split] = leaves[split], leaves[i]
                split += 1
        if split <= start + count // 3 or split >= end - 1 - count // 3:
            split = start + count // 2
        at, part = len(nodes), leaves[start:end]
        nodes.append(None)
        build(start, split)
        build(split, end)
        nodes[at] = (*np.min([pack(unpack(leaf[0]), False) for leaf in part], 0).tolist(),
            *np.max([pack(unpack(leaf[1]), True) for leaf in part], 0).tolist(), at - len(nodes))
    build(0, len(leaves))
    return low, high, steps, nodes


def box_mesh(name, number, slot, low, high, physics):
    blocks = Blocks()
    blocks.box(low, high, (0.0, 0.0))
    data = blocks.mesh(name, number, slot).to_bytes()
    assert data[-4:] == b"\0" * 4          # no attachments so far
    return Mesh(data[:-4] + physics)


def solid_box(name, number, slot, low, high):
    """For something that stands still. Turn it with its node."""
    points = np.where(np.array(CORNERS) > 0, np.array(high, F), np.array(low, F)).astype(F)
    a, b, steps, nodes = make_tree(points, FACES)
    data = struct.pack("<II", 8, 36) + points.astype("<f4").tobytes() + np.array(FACES, "<u2").tobytes()
    data += struct.pack("<12f", *a, 0, *b, 0, *steps, 0) + struct.pack("<6I", len(nodes), 1, 0, len(nodes) + 1, 0, 1)
    data += b"".join(struct.pack("<6Hi", *node) for node in nodes) + b"\0" * 16
    data += struct.pack("<2I6HI", 0, len(nodes), *nodes[0][:6], 0)
    # What is known of the edges: all of them outer ones at a right angle
    data += struct.pack("<4fII", 1e-4, F(1e-8), F(0.1), F(1e-8), 12, 1) + (b"\x46\0\0\0\0\xe0\0\xe0" * 6 + b"\x43\0\0\xe0\0\xe0\0\0" * 6) + b"\0" * 4
    return box_mesh(name, number, slot, low, high, struct.pack("<III", 1, 1, len(data) + 8) + b"tm\3\0" + struct.pack("<I", len(data) + 8) + data)


def trigger_box(name, number, slot, low, high):
    """For a trigger, or a part of something that moves."""
    low, high = np.array(low, float), np.array(high, float)
    size, middle = high - low, (low + high) / 2
    inertia = np.diag((size @ size - size ** 2) / 12 + middle @ middle) - np.outer(middle, middle)
    margin = min(0.04, size.min() / 10)      # as the exporter; the points lie this far inside
    points = [np.where(np.array(c) > 0, high - margin, low + margin) for c in
        ((-1, 1, -1), (-1, -1, -1), (-1, 1, 1), (1, 1, -1), (1, -1, -1), (-1, -1, 1), (1, 1, 1), (1, -1, 1))]
    data = b"cm\4\0" + struct.pack("<I2f3f", 8, margin, size.prod(), *middle) + inertia.astype("<f4").tobytes() + np.array(points, "<f4").tobytes()
    return box_mesh(name, number, slot, low, high, struct.pack("<III", 1, 2, len(data)) + data)


# ---------------------------------------------------------------- files
def read_shapes(path):
    raw = open(path, "rb").read()
    file = reader.parse_shapes_bytes(raw)
    assert file.header.version == 10
    assert raw == raw[:4] + encrypt(file.header, [(e.type, e.data) for e in file.entities]), "the file can't be written back the same"
    return raw[:4], file.header, {m.id: m for m in (Mesh(e.data) for e in file.entities)}


def encrypt(header, entities):
    """The cipher counts blocks for every piece that is read, so the pieces have to be the same."""
    cipher, offset, out = reader.I3DCipher(header.seed), 0, []
    pieces = [struct.pack("<i", len(entities))]
    for kind, data in entities:
        pieces += [struct.pack("<i", kind), struct.pack("<i", len(data)), data]
    for piece in pieces:
        piece = bytearray(piece)
        offset = cipher.process(piece, offset)
        out.append(bytes(piece))
    return b"".join(out)


def write_shapes(path, first, header, meshes):
    data = first + encrypt(header, [(1, m.to_bytes() if m.n is not None else bytes(m.data)) for m in meshes])
    open(path, "wb").write(data)


# ---------------------------------------------------------------- plain surfaces
class Blocks:
    """Boxes and squares for the coarser levels."""

    def __init__(self):
        self.p, self.n, self.uv, self.faces = [], [], [], []

    def square(self, corners, normal, uv):
        start = len(self.p)
        a, b, c = (np.array(corners[i], float) for i in (0, 1, 2))
        if np.dot(np.cross(b - a, c - a), normal) < 0:
            corners, uv = corners[::-1], uv[::-1]
        self.p += corners
        self.n += [normal] * 4
        self.uv += uv
        self.faces += [(start, start + 1, start + 2), (start, start + 2, start + 3)]

    def box(self, low, high, uv, skip=()):
        """uv: one point for all, or a function (axis, sign, point) for each corner."""
        for axis in range(3):
            for sign in (-1, 1):
                if (axis, sign) in skip:
                    continue
                u, v = [i for i in range(3) if i != axis]
                corners = []
                for x, y in ((0, 0), (1, 0), (1, 1), (0, 1)):
                    corner = [0, 0, 0]
                    corner[axis], corner[u], corner[v] = (low, high)[sign > 0][axis], (low, high)[x][u], (low, high)[y][v]
                    corners.append(tuple(corner))
                self.square(corners, tuple(float(sign) if i == axis else 0.0 for i in range(3)),
                    [uv(axis, sign, c) if callable(uv) else uv for c in corners])

    def mesh(self, name, number, slot):
        return new_mesh(name, number, slot, self.p, self.n, self.uv, self.faces, 0.4)
