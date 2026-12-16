import { spawn } from "node:child_process";
import { mkdir, rm, writeFile } from "node:fs/promises";
import path from "node:path";
import { randomUUID } from "node:crypto";
import { sanitizeRelativePath } from "./security.js";
import type { SandboxExecPayload } from "./schemas.js";

export interface SandboxLimits {
  memory: string;
  cpus: string;
  maxSeconds: number;
  allowedImages: string[];
}

export interface SandboxResult {
  exitCode: number | null;
  stdout: string;
  stderr: string;
  timedOut: boolean;
  files: string[];
}

const OUTPUT_LIMIT = 1024 * 1024;

/**
 * Docker arguments for an isolated, network-less, unprivileged, read-only container.
 * Only the job's own workspace directory is writable.
 */
export function buildDockerArgs(opts: {
  name: string;
  image: string;
  workdir: string;
  script: string;
  limits: SandboxLimits;
}): string[] {
  return [
    "run", "--rm",
    "--name", opts.name,
    "--network", "none",
    "--cpus", opts.limits.cpus,
    "--memory", opts.limits.memory,
    "--memory-swap", opts.limits.memory,
    "--pids-limit", "256",
    "--read-only",
    "--tmpfs", "/tmp:rw,noexec,nosuid,size=256m",
    "--security-opt", "no-new-privileges",
    "--cap-drop", "ALL",
    "--user", "1000:1000",
    "-e", "HOME=/tmp",
    "-v", `${opts.workdir}:/workspace:rw`,
    "-w", "/workspace",
    opts.image,
    "sh", "-c", opts.script,
  ];
}

/** Joins commands so the job stops at the first failing command. */
export function buildScript(commands: string[]): string {
  return ["set -e", ...commands].join("\n");
}

export class SandboxRunner {
  constructor(private readonly dataDir: string, private readonly limits: SandboxLimits, private readonly dockerBin = "docker") {}

  async run(payload: SandboxExecPayload, signal: AbortSignal, onLog: (line: string) => void): Promise<SandboxResult> {
    if (!this.limits.allowedImages.includes(payload.image)) {
      throw new Error(`Image not allowed: ${payload.image}`);
    }
    const id = randomUUID();
    const workdir = path.join(this.dataDir, "workspaces", id);
    await mkdir(workdir, { recursive: true, mode: 0o770 });
    const written: string[] = [];
    try {
      for (const f of payload.files) {
        const rel = sanitizeRelativePath(f.path);
        if (!rel) throw new Error(`Invalid path: ${f.path}`);
        const target = path.join(workdir, rel);
        if (!target.startsWith(workdir + path.sep)) throw new Error(`Invalid path: ${f.path}`);
        await mkdir(path.dirname(target), { recursive: true });
        await writeFile(target, f.content, { mode: 0o664 });
        written.push(rel);
      }
      const timeout = Math.min(payload.timeoutSeconds, this.limits.maxSeconds);
      const name = `smartcode-${id}`;
      const args = buildDockerArgs({ name, image: payload.image, workdir, script: buildScript(payload.commands), limits: this.limits });
      return await this.exec(args, name, timeout, signal, onLog, written);
    } finally {
      await rm(workdir, { recursive: true, force: true });
    }
  }

  private exec(args: string[], name: string, timeoutSeconds: number, signal: AbortSignal,
               onLog: (line: string) => void, files: string[]): Promise<SandboxResult> {
    return new Promise((resolve, reject) => {
      const child = spawn(this.dockerBin, args, { stdio: ["ignore", "pipe", "pipe"] });
      let stdout = "";
      let stderr = "";
      let timedOut = false;
      const kill = () => spawn(this.dockerBin, ["kill", name], { stdio: "ignore" }).on("error", () => {});
      const timer = setTimeout(() => { timedOut = true; kill(); }, timeoutSeconds * 1000);
      const onAbort = () => kill();
      signal.addEventListener("abort", onAbort, { once: true });

      const collect = (which: "out" | "err") => (chunk: Buffer) => {
        const text = chunk.toString("utf8");
        if (which === "out" && stdout.length < OUTPUT_LIMIT) stdout += text;
        if (which === "err" && stderr.length < OUTPUT_LIMIT) stderr += text;
        for (const line of text.split("\n")) if (line.trim()) onLog(line.slice(0, 2000));
      };
      child.stdout.on("data", collect("out"));
      child.stderr.on("data", collect("err"));
      child.on("error", (err) => { clearTimeout(timer); signal.removeEventListener("abort", onAbort); reject(err); });
      child.on("close", (code) => {
        clearTimeout(timer);
        signal.removeEventListener("abort", onAbort);
        if (signal.aborted) return reject(new Error("cancelled"));
        resolve({ exitCode: code, stdout: stdout.slice(0, OUTPUT_LIMIT), stderr: stderr.slice(0, OUTPUT_LIMIT), timedOut, files });
      });
    });
  }
}
