import { describe, expect, it } from "vitest";
import pg from "pg";
import { mkdtemp, readFile, rm, stat } from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { PgAccountStore } from "../src/accounts.js";
import { CaptureMailer } from "../src/mailer.js";
import { PgJobStore } from "../src/store.js";
import { buildServer } from "../src/server.js";
import { isVaultName, maskVaultValue, validVaultValue, VaultCipher } from "../src/vault.js";
import { resealVault } from "../src/vaultRoutes.js";

const DB = process.env.TEST_DATABASE_URL;
const PW = "Sicheres-Passwort-2026!";

describe("vault cipher", () => {
  it("seals with AES-256-GCM bound to user and entry name", () => {
    const c = VaultCipher.forTests();
    const sealed = c.seal("sk-live-1234567890abcdef", "user-a", "openai.api.key");
    expect(sealed.startsWith("vault1.t1.")).toBe(true);
    expect(sealed).not.toContain("sk-live");
    expect(c.open(sealed, "user-a", "openai.api.key")).toBe("sk-live-1234567890abcdef");
    // Moved to another account or entry: authentication fails.
    expect(() => c.open(sealed, "user-b", "openai.api.key")).toThrow();
    expect(() => c.open(sealed, "user-a", "anthropic.api.key")).toThrow();
    // Tampered ciphertext fails.
    const parts = sealed.split(".");
    parts[4] = Buffer.from("x" + Buffer.from(parts[4], "base64url").toString("latin1"), "latin1").toString("base64url");
    expect(() => c.open(parts.join("."), "user-a", "openai.api.key")).toThrow();
    // Same value twice gives different ciphertexts (random IV).
    expect(c.seal("v", "u", "n")).not.toBe(c.seal("v", "u", "n"));
  });

  it("keeps the key file outside the database, private, and rotates without losing old entries", async () => {
    const dir = await mkdtemp(path.join(os.tmpdir(), "vault-"));
    try {
      const c = VaultCipher.fromEnvOrFile(undefined, dir);
      const file = path.join(dir, "keys", "vault.json");
      expect((await stat(file)).mode & 0o777).toBe(0o600);
      const old = c.seal("secret-one", "u", "groq.api.key");
      const oldKey = c.currentKeyId;
      const newKey = c.rotate();
      expect(newKey).not.toBe(oldKey);
      const reloaded = VaultCipher.fromEnvOrFile(undefined, dir);
      expect(reloaded.currentKeyId).toBe(newKey);
      expect(reloaded.open(old, "u", "groq.api.key")).toBe("secret-one");
      expect(VaultCipher.keyIdOf(reloaded.seal("x", "u", "n"))).toBe(newKey);
      expect(JSON.parse(await readFile(file, "utf8")).keys[oldKey]).toMatch(/^[0-9a-f]{64}$/);
    } finally { await rm(dir, { recursive: true, force: true }); }
  });

  it("reads a key ring from VAULT_KEYS and rejects malformed rings", () => {
    const a = "a".repeat(64), b = "b".repeat(64);
    const c = VaultCipher.fromEnvOrFile(`k1:${a},k2:${b}`, "/nonexistent");
    expect(c.currentKeyId).toBe("k2");
    expect(() => VaultCipher.fromEnvOrFile("k1:abc", "/nonexistent")).toThrow();
  });

  it("allows only API-key entries, never sign-ins or sessions", () => {
    for (const n of ["openai.api.key", "anthropic.api.key", "openrouter.api.key", "custom-1.api.key", "openai.base.url",
                     "research.search.brave", "scene3d.meshy.apikey", "connector.0F0E2C1A-1234-4ABC-9DEF-0123456789AB.token"]) {
      expect(isVaultName(n), n).toBe(true);
    }
    for (const n of ["openai.siwc.accounts", "smartcode.sync.token", "connector.0F0E2C1A-1234-4ABC-9DEF-0123456789AB.oauth",
                     "../etc/passwd", "session.api.key", "x".repeat(130) + ".api.key", "OpenAI.api.key"]) {
      expect(isVaultName(n), n).toBe(false);
    }
  });

  it("masks values and validates base URLs", () => {
    expect(maskVaultValue("openai.api.key", "sk-proj-abcdefghijklmnop1234")).toBe("sk-…1234");
    expect(maskVaultValue("groq.api.key", "short")).toBe("••••");
    expect(maskVaultValue("openai.base.url", "https://api.example.com/v1?x=1")).toBe("https://api.example.com");
    expect(validVaultValue("openai.base.url", "ftp://x")).not.toBeNull();
    expect(validVaultValue("openai.base.url", "https://user:pw@example.com")).not.toBeNull();
    expect(validVaultValue("openai.base.url", "http://192.168.1.20:11434/v1")).toBeNull(); // local LLM on the device's network
    expect(validVaultValue("openai.api.key", "a\u0000b")).not.toBeNull();
  });
});

describe.skipIf(!DB)("vault routes (Postgres)", () => {
  async function setup() {
    const pool = new pg.Pool({ connectionString: DB! });
    await pool.query("DROP TABLE IF EXISTS system_settings, server_actions, servers, system_secrets, link_tickets, user_identities, vault_secrets, login_challenges, recovery_codes, sync_docs, login_codes, oauth_states, email_tokens, sync_messages, sync_threads, sessions, users, schema_migrations CASCADE");
    await pool.query("DROP SEQUENCE IF EXISTS sync_version_seq");
    const accounts = new PgAccountStore(pool);
    await accounts.migrate();
    const store = new PgJobStore(DB!);
    await store.migrate();
    const mailer = new CaptureMailer();
    const cipher = VaultCipher.forTests();
    const app = await buildServer({
      config: { tokenHashes: [], RATE_LIMIT_PER_MINUTE: 10_000, SANDBOX_RUNTIME: "disabled", LLM_DAILY_BUDGET_USD: 0, NODE_ENV: "test",
        REGISTRATION: "open", PUBLIC_URL: "https://api.example.org" },
      store, queue: null, bus: null, accounts, mailer, vault: cipher,
    });
    const auth = (t: string) => ({ authorization: `Bearer ${t}` });
    const signUp = async (email: string, username: string, verify = true) => {
      const r = await app.inject({ method: "POST", url: "/v1/auth/register", payload: { email, username, password: PW, acceptTerms: true, deviceName: "iPhone" } });
      expect(r.statusCode).toBe(201);
      const { token, user } = r.json() as { token: string; user: { id: string } };
      if (verify) {
        const code = [...mailer.sent].reverse().find((m) => m.kind === "verify" && m.to === email)?.text.match(/\n(\d{6})\n/)?.[1] ?? "";
        expect((await app.inject({ method: "POST", url: "/v1/auth/verify", headers: auth(token), payload: { code } })).statusCode).toBe(200);
      }
      return { token, id: user.id };
    };
    const close = async () => { await app.close(); await store.close(); await pool.end(); };
    return { app, pool, accounts, cipher, auth, signUp, close, store };
  }

  it("stores keys sealed, lists them masked, restores them and deletes them", async () => {
    const t = await setup();
    try {
      const a = await t.signUp("anna@example.org", "anna");
      const key = "sk-proj-THISISASECRETVALUE9876";
      const put = await t.app.inject({ method: "PUT", url: "/v1/vault/items/openai.api.key", headers: t.auth(a.token), payload: { value: key } });
      expect(put.statusCode).toBe(200);
      expect(put.json().masked).toBe("sk-…9876");
      expect(put.headers["cache-control"]).toBe("no-store");
      // Never plaintext in the database.
      const { rows } = await t.pool.query("SELECT sealed, key_id, masked FROM vault_secrets");
      expect(rows).toHaveLength(1);
      expect(rows[0].sealed).not.toContain("THISISASECRET");
      expect(rows[0].key_id).toBe("t1");
      // List: masked only.
      const list = await t.app.inject({ method: "GET", url: "/v1/vault", headers: t.auth(a.token) });
      expect(list.body).not.toContain("THISISASECRET");
      expect(list.json().items[0]).toMatchObject({ name: "openai.api.key", masked: "sk-…9876" });
      // Restore on a new device: the real value.
      const restore = await t.app.inject({ method: "GET", url: "/v1/vault/secrets", headers: t.auth(a.token) });
      expect(restore.json().items).toEqual([expect.objectContaining({ name: "openai.api.key", value: key })]);
      // Change and delete.
      await t.app.inject({ method: "PUT", url: "/v1/vault/items/openai.api.key", headers: t.auth(a.token), payload: { value: "sk-new-value-000000001111" } });
      expect((await t.app.inject({ method: "GET", url: "/v1/vault/secrets", headers: t.auth(a.token) })).json().items[0].value).toBe("sk-new-value-000000001111");
      expect((await t.app.inject({ method: "DELETE", url: "/v1/vault/items/openai.api.key", headers: t.auth(a.token) })).statusCode).toBe(200);
      expect((await t.app.inject({ method: "GET", url: "/v1/vault", headers: t.auth(a.token) })).json().items).toEqual([]);
      // Audit log names entries, never values.
      const audit = await t.pool.query("SELECT action, detail FROM audit_log WHERE actor = $1", [`user:${a.id}`]).catch(() => ({ rows: [] as { action: string; detail: string }[] }));
      expect(JSON.stringify(audit.rows)).not.toContain("SECRET");
    } finally { await t.close(); }
  });

  it("keeps accounts strictly apart and refuses unverified or anonymous access", async () => {
    const t = await setup();
    try {
      const a = await t.signUp("anna@example.org", "anna");
      const b = await t.signUp("ben@example.org", "ben");
      await t.app.inject({ method: "PUT", url: "/v1/vault/items/anthropic.api.key", headers: t.auth(a.token), payload: { value: "sk-ant-annas-secret-key-1" } });
      expect((await t.app.inject({ method: "GET", url: "/v1/vault/secrets", headers: t.auth(b.token) })).json().items).toEqual([]);
      expect((await t.app.inject({ method: "DELETE", url: "/v1/vault/items/anthropic.api.key", headers: t.auth(b.token) })).statusCode).toBe(404);
      // A row copied into Ben's account can't be decrypted there (bound to Anna).
      await t.pool.query("INSERT INTO vault_secrets (user_id, name, sealed, key_id, masked) SELECT $1, name, sealed, key_id, masked FROM vault_secrets WHERE user_id = $2", [b.id, a.id]);
      const stolen = (await t.app.inject({ method: "GET", url: "/v1/vault/secrets", headers: t.auth(b.token) })).json();
      expect(stolen.items).toEqual([]);
      expect(stolen.unreadable).toBe(1);
      expect((await t.app.inject({ method: "GET", url: "/v1/vault" })).statusCode).toBe(401);
      const c = await t.signUp("carl@example.org", "carl", false);
      expect((await t.app.inject({ method: "GET", url: "/v1/vault", headers: t.auth(c.token) })).statusCode).toBe(403);
      // Names outside the allowlist and bad values.
      expect((await t.app.inject({ method: "PUT", url: "/v1/vault/items/openai.siwc.accounts", headers: t.auth(a.token), payload: { value: "x" } })).statusCode).toBe(400);
      const bad = await t.app.inject({ method: "PUT", url: "/v1/vault/items/openai.base.url", headers: t.auth(a.token), payload: { value: "https://u:p@evil.example" } });
      expect(bad.statusCode).toBe(400);
      expect(bad.body).not.toContain("u:p");
    } finally { await t.close(); }
  });

  it("imports device keys without overwriting newer ones and removes everything with the account", async () => {
    const t = await setup();
    try {
      const a = await t.signUp("anna@example.org", "anna");
      await t.app.inject({ method: "PUT", url: "/v1/vault/items/groq.api.key", headers: t.auth(a.token), payload: { value: "gsk-from-the-other-iphone-1" } });
      const imp = await t.app.inject({ method: "POST", url: "/v1/vault/import", headers: t.auth(a.token), payload: { items: [
        { name: "groq.api.key", value: "gsk-older-local-value-0002" },
        { name: "openai.api.key", value: "sk-local-only-key-00000003" },
        { name: "openai.siwc.accounts", value: "nope" },
      ] } });
      expect(imp.json()).toEqual({ added: ["openai.api.key"], kept: ["groq.api.key"], rejected: ["openai.siwc.accounts"] });
      const values = Object.fromEntries((await t.app.inject({ method: "GET", url: "/v1/vault/secrets", headers: t.auth(a.token) })).json().items
        .map((i: { name: string; value: string }) => [i.name, i.value]));
      expect(values).toEqual({ "groq.api.key": "gsk-from-the-other-iphone-1", "openai.api.key": "sk-local-only-key-00000003" });
      // Account deletion removes the vault.
      const del = await t.app.inject({ method: "DELETE", url: "/v1/me", headers: t.auth(a.token), payload: { password: PW } });
      expect(del.statusCode).toBe(200);
      expect((await t.pool.query("SELECT count(*)::int AS n FROM vault_secrets")).rows[0].n).toBe(0);
    } finally { await t.close(); }
  });

  it("re-seals all entries after a key rotation", async () => {
    const t = await setup();
    try {
      const a = await t.signUp("anna@example.org", "anna");
      for (const n of ["openai.api.key", "anthropic.api.key", "research.search.brave"]) {
        await t.app.inject({ method: "PUT", url: `/v1/vault/items/${n}`, headers: t.auth(a.token), payload: { value: `value-for-${n}-123456` } });
      }
      const newKey = t.cipher.rotate();
      expect(await resealVault(t.accounts, t.cipher, 2)).toBe(3);
      const { rows } = await t.pool.query("SELECT DISTINCT key_id FROM vault_secrets");
      expect(rows).toEqual([{ key_id: newKey }]);
      const items = (await t.app.inject({ method: "GET", url: "/v1/vault/secrets", headers: t.auth(a.token) })).json().items;
      expect(items.map((i: { value: string }) => i.value).sort()).toEqual([
        "value-for-anthropic.api.key-123456", "value-for-openai.api.key-123456", "value-for-research.search.brave-123456"]);
    } finally { await t.close(); }
  });
});
