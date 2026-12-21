// SmartCode Server Connect: real SSH/SFTP connections to servers the user added (ssh2 library).
// Only the worker process runs this (network "egress"); the API never opens SSH connections itself.
//
// Safety:
// - Host keys are pinned (SHA-256 fingerprint, OpenSSH format). A changed key aborts the connection.
// - Targets are resolved once and checked: no loopback, private, link-local or carrier-grade NAT
//   addresses (no access to the server's own internal network), unless explicitly allowed.
// - Read-only operations are fixed commands with validated arguments. Everything else is a command
//   the user approved in the app (checked in the processor before anything runs).
import { createHash } from "node:crypto";
import { lookup } from "node:dns/promises";
import { isIP } from "node:net";
import ssh2, { type Client, type ConnectConfig, type SFTPWrapper } from "ssh2";

// ssh2 is CommonJS: take the classes from the default export (named imports fail in Node's ESM loader).
const { Client: SshClient } = ssh2;

export interface SshTarget {
  host: string;
  port: number;
  username: string;
  password?: string;
  privateKey?: string;
  passphrase?: string;
  /** Pinned "SHA256:…" fingerprint; null for the first check of a new server. */
  hostKey: string | null;
}

export class SshError extends Error {
  constructor(readonly kind: "network" | "auth" | "hostkey" | "timeout" | "policy" | "command" | "sftp", message: string,
              readonly observedHostKey?: string) { super(message); }
}

export const fingerprint = (key: Buffer) => `SHA256:${createHash("sha256").update(key).digest("base64").replace(/=+$/, "")}`;

// --- Network policy ------------------------------------------------------------------------------

function ipv4Blocked(ip: string): boolean {
  const [a, b] = ip.split(".").map(Number) as [number, number];
  return a === 0 || a === 10 || a === 127 || (a === 169 && b === 254) || (a === 172 && b >= 16 && b <= 31)
    || (a === 192 && b === 168) || (a === 100 && b >= 64 && b <= 127) || a >= 224;
}
function ipv6Blocked(ip: string): boolean {
  const v = ip.toLowerCase();
  if (v === "::" || v === "::1") return true;
  if (v.startsWith("::ffff:")) return ipv4Blocked(v.slice(7));
  return /^f[cd]/.test(v) || /^fe[89ab]/.test(v) || v.startsWith("ff");
}

/** Resolves the host and returns the address to connect to (DNS answers are not trusted twice). */
export async function resolveTarget(host: string, allowPrivate: boolean): Promise<string> {
  const h = host.trim().replace(/^\[|\]$/g, "");
  let ip = h;
  if (!isIP(h)) {
    try { ip = (await lookup(h, { verbatim: true })).address; }
    catch { throw new SshError("network", `Die Adresse ${host} wurde nicht gefunden.`); }
  }
  const blocked = isIP(ip) === 4 ? ipv4Blocked(ip) : ipv6Blocked(ip);
  if (blocked && !allowPrivate) {
    throw new SshError("policy", "Interne, private und lokale Adressen sind für Server Connect gesperrt. Verwende die öffentliche Adresse des Servers.");
  }
  return ip;
}

// --- Connection ----------------------------------------------------------------------------------

export interface ConnectOptions { allowPrivate: boolean; timeoutMs?: number; signal?: AbortSignal }

export async function connect(t: SshTarget, o: ConnectOptions): Promise<{ client: Client; hostKey: string }> {
  const address = await resolveTarget(t.host, o.allowPrivate);
  let observed = "";
  return await new Promise((resolve, reject) => {
    const client = new SshClient();
    let settled = false;
    const fail = (e: SshError) => { if (!settled) { settled = true; client.end(); reject(e); } };
    const cfg: ConnectConfig = {
      host: address, port: t.port, username: t.username,
      readyTimeout: o.timeoutMs ?? 15_000,
      keepaliveInterval: 15_000, keepaliveCountMax: 3,
      hostVerifier: (key: Buffer) => {
        observed = fingerprint(key);
        return t.hostKey == null || t.hostKey === observed;
      },
      ...(t.privateKey ? { privateKey: t.privateKey, passphrase: t.passphrase } : {}),
      ...(t.password ? { password: t.password, tryKeyboard: true } : {}),
    };
    if (t.password) {
      client.on("keyboard-interactive", (_n, _i, _l, prompts, finish) => finish(prompts.map(() => t.password!)));
    }
    client.on("ready", () => { if (!settled) { settled = true; resolve({ client, hostKey: observed }); } });
    client.on("error", (err: Error & { level?: string; code?: string }) => {
      if (t.hostKey && observed && observed !== t.hostKey) {
        return fail(new SshError("hostkey", `Der Host-Schlüssel des Servers hat sich geändert (jetzt ${observed}). Aus Sicherheitsgründen wurde die Verbindung abgebrochen.`, observed));
      }
      if (err.level === "client-authentication") return fail(new SshError("auth", "Anmeldung abgelehnt: Benutzername, Passwort oder SSH-Schlüssel stimmen nicht.", observed));
      if (/timed out/i.test(err.message)) return fail(new SshError("timeout", "Der Server hat nicht rechtzeitig geantwortet.", observed));
      if (err.code === "ECONNREFUSED") return fail(new SshError("network", `Der Server lehnt Verbindungen auf Port ${t.port} ab.`, observed));
      if (err.code === "EHOSTUNREACH" || err.code === "ENETUNREACH") return fail(new SshError("network", "Der Server ist nicht erreichbar.", observed));
      fail(new SshError("network", `Verbindungsfehler: ${err.message}`, observed));
    });
    o.signal?.addEventListener("abort", () => fail(new SshError("timeout", "Abgebrochen.", observed)), { once: true });
    try { client.connect(cfg); }
    catch (e) { fail(new SshError("auth", `Der SSH-Schlüssel ist ungültig: ${(e as Error).message}`)); }
  });
}

export interface ExecResult { stdout: string; stderr: string; exitCode: number | null; signal: string | null; timedOut: boolean; truncated: boolean; durationMs: number }

/** Runs one command; output is capped, the command is killed at the time limit. */
export function execOn(client: Client, command: string, o: { timeoutMs: number; maxBytes: number; signal?: AbortSignal; onOutput?: (chunk: string) => void }): Promise<ExecResult> {
  const started = Date.now();
  return new Promise((resolve, reject) => {
    client.exec(command, (err, stream) => {
      if (err) return reject(new SshError("command", `Der Befehl konnte nicht gestartet werden: ${err.message}`));
      let out = "", errOut = "", truncated = false, timedOut = false;
      const add = (s: string, which: "out" | "err") => {
        o.onOutput?.(s);
        const cur = which === "out" ? out : errOut;
        if (cur.length + s.length > o.maxBytes) { truncated = true; s = s.slice(0, Math.max(0, o.maxBytes - cur.length)); }
        if (which === "out") out += s; else errOut += s;
      };
      const stop = () => { try { stream.signal("KILL"); } catch { /* not supported by every server */ } stream.close(); };
      const timer = setTimeout(() => { timedOut = true; stop(); }, o.timeoutMs);
      o.signal?.addEventListener("abort", stop, { once: true });
      stream.on("data", (d: Buffer) => add(d.toString("utf8"), "out"));
      stream.stderr.on("data", (d: Buffer) => add(d.toString("utf8"), "err"));
      stream.on("close", (code: number | null, sig?: string) => {
        clearTimeout(timer);
        resolve({ stdout: out, stderr: errOut, exitCode: typeof code === "number" ? code : null, signal: sig ?? null, timedOut, truncated, durationMs: Date.now() - started });
      });
    });
  });
}

const sftpOf = (client: Client) => new Promise<SFTPWrapper>((resolve, reject) =>
  client.sftp((err, sftp) => err ? reject(new SshError("sftp", `SFTP ist auf diesem Server nicht verfügbar: ${err.message}`)) : resolve(sftp)));

export async function sftpList(client: Client, dir: string) {
  const sftp = await sftpOf(client);
  try {
    const real = await new Promise<string>((res, rej) => sftp.realpath(dir || ".", (e, p) => e ? rej(e) : res(p)));
    const list = await new Promise<{ filename: string; attrs: { size: number; mtime: number; mode: number } }[]>((res, rej) =>
      sftp.readdir(real, (e, l) => e ? rej(e) : res(l as never)));
    return {
      path: real,
      entries: list.map((f) => ({ name: f.filename, size: f.attrs.size, modified: new Date(f.attrs.mtime * 1000).toISOString(),
        type: (f.attrs.mode & 0o170000) === 0o040000 ? "dir" : (f.attrs.mode & 0o170000) === 0o120000 ? "link" : "file" }))
        .sort((a, b) => (a.type === "dir" ? 0 : 1) - (b.type === "dir" ? 0 : 1) || a.name.localeCompare(b.name)),
    };
  } catch (e) {
    throw e instanceof SshError ? e : new SshError("sftp", `Ordner nicht lesbar: ${(e as Error).message}`);
  } finally { sftp.end(); }
}

export async function sftpRead(client: Client, file: string, maxBytes: number) {
  const sftp = await sftpOf(client);
  try {
    const st = await new Promise<{ size: number }>((res, rej) => sftp.stat(file, (e, s) => e ? rej(e) : res(s)));
    if (st.size > maxBytes) throw new SshError("sftp", `Die Datei ist zu groß (${st.size} Bytes, höchstens ${maxBytes}).`);
    const data = await new Promise<Buffer>((res, rej) => sftp.readFile(file, (e, d) => e ? rej(e) : res(d)));
    const text = data.includes(0) ? null : data.toString("utf8");
    return { path: file, size: data.length, text, base64: text == null ? data.toString("base64") : null };
  } catch (e) {
    throw e instanceof SshError ? e : new SshError("sftp", `Datei nicht lesbar: ${(e as Error).message}`);
  } finally { sftp.end(); }
}

export async function sftpWrite(client: Client, file: string, content: Buffer) {
  const sftp = await sftpOf(client);
  try {
    await new Promise<void>((res, rej) => sftp.writeFile(file, content, (e) => e ? rej(e) : res()));
    return { path: file, size: content.length };
  } catch (e) {
    throw new SshError("sftp", `Datei konnte nicht geschrieben werden: ${(e as Error).message}`);
  } finally { sftp.end(); }
}

// --- Read-only operations ------------------------------------------------------------------------

/** Single-quoted shell argument. */
export const sh = (s: string) => `'${s.replace(/'/g, `'\\''`)}'`;
const unitName = /^[A-Za-z0-9@._:\\-]{1,120}$/;

export type ReadOp = "check" | "status" | "resources" | "services" | "docker" | "logs" | "files" | "download";
export const READ_OPS: ReadOp[] = ["check", "status", "resources", "services", "docker", "logs", "files", "download"];

/** The fixed command of a read operation (null: done over SFTP). */
export function readCommand(op: ReadOp, args: Record<string, unknown>): string | null {
  switch (op) {
    case "check": return "uname -srm; hostname; id -un";
    case "status": return "hostname; uname -srm; (. /etc/os-release 2>/dev/null && echo \"$PRETTY_NAME\"); cat /proc/uptime; cat /proc/loadavg; nproc";
    case "resources": return "nproc; cat /proc/loadavg; cat /proc/meminfo; df -P -B1 -x tmpfs -x devtmpfs -x overlay -x squashfs 2>/dev/null";
    case "services": return "systemctl list-units --type=service --all --no-pager --no-legend --plain 2>&1 | head -400";
    case "docker": return "docker ps -a --no-trunc --format '{{json .}}' 2>&1 | head -300";
    case "logs": {
      const name = String(args.name ?? "");
      const lines = Math.max(1, Math.min(500, Number(args.lines) || 100));
      if (!unitName.test(name)) throw new SshError("policy", "Ungültiger Dienst- oder Containername.");
      return args.source === "container"
        ? `docker logs --tail ${lines} ${sh(name)} 2>&1`
        : `journalctl -u ${sh(name)} -n ${lines} --no-pager -o short-iso 2>&1`;
    }
    default: return null;
  }
}

const num = (s: string | undefined) => Number(s ?? 0);

/** Turns command output into structured results (only what the commands really printed). */
export function parseRead(op: ReadOp, out: string): unknown {
  const lines = out.split("\n").map((l) => l.trimEnd()).filter((l) => l.length > 0);
  switch (op) {
    case "check": return { system: lines[0] ?? "", hostname: lines[1] ?? "", user: lines[2] ?? "" };
    case "status": {
      const [hostname, kernel, os, uptime, load, cpus] = lines;
      const [l1, l5, l15] = (load ?? "").split(" ");
      return { hostname, kernel, os, uptimeSeconds: Math.round(num(uptime?.split(" ")[0])), load: [num(l1), num(l5), num(l15)], cpus: num(cpus) };
    }
    case "resources": {
      const mem: Record<string, number> = {};
      for (const l of lines) { const m = /^(\w+):\s+(\d+) kB/.exec(l); if (m) mem[m[1]!] = Number(m[2]) * 1024; }
      const [l1, l5, l15] = (lines[1] ?? "").split(" ");
      const disks = lines.filter((l) => l.startsWith("/dev/") || /^\S+\s+\d+\s+\d+\s+\d+\s+\d+%\s+\//.test(l)).map((l) => {
        const p = l.split(/\s+/);
        return { filesystem: p[0], size: num(p[1]), used: num(p[2]), available: num(p[3]), usedPercent: num(p[4]?.replace("%", "")), mount: p[5] };
      }).filter((d) => d.mount);
      return {
        cpus: num(lines[0]), load: [num(l1), num(l5), num(l15)],
        memory: { total: mem.MemTotal ?? 0, available: mem.MemAvailable ?? 0, used: (mem.MemTotal ?? 0) - (mem.MemAvailable ?? 0) },
        swap: { total: mem.SwapTotal ?? 0, free: mem.SwapFree ?? 0 },
        disks,
      };
    }
    case "services": {
      const services = lines.map((l) => l.split(/\s+/)).filter((p) => p[0]?.endsWith(".service"))
        .map((p) => ({ name: p[0]!, load: p[1], active: p[2], sub: p[3], description: p.slice(4).join(" ") }));
      return services.length || !out.trim() ? { services } : { services, error: out.trim().slice(0, 500) };
    }
    case "docker": {
      const containers: unknown[] = [];
      for (const l of lines) {
        try {
          const c = JSON.parse(l) as Record<string, string>;
          containers.push({ id: c.ID?.slice(0, 12), name: c.Names, image: c.Image, state: c.State, status: c.Status, ports: c.Ports, created: c.CreatedAt });
        } catch {
          return { containers: [], error: /permission denied/i.test(out)
            ? "Kein Zugriff auf Docker: Der Server-Benutzer braucht die Gruppe „docker“ (sudo usermod -aG docker BENUTZER)."
            : /not found/i.test(out) ? "Docker ist auf diesem Server nicht installiert." : out.trim().slice(0, 500) };
        }
      }
      return { containers };
    }
    case "logs": return { text: out.slice(-200_000) };
    default: return { text: out };
  }
}
