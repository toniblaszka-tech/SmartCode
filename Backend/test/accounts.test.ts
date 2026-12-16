import { describe, expect, it } from "vitest";
import { randomUUID } from "node:crypto";
import pg from "pg";
import { hashPassword, verifyPassword, PgAccountStore } from "../src/accounts.js";
import { PgJobStore } from "../src/store.js";
import { buildServer } from "../src/server.js";

describe("password hashing", () => {
  it("verifies the right password only", async () => {
    const h = await hashPassword("correct horse battery");
    expect(h.startsWith("scrypt$")).toBe(true);
    expect(await verifyPassword("correct horse battery", h)).toBe(true);
    expect(await verifyPassword("wrong password!!", h)).toBe(false);
  });
});

const DB = process.env.TEST_DATABASE_URL;

describe.skipIf(!DB)("accounts + sync (Postgres)", () => {
  async function setup(registration: "open" | "first-user-only" = "open") {
    const pool = new pg.Pool({ connectionString: DB! });
    await pool.query("DROP TABLE IF EXISTS sync_messages, sync_threads, sessions, users CASCADE");
    const accounts = new PgAccountStore(pool);
    await accounts.migrate();
    const store = new PgJobStore(DB!);
    await store.migrate();
    const app = await buildServer({
      config: { tokenHashes: [], RATE_LIMIT_PER_MINUTE: 1000, SANDBOX_RUNTIME: "disabled", LLM_DAILY_BUDGET_USD: 0, NODE_ENV: "test", REGISTRATION: registration },
      store, queue: null, bus: null, accounts,
    });
    const close = async () => { await app.close(); await store.close(); await pool.end(); };
    return { app, close };
  }

  const now = () => new Date().toISOString();

  it("registers, logs in, syncs between two devices and isolates users", async () => {
    const { app, close } = await setup();
    const reg = await app.inject({ method: "POST", url: "/v1/auth/register", payload: { email: "Toni@Example.com", password: "supersecret123" } });
    expect(reg.statusCode).toBe(201);
    const phone = reg.json().token as string;
    expect(phone.startsWith("scs_")).toBe(true);

    const bad = await app.inject({ method: "POST", url: "/v1/auth/login", payload: { email: "toni@example.com", password: "wrongpassword1" } });
    expect(bad.statusCode).toBe(401);
    const login = await app.inject({ method: "POST", url: "/v1/auth/login", payload: { email: "toni@example.com", password: "supersecret123", deviceName: "PC" } });
    expect(login.statusCode).toBe(200);
    const pc = login.json().token as string;

    // Phone pushes a chat
    const threadId = randomUUID(), msgId = randomUUID();
    const t0 = now();
    const push = await app.inject({ method: "POST", url: "/v1/sync/push", headers: { authorization: `Bearer ${phone}` }, payload: {
      threads: [{ id: threadId, title: "Hallo", pinned: false, archived: false, selection: "auto", createdAt: t0, updatedAt: t0, deleted: false }],
      messages: [{ id: msgId, threadId, role: "user", text: "Hi from phone", modelName: null, provider: null, createdAt: t0, updatedAt: t0, deleted: false }],
    } });
    expect(push.statusCode).toBe(200);

    // PC pulls it
    const pull = await app.inject({ method: "GET", url: "/v1/sync/changes?since=0", headers: { authorization: `Bearer ${pc}` } });
    const changes = pull.json();
    expect(changes.threads.map((t: any) => t.title)).toEqual(["Hallo"]);
    expect(changes.messages.map((m: any) => m.text)).toEqual(["Hi from phone"]);
    const cursor = changes.cursor;

    // Older update loses (last write wins), newer wins
    const old = new Date(Date.now() - 60_000).toISOString();
    await app.inject({ method: "POST", url: "/v1/sync/push", headers: { authorization: `Bearer ${pc}` }, payload: {
      threads: [{ id: threadId, title: "Stale", pinned: false, archived: false, selection: "auto", createdAt: t0, updatedAt: old, deleted: false }] } });
    const later = new Date(Date.now() + 1000).toISOString();
    await app.inject({ method: "POST", url: "/v1/sync/push", headers: { authorization: `Bearer ${pc}` }, payload: {
      threads: [{ id: threadId, title: "Renamed on PC", pinned: true, archived: false, selection: "auto", createdAt: t0, updatedAt: later, deleted: false }] } });
    const pull2 = (await app.inject({ method: "GET", url: `/v1/sync/changes?since=${cursor}`, headers: { authorization: `Bearer ${phone}` } })).json();
    expect(pull2.threads).toHaveLength(1);
    expect(pull2.threads[0]).toMatchObject({ title: "Renamed on PC", pinned: true });

    // Another user sees nothing and cannot overwrite
    const other = (await app.inject({ method: "POST", url: "/v1/auth/register", payload: { email: "eve@example.com", password: "evepassword12" } })).json().token;
    const evePull = (await app.inject({ method: "GET", url: "/v1/sync/changes?since=0", headers: { authorization: `Bearer ${other}` } })).json();
    expect(evePull.threads).toHaveLength(0);
    const far = new Date(Date.now() + 60_000).toISOString();
    await app.inject({ method: "POST", url: "/v1/sync/push", headers: { authorization: `Bearer ${other}` }, payload: {
      threads: [{ id: threadId, title: "hacked", pinned: false, archived: false, selection: "auto", createdAt: t0, updatedAt: far, deleted: false }] } });
    const check = (await app.inject({ method: "GET", url: "/v1/sync/changes?since=0", headers: { authorization: `Bearer ${phone}` } })).json();
    expect(check.threads[0].title).toBe("Renamed on PC");

    // Deleting a thread tombstones its messages
    const del = new Date(Date.now() + 2000).toISOString();
    await app.inject({ method: "POST", url: "/v1/sync/push", headers: { authorization: `Bearer ${phone}` }, payload: {
      threads: [{ id: threadId, title: "Renamed on PC", pinned: true, archived: false, selection: "auto", createdAt: t0, updatedAt: del, deleted: true }] } });
    const after = (await app.inject({ method: "GET", url: "/v1/sync/changes?since=0", headers: { authorization: `Bearer ${pc}` } })).json();
    expect(after.threads[0].deleted).toBe(true);
    expect(after.messages[0]).toMatchObject({ deleted: true, text: "" });

    // Logout invalidates the session
    await app.inject({ method: "POST", url: "/v1/auth/logout", headers: { authorization: `Bearer ${pc}` } });
    expect((await app.inject({ method: "GET", url: "/v1/me", headers: { authorization: `Bearer ${pc}` } })).statusCode).toBe(401);
    // Job API without queue answers 503 for signed-in users
    expect((await app.inject({ method: "POST", url: "/v1/jobs", headers: { authorization: `Bearer ${phone}` }, payload: {} })).statusCode).toBe(503);
    await close();
  });

  it("first-user-only closes registration after the owner signed up", async () => {
    const { app, close } = await setup("first-user-only");
    expect((await app.inject({ method: "GET", url: "/v1/auth/status" })).json().registration).toBe("open");
    expect((await app.inject({ method: "POST", url: "/v1/auth/register", payload: { email: "owner@example.com", password: "ownerpassword1" } })).statusCode).toBe(201);
    expect((await app.inject({ method: "POST", url: "/v1/auth/register", payload: { email: "x@example.com", password: "xpassword1234" } })).statusCode).toBe(403);
    expect((await app.inject({ method: "GET", url: "/v1/auth/status" })).json().registration).toBe("closed");
    await close();
  });
});
