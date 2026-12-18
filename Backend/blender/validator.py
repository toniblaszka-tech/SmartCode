"""Static check of AI-written Blender scripts before they run (SmartCode Blender worker).

Defense in depth – the script additionally runs in a separate, network-less, resource-limited
process without secrets. This check refuses everything that is not needed to build a scene:
file and network access, other modules, Blender operators that load/save files or run code,
dunder tricks and dynamic attribute access.

CLI (used by the tests): python3 validator.py <script.py>  -> JSON list of problems
"""
import ast
import json
import sys

ALLOWED_MODULES = {"bpy", "bmesh", "mathutils", "math", "random", "colorsys", "itertools", "functools"}
FORBIDDEN_BPY_SUBMODULES = {"bpy.ops", "bpy.app", "bpy.utils", "bpy.path", "bpy.msgbus"}
FORBIDDEN_FROM_BPY = {"ops", "app", "utils", "path", "msgbus"}
FORBIDDEN_NAMES = {
    "eval", "exec", "compile", "open", "__import__", "globals", "locals", "vars", "getattr", "setattr", "delattr",
    "input", "breakpoint", "exit", "quit", "memoryview", "help", "dir", "type", "__builtins__", "__loader__", "__spec__",
}
# Attribute names that load or write files, run code, change preferences or reach the application.
FORBIDDEN_ATTRS = {
    "wm", "script", "preferences", "app", "utils", "handlers", "libraries", "texts", "filepath", "filepath_raw",
    "filepath_from_user", "as_module", "load", "save", "save_render", "save_as", "pack", "unpack", "reload",
    "import_scene", "import_mesh", "import_curve", "import_image", "import_anim", "export_scene", "export_mesh",
    "export_anim", "export_curve", "format", "format_map", "path", "msgbus", "system", "driver_namespace",
    "ffmpeg", "bake_image", "use_autopack", "addon_utils", "temp_override", "keyconfigs",
}
# bpy.ops categories the script may not call (the worker itself exports and renders).
FORBIDDEN_OPS = {
    "wm", "script", "preferences", "render", "image", "sequencer", "text", "file", "sound", "console", "screen",
    "workspace", "buttons", "clip", "info", "extensions", "import_scene", "import_mesh", "import_curve",
    "export_scene", "export_mesh", "export_anim", "ed", "asset", "cachefile", "geometry", "outliner", "sculpt",
    "paint", "fluid", "ptcache", "cycles", "rigidbody", "dpaint", "gpencil", "grease_pencil", "palette", "lineart",
}
MAX_CHARS = 200_000
MAX_NODES = 200_000


def validate(source):
    problems = []

    def add(node, message):
        problems.append({"line": getattr(node, "lineno", 0), "message": message})

    if len(source) > MAX_CHARS:
        return [{"line": 0, "message": "script too long"}]
    try:
        tree = ast.parse(source, filename="<smartcode-script>")
    except SyntaxError as e:
        return [{"line": e.lineno or 0, "message": "SyntaxError: %s" % e.msg}]

    parents = {}
    count = 0
    for node in ast.walk(tree):
        count += 1
        for child in ast.iter_child_nodes(node):
            parents[child] = node
    if count > MAX_NODES:
        return [{"line": 0, "message": "script too complex"}]

    def dotted(node):
        parts = []
        while isinstance(node, ast.Attribute):
            parts.append(node.attr)
            node = node.value
        if isinstance(node, ast.Name):
            parts.append(node.id)
            return ".".join(reversed(parts))
        return None

    for node in ast.walk(tree):
        if isinstance(node, ast.Import):
            for a in node.names:
                root = a.name.split(".")[0]
                if root not in ALLOWED_MODULES or any(a.name == m or a.name.startswith(m + ".") for m in FORBIDDEN_BPY_SUBMODULES):
                    add(node, "import of '%s' is not allowed" % a.name)
        elif isinstance(node, ast.ImportFrom):
            mod = node.module or ""
            root = mod.split(".")[0]
            if node.level or root not in ALLOWED_MODULES or any(mod == m or mod.startswith(m + ".") for m in FORBIDDEN_BPY_SUBMODULES):
                add(node, "import from '%s' is not allowed" % (mod or "."))
            if mod == "bpy":
                for a in node.names:
                    if a.name in FORBIDDEN_FROM_BPY or a.name == "*":
                        add(node, "'from bpy import %s' is not allowed" % a.name)
            for a in node.names:
                if a.name == "*":
                    add(node, "star imports are not allowed")
        elif isinstance(node, ast.Name):
            if node.id in FORBIDDEN_NAMES or node.id.startswith("__"):
                add(node, "'%s' is not allowed" % node.id)
        elif isinstance(node, ast.Attribute):
            if node.attr.startswith("_"):
                add(node, "private attribute '%s' is not allowed" % node.attr)
            elif node.attr in FORBIDDEN_ATTRS:
                add(node, "'.%s' is not allowed (file, code or application access)" % node.attr)
            elif node.attr == "ops":
                # bpy.ops may only be used directly as bpy.ops.<category>.<operator>(...), never stored.
                parent = parents.get(node)
                if not isinstance(parent, ast.Attribute):
                    add(node, "bpy.ops may only be called directly")
                elif parent.attr in FORBIDDEN_OPS:
                    add(node, "bpy.ops.%s is not allowed (the worker exports and renders itself)" % parent.attr)
            name = dotted(node)
            if name and (name.startswith("bpy.context.preferences") or name.startswith("bpy.data.window_managers")
                         or name.startswith("bpy.data.screens") or name.startswith("bpy.data.workspaces")):
                add(node, "'%s' is not allowed" % name)
        elif isinstance(node, (ast.Global, ast.Nonlocal)):
            pass
        elif isinstance(node, ast.Constant) and isinstance(node.value, bytes):
            add(node, "byte strings are not allowed")
    # De-duplicate (same message on the same line).
    seen = set()
    unique = []
    for p in problems:
        key = (p["line"], p["message"])
        if key not in seen:
            seen.add(key)
            unique.append(p)
    return unique


if __name__ == "__main__":
    with open(sys.argv[1], encoding="utf-8") as f:
        print(json.dumps(validate(f.read())))
