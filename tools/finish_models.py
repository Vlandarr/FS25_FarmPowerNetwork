"""Textures and final i3d files.

  python tools/finish_models.py <folder of the exports> <folder of the extracted PNGs> <texconv.exe>
  python tools/finish_models.py <folder of the exports> <folder of the extracted PNGs> --small

  With --small only the small set of the BP-15, whose textures dds.py writes, without texconv.

  * textures/*.dds: DXT1 or DXT5 with mipmaps. Specular maps hold smoothness, occlusion and metalness.
  * models/<product>.i3d: real materials, <name>_lod0.._lod2 grouped, the pack mesh put into
    every slot, friction as on ADS's packages, which the handling with forks expects.
  * The i3dMappings of the XML files are rewritten: every node that the XML names.
"""
import json, os, re, shutil, subprocess, sys
import xml.etree.ElementTree as ET
import numpy as np
from PIL import Image

EXPORTS, PNG, TEXCONV = sys.argv[1:4]
MOD = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TEXTURES, MODELS = os.path.join(MOD, "textures"), os.path.join(MOD, "models")
TEMP = os.path.join(EXPORTS, "png")
os.makedirs(TEMP, exist_ok=True)

XMLS = {"pack": "packs/batteryPack.xml", "packPallet": "packs/batteryPackPallet.xml",
        "cabinet": "storage/batteryCabinet.xml", "cabinetTransport": "storage/batteryCabinetTransport.xml",
        "skid": "storage/batterySkid.xml", "skidTransport": "storage/batterySkidTransport.xml",
        "inverter": "storage/inverter.xml", "inverterTransport": "storage/inverterTransport.xml",
        "inverterLarge": "storage/inverterLarge.xml", "inverterLargeGround": "storage/inverterLargeGround.xml", "inverterLargeTransport": "storage/inverterLargeTransport.xml",
        "heizoEPower": "productions/heizoEPower.xml", "usedOilGenerator": "productions/usedOilGenerator.xml",
        "usedOilGeneratorTransport": "productions/usedOilGeneratorTransport.xml"}
SMALL = {"packSmall": "packs/batteryPackSmall.xml", "packPalletSmall": "packs/batteryPackSmallPallet.xml",
         "cabinetSmall": "storage/batteryCabinetSmall.xml", "cabinetSmallTransport": "storage/batteryCabinetSmallTransport.xml",
         "hybridInverter": "storage/hybridInverter.xml", "hybridInverterGround": "storage/hybridInverterGround.xml",
         "hybridInverterTransport": "storage/hybridInverterTransport.xml"}
# Vlandarr: twice the distances of ADS's service cart (objects/serviceCart)
DEFAULT_LOD = "0 24 70"
# Cabinet and skid: from the first distance only the closed shell, from the second a few blocks. Everything else, doors and
# packs with it, is in the first level (Vlandarr: doors closed, no interior in LOD1 and LOD2). Inside it only packs and interior have
# a coarser level of their own: 40 packs with every detail are too many.
UNITS = ("cabinet", "cabinetSmall", "skid", "skidTransport")
INNER_LODS = {"interior": "0 10", "packMesh": "0 6"}
NEAR = re.compile(r"housing.*|interior.*|packCables.*|powerSwitch|(cooling|rack)Door|door\d|pack\d\d")
CLIP = {"oilCap": "80", "interior": "50", "packMesh": "50", "packMeshPrint": "15", "packCables": "30", "powerSwitchVisual": "30", "lampPower": "40", "lampRun": "40", "lampGrid": "40", "lampFault": "40"}   # behind doors or small
DEFAULT_CLIP = "250"


# ---------------------------------------------------------------- textures
def to_srgb(c):
    c = np.asarray(c, dtype=float)
    return np.where(c <= 0.0031308, c * 12.92, 1.055 * np.power(np.maximum(c, 0), 1 / 2.4) - 0.055)


def to_image(values):
    return Image.fromarray(np.clip(np.round(values * 255), 0, 255).astype("uint8"))


def surface(smoothness, metalness, size=8):
    image = np.empty((size, size, 3))
    image[:] = (smoothness, 1, metalness)
    return to_image(image)


def save(image, name, is_color, size=None):
    if size is not None and image.size != size:
        image = image.resize(size, Image.LANCZOS)
    image.save(os.path.join(TEMP, name + ".png"))
    JOBS.append((name, is_color))


JOBS = []


def load(name, mode="RGBA"):
    return Image.open(os.path.join(PNG, name)).convert(mode)


def make_palette(name="palette"):
    palette = json.load(open(os.path.join(EXPORTS, name + ".json")))
    assert len(palette) <= 256
    color, gloss = np.zeros((256, 256, 3)), np.zeros((256, 256, 3))
    for i, (r, g, b, metal, rough) in enumerate(palette):
        x, y = i % 16 * 16, i // 16 * 16
        color[y:y + 16, x:x + 16] = to_srgb((r, g, b))
        gloss[y:y + 16, x:x + 16] = (1 - rough, 1, metal)
    save(to_image(color), name + "_diffuse", True)
    save(to_image(gloss), name + "_specular", False)


def make_metal(source, name, size):
    """Colour with metalness in its alpha; roughness follows from it as in the source material."""
    image = load(source + "_BaseMetal.png").resize(size, Image.LANCZOS)
    metal = np.asarray(image)[..., 3] / 255
    rough = np.interp(metal, (0.06, 0.15, 0.28, 0.64), (0.55, 0.31, 0.36, 0.41))
    save(image.convert("RGB"), name + "_diffuse", True)
    save(to_image(np.stack([1 - rough, np.ones_like(metal), metal], -1)), name + "_specular", False)
    save(load(source + "_Normal.png", "RGB"), name + "_normal", False, size)


def make_screen(name, dark, light, metal, rough):
    """Four repeats of the hole pattern, SCREEN_REPEAT in build_models.py."""
    pattern = np.asarray(load("Storage_Perforation.png", "L")) / 255
    pattern = np.tile(pattern, (4, 4))[..., None]
    color = np.array(dark) * (1 - pattern) + np.array(light) * pattern
    save(to_image(to_srgb(color)), name + "_diffuse", True)
    save(surface(1 - rough, metal), name + "_specular", False)


def make_oil_print():
    """The lettering on the tank is white. It gets a dark plate like the others, or it could not be read on light paint."""
    image = np.asarray(load("Unit_plates.png")).copy()
    row = image[1290:1504, 0:1973].astype(float)            # the area of the texture this label uses
    alpha = row[..., 3:] / 255
    row[..., :3] = row[..., :3] * alpha + np.array((20, 24, 27)) * (1 - alpha)
    row[..., 3] = 255
    image[1290:1504, 0:1973] = row.round().astype("uint8")
    save(Image.fromarray(image), "oilPrint_diffuse", True, (1024, 1024))


def write_dds():
    # DXT5 where there is transparency, DXT1 for the rest. The engine turns textures over when it
    # loads them, which it can only do without loss in these formats (not in BC7).
    groups = {}
    for name, is_color in JOBS:
        file = os.path.join(TEMP, name + ".png")
        groups.setdefault("BC3_UNORM" if Image.open(file).mode == "RGBA" else "BC1_UNORM", []).append(file)
    for kind, files in groups.items():
        # Plain values either way: the engine treats diffuse textures as sRGB itself.
        arguments = [TEXCONV, "-nologo", "-y", "-m", "0", "-f", kind, "-if", "BOX", "-o", TEXTURES]
        result = subprocess.run(arguments + files, capture_output=True, text=True)
        assert result.returncode == 0, result.stdout + result.stderr


def make_small_textures():
    """Wood, board, screens, fan and handling print are those of the large set."""
    make_palette("paletteSmall")
    make_metal("BP15_Casing", "casingSmall", (1024, 1024))
    make_metal("BP15_Lid", "lidSmall", (1024, 1024))
    save(load("BP15_Markings.png"), "packSmallPrint_diffuse", True, (1024, 1024))
    save(load("BP15_Cabinet_Markings.png"), "cabinetSmallPrint_diffuse", True, (1024, 1024))
    save(load("HYB12_Artwork.png", "RGB"), "hybrid_diffuse", True, (2048, 2048))
    save(surface(0.67, 0.15), "hybrid_specular", False)
    for i in (1, 2, 3):
        save(load("BP15_Ticket_%d.png" % i, "RGB"), "labelSmall%d_diffuse" % i, True, (1024, 512))
    save(load("ADS_Cabinet_BP15_90kWh_Freight.png", "RGB"), "labelSmall6_diffuse", True, (1024, 512))
    save(load("PV_Ticket_12.png", "RGB"), "ticketSmall_diffuse", True, (1024, 512))
    from dds import write_dds as write
    for name, _ in JOBS:
        image = Image.open(os.path.join(TEMP, name + ".png"))
        write(image, os.path.join(TEXTURES, name + ".dds"), "DXT5" if image.mode == "RGBA" else "DXT1")


def make_textures():
    make_palette()
    make_metal("BP50_Casing", "casing", (1024, 1024))
    make_metal("LFP52S_Lid", "lid", (1024, 1024))
    make_screen("screenLight", (0.223, 0.25, 0.258), (0.745, 0.753, 0.723), 0.22, 0.5)
    make_screen("screenDark", (0.006, 0.009, 0.012), (0.087, 0.112, 0.122), 0.32, 0.52)
    make_screen("screenSteel", (0.032, 0.04, 0.041), (0.651, 0.672, 0.665), 0.42, 0.47)
    save(load("ADS_Spruce_diffuse.png", "RGB"), "wood_diffuse", True, (1024, 1024))
    save(load("ADS_Fibreboard.png", "RGB"), "fibreboard_diffuse", True, (512, 512))
    save(load("ADS_Handling.png"), "handling_diffuse", True, (1024, 256))
    save(load("Pack_markings.png"), "packPrint_diffuse", True, (1024, 1024))
    save(load("ES250_Markings.png"), "cabinetPrint_diffuse", True, (2048, 2048))
    save(load("DC40_Markings.png"), "skidPrint_diffuse", True, (2048, 2048))
    for i in (1, 2, 3, 6):
        save(load("ADS_label_%d.png" % i, "RGB"), "label%d_diffuse" % i, True, (1024, 512))
    save(load("PV_Fan.png", "RGB"), "fan_diffuse", True, (512, 512))
    save(load("PV_Info_100.png"), "inverterPrint_diffuse", True, (2048, 2048))
    save(load("PV_Ticket_100.png", "RGB"), "ticket_diffuse", True, (1024, 512))
    save(load("PV_Info_350.png"), "inverterLargePrint_diffuse", True, (2048, 2048))
    save(load("PV_Ticket_350.png", "RGB"), "ticketLarge_diffuse", True, (1024, 512))
    save(load("HP_plates.png"), "heizoPrint_diffuse", True, (1024, 1024))
    make_oil_print()
    save(surface(0.3, 0), "matte_specular", False)
    write_dds()


# material: (diffuse, specular, normal, alpha blending)
MATERIALS = {
    "psaPalette": ("palette_diffuse", "palette_specular", None, False),
    "psaCasing": ("casing_diffuse", "casing_specular", "casing_normal", False),
    "psaLid": ("lid_diffuse", "lid_specular", "lid_normal", False),
    "psaScreenLight": ("screenLight_diffuse", "screenLight_specular", None, False),
    "psaScreenDark": ("screenDark_diffuse", "screenDark_specular", None, False),
    "psaScreenSteel": ("screenSteel_diffuse", "screenSteel_specular", None, False),
    "psaWood": ("wood_diffuse", "matte_specular", None, False),
    "psaFibreboard": ("fibreboard_diffuse", "matte_specular", None, False),
    "psaHandling": ("handling_diffuse", "matte_specular", None, True),
    "psaPackPrint": ("packPrint_diffuse", "matte_specular", None, True),
    "psaCabinetPrint": ("cabinetPrint_diffuse", "matte_specular", None, True),
    "psaSkidPrint": ("skidPrint_diffuse", "matte_specular", None, True),
    "psaInverterPrint": ("inverterPrint_diffuse", "matte_specular", None, True),
    "psaFan": ("fan_diffuse", "matte_specular", None, False),
    "psaInverterLargePrint": ("inverterLargePrint_diffuse", "matte_specular", None, True),
    "psaHeizoPrint": ("heizoPrint_diffuse", "matte_specular", None, True),
    "psaOilPrint": ("oilPrint_diffuse", "matte_specular", None, True),
    "psaPaint": (None, None, None, False),
    "psaTicketLarge": ("ticketLarge_diffuse", "matte_specular", None, False),
    "psaTicket": ("ticket_diffuse", "matte_specular", None, False),
    "psaLampGreen": (None, None, None, False), "psaLampRed": (None, None, None, False),
    "psaHelper": (None, None, None, False),
    "psaPaletteSmall": ("paletteSmall_diffuse", "paletteSmall_specular", None, False),
    "psaCasingSmall": ("casingSmall_diffuse", "casingSmall_specular", "casingSmall_normal", False),
    "psaLidSmall": ("lidSmall_diffuse", "lidSmall_specular", "lidSmall_normal", False),
    "psaPackSmallPrint": ("packSmallPrint_diffuse", "matte_specular", None, True),
    "psaCabinetSmallPrint": ("cabinetSmallPrint_diffuse", "matte_specular", None, True),
    "psaHybridCover": ("hybrid_diffuse", "hybrid_specular", None, False),
    "psaHybridPrint": ("hybrid_diffuse", "matte_specular", None, False),
    "psaTicketSmall": ("ticketSmall_diffuse", "matte_specular", None, False),
}
for _i in (1, 2, 3, 6):
    MATERIALS["psaLabel%d" % _i] = ("label%d_diffuse" % _i, "matte_specular", None, False)
    MATERIALS["psaLabelSmall%d" % _i] = ("labelSmall%d_diffuse" % _i, "matte_specular", None, False)
# Takes the colour of the shop. Values and files as for ADS's own painted equipment, here in its graphite.
PAINT = {"shader": "$data/shaders/vehicleShader.xml", "detailDiffuse": "$data/shared/detailLibrary/metallic/clear_diffuse.dds",
         "detailNormal": "$data/shared/default_normal.dds", "detailSpecular": "$data/shared/detailLibrary/metallic/clear_specular.dds"}
PAINT_VALUES = {"colorScale": "0.0725 0.0886 0.1128", "smoothnessScale": "0.62", "metalnessScale": "0"}
LIGHT = {"psaLampGreen": "0.05 1 0.25 1", "psaLampRed": "1 0.06 0.03 1"}


# ---------------------------------------------------------------- i3d
def finish(product):
    tree = ET.parse(os.path.join(EXPORTS, product + ".i3d"))
    root = tree.getroot()
    component = root.find("Scene")[0]
    assert len(root.find("Scene")) == 1
    last = [max(int(n.get("nodeId")) for n in component.iter())]

    def node_id():
        last[0] += 1
        return str(last[0])

    files, ids = root.find("Files"), {}
    def file_id(name):
        if name not in ids:
            ids[name] = str(len(ids) + 1)
            ET.SubElement(files, "File", fileId=ids[name], filename=name if name.startswith("$") else "../textures/%s.dds" % name)
        return ids[name]

    for material in root.find("Materials"):
        name, number = material.get("name"), material.get("materialId")
        diffuse, specular, normal, blend = MATERIALS[name]
        material.clear()
        material.attrib.update(name=name, materialId=number)
        if blend:
            material.set("alphaBlending", "true")
        if name in LIGHT:
            material.set("diffuseColor", LIGHT[name])
            material.set("emissiveColor", LIGHT[name])
        if name == "psaPaint":
            material.set("customShaderId", file_id(PAINT["shader"]))
            for key in ("detailDiffuse", "detailNormal", "detailSpecular"):
                ET.SubElement(material, "Custommap", name=key, fileId=file_id(PAINT[key]))
            for key, value in PAINT_VALUES.items():
                ET.SubElement(material, "CustomParameter", name=key, value=value)
        for tag, texture in (("Texture", diffuse), ("Normalmap", normal), ("Glossmap", specular)):
            if texture is not None:
                ET.SubElement(material, tag, fileId=file_id(texture))

    def clip_of(name):
        return next((v for k, v in CLIP.items() if name == k or k == "packCables" and name.startswith(k)), DEFAULT_CLIP)

    # Levels of detail: the group takes the name, so that XML nodes stay the same
    for parent in list(component.iter()):
        for lod0 in [n for n in parent if n.get("name", "").endswith("_lod0") and not n.get("name").endswith("Box_lod0") or n.get("name") == "farBox_lod0"]:
            name = lod0.get("name")[:-5]
            levels = [lod0] + [n for i in (1, 2) for n in parent if n.get("name") == "%s_lod%d" % (name, i)]
            levels += [n for n in parent if n.get("name") == name + "Box_lod0"]         # blocks as the last level
            index = list(parent).index(lod0)
            for level in levels:
                parent.remove(level)
                level.set("clipDistance", clip_of(name))
            if len(levels) == 1:
                lod0.set("name", name)
                parent.insert(min(index, len(parent)), lod0)
                continue
            distances = DEFAULT_LOD.split()[:len(levels)]
            group = ET.Element("TransformGroup", name=name, lodDistance=" ".join(distances), clipDistance=clip_of(name), nodeId=node_id())
            group.extend(levels)
            if lod0.get("translation"):     # all levels sit in the same place
                group.set("translation", lod0.get("translation"))
                for level in levels:
                    level.attrib.pop("translation", None)
            parent.insert(min(index, len(parent)), group)

    source = next((n for n in component if n.get("name") == "packSource"), None)
    if source is not None:
        component.remove(source)
        for slot in component:
            if re.fullmatch(r"pack\d\d", slot.get("name")):
                for part in source:
                    copy = ET.fromstring(ET.tostring(part))
                    for node in copy.iter():
                        node.set("nodeId", node_id())
                        if node.get("name").endswith("Print"):
                            node.set("clipDistance", CLIP["packMeshPrint"])
                    slot.append(copy)
    if product in UNITS:
        near = ET.Element("TransformGroup", name="near", nodeId=node_id())
        for node in [n for n in component if NEAR.fullmatch(n.get("name"))]:
            component.remove(node)
            near.append(node)
        far = {n.get("name"): n for n in component if n.get("name").startswith("far")}
        for node in far.values():
            component.remove(node)
            node.set("clipDistance", DEFAULT_CLIP)
        shell = ET.Element("TransformGroup", name="farUnit", nodeId=node_id())
        shell.extend([far["farShell"]] + ([far["farShellPrint"]] if "farShellPrint" in far else []))
        unit = ET.SubElement(component, "TransformGroup", name="unitLods", lodDistance=DEFAULT_LOD, clipDistance=DEFAULT_CLIP, nodeId=node_id())
        unit.extend([near, shell, far["farBox"]])
        for parent in list(near.iter()):
            for group in [n for n in parent if n.get("lodDistance")]:
                distances = INNER_LODS.get(group.get("name"))
                if distances is not None:
                    group.remove(group[2])
                    group.set("lodDistance", distances)
                    continue
                # Always at its first level here
                shape, index = group[0], list(parent).index(group)
                shape.attrib.update(name=group.get("name"), **({"translation": group.get("translation")} if group.get("translation") else {}))
                parent[index] = shape
    if product in ("pack", "packSmall"):       # what ADS puts into the hands
        parts = [n for n in component if n.get("name") in ("visual", "visualPrint")]
        group = ET.Element("TransformGroup", name="visual", nodeId=node_id())
        for part in parts:
            component.remove(part)
            part.set("name", {"visual": "packMesh", "visualPrint": "packPrint"}[part.get("name")])
            group.append(part)
        component.append(group)

    if component.get("dynamic") == "true":
        component.attrib.update(ccd="true", staticFriction="1", dynamicFriction="1", solverIterationCount="10", clipDistance="300")
        for node in component:
            if node.get("compoundChild") == "true":
                node.set("density", "0.001")
                if node.get("name").startswith("floorCollision"):
                    node.attrib.update(staticFriction="1", dynamicFriction="1")

    ET.indent(tree, "  ")
    target = os.path.join(MODELS, product + ".i3d")
    tree.write(target, encoding="iso-8859-1", xml_declaration=True)
    shutil.copyfile(os.path.join(EXPORTS, product + ".i3d.shapes"), target + ".shapes")
    write_mappings(product, component)


def write_mappings(product, component):
    path = os.path.join(MOD, {**XMLS, **SMALL}[product])
    if not os.path.exists(path):
        print("no", path)
        return
    paths = {}
    def walk(node, prefix):
        for i, child in enumerate(node):
            key = prefix + ("|" if prefix else "") + str(i)
            paths.setdefault(child.get("name"), []).append(key)
            walk(child, key)
    walk(component, "")
    text = open(path, encoding="utf-8").read()
    body = re.sub(r"<i3dMappings>.*?</i3dMappings>", "", text, flags=re.S)
    body = re.sub(r"<!--.*?-->", "", body, flags=re.S)
    used = []
    for key, value in re.findall(r'\b([A-Za-z]*[nN]ode|wrap|spacers|beltMesh|mountPoint|collision|lamp[A-Z][a-z]+|startNode|endNode)="([^"]+)"', body):
        if ">" in value or "&gt;" in value or value.isdigit() or value in used:
            continue
        used.append(value)
    if product in ("pack", "packSmall") and "visual" not in used:
        used.append("visual")
    lines = []
    for name in used:
        assert len(paths.get(name, [])) == 1, "%s: node '%s' found %d times" % (path, name, len(paths.get(name, [])))
        lines.append('        <i3dMapping id="%s" node="0&gt;%s"/>' % (name, paths[name][0]))
    block = "<i3dMappings>\n%s\n    </i3dMappings>" % "\n".join(lines)
    assert text.count("<i3dMappings>") == 1, path
    text = re.sub(r"<i3dMappings>.*?</i3dMappings>", lambda m: block, text, flags=re.S)
    open(path, "w", encoding="utf-8", newline="\n").write(text)
    print(product, len(lines), "mappings")


if __name__ == "__main__":
    is_small = "--small" in sys.argv
    if "--no-textures" not in sys.argv:
        (make_small_textures if is_small else make_textures)()
    for product in SMALL if is_small else XMLS:
        finish(product)
