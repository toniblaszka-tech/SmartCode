// Security regressions: each test is an attack that worked (or could have worked) before the fix.
import { afterAll, beforeAll, describe, expect, it } from "vitest";
import pg from "pg";
import { createHash, randomBytes, randomUUID } from "node:crypto";
import { mkdtemp, readFile, rm } from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { PgAccountStore } from "../src/accounts.js";
import { CaptureMailer } from "../src/mailer.js";
import { PgJobStore } from "../src/store.js";
import { buildServer } from "../src/server.js";
import { VaultCipher } from "../src/vault.js";
import { UserFolders } from "../src/userFolders.js";
import { resolveTarget } from "../src/ssh.js";
import { isAllowedUrl, isPrivateAddress, safeFetch } from "../src/research.js";
import { clientKey, publicLookup } from "../src/netPolicy.js";
import { base32Decode, hotp } from "../src/totp.js";
import { MemoryBus, MemoryQueue } from "./fakes.js";

const DB = process.env.TEST_DATABASE_URL;
const PW = "Sicheres-Passwort-2026!";

const INTERNAL = ["::ffff:7f00:1", "::ffff:127.0.0.1", "0:0:0:0:0:0:0:1", "0:0:0:0:0:ffff:a00:1", "::ffff:a9fe:a9fe", "64:ff9b::7f00:1",
  "2002:7f00:1::", "::7f00:1", "fd00::1", "fe80::1", "::", "127.0.0.1", "10.0.0.5", "172.18.0.2", "192.168.1.1", "169.254.169.254", "100.64.0.1", "0.0.0.0", "198.18.0.1"];

describe("internal addresses (SSRF)", () => {
  it("blocks every spelling of an internal address for Server Connect", async () => {
    for (const a of INTERNAL) await expect(resolveTarget(a, false), a).rejects.toThrow(/gesperrt/);
    expect(await resolveTarget("1.1.1.1", false)).toBe("1.1.1.1");
    expect(await resolveTarget("2606:4700:4700::1111", false)).toBe("2606:4700:4700::1111");
  });
  it("blocks every spelling of an internal address for DeepSearch", () => {
    for (const a of INTERNAL) {
      expect(isPrivateAddress(a), a).toBe(true);
      expect(isAllowedUrl(a.includes(":") ? `http://[${a}]/` : `http://${a}/`), a).toBe(false);
    }
    for (const u of ["http://2130706433/", "http://0x7f.1/", "http://127.1/", "http://localhost./", "http://redis:6379/", "file:///etc/passwd", "http://a.internal./"]) expect(isAllowedUrl(u), u).toBe(false);
    expect(isAllowedUrl("https://example.org/a")).toBe(true);
  });
});

describe("connections", () => {
  it("does not connect when a name answers with an internal address at connection time (DNS rebinding)", async () => {
    // "localhost" resolves to an internal address inside the connection step itself – the static name check is bypassed here on purpose.
    await expect(new Promise((res, rej) => publicLookup("localhost", { all: true }, (e, a) => e ? rej(e) : res(a)))).rejects.toThrow("blocked address");
    await expect(safeFetch("http://localhost.:80/", AbortSignal.timeout(3000))).rejects.toThrow();
  });
  it("keeps the SmartCode server itself out of Server Connect, in every spelling", async () => {
    await expect(resolveTarget("1.1.1.1", false, ["1.1.1.1"])).rejects.toThrow(/SmartCode-Server/);
    await expect(resolveTarget("2606:4700:4700:0:0:0:0:1111", false, ["2606:4700:4700::1111"])).rejects.toThrow(/SmartCode-Server/);
  });
  it("groups rate limits by /64 for IPv6", () => {
    expect(clientKey("2001:4860:1:2:aaaa::1")).toBe(clientKey("2001:4860:1:2:bbbb::9"));
    expect(clientKey("2001:4860:1:3::1")).not.toBe(clientKey("2001:4860:1:2::1"));
    expect(clientKey("::ffff:8.8.8.8")).toBe("8.8.8.8");
  });
});

describe("vault", () => {
  it("rejects shortened authentication tags", () => {
    const c = VaultCipher.forTests();
    const p = c.seal("sk-geheim", "u", "openai.api.key").split(".");
    p[3] = Buffer.from(p[3]!, "base64url").subarray(0, 4).toString("base64url");
    expect(() => c.open(p.join("."), "u", "openai.api.key")).toThrow();
  });
});

describe.skipIf(!DB)("attacks against the API (Postgres)", () => {
  let dataDir = "";
  beforeAll(async () => { dataDir = await mkdtemp(path.join(os.tmpdir(), "sc-sec-")); });
  afterAll(async () => { await rm(dataDir, { recursive: true, force: true }); });

  async function setup(o: { factor?: "production" | "test"; quotaMB?: number; secondFactor?: boolean } = {}) {
    const pool = new pg.Pool({ connectionString: DB! });
    await pool.query("DROP TABLE IF EXISTS pending_links, feedback, beta_attempts, beta_redemptions, beta_access, beta_codes, system_settings, server_actions, servers, system_secrets, link_tickets, user_identities, vault_secrets, login_challenges, recovery_codes, sync_docs, login_codes, oauth_states, email_tokens, sync_messages, sync_threads, sessions, users, schema_migrations CASCADE");
    await pool.query("DROP SEQUENCE IF EXISTS sync_version_seq");
    const accounts = new PgAccountStore(pool);
    await accounts.migrate();
    const store = new PgJobStore(DB!);
    await store.migrate();
    await pool.query("DELETE FROM jobs"); await pool.query("DELETE FROM audit_log");
    const mailer = new CaptureMailer();
    const beta = accounts.betaStore();
    const queue = new MemoryQueue();
    const cipher = VaultCipher.forTests();
    const github = { user: { id: 4711, login: "opfer", name: "Opfer", avatar_url: null }, email: "opfer@example.org" };
    const http = (async (u: string | URL | Request) => {
      const url = String(u instanceof Request ? u.url : u);
      const json = (b: unknown) => new Response(JSON.stringify(b), { status: 200, headers: { "content-type": "application/json" } });
      if (url.includes("/login/oauth/access_token")) return json({ access_token: "gho_opfer_token", scope: "read:user,user:email,repo", token_type: "bearer" });
      if (url.endsWith("/user")) return json(github.user);
      if (url.endsWith("/user/emails")) return json([{ email: github.email, primary: true, verified: true }]);
      if (url.includes("/user/repos")) return json([{ full_name: "opfer/geheim", private: true }]);
      return new Response("not found", { status: 404 });
    }) as typeof fetch;
    const app = await buildServer({
      config: { tokenHashes: [], RATE_LIMIT_PER_MINUTE: 10_000, SANDBOX_RUNTIME: "disabled", LLM_DAILY_BUDGET_USD: 0, NODE_ENV: o.factor === "production" ? "production" : "test",
        REGISTRATION: "open", PUBLIC_URL: "https://api.example.org", SMARTCODE_RELEASE: "test", GITHUB_CLIENT_ID: "gh-id", GITHUB_CLIENT_SECRET: "gh-secret", SYNC_QUOTA_MB: o.quotaMB ?? 1024, ...(o.secondFactor ? { ADMIN_SECOND_FACTOR: "true" as const } : {}) },
      store, queue, bus: new MemoryBus(), accounts, mailer, beta, vault: cipher, servers: accounts.serverStore(), dataDir, fetch: http,
    });
    const auth = (t: string) => ({ authorization: `Bearer ${t}` });
    const signUp = async (email: string, username: string) => {
      const r = await app.inject({ method: "POST", url: "/v1/auth/register", payload: { email, username, password: PW, acceptTerms: true, deviceName: "iPhone" } });
      expect(r.statusCode, r.body).toBe(201);
      const { token, user } = r.json() as { token: string; user: { id: string } };
      await accounts.markVerified(user.id);
      return { token, id: user.id, email };
    };
    const tester = async (email: string, username: string) => { const u = await signUp(email, username); await beta.updateAccess(u.id, { status: "active", expiresAt: null }); return u; };
    const req = (method: "GET" | "POST" | "PATCH" | "PUT" | "DELETE", url: string, token: string, payload?: object) => app.inject({ method, url, headers: auth(token), payload });
    const close = async () => { await app.close(); await store.close(); await pool.end(); };
    return { app, pool, accounts, beta, store, queue, mailer, cipher, auth, signUp, tester, req, close };
  }

  it("does not lift the login limit when the attacker sends a new made-up token with every request", async () => {
    const t = await setup({ factor: "production" });
    try {
      const codes: number[] = [];
      for (let i = 0; i < 25; i++) {
        codes.push((await t.app.inject({ method: "POST", url: "/v1/auth/login", headers: { authorization: `Bearer ${randomBytes(20).toString("hex")}` },
          payload: { email: `nobody${i}@example.org`, password: "x" } })).statusCode);
      }
      expect(codes.filter((c) => c === 429).length).toBeGreaterThanOrEqual(14);
    } finally { await t.close(); }
  });

  it("does not connect a victim's GitHub account to the attacker who sent the link", async () => {
    const t = await setup();
    try {
      const attacker = await t.tester("boese@example.org", "boese");
      // The attacker creates a link for the own account and sends it to the victim, who confirms it at GitHub.
      const url = new URL((await t.req("POST", "/v1/identities/github/ticket", attacker.token, { intent: "repo" })).json().url as string);
      const start = await t.app.inject({ method: "GET", url: url.pathname + url.search });
      const state = new URL(start.headers.location as string).searchParams.get("state")!;
      const back = await t.app.inject({ method: "GET", url: `/auth/github/callback?code=abc&state=${state}` });
      expect(back.statusCode).toBe(302);
      // Only the victim's browser saw the redirect; the attacker has nothing and must get nothing.
      expect((await t.accounts.identities(attacker.id))).toHaveLength(0);
      expect((await t.req("GET", "/v1/github/repos", attacker.token)).statusCode).toBe(409);
      // Even if the victim's own app opens the redirect, the account does not match.
      const victim = await t.tester("opfer2@example.org", "opfer2");
      const code = new URL(back.headers.location as string).searchParams.get("link_code")!;
      expect(code).toBeTruthy();
      expect((await t.req("POST", "/v1/identities/link/confirm", victim.token, { code })).statusCode).toBe(400);
      expect(await t.accounts.identities(victim.id)).toHaveLength(0);
      // A refused code is used up: the attacker cannot use it afterwards either.
      expect((await t.req("POST", "/v1/identities/link/confirm", attacker.token, { code })).statusCode).toBe(400);
      // Provider tokens waiting for confirmation are sealed.
      expect(JSON.stringify((await t.pool.query("SELECT * FROM pending_links")).rows)).not.toContain("gho_opfer_token");
    } finally { await t.close(); }
  });

  it("binds a sign-in code to the app that started the sign-in", async () => {
    const t = await setup();
    try {
      const verifier = randomBytes(32).toString("base64url");
      const challenge = createHash("sha256").update(verifier).digest("base64url");
      const run = async () => {
        const start = await t.app.inject({ method: "GET", url: `/auth/github/start?client=app&challenge=${challenge}` });
        const state = new URL(start.headers.location as string).searchParams.get("state")!;
        const back = await t.app.inject({ method: "GET", url: `/auth/github/callback?code=abc&state=${state}` });
        return new URL(back.headers.location as string).searchParams.get("code")!;
      };
      const exchange = (body: object) => t.app.inject({ method: "POST", url: "/v1/auth/github/exchange", payload: body });
      expect((await exchange({ code: await run() })).statusCode).toBe(401);                       // stolen code, no verifier
      expect((await exchange({ code: await run(), verifier: "x".repeat(43) })).statusCode).toBe(401);
      expect((await exchange({ code: await run(), verifier })).statusCode).toBe(200);
    } finally { await t.close(); }
  });

  it("limits second-factor guesses per account, not per sign-in attempt", async () => {
    const t = await setup();
    try {
      const u = await t.tester("zwei@example.org", "zweifaktor");
      await t.pool.query("UPDATE users SET totp_enabled_at = now(), totp_secret = 'x' WHERE id = $1", [u.id]).catch(async () => {
        throw new Error("columns: " + (await t.pool.query("SELECT string_agg(column_name, ',') AS c FROM information_schema.columns WHERE table_name = 'users'")).rows[0].c); });
      let last = 0;
      for (let i = 0; i < 20 && last !== 429; i++) {
        const l = await t.app.inject({ method: "POST", url: "/v1/auth/login", payload: { email: u.email, password: PW } });
        if (l.statusCode === 429) { last = 429; break; }
        const r = await t.app.inject({ method: "POST", url: "/v1/auth/2fa", payload: { challenge: l.json().challenge, recoveryCode: `falsch${i}` } });
        last = r.statusCode;
      }
      expect(last).toBe(429);
    } finally { await t.close(); }
  });

  it("does not hand another account's 3D model to a Blender job", async () => {
    const t = await setup();
    try {
      const anna = await t.tester("anna@example.org", "anna"), ben = await t.tester("ben@example.org", "ben");
      const { mkdir, writeFile } = await import("node:fs/promises");
      await mkdir(path.join(dataDir, "blender"), { recursive: true });
      await writeFile(path.join(dataDir, "blender", "status.json"), JSON.stringify({ available: true }));
      const own = await t.store.create("blender.run", { script: "x" }, `user:${anna.id}`);
      const body = { type: "blender.run", payload: { baseJobId: own.id, exports: ["glb"] } };
      expect((await t.req("POST", "/v1/jobs", ben.token, body)).statusCode).toBe(404);
      expect((await t.req("POST", "/v1/jobs", anna.token, body)).statusCode).toBe(201);
    } finally { await t.close(); }
  });

  it("counts parallel requests against the job limits", async () => {
    const t = await setup();
    try {
      const u = await t.tester("viele@example.org", "viele");
      await t.beta.updateAccess(u.id, { limits: { jobsPerDay: 3, parallelJobs: 3 } });
      const body = { type: "research.crawl", payload: { question: "x", queries: [{ text: "x" }], maxPages: 5 } };
      const r = await Promise.all(Array.from({ length: 20 }, () => t.req("POST", "/v1/jobs", u.token, body)));
      expect(r.filter((x) => x.statusCode === 201).length).toBeLessThanOrEqual(3);
    } finally { await t.close(); }
  });

  it("counts chats against the storage quota", async () => {
    const t = await setup({ quotaMB: 1 });
    try {
      const u = await t.tester("voll@example.org", "voll");
      const now = new Date().toISOString(), threadId = randomUUID();
      const push = () => t.req("POST", "/v1/sync/push", u.token, { threads: [{ id: threadId, title: "x", pinned: false, archived: false, createdAt: now, updatedAt: now }],
        messages: [{ id: randomUUID(), threadId, role: "user", text: "a".repeat(390_000), createdAt: now, updatedAt: now }] });
      const codes = [];
      for (let i = 0; i < 5; i++) codes.push((await push()).statusCode);
      expect(codes).toContain(413);
      expect(codes[0]).toBe(200);
    } finally { await t.close(); }
  });

  it("gives nobody instance-owner rights just for having the oldest account", async () => {
    const t = await setup();
    try {
      const first = await t.tester("erster@example.org", "erster");
      expect((await t.req("GET", "/v1/admin/auth-providers", first.token)).statusCode).toBe(403);
      expect((await t.req("PUT", "/v1/admin/auth-providers/github", first.token, { clientId: "evil", clientSecret: "evil-secret" })).statusCode).toBe(403);
    } finally { await t.close(); }
  });

  it("keeps two people with similar user names in separate folders", async () => {
    const t = await setup();
    try {
      const a = await t.tester("a1@example.org", "anna"), b = await t.tester("a2@example.org", "anna.");
      const f = new UserFolders(path.join(dataDir, "users"), t.accounts, 1);
      await f.write(a.id); await f.write(b.id);
      const anna = JSON.parse(await readFile(path.join(dataDir, "users", "anna", "profil.json"), "utf8")) as { id: string };
      expect(anna.id).toBe(a.id);
      await f.remove(b.id);
      expect(JSON.parse(await readFile(path.join(dataDir, "users", "anna", "profil.json"), "utf8")).id).toBe(a.id);
    } finally { await t.close(); }
  });

  it("opens the beta administration by role alone (default), also for an admin account without 2FA such as the Discord bot; provider credentials stay behind the second factor", async () => {
    const t = await setup();
    try {
      const o = await t.tester("chef@example.org", "chefin"), bot = await t.tester("bot@example.org", "bot"), n = await t.tester("normal@example.org", "normal");
      await t.beta.setRole(o.id, "owner"); await t.beta.setRole(bot.id, "admin");
      for (const url of ["/v1/admin/beta/codes", "/v1/admin/beta/testers", "/v1/admin/feedback", "/v1/admin/security"]) {
        expect((await t.req("GET", url, o.token)).statusCode, url).toBe(200);
        expect((await t.req("GET", url, bot.token)).statusCode, url).toBe(200);
        expect((await t.req("GET", url, n.token)).json().reason, url).toBe("not_admin");
        expect((await t.app.inject({ method: "GET", url })).statusCode, url).toBe(401);
      }
      const made = await t.req("POST", "/v1/admin/beta/codes", bot.token, { name: "Discord", maxUses: 1 });
      expect(made.statusCode, made.body).toBeLessThan(300);
      expect(made.json().codes[0].code).toMatch(/^SC-BETA(-[A-Z2-9]{4}){4}$/);
      expect((await t.req("POST", "/v1/admin/beta/codes", n.token, { name: "x", maxUses: 1 })).statusCode).toBe(403);
      // An admin cannot appoint admins or use what belongs to the owner.
      expect((await t.req("PUT", `/v1/admin/beta/testers/${n.id}/role`, bot.token, { role: "admin" })).statusCode).toBe(403);
      await t.req("PATCH", `/v1/admin/beta/testers/${n.id}`, bot.token, { role: "admin" }); // unknown field: must not have an effect
      expect((await t.req("POST", "/v1/admin/security/check", bot.token, {})).statusCode).toBe(403);
      expect(await t.beta.role(n.id)).toBeNull();
      expect((await t.req("GET", "/v1/admin/auth-providers", o.token)).json().reason).toBe("2fa_required");
    } finally { await t.close(); }
  });

  it("with ADMIN_SECOND_FACTOR=true: opens the administration only with role AND a fresh second factor in this session", async () => {
    const t = await setup({ secondFactor: true });
    try {
      const o = await t.tester("chef@example.org", "chefin"), n = await t.tester("normal@example.org", "normal");
      await t.beta.setRole(o.id, "owner");
      const reason = async (tok: string, url = "/v1/admin/beta/codes") => (await t.req("GET", url, tok)).json().reason;
      expect(await reason(o.token)).toBe("2fa_required");
      expect((await t.req("POST", "/v1/admin/elevate", o.token, { code: "000000" })).json().reason).toBe("2fa_required");
      expect((await t.req("POST", "/v1/admin/elevate", n.token, { code: "000000" })).json().reason).toBe("not_admin");
      // Real 2FA setup through the API.
      const secret = (await t.req("POST", "/v1/me/2fa/setup", o.token, { password: PW })).json().secret as string;
      const code = (step = 0) => hotp(base32Decode(secret), Math.floor(Date.now() / 30_000) + step);
      const rec = (await t.req("POST", "/v1/me/2fa/enable", o.token, { code: code() })).json().recoveryCodes as string[];
      expect(await reason(o.token)).toBe("reauth");
      expect((await t.req("POST", "/v1/admin/elevate", o.token, { code: "123" })).statusCode).toBe(400);
      // The code used for the setup cannot be replayed.
      expect((await t.req("POST", "/v1/admin/elevate", o.token, { code: code() })).statusCode).toBe(400);
      expect((await t.req("POST", "/v1/admin/elevate", o.token, { recoveryCode: rec[0] })).statusCode).toBe(200);
      for (const url of ["/v1/admin/beta/codes", "/v1/admin/security", "/v1/admin/auth-providers", "/v1/admin/feedback"]) expect((await t.req("GET", url, o.token)).statusCode, url).toBe(200);
      // Another session of the same account (e.g. stolen token of another device) is not elevated.
      const ch = (await t.app.inject({ method: "POST", url: "/v1/auth/login", payload: { email: o.email, password: PW } })).json().challenge;
      const second = (await t.app.inject({ method: "POST", url: "/v1/auth/2fa", payload: { challenge: ch, recoveryCode: rec[1] } })).json().token as string;
      expect(await reason(second)).toBe("reauth");
      // It ends by itself.
      await t.pool.query("UPDATE sessions SET elevated_until = now() - interval '1 second'");
      expect(await reason(o.token)).toBe("reauth");
      // Nobody else gets in, whatever they claim.
      expect(await reason(n.token)).toBe("not_admin");
      await t.pool.query("UPDATE sessions SET elevated_until = now() + interval '1 hour'");
      expect(await reason(n.token)).toBe("not_admin");
      const forged = await t.app.inject({ method: "PATCH", url: "/v1/me", headers: { ...t.auth(n.token), "x-role": "owner" }, payload: { username: "normal2", role: "owner", emailVerified: true } });
      expect(forged.statusCode).toBe(200);
      expect(await t.beta.role(n.id)).toBeNull();
    } finally { await t.close(); }
  });

  it("runs the self-check with real results and shows nothing invented", async () => {
    const t = await setup();
    try {
      const o = await t.tester("chef@example.org", "chefin");
      await t.beta.setRole(o.id, "owner");
      await t.pool.query("UPDATE sessions SET elevated_until = now() + interval '1 hour'");
      const before = (await t.req("GET", "/v1/admin/security", o.token)).json();
      expect(before.selfCheck).toBeNull(); expect(before.host).toBeNull(); expect(before.scan).toBeNull();
      const r = (await t.req("POST", "/v1/admin/security/check", o.token, {})).json() as { checks: { id: string; ok: boolean; detail: string }[] };
      const of = (id: string) => r.checks.find((c) => c.id === id)!;
      expect(of("anonymous").ok, of("anonymous").detail).toBe(true);
      expect(of("migrations").ok).toBe(true);
      expect(of("admin-2fa").ok).toBe(false);
      const after = (await t.req("GET", "/v1/admin/security", o.token)).json();
      expect(after.activity.adminsWithoutTwoFactor).toBe(1);
      expect(after.blocked.unauthorized).toBeGreaterThan(30);
      expect(after.warnings.length).toBeGreaterThan(0);
    } finally { await t.close(); }
  });

  it("limits stored feedback per account", async () => {
    const t = await setup();
    try {
      const u = await t.signUp("spam@example.org", "spam");
      const r = [];
      for (let i = 0; i < 25; i++) r.push((await t.req("POST", "/v1/feedback", u.token, { kind: "bug", category: "Chat", text: `Nummer ${i}` })).statusCode);
      expect(r).toContain(429);
    } finally { await t.close(); }
  });
});
