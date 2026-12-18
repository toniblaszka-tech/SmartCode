import { spawn, spawnSync } from "node:child_process";
import { copyFile, mkdir, readFile, readdir, rm, stat, writeFile } from "node:fs/promises";
import { existsSync } from "node:fs";
import path from "node:path";
import os from "node:os";
import { fileURLToPath } from "node:url";
import type { BlenderRunPayload } from "./schemas.js";
import { redact } from "./security.js";

/** Folder with harness.py and validator.py (next to src/ and dist/). */
export const BLENDER_SCRIPTS_DIR = fileURLToPath(new URL("../blender/", import.meta.url));

export interface BlenderOptions {
  mode: "local" | "docker";
  /** Blender binary (local mode). */
  blenderPath?: string;
  /** Image with Blender at /opt/blender/blender (docker mode). */
  image?: string;
  dockerBin?: string;
  maxSeconds: number;
  memoryMB: number;
  cpus: string;
  /** Use "unshare -rn" for a network-less process when the kernel allows it (local mode). */
  networkIsolation: boolean;
}

export interface BlenderStatus {
  available: boolean;
  mode: "local" | "docker" | "disabled";
  version: string | null;
  networkIsolation: boolean;
  maxSeconds: number;
  checkedAt: string;
  error?: string;
}

export interface BlenderFile { name: string; format: string; bytes: number }

export interface BlenderResult {
  ok: boolean;
  blenderVersion?: string;
  files: BlenderFile[];
  warnings: string[];
  stats: Record<string, unknown>;
  timings: Record<string, number>;
  error: { kind: string; message: string; line?: number; code?: string; problems?: unknown[]; traceback?: string[] } | null;
  timedOut: boolean;
  exitCode: number | null;
  log: string[];
}

export interface BlenderEvent { phase: string; detail?: string; progress?: number; [k: string]: unknown }

const LOG_LIMIT = 400;

/** Blender version string ("Blender 4.5.11 LTS" → "4.5.11"), or null when it does not start. */
export function blenderVersion(binary: string): string | null {
  try {
    const r = spawnSync(binary, ["--version"], { encoding: "utf8", timeout: 60_000, env: { PATH: "/usr/bin:/bin", HOME: "/tmp" } });
    const m = /Blender\s+(\d+\.\d+(?:\.\d+)?)/.exec(r.stdout ?? "");
    return m?.[1] ?? null;
  } catch {
    return null;
  }
}

/** Whether this machine can start processes without network (user + network namespace). */
export function canIsolateNetwork(): boolean {
  try {
    const r = spawnSync("unshare", ["-rn", "true"], { timeout: 5_000 });
    return r.status === 0;
  } catch {
    return false;
  }
}

export function parseEventLine(line: string): BlenderEvent | null {
  if (!line.startsWith("SMARTCODE ")) return null;
  try {
    const e = JSON.parse(line.slice(10)) as BlenderEvent;
    return typeof e.phase === "string" ? e : null;
  } catch {
    return null;
  }
}

/** Environment for Blender: no secrets of the server process (API keys, database URL …). */
export function blenderEnv(jobDir: string): NodeJS.ProcessEnv {
  return { PATH: "/usr/local/bin:/usr/bin:/bin", HOME: jobDir, TMPDIR: path.join(jobDir, "tmp"), LANG: "C.UTF-8", PYTHONNOUSERSITE: "1" };
}

export class BlenderRunner {
  constructor(private readonly dataDir: string, private readonly opts: BlenderOptions) {}

  jobDir(id: string) { return path.join(this.dataDir, "blender", id); }
  outputDir(id: string) { return path.join(this.jobDir(id), "out"); }
  statusFile() { return path.join(this.dataDir, "blender", "status.json"); }

  /** Detects Blender and writes status.json (read by the API process for /v1/health). */
  async detect(): Promise<BlenderStatus> {
    let version: string | null = null;
    let error: string | undefined;
    if (this.opts.mode === "local") {
      version = this.opts.blenderPath ? blenderVersion(this.opts.blenderPath) : null;
      if (!version) error = "Blender binary not found or not starting (BLENDER_PATH)";
    } else {
      const r = spawnSync(this.opts.dockerBin ?? "docker", ["run", "--rm", "--network", "none", this.opts.image ?? "", "/opt/blender/blender", "--version"],
        { encoding: "utf8", timeout: 120_000 });
      const m = /Blender\s+(\d+\.\d+(?:\.\d+)?)/.exec(r.stdout ?? "");
      version = m?.[1] ?? null;
      if (!version) error = "Blender image not available (BLENDER_IMAGE)";
    }
    const status: BlenderStatus = {
      available: Boolean(version), mode: this.opts.mode, version,
      networkIsolation: this.opts.mode === "docker" || (this.opts.networkIsolation && canIsolateNetwork()),
      maxSeconds: this.opts.maxSeconds, checkedAt: new Date().toISOString(), error,
    };
    await mkdir(path.dirname(this.statusFile()), { recursive: true });
    await writeFile(this.statusFile(), JSON.stringify(status));
    return status;
  }

  /** Path of the .blend produced by an earlier job (edits continue from it). */
  baseBlendOf(jobId: string): string | null {
    if (!/^[0-9a-f-]{36}$/i.test(jobId)) return null;
    const p = path.join(this.outputDir(jobId), "model.blend");
    return existsSync(p) ? p : null;
  }

  async run(id: string, payload: BlenderRunPayload, signal: AbortSignal, onEvent: (e: BlenderEvent) => void,
            onLog: (line: string) => void): Promise<BlenderResult> {
    const dir = this.jobDir(id);
    await rm(dir, { recursive: true, force: true });
    await mkdir(path.join(dir, "out"), { recursive: true });
    await mkdir(path.join(dir, "tmp"), { recursive: true });
    await copyFile(path.join(BLENDER_SCRIPTS_DIR, "harness.py"), path.join(dir, "harness.py"));
    await copyFile(path.join(BLENDER_SCRIPTS_DIR, "validator.py"), path.join(dir, "validator.py"));
    await writeFile(path.join(dir, "script.py"), payload.script ?? "");
    let base: string | null = null;
    if (payload.baseJobId) {
      const src = this.baseBlendOf(payload.baseJobId);
      if (!src) throw new Error("The base model of this edit is no longer on the server – send it again (baseBlend).");
      base = path.join(dir, "base.blend");
      await copyFile(src, base);
    } else if (payload.baseBlend) {
      base = path.join(dir, "base.blend");
      await writeFile(base, Buffer.from(payload.baseBlend, "base64"));
    }
    await writeFile(path.join(dir, "job.json"), JSON.stringify({
      exports: payload.exports, quality: payload.quality, hasBase: Boolean(base), maxTriangles: 3_000_000,
    }));

    const timeout = Math.min(payload.timeoutSeconds, this.opts.maxSeconds);
    const blenderArgs = (bin: string, jobDir: string, basePath: string | null) => [
      bin, "--background", "--factory-startup", "--disable-autoexec", ...(basePath ? [basePath] : []),
      "--python-exit-code", "9", "--python", path.join(jobDir, "harness.py"), "--", jobDir,
    ];
    let command: string;
    let args: string[];
    let env: NodeJS.ProcessEnv;
    let containerName: string | null = null;
    if (this.opts.mode === "docker") {
      containerName = `smartcode-blender-${id}`;
      command = this.opts.dockerBin ?? "docker";
      args = [
        "run", "--rm", "--name", containerName, "--network", "none", "--cpus", this.opts.cpus,
        "--memory", `${this.opts.memoryMB}m`, "--memory-swap", `${this.opts.memoryMB}m`, "--pids-limit", "512",
        "--read-only", "--tmpfs", "/tmp:rw,nosuid,size=512m", "--security-opt", "no-new-privileges", "--cap-drop", "ALL",
        "--user", "1000:1000", "-e", "HOME=/job", "-e", "TMPDIR=/job/tmp", "-v", `${dir}:/job:rw`, "-w", "/job",
        this.opts.image ?? "", ...blenderArgs("/opt/blender/blender", "/job", base ? "/job/base.blend" : null),
      ];
      env = process.env;
    } else {
      // ulimits: address space, CPU seconds, file size; optional network namespace.
      const isolate = this.opts.networkIsolation && canIsolateNetwork();
      const limits = `ulimit -v ${this.opts.memoryMB * 1024}; ulimit -t ${(timeout + 30) * Math.max(1, os.cpus().length)}; ulimit -f ${2 * 1024 * 1024}; exec "$@"`;
      command = "sh";
      args = ["-c", limits, "sh", ...(isolate ? ["unshare", "-rn"] : []), ...blenderArgs(this.opts.blenderPath ?? "blender", dir, base)];
      env = blenderEnv(dir);
    }

    const run = await new Promise<{ code: number | null; timedOut: boolean; log: string[] }>((resolve, reject) => {
      const child = spawn(command, args, { cwd: dir, env, stdio: ["ignore", "pipe", "pipe"], detached: this.opts.mode === "local" });
      const log: string[] = [];
      let timedOut = false;
      let buffer = "";
      const kill = () => {
        if (containerName) spawn(this.opts.dockerBin ?? "docker", ["kill", containerName], { stdio: "ignore" }).on("error", () => {});
        else if (child.pid) { try { process.kill(-child.pid, "SIGKILL"); } catch { /* already gone */ } }
      };
      const timer = setTimeout(() => { timedOut = true; kill(); }, timeout * 1000);
      const onAbort = () => kill();
      signal.addEventListener("abort", onAbort, { once: true });
      const take = (chunk: Buffer) => {
        buffer += chunk.toString("utf8");
        const lines = buffer.split("\n");
        buffer = lines.pop() ?? "";
        for (const raw of lines) {
          const line = raw.trimEnd();
          if (!line) continue;
          const e = parseEventLine(line);
          if (e) onEvent(e);
          else {
            const clean = redact(line.slice(0, 2000));
            if (log.length < LOG_LIMIT) log.push(clean);
            onLog(clean);
          }
        }
      };
      child.stdout.on("data", take);
      child.stderr.on("data", take);
      child.on("error", (err) => { clearTimeout(timer); signal.removeEventListener("abort", onAbort); reject(err); });
      child.on("close", (code) => {
        clearTimeout(timer);
        signal.removeEventListener("abort", onAbort);
        if (signal.aborted) return reject(new Error("cancelled"));
        resolve({ code, timedOut, log });
      });
    });

    let parsed: Partial<BlenderResult> = {};
    try {
      parsed = JSON.parse(await readFile(path.join(dir, "result.json"), "utf8")) as Partial<BlenderResult>;
    } catch {
      parsed = {};
    }
    // Only files that really exist in out/ are reported.
    const present = new Set(await readdir(path.join(dir, "out")).catch(() => [] as string[]));
    const files = (parsed.files ?? []).filter((f) => present.has(f.name));
    let error = parsed.error ?? null;
    if (run.timedOut) error = { kind: "timeout", message: `Blender was stopped after ${timeout} s (time limit).` };
    else if (!error && !parsed.ok) {
      const tail = run.log.slice(-6).join(" | ");
      error = { kind: "crash", message: `Blender ended without a result (exit code ${run.code}). ${tail}`.slice(0, 1500) };
    }
    // Inputs are not kept; outputs stay for downloads and later edits.
    await rm(path.join(dir, "tmp"), { recursive: true, force: true });
    await rm(path.join(dir, "base.blend"), { force: true });
    return {
      ok: Boolean(parsed.ok) && !run.timedOut, blenderVersion: parsed.blenderVersion, files, warnings: parsed.warnings ?? [],
      stats: parsed.stats ?? {}, timings: parsed.timings ?? {}, error, timedOut: run.timedOut, exitCode: run.code, log: run.log.slice(-80),
    };
  }

  /** Deletes job folders older than `days` (outputs are kept for downloads and edits until then). */
  async cleanup(days: number): Promise<number> {
    const root = path.join(this.dataDir, "blender");
    let removed = 0;
    for (const name of await readdir(root).catch(() => [] as string[])) {
      if (!/^[0-9a-f-]{36}$/i.test(name)) continue;
      const s = await stat(path.join(root, name)).catch(() => null);
      if (s && Date.now() - s.mtimeMs > days * 86_400_000) {
        await rm(path.join(root, name), { recursive: true, force: true });
        removed++;
      }
    }
    return removed;
  }
}

/** Status written by the worker (the API process may run elsewhere with the same data folder). */
export async function readBlenderStatus(dataDir: string): Promise<BlenderStatus | null> {
  try {
    return JSON.parse(await readFile(path.join(dataDir, "blender", "status.json"), "utf8")) as BlenderStatus;
  } catch {
    return null;
  }
}

/** Content type of a result file. */
export function contentType(name: string): string {
  const ext = name.split(".").pop()?.toLowerCase() ?? "";
  return ({
    glb: "model/gltf-binary", blend: "application/x-blender", fbx: "application/octet-stream", usdz: "model/vnd.usdz+zip",
    obj: "text/plain", mtl: "text/plain", stl: "model/stl", png: "image/png", mp4: "video/mp4",
  } as Record<string, string>)[ext] ?? "application/octet-stream";
}
