import { describe, expect, it, beforeEach } from "vitest";
import { buildServer } from "../src/server.js";
import { createToken } from "../src/security.js";
import { CancelRegistry, createProcessor } from "../src/processor.js";
import { MemoryBus, MemoryQueue, MemoryStore } from "./fakes.js";

const { token, hash } = createToken();
const auth = { authorization: `Bearer ${token}` };

function setup(overrides: Partial<{ SANDBOX_RUNTIME: "docker" | "disabled"; LLM_DAILY_BUDGET_USD: number }> = {}) {
  const store = new MemoryStore();
  const queue = new MemoryQueue();
  const bus = new MemoryBus();
  const config = { tokenHashes: [hash], RATE_LIMIT_PER_MINUTE: 1000, SANDBOX_RUNTIME: "docker" as const, LLM_DAILY_BUDGET_USD: 0, NODE_ENV: "test" as const, ...overrides };
  return { store, queue, bus, config };
}

describe("API", () => {
  let ctx: ReturnType<typeof setup>;
  beforeEach(() => { ctx = setup(); });

  it("rejects missing or wrong tokens", async () => {
    const app = await buildServer(ctx);
    expect((await app.inject({ method: "GET", url: "/v1/health" })).statusCode).toBe(401);
    expect((await app.inject({ method: "GET", url: "/v1/health", headers: { authorization: "Bearer " + "x".repeat(40) } })).statusCode).toBe(401);
    expect((await app.inject({ method: "GET", url: "/healthz" })).statusCode).toBe(200);
  });

  it("reports health with queue stats", async () => {
    const app = await buildServer(ctx);
    const res = await app.inject({ method: "GET", url: "/v1/health", headers: auth });
    expect(res.statusCode).toBe(200);
    expect(res.json()).toMatchObject({ status: "ok", queue: { waiting: 0 } });
  });

  it("creates, reads and cancels a job", async () => {
    const app = await buildServer(ctx);
    const created = await app.inject({ method: "POST", url: "/v1/jobs", headers: auth,
      payload: { type: "sandbox.exec", payload: { image: "node:22-alpine", commands: ["node -v"] } } });
    expect(created.statusCode).toBe(201);
    const id = created.json().id;
    expect(ctx.queue.added).toEqual([id]);
    const got = await app.inject({ method: "GET", url: `/v1/jobs/${id}`, headers: auth });
    expect(got.json()).toMatchObject({ id, status: "waiting" });
    expect(got.json().payload).toBeUndefined();
    const cancel = await app.inject({ method: "POST", url: `/v1/jobs/${id}/cancel`, headers: auth });
    expect(cancel.statusCode).toBe(200);
    expect((await ctx.store.get(id))?.status).toBe("cancelled");
    expect(ctx.store.auditLog.some((l) => l.includes("job.cancel"))).toBe(true);
  });

  it("validates input", async () => {
    const app = await buildServer(ctx);
    const res = await app.inject({ method: "POST", url: "/v1/jobs", headers: auth,
      payload: { type: "sandbox.exec", payload: { image: "x", commands: ["ls"], files: [{ path: "/etc/passwd", content: "" }] } } });
    expect(res.statusCode).toBe(400);
  });

  it("keeps LLM jobs disabled unless a budget is configured", async () => {
    const app = await buildServer(ctx);
    const res = await app.inject({ method: "POST", url: "/v1/jobs", headers: auth,
      payload: { type: "llm.complete", payload: { provider: "anthropic", model: "claude-haiku", messages: [{ role: "user", content: "hi" }] } } });
    expect(res.statusCode).toBe(403);
  });

  it("returns 503 for sandbox jobs when the runtime is disabled", async () => {
    const app = await buildServer(setup({ SANDBOX_RUNTIME: "disabled" }));
    const res = await app.inject({ method: "POST", url: "/v1/jobs", headers: auth,
      payload: { type: "sandbox.exec", payload: { image: "node:22-alpine", commands: ["ls"] } } });
    expect(res.statusCode).toBe(503);
  });
});

describe("processor", () => {
  it("completes a sandbox job and stores redacted output", async () => {
    const ctx = setup();
    const job = await ctx.store.create("sandbox.exec", { image: "alpine:3.20", commands: ["echo"], files: [], timeoutSeconds: 10 });
    const run = createProcessor({
      config: ctx.config, store: ctx.store, bus: ctx.bus, llmKeys: {},
      sandbox: { run: async (_p, _s, log) => { log("line sk-secretsecretsecret"); return { exitCode: 0, stdout: "ok", stderr: "", timedOut: false, files: [] }; } },
    }, new CancelRegistry());
    await run(job.id);
    const done = await ctx.store.get(job.id);
    expect(done?.status).toBe("completed");
    const logEvent = (await ctx.store.events(job.id)).find((e) => e.kind === "log");
    expect(JSON.stringify(logEvent)).not.toContain("sk-secret");
  });

  it("cancels a running job", async () => {
    const ctx = setup();
    const job = await ctx.store.create("sandbox.exec", { image: "alpine:3.20", commands: ["sleep"], files: [], timeoutSeconds: 10 });
    const registry = new CancelRegistry();
    const run = createProcessor({
      config: ctx.config, store: ctx.store, bus: ctx.bus, llmKeys: {},
      sandbox: { run: (_p, signal) => new Promise((_res, rej) => signal.addEventListener("abort", () => rej(new Error("cancelled")))) },
    }, registry);
    const p = run(job.id);
    await new Promise((r) => setTimeout(r, 20));
    await ctx.bus.requestCancel(job.id);
    await p;
    expect((await ctx.store.get(job.id))?.status).toBe("cancelled");
  });

  it("enforces the daily LLM budget before calling the provider", async () => {
    const ctx = setup({ LLM_DAILY_BUDGET_USD: 0.001 });
    const job = await ctx.store.create("llm.complete", { provider: "anthropic", model: "claude-opus", messages: [{ role: "user", content: "x".repeat(4000) }], maxOutputTokens: 4000, maxCostUSD: 5 });
    let called = false;
    const run = createProcessor({
      config: ctx.config, store: ctx.store, bus: ctx.bus, llmKeys: { anthropic: "k" },
      sandbox: { run: async () => { throw new Error("unused"); } },
      llm: async () => { called = true; throw new Error("should not be called"); },
    }, new CancelRegistry());
    await expect(run(job.id)).rejects.toThrow(/budget/);
    expect(called).toBe(false);
    expect((await ctx.store.get(job.id))?.status).toBe("failed");
  });
});
