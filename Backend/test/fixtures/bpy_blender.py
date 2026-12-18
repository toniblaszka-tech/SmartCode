"""Development stand-in for the Blender binary using the `bpy` Python module (pip install bpy).

Only for running the backend tests on machines without a Blender installation:
BLENDER_PATH=<wrapper calling this file>. CI uses the real Blender binary.
"""
import runpy
import sys

args = sys.argv[1:]
import bpy  # noqa: E402

if "--version" in args:
    print("Blender %s" % bpy.app.version_string)
    sys.exit(0)
blend = next((a for a in args if a.endswith(".blend") and "--" not in args[:args.index(a)]), None)
if blend:
    bpy.ops.wm.open_mainfile(filepath=blend, load_ui=False)
script = args[args.index("--python") + 1]
sys.argv = [script] + args[args.index("--"):]
runpy.run_path(script, run_name="__main__")
