// Two-factor authentication with time-based one-time codes (RFC 6238 / RFC 4226: HMAC-SHA1, 30 s, 6 digits),
// as used by Apple Passwords, Google Authenticator, 1Password and others. The shared secret is stored
// encrypted (AES-256-GCM, Node's crypto) with a server-side key.
import { createCipheriv, createDecipheriv, createHmac, randomBytes, timingSafeEqual } from "node:crypto";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import path from "node:path";

const B32 = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";

export function base32Encode(buf: Buffer): string {
  let bits = 0, value = 0, out = "";
  for (const byte of buf) {
    value = (value << 8) | byte; bits += 8;
    while (bits >= 5) { out += B32[(value >>> (bits - 5)) & 31]; bits -= 5; }
  }
  if (bits > 0) out += B32[(value << (5 - bits)) & 31];
  return out;
}

export function base32Decode(s: string): Buffer {
  const clean = s.toUpperCase().replace(/[\s=-]/g, "");
  let bits = 0, value = 0;
  const out: number[] = [];
  for (const ch of clean) {
    const i = B32.indexOf(ch);
    if (i < 0) throw new Error("invalid base32");
    value = (value << 5) | i; bits += 5;
    if (bits >= 8) { out.push((value >>> (bits - 8)) & 255); bits -= 8; }
  }
  return Buffer.from(out);
}

export function hotp(secret: Buffer, counter: number): string {
  const msg = Buffer.alloc(8);
  msg.writeBigUInt64BE(BigInt(counter));
  const mac = createHmac("sha1", secret).update(msg).digest();
  const offset = mac[mac.length - 1]! & 0x0f;
  const bin = ((mac[offset]! & 0x7f) << 24) | (mac[offset + 1]! << 16) | (mac[offset + 2]! << 8) | mac[offset + 3]!;
  return String(bin % 1_000_000).padStart(6, "0");
}

export const totpCounter = (now = Date.now()) => Math.floor(now / 1000 / 30);

/** Returns the matched time step (±1 step for clock drift) or null. */
export function verifyTotp(secret: Buffer, code: string, now = Date.now()): number | null {
  if (!/^\d{6}$/.test(code)) return null;
  const c = totpCounter(now);
  for (const step of [c - 1, c, c + 1]) {
    const a = Buffer.from(hotp(secret, step)), b = Buffer.from(code);
    if (timingSafeEqual(a, b)) return step;
  }
  return null;
}

export function newTotpSecret(): string { return base32Encode(randomBytes(20)); }

export function otpauthUrl(secret: string, account: string, issuer = "SmartCode"): string {
  const label = encodeURIComponent(`${issuer}:${account}`);
  return `otpauth://totp/${label}?secret=${secret}&issuer=${encodeURIComponent(issuer)}&algorithm=SHA1&digits=6&period=30`;
}

export function recoveryCodes(n = 10): string[] {
  return Array.from({ length: n }, () => {
    const raw = base32Encode(randomBytes(6)).slice(0, 10).toLowerCase();
    return `${raw.slice(0, 5)}-${raw.slice(5)}`;
  });
}

/** Encryption of stored secrets with a 32-byte key (env DATA_ENCRYPTION_KEY, else a key file in DATA_DIR). */
export class SecretBox {
  private constructor(private readonly key: Buffer) {}

  static fromEnvOrFile(hexKey: string | undefined, dataDir: string): SecretBox {
    if (hexKey) {
      const k = Buffer.from(hexKey, "hex");
      if (k.length !== 32) throw new Error("DATA_ENCRYPTION_KEY must be 64 hex characters");
      return new SecretBox(k);
    }
    const dir = path.join(dataDir, "keys");
    const file = path.join(dir, "data.key");
    // "wx" creates the key only when there is none – also when two processes start at the same moment.
    mkdirSync(dir, { recursive: true, mode: 0o700 });
    try { writeFileSync(file, randomBytes(32).toString("hex"), { mode: 0o600, flag: "wx" }); }
    catch (e) { if ((e as NodeJS.ErrnoException).code !== "EEXIST") throw e; }
    return new SecretBox(Buffer.from(readFileSync(file, "utf8").trim(), "hex"));
  }

  static forTests(): SecretBox { return new SecretBox(randomBytes(32)); }

  seal(plain: string): string {
    const iv = randomBytes(12);
    const c = createCipheriv("aes-256-gcm", this.key, iv);
    const enc = Buffer.concat([c.update(plain, "utf8"), c.final()]);
    return `v1.${iv.toString("base64url")}.${c.getAuthTag().toString("base64url")}.${enc.toString("base64url")}`;
  }

  open(sealed: string): string {
    const [v, iv, tag, data] = sealed.split(".");
    if (v !== "v1" || !iv || !tag || !data) throw new Error("unknown secret format");
    const d = createDecipheriv("aes-256-gcm", this.key, Buffer.from(iv, "base64url"), { authTagLength: 16 });
    d.setAuthTag(Buffer.from(tag, "base64url"));
    return Buffer.concat([d.update(Buffer.from(data, "base64url")), d.final()]).toString("utf8");
  }
}
