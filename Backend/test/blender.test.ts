import { describe, expect, it } from "vitest";
import { execFileSync } from "node:child_process";
import { mkdtempSync, readFileSync, writeFileSync, existsSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { BLENDER_SCRIPTS_DIR, BlenderRunner, blenderEnv, parseEventLine, type BlenderEvent } from "../src/blender.js";
import { blenderRunPayload, createJobBody } from "../src/schemas.js";

// ---------------------------------------------------------------------------------------------
// Static check of AI scripts (validator.py) – runs everywhere python3 exists.
// ---------------------------------------------------------------------------------------------

function check(source: string): { line: number; message: string }[] {
  const dir = mkdtempSync(path.join(tmpdir(), "smartcode-validator-"));
  const file = path.join(dir, "script.py");
  writeFileSync(file, source);
  return JSON.parse(execFileSync("python3", [path.join(BLENDER_SCRIPTS_DIR, "validator.py"), file], { encoding: "utf8" }));
}

const HOUSE = `
import bpy
import math
from mathutils import Vector

def material(name, color, metallic=0.0, rough=0.5):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    bsdf = m.node_tree.nodes.get("Principled BSDF")
    bsdf.inputs["Base Color"].default_value = (*color, 1)
    bsdf.inputs["Metallic"].default_value = metallic
    bsdf.inputs["Roughness"].default_value = rough
    return m

wall = material("Wall", (0.9, 0.88, 0.85))
roof = material("Roof", (0.35, 0.12, 0.08))
for floor in range(2):
    bpy.ops.mesh.primitive_cube_add(size=1, location=(0, 0, 1.5 + floor * 3))
    o = bpy.context.active_object
    o.name = "Floor %d" % (floor + 1)
    o.scale = (10, 8, 3)
    o.data.materials.append(wall)
bpy.ops.mesh.primitive_cone_add(vertices=4, radius1=8, depth=3, location=(0, 0, 7.5))
r = bpy.context.active_object
r.name = "Roof"
r.rotation_euler[2] = math.radians(45)
r.data.materials.append(roof)
r.keyframe_insert("rotation_euler", frame=1)
r.rotation_euler[2] = math.radians(90)
r.keyframe_insert("rotation_euler", frame=12)
`;

describe("Blender script check (validator.py)", () => {
  it("accepts a normal modelling script", () => {
    expect(check(HOUSE)).toEqual([]);
  });

  const blocked: [string, string][] = [
    ["import os\nos.system('id')", "import of 'os'"],
    ["import subprocess", "import of 'subprocess'"],
    ["import socket", "import of 'socket'"],
    ["open('/etc/passwd').read()", "'open'"],
    ["import bpy\nbpy.ops.wm.quit_blender()", "'.wm'"],
    ["import bpy\nops = bpy.ops\nops.object.delete()", "bpy.ops may only be called directly"],
    ["import bpy\nbpy.ops.render.render(write_still=True)", "bpy.ops.render"],
    ["import bpy\nbpy.ops.export_scene.gltf(filepath='/tmp/x.glb')", "'.export_scene'"],
    ["x = ().__class__.__bases__[0].__subclasses__()", "private attribute"],
    ["import bpy\ngetattr(bpy, 'app')", "'getattr'"],
    ["'{0.__class__}'.format(1)", "'.format'"],
    ["import bpy\nbpy.data.images.load('/etc/hosts')", "'.load'"],
    ["from bpy import app", "from bpy import app"],
    ["import bpy\nbpy.data.texts.new('x').as_module()", "'.texts'"],
    ["import bpy\nbpy.data.libraries.load('/x.blend')", "'.libraries'"],
    ["import bpy\nbpy.context.scene.render.filepath = '/tmp/x'", "'.filepath'"],
    ["eval('1+1')", "'eval'"],
    ["__builtins__['open']", "'__builtins__'"],
    ["import bpy.app.handlers", "import of 'bpy.app.handlers'"],
  ];
  for (const [source, expected] of blocked) {
    it(`refuses: ${source.split("\n").pop()}`, () => {
      const problems = check(source);
      expect(problems.length).toBeGreaterThan(0);
      expect(problems.map((p) => p.message).join(" | ")).toContain(expected);
    });
  }

  it("reports syntax errors with their line", () => {
    const problems = check("import bpy\n\nfor i in range(3)\n    pass\n");
    expect(problems[0]?.message).toContain("SyntaxError");
    expect(problems[0]?.line).toBe(3);
  });
});

describe("Blender job schema", () => {
  it("needs a script or a base model and limits exports", () => {
    expect(blenderRunPayload.safeParse({ script: "" }).success).toBe(false);
    expect(blenderRunPayload.safeParse({ script: "import bpy", exports: ["exe"] }).success).toBe(false);
    const ok = createJobBody.safeParse({ type: "blender.run", payload: { script: HOUSE } });
    expect(ok.success).toBe(true);
    if (ok.success && ok.data.type === "blender.run") expect(ok.data.payload.exports).toEqual(["glb", "blend"]);
  });

  it("parses progress lines and keeps secrets out of Blender's environment", () => {
    expect(parseEventLine('SMARTCODE {"phase":"geometry","detail":"3 objects","progress":0.45}')?.phase).toBe("geometry");
    expect(parseEventLine("Saved: model.blend")).toBeNull();
    const env = blenderEnv("/tmp/job");
    expect(Object.keys(env).sort()).toEqual(["HOME", "LANG", "PATH", "PYTHONNOUSERSITE", "TMPDIR"]);
    expect(JSON.stringify(env)).not.toMatch(/DATABASE|API_KEY|TOKEN|REDIS/);
  });
});

// ---------------------------------------------------------------------------------------------
// Real Blender (BLENDER_PATH = Blender binary; CI downloads Blender 4.5 LTS).
// ---------------------------------------------------------------------------------------------

const BLENDER = process.env.BLENDER_PATH;

describe.skipIf(!BLENDER)("real Blender", () => {
  const dataDir = mkdtempSync(path.join(tmpdir(), "smartcode-blender-"));
  const runner = new BlenderRunner(dataDir, { mode: "local", blenderPath: BLENDER, maxSeconds: 600, memoryMB: 8192, cpus: "2", networkIsolation: true });
  const run = async (id: string, payload: unknown, events: BlenderEvent[] = []) =>
    runner.run(id, blenderRunPayload.parse(payload), new AbortController().signal, (e) => events.push(e), () => {});
  const ids = { house: "00000000-0000-4000-8000-000000000001", edit: "00000000-0000-4000-8000-000000000002" };

  it("detects Blender", async () => {
    const status = await runner.detect();
    console.log(`BLENDER-LIVE version=${status.version} networkIsolation=${status.networkIsolation}`);
    expect(status.available).toBe(true);
    expect(status.version).toMatch(/^\d+\.\d+/);
  }, 120_000);

  it("runs an AI script and exports GLB, BLEND, FBX, USDZ, OBJ, STL and a Cycles render", async () => {
    const events: BlenderEvent[] = [];
    const started = Date.now();
    const r = await run(ids.house, { script: HOUSE, exports: ["glb", "blend", "fbx", "usdz", "obj", "stl", "png"], quality: "draft", timeoutSeconds: 300 }, events);
    console.log(`BLENDER-LIVE generate ok=${r.ok} seconds=${Math.round((Date.now() - started) / 1000)} files=${r.files.map((f) => `${f.name}:${f.bytes}`).join(",")} stats=${JSON.stringify({ ...r.stats, names: undefined })} warnings=${r.warnings.join(" | ")} error=${JSON.stringify(r.error)}`);
    expect(r.error).toBeNull();
    expect(r.ok).toBe(true);
    const names = r.files.map((f) => f.name);
    for (const n of ["model.glb", "model.blend", "model.fbx", "model.usdz", "model.obj", "model.stl", "render.png"]) expect(names).toContain(n);
    const out = runner.outputDir(ids.house);
    expect(readFileSync(path.join(out, "model.glb")).subarray(0, 4).toString()).toBe("glTF");
    expect(readFileSync(path.join(out, "render.png")).subarray(1, 4).toString()).toBe("PNG");
    expect(readFileSync(path.join(out, "model.usdz")).subarray(0, 2).toString()).toBe("PK");
    const blend = readFileSync(path.join(out, "model.blend"));
    expect(blend.subarray(0, 7).toString() === "BLENDER" || blend.readUInt32LE(0) === 0xfd2fb528).toBe(true);
    expect(r.stats.objects).toBe(3);
    expect(r.stats.materials).toBe(2);
    expect(Number(r.stats.triangles)).toBeGreaterThan(20);
    expect(r.stats.frameEnd).toBe(12);
    const phases = events.map((e) => e.phase);
    for (const p of ["validating", "running", "geometry", "materials", "animation", "exporting", "rendering", "done"]) expect(phases).toContain(p);
    const progress = events.map((e) => e.progress).filter((p): p is number => typeof p === "number");
    expect(progress).toEqual([...progress].sort((a, b) => a - b));
  }, 600_000);

  it("continues from the previous .blend (edit without rebuilding)", async () => {
    const edit = `
import bpy
src = bpy.data.objects["Floor 2"]
copy = src.copy()
copy.data = src.data.copy()
copy.name = "Floor 3"
copy.location.z += 3
bpy.context.scene.collection.objects.link(copy)
bpy.data.objects["Roof"].location.z += 3
`;
    const r = await run(ids.edit, { script: edit, baseJobId: ids.house, exports: ["glb", "blend"], quality: "draft" });
    console.log(`BLENDER-LIVE edit ok=${r.ok} objects=${r.stats.objects} names=${JSON.stringify(r.stats.names)} error=${JSON.stringify(r.error)}`);
    expect(r.ok).toBe(true);
    expect(r.stats.objects).toBe(4);
    expect(r.stats.names).toContain("Floor 3");
    expect(r.stats.materials).toBe(2);
  }, 300_000);

  it("returns Python errors with the line so the AI can fix the script", async () => {
    const r = await run("00000000-0000-4000-8000-000000000003", { script: "import bpy\n\nbpy.ops.mesh.primitive_cube_add()\ncube = bpy.data.objects['Wuerfel']\n" });
    console.log(`BLENDER-LIVE python-error kind=${r.error?.kind} line=${r.error?.line} message=${r.error?.message}`);
    expect(r.ok).toBe(false);
    expect(r.error?.kind).toBe("python");
    expect(r.error?.line).toBe(4);
    expect(r.error?.message).toContain("KeyError");
    expect(r.files).toEqual([]);
  }, 300_000);

  it("refuses unsafe scripts before Blender runs them", async () => {
    const r = await run("00000000-0000-4000-8000-000000000004", { script: "import os\nos.system('touch /tmp/smartcode-pwned')\n" });
    expect(r.error?.kind).toBe("validation");
    expect(existsSync("/tmp/smartcode-pwned")).toBe(false);
  }, 300_000);

  it("reports an empty scene instead of a success", async () => {
    const r = await run("00000000-0000-4000-8000-000000000005", { script: "import bpy\nx = 1\n" });
    expect(r.ok).toBe(false);
    expect(r.error?.kind).toBe("empty");
  }, 300_000);

  it("stops endless scripts at the time limit", async () => {
    const started = Date.now();
    const r = await run("00000000-0000-4000-8000-000000000006", { script: "while True:\n    pass\n", timeoutSeconds: 15 });
    const seconds = (Date.now() - started) / 1000;
    console.log(`BLENDER-LIVE timeout kind=${r.error?.kind} seconds=${seconds.toFixed(1)}`);
    expect(r.error?.kind).toBe("timeout");
    expect(seconds).toBeLessThan(60);
  }, 120_000);

  it("renders the animation as MP4 with real per-frame progress", async () => {
    const events: BlenderEvent[] = [];
    const r = await run("00000000-0000-4000-8000-000000000007", { script: "", baseJobId: ids.house, exports: ["mp4"], quality: "draft", timeoutSeconds: 600 }, events);
    const frames = events.filter((e) => e.phase === "rendering" && typeof e.frame === "number");
    console.log(`BLENDER-LIVE video ok=${r.ok} files=${r.files.map((f) => `${f.name}:${f.bytes}`).join(",")} frameEvents=${frames.length} warnings=${r.warnings.join(" | ")} seconds=${r.timings.renderSeconds}`);
    expect(r.ok).toBe(true);
    expect(r.files.map((f) => f.name)).toContain("animation.mp4");
    expect(frames.length).toBe(12);
  }, 900_000);
});

// ---------------------------------------------------------------------------------------------
// Whole path: API → queue → worker → Blender → files (needs Postgres, Redis and Blender).
// ---------------------------------------------------------------------------------------------

const DB = process.env.TEST_DATABASE_URL;
const REDIS = process.env.TEST_REDIS_URL;

describe.skipIf(!BLENDER || !DB || !REDIS)("Blender job through the Worker Server API", () => {
  it("creates a job, streams real Blender phases and serves the model files", async () => {
    const { PgJobStore } = await import("../src/store.js");
    const { BLENDER_QUEUE_NAME, BullJobQueue, RedisEventBus, createRedis, startBullWorker } = await import("../src/queue.js");
    const { buildServer } = await import("../src/server.js");
    const { CancelRegistry, createProcessor } = await import("../src/processor.js");
    const { createToken } = await import("../src/security.js");
    const dataDir = mkdtempSync(path.join(tmpdir(), "smartcode-blender-api-"));
    const store = new PgJobStore(DB!);
    await store.migrate();
    const redis = createRedis(REDIS!);
    await redis.flushdb();
    const bus = new RedisEventBus(redis);
    const queue = new BullJobQueue(redis);
    const { token, hash } = createToken();
    const config = { tokenHashes: [hash], RATE_LIMIT_PER_MINUTE: 1000, SANDBOX_RUNTIME: "disabled" as const, LLM_DAILY_BUDGET_USD: 0, NODE_ENV: "test" as const };
    const runner = new BlenderRunner(dataDir, { mode: "local", blenderPath: BLENDER, maxSeconds: 600, memoryMB: 8192, cpus: "2", networkIsolation: true });
    const app = await buildServer({ config, store, queue, bus, dataDir });
    await app.listen({ port: 0, host: "127.0.0.1" });
    const base = `http://127.0.0.1:${(app.server.address() as { port: number }).port}`;
    const auth = { authorization: `Bearer ${token}` };

    // Without a running Blender worker the API refuses the job (no fake success).
    const refused = await fetch(`${base}/v1/jobs`, { method: "POST", headers: { ...auth, "content-type": "application/json" },
      body: JSON.stringify({ type: "blender.run", payload: { script: HOUSE } }) });
    expect(refused.status).toBe(503);

    await runner.detect();
    const health = await (await fetch(`${base}/v1/health`, { headers: auth })).json() as { blender: { available: boolean; version: string } };
    expect(health.blender.available).toBe(true);

    const processJob = createProcessor({
      config, store, bus, llmKeys: {}, sandbox: { run: async () => { throw new Error("unused"); } },
      isCancelled: (id) => bus.isCancelled(id), blender: { runner },
    }, new CancelRegistry());
    const workerConn = createRedis(REDIS!);
    const worker = startBullWorker(workerConn, 1, (id) => processJob(id), BLENDER_QUEUE_NAME);

    const res = await fetch(`${base}/v1/jobs`, { method: "POST", headers: { ...auth, "content-type": "application/json" },
      body: JSON.stringify({ type: "blender.run", payload: { script: HOUSE, exports: ["glb", "blend"], quality: "draft" } }) });
    expect(res.status).toBe(201);
    const { id } = (await res.json()) as { id: string };
    const sse = await fetch(`${base}/v1/jobs/${id}/events`, { headers: auth });
    const reader = sse.body!.getReader();
    let text = "";
    const deadline = Date.now() + 240_000;
    while (!/"status":"(completed|failed)"/.test(text) && Date.now() < deadline) {
      const { value, done } = await reader.read();
      if (done) break;
      text += new TextDecoder().decode(value);
    }
    await reader.cancel();
    expect(text).toContain("event: blender");
    expect(text).toContain('"phase":"geometry"');
    expect(text).toContain('"status":"completed"');
    const job = await (await fetch(`${base}/v1/jobs/${id}`, { headers: auth })).json() as { result: { files: { name: string }[]; stats: { objects: number } } };
    expect(job.result.files.map((f) => f.name)).toEqual(["model.glb", "model.blend"]);
    const glb = await fetch(`${base}/v1/jobs/${id}/files/model.glb`, { headers: auth });
    expect(glb.status).toBe(200);
    expect(Buffer.from(await glb.arrayBuffer()).subarray(0, 4).toString()).toBe("glTF");
    expect((await fetch(`${base}/v1/jobs/${id}/files/model.fbx`, { headers: auth })).status).toBe(404);
    expect((await fetch(`${base}/v1/jobs/${id}/files/..%2F..%2Fstatus.json`, { headers: auth })).status).toBe(400);
    expect((await fetch(`${base}/v1/jobs/${id}/files/model.glb`)).status).toBe(401);
    console.log(`BLENDER-LIVE api job=${id} objects=${job.result.stats.objects}`);

    await worker.close();
    await workerConn.quit();
    await app.close();
    await queue.close();
    await bus.close();
    await redis.quit();
    await store.close();
  }, 300_000);
});
