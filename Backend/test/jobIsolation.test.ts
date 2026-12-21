import { describe, expect, it } from "vitest";
import pg from "pg";
import { PgAccountStore } from "../src/accounts.js";
import { CaptureMailer } from "../src/mailer.js";
import { PgJobStore } from "../src/store.js";
import { buildServer } from "../src/server.js";
import { createToken } from "../src/security.js";
import { MemoryBus, MemoryQueue } from "./fakes.js";

const DB = process.env.TEST_DATABASE_URL;
const PW = "Sicheres-Passwort-2026!";

describe.skipIf(!DB)("job isolation between SmartCode accounts (Postgres)", () => {
  it("never shows, streams, pauses or cancels another account's jobs; the worker token sees all", async () => {
    const pool = new pg.Pool({ connectionString: DB! });
    await pool.query("DROP TABLE IF EXISTS system_settings, server_actions, servers, system_secrets, link_tickets, user_identities, vault_secrets, login_challenges, recovery_codes, sync_docs, login_codes, oauth_states, email_tokens, sync_messages, sync_threads, sessions, users, schema_migrations CASCADE");
    await pool.query("DROP SEQUENCE IF EXISTS sync_version_seq");
    await pool.query("DROP TABLE IF EXISTS job_events, llm_costs, jobs CASCADE");
    const accounts = new PgAccountStore(pool);
    await accounts.migrate();
    const store = new PgJobStore(DB!);
    await store.migrate();
    const mailer = new CaptureMailer();
    const admin = createToken();
    const app = await buildServer({
      config: { tokenHashes: [admin.hash], RATE_LIMIT_PER_MINUTE: 10_000, SANDBOX_RUNTIME: "disabled", LLM_DAILY_BUDGET_USD: 0, NODE_ENV: "test",
        REGISTRATION: "open", PUBLIC_URL: "https://api.example.org", RESEARCH_ENABLED: "true" },
      store, queue: new MemoryQueue(), bus: new MemoryBus(), accounts, mailer,
    });
    const auth = (t: string) => ({ authorization: `Bearer ${t}` });
    const signUp = async (email: string, username: string) => {
      const r = await app.inject({ method: "POST", url: "/v1/auth/register", payload: { email, username, password: PW, acceptTerms: true, deviceName: "iPhone" } });
      const { token } = r.json() as { token: string };
      const code = [...mailer.sent].reverse().find((m) => m.kind === "verify" && m.to === email)?.text.match(/\n(\d{6})\n/)?.[1] ?? "";
      expect((await app.inject({ method: "POST", url: "/v1/auth/verify", headers: auth(token), payload: { code } })).statusCode).toBe(200);
      return token;
    };
    try {
      const anna = await signUp("anna@example.org", "anna");
      const ben = await signUp("ben@example.org", "ben");
      const create = async (token: string, q: string) => {
        const r = await app.inject({ method: "POST", url: "/v1/jobs", headers: auth(token),
          payload: { type: "research.crawl", payload: { question: q, queries: [{ text: q }], maxPages: 5 } } });
        expect(r.statusCode, r.body).toBe(201);
        return (r.json() as { id: string }).id;
      };
      const annaJob = await create(anna, "Annas private Frage");
      const benJob = await create(ben, "Bens Frage");

      // Lists contain only the caller's own jobs.
      const annaList = (await app.inject({ method: "GET", url: "/v1/jobs", headers: auth(anna) })).json().jobs.map((j: { id: string }) => j.id);
      expect(annaList).toEqual([annaJob]);
      const benList = (await app.inject({ method: "GET", url: "/v1/jobs", headers: auth(ben) })).json().jobs.map((j: { id: string }) => j.id);
      expect(benList).toEqual([benJob]);

      // Another account's job is "not found" for every action.
      for (const [method, url] of [["GET", `/v1/jobs/${annaJob}`], ["GET", `/v1/jobs/${annaJob}/events`], ["POST", `/v1/jobs/${annaJob}/cancel`],
                                   ["POST", `/v1/jobs/${annaJob}/pause`], ["POST", `/v1/jobs/${annaJob}/resume`], ["GET", `/v1/jobs/${annaJob}/files/model.glb`]] as const) {
        const r = await app.inject({ method, url, headers: auth(ben) });
        expect(r.statusCode, `${method} ${url}`).toBe(404);
      }
      expect((await store.get(annaJob))?.status).toBe("waiting");
      // The owner reaches it; the response doesn't expose owner or payload.
      const own = await app.inject({ method: "GET", url: `/v1/jobs/${annaJob}`, headers: auth(anna) });
      expect(own.statusCode).toBe(200);
      expect(own.json().owner).toBeUndefined();
      expect(own.json().payload).toBeUndefined();
      // Percent-encoded spellings of the path are the same route – and need the same sign-in.
      for (const url of ["/%761/jobs", "/v%31/jobs", "/v1/%6aobs", `/%761/jobs/${annaJob}`, "/%761/health"]) {
        const r = await app.inject({ method: "GET", url });
        expect(r.statusCode, `anonymous GET ${url}`).toBe(401);
        expect(r.body).not.toContain(annaJob);
      }
      expect((await app.inject({ method: "POST", url: "/%761/jobs", payload: { type: "research.crawl", payload: { question: "x", queries: [{ text: "x" }], maxPages: 5 } } })).statusCode).toBe(401);
      expect((await app.inject({ method: "POST", url: `/%761/jobs/${annaJob}/cancel` })).statusCode).toBe(401);
      expect((await app.inject({ method: "GET", url: `/%761/jobs/${annaJob}`, headers: auth(ben) })).statusCode).toBe(404);
      // The server owner's worker token sees everything.
      const all = (await app.inject({ method: "GET", url: "/v1/jobs", headers: auth(admin.token) })).json().jobs.map((j: { id: string }) => j.id);
      expect(all.sort()).toEqual([annaJob, benJob].sort());
      // Anonymous: nothing.
      expect((await app.inject({ method: "GET", url: "/v1/jobs" })).statusCode).toBe(401);
    } finally {
      await app.close(); await store.close(); await pool.end();
    }
  });
});
