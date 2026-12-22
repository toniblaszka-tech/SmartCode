// Server Connect API. Credentials go from the app's native form straight to this API (TLS), are sealed
// with the Secure Vault and never returned, logged or given to an AI model. SSH runs in the worker as
// persistent jobs. Changing actions need an approval the user gives in the app; the approval is bound
// to user, server and the exact action content.
import { randomUUID } from "node:crypto";
import type { FastifyInstance, FastifyReply, FastifyRequest } from "fastify";
import { z } from "zod";
import ssh2 from "ssh2";

const sshUtils = ssh2.utils;
import type { SessionUser } from "./accounts.js";
import type { JobStore } from "./store.js";
import type { JobQueue } from "./queue.js";
import type { VaultCipher } from "./vault.js";
import type { ActionRow, PgServerStore, ServerRow } from "./serverStore.js";
import { actionDigest, secretName, type ServerJobPayload } from "./serverJobs.js";
import { READ_OPS } from "./ssh.js";

export interface ServerRouteDeps {
  servers: PgServerStore;
  store: JobStore;
  queue: JobQueue | null;
  cipher: VaultCipher;
  requireUser: (req: FastifyRequest, reply: FastifyReply) => Promise<SessionUser | null>;
  audit?: (actor: string, action: string, detail?: string) => Promise<void>;
  limit: (max: number, window: string) => object;
  /** How long a read operation may take before the API answers "still running" (ms). */
  waitMs?: number;
}

const hostRe = /^(?=.{1,253}$)([A-Za-z0-9-]{1,63}\.)*[A-Za-z0-9-]{1,63}$|^\[?[0-9A-Fa-f:.]{2,45}\]?$/;
const userRe = /^[A-Za-z_][A-Za-z0-9_.-]{0,31}$/;

const createBody = z.object({
  name: z.string().trim().min(1).max(60),
  host: z.string().trim().regex(hostRe, "Ungültige IP-Adresse oder Domain."),
  port: z.number().int().min(1).max(65535).default(22),
  username: z.string().trim().regex(userRe, "Ungültiger Benutzername."),
  authMethod: z.enum(["password", "key", "generated"]),
  secret: z.string().max(16_384).optional(),
});

/** How risky a command is (shown on the approval card; every command needs an approval anyway). */
export function riskOf(command: string): "low" | "medium" | "high" {
  const c = ` ${command.toLowerCase()} `;
  if (/\b(rm|rmdir|shred|mkfs\S*|dd|reboot|shutdown|poweroff|halt|userdel|passwd|ufw|iptables|nft|wipefs|fdisk|parted)\b|docker\s+(rm|rmi|system\s+prune|volume\s+rm|network\s+rm)|systemctl\s+(stop|disable|mask)|chmod\s+-r|chown\s+-r|>\s*\/(etc|boot|usr|var)\//.test(c)) return "high";
  if (/\b(apt|apt-get|dpkg|yum|dnf|apk|snap|pip3?|npm|pnpm|yarn|mv|cp|sed\s+-i|tee|chmod|chown|crontab|kill|pkill|useradd|usermod|git)\b|systemctl\s+(start|restart|reload|enable)|service\s+\S+\s+(start|stop|restart)|docker\s+(run|start|stop|restart|compose|pull|exec|update)|>/.test(c)) return "medium";
  return "low";
}

export function registerServerRoutes(app: FastifyInstance, deps: ServerRouteDeps) {
  const { servers } = deps;
  const waitMs = deps.waitMs ?? 45_000;

  const view = (s: ServerRow) => ({
    id: s.id, name: s.name, host: s.host, port: s.port, username: s.username, authMethod: s.authMethod,
    status: s.status, hostKey: s.hostKey, observedHostKey: s.observedHostKey, publicKey: s.publicKey,
    lastCheckAt: s.lastCheckAt?.toISOString() ?? null, lastCheckOk: s.lastCheckOk, lastError: s.lastError,
  });
  const actionView = (a: ActionRow) => ({
    id: a.id, serverId: a.serverId, kind: a.kind, command: a.command, path: a.path, reason: a.reason, risk: a.risk,
    status: a.status, jobId: a.jobId, result: a.result, createdAt: a.createdAt.toISOString(),
    decidedAt: a.decidedAt?.toISOString() ?? null, expiresAt: a.expiresAt.toISOString(),
  });

  /** Runs one SSH step as a persistent job and waits for it (the job keeps running if the wait ends). */
  async function runJob(userId: string, payload: ServerJobPayload, wait: number) {
    if (!deps.queue) throw Object.assign(new Error("Server Connect braucht den Worker-Dienst (Redis-Warteschlange), der auf diesem Server nicht läuft."), { statusCode: 503 });
    // One account may not fill the worker with waiting SSH connections.
    if ((running.get(userId) ?? 0) >= 6) throw Object.assign(new Error("Zu viele gleichzeitige Serverabfragen. Bitte warte kurz."), { statusCode: 429 });
    running.set(userId, (running.get(userId) ?? 0) + 1);
    try { return await runOne(deps.queue, userId, payload, wait); }
    finally { const n = (running.get(userId) ?? 1) - 1; if (n > 0) running.set(userId, n); else running.delete(userId); }
  }
  const running = new Map<string, number>();
  async function runOne(queue: JobQueue, userId: string, payload: ServerJobPayload, wait: number) {
    const job = await deps.store.create("server.ssh", payload, `user:${userId}`);
    await queue.add(job.id, "server.ssh");
    const until = Date.now() + wait;
    for (;;) {
      const j = await deps.store.get(job.id);
      if (j && (j.status === "completed" || j.status === "failed" || j.status === "cancelled")) return { jobId: job.id, status: j.status, result: j.result, error: j.error };
      if (Date.now() > until) return { jobId: job.id, status: j?.status ?? "waiting", result: null, error: null };
      await new Promise((r) => setTimeout(r, 150));
    }
  }

  async function owned(req: FastifyRequest, reply: FastifyReply) {
    const user = await deps.requireUser(req, reply); if (!user) return null;
    const s = await servers.get(user.id, (req.params as { id: string }).id);
    if (!s) { await reply.code(404).send({ error: "Dieser Server ist in deinem Konto nicht hinterlegt." }); return null; }
    return { user, s };
  }

  app.get("/v1/servers", async (req, reply) => {
    const user = await deps.requireUser(req, reply); if (!user) return;
    return { servers: (await servers.list(user.id)).map(view) };
  });

  // 1. New server (draft). "generated": SmartCode creates an Ed25519 key; the user adds the public key on the server.
  app.post("/v1/servers", deps.limit(20, "10 minutes"), async (req, reply) => {
    const user = await deps.requireUser(req, reply); if (!user) return;
    const parsed = createBody.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: parsed.error.issues[0]?.message ?? "Ungültige Eingabe." });
    const b = parsed.data;
    let secret: string; let publicKey: string | null = null;
    if (b.authMethod === "generated") {
      const pair = sshUtils.generateKeyPairSync("ed25519", { comment: `smartcode-${user.username}` });
      secret = pair.private; publicKey = pair.public;
    } else {
      secret = (b.secret ?? "").trim();
      if (!secret) return reply.code(400).send({ error: b.authMethod === "password" ? "Das Passwort fehlt." : "Der private SSH-Schlüssel fehlt." });
      if (b.authMethod === "key") {
        const k = sshUtils.parseKey(secret);
        if (k instanceof Error) {
          return reply.code(400).send({ error: /encrypted|passphrase/i.test(k.message)
            ? "Der Schlüssel ist mit einer Passphrase geschützt. Bitte verwende einen Schlüssel ohne Passphrase oder die Option „SmartCode-Schlüssel“."
            : "Das ist kein gültiger privater SSH-Schlüssel." });
        }
      }
    }
    if ((await servers.count(user.id)) >= 20) return reply.code(409).send({ error: "Höchstens 20 Server pro Konto." });
    const s = await servers.create(user.id, { name: b.name, host: b.host.replace(/^\[|\]$/g, ""), port: b.port, username: b.username,
      authMethod: b.authMethod, secret: null, publicKey });
    await servers.setSecret(s.id, deps.cipher.seal(secret, user.id, secretName(s.id)));
    await deps.audit?.(`user:${user.id}`, "server.draft", `${b.host}:${b.port}`);
    return reply.code(201).send({ server: view({ ...s, publicKey }) });
  });

  // 2. Test the connection (real SSH). For a draft the host key is shown for confirmation.
  app.post("/v1/servers/:id/check", deps.limit(30, "10 minutes"), async (req, reply) => {
    const o = await owned(req, reply); if (!o) return;
    const r = await runJob(o.user.id, { serverId: o.s.id, op: "check", args: {} }, waitMs);
    const res = (r.result ?? {}) as Record<string, unknown>;
    if (r.status !== "completed") {
      return { ok: false, running: r.status === "waiting" || r.status === "active", jobId: r.jobId, error: r.error ?? "Die Prüfung läuft noch.",
        kind: res.kind ?? null, hostKey: res.hostKey ?? null };
    }
    return { ok: true, jobId: r.jobId, hostKey: res.hostKey, system: res.system, hostname: res.hostname, user: res.user,
      hostKeyNew: o.s.status === "draft" };
  });

  // 3. Save: the user confirmed the host key shown after a successful check; it is pinned from now on.
  const activateBody = z.object({ name: z.string().trim().min(1).max(60), hostKey: z.string().startsWith("SHA256:").max(100) });
  app.post("/v1/servers/:id/activate", async (req, reply) => {
    const o = await owned(req, reply); if (!o) return;
    const parsed = activateBody.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: "Ungültige Eingabe." });
    const s = await servers.activate(o.user.id, o.s.id, parsed.data.name, parsed.data.hostKey);
    if (!s) return reply.code(409).send({ error: "Bitte teste die Verbindung zuerst erfolgreich – erst dann kann der Server gespeichert werden." });
    await deps.audit?.(`user:${o.user.id}`, "server.added", `${s.host}:${s.port}`);
    return { server: view(s) };
  });

  app.patch("/v1/servers/:id", async (req, reply) => {
    const o = await owned(req, reply); if (!o) return;
    const parsed = z.object({ name: z.string().trim().min(1).max(60) }).safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: "Ungültiger Name." });
    await servers.rename(o.user.id, o.s.id, parsed.data.name);
    return { ok: true };
  });

  app.delete("/v1/servers/:id", async (req, reply) => {
    const o = await owned(req, reply); if (!o) return;
    await servers.remove(o.user.id, o.s.id);
    await deps.audit?.(`user:${o.user.id}`, "server.removed", `${o.s.host}:${o.s.port}`);
    return { ok: true };
  });

  // Read-only information (fixed commands): status, resources, services, docker, logs, files, download.
  const inspectBody = z.object({ op: z.enum(READ_OPS.filter((x) => x !== "check") as [string, ...string[]]), args: z.record(z.string(), z.unknown()).default({}) });
  app.post("/v1/servers/:id/inspect", deps.limit(120, "10 minutes"), async (req, reply) => {
    const o = await owned(req, reply); if (!o) return;
    if (o.s.status !== "active") return reply.code(409).send({ error: "Der Server ist noch nicht gespeichert." });
    const parsed = inspectBody.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: "Ungültige Abfrage." });
    const args = Object.fromEntries(Object.entries(parsed.data.args).filter(([k]) => ["path", "name", "source", "lines"].includes(k)));
    const r = await runJob(o.user.id, { serverId: o.s.id, op: parsed.data.op as ServerJobPayload["op"], args }, waitMs);
    if (r.status === "completed") return { ok: true, jobId: r.jobId, result: r.result };
    if (r.status === "failed") return reply.code(502).send({ ok: false, jobId: r.jobId, error: r.error, result: r.result });
    return { ok: false, running: true, jobId: r.jobId };
  });

  // Changing actions: created pending; nothing runs until the user approves in the app.
  const actionBody = z.object({
    kind: z.enum(["command", "upload"]).default("command"),
    command: z.string().max(4_000).optional(),
    path: z.string().max(1_000).optional(),
    content: z.string().max(700_000).optional(),
    contentEncoding: z.enum(["utf8", "base64"]).default("utf8"),
    reason: z.string().trim().max(500).default(""),
  });
  app.post("/v1/servers/:id/actions", deps.limit(60, "10 minutes"), async (req, reply) => {
    const o = await owned(req, reply); if (!o) return;
    if (o.s.status !== "active") return reply.code(409).send({ error: "Der Server ist noch nicht gespeichert." });
    const parsed = actionBody.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: "Ungültige Aktion." });
    const b = parsed.data;
    const id = randomUUID();
    let command: string; let path: string | null = null; let content: string | null = null;
    if (b.kind === "command") {
      command = (b.command ?? "").trim();
      if (!command || /[\u0000]/.test(command)) return reply.code(400).send({ error: "Der Befehl fehlt." });
    } else {
      path = (b.path ?? "").trim();
      if (!path || path.includes("\u0000")) return reply.code(400).send({ error: "Der Zielpfad fehlt." });
      const bytes = b.contentEncoding === "base64" ? Buffer.from(b.content ?? "", "base64") : Buffer.from(b.content ?? "", "utf8");
      if (bytes.length > 512 * 1024) return reply.code(400).send({ error: "Die Datei ist zu groß (höchstens 512 KB)." });
      content = deps.cipher.seal(bytes.toString("base64"), o.user.id, `server-action.${id}`);
      command = `upload ${path} (${bytes.length} Bytes)`;
    }
    const risk = b.kind === "upload" ? "medium" : riskOf(command);
    const a = await servers.createAction({ id, userId: o.user.id, serverId: o.s.id, kind: b.kind, command, path, content, reason: b.reason, risk,
      digest: actionDigest({ userId: o.user.id, serverId: o.s.id, kind: b.kind, command, path, content }), expires: new Date(Date.now() + 30 * 60_000) });
    await deps.audit?.(`user:${o.user.id}`, "server.action.requested", `${o.s.name}: ${command.slice(0, 200)}`);
    return reply.code(201).send({ action: actionView(a) });
  });

  app.get("/v1/server-actions", async (req, reply) => {
    const user = await deps.requireUser(req, reply); if (!user) return;
    const serverId = (req.query as { serverId?: string }).serverId;
    if (serverId && !z.string().uuid().safeParse(serverId).success) return reply.code(400).send({ error: "invalid server" });
    return { actions: (await servers.listActions(user.id, serverId)).map(actionView) };
  });

  app.get("/v1/server-actions/:id", async (req, reply) => {
    const user = await deps.requireUser(req, reply); if (!user) return;
    const a = await servers.getAction(user.id, (req.params as { id: string }).id);
    if (!a) return reply.code(404).send({ error: "Aktion nicht gefunden." });
    return { action: actionView(a) };
  });

  // The approval: only the signed-in owner, only while pending and not expired; starts the persistent job.
  app.post("/v1/server-actions/:id/approve", deps.limit(60, "10 minutes"), async (req, reply) => {
    const user = await deps.requireUser(req, reply); if (!user) return;
    if (!deps.queue) return reply.code(503).send({ error: "Server Connect braucht den Worker-Dienst, der auf diesem Server nicht läuft." });
    const a = await servers.decide(user.id, (req.params as { id: string }).id, true);
    if (!a) return reply.code(409).send({ error: "Diese Aktion kann nicht mehr genehmigt werden (abgelaufen, schon entschieden oder nicht deine)." });
    const job = await deps.store.create("server.ssh", { serverId: a.serverId, op: "action", args: {}, actionId: a.id }, `user:${user.id}`);
    await servers.setActionJob(a.id, job.id);
    await deps.queue.add(job.id, "server.ssh");
    await deps.audit?.(`user:${user.id}`, "server.action.approved", a.command.slice(0, 200));
    return { action: actionView({ ...a, jobId: job.id }) };
  });

  app.post("/v1/server-actions/:id/reject", async (req, reply) => {
    const user = await deps.requireUser(req, reply); if (!user) return;
    const a = await servers.decide(user.id, (req.params as { id: string }).id, false);
    if (!a) return reply.code(409).send({ error: "Diese Aktion ist nicht mehr offen." });
    await deps.audit?.(`user:${user.id}`, "server.action.rejected", a.command.slice(0, 200));
    return { action: actionView(a) };
  });
}
