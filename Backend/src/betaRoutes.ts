// Closed beta on the server: the access gate for every protected route, the tester endpoints
// (status, redeem, terms, feedback), owner activation, and the owner/admin management API used by
// the app's "Beta-Verwaltung" and by the server console (same database, same rules).
import os from "node:os";
import { statfs } from "node:fs/promises";
import type { FastifyInstance, FastifyReply, FastifyRequest } from "fastify";
import { z } from "zod";
import type { AccountStore, SessionUser } from "./accounts.js";
import { sessionUser } from "./accountRoutes.js";
import {
  FEATURES, SERVER_FEATURES, TERMS_VERSION, accessValid, betaEnded, codeHash, codeStatus, maskCode, mergeSettings, newCode, normaliseCode,
  type AccessRow, type BetaSettings, type CodeRow, type Feature, type Limits, type PgBetaStore,
} from "./betaStore.js";

export interface BetaDeps {
  beta: PgBetaStore;
  accounts: AccountStore;
  release: string | null;
  dataDir?: string;
  /** Ask for a fresh second factor in addition to the role (ADMIN_SECOND_FACTOR). */
  secondFactor?: boolean;
  limit: (max: number, window: string) => object;
}

const CODE_ERRORS: Record<string, string> = {
  invalid: "Dieser Code ist ungültig. Prüfe die Schreibweise – Groß- und Kleinschreibung spielt keine Rolle.",
  expired: "Dieser Einladungscode ist abgelaufen. Bitte frage nach einem neuen Code.",
  used_up: "Dieser Einladungscode wurde bereits vollständig verwendet.",
  disabled: "Dieser Einladungscode ist nicht mehr gültig.",
  full: "Die Beta ist gerade voll. Bitte versuche es später noch einmal.",
  ended: "Die Beta-Phase ist beendet.",
  locked: "Dein Beta-Zugang wurde gesperrt oder widerrufen. Bitte wende dich an das SmartCode-Team.",
  attempts: "Zu viele falsche Versuche. Bitte warte eine Stunde und versuche es dann erneut.",
};

/** Routes a signed-in user may use without beta access (account, privacy, beta itself). */
export function betaExempt(method: string, url: string): boolean {
  const path = url.split("?")[0]!;
  return path.startsWith("/v1/auth/") || path.startsWith("/v1/me") || path.startsWith("/v1/beta/")
    || path.startsWith("/v1/owner/") || path.startsWith("/v1/admin/") || path === "/v1/feedback"
    || path.startsWith("/v1/identities") || path === "/v1/diagnostics"
    // Deleting own stored credentials always stays possible.
    || (method === "DELETE" && path.startsWith("/v1/vault/items/"));
}

/** Which server-enforced feature a request uses (null: none in particular). */
export function featureOf(method: string, url: string, body: unknown): Feature | null {
  const path = url.split("?")[0]!;
  if (path.startsWith("/v1/servers") || path.startsWith("/v1/server-actions")) return "serverConnect";
  if (path.startsWith("/v1/github/")) return "github";
  if (path.startsWith("/v1/sync/")) return "cloudSync";
  if (method === "POST" && path === "/v1/jobs") {
    const type = String((body as { type?: string } | null)?.type ?? "");
    if (type.startsWith("research.")) return "deepSearch";
    if (type.startsWith("blender.")) return "blender";
    if (type.startsWith("sandbox.")) return "codeInterpreter";
    return "backgroundTasks";
  }
  return null;
}

export function effectiveFeatures(s: BetaSettings, a: AccessRow | null, privileged: boolean): Record<Feature, boolean> {
  const out = { ...s.features };
  if (!privileged && a?.features) for (const [k, v] of Object.entries(a.features)) if (k in out) out[k as Feature] = v === true && s.features[k as Feature];
  return out;
}

export function effectiveLimits(s: BetaSettings, a: AccessRow | null): Limits {
  return { ...s.limits, ...(a?.limits ?? {}) };
}

export function registerBetaRoutes(app: FastifyInstance, deps: BetaDeps) {
  const { beta } = deps;

  let cache: { at: number; s: BetaSettings } | null = null;
  const settings = async () => {
    if (cache && Date.now() - cache.at < 5_000) return cache.s;
    cache = { at: Date.now(), s: await beta.settings() };
    return cache.s;
  };
  const touched = new Map<string, number>();
  /** Job requests in progress per account (one API process). */
  const starting = new Map<string, number>();

  // --- The gate: runs for every /v1 request after authentication and body parsing ---------------
  app.addHook("preHandler", async (req, reply) => {
    // Decide by the matched route, never by the raw URL (a percent-encoded path reaches the same route).
    const path = req.routeOptions.url ?? "";
    if (!path.startsWith("/v1/")) return;
    const method = req.method;
    const s = await settings();
    // New registrations can be switched off centrally (also sign-ups through providers are checked there).
    if (path === "/v1/auth/register" && method === "POST" && !s.registrations) {
      return reply.code(403).send({ error: "Neue Registrierungen sind gerade geschlossen.", reason: "registrations_closed" });
    }
    const user = await sessionUser(req, deps.accounts);
    if (!user) return; // API-token callers (worker, console) and anonymous routes are handled elsewhere
    const appVersion = typeof req.headers["x-smartcode-build"] === "string" ? req.headers["x-smartcode-build"].slice(0, 20) : null;
    const osVersion = typeof req.headers["x-smartcode-os"] === "string" ? req.headers["x-smartcode-os"].slice(0, 40) : null;
    if ((touched.get(user.id) ?? 0) < Date.now() - 5 * 60_000) {
      touched.set(user.id, Date.now());
      beta.touch(user.id, appVersion, osVersion).catch(() => {});
    }
    if (betaExempt(method, path)) return;
    const role = await beta.role(user.id);
    const privileged = role === "owner" || role === "admin";
    if (!privileged) {
      if (s.maintenance.enabled) {
        return reply.code(503).send({ error: s.maintenance.message || "SmartCode wird gerade gewartet.", reason: "maintenance", until: s.maintenance.until });
      }
      // The build number the app sends is only a hint (it can be forged) – it is not a security check.
      if (s.versions.minimum != null && appVersion && Number(appVersion) < s.versions.minimum) {
        return reply.code(426).send({ error: "Bitte aktualisiere SmartCode auf die neueste Version.", reason: "update_required", minimum: s.versions.minimum });
      }
    }
    const a = privileged ? null : await beta.access(user.id);
    if (!privileged) {
      if (betaEnded(s)) return reply.code(403).send({ error: CODE_ERRORS.ended, reason: "beta_ended" });
      if (!accessValid(a)) {
        const reason = !a ? "beta_required" : a.status === "suspended" ? "beta_suspended" : a.status === "revoked" ? "beta_revoked" : "beta_expired";
        return reply.code(403).send({ error: reason === "beta_required" ? "Für diese Funktion brauchst du einen Beta-Zugang." : CODE_ERRORS.locked, reason });
      }
    }
    const feature = featureOf(method, path, req.body);
    if (feature && !effectiveFeatures(s, a, privileged)[feature]) {
      return reply.code(403).send({ error: "Diese Funktion ist in der Beta gerade deaktiviert.", reason: "feature_disabled", feature });
    }
    if (!privileged && method === "POST" && path === "/v1/jobs") {
      const lim = effectiveLimits(s, a);
      // Requests that are being handled right now count too, otherwise parallel requests slip past the limit.
      const pending = starting.get(user.id) ?? 0;
      starting.set(user.id, pending + 1);
      reply.raw.once("close", () => { const n = (starting.get(user.id) ?? 1) - 1; if (n > 0) starting.set(user.id, n); else starting.delete(user.id); });
      const use = await beta.jobUsage(user.id);
      use.day += pending; use.running += pending;
      if (use.day >= lim.jobsPerDay) return reply.code(429).send({ error: "Tageslimit für Aufgaben erreicht.", reason: "limit_jobs_day" });
      if (use.running >= lim.parallelJobs) return reply.code(429).send({ error: "Zu viele gleichzeitige Aufgaben – warte, bis eine fertig ist.", reason: "limit_parallel" });
    }
  });

  const requireUser = async (req: FastifyRequest, reply: FastifyReply): Promise<SessionUser | null> => {
    const u = await sessionUser(req, deps.accounts);
    if (!u) { await reply.code(401).send({ error: "unauthorized" }); return null; }
    if (!u.emailVerified) { await reply.code(403).send({ error: "Bitte bestätige zuerst deine E-Mail-Adresse." }); return null; }
    return u;
  };
  const requireAdmin = async (req: FastifyRequest, reply: FastifyReply, ownerOnly = false) => {
    const u = await requireUser(req, reply); if (!u) return null;
    const role = await beta.role(u.id);
    if (role !== "owner" && (ownerOnly || role !== "admin")) {
      await beta.audit(`user:${u.id}`, "admin.denied", `${req.method} ${req.url.split("?")[0]}`);
      await reply.code(403).send({ error: "Keine Berechtigung.", reason: "not_admin" });
      return null;
    }
    // Optional: a fresh second factor in this session (POST /v1/admin/elevate).
    if (deps.secondFactor && !(await deps.accounts.isElevated(u.sessionId))) {
      await reply.code(403).send({ error: "Bitte bestätige dich mit deinem Zwei-Faktor-Code.", reason: u.twoFactor ? "reauth" : "2fa_required" });
      return null;
    }
    return { user: u, role: role! };
  };
  const audit = (actor: string, action: string, detail = "") => beta.audit(actor, action, detail);

  // --- Tester endpoints ---------------------------------------------------------------------------

  /** Apps before the terms of 23 December 2026 do not say which text they contain. They keep working with version 1
   *  and are never recorded as having agreed to a text they cannot show. */
  const requiredTerms = (s: BetaSettings, shown: unknown) => (Number(shown) >= TERMS_VERSION ? s.termsVersion : 1);

  /** Everything the app needs at start: maintenance, versions, beta state, role, features, terms. */
  app.get("/v1/beta/status", async (req, reply) => {
    const s = await settings();
    const u = await sessionUser(req, deps.accounts);
    // A session token that is not valid (any more) is an error, not "nobody is signed in": the app renews its access
    // token and asks again. Answering 200 here made signed-in people see the sign-in screen once the token was 60 minutes old.
    if (!u && req.headers.authorization) return reply.code(401).send({ error: "session expired", reason: "expired" });
    const required = requiredTerms(s, (req.query as { terms?: string }).terms);
    const base = {
      phase: betaEnded(s) ? "ended" : "active", betaRequired: true, maintenance: s.maintenance,
      versions: s.versions, termsVersion: required,
    };
    if (!u) return { ...base, signedIn: false };
    const role = await beta.role(u.id);
    const privileged = role === "owner" || role === "admin";
    const a = await beta.access(u.id);
    return {
      ...base, signedIn: true, role,
      access: privileged ? { status: "active", expiresAt: null, grantedAt: null, label: role }
        : a ? { status: accessValid(a) ? "active" : a.status === "active" ? "expired" : a.status, expiresAt: a.expiresAt?.toISOString() ?? null,
          grantedAt: a.grantedAt.toISOString(), label: a.label } : null,
      hasAccess: privileged || (!betaEnded(s) && accessValid(a)),
      features: effectiveFeatures(s, a, privileged), limits: effectiveLimits(s, a),
      termsAccepted: ((await beta.termsVersion(u.id)) ?? 0) >= required,
    };
  });

  const redeemBody = z.object({ code: z.string().max(80) });
  app.post("/v1/beta/redeem", deps.limit(10, "10 minutes"), async (req, reply) => {
    const u = await requireUser(req, reply); if (!u) return;
    const parsed = redeemBody.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: CODE_ERRORS.invalid, reason: "invalid" });
    if (!(await beta.attemptAllowed(u.id))) return reply.code(429).send({ error: CODE_ERRORS.attempts, reason: "attempts" });
    const normal = normaliseCode(parsed.data.code);
    if (!normal) {
      await beta.recordFailedAttempt(u.id);
      return reply.code(400).send({ error: CODE_ERRORS.invalid, reason: "invalid" });
    }
    const r = await beta.redeem(u.id, codeHash(normal), await settings());
    if (!r.ok) {
      if (r.reason === "invalid") await beta.recordFailedAttempt(u.id);
      await audit(`user:${u.id}`, "beta.redeem.failed", r.reason);
      return reply.code(r.reason === "full" || r.reason === "ended" ? 409 : 400).send({ error: CODE_ERRORS[r.reason], reason: r.reason });
    }
    await audit(`user:${u.id}`, r.already ? "beta.redeem.already" : "beta.redeemed", r.access.codeId ?? "");
    return { ok: true, already: r.already, expiresAt: r.access.expiresAt?.toISOString() ?? null };
  });

  app.post("/v1/beta/terms", async (req, reply) => {
    const u = await requireUser(req, reply); if (!u) return;
    const b = (req.body ?? {}) as { version?: number; text?: number };
    const v = Number(b.version);
    if (v !== requiredTerms(await settings(), b.text)) return reply.code(409).send({ error: "Die Bedingungen wurden aktualisiert. Bitte lade sie neu." });
    await beta.acceptTerms(u.id, v);
    await audit(`user:${u.id}`, "beta.terms.accepted", String(v));
    return { ok: true };
  });

  const feedbackBody = z.object({
    kind: z.enum(["bug", "improvement", "feature"]),
    category: z.string().trim().min(1).max(40),
    text: z.string().trim().min(3).max(8_000),
    appVersion: z.string().max(40).optional(), os: z.string().max(60).optional(),
    occurredAt: z.string().datetime().optional(),
    diagnostics: z.string().max(20_000).optional(),
    screenshot: z.string().max(3_000_000).optional(),
  });
  app.post("/v1/feedback", deps.limit(10, "10 minutes"), async (req, reply) => {
    const u = await requireUser(req, reply); if (!u) return;
    const parsed = feedbackBody.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: "Bitte beschreibe dein Anliegen (mindestens 3 Zeichen)." });
    const b = parsed.data;
    let shot: Buffer | null = null;
    if (b.screenshot) {
      shot = Buffer.from(b.screenshot, "base64");
      const jpeg = shot.length > 3 && shot[0] === 0xff && shot[1] === 0xd8;
      const png = shot.length > 8 && shot[0] === 0x89 && shot[1] === 0x50;
      if ((!jpeg && !png) || shot.length > 2_000_000) return reply.code(400).send({ error: "Der Screenshot muss ein Bild (JPEG/PNG, max. 2 MB) sein." });
    }
    const sent = await beta.feedbackCount(u.id);
    if (sent.day >= 20 || sent.total >= 200) return reply.code(429).send({ error: "Danke für das viele Feedback! Für heute ist die Grenze erreicht – bitte versuche es morgen wieder." });
    const r = await beta.addFeedback({ userId: u.id, kind: b.kind, category: b.category, text: b.text, appVersion: b.appVersion ?? null,
      os: b.os ?? null, occurredAt: b.occurredAt ? new Date(b.occurredAt) : null, diagnostics: b.diagnostics ?? null, screenshot: shot });
    await audit(`user:${u.id}`, "feedback.sent", b.kind);
    return reply.code(201).send(r);
  });

  // --- Owner activation (one-time code from the server console) ----------------------------------

  app.post("/v1/owner/activate", deps.limit(5, "1 hour"), async (req, reply) => {
    const u = await requireUser(req, reply); if (!u) return;
    const code = normaliseCode(String((req.body as { code?: string } | null)?.code ?? ""), "SC-OWNER");
    const r = code ? await beta.redeemOwnerCode(u.id, codeHash(code)) : "invalid";
    await audit(`user:${u.id}`, r === "ok" ? "owner.activated" : "owner.activation.failed", r);
    if (r === "owner_exists") return reply.code(409).send({ error: "Dieser Server hat bereits einen Inhaber." });
    if (r !== "ok") return reply.code(400).send({ error: "Der Aktivierungscode ist ungültig oder abgelaufen." });
    return { ok: true, role: "owner" };
  });

  // --- Management (owner and admins) -------------------------------------------------------------

  const codeView = async (c: CodeRow, withRedeemers = false) => ({
    id: c.id, name: c.name, description: c.description, masked: maskCode(c.last4), maxUses: c.maxUses, uses: c.uses,
    remaining: c.maxUses == null ? null : Math.max(0, c.maxUses - c.uses), codeExpiresAt: c.codeExpiresAt?.toISOString() ?? null,
    accessDays: c.accessDays, group: c.group, features: c.features, limits: c.limits, status: codeStatus(c),
    createdAt: c.createdAt.toISOString(), lastUsedAt: c.lastUsedAt?.toISOString() ?? null,
    redeemers: withRedeemers ? await beta.redeemers(c.id) : undefined,
  });

  app.get("/v1/admin/beta/dashboard", async (req, reply) => {
    if (!(await requireAdmin(req, reply))) return;
    const s = await settings();
    const counts = await beta.counts();
    const codes = await beta.codes();
    const st = codes.map((c) => codeStatus(c));
    let disk: { total: number; free: number } | null = null;
    try { const f = await statfs(deps.dataDir ?? "/"); disk = { total: f.blocks * f.bsize, free: f.bavail * f.bsize }; } catch { disk = null; }
    const jobsDay = counts.jobs_day ?? 0;
    const failedRate = jobsDay ? (counts.jobs_failed_day ?? 0) / jobsDay : 0;
    return {
      release: deps.release, startedAt: process.uptime(), counts,
      codes: { total: codes.length, available: st.filter((x) => x === "unused" || x === "partial").length,
        used: st.filter((x) => x === "used_up" || x === "partial").length, expired: st.filter((x) => x === "expired").length,
        revoked: st.filter((x) => x === "revoked").length, disabled: st.filter((x) => x === "disabled").length },
      server: { load: os.loadavg(), cpus: os.cpus().length, memTotal: os.totalmem(), memFree: os.freemem(), disk },
      errorRate: failedRate, settings: s,
      warnings: [
        ...(betaEnded(s) ? ["Die Beta-Phase ist beendet – nur Inhaber und Admins haben Zugriff."] : []),
        ...(s.maintenance.enabled ? ["Der Wartungsmodus ist aktiv."] : []),
        ...(failedRate > 0.2 && jobsDay > 5 ? [`Hohe Fehlerquote bei Aufgaben (${Math.round(failedRate * 100)} % in 24 h).`] : []),
        ...(disk && disk.free / disk.total < 0.1 ? ["Weniger als 10 % Speicherplatz frei."] : []),
      ],
    };
  });

  app.get("/v1/admin/beta/codes", async (req, reply) => {
    if (!(await requireAdmin(req, reply))) return;
    const q = String((req.query as { q?: string }).q ?? "").toLowerCase();
    const status = (req.query as { status?: string }).status;
    const views = [];
    for (const c of await beta.codes()) {
      const v = await codeView(c, true);
      if (status && v.status !== status) continue;
      if (q && !(`${c.name} ${c.description} ${c.last4} ${c.group ?? ""} ` + (v.redeemers ?? []).map((r) => `${r.email} ${r.username}`).join(" ")).toLowerCase().includes(q)) continue;
      views.push(v);
    }
    return { codes: views };
  });

  const durationDays = z.number().int().min(1).max(3650).nullable();
  const createBody = z.object({
    name: z.string().trim().min(1).max(80), description: z.string().trim().max(500).default(""),
    count: z.number().int().min(1).max(50).default(1),
    maxUses: z.number().int().min(1).max(10_000).nullable().default(1),
    codeValidHours: z.number().int().min(1).max(87_600).nullable().default(24 * 30),
    codeExpiresAt: z.string().datetime().nullable().optional(),
    accessDays: durationDays.optional(),
    group: z.string().trim().max(60).nullable().default(null),
    features: z.record(z.string(), z.boolean()).nullable().default(null),
    limits: z.object({ jobsPerDay: z.number().int().min(0).max(100_000).optional(), parallelJobs: z.number().int().min(0).max(50).optional() }).nullable().default(null),
  });
  app.post("/v1/admin/beta/codes", deps.limit(30, "10 minutes"), async (req, reply) => {
    const a = await requireAdmin(req, reply); if (!a) return;
    const parsed = createBody.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: parsed.error.issues[0]?.message ?? "Ungültige Eingabe." });
    const b = parsed.data;
    const expires = b.codeExpiresAt ? new Date(b.codeExpiresAt) : b.codeValidHours == null ? null : new Date(Date.now() + b.codeValidHours * 3_600_000);
    const accessDays = b.accessDays === undefined ? (await settings()).defaultAccessDays : b.accessDays;
    const created = [];
    for (let i = 0; i < b.count; i++) {
      const code = newCode();
      const name = b.count > 1 ? `${b.name} ${String(i + 1).padStart(2, "0")}` : b.name;
      const row = await beta.createCode({ name, description: b.description, code, maxUses: b.maxUses, codeExpiresAt: expires,
        accessDays, group: b.group, features: b.features, limits: b.limits, createdBy: `user:${a.user.id}` });
      created.push({ ...(await codeView(row)), code });
    }
    await audit(`user:${a.user.id}`, "beta.codes.created", `${b.count} × ${b.name}`);
    return reply.code(201).send({ codes: created });
  });

  app.post("/v1/admin/beta/check", async (req, reply) => {
    if (!(await requireAdmin(req, reply))) return;
    const code = normaliseCode(String((req.body as { code?: string } | null)?.code ?? ""));
    const c = code ? await beta.codeByHash(codeHash(code)) : null;
    if (!c) return reply.code(404).send({ error: "Diesen Code gibt es nicht." });
    return { code: await codeView(c, true) };
  });

  const patchCode = z.object({
    name: z.string().trim().min(1).max(80).optional(), description: z.string().trim().max(500).optional(),
    maxUses: z.number().int().min(1).max(10_000).nullable().optional(), codeExpiresAt: z.string().datetime().nullable().optional(),
    accessDays: durationDays.optional(), state: z.enum(["active", "disabled"]).optional(), group: z.string().trim().max(60).nullable().optional(),
  });
  app.patch("/v1/admin/beta/codes/:id", async (req, reply) => {
    const a = await requireAdmin(req, reply); if (!a) return;
    const id = (req.params as { id: string }).id;
    const parsed = patchCode.safeParse(req.body);
    if (!parsed.success || !z.string().uuid().safeParse(id).success) return reply.code(400).send({ error: "Ungültige Eingabe." });
    const p = parsed.data;
    const row = await beta.updateCode(id, { ...p, codeExpiresAt: p.codeExpiresAt === undefined ? undefined : p.codeExpiresAt ? new Date(p.codeExpiresAt) : null });
    if (!row) return reply.code(404).send({ error: "Code nicht gefunden (oder widerrufen – widerrufene Codes lassen sich nicht mehr ändern)." });
    await audit(`user:${a.user.id}`, "beta.code.updated", `${id} ${Object.keys(p).join(",")}`);
    return { code: await codeView(row, true) };
  });

  app.post("/v1/admin/beta/codes/:id/revoke", async (req, reply) => {
    const a = await requireAdmin(req, reply); if (!a) return;
    const id = (req.params as { id: string }).id;
    if (!z.string().uuid().safeParse(id).success) return reply.code(400).send({ error: "Ungültige ID." });
    const revokeAccess = (req.body as { revokeAccess?: boolean } | null)?.revokeAccess === true;
    const affected = revokeAccess ? await beta.redeemers(id) : [];
    const r = await beta.revokeCode(id, revokeAccess);
    for (const x of affected) if (!(await beta.role(x.userId))) await beta.endSessions(x.userId);
    if (!r.found) return reply.code(404).send({ error: "Code nicht gefunden." });
    await audit(`user:${a.user.id}`, "beta.code.revoked", `${id} access=${revokeAccess} (${r.revoked})`);
    return { ok: true, revokedTesters: r.revoked };
  });

  app.post("/v1/admin/beta/codes/:id/replace", async (req, reply) => {
    const a = await requireAdmin(req, reply); if (!a) return;
    const old = await beta.codeById((req.params as { id: string }).id);
    if (!old) return reply.code(404).send({ error: "Code nicht gefunden." });
    if (old.state === "active") await beta.updateCode(old.id, { state: "disabled" });
    const code = newCode();
    const row = await beta.createCode({ name: old.name, description: old.description, code, maxUses: old.maxUses == null ? null : Math.max(1, old.maxUses - old.uses),
      codeExpiresAt: old.codeExpiresAt && old.codeExpiresAt.getTime() > Date.now() ? old.codeExpiresAt : new Date(Date.now() + 30 * 86_400_000),
      accessDays: old.accessDays, group: old.group, features: old.features, limits: old.limits, createdBy: `user:${a.user.id}` });
    await audit(`user:${a.user.id}`, "beta.code.replaced", `${old.id} → ${row.id}`);
    return reply.code(201).send({ code: { ...(await codeView(row)), code } });
  });

  app.delete("/v1/admin/beta/codes/:id", async (req, reply) => {
    const a = await requireAdmin(req, reply); if (!a) return;
    const id = (req.params as { id: string }).id;
    if (!z.string().uuid().safeParse(id).success || !(await beta.deleteCode(id))) return reply.code(404).send({ error: "Code nicht gefunden." });
    await audit(`user:${a.user.id}`, "beta.code.deleted", id);
    return { ok: true };
  });

  app.get("/v1/admin/beta/testers", async (req, reply) => {
    if (!(await requireAdmin(req, reply))) return;
    const q = String((req.query as { q?: string }).q ?? "").trim();
    return { testers: await beta.testers(q || null) };
  });

  app.get("/v1/admin/beta/testers.csv", async (req, reply) => {
    const a = await requireAdmin(req, reply); if (!a) return;
    const rows = await beta.testers(null);
    const esc = (v: unknown) => `"${String(v ?? "").replace(/"/g, '""')}"`;
    const csv = ["E-Mail,Benutzername,Rolle,Beta-Status,Freigeschaltet,Läuft ab,Einladung,Zuletzt aktiv,App-Version,Name"]
      .concat(rows.map((t) => [t.email, t.username, t.role, t.beta?.status, t.beta?.grantedAt, t.beta?.expiresAt, t.beta?.codeName,
        t.lastSeenAt, t.appVersion, t.beta?.label].map(esc).join(","))).join("\n");
    await audit(`user:${a.user.id}`, "beta.testers.exported", String(rows.length));
    return reply.header("content-type", "text/csv; charset=utf-8").header("content-disposition", "attachment; filename=smartcode-testers.csv").send(csv);
  });

  const patchTester = z.object({
    status: z.enum(["active", "suspended", "revoked"]).optional(),
    expiresAt: z.string().datetime().nullable().optional(),
    extendDays: z.number().int().min(-3650).max(3650).optional(),
    label: z.string().trim().max(80).nullable().optional(),
    group: z.string().trim().max(60).nullable().optional(),
    features: z.record(z.string(), z.boolean()).nullable().optional(),
    limits: z.object({ jobsPerDay: z.number().int().min(0).max(100_000).optional(), parallelJobs: z.number().int().min(0).max(50).optional() }).nullable().optional(),
  });
  app.patch("/v1/admin/beta/testers/:userId", async (req, reply) => {
    const a = await requireAdmin(req, reply); if (!a) return;
    const userId = (req.params as { userId: string }).userId;
    const parsed = patchTester.safeParse(req.body);
    if (!parsed.success || !z.string().uuid().safeParse(userId).success) return reply.code(400).send({ error: "Ungültige Eingabe." });
    if (!(await deps.accounts.findUserById(userId))) return reply.code(404).send({ error: "Konto nicht gefunden." });
    const targetRole = await beta.role(userId);
    if (targetRole === "owner" || (targetRole === "admin" && a.role !== "owner")) return reply.code(403).send({ error: "Dieses Konto kann hier nicht geändert werden." });
    const p = parsed.data;
    let expiresAt: Date | null | undefined = p.expiresAt === undefined ? undefined : p.expiresAt ? new Date(p.expiresAt) : null;
    if (p.extendDays !== undefined) {
      const current = await beta.access(userId);
      const from = current?.expiresAt && current.expiresAt.getTime() > Date.now() ? current.expiresAt.getTime() : Date.now();
      expiresAt = new Date(from + p.extendDays * 86_400_000);
    }
    const row = await beta.updateAccess(userId, { status: p.status, expiresAt, label: p.label, group: p.group, features: p.features, limits: p.limits });
    if (p.status === "suspended" || p.status === "revoked") await beta.endSessions(userId);
    await audit(`user:${a.user.id}`, "beta.tester.updated", `${userId} ${Object.keys(p).join(",")}`);
    return { access: row };
  });

  app.post("/v1/admin/beta/testers/:userId/sessions/end", async (req, reply) => {
    const a = await requireAdmin(req, reply); if (!a) return;
    const userId = (req.params as { userId: string }).userId;
    if (!z.string().uuid().safeParse(userId).success) return reply.code(400).send({ error: "Ungültige ID." });
    if ((await beta.role(userId)) === "owner") return reply.code(403).send({ error: "Nicht für das Inhaber-Konto." });
    const n = await beta.endSessions(userId);
    await audit(`user:${a.user.id}`, "beta.tester.sessions.ended", `${userId} (${n})`);
    return { ended: n };
  });

  /** Admin role: only the owner may give or take it (no self-escalation). */
  app.put("/v1/admin/beta/testers/:userId/role", async (req, reply) => {
    const a = await requireAdmin(req, reply, true); if (!a) return;
    const userId = (req.params as { userId: string }).userId;
    const role = (req.body as { role?: string } | null)?.role;
    if (!z.string().uuid().safeParse(userId).success || (role !== "admin" && role !== null) || userId === a.user.id) return reply.code(400).send({ error: "Ungültige Eingabe." });
    await beta.setRole(userId, role === "admin" ? "admin" : null);
    await audit(`user:${a.user.id}`, "beta.role.changed", `${userId} → ${role ?? "none"}`);
    return { ok: true };
  });

  app.get("/v1/admin/beta/settings", async (req, reply) => {
    if (!(await requireAdmin(req, reply))) return;
    return { settings: await settings(), features: FEATURES, serverFeatures: SERVER_FEATURES };
  });

  const settingsBody = z.object({
    phase: z.enum(["active", "ended"]).optional(), registrations: z.boolean().optional(),
    maxTesters: z.number().int().min(1).max(100_000).nullable().optional(), betaEndsAt: z.string().datetime().nullable().optional(),
    defaultAccessDays: z.number().int().min(1).max(3650).nullable().optional(),
    maintenance: z.object({ enabled: z.boolean(), message: z.string().max(500), until: z.string().datetime().nullable() }).optional(),
    versions: z.object({ minimum: z.number().int().min(1).nullable(), recommended: z.number().int().min(1).nullable(), latest: z.number().int().min(1).nullable(),
      notes: z.string().max(2_000), critical: z.boolean() }).optional(),
    features: z.record(z.string(), z.boolean()).optional(),
    limits: z.object({ jobsPerDay: z.number().int().min(0).max(100_000), parallelJobs: z.number().int().min(0).max(50) }).optional(),
    termsVersion: z.number().int().min(1).max(1000).optional(),
  });
  app.put("/v1/admin/beta/settings", async (req, reply) => {
    const a = await requireAdmin(req, reply, true); if (!a) return;
    const parsed = settingsBody.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: parsed.error.issues[0]?.message ?? "Ungültige Einstellungen." });
    const cur = await beta.settings();
    const p = parsed.data;
    const features = { ...cur.features };
    for (const [k, v] of Object.entries(p.features ?? {})) if ((FEATURES as readonly string[]).includes(k)) features[k as Feature] = v;
    const next = mergeSettings({ ...cur, ...p, features });
    await beta.saveSettings(next);
    cache = null;
    await audit(`user:${a.user.id}`, "beta.settings.changed", Object.keys(p).join(","));
    return { settings: next };
  });

  app.get("/v1/admin/feedback", async (req, reply) => {
    if (!(await requireAdmin(req, reply))) return;
    const status = (req.query as { status?: string }).status ?? null;
    return { feedback: await beta.feedbackList(status) };
  });

  app.get("/v1/admin/feedback/:id/screenshot", async (req, reply) => {
    if (!(await requireAdmin(req, reply))) return;
    const id = (req.params as { id: string }).id;
    const img = z.string().uuid().safeParse(id).success ? await beta.feedbackScreenshot(id) : null;
    if (!img) return reply.code(404).send({ error: "Kein Screenshot." });
    return reply.header("content-type", img[0] === 0x89 ? "image/png" : "image/jpeg").header("cache-control", "no-store").send(img);
  });

  app.patch("/v1/admin/feedback/:id", async (req, reply) => {
    const a = await requireAdmin(req, reply); if (!a) return;
    const id = (req.params as { id: string }).id;
    const status = (req.body as { status?: string } | null)?.status ?? "";
    if (!["new", "review", "progress", "fixed", "closed"].includes(status) || !z.string().uuid().safeParse(id).success) return reply.code(400).send({ error: "Ungültiger Status." });
    if (!(await beta.setFeedbackStatus(id, status))) return reply.code(404).send({ error: "Meldung nicht gefunden." });
    await audit(`user:${a.user.id}`, "feedback.status", `${id} → ${status}`);
    return { ok: true };
  });

  return { settings, invalidate: () => { cache = null; }, requireAdmin };
}
