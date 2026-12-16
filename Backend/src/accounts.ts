import pg from "pg";
import { randomBytes, scrypt as scryptCb, timingSafeEqual, type ScryptOptions } from "node:crypto";
import { sha256Hex } from "./security.js";

// ---------------------------------------------------------------------------
// Password hashing (scrypt, salted, parameters stored with the hash)
// ---------------------------------------------------------------------------

const SCRYPT = { N: 2 ** 15, r: 8, p: 1, keylen: 32 };

function scrypt(password: string, salt: Buffer, keylen: number, opts: ScryptOptions): Promise<Buffer> {
  return new Promise((resolve, reject) =>
    scryptCb(password, salt, keylen, opts, (err, key) => (err ? reject(err) : resolve(key))));
}

export async function hashPassword(password: string): Promise<string> {
  const salt = randomBytes(16);
  const key = await scrypt(password, salt, SCRYPT.keylen, { N: SCRYPT.N, r: SCRYPT.r, p: SCRYPT.p, maxmem: 128 * 1024 * 1024 });
  return `scrypt$${SCRYPT.N}$${SCRYPT.r}$${SCRYPT.p}$${salt.toString("base64")}$${key.toString("base64")}`;
}

export async function verifyPassword(password: string, stored: string): Promise<boolean> {
  const parts = stored.split("$");
  if (parts.length !== 6 || parts[0] !== "scrypt") return false;
  const [, n, r, p, saltB64, keyB64] = parts as [string, string, string, string, string, string];
  const expected = Buffer.from(keyB64, "base64");
  const key = await scrypt(password, Buffer.from(saltB64, "base64"), expected.length,
    { N: Number(n), r: Number(r), p: Number(p), maxmem: 128 * 1024 * 1024 });
  return key.length === expected.length && timingSafeEqual(key, expected);
}

export function createSessionToken(): { token: string; hash: string } {
  const token = `scs_${randomBytes(32).toString("base64url")}`;
  return { token, hash: sha256Hex(token) };
}

// ---------------------------------------------------------------------------
// Sync records
// ---------------------------------------------------------------------------

export interface SyncThread {
  id: string;
  title: string;
  pinned: boolean;
  archived: boolean;
  selection: string;
  createdAt: string;
  updatedAt: string;
  deleted: boolean;
}

export interface SyncMessage {
  id: string;
  threadId: string;
  role: "user" | "assistant" | "system";
  text: string;
  modelName: string | null;
  provider: string | null;
  createdAt: string;
  updatedAt: string;
  deleted: boolean;
}

export interface SyncChanges {
  threads: SyncThread[];
  messages: SyncMessage[];
  cursor: number;
  hasMore: boolean;
}

export interface User { id: string; email: string; createdAt: string }

/** Persistence port for accounts, sessions and synced chats. */
export interface AccountStore {
  migrate(): Promise<void>;
  userCount(): Promise<number>;
  createUser(email: string, passwordHash: string): Promise<User | null>; // null = e-mail taken
  findUserByEmail(email: string): Promise<(User & { passwordHash: string }) | null>;
  createSession(userId: string, tokenHash: string, expiresAt: Date, label: string): Promise<void>;
  userForSession(tokenHash: string): Promise<User | null>;
  deleteSession(tokenHash: string): Promise<void>;
  deleteUser(userId: string): Promise<void>;
  pushChanges(userId: string, threads: SyncThread[], messages: SyncMessage[]): Promise<number>;
  changesSince(userId: string, cursor: number, limit: number): Promise<SyncChanges>;
}

const MIGRATIONS = [
  `CREATE TABLE IF NOT EXISTS users (
     id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
     email TEXT NOT NULL UNIQUE,
     password_hash TEXT NOT NULL,
     created_at TIMESTAMPTZ NOT NULL DEFAULT now())`,
  `CREATE TABLE IF NOT EXISTS sessions (
     token_hash TEXT PRIMARY KEY,
     user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
     label TEXT NOT NULL DEFAULT '',
     created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
     expires_at TIMESTAMPTZ NOT NULL)`,
  `CREATE SEQUENCE IF NOT EXISTS sync_version_seq`,
  `CREATE TABLE IF NOT EXISTS sync_threads (
     id UUID PRIMARY KEY,
     user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
     title TEXT NOT NULL DEFAULT '',
     pinned BOOLEAN NOT NULL DEFAULT false,
     archived BOOLEAN NOT NULL DEFAULT false,
     selection TEXT NOT NULL DEFAULT 'auto',
     created_at TIMESTAMPTZ NOT NULL,
     updated_at TIMESTAMPTZ NOT NULL,
     deleted BOOLEAN NOT NULL DEFAULT false,
     version BIGINT NOT NULL DEFAULT nextval('sync_version_seq'))`,
  `CREATE INDEX IF NOT EXISTS sync_threads_user_version ON sync_threads (user_id, version)`,
  `CREATE TABLE IF NOT EXISTS sync_messages (
     id UUID PRIMARY KEY,
     thread_id UUID NOT NULL,
     user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
     role TEXT NOT NULL,
     text TEXT NOT NULL DEFAULT '',
     model_name TEXT,
     provider TEXT,
     created_at TIMESTAMPTZ NOT NULL,
     updated_at TIMESTAMPTZ NOT NULL,
     deleted BOOLEAN NOT NULL DEFAULT false,
     version BIGINT NOT NULL DEFAULT nextval('sync_version_seq'))`,
  `CREATE INDEX IF NOT EXISTS sync_messages_user_version ON sync_messages (user_id, version)`,
];

const iso = (d: unknown) => new Date(d as string).toISOString();

export class PgAccountStore implements AccountStore {
  constructor(private readonly pool: pg.Pool) {}

  static fromUrl(url: string) { return new PgAccountStore(new pg.Pool({ connectionString: url, max: 10 })); }

  async migrate() {
    const client = await this.pool.connect();
    try {
      await client.query("SELECT pg_advisory_lock(424243)");
      for (const m of MIGRATIONS) await client.query(m);
    } finally {
      await client.query("SELECT pg_advisory_unlock(424243)").catch(() => {});
      client.release();
    }
  }

  async userCount() {
    const { rows } = await this.pool.query("SELECT count(*)::int AS n FROM users");
    return rows[0].n as number;
  }

  async createUser(email: string, passwordHash: string) {
    const { rows } = await this.pool.query(
      "INSERT INTO users (email, password_hash) VALUES ($1, $2) ON CONFLICT (email) DO NOTHING RETURNING id, email, created_at",
      [email, passwordHash]);
    const r = rows[0];
    return r ? { id: r.id, email: r.email, createdAt: iso(r.created_at) } : null;
  }

  async findUserByEmail(email: string) {
    const { rows } = await this.pool.query("SELECT id, email, created_at, password_hash FROM users WHERE email = $1", [email]);
    const r = rows[0];
    return r ? { id: r.id, email: r.email, createdAt: iso(r.created_at), passwordHash: r.password_hash } : null;
  }

  async createSession(userId: string, tokenHash: string, expiresAt: Date, label: string) {
    await this.pool.query("INSERT INTO sessions (token_hash, user_id, expires_at, label) VALUES ($1, $2, $3, $4)",
      [tokenHash, userId, expiresAt, label.slice(0, 100)]);
  }

  async userForSession(tokenHash: string) {
    const { rows } = await this.pool.query(
      `SELECT u.id, u.email, u.created_at FROM sessions s JOIN users u ON u.id = s.user_id
       WHERE s.token_hash = $1 AND s.expires_at > now()`, [tokenHash]);
    const r = rows[0];
    return r ? { id: r.id, email: r.email, createdAt: iso(r.created_at) } : null;
  }

  async deleteSession(tokenHash: string) {
    await this.pool.query("DELETE FROM sessions WHERE token_hash = $1", [tokenHash]);
  }

  async deleteUser(userId: string) {
    await this.pool.query("DELETE FROM sync_messages WHERE user_id = $1", [userId]);
    await this.pool.query("DELETE FROM sync_threads WHERE user_id = $1", [userId]);
    await this.pool.query("DELETE FROM users WHERE id = $1", [userId]);
  }

  /** Last-write-wins upsert. Rows owned by other users are never touched. */
  async pushChanges(userId: string, threads: SyncThread[], messages: SyncMessage[]) {
    const client = await this.pool.connect();
    try {
      await client.query("BEGIN");
      for (const t of threads) {
        await client.query(
          `INSERT INTO sync_threads (id, user_id, title, pinned, archived, selection, created_at, updated_at, deleted)
           VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9)
           ON CONFLICT (id) DO UPDATE SET title = EXCLUDED.title, pinned = EXCLUDED.pinned, archived = EXCLUDED.archived,
             selection = EXCLUDED.selection, updated_at = EXCLUDED.updated_at, deleted = EXCLUDED.deleted,
             version = nextval('sync_version_seq')
           WHERE sync_threads.user_id = EXCLUDED.user_id AND EXCLUDED.updated_at >= sync_threads.updated_at
             AND NOT sync_threads.deleted`,
          [t.id, userId, t.title, t.pinned, t.archived, t.selection, t.createdAt, t.updatedAt, t.deleted]);
      }
      for (const m of messages) {
        await client.query(
          `INSERT INTO sync_messages (id, thread_id, user_id, role, text, model_name, provider, created_at, updated_at, deleted)
           SELECT $1,$2,$3,$4,$5,$6,$7,$8,$9,$10
           WHERE EXISTS (SELECT 1 FROM sync_threads WHERE id = $2 AND user_id = $3)
           ON CONFLICT (id) DO UPDATE SET text = EXCLUDED.text, model_name = EXCLUDED.model_name, provider = EXCLUDED.provider,
             updated_at = EXCLUDED.updated_at, deleted = EXCLUDED.deleted, version = nextval('sync_version_seq')
           WHERE sync_messages.user_id = EXCLUDED.user_id AND EXCLUDED.updated_at >= sync_messages.updated_at
             AND NOT sync_messages.deleted`,
          [m.id, m.threadId, userId, m.role, m.text, m.modelName, m.provider, m.createdAt, m.updatedAt, m.deleted]);
      }
      // Deleting a thread deletes its messages for every device.
      const deletedThreads = threads.filter((t) => t.deleted).map((t) => t.id);
      if (deletedThreads.length) {
        await client.query(
          `UPDATE sync_messages SET deleted = true, text = '', updated_at = now(), version = nextval('sync_version_seq')
           WHERE user_id = $1 AND thread_id = ANY($2::uuid[]) AND NOT deleted`, [userId, deletedThreads]);
      }
      await client.query("COMMIT");
    } catch (e) {
      await client.query("ROLLBACK");
      throw e;
    } finally {
      client.release();
    }
    const { rows } = await this.pool.query("SELECT last_value::bigint AS v FROM sync_version_seq");
    return Number(rows[0].v);
  }

  async changesSince(userId: string, cursor: number, limit: number): Promise<SyncChanges> {
    const t = await this.pool.query(
      `SELECT * FROM sync_threads WHERE user_id = $1 AND version > $2 ORDER BY version LIMIT $3`, [userId, cursor, limit]);
    const m = await this.pool.query(
      `SELECT * FROM sync_messages WHERE user_id = $1 AND version > $2 ORDER BY version LIMIT $3`, [userId, cursor, limit]);
    // Only advance the cursor up to the point where both lists are complete.
    const tMax = t.rows.length === limit ? Number(t.rows[t.rows.length - 1].version) : Infinity;
    const mMax = m.rows.length === limit ? Number(m.rows[m.rows.length - 1].version) : Infinity;
    const hasMore = Number.isFinite(tMax) || Number.isFinite(mMax);
    const bound = Math.min(tMax, mMax);
    const threads = t.rows.filter((r) => Number(r.version) <= bound);
    const messages = m.rows.filter((r) => Number(r.version) <= bound);
    const all = [...threads, ...messages].map((r) => Number(r.version));
    const next = all.length ? Math.max(...all) : cursor;
    return {
      threads: threads.map((r) => ({ id: r.id, title: r.title, pinned: r.pinned, archived: r.archived, selection: r.selection,
        createdAt: iso(r.created_at), updatedAt: iso(r.updated_at), deleted: r.deleted })),
      messages: messages.map((r) => ({ id: r.id, threadId: r.thread_id, role: r.role, text: r.text, modelName: r.model_name,
        provider: r.provider, createdAt: iso(r.created_at), updatedAt: iso(r.updated_at), deleted: r.deleted })),
      cursor: next,
      hasMore,
    };
  }
}
