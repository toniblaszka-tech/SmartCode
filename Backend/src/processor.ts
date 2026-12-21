import type { Config } from "./config.js";
import type { JobStore } from "./store.js";
import type { EventBus } from "./queue.js";
import { blenderRunPayload, llmCompletePayload, researchCrawlPayload, sandboxExecPayload } from "./schemas.js";
import type { BlenderRunner } from "./blender.js";
import { runCrawl, safeFetch, type SearchProvider, type FetchResult } from "./research.js";
import { complete, estimateCost, estimateInputTokens, type LlmKeys } from "./llm.js";
import type { SandboxRunner } from "./sandbox.js";
import { redact } from "./security.js";
import { runServerJob, type ServerJobDeps } from "./serverJobs.js";

export interface ProcessorDeps {
  config: Pick<Config, "SANDBOX_RUNTIME" | "LLM_DAILY_BUDGET_USD">;
  store: JobStore;
  bus: EventBus;
  sandbox: Pick<SandboxRunner, "run">;
  llmKeys: LlmKeys;
  llm?: typeof complete;
  isCancelled?: (id: string) => Promise<boolean>;
  isPaused?: (id: string) => Promise<boolean>;
  /** Blender AI worker (job type blender.run); undefined = no Blender on this server. */
  blender?: { runner: Pick<BlenderRunner, "run">; concurrency?: number };
  /** Server Connect (job type server.ssh); undefined = not available in this process. */
  servers?: ServerJobDeps;
  /** DeepSearch crawler (job type research.crawl); undefined = disabled on this server. */
  research?: {
    providers: SearchProvider[];
    concurrency: number;
    maxPages: number;
    minHostIntervalMs?: number;
    fetchPage?: (url: string, signal: AbortSignal) => Promise<FetchResult>;
    sleep?: (ms: number) => Promise<void>;
  };
}

/** Tracks running jobs so cancel requests can abort them. */
export class CancelRegistry {
  private controllers = new Map<string, AbortController>();
  register(id: string) { const c = new AbortController(); this.controllers.set(id, c); return c; }
  release(id: string) { this.controllers.delete(id); }
  cancel(id: string) { this.controllers.get(id)?.abort(); }
  get size() { return this.controllers.size; }
}

/** Limits parallel Blender processes (CPU and memory heavy). */
class Semaphore {
  private queue: (() => void)[] = [];
  constructor(private free: number) {}
  async acquire() { if (this.free > 0) { this.free--; return; } await new Promise<void>((r) => this.queue.push(r)); }
  release() { const next = this.queue.shift(); if (next) next(); else this.free++; }
}

export function createProcessor(deps: ProcessorDeps, registry: CancelRegistry) {
  deps.bus.onCancel((id) => registry.cancel(id));
  const blenderSlots = new Semaphore(deps.blender?.concurrency ?? 1);

  const emit = async (id: string, kind: string, data: unknown) => {
    const e = await deps.store.addEvent(id, kind, data);
    await deps.bus.publish(id, e);
  };

  return async function process(id: string): Promise<void> {
    const job = await deps.store.get(id);
    if (!job) return; // deleted
    if (job.status === "cancelled" || job.status === "completed") return;
    if (deps.isCancelled && (await deps.isCancelled(id))) {
      await deps.store.update(id, { status: "cancelled" });
      await emit(id, "status", { status: "cancelled" });
      return;
    }

    const controller = registry.register(id);
    await deps.store.update(id, { status: "active", progress: 0, error: null });
    await emit(id, "status", { status: "active" });

    // Throttle log events to protect the database.
    let pending: string[] = [];
    let lastFlush = 0;
    const flushLogs = async (force = false) => {
      if (!pending.length) return;
      if (!force && Date.now() - lastFlush < 500) return;
      const lines = pending.slice(-200).map(redact);
      pending = [];
      lastFlush = Date.now();
      await emit(id, "log", { lines });
    };

    try {
      let result: unknown;
      if (job.type === "sandbox.exec") {
        if (deps.config.SANDBOX_RUNTIME !== "docker") throw new Error("Sandbox execution is disabled on this server");
        const payload = sandboxExecPayload.parse(job.payload);
        const r = await deps.sandbox.run(payload, controller.signal, (line) => { pending.push(line); void flushLogs(); });
        await flushLogs(true);
        result = { exitCode: r.exitCode, stdout: redact(r.stdout), stderr: redact(r.stderr), timedOut: r.timedOut, files: r.files };
        if (r.timedOut) throw Object.assign(new Error("Time limit exceeded"), { result });
      } else if (job.type === "llm.complete") {
        const payload = llmCompletePayload.parse(job.payload);
        const worstCase = estimateCost(payload.model, estimateInputTokens(payload), payload.maxOutputTokens);
        if (worstCase > payload.maxCostUSD) throw new Error(`Estimated cost $${worstCase.toFixed(3)} exceeds job limit $${payload.maxCostUSD}`);
        const spent = await deps.store.llmSpentToday();
        if (spent + worstCase > deps.config.LLM_DAILY_BUDGET_USD) {
          throw new Error(`Daily LLM budget reached ($${spent.toFixed(2)} / $${deps.config.LLM_DAILY_BUDGET_USD})`);
        }
        await deps.store.update(id, { progress: 0.1 });
        const r = await (deps.llm ?? complete)(payload, deps.llmKeys, controller.signal);
        await deps.store.recordLlmCost(id, r.estimatedCostUSD);
        result = r;
      } else if (job.type === "research.crawl") {
        if (!deps.research) throw new Error("DeepSearch is disabled on this server");
        const payload = researchCrawlPayload.parse(job.payload);
        payload.maxPages = Math.min(payload.maxPages, deps.research.maxPages);
        const isPaused = deps.isPaused;
        // Progress events carry only real counters from the crawler.
        let lastProgress = 0;
        const r = await runCrawl(payload, {
          providers: deps.research.providers,
          fetchPage: deps.research.fetchPage ?? ((url, signal) => safeFetch(url, signal)),
          concurrency: deps.research.concurrency,
          minHostIntervalMs: deps.research.minHostIntervalMs ?? 1000,
          isPaused: isPaused ? () => isPaused(id) : undefined,
          sleep: deps.research.sleep,
        }, controller.signal, (p) => {
          void emit(id, "research", p);
          const fraction = Math.min(0.99, p.fetched / Math.max(1, payload.maxPages));
          if (fraction - lastProgress >= 0.01) { lastProgress = fraction; void deps.store.update(id, { progress: fraction }); }
        });
        if (controller.signal.aborted) throw new Error("cancelled");
        result = r;
      } else if (job.type === "blender.run") {
        if (!deps.blender) throw new Error("Blender is not available on this server");
        const payload = blenderRunPayload.parse(job.payload);
        await emit(id, "blender", { phase: "queued", detail: "Waiting for a free Blender slot" });
        await blenderSlots.acquire();
        let r;
        // Phase events are stored one after another and all of them before the job is reported finished
        // (otherwise "completed" could overtake the last phases).
        let events: Promise<unknown> = Promise.resolve();
        try {
          // Progress comes only from Blender's own phase events (no timers).
          let lastProgress = 0;
          r = await deps.blender.runner.run(id, payload, controller.signal, (e) => {
            events = events.then(() => emit(id, "blender", e)).catch(() => undefined);
            if (typeof e.progress === "number" && e.progress - lastProgress >= 0.01) {
              lastProgress = e.progress;
              void deps.store.update(id, { progress: Math.min(0.99, e.progress) });
            }
          }, (line) => { pending.push(line); void flushLogs(); });
        } finally {
          blenderSlots.release();
          await events;
        }
        await flushLogs(true);
        const { log, ...summary } = r;
        result = { ...summary, log: log.slice(-40) };
        if (!r.ok) {
          throw Object.assign(new Error(r.error ? `${r.error.kind}: ${r.error.message}` : "Blender failed"), { result });
        }
      } else if (job.type === "server.ssh") {
        if (!deps.servers) throw new Error("Server Connect is not available on this worker");
        result = await runServerJob(job, deps.servers, (kind, data) => emit(id, kind, kind === "output" ? { text: redact((data as { text: string }).text) } : data), controller.signal);
      } else {
        throw new Error(`Unknown job type ${(job as { type: string }).type}`);
      }
      await deps.store.update(id, { status: "completed", progress: 1, result });
      await emit(id, "status", { status: "completed" });
    } catch (err) {
      await flushLogs(true);
      const cancelled = controller.signal.aborted;
      const message = redact(err instanceof Error ? err.message : String(err));
      const extra = (err as { result?: unknown }).result;
      await deps.store.update(id, { status: cancelled ? "cancelled" : "failed", error: cancelled ? "cancelled" : message, ...(extra ? { result: extra } : {}) });
      await emit(id, "status", { status: cancelled ? "cancelled" : "failed", error: cancelled ? undefined : message });
      if (!cancelled && job.type === "llm.complete") throw err; // let BullMQ retry transient LLM failures
    } finally {
      registry.release(id);
    }
  };
}
