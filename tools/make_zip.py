"""Test zip of the mod, without sources and tests: python tools/make_zip.py <target.zip>
The name of the zip is the name of the mod. FS25_FarmPowerNetwork.zip since 0.1.0.31, FS25_PowerStorageADS.zip before."""
import os, sys, zipfile
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PARTS = ("gui", "icons", "materials", "models", "packs", "productions", "scripts", "storage", "store", "textures", "translations", "modDesc.xml", "icon_powerStorage.dds", "LICENSE", "README.md")
with zipfile.ZipFile(sys.argv[1], "w", zipfile.ZIP_DEFLATED) as target:
    for part in PARTS:
        path = os.path.join(ROOT, part)
        files = [path] if os.path.isfile(path) else [os.path.join(d, f) for d, _, fs in os.walk(path) for f in fs]
        for file in sorted(files):
            name = os.path.relpath(file, ROOT).replace(os.sep, "/")
            target.write(file, name)
