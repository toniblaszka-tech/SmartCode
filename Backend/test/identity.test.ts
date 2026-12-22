import { describe, expect, it } from "vitest";
import pg from "pg";
import { createHash, createSign, generateKeyPairSync, randomBytes } from "node:crypto";
import { MIGRATIONS, PgAccountStore } from "../src/accounts.js";
import { CaptureMailer } from "../src/mailer.js";
import { PgJobStore } from "../src/store.js";
import { buildServer } from "../src/server.js";
import { VaultCipher } from "../src/vault.js";
import { resealVault } from "../src/vaultRoutes.js";
import { appleIdentity, type Jwk } from "../src/identityProviders.js";

const DB = process.env.TEST_DATABASE_URL;
const PW = "Sicheres-Passwort-2026!";

// --- Apple test key (tests only) -----------------------------------------------------------------
const apple = generateKeyPairSync("rsa", { modulusLength: 2048 });
const appleJwk = { ...(apple.publicKey.export({ format: "jwk" }) as Jwk), kid: "test-kid", alg: "RS256", use: "sig" };
function appleToken(claims: Record<string, unknown>, kid = "test-kid", key = apple.privateKey): string {
  const enc = (o: object) => Buffer.from(JSON.stringify(o)).toString("base64url");
  const head = enc({ alg: "RS256", kid });
  const body = enc({ iss: "https://appleid.apple.com", aud: "app.smartcode.ios", exp: Math.floor(Date.now() / 1000) + 600, iat: Math.floor(Date.now() / 1000), ...claims });
  const sig = createSign("RSA-SHA256").update(`${head}.${body}`).sign(key).toString("base64url");
  return `${head}.${body}.${sig}`;
}
const nonceHash = (raw: string) => createHash("sha256").update(raw).digest("hex");

describe("Apple identity token verification", () => {
  it("accepts only tokens signed by Apple's key for this app with the right nonce", () => {
    const raw = "a-random-nonce-1234567890";
    const ok = appleIdentity(appleToken({ sub: "000123.abc", email: "x@privaterelay.appleid.com", email_verified: "true", is_private_email: "true", nonce: nonceHash(raw) }), [appleJwk], "app.smartcode.ios", raw);
    expect(ok).toMatchObject({ subject: "000123.abc", email: "x@privaterelay.appleid.com", emailVerified: true, privateEmail: true });
    expect(() => appleIdentity(appleToken({ sub: "s", nonce: nonceHash(raw) }), [appleJwk], "other.bundle", raw)).toThrow(/audience/);
    expect(() => appleIdentity(appleToken({ sub: "s", nonce: nonceHash("other") }), [appleJwk], "app.smartcode.ios", raw)).toThrow(/nonce/);
    expect(() => appleIdentity(appleToken({ sub: "s", nonce: nonceHash(raw), exp: 1000 }), [appleJwk], "app.smartcode.ios", raw)).toThrow(/expired/);
    expect(() => appleIdentity(appleToken({ sub: "s", nonce: nonceHash(raw), iss: "https://evil.example" }), [appleJwk], "app.smartcode.ios", raw)).toThrow(/issuer/);
    const other = generateKeyPairSync("rsa", { modulusLength: 2048 });
    expect(() => appleIdentity(appleToken({ sub: "s", nonce: nonceHash(raw) }, "test-kid", other.privateKey), [appleJwk], "app.smartcode.ios", raw)).toThrow(/signature/);
    expect(() => appleIdentity(appleToken({ sub: "s", nonce: nonceHash(raw) }, "unknown"), [appleJwk], "app.smartcode.ios", raw)).toThrow(/signing key/);
  });
});

interface FakeUser { id: string; login: string; email: string | null; verified: boolean }

describe.skipIf(!DB)("connected accounts (Postgres)", () => {
  async function setup(opts: { env?: Record<string, string>; vault?: boolean } = {}) {
    const pool = new pg.Pool({ connectionString: DB! });
    await pool.query("DROP TABLE IF EXISTS pending_links, system_settings, server_actions, servers, system_secrets, link_tickets, user_identities, vault_secrets, login_challenges, recovery_codes, sync_docs, login_codes, oauth_states, email_tokens, sync_messages, sync_threads, sessions, users, schema_migrations CASCADE");
    await pool.query("DROP SEQUENCE IF EXISTS sync_version_seq");
    const accounts = new PgAccountStore(pool);
    await accounts.migrate();
    const store = new PgJobStore(DB!);
    await store.migrate();
    const mailer = new CaptureMailer();
    const cipher = VaultCipher.forTests();

    // Stand-ins for the providers' official endpoints (tests only).
    const fake = {
      github: { id: "77", login: "octo", email: "octo@example.org", verified: true } as FakeUser,
      discord: { id: "4242", login: "disco", email: "disco@example.org", verified: true } as FakeUser,
      googleClaims: {} as Record<string, unknown>,
      nonce: "",
      issued: new Map<string, { provider: string; scope: string }>(),
      calls: [] as string[],
      revoked: [] as string[],
      githubStatus: 200,
    };
    const fakeFetch = (async (url: string | URL, init?: RequestInit) => {
      const u = String(url);
      const auth = String((init?.headers as Record<string, string> | undefined)?.authorization ?? "");
      const bearer = auth.replace(/^Bearer /, "");
      fake.calls.push(`${init?.method ?? "GET"} ${u}`);
      const ok = (o: unknown) => new Response(JSON.stringify(o), { status: 200, headers: { "content-type": "application/json" } });
      if (u === "https://oauth2.googleapis.com/token") {
        const enc = (o: object) => Buffer.from(JSON.stringify(o)).toString("base64url");
        return ok({ id_token: `${enc({ alg: "RS256" })}.${enc({ iss: "https://accounts.google.com", aud: "g-client", exp: Math.floor(Date.now() / 1000) + 600,
          email_verified: true, nonce: fake.nonce, ...fake.googleClaims })}.sig` });
      }
      if (u === "https://github.com/login/oauth/access_token") {
        const body = new URLSearchParams(String(init?.body));
        expect(body.get("client_secret")).toBe("gh-secret-123456");
        const scope = body.get("code") === "repo-code" ? "read:user,user:email,repo,workflow" : "read:user,user:email";
        const token = `gho_${randomBytes(8).toString("hex")}`;
        fake.issued.set(token, { provider: "github", scope });
        return ok({ access_token: token, scope, token_type: "bearer" });
      }
      if (u.startsWith("https://api.github.com/")) {
        if (u.includes("/applications/")) { fake.revoked.push(`github ${JSON.parse(String(init?.body)).access_token}`); return new Response(null, { status: 204 }); }
        if (!fake.issued.has(bearer) || fake.githubStatus !== 200) return new Response("{}", { status: fake.githubStatus === 200 ? 401 : fake.githubStatus });
        if (u === "https://api.github.com/user") return ok({ id: Number(fake.github.id), login: fake.github.login, name: "Octo Cat", avatar_url: "https://avatars.example/octo.png" });
        if (u === "https://api.github.com/user/emails") return ok(fake.github.email ? [{ email: fake.github.email, primary: true, verified: fake.github.verified }] : []);
        if (u.startsWith("https://api.github.com/user/repos")) return ok([{ full_name: "octo/app", private: true, description: "Secret", default_branch: "main", updated_at: "2026-12-01T00:00:00Z", html_url: "https://github.com/octo/app", language: "Swift" }]);
        if (u.startsWith("https://api.github.com/repos/octo/app/contents/README.md")) return ok({ path: "README.md", size: 5, sha: "abc", encoding: "base64", content: Buffer.from("Hallo").toString("base64") });
        return new Response("{}", { status: 404 });
      }
      if (u === "https://discord.com/api/oauth2/token") {
        const body = new URLSearchParams(String(init?.body));
        expect(body.get("client_secret")).toBe("dc-secret-123456");
        const scope = body.get("code") === "guilds-code" ? "identify email guilds" : "identify email";
        const token = `dc_${randomBytes(8).toString("hex")}`;
        fake.issued.set(token, { provider: "discord", scope });
        return ok({ access_token: token, refresh_token: `dcr_${randomBytes(6).toString("hex")}`, expires_in: 604800, scope, token_type: "Bearer" });
      }
      if (u === "https://discord.com/api/oauth2/token/revoke") { fake.revoked.push(`discord ${new URLSearchParams(String(init?.body)).get("token")}`); return ok({}); }
      if (u === "https://discord.com/api/v10/users/@me") {
        if (!fake.issued.has(bearer)) return new Response("{}", { status: 401 });
        return ok({ id: fake.discord.id, username: fake.discord.login, global_name: "Disco", avatar: "abc", email: fake.discord.email, verified: fake.discord.verified });
      }
      if (u === "https://discord.com/api/v10/users/@me/guilds") return ok([{ id: "1", name: "Bot-Werkstatt", icon: null, owner: true }]);
      if (u === "https://appleid.apple.com/auth/keys") return ok({ keys: [appleJwk] });
      return new Response("not faked", { status: 500 });
    }) as typeof fetch;

    const app = await buildServer({
      config: { tokenHashes: [], RATE_LIMIT_PER_MINUTE: 10_000, SANDBOX_RUNTIME: "disabled", LLM_DAILY_BUDGET_USD: 0, NODE_ENV: "test",
        REGISTRATION: "open", PUBLIC_URL: "https://api.example.org",
        GOOGLE_CLIENT_ID: "g-client", GOOGLE_CLIENT_SECRET: "g-secret", GITHUB_CLIENT_ID: "gh-client", GITHUB_CLIENT_SECRET: "gh-secret-123456",
        APPLE_BUNDLE_ID: "app.smartcode.ios", ...(opts.env ?? {}) },
      store, queue: null, bus: null, accounts, mailer, fetch: fakeFetch, vault: opts.vault === false ? undefined : cipher,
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
    /** Runs the browser part: start (optionally with a link ticket) → provider → callback. Returns the app redirect. */
    const browser = async (provider: string, opts2: { ticketUrl?: string; code?: string; token?: string } = {}) => {
      const startUrl = opts2.ticketUrl ? new URL(opts2.ticketUrl).pathname + new URL(opts2.ticketUrl).search : `/auth/${provider}/start?client=app`;
      const start = await app.inject({ method: "GET", url: startUrl });
      if (start.statusCode !== 302) return { status: start.statusCode, location: "" };
      const at = new URL(start.headers.location as string);
      fake.nonce = at.searchParams.get("nonce") ?? "";
      const cb = await app.inject({ method: "GET", url: `/auth/${provider}/callback?code=${opts2.code ?? "abc"}&state=${at.searchParams.get("state")}` });
      let location = String(cb.headers.location ?? "");
      // Linking: the signed-in app confirms with the one-time code (like SyncService.linkProvider).
      const linkCode = location.includes("link_code=") ? new URL(location).searchParams.get("link_code") : null;
      if (linkCode) {
        const c = await app.inject({ method: "POST", url: "/v1/identities/link/confirm", headers: auth(opts2.token ?? lastTicketToken), payload: { code: linkCode } });
        location = `smartcode://auth/${provider}?${c.statusCode === 200 ? `linked=${provider}` : `error=${c.json().reason}`}`;
      }
      return { status: cb.statusCode, location, authorize: at };
    };
    const exchange = async (provider: string, location: string) => {
      const code = new URL(location).searchParams.get("code");
      const r = await app.inject({ method: "POST", url: `/v1/auth/${provider}/exchange`, payload: { code, deviceName: "iPhone" } });
      return r;
    };
    let lastTicketToken = "";
    const ticket = async (token: string, provider: string, intent = "link") => {
      lastTicketToken = token;
      const r = await app.inject({ method: "POST", url: `/v1/identities/${provider}/ticket`, headers: auth(token), payload: { intent } });
      expect(r.statusCode).toBe(200);
      return r.json().url as string;
    };
    const identities = async (token: string) => (await app.inject({ method: "GET", url: "/v1/identities", headers: auth(token) })).json();
    const close = async () => { await app.close(); await store.close(); await pool.end(); };
    return { app, pool, accounts, cipher, fake, auth, signUp, browser, exchange, ticket, identities, close };
  }

  it("signs up with GitHub, signs in again into the same account, and asks only for sign-in scopes", async () => {
    const t = await setup();
    try {
      const status = (await t.app.inject({ method: "GET", url: "/v1/auth/status" })).json();
      expect(status.providers).toMatchObject({ apple: true, google: true, github: true, discord: false });
      const first = await t.browser("github");
      expect(first.authorize!.origin + first.authorize!.pathname).toBe("https://github.com/login/oauth/authorize");
      expect(first.authorize!.searchParams.get("scope")).toBe("read:user user:email");
      expect(first.authorize!.searchParams.get("code_challenge_method")).toBe("S256");
      expect(first.authorize!.searchParams.get("redirect_uri")).toBe("https://api.example.org/auth/github/callback");
      expect(first.location.startsWith("smartcode://auth/github?code=")).toBe(true);
      const s1 = await t.exchange("github", first.location);
      expect(s1.statusCode).toBe(200);
      expect(s1.json().user).toMatchObject({ email: "octo@example.org", username: "octo", emailVerified: true });
      const again = await t.exchange("github", (await t.browser("github")).location);
      expect(again.json().user.id).toBe(s1.json().user.id);
      // The one-time code works once only.
      expect((await t.exchange("github", first.location)).statusCode).toBe(401);
      const list = await t.identities(s1.json().token);
      const gh = list.providers.find((p: { id: string }) => p.id === "github");
      expect(gh.account).toMatchObject({ username: "octo", email: "octo@example.org", avatarUrl: "https://avatars.example/octo.png", permissions: { repositories: false } });
      expect(gh.account.lastLoginAt).toBeTruthy();
      expect(list.password.set).toBe(false);
      expect(list.methods).toBe(1);
      // The provider token is stored sealed only.
      const { rows } = await t.pool.query("SELECT access_token FROM user_identities WHERE provider = 'github'");
      expect(rows[0].access_token.startsWith("vault1.")).toBe(true);
      expect(rows[0].access_token).not.toContain("gho_");
      // State is single-use and bound to the provider.
      const start = await t.app.inject({ method: "GET", url: "/auth/github/start?client=app" });
      const state = new URL(start.headers.location as string).searchParams.get("state");
      expect((await t.app.inject({ method: "GET", url: `/auth/google/callback?code=x&state=${state}` })).statusCode).toBe(400);
      expect((await t.app.inject({ method: "GET", url: `/auth/github/callback?code=x&state=${state}` })).statusCode).toBe(400);
    } finally { await t.close(); }
  });

  it("never links by matching e-mail: an existing account must link the provider while signed in", async () => {
    const t = await setup();
    try {
      const anna = await t.signUp("octo@example.org", "anna");
      // GitHub reports the same verified address – no automatic link, no new account.
      const r = await t.browser("github");
      expect(r.location).toBe("smartcode://auth/github?error=account_exists");
      expect((await t.pool.query("SELECT count(*)::int AS n FROM user_identities")).rows[0].n).toBe(0);
      // Signed in, with a one-time link ticket, the same GitHub account is linked.
      const url = await t.ticket(anna.token, "github");
      expect(url).toMatch(/^https:\/\/api\.example\.org\/auth\/github\/start\?client=app&ticket=/);
      const linked = await t.browser("github", { ticketUrl: url });
      expect(linked.location).toBe("smartcode://auth/github?linked=github");
      // The ticket cannot be used twice.
      expect((await t.browser("github", { ticketUrl: url })).status).toBe(400);
      // Now GitHub signs in to Anna's account – with all her data.
      const s = await t.exchange("github", (await t.browser("github")).location);
      expect(s.json().user.id).toBe(anna.id);
      const list = await t.identities(anna.token);
      expect(list.password.set).toBe(true);
      expect(list.methods).toBe(2);
      // A ticket for one provider does not start another.
      const ghTicket = await t.ticket(anna.token, "github");
      expect((await t.app.inject({ method: "GET", url: `/auth/google/start?client=app&ticket=${new URL(ghTicket).searchParams.get("ticket")}` })).statusCode).toBe(400);
      // Without a session there is no ticket.
      expect((await t.app.inject({ method: "POST", url: "/v1/identities/github/ticket", payload: {} })).statusCode).toBe(401);
    } finally { await t.close(); }
  });

  it("refuses to link an identity that belongs to another account and a second account of the same provider", async () => {
    const t = await setup();
    try {
      const anna = await t.signUp("anna@example.org", "anna");
      const ben = await t.signUp("ben@example.org", "ben");
      expect((await t.browser("github", { ticketUrl: await t.ticket(anna.token, "github") })).location).toBe("smartcode://auth/github?linked=github");
      expect((await t.browser("github", { ticketUrl: await t.ticket(ben.token, "github") })).location).toBe("smartcode://auth/github?error=identity_in_use");
      t.fake.github = { id: "78", login: "other", email: "other@example.org", verified: true };
      expect((await t.browser("github", { ticketUrl: await t.ticket(anna.token, "github") })).location).toBe("smartcode://auth/github?error=other_account");
      const ids = (await t.pool.query("SELECT user_id, subject FROM user_identities")).rows;
      expect(ids).toEqual([{ user_id: anna.id, subject: "77" }]);
    } finally { await t.close(); }
  });

  it("keeps at least one sign-in method, unlinks without deleting the account, and revokes at the provider", async () => {
    const t = await setup({ env: { DISCORD_CLIENT_ID: "dc-client", DISCORD_CLIENT_SECRET: "dc-secret-123456" } });
    try {
      // Account created with Google only (no password).
      t.fake.googleClaims = { sub: "g-1", email: "gina@gmail.com", given_name: "Gina" };
      const s = await t.exchange("google", (await t.browser("google")).location);
      const token = s.json().token as string;
      const del = await t.app.inject({ method: "DELETE", url: "/v1/identities/google", headers: t.auth(token) });
      expect(del.statusCode).toBe(409);
      expect(del.json().reason).toBe("last_method");
      // Link Discord, then Google can go.
      t.fake.discord = { id: "4242", login: "gina", email: "gina@gmail.com", verified: true };
      const discordStart = await t.browser("discord", { ticketUrl: await t.ticket(token, "discord") });
      expect(discordStart.authorize!.searchParams.get("scope")).toBe("identify email");
      expect(discordStart.location).toBe("smartcode://auth/discord?linked=discord");
      expect((await t.app.inject({ method: "DELETE", url: "/v1/identities/google", headers: t.auth(token) })).statusCode).toBe(200);
      // Discord is the last one now.
      expect((await t.app.inject({ method: "DELETE", url: "/v1/identities/discord", headers: t.auth(token) })).statusCode).toBe(409);
      // The account and its session are untouched; Discord still signs in.
      expect((await t.app.inject({ method: "GET", url: "/v1/me", headers: t.auth(token) })).statusCode).toBe(200);
      const viaDiscord = await t.exchange("discord", (await t.browser("discord")).location);
      expect(viaDiscord.json().user.id).toBe(s.json().user.id);
      // Preferred method: only linked ones.
      expect((await t.app.inject({ method: "PUT", url: "/v1/identities/preferred", headers: t.auth(token), payload: { method: "google" } })).statusCode).toBe(400);
      expect((await t.app.inject({ method: "PUT", url: "/v1/identities/preferred", headers: t.auth(token), payload: { method: "discord" } })).statusCode).toBe(200);
      expect((await t.identities(token)).preferred).toBe("discord");
      // Re-link Google and remove Discord: SmartCode's authorisation is withdrawn at Discord.
      t.fake.googleClaims = { sub: "g-1", email: "gina@gmail.com" };
      expect((await t.browser("google", { ticketUrl: await t.ticket(token, "google") })).location).toBe("smartcode://auth/google?linked=google");
      expect((await t.app.inject({ method: "DELETE", url: "/v1/identities/discord", headers: t.auth(token) })).statusCode).toBe(200);
      expect(t.fake.revoked.some((r) => r.startsWith("discord dcr_"))).toBe(true);
      expect((await t.identities(token)).preferred).toBeNull();
    } finally { await t.close(); }
  });

  it("asks for repository access separately and reads repositories with it", async () => {
    const t = await setup();
    try {
      const anna = await t.signUp("anna@example.org", "anna");
      await t.browser("github", { ticketUrl: await t.ticket(anna.token, "github") });
      const before = await t.app.inject({ method: "GET", url: "/v1/github/repos", headers: t.auth(anna.token) });
      expect(before.statusCode).toBe(409);
      expect(before.json().reason).toBe("scope");
      const upgrade = await t.browser("github", { ticketUrl: await t.ticket(anna.token, "github", "repo"), code: "repo-code" });
      expect(upgrade.authorize!.searchParams.get("scope")).toBe("read:user user:email repo workflow");
      expect(upgrade.location).toBe("smartcode://auth/github?linked=github");
      const repos = await t.app.inject({ method: "GET", url: "/v1/github/repos", headers: t.auth(anna.token) });
      expect(repos.statusCode).toBe(200);
      expect(repos.json().repos[0]).toMatchObject({ fullName: "octo/app", private: true, defaultBranch: "main" });
      const file = await t.app.inject({ method: "GET", url: "/v1/github/repos/octo/app/contents?path=README.md", headers: t.auth(anna.token) });
      expect(file.json()).toMatchObject({ kind: "file", text: "Hallo" });
      expect((await t.app.inject({ method: "GET", url: "/v1/github/repos/octo/app/contents?path=../x", headers: t.auth(anna.token) })).statusCode).toBe(400);
      expect((await t.identities(anna.token)).providers.find((p: { id: string }) => p.id === "github").account.permissions.repositories).toBe(true);
      // Connection check: fine, then the token is withdrawn at GitHub → re-authentication needed.
      expect((await t.app.inject({ method: "POST", url: "/v1/identities/github/check", headers: t.auth(anna.token) })).json().status).toBe("ok");
      t.fake.issued.clear();
      const check = await t.app.inject({ method: "POST", url: "/v1/identities/github/check", headers: t.auth(anna.token) });
      expect(check.json()).toMatchObject({ status: "reauth", account: { needsReauth: true } });
      // Unlinking revokes the grant (password remains as sign-in method).
      expect((await t.app.inject({ method: "DELETE", url: "/v1/identities/github", headers: t.auth(anna.token) })).statusCode).toBe(200);
      expect(t.fake.revoked.some((r) => r.startsWith("github gho_"))).toBe(true);
    } finally { await t.close(); }
  });

  it("signs in with Apple natively, keeps private relay addresses, and links Apple to an account", async () => {
    const t = await setup();
    try {
      const raw = "nonce-for-this-sign-in-123";
      const token = appleToken({ sub: "001.apple", email: "abc@privaterelay.appleid.com", email_verified: true, is_private_email: true, nonce: nonceHash(raw) });
      const r = await t.app.inject({ method: "POST", url: "/v1/auth/apple", payload: { identityToken: token, nonce: raw, fullName: "Toni B", deviceName: "iPhone" } });
      expect(r.statusCode).toBe(200);
      expect(r.json().user).toMatchObject({ email: "abc@privaterelay.appleid.com", emailVerified: true });
      const list = await t.identities(r.json().token);
      expect(list.providers.find((p: { id: string }) => p.id === "apple").account).toMatchObject({ privateRelay: true, displayName: "Toni B" });
      // Same Apple account again, no name this time → same SmartCode account, name kept.
      const raw2 = "second-nonce-abcdefghijkl";
      const again = await t.app.inject({ method: "POST", url: "/v1/auth/apple", payload: { identityToken: appleToken({ sub: "001.apple", nonce: nonceHash(raw2) }), nonce: raw2 } });
      expect(again.json().user.id).toBe(r.json().user.id);
      // Replayed token with another nonce is rejected.
      expect((await t.app.inject({ method: "POST", url: "/v1/auth/apple", payload: { identityToken: token, nonce: "different-nonce-xyz-123" } })).statusCode).toBe(401);
      // Link Apple to an existing password account.
      const ben = await t.signUp("ben@example.org", "ben");
      const raw3 = "link-nonce-abcdefghijklmnop";
      const link = await t.app.inject({ method: "POST", url: "/v1/identities/apple/link", headers: t.auth(ben.token),
        payload: { identityToken: appleToken({ sub: "002.apple", email: "ben@example.org", email_verified: true, nonce: nonceHash(raw3) }), nonce: raw3 } });
      expect(link.statusCode).toBe(200);
      const raw4 = "login-nonce-abcdefghijklmn";
      const viaApple = await t.app.inject({ method: "POST", url: "/v1/auth/apple", payload: { identityToken: appleToken({ sub: "002.apple", nonce: nonceHash(raw4) }), nonce: raw4 } });
      expect(viaApple.json().user.id).toBe(ben.id);
    } finally { await t.close(); }
  });

  it("lets only the instance owner set provider credentials in the app, sealed and masked", async () => {
    const t = await setup();
    try {
      const owner = await t.signUp("owner@example.org", "owner");
      const other = await t.signUp("other@example.org", "other");
      await t.pool.query("UPDATE users SET role = 'owner' WHERE id = $1", [owner.id]);
      await t.pool.query("UPDATE sessions SET elevated_until = now() + interval '1 hour'"); // second factor: see security.test.ts
      const put = (token: string, provider: string, payload: object) =>
        t.app.inject({ method: "PUT", url: `/v1/admin/auth-providers/${provider}`, headers: t.auth(token), payload });
      expect((await put(other.token, "discord", { clientId: "1234567890", clientSecret: "dc-secret-123456" })).statusCode).toBe(403);
      expect((await t.app.inject({ method: "GET", url: "/v1/admin/auth-providers", headers: t.auth(other.token) })).statusCode).toBe(403);
      expect((await put(owner.token, "discord", { clientId: "1234567890" })).statusCode).toBe(400);
      expect((await put(owner.token, "discord", { clientId: "dc-client", clientSecret: "dc-secret-123456" })).statusCode).toBe(200);
      const list = await t.app.inject({ method: "GET", url: "/v1/admin/auth-providers", headers: t.auth(owner.token) });
      expect(list.body).not.toContain("dc-secret-123456");
      expect(list.body).not.toContain("gh-secret-123456");
      const discord = list.json().providers.find((p: { id: string }) => p.id === "discord");
      expect(discord).toMatchObject({ configured: true, source: "app", clientId: "dc-client", secret: "dc-…3456", redirectUri: "https://api.example.org/auth/discord/callback" });
      expect(list.json().providers.find((p: { id: string }) => p.id === "github")).toMatchObject({ source: "env" });
      const { rows } = await t.pool.query("SELECT sealed FROM system_secrets WHERE name = 'oauth.discord.client_secret'");
      expect(rows[0].sealed.startsWith("vault1.")).toBe(true);
      // Immediately usable: Discord sign-in works with the credentials from the app.
      expect((await t.app.inject({ method: "GET", url: "/v1/auth/status" })).json().providers.discord).toBe(true);
      const s = await t.exchange("discord", (await t.browser("discord")).location);
      expect(s.statusCode).toBe(200);
      // Key rotation reseals provider credentials and provider tokens too.
      t.cipher.rotate();
      expect(await resealVault(t.accounts, t.cipher)).toBeGreaterThanOrEqual(3);
      const after = (await t.pool.query("SELECT sealed FROM system_secrets WHERE name = 'oauth.discord.client_secret'")).rows[0].sealed as string;
      expect(VaultCipher.keyIdOf(after)).toBe(t.cipher.currentKeyId);
      expect((await t.app.inject({ method: "DELETE", url: "/v1/admin/auth-providers/discord", headers: t.auth(owner.token) })).statusCode).toBe(200);
      // The role moves (console recovery): the old owner is out at once.
      await t.pool.query("UPDATE users SET role = CASE WHEN id = $1 THEN 'owner' END", [other.id]);
      expect((await t.app.inject({ method: "GET", url: "/v1/admin/auth-providers", headers: t.auth(other.token) })).statusCode).toBe(200);
      expect((await t.app.inject({ method: "GET", url: "/v1/admin/auth-providers", headers: t.auth(owner.token) })).statusCode).toBe(403);
    } finally { await t.close(); }
  });

  it("carries existing Google sign-ins over to connected accounts (migration)", async () => {
    const t = await setup();
    try {
      const old = await t.signUp("old@gmail.com", "olduser");
      await t.pool.query("UPDATE users SET google_sub = 'g-old' WHERE id = $1", [old.id]);
      await t.pool.query(MIGRATIONS.find((m) => m.includes("INSERT INTO user_identities"))!);
      t.fake.googleClaims = { sub: "g-old", email: "old@gmail.com" };
      const s = await t.exchange("google", (await t.browser("google")).location);
      expect(s.json().user.id).toBe(old.id);
      expect((await t.identities(old.token)).methods).toBe(2);
    } finally { await t.close(); }
  });

  it("does not offer a provider that is not configured", async () => {
    const t = await setup();
    try {
      expect((await t.app.inject({ method: "GET", url: "/auth/discord/start?client=app" })).statusCode).toBe(404);
      const anna = await t.signUp("anna@example.org", "anna");
      expect((await t.app.inject({ method: "POST", url: "/v1/identities/discord/ticket", headers: t.auth(anna.token), payload: {} })).statusCode).toBe(404);
      // A GitHub account without a confirmed e-mail cannot create an account.
      t.fake.github = { id: "90", login: "nomail", email: null, verified: false };
      expect((await t.browser("github")).location).toBe("smartcode://auth/github?error=email_required");
    } finally { await t.close(); }
  });
});
