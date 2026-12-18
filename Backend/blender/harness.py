"""SmartCode Blender worker harness – runs inside Blender (background mode, factory settings).

blender -b --factory-startup --disable-autoexec [base.blend] --python harness.py -- <job dir>

1. checks the AI script (validator.py), 2. runs it with restricted builtins and imports,
3. inspects the real scene (objects, triangles, materials, animation), 4. exports and renders.
Progress lines on stdout: "SMARTCODE {json}" (real events, no timers). Result: <job dir>/result.json.
"""
import builtins
import json
import math
import os
import sys
import time
import traceback

import bpy

JOB = sys.argv[sys.argv.index("--") + 1]
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from validator import validate, ALLOWED_MODULES  # noqa: E402

OUT = os.path.join(JOB, "out")
os.makedirs(OUT, exist_ok=True)
with open(os.path.join(JOB, "job.json"), encoding="utf-8") as f:
    CFG = json.load(f)

QUALITY = CFG.get("quality", "standard")
MAX_TRIANGLES = int(CFG.get("maxTriangles", 3_000_000))
result = {
    "ok": False, "blenderVersion": bpy.app.version_string, "files": [], "warnings": [], "stats": {},
    "timings": {}, "error": None,
}


def emit(phase, detail="", progress=None, **extra):
    data = {"phase": phase, "detail": detail}
    if progress is not None:
        data["progress"] = round(progress, 4)
    data.update(extra)
    print("SMARTCODE " + json.dumps(data), flush=True)


def finish(code):
    with open(os.path.join(JOB, "result.json"), "w", encoding="utf-8") as f:
        json.dump(result, f)
    sys.stdout.flush()
    os._exit(code)


def _crash(kind, value, tb):
    """Unexpected failure of the harness itself: still write a result for the app."""
    traceback.print_exception(kind, value, tb)
    if not result.get("error"):
        result["error"] = {"kind": "crash", "message": "%s: %s" % (kind.__name__, str(value)[:800])}
    finish(6)


sys.excepthook = _crash

# 1. Check -------------------------------------------------------------------------------------
emit("validating", "Checking the script", 0.03)
script_path = os.path.join(JOB, "script.py")
source = open(script_path, encoding="utf-8").read() if os.path.exists(script_path) else ""
problems = validate(source) if source.strip() else []
if problems:
    result["error"] = {"kind": "validation", "message": "; ".join("line %d: %s" % (p["line"], p["message"]) for p in problems[:8]),
                       "problems": problems[:30], "line": problems[0]["line"]}
    emit("failed", result["error"]["message"])
    finish(3)

if not CFG.get("hasBase"):
    # Start from an empty scene (factory startup has a cube, a camera and a light).
    for obj in list(bpy.data.objects):
        bpy.data.objects.remove(obj, do_unlink=True)
    for coll in (bpy.data.meshes, bpy.data.materials, bpy.data.cameras, bpy.data.lights):
        for block in list(coll):
            if block.users == 0:
                coll.remove(block)

# 2. Run ---------------------------------------------------------------------------------------
SAFE_BUILTINS = {name: getattr(builtins, name) for name in (
    "abs", "all", "any", "bool", "dict", "divmod", "enumerate", "filter", "float", "frozenset", "hasattr", "hash",
    "int", "isinstance", "issubclass", "iter", "len", "list", "map", "max", "min", "next", "object", "pow", "print",
    "range", "repr", "reversed", "round", "set", "slice", "sorted", "str", "sum", "tuple", "zip", "callable", "chr",
    "ord", "bin", "hex", "oct", "complex", "property", "staticmethod", "classmethod", "super", "Exception",
    "ValueError", "TypeError", "KeyError", "IndexError", "RuntimeError", "AttributeError", "ZeroDivisionError",
    "StopIteration", "ArithmeticError", "LookupError", "NotImplementedError", "AssertionError", "True", "False", "None",
)}
SAFE_BUILTINS["__build_class__"] = builtins.__build_class__


def safe_import(name, globals=None, locals=None, fromlist=(), level=0):
    root = name.split(".")[0]
    if level or root not in ALLOWED_MODULES or name.startswith(("bpy.ops", "bpy.app", "bpy.utils", "bpy.path")):
        raise ImportError("import of '%s' is not allowed" % name)
    return builtins.__import__(name, globals, locals, fromlist, level)


SAFE_BUILTINS["__import__"] = safe_import

emit("running", "Running the Blender script", 0.08)
started = time.time()
try:
    code = compile(source, "<smartcode-script>", "exec")
    exec(code, {"__builtins__": SAFE_BUILTINS, "__name__": "__smartcode__"})
except BaseException as e:  # noqa: BLE001 – report every failure of the script back to the AI
    frames = [fr for fr in traceback.extract_tb(e.__traceback__) if fr.filename == "<smartcode-script>"]
    line = frames[-1].lineno if frames else 0
    lines = source.splitlines()
    result["error"] = {
        "kind": "python",
        "message": "%s: %s" % (type(e).__name__, str(e)[:1500]),
        "line": line,
        "code": lines[line - 1].strip()[:300] if 0 < line <= len(lines) else "",
        "traceback": ["line %d in %s" % (fr.lineno, fr.name) for fr in frames][-6:],
    }
    emit("failed", result["error"]["message"])
    finish(4)
result["timings"]["scriptSeconds"] = round(time.time() - started, 2)

# 3. Inspect -------------------------------------------------------------------------------------
emit("inspecting", "Checking the generated scene", 0.4)
scene = bpy.context.scene
depsgraph = bpy.context.evaluated_depsgraph_get()
geometry_types = {"MESH", "CURVE", "SURFACE", "META", "FONT"}
triangles = 0
meshes = 0
non_finite = []
without_material = 0
for obj in scene.objects:
    if any(not math.isfinite(v) for v in list(obj.location) + list(obj.scale)):
        non_finite.append(obj.name)
    if obj.type in geometry_types:
        ev = obj.evaluated_get(depsgraph)
        try:
            me = ev.to_mesh()
        except RuntimeError:
            me = None
        if me is not None:
            me.calc_loop_triangles()
            triangles += len(me.loop_triangles)
            meshes += 1
            if not any(s.material for s in obj.material_slots):
                without_material += 1
            ev.to_mesh_clear()
emit("geometry", "%d objects, %d triangles" % (len(scene.objects), triangles), 0.45, objects=len(scene.objects), triangles=triangles)

materials = [m for m in bpy.data.materials if m.users > 0]
emit("materials", "%d materials" % len(materials), 0.48, materials=len(materials))

def action_fcurves(action):
    """F-curves of an action – Blender 4.x (legacy list) and 4.4+/5.x (layered actions with channel bags)."""
    curves = []
    try:
        for layer in action.layers:
            for strip in layer.strips:
                for bag in strip.channelbags:
                    curves.extend(bag.fcurves)
    except (AttributeError, TypeError):
        pass
    if not curves:
        try:
            curves = list(action.fcurves)
        except (AttributeError, TypeError):
            curves = []
    return curves


animated = [o for o in scene.objects if o.animation_data and o.animation_data.action]
key_frames = []
for o in animated:
    for fc in action_fcurves(o.animation_data.action):
        for kp in fc.keyframe_points:
            key_frames.append(kp.co[0])
if key_frames:
    scene.frame_start = int(math.floor(min(key_frames)))
    scene.frame_end = max(scene.frame_start + 1, int(math.ceil(max(key_frames))))
emit("animation", "%d animated objects" % len(animated), 0.5, animated=len(animated),
     frameStart=scene.frame_start, frameEnd=scene.frame_end)

result["stats"] = {
    "objects": len(scene.objects), "meshes": meshes, "triangles": triangles, "materials": len(materials),
    "lights": sum(1 for o in scene.objects if o.type == "LIGHT"), "cameras": sum(1 for o in scene.objects if o.type == "CAMERA"),
    "animatedObjects": len(animated), "frameStart": scene.frame_start, "frameEnd": scene.frame_end, "fps": scene.render.fps,
    "names": [o.name for o in scene.objects][:400],
}
if meshes == 0:
    result["error"] = {"kind": "empty", "message": "The script created no visible geometry (no mesh, curve or text objects in the scene)."}
    emit("failed", result["error"]["message"])
    finish(5)
if triangles > MAX_TRIANGLES:
    result["error"] = {"kind": "too_complex", "message": "The scene has %d triangles; the limit is %d. Use fewer segments or instances." % (triangles, MAX_TRIANGLES)}
    emit("failed", result["error"]["message"])
    finish(5)
if non_finite:
    result["error"] = {"kind": "invalid", "message": "Objects with invalid (non-finite) transforms: %s" % ", ".join(non_finite[:10])}
    emit("failed", result["error"]["message"])
    finish(5)
if without_material:
    result["warnings"].append("%d objects have no material" % without_material)

# 4. Export ------------------------------------------------------------------------------------------
exports = [e for e in CFG.get("exports", ["glb", "blend"]) if e in {"glb", "blend", "fbx", "usdz", "obj", "stl", "png", "mp4"}]
file_exports = [e for e in exports if e not in ("png", "mp4")]
started = time.time()


def add_file(name, fmt):
    path = os.path.join(OUT, name)
    if os.path.exists(path) and os.path.getsize(path) > 0:
        result["files"].append({"name": name, "format": fmt, "bytes": os.path.getsize(path)})
        return True
    return False


for i, fmt in enumerate(file_exports):
    emit("exporting", fmt.upper(), 0.55 + 0.2 * i / max(1, len(file_exports)), format=fmt)
    try:
        if fmt == "glb":
            bpy.ops.export_scene.gltf(filepath=os.path.join(OUT, "model.glb"), export_format="GLB", export_apply=True,
                                      export_animations=True, export_yup=True)
            ok = add_file("model.glb", fmt)
        elif fmt == "blend":
            bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, "model.blend"), compress=True, copy=True)
            ok = add_file("model.blend", fmt)
        elif fmt == "fbx":
            bpy.ops.export_scene.fbx(filepath=os.path.join(OUT, "model.fbx"), bake_anim=True, apply_unit_scale=True)
            ok = add_file("model.fbx", fmt)
        elif fmt == "usdz":
            bpy.ops.wm.usd_export(filepath=os.path.join(OUT, "model.usdz"), export_animation=True, export_materials=True)
            ok = add_file("model.usdz", fmt)
        elif fmt == "obj":
            bpy.ops.wm.obj_export(filepath=os.path.join(OUT, "model.obj"), export_materials=True)
            ok = add_file("model.obj", fmt)
            add_file("model.mtl", "mtl")
        elif fmt == "stl":
            # 3D printing: millimeters.
            bpy.ops.wm.stl_export(filepath=os.path.join(OUT, "model.stl"), global_scale=1000.0, apply_modifiers=True)
            ok = add_file("model.stl", fmt)
        if not ok:
            result["warnings"].append("%s export produced no file" % fmt.upper())
    except Exception as e:  # noqa: BLE001
        result["warnings"].append("%s export failed: %s" % (fmt.upper(), str(e)[:300]))
result["timings"]["exportSeconds"] = round(time.time() - started, 2)

# 5. Render (Cycles on the CPU – works without a GPU) --------------------------------------------------
render_exports = [e for e in exports if e in ("png", "mp4")]
if render_exports:
    from mathutils import Vector

    def scene_bounds():
        lo = Vector((1e9, 1e9, 1e9))
        hi = Vector((-1e9, -1e9, -1e9))
        for obj in scene.objects:
            if obj.type in geometry_types:
                for c in obj.bound_box:
                    w = obj.matrix_world @ Vector(c)
                    lo = Vector((min(lo.x, w.x), min(lo.y, w.y), min(lo.z, w.z)))
                    hi = Vector((max(hi.x, w.x), max(hi.y, w.y), max(hi.z, w.z)))
        return lo, hi

    lo, hi = scene_bounds()
    center = (lo + hi) / 2
    radius = max(0.1, (hi - lo).length / 2)
    if scene.camera is None:
        cam_data = bpy.data.cameras.new("SmartCode Camera")
        cam = bpy.data.objects.new("SmartCode Camera", cam_data)
        scene.collection.objects.link(cam)
        direction = Vector((1.0, -1.2, 0.8)).normalized()
        distance = radius / math.tan(cam_data.angle / 2) * 1.25
        cam.location = center + direction * distance
        cam.rotation_euler = (center - cam.location).to_track_quat("-Z", "Y").to_euler()
        cam_data.clip_end = max(1000, distance * 10)
        scene.camera = cam
        result["warnings"].append("No camera in the scene – a framing camera was added for rendering")
    if not any(o.type == "LIGHT" for o in scene.objects):
        sun_data = bpy.data.lights.new("SmartCode Sun", "SUN")
        sun_data.energy = 3.0
        sun = bpy.data.objects.new("SmartCode Sun", sun_data)
        sun.rotation_euler = (math.radians(50), 0, math.radians(30))
        scene.collection.objects.link(sun)
    if scene.world is None:
        scene.world = bpy.data.worlds.new("SmartCode World")
    if not scene.world.node_tree:
        scene.world.use_nodes = True
    bg = scene.world.node_tree.nodes.get("Background") if scene.world.node_tree else None
    if bg is not None and not CFG.get("hasBase"):
        bg.inputs[0].default_value = (0.82, 0.84, 0.88, 1)
        bg.inputs[1].default_value = 0.8

    samples = {"draft": 12, "standard": 40, "high": 128}.get(QUALITY, 40)
    sizes = {"draft": (960, 540), "standard": (1600, 900), "high": (1920, 1080)}
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = samples
    scene.cycles.use_denoising = True
    scene.render.resolution_x, scene.render.resolution_y = sizes.get(QUALITY, (1600, 900))
    scene.render.resolution_percentage = 100
    started = time.time()

    if "png" in render_exports:
        emit("rendering", "Image (Cycles, %d samples)" % samples, 0.78)
        scene.render.image_settings.file_format = "PNG"
        scene.render.filepath = os.path.join(OUT, "render.png")
        try:
            bpy.ops.render.render(write_still=True)
            add_file("render.png", "png")
        except Exception as e:  # noqa: BLE001
            result["warnings"].append("Image render failed: %s" % str(e)[:300])

    if "mp4" in render_exports:
        try:
            if scene.frame_end - scene.frame_start < 2:
                # No animation: a turntable around the model.
                pivot = bpy.data.objects.new("SmartCode Turntable", None)
                pivot.location = center
                scene.collection.objects.link(pivot)
                cam = scene.camera
                world_matrix = cam.matrix_world.copy()
                cam.parent = pivot
                cam.matrix_parent_inverse = pivot.matrix_world.inverted()
                cam.matrix_world = world_matrix
                scene.frame_start, scene.frame_end = 1, 120
                pivot.rotation_euler = (0, 0, 0)
                pivot.keyframe_insert("rotation_euler", frame=1)
                pivot.rotation_euler = (0, 0, math.radians(360))
                pivot.keyframe_insert("rotation_euler", frame=121)
                for fc in action_fcurves(pivot.animation_data.action):
                    for kp in fc.keyframe_points:
                        kp.interpolation = "LINEAR"
                result["warnings"].append("No animation – the video is a turntable")
            total = scene.frame_end - scene.frame_start + 1
            if total > 240:
                scene.frame_step = int(math.ceil(total / 240))
            scene.cycles.samples = {"draft": 6, "standard": 16, "high": 48}.get(QUALITY, 16)
            scene.render.resolution_x, scene.render.resolution_y = {"draft": (640, 360), "standard": (1280, 720), "high": (1920, 1080)}.get(QUALITY, (1280, 720))
            settings = scene.render.image_settings
            if hasattr(settings, "media_type"):
                settings.media_type = "VIDEO"  # Blender 5.x
            settings.file_format = "FFMPEG"
            scene.render.ffmpeg.format = "MPEG4"
            scene.render.ffmpeg.codec = "H264"
            scene.render.ffmpeg.constant_rate_factor = "MEDIUM"
            scene.render.filepath = os.path.join(OUT, "animation")
            frames = len(range(scene.frame_start, scene.frame_end + 1, scene.frame_step))
            done = [0]

            def on_frame(_scene, _depsgraph=None):
                done[0] += 1
                emit("rendering", "Frame %d of %d" % (done[0], frames), 0.8 + 0.19 * done[0] / max(1, frames), frame=done[0], frames=frames)

            bpy.app.handlers.render_post.append(on_frame)
            try:
                bpy.ops.render.render(animation=True)
                movies = [n for n in os.listdir(OUT) if n.startswith("animation") and n.endswith(".mp4")]
                if movies:
                    os.replace(os.path.join(OUT, movies[0]), os.path.join(OUT, "animation.mp4"))
                    add_file("animation.mp4", "mp4")
                else:
                    result["warnings"].append("The video render produced no file")
            except Exception as e:  # noqa: BLE001
                result["warnings"].append("Video render failed: %s" % str(e)[:300])
        except Exception as e:  # noqa: BLE001 – e.g. a Blender build without FFmpeg
            result["warnings"].append("Video could not be rendered: %s" % str(e)[:300])
    result["timings"]["renderSeconds"] = round(time.time() - started, 2)

result["ok"] = True
emit("done", "%d files" % len(result["files"]), 1.0)
finish(0)
