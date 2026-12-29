"""Runs the Lua tests, each in its own Lua 5.1 state. Usage: python tests/run_tests.py [name ...]
ADS_DIR points to an Advanced Damage System checkout (default: ../ADS_Power)."""
import os, sys, glob, pathlib, zipfile
from lupa.lua51 import LuaRuntime

ROOT = pathlib.Path(__file__).resolve().parent.parent
ADS = pathlib.Path(os.environ.get("ADS_DIR", ROOT.parent / "ADS_Power"))
# ADS with its own tests: the release does not have them
ADS_TESTS = pathlib.Path(os.environ.get("ADS_TESTS", ROOT.parent / "ADS_Power"))
GAME = os.environ.get("GAME_SOURCE", r"C:/Program Files (x86)/Steam/steamapps/common/Farming Simulator 25/sdk/debugger/gameSource.zip")


def game_source(name):
    """A script of the game, from the zip that comes with it."""
    with zipfile.ZipFile(GAME) as source:
        return source.read(next(n for n in source.namelist() if n.endswith("/" + name))).decode("utf-8")


names = sys.argv[1:] or sorted(os.path.basename(p) for p in glob.glob(str(ROOT / "tests" / "*Test.lua")))
failed = 0
for script in sorted((ROOT / "scripts").glob("*.lua")):
    LuaRuntime().execute("assert(loadstring(...))", script.read_text(encoding="utf-8"))
for name in names:
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.globals().ROOT, lua.globals().ADS_DIR = ROOT.as_posix() + "/", ADS.as_posix() + "/"
    lua.globals().gameSource = game_source
    lua.globals().ADS_TESTS = ADS_TESTS.as_posix() + "/"
    try:
        lua.execute((ROOT / "tests" / "stubs.lua").read_text(encoding="utf-8"))
        skipped = lua.execute((ROOT / "tests" / name).read_text(encoding="utf-8")) == "SKIP"
        print("SKIP" if skipped else "PASS", name)
    except Exception as error:
        failed += 1
        print("FAIL", name, error)
sys.exit(1 if failed else 0)
