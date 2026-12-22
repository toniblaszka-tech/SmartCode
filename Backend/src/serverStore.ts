// Servers the user added for Server Connect, and the actions waiting for / carrying their approval.
// Secrets (password or private key) are sealed with the Secure Vault before they reach this store.
import type pg from "pg";

export type AuthMethod = "password" | "key" | "generated";
export type ActionStatus = "pending" | "approved" | "running" | "done" | "failed" | "rejected" | "expired";

export interface ServerRow {
  id: string; userId: string; name: string; host: string; port: number; username: string;
  authMethod: AuthMethod; secret: string | null; publicKey: string | null;
  hostKey: string | null; observedHostKey: string | null; status: "draft" | "active";
  lastCheckAt: Date | null; lastCheckOk: boolean | null; lastError: string | null; createdAt: Date;
}

export interface ActionRow {
  id: string; userId: string; serverId: string; kind: "command" | "upload"; command: string; path: string | null;
  content: string | null; reason: string; risk: "low" | "medium" | "high"; status: ActionStatus; digest: string;
  jobId: string | null; result: unknown; createdAt: Date; decidedAt: Date | null; expiresAt: Date;
}

const server = (r: Record<string, unknown>): ServerRow => ({
  id: r.id as string, userId: r.user_id as string, name: r.name as string, host: r.host as string, port: Number(r.port),
  username: r.username as string, authMethod: r.auth_method as AuthMethod, secret: (r.secret as string) ?? null,
  publicKey: (r.public_key as string) ?? null, hostKey: (r.host_key as string) ?? null,
  observedHostKey: (r.observed_host_key as string) ?? null, status: r.status as "draft" | "active",
  lastCheckAt: r.last_check_at ? new Date(r.last_check_at as string) : null,
  lastCheckOk: (r.last_check_ok as boolean | null) ?? null, lastError: (r.last_error as string) ?? null,
  createdAt: new Date(r.created_at as string),
});

const action = (r: Record<string, unknown>): ActionRow => ({
  id: r.id as string, userId: r.user_id as string, serverId: r.server_id as string, kind: r.kind as "command" | "upload",
  command: r.command as string, path: (r.path as string) ?? null, content: (r.content as string) ?? null,
  reason: (r.reason as string) ?? "", risk: r.risk as ActionRow["risk"], status: r.status as ActionStatus,
  digest: r.digest as string, jobId: (r.job_id as string) ?? null, result: r.result ?? null,
  createdAt: new Date(r.created_at as string), decidedAt: r.decided_at ? new Date(r.decided_at as string) : null,
  expiresAt: new Date(r.expires_at as string),
});

export class PgServerStore {
  constructor(private readonly pool: pg.Pool) {}

  async create(userId: string, s: { name: string; host: string; port: number; username: string; authMethod: AuthMethod; secret: string | null; publicKey: string | null }) {
    // Drafts nobody finished are removed after a day.
    await this.pool.query("DELETE FROM servers WHERE status = 'draft' AND created_at < now() - interval '1 day'");
    const { rows } = await this.pool.query(
      `INSERT INTO servers (user_id, name, host, port, username, auth_method, secret, public_key) VALUES ($1,$2,$3,$4,$5,$6,$7,$8) RETURNING *`,
      [userId, s.name, s.host, s.port, s.username, s.authMethod, s.secret, s.publicKey]);
    return server(rows[0]);
  }

  async count(userId: string) {
    const { rows } = await this.pool.query("SELECT count(*)::int AS n FROM servers WHERE user_id = $1", [userId]);
    return Number(rows[0].n);
  }

  async setSecret(id: string, sealed: string) {
    await this.pool.query("UPDATE servers SET secret = $2 WHERE id = $1", [id, sealed]);
  }

  async get(userId: string, id: string) {
    const { rows } = await this.pool.query("SELECT * FROM servers WHERE id = $1 AND user_id = $2", [id, userId]);
    return rows[0] ? server(rows[0]) : null;
  }

  /** For the worker: by id only (ownership is checked against the job owner). */
  async byId(id: string) {
    const { rows } = await this.pool.query("SELECT * FROM servers WHERE id = $1", [id]);
    return rows[0] ? server(rows[0]) : null;
  }

  async list(userId: string) {
    const { rows } = await this.pool.query("SELECT * FROM servers WHERE user_id = $1 AND status = 'active' ORDER BY created_at", [userId]);
    return rows.map(server);
  }

  async recordCheck(id: string, ok: boolean, observedHostKey: string | null, error: string | null) {
    await this.pool.query(
      `UPDATE servers SET last_check_at = now(), last_check_ok = $2, observed_host_key = COALESCE($3, observed_host_key), last_error = $4 WHERE id = $1`,
      [id, ok, observedHostKey, error]);
  }

  /** Activates a draft and pins the host key the user confirmed (must be the one seen in a successful check). */
  async activate(userId: string, id: string, name: string, hostKey: string) {
    const { rows } = await this.pool.query(
      `UPDATE servers SET status = 'active', host_key = observed_host_key, name = $4
       WHERE id = $1 AND user_id = $2 AND status = 'draft' AND last_check_ok AND observed_host_key = $3 RETURNING *`,
      [id, userId, hostKey, name]);
    return rows[0] ? server(rows[0]) : null;
  }

  async rename(userId: string, id: string, name: string) {
    await this.pool.query("UPDATE servers SET name = $3 WHERE id = $1 AND user_id = $2", [id, userId, name]);
  }

  async remove(userId: string, id: string) {
    const { rowCount } = await this.pool.query("DELETE FROM servers WHERE id = $1 AND user_id = $2", [id, userId]);
    return (rowCount ?? 0) > 0;
  }

  // --- Actions ---

  async createAction(a: { id: string; userId: string; serverId: string; kind: "command" | "upload"; command: string; path: string | null; content: string | null; reason: string; risk: ActionRow["risk"]; digest: string; expires: Date }) {
    const { rows } = await this.pool.query(
      `INSERT INTO server_actions (id, user_id, server_id, kind, command, path, content, reason, risk, digest, expires_at)
       VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11) RETURNING *`,
      [a.id, a.userId, a.serverId, a.kind, a.command, a.path, a.content, a.reason, a.risk, a.digest, a.expires]);
    return action(rows[0]);
  }

  async getAction(userId: string, id: string) {
    await this.pool.query("UPDATE server_actions SET status = 'expired' WHERE status = 'pending' AND expires_at < now()");
    const { rows } = await this.pool.query("SELECT * FROM server_actions WHERE id = $1 AND user_id = $2", [id, userId]);
    return rows[0] ? action(rows[0]) : null;
  }

  async actionById(id: string) {
    const { rows } = await this.pool.query("SELECT * FROM server_actions WHERE id = $1", [id]);
    return rows[0] ? action(rows[0]) : null;
  }

  async listActions(userId: string, serverId?: string, limit = 30) {
    const { rows } = await this.pool.query(
      `SELECT * FROM server_actions WHERE user_id = $1 AND ($2::uuid IS NULL OR server_id = $2) ORDER BY created_at DESC LIMIT $3`,
      [userId, serverId ?? null, limit]);
    return rows.map(action);
  }

  /** pending → approved/rejected, only by the owner and only while not expired. */
  async decide(userId: string, id: string, approve: boolean) {
    const { rows } = await this.pool.query(
      `UPDATE server_actions SET status = $3, decided_at = now()
       WHERE id = $1 AND user_id = $2 AND status = 'pending' AND expires_at > now() RETURNING *`,
      [id, userId, approve ? "approved" : "rejected"]);
    return rows[0] ? action(rows[0]) : null;
  }

  async setActionJob(id: string, jobId: string) {
    await this.pool.query("UPDATE server_actions SET job_id = $2 WHERE id = $1", [id, jobId]);
  }

  /** approved → running exactly once (an approval runs at most one time). */
  async startAction(id: string) {
    const { rows } = await this.pool.query("UPDATE server_actions SET status = 'running' WHERE id = $1 AND status = 'approved' RETURNING *", [id]);
    return rows[0] ? action(rows[0]) : null;
  }

  async finishAction(id: string, ok: boolean, result: unknown) {
    await this.pool.query("UPDATE server_actions SET status = $2, result = $3 WHERE id = $1", [id, ok ? "done" : "failed", JSON.stringify(result)]);
  }
}

export const SERVER_MIGRATIONS = [
  `CREATE TABLE IF NOT EXISTS servers (
     id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
     user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
     name TEXT NOT NULL,
     host TEXT NOT NULL,
     port INT NOT NULL DEFAULT 22,
     username TEXT NOT NULL,
     auth_method TEXT NOT NULL,
     secret TEXT,
     public_key TEXT,
     host_key TEXT,
     observed_host_key TEXT,
     status TEXT NOT NULL DEFAULT 'draft',
     last_check_at TIMESTAMPTZ,
     last_check_ok BOOLEAN,
     last_error TEXT,
     created_at TIMESTAMPTZ NOT NULL DEFAULT now())`,
  `CREATE INDEX IF NOT EXISTS servers_user ON servers (user_id, status)`,
  `CREATE TABLE IF NOT EXISTS server_actions (
     id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
     user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
     server_id UUID NOT NULL REFERENCES servers(id) ON DELETE CASCADE,
     kind TEXT NOT NULL,
     command TEXT NOT NULL,
     path TEXT,
     content TEXT,
     reason TEXT NOT NULL DEFAULT '',
     risk TEXT NOT NULL DEFAULT 'medium',
     status TEXT NOT NULL DEFAULT 'pending',
     digest TEXT NOT NULL,
     job_id UUID,
     result JSONB,
     created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
     decided_at TIMESTAMPTZ,
     expires_at TIMESTAMPTZ NOT NULL)`,
  `CREATE INDEX IF NOT EXISTS server_actions_user ON server_actions (user_id, created_at DESC)`,
];
