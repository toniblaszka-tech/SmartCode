// Closed beta: invitation codes, beta access per account, roles, instance settings, feedback.
// Codes are random (80 bits) and stored only as SHA-256 hash; the full code is shown once at creation.
import { createHash, randomBytes, randomInt } from "node:crypto";
import type pg from "pg";

// --- Codes -------------------------------------------------------------------------------------

const ALPHABET = "ABCDEFGHJKMNPQRSTVWXYZ23456789"; // no 0/O, 1/I/L, U – easy to read and type

/** SC-BETA-XXXX-XXXX-XXXX-XXXX: 16 random characters from 30 ≈ 78.5 bits. */
export function newCode(prefix = "SC-BETA"): string {
  const chars = Array.from({ length: 16 }, () => ALPHABET[randomInt(ALPHABET.length)]).join("");
  return `${prefix}-${chars.slice(0, 4)}-${chars.slice(4, 8)}-${chars.slice(8, 12)}-${chars.slice(12)}`;
}

/** Normalises what a user typed or pasted (spaces, lower case, missing dashes). */
export function normaliseCode(input: string, prefix = "SC-BETA"): string | null {
  const raw = input.toUpperCase().replace(/[^A-Z0-9]/g, "");
  const p = prefix.replace(/-/g, "");
  const body = raw.startsWith(p) ? raw.slice(p.length) : raw;
  if (body.length !== 16 || [...body].some((c) => !ALPHABET.includes(c))) return null;
  return `${prefix}-${body.slice(0, 4)}-${body.slice(4, 8)}-${body.slice(8, 12)}-${body.slice(12)}`;
}

export const codeHash = (code: string) => createHash("sha256").update(`smartcode-code:${code}`).digest("hex");
export const maskCode = (last4: string, prefix = "SC-BETA") => `${prefix}-••••-••••-••••-${last4}`;

// --- Features and limits -----------------------------------------------------------------------

export const FEATURES = [
  "smartcodeModel", "webSearch", "deepSearch", "agents", "serverConnect", "github", "pdfCreation", "fileCreation",
  "exeBuild", "blender", "studio3d", "imageGeneration", "voiceMode", "artifacts", "generativeUI", "automations",
  "backgroundTasks", "codeInterpreter", "cloudSync", "experimental",
] as const;
export type Feature = (typeof FEATURES)[number];
/** Enforced by the backend itself (the others run in the app with the user's own keys and are hidden there). */
export const SERVER_FEATURES: Feature[] = ["deepSearch", "serverConnect", "github", "blender", "backgroundTasks", "codeInterpreter", "cloudSync"];

export interface Limits { jobsPerDay: number; parallelJobs: number }

export interface BetaSettings {
  /** "active": closed beta running; "ended": only owner/admins (ending never opens SmartCode to everyone). */
  phase: "active" | "ended";
  registrations: boolean;
  maxTesters: number | null;
  betaEndsAt: string | null;
  defaultAccessDays: number | null;
  maintenance: { enabled: boolean; message: string; until: string | null };
  versions: { minimum: number | null; recommended: number | null; latest: number | null; notes: string; critical: boolean };
  features: Record<Feature, boolean>;
  limits: Limits;
  termsVersion: number;
}

/** Version of the text in the app (Settings/BetaTerms.swift). A higher number asks everyone to agree again. */
export const TERMS_VERSION = 2;

export const DEFAULT_SETTINGS: BetaSettings = {
  phase: "active", registrations: true, maxTesters: 25, betaEndsAt: null, defaultAccessDays: 30,
  maintenance: { enabled: false, message: "", until: null },
  versions: { minimum: null, recommended: null, latest: null, notes: "", critical: false },
  features: Object.fromEntries(FEATURES.map((f) => [f, f !== "experimental"])) as Record<Feature, boolean>,
  limits: { jobsPerDay: 300, parallelJobs: 3 },
  termsVersion: TERMS_VERSION,
};

export function mergeSettings(stored: Partial<BetaSettings> | null): BetaSettings {
  const s = stored ?? {};
  return {
    ...DEFAULT_SETTINGS, ...s,
    maintenance: { ...DEFAULT_SETTINGS.maintenance, ...(s.maintenance ?? {}) },
    versions: { ...DEFAULT_SETTINGS.versions, ...(s.versions ?? {}) },
    features: { ...DEFAULT_SETTINGS.features, ...(s.features ?? {}) },
    limits: { ...DEFAULT_SETTINGS.limits, ...(s.limits ?? {}) },
    termsVersion: Math.max(TERMS_VERSION, s.termsVersion ?? 0),
  };
}

/** The beta is over: ended by the owner, or the end date has passed. */
export const betaEnded = (s: BetaSettings, now = Date.now()) =>
  s.phase === "ended" || (s.betaEndsAt != null && new Date(s.betaEndsAt).getTime() <= now);

// --- Rows --------------------------------------------------------------------------------------

export type CodeStatus = "unused" | "partial" | "used_up" | "expired" | "disabled" | "revoked";

export interface CodeRow {
  id: string; name: string; description: string; last4: string; maxUses: number | null; uses: number;
  codeExpiresAt: Date | null; accessDays: number | null; group: string | null; features: Partial<Record<Feature, boolean>> | null;
  limits: Partial<Limits> | null; state: "active" | "disabled" | "revoked"; createdAt: Date; createdBy: string; lastUsedAt: Date | null;
}

export function codeStatus(c: CodeRow, now = Date.now()): CodeStatus {
  if (c.state === "revoked") return "revoked";
  if (c.state === "disabled") return "disabled";
  if (c.codeExpiresAt && c.codeExpiresAt.getTime() <= now) return "expired";
  if (c.maxUses != null && c.uses >= c.maxUses) return "used_up";
  return c.uses > 0 ? "partial" : "unused";
}

export interface AccessRow {
  userId: string; codeId: string | null; grantedAt: Date; expiresAt: Date | null; status: "active" | "suspended" | "revoked";
  group: string | null; features: Partial<Record<Feature, boolean>> | null; limits: Partial<Limits> | null; label: string | null;
}

export function accessValid(a: AccessRow | null, now = Date.now()): boolean {
  return !!a && a.status === "active" && (a.expiresAt == null || a.expiresAt.getTime() > now);
}

const code = (r: Record<string, unknown>): CodeRow => ({
  id: r.id as string, name: r.name as string, description: (r.description as string) ?? "", last4: r.last4 as string,
  maxUses: r.max_uses == null ? null : Number(r.max_uses), uses: Number(r.uses),
  codeExpiresAt: r.code_expires_at ? new Date(r.code_expires_at as string) : null,
  accessDays: r.access_days == null ? null : Number(r.access_days), group: (r.group_name as string) ?? null,
  features: (r.features as CodeRow["features"]) ?? null, limits: (r.limits as CodeRow["limits"]) ?? null,
  state: r.state as CodeRow["state"], createdAt: new Date(r.created_at as string), createdBy: r.created_by as string,
  lastUsedAt: r.last_used_at ? new Date(r.last_used_at as string) : null,
});

const access = (r: Record<string, unknown>): AccessRow => ({
  userId: r.user_id as string, codeId: (r.code_id as string) ?? null, grantedAt: new Date(r.granted_at as string),
  expiresAt: r.expires_at ? new Date(r.expires_at as string) : null, status: r.status as AccessRow["status"],
  group: (r.group_name as string) ?? null, features: (r.features as AccessRow["features"]) ?? null,
  limits: (r.limits as AccessRow["limits"]) ?? null, label: (r.label as string) ?? null,
});

export type RedeemResult =
  | { ok: true; access: AccessRow; already: boolean }
  | { ok: false; reason: "invalid" | "expired" | "used_up" | "disabled" | "full" | "ended" | "locked" };

export class PgBetaStore {
  constructor(private readonly pool: pg.Pool) {}

  // --- Settings ---
  async settings(): Promise<BetaSettings> {
    const { rows } = await this.pool.query("SELECT value FROM system_settings WHERE name = 'beta_settings'");
    let stored: Partial<BetaSettings> | null = null;
    try { stored = rows[0] ? JSON.parse(rows[0].value as string) : null; } catch { stored = null; }
    return mergeSettings(stored);
  }

  async saveSettings(s: BetaSettings) {
    await this.pool.query(
      `INSERT INTO system_settings (name, value) VALUES ('beta_settings', $1)
       ON CONFLICT (name) DO UPDATE SET value = EXCLUDED.value, updated_at = now()`, [JSON.stringify(s)]);
  }

  // --- Roles ---
  async role(userId: string): Promise<"owner" | "admin" | null> {
    const { rows } = await this.pool.query("SELECT role FROM users WHERE id = $1", [userId]);
    return (rows[0]?.role as "owner" | "admin" | null) ?? null;
  }

  async ownerExists(): Promise<boolean> {
    const { rows } = await this.pool.query("SELECT 1 FROM users WHERE role = 'owner' LIMIT 1");
    return rows.length > 0;
  }

  async setRole(userId: string, role: "owner" | "admin" | null) {
    await this.pool.query("UPDATE users SET role = $2 WHERE id = $1", [userId, role]);
  }

  /** One-time owner activation code (hash + expiry); only while no owner exists. */
  async setOwnerCode(hash: string, expires: Date) {
    await this.pool.query(
      `INSERT INTO system_settings (name, value) VALUES ('owner_code', $1)
       ON CONFLICT (name) DO UPDATE SET value = EXCLUDED.value, updated_at = now()`, [JSON.stringify({ hash, expires: expires.toISOString() })]);
  }

  /** Redeems the owner code atomically: valid hash, not expired, no owner yet → role owner; the code is gone. */
  async redeemOwnerCode(userId: string, hash: string): Promise<"ok" | "invalid" | "owner_exists"> {
    const client = await this.pool.connect();
    try {
      await client.query("BEGIN");
      const { rows } = await client.query("SELECT value FROM system_settings WHERE name = 'owner_code' FOR UPDATE");
      const owner = await client.query("SELECT 1 FROM users WHERE role = 'owner' LIMIT 1");
      if (owner.rows.length) { await client.query("ROLLBACK"); return "owner_exists"; }
      const v = rows[0] ? JSON.parse(rows[0].value as string) as { hash: string; expires: string } : null;
      if (!v || v.hash !== hash || new Date(v.expires).getTime() < Date.now()) { await client.query("ROLLBACK"); return "invalid"; }
      await client.query("DELETE FROM system_settings WHERE name = 'owner_code'");
      await client.query("UPDATE users SET role = 'owner' WHERE id = $1", [userId]);
      await client.query(
        `INSERT INTO beta_access (user_id, status, granted_at, label) VALUES ($1, 'active', now(), 'Inhaber')
         ON CONFLICT (user_id) DO UPDATE SET status = 'active', expires_at = NULL`, [userId]);
      await client.query("COMMIT");
      return "ok";
    } catch (e) { await client.query("ROLLBACK"); throw e; } finally { client.release(); }
  }

  // --- Codes ---
  async createCode(c: { name: string; description: string; code: string; maxUses: number | null; codeExpiresAt: Date | null;
    accessDays: number | null; group: string | null; features: object | null; limits: object | null; createdBy: string }) {
    const { rows } = await this.pool.query(
      `INSERT INTO beta_codes (name, description, code_hash, last4, max_uses, code_expires_at, access_days, group_name, features, limits, created_by)
       VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11) RETURNING *`,
      [c.name, c.description, codeHash(c.code), c.code.slice(-4), c.maxUses, c.codeExpiresAt, c.accessDays, c.group,
        c.features ? JSON.stringify(c.features) : null, c.limits ? JSON.stringify(c.limits) : null, c.createdBy]);
    return code(rows[0]);
  }

  async codes(includeDeleted = false) {
    const { rows } = await this.pool.query(`SELECT * FROM beta_codes ${includeDeleted ? "" : "WHERE deleted_at IS NULL"} ORDER BY created_at DESC`);
    return rows.map(code);
  }

  async codeById(id: string) {
    const { rows } = await this.pool.query("SELECT * FROM beta_codes WHERE id = $1 AND deleted_at IS NULL", [id]);
    return rows[0] ? code(rows[0]) : null;
  }

  async codeByHash(hash: string) {
    const { rows } = await this.pool.query("SELECT * FROM beta_codes WHERE code_hash = $1 AND deleted_at IS NULL", [hash]);
    return rows[0] ? code(rows[0]) : null;
  }

  async updateCode(id: string, p: { name?: string; description?: string; maxUses?: number | null; codeExpiresAt?: Date | null;
    accessDays?: number | null; state?: "active" | "disabled"; group?: string | null }) {
    const sets: string[] = []; const vals: unknown[] = [id];
    const add = (col: string, v: unknown) => { vals.push(v); sets.push(`${col} = $${vals.length}`); };
    if (p.name !== undefined) add("name", p.name);
    if (p.description !== undefined) add("description", p.description);
    if (p.maxUses !== undefined) add("max_uses", p.maxUses);
    if (p.codeExpiresAt !== undefined) add("code_expires_at", p.codeExpiresAt);
    if (p.accessDays !== undefined) add("access_days", p.accessDays);
    if (p.group !== undefined) add("group_name", p.group);
    if (p.state !== undefined) add("state", p.state);
    if (!sets.length) return this.codeById(id);
    // A revoked code stays revoked (revoking is final; a replacement code can be created).
    const { rows } = await this.pool.query(
      `UPDATE beta_codes SET ${sets.join(", ")} WHERE id = $1 AND deleted_at IS NULL AND state <> 'revoked' RETURNING *`, vals);
    return rows[0] ? code(rows[0]) : null;
  }

  /** Revoke: no more activations; optionally also take the access of everyone who used it. */
  async revokeCode(id: string, revokeAccess: boolean) {
    const { rowCount } = await this.pool.query("UPDATE beta_codes SET state = 'revoked' WHERE id = $1 AND deleted_at IS NULL", [id]);
    let revoked = 0;
    if (rowCount && revokeAccess) {
      const r = await this.pool.query("UPDATE beta_access SET status = 'revoked', revoked_at = now() WHERE code_id = $1 AND status <> 'revoked'", [id]);
      revoked = r.rowCount ?? 0;
    }
    return { found: (rowCount ?? 0) > 0, revoked };
  }

  /** Delete from the overview (kept for audit and history; access already given stays). */
  async deleteCode(id: string) {
    const { rowCount } = await this.pool.query(
      "UPDATE beta_codes SET deleted_at = now(), state = CASE WHEN state = 'active' THEN 'disabled' ELSE state END WHERE id = $1 AND deleted_at IS NULL", [id]);
    return (rowCount ?? 0) > 0;
  }

  /** Who redeemed a code (e-mail, name, date, current access). */
  async redeemers(codeId: string) {
    const { rows } = await this.pool.query(
      `SELECT r.user_id, r.redeemed_at, u.email, u.username, a.status, a.expires_at, a.label
       FROM beta_redemptions r JOIN users u ON u.id = r.user_id LEFT JOIN beta_access a ON a.user_id = r.user_id
       WHERE r.code_id = $1 ORDER BY r.redeemed_at`, [codeId]);
    return rows.map((r) => ({ userId: r.user_id as string, email: r.email as string, username: r.username as string,
      redeemedAt: new Date(r.redeemed_at as string).toISOString(), accessStatus: (r.status as string) ?? null,
      accessExpiresAt: r.expires_at ? new Date(r.expires_at as string).toISOString() : null, label: (r.label as string) ?? null }));
  }

  // --- Access ---
  async access(userId: string) {
    const { rows } = await this.pool.query("SELECT * FROM beta_access WHERE user_id = $1", [userId]);
    return rows[0] ? access(rows[0]) : null;
  }

  async activeTesterCount() {
    const { rows } = await this.pool.query(
      "SELECT count(*)::int AS n FROM beta_access WHERE status = 'active' AND (expires_at IS NULL OR expires_at > now())");
    return Number(rows[0].n);
  }

  /** Failed attempts: max 8 per hour per account. */
  async attemptAllowed(userId: string) {
    const { rows } = await this.pool.query(
      "SELECT count(*)::int AS n FROM beta_attempts WHERE user_id = $1 AND at > now() - interval '1 hour'", [userId]);
    return Number(rows[0].n) < 8;
  }

  async recordFailedAttempt(userId: string) {
    await this.pool.query("DELETE FROM beta_attempts WHERE at < now() - interval '1 day'");
    await this.pool.query("INSERT INTO beta_attempts (user_id) VALUES ($1)", [userId]);
  }

  /** Redeems a code in one transaction (row lock: two people cannot both take the last activation). */
  async redeem(userId: string, hash: string, settings: BetaSettings): Promise<RedeemResult> {
    const client = await this.pool.connect();
    try {
      await client.query("BEGIN");
      const existing = await client.query("SELECT * FROM beta_access WHERE user_id = $1 FOR UPDATE", [userId]);
      const current = existing.rows[0] ? access(existing.rows[0]) : null;
      if (betaEnded(settings)) { await client.query("ROLLBACK"); return { ok: false, reason: "ended" }; }
      if (accessValid(current)) { await client.query("ROLLBACK"); return { ok: true, access: current!, already: true }; }
      const { rows } = await client.query("SELECT * FROM beta_codes WHERE code_hash = $1 AND deleted_at IS NULL FOR UPDATE", [hash]);
      if (!rows[0]) { await client.query("ROLLBACK"); return { ok: false, reason: "invalid" }; }
      const c = code(rows[0]);
      const st = codeStatus(c);
      if (st === "expired") { await client.query("ROLLBACK"); return { ok: false, reason: "expired" }; }
      if (st === "used_up") { await client.query("ROLLBACK"); return { ok: false, reason: "used_up" }; }
      if (st === "disabled" || st === "revoked") { await client.query("ROLLBACK"); return { ok: false, reason: "disabled" }; }
      // A suspended or revoked tester cannot unlock themselves with a new code.
      if (current && current.status !== "active") { await client.query("ROLLBACK"); return { ok: false, reason: "locked" }; }
      if (settings.maxTesters != null) {
        const n = await client.query("SELECT count(*)::int AS n FROM beta_access WHERE status = 'active' AND (expires_at IS NULL OR expires_at > now())");
        if (Number(n.rows[0].n) >= settings.maxTesters) { await client.query("ROLLBACK"); return { ok: false, reason: "full" }; }
      }
      await client.query("UPDATE beta_codes SET uses = uses + 1, last_used_at = now() WHERE id = $1", [c.id]);
      await client.query("INSERT INTO beta_redemptions (code_id, user_id) VALUES ($1, $2)", [c.id, userId]);
      const expires = c.accessDays == null ? null : new Date(Date.now() + c.accessDays * 86_400_000);
      const r = await client.query(
        `INSERT INTO beta_access (user_id, code_id, granted_at, expires_at, status, group_name, features, limits)
         VALUES ($1, $2, now(), $3, 'active', $4, $5, $6)
         ON CONFLICT (user_id) DO UPDATE SET code_id = EXCLUDED.code_id, granted_at = now(), expires_at = EXCLUDED.expires_at,
           status = 'active', revoked_at = NULL, group_name = EXCLUDED.group_name, features = EXCLUDED.features, limits = EXCLUDED.limits
         RETURNING *`,
        [userId, c.id, expires, c.group, c.features ? JSON.stringify(c.features) : null, c.limits ? JSON.stringify(c.limits) : null]);
      await client.query("COMMIT");
      return { ok: true, access: access(r.rows[0]), already: false };
    } catch (e) { await client.query("ROLLBACK"); throw e; } finally { client.release(); }
  }

  /** Owner/admin changes to one tester (creates the access when there is none: manual activation). */
  async updateAccess(userId: string, p: { status?: AccessRow["status"]; expiresAt?: Date | null; label?: string | null;
    group?: string | null; features?: object | null; limits?: object | null }) {
    await this.pool.query("INSERT INTO beta_access (user_id, status, granted_at, expires_at) VALUES ($1, 'active', now(), NULL) ON CONFLICT (user_id) DO NOTHING", [userId]);
    const sets: string[] = []; const vals: unknown[] = [userId];
    const add = (col: string, v: unknown) => { vals.push(v); sets.push(`${col} = $${vals.length}`); };
    if (p.status !== undefined) { add("status", p.status); sets.push(`revoked_at = ${p.status === "revoked" ? "now()" : "NULL"}`); }
    if (p.expiresAt !== undefined) add("expires_at", p.expiresAt);
    if (p.label !== undefined) add("label", p.label);
    if (p.group !== undefined) add("group_name", p.group);
    if (p.features !== undefined) add("features", p.features ? JSON.stringify(p.features) : null);
    if (p.limits !== undefined) add("limits", p.limits ? JSON.stringify(p.limits) : null);
    if (sets.length) await this.pool.query(`UPDATE beta_access SET ${sets.join(", ")} WHERE user_id = $1`, vals);
    return this.access(userId);
  }

  async resetTwoFactor(userId: string) {
    await this.pool.query("UPDATE users SET totp_secret = NULL, totp_pending = NULL, totp_enabled_at = NULL WHERE id = $1", [userId]);
    await this.pool.query("DELETE FROM recovery_codes WHERE user_id = $1", [userId]);
    await this.endSessions(userId);
  }

  async endSessions(userId: string) {
    const { rowCount } = await this.pool.query("DELETE FROM sessions WHERE user_id = $1", [userId]);
    return rowCount ?? 0;
  }

  /** All accounts with their beta data – no chats, keys, files or credentials. */
  async testers(q: string | null) {
    const like = q ? `%${q.toLowerCase()}%` : null;
    const { rows } = await this.pool.query(
      `SELECT u.id, u.email, u.username, u.created_at, u.role, u.last_seen_at, u.last_app_version, u.last_os,
              a.status, a.granted_at, a.expires_at, a.label, a.group_name, a.features, a.limits, a.code_id, c.name AS code_name,
              (SELECT count(*)::int FROM jobs j WHERE j.owner = 'user:' || u.id::text) AS jobs,
              (SELECT COALESCE(sum(bytes), 0)::bigint FROM sync_docs d WHERE d.user_id = u.id AND NOT d.deleted) AS bytes,
              (SELECT count(*)::int FROM feedback f WHERE f.user_id = u.id) AS feedback,
              (SELECT string_agg(provider, ',') FROM user_identities i WHERE i.user_id = u.id) AS providers,
              u.password_hash <> 'disabled' AS has_password, u.email_verified_at IS NOT NULL AS verified,
              u.totp_enabled_at IS NOT NULL AS two_factor, CASE WHEN u.locked_until > now() THEN u.locked_until END AS locked_until
       FROM users u LEFT JOIN beta_access a ON a.user_id = u.id LEFT JOIN beta_codes c ON c.id = a.code_id
       WHERE u.email NOT LIKE 'released+%' AND ($1::text IS NULL OR lower(u.email) LIKE $1 OR lower(u.username) LIKE $1 OR lower(COALESCE(a.label, '')) LIKE $1)
       ORDER BY u.created_at DESC LIMIT 500`, [like]);
    return rows.map((r) => ({
      userId: r.id as string, email: r.email as string, username: r.username as string, createdAt: new Date(r.created_at as string).toISOString(),
      role: (r.role as string) ?? null, lastSeenAt: r.last_seen_at ? new Date(r.last_seen_at as string).toISOString() : null,
      appVersion: (r.last_app_version as string) ?? null, os: (r.last_os as string) ?? null,
      beta: r.status ? { status: r.status as string, grantedAt: new Date(r.granted_at as string).toISOString(),
        expiresAt: r.expires_at ? new Date(r.expires_at as string).toISOString() : null, label: (r.label as string) ?? null,
        group: (r.group_name as string) ?? null, features: r.features ?? null, limits: r.limits ?? null,
        codeId: (r.code_id as string) ?? null, codeName: (r.code_name as string) ?? null } : null,
      jobs: Number(r.jobs), storageBytes: Number(r.bytes), feedback: Number(r.feedback),
      signIn: [...((r.providers as string | null)?.split(",") ?? []), ...(r.has_password ? ["password"] : [])],
      emailVerified: r.verified === true, twoFactor: r.two_factor === true,
      lockedUntil: r.locked_until ? new Date(r.locked_until as string).toISOString() : null,
    }));
  }

  // --- Usage ---
  async jobUsage(userId: string) {
    const { rows } = await this.pool.query(
      `SELECT count(*) FILTER (WHERE created_at > now() - interval '1 day')::int AS day,
              count(*) FILTER (WHERE status IN ('waiting', 'active'))::int AS running
       FROM jobs WHERE owner = $1`, [`user:${userId}`]);
    return { day: Number(rows[0].day), running: Number(rows[0].running) };
  }

  async touch(userId: string, appVersion: string | null, os: string | null) {
    await this.pool.query(
      "UPDATE users SET last_seen_at = now(), last_app_version = COALESCE($2, last_app_version), last_os = COALESCE($3, last_os) WHERE id = $1",
      [userId, appVersion, os]);
  }

  async acceptTerms(userId: string, version: number) {
    await this.pool.query("UPDATE users SET terms_version = $2, terms_accepted_at = now() WHERE id = $1 AND COALESCE(terms_version, 0) < $2", [userId, version]);
  }

  async termsVersion(userId: string) {
    const { rows } = await this.pool.query("SELECT terms_version FROM users WHERE id = $1", [userId]);
    return rows[0]?.terms_version == null ? null : Number(rows[0].terms_version);
  }

  // --- Feedback ---
  async addFeedback(f: { userId: string; kind: string; category: string; text: string; appVersion: string | null; os: string | null;
    occurredAt: Date | null; diagnostics: string | null; screenshot: Buffer | null }) {
    const { rows } = await this.pool.query(
      `INSERT INTO feedback (user_id, kind, category, text, app_version, os, occurred_at, diagnostics, screenshot)
       VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9) RETURNING id, created_at`,
      [f.userId, f.kind, f.category, f.text, f.appVersion, f.os, f.occurredAt, f.diagnostics, f.screenshot]);
    return { id: rows[0].id as string, createdAt: new Date(rows[0].created_at as string).toISOString() };
  }

  async feedbackCount(userId: string) {
    const { rows } = await this.pool.query(
      "SELECT count(*)::int AS total, count(*) FILTER (WHERE created_at > now() - interval '1 day')::int AS day FROM feedback WHERE user_id = $1", [userId]);
    return { total: Number(rows[0].total), day: Number(rows[0].day) };
  }

  async feedbackList(status: string | null) {
    const { rows } = await this.pool.query(
      `SELECT f.id, f.kind, f.category, f.text, f.app_version, f.os, f.occurred_at, f.diagnostics, f.status, f.created_at,
              f.screenshot IS NOT NULL AS has_screenshot, u.email, u.username
       FROM feedback f JOIN users u ON u.id = f.user_id WHERE ($1::text IS NULL OR f.status = $1) ORDER BY f.created_at DESC LIMIT 300`, [status]);
    return rows.map((r) => ({ id: r.id as string, kind: r.kind as string, category: r.category as string, text: r.text as string,
      appVersion: (r.app_version as string) ?? null, os: (r.os as string) ?? null,
      occurredAt: r.occurred_at ? new Date(r.occurred_at as string).toISOString() : null, diagnostics: (r.diagnostics as string) ?? null,
      status: r.status as string, createdAt: new Date(r.created_at as string).toISOString(), hasScreenshot: r.has_screenshot === true,
      email: r.email as string, username: r.username as string }));
  }

  async feedbackScreenshot(id: string) {
    const { rows } = await this.pool.query("SELECT screenshot FROM feedback WHERE id = $1", [id]);
    return (rows[0]?.screenshot as Buffer | null) ?? null;
  }

  async setFeedbackStatus(id: string, status: string) {
    const { rowCount } = await this.pool.query("UPDATE feedback SET status = $2 WHERE id = $1", [id, status]);
    return (rowCount ?? 0) > 0;
  }

  /** Security-relevant activity. No addresses, no contents. */
  async securityActivity() {
    const { rows } = await this.pool.query(`SELECT
      (SELECT count(*)::int FROM audit_log WHERE action = 'account.login.failed' AND at > now() - interval '1 day') AS failed_logins,
      (SELECT count(*)::int FROM audit_log WHERE action IN ('account.2fa.failed', 'admin.elevate.failed') AND at > now() - interval '1 day') AS failed_codes,
      (SELECT count(*)::int FROM audit_log WHERE action = 'session.refresh.reuse' AND at > now() - interval '1 day') AS reuse,
      (SELECT count(*)::int FROM audit_log WHERE action = 'admin.denied' AND at > now() - interval '1 day') AS denied,
      (SELECT count(*)::int FROM users WHERE locked_until > now()) AS locked,
      (SELECT count(*)::int FROM sessions WHERE COALESCE(refresh_expires_at, expires_at) > now()) AS sessions,
      (SELECT count(*)::int FROM users WHERE role IS NOT NULL AND totp_enabled_at IS NULL) AS no2fa`);
    const events = await this.pool.query(
      `SELECT a.at, a.action, u.email FROM audit_log a LEFT JOIN users u ON a.actor = 'user:' || u.id::text
       WHERE a.action LIKE 'admin.%' OR a.action LIKE 'owner.%' OR a.action LIKE 'security.%' OR a.action = 'session.refresh.reuse'
          OR a.action LIKE 'account.2fa%' OR a.action LIKE 'account.link%' OR a.action LIKE 'password.%'
       ORDER BY a.at DESC LIMIT 40`);
    const r = rows[0] as Record<string, unknown>;
    return { failedLogins24h: Number(r.failed_logins), failedCodes24h: Number(r.failed_codes), tokenReuse24h: Number(r.reuse), adminDenied24h: Number(r.denied),
      lockedAccounts: Number(r.locked), activeSessions: Number(r.sessions), adminsWithoutTwoFactor: Number(r.no2fa),
      events: events.rows.map((e) => ({ at: new Date(e.at as string).toISOString(), action: e.action as string, email: (e.email as string) ?? null })) };
  }

  // --- Dashboard ---
  async counts() {
    const { rows } = await this.pool.query(`SELECT
      (SELECT count(*)::int FROM users WHERE email NOT LIKE 'released+%') AS accounts,
      (SELECT count(*)::int FROM beta_access) AS testers,
      (SELECT count(*)::int FROM beta_access WHERE status = 'active' AND (expires_at IS NULL OR expires_at > now())) AS active,
      (SELECT count(*)::int FROM beta_access WHERE status = 'active' AND expires_at IS NOT NULL AND expires_at <= now()) AS expired_access,
      (SELECT count(*)::int FROM beta_access WHERE status = 'revoked') AS revoked_access,
      (SELECT count(*)::int FROM beta_access WHERE status = 'suspended') AS suspended,
      (SELECT count(*)::int FROM jobs WHERE status IN ('waiting', 'active')) AS running_jobs,
      (SELECT count(*)::int FROM jobs WHERE created_at > now() - interval '1 day') AS jobs_day,
      (SELECT count(*)::int FROM jobs WHERE created_at > now() - interval '1 day' AND status = 'failed') AS jobs_failed_day,
      (SELECT count(*)::int FROM feedback WHERE status IN ('new', 'review', 'progress')) AS open_feedback,
      (SELECT COALESCE(sum(bytes), 0)::bigint FROM sync_docs WHERE NOT deleted) AS storage`);
    return Object.fromEntries(Object.entries(rows[0] as Record<string, unknown>).map(([k, v]) => [k, Number(v)])) as Record<string, number>;
  }

  async audit(actor: string, action: string, detail: string) {
    await this.pool.query("INSERT INTO audit_log (actor, action, detail) VALUES ($1, $2, $3)", [actor, action, detail.slice(0, 500)]);
  }
}

export const BETA_MIGRATIONS = [
  `ALTER TABLE users ADD COLUMN IF NOT EXISTS role TEXT,
     ADD COLUMN IF NOT EXISTS last_seen_at TIMESTAMPTZ,
     ADD COLUMN IF NOT EXISTS last_app_version TEXT,
     ADD COLUMN IF NOT EXISTS last_os TEXT,
     ADD COLUMN IF NOT EXISTS terms_version INT,
     ADD COLUMN IF NOT EXISTS terms_accepted_at TIMESTAMPTZ`,
  `CREATE TABLE IF NOT EXISTS beta_codes (
     id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
     name TEXT NOT NULL,
     description TEXT NOT NULL DEFAULT '',
     code_hash TEXT NOT NULL UNIQUE,
     last4 TEXT NOT NULL,
     max_uses INT,
     uses INT NOT NULL DEFAULT 0,
     code_expires_at TIMESTAMPTZ,
     access_days INT,
     group_name TEXT,
     features JSONB,
     limits JSONB,
     state TEXT NOT NULL DEFAULT 'active',
     created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
     created_by TEXT NOT NULL,
     last_used_at TIMESTAMPTZ,
     deleted_at TIMESTAMPTZ)`,
  `CREATE TABLE IF NOT EXISTS beta_access (
     user_id UUID PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
     code_id UUID REFERENCES beta_codes(id) ON DELETE SET NULL,
     granted_at TIMESTAMPTZ NOT NULL DEFAULT now(),
     expires_at TIMESTAMPTZ,
     status TEXT NOT NULL DEFAULT 'active',
     revoked_at TIMESTAMPTZ,
     group_name TEXT,
     features JSONB,
     limits JSONB,
     label TEXT)`,
  `CREATE TABLE IF NOT EXISTS beta_redemptions (
     id BIGSERIAL PRIMARY KEY,
     code_id UUID NOT NULL REFERENCES beta_codes(id) ON DELETE CASCADE,
     user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
     redeemed_at TIMESTAMPTZ NOT NULL DEFAULT now())`,
  `CREATE TABLE IF NOT EXISTS beta_attempts (
     id BIGSERIAL PRIMARY KEY,
     user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
     at TIMESTAMPTZ NOT NULL DEFAULT now())`,
  `CREATE TABLE IF NOT EXISTS feedback (
     id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
     user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
     kind TEXT NOT NULL,
     category TEXT NOT NULL,
     text TEXT NOT NULL,
     app_version TEXT,
     os TEXT,
     occurred_at TIMESTAMPTZ,
     diagnostics TEXT,
     screenshot BYTEA,
     status TEXT NOT NULL DEFAULT 'new',
     created_at TIMESTAMPTZ NOT NULL DEFAULT now())`,
  // The owner chosen earlier with deploy/owner.sh becomes the owner role.
  `UPDATE users SET role = 'owner' WHERE id::text = (SELECT value FROM system_settings WHERE name = 'owner_user_id')
     AND NOT EXISTS (SELECT 1 FROM users WHERE role = 'owner')`,
];

/** Random owner activation code (separate prefix; never a beta code). */
export const newOwnerCode = () => newCode("SC-OWNER");
export const randomId = () => randomBytes(8).toString("hex");
