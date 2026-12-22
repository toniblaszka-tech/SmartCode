// Job type "server.ssh": every SSH step of Server Connect runs as a persistent job in the worker
// (keeps running when the app is closed; output and result stay in the job store).
import { createHash } from "node:crypto";
import { z } from "zod";
import type { PgServerStore, ServerRow } from "./serverStore.js";
import type { VaultCipher } from "./vault.js";
import { READ_OPS, SshError, connect, execOn, parseRead, readCommand, sftpList, sftpRead, sftpWrite, type ReadOp, type SshTarget } from "./ssh.js";

export interface ServerJobDeps {
  servers: PgServerStore;
  /** Loaded per job, so a key rotation in the API is seen at once. */
  cipher: () => VaultCipher;
  allowPrivate: boolean;
  /** Addresses of the machine SmartCode runs on, and who may connect to it (the owner only). */
  ownAddresses?: () => Promise<string[]>;
  isOwner?: (userId: string) => Promise<boolean>;
}

export const serverJobPayload = z.object({
  serverId: z.string().uuid(),
  op: z.enum(["check", "status", "resources", "services", "docker", "logs", "files", "download", "action"]),
  args: z.record(z.string(), z.unknown()).default({}),
  actionId: z.string().uuid().optional(),
});
export type ServerJobPayload = z.infer<typeof serverJobPayload>;

export const secretName = (serverId: string) => `server.${serverId}.secret`;

/** Binds an approval to exactly this user, server and action content. */
export function actionDigest(a: { userId: string; serverId: string; kind: string; command: string; path: string | null; content: string | null }) {
  const content = createHash("sha256").update(a.content ?? "").digest("hex");
  return createHash("sha256").update([a.userId, a.serverId, a.kind, a.command, a.path ?? "", content].join("\u0000")).digest("hex");
}

export function target(s: ServerRow, cipher: VaultCipher): SshTarget {
  const secret = s.secret ? cipher.open(s.secret, s.userId, secretName(s.id)) : "";
  return {
    host: s.host, port: s.port, username: s.username, hostKey: s.hostKey,
    ...(s.authMethod === "password" ? { password: secret } : { privateKey: secret }),
  };
}

const READ_TIMEOUT_MS = 30_000;
const READ_MAX = 512 * 1024;

export async function runServerJob(
  job: { id: string; owner?: string | null; payload: unknown },
  deps: ServerJobDeps,
  emit: (kind: string, data: unknown) => Promise<void>,
  signal: AbortSignal,
): Promise<unknown> {
  const p = serverJobPayload.parse(job.payload);
  const s = await deps.servers.byId(p.serverId);
  // The job's owner must own the server (jobs are only created by the server routes, but check anyway).
  if (!s || job.owner !== `user:${s.userId}`) throw new Error("Server not found");
  const cipher = deps.cipher();
  const ownAddresses = deps.isOwner && (await deps.isOwner(s.userId)) ? [] : (await deps.ownAddresses?.()) ?? [];

  if (p.op === "action") {
    const a = p.actionId ? await deps.servers.actionById(p.actionId) : null;
    if (!a || a.userId !== s.userId || a.serverId !== s.id) throw new Error("Action not found");
    if (a.digest !== actionDigest(a)) throw new Error("Action content does not match its approval");
    if (s.status !== "active") throw new Error("Server is not active");
    // approved → running happens exactly once: an approval cannot run twice.
    if (!(await deps.servers.startAction(a.id))) throw new Error(`Action is not approved (status ${a.status})`);
    await emit("server", { phase: "connecting", server: s.name });
    try {
      const { client } = await connect(target(s, cipher), { allowPrivate: deps.allowPrivate, ownAddresses, signal });
      try {
        let result: unknown;
        if (a.kind === "upload") {
          const content = Buffer.from(cipher.open(a.content!, s.userId, `server-action.${a.id}`), "base64");
          await emit("server", { phase: "uploading", path: a.path });
          result = { kind: "upload", ...(await sftpWrite(client, a.path!, content)) };
        } else {
          await emit("server", { phase: "running", command: a.command });
          let pending = "";
          let last = 0;
          const flush = async (force = false) => {
            if (!pending || (!force && Date.now() - last < 400)) return;
            const chunk = pending; pending = ""; last = Date.now();
            await emit("output", { text: chunk });
          };
          let chain = Promise.resolve();
          const r = await execOn(client, a.command, { timeoutMs: Math.min(Number(p.args.timeoutSeconds ?? 300), 1_800) * 1000, maxBytes: 1_000_000, signal,
            onOutput: (chunk) => { pending += chunk; chain = chain.then(() => flush()); } });
          await chain; await flush(true);
          result = { kind: "command", exitCode: r.exitCode, signal: r.signal, timedOut: r.timedOut, truncated: r.truncated,
            durationMs: r.durationMs, stdout: r.stdout.slice(-64_000), stderr: r.stderr.slice(-16_000) };
          if (r.timedOut) { await deps.servers.finishAction(a.id, false, result); throw Object.assign(new Error("Time limit exceeded"), { result }); }
        }
        const ok = (result as { exitCode?: number | null }).exitCode == null || (result as { exitCode: number }).exitCode === 0;
        await deps.servers.finishAction(a.id, ok, result);
        return result;
      } finally { client.end(); }
    } catch (e) {
      const current = await deps.servers.actionById(a.id);
      if (current?.status === "running") await deps.servers.finishAction(a.id, false, { error: (e as Error).message });
      throw e;
    }
  }

  // --- Read-only operations (fixed commands, no approval needed) ---
  const op = p.op as ReadOp;
  if (op !== "check" && s.status !== "active") throw new Error("Server is not active");
  const attempt = async () => {
    const { client, hostKey } = await connect(target(s, cipher), { allowPrivate: deps.allowPrivate, ownAddresses, signal });
    try {
      if (op === "files") return { hostKey, data: await sftpList(client, String(p.args.path ?? ".")) };
      if (op === "download") return { hostKey, data: await sftpRead(client, String(p.args.path ?? ""), READ_MAX) };
      const r = await execOn(client, readCommand(op, p.args)!, { timeoutMs: READ_TIMEOUT_MS, maxBytes: READ_MAX, signal });
      if (r.timedOut) throw new SshError("timeout", "Der Server hat nicht rechtzeitig geantwortet.");
      return { hostKey, data: { ...(parseRead(op, r.stdout) as object), exitCode: r.exitCode } };
    } finally { client.end(); }
  };
  try {
    let r;
    try { r = await attempt(); }
    catch (e) {
      // One controlled reconnect for read operations after a network hiccup (never for actions).
      if (!(e instanceof SshError) || (e.kind !== "network" && e.kind !== "timeout") || signal.aborted) throw e;
      await new Promise((res) => setTimeout(res, 1_000));
      r = await attempt();
    }
    if (op === "check") await deps.servers.recordCheck(s.id, true, r.hostKey, null);
    return { op, server: { id: s.id, name: s.name }, hostKey: r.hostKey, ...r.data };
  } catch (e) {
    const err = e instanceof SshError ? e : new SshError("network", (e as Error).message);
    if (op === "check") await deps.servers.recordCheck(s.id, false, err.observedHostKey ?? null, err.message);
    throw Object.assign(new Error(err.message), { result: { op, kind: err.kind, hostKey: err.observedHostKey ?? null } });
  }
}
