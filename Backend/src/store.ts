import pg from "pg";
import type { JobRecord, JobStatus, JobType } from "./schemas.js";
import { redact } from "./security.js";

export interface JobEvent { id: number; kind: string; data: unknown; at: string }
/** `owner`: "user:<id>" for jobs of a SmartCode account; null for jobs created with a worker token (server owner). */
export interface JobRow extends JobRecord { payload: unknown; owner?: string | null }

/** Persistence port (PostgreSQL in production; tests use a fake). */
export interface JobStore {
  migrate(): Promise<void>;
  create(type: JobType, payload: unknown, owner?: string | null): Promise<JobRecord>;
  get(id: string): Promise<JobRow | null>;
  /** `owner` set: only that owner's jobs (SmartCode accounts never see other accounts' jobs). */
  list(limit: number, owner?: string): Promise<JobRecord[]>;
  update(id: string, patch: Partial<Pick<JobRecord, "status" | "progress" | "error" | "result">>): Promise<void>;
  addEvent(id: string, kind: string, data: unknown): Promise<JobEvent>;
  events(id: string, afterId?: number): Promise<JobEvent[]>;
  audit(actor: string, action: string, detail?: string): Promise<void>;
  llmSpentToday(): Promise<number>;
  recordLlmCost(jobId: string, usd: number): Promise<void>;
  close(): Promise<void>;
}

const MIGRATIONS = [
  `CREATE TABLE IF NOT EXISTS jobs (
     id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
     type TEXT NOT NULL,
     status TEXT NOT NULL DEFAULT 'waiting',
     progress REAL NOT NULL DEFAULT 0,
     payload JSONB NOT NULL,
     result JSONB,
     error TEXT,
     created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
     updated_at TIMESTAMPTZ NOT NULL DEFAULT now())`,
  `CREATE INDEX IF NOT EXISTS jobs_created_idx ON jobs (created_at DESC)`,
  `CREATE TABLE IF NOT EXISTS job_events (
     id BIGSERIAL PRIMARY KEY,
     job_id UUID NOT NULL REFERENCES jobs(id) ON DELETE CASCADE,
     kind TEXT NOT NULL,
     data JSONB,
     at TIMESTAMPTZ NOT NULL DEFAULT now())`,
  `CREATE INDEX IF NOT EXISTS job_events_job_idx ON job_events (job_id, id)`,
  `CREATE TABLE IF NOT EXISTS audit_log (
     id BIGSERIAL PRIMARY KEY,
     at TIMESTAMPTZ NOT NULL DEFAULT now(),
     actor TEXT NOT NULL,
     action TEXT NOT NULL,
     detail TEXT)`,
  `CREATE TABLE IF NOT EXISTS llm_costs (
     id BIGSERIAL PRIMARY KEY,
     job_id UUID REFERENCES jobs(id) ON DELETE SET NULL,
     usd NUMERIC(12,6) NOT NULL,
     at TIMESTAMPTZ NOT NULL DEFAULT now())`,
  // Jobs belong to a SmartCode account ("user:<id>") or to the server owner (worker token, NULL).
  `ALTER TABLE jobs ADD COLUMN IF NOT EXISTS owner TEXT`,
  `CREATE INDEX IF NOT EXISTS jobs_owner_idx ON jobs (owner, created_at DESC)`,
];

function toRecord(r: any): JobRow {
  return {
    id: r.id,
    type: r.type,
    status: r.status as JobStatus,
    progress: Number(r.progress),
    error: r.error,
    result: r.result,
    payload: r.payload,
    owner: r.owner ?? null,
    createdAt: new Date(r.created_at).toISOString(),
    updatedAt: new Date(r.updated_at).toISOString(),
  };
}

export class PgJobStore implements JobStore {
  private pool: pg.Pool;
  constructor(databaseUrl: string) {
    this.pool = new pg.Pool({ connectionString: databaseUrl, max: 10 });
  }

  async migrate() {
    const client = await this.pool.connect();
    try {
      await client.query("SELECT pg_advisory_lock(424242)");
      for (const m of MIGRATIONS) await client.query(m);
    } finally {
      await client.query("SELECT pg_advisory_unlock(424242)").catch(() => {});
      client.release();
    }
  }

  async create(type: JobType, payload: unknown, owner: string | null = null) {
    const { rows } = await this.pool.query("INSERT INTO jobs (type, payload, owner) VALUES ($1, $2, $3) RETURNING *", [type, payload, owner]);
    const { payload: _p, owner: _o, ...rec } = toRecord(rows[0]);
    return rec;
  }

  async get(id: string) {
    if (!/^[0-9a-f-]{36}$/i.test(id)) return null;
    const { rows } = await this.pool.query("SELECT * FROM jobs WHERE id = $1", [id]);
    return rows[0] ? toRecord(rows[0]) : null;
  }

  async list(limit: number, owner?: string) {
    const n = Math.min(Math.max(limit, 1), 200);
    const { rows } = owner
      ? await this.pool.query(
        "SELECT id, type, status, progress, error, result, created_at, updated_at, NULL AS payload FROM jobs WHERE owner = $2 ORDER BY created_at DESC LIMIT $1",
        [n, owner])
      : await this.pool.query(
        "SELECT id, type, status, progress, error, result, created_at, updated_at, NULL AS payload FROM jobs ORDER BY created_at DESC LIMIT $1", [n]);
    return rows.map((r) => { const { payload: _p, owner: _o, ...rec } = toRecord(r); return rec; });
  }

  async update(id: string, patch: Partial<Pick<JobRecord, "status" | "progress" | "error" | "result">>) {
    const sets: string[] = [];
    const values: unknown[] = [];
    for (const [k, v] of Object.entries(patch)) {
      values.push(k === "result" ? JSON.stringify(v) : k === "error" && typeof v === "string" ? redact(v) : v);
      sets.push(`${k} = $${values.length}`);
    }
    if (!sets.length) return;
    values.push(id);
    await this.pool.query(`UPDATE jobs SET ${sets.join(", ")}, updated_at = now() WHERE id = $${values.length}`, values);
  }

  async addEvent(id: string, kind: string, data: unknown) {
    const { rows } = await this.pool.query(
      "INSERT INTO job_events (job_id, kind, data) VALUES ($1, $2, $3) RETURNING id, kind, data, at", [id, kind, JSON.stringify(data)]);
    const r = rows[0];
    return { id: Number(r.id), kind: r.kind, data: r.data, at: new Date(r.at).toISOString() };
  }

  async events(id: string, afterId = 0) {
    const { rows } = await this.pool.query(
      "SELECT id, kind, data, at FROM job_events WHERE job_id = $1 AND id > $2 ORDER BY id LIMIT 2000", [id, afterId]);
    return rows.map((r) => ({ id: Number(r.id), kind: r.kind, data: r.data, at: new Date(r.at).toISOString() }));
  }

  async audit(actor: string, action: string, detail = "") {
    await this.pool.query("INSERT INTO audit_log (actor, action, detail) VALUES ($1, $2, $3)", [actor, action, redact(detail).slice(0, 2000)]);
  }

  async llmSpentToday() {
    const { rows } = await this.pool.query("SELECT COALESCE(SUM(usd), 0) AS s FROM llm_costs WHERE at >= date_trunc('day', now())");
    return Number(rows[0]?.s ?? 0);
  }

  async recordLlmCost(jobId: string, usd: number) {
    await this.pool.query("INSERT INTO llm_costs (job_id, usd) VALUES ($1, $2)", [jobId, usd]);
  }

  async close() { await this.pool.end(); }
}
