import type { FastifyInstance, FastifyRequest } from "fastify";
import { z } from "zod";
import { createSessionToken, hashPassword, verifyPassword, type AccountStore, type User } from "./accounts.js";
import { bearer, sha256Hex } from "./security.js";

export type RegistrationMode = "open" | "first-user-only" | "closed";

export interface AccountRouteDeps {
  accounts: AccountStore;
  registration: RegistrationMode;
  sessionDays: number;
  audit?: (actor: string, action: string, detail?: string) => Promise<void>;
}

const credentials = z.object({
  email: z.string().trim().toLowerCase().email().max(254),
  password: z.string().min(10, "Password must have at least 10 characters").max(200),
  deviceName: z.string().max(100).optional(),
});

const iso = z.string().datetime({ offset: true });
const uuid = z.string().uuid();

const syncThread = z.object({
  id: uuid,
  title: z.string().max(500),
  pinned: z.boolean(),
  archived: z.boolean(),
  selection: z.string().max(300).default("auto"),
  createdAt: iso,
  updatedAt: iso,
  deleted: z.boolean().default(false),
});

const syncMessage = z.object({
  id: uuid,
  threadId: uuid,
  role: z.enum(["user", "assistant", "system"]),
  text: z.string().max(400_000),
  modelName: z.string().max(200).nullable().default(null),
  provider: z.string().max(50).nullable().default(null),
  createdAt: iso,
  updatedAt: iso,
  deleted: z.boolean().default(false),
});

const pushBody = z.object({
  threads: z.array(syncThread).max(500).default([]),
  messages: z.array(syncMessage).max(2_000).default([]),
});

/** Resolves the signed-in user from a `scs_` session token, or null. */
export async function sessionUser(req: FastifyRequest, accounts: AccountStore): Promise<User | null> {
  const token = bearer(req.headers.authorization);
  if (!token || !token.startsWith("scs_") || token.length > 200) return null;
  return accounts.userForSession(sha256Hex(token));
}

export function registerAccountRoutes(app: FastifyInstance, deps: AccountRouteDeps) {
  const { accounts } = deps;
  const authLimit = { config: { rateLimit: { max: 10, timeWindow: "1 minute" } } };

  async function issueSession(user: User, deviceName?: string) {
    const { token, hash } = createSessionToken();
    const expiresAt = new Date(Date.now() + deps.sessionDays * 86_400_000);
    await accounts.createSession(user.id, hash, expiresAt, deviceName ?? "");
    return { token, expiresAt: expiresAt.toISOString(), user: { id: user.id, email: user.email } };
  }

  app.get("/v1/auth/status", async () => ({
    registration: deps.registration === "first-user-only"
      ? ((await accounts.userCount()) === 0 ? "open" : "closed")
      : deps.registration,
  }));

  app.post("/v1/auth/register", authLimit, async (req, reply) => {
    const parsed = credentials.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: parsed.error.issues[0]?.message ?? "invalid input" });
    const allowed = deps.registration === "open" || (deps.registration === "first-user-only" && (await accounts.userCount()) === 0);
    if (!allowed) return reply.code(403).send({ error: "registration is closed on this server" });
    const user = await accounts.createUser(parsed.data.email, await hashPassword(parsed.data.password));
    if (!user) return reply.code(409).send({ error: "an account with this e-mail already exists" });
    await deps.audit?.(`user:${user.id}`, "account.register");
    return reply.code(201).send(await issueSession(user, parsed.data.deviceName));
  });

  app.post("/v1/auth/login", authLimit, async (req, reply) => {
    const parsed = credentials.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: "invalid e-mail or password" });
    const found = await accounts.findUserByEmail(parsed.data.email);
    // Always run a hash verification to avoid revealing whether the e-mail exists.
    const ok = found ? await verifyPassword(parsed.data.password, found.passwordHash)
                     : (await hashPassword(parsed.data.password), false);
    if (!found || !ok) {
      await deps.audit?.("anonymous", "account.login.failed");
      return reply.code(401).send({ error: "invalid e-mail or password" });
    }
    await deps.audit?.(`user:${found.id}`, "account.login");
    return issueSession(found, parsed.data.deviceName);
  });

  app.post("/v1/auth/logout", async (req) => {
    const token = bearer(req.headers.authorization);
    if (token) await accounts.deleteSession(sha256Hex(token));
    return { ok: true };
  });

  app.get("/v1/me", async (req, reply) => {
    const user = await sessionUser(req, accounts);
    if (!user) return reply.code(401).send({ error: "unauthorized" });
    return { id: user.id, email: user.email, createdAt: user.createdAt };
  });

  app.delete("/v1/me", async (req, reply) => {
    const user = await sessionUser(req, accounts);
    if (!user) return reply.code(401).send({ error: "unauthorized" });
    await accounts.deleteUser(user.id);
    await deps.audit?.(`user:${user.id}`, "account.deleted");
    return { ok: true };
  });

  app.get("/v1/sync/changes", async (req, reply) => {
    const user = await sessionUser(req, accounts);
    if (!user) return reply.code(401).send({ error: "unauthorized" });
    const since = Number((req.query as { since?: string }).since ?? 0);
    return accounts.changesSince(user.id, Number.isFinite(since) && since >= 0 ? since : 0, 500);
  });

  app.post("/v1/sync/push", async (req, reply) => {
    const user = await sessionUser(req, accounts);
    if (!user) return reply.code(401).send({ error: "unauthorized" });
    const parsed = pushBody.safeParse(req.body);
    if (!parsed.success) {
      return reply.code(400).send({ error: "invalid sync data", issues: parsed.error.issues.slice(0, 5).map((i) => `${i.path.join(".")}: ${i.message}`) });
    }
    const cursor = await accounts.pushChanges(user.id, parsed.data.threads, parsed.data.messages);
    return { ok: true, cursor };
  });
}
