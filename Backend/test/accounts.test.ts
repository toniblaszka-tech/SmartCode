import { describe, expect, it } from "vitest";
import { randomUUID } from "node:crypto";
import pg from "pg";
import { hashPassword, verifyPassword, PgAccountStore, createRefreshToken, createSessionToken, MIGRATIONS } from "../src/accounts.js";
import { createHash } from "node:crypto";
import { passwordProblem } from "../src/accountRoutes.js";
import { CaptureMailer } from "../src/mailer.js";
import { PgJobStore } from "../src/store.js";
import { buildServer } from "../src/server.js";
import { sha256Hex } from "../src/security.js";
import { hotp, totpCounter, base32Decode } from "../src/totp.js";
import { UserFolders, safeRelative } from "../src/userFolders.js";
import { mkdtemp, readFile, readdir, rm } from "node:fs/promises";
import { existsSync } from "node:fs";
import os from "node:os";
import path from "node:path";

describe("password hashing and rules", () => {
  it("verifies the right password only", async () => {
    const h = await hashPassword("correct horse battery");
    expect(h.startsWith("scrypt$")).toBe(true);
    expect(await verifyPassword("correct horse battery", h)).toBe(true);
    expect(await verifyPassword("wrong password!!", h)).toBe(false);
  });
  it("rejects weak passwords with understandable reasons", () => {
    expect(passwordProblem("short1")).toMatch(/10 Zeichen/);
    expect(passwordProblem("aaaaaaaaaaaa")).toMatch(/einem Zeichen/);
    expect(passwordProblem("1234567890123")).toMatch(/erraten/);
    expect(passwordProblem("abcdefghijkl")).toMatch(/Zeichenarten/);
    expect(passwordProblem("toni2026secure", ["toni"])).toMatch(/Benutzernamen/);
    expect(passwordProblem("Kaffee-Mond-42")).toBeNull();
    expect(passwordProblem("a very long passphrase only letters")).toBeNull();
  });
});

const DB = process.env.TEST_DATABASE_URL;
const PW = "Sicher-Passwort-7";

describe.skipIf(!DB)("accounts, verification, reset, sessions, sync (Postgres)", () => {
  async function setup(opts: { registration?: "open" | "first-user-only"; mail?: boolean; googleClaims?: () => Record<string, unknown>; folders?: string } = {}) {
    const pool = new pg.Pool({ connectionString: DB! });
    await pool.query("DROP TABLE IF EXISTS system_settings, server_actions, servers, system_secrets, link_tickets, user_identities, vault_secrets, login_challenges, recovery_codes, sync_docs, login_codes, oauth_states, email_tokens, sync_messages, sync_threads, sessions, users, schema_migrations CASCADE");
    await pool.query("DROP SEQUENCE IF EXISTS sync_version_seq");
    const accounts = new PgAccountStore(pool);
    await accounts.migrate();
    await accounts.migrate(); // idempotent
    // Stand-in for Google's token endpoint (tests only): returns an ID token with the given claims.
    const googleRequests: string[] = [];
    const nonceBox = { v: "" };
    const fakeFetch = (async (url: string | URL, init?: RequestInit) => {
      googleRequests.push(`${String(url)} ${String(init?.body ?? "")}`);
      const enc = (o: object) => Buffer.from(JSON.stringify(o)).toString("base64url");
      const claims = { iss: "https://accounts.google.com", aud: "test-client.apps.googleusercontent.com",
        exp: Math.floor(Date.now() / 1000) + 600, email_verified: true, nonce: nonceBox.v, ...(opts.googleClaims?.() ?? {}) };
      return new Response(JSON.stringify({ id_token: `${enc({ alg: "RS256" })}.${enc(claims)}.sig` }), { status: 200 });
    }) as typeof fetch;
    const store = new PgJobStore(DB!);
    await store.migrate();
    const mailer = opts.mail === false ? null : new CaptureMailer();
    const userFolders = opts.folders ? new UserFolders(opts.folders, accounts, 5) : null;
    const app = await buildServer({
      config: { tokenHashes: [], RATE_LIMIT_PER_MINUTE: 10_000, SANDBOX_RUNTIME: "disabled", LLM_DAILY_BUDGET_USD: 0, NODE_ENV: "test",
        REGISTRATION: opts.registration ?? "open", PUBLIC_URL: "https://api.example.org",
        ...(opts.googleClaims ? { GOOGLE_CLIENT_ID: "test-client.apps.googleusercontent.com", GOOGLE_CLIENT_SECRET: "test-secret" } : {}) },
      store, queue: null, bus: null, accounts, mailer, fetch: fakeFetch, userFolders,
    });
    const close = async () => { await app.close(); await store.close(); await pool.end(); };
    const auth = (t: string) => ({ authorization: `Bearer ${t}` });
    const lastMail = (kind: string, to?: string) => [...(mailer?.sent ?? [])].reverse().find((m) => m.kind === kind && (!to || m.to === to));
    const codeOf = (kind: string, to?: string) => lastMail(kind, to)?.text.match(/\n(\d{6})\n/)?.[1] ?? "";
    const linkOf = (kind: string, to?: string) => lastMail(kind, to)?.text.match(/\?t=([A-Za-z0-9_-]+)/)?.[1] ?? "";
    const register = async (email: string, username: string, deviceName = "iPhone") => {
      const r = await app.inject({ method: "POST", url: "/v1/auth/register", payload: { email, username, password: PW, acceptTerms: true, deviceName } });
      expect(r.statusCode).toBe(201);
      return r.json() as { token: string; refreshToken: string; user: { id: string; emailVerified: boolean }; verificationRequired: boolean; mailSent: boolean };
    };
    const verify = async (token: string, email: string) => {
      const r = await app.inject({ method: "POST", url: "/v1/auth/verify", headers: auth(token), payload: { code: codeOf("verify", email) } });
      expect(r.statusCode).toBe(200);
    };
    return { app, close, pool, accounts, mailer, auth, lastMail, codeOf, linkOf, register, verify, googleRequests, userFolders, nonceBox };
  }

  const now = () => new Date().toISOString();

  it("registers with validation, verifies by code, and keeps unverified accounts out of sync", async () => {
    const t = await setup();
    const bad = (payload: object) => t.app.inject({ method: "POST", url: "/v1/auth/register", payload });
    expect((await bad({ email: "a@example.com", username: "anna", password: PW })).statusCode).toBe(400);          // no consent
    expect((await bad({ email: "a@example.com", username: "anna", password: "kurz", acceptTerms: true })).json().field).toBe("password");
    expect((await bad({ email: "kein-mail", username: "anna", password: PW, acceptTerms: true })).statusCode).toBe(400);
    expect((await bad({ email: "a@example.com", username: "a b", password: PW, acceptTerms: true })).statusCode).toBe(400);

    const reg = await t.register("Toni@Example.com", "Toni");
    expect(reg.verificationRequired).toBe(true);
    expect(reg.mailSent).toBe(true);
    expect(reg.refreshToken.startsWith("scr_")).toBe(true);
    const mail = t.lastMail("verify", "toni@example.com")!;
    expect(mail.subject).toMatch(/^\d{6} ist dein SmartCode-Bestätigungscode$/);
    expect(mail.html).toContain("https://api.example.org/auth/verify?t=");

    expect((await bad({ email: "toni@example.com", username: "other", password: PW, acceptTerms: true })).statusCode).toBe(409);
    expect((await bad({ email: "x@example.com", username: "TONI", password: PW, acceptTerms: true })).json().field).toBe("username");

    // Unverified: no sync, no job API
    expect((await t.app.inject({ method: "GET", url: "/v1/sync/changes?since=0", headers: t.auth(reg.token) })).json().reason).toBe("unverified");
    // Resend is rate limited (cooldown)
    expect((await t.app.inject({ method: "POST", url: "/v1/auth/verify/resend", headers: t.auth(reg.token) })).statusCode).toBe(429);
    // Wrong code counts, right code verifies
    expect((await t.app.inject({ method: "POST", url: "/v1/auth/verify", headers: t.auth(reg.token), payload: { code: "000000" } })).statusCode).toBe(400);
    await t.verify(reg.token, "toni@example.com");
    expect(t.lastMail("welcome", "toni@example.com")).toBeTruthy();
    const me = (await t.app.inject({ method: "GET", url: "/v1/me", headers: t.auth(reg.token) })).json();
    expect(me).toMatchObject({ email: "toni@example.com", username: "Toni", emailVerified: true });
    expect(me.stats).toMatchObject({ threads: 0, messages: 0 });
    expect((await t.app.inject({ method: "GET", url: "/v1/sync/changes?since=0", headers: t.auth(reg.token) })).statusCode).toBe(200);
    await t.close();
  });

  it("verifies through the e-mail link only after the button press (link scanners do not use it up)", async () => {
    const t = await setup();
    const reg = await t.register("link@example.com", "linker");
    const token = t.linkOf("verify", "link@example.com");
    // The page speaks the language of the account, whatever the browser prefers.
    expect(t.lastMail("verify", "link@example.com")!.text).toContain(`${token}&l=de`);
    const english = await t.app.inject({ method: "GET", url: `/auth/verify?t=${token}&l=en`, headers: { "accept-language": "de" } });
    expect(english.body).toContain("Confirm e-mail address");
    expect(english.body).toContain('name="l" value="en"');
    const page = await t.app.inject({ method: "GET", url: `/auth/verify?t=${token}&l=de` });
    expect(page.statusCode).toBe(200);
    expect(page.body).toContain('<form method="post" action="/auth/verify">');
    expect((await t.app.inject({ method: "GET", url: "/v1/me", headers: t.auth(reg.token) })).json().emailVerified).toBe(false);
    const done = await t.app.inject({ method: "POST", url: "/auth/verify", headers: { "content-type": "application/x-www-form-urlencoded" }, payload: `t=${token}&l=de` });
    expect(done.statusCode).toBe(200);
    expect(done.body).toContain("E-Mail bestätigt");
    expect((await t.app.inject({ method: "GET", url: "/v1/me", headers: t.auth(reg.token) })).json().emailVerified).toBe(true);
    // Used once
    expect((await t.app.inject({ method: "POST", url: "/auth/verify", headers: { "content-type": "application/x-www-form-urlencoded" }, payload: `t=${token}` })).statusCode).toBe(400);
    await t.close();
  });

  it("locks an account after repeated wrong passwords and tells the user how to recover", async () => {
    const t = await setup();
    await t.register("lock@example.com", "locky");
    for (let i = 0; i < 10; i++) {
      const r = await t.app.inject({ method: "POST", url: "/v1/auth/login", payload: { email: "lock@example.com", password: "Falsch-Passwort-1" } });
      expect(r.statusCode).toBe(401);
      expect(r.json()).toMatchObject({ error: "Die E-Mail-Adresse oder das Passwort ist falsch.", canReset: true });
    }
    const locked = await t.app.inject({ method: "POST", url: "/v1/auth/login", payload: { email: "lock@example.com", password: PW } });
    expect(locked.statusCode).toBe(429);
    // Unknown e-mail gives the same message as a wrong password
    const unknown = await t.app.inject({ method: "POST", url: "/v1/auth/login", payload: { email: "nobody@example.com", password: PW } });
    expect(unknown.statusCode).toBe(401);
    expect(unknown.json().error).toBe("Die E-Mail-Adresse oder das Passwort ist falsch.");
    await t.close();
  });

  it("rotates refresh tokens and revokes the session when an old refresh token is replayed", async () => {
    const t = await setup();
    const reg = await t.register("rot@example.com", "rotator");
    const r1 = await t.app.inject({ method: "POST", url: "/v1/auth/refresh", payload: { refreshToken: reg.refreshToken } });
    expect(r1.statusCode).toBe(200);
    const s1 = r1.json();
    expect(s1.refreshToken).not.toBe(reg.refreshToken);
    // The old access token is replaced
    expect((await t.app.inject({ method: "GET", url: "/v1/me", headers: t.auth(reg.token) })).statusCode).toBe(401);
    expect((await t.app.inject({ method: "GET", url: "/v1/me", headers: t.auth(s1.token) })).statusCode).toBe(200);
    // Parallel refresh with the just-rotated token: "race", the session survives
    expect((await t.app.inject({ method: "POST", url: "/v1/auth/refresh", payload: { refreshToken: reg.refreshToken } })).statusCode).toBe(409);
    expect((await t.app.inject({ method: "GET", url: "/v1/me", headers: t.auth(s1.token) })).statusCode).toBe(200);
    // Replay after the grace period: whole session revoked
    const next = { accessHash: createSessionToken().hash, accessExpires: new Date(Date.now() + 60_000), refreshHash: createRefreshToken().hash, refreshExpires: new Date(Date.now() + 86_400_000) };
    expect((await t.accounts.rotateRefresh(sha256Hex(reg.refreshToken), next, 0)).kind).toBe("reuse");
    expect((await t.app.inject({ method: "GET", url: "/v1/me", headers: t.auth(s1.token) })).statusCode).toBe(401);
    expect((await t.app.inject({ method: "POST", url: "/v1/auth/refresh", payload: { refreshToken: s1.refreshToken } })).statusCode).toBe(401);
    await t.close();
  });

  it("repeats a rotation whose answer was lost, but never lets two holders of a token live side by side", async () => {
    const t = await setup();
    const refresh = (refreshToken: string) => t.app.inject({ method: "POST", url: "/v1/auth/refresh", payload: { refreshToken } });
    const me = async (token: string) => (await t.app.inject({ method: "GET", url: "/v1/me", headers: t.auth(token) })).statusCode;
    const later = (id: string) => t.pool.query("UPDATE sessions SET rotated_at = now() - interval '1 minute' WHERE user_id = $1", [id]);

    // The app sent R0, the server answered with R1, but the answer never arrived (tunnel, change from Wi-Fi to mobile data).
    const reg = await t.register("lost@example.com", "lost");
    const lost = (await refresh(reg.refreshToken)).json();
    expect((await refresh(reg.refreshToken)).statusCode).toBe(409);           // within the grace time: try again later
    await later(reg.user.id);
    const again = await refresh(reg.refreshToken);
    expect(again.statusCode).toBe(200);                                       // still signed in
    expect(await me(again.json().token)).toBe(200);
    expect(await me(lost.token)).toBe(401);                                   // the lost tokens are dead
    // Somebody who has the lost tokens after all ends the session for everybody.
    expect((await refresh(lost.refreshToken)).json().reason).toBe("reuse");
    expect(await me(again.json().token)).toBe(401);

    // The new tokens were used: the old one is a replay, not a lost answer.
    const b = await t.register("theft@example.com", "theft");
    const used = (await refresh(b.refreshToken)).json();
    expect(await me(used.token)).toBe(200);
    await later(b.user.id);
    expect((await refresh(b.refreshToken)).json().reason).toBe("reuse");
    expect(await me(used.token)).toBe(401);

    // A thief repeats the rotation before the owner uses the tokens: the owner's next refresh reveals it – also after more rotations.
    const c = await t.register("chain@example.com", "chain");
    const owner = (await refresh(c.refreshToken)).json();
    await later(c.user.id);
    const thief = (await refresh(c.refreshToken)).json();
    const thief2 = (await refresh(thief.refreshToken)).json();
    expect(await me(thief2.token)).toBe(200);
    expect((await refresh(owner.refreshToken)).json().reason).toBe("reuse");
    expect(await me(thief2.token)).toBe(401);
    await t.close();
  });

  it("resets a forgotten password by code or link, without revealing which e-mails exist", async () => {
    const t = await setup();
    const reg = await t.register("reset@example.com", "resetter");
    await t.verify(reg.token, "reset@example.com");
    const before = t.mailer!.sent.length;
    const unknown = await t.app.inject({ method: "POST", url: "/v1/auth/password/forgot", payload: { email: "ghost@example.com" } });
    const known = await t.app.inject({ method: "POST", url: "/v1/auth/password/forgot", payload: { email: "reset@example.com" } });
    expect(unknown.statusCode).toBe(202);
    expect(known.statusCode).toBe(202);
    expect(unknown.json()).toEqual(known.json());
    expect(t.mailer!.sent.length).toBe(before + 1);
    // No e-mail just because of wrong passwords
    await t.app.inject({ method: "POST", url: "/v1/auth/login", payload: { email: "reset@example.com", password: "Falsch-Passwort-1" } });
    expect(t.mailer!.sent.length).toBe(before + 1);

    const code = t.codeOf("reset", "reset@example.com");
    expect((await t.app.inject({ method: "POST", url: "/v1/auth/password/reset", payload: { email: "reset@example.com", code: "111111", password: "Neues-Passwort-9" } })).statusCode).toBe(400);
    expect((await t.app.inject({ method: "POST", url: "/v1/auth/password/reset", payload: { email: "reset@example.com", code, password: "Neues-Passwort-9" } })).statusCode).toBe(200);
    // Code is single-use, old password invalid, all sessions revoked, confirmation mail sent
    expect((await t.app.inject({ method: "POST", url: "/v1/auth/password/reset", payload: { email: "reset@example.com", code, password: "Anderes-Passwort-9" } })).statusCode).toBe(400);
    expect((await t.app.inject({ method: "POST", url: "/v1/auth/login", payload: { email: "reset@example.com", password: PW } })).statusCode).toBe(401);
    expect((await t.app.inject({ method: "GET", url: "/v1/me", headers: t.auth(reg.token) })).statusCode).toBe(401);
    expect(t.lastMail("password-changed", "reset@example.com")).toBeTruthy();
    const login = await t.app.inject({ method: "POST", url: "/v1/auth/login", payload: { email: "reset@example.com", password: "Neues-Passwort-9" } });
    expect(login.statusCode).toBe(200);

    // Link flow through the web page (e.g. opened on a PC)
    await t.pool.query("UPDATE email_tokens SET created_at = now() - interval '2 minutes'"); // past the resend cooldown
    await t.app.inject({ method: "POST", url: "/v1/auth/password/forgot", payload: { email: "reset@example.com" } });
    const link = t.linkOf("reset", "reset@example.com");
    expect((await t.app.inject({ method: "GET", url: `/auth/reset?t=${link}` })).body).toContain('name="password"');
    const form = (pw: string, confirm: string) => t.app.inject({ method: "POST", url: "/auth/reset",
      headers: { "content-type": "application/x-www-form-urlencoded" }, payload: new URLSearchParams({ t: link, l: "de", password: pw, confirm }).toString() });
    expect((await form("Web-Passwort-77", "Anders-77-xyz")).body).toContain("stimmen nicht überein");
    const ok = await form("Web-Passwort-77", "Web-Passwort-77");
    expect(ok.statusCode).toBe(200);
    expect(ok.body).toContain("Passwort geändert");
    expect((await t.app.inject({ method: "POST", url: "/v1/auth/login", payload: { email: "reset@example.com", password: "Web-Passwort-77" } })).statusCode).toBe(200);
    await t.close();
  });

  it("manages the profile: username, avatar, password, e-mail, devices, export and deletion", async () => {
    const t = await setup();
    const reg = await t.register("me@example.com", "meuser", "iPhone");
    await t.verify(reg.token, "me@example.com");
    const h = t.auth(reg.token);

    expect((await t.app.inject({ method: "PATCH", url: "/v1/me", headers: h, payload: { username: "Toni_B" } })).json().username).toBe("Toni_B");

    const png = Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), Buffer.alloc(64, 1)]);
    const put = await t.app.inject({ method: "PUT", url: "/v1/me/avatar", headers: { ...h, "content-type": "image/png" }, payload: png });
    expect(put.statusCode).toBe(200);
    expect(put.json().avatarUpdatedAt).toBeTruthy();
    const got = await t.app.inject({ method: "GET", url: "/v1/me/avatar", headers: h });
    expect(got.headers["content-type"]).toBe("image/png");
    expect(got.rawPayload.equals(png)).toBe(true);
    expect((await t.app.inject({ method: "PUT", url: "/v1/me/avatar", headers: { ...h, "content-type": "image/png" }, payload: Buffer.from("not an image") })).statusCode).toBe(400);

    // Second device → new-device notice; sessions list and revoke
    const pc = (await t.app.inject({ method: "POST", url: "/v1/auth/login", payload: { email: "me@example.com", password: PW, deviceName: "Windows-PC" } })).json();
    expect(t.lastMail("new-device", "me@example.com")?.html).toContain("Windows-PC");
    const sessions = (await t.app.inject({ method: "GET", url: "/v1/me/sessions", headers: h })).json().sessions;
    expect(sessions).toHaveLength(2);
    expect(sessions.filter((s: { current: boolean }) => s.current)).toHaveLength(1);

    // Change password: needs the current one, signs out other devices
    expect((await t.app.inject({ method: "POST", url: "/v1/me/password", headers: h, payload: { currentPassword: "Falsch-Passwort-1", newPassword: "Neu-Passwort-55" } })).statusCode).toBe(403);
    const changed = await t.app.inject({ method: "POST", url: "/v1/me/password", headers: h, payload: { currentPassword: PW, newPassword: "Neu-Passwort-55" } });
    expect(changed.json()).toMatchObject({ ok: true, revokedSessions: 1 });
    expect((await t.app.inject({ method: "GET", url: "/v1/me", headers: t.auth(pc.token) })).statusCode).toBe(401);
    expect((await t.app.inject({ method: "GET", url: "/v1/me", headers: h })).statusCode).toBe(200);

    // Change e-mail with a code sent to the new address
    expect((await t.app.inject({ method: "POST", url: "/v1/me/email", headers: h, payload: { email: "neu@example.com", password: "Neu-Passwort-55" } })).statusCode).toBe(200);
    const code = t.codeOf("email-change", "neu@example.com");
    expect(code).toMatch(/^\d{6}$/);
    expect((await t.app.inject({ method: "POST", url: "/v1/me/email/confirm", headers: h, payload: { code } })).json().email).toBe("neu@example.com");

    // Data export contains synced chats
    const tid = randomUUID(), t0 = now();
    await t.app.inject({ method: "POST", url: "/v1/sync/push", headers: h, payload: {
      threads: [{ id: tid, title: "Export", pinned: false, archived: false, selection: "auto", createdAt: t0, updatedAt: t0, deleted: false }],
      messages: [{ id: randomUUID(), threadId: tid, role: "user", text: "Hallo", modelName: null, provider: null, createdAt: t0, updatedAt: t0, deleted: false }] } });
    const exp = await t.app.inject({ method: "GET", url: "/v1/me/export", headers: h });
    expect(exp.headers["content-disposition"]).toContain("smartcode-export.json");
    expect(exp.json()).toMatchObject({ profile: { email: "neu@example.com" }, threads: [{ title: "Export" }], messages: [{ text: "Hallo" }] });
    const me = (await t.app.inject({ method: "GET", url: "/v1/me", headers: h })).json();
    expect(me.stats.threads).toBe(1);
    expect(me.stats.lastSyncAt).toBeTruthy();

    // Deleting needs the password
    expect((await t.app.inject({ method: "DELETE", url: "/v1/me", headers: h, payload: { password: "Falsch-Passwort-1" } })).statusCode).toBe(403);
    expect((await t.app.inject({ method: "DELETE", url: "/v1/me", headers: h, payload: { password: "Neu-Passwort-55" } })).statusCode).toBe(200);
    expect(t.lastMail("account-deleted", "neu@example.com")).toBeTruthy();
    expect((await t.app.inject({ method: "POST", url: "/v1/auth/login", payload: { email: "neu@example.com", password: "Neu-Passwort-55" } })).statusCode).toBe(401);
    await t.close();
  });

  it("syncs between two devices and isolates users", async () => {
    const t = await setup();
    const reg = await t.register("toni@example.com", "toni");
    await t.verify(reg.token, "toni@example.com");
    const phone = reg.token;
    const pc = (await t.app.inject({ method: "POST", url: "/v1/auth/login", payload: { email: "toni@example.com", password: PW, deviceName: "PC" } })).json().token as string;

    const threadId = randomUUID(), msgId = randomUUID();
    const t0 = now();
    expect((await t.app.inject({ method: "POST", url: "/v1/sync/push", headers: t.auth(phone), payload: {
      threads: [{ id: threadId, title: "Hallo", pinned: false, archived: false, selection: "auto", createdAt: t0, updatedAt: t0, deleted: false }],
      messages: [{ id: msgId, threadId, role: "user", text: "Hi from phone", modelName: null, provider: null, createdAt: t0, updatedAt: t0, deleted: false }],
    } })).statusCode).toBe(200);
    const changes = (await t.app.inject({ method: "GET", url: "/v1/sync/changes?since=0", headers: t.auth(pc) })).json();
    expect(changes.threads.map((x: any) => x.title)).toEqual(["Hallo"]);
    expect(changes.messages.map((m: any) => m.text)).toEqual(["Hi from phone"]);

    // A NUL character (PostgreSQL cannot store it) must not block the sync.
    const nulMsg = randomUUID();
    expect((await t.app.inject({ method: "POST", url: "/v1/sync/push", headers: t.auth(phone), payload: {
      messages: [{ id: nulMsg, threadId, role: "assistant", text: "a\u0000b", modelName: null, provider: null, createdAt: t0, updatedAt: t0, deleted: false }],
    } })).statusCode).toBe(200);
    const withNul = (await t.app.inject({ method: "GET", url: "/v1/sync/changes?since=0", headers: t.auth(pc) })).json();
    expect(withNul.messages.find((m: any) => m.id === nulMsg).text).toBe("ab");

    // The work summary of an answer reaches the other device, survives an app that does not know it, and goes with the answer.
    expect(changes.features).toContain("activity");
    const answer = randomUUID(), activity = JSON.stringify({ steps: [{ title: "Websuche" }], startedAt: 1 });
    const pushAnswer = async (text: string, seconds: number, extra: Record<string, unknown> = {}) => {
      const at = new Date(Date.now() + seconds * 1000).toISOString();
      const res = await t.app.inject({ method: "POST", url: "/v1/sync/push", headers: t.auth(phone), payload: {
        messages: [{ id: answer, threadId, role: "assistant", text, modelName: null, provider: null, createdAt: t0, updatedAt: at, deleted: false, ...extra }] } });
      const all = (await t.app.inject({ method: "GET", url: "/v1/sync/changes?since=0", headers: t.auth(pc) })).json();
      return { status: res.statusCode, message: all.messages.find((m: any) => m.id === answer) };
    };
    expect((await pushAnswer("Antwort", 1, { activity })).message.activity).toBe(activity);
    expect((await pushAnswer("Antwort", 2)).message.activity).toBe(activity);
    expect((await pushAnswer("Andere Antwort", 3)).message.activity).toBeNull();
    expect((await pushAnswer("Andere Antwort", 4, { activity: "x".repeat(70_000) })).status).toBe(400);
    expect((await pushAnswer("Andere Antwort", 5, { activity })).message.activity).toBe(activity);
    expect((await pushAnswer("", 6, { deleted: true, activity })).message).toMatchObject({ deleted: true, activity: null });

    const later = new Date(Date.now() + 1000).toISOString();
    await t.app.inject({ method: "POST", url: "/v1/sync/push", headers: t.auth(pc), payload: {
      threads: [{ id: threadId, title: "Renamed on PC", pinned: true, archived: false, selection: "auto", createdAt: t0, updatedAt: later, deleted: false }] } });
    const pull2 = (await t.app.inject({ method: "GET", url: `/v1/sync/changes?since=${changes.cursor}`, headers: t.auth(phone) })).json();
    expect(pull2.threads[0]).toMatchObject({ title: "Renamed on PC", pinned: true });

    const eve = await t.register("eve@example.com", "eve");
    await t.verify(eve.token, "eve@example.com");
    expect((await t.app.inject({ method: "GET", url: "/v1/sync/changes?since=0", headers: t.auth(eve.token) })).json().threads).toHaveLength(0);
    const far = new Date(Date.now() + 60_000).toISOString();
    await t.app.inject({ method: "POST", url: "/v1/sync/push", headers: t.auth(eve.token), payload: {
      threads: [{ id: threadId, title: "hacked", pinned: false, archived: false, selection: "auto", createdAt: t0, updatedAt: far, deleted: false }] } });
    expect((await t.app.inject({ method: "GET", url: "/v1/sync/changes?since=0", headers: t.auth(phone) })).json().threads[0].title).toBe("Renamed on PC");

    await t.app.inject({ method: "POST", url: "/v1/auth/logout", headers: t.auth(pc) });
    expect((await t.app.inject({ method: "GET", url: "/v1/me", headers: t.auth(pc) })).statusCode).toBe(401);
    expect((await t.app.inject({ method: "POST", url: "/v1/jobs", headers: t.auth(phone), payload: {} })).statusCode).toBe(503);
    await t.close();
  });

  it("without e-mail: only the owner can register (counted as verified), reset is reported as unavailable", async () => {
    const t = await setup({ registration: "open", mail: false });
    const status = (await t.app.inject({ method: "GET", url: "/v1/auth/status" })).json();
    expect(status).toMatchObject({ registration: "open", emailVerification: false, passwordReset: false, providers: { apple: false, google: false, passkeys: false } });
    const owner = await t.register("owner@example.com", "owner");
    expect(owner.user.emailVerified).toBe(true);
    expect(owner.mailSent).toBe(false);
    expect((await t.app.inject({ method: "GET", url: "/v1/auth/status" })).json().registration).toBe("closed");
    expect((await t.app.inject({ method: "POST", url: "/v1/auth/register", payload: { email: "x@example.com", username: "xavier", password: PW, acceptTerms: true } })).statusCode).toBe(403);
    expect((await t.app.inject({ method: "POST", url: "/v1/auth/password/forgot", payload: { email: "owner@example.com" } })).statusCode).toBe(503);
    await t.close();
  });

  it("signs in with Google: new account, existing account, squatted unverified account, app hand-off, nonce", async () => {
    let claims: Record<string, unknown> = { sub: "g-1", email: "Anna@Gmail.com", given_name: "Anna" };
    const t = await setup({ googleClaims: () => claims });
    expect((await t.app.inject({ method: "GET", url: "/v1/auth/status" })).json().providers.google).toBe(true);

    const run = async (client: "web" | "app") => {
      const start = await t.app.inject({ method: "GET", url: `/auth/google/start?client=${client}` });
      expect(start.statusCode).toBe(302);
      const google = new URL(start.headers.location as string);
      expect(google.origin + google.pathname).toBe("https://accounts.google.com/o/oauth2/v2/auth");
      expect(google.searchParams.get("redirect_uri")).toBe("https://api.example.org/auth/google/callback");
      expect(google.searchParams.get("code_challenge_method")).toBe("S256");
      t.nonceBox.v = google.searchParams.get("nonce") ?? "";
      expect(t.nonceBox.v.length).toBeGreaterThan(10);
      const cb = await t.app.inject({ method: "GET", url: `/auth/google/callback?code=abc&state=${google.searchParams.get("state")}` });
      expect(cb.statusCode).toBe(302);
      return cb.headers.location as string;
    };

    // New account through the website: verified, no usable password, one-time code works once
    const webTarget = await run("web");
    const code = new URLSearchParams(webTarget.slice(2)).get("code")!;
    expect(webTarget.startsWith("/#code=")).toBe(true);
    expect(webTarget.endsWith("&provider=google")).toBe(true);
    expect(t.googleRequests.at(-1)).toContain("client_secret=test-secret");
    expect(t.googleRequests.at(-1)).toContain("code_verifier=");
    const s1 = await t.app.inject({ method: "POST", url: "/v1/auth/google/exchange", payload: { code, deviceName: "Web" } });
    expect(s1.statusCode).toBe(200);
    expect(s1.json().user).toMatchObject({ email: "anna@gmail.com", username: "Anna", emailVerified: true });
    expect((await t.app.inject({ method: "POST", url: "/v1/auth/google/exchange", payload: { code } })).statusCode).toBe(401);
    // The same Google account again – this time via the app – lands in the same account
    const appTarget = await run("app");
    expect(appTarget.startsWith("smartcode://auth/google?code=")).toBe(true);
    const s2 = await t.app.inject({ method: "POST", url: "/v1/auth/google/exchange", payload: { code: new URL(appTarget).searchParams.get("code") } });
    expect(s2.json().user.id).toBe(s1.json().user.id);

    // Someone registered victim@gmail.com with a password but never confirmed it: the real owner proves the
    // mailbox with Google and gets a new account with that address; the squatter's account is not linked,
    // its password and sessions stop working.
    const squat = await t.register("victim@gmail.com", "squatter");
    claims = { sub: "g-2", email: "victim@gmail.com", given_name: "Victim" };
    const target = await run("web");
    const s3 = await t.app.inject({ method: "POST", url: "/v1/auth/google/exchange", payload: { code: new URLSearchParams(target.slice(2)).get("code") } });
    expect(s3.json().user).toMatchObject({ email: "victim@gmail.com", emailVerified: true });
    expect(s3.json().user.id).not.toBe(squat.user.id);
    expect((await t.app.inject({ method: "GET", url: "/v1/me", headers: t.auth(squat.token) })).statusCode).toBe(401);
    expect((await t.app.inject({ method: "POST", url: "/v1/auth/login", payload: { email: "victim@gmail.com", password: PW } })).statusCode).toBe(401);

    // Unverified Google e-mail, wrong audience and replayed state are rejected
    claims = { sub: "g-3", email: "x@gmail.com", email_verified: false };
    expect(await run("web")).toBe("/#error=email_unverified&provider=google");
    claims = { sub: "g-4", email: "y@gmail.com", aud: "someone-else" };
    expect(await run("web")).toBe("/#error=provider&provider=google");
    // An ID token from another sign-in (different nonce) is rejected.
    claims = { sub: "g-5", email: "z@gmail.com", nonce: "from-another-login" };
    expect(await run("web")).toBe("/#error=provider&provider=google");
    expect((await t.app.inject({ method: "GET", url: "/auth/google/callback?code=abc&state=unknown" })).statusCode).toBe(400);
    await t.close();
  });

  it("offers no Google sign-in when it is not configured", async () => {
    const t = await setup();
    expect((await t.app.inject({ method: "GET", url: "/v1/auth/status" })).json().providers.google).toBe(false);
    expect((await t.app.inject({ method: "GET", url: "/auth/google/start" })).statusCode).toBe(404);
    await t.close();
  });

  it("syncs projects, files, memory and settings as documents with last-write-wins, deletions and a storage quota", async () => {
    const t = await setup();
    const a = await t.register("docs@example.com", "docsuser", "iPhone");
    await t.verify(a.token, "docs@example.com");
    const pc = (await t.app.inject({ method: "POST", url: "/v1/auth/login", payload: { email: "docs@example.com", password: PW, deviceName: "PC" } })).json().token;
    const t0 = now();
    const push = (token: string, docs: object[]) => t.app.inject({ method: "POST", url: "/v1/sync/docs/push", headers: t.auth(token), payload: { docs } });
    const project = { kind: "project", id: randomUUID(), data: JSON.stringify({ name: "Rechenzentrum" }), updatedAt: t0, deleted: false };
    const file = { kind: "projectFile", id: randomUUID(), data: JSON.stringify({ path: "main.swift", content: Buffer.from("print(1)").toString("base64") }), updatedAt: t0, deleted: false };
    const settings = { kind: "settings", id: "main", data: JSON.stringify({ personalInstructions: "Antworte auf Deutsch" }), updatedAt: t0, deleted: false };
    const r1 = await push(a.token, [project, file, settings]);
    expect(r1.statusCode).toBe(200);
    expect(r1.json().usedBytes).toBeGreaterThan(0);

    // The PC gets everything
    const pulled = (await t.app.inject({ method: "GET", url: "/v1/sync/docs?since=0", headers: t.auth(pc) })).json();
    expect(pulled.docs.map((d: { kind: string }) => d.kind).sort()).toEqual(["project", "projectFile", "settings"]);
    expect(JSON.parse(pulled.docs.find((d: { kind: string }) => d.kind === "settings").data).personalInstructions).toBe("Antworte auf Deutsch");

    // Older change loses, newer wins, deletion propagates
    await push(pc, [{ ...project, data: JSON.stringify({ name: "alt" }), updatedAt: new Date(Date.now() - 60_000).toISOString() }]);
    await push(pc, [{ ...project, data: JSON.stringify({ name: "Rechenzentrum v2" }), updatedAt: new Date(Date.now() + 1000).toISOString() }]);
    await push(pc, [{ ...file, data: "", deleted: true, updatedAt: new Date(Date.now() + 1000).toISOString() }]);
    const after = (await t.app.inject({ method: "GET", url: `/v1/sync/docs?since=${pulled.cursor}`, headers: t.auth(a.token) })).json();
    expect(JSON.parse(after.docs.find((d: { kind: string }) => d.kind === "project").data).name).toBe("Rechenzentrum v2");
    expect(after.docs.find((d: { kind: string }) => d.kind === "projectFile")).toMatchObject({ deleted: true, data: "" });

    // Other users never see these documents; invalid kinds are rejected
    const eve = await t.register("eve2@example.com", "eve2");
    await t.verify(eve.token, "eve2@example.com");
    expect((await t.app.inject({ method: "GET", url: "/v1/sync/docs?since=0", headers: t.auth(eve.token) })).json().docs).toHaveLength(0);
    expect((await push(a.token, [{ ...project, kind: "apiKey" }])).statusCode).toBe(400);

    // Quota: a document that would exceed the limit is refused, nothing is written
    await t.pool.query("UPDATE sync_docs SET bytes = 1024 * 1024 * 1024 WHERE kind = 'settings'");
    const full = await push(a.token, [{ kind: "memory", id: randomUUID(), data: "x".repeat(100), updatedAt: now(), deleted: false }]);
    expect(full.statusCode).toBe(413);
    expect(full.json().reason).toBe("quota");
    const me = (await t.app.inject({ method: "GET", url: "/v1/me", headers: t.auth(a.token) })).json();
    expect(me.stats.projects).toBe(1);
    await t.close();
  });

  it("two-factor authentication: setup, sign-in with code, recovery code, replay protection, switching off", async () => {
    const t = await setup();
    const reg = await t.register("tfa@example.com", "tfauser");
    await t.verify(reg.token, "tfa@example.com");
    const h = t.auth(reg.token);
    expect((await t.app.inject({ method: "POST", url: "/v1/me/2fa/setup", headers: h, payload: { password: "falsch-falsch-1" } })).statusCode).toBe(403);
    const setup1 = (await t.app.inject({ method: "POST", url: "/v1/me/2fa/setup", headers: h, payload: { password: PW } })).json();
    expect(setup1.otpauthUrl).toContain("otpauth://totp/SmartCode");
    const secret = base32Decode(setup1.secret);
    const codeAt = (offset = 0) => hotp(secret, totpCounter() + offset);
    expect((await t.app.inject({ method: "POST", url: "/v1/me/2fa/enable", headers: h, payload: { code: "000000" } })).statusCode).toBe(400);
    const enabled = (await t.app.inject({ method: "POST", url: "/v1/me/2fa/enable", headers: h, payload: { code: codeAt() } })).json();
    expect(enabled.recoveryCodes).toHaveLength(10);
    expect(t.lastMail("security", "tfa@example.com")?.subject).toContain("Zwei-Faktor");
    expect((await t.app.inject({ method: "GET", url: "/v1/me", headers: h })).json()).toMatchObject({ twoFactor: true, recoveryCodesLeft: 10 });
    // Secret is stored encrypted
    const raw = (await t.pool.query("SELECT totp_secret FROM users WHERE email = 'tfa@example.com'")).rows[0].totp_secret as string;
    expect(raw.startsWith("v1.")).toBe(true);
    expect(raw).not.toContain(setup1.secret);

    // Password alone is not enough
    const login = (await t.app.inject({ method: "POST", url: "/v1/auth/login", payload: { email: "tfa@example.com", password: PW, deviceName: "PC" } })).json();
    expect(login).toMatchObject({ twoFactorRequired: true });
    expect(login.token).toBeUndefined();
    expect((await t.app.inject({ method: "POST", url: "/v1/auth/2fa", payload: { challenge: login.challenge, code: "123456" } })).statusCode).toBe(400);
    // The code that was already used for enabling cannot be replayed; the next one works
    const replay = await t.app.inject({ method: "POST", url: "/v1/auth/2fa", payload: { challenge: login.challenge, code: codeAt() } });
    expect(replay.statusCode).toBe(400);
    const ok = await t.app.inject({ method: "POST", url: "/v1/auth/2fa", payload: { challenge: login.challenge, code: codeAt(1) } });
    expect(ok.statusCode).toBe(200);
    expect(ok.json().token.startsWith("scs_")).toBe(true);
    expect((await t.app.inject({ method: "POST", url: "/v1/auth/2fa", payload: { challenge: login.challenge, code: codeAt(1) } })).statusCode).toBe(401);

    // Recovery code: once only
    const login2 = (await t.app.inject({ method: "POST", url: "/v1/auth/login", payload: { email: "tfa@example.com", password: PW } })).json();
    const rc = enabled.recoveryCodes[0].toUpperCase();
    expect((await t.app.inject({ method: "POST", url: "/v1/auth/2fa", payload: { challenge: login2.challenge, recoveryCode: rc } })).statusCode).toBe(200);
    const login3 = (await t.app.inject({ method: "POST", url: "/v1/auth/login", payload: { email: "tfa@example.com", password: PW } })).json();
    expect((await t.app.inject({ method: "POST", url: "/v1/auth/2fa", payload: { challenge: login3.challenge, recoveryCode: rc } })).statusCode).toBe(400);
    // Five wrong tries end the challenge
    for (let i = 0; i < 4; i++) await t.app.inject({ method: "POST", url: "/v1/auth/2fa", payload: { challenge: login3.challenge, code: "111111" } });
    expect((await t.app.inject({ method: "POST", url: "/v1/auth/2fa", payload: { challenge: login3.challenge, code: codeAt() } })).statusCode).toBe(401);

    // Switching off needs password and a code
    expect((await t.app.inject({ method: "POST", url: "/v1/me/2fa/disable", headers: h, payload: { password: PW, code: "000000" } })).statusCode).toBe(400);
    expect((await t.app.inject({ method: "POST", url: "/v1/me/2fa/disable", headers: h, payload: { password: PW, recoveryCode: enabled.recoveryCodes[1] } })).statusCode).toBe(200);
    expect((await t.app.inject({ method: "POST", url: "/v1/auth/login", payload: { email: "tfa@example.com", password: PW } })).json().token).toBeTruthy();
    await t.close();
  });

  it("upgrades a database from before Phase 3 without losing accounts", async () => {
    const pool = new pg.Pool({ connectionString: DB! });
    await pool.query("DROP TABLE IF EXISTS system_settings, server_actions, servers, system_secrets, link_tickets, user_identities, vault_secrets, login_challenges, recovery_codes, sync_docs, login_codes, oauth_states, email_tokens, sync_messages, sync_threads, sessions, users, schema_migrations CASCADE");
    await pool.query(`CREATE TABLE users (id UUID PRIMARY KEY DEFAULT gen_random_uuid(), email TEXT NOT NULL UNIQUE, password_hash TEXT NOT NULL, created_at TIMESTAMPTZ NOT NULL DEFAULT now())`);
    await pool.query("INSERT INTO users (email, password_hash) VALUES ($1, $2)", ["old@example.com", await hashPassword(PW)]);
    const accounts = new PgAccountStore(pool);
    await accounts.migrate();
    const u = await accounts.findUserByEmail("old@example.com");
    expect(u).toMatchObject({ emailVerified: true });
    expect(u!.username).toMatch(/^old-/);
    await pool.end();
  });
  it("keeps a readable folder per user on the server (no secrets, safe paths, follows renames and deletion)", async () => {
    const dir = await mkdtemp(path.join(os.tmpdir(), "sc-users-"));
    const t = await setup({ folders: dir });
    const reg = await t.register("folder@example.com", "toni");
    await t.verify(reg.token, "folder@example.com");
    const h = t.auth(reg.token);
    const threadId = randomUUID(), t0 = new Date().toISOString();
    await t.app.inject({ method: "POST", url: "/v1/sync/push", headers: h, payload: {
      threads: [{ id: threadId, title: "Mein: Chat/Test", pinned: false, archived: false, selection: "auto", createdAt: t0, updatedAt: t0, deleted: false }],
      messages: [{ id: randomUUID(), threadId, role: "user", text: "Hallo Server", modelName: null, provider: null, createdAt: t0, updatedAt: t0, deleted: false }] } });
    const pid = randomUUID();
    const b64 = (x: string) => Buffer.from(x).toString("base64");
    const doc = (kind: string, id: string, data: object) => ({ kind, id, data: JSON.stringify(data), updatedAt: t0, deleted: false });
    expect((await t.app.inject({ method: "POST", url: "/v1/sync/docs/push", headers: h, payload: { docs: [
      doc("project", pid, { name: "Spiel", summary: "Test" }),
      doc("projectFile", randomUUID(), { projectId: pid, path: "src/main.swift", content: b64("print(1)") }),
      doc("projectFile", randomUUID(), { projectId: pid, path: "../../../etc/evil.txt", content: b64("nope") }),
      doc("memory", randomUUID(), { text: "Mag Blender" }),
      doc("settings", "main", { themeID: "dark" }),
    ] } })).statusCode).toBe(200);
    await t.userFolders!.flush();

    const root = path.join(dir, "toni");
    const profile = JSON.parse(await readFile(path.join(root, "profil.json"), "utf8"));
    expect(profile).toMatchObject({ benutzername: "toni", email: "folder@example.com", emailBestaetigt: true });
    const everything = JSON.stringify(profile);
    expect(everything).not.toMatch(/scrypt|password|token|totp/i);
    const chats = await readdir(path.join(root, "chats"));
    expect(chats).toHaveLength(1);
    expect(chats[0]).not.toMatch(/[/:]/);
    expect(await readFile(path.join(root, "chats", chats[0]!), "utf8")).toContain("Hallo Server");
    expect(await readFile(path.join(root, "projekte", "Spiel", "dateien", "src", "main.swift"), "utf8")).toBe("print(1)");
    expect(await readFile(path.join(root, "projekte", "Spiel", "dateien", "etc", "evil.txt"), "utf8")).toBe("nope");   // kept inside
    expect(existsSync(path.join(dir, "..", "etc", "evil.txt"))).toBe(false);
    expect(await readFile(path.join(root, "gedaechtnis.md"), "utf8")).toContain("Mag Blender");
    expect(JSON.parse(await readFile(path.join(root, "einstellungen.json"), "utf8"))).toEqual({ themeID: "dark" });
    expect(safeRelative("/../..")).toBeNull();

    // Rename: the folder follows the username
    await t.app.inject({ method: "PATCH", url: "/v1/me", headers: h, payload: { username: "toni2" } });
    await t.userFolders!.flush();
    expect((await readdir(dir)).filter((n) => !n.startsWith("."))).toEqual(["toni2"]);

    // Delete: the folder goes with the account
    await t.app.inject({ method: "DELETE", url: "/v1/me", headers: h, payload: { password: PW } });
    expect((await readdir(dir)).filter((n) => !n.startsWith("."))).toEqual([]);
    await t.close();
    await rm(dir, { recursive: true, force: true });
  });
  it("migrations already applied on a server never change position (update from the deployed database)", async () => {
    // The first 21 migrations ran on the production server in exactly this order; new ones are only appended.
    const norm = MIGRATIONS.slice(0, 21).map((x) => x.replace(/\s+/g, " ").trim());
    expect(createHash("sha256").update(JSON.stringify(norm)).digest("hex")).toBe("f2e1cab39b4047ac097b37cef15593c917627a9917da7d91eeec82fef641bd80");
    // A database at that state (versions 1..21) updates cleanly.
    const pool = new pg.Pool({ connectionString: DB! });
    await pool.query("DROP TABLE IF EXISTS system_settings, server_actions, servers, system_secrets, link_tickets, user_identities, vault_secrets, login_challenges, recovery_codes, sync_docs, login_codes, oauth_states, email_tokens, sync_messages, sync_threads, sessions, users, schema_migrations CASCADE");
    await pool.query("DROP SEQUENCE IF EXISTS sync_version_seq");
    await pool.query("CREATE TABLE schema_migrations (version INT PRIMARY KEY, applied_at TIMESTAMPTZ NOT NULL DEFAULT now())");
    for (const [i, m] of MIGRATIONS.slice(0, 21).entries()) {
      await pool.query(m);
      await pool.query("INSERT INTO schema_migrations (version) VALUES ($1)", [i + 1]);
    }
    await new PgAccountStore(pool).migrate();
    const tables = (await pool.query("SELECT table_name FROM information_schema.tables WHERE table_name IN ('sync_docs','recovery_codes','login_challenges')")).rows.map((r) => r.table_name).sort();
    expect(tables).toEqual(["login_challenges", "recovery_codes", "sync_docs"]);
    await pool.end();
  });
});
