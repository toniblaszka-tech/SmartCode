import { mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { describe, expect, it } from "vitest";
import pg from "pg";
import { ResourceKeys } from "../src/resourceKeys.js";
import { seal } from "../../.github/scripts/seal_rules.mjs";
import { MIGRATIONS, PgAccountStore } from "../src/accounts.js";
import { CaptureMailer } from "../src/mailer.js";
import { PgJobStore } from "../src/store.js";
import { buildServer } from "../src/server.js";
import { codeHash, codeStatus, newCode, newOwnerCode, normaliseCode, mergeSettings, TERMS_VERSION, type CodeRow } from "../src/betaStore.js";
import { betaExempt, featureOf } from "../src/betaRoutes.js";
import { ownerCode, runCli } from "../src/cli/admin.js";

const DB = process.env.TEST_DATABASE_URL;
const PW = "Sicheres-Passwort-2026!";

describe("beta codes (unit)", () => {
  it("creates readable random codes and normalises what people type", () => {
    const c = newCode();
    expect(c).toMatch(/^SC-BETA-[A-Z2-9]{4}-[A-Z2-9]{4}-[A-Z2-9]{4}-[A-Z2-9]{4}$/);
    expect(c.slice(8)).not.toMatch(/[01OIL]/);
    expect(new Set(Array.from({ length: 500 }, () => newCode())).size).toBe(500);
    expect(normaliseCode(` ${c.toLowerCase().replace(/-/g, " ")} `)).toBe(c);
    expect(normaliseCode(c.slice(8))).toBe(c); // without prefix
    expect(normaliseCode("SC-BETA-AAAA-AAAA-AAAA")).toBeNull();
    expect(normaliseCode("SC-BETA-AAAA-AAAA-AAAA-AAA0")).toBeNull(); // 0 is not in the alphabet
    expect(normaliseCode(newOwnerCode())).toBeNull(); // an owner code is never a beta code
    expect(codeHash(c)).toMatch(/^[a-f0-9]{64}$/);
  });

  it("derives the code status", () => {
    const base: CodeRow = { id: "1", name: "n", description: "", last4: "ABCD", maxUses: 2, uses: 0, codeExpiresAt: null, accessDays: 30,
      group: null, features: null, limits: null, state: "active", createdAt: new Date(), createdBy: "x", lastUsedAt: null };
    expect(codeStatus(base)).toBe("unused");
    expect(codeStatus({ ...base, uses: 1 })).toBe("partial");
    expect(codeStatus({ ...base, uses: 2 })).toBe("used_up");
    expect(codeStatus({ ...base, maxUses: null, uses: 99 })).toBe("partial");
    expect(codeStatus({ ...base, codeExpiresAt: new Date(Date.now() - 1000) })).toBe("expired");
    expect(codeStatus({ ...base, state: "disabled" })).toBe("disabled");
    expect(codeStatus({ ...base, state: "revoked", uses: 2 })).toBe("revoked");
  });

  it("knows which routes are exempt and which feature a request uses", () => {
    expect(betaExempt("GET", "/v1/me")).toBe(true);
    expect(betaExempt("POST", "/v1/beta/redeem")).toBe(true);
    expect(betaExempt("DELETE", "/v1/vault/items/openai")).toBe(true);
    expect(betaExempt("PUT", "/v1/vault/items/openai")).toBe(false);
    expect(betaExempt("POST", "/v1/jobs")).toBe(false);
    expect(betaExempt("GET", "/v1/sync/changes")).toBe(false);
    expect(featureOf("POST", "/v1/jobs", { type: "research.deep" })).toBe("deepSearch");
    expect(featureOf("POST", "/v1/jobs", { type: "blender.render" })).toBe("blender");
    expect(featureOf("POST", "/v1/jobs", { type: "llm.chat" })).toBe("backgroundTasks");
    expect(featureOf("GET", "/v1/servers", null)).toBe("serverConnect");
    expect(featureOf("GET", "/v1/github/repos", null)).toBe("github");
  });
});

describe("request log", () => {
  it("never contains one-time links or sign-in codes", async () => {
    const lines: string[] = [];
    const app = await buildServer({
      config: { tokenHashes: [], RATE_LIMIT_PER_MINUTE: 1000, SANDBOX_RUNTIME: "disabled", LLM_DAILY_BUDGET_USD: 0, NODE_ENV: "production", REGISTRATION: "open" },
      store: null as never, queue: null, bus: null, logStream: { write: (l) => { lines.push(l); } },
    });
    await app.inject({ method: "GET", url: "/auth/reset?t=GEHEIM123&code=GEHEIM123" });
    await app.close();
    expect(lines.join("")).toContain("/auth/reset");
    expect(lines.join("")).not.toContain("GEHEIM123");
  });
});

describe.skipIf(!DB)("closed beta (Postgres)", () => {
  async function setup() {
    const pool = new pg.Pool({ connectionString: DB! });
    await pool.query("DROP TABLE IF EXISTS pending_links, feedback, beta_attempts, beta_redemptions, beta_access, beta_codes, system_settings, server_actions, servers, system_secrets, link_tickets, user_identities, vault_secrets, login_challenges, recovery_codes, sync_docs, login_codes, oauth_states, email_tokens, sync_messages, sync_threads, sessions, users, schema_migrations CASCADE");
    await pool.query("DROP SEQUENCE IF EXISTS sync_version_seq");
    const accounts = new PgAccountStore(pool);
    await accounts.migrate();
    const store = new PgJobStore(DB!);
    await store.migrate();
    await pool.query("DELETE FROM jobs");
    const mailer = new CaptureMailer();
    const beta = accounts.betaStore();
    const resourceKeys = ResourceKeys.fromFile(mkdtempSync(path.join(tmpdir(), "res-")));
    const app = await buildServer({
      config: { tokenHashes: [], RATE_LIMIT_PER_MINUTE: 10_000, SANDBOX_RUNTIME: "disabled", LLM_DAILY_BUDGET_USD: 0, NODE_ENV: "test",
        REGISTRATION: "open", PUBLIC_URL: "https://api.example.org", SMARTCODE_RELEASE: "test-release" },
      store, queue: null, bus: null, accounts, mailer, beta, resourceKeys,
    });
    const auth = (t: string) => ({ authorization: `Bearer ${t}` });
    const signUp = async (email: string, username: string) => {
      const r = await app.inject({ method: "POST", url: "/v1/auth/register", payload: { email, username, password: PW, acceptTerms: true, deviceName: "iPhone" } });
      expect(r.statusCode).toBe(201);
      const { token, user } = r.json() as { token: string; user: { id: string } };
      const code = [...mailer.sent].reverse().find((m) => m.kind === "verify" && m.to === email)?.text.match(/\n(\d{6})\n/)?.[1] ?? "";
      expect((await app.inject({ method: "POST", url: "/v1/auth/verify", headers: auth(token), payload: { code } })).statusCode).toBe(200);
      return { token, id: user.id };
    };
    // Default setup: the role decides, no second factor is asked for (optional mode: security.test.ts).
    const req = async (method: "GET" | "POST" | "PATCH" | "PUT" | "DELETE", url: string, token: string, payload?: object) =>
      app.inject({ method, url, headers: auth(token), payload });
    const close = async () => { await app.close(); await store.close(); await pool.end(); };
    return { app, pool, beta, accounts, auth, signUp, req, close, mailer, resourceKeys };
  }

  it("activates the owner once with a console code; owner manages codes; testers need a code; e-mails shown; rename and delete", { timeout: 60_000 }, async () => {
    const t = await setup();
    try {
      const owner = await t.signUp("owner@example.org", "owner");
      const tester = await t.signUp("tina@example.org", "tina");
      const other = await t.signUp("otto@example.org", "otto");

      // Signed in alone is not enough.
      // An expired session token is an error (the app renews it) – never "nobody is signed in".
      expect((await t.app.inject({ method: "GET", url: "/v1/beta/status" })).json()).toMatchObject({ signedIn: false });
      const expired = await t.app.inject({ method: "GET", url: "/v1/beta/status", headers: { authorization: `Bearer scs_${"x".repeat(40)}` } });
      expect(expired.statusCode).toBe(401);
      expect(expired.json().reason).toBe("expired");

      const st0 = (await t.req("GET", "/v1/beta/status", tester.token)).json();
      expect(st0).toMatchObject({ signedIn: true, hasAccess: false, access: null, role: null });
      const blocked = await t.req("GET", "/v1/sync/changes?since=0", tester.token);
      expect(blocked.statusCode).toBe(403);
      expect(blocked.json().reason).toBe("beta_required");
      expect((await t.req("GET", "/v1/me", tester.token)).statusCode).toBe(200); // account stays usable
      // The gate goes by the matched route, not by the spelling of the URL.
      for (const u of ["/%761/sync/changes?since=0", "/v1/%73ync/changes?since=0", "/v1/s%79nc/changes?since=0", "/%761/jobs"]) {
        expect((await t.req("GET", u, tester.token)).json().reason, u).toBe("beta_required");
      }
      // No admin rights without role (and the attempt is audited).
      expect((await t.req("GET", "/v1/admin/beta/codes", tester.token)).statusCode).toBe(403);

      // Owner code from the console: hashed in the DB, single use, only while no owner exists.
      const out: string[] = [];
      const code = await ownerCode(t.beta, (l) => out.push(l));
      expect(code).toMatch(/^SC-OWNER-/);
      const { rows } = await t.pool.query("SELECT value FROM system_settings WHERE name = 'owner_code'");
      expect(rows[0].value).not.toContain(code!);
      // A normal beta code endpoint does not accept it; a wrong code fails.
      expect((await t.req("POST", "/v1/beta/redeem", tester.token, { code })).statusCode).toBe(400);
      expect((await t.req("POST", "/v1/owner/activate", owner.token, { code: newOwnerCode() })).statusCode).toBe(400);
      expect((await t.req("POST", "/v1/owner/activate", owner.token, { code: code!.toLowerCase() })).json()).toMatchObject({ ok: true, role: "owner" });
      // Used: gone, cannot be reused, no new owner code while an owner exists.
      expect((await t.req("POST", "/v1/owner/activate", other.token, { code })).statusCode).toBe(409);
      expect(await ownerCode(t.beta, (l) => out.push(l))).toBeNull();
      expect(out.join("\n")).toMatch(/bereits einen Inhaber/);
      // The owner needs no beta code and survives sign-in on another device (role bound to the account).
      const login = await t.app.inject({ method: "POST", url: "/v1/auth/login", payload: { email: "owner@example.org", password: PW, deviceName: "iPad" } });
      const ownerToken2 = login.json().token as string;
      expect((await t.req("GET", "/v1/beta/status", ownerToken2)).json()).toMatchObject({ role: "owner", hasAccess: true });
      expect((await t.req("GET", "/v1/sync/changes?since=0", ownerToken2)).statusCode).toBe(200);

      // Create a code (shown once in full), list masked with redeemer e-mails.
      const created = await t.req("POST", "/v1/admin/beta/codes", owner.token, { name: "Tina", description: "Freundin", maxUses: 1, codeValidHours: 72, accessDays: 14 });
      expect(created.statusCode).toBe(201);
      const c1 = created.json().codes[0] as { id: string; code: string; masked: string; status: string };
      expect(c1.code).toMatch(/^SC-BETA-/);
      expect(c1.masked).toBe(`SC-BETA-••••-••••-••••-${c1.code.slice(-4)}`);
      const dbCode = await t.pool.query("SELECT * FROM beta_codes WHERE id = $1", [c1.id]);
      expect(JSON.stringify(dbCode.rows[0])).not.toContain(c1.code);
      const list0 = (await t.req("GET", "/v1/admin/beta/codes", owner.token)).json().codes;
      expect(JSON.stringify(list0)).not.toContain(c1.code);

      // Wrong code, then the right one (spaces and lower case are fine).
      expect((await t.req("POST", "/v1/beta/redeem", tester.token, { code: newCode() })).json().reason).toBe("invalid");
      const ok = await t.req("POST", "/v1/beta/redeem", tester.token, { code: c1.code.toLowerCase().replace(/-/g, " ") });
      expect(ok.json()).toMatchObject({ ok: true, already: false });
      expect(new Date(ok.json().expiresAt).getTime()).toBeGreaterThan(Date.now() + 13 * 86_400_000);
      expect((await t.req("GET", "/v1/sync/changes?since=0", tester.token)).statusCode).toBe(200);
      // Single use: the second person cannot use it.
      expect((await t.req("POST", "/v1/beta/redeem", other.token, { code: c1.code })).json().reason).toBe("used_up");

      // The owner sees which e-mail redeemed the code.
      const list1 = (await t.req("GET", "/v1/admin/beta/codes", owner.token)).json().codes;
      const row = list1.find((c: { id: string }) => c.id === c1.id);
      expect(row.status).toBe("used_up");
      expect(row.redeemers).toHaveLength(1);
      expect(row.redeemers[0]).toMatchObject({ email: "tina@example.org", username: "tina", accessStatus: "active" });
      // Search by e-mail finds the code.
      expect((await t.req("GET", "/v1/admin/beta/codes?q=tina%40example", owner.token)).json().codes).toHaveLength(1);

      // Rename the code and the tester label.
      const ren = await t.req("PATCH", `/v1/admin/beta/codes/${c1.id}`, owner.token, { name: "Tina (Schule)" });
      expect(ren.json().code.name).toBe("Tina (Schule)");
      expect((await t.req("PATCH", `/v1/admin/beta/testers/${tester.id}`, owner.token, { label: "Tina M." })).statusCode).toBe(200);
      const testers = (await t.req("GET", "/v1/admin/beta/testers?q=Tina", owner.token)).json().testers;
      expect(testers[0]).toMatchObject({ email: "tina@example.org", beta: { label: "Tina M.", status: "active", codeName: "Tina (Schule)" } });
      // No private data in the tester list.
      expect(JSON.stringify(testers)).not.toMatch(/passwordHash|password_hash|argon|secret|token/i);

      // Delete the code: gone from the list; the access already given stays.
      expect((await t.req("DELETE", `/v1/admin/beta/codes/${c1.id}`, owner.token)).statusCode).toBe(200);
      expect((await t.req("GET", "/v1/admin/beta/codes", owner.token)).json().codes.find((c: { id: string }) => c.id === c1.id)).toBeUndefined();
      expect((await t.req("GET", "/v1/sync/changes?since=0", tester.token)).statusCode).toBe(200);

      // Multi-use code, revoke with access.
      const multi = (await t.req("POST", "/v1/admin/beta/codes", owner.token, { name: "Gruppe", maxUses: 5, accessDays: null })).json().codes[0];
      expect((await t.req("POST", "/v1/beta/redeem", other.token, { code: multi.code })).json()).toMatchObject({ ok: true, expiresAt: null });
      expect((await t.req("POST", `/v1/admin/beta/codes/${multi.id}/revoke`, owner.token, { revokeAccess: true })).json()).toMatchObject({ revokedTesters: 1 });
      // Signed out at once, and still locked out after signing in again.
      expect((await t.req("GET", "/v1/me", other.token)).statusCode).toBe(401);
      const back = (await t.app.inject({ method: "POST", url: "/v1/auth/login", payload: { email: "otto@example.org", password: PW } })).json().token as string;
      expect((await t.req("GET", "/v1/sync/changes?since=0", back)).json().reason).toBe("beta_revoked");
    } finally { await t.close(); }
  });

  it("enforces suspension, expiry, disabled codes, max testers, feature flags, limits, maintenance and the beta end", { timeout: 60_000 }, async () => {
    const t = await setup();
    try {
      const owner = await t.signUp("owner@example.org", "owner");
      await t.beta.setRole(owner.id, "owner");
      const a = await t.signUp("a@example.org", "anna");
      const b = await t.signUp("b@example.org", "bert");
      const mk = async (body: object) => (await t.req("POST", "/v1/admin/beta/codes", owner.token, { name: "x", ...body })).json().codes[0] as { id: string; code: string };

      // Expired code.
      const exp = await mk({ maxUses: 1 });
      await t.pool.query("UPDATE beta_codes SET code_expires_at = now() - interval '1 minute' WHERE id = $1", [exp.id]);
      expect((await t.req("POST", "/v1/beta/redeem", a.token, { code: exp.code })).json().reason).toBe("expired");
      // Disabled, then enabled again.
      const dis = await mk({ maxUses: 3 });
      await t.req("PATCH", `/v1/admin/beta/codes/${dis.id}`, owner.token, { state: "disabled" });
      expect((await t.req("POST", "/v1/beta/redeem", a.token, { code: dis.code })).json().reason).toBe("disabled");
      await t.req("PATCH", `/v1/admin/beta/codes/${dis.id}`, owner.token, { state: "active" });
      expect((await t.req("POST", "/v1/beta/redeem", a.token, { code: dis.code })).json().ok).toBe(true);
      // Redeeming again while active changes nothing.
      expect((await t.req("POST", "/v1/beta/redeem", a.token, { code: dis.code })).json()).toMatchObject({ ok: true, already: true });

      // Max testers (owner/admins do not count; anna is 1 of 1).
      await t.req("PUT", "/v1/admin/beta/settings", owner.token, { maxTesters: 1 });
      expect((await t.req("POST", "/v1/beta/redeem", b.token, { code: dis.code })).json().reason).toBe("full");
      await t.req("PUT", "/v1/admin/beta/settings", owner.token, { maxTesters: 10 });

      // Access expired → blocked; extended → works.
      await t.pool.query("UPDATE beta_access SET expires_at = now() - interval '1 minute' WHERE user_id = $1", [a.id]);
      expect((await t.req("GET", "/v1/sync/changes?since=0", a.token)).json().reason).toBe("beta_expired");
      await t.req("PATCH", `/v1/admin/beta/testers/${a.id}`, owner.token, { extendDays: 7 });
      expect((await t.req("GET", "/v1/sync/changes?since=0", a.token)).statusCode).toBe(200);

      // Feature off for everyone (server-side), and per tester.
      await t.req("PUT", "/v1/admin/beta/settings", owner.token, { features: { cloudSync: false } });
      const off = await t.req("GET", "/v1/sync/changes?since=0", a.token);
      expect(off.statusCode).toBe(403);
      expect(off.json()).toMatchObject({ reason: "feature_disabled", feature: "cloudSync" });
      expect((await t.req("GET", "/v1/beta/status", a.token)).json().features.cloudSync).toBe(false);
      await t.req("PUT", "/v1/admin/beta/settings", owner.token, { features: { cloudSync: true } });
      await t.req("PATCH", `/v1/admin/beta/testers/${a.id}`, owner.token, { features: { cloudSync: false } });
      expect((await t.req("GET", "/v1/sync/changes?since=0", a.token)).statusCode).toBe(403);
      await t.req("PATCH", `/v1/admin/beta/testers/${a.id}`, owner.token, { features: null });

      // Job limits per day (counted on the server).
      await t.req("PATCH", `/v1/admin/beta/testers/${a.id}`, owner.token, { limits: { jobsPerDay: 0 } });
      const lim = await t.req("POST", "/v1/jobs", a.token, { type: "llm.chat", input: {} });
      expect(lim.statusCode).toBe(429);
      expect(lim.json().reason).toBe("limit_jobs_day");
      await t.req("PATCH", `/v1/admin/beta/testers/${a.id}`, owner.token, { limits: null });

      // Maintenance: testers blocked with the message, owner not.
      await t.req("PUT", "/v1/admin/beta/settings", owner.token, { maintenance: { enabled: true, message: "Update läuft", until: null } });
      const m = await t.req("GET", "/v1/sync/changes?since=0", a.token);
      expect(m.statusCode).toBe(503);
      expect(m.json()).toMatchObject({ reason: "maintenance", error: "Update läuft" });
      expect((await t.req("GET", "/v1/sync/changes?since=0", owner.token)).statusCode).toBe(200);
      expect((await t.req("GET", "/v1/beta/status", a.token)).json().maintenance.enabled).toBe(true);
      await t.req("PUT", "/v1/admin/beta/settings", owner.token, { maintenance: { enabled: false, message: "", until: null } });

      // Minimum version (hint from the app header).
      await t.req("PUT", "/v1/admin/beta/settings", owner.token, { versions: { minimum: 200, recommended: 200, latest: 210, notes: "", critical: true } });
      const old = await t.app.inject({ method: "GET", url: "/v1/sync/changes?since=0", headers: { ...t.auth(a.token), "x-smartcode-build": "150" } });
      expect(old.statusCode).toBe(426);
      await t.req("PUT", "/v1/admin/beta/settings", owner.token, { versions: { minimum: null, recommended: null, latest: null, notes: "", critical: false } });

      // Suspension ends the sessions; the tester cannot unlock themselves with another code.
      await t.req("PATCH", `/v1/admin/beta/testers/${a.id}`, owner.token, { status: "suspended" });
      expect((await t.req("GET", "/v1/me", a.token)).statusCode).toBe(401);
      const relog = (await t.app.inject({ method: "POST", url: "/v1/auth/login", payload: { email: "a@example.org", password: PW, deviceName: "x" } })).json().token as string;
      expect((await t.req("GET", "/v1/sync/changes?since=0", relog)).json().reason).toBe("beta_suspended");
      const fresh = await mk({ maxUses: 5 });
      expect((await t.req("POST", "/v1/beta/redeem", relog, { code: fresh.code })).json().reason).toBe("locked");
      await t.req("PATCH", `/v1/admin/beta/testers/${a.id}`, owner.token, { status: "active" });
      expect((await t.req("GET", "/v1/sync/changes?since=0", relog)).statusCode).toBe(200);

      // Only the owner may change global settings and roles; admins cannot touch the owner.
      await t.req("PUT", `/v1/admin/beta/testers/${b.id}/role`, owner.token, { role: "admin" });
      expect((await t.req("GET", "/v1/admin/beta/codes", b.token)).statusCode).toBe(200);
      expect((await t.req("PUT", "/v1/admin/beta/settings", b.token, { registrations: false })).statusCode).toBe(403);
      expect((await t.req("PATCH", `/v1/admin/beta/testers/${owner.id}`, b.token, { status: "revoked" })).statusCode).toBe(403);
      expect((await t.req("PUT", `/v1/admin/beta/testers/${a.id}/role`, b.token, { role: "admin" })).statusCode).toBe(403);

      // Registrations closed.
      await t.req("PUT", "/v1/admin/beta/settings", owner.token, { registrations: false });
      const reg = await t.app.inject({ method: "POST", url: "/v1/auth/register", payload: { email: "z@example.org", username: "zora", password: PW, acceptTerms: true } });
      expect(reg.statusCode).toBe(403);
      await t.req("PUT", "/v1/admin/beta/settings", owner.token, { registrations: true });

      // The end date alone ends it too.
      await t.req("PUT", "/v1/admin/beta/settings", owner.token, { betaEndsAt: new Date(Date.now() - 60_000).toISOString() });
      expect((await t.req("GET", "/v1/sync/changes?since=0", relog)).json().reason).toBe("beta_ended");
      expect((await t.req("GET", "/v1/beta/status", relog)).json()).toMatchObject({ phase: "ended", hasAccess: false });
      await t.req("PUT", "/v1/admin/beta/settings", owner.token, { betaEndsAt: null });
      expect((await t.req("GET", "/v1/sync/changes?since=0", relog)).statusCode).toBe(200);

      // Beta ended: does not open anything to the public – everyone but owner/admins is blocked.
      await t.req("PUT", "/v1/admin/beta/settings", owner.token, { phase: "ended" });
      expect((await t.req("GET", "/v1/sync/changes?since=0", relog)).json().reason).toBe("beta_ended");
      expect((await t.req("GET", "/v1/sync/changes?since=0", owner.token)).statusCode).toBe(200);
      expect((await t.req("POST", "/v1/beta/redeem", relog, { code: fresh.code })).json().reason).toBe("ended");

      // Dashboard with live counts; every change audited.
      const dash = (await t.req("GET", "/v1/admin/beta/dashboard", owner.token)).json();
      expect(dash.counts.accounts).toBe(3);
      expect(dash.warnings.join(" ")).toMatch(/beendet/);
      const audit = await t.pool.query("SELECT action FROM audit_log WHERE action LIKE 'beta.%'");
      expect(audit.rows.map((r) => r.action)).toEqual(expect.arrayContaining(["beta.codes.created", "beta.code.updated", "beta.tester.updated", "beta.settings.changed", "beta.role.changed"]));
    } finally { await t.close(); }
  });

  it("access help: the owner gives one-time links for password, e-mail and two-factor; nobody else can; the person is told", { timeout: 60_000 }, async () => {
    const t = await setup();
    try {
      const owner = await t.signUp("owner@example.org", "owner");
      const lena = await t.signUp("lena@example.org", "lena");
      const admin = await t.signUp("adam@example.org", "adam");
      await t.beta.setRole(owner.id, "owner");
      await t.beta.setRole(admin.id, "admin");
      const help = (id: string, payload: object, token = owner.token) => t.req("POST", `/v1/admin/accounts/${id}/help`, token, payload);
      const form = (path: string, fields: Record<string, string>) => t.app.inject({ method: "POST", url: path,
        headers: { "content-type": "application/x-www-form-urlencoded" }, payload: new URLSearchParams(fields).toString() });
      const login = (email: string, password: string) => t.app.inject({ method: "POST", url: "/v1/auth/login", payload: { email, password, deviceName: "iPhone" } });
      const tokenOf = (url: string) => new URL(url).searchParams.get("t")!;
      const mailed = (kind: string, to: string) => t.mailer.sent.filter((m) => m.kind === kind && m.to === to);

      // Owner only: not the person, not an administrator, not anonymous. Never for the owner's own account.
      expect((await help(lena.id, { action: "password" }, lena.token)).statusCode).toBe(403);
      expect((await help(lena.id, { action: "password" }, admin.token)).statusCode).toBe(403);
      for (const path of ["unlock", "links/revoke"]) {
        for (const who of [lena.token, admin.token]) expect((await t.req("POST", `/v1/admin/accounts/${admin.id}/${path}`, who, {})).statusCode).toBe(403);
        expect((await t.req("POST", `/v1/admin/accounts/${owner.id}/${path}`, owner.token, {})).statusCode).toBe(403);
      }
      expect((await t.app.inject({ method: "POST", url: `/v1/admin/accounts/${lena.id}/help`, payload: { action: "password" } })).statusCode).toBe(401);
      expect((await help(owner.id, { action: "password" })).statusCode).toBe(403);
      expect((await help(lena.id, { action: "delete" })).statusCode).toBe(400);
      expect((await help("00000000-0000-4000-8000-000000000000", { action: "password" })).statusCode).toBe(404);

      // Password: a newer link replaces the older one, a bad password does not use it up, afterwards it is spent.
      const first = (await help(lena.id, { action: "password" })).json();
      const second = (await help(lena.id, { action: "password" })).json();
      expect(second.url).toMatch(/^https:\/\/api\.example\.org\/auth\/reset\?t=/);
      expect(new Date(second.expiresAt).getTime()).toBeLessThanOrEqual(Date.now() + 60 * 60_000);
      expect(mailed("access-help", "lena@example.org").length).toBe(2);
      expect(JSON.stringify(t.mailer.sent)).not.toContain(tokenOf(second.url));      // the notice does not contain the link
      expect((await t.pool.query("SELECT count(*)::int AS n FROM email_tokens WHERE link_hash = $1", [tokenOf(second.url)])).rows[0].n).toBe(0);
      const NEW = "Neues-Kennwort-4711!";
      expect((await form("/auth/reset", { t: tokenOf(first.url), password: NEW, confirm: NEW })).statusCode).toBe(400);
      expect((await form("/auth/reset", { t: tokenOf(second.url), password: "lena-ist-toll-99", confirm: "lena-ist-toll-99" })).statusCode).toBe(400);
      expect((await form("/auth/reset", { t: tokenOf(second.url), password: NEW, confirm: NEW })).statusCode).toBe(200);
      expect((await form("/auth/reset", { t: tokenOf(second.url), password: PW, confirm: PW })).statusCode).toBe(400);
      expect((await login("lena@example.org", PW)).statusCode).toBe(401);
      expect((await login("lena@example.org", NEW)).statusCode).toBe(200);
      expect((await t.req("GET", "/v1/me", lena.token)).statusCode).toBe(401);       // old devices are signed out

      // By e-mail: goes to the address of the account, and the link is not shown to the owner.
      const mail = (await help(lena.id, { action: "password", deliver: "mail" })).json();
      expect(mail).toEqual({ ok: true, sentTo: "lena@example.org" });
      expect((await help(lena.id, { action: "password", deliver: "mail" })).statusCode).toBe(429);
      expect(mailed("reset", "lena@example.org").length).toBe(1);

      // E-mail: the new mailbox has to confirm; until then the old address stays. The old mailbox is told.
      expect((await help(lena.id, { action: "email", deliver: "mail" })).statusCode).toBe(400);
      const change = (await help(lena.id, { action: "email" })).json();
      const ct = tokenOf(change.url);
      expect((await t.app.inject({ method: "GET", url: `/auth/change-email?t=${ct}` })).statusCode).toBe(200);
      expect((await form("/auth/change-email", { t: ct, email: "neu@example.org", confirm: "anders@example.org" })).statusCode).toBe(400);
      expect((await form("/auth/change-email", { t: ct, email: "adam@example.org", confirm: "adam@example.org" })).statusCode).toBe(409);
      expect((await form("/auth/reset", { t: ct, password: NEW, confirm: NEW })).statusCode).toBe(400);    // a link does only its own job
      expect((await form("/auth/change-email", { t: ct, email: "Neu@Example.org", confirm: "neu@example.org" })).statusCode).toBe(200);
      expect((await form("/auth/change-email", { t: ct, email: "x@example.org", confirm: "x@example.org" })).statusCode).toBe(400);
      expect((await login("neu@example.org", NEW)).statusCode).toBe(401);
      const confirm = mailed("email-change", "neu@example.org")[0]!.text.match(/auth\/email\?t=([\w-]+)/)![1]!;
      expect((await form("/auth/email", { t: confirm })).statusCode).toBe(200);
      expect((await login("neu@example.org", NEW)).statusCode).toBe(200);
      expect(mailed("email-changed", "lena@example.org").length).toBe(1);
      // The reset link from before, still in the lost mailbox, no longer works.
      const oldReset = mailed("reset", "lena@example.org")[0]!.text.match(/auth\/reset\?t=([\w-]+)/)![1]!;
      expect((await form("/auth/reset", { t: oldReset, password: PW, confirm: PW })).statusCode).toBe(400);

      // Two-factor: only with the password.
      expect((await help(lena.id, { action: "twoFactor" })).statusCode).toBe(409);
      await t.pool.query("UPDATE users SET totp_secret = 'x', totp_enabled_at = now() WHERE id = $1", [lena.id]);
      const off = tokenOf((await help(lena.id, { action: "twoFactor" })).json().url);
      expect((await form("/auth/2fa-off", { t: off, password: "falsch-falsch-1" })).statusCode).toBe(403);
      expect((await login("neu@example.org", NEW)).json().twoFactorRequired).toBe(true);
      expect((await form("/auth/2fa-off", { t: off, password: NEW })).statusCode).toBe(200);
      expect((await login("neu@example.org", NEW)).json().token).toMatch(/^scs_/);

      // Login lock, overview, taking links back, and an address nobody confirmed stays unconfirmed.
      await t.pool.query("UPDATE users SET locked_until = now() + interval '10 minutes', email_verified_at = NULL WHERE id = $1", [lena.id]);
      const row = async () => (await t.req("GET", "/v1/admin/beta/testers?q=lena", owner.token)).json().testers[0];
      expect(await row()).toMatchObject({ emailVerified: false, twoFactor: false, lockedUntil: expect.any(String) });
      expect((await t.req("POST", `/v1/admin/accounts/${lena.id}/unlock`, owner.token, {})).statusCode).toBe(200);
      expect((await row()).lockedUntil).toBeNull();
      const back = tokenOf((await help(lena.id, { action: "password" })).json().url);
      expect((await t.req("POST", `/v1/admin/accounts/${lena.id}/links/revoke`, owner.token, {})).statusCode).toBe(200);
      expect((await form("/auth/reset", { t: back, password: PW, confirm: PW })).statusCode).toBe(400);
      const last = tokenOf((await help(lena.id, { action: "password" })).json().url);
      expect((await form("/auth/reset", { t: last, password: PW, confirm: PW })).statusCode).toBe(200);
      expect((await row()).emailVerified).toBe(false);
      await t.pool.query("UPDATE email_tokens SET created_at = created_at - interval '2 minutes'");
      expect((await help(lena.id, { action: "verify" })).json()).toEqual({ ok: true, sentTo: "neu@example.org" });

      const log = (await t.pool.query("SELECT action, detail FROM audit_log WHERE action LIKE 'access.help.%'")).rows;
      expect(log.map((r) => r.action)).toEqual(expect.arrayContaining(["access.help.password.link", "access.help.password.mail", "access.help.email.link", "access.help.twoFactor.link", "access.help.unlock"]));
      expect(JSON.stringify(log)).not.toContain(last);
    } finally { await t.close(); }
  });

  it("hands the key of the app's encrypted instructions only to accounts with valid access", { timeout: 60_000 }, async () => {
    const t = await setup();
    try {
      const file = seal(Buffer.from("rules"), t.resourceKeys.publicKey());
      const body = { kid: file.kid, id: file.id, wrappedKey: file.wrappedKey };
      const unlock = (token: string, b: object = body) => t.req("POST", "/v1/resources/unlock", token, b);
      const owner = await t.signUp("owner@example.org", "owner"); await t.beta.setRole(owner.id, "owner");
      const u = await t.signUp("mia@example.org", "mia");
      expect((await t.app.inject({ method: "POST", url: "/v1/resources/unlock", payload: body })).statusCode).toBe(401);
      expect((await t.app.inject({ method: "POST", url: "/v1/%72esources/unlock", payload: body })).statusCode).toBe(401);
      expect((await unlock("scs_invented")).statusCode).toBe(401);
      expect((await unlock(u.token)).json()).toMatchObject({ reason: "beta_required" });
      expect((await unlock(owner.token)).statusCode).toBe(200);
      const access = (patch: string) => t.pool.query(`INSERT INTO beta_access (user_id, status) VALUES ($1, 'active') ON CONFLICT (user_id) DO UPDATE SET ${patch}`, [u.id]);
      await access("status = 'active'");
      const ok = await unlock(u.token);
      expect(ok.statusCode).toBe(200);
      expect(ok.headers["cache-control"]).toBe("no-store");
      expect(Buffer.from(ok.json().key, "base64")).toEqual(t.resourceKeys.unwrap(file.kid, file.id, file.wrappedKey));
      expect((await unlock(u.token, { ...body, id: "0".repeat(32) })).statusCode).toBe(400);
      expect((await unlock(u.token, { ...body, kid: "../x" })).statusCode).toBe(400);
      for (const status of ["suspended", "revoked"]) {
        await access(`status = '${status}'`);
        expect((await unlock(u.token)).json()).toMatchObject({ reason: `beta_${status}` });
      }
      await access("status = 'active', expires_at = now() - interval '1 minute'");
      expect((await unlock(u.token)).json()).toMatchObject({ reason: "beta_expired" });
      const log = JSON.stringify((await t.pool.query("SELECT * FROM audit_log WHERE action = 'resources.unlock'")).rows);
      expect(log).toContain(file.id.slice(0, 8));
      expect(log).not.toContain(ok.json().key);
    } finally { await t.close(); }
  });

  it("asks everyone again when the terms change, also with settings saved earlier", { timeout: 60_000 }, async () => {
    const t = await setup();
    try {
      const u = await t.signUp("tina@example.org", "tina");
      await t.pool.query("UPDATE users SET terms_version = 1 WHERE id = $1", [u.id]);
      expect(mergeSettings({ termsVersion: 1 }).termsVersion).toBe(TERMS_VERSION);
      const status = async (terms = `?terms=${TERMS_VERSION}`) => (await t.req("GET", `/v1/beta/status${terms}`, u.token)).json();
      // An app with the old text keeps working, but cannot agree to a text it does not show.
      expect(await status("")).toMatchObject({ termsVersion: 1, termsAccepted: true });
      expect((await t.req("POST", "/v1/beta/terms", u.token, { version: TERMS_VERSION })).statusCode).toBe(409);
      expect(await status()).toMatchObject({ termsVersion: TERMS_VERSION, termsAccepted: false });
      expect((await t.req("POST", "/v1/beta/terms", u.token, { version: 1, text: TERMS_VERSION })).statusCode).toBe(409);
      expect((await t.req("POST", "/v1/beta/terms", u.token, { version: TERMS_VERSION, text: TERMS_VERSION })).statusCode).toBe(200);
      expect((await status()).termsAccepted).toBe(true);
    } finally { await t.close(); }
  });

  it("does not let two people take the last activation at the same time; locks after too many wrong codes", { timeout: 60_000 }, async () => {
    const t = await setup();
    try {
      const owner = await t.signUp("owner@example.org", "owner");
      await t.beta.setRole(owner.id, "owner");
      const users = await Promise.all([1, 2, 3, 4].map((i) => t.signUp(`u${i}@example.org`, `user${i}`)));
      const c = (await t.req("POST", "/v1/admin/beta/codes", owner.token, { name: "race", maxUses: 1 })).json().codes[0];
      const results = await Promise.all(users.map((u) => t.req("POST", "/v1/beta/redeem", u.token, { code: c.code })));
      expect(results.filter((r) => r.json().ok === true)).toHaveLength(1);
      expect((await t.pool.query("SELECT uses FROM beta_codes WHERE id = $1", [c.id])).rows[0].uses).toBe(1);

      const u = users.find((_, i) => results[i]!.json().ok !== true)!;
      for (let i = 0; i < 8; i++) await t.req("POST", "/v1/beta/redeem", u.token, { code: newCode() });
      const locked = await t.req("POST", "/v1/beta/redeem", u.token, { code: newCode() });
      expect(locked.statusCode).toBe(429);
    } finally { await t.close(); }
  });

  it("stores feedback with screenshot, lets admins set the status, and the console manages the same data", { timeout: 60_000 }, async () => {
    const t = await setup();
    try {
      const owner = await t.signUp("owner@example.org", "owner");
      await t.beta.setRole(owner.id, "owner");
      const a = await t.signUp("a@example.org", "anna");
      const png = Buffer.from("89504e470d0a1a0a0000000d49484452", "hex").toString("base64");
      // Feedback works also without beta access (e.g. "my code does not work").
      const f = await t.req("POST", "/v1/feedback", a.token, { kind: "bug", category: "Chat", text: "Antwort bricht ab", appVersion: "1.0 (120)", os: "iOS 26.1", screenshot: png });
      expect(f.statusCode).toBe(201);
      expect((await t.req("POST", "/v1/feedback", a.token, { kind: "bug", category: "Chat", text: "x", screenshot: Buffer.from("nope").toString("base64") })).statusCode).toBe(400);
      const list = (await t.req("GET", "/v1/admin/feedback", owner.token)).json().feedback;
      expect(list[0]).toMatchObject({ kind: "bug", status: "new", email: "a@example.org", hasScreenshot: true });
      expect((await t.req("GET", `/v1/admin/feedback/${list[0].id}/screenshot`, owner.token)).headers["content-type"]).toBe("image/png");
      expect((await t.req("GET", "/v1/admin/feedback", a.token)).statusCode).toBe(403);
      expect((await t.req("PATCH", `/v1/admin/feedback/${list[0].id}`, owner.token, { status: "fixed" })).statusCode).toBe(200);

      // Console (same database): create, list, disable, users, stats, maintenance.
      const out: string[] = [];
      const log = (l: string) => out.push(l);
      expect(await runCli(["beta", "create", "--name", "Konsole", "--uses", "2", "--days", "7", "--valid", "3d"], t.beta, log)).toBe(0);
      const full = out.join("\n").match(/SC-BETA-[A-Z2-9-]{19}/)?.[0];
      expect(full).toBeTruthy();
      expect((await t.req("POST", "/v1/beta/redeem", a.token, { code: full })).json().ok).toBe(true);
      out.length = 0;
      expect(await runCli(["beta", "list"], t.beta, log)).toBe(0);
      expect(out.join("\n")).toMatch(/Konsole/);
      expect(out.join("\n")).not.toContain(full!);
      const id = (await t.beta.codes())[0]!.id;
      out.length = 0;
      expect(await runCli(["beta", "inspect", id], t.beta, log)).toBe(0);
      expect(out.join("\n")).toMatch(/a@example.org/);
      expect(await runCli(["beta", "rename", id, "Neu"], t.beta, log)).toBe(0);
      expect((await t.beta.codeById(id))!.name).toBe("Neu");
      expect(await runCli(["beta", "disable", id], t.beta, log)).toBe(0);
      expect((await t.beta.codeById(id))!.state).toBe("disabled");
      expect(await runCli(["beta", "enable", id], t.beta, log)).toBe(0);
      out.length = 0;
      expect(await runCli(["beta", "users"], t.beta, log)).toBe(0);
      expect(out.join("\n")).toMatch(/a@example.org/);
      expect(await runCli(["beta", "stats"], t.beta, log)).toBe(0);
      expect(await runCli(["maintenance", "on", "Kurze Wartung"], t.beta, log)).toBe(0);
      expect((await t.beta.settings()).maintenance).toMatchObject({ enabled: true, message: "Kurze Wartung" });
      expect(await runCli(["maintenance", "off"], t.beta, log)).toBe(0);
      expect(await runCli(["beta", "revoke", id, "--access"], t.beta, log)).toBe(0);
      expect((await t.beta.access(a.id))!.status).toBe("revoked");
      expect(await runCli(["beta", "delete", id], t.beta, log)).toBe(0);
      expect(await t.beta.codeById(id)).toBeNull();
      expect(await runCli(["unknown"], t.beta, log)).toBe(2);
      expect(await runCli(["2fa-reset", "a@example.org"], t.beta, log)).toBe(1); // needs a clear yes
      expect(await runCli(["2fa-reset", "a@example.org", "--yes"], t.beta, log)).toBe(0);
      const audit = await t.pool.query("SELECT actor FROM audit_log WHERE actor = 'console'");
      expect(audit.rows.length).toBeGreaterThan(3);
      // Owner recovery from the console only (moves the role to a chosen account).
      expect(await runCli(["owner-recover", "a@example.org", "--yes"], t.beta, log)).toBe(0);
      expect(await t.beta.role(a.id)).toBe("owner");
      expect(await t.beta.role(owner.id)).toBeNull();
    } finally { await t.close(); }
  });
});

void MIGRATIONS;
