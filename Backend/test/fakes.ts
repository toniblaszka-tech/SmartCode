// Test doubles — used only by the test suite, never in production code.
import { randomUUID } from "node:crypto";
import type { JobStore, JobEvent, JobRow } from "../src/store.js";
import type { EventBus, JobQueue, QueueCounts } from "../src/queue.js";
import type { JobRecord, JobType } from "../src/schemas.js";

export class MemoryStore implements JobStore {
  jobs = new Map<string, JobRow>();
  ev = new Map<string, JobEvent[]>();
  auditLog: string[] = [];
  llmCosts = 0;
  private seq = 0;
  async migrate() {}
  async create(type: JobType, payload: unknown, owner: string | null = null) {
    const now = new Date().toISOString();
    const row: JobRow = { id: randomUUID(), type, status: "waiting", progress: 0, error: null, result: null, payload, owner, createdAt: now, updatedAt: now };
    this.jobs.set(row.id, row);
    const { payload: _p, owner: _o, ...rec } = row;
    return rec;
  }
  async get(id: string) { return this.jobs.get(id) ?? null; }
  async list(_limit = 50, owner?: string) {
    return [...this.jobs.values()].filter((j) => !owner || j.owner === owner).map(({ payload: _p, owner: _o, ...r }) => r as JobRecord);
  }
  async update(id: string, patch: Partial<JobRecord>) { const j = this.jobs.get(id); if (j) Object.assign(j, patch); }
  async addEvent(id: string, kind: string, data: unknown) {
    const e = { id: ++this.seq, kind, data, at: new Date().toISOString() };
    this.ev.set(id, [...(this.ev.get(id) ?? []), e]);
    return e;
  }
  async events(id: string, afterId = 0) { return (this.ev.get(id) ?? []).filter((e) => e.id > afterId); }
  async audit(actor: string, action: string, detail = "") { this.auditLog.push(`${actor} ${action} ${detail}`); }
  async llmSpentToday() { return this.llmCosts; }
  async recordLlmCost(_id: string, usd: number) { this.llmCosts += usd; }
  async close() {}
}

export class MemoryQueue implements JobQueue {
  added: string[] = [];
  waiting = new Set<string>();
  async add(id: string) { this.added.push(id); this.waiting.add(id); }
  async removeWaiting(id: string) { return this.waiting.delete(id); }
  async counts(): Promise<QueueCounts> { return { waiting: this.waiting.size, active: 0, completed: 0, failed: 0 }; }
  async close() {}
}

export class MemoryBus implements EventBus {
  published: { id: string; e: unknown }[] = [];
  cancelled: string[] = [];
  private listeners = new Map<string, Set<(e: unknown) => void>>();
  private cancelListeners: ((id: string) => void)[] = [];
  async publish(id: string, e: unknown) { this.published.push({ id, e }); this.listeners.get(id)?.forEach((l) => l(e)); }
  subscribe(id: string, l: (e: unknown) => void) {
    const s = this.listeners.get(id) ?? new Set(); s.add(l); this.listeners.set(id, s);
    return () => s.delete(l);
  }
  async requestCancel(id: string) { this.cancelled.push(id); this.cancelListeners.forEach((l) => l(id)); }
  onCancel(l: (id: string) => void) { this.cancelListeners.push(l); }
  paused = new Set<string>();
  async setPaused(id: string, p: boolean) { if (p) this.paused.add(id); else this.paused.delete(id); }
  async isPaused(id: string) { return this.paused.has(id); }
  async isCancelled(id: string) { return this.cancelled.includes(id); }
  async close() {}
}
