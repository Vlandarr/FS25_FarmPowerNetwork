"""Pictures as DXT5 or DXT1 (without transparency) with mipmaps, for icons_dxt5.py, make_em150.py and make_water_pump.py.
The game complains about ours in BC7."""
import io, struct
import numpy as np
from PIL import Image


def shrink(image):
    a = np.asarray(image, float)
    alpha = a[..., 3:]
    a = np.concatenate([a[..., :3] * alpha, alpha], -1)
    a = (a[0::2, 0::2] + a[1::2, 0::2] + a[0::2, 1::2] + a[1::2, 1::2]) / 4
    a[..., :3] /= np.maximum(a[..., 3:], 1e-6)
    return Image.fromarray(np.clip(a, 0, 255).round().astype("uint8"), "RGBA")


def to_565(c):
    return np.clip((c * (31, 63, 31) / 255).round(), 0, (31, 63, 31)).astype(int)


def from_565(q):
    r, g, b = q[..., 0], q[..., 1], q[..., 2]
    return np.stack([r << 3 | r >> 2, g << 2 | g >> 4, b << 3 | b >> 2], -1).astype(float)


STEPS = np.array([0, 1, 1 / 3, 2 / 3])          # share of the second colour, by index


def fit_colors(rgb, weight):
    """Two 565 colours and 16 indices for each block of 4 x 4: along the main axis, then least squares, the best kept."""
    total = weight.sum(1, keepdims=True)
    middle = (rgb * weight[..., None]).sum(1) / total
    centred = rgb - middle[:, None]
    axis = np.linalg.eigh(np.einsum("nij,nik,ni->njk", centred, centred, weight))[1][..., -1]
    along = np.einsum("nij,nj->ni", centred, axis)
    seen = np.where(weight > weight.max(1, keepdims=True) * 0.05, along, np.nan)
    first = middle + axis * np.nanmin(seen, 1)[:, None]
    second = middle + axis * np.nanmax(seen, 1)[:, None]
    best = None
    for _ in range(8):
        a, b = to_565(first), to_565(second)
        ca, cb = from_565(a), from_565(b)
        colors = ca[:, None] + (cb - ca)[:, None] * STEPS[None, :, None]
        distance = ((rgb[:, :, None] - colors[:, None]) ** 2).sum(-1)
        index = distance.argmin(-1)
        error = (distance.min(-1) * weight).sum(-1)
        if best is None:
            best = [error, a, b, index]
        else:
            better = error < best[0]
            best = [np.where(better.reshape((-1,) + (1,) * (new.ndim - 1)), new, old) for new, old in zip((error, a, b, index), best)]
        t = STEPS[index]
        aa, bb, ab = (weight * (1 - t) ** 2).sum(1), (weight * t ** 2).sum(1), (weight * t * (1 - t)).sum(1)
        ya = (rgb * (weight * (1 - t))[..., None]).sum(1)
        yb = (rgb * (weight * t)[..., None]).sum(1)
        det = aa * bb - ab ** 2
        ok = det > 1e-6 * (aa + bb) ** 2
        det = np.where(ok, det, 1)[:, None]
        first = np.where(ok[:, None], np.clip((ya * bb[:, None] - yb * ab[:, None]) / det, 0, 255), first)
        second = np.where(ok[:, None], np.clip((yb * aa[:, None] - ya * ab[:, None]) / det, 0, 255), second)
    return best[1:]


def encode(image):
    """Transparency by Pillow, colours by fit_colors: Pillow's own are too coarse for small signs."""
    data = io.BytesIO()
    image.save(data, "DDS", pixel_format="DXT5")
    data = bytearray(data.getvalue())
    a = np.asarray(image, float)
    h, w = a.shape[:2]
    blocks = a.reshape(h // 4, 4, w // 4, 4, 4).swapaxes(1, 2).reshape(-1, 16, 4)
    first, second, index = fit_colors(blocks[..., :3], blocks[..., 3] / 255 + 1e-4)
    out = np.frombuffer(bytes(data[128:]), "uint8").reshape(-1, 16).copy()
    packed = [(c[:, 0] << 11 | c[:, 1] << 5 | c[:, 2]).astype("<u2") for c in (first, second)]
    bits = (index.astype("uint32") << (2 * np.arange(16, dtype="uint32"))).sum(1).astype("<u4")
    out[:, 8:12] = np.stack(packed, 1).astype("<u2").view("uint8").reshape(-1, 4)
    out[:, 12:16] = bits.view("uint8").reshape(-1, 4)
    return bytes(data[:128]) + out.tobytes()


def without_alpha(data):
    """The colour half of DXT5 blocks as DXT1, where the order of the two colours has a meaning."""
    blocks = np.frombuffer(data, "uint8").reshape(-1, 16)[:, 8:].copy()
    first, second = blocks[:, 0:2].copy().view("<u2")[:, 0], blocks[:, 2:4].copy().view("<u2")[:, 0]
    turned, same = first < second, first == second
    blocks[turned, :4] = blocks[turned][:, [2, 3, 0, 1]]
    blocks[turned, 4:] ^= 0x55
    blocks[same, 4:] = 0
    return blocks.tobytes()


def write_dds(image, path, kind="DXT5"):
    image = image.convert("RGBA")
    levels = [encode(image)]
    while min(image.size) > 4:
        image = shrink(image)
        levels.append(encode(image))
    header = bytearray(levels[0][:128])
    assert header[84:88] == b"DXT5"
    if kind == "DXT1":
        levels = [bytes(128) + without_alpha(level[128:]) for level in levels]
        header[84:88] = b"DXT1"
        struct.pack_into("<I", header, 20, len(levels[0]) - 128)
    struct.pack_into("<I", header, 8, struct.unpack_from("<I", header, 8)[0] | 0x20000)
    struct.pack_into("<I", header, 28, len(levels))
    struct.pack_into("<I", header, 108, 0x401008)
    with open(path, "wb") as file:
        file.write(bytes(header) + b"".join(level[128:] for level in levels))
