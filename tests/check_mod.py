"""Checks without the game: files, nodes, texts, prices and collisions fit together."""
import glob, os, re, sys
import xml.etree.ElementTree as ET
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
errors = []
def check(ok, *text):
    if not ok:
        errors.append(" ".join(map(str, text)))
def path(p):
    return os.path.join(GAME, p[1:]) if p.startswith("$data/") else os.path.join(ROOT, p)
GAME = os.environ.get("FS25_DIR", "C:/Program Files (x86)/Steam/steamapps/common/Farming Simulator 25")
def exists(p, where):
    """Also the case has to fit: it matters inside a zip. The game's pictures are named .png and are .dds."""
    if p.startswith("$data/"):
        file = os.path.join(GAME, p[1:])
        check(os.path.exists(file) or os.path.exists(file.replace(".png", ".dds")), where, "missing in the game", p)
        return
    folder = ROOT
    for part in p.split("/"):
        check(os.path.isdir(folder) and part in os.listdir(folder), where, "missing file", p)
        folder = os.path.join(folder, part)

mod = ET.parse(path("modDesc.xml")).getroot()
# One file per language, the same languages as ADS (with ADS_DIR: exactly its files)
LANGUAGES = "br cz de en es fi fr hu it kr nl pl pt ru tr uk".split()
prefix = mod.find("l10n").get("filenamePrefix")
files = {os.path.basename(f)[5:-4]: f for f in glob.glob(path(prefix + "_*.xml"))}
check(sorted(files) == LANGUAGES, "languages", sorted(files))
if os.environ.get("ADS_DIR"):
    ads = sorted(os.path.basename(f)[5:-4] for f in glob.glob(os.path.join(os.environ["ADS_DIR"], "translations", "l10n_*.xml")))
    check(ads == LANGUAGES, "languages of ADS", ads)
def load(file):
    raw = open(file, "rb").read()
    check(not raw.startswith(b"\xef\xbb\xbf") and "\ufffd" not in raw.decode("utf-8"), "encoding", file)
    entries = list(ET.fromstring(raw).find("texts"))
    names = [e.get("name") for e in entries]
    check(len(names) == len(set(names)), "text twice", file)
    return {e.get("name"): e.get("text") for e in entries}
texts, files_of_texts = load(files["en"]), files
PLACEHOLDER = r"%%|%[.\d]*[a-z]|%"
for language, file in files.items():
    other = load(file)
    check(list(other) == list(texts), "keys", language, sorted(set(other) ^ set(texts)))
    # Words such as Normal or Boost may be the same, a whole page in English may not
    same = [n for n in other if n.startswith("psa_shop_") and other[n] == texts.get(n)]
    check(language == "en" or len(same) <= 12, "shop texts still in English", language, len(same))
    for name, text in other.items():
        check(text and text.strip() == text, "text without translation", language, name)
        # A single % in English: a text that is shown as it is, so other languages may write "percent"
        wanted, found = re.findall(PLACEHOLDER, texts.get(name, "")), re.findall(PLACEHOLDER, text)
        check(found == wanted or "%" in wanted and [f for f in found if f != "%"] == [f for f in wanted if f != "%"], "different placeholders", language, name)
        if name.startswith("psa_screen_"):          # the 3D font of the skid's screen has no other letters, a line has 24
            check(re.fullmatch(r"[A-Za-z0-9 ,.:!?%&#+-]+", text) and len(text.replace("%s", "100 %")) <= 24, "text for the screen", language, name)
    # Both in one line of the inverter's info box
    check(len(other["psa_box_water"]) + max(len(other["psa_box_" + name]) for name in ("hasPump", "noPower", "grid")) <= 36, "too long for the info box", language)
    # The same for the last line of a storage unit, with one cause. StorageCare shows more than that only when they fit
    for cause in ("noCoolant", "coolantLow", "coolantOld", "filterClogged", "filterMissing", "unbalanced"):
        for label in ("wearHigher", "attention"):
            if label == "wearHigher" or cause not in ("noCoolant", "filterMissing"):        # those always wear the packs
                check(len(other["psa_care_" + label]) + len(other["psa_care_" + cause]) <= 36, "too long for the info box", language, label, cause)
lua = {f: open(f, encoding="utf-8").read() for f in glob.glob(path("scripts/*.lua"))}
markers = open(path("tests/MarkerTest.lua"), encoding="utf-8").read()
for f in glob.glob(path("storage/*.xml")):
    check("<panel " not in open(f, encoding="utf-8").read() or os.path.basename(f)[:-4] + " = {" in markers, "not in MarkerTest.lua", f)
source = re.sub(r"^ *--\[\[.*?^ *--\]\]", "", "\n".join(lua.values()), flags=re.S | re.M)       # without what is commented out
used = set(re.findall(r'"(psa_\w+[a-z0-9A-Z]|input_PSA_\w+)"', source))
# The screen shows the causes in letters of its own (StorageCare.getScreenText)
used |= {n.replace("psa_care_", "psa_screen_") for n in re.findall(r'"(psa_care_\w+)"', re.search(r"function M\.getStatus.*?\nend", source, re.S)[0])}
for name in used:
    check(name in texts, "text missing", name)
items = [i.get("xmlFilename") for i in mod.find("storeItems").iter("storeItem")]
xmls = {i: ET.parse(path(i)).getroot() for i in items}
raw = "\n".join(open(path(i), encoding="utf-8").read() for i in items + ["modDesc.xml", "gui/PowerShopFrame.xml"])
loss = round(float(re.search(r"^M\.TRANSMISSION_LOSS = ([\d.]+)", source, re.M)[1]) * 100)
for language, file in files.items():
    check(re.search(r"(?<!\d)%d ?%%|yüzde %d(?!\d)" % (loss, loss), load(file)["psa_inverter_link"]), "transmission loss", language)
for item, xml in xmls.items():
    check("nverter" not in item or "$l10n_psa_inverter_link" in [f.text for f in xml.iter("function")], item, "says nothing about the transmission loss")
own = set(re.findall(r"\$l10n_(psa_\w+)", re.sub(r"<!--.*?-->", "", raw, flags=re.S)))
for name in own:
    check(name in texts, "text missing", name)
for name in texts:
    check(name in own | used or name.startswith("input_PSA"), "text not used", name)
for s in mod.iter("specialization"):
    if s.get("filename"):
        exists(s.get("filename"), "modDesc")
        check(re.search(r"^%s = " % s.get("className"), open(path(s.get("filename")), encoding="utf-8").read(), re.M), "class", s.get("className"))
exists(mod.findtext("iconFilename"), "modDesc")
types = {t.get("name") for t in mod.iter("type")}

def walk(component):
    result = {}
    def visit(node, key):
        for i, child in enumerate(node):
            result["0>" + (key + "|" if key else "") + str(i)] = child
            visit(child, (key + "|" if key else "") + str(i))
    visit(component, "")
    result["0>"] = component
    return result

for f in glob.glob(path("models/*.i3d")) + [path("materials/ghostMaterials.i3d")]:
    i3d, name = ET.parse(f).getroot(), os.path.basename(f)
    files = {x.get("fileId"): x.get("filename") for x in i3d.find("Files")}
    for x in files.values():
        if x.startswith("$"):
            exists(x, name)
        else:
            check(os.path.exists(os.path.join(os.path.dirname(f), x)), name, "missing", x)
    check(os.path.exists(os.path.join(os.path.dirname(f), i3d.find("Shapes").get("externalShapesFile"))), name, "shapes missing")
    materials = {m.get("materialId") for m in i3d.find("Materials")}
    ids = [n.get("nodeId") for n in i3d.find("Scene").iter() if n.get("nodeId")]
    check(len(ids) == len(set(ids)), name, "node ids twice")
    for shape in i3d.iter("Shape"):
        check(set(shape.get("materialIds").split(",")) <= materials, name, shape.get("name"), "material")
    for m in i3d.find("Materials"):
        for t in m:
            check(t.tag == "CustomParameter" or t.get("fileId") in files, name, "file id")

for item, xml in xmls.items():
    check(xml.get("type") in types, item, "type", xml.get("type"))
    exists(xml.findtext("storeData/image"), item)
    model = xml.findtext("base/filename")
    exists(model, item)
    nodes = walk(ET.parse(path(model)).getroot().find("Scene")[0])
    mappings = {}
    for m in xml.find("i3dMappings"):
        check(m.get("node") in nodes and nodes[m.get("node")].get("name") == m.get("id"), item, "mapping", m.get("id"))
        mappings[m.get("id")] = nodes.get(m.get("node"))
    for element in xml.iter():
        if element.tag in ("i3dMapping", "dynamicallyLoadedPart") and element.get("linkNode") is None:
            continue
        for key, value in element.attrib.items():
            if element.tag == "dynamicallyLoadedPart" and key == "node":
                continue
            if key.lower().endswith("node") or key in ("wrap", "spacers", "beltMesh", "mountPoint", "collision") or key.startswith("lamp") \
                    or element.tag == "powerMonitor" and key not in ("pallet", "paintSlot") or element.tag == "waterPump" and not key.endswith("Pressure"):
                check(value in mappings, item, element.tag, key, value, "not mapped")
    for element in xml.iter("loadTrigger"):
        node = mappings[element.get("triggerNode")]
        check(node is None or item == "storage/chargingStation.xml" or node.get("trigger") == "true" and node.get("collisionFilterGroup") and node.get("collisionFilterMask"), item, "no trigger")
        supply = xml.find("storageChargingStation")
        check(supply is None or supply.get("fillType", "ELECTRICCHARGE") == element.get("fillTypes"), item, "hands out something else")
    for element in xml.iter("dynamicMount"):
        check(mappings[element.get("triggerNode")].get("trigger") == "true", item, "no trigger")
    for tag in ("batteryStorage", "storageDelivery", "powerInverter", "storagePowerPlant", "powerMonitor"):
        element = xml.find(tag)
        for key in ("pallet", "placeable"):
            if element is not None and element.get(key):
                exists(element.get(key), item)

# Packs: price and file as in PowerStorage.lua
KINDS = {name: (int(price), file) for name, price, file in re.findall(r"(BP\d+) = \{[^}]*priceNew = (\d+)[^}]*xml = \"([^\"]+)\"", open(path("scripts/PowerStorage.lua"), encoding="utf-8").read())}
check(sorted(KINDS) == ["BP15", "BP50"], "pack kinds", KINDS)
def kind_of(element):
    return element.get("packKind", "BP50")
for kind, (price, file) in KINDS.items():
    check(file in xmls and kind_of(xmls[file].find("batteryPackHolder")) == kind and int(xmls[file].findtext("storeData/price")) == price, "pack", kind, file)
for name, count in (("batteryCabinet", 8), ("batteryCabinetSmall", 6), ("batterySkid", 40)):
    placed, transport = xmls["storage/%s.xml" % name], xmls["storage/%sTransport.xml" % name]
    storage, holder = placed.find("batteryStorage"), transport.find("batteryPackHolder")
    check(len(storage.findall("pack")) == count == int(holder.get("numSlots")), name, "slots")
    check(kind_of(storage) == kind_of(holder), name, "pack kind")
    for key in ("price", "lifetime"):
        check(placed.findtext("storeData/" + key) == transport.findtext("storeData/" + key), name, key)
    check(int(placed.findtext("storeData/price")) == int(storage.get("enclosurePrice")) + count * KINDS[kind_of(storage)][0], name, "price")
    check(storage.get("enclosurePrice") == holder.get("enclosurePrice"), name, "enclosure price")
    check(all(1 <= int(p.get("door")) <= len(storage.findall("door")) for p in storage.findall("pack")), name, "door")
pump = xmls["storage/waterPump.xml"]
KWH_PER_1000 = float(pump.find("storageChargingStation").get("kWhPerLiter")) * 1000
for language, file in files_of_texts.items():                  # what it says is what it does
    text = load(file)["psa_pump_function"]
    check("%g kWh" % KWH_PER_1000 in text and pump.find("buyingStation/loadTrigger").get("fillLitersPerSecond") in text, "pump", language)
# The faster chargers, compared with the first one: speed and loss are what their texts say, the power is in their names
def get_charger(name):
    xml = xmls["storage/%s.xml" % name]
    return float(xml.find("buyingStation/loadTrigger").get("fillLitersPerSecond")), float(xml.find("storageChargingStation").get("kWhPerLiter", 1)) if xml.find("storageChargingStation") is not None else 1
plain = get_charger("chargingStation")
for name, key in (("chargerFast", "fastCharger"), ("chargerUltra", "ultraCharger")):
    speed, per_liter = get_charger(name)
    times, loss = speed / plain[0], 100 * (1 - plain[1] / per_liter)
    check(abs(times - round(times)) < 1e-6 and abs(loss - round(loss)) < 0.01, name, times, loss)
    for language, file in files_of_texts.items():
        text = load(file)
        numbers = re.findall(r"\d+", text["psa_%s_function" % key])
        check(numbers[:2] == [str(round(times)), str(round(loss))], name, "text", language, numbers[:2])
        check("%d kW" % round(speed * 3600) in text["psa_%s_name" % key], name, "name", language)
for name, pallet in (("inverter", "inverter"), ("inverterLarge", "inverterLarge"), ("inverterLargeGround", "inverterLarge")):
    for key in ("price", "lifetime"):
        check(xmls["storage/%s.xml" % name].findtext("storeData/" + key) == xmls["storage/%sTransport.xml" % pallet].findtext("storeData/" + key), name, key)
slots = {name: int(xmls["storage/%s.xml" % name].find("powerInverter").get("maxPacks")) for name in ("hybridInverter", "hybridInverterGround", "inverter", "inverterLarge", "inverterLargeGround")}
check(slots == {"hybridInverter": 6, "hybridInverterGround": 6, "inverter": 8, "inverterLarge": 40, "inverterLargeGround": 40}, "inverters", slots)
sells = {name for name in slots if xmls["storage/%s.xml" % name].find("powerInverter").get("sellsPower") == "true"}
check(sells == {"inverterLarge", "inverterLargeGround"}, "selling inverters", sells)
# How far they reach is said in their texts, and the ring on the ground has a colour for each
ranges = {name: int(xmls["storage/%s.xml" % name].find("powerInverter").get("range")) for name in slots}
check(ranges == {"hybridInverter": 50, "hybridInverterGround": 50, "inverter": 100, "inverterLarge": 150, "inverterLargeGround": 150}, "ranges", ranges)
ring = [shape.get("name") for shape in ET.parse(os.path.join(ROOT, "models", "rangeRing.i3d")).getroot().find("Scene")]
check(ring == ["ringSmall", "ringMedium", "ringLarge"], "range ring", ring)
for language, file in files_of_texts.items():
    text = load(file)
    for name, key in (("hybridInverter", "hybrid"), ("inverter", "inverter"), ("inverterLarge", "inverterLarge")):
        check(re.search(r"\b%d ?[mм]" % ranges[name], text["psa_%s_function" % key]) is not None, name, "range", language)
# A pallet with options in the shop: what each of them costs is what it becomes, and it goes back as the same option
for item, xml in xmls.items():
    options = xml.findall("storageDelivery/option")
    configurations = xml.findall("designConfigurations/designConfiguration")
    check(not options or len(options) == len(configurations), item, "options")
    for number, (option, configuration) in enumerate(zip(options, configurations), 1):
        placed = xmls.get(option.get("placeable"))
        check(placed is not None, item, "option", option.get("placeable"))
        if placed is not None:
            check(int(placed.findtext("storeData/price")) == int(xml.findtext("storeData/price")) + int(configuration.get("price")), item, "price of option", number)
            inverter = placed.find("powerInverter")
            check(inverter.get("pallet") == item and int(inverter.get("palletOption", 1)) == number, item, "way back of option", number)
def slot_names(file):
    """Names of the material slots in the mesh file, which is where the game looks for them. None without the FS25 importer for Blender."""
    import glob, importlib, re, types
    found = glob.glob(os.path.join(os.environ.get("APPDATA", ""), "Blender Foundation", "Blender", "*", "extensions", "user_default", "blender_i3d_importer"))
    if not found:
        return None
    package = sys.modules.setdefault("i3d_importer", types.ModuleType("i3d_importer"))
    package.__path__ = found[-1:]
    names = set()
    for entity in importlib.import_module("i3d_importer.i3d_shapes_reader").read_shapes_file(file).entities:
        for value in vars(entity).values():
            if isinstance(value, (bytes, bytearray)):
                names |= {n.decode() for n in re.findall(rb"psa[A-Za-z]+|ads_[A-Za-z0-9]+", value)}
    return names

def check_painted(placed, transport, tag):
    """Both forms cost the same, come in the same paints, and the model has the material that takes the paint."""
    for key in ("name", "price", "lifetime"):
        check(placed.findtext("storeData/" + key) == transport.findtext("storeData/" + key), tag, key)
    paints = [[tuple(sorted(c.items())) for c in x.find(k + "s").iter(k)] for x, k in ((placed, "colorConfiguration"), (transport, "baseColorConfiguration"))]
    check(paints[0] == paints[1] and len(paints[0]) == 14, tag, "paints")
    for xml, slot in ((placed, placed.find(tag).get("paintSlot")), (transport, transport.find("baseColorConfigurations/material").get("materialSlotName"))):
        model = xml.findtext("base/filename")
        names = slot_names(path(model + ".shapes"))
        check(names is None or slot in names, model, "the game finds no material slot for the paint", names)
        check(slot in {m.get("name") for m in ET.parse(path(model)).getroot().find("Materials")}, model, "paint material")

plant, transport = xmls["productions/usedOilGenerator.xml"], xmls["productions/usedOilGeneratorTransport.xml"]
check_painted(plant, transport, "storagePowerPlant")
check(plant.find("storagePowerPlant").get("paintSlot") == transport.find("baseColorConfigurations/material").get("materialSlotName"), "paint slot")
check_painted(xmls["storage/em150.xml"], xmls["storage/em150Transport.xml"], "powerMonitor")
capacity = {c.get("fillType"): c.get("capacity") for c in plant.iter("capacity")}["ADS_USED_OIL"]
check(capacity == transport.find("plantTransport").get("capacity"), "tank")
for name, kind in (("batteryPackPallet", "BP50"), ("batteryPackSmallPallet", "BP15")):
    pallet = xmls["packs/%s.xml" % name]
    check(kind_of(pallet.find("batteryPackHolder")) == kind, name, "pack kind")
    for i, (option, amount) in enumerate(zip(pallet.find("designConfigurations"), pallet.find("batteryPackHolder").findall("amount")), 1):
        check(int(amount.get("packs")) == i and int(pallet.findtext("storeData/price")) + int(option.get("price")) == i * KINDS[kind][0], name, i)
# The game's "placeable" and "simplePlaceable" have no info trigger: without it no info box, and a specialization that needs it breaks the type
for t in ET.parse(path("modDesc.xml")).getroot().find("placeableTypes"):
    specs = [x.get("name") for x in t.findall("specialization")]
    users = [n for n, x in xmls.items() if x.tag == "placeable" and x.get("type") == t.get("name") and x.find("infoTrigger") is not None]
    if t.get("parent") in ("placeable", "simplePlaceable") and (users or "powerInverter" in specs):
        check("infoTrigger" in specs, "type", t.get("name"), "has no infoTrigger", users)
        check("infoTrigger" not in specs or specs.index("infoTrigger") < len(specs) - 1, "type", t.get("name"), "order")
# The shop page: nothing that is shown lies on something else, on any tab, with the small and with the enlarged map. All sizes are
# pixels of 1920 x 1080 that the game scales alike, and texts shrink to their box, so this holds for every screen and language
def get_boxes(element, x, y, isExpanded):
    if element.get("id") == "invPanel" and isExpanded:
        return []
    (px, py), (w, h) = ([float(v[:-2]) for v in element.get(k).split()] for k in ("position", "size"))
    name = element.get("id") or element.get("text") or element.get("onClick")
    if isExpanded and name.startswith("shopMap"):           # as expand in PowerShopMap.lua
        px += {"shopMapPanel": -650, "shopMapControls": 650}.get(name, 0)
        w += {"shopMapPanel": 650, "shopMapCanvas": 650, "shopMapArea": 650, "shopMapSelection": 650}.get(name, 0)
    if element.tag in ("Text", "Button", "SmoothList") or name == "shopMapArea" or element.tag == "Bitmap":
        return [(name, x + px, y + py, w, h)]
    return [box for child in element if child.get("position") and (child.get("id") or child.get("text") or child.get("onClick") or child.tag == "GuiElement")
        for box in get_boxes(child, x + px, y + py, isExpanded)]
pages = [e for e in ET.parse(path("gui/PowerShopFrame.xml")).iter() if (e.get("id") or "").startswith("shopPage[")]
check(len(pages) == 4, "tabs of the shop page")
for page in pages:
    for isExpanded in (False, True) if page.get("id") == "shopPage[3]" else (False,):
        boxes = [box for child in page if child.get("position") for box in ([] if child.tag == "RoundCorner" else get_boxes(child, 0, 0, isExpanded))]
        if page.get("id") == "shopPage[3]" and not isExpanded:
            boxes.append(("legend in the map", 650 + 18, 136, 215, 40))
        check(len(boxes) > 8, "shop page", page.get("id"), len(boxes))
        for i, a in enumerate(boxes):
            check(a[1] >= 0 and a[2] >= 0 and a[1] + a[3] <= 1550 and a[2] + a[4] <= 796, "shop page", page.get("id"), a[0], "sticks out")
            for b in boxes[:i]:
                overlap = min(a[1] + a[3], b[1] + b[3]) - max(a[1], b[1]), min(a[2] + a[4], b[2] + b[4]) - max(a[2], b[2])
                check(min(overlap) <= 0 or "Empty" in a[0] + b[0] or re.match(r"mode\d mode(Label|Rate)\d$", a[0] + " " + b[0]), "shop page", page.get("id"), "enlarged" if isExpanded else "", a[0], "on", b[0], overlap)
# The EM-150's screen: the labels of the right column are behind the units, in a mesh of their own (tools/make_em150.py)
shapes = dict(re.findall(r'name="(display\w+)"[^>]* shapeId="(\d+)"', open(path("models/em150.i3d"), encoding="iso-8859-1").read()))
check(shapes == {"displayNow": "7", "displayMore": "7", "displayLevel": "11", "displaySums": "11"}, "screen of the EM-150", shapes)
print("\n".join(errors) or "PASS check_mod.py (%d texts, %d items)" % (len(texts), len(items)))
sys.exit(bool(errors))
