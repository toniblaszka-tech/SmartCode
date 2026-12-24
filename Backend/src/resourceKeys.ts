// Keys for the encrypted resources inside the app.
//
// Every release build seals its internal rules with a fresh random AES-256-GCM key and wraps that key with this server's
// public RSA key (RSA-OAEP, SHA-256; script .github/scripts/seal_rules.mjs). The IPA carries only the sealed file and the
// wrapped key. The private key exists only here, in DATA_DIR/keys/resources.json (mode 600, not in the normal backups).
// The app sends the wrapped key back; accounts with valid access get the content key, nobody else.
import { constants, createPrivateKey, createPublicKey, generateKeyPairSync, privateDecrypt, type KeyObject } from "node:crypto";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import type { FastifyInstance, FastifyReply, FastifyRequest } from "fastify";
import { z } from "zod";
import type { SessionUser } from "./accounts.js";

interface KeyFile { current: string; keys: Record<string, string> }

/** Binds a wrapped key to one sealed file. The same text is in seal_rules.mjs. */
export const resourceLabel = (id: string) => Buffer.from(`smartcode-rules:1:${id}`, "utf8");

export class ResourceKeys {
  private constructor(private readonly keys: Map<string, KeyObject>, readonly current: string) {}

  static fromFile(dataDir: string): ResourceKeys {
    const dir = path.join(dataDir, "keys"), file = path.join(dir, "resources.json");
    mkdirSync(dir, { recursive: true, mode: 0o700 });
    let raw: KeyFile | null = null;
    try { raw = JSON.parse(readFileSync(file, "utf8")) as KeyFile; } catch (e) { if ((e as NodeJS.ErrnoException).code !== "ENOENT") throw e; }
    if (!raw) {
      const { privateKey } = generateKeyPairSync("rsa", { modulusLength: 3072 });
      const id = `r${new Date().toISOString().slice(0, 10).replace(/-/g, "")}`;
      // "wx" creates the key only when there is none, also when two processes start at the same moment.
      try { writeFileSync(file, JSON.stringify({ current: id, keys: { [id]: privateKey.export({ type: "pkcs8", format: "pem" }) } }), { mode: 0o600, flag: "wx" }); }
      catch (e) { if ((e as NodeJS.ErrnoException).code !== "EEXIST") throw e; }
      raw = JSON.parse(readFileSync(file, "utf8")) as KeyFile;
    }
    const keys = new Map(Object.entries(raw.keys).map(([id, pem]) => [id, createPrivateKey(pem)] as [string, KeyObject]));
    if (!keys.has(raw.current)) throw new Error("resources.json: current key missing");
    return new ResourceKeys(keys, raw.current);
  }

  /** What the release build needs (not a secret): goes into Protected/resource-key.json. */
  publicKey(): { kid: string; publicKey: string } {
    const pub = createPublicKey(this.keys.get(this.current)!);
    return { kid: this.current, publicKey: pub.export({ type: "spki", format: "der" }).toString("base64") };
  }

  /** The 32-byte content key, or null when the wrapped key does not belong to this server or to this file. */
  unwrap(kid: string, id: string, wrapped: string): Buffer | null {
    const key = this.keys.get(kid);
    if (!key) return null;
    try {
      const out = privateDecrypt({ key, padding: constants.RSA_PKCS1_OAEP_PADDING, oaepHash: "sha256", oaepLabel: resourceLabel(id) }, Buffer.from(wrapped, "base64"));
      return out.length === 32 ? out : null;
    } catch { return null; }
  }
}

const unlockBody = z.object({
  kid: z.string().regex(/^[A-Za-z0-9]{1,20}$/),
  id: z.string().regex(/^[0-9a-f]{32}$/),
  wrappedKey: z.string().max(700).regex(/^[A-Za-z0-9+/]+={0,2}$/),
});

export function registerResourceRoutes(app: FastifyInstance, deps: {
  keys: ResourceKeys;
  requireUser: (req: FastifyRequest, reply: FastifyReply) => Promise<SessionUser | null>;
  audit: (actor: string, action: string, detail?: string) => Promise<void>;
  limit: (max: number, window: string) => object;
}) {
  // Not in the list of routes that work without beta access (betaExempt): the gate has already refused accounts whose
  // access is missing, expired, suspended or revoked before this runs.
  app.post("/v1/resources/unlock", deps.limit(20, "10 minutes"), async (req, reply) => {
    const user = await deps.requireUser(req, reply); if (!user) return;
    const parsed = unlockBody.safeParse(req.body);
    const key = parsed.success ? deps.keys.unwrap(parsed.data.kid, parsed.data.id, parsed.data.wrappedKey) : null;
    if (!key) return reply.code(400).send({ error: "Ungültige Eingabe." });
    await deps.audit(`user:${user.id}`, "resources.unlock", parsed.data!.id.slice(0, 8));
    return reply.header("cache-control", "no-store").send({ key: key.toString("base64") });
  });
}
