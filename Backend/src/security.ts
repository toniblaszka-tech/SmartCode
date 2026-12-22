import { createHash, randomBytes, timingSafeEqual } from "node:crypto";
import path from "node:path";

export function sha256Hex(value: string): string {
  return createHash("sha256").update(value, "utf8").digest("hex");
}

/** Constant-time check of a bearer token against configured SHA-256 hashes. */
export function verifyToken(token: string | undefined, allowedHashes: string[]): boolean {
  if (!token || token.length < 32 || token.length > 256) return false;
  const candidate = Buffer.from(sha256Hex(token), "hex");
  let ok = false;
  for (const h of allowedHashes) {
    const expected = Buffer.from(h, "hex");
    if (expected.length === candidate.length && timingSafeEqual(expected, candidate)) ok = true;
  }
  return ok;
}

export function bearer(header: string | undefined): string | undefined {
  if (!header) return undefined;
  // No regular expression over the whole header: its length is chosen by the sender.
  const h = header.trim();
  if (h.length > 4096 || h.slice(0, 7).toLowerCase() !== "bearer ") return undefined;
  return h.slice(7).trim() || undefined;
}

export function createToken(): { token: string; hash: string } {
  const token = `scw_${randomBytes(32).toString("base64url")}`;
  return { token, hash: sha256Hex(token) };
}

const SECRET_PATTERNS: RegExp[] = [
  /sk-[A-Za-z0-9_-]{8,}/g,
  /scw_[A-Za-z0-9_-]{16,}/g,
  /sc[sr]_[A-Za-z0-9_-]{16,}/g,            // SmartCode access/refresh tokens
  /re_[A-Za-z0-9_]{16,}/g,                 // Resend API keys
  /xkeysib-[A-Za-z0-9-]{16,}/g,            // Brevo API keys
  /smtps?:\/\/[^\s:@]+:[^\s@]+@/gi,        // SMTP URLs with credentials
  /bearer\s+[A-Za-z0-9._-]+/gi,
  /eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+/g,
  /(api[_-]?key|token|password|secret)\s*[:=]\s*\S+/gi,
];

/** Removes credentials before anything is logged or stored in the audit log. */
export function redact(text: string): string {
  return SECRET_PATTERNS.reduce((acc, p) => acc.replace(p, "[REDACTED]"), text);
}

/**
 * Validates a relative project path. Rejects absolute paths, traversal, hidden files
 * (except .gitignore/.env.example), backslashes and NUL bytes.
 */
export function sanitizeRelativePath(p: string): string | null {
  const trimmed = p.trim();
  if (!trimmed || trimmed.startsWith("/") || trimmed.startsWith("~") || trimmed.includes("\\") || trimmed.includes("\0")) return null;
  if (trimmed.length > 240) return null;
  const parts = trimmed.split("/").filter(Boolean);
  if (parts.length === 0 || parts.length > 12) return null;
  for (const part of parts) {
    if (part === ".." || part === ".") return null;
    if (part.startsWith(".") && part !== ".gitignore" && part !== ".env.example") return null;
  }
  const normalized = path.posix.normalize(parts.join("/"));
  return normalized.startsWith("..") ? null : normalized;
}
