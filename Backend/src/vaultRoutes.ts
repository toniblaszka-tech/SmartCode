import type { FastifyInstance, FastifyReply, FastifyRequest } from "fastify";
import { z } from "zod";
import type { AccountStore } from "./accounts.js";
import { sessionUser } from "./accountRoutes.js";
import { isVaultName, maskVaultValue, MAX_VAULT_ITEMS, MAX_VAULT_VALUE, validVaultValue, VaultCipher } from "./vault.js";

export interface VaultRouteDeps {
  accounts: AccountStore;
  cipher: VaultCipher;
  audit?: (actor: string, action: string, detail?: string) => Promise<void> | void;
  rateLimitFactor?: number;
}

const putBody = z.object({ value: z.string().min(1).max(MAX_VAULT_VALUE) });
const importBody = z.object({
  items: z.array(z.object({ name: z.string().min(1).max(120), value: z.string().min(1).max(MAX_VAULT_VALUE) })).max(MAX_VAULT_ITEMS),
});

/**
 * SmartCode Secure Vault: the signed-in user's API keys, sealed with AES-256-GCM.
 * Values are never logged, never written to audit details and never part of error messages.
 */
export function registerVaultRoutes(app: FastifyInstance, deps: VaultRouteDeps) {
  const { accounts, cipher } = deps;
  const factor = deps.rateLimitFactor ?? 1;
  const limit = (max: number) => ({ config: { rateLimit: { max: max * factor, timeWindow: "1 minute" } } });
  const audit = async (userId: string, action: string, detail?: string) => { await deps.audit?.(`user:${userId}`, action, detail); };

  async function user(req: FastifyRequest, reply: FastifyReply) {
    const u = await sessionUser(req, accounts);
    if (!u) { await reply.code(401).send({ error: "unauthorized" }); return null; }
    if (!u.emailVerified) { await reply.code(403).send({ error: "Bitte bestätige zuerst deine E-Mail-Adresse." }); return null; }
    void reply.header("cache-control", "no-store");
    return u;
  }

  /** Names and masked values only. */
  app.get("/v1/vault", limit(60), async (req, reply) => {
    const u = await user(req, reply); if (!u) return;
    const rows = await accounts.vaultList(u.id);
    return { items: rows.map((r) => ({ name: r.name, masked: r.masked, updatedAt: r.updatedAt.toISOString() })) };
  });

  /** Decrypted values for restoring them into the device's Keychain (over TLS only). */
  app.get("/v1/vault/secrets", limit(20), async (req, reply) => {
    const u = await user(req, reply); if (!u) return;
    const rows = await accounts.vaultList(u.id);
    const items: { name: string; value: string; updatedAt: string }[] = [];
    let unreadable = 0;
    for (const r of rows) {
      try { items.push({ name: r.name, value: cipher.open(r.sealed, u.id, r.name), updatedAt: r.updatedAt.toISOString() }); }
      catch { unreadable += 1; }
    }
    await audit(u.id, "vault.restore", `${items.length} entries${unreadable ? `, ${unreadable} unreadable` : ""}`);
    return { items, unreadable };
  });

  app.put<{ Params: { name: string } }>("/v1/vault/items/:name", limit(120), async (req, reply) => {
    const u = await user(req, reply); if (!u) return;
    const name = req.params.name;
    if (!isVaultName(name)) return reply.code(400).send({ error: "Dieser Eintrag kann nicht im Tresor gespeichert werden." });
    const parsed = putBody.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: "Wert fehlt oder ist zu lang." });
    const problem = validVaultValue(name, parsed.data.value);
    if (problem) return reply.code(400).send({ error: problem });
    const existing = (await accounts.vaultList(u.id)).some((r) => r.name === name);
    if (!existing && (await accounts.vaultCount(u.id)) >= MAX_VAULT_ITEMS) {
      return reply.code(409).send({ error: `Höchstens ${MAX_VAULT_ITEMS} Einträge pro Konto.` });
    }
    const masked = maskVaultValue(name, parsed.data.value);
    const r = await accounts.vaultPut(u.id, name, cipher.seal(parsed.data.value, u.id, name), masked);
    await audit(u.id, existing ? "vault.update" : "vault.add", name);
    return { name, masked, updatedAt: r.updatedAt.toISOString() };
  });

  app.delete<{ Params: { name: string } }>("/v1/vault/items/:name", limit(120), async (req, reply) => {
    const u = await user(req, reply); if (!u) return;
    const removed = await accounts.vaultDelete(u.id, req.params.name);
    if (removed) await audit(u.id, "vault.delete", req.params.name);
    return reply.code(removed ? 200 : 404).send({ ok: removed });
  });

  /** First upload of keys that so far lived only on a device: entries that already exist are never overwritten. */
  app.post("/v1/vault/import", limit(10), async (req, reply) => {
    const u = await user(req, reply); if (!u) return;
    const parsed = importBody.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: "Ungültige Daten." });
    const added: string[] = [], kept: string[] = [], rejected: string[] = [];
    let count = await accounts.vaultCount(u.id);
    for (const item of parsed.data.items) {
      if (!isVaultName(item.name) || validVaultValue(item.name, item.value)) { rejected.push(item.name); continue; }
      if (count >= MAX_VAULT_ITEMS) { rejected.push(item.name); continue; }
      const r = await accounts.vaultPut(u.id, item.name, cipher.seal(item.value, u.id, item.name), maskVaultValue(item.name, item.value), true);
      if (r.written) { added.push(item.name); count += 1; } else { kept.push(item.name); }
    }
    if (added.length) await audit(u.id, "vault.import", `${added.length} entries`);
    return { added, kept, rejected };
  });
}

/** Re-seals every entry with the current key (after `cipher.rotate()`). Returns the number of entries. */
export async function resealVault(accounts: AccountStore, cipher: VaultCipher, batch = 200): Promise<number> {
  let total = 0;
  for (;;) {
    const stale = await accounts.vaultStale(cipher.currentKeyId, batch);
    if (!stale.length) break;
    for (const s of stale) {
      await accounts.vaultReseal(s.userId, s.name, cipher.seal(cipher.open(s.sealed, s.userId, s.name), s.userId, s.name));
      total += 1;
    }
  }
  // Sign-in provider credentials (instance-wide) and provider tokens of connected accounts.
  const current = cipher.currentKeyId;
  for (const s of await accounts.systemSecrets()) {
    if (VaultCipher.keyIdOf(s.sealed) === current) continue;
    await accounts.putSystemSecret(s.name, cipher.seal(cipher.open(s.sealed, "system", s.name), "system", s.name), s.masked, null);
    total += 1;
  }
  for (const r of await accounts.identityTokenRows()) {
    const again = (v: string | null, kind: "access" | "refresh") => {
      if (!v || VaultCipher.keyIdOf(v) === current) return v;
      const name = `identity.${r.provider}.${kind}`;
      return cipher.seal(cipher.open(v, r.userId, name), r.userId, name);
    };
    const a = again(r.accessToken, "access"), f = again(r.refreshToken, "refresh");
    if (a !== r.accessToken || f !== r.refreshToken) { await accounts.resealIdentityTokens(r.id, a, f); total += 1; }
  }
  return total;
}
