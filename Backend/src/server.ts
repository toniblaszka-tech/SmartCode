import Fastify, { type FastifyInstance, type FastifyReply, type FastifyRequest } from "fastify";

const STARTED_AT = new Date().toISOString();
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
import { registerServerRoutes } from "./serverRoutes.js";
import type { PgServerStore } from "./serverStore.js";
import { MIGRATIONS } from "./accounts.js";
import { registerResourceRoutes, type ResourceKeys } from "./resourceKeys.js";
import { apiLang, localizeAnswer } from "./serverText.js";
import { registerBetaRoutes } from "./betaRoutes.js";
import { registerAccessHelpRoutes } from "./accessHelp.js";
import type { PgBetaStore } from "./betaStore.js";
import { SecurityCounters, registerSecurityRoutes } from "./securityRoutes.js";
import { clientKey } from "./netPolicy.js";
import { registerAccountRoutes, sessionUser, type RegistrationMode } from "./accountRoutes.js";
import { createReadStream } from "node:fs";
import { stat } from "node:fs/promises";
import path from "node:path";
import { contentType, readBlenderStatus } from "./blender.js";

export interface ServerDeps {
  config: Pick<Config, "tokenHashes" | "RATE_LIMIT_PER_MINUTE" | "SANDBOX_RUNTIME" | "LLM_DAILY_BUDGET_USD" | "NODE_ENV">
    & { REGISTRATION?: RegistrationMode; SESSION_DAYS?: number; TRUST_PROXY?: string; ACCESS_TOKEN_MINUTES?: number; PUBLIC_URL?: string;
        GOOGLE_CLIENT_ID?: string; GOOGLE_CLIENT_SECRET?: string; APP_URL_SCHEME?: string; SYNC_QUOTA_MB?: number;
        GITHUB_CLIENT_ID?: string; GITHUB_CLIENT_SECRET?: string; DISCORD_CLIENT_ID?: string; DISCORD_CLIENT_SECRET?: string; APPLE_BUNDLE_ID?: string; SMARTCODE_RELEASE?: string; DATA_DIR?: string; HOST_STATUS_DIR?: string; SECURITY_REPORT_URL?: string; REDIS_URL?: string; SERVER_CONNECT_ALLOW_PRIVATE?: string }
    & Partial<Pick<Config, "RESEARCH_ENABLED" | "RESEARCH_MAX_PAGES" | "BRAVE_API_KEY" | "TAVILY_API_KEY" | "SEARXNG_URL" | "ADMIN_SECOND_FACTOR">>;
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
  /** Keys for the encrypted resources inside the app. */
  resourceKeys?: ResourceKeys;
  /** Server Connect (needs accounts, vault and the job queue). */
  servers?: PgServerStore;
  /** Closed beta (access gate, codes, roles, settings, feedback). */
  beta?: PgBetaStore;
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
  /** Tests only: where the log goes. */
  logStream?: { write(line: string): void };
}

export async function buildServer(deps: ServerDeps): Promise<FastifyInstance> {
  const app = Fastify({
    bodyLimit: 12 * 1024 * 1024,
    ...(deps.config.TRUST_PROXY ? { trustProxy: deps.config.TRUST_PROXY.split(",").map((x) => x.trim()).filter(Boolean) } : {}),
    logger: deps.config.NODE_ENV === "test" ? false : {
      level: "info",
      redact: { paths: ["req.headers.authorization", "req.headers.cookie"], censor: "[REDACTED]" },
      ...(deps.logStream ? { stream: deps.logStream } : {}),
      // Addresses are logged without their query: it holds one-time links and sign-in codes.
      serializers: { req: (r: { method?: string; url?: string; ip?: string }) => ({ method: r.method, url: (r.url ?? "").split("?")[0], remoteAddress: r.ip }) },
    },
  });

  await app.register(rateLimit, {
    max: deps.config.RATE_LIMIT_PER_MINUTE,
    timeWindow: "1 minute",
    // Sign-in routes count per address: the token header is free text there, and a new made-up token per
    // request must not open a new limit. Elsewhere signed-in people behind one address do not share a limit.
    keyGenerator: (req) => {
      const t = bearer(req.headers.authorization);
      const route = req.routeOptions.url ?? "";
      const anonymous = !t || !/^sc[sw]_/.test(t) || route.startsWith("/v1/auth/") || !route.startsWith("/v1/");
      return anonymous ? `ip:${clientKey(req.ip)}` : `t:${sha256Hex(t).slice(0, 24)}`;
    },
  });

  // Ceiling per address over everything, whatever tokens are sent (counted before any database work).
  const perAddress = new Map<string, { at: number; n: number }>();
  const ceiling = deps.config.RATE_LIMIT_PER_MINUTE * 10;
  app.addHook("onRequest", async (req, reply) => {
    const key = clientKey(req.ip), now = Date.now();
    const e = perAddress.get(key);
    if (!e || now - e.at > 60_000) {
      if (perAddress.size > 20_000) perAddress.clear();
      perAddress.set(key, { at: now, n: 1 });
    } else if (++e.n > ceiling) {
      return reply.code(429).header("retry-after", "60").send({ error: "Zu viele Anfragen. Bitte warte eine Minute." });
    }
  });
  // Same answer as Fastify's own, but without the query (its version also writes the full address to the log).
  app.setNotFoundHandler((req, reply) => reply.code(404).send({
    message: `Route ${req.method}:${req.url.split("?")[0]} not found`, error: "Not Found", statusCode: 404 }));
  const counters = new SecurityCounters();
  app.addHook("onResponse", async (_req, reply) => { counters.count(reply.statusCode); });

  // Unauthenticated liveness probe for Docker; reveals nothing.
  app.get("/healthz", async () => ({ ok: true }));

  // The server's own messages in the language of the app (Accept-Language). Chats and projects are never touched:
  // nested texts only in the pages for administration and Server Connect.
  app.addHook("preSerialization", async (req, _reply, payload) => {
    const url = req.routeOptions.url ?? "";
    return localizeAnswer(apiLang(req), payload, url.startsWith("/v1/admin/security") || url.startsWith("/v1/server"));
  });

  // Security headers for everything (web app included).
  app.addHook("onSend", async (_req, reply) => {
    reply.header("x-content-type-options", "nosniff");
    reply.header("referrer-policy", "no-referrer");
    reply.header("x-frame-options", "DENY");
    reply.header("content-security-policy",
      "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; " +
      "img-src 'self' data: blob:; connect-src 'self'; form-action 'self' https://accounts.google.com https://github.com https://discord.com; " +
      "frame-ancestors 'none'; base-uri 'none'");
  });

  // Account/sync routes authenticate with user sessions themselves.
  const selfAuthenticated = (url: string) => url.startsWith("/v1/auth/") || url.startsWith("/v1/me") || url.startsWith("/v1/sync/")
    || url.startsWith("/v1/vault") || url.startsWith("/v1/identities") || url.startsWith("/v1/github/")
    || url.startsWith("/v1/discord/") || url.startsWith("/v1/admin/") || url.startsWith("/v1/servers")
    || url.startsWith("/v1/server-actions") || url.startsWith("/v1/diagnostics") || url.startsWith("/v1/beta/")
    || url.startsWith("/v1/owner/") || url.startsWith("/v1/feedback") || url.startsWith("/v1/resources/");
  const pair = (clientId?: string, clientSecret?: string) => clientId && clientSecret ? { clientId, clientSecret } : null;

  app.addHook("onRequest", async (req, reply) => {
    // The matched route, never the raw URL: "/%761/jobs" is the same route as "/v1/jobs".
    const route = req.routeOptions.url ?? "";
    if (!route.startsWith("/v1/")) return;
    if (deps.accounts && selfAuthenticated(route)) return;
    if (verifyToken(bearer(req.headers.authorization), deps.config.tokenHashes)) return;
    // Signed-in SmartCode users with a confirmed e-mail may also use the job API.
    if (deps.accounts && (await sessionUser(req, deps.accounts))?.emailVerified) return;
    return reply.code(401).send({ error: "unauthorized" });
  });

  if (deps.accounts) {
    const account = registerAccountRoutes(app, {
      accounts: deps.accounts,
      registration: deps.config.REGISTRATION ?? "first-user-only",
      betaRegistrations: deps.beta ? async () => (await deps.beta!.settings()).registrations : undefined,
      sessionDays: deps.config.SESSION_DAYS ?? 90,
      accessMinutes: deps.config.ACCESS_TOKEN_MINUTES ?? 60,
      mailer: deps.mailer ?? null,
      publicUrl: deps.config.PUBLIC_URL,
      log: (m) => app.log.warn(m),
      rateLimitFactor: deps.config.NODE_ENV === "test" ? 1000 : 1,
      identity: {
        appScheme: deps.config.APP_URL_SCHEME ?? "smartcode",
        cipher: deps.vault ?? null,
        env: {
          google: pair(deps.config.GOOGLE_CLIENT_ID, deps.config.GOOGLE_CLIENT_SECRET),
          github: pair(deps.config.GITHUB_CLIENT_ID, deps.config.GITHUB_CLIENT_SECRET),
          discord: pair(deps.config.DISCORD_CLIENT_ID, deps.config.DISCORD_CLIENT_SECRET),
          appleBundleId: deps.config.APPLE_BUNDLE_ID ?? null,
        },
      },
      fetch: deps.fetch,
      quotaBytes: (deps.config.SYNC_QUOTA_MB ?? 1024) * 1024 * 1024,
      secretBox: deps.secretBox,
      userFolders: deps.userFolders ?? null,
      audit: (actor, action, detail) => deps.store.audit(actor, action, detail),
    });
    const accounts = deps.accounts;
    const requireVerified = async (req: FastifyRequest, reply: FastifyReply) => {
      const u = await sessionUser(req, accounts);
      if (!u) { await reply.code(401).send({ error: "unauthorized" }); return null; }
      if (!u.emailVerified) { await reply.code(403).send({ error: "Bitte bestätige zuerst deine E-Mail-Adresse." }); return null; }
      return u;
    };
    const factor = deps.config.NODE_ENV === "test" ? 1000 : 1;
    if (deps.beta) {
      const { requireAdmin } = registerBetaRoutes(app, { beta: deps.beta, accounts, release: deps.config.SMARTCODE_RELEASE ?? null, dataDir: deps.dataDir,
        secondFactor: deps.config.ADMIN_SECOND_FACTOR === "true",
        limit: (max, timeWindow) => ({ config: { rateLimit: { max: max * factor, timeWindow } } }) });
      if (deps.config.PUBLIC_URL) {
        registerAccessHelpRoutes(app, { accounts, publicUrl: deps.config.PUBLIC_URL, mail: deps.mailer != null, requireAdmin, ...account,
          audit: (actor, action, detail) => deps.beta!.audit(actor, action, detail ?? ""),
          limit: (max, timeWindow) => ({ config: { rateLimit: { max: max * factor, timeWindow } } }) });
      }
      registerSecurityRoutes(app, { beta: deps.beta, accounts, counters, requireAdmin, release: deps.config.SMARTCODE_RELEASE ?? null,
        dataDir: deps.dataDir, statusDir: deps.config.HOST_STATUS_DIR, reportUrl: deps.config.SECURITY_REPORT_URL, config: { ...deps.config, NODE_ENV: deps.config.NODE_ENV ?? "" },
        migrations: async () => ({ applied: await accounts.appliedMigrations().catch(() => null), expected: MIGRATIONS.length }), fetch: deps.fetch,
        limit: (max, timeWindow) => ({ config: { rateLimit: { max: max * factor, timeWindow } } }) });
    }
    if (deps.resourceKeys) {
      registerResourceRoutes(app, { keys: deps.resourceKeys, requireUser: requireVerified,
        audit: async (actor, action, detail) => { await deps.store.audit(actor, action, detail ?? ""); },
        limit: (max, timeWindow) => ({ config: { rateLimit: { max: max * factor, timeWindow } } }) });
    }
    if (deps.vault && deps.servers) {
      registerServerRoutes(app, {
        servers: deps.servers, store: deps.store, queue: deps.queue, cipher: deps.vault, requireUser: requireVerified,
        audit: (actor, action, detail) => deps.store.audit(actor, action, detail),
        limit: (max, timeWindow) => ({ config: { rateLimit: { max: max * factor, timeWindow } } }),
      });
    }
    // Which backend runs, and whether the services the app needs are there (signed-in users only).
    app.get("/v1/diagnostics", async (req, reply) => {
      const u = await requireVerified(req, reply); if (!u) return;
      const applied = await accounts.appliedMigrations().catch(() => null);
      return {
        release: deps.config.SMARTCODE_RELEASE ?? null, version: VERSION, startedAt: STARTED_AT,
        api: { identities: true, linkedAccounts: true, serverConnect: Boolean(deps.vault && deps.servers && deps.queue), vault: Boolean(deps.vault) },
        database: { migrations: applied, expected: MIGRATIONS.length, upToDate: applied === MIGRATIONS.length },
        queue: deps.queue ? await deps.queue.counts().catch(() => null) : null,
        worker: deps.queue ? "queue" : "missing",
      };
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

  /**
   * Who is asking: the server owner (worker token, sees every job) or a SmartCode account, which only ever
   * sees and controls its own jobs (owner "user:<id>").
   */
  type Access = { admin: boolean; owner: string | null; actor: string };
  const accessOf = async (req: FastifyRequest): Promise<Access | null> => {
    if (verifyToken(bearer(req.headers.authorization), deps.config.tokenHashes)) {
      return { admin: true, owner: null, actor: actor(req.headers.authorization) };
    }
    const u = deps.accounts ? await sessionUser(req, deps.accounts) : null;
    return u?.emailVerified ? { admin: false, owner: `user:${u.id}`, actor: `user:${u.id}` } : null;
  };
  /** The job, if this caller may see it – otherwise null (answered as 404, never revealing other accounts' jobs). */
  const ownJob = async (req: FastifyRequest, id: string) => {
    const access = await accessOf(req);
    if (!access) return null;
    const job = await deps.store.get(id);
    if (!job) return null;
    if (!access.admin && job.owner !== access.owner) return null;
    return { job, access };
  };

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
    const access = await accessOf(req);
    if (!access) return reply.code(401).send({ error: "unauthorized" });
    // Edits continue from an earlier model – only from one of the caller's own jobs.
    if (body.type === "blender.run" && body.payload.baseJobId && !(await ownJob(req, body.payload.baseJobId))) {
      return reply.code(404).send({ error: "Das Ausgangsmodell wurde nicht gefunden." });
    }
    const job = await deps.store.create(body.type, body.payload, access.owner);
    await deps.store.addEvent(job.id, "status", { status: "waiting" });
    await queue.add(job.id, body.type);
    await deps.store.audit(access.actor, "job.create", `${body.type} ${job.id}`);
    return reply.code(201).send(job);
  });

  app.get("/v1/jobs", async (req, reply) => {
    const access = await accessOf(req);
    if (!access) return reply.code(401).send({ error: "unauthorized" });
    const limit = Number((req.query as { limit?: string }).limit ?? 50);
    return { jobs: await deps.store.list(Number.isFinite(limit) ? limit : 50, access.admin ? undefined : access.owner ?? "-") };
  });

  app.get<{ Params: { id: string } }>("/v1/jobs/:id", async (req, reply) => {
    const found = await ownJob(req, req.params.id);
    if (!found) return reply.code(404).send({ error: "not found" });
    const { payload: _payload, owner: _owner, ...rest } = found.job;
    return rest;
  });

  app.post<{ Params: { id: string } }>("/v1/jobs/:id/cancel", async (req, reply) => {
    if (!queue || !bus) return jobsDisabled(reply);
    const found = await ownJob(req, req.params.id);
    if (!found) return reply.code(404).send({ error: "not found" });
    const job = found.job;
    if (job.status === "completed" || job.status === "failed" || job.status === "cancelled") return { ok: true, status: job.status };
    await bus.requestCancel(job.id);
    if (await queue.removeWaiting(job.id)) {
      await deps.store.update(job.id, { status: "cancelled", error: "cancelled" });
      const e = await deps.store.addEvent(job.id, "status", { status: "cancelled" });
      await bus.publish(job.id, e);
    }
    await deps.store.audit(found.access.actor, "job.cancel", job.id);
    return { ok: true };
  });

  for (const action of ["pause", "resume"] as const) {
    app.post<{ Params: { id: string } }>(`/v1/jobs/:id/${action}`, async (req, reply) => {
      if (!queue || !bus) return jobsDisabled(reply);
      const found = await ownJob(req, req.params.id);
      if (!found) return reply.code(404).send({ error: "not found" });
      const job = found.job;
      await bus.setPaused(job.id, action === "pause");
      const e = await deps.store.addEvent(job.id, "control", { paused: action === "pause" });
      await bus.publish(job.id, e);
      await deps.store.audit(found.access.actor, `job.${action}`, job.id);
      return { ok: true };
    });
  }

  /** Result files of a Blender job (GLB, BLEND, FBX, USDZ, OBJ, STL, PNG, MP4). */
  app.get<{ Params: { id: string; name: string } }>("/v1/jobs/:id/files/:name", async (req, reply) => {
    const { id, name } = req.params;
    if (!/^[0-9a-f-]{36}$/i.test(id) || !/^[a-z0-9][a-z0-9_.-]{0,80}$/i.test(name) || name.includes("..")) return reply.code(400).send({ error: "invalid file" });
    const found = await ownJob(req, id);
    const job = found?.job;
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

  const streams = new Map<string, number>();
  /** Server-sent events: backlog from the database, then live events via Redis. */
  app.get<{ Params: { id: string } }>("/v1/jobs/:id/events", async (req, reply) => {
    if (!queue || !bus) return jobsDisabled(reply);
    const found = await ownJob(req, req.params.id);
    if (!found) return reply.code(404).send({ error: "not found" });
    const job = found.job;
    // Open streams per account are limited (each one holds a connection).
    const streamKey = found.access.owner ?? "admin";
    if ((streams.get(streamKey) ?? 0) >= 20) return reply.code(429).send({ error: "Zu viele offene Verbindungen." });
    streams.set(streamKey, (streams.get(streamKey) ?? 0) + 1);
    let counted = true;
    const uncount = () => { if (!counted) return; counted = false; const n = (streams.get(streamKey) ?? 1) - 1; if (n > 0) streams.set(streamKey, n); else streams.delete(streamKey); };
    reply.raw.once("close", uncount);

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
    const terminal = (st: unknown) => st === "completed" || st === "failed" || st === "cancelled";
    let keepAlive: NodeJS.Timeout | undefined;
    let ended = false;
    const end = () => { if (ended) return; ended = true; uncount(); if (keepAlive) clearInterval(keepAlive); unsubscribe(); res.end(); };
    for (const e of await deps.store.events(job.id, lastId)) send(e);
    replaying = false;
    for (const e of held.sort((a, b) => a.id - b.id)) send(e);
    // A finished job: everything was replayed – close the stream (the app restores results this way).
    if (terminal((await deps.store.get(job.id))?.status)) return end();
    keepAlive = setInterval(() => res.write(": keep-alive\n\n"), 15_000);
    const unsubscribeEnd = bus.subscribe(job.id, (e) => {
      const ev = e as Ev;
      if (ev.kind === "status" && terminal((ev.data as { status?: string })?.status)) setTimeout(end, 50);
    });
    req.raw.on("close", () => { unsubscribeEnd(); end(); });
  });

  app.setErrorHandler((err: Error & { statusCode?: number }, _req, reply) => {
    const status = err.statusCode && err.statusCode >= 400 ? err.statusCode : 500;
    if (status >= 500) app.log.error({ err: redact(err.message) }, "request failed");
    void reply.code(status).send({ error: status >= 500 ? "internal error" : redact(err.message) });
  });

  return app;
}
