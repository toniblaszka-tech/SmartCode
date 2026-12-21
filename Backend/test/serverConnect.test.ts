// Server Connect against a real SSH server (TEST_SSH_*: host, port, user, password, authorized_keys file).
// No simulated terminal output: every command below really runs over SSH.
import { describe, expect, it } from "vitest";
import pg from "pg";
import { appendFileSync, existsSync, rmSync } from "node:fs";
import { randomBytes } from "node:crypto";
import { PgAccountStore } from "../src/accounts.js";
import { CaptureMailer } from "../src/mailer.js";
import { PgJobStore } from "../src/store.js";
import { buildServer } from "../src/server.js";
import { VaultCipher } from "../src/vault.js";
import { BullJobQueue, RedisEventBus, createRedis, startBullWorker } from "../src/queue.js";
import { CancelRegistry, createProcessor } from "../src/processor.js";
import { riskOf } from "../src/serverRoutes.js";
import { resolveTarget, SshError } from "../src/ssh.js";

const DB = process.env.TEST_DATABASE_URL;
const REDIS = process.env.TEST_REDIS_URL;
const SSH = process.env.TEST_SSH_HOST ? {
  host: process.env.TEST_SSH_HOST, port: Number(process.env.TEST_SSH_PORT ?? 22), user: process.env.TEST_SSH_USER!,
  password: process.env.TEST_SSH_PASSWORD!, authorizedKeys: process.env.TEST_SSH_AUTHORIZED_KEYS,
} : null;
const PW = "Sicheres-Passwort-2026!";

describe("Server Connect rules", () => {
  it("classifies risk and blocks internal addresses", async () => {
    expect(riskOf("rm -rf /var/www/old")).toBe("high");
    expect(riskOf("sudo reboot")).toBe("high");
    expect(riskOf("ufw allow 8080")).toBe("high");
    expect(riskOf("docker rm -f web")).toBe("high");
    expect(riskOf("apt-get install -y htop")).toBe("medium");
    expect(riskOf("systemctl restart nginx")).toBe("medium");
    expect(riskOf("docker compose up -d")).toBe("medium");
    expect(riskOf("uptime")).toBe("low");
    for (const h of ["127.0.0.1", "10.0.0.5", "192.168.1.2", "172.20.0.3", "169.254.169.254", "100.64.0.1", "::1", "fd00::1", "localhost"]) {
      await expect(resolveTarget(h, false), h).rejects.toBeInstanceOf(SshError);
    }
    expect(await resolveTarget("8.8.8.8", false)).toBe("8.8.8.8");
  });
});

describe.skipIf(!DB || !REDIS || !SSH)("Server Connect with a real SSH server (Postgres, Redis, sshd)", () => {
  async function setup() {
    const pool = new pg.Pool({ connectionString: DB! });
    await pool.query("DROP TABLE IF EXISTS system_settings, server_actions, servers, system_secrets, link_tickets, user_identities, vault_secrets, login_challenges, recovery_codes, sync_docs, login_codes, oauth_states, email_tokens, sync_messages, sync_threads, sessions, users, schema_migrations CASCADE");
    await pool.query("DROP SEQUENCE IF EXISTS sync_version_seq");
    const accounts = new PgAccountStore(pool);
    await accounts.migrate();
    const store = new PgJobStore(DB!);
    await store.migrate();
    const redis = createRedis(REDIS!);
    await redis.flushdb();
    const bus = new RedisEventBus(redis);
    const queue = new BullJobQueue(redis);
    const cipher = VaultCipher.forTests();
    const mailer = new CaptureMailer();
    const servers = accounts.serverStore();
    const app = await buildServer({
      config: { tokenHashes: [], RATE_LIMIT_PER_MINUTE: 10_000, SANDBOX_RUNTIME: "disabled", LLM_DAILY_BUDGET_USD: 0, NODE_ENV: "test",
        REGISTRATION: "open", PUBLIC_URL: "https://api.example.org", SMARTCODE_RELEASE: "test-release" },
      store, queue, bus, accounts, mailer, vault: cipher, servers,
    });
    // The worker (same code as in production; test SSH server is on localhost, so private addresses are allowed here).
    const processJob = createProcessor({
      config: { SANDBOX_RUNTIME: "disabled", LLM_DAILY_BUDGET_USD: 0 }, store, bus, sandbox: { run: async () => { throw new Error("no"); } },
      llmKeys: {}, servers: { servers, cipher: () => cipher, allowPrivate: true },
    }, new CancelRegistry());
    const worker = startBullWorker(createRedis(REDIS!), 2, (id) => processJob(id));
    const auth = (t: string) => ({ authorization: `Bearer ${t}` });
    const signUp = async (email: string, username: string) => {
      const r = await app.inject({ method: "POST", url: "/v1/auth/register", payload: { email, username, password: PW, acceptTerms: true, deviceName: "iPhone" } });
      const { token } = r.json() as { token: string };
      const code = [...mailer.sent].reverse().find((m) => m.kind === "verify" && m.to === email)?.text.match(/\n(\d{6})\n/)?.[1] ?? "";
      expect((await app.inject({ method: "POST", url: "/v1/auth/verify", headers: auth(token), payload: { code } })).statusCode).toBe(200);
      return token;
    };
    const close = async () => { await worker.close(); await app.close(); await queue.close(); await bus.close(); await redis.quit(); await store.close(); await pool.end(); };
    return { app, pool, store, auth, signUp, close, servers };
  }

  it("adds a server with a confirmed host key, reads real system data, and runs only approved actions", { timeout: 120_000 }, async () => {
    const t = await setup();
    try {
      const token = await t.signUp("anna@example.org", "anna");
      const other = await t.signUp("ben@example.org", "ben");
      const post = (url: string, payload: object, tk = token) => t.app.inject({ method: "POST", url, headers: t.auth(tk), payload });

      // Diagnostics: release, routes and schema.
      const diag = (await t.app.inject({ method: "GET", url: "/v1/diagnostics", headers: t.auth(token) })).json();
      expect(diag).toMatchObject({ release: "test-release", api: { serverConnect: true, identities: true }, database: { upToDate: true } });

      // 1. Draft with password, real connection test, host key shown.
      const created = await post("/v1/servers", { name: "Test-VPS", host: SSH!.host, port: SSH!.port, username: SSH!.user, authMethod: "password", secret: SSH!.password });
      expect(created.statusCode).toBe(201);
      const id = created.json().server.id as string;
      expect(created.body).not.toContain(SSH!.password);
      const { rows } = await t.pool.query("SELECT secret FROM servers WHERE id = $1", [id]);
      expect(rows[0].secret.startsWith("vault1.")).toBe(true);
      expect(rows[0].secret).not.toContain(SSH!.password);
      // Not saved yet: no information, no actions.
      expect((await post(`/v1/servers/${id}/inspect`, { op: "resources" })).statusCode).toBe(409);
      expect((await post(`/v1/servers/${id}/activate`, { name: "Test-VPS", hostKey: "SHA256:x" })).statusCode).toBe(409);
      const check = (await post(`/v1/servers/${id}/check`, {})).json();
      expect(check).toMatchObject({ ok: true, user: SSH!.user, hostKeyNew: true });
      expect(check.hostKey).toMatch(/^SHA256:[A-Za-z0-9+/]{43}$/);
      // Only the host key seen in the check can be confirmed.
      expect((await post(`/v1/servers/${id}/activate`, { name: "Test-VPS", hostKey: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" })).statusCode).toBe(409);
      const act = await post(`/v1/servers/${id}/activate`, { name: "Mein Test-VPS", hostKey: check.hostKey });
      expect(act.statusCode).toBe(200);
      const list = (await t.app.inject({ method: "GET", url: "/v1/servers", headers: t.auth(token) })).json().servers;
      expect(list).toHaveLength(1);
      expect(list[0]).toMatchObject({ name: "Mein Test-VPS", hostKey: check.hostKey, status: "active", lastCheckOk: true });
      expect(JSON.stringify(list)).not.toContain(SSH!.password);
      // Another account sees nothing of it.
      expect((await t.app.inject({ method: "GET", url: "/v1/servers", headers: t.auth(other) })).json().servers).toHaveLength(0);
      expect((await post(`/v1/servers/${id}/inspect`, { op: "resources" }, other)).statusCode).toBe(404);

      // 2. Real system information.
      const res = (await post(`/v1/servers/${id}/inspect`, { op: "resources" })).json();
      expect(res.ok).toBe(true);
      expect(res.result.cpus).toBeGreaterThan(0);
      expect(res.result.memory.total).toBeGreaterThan(100_000_000);
      expect(res.result.disks.length).toBeGreaterThan(0);
      const status = (await post(`/v1/servers/${id}/inspect`, { op: "status" })).json();
      expect(status.result.kernel).toMatch(/Linux/);
      expect(status.result.uptimeSeconds).toBeGreaterThan(0);
      const docker = (await post(`/v1/servers/${id}/inspect`, { op: "docker" })).json();
      expect(docker.ok).toBe(true);
      expect(Array.isArray(docker.result.containers)).toBe(true);   // empty with a reason when Docker is missing
      const marker = `/tmp/sc-read-${randomBytes(4).toString("hex")}.txt`;
      appendFileSync(marker, "Hallo vom Server\n");
      const files = (await post(`/v1/servers/${id}/inspect`, { op: "files", args: { path: "/tmp" } })).json();
      expect(files.result.entries.some((e: { name: string }) => marker.endsWith(e.name))).toBe(true);
      const dl = (await post(`/v1/servers/${id}/inspect`, { op: "download", args: { path: marker } })).json();
      expect(dl.result.text).toBe("Hallo vom Server\n");
      expect((await post(`/v1/servers/${id}/inspect`, { op: "logs", args: { name: "nginx; rm -rf /" } })).statusCode).toBe(502);

      // 3. A changing action: proposed, then rejected → nothing happens.
      const target = `/tmp/sc-action-${randomBytes(4).toString("hex")}`;
      const proposed = await post(`/v1/servers/${id}/actions`, { command: `touch ${target}`, reason: "Test" });
      expect(proposed.statusCode).toBe(201);
      expect(proposed.json().action).toMatchObject({ status: "pending", risk: "low" });
      const rejected = await post(`/v1/server-actions/${proposed.json().action.id}/reject`, {});
      expect(rejected.json().action.status).toBe("rejected");
      await new Promise((r) => setTimeout(r, 1500));
      expect(existsSync(target)).toBe(false);
      expect((await post(`/v1/server-actions/${proposed.json().action.id}/approve`, {})).statusCode).toBe(409);

      // 4. Approved by the owner → runs once as a persistent job, with real output and exit code.
      const cmd = `echo start; touch ${target}; echo fertig; exit 3`;
      const a2 = (await post(`/v1/servers/${id}/actions`, { command: cmd, reason: "Test" })).json().action;
      // Another account cannot approve it.
      expect((await post(`/v1/server-actions/${a2.id}/approve`, {}, other)).statusCode).toBe(409);
      const approved = (await post(`/v1/server-actions/${a2.id}/approve`, {})).json().action;
      expect(approved.status).toBe("approved");
      let done;
      for (let i = 0; i < 100; i++) {
        done = (await t.app.inject({ method: "GET", url: `/v1/server-actions/${a2.id}`, headers: t.auth(token) })).json().action;
        if (done.status === "done" || done.status === "failed") break;
        await new Promise((r) => setTimeout(r, 200));
      }
      expect(done.status).toBe("failed");          // exit code 3
      expect(done.result).toMatchObject({ kind: "command", exitCode: 3 });
      expect(done.result.stdout).toBe("start\nfertig\n");
      expect(existsSync(target)).toBe(true);
      // The job's output events can be read back later (app reopened).
      const events = (await t.app.inject({ method: "GET", url: `/v1/jobs/${approved.jobId}/events`, headers: t.auth(token) })).body;
      expect(events).toContain("fertig");
      // An approval runs at most once.
      expect((await post(`/v1/server-actions/${a2.id}/approve`, {})).statusCode).toBe(409);

      // 5. Changed content after approval is refused by the worker (approval bound to content).
      const a3 = (await post(`/v1/servers/${id}/actions`, { command: "echo harmless", reason: "" })).json().action;
      await t.pool.query("UPDATE server_actions SET command = $2 WHERE id = $1", [a3.id, `rm -f ${target}`]);
      await post(`/v1/server-actions/${a3.id}/approve`, {});
      await new Promise((r) => setTimeout(r, 2500));
      expect(existsSync(target)).toBe(true);
      const job3 = (await t.app.inject({ method: "GET", url: `/v1/server-actions/${a3.id}`, headers: t.auth(token) })).json().action;
      expect(job3.status).toBe("approved");   // never started
      // Files created over SSH belong to the SSH user (CI: another account) – cleanup is best effort.
      for (const f of [target, marker]) { try { rmSync(f, { force: true }); } catch { /* owned by the SSH user */ } }

      // 6. Upload over SFTP after approval.
      const up = `/tmp/sc-upload-${randomBytes(4).toString("hex")}.txt`;
      const a4 = (await post(`/v1/servers/${id}/actions`, { kind: "upload", path: up, content: "neue Datei\n" })).json().action;
      expect(a4.risk).toBe("medium");
      expect(existsSync(up)).toBe(false);
      await post(`/v1/server-actions/${a4.id}/approve`, {});
      for (let i = 0; i < 50 && !existsSync(up); i++) await new Promise((r) => setTimeout(r, 200));
      expect(existsSync(up)).toBe(true);
      try { rmSync(up, { force: true }); } catch { /* owned by the SSH user */ }

      // 7. A changed host key stops every connection.
      await t.pool.query("UPDATE servers SET host_key = 'SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA' WHERE id = $1", [id]);
      const bad = await post(`/v1/servers/${id}/inspect`, { op: "status" });
      expect(bad.statusCode).toBe(502);
      expect(bad.json().error).toMatch(/Host-Schlüssel/);
    } finally { await t.close(); }
  });

  it("creates a SmartCode key: the server accepts it once the public key is added", { timeout: 60_000 }, async () => {
    const t = await setup();
    try {
      const token = await t.signUp("key@example.org", "keyuser");
      const created = await t.app.inject({ method: "POST", url: "/v1/servers", headers: t.auth(token),
        payload: { name: "Key-VPS", host: SSH!.host, port: SSH!.port, username: SSH!.user, authMethod: "generated" } });
      const server = created.json().server;
      expect(server.publicKey).toMatch(/^ssh-ed25519 AAAA\S+ smartcode-keyuser$/);
      expect(created.body).not.toContain("PRIVATE KEY");
      const before = (await t.app.inject({ method: "POST", url: `/v1/servers/${server.id}/check`, headers: t.auth(token), payload: {} })).json();
      expect(before).toMatchObject({ ok: false });
      expect(before.error).toMatch(/Anmeldung abgelehnt/);
      if (!SSH!.authorizedKeys) return;
      appendFileSync(SSH!.authorizedKeys, `${server.publicKey}\n`);
      const after = (await t.app.inject({ method: "POST", url: `/v1/servers/${server.id}/check`, headers: t.auth(token), payload: {} })).json();
      expect(after).toMatchObject({ ok: true, user: SSH!.user });
      // Invalid private keys are rejected before anything is stored.
      const bad = await t.app.inject({ method: "POST", url: "/v1/servers", headers: t.auth(token),
        payload: { name: "x", host: SSH!.host, port: SSH!.port, username: SSH!.user, authMethod: "key", secret: "-----BEGIN OPENSSH PRIVATE KEY-----\nnope\n-----END OPENSSH PRIVATE KEY-----" } });
      expect(bad.statusCode).toBe(400);
    } finally { await t.close(); }
  });
});
