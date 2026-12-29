"""Turns sections of the mod that are commented out on or off, all of one name together.

  python tools/sections.py vario on|off [folder of the mod]

vario, off since 0.1.0.12, Vlandarr is undecided about them: locking the skid onto the Fliegl Vario V2
(scripts/StorageTrailerLock.lua) and using it as storage there (scripts/MobileBatteryStorage.lua).
Off, the transport form is plain cargo and works once it is installed.

  * Lua: "--[[ NAME" starts a comment, "---[[ NAME" does not.
  * XML: "<!-- NAME off" is open up to "NAME end -->", with "on" each line is closed.
"""
import glob, os, sys
NAME = {"vario": "VARIO V2"}[sys.argv[1]]
STATE = sys.argv[2]
assert STATE in ("on", "off")
MOD = sys.argv[3] if len(sys.argv) > 3 else os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CHANGES = {"lua": [("--[[ " + NAME, "---[[ " + NAME)],
           "xml": [(f"<!-- {NAME} off\n", f"<!-- {NAME} on -->\n"), (f"{NAME} end -->", f"<!-- {NAME} end -->")]}
count = 0
for file in glob.glob(os.path.join(MOD, "scripts", "*.lua")) + [os.path.join(MOD, "modDesc.xml")] + glob.glob(os.path.join(MOD, "storage", "*.xml")) + glob.glob(os.path.join(MOD, "translations", "*.xml")):
    text = before = open(file, encoding="utf-8").read()
    for off, on in CHANGES[file.rsplit(".", 1)[1]]:
        text = text.replace(on, off)            # whatever it was, off first
        if STATE == "on":
            text = text.replace(off, on)
        count += text.count(on if STATE == "on" else off)
    if text != before:
        open(file, "w", encoding="utf-8", newline="\n").write(text)
print(NAME, "sections", STATE, "-", count, "marks")
