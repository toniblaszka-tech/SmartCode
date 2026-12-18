import { Queue, Worker, type Job } from "bullmq";
import { Redis } from "ioredis";
import type { JobType } from "./schemas.js";

export const QUEUE_NAME = "smartcode-jobs";
/** Blender jobs have their own queue: only workers with Blender take them (others never fail them). */
export const BLENDER_QUEUE_NAME = "smartcode-blender";
export const queueFor = (type: JobType) => (type === "blender.run" ? BLENDER_QUEUE_NAME : QUEUE_NAME);
const EVENT_PREFIX = "smartcode:job:";
const CANCEL_CHANNEL = "smartcode:cancel";

export interface QueueCounts { waiting: number; active: number; completed: number; failed: number }

/** Queue port. */
export interface JobQueue {
  add(id: string, type: JobType): Promise<void>;
  /** Removes a waiting job. Returns true if it was removed before starting. */
  removeWaiting(id: string): Promise<boolean>;
  counts(): Promise<QueueCounts>;
  close(): Promise<void>;
}

/** Event bus port: progress events + cancellation signals across processes. */
export interface EventBus {
  publish(jobId: string, event: unknown): Promise<void>;
  subscribe(jobId: string, listener: (event: unknown) => void): () => void;
  requestCancel(jobId: string): Promise<void>;
  onCancel(listener: (jobId: string) => void): void;
  /** Pause/resume (DeepSearch); jobs poll `isPaused`. */
  setPaused(jobId: string, paused: boolean): Promise<void>;
  isPaused(jobId: string): Promise<boolean>;
  close(): Promise<void>;
}

export class BullJobQueue implements JobQueue {
  private readonly main: Queue;
  private readonly blender: Queue;
  private readonly queues: Queue[];
  constructor(private readonly connection: Redis) {
    this.main = new Queue(QUEUE_NAME, { connection });
    this.blender = new Queue(BLENDER_QUEUE_NAME, { connection });
    this.queues = [this.main, this.blender];
  }

  private queue(type: JobType) { return queueFor(type) === QUEUE_NAME ? this.main : this.blender; }

  async add(id: string, type: JobType) {
    await this.queue(type).add(type, { id }, {
      jobId: id,
      attempts: type === "llm.complete" ? 2 : 1,
      backoff: { type: "exponential", delay: 5_000 },
      removeOnComplete: { age: 7 * 24 * 3600, count: 1000 },
      removeOnFail: { age: 14 * 24 * 3600 },
    });
  }

  async removeWaiting(id: string) {
    let job: Job | undefined;
    for (const q of this.queues) { job = await q.getJob(id); if (job) break; }
    if (!job) return false;
    const state = await job.getState();
    if (state === "waiting" || state === "delayed" || state === "prioritized") {
      await job.remove();
      return true;
    }
    return false;
  }

  async counts() {
    const all = await Promise.all(this.queues.map((q) => q.getJobCounts("waiting", "active", "completed", "failed")));
    const sum = (k: string) => all.reduce((n, c) => n + (c[k] ?? 0), 0);
    return { waiting: sum("waiting"), active: sum("active"), completed: sum("completed"), failed: sum("failed") };
  }

  async close() { await Promise.all(this.queues.map((q) => q.close())); }
}

export class RedisEventBus implements EventBus {
  private sub: Redis;
  private listeners = new Map<string, Set<(e: unknown) => void>>();
  private cancelListeners: ((id: string) => void)[] = [];

  constructor(private readonly pub: Redis) {
    this.sub = pub.duplicate();
    void this.sub.psubscribe(`${EVENT_PREFIX}*`);
    void this.sub.subscribe(CANCEL_CHANNEL);
    this.sub.on("pmessage", (_p, channel, message) => {
      const id = channel.slice(EVENT_PREFIX.length);
      const set = this.listeners.get(id);
      if (!set) return;
      let parsed: unknown;
      try { parsed = JSON.parse(message); } catch { return; }
      for (const l of set) l(parsed);
    });
    this.sub.on("message", (channel, message) => {
      if (channel === CANCEL_CHANNEL) for (const l of this.cancelListeners) l(message);
    });
  }

  async publish(jobId: string, event: unknown) {
    await this.pub.publish(EVENT_PREFIX + jobId, JSON.stringify(event));
  }

  subscribe(jobId: string, listener: (event: unknown) => void) {
    const set = this.listeners.get(jobId) ?? new Set();
    set.add(listener);
    this.listeners.set(jobId, set);
    return () => {
      set.delete(listener);
      if (set.size === 0) this.listeners.delete(jobId);
    };
  }

  async requestCancel(jobId: string) {
    await this.pub.set(`smartcode:cancelled:${jobId}`, "1", "EX", 3600);
    await this.pub.publish(CANCEL_CHANNEL, jobId);
  }

  onCancel(listener: (jobId: string) => void) { this.cancelListeners.push(listener); }

  async isCancelled(jobId: string) { return (await this.pub.get(`smartcode:cancelled:${jobId}`)) === "1"; }

  async setPaused(jobId: string, paused: boolean) {
    if (paused) await this.pub.set(`smartcode:paused:${jobId}`, "1", "EX", 6 * 3600);
    else await this.pub.del(`smartcode:paused:${jobId}`);
  }

  async isPaused(jobId: string) { return (await this.pub.get(`smartcode:paused:${jobId}`)) === "1"; }

  async close() { await this.sub.quit(); }
}

export function createRedis(url: string): Redis {
  // BullMQ requires maxRetriesPerRequest = null for blocking connections.
  return new Redis(url, { maxRetriesPerRequest: null });
}

export function startBullWorker(connection: Redis, concurrency: number,
                                handler: (id: string, attempt: number) => Promise<void>, queueName = QUEUE_NAME): Worker {
  return new Worker(queueName, async (job: Job<{ id: string }>) => handler(job.data.id, job.attemptsMade + 1), {
    connection,
    concurrency,
    // Stalled jobs (crashed worker) are moved back to waiting automatically.
    stalledInterval: 30_000,
    maxStalledCount: 1,
  });
}
