import type { Config } from "./config.js";
import type { JobStore } from "./store.js";
import type { EventBus } from "./queue.js";
import { llmCompletePayload, sandboxExecPayload } from "./schemas.js";
import { complete, estimateCost, estimateInputTokens, type LlmKeys } from "./llm.js";
import type { SandboxRunner } from "./sandbox.js";
import { redact } from "./security.js";

export interface ProcessorDeps {
  config: Pick<Config, "SANDBOX_RUNTIME" | "LLM_DAILY_BUDGET_USD">;
  store: JobStore;
  bus: EventBus;
  sandbox: Pick<SandboxRunner, "run">;
  llmKeys: LlmKeys;
  llm?: typeof complete;
  isCancelled?: (id: string) => Promise<boolean>;
}

/** Tracks running jobs so cancel requests can abort them. */
export class CancelRegistry {
  private controllers = new Map<string, AbortController>();
  register(id: string) { const c = new AbortController(); this.controllers.set(id, c); return c; }
  release(id: string) { this.controllers.delete(id); }
  cancel(id: string) { this.controllers.get(id)?.abort(); }
  get size() { return this.controllers.size; }
}

export function createProcessor(deps: ProcessorDeps, registry: CancelRegistry) {
  deps.bus.onCancel((id) => registry.cancel(id));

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
