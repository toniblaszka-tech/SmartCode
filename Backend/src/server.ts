import Fastify, { type FastifyInstance } from "fastify";
import type { UserFolders } from "./userFolders.js";
import rateLimit from "@fastify/rate-limit";
import os from "node:os";
import { VERSION, type Config } from "./config.js";
import type { JobStore } from "./store.js";
import type { EventBus, JobQueue } from "./queue.js";
import { createJobBody } from "./schemas.js";
import { bearer, redact, sha256Hex, verifyToken } from "./security.js";
import fastifyStatic from "@fastify/static";
import type { AccountStore } from "./accounts.js";
import type { Mailer } from "./mailer.js";
import type { SecretBox } from "./totp.js";
import type { VaultCipher } from "./vault.js";
import { registerVaultRoutes } from "./vaultRoutes.js";
import { registerAccountRoutes, sessionUser, type RegistrationMode } from "./accountRoutes.js";
import { createReadStream } from "node:fs";
import { stat } from "node:fs/promises";
import path from "node:path";
import { contentType, readBlenderStatus } from "./blender.js";

export interface ServerDeps {
  config: Pick<Config, "tokenHashes" | "RATE_LIMIT_PER_MINUTE" | "SANDBOX_RUNTIME" | "LLM_DAILY_BUDGET_USD" | "NODE_ENV">
    & { REGISTRATION?: RegistrationMode; SESSION_DAYS?: number; TRUST_PROXY?: string; ACCESS_TOKEN_MINUTES?: number; PUBLIC_URL?: string;
        GOOGLE_CLIENT_ID?: string; GOOGLE_CLIENT_SECRET?: string; APP_URL_SCHEME?: string; SYNC_QUOTA_MB?: number }
    & Partial<Pick<Config, "RESEARCH_ENABLED" | "RESEARCH_MAX_PAGES" | "BRAVE_API_KEY" | "TAVILY_API_KEY" | "SEARXNG_URL">>;
  store: JobStore;
  /** null when no Redis is configured (sync-only deployment): job routes answer 503. */
  queue: JobQueue | null;
  bus: EventBus | null;
  /** SmartCode accounts + chat sync. */
  accounts?: AccountStore;
  /** Encryption of stored secrets (two-factor); tests use a throwaway key. */
  secretBox?: SecretBox;
  /** Secure Vault (users' API keys). Without it the vault routes are not offered. */
  vault?: VaultCipher;
  /** Injected in tests for outgoing calls (Google). */
  fetch?: typeof fetch;
  /** null/undefined = e-mail not configured (verification and reset report "unavailable"). */
  mailer?: Mailer | null;
  /** Directory of the web app, served at "/". */
  webDir?: string;
  /** Data folder shared with the worker (Blender status and result files). */
  dataDir?: string;
  /** Readable per-user folders (DATA_DIR/users/<username>/), see userFolders.ts. */
  userFolders?: UserFolders | null;
}

export async function buildServer(deps: ServerDeps): Promise<FastifyInstance> {
  const app = Fastify({
    bodyLimit: 12 * 1024 * 1024,
    ...(deps.config.TRUST_PROXY ? { trustProxy: deps.config.TRUST_PROXY.split(",").map((x) => x.trim()).filter(Boolean) } : {}),
    logger: deps.config.NODE_ENV === "test" ? false : {
      level: "info",
      redact: { paths: ["req.headers.authorization", "req.headers.cookie"], censor: "[REDACTED]" },
    },
  });

  await app.register(rateLimit, {
    max: deps.config.RATE_LIMIT_PER_MINUTE,
    timeWindow: "1 minute",
    keyGenerator: (req) => {
      const t = bearer(req.headers.authorization);
      return t ? sha256Hex(t).slice(0, 16) : req.ip;
    },
  });

  // Unauthenticated liveness probe for Docker; reveals nothing.
  app.get("/healthz", async () => ({ ok: true }));

  // Security headers for everything (web app included).
  app.addHook("onSend", async (_req, reply) => {
    reply.header("x-content-type-options", "nosniff");
    reply.header("referrer-policy", "no-referrer");
    reply.header("x-frame-options", "DENY");
    reply.header("content-security-policy",
      "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; " +
      "img-src 'self' data: blob:; connect-src 'self'; form-action 'self' https://accounts.google.com; " +
      "frame-ancestors 'none'; base-uri 'none'");
  });

  // Account/sync routes authenticate with user sessions themselves.
  const selfAuthenticated = (url: string) => url.startsWith("/v1/auth/") || url.startsWith("/v1/me") || url.startsWith("/v1/sync/")
    || url.startsWith("/v1/vault");

  app.addHook("onRequest", async (req, reply) => {
    if (!req.url.startsWith("/v1/")) return;
    if (deps.accounts && selfAuthenticated(req.url)) return;
    if (verifyToken(bearer(req.headers.authorization), deps.config.tokenHashes)) return;
    // Signed-in SmartCode users with a confirmed e-mail may also use the job API.
    if (deps.accounts && (await sessionUser(req, deps.accounts))?.emailVerified) return;
    return reply.code(401).send({ error: "unauthorized" });
  });

  if (deps.accounts) {
    registerAccountRoutes(app, {
      accounts: deps.accounts,
      registration: deps.config.REGISTRATION ?? "first-user-only",
      sessionDays: deps.config.SESSION_DAYS ?? 90,
      accessMinutes: deps.config.ACCESS_TOKEN_MINUTES ?? 60,
      mailer: deps.mailer ?? null,
      publicUrl: deps.config.PUBLIC_URL,
      log: (m) => app.log.warn(m),
      rateLimitFactor: deps.config.NODE_ENV === "test" ? 1000 : 1,
      google: deps.config.GOOGLE_CLIENT_ID && deps.config.GOOGLE_CLIENT_SECRET && deps.config.PUBLIC_URL
        ? { clientId: deps.config.GOOGLE_CLIENT_ID, clientSecret: deps.config.GOOGLE_CLIENT_SECRET,
            publicUrl: deps.config.PUBLIC_URL, appScheme: deps.config.APP_URL_SCHEME ?? "smartcode" }
        : null,
      fetch: deps.fetch,
      quotaBytes: (deps.config.SYNC_QUOTA_MB ?? 1024) * 1024 * 1024,
      secretBox: deps.secretBox,
      userFolders: deps.userFolders ?? null,
      audit: (actor, action, detail) => deps.store.audit(actor, action, detail),
    });
    if (deps.vault) {
      registerVaultRoutes(app, {
        accounts: deps.accounts, cipher: deps.vault,
        audit: (actor, action, detail) => deps.store.audit(actor, action, detail),
        rateLimitFactor: deps.config.NODE_ENV === "test" ? 1000 : 1,
      });
    }
  }

  if (deps.webDir) {
    await app.register(fastifyStatic, { root: deps.webDir, prefix: "/", index: ["index.html"] });
  }

  const queue = deps.queue;
  const bus = deps.bus;
  const jobsDisabled = (reply: { code: (n: number) => { send: (b: unknown) => unknown } }) =>
    reply.code(503).send({ error: "jobs are disabled on this server (no REDIS_URL configured)" });

  const actor = (auth: string | undefined) => `token:${sha256Hex(bearer(auth) ?? "").slice(0, 8)}`;

  app.get("/v1/health", async () => ({
    status: "ok",
    version: VERSION,
    queue: queue ? await queue.counts() : null,
    accounts: Boolean(deps.accounts),
    sandbox: deps.config.SANDBOX_RUNTIME,
    llmJobs: deps.config.LLM_DAILY_BUDGET_USD > 0,
    research: deps.config.RESEARCH_ENABLED !== "false",
    researchMaxPages: deps.config.RESEARCH_MAX_PAGES ?? 10_000,
    researchSearchAPIs: [deps.config.BRAVE_API_KEY ? "brave" : null, deps.config.TAVILY_API_KEY ? "tavily" : null, deps.config.SEARXNG_URL ? "searxng" : null]
      .filter(Boolean).concat(["wikipedia", "openalex"]),
    blender: deps.dataDir ? await readBlenderStatus(deps.dataDir) : null,
    resources: {
      loadAverage: os.loadavg(),
      freeMemoryMB: Math.round(os.freemem() / 1024 / 1024),
      rssMB: Math.round(process.memoryUsage().rss / 1024 / 1024),
    },
  }));

  app.post("/v1/jobs", async (req, reply) => {
    if (!queue || !bus) return jobsDisabled(reply);
    const parsed = createJobBody.safeParse(req.body);
    if (!parsed.success) {
      return reply.code(400).send({ error: "invalid request", issues: parsed.error.issues.map((i) => `${i.path.join(".")}: ${i.message}`) });
    }
    const body = parsed.data;
    if (body.type === "sandbox.exec" && deps.config.SANDBOX_RUNTIME !== "docker") {
      return reply.code(503).send({ error: "sandbox execution is disabled on this server" });
    }
    if (body.type === "research.crawl" && deps.config.RESEARCH_ENABLED === "false") {
      return reply.code(503).send({ error: "DeepSearch is disabled on this server" });
    }
    if (body.type === "blender.run") {
      const status = deps.dataDir ? await readBlenderStatus(deps.dataDir) : null;
      if (!status?.available) return reply.code(503).send({ error: "Blender is not available on this server (no Blender worker running)" });
    }
    if (body.type === "llm.complete" && deps.config.LLM_DAILY_BUDGET_USD <= 0) {
      return reply.code(403).send({ error: "LLM jobs are disabled (LLM_DAILY_BUDGET_USD is 0)" });
    }
    const job = await deps.store.create(body.type, body.payload);
    await deps.store.addEvent(job.id, "status", { status: "waiting" });
    await queue.add(job.id, body.type);
    await deps.store.audit(actor(req.headers.authorization), "job.create", `${body.type} ${job.id}`);
    return reply.code(201).send(job);
  });

  app.get("/v1/jobs", async (req) => {
    const limit = Number((req.query as { limit?: string }).limit ?? 50);
    return { jobs: await deps.store.list(Number.isFinite(limit) ? limit : 50) };
  });

  app.get<{ Params: { id: string } }>("/v1/jobs/:id", async (req, reply) => {
    const job = await deps.store.get(req.params.id);
    if (!job) return reply.code(404).send({ error: "not found" });
    const { payload: _payload, ...rest } = job;
    return rest;
  });

  app.post<{ Params: { id: string } }>("/v1/jobs/:id/cancel", async (req, reply) => {
    if (!queue || !bus) return jobsDisabled(reply);
    const job = await deps.store.get(req.params.id);
    if (!job) return reply.code(404).send({ error: "not found" });
    if (job.status === "completed" || job.status === "failed" || job.status === "cancelled") return { ok: true, status: job.status };
    await bus.requestCancel(job.id);
    if (await queue.removeWaiting(job.id)) {
      await deps.store.update(job.id, { status: "cancelled", error: "cancelled" });
      const e = await deps.store.addEvent(job.id, "status", { status: "cancelled" });
      await bus.publish(job.id, e);
    }
    await deps.store.audit(actor(req.headers.authorization), "job.cancel", job.id);
    return { ok: true };
  });

  for (const action of ["pause", "resume"] as const) {
    app.post<{ Params: { id: string } }>(`/v1/jobs/:id/${action}`, async (req, reply) => {
      if (!queue || !bus) return jobsDisabled(reply);
      const job = await deps.store.get(req.params.id);
      if (!job) return reply.code(404).send({ error: "not found" });
      await bus.setPaused(job.id, action === "pause");
      const e = await deps.store.addEvent(job.id, "control", { paused: action === "pause" });
      await bus.publish(job.id, e);
      await deps.store.audit(actor(req.headers.authorization), `job.${action}`, job.id);
      return { ok: true };
    });
  }

  /** Result files of a Blender job (GLB, BLEND, FBX, USDZ, OBJ, STL, PNG, MP4). */
  app.get<{ Params: { id: string; name: string } }>("/v1/jobs/:id/files/:name", async (req, reply) => {
    const { id, name } = req.params;
    if (!/^[0-9a-f-]{36}$/i.test(id) || !/^[a-z0-9][a-z0-9_.-]{0,80}$/i.test(name) || name.includes("..")) return reply.code(400).send({ error: "invalid file" });
    const job = await deps.store.get(id);
    if (!job || job.type !== "blender.run") return reply.code(404).send({ error: "not found" });
    if (!deps.dataDir) return reply.code(404).send({ error: "no files on this server" });
    const dir = path.join(deps.dataDir, "blender", id, "out");
    const file = path.join(dir, name);
    if (!file.startsWith(dir + path.sep)) return reply.code(400).send({ error: "invalid file" });
    const s = await stat(file).catch(() => null);
    if (!s?.isFile()) return reply.code(404).send({ error: "file expired or not created" });
    reply.header("content-type", contentType(name));
    reply.header("content-length", String(s.size));
    reply.header("content-disposition", `attachment; filename="${name}"`);
    return reply.send(createReadStream(file));
  });

  /** Server-sent events: backlog from the database, then live events via Redis. */
  app.get<{ Params: { id: string } }>("/v1/jobs/:id/events", async (req, reply) => {
    if (!queue || !bus) return jobsDisabled(reply);
    const job = await deps.store.get(req.params.id);
    if (!job) return reply.code(404).send({ error: "not found" });

    reply.hijack();
    const res = reply.raw;
    res.writeHead(200, {
      "content-type": "text/event-stream",
      "cache-control": "no-cache, no-transform",
      connection: "keep-alive",
      "x-accel-buffering": "no",
    });
    let lastId = Number(req.headers["last-event-id"] ?? 0) || 0;
    const send = (e: { id: number; kind: string; data: unknown }) => {
      if (e.id <= lastId) return;
      lastId = e.id;
      res.write(`id: ${e.id}\nevent: ${e.kind}\ndata: ${redact(JSON.stringify(e))}\n\n`);
    };
    // Live events that arrive while the stored ones are replayed are held back, otherwise a newer live
    // event would move lastId past older stored events and those would be skipped.
    type Ev = { id: number; kind: string; data: unknown };
    let replaying = true;
    const held: Ev[] = [];
    const unsubscribe = bus.subscribe(job.id, (e) => { if (replaying) held.push(e as Ev); else send(e as Ev); });
    for (const e of await deps.store.events(job.id, lastId)) send(e);
    replaying = false;
    for (const e of held.sort((a, b) => a.id - b.id)) send(e);
    const keepAlive = setInterval(() => res.write(": keep-alive\n\n"), 15_000);
    req.raw.on("close", () => { clearInterval(keepAlive); unsubscribe(); });
  });

  app.setErrorHandler((err: Error & { statusCode?: number }, _req, reply) => {
    const status = err.statusCode && err.statusCode >= 400 ? err.statusCode : 500;
    if (status >= 500) app.log.error({ err: redact(err.message) }, "request failed");
    void reply.code(status).send({ error: status >= 500 ? "internal error" : redact(err.message) });
  });

  return app;
}
