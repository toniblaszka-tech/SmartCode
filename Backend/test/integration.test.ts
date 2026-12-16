import { describe, expect, it } from "vitest";
import { PgJobStore } from "../src/store.js";
import { BullJobQueue, RedisEventBus, createRedis, startBullWorker } from "../src/queue.js";
import { buildServer } from "../src/server.js";
import { CancelRegistry, createProcessor } from "../src/processor.js";
import { createToken } from "../src/security.js";

// Runs against real PostgreSQL + Redis when TEST_DATABASE_URL and TEST_REDIS_URL are set.
const DB = process.env.TEST_DATABASE_URL;
const REDIS = process.env.TEST_REDIS_URL;

describe.skipIf(!DB || !REDIS)("integration: Postgres + Redis + BullMQ", () => {
  it("runs a job end to end with SSE progress", async () => {
    const store = new PgJobStore(DB!);
    await store.migrate();
    await store.migrate(); // idempotent
    const redis = createRedis(REDIS!);
    await redis.flushdb();
    const bus = new RedisEventBus(redis);
    const queue = new BullJobQueue(redis);
    const { token, hash } = createToken();
    const config = { tokenHashes: [hash], RATE_LIMIT_PER_MINUTE: 1000, SANDBOX_RUNTIME: "docker" as const, LLM_DAILY_BUDGET_USD: 0, NODE_ENV: "test" as const };
    const app = await buildServer({ config, store, queue, bus });
    await app.listen({ port: 0, host: "127.0.0.1" });
    const port = (app.server.address() as { port: number }).port;

    const processJob = createProcessor({
      config, store, bus, llmKeys: {},
      sandbox: { run: async (_p, _s, log) => { log("building"); log("done"); return { exitCode: 0, stdout: "ok", stderr: "", timedOut: false, files: [] }; } },
      isCancelled: (id) => bus.isCancelled(id),
    }, new CancelRegistry());
    const workerConn = createRedis(REDIS!);
    const worker = startBullWorker(workerConn, 1, (id) => processJob(id));

    const res = await fetch(`http://127.0.0.1:${port}/v1/jobs`, {
      method: "POST",
      headers: { authorization: `Bearer ${token}`, "content-type": "application/json" },
      body: JSON.stringify({ type: "sandbox.exec", payload: { image: "alpine:3.20", commands: ["echo hi"] } }),
    });
    expect(res.status).toBe(201);
    const { id } = (await res.json()) as { id: string };

    // Read SSE until completed.
    const sse = await fetch(`http://127.0.0.1:${port}/v1/jobs/${id}/events`, { headers: { authorization: `Bearer ${token}` } });
    const reader = sse.body!.getReader();
    let text = "";
    const deadline = Date.now() + 15_000;
    while (!text.includes('"status":"completed"') && Date.now() < deadline) {
      const { value, done } = await reader.read();
      if (done) break;
      text += new TextDecoder().decode(value);
    }
    await reader.cancel();
    expect(text).toContain("event: log");
    expect(text).toContain('"status":"completed"');

    const job = await store.get(id);
    expect(job?.status).toBe("completed");
    expect(await queue.counts()).toMatchObject({ active: 0 });

    await worker.close();
    await workerConn.quit();
    await app.close();
    await queue.close();
    await bus.close();
    await redis.quit();
    await store.close();
  });
});
