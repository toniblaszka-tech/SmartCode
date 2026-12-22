import { createCipheriv, createDecipheriv, randomBytes } from "node:crypto";
import { mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import path from "node:path";

/**
 * Encryption of the users' API keys (SmartCode Secure Vault).
 *
 * - AES-256-GCM with a random 96-bit IV per value; the user id and the entry name are bound as additional
 *   authenticated data, so a sealed value can't be moved to another account or entry.
 * - Key ring with key ids: new values use the current key, old values stay readable until they are re-sealed
 *   (rotation: `node dist/cli/vaultRotate.js`).
 * - Keys live outside the database: VAULT_KEYS ("id:hex,id:hex", last = current) or DATA_DIR/keys/vault.json
 *   (mode 600). The file is excluded from the regular file backups (see deploy/backup.sh).
 */
export class VaultCipher {
  private constructor(private readonly keys: Map<string, Buffer>, private current: string, private readonly file?: string) {}

  static fromEnvOrFile(env: string | undefined, dataDir: string): VaultCipher {
    if (env && env.trim()) {
      const keys = new Map<string, Buffer>();
      let last = "";
      for (const part of env.split(",").map((s) => s.trim()).filter(Boolean)) {
        const [id, hex] = part.split(":");
        if (!id || !/^[A-Za-z0-9_-]{1,20}$/.test(id) || !hex || !/^[0-9a-fA-F]{64}$/.test(hex)) {
          throw new Error("VAULT_KEYS must look like id:64hex[,id:64hex] (last one is current)");
        }
        keys.set(id, Buffer.from(hex, "hex"));
        last = id;
      }
      return new VaultCipher(keys, last);
    }
    const dir = path.join(dataDir, "keys");
    const file = path.join(dir, "vault.json");
    // "wx" creates the key only when there is none – also when two processes start at the same moment.
    mkdirSync(dir, { recursive: true, mode: 0o700 });
    const id = VaultCipher.newKeyId();
    try { writeFileSync(file, JSON.stringify({ current: id, keys: { [id]: randomBytes(32).toString("hex") } }), { mode: 0o600, flag: "wx" }); }
    catch (e) { if ((e as NodeJS.ErrnoException).code !== "EEXIST") throw e; }
    const raw = JSON.parse(readFileSync(file, "utf8")) as { current: string; keys: Record<string, string> };
    const keys = new Map(Object.entries(raw.keys).map(([id, hex]) => [id, Buffer.from(hex, "hex")] as [string, Buffer]));
    if (!keys.has(raw.current)) throw new Error("vault.json: current key missing");
    return new VaultCipher(keys, raw.current, file);
  }

  static forTests(): VaultCipher {
    return new VaultCipher(new Map([["t1", randomBytes(32)]]), "t1");
  }

  static newKeyId(): string {
    return `k${new Date().toISOString().slice(0, 10).replace(/-/g, "")}${randomBytes(2).toString("hex")}`;
  }

  get currentKeyId(): string { return this.current; }

  /** Adds a new current key (persisted when the ring comes from the key file). Returns its id. */
  rotate(): string {
    const id = VaultCipher.newKeyId();
    this.keys.set(id, randomBytes(32));
    this.current = id;
    if (this.file) {
      const keys = Object.fromEntries([...this.keys].map(([k, v]) => [k, v.toString("hex")]));
      const tmp = `${this.file}.new`;
      writeFileSync(tmp, JSON.stringify({ current: id, keys }), { mode: 0o600 });
      renameSync(tmp, this.file);
    }
    return id;
  }

  static aad(userId: string, name: string): Buffer { return Buffer.from(`smartcode-vault:${userId}:${name}`, "utf8"); }

  seal(plain: string, userId: string, name: string): string {
    const key = this.keys.get(this.current)!;
    const iv = randomBytes(12);
    const c = createCipheriv("aes-256-gcm", key, iv);
    c.setAAD(VaultCipher.aad(userId, name));
    const enc = Buffer.concat([c.update(plain, "utf8"), c.final()]);
    return `vault1.${this.current}.${iv.toString("base64url")}.${c.getAuthTag().toString("base64url")}.${enc.toString("base64url")}`;
  }

  open(sealed: string, userId: string, name: string): string {
    const [v, id, iv, tag, data] = sealed.split(".");
    if (v !== "vault1" || !id || !iv || !tag || data === undefined) throw new Error("unknown vault format");
    const key = this.keys.get(id);
    if (!key) throw new Error(`vault key ${id} is missing`);
    const d = createDecipheriv("aes-256-gcm", key, Buffer.from(iv, "base64url"), { authTagLength: 16 });
    d.setAAD(VaultCipher.aad(userId, name));
    d.setAuthTag(Buffer.from(tag, "base64url"));
    return Buffer.concat([d.update(Buffer.from(data, "base64url")), d.final()]).toString("utf8");
  }

  static keyIdOf(sealed: string): string { return sealed.split(".")[1] ?? ""; }
}

/**
 * Names of the entries that may be stored – the app's Keychain names for API keys, base URLs, search,
 * 3D and connector tokens. Subscription sign-ins (ChatGPT OAuth) and SmartCode's own session never go here.
 */
const ALLOWED: RegExp[] = [
  /^[a-z0-9_-]{2,40}\.api\.key$/,
  /^[a-z0-9_-]{2,40}\.base\.url$/,
  /^research\.search\.[a-z0-9_-]{2,40}$/,
  /^scene3d\.[a-z0-9_-]{2,40}\.apikey$/,
  /^connector\.[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\.token$/,
];
const BLOCKED = /siwc|session|refresh|oauth|smartcode\.sync/i;

export function isVaultName(name: string): boolean {
  return name.length <= 120 && !BLOCKED.test(name) && ALLOWED.some((r) => r.test(name));
}

export const MAX_VAULT_VALUE = 8_192;
export const MAX_VAULT_ITEMS = 200;

/** What may be shown about a value: base URLs by origin, secrets as prefix…last four. Never the whole secret. */
export function maskVaultValue(name: string, value: string): string {
  if (name.endsWith(".base.url")) {
    try { const u = new URL(value); return `${u.protocol}//${u.host}`; } catch { return "(invalid URL)"; }
  }
  const v = value.trim();
  if (v.length < 12) return "••••";
  return `${v.slice(0, 3)}…${v.slice(-4)}`;
}

/** Base URLs must be http(s) URLs without embedded credentials. */
export function validVaultValue(name: string, value: string): string | null {
  if (!value || value.length > MAX_VAULT_VALUE) return "Wert fehlt oder ist zu lang.";
  if (/[\u0000-\u001f]/.test(value)) return "Der Wert enthält Steuerzeichen.";
  if (name.endsWith(".base.url")) {
    let u: URL;
    try { u = new URL(value); } catch { return "Ungültige URL."; }
    if (u.protocol !== "https:" && u.protocol !== "http:") return "Nur http(s)-Adressen sind erlaubt.";
    if (u.username || u.password) return "Zugangsdaten gehören nicht in die URL.";
  }
  return null;
}
