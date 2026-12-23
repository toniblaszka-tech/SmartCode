import { PgServerStore, SERVER_MIGRATIONS } from "./serverStore.js";
import { BETA_MIGRATIONS, PgBetaStore } from "./betaStore.js";
import pg from "pg";
import { randomBytes, randomInt, scrypt as scryptCb, timingSafeEqual, type ScryptOptions } from "node:crypto";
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

export function createRefreshToken(): { token: string; hash: string } {
  const token = `scr_${randomBytes(32).toString("base64url")}`;
  return { token, hash: sha256Hex(token) };
}

/** One-time link token (in e-mails) – only its hash is stored. */
export function createLinkToken(): { token: string; hash: string } {
  const token = randomBytes(32).toString("base64url");
  return { token, hash: sha256Hex(token) };
}

/** 6-digit one-time code; hashed together with user and purpose so equal codes never collide. */
export function createCode(): string { return String(randomInt(0, 1_000_000)).padStart(6, "0"); }
export const codeHash = (userId: string, purpose: string, code: string) => sha256Hex(`${userId}:${purpose}:${code}`);

// ---------------------------------------------------------------------------
// Sync records
// ---------------------------------------------------------------------------

export interface SyncThread {
  id: string;
  title: string;
  pinned: boolean;
  archived: boolean;
  selection: string;
  projectId?: string | null;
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
  /** Work summary of the answer (JSON of the app), without tool arguments and results. */
  activity?: string | null;
  createdAt: string;
  updatedAt: string;
  deleted: boolean;
}

export interface SyncDoc { kind: string; id: string; data: string; updatedAt: string; deleted: boolean }
export interface SyncDocChanges { docs: SyncDoc[]; cursor: number; hasMore: boolean }

export interface SyncChanges {
  threads: SyncThread[];
  messages: SyncMessage[];
  cursor: number;
  hasMore: boolean;
}

export interface User {
  id: string;
  email: string;
  createdAt: string;
  username: string;
  emailVerified: boolean;
  locale: string;
  avatarUpdatedAt: string | null;
  twoFactor: boolean;
}

export interface SessionUser extends User { sessionId: string }
export interface StoredUser extends User { passwordHash: string; failedLogins: number; lockedUntil: string | null }

export interface SessionInfo { id: string; label: string; createdAt: string; lastUsedAt: string; expiresAt: string }

/** `…_help`: links the owner hands over to someone who cannot sign in any more (accessHelp.ts). */
export type TokenPurpose = "verify" | "reset" | "email_change" | "reset_help" | "email_help" | "2fa_help";

export interface NewSession {
  accessHash: string; accessExpires: Date; refreshHash: string; refreshExpires: Date; label: string;
}

export type RefreshResult =
  | { kind: "ok"; user: User; sessionId: string; recovered?: boolean }
  | { kind: "reuse" }        // an old refresh token was replayed: the whole session was revoked
  | { kind: "race" }         // rotated seconds ago by a parallel request: retry with the newest token
  | { kind: "invalid" };

/** PostgreSQL text cannot hold NUL characters; one such character must not block a whole sync. */
export const noNul = (s: string) => (s.includes("\u0000") ? s.replaceAll("\u0000", "") : s);

export interface AccountStats { storageBytes: number; threads: number; messages: number; projects: number; lastSyncAt: string | null }

/** Persistence port for accounts, sessions and synced chats. */
export interface AccountStore {
  migrate(): Promise<void>;
  userCount(): Promise<number>;
  userIds(): Promise<string[]>;
  /** null = e-mail or username taken (see `conflict`). */
  createUser(email: string, passwordHash: string, opts?: { username?: string; locale?: string; verified?: boolean }):
    Promise<{ user: User } | { conflict: "email" | "username" }>;
  findUserByEmail(email: string): Promise<StoredUser | null>;
  findUserById(id: string): Promise<StoredUser | null>;
  recordLoginFailure(userId: string, lockAfter: number, lockMinutes: number): Promise<void>;
  clearLoginFailures(userId: string): Promise<void>;
  createSession(userId: string, s: NewSession): Promise<string>;
  userForSession(accessHash: string): Promise<SessionUser | null>;
  rotateRefresh(refreshHash: string, next: Omit<NewSession, "label">, graceSeconds: number): Promise<RefreshResult>;
  sessionLabels(userId: string): Promise<string[]>;
  listSessions(userId: string): Promise<SessionInfo[]>;
  deleteSession(accessHash: string): Promise<void>;
  deleteSessionById(userId: string, sessionId: string): Promise<boolean>;
  deleteOtherSessions(userId: string, keepSessionId: string | null): Promise<number>;
  setPassword(userId: string, passwordHash: string): Promise<void>;
  setUsername(userId: string, username: string): Promise<boolean>;
  setLocale(userId: string, locale: string): Promise<void>;
  setEmail(userId: string, email: string): Promise<boolean>;
  markVerified(userId: string): Promise<void>;
  setAvatar(userId: string, image: Buffer | null, type: string | null): Promise<void>;
  getAvatar(userId: string): Promise<{ image: Buffer; type: string } | null>;
  createEmailToken(userId: string, purpose: TokenPurpose, linkHash: string, codeHash: string, expires: Date, newEmail?: string): Promise<void>;
  emailTokenStats(userId: string, purpose: TokenPurpose): Promise<{ lastCreatedAt: Date | null; lastHour: number }>;
  consumeLinkToken(purpose: TokenPurpose, linkHash: string): Promise<{ userId: string; newEmail: string | null } | null>;
  /** The same check without using the link up. */
  peekLinkToken(purpose: TokenPurpose, linkHash: string): Promise<{ userId: string } | null>;
  /** Every open link and code that could change an account stops working (confirming an address stays possible). */
  revokeTokens(userId: string): Promise<void>;
  consumeCode(userId: string, purpose: TokenPurpose, codeHash: string, maxAttempts: number):
    Promise<{ ok: true; newEmail: string | null } | { ok: false; reason: "invalid" | "expired" | "locked" }>;
  stats(userId: string): Promise<AccountStats>;
  touchSync(userId: string): Promise<void>;
  cleanup(unverifiedDays: number): Promise<{ users: number; tokens: number; sessions: number }>;
  /** Google: find by subject, else link by e-mail, else null. */
  googleUser(sub: string, email: string): Promise<{ user: StoredUser; linked: "sub" | "email" } | null>;
  linkGoogle(userId: string, sub: string, resetPassword: boolean): Promise<void>;
  saveOAuthState(stateHash: string, verifier: string, client: string, expires: Date): Promise<void>;
  takeOAuthState(stateHash: string): Promise<{ verifier: string; client: string } | null>;
  createLoginCode(codeHash: string, userId: string, expires: Date, appChallenge?: string | null): Promise<void>;
  takeLoginCode(codeHash: string, verifierChallenge?: string | null): Promise<string | null>;
  createPendingLink(codeHash: string, userId: string, provider: string, payload: string, expires: Date): Promise<void>;
  takePendingLink(codeHash: string): Promise<{ userId: string; provider: string; payload: string } | null>;
  adminRole(userId: string): Promise<"owner" | "admin" | null>;
  elevate(sessionId: string, until: Date): Promise<void>;
  isElevated(sessionId: string): Promise<boolean>;
  isLocked(userId: string): Promise<boolean>;
  totpState(userId: string): Promise<{ secret: string | null; pending: string | null; enabled: boolean }>;
  setTotpPending(userId: string, sealed: string | null): Promise<void>;
  enableTotp(userId: string, sealedSecret: string, recoveryHashes: string[]): Promise<void>;
  disableTotp(userId: string): Promise<void>;
  /** Accepts a time step only once (replay protection). */
  useTotpStep(userId: string, step: number): Promise<boolean>;
  useRecoveryCode(userId: string, codeHash: string): Promise<boolean>;
  remainingRecoveryCodes(userId: string): Promise<number>;
  createChallenge(challengeHash: string, userId: string, deviceName: string, expires: Date): Promise<void>;
  /** Counts an attempt; returns the user while the challenge is valid and has attempts left. */
  peekChallenge(challengeHash: string, maxAttempts: number): Promise<{ userId: string; deviceName: string } | null>;
  dropChallenge(challengeHash: string): Promise<void>;
  deleteUser(userId: string): Promise<void>;
  /** null: the storage quota is used up (nothing written). */
  pushChanges(userId: string, threads: SyncThread[], messages: SyncMessage[], quotaBytes?: number): Promise<number | null>;
  /** Last-write-wins upsert of documents; false = storage quota exceeded (nothing written). */
  pushDocs(userId: string, docs: SyncDoc[], quotaBytes: number): Promise<{ ok: boolean; cursor: number; usedBytes: number }>;
  docsSince(userId: string, cursor: number, maxDocs: number, maxBytes: number): Promise<SyncDocChanges>;
  changesSince(userId: string, cursor: number, limit: number): Promise<SyncChanges>;
  // --- Secure Vault (sealed values only; the store never sees plaintext) ---
  vaultList(userId: string): Promise<VaultRow[]>;
  /** Insert or replace; `onlyIfMissing` keeps an existing entry (import without overwriting). */
  vaultPut(userId: string, name: string, sealed: string, masked: string, onlyIfMissing?: boolean): Promise<{ written: boolean; updatedAt: Date }>;
  vaultDelete(userId: string, name: string): Promise<boolean>;
  vaultCount(userId: string): Promise<number>;
  /** All entries not sealed with `keyId` (rotation), in batches. */
  vaultStale(keyId: string, limit: number): Promise<{ userId: string; name: string; sealed: string }[]>;
  vaultReseal(userId: string, name: string, sealed: string): Promise<void>;
  // --- Connected accounts ---
  identityBySubject(provider: string, subject: string): Promise<IdentityRow | null>;
  identities(userId: string): Promise<IdentityRow[]>;
  /** Adds or updates the user's identity of this provider; "taken" when another account owns it. */
  saveIdentity(userId: string, i: IdentityInput): Promise<{ ok: true; created: boolean } | { ok: false; reason: "taken" | "other_subject" }>;
  touchIdentityLogin(id: string): Promise<void>;
  removeIdentity(userId: string, provider: string): Promise<IdentityRow | null>;
  setIdentityTokens(id: string, t: { accessToken: string | null; refreshToken?: string | null; expiresAt?: Date | null; scopes?: string }): Promise<void>;
  markIdentityReauth(id: string, needed: boolean): Promise<void>;
  hasPassword(userId: string): Promise<boolean>;
  preferredLogin(userId: string): Promise<string | null>;
  setPreferredLogin(userId: string, method: string | null): Promise<void>;
  /** An account nobody ever confirmed gives up its e-mail address to someone who proves the mailbox. */
  releaseUnverifiedEmail(userId: string): Promise<void>;
  saveOAuthStateV2(stateHash: string, s: OAuthStateInput, expires: Date): Promise<void>;
  takeOAuthStateV2(stateHash: string): Promise<(OAuthStateInput & { verifier: string }) | null>;
  createLinkTicket(ticketHash: string, userId: string, provider: string, intent: string, expires: Date): Promise<void>;
  takeLinkTicket(ticketHash: string): Promise<{ userId: string; provider: string; intent: string } | null>;
  systemSecrets(): Promise<{ name: string; sealed: string; masked: string; updatedAt: Date }[]>;
  putSystemSecret(name: string, sealed: string, masked: string, by: string | null): Promise<void>;
  deleteSystemSecret(name: string): Promise<void>;
  /** The instance owner: the oldest account with a confirmed e-mail. */
  ownerId(): Promise<string | null>;
  /** Number of applied versioned migrations. */
  appliedMigrations(): Promise<number>;
  /** Sealed provider tokens (key rotation). */
  identityTokenRows(): Promise<{ id: string; userId: string; provider: string; accessToken: string | null; refreshToken: string | null }[]>;
  resealIdentityTokens(id: string, accessToken: string | null, refreshToken: string | null): Promise<void>;
}

export interface IdentityInput {
  provider: string; subject: string; email: string | null; emailVerified: boolean;
  displayName: string | null; username: string | null; avatarUrl: string | null; scopes: string;
  accessToken?: string | null; refreshToken?: string | null; tokenExpiresAt?: Date | null;
}
export interface IdentityRow extends IdentityInput {
  id: string; userId: string; linkedAt: Date; lastLoginAt: Date | null; needsReauth: boolean;
}
export interface OAuthStateInput {
  verifier: string; client: string; provider: string; intent: string; linkUserId: string | null; nonce: string | null; appChallenge?: string | null;
}

export interface VaultRow { name: string; sealed: string; masked: string; updatedAt: Date }

/** Versioned migrations: each runs exactly once (table schema_migrations). Never edit an applied one. */
export const MIGRATIONS: string[] = [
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
  // --- Phase 3: profile, verification, refresh tokens, sessions ---
  `ALTER TABLE users ADD COLUMN IF NOT EXISTS username TEXT,
     ADD COLUMN IF NOT EXISTS email_verified_at TIMESTAMPTZ,
     ADD COLUMN IF NOT EXISTS locale TEXT NOT NULL DEFAULT 'de',
     ADD COLUMN IF NOT EXISTS avatar BYTEA,
     ADD COLUMN IF NOT EXISTS avatar_type TEXT,
     ADD COLUMN IF NOT EXISTS avatar_updated_at TIMESTAMPTZ,
     ADD COLUMN IF NOT EXISTS password_changed_at TIMESTAMPTZ,
     ADD COLUMN IF NOT EXISTS failed_logins INT NOT NULL DEFAULT 0,
     ADD COLUMN IF NOT EXISTS locked_until TIMESTAMPTZ,
     ADD COLUMN IF NOT EXISTS last_sync_at TIMESTAMPTZ`,
  // Accounts that existed before e-mail verification keep working: they count as verified once.
  `UPDATE users SET email_verified_at = created_at WHERE email_verified_at IS NULL`,
  `UPDATE users SET username = split_part(email, '@', 1) || '-' || substr(id::text, 1, 4) WHERE username IS NULL`,
  `CREATE UNIQUE INDEX IF NOT EXISTS users_username_lower ON users (lower(username))`,
  `ALTER TABLE sessions ADD COLUMN IF NOT EXISTS id UUID NOT NULL DEFAULT gen_random_uuid(),
     ADD COLUMN IF NOT EXISTS refresh_hash TEXT,
     ADD COLUMN IF NOT EXISTS prev_refresh_hash TEXT,
     ADD COLUMN IF NOT EXISTS rotated_at TIMESTAMPTZ,
     ADD COLUMN IF NOT EXISTS refresh_expires_at TIMESTAMPTZ,
     ADD COLUMN IF NOT EXISTS last_used_at TIMESTAMPTZ NOT NULL DEFAULT now()`,
  `CREATE UNIQUE INDEX IF NOT EXISTS sessions_id ON sessions (id)`,
  `CREATE UNIQUE INDEX IF NOT EXISTS sessions_refresh ON sessions (refresh_hash)`,
  `CREATE INDEX IF NOT EXISTS sessions_prev_refresh ON sessions (prev_refresh_hash)`,
  `CREATE TABLE IF NOT EXISTS email_tokens (
     id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
     user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
     purpose TEXT NOT NULL,
     link_hash TEXT NOT NULL UNIQUE,
     code_hash TEXT NOT NULL,
     new_email TEXT,
     attempts INT NOT NULL DEFAULT 0,
     created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
     expires_at TIMESTAMPTZ NOT NULL,
     used_at TIMESTAMPTZ)`,
  `CREATE INDEX IF NOT EXISTS email_tokens_user ON email_tokens (user_id, purpose, created_at DESC)`,
  // --- Google sign-in ---
  `ALTER TABLE users ADD COLUMN IF NOT EXISTS google_sub TEXT`,
  `CREATE UNIQUE INDEX IF NOT EXISTS users_google_sub ON users (google_sub)`,
  `CREATE TABLE IF NOT EXISTS oauth_states (
     state_hash TEXT PRIMARY KEY,
     verifier TEXT NOT NULL,
     client TEXT NOT NULL,
     expires_at TIMESTAMPTZ NOT NULL)`,
  `CREATE TABLE IF NOT EXISTS login_codes (
     code_hash TEXT PRIMARY KEY,
     user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
     expires_at TIMESTAMPTZ NOT NULL,
     used_at TIMESTAMPTZ)`,
  // Applied on the server in this order (cc03009). Only ever append below – an inserted migration shifts the numbers.
  `CREATE TABLE IF NOT EXISTS sync_docs (
     user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
     kind TEXT NOT NULL,
     id TEXT NOT NULL,
     data TEXT NOT NULL DEFAULT '',
     bytes INT NOT NULL DEFAULT 0,
     updated_at TIMESTAMPTZ NOT NULL,
     deleted BOOLEAN NOT NULL DEFAULT false,
     version BIGINT NOT NULL DEFAULT nextval('sync_version_seq'),
     PRIMARY KEY (user_id, kind, id))`,
  `CREATE INDEX IF NOT EXISTS sync_docs_user_version ON sync_docs (user_id, version)`,
  `ALTER TABLE sync_threads ADD COLUMN IF NOT EXISTS project_id UUID`,
  // --- Two-factor authentication ---
  `ALTER TABLE users ADD COLUMN IF NOT EXISTS totp_secret TEXT,
     ADD COLUMN IF NOT EXISTS totp_pending TEXT,
     ADD COLUMN IF NOT EXISTS totp_enabled_at TIMESTAMPTZ,
     ADD COLUMN IF NOT EXISTS totp_last_step BIGINT NOT NULL DEFAULT 0`,
  `CREATE TABLE IF NOT EXISTS recovery_codes (
     user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
     code_hash TEXT NOT NULL,
     used_at TIMESTAMPTZ,
     PRIMARY KEY (user_id, code_hash))`,
  `CREATE TABLE IF NOT EXISTS login_challenges (
     challenge_hash TEXT PRIMARY KEY,
     user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
     device_name TEXT NOT NULL DEFAULT '',
     attempts INT NOT NULL DEFAULT 0,
     expires_at TIMESTAMPTZ NOT NULL)`,
  // --- Secure Vault: users' API keys, AES-256-GCM sealed by the API (key outside the database) ---
  `CREATE TABLE IF NOT EXISTS vault_secrets (
     user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
     name TEXT NOT NULL,
     sealed TEXT NOT NULL,
     key_id TEXT NOT NULL,
     masked TEXT NOT NULL DEFAULT '',
     created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
     updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
     PRIMARY KEY (user_id, name))`,
  `CREATE INDEX IF NOT EXISTS vault_secrets_key ON vault_secrets (key_id)`,
  // --- Connected accounts: several sign-in providers per SmartCode account (permanent internal user id) ---
  `CREATE TABLE IF NOT EXISTS user_identities (
     id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
     user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
     provider TEXT NOT NULL,
     subject TEXT NOT NULL,
     email TEXT,
     email_verified BOOLEAN NOT NULL DEFAULT false,
     display_name TEXT,
     username TEXT,
     avatar_url TEXT,
     scopes TEXT NOT NULL DEFAULT '',
     access_token TEXT,
     refresh_token TEXT,
     token_expires_at TIMESTAMPTZ,
     needs_reauth BOOLEAN NOT NULL DEFAULT false,
     linked_at TIMESTAMPTZ NOT NULL DEFAULT now(),
     last_login_at TIMESTAMPTZ,
     UNIQUE (provider, subject),
     UNIQUE (user_id, provider))`,
  `INSERT INTO user_identities (user_id, provider, subject, email, email_verified, linked_at)
     SELECT id, 'google', google_sub, email, true, created_at FROM users WHERE google_sub IS NOT NULL
     ON CONFLICT DO NOTHING`,
  `ALTER TABLE users ADD COLUMN IF NOT EXISTS preferred_login TEXT`,
  `ALTER TABLE oauth_states ADD COLUMN IF NOT EXISTS provider TEXT NOT NULL DEFAULT 'google',
     ADD COLUMN IF NOT EXISTS intent TEXT NOT NULL DEFAULT 'login',
     ADD COLUMN IF NOT EXISTS link_user_id UUID REFERENCES users(id) ON DELETE CASCADE,
     ADD COLUMN IF NOT EXISTS nonce TEXT`,
  `CREATE TABLE IF NOT EXISTS link_tickets (
     ticket_hash TEXT PRIMARY KEY,
     user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
     provider TEXT NOT NULL,
     intent TEXT NOT NULL,
     expires_at TIMESTAMPTZ NOT NULL)`,
  // Sign-in provider credentials set by the instance owner in the app (sealed with the vault key ring).
  `CREATE TABLE IF NOT EXISTS system_secrets (
     name TEXT PRIMARY KEY,
     sealed TEXT NOT NULL,
     masked TEXT NOT NULL DEFAULT '',
     updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
     updated_by UUID)`,
  // --- Server Connect: servers per account and approval-bound actions ---
  ...SERVER_MIGRATIONS,
  // Instance settings (e.g. who owns this server: set on the server with deploy/owner.sh).
  `CREATE TABLE IF NOT EXISTS system_settings (name TEXT PRIMARY KEY, value TEXT NOT NULL, updated_at TIMESTAMPTZ NOT NULL DEFAULT now())`,
  // --- Closed beta: roles, invitation codes, access per account, feedback ---
  ...BETA_MIGRATIONS,
  // --- Security hardening ---
  // Administration needs a fresh second factor in this very session.
  `ALTER TABLE sessions ADD COLUMN IF NOT EXISTS elevated_until TIMESTAMPTZ`,
  // A provider account is only connected after the signed-in app confirms it with this one-time code.
  `CREATE TABLE IF NOT EXISTS pending_links (
     code_hash TEXT PRIMARY KEY,
     user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
     provider TEXT NOT NULL,
     payload TEXT NOT NULL,
     expires_at TIMESTAMPTZ NOT NULL)`,
  // Sign-in codes are bound to the app that started the sign-in (PKCE between app and server).
  `ALTER TABLE oauth_states ADD COLUMN IF NOT EXISTS app_challenge TEXT`,
  `ALTER TABLE login_codes ADD COLUMN IF NOT EXISTS app_challenge TEXT`,
  // A rotation whose answer never reached the app (connection lost) can be repeated once the grace time is over –
  // only while the new tokens were never used. Replaced tokens stay known, so a second holder is still detected.
  `ALTER TABLE sessions ADD COLUMN IF NOT EXISTS tokens_used BOOLEAN NOT NULL DEFAULT true,
     ADD COLUMN IF NOT EXISTS dead_refresh_hashes TEXT[] NOT NULL DEFAULT '{}'`,
  // Work summary of an answer (steps, time, outcome), so it is there on every device.
  `ALTER TABLE sync_messages ADD COLUMN IF NOT EXISTS activity TEXT`,
];

const USER_COLS = `u.id, u.email, u.created_at, u.username, u.email_verified_at, u.locale, u.avatar_updated_at, u.totp_enabled_at`;

function toUser(r: Record<string, unknown>): User {
  return {
    id: r.id as string, email: r.email as string, createdAt: iso(r.created_at), username: (r.username as string) ?? "",
    emailVerified: r.email_verified_at != null, locale: (r.locale as string) ?? "de",
    avatarUpdatedAt: r.avatar_updated_at ? iso(r.avatar_updated_at) : null,
    twoFactor: r.totp_enabled_at != null,
  };
}

function toStored(r: Record<string, unknown>): StoredUser {
  return { ...toUser(r), passwordHash: r.password_hash as string, failedLogins: Number(r.failed_logins ?? 0),
    lockedUntil: r.locked_until ? iso(r.locked_until) : null };
}

const isUniqueViolation = (e: unknown, index?: string) =>
  (e as { code?: string }).code === "23505" && (!index || String((e as { constraint?: string }).constraint ?? "").includes(index));

const iso = (d: unknown) => new Date(d as string).toISOString();

export class PgAccountStore implements AccountStore {
  /** Server Connect store on the same database connection pool. */
  serverStore(): PgServerStore { return new PgServerStore(this.pool); }
  /** Closed beta store on the same pool. */
  betaStore(): PgBetaStore { return new PgBetaStore(this.pool); }

  constructor(private readonly pool: pg.Pool) {}

  static fromUrl(url: string) { return new PgAccountStore(new pg.Pool({ connectionString: url, max: 10 })); }

  async migrate() {
    const client = await this.pool.connect();
    try {
      await client.query("SELECT pg_advisory_lock(424243)");
      await client.query(`CREATE TABLE IF NOT EXISTS schema_migrations (
        version INT PRIMARY KEY, applied_at TIMESTAMPTZ NOT NULL DEFAULT now())`);
      const { rows } = await client.query("SELECT version FROM schema_migrations");
      const done = new Set(rows.map((r) => Number(r.version)));
      for (const [i, m] of MIGRATIONS.entries()) {
        if (done.has(i + 1)) continue;
        await client.query("BEGIN");
        try {
          await client.query(m);
          await client.query("INSERT INTO schema_migrations (version) VALUES ($1)", [i + 1]);
          await client.query("COMMIT");
        } catch (e) {
          await client.query("ROLLBACK");
          throw new Error(`migration ${i + 1} failed: ${(e as Error).message}`);
        }
      }
    } finally {
      await client.query("SELECT pg_advisory_unlock(424243)").catch(() => {});
      client.release();
    }
  }

  async userIds() {
    const { rows } = await this.pool.query("SELECT id FROM users ORDER BY created_at");
    return rows.map((r) => r.id as string);
  }

  async userCount() {
    const { rows } = await this.pool.query("SELECT count(*)::int AS n FROM users");
    return rows[0].n as number;
  }

  async createUser(email: string, passwordHash: string, opts: { username?: string; locale?: string; verified?: boolean } = {}) {
    const username = opts.username ?? `${email.split("@")[0]!.slice(0, 20)}-${randomBytes(2).toString("hex")}`;
    try {
      const { rows } = await this.pool.query(
        `INSERT INTO users (email, password_hash, username, locale, email_verified_at, password_changed_at)
         VALUES ($1, $2, $3, $4, CASE WHEN $5 THEN now() ELSE NULL END, now())
         ON CONFLICT (email) DO NOTHING
         RETURNING id, email, created_at, username, email_verified_at, locale, avatar_updated_at, totp_enabled_at`,
        [email, passwordHash, username, opts.locale ?? "de", opts.verified ?? false]);
      return rows[0] ? { user: toUser(rows[0]) } : { conflict: "email" as const };
    } catch (e) {
      if (isUniqueViolation(e, "username")) return { conflict: "username" as const };
      throw e;
    }
  }

  async findUserByEmail(email: string) {
    const { rows } = await this.pool.query(
      `SELECT ${USER_COLS}, u.password_hash, u.failed_logins, u.locked_until FROM users u WHERE u.email = $1`, [email]);
    return rows[0] ? toStored(rows[0]) : null;
  }

  async findUserById(id: string) {
    const { rows } = await this.pool.query(
      `SELECT ${USER_COLS}, u.password_hash, u.failed_logins, u.locked_until FROM users u WHERE u.id = $1`, [id]);
    return rows[0] ? toStored(rows[0]) : null;
  }

  async recordLoginFailure(userId: string, lockAfter: number, lockMinutes: number) {
    await this.pool.query(
      `UPDATE users SET failed_logins = failed_logins + 1,
         locked_until = CASE WHEN failed_logins + 1 >= $2 THEN now() + make_interval(mins => $3) ELSE locked_until END
       WHERE id = $1`, [userId, lockAfter, lockMinutes]);
  }

  async clearLoginFailures(userId: string) {
    await this.pool.query("UPDATE users SET failed_logins = 0, locked_until = NULL WHERE id = $1", [userId]);
  }

  async createSession(userId: string, s: NewSession) {
    const { rows } = await this.pool.query(
      `INSERT INTO sessions (token_hash, user_id, expires_at, label, refresh_hash, refresh_expires_at)
       VALUES ($1, $2, $3, $4, $5, $6) RETURNING id`,
      [s.accessHash, userId, s.accessExpires, s.label.slice(0, 100), s.refreshHash, s.refreshExpires]);
    return rows[0].id as string;
  }

  async userForSession(accessHash: string) {
    const { rows } = await this.pool.query(
      `UPDATE sessions s SET last_used_at = now(), tokens_used = true
       FROM users u WHERE u.id = s.user_id AND s.token_hash = $1 AND s.expires_at > now()
       RETURNING ${USER_COLS}, s.id AS session_id`, [accessHash]);
    return rows[0] ? { ...toUser(rows[0]), sessionId: rows[0].session_id as string } : null;
  }

  /** Refresh-token rotation with reuse detection (a replayed old token revokes the session). */
  async rotateRefresh(refreshHash: string, next: Omit<NewSession, "label">, graceSeconds: number): Promise<RefreshResult> {
    const { rows } = await this.pool.query(
      `UPDATE sessions SET token_hash = $2, expires_at = $3, prev_refresh_hash = refresh_hash, refresh_hash = $4,
         refresh_expires_at = $5, rotated_at = now(), last_used_at = now(), tokens_used = false
       WHERE refresh_hash = $1 AND refresh_expires_at > now()
       RETURNING id, user_id`, [refreshHash, next.accessHash, next.accessExpires, next.refreshHash, next.refreshExpires]);
    const done = async (r: Record<string, unknown>, recovered: boolean): Promise<RefreshResult> => {
      const u = await this.findUserById(r.user_id as string);
      return u ? { kind: "ok", user: u, sessionId: r.id as string, recovered } : { kind: "invalid" };
    };
    if (rows[0]) return done(rows[0], false);
    const old = await this.pool.query(
      `SELECT id, prev_refresh_hash = $1 AND rotated_at > now() - make_interval(secs => $2) AS recent
       FROM sessions WHERE prev_refresh_hash = $1 OR $1 = ANY(dead_refresh_hashes)`,
      [refreshHash, graceSeconds]);
    if (!old.rows[0]) return { kind: "invalid" };
    if (old.rows[0].recent) return { kind: "race" };
    // The app never got the answer of the last rotation: nobody has used the new tokens. They are replaced (and die).
    const again = await this.pool.query(
      `UPDATE sessions SET token_hash = $2, expires_at = $3, dead_refresh_hashes = (array_append(dead_refresh_hashes, refresh_hash))[greatest(1, cardinality(dead_refresh_hashes) - 8):],
         refresh_hash = $4, refresh_expires_at = $5, rotated_at = now(), last_used_at = now()
       WHERE prev_refresh_hash = $1 AND NOT tokens_used AND refresh_expires_at > now()
         AND rotated_at <= now() - make_interval(secs => $6)
       RETURNING id, user_id`, [refreshHash, next.accessHash, next.accessExpires, next.refreshHash, next.refreshExpires, graceSeconds]);
    if (again.rows[0]) return done(again.rows[0], true);
    await this.pool.query("DELETE FROM sessions WHERE id = $1", [old.rows[0].id]);
    return { kind: "reuse" };
  }

  async sessionLabels(userId: string) {
    const { rows } = await this.pool.query("SELECT DISTINCT label FROM sessions WHERE user_id = $1", [userId]);
    return rows.map((r) => r.label as string);
  }

  async listSessions(userId: string) {
    const { rows } = await this.pool.query(
      `SELECT id, label, created_at, last_used_at, COALESCE(refresh_expires_at, expires_at) AS until
       FROM sessions WHERE user_id = $1 AND COALESCE(refresh_expires_at, expires_at) > now() ORDER BY last_used_at DESC`, [userId]);
    return rows.map((r) => ({ id: r.id, label: r.label, createdAt: iso(r.created_at), lastUsedAt: iso(r.last_used_at), expiresAt: iso(r.until) }));
  }

  async deleteSession(accessHash: string) {
    await this.pool.query("DELETE FROM sessions WHERE token_hash = $1", [accessHash]);
  }

  async deleteSessionById(userId: string, sessionId: string) {
    const r = await this.pool.query("DELETE FROM sessions WHERE user_id = $1 AND id = $2", [userId, sessionId]);
    return (r.rowCount ?? 0) > 0;
  }

  async deleteOtherSessions(userId: string, keepSessionId: string | null) {
    const r = await this.pool.query("DELETE FROM sessions WHERE user_id = $1 AND ($2::uuid IS NULL OR id <> $2::uuid)", [userId, keepSessionId]);
    return r.rowCount ?? 0;
  }

  async setPassword(userId: string, passwordHash: string) {
    await this.pool.query(
      "UPDATE users SET password_hash = $2, password_changed_at = now(), failed_logins = 0, locked_until = NULL WHERE id = $1",
      [userId, passwordHash]);
  }

  async setUsername(userId: string, username: string) {
    try {
      await this.pool.query("UPDATE users SET username = $2 WHERE id = $1", [userId, username]);
      return true;
    } catch (e) {
      if (isUniqueViolation(e)) return false;
      throw e;
    }
  }

  async setLocale(userId: string, locale: string) {
    await this.pool.query("UPDATE users SET locale = $2 WHERE id = $1", [userId, locale]);
  }

  async setEmail(userId: string, email: string) {
    try {
      await this.pool.query("UPDATE users SET email = $2, email_verified_at = now() WHERE id = $1", [userId, email]);
      return true;
    } catch (e) {
      if (isUniqueViolation(e)) return false;
      throw e;
    }
  }

  async markVerified(userId: string) {
    await this.pool.query("UPDATE users SET email_verified_at = COALESCE(email_verified_at, now()) WHERE id = $1", [userId]);
  }

  async setAvatar(userId: string, image: Buffer | null, type: string | null) {
    await this.pool.query("UPDATE users SET avatar = $2, avatar_type = $3, avatar_updated_at = CASE WHEN $2::bytea IS NULL THEN NULL ELSE now() END WHERE id = $1",
      [userId, image, type]);
  }

  async getAvatar(userId: string) {
    const { rows } = await this.pool.query("SELECT avatar, avatar_type FROM users WHERE id = $1 AND avatar IS NOT NULL", [userId]);
    return rows[0] ? { image: rows[0].avatar as Buffer, type: rows[0].avatar_type as string } : null;
  }

  async createEmailToken(userId: string, purpose: TokenPurpose, linkHash: string, code: string, expires: Date, newEmail?: string) {
    // A new token replaces older unused ones of the same purpose.
    await this.pool.query("UPDATE email_tokens SET used_at = now() WHERE user_id = $1 AND purpose = $2 AND used_at IS NULL", [userId, purpose]);
    await this.pool.query(
      "INSERT INTO email_tokens (user_id, purpose, link_hash, code_hash, expires_at, new_email) VALUES ($1,$2,$3,$4,$5,$6)",
      [userId, purpose, linkHash, code, expires, newEmail ?? null]);
  }

  async emailTokenStats(userId: string, purpose: TokenPurpose) {
    const { rows } = await this.pool.query(
      `SELECT max(created_at) AS last, count(*) FILTER (WHERE created_at > now() - interval '1 hour')::int AS hour
       FROM email_tokens WHERE user_id = $1 AND purpose = $2`, [userId, purpose]);
    return { lastCreatedAt: rows[0]?.last ? new Date(rows[0].last) : null, lastHour: Number(rows[0]?.hour ?? 0) };
  }

  async consumeLinkToken(purpose: TokenPurpose, linkHash: string) {
    const { rows } = await this.pool.query(
      `UPDATE email_tokens SET used_at = now()
       WHERE purpose = $1 AND link_hash = $2 AND used_at IS NULL AND expires_at > now()
       RETURNING user_id, new_email`, [purpose, linkHash]);
    return rows[0] ? { userId: rows[0].user_id as string, newEmail: (rows[0].new_email as string | null) ?? null } : null;
  }

  async peekLinkToken(purpose: TokenPurpose, linkHash: string) {
    const { rows } = await this.pool.query(
      "SELECT user_id FROM email_tokens WHERE purpose = $1 AND link_hash = $2 AND used_at IS NULL AND expires_at > now()", [purpose, linkHash]);
    return rows[0] ? { userId: rows[0].user_id as string } : null;
  }

  async revokeTokens(userId: string) {
    await this.pool.query("UPDATE email_tokens SET used_at = now() WHERE user_id = $1 AND purpose <> 'verify' AND used_at IS NULL", [userId]);
  }

  async consumeCode(userId: string, purpose: TokenPurpose, hash: string, maxAttempts: number) {
    const { rows } = await this.pool.query(
      `SELECT id, code_hash, attempts, expires_at > now() AS valid, new_email FROM email_tokens
       WHERE user_id = $1 AND purpose = $2 AND used_at IS NULL ORDER BY created_at DESC LIMIT 1`, [userId, purpose]);
    const t = rows[0];
    if (!t) return { ok: false as const, reason: "invalid" as const };
    if (!t.valid) return { ok: false as const, reason: "expired" as const };
    if (Number(t.attempts) >= maxAttempts) return { ok: false as const, reason: "locked" as const };
    const a = Buffer.from(String(t.code_hash)), b = Buffer.from(hash);
    if (a.length !== b.length || !timingSafeEqual(a, b)) {
      await this.pool.query("UPDATE email_tokens SET attempts = attempts + 1 WHERE id = $1", [t.id]);
      return { ok: false as const, reason: Number(t.attempts) + 1 >= maxAttempts ? "locked" as const : "invalid" as const };
    }
    const used = await this.pool.query("UPDATE email_tokens SET used_at = now() WHERE id = $1 AND used_at IS NULL", [t.id]);
    if ((used.rowCount ?? 0) === 0) return { ok: false as const, reason: "invalid" as const };
    return { ok: true as const, newEmail: (t.new_email as string | null) ?? null };
  }

  async stats(userId: string) {
    const { rows } = await this.pool.query(
      `SELECT
         (SELECT count(*)::int FROM sync_threads WHERE user_id = $1 AND NOT deleted) AS threads,
         (SELECT count(*)::int FROM sync_messages WHERE user_id = $1 AND NOT deleted) AS messages,
         (SELECT COALESCE(sum(octet_length(text) + COALESCE(octet_length(activity), 0)), 0)::bigint FROM sync_messages WHERE user_id = $1) +
         (SELECT COALESCE(sum(octet_length(title)), 0)::bigint FROM sync_threads WHERE user_id = $1) +
         (SELECT COALESCE(octet_length(avatar), 0)::bigint FROM users WHERE id = $1) +
         (SELECT COALESCE(sum(bytes), 0)::bigint FROM sync_docs WHERE user_id = $1 AND NOT deleted) AS bytes,
         (SELECT count(*)::int FROM sync_docs WHERE user_id = $1 AND kind = 'project' AND NOT deleted) AS projects,
         (SELECT last_sync_at FROM users WHERE id = $1) AS last_sync`, [userId]);
    const r = rows[0];
    return { storageBytes: Number(r.bytes), threads: r.threads, messages: r.messages, projects: r.projects,
      lastSyncAt: r.last_sync ? iso(r.last_sync) : null };
  }

  async touchSync(userId: string) {
    await this.pool.query("UPDATE users SET last_sync_at = now() WHERE id = $1", [userId]);
  }

  /** Housekeeping: expired sessions/tokens, and accounts never verified within `unverifiedDays`. */
  async cleanup(unverifiedDays: number) {
    const s = await this.pool.query("DELETE FROM sessions WHERE COALESCE(refresh_expires_at, expires_at) < now()");
    const t = await this.pool.query("DELETE FROM email_tokens WHERE expires_at < now() - interval '1 day'");
    await this.pool.query("DELETE FROM login_codes WHERE expires_at < now() - interval '1 day'");
    await this.pool.query("DELETE FROM oauth_states WHERE expires_at < now()");
    const u = await this.pool.query(
      "DELETE FROM users WHERE email_verified_at IS NULL AND created_at < now() - make_interval(days => $1)", [unverifiedDays]);
    return { users: u.rowCount ?? 0, tokens: t.rowCount ?? 0, sessions: s.rowCount ?? 0 };
  }

  async pushDocs(userId: string, docs: SyncDoc[], quotaBytes: number) {
    const client = await this.pool.connect();
    try {
      await client.query("BEGIN");
      // Serialise pushes of one user so the quota check sees a consistent total.
      await client.query("SELECT pg_advisory_xact_lock(hashtext($1))", [userId]);
      const used = await client.query("SELECT COALESCE(sum(bytes), 0)::bigint AS b FROM sync_docs WHERE user_id = $1", [userId]);
      const current = await client.query(
        "SELECT kind, id, bytes FROM sync_docs WHERE user_id = $1 AND (kind, id) IN (SELECT * FROM unnest($2::text[], $3::text[]))",
        [userId, docs.map((d) => d.kind), docs.map((d) => d.id)]);
      const old = new Map(current.rows.map((r) => [`${r.kind}\u0000${r.id}`, Number(r.bytes)]));
      let total = Number(used.rows[0].b);
      for (const d of docs) total += (d.deleted ? 0 : Buffer.byteLength(d.data)) - (old.get(`${d.kind}\u0000${d.id}`) ?? 0);
      if (total > quotaBytes) {
        await client.query("ROLLBACK");
        return { ok: false, cursor: 0, usedBytes: Number(used.rows[0].b) };
      }
      for (const d of docs) {
        const data = d.deleted ? "" : d.data;
        await client.query(
          `INSERT INTO sync_docs (user_id, kind, id, data, bytes, updated_at, deleted) VALUES ($1,$2,$3,$4,$5,$6,$7)
           ON CONFLICT (user_id, kind, id) DO UPDATE SET data = EXCLUDED.data, bytes = EXCLUDED.bytes, updated_at = EXCLUDED.updated_at,
             deleted = EXCLUDED.deleted, version = nextval('sync_version_seq')
           WHERE EXCLUDED.updated_at >= sync_docs.updated_at`,
          [userId, d.kind, d.id, data, Buffer.byteLength(data), d.updatedAt, d.deleted]);
      }
      await client.query("COMMIT");
    } catch (e) {
      await client.query("ROLLBACK").catch(() => {});
      throw e;
    } finally {
      client.release();
    }
    const { rows } = await this.pool.query("SELECT last_value::bigint AS v FROM sync_version_seq");
    const used = await this.pool.query("SELECT COALESCE(sum(bytes), 0)::bigint AS b FROM sync_docs WHERE user_id = $1", [userId]);
    return { ok: true, cursor: Number(rows[0].v), usedBytes: Number(used.rows[0].b) };
  }

  /** Pages by count and size (project files can be large). */
  async docsSince(userId: string, cursor: number, maxDocs: number, maxBytes: number) {
    const { rows } = await this.pool.query(
      "SELECT kind, id, data, updated_at, deleted, version, bytes FROM sync_docs WHERE user_id = $1 AND version > $2 ORDER BY version LIMIT $3",
      [userId, cursor, maxDocs]);
    const docs: SyncDoc[] = [];
    let bytes = 0, next = cursor;
    for (const r of rows) {
      if (docs.length > 0 && bytes + Number(r.bytes) > maxBytes) break;
      bytes += Number(r.bytes);
      docs.push({ kind: r.kind, id: r.id, data: r.data, updatedAt: iso(r.updated_at), deleted: r.deleted });
      next = Number(r.version);
    }
    return { docs, cursor: next, hasMore: docs.length < rows.length || rows.length === maxDocs };
  }

  async totpState(userId: string) {
    const { rows } = await this.pool.query("SELECT totp_secret, totp_pending, totp_enabled_at FROM users WHERE id = $1", [userId]);
    const r = rows[0] ?? {};
    return { secret: r.totp_secret ?? null, pending: r.totp_pending ?? null, enabled: r.totp_enabled_at != null };
  }

  async setTotpPending(userId: string, sealed: string | null) {
    await this.pool.query("UPDATE users SET totp_pending = $2 WHERE id = $1", [userId, sealed]);
  }

  async enableTotp(userId: string, sealedSecret: string, recoveryHashes: string[]) {
    const client = await this.pool.connect();
    try {
      await client.query("BEGIN");
      await client.query("UPDATE users SET totp_secret = $2, totp_pending = NULL, totp_enabled_at = now() WHERE id = $1", [userId, sealedSecret]);
      await client.query("DELETE FROM recovery_codes WHERE user_id = $1", [userId]);
      for (const h of recoveryHashes) await client.query("INSERT INTO recovery_codes (user_id, code_hash) VALUES ($1, $2)", [userId, h]);
      await client.query("COMMIT");
    } catch (e) {
      await client.query("ROLLBACK").catch(() => {});
      throw e;
    } finally {
      client.release();
    }
  }

  async disableTotp(userId: string) {
    await this.pool.query("UPDATE users SET totp_secret = NULL, totp_pending = NULL, totp_enabled_at = NULL, totp_last_step = 0 WHERE id = $1", [userId]);
    await this.pool.query("DELETE FROM recovery_codes WHERE user_id = $1", [userId]);
  }

  async useTotpStep(userId: string, step: number) {
    const r = await this.pool.query("UPDATE users SET totp_last_step = $2 WHERE id = $1 AND totp_last_step < $2", [userId, step]);
    return (r.rowCount ?? 0) > 0;
  }

  async useRecoveryCode(userId: string, codeHash: string) {
    const r = await this.pool.query(
      "UPDATE recovery_codes SET used_at = now() WHERE user_id = $1 AND code_hash = $2 AND used_at IS NULL", [userId, codeHash]);
    return (r.rowCount ?? 0) > 0;
  }

  async remainingRecoveryCodes(userId: string) {
    const { rows } = await this.pool.query("SELECT count(*)::int AS n FROM recovery_codes WHERE user_id = $1 AND used_at IS NULL", [userId]);
    return rows[0].n as number;
  }

  async createChallenge(challengeHash: string, userId: string, deviceName: string, expires: Date) {
    await this.pool.query("DELETE FROM login_challenges WHERE expires_at < now()");
    await this.pool.query("INSERT INTO login_challenges (challenge_hash, user_id, device_name, expires_at) VALUES ($1,$2,$3,$4)",
      [challengeHash, userId, deviceName.slice(0, 100), expires]);
  }

  async peekChallenge(challengeHash: string, maxAttempts: number) {
    const { rows } = await this.pool.query(
      `UPDATE login_challenges SET attempts = attempts + 1
       WHERE challenge_hash = $1 AND expires_at > now() AND attempts < $2 RETURNING user_id, device_name`, [challengeHash, maxAttempts]);
    return rows[0] ? { userId: rows[0].user_id as string, deviceName: rows[0].device_name as string } : null;
  }

  async dropChallenge(challengeHash: string) {
    await this.pool.query("DELETE FROM login_challenges WHERE challenge_hash = $1", [challengeHash]);
  }

  async googleUser(sub: string, email: string) {
    const bySub = await this.pool.query(
      `SELECT ${USER_COLS}, u.password_hash, u.failed_logins, u.locked_until FROM users u WHERE u.google_sub = $1`, [sub]);
    if (bySub.rows[0]) return { user: toStored(bySub.rows[0]), linked: "sub" as const };
    const byEmail = await this.findUserByEmail(email);
    return byEmail ? { user: byEmail, linked: "email" as const } : null;
  }

  /** Links a Google account. An unverified account with the same e-mail may have been created by someone
   *  else: its password and sessions are invalidated so only the mailbox owner keeps access. */
  async linkGoogle(userId: string, sub: string, resetPassword: boolean) {
    await this.pool.query(
      `UPDATE users SET google_sub = $2, email_verified_at = COALESCE(email_verified_at, now()),
         password_hash = CASE WHEN $3 THEN 'disabled' ELSE password_hash END
       WHERE id = $1`, [userId, sub, resetPassword]);
    if (resetPassword) await this.pool.query("DELETE FROM sessions WHERE user_id = $1", [userId]);
  }

  async saveOAuthState(stateHash: string, verifier: string, client: string, expires: Date) {
    await this.pool.query("DELETE FROM oauth_states WHERE expires_at < now()");
    await this.pool.query("INSERT INTO oauth_states (state_hash, verifier, client, expires_at) VALUES ($1,$2,$3,$4)",
      [stateHash, verifier, client, expires]);
  }

  async takeOAuthState(stateHash: string) {
    const { rows } = await this.pool.query(
      "DELETE FROM oauth_states WHERE state_hash = $1 AND expires_at > now() RETURNING verifier, client", [stateHash]);
    return rows[0] ? { verifier: rows[0].verifier as string, client: rows[0].client as string } : null;
  }

  async createLoginCode(codeHash: string, userId: string, expires: Date, appChallenge: string | null = null) {
    await this.pool.query("INSERT INTO login_codes (code_hash, user_id, expires_at, app_challenge) VALUES ($1,$2,$3,$4)", [codeHash, userId, expires, appChallenge]);
  }

  /** Uses the code up. With a challenge, the matching verifier hash is required (a wrong one also uses it up). */
  async takeLoginCode(codeHash: string, verifierChallenge: string | null = null) {
    const { rows } = await this.pool.query(
      "UPDATE login_codes SET used_at = now() WHERE code_hash = $1 AND used_at IS NULL AND expires_at > now() RETURNING user_id, app_challenge", [codeHash]);
    if (!rows[0] || (rows[0].app_challenge && rows[0].app_challenge !== verifierChallenge)) return null;
    return rows[0].user_id as string;
  }

  async createPendingLink(codeHash: string, userId: string, provider: string, payload: string, expires: Date) {
    await this.pool.query("DELETE FROM pending_links WHERE expires_at < now()");
    await this.pool.query("INSERT INTO pending_links (code_hash, user_id, provider, payload, expires_at) VALUES ($1,$2,$3,$4,$5)", [codeHash, userId, provider, payload, expires]);
  }

  /** Always uses the code up – also when another account presents it. */
  async takePendingLink(codeHash: string) {
    const { rows } = await this.pool.query(
      "DELETE FROM pending_links WHERE code_hash = $1 AND expires_at > now() RETURNING user_id, provider, payload", [codeHash]);
    return rows[0] ? { userId: rows[0].user_id as string, provider: rows[0].provider as string, payload: rows[0].payload as string } : null;
  }

  // --- Administration: role and fresh second factor ---

  async adminRole(userId: string) {
    const { rows } = await this.pool.query("SELECT role FROM users WHERE id = $1", [userId]);
    const r = rows[0]?.role as string | null | undefined;
    return r === "owner" || r === "admin" ? r : null;
  }

  async elevate(sessionId: string, until: Date) {
    await this.pool.query("UPDATE sessions SET elevated_until = $2 WHERE id = $1", [sessionId, until]);
  }

  async isElevated(sessionId: string) {
    const { rows } = await this.pool.query("SELECT elevated_until > now() AS ok FROM sessions WHERE id = $1", [sessionId]);
    return rows[0]?.ok === true;
  }

  async isLocked(userId: string) {
    const { rows } = await this.pool.query("SELECT locked_until > now() AS locked FROM users WHERE id = $1", [userId]);
    return rows[0]?.locked === true;
  }

  // --- Connected accounts ---------------------------------------------------

  private static identity(r: Record<string, unknown>): IdentityRow {
    return {
      id: r.id as string, userId: r.user_id as string, provider: r.provider as string, subject: r.subject as string,
      email: (r.email as string) ?? null, emailVerified: r.email_verified === true,
      displayName: (r.display_name as string) ?? null, username: (r.username as string) ?? null,
      avatarUrl: (r.avatar_url as string) ?? null, scopes: (r.scopes as string) ?? "",
      accessToken: (r.access_token as string) ?? null, refreshToken: (r.refresh_token as string) ?? null,
      tokenExpiresAt: r.token_expires_at ? new Date(r.token_expires_at as string) : null,
      linkedAt: new Date(r.linked_at as string), lastLoginAt: r.last_login_at ? new Date(r.last_login_at as string) : null,
      needsReauth: r.needs_reauth === true,
    };
  }

  async identityBySubject(provider: string, subject: string) {
    const { rows } = await this.pool.query("SELECT * FROM user_identities WHERE provider = $1 AND subject = $2", [provider, subject]);
    return rows[0] ? PgAccountStore.identity(rows[0]) : null;
  }

  async identities(userId: string) {
    const { rows } = await this.pool.query("SELECT * FROM user_identities WHERE user_id = $1 ORDER BY linked_at", [userId]);
    return rows.map(PgAccountStore.identity);
  }

  async saveIdentity(userId: string, i: IdentityInput) {
    const client = await this.pool.connect();
    try {
      await client.query("BEGIN");
      const owner = await client.query("SELECT user_id FROM user_identities WHERE provider = $1 AND subject = $2 FOR UPDATE", [i.provider, i.subject]);
      if (owner.rows[0] && owner.rows[0].user_id !== userId) { await client.query("ROLLBACK"); return { ok: false as const, reason: "taken" as const }; }
      const mine = await client.query("SELECT subject FROM user_identities WHERE user_id = $1 AND provider = $2 FOR UPDATE", [userId, i.provider]);
      if (mine.rows[0] && mine.rows[0].subject !== i.subject) { await client.query("ROLLBACK"); return { ok: false as const, reason: "other_subject" as const }; }
      const tokens = i.accessToken !== undefined;
      await client.query(
        `INSERT INTO user_identities (user_id, provider, subject, email, email_verified, display_name, username, avatar_url, scopes,
           access_token, refresh_token, token_expires_at, last_login_at)
         VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12, now())
         ON CONFLICT (provider, subject) DO UPDATE SET email = COALESCE(EXCLUDED.email, user_identities.email),
           email_verified = CASE WHEN EXCLUDED.email IS NULL THEN user_identities.email_verified ELSE EXCLUDED.email_verified END,
           display_name = COALESCE(EXCLUDED.display_name, user_identities.display_name),
           username = COALESCE(EXCLUDED.username, user_identities.username),
           avatar_url = COALESCE(EXCLUDED.avatar_url, user_identities.avatar_url),
           scopes = CASE WHEN $13 THEN EXCLUDED.scopes ELSE user_identities.scopes END,
           access_token = CASE WHEN $13 THEN EXCLUDED.access_token ELSE user_identities.access_token END,
           refresh_token = CASE WHEN $13 THEN EXCLUDED.refresh_token ELSE user_identities.refresh_token END,
           token_expires_at = CASE WHEN $13 THEN EXCLUDED.token_expires_at ELSE user_identities.token_expires_at END,
           needs_reauth = false`,
        [userId, i.provider, i.subject, i.email, i.emailVerified, i.displayName, i.username, i.avatarUrl, i.scopes,
          i.accessToken ?? null, i.refreshToken ?? null, i.tokenExpiresAt ?? null, tokens]);
      // Google sign-ins of older app versions look at users.google_sub.
      if (i.provider === "google") await client.query("UPDATE users SET google_sub = $2 WHERE id = $1", [userId, i.subject]);
      await client.query("COMMIT");
      return { ok: true as const, created: !owner.rows[0] };
    } catch (e) { await client.query("ROLLBACK"); throw e; } finally { client.release(); }
  }

  async touchIdentityLogin(id: string) {
    await this.pool.query("UPDATE user_identities SET last_login_at = now() WHERE id = $1", [id]);
  }

  async removeIdentity(userId: string, provider: string) {
    const { rows } = await this.pool.query("DELETE FROM user_identities WHERE user_id = $1 AND provider = $2 RETURNING *", [userId, provider]);
    if (provider === "google") await this.pool.query("UPDATE users SET google_sub = NULL WHERE id = $1", [userId]);
    await this.pool.query("UPDATE users SET preferred_login = NULL WHERE id = $1 AND preferred_login = $2", [userId, provider]);
    return rows[0] ? PgAccountStore.identity(rows[0]) : null;
  }

  async setIdentityTokens(id: string, t: { accessToken: string | null; refreshToken?: string | null; expiresAt?: Date | null; scopes?: string }) {
    await this.pool.query(
      `UPDATE user_identities SET access_token = $2, refresh_token = COALESCE($3, refresh_token), token_expires_at = $4,
         scopes = COALESCE($5, scopes), needs_reauth = false WHERE id = $1`,
      [id, t.accessToken, t.refreshToken ?? null, t.expiresAt ?? null, t.scopes ?? null]);
  }

  async markIdentityReauth(id: string, needed: boolean) {
    await this.pool.query("UPDATE user_identities SET needs_reauth = $2 WHERE id = $1", [id, needed]);
  }

  async hasPassword(userId: string) {
    const { rows } = await this.pool.query("SELECT password_hash <> 'disabled' AS has FROM users WHERE id = $1", [userId]);
    return rows[0]?.has === true;
  }

  async preferredLogin(userId: string) {
    const { rows } = await this.pool.query("SELECT preferred_login FROM users WHERE id = $1", [userId]);
    return (rows[0]?.preferred_login as string) ?? null;
  }

  async setPreferredLogin(userId: string, method: string | null) {
    await this.pool.query("UPDATE users SET preferred_login = $2 WHERE id = $1", [userId, method]);
  }

  async releaseUnverifiedEmail(userId: string) {
    await this.pool.query(
      `UPDATE users SET email = 'released+' || id::text || '@invalid.smartcode', password_hash = 'disabled'
       WHERE id = $1 AND email_verified_at IS NULL`, [userId]);
    await this.pool.query("DELETE FROM sessions WHERE user_id = $1", [userId]);
  }

  async saveOAuthStateV2(stateHash: string, s: OAuthStateInput, expires: Date) {
    await this.pool.query("DELETE FROM oauth_states WHERE expires_at < now()");
    await this.pool.query(
      `INSERT INTO oauth_states (state_hash, verifier, client, provider, intent, link_user_id, nonce, expires_at, app_challenge)
       VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9)`,
      [stateHash, s.verifier, s.client, s.provider, s.intent, s.linkUserId, s.nonce, expires, s.appChallenge ?? null]);
  }

  async takeOAuthStateV2(stateHash: string) {
    const { rows } = await this.pool.query(
      "DELETE FROM oauth_states WHERE state_hash = $1 AND expires_at > now() RETURNING *", [stateHash]);
    const r = rows[0];
    return r ? { verifier: r.verifier as string, client: r.client as string, provider: r.provider as string, intent: r.intent as string,
      linkUserId: (r.link_user_id as string) ?? null, nonce: (r.nonce as string) ?? null, appChallenge: (r.app_challenge as string) ?? null } : null;
  }

  async createLinkTicket(ticketHash: string, userId: string, provider: string, intent: string, expires: Date) {
    await this.pool.query("DELETE FROM link_tickets WHERE expires_at < now()");
    await this.pool.query("INSERT INTO link_tickets (ticket_hash, user_id, provider, intent, expires_at) VALUES ($1,$2,$3,$4,$5)",
      [ticketHash, userId, provider, intent, expires]);
  }

  async takeLinkTicket(ticketHash: string) {
    const { rows } = await this.pool.query(
      "DELETE FROM link_tickets WHERE ticket_hash = $1 AND expires_at > now() RETURNING user_id, provider, intent", [ticketHash]);
    return rows[0] ? { userId: rows[0].user_id as string, provider: rows[0].provider as string, intent: rows[0].intent as string } : null;
  }

  async systemSecrets() {
    const { rows } = await this.pool.query("SELECT name, sealed, masked, updated_at FROM system_secrets ORDER BY name");
    return rows.map((r) => ({ name: r.name as string, sealed: r.sealed as string, masked: r.masked as string, updatedAt: new Date(r.updated_at as string) }));
  }

  async putSystemSecret(name: string, sealed: string, masked: string, by: string | null) {
    await this.pool.query(
      `INSERT INTO system_secrets (name, sealed, masked, updated_by) VALUES ($1,$2,$3,$4)
       ON CONFLICT (name) DO UPDATE SET sealed = EXCLUDED.sealed, masked = EXCLUDED.masked, updated_by = EXCLUDED.updated_by, updated_at = now()`,
      [name, sealed, masked, by]);
  }

  async deleteSystemSecret(name: string) {
    await this.pool.query("DELETE FROM system_secrets WHERE name = $1", [name]);
  }

  async ownerId() {
    // Only the activated owner. (The oldest account or an old setting never counts.)
    const { rows } = await this.pool.query("SELECT id FROM users WHERE role = 'owner' LIMIT 1");
    return (rows[0]?.id as string) ?? null;
  }

  async appliedMigrations() {
    const { rows } = await this.pool.query("SELECT count(*)::int AS n FROM schema_migrations");
    return Number(rows[0]?.n ?? 0);
  }

  async identityTokenRows() {
    const { rows } = await this.pool.query(
      "SELECT id, user_id, provider, access_token, refresh_token FROM user_identities WHERE access_token IS NOT NULL OR refresh_token IS NOT NULL");
    return rows.map((r) => ({ id: r.id as string, userId: r.user_id as string, provider: r.provider as string,
      accessToken: (r.access_token as string) ?? null, refreshToken: (r.refresh_token as string) ?? null }));
  }

  async resealIdentityTokens(id: string, accessToken: string | null, refreshToken: string | null) {
    await this.pool.query("UPDATE user_identities SET access_token = $2, refresh_token = $3 WHERE id = $1", [id, accessToken, refreshToken]);
  }

  async vaultList(userId: string): Promise<VaultRow[]> {
    const { rows } = await this.pool.query(
      "SELECT name, sealed, masked, updated_at FROM vault_secrets WHERE user_id = $1 ORDER BY name", [userId]);
    return rows.map((r) => ({ name: r.name as string, sealed: r.sealed as string, masked: r.masked as string, updatedAt: r.updated_at as Date }));
  }

  async vaultPut(userId: string, name: string, sealed: string, masked: string, onlyIfMissing = false) {
    const keyId = sealed.split(".")[1] ?? "";
    const { rows } = await this.pool.query(
      `INSERT INTO vault_secrets (user_id, name, sealed, key_id, masked) VALUES ($1,$2,$3,$4,$5)
       ON CONFLICT (user_id, name) DO ${onlyIfMissing ? "NOTHING" : "UPDATE SET sealed = EXCLUDED.sealed, key_id = EXCLUDED.key_id, masked = EXCLUDED.masked, updated_at = now()"}
       RETURNING updated_at`, [userId, name, sealed, keyId, masked]);
    if (rows[0]) return { written: true, updatedAt: rows[0].updated_at as Date };
    const existing = await this.pool.query("SELECT updated_at FROM vault_secrets WHERE user_id = $1 AND name = $2", [userId, name]);
    return { written: false, updatedAt: (existing.rows[0]?.updated_at as Date) ?? new Date() };
  }

  async vaultDelete(userId: string, name: string) {
    const r = await this.pool.query("DELETE FROM vault_secrets WHERE user_id = $1 AND name = $2", [userId, name]);
    return (r.rowCount ?? 0) > 0;
  }

  async vaultCount(userId: string) {
    const { rows } = await this.pool.query("SELECT count(*)::int AS n FROM vault_secrets WHERE user_id = $1", [userId]);
    return rows[0].n as number;
  }

  async vaultStale(keyId: string, limit: number) {
    const { rows } = await this.pool.query(
      "SELECT user_id, name, sealed FROM vault_secrets WHERE key_id <> $1 LIMIT $2", [keyId, limit]);
    return rows.map((r) => ({ userId: r.user_id as string, name: r.name as string, sealed: r.sealed as string }));
  }

  async vaultReseal(userId: string, name: string, sealed: string) {
    await this.pool.query("UPDATE vault_secrets SET sealed = $3, key_id = $4 WHERE user_id = $1 AND name = $2",
      [userId, name, sealed, sealed.split(".")[1] ?? ""]);
  }

  async deleteUser(userId: string) {
    await this.pool.query("DELETE FROM vault_secrets WHERE user_id = $1", [userId]);
    await this.pool.query("DELETE FROM sync_messages WHERE user_id = $1", [userId]);
    await this.pool.query("DELETE FROM sync_threads WHERE user_id = $1", [userId]);
    await this.pool.query("DELETE FROM users WHERE id = $1", [userId]);
  }

  /** Last-write-wins upsert. Rows owned by other users are never touched. */
  /** Bytes an account uses for chats and documents (a thread or message counts at least 200 bytes). */
  private async storageBytes(client: pg.PoolClient, userId: string) {
    const { rows } = await client.query(
      `SELECT (SELECT COALESCE(sum(octet_length(text) + COALESCE(octet_length(activity), 0) + 200), 0) FROM sync_messages WHERE user_id = $1)
            + (SELECT count(*) * 200 FROM sync_threads WHERE user_id = $1)
            + (SELECT COALESCE(sum(bytes), 0) FROM sync_docs WHERE user_id = $1 AND NOT deleted) AS n`, [userId]);
    return Number(rows[0].n);
  }

  async pushChanges(userId: string, threads: SyncThread[], messages: SyncMessage[], quotaBytes?: number) {
    const client = await this.pool.connect();
    try {
      await client.query("BEGIN");
      const incoming = threads.filter((t) => !t.deleted).length * 200
        + messages.reduce((n, m) => n + (m.deleted ? 0 : Buffer.byteLength(m.text) + Buffer.byteLength(m.activity ?? "") + 200), 0);
      // Deleting always works, also with a full account.
      if (quotaBytes != null && incoming > 0) {
        await client.query("SELECT pg_advisory_xact_lock(hashtext($1))", [userId]);
        if ((await this.storageBytes(client, userId)) + incoming > quotaBytes) { await client.query("ROLLBACK"); return null; }
      }
      for (const t of threads) {
        await client.query(
          `INSERT INTO sync_threads (id, user_id, title, pinned, archived, selection, created_at, updated_at, deleted, project_id)
           VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10)
           ON CONFLICT (id) DO UPDATE SET title = EXCLUDED.title, pinned = EXCLUDED.pinned, archived = EXCLUDED.archived,
             selection = EXCLUDED.selection, updated_at = EXCLUDED.updated_at, deleted = EXCLUDED.deleted, project_id = EXCLUDED.project_id,
             version = nextval('sync_version_seq')
           WHERE sync_threads.user_id = EXCLUDED.user_id AND EXCLUDED.updated_at >= sync_threads.updated_at
             AND NOT sync_threads.deleted`,
          [t.id, userId, noNul(t.title), t.pinned, t.archived, noNul(t.selection), t.createdAt, t.updatedAt, t.deleted, t.projectId ?? null]);
      }
      for (const m of messages) {
        await client.query(
          `INSERT INTO sync_messages (id, thread_id, user_id, role, text, model_name, provider, created_at, updated_at, deleted, activity)
           SELECT $1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11
           WHERE EXISTS (SELECT 1 FROM sync_threads WHERE id = $2 AND user_id = $3)
           ON CONFLICT (id) DO UPDATE SET text = EXCLUDED.text, model_name = EXCLUDED.model_name, provider = EXCLUDED.provider,
             -- Older apps do not send it: it stays while the answer is the same.
             activity = CASE WHEN EXCLUDED.deleted THEN NULL WHEN EXCLUDED.activity IS NOT NULL THEN EXCLUDED.activity
                             WHEN EXCLUDED.text = sync_messages.text THEN sync_messages.activity END,
             updated_at = EXCLUDED.updated_at, deleted = EXCLUDED.deleted, version = nextval('sync_version_seq')
           WHERE sync_messages.user_id = EXCLUDED.user_id AND EXCLUDED.updated_at >= sync_messages.updated_at
             AND NOT sync_messages.deleted`,
          [m.id, m.threadId, userId, m.role, noNul(m.text), m.modelName && noNul(m.modelName), m.provider && noNul(m.provider), m.createdAt, m.updatedAt, m.deleted,
           m.activity && !m.deleted ? noNul(m.activity) : null]);
      }
      // Deleting a thread deletes its messages for every device.
      const deletedThreads = threads.filter((t) => t.deleted).map((t) => t.id);
      if (deletedThreads.length) {
        await client.query(
          `UPDATE sync_messages SET deleted = true, text = '', activity = NULL, updated_at = now(), version = nextval('sync_version_seq')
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
        projectId: r.project_id ?? null, createdAt: iso(r.created_at), updatedAt: iso(r.updated_at), deleted: r.deleted })),
      messages: messages.map((r) => ({ id: r.id, threadId: r.thread_id, role: r.role, text: r.text, modelName: r.model_name,
        provider: r.provider, activity: r.activity ?? null, createdAt: iso(r.created_at), updatedAt: iso(r.updated_at), deleted: r.deleted })),
      cursor: next,
      hasMore,
    };
  }
}
