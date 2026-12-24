// Connected accounts: sign in with Apple, Google, GitHub or Discord into one SmartCode account, link and
// unlink providers, and use GitHub/Discord access for features after a separate authorisation.
//
// Rules:
// - The SmartCode user id is permanent; identities (provider + subject) point to it.
// - Accounts are never linked only because the e-mail matches. Linking needs a signed-in session
//   (one-time link ticket) plus the provider's own confirmation.
// - Client secrets live in the server environment or sealed in the database (Secure Vault key ring).
//   Provider tokens kept for features are sealed per user; nothing secret goes to the app or to logs.
import { createHash, randomBytes } from "node:crypto";
import type { FastifyInstance, FastifyReply, FastifyRequest } from "fastify";
import { z } from "zod";
import type { AccountStore, IdentityRow, SessionUser, User } from "./accounts.js";
import { sha256Hex } from "./security.js";
import { authPage } from "./authPages.js";
import { pageLang } from "./serverText.js";
import type { VaultCipher } from "./vault.js";
import {
  APPLE_KEYS_URL, PROVIDERS, ProviderError, WEB, WEB_PROVIDERS, appleIdentity, exchangeCode,
  type ClientCredentials, type ExternalProfile, type Intent, type Jwk, type ProviderId, type TokenSet, type WebProvider, type WebProviderId,
} from "./identityProviders.js";

export interface IdentityDeps {
  accounts: AccountStore;
  /** Public HTTPS base URL; redirect URIs are `${publicUrl}/auth/<provider>/callback`. */
  publicUrl: string;
  appScheme: string;
  /** Credentials from the server environment (take precedence over credentials set in the app). */
  env: Partial<Record<WebProviderId, ClientCredentials | null>> & { appleBundleId?: string | null };
  cipher?: VaultCipher | null;
  registrationOpen: () => Promise<boolean>;
  /** Session, or a two-factor challenge when 2FA is on. */
  issueSession: (user: User, deviceName?: string) => Promise<Record<string, unknown>>;
  requireUser: (req: FastifyRequest, reply: FastifyReply) => Promise<SessionUser | null>;
  limit: (max: number, window: string) => object;
  /** Tells the user by e-mail that a provider was connected. */
  linked?: (user: SessionUser, provider: string) => void;
  audit?: (actor: string, action: string, detail?: string) => Promise<void>;
  log?: (msg: string) => void;
  fetch?: typeof fetch;
}

const b64url = (b: Buffer) => b.toString("base64url");
const SYSTEM = "system";
const isWeb = (p: string): p is WebProviderId => (WEB_PROVIDERS as readonly string[]).includes(p);
const isProvider = (p: string): p is ProviderId => (PROVIDERS as string[]).includes(p);
const NAMES: Record<ProviderId, string> = { apple: "Apple", google: "Google", github: "GitHub", discord: "Discord" };

export function usernameFrom(p: { displayName: string | null; username: string | null; email: string | null }): string {
  const base = (p.username || p.displayName || (p.email ?? "").split("@")[0] || "user").normalize("NFKC")
    .replace(/[^\p{L}\p{N}._-]+/gu, "").slice(0, 22);
  return base.length >= 3 ? base : `user${base}`;
}

/** Masks a client secret for display: first three and last four characters. */
const mask = (v: string) => v.length < 12 ? "••••" : `${v.slice(0, 3)}…${v.slice(-4)}`;

export function registerIdentityRoutes(app: FastifyInstance, deps: IdentityDeps) {
  const { accounts } = deps;
  const http = deps.fetch ?? fetch;
  const log = deps.log ?? (() => {});
  const base = deps.publicUrl.replace(/\/$/, "");
  const redirectUri = (p: WebProviderId) => `${base}/auth/${p}/callback`;

  // --- Provider credentials --------------------------------------------------------------------

  let cache: { at: number; values: Map<string, string> } | null = null;
  async function stored(): Promise<Map<string, string>> {
    if (cache && Date.now() - cache.at < 30_000) return cache.values;
    const values = new Map<string, string>();
    if (deps.cipher) {
      for (const row of await accounts.systemSecrets()) {
        try { values.set(row.name, deps.cipher.open(row.sealed, SYSTEM, row.name)); }
        catch (e) { log(`system secret ${row.name} unreadable: ${(e as Error).message}`); }
      }
    }
    cache = { at: Date.now(), values };
    return values;
  }

  async function credentials(p: WebProviderId): Promise<{ creds: ClientCredentials; source: "env" | "app" } | null> {
    const env = deps.env[p];
    if (env?.clientId && env.clientSecret) return { creds: env, source: "env" };
    const s = await stored();
    const clientId = s.get(`oauth.${p}.client_id`), clientSecret = s.get(`oauth.${p}.client_secret`);
    return clientId && clientSecret ? { creds: { clientId, clientSecret }, source: "app" } : null;
  }

  async function appleAudience(): Promise<{ id: string; source: "env" | "app" } | null> {
    if (deps.env.appleBundleId) return { id: deps.env.appleBundleId, source: "env" };
    const id = (await stored()).get("oauth.apple.client_id");
    return id ? { id, source: "app" } : null;
  }

  async function configured(): Promise<Record<ProviderId, boolean>> {
    return {
      apple: (await appleAudience()) != null,
      google: (await credentials("google")) != null,
      github: (await credentials("github")) != null,
      discord: (await credentials("discord")) != null,
    };
  }

  // --- Sealed provider tokens ------------------------------------------------------------------

  const tokenName = (provider: string, kind: "access" | "refresh") => `identity.${provider}.${kind}`;
  const seal = (v: string | null, userId: string, provider: string, kind: "access" | "refresh") =>
    v && deps.cipher ? deps.cipher.seal(v, userId, tokenName(provider, kind)) : null;
  const open = (v: string | null, userId: string, provider: string, kind: "access" | "refresh") => {
    if (!v || !deps.cipher) return null;
    try { return deps.cipher.open(v, userId, tokenName(provider, kind)); } catch { return null; }
  };

  /** A usable access token of the user's linked account (refreshed when it has expired). */
  async function accessToken(user: SessionUser, provider: WebProviderId): Promise<{ token: string; identity: IdentityRow } | { error: "not_linked" | "reauth" }> {
    const identity = (await accounts.identities(user.id)).find((i) => i.provider === provider);
    if (!identity) return { error: "not_linked" };
    let token = open(identity.accessToken ?? null, user.id, provider, "access");
    const expired = identity.tokenExpiresAt && identity.tokenExpiresAt.getTime() < Date.now() + 60_000;
    if ((!token || expired) && identity.refreshToken && WEB[provider].refresh) {
      const refresh = open(identity.refreshToken, user.id, provider, "refresh");
      const creds = await credentials(provider);
      if (refresh && creds) {
        try {
          const t = await WEB[provider].refresh!(refresh, creds.creds, http);
          await accounts.setIdentityTokens(identity.id, { accessToken: seal(t.accessToken, user.id, provider, "access"),
            refreshToken: seal(t.refreshToken, user.id, provider, "refresh"), expiresAt: t.expiresAt, scopes: t.scopes || undefined });
          token = t.accessToken;
        } catch (e) { log(`${provider} token refresh failed: ${(e as Error).message}`); token = null; }
      }
    }
    if (!token || identity.needsReauth) {
      await accounts.markIdentityReauth(identity.id, true);
      return { error: "reauth" };
    }
    return { token, identity };
  }

  // --- Public status ---------------------------------------------------------------------------

  const providerStatus = async () => ({ ...(await configured()), passkeys: false });

  // --- Browser flow (Google, GitHub, Discord) -------------------------------------------------

  const finish = (client: string, provider: string, params: Record<string, string>) => {
    const q = new URLSearchParams(params).toString();
    return client === "app" ? `${deps.appScheme}://auth/${provider}?${q}` : `/#${q}&provider=${provider}`;
  };
  const expiredPage = (req: FastifyRequest, p: string) => authPage(pageLang(req), "Anmeldung abgelaufen", `Bitte starte die Anmeldung mit ${NAMES[p as ProviderId] ?? p} noch einmal.`, false);

  app.get("/auth/:provider/start", deps.limit(30, "10 minutes"), async (req, reply) => {
    const provider = (req.params as { provider: string }).provider;
    if (!isWeb(provider)) return reply.code(404).send({ error: "not found" });
    const creds = await credentials(provider);
    if (!creds) return reply.code(404).send({ error: "not found" });
    const q = req.query as { client?: string; ticket?: string; challenge?: string };
    const client = q.client === "app" ? "app" : "web";
    let intent: Intent = "login";
    let linkUserId: string | null = null;
    if (q.ticket) {
      const t = await accounts.takeLinkTicket(sha256Hex(q.ticket));
      if (!t || t.provider !== provider) return reply.code(400).type("text/html").send(expiredPage(req, provider));
      intent = t.intent as Intent;
      linkUserId = t.userId;
    }
    const p = WEB[provider];
    const state = b64url(randomBytes(24));
    const verifier = b64url(randomBytes(32));
    const nonce = p.nonce ? b64url(randomBytes(16)) : null;
    await accounts.saveOAuthStateV2(sha256Hex(state), { verifier, client, provider, intent, linkUserId, nonce,
      appChallenge: q.challenge && /^[A-Za-z0-9_-]{43}$/.test(q.challenge) ? q.challenge : null }, new Date(Date.now() + 10 * 60_000));
    const params: Record<string, string> = { client_id: creds.creds.clientId, redirect_uri: redirectUri(provider), response_type: "code",
      scope: p.scopes(intent), state, ...(p.extraAuthParams ?? {}) };
    if (p.pkce) Object.assign(params, { code_challenge: b64url(createHash("sha256").update(verifier).digest()), code_challenge_method: "S256" });
    if (nonce) params.nonce = nonce;
    const url = new URL(p.authUrl);
    url.search = new URLSearchParams(params).toString();
    return reply.redirect(url.toString(), 302);
  });

  app.get("/auth/:provider/callback", deps.limit(30, "10 minutes"), async (req, reply) => {
    const provider = (req.params as { provider: string }).provider;
    if (!isWeb(provider)) return reply.code(404).send({ error: "not found" });
    const q = req.query as { code?: string; state?: string; error?: string };
    const saved = q.state ? await accounts.takeOAuthStateV2(sha256Hex(q.state)) : null;
    if (!saved || saved.provider !== provider) return reply.code(400).type("text/html").send(expiredPage(req, provider));
    const done = (params: Record<string, string>) => reply.redirect(finish(saved.client, provider, params), 302);
    if (q.error || !q.code) return done({ error: q.error === "access_denied" ? "cancelled" : "provider" });
    const creds = await credentials(provider);
    if (!creds) return done({ error: "provider" });
    const p = WEB[provider];
    let tokens: TokenSet; let profile: ExternalProfile;
    try {
      tokens = await exchangeCode(p, q.code, redirectUri(provider), saved.verifier, creds.creds, http);
      profile = await p.profile(tokens, creds.creds, http, saved.nonce);
    } catch (e) {
      log(`${provider} sign-in failed: ${(e as Error).message}`);
      return done({ error: e instanceof ProviderError && e.kind === "email" ? "email_unverified" : "provider" });
    }
    try {
      if (saved.intent === "login") {
        const r = await signIn(provider, profile, tokens);
        if ("error" in r) return done({ error: r.error });
        const code = b64url(randomBytes(32));
        await accounts.createLoginCode(sha256Hex(code), r.userId, new Date(Date.now() + 2 * 60_000), saved.appChallenge);
        return done({ code });
      }
      if (!saved.linkUserId) return done({ error: "provider" });
      // Not connected yet: whoever completed the provider's page may not be the person who created the link
      // (someone could send their own link to a victim). Only the app that is signed in to the same
      // account can confirm it with this one-time code.
      const code = b64url(randomBytes(32));
      const payload = JSON.stringify({ profile, tokens: tokens && { ...tokens, expiresAt: tokens.expiresAt?.toISOString() ?? null } });
      if (tokens && WEB[provider].keepTokens && !deps.cipher) return done({ error: "provider" });
      await accounts.createPendingLink(sha256Hex(code), saved.linkUserId, provider,
        deps.cipher ? deps.cipher.seal(payload, saved.linkUserId, `pending.${provider}`) : JSON.stringify({ profile, tokens: null }),
        new Date(Date.now() + 5 * 60_000));
      return done({ link_code: code });
    } catch (e) {
      log(`${provider} account step failed: ${(e as Error).message}`);
      return done({ error: "provider" });
    }
  });

  function identityInput(provider: ProviderId, profile: ExternalProfile, tokens: TokenSet | null, userId: string) {
    const keep = tokens && isWeb(provider) && WEB[provider].keepTokens && deps.cipher;
    return {
      provider, subject: profile.subject, email: profile.email, emailVerified: profile.emailVerified,
      displayName: profile.displayName, username: profile.username, avatarUrl: profile.avatarUrl,
      scopes: tokens?.scopes ?? "",
      ...(keep ? { accessToken: seal(tokens!.accessToken, userId, provider, "access"),
        refreshToken: seal(tokens!.refreshToken, userId, provider, "refresh"), tokenExpiresAt: tokens!.expiresAt } : {}),
    };
  }

  /** Sign-in: known identity → its account; unknown → a new account (never an existing one by e-mail). */
  async function signIn(provider: ProviderId, profile: ExternalProfile, tokens: TokenSet | null): Promise<{ userId: string } | { error: string }> {
    const known = await accounts.identityBySubject(provider, profile.subject);
    if (known) {
      await accounts.saveIdentity(known.userId, identityInput(provider, profile, tokens, known.userId));
      await accounts.touchIdentityLogin(known.id);
      await deps.audit?.(`user:${known.userId}`, `account.login.${provider}`);
      return { userId: known.userId };
    }
    if (!profile.email || !profile.emailVerified) return { error: "email_required" };
    const existing = await accounts.findUserByEmail(profile.email);
    if (existing?.emailVerified) {
      // Same e-mail as an existing account: no automatic linking. The owner signs in the usual way and
      // connects this provider under Settings › Connected accounts.
      await deps.audit?.(`user:${existing.id}`, `account.link.refused.${provider}`, "email match without session");
      return { error: "account_exists" };
    }
    if (existing) {
      // Nobody ever confirmed that account: the address goes to whoever proves the mailbox now.
      await accounts.releaseUnverifiedEmail(existing.id);
      await deps.audit?.(`user:${existing.id}`, "account.email.released", provider);
    }
    if (!(await deps.registrationOpen())) return { error: "registration_closed" };
    let created = await accounts.createUser(profile.email, "disabled", { username: usernameFrom(profile), locale: "en", verified: true });
    if ("conflict" in created && created.conflict === "username") {
      created = await accounts.createUser(profile.email, "disabled",
        { username: `${usernameFrom(profile).slice(0, 22)}-${randomBytes(2).toString("hex")}`, locale: "en", verified: true });
    }
    if ("conflict" in created) throw new Error(`account conflict (${created.conflict})`);
    const saved = await accounts.saveIdentity(created.user.id, identityInput(provider, profile, tokens, created.user.id));
    if (!saved.ok) throw new Error(`identity not saved (${saved.reason})`);
    await deps.audit?.(`user:${created.user.id}`, `account.register.${provider}`);
    return { userId: created.user.id };
  }

  /** Link to the signed-in account (only via a link ticket or an authenticated request). */
  async function link(userId: string, provider: ProviderId, profile: ExternalProfile, tokens: TokenSet | null): Promise<{ ok: true } | { error: string }> {
    const r = await accounts.saveIdentity(userId, identityInput(provider, profile, tokens, userId));
    if (!r.ok) {
      await deps.audit?.(`user:${userId}`, `account.link.refused.${provider}`, r.reason);
      return { error: r.reason === "taken" ? "identity_in_use" : "other_account" };
    }
    await deps.audit?.(`user:${userId}`, r.created ? `account.link.${provider}` : `account.relink.${provider}`);
    return { ok: true };
  }

  app.post("/v1/identities/link/confirm", deps.limit(20, "10 minutes"), async (req, reply) => {
    const user = await deps.requireUser(req, reply); if (!user) return;
    const code = String((req.body as { code?: unknown } | null)?.code ?? "");
    const expired = () => reply.code(400).send({ error: "Die Verknüpfung ist abgelaufen oder gehört zu einem anderen Konto. Bitte starte sie neu.", reason: "expired" });
    const p = code.length >= 20 && code.length <= 100 ? await accounts.takePendingLink(sha256Hex(code)) : null;
    if (!p) return expired();
    if (p.userId !== user.id) {
      await deps.audit?.(`user:${user.id}`, `account.link.refused.${p.provider}`, "code of another account");
      return expired();
    }
    const provider = p.provider as ProviderId;
    const { profile, tokens } = JSON.parse(deps.cipher ? deps.cipher.open(p.payload, user.id, `pending.${provider}`) : p.payload) as
      { profile: ExternalProfile; tokens: (Omit<TokenSet, "expiresAt"> & { expiresAt: string | null }) | null };
    const r = await link(user.id, provider, profile, tokens ? { ...tokens, expiresAt: tokens.expiresAt ? new Date(tokens.expiresAt) : null } : null);
    if ("error" in r) return reply.code(409).send({ error: errorText(r.error, provider), reason: r.error });
    deps.linked?.(user, NAMES[provider]);
    return { ok: true, provider };
  });

  const exchangeBody = z.object({ code: z.string().min(20).max(100), verifier: z.string().min(43).max(128).optional(), deviceName: z.string().trim().max(100).optional() });
  app.post("/v1/auth/:provider/exchange", deps.limit(20, "10 minutes"), async (req, reply) => {
    const provider = (req.params as { provider: string }).provider;
    if (!isWeb(provider)) return reply.code(404).send({ error: "not found" });
    const parsed = exchangeBody.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: "invalid code" });
    const userId = await accounts.takeLoginCode(sha256Hex(parsed.data.code),
      parsed.data.verifier ? b64url(createHash("sha256").update(parsed.data.verifier).digest()) : null);
    const user = userId ? await accounts.findUserById(userId) : null;
    if (!user) return reply.code(401).send({ error: `Die Anmeldung mit ${NAMES[provider]} ist abgelaufen. Bitte versuche es noch einmal.` });
    return { ...(await deps.issueSession(user, parsed.data.deviceName)), verificationRequired: false };
  });

  // --- Sign in with Apple (native, AuthenticationServices) ------------------------------------

  let appleKeys: { at: number; keys: Jwk[] } | null = null;
  async function appleJwks(force = false): Promise<Jwk[]> {
    if (!force && appleKeys && Date.now() - appleKeys.at < 3_600_000) return appleKeys.keys;
    const res = await http(APPLE_KEYS_URL, { signal: AbortSignal.timeout(10_000) });
    if (!res.ok) throw new ProviderError("unavailable", `Apple keys: HTTP ${res.status}`);
    appleKeys = { at: Date.now(), keys: ((await res.json()) as { keys: Jwk[] }).keys };
    return appleKeys.keys;
  }
  async function verifyApple(identityToken: string, nonce: string) {
    const aud = await appleAudience();
    if (!aud) throw new ProviderError("unavailable", "Apple not configured");
    try { return appleIdentity(identityToken, await appleJwks(), aud.id, nonce); }
    catch (e) {
      // Apple rotates keys: one retry with fresh keys when the key id is unknown.
      if (e instanceof ProviderError && e.message === "unknown signing key") return appleIdentity(identityToken, await appleJwks(true), aud.id, nonce);
      throw e;
    }
  }
  const appleBody = z.object({
    identityToken: z.string().min(20).max(8_000), nonce: z.string().min(16).max(200),
    // Apple sends the name only at the very first authorisation, to the app – never inside the token.
    fullName: z.string().trim().max(100).optional(), deviceName: z.string().trim().max(100).optional(),
  });
  const appleError = (reply: FastifyReply, e: unknown) => {
    log(`apple sign-in failed: ${(e as Error).message}`);
    const unavailable = e instanceof ProviderError && e.kind === "unavailable";
    return reply.code(unavailable ? 503 : 401).send({ error: unavailable
      ? "Apple ist gerade nicht erreichbar. Bitte versuche es gleich noch einmal."
      : "Die Anmeldung mit Apple konnte nicht bestätigt werden. Bitte versuche es noch einmal.", reason: "provider" });
  };

  app.post("/v1/auth/apple", deps.limit(20, "10 minutes"), async (req, reply) => {
    const parsed = appleBody.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: "invalid request" });
    if (!(await appleAudience())) return reply.code(404).send({ error: "not found" });
    let profile: ExternalProfile;
    try {
      profile = await verifyApple(parsed.data.identityToken, parsed.data.nonce);
      if (parsed.data.fullName) profile.displayName = parsed.data.fullName;
    } catch (e) { return appleError(reply, e); }
    const r = await signIn("apple", profile, null);
    if ("error" in r) return reply.code(409).send({ error: errorText(r.error, "apple"), reason: r.error });
    const user = (await accounts.findUserById(r.userId))!;
    return { ...(await deps.issueSession(user, parsed.data.deviceName)), verificationRequired: false };
  });

  app.post("/v1/identities/apple/link", deps.limit(20, "10 minutes"), async (req, reply) => {
    const user = await deps.requireUser(req, reply); if (!user) return;
    const parsed = appleBody.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: "invalid request" });
    let profile: ExternalProfile;
    try { profile = await verifyApple(parsed.data.identityToken, parsed.data.nonce); } catch (e) { return appleError(reply, e); }
    if (parsed.data.fullName) profile.displayName = parsed.data.fullName;
    const r = await link(user.id, "apple", profile, null);
    if ("error" in r) return reply.code(409).send({ error: errorText(r.error, "apple"), reason: r.error });
    return { ok: true };
  });

  // --- Connected accounts (settings) ----------------------------------------------------------

  const view = (i: IdentityRow) => ({
    provider: i.provider, email: i.email, displayName: i.displayName, username: i.username, avatarUrl: i.avatarUrl,
    linkedAt: i.linkedAt.toISOString(), lastLoginAt: i.lastLoginAt?.toISOString() ?? null, needsReauth: i.needsReauth,
    privateRelay: i.provider === "apple" && (i.email ?? "").endsWith("@privaterelay.appleid.com"),
    permissions: {
      repositories: i.provider === "github" && /\brepo\b/.test(i.scopes),
      servers: i.provider === "discord" && /\bguilds\b/.test(i.scopes),
    },
  });

  app.get("/v1/identities", async (req, reply) => {
    const user = await deps.requireUser(req, reply); if (!user) return;
    const list = await accounts.identities(user.id);
    const conf = await configured();
    return {
      providers: PROVIDERS.map((p) => ({ id: p, name: NAMES[p], configured: conf[p], account: (() => {
        const i = list.find((x) => x.provider === p); return i ? view(i) : null; })() })),
      password: { set: await accounts.hasPassword(user.id), email: user.email },
      preferred: await accounts.preferredLogin(user.id),
      methods: list.length + ((await accounts.hasPassword(user.id)) ? 1 : 0),
    };
  });

  const ticketBody = z.object({ intent: z.enum(["link", "repo", "guilds"]).default("link") });
  app.post("/v1/identities/:provider/ticket", deps.limit(30, "10 minutes"), async (req, reply) => {
    const user = await deps.requireUser(req, reply); if (!user) return;
    const provider = (req.params as { provider: string }).provider;
    if (!isWeb(provider) || !(await credentials(provider))) return reply.code(404).send({ error: "Dieser Anbieter ist auf dem Server nicht eingerichtet." });
    const parsed = ticketBody.safeParse(req.body ?? {});
    if (!parsed.success) return reply.code(400).send({ error: "invalid intent" });
    const intent = parsed.data.intent;
    if ((intent === "repo" && provider !== "github") || (intent === "guilds" && provider !== "discord")) return reply.code(400).send({ error: "invalid intent" });
    const ticket = b64url(randomBytes(32));
    await accounts.createLinkTicket(sha256Hex(ticket), user.id, provider, intent, new Date(Date.now() + 5 * 60_000));
    await deps.audit?.(`user:${user.id}`, `account.link.started.${provider}`, intent);
    return { url: `${base}/auth/${provider}/start?client=app&ticket=${ticket}` };
  });

  app.delete("/v1/identities/:provider", deps.limit(20, "10 minutes"), async (req, reply) => {
    const user = await deps.requireUser(req, reply); if (!user) return;
    const provider = (req.params as { provider: string }).provider;
    if (!isProvider(provider)) return reply.code(404).send({ error: "not found" });
    const list = await accounts.identities(user.id);
    const target = list.find((i) => i.provider === provider);
    if (!target) return reply.code(404).send({ error: "Diese Verknüpfung besteht nicht." });
    const methods = list.length + ((await accounts.hasPassword(user.id)) ? 1 : 0);
    if (methods <= 1) {
      return reply.code(409).send({ reason: "last_method",
        error: "Das ist deine letzte Anmeldemethode. Verknüpfe zuerst einen anderen Anbieter oder lege ein Passwort fest – sonst kämst du nicht mehr in dein Konto." });
    }
    await accounts.removeIdentity(user.id, provider);
    // Best effort: also withdraw SmartCode's authorisation at the provider (the external account stays).
    if (isWeb(provider) && WEB[provider].revoke) {
      const creds = await credentials(provider);
      const tokens = { accessToken: open(target.accessToken ?? null, user.id, provider, "access"), refreshToken: open(target.refreshToken ?? null, user.id, provider, "refresh") };
      if (creds && (tokens.accessToken || tokens.refreshToken)) {
        try { await WEB[provider].revoke!(tokens, creds.creds, http); } catch (e) { log(`${provider} revoke failed: ${(e as Error).message}`); }
      }
    }
    await deps.audit?.(`user:${user.id}`, `account.unlink.${provider}`);
    return { ok: true };
  });

  /** "Check connection": reads the profile again with the stored token (GitHub, Discord). */
  app.post("/v1/identities/:provider/check", deps.limit(30, "10 minutes"), async (req, reply) => {
    const user = await deps.requireUser(req, reply); if (!user) return;
    const provider = (req.params as { provider: string }).provider;
    if (!isProvider(provider)) return reply.code(404).send({ error: "not found" });
    const identity = (await accounts.identities(user.id)).find((i) => i.provider === provider);
    if (!identity) return reply.code(404).send({ error: "Diese Verknüpfung besteht nicht." });
    if (!isWeb(provider) || !WEB[provider].keepTokens) {
      // Apple and Google keep no token on the server: they are confirmed at every sign-in.
      return { status: "signin", account: view(identity) };
    }
    const t = await accessToken(user, provider);
    if ("error" in t) return { status: t.error, account: view((await accounts.identities(user.id)).find((i) => i.provider === provider) ?? identity) };
    const creds = await credentials(provider);
    try {
      const profile = await WEB[provider].profile({ accessToken: t.token, refreshToken: null, expiresAt: null, scopes: identity.scopes }, creds!.creds, http, null);
      if (profile.subject !== identity.subject) return reply.code(409).send({ error: "Der Anbieter meldet ein anderes Konto." });
      await accounts.saveIdentity(user.id, identityInput(provider, profile, null, user.id));
      return { status: "ok", account: view((await accounts.identities(user.id)).find((i) => i.provider === provider)!) };
    } catch (e) {
      if (e instanceof ProviderError && e.kind === "unauthorized") {
        await accounts.markIdentityReauth(identity.id, true);
        return { status: "reauth", account: view({ ...identity, needsReauth: true }) };
      }
      log(`${provider} check failed: ${(e as Error).message}`);
      return reply.code(502).send({ error: `${NAMES[provider]} ist gerade nicht erreichbar.`, reason: "unavailable" });
    }
  });

  const preferredBody = z.object({ method: z.string().max(20).nullable() });
  app.put("/v1/identities/preferred", async (req, reply) => {
    const user = await deps.requireUser(req, reply); if (!user) return;
    const parsed = preferredBody.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: "invalid method" });
    const m = parsed.data.method;
    if (m !== null) {
      const ok = m === "password" ? await accounts.hasPassword(user.id)
        : isProvider(m) && (await accounts.identities(user.id)).some((i) => i.provider === m);
      if (!ok) return reply.code(400).send({ error: "Diese Anmeldemethode ist nicht eingerichtet." });
    }
    await accounts.setPreferredLogin(user.id, m);
    return { ok: true };
  });

  // --- GitHub for coding (needs the separate "repo" authorisation) ---------------------------

  const gh = async (token: string, path: string) => http(`https://api.github.com${path}`, {
    headers: { authorization: `Bearer ${token}`, accept: "application/vnd.github+json", "x-github-api-version": "2022-11-28", "user-agent": "SmartCode" },
    signal: AbortSignal.timeout(15_000),
  });
  async function githubToken(req: FastifyRequest, reply: FastifyReply): Promise<string | null> {
    const user = await deps.requireUser(req, reply); if (!user) return null;
    const t = await accessToken(user, "github");
    if ("error" in t) {
      await reply.code(409).send({ reason: t.error, error: t.error === "not_linked" ? "Verknüpfe zuerst dein GitHub-Konto." : "Bitte melde dich bei GitHub erneut an." });
      return null;
    }
    if (!/\brepo\b/.test(t.identity.scopes)) {
      await reply.code(409).send({ reason: "scope", error: "Erlaube SmartCode zuerst den Zugriff auf deine Repositories." });
      return null;
    }
    return t.token;
  }
  const ghFail = async (reply: FastifyReply, res: Response) =>
    reply.code(res.status === 404 ? 404 : 502).send({ error: res.status === 404 ? "Nicht gefunden." : `GitHub antwortet mit HTTP ${res.status}.` });

  app.get("/v1/github/repos", deps.limit(60, "1 minute"), async (req, reply) => {
    const token = await githubToken(req, reply); if (!token) return;
    const page = Math.max(1, Math.min(20, Number((req.query as { page?: string }).page) || 1));
    const res = await gh(token, `/user/repos?per_page=50&page=${page}&sort=updated&affiliation=owner,collaborator,organization_member`);
    if (!res.ok) return ghFail(reply, res);
    const repos = (await res.json()) as Record<string, unknown>[];
    return { repos: repos.map((r) => ({ fullName: r.full_name, private: r.private, description: r.description ?? null,
      defaultBranch: r.default_branch, updatedAt: r.updated_at, htmlUrl: r.html_url, language: r.language ?? null })), page };
  });

  const repoPart = /^[A-Za-z0-9_.-]{1,100}$/;
  app.get("/v1/github/repos/:owner/:repo/contents", deps.limit(120, "1 minute"), async (req, reply) => {
    const { owner, repo } = req.params as { owner: string; repo: string };
    const q = req.query as { path?: string; ref?: string };
    const path = (q.path ?? "").replace(/^\/+/, "");
    if (!repoPart.test(owner) || !repoPart.test(repo) || path.length > 500 || path.split("/").includes("..")) return reply.code(400).send({ error: "invalid path" });
    const token = await githubToken(req, reply); if (!token) return;
    const ref = q.ref && /^[A-Za-z0-9_./-]{1,200}$/.test(q.ref) ? `?ref=${encodeURIComponent(q.ref)}` : "";
    const res = await gh(token, `/repos/${owner}/${repo}/contents/${path.split("/").map(encodeURIComponent).join("/")}${ref}`);
    if (!res.ok) return ghFail(reply, res);
    const body = (await res.json()) as Record<string, unknown> | Record<string, unknown>[];
    if (Array.isArray(body)) return { kind: "dir", entries: body.map((e) => ({ name: e.name, path: e.path, type: e.type, size: e.size })) };
    const size = Number(body.size ?? 0);
    const text = body.encoding === "base64" && size <= 1_000_000 ? Buffer.from(String(body.content ?? ""), "base64").toString("utf8") : null;
    return { kind: "file", path: body.path, size, sha: body.sha, text };
  });

  // --- Discord (needs the separate "guilds" authorisation) ------------------------------------

  app.get("/v1/discord/guilds", deps.limit(30, "1 minute"), async (req, reply) => {
    const user = await deps.requireUser(req, reply); if (!user) return;
    const t = await accessToken(user, "discord");
    if ("error" in t) return reply.code(409).send({ reason: t.error, error: t.error === "not_linked" ? "Verknüpfe zuerst dein Discord-Konto." : "Bitte melde dich bei Discord erneut an." });
    if (!/\bguilds\b/.test(t.identity.scopes)) return reply.code(409).send({ reason: "scope", error: "Erlaube SmartCode zuerst, deine Server anzuzeigen." });
    const res = await http("https://discord.com/api/v10/users/@me/guilds", { headers: { authorization: `Bearer ${t.token}` }, signal: AbortSignal.timeout(15_000) });
    if (!res.ok) return reply.code(502).send({ error: `Discord antwortet mit HTTP ${res.status}.` });
    const guilds = (await res.json()) as { id: string; name: string; icon: string | null; owner: boolean }[];
    return { guilds: guilds.map((g) => ({ id: g.id, name: g.name, owner: g.owner,
      iconUrl: g.icon ? `https://cdn.discordapp.com/icons/${g.id}/${g.icon}.png?size=64` : null })) };
  });

  // --- Provider setup by the instance owner (in the app, no server access needed) ------------

  async function requireOwner(req: FastifyRequest, reply: FastifyReply): Promise<SessionUser | null> {
    const user = await deps.requireUser(req, reply); if (!user) return null;
    if (user.id !== (await accounts.ownerId())) { await reply.code(403).send({ error: "Nur der Inhaber dieses Servers kann Anmeldeanbieter einrichten.", reason: "not_admin" }); return null; }
    if (!(await accounts.isElevated(user.sessionId))) {
      await reply.code(403).send({ error: "Bitte bestätige dich mit deinem Zwei-Faktor-Code.", reason: user.twoFactor ? "reauth" : "2fa_required" });
      return null;
    }
    return user;
  }

  app.get("/v1/admin/auth-providers", async (req, reply) => {
    if (!(await requireOwner(req, reply))) return;
    const rows = new Map((await accounts.systemSecrets()).map((r) => [r.name, r]));
    const s = await stored();
    const out = [];
    for (const p of PROVIDERS) {
      if (p === "apple") {
        const a = await appleAudience();
        out.push({ id: p, name: NAMES[p], configured: a != null, source: a?.source ?? null, clientId: a?.id ?? null, secret: null,
          redirectUri: null, updatedAt: rows.get("oauth.apple.client_id")?.updatedAt.toISOString() ?? null });
        continue;
      }
      const c = await credentials(p);
      out.push({ id: p, name: NAMES[p], configured: c != null, source: c?.source ?? null, clientId: c?.creds.clientId ?? s.get(`oauth.${p}.client_id`) ?? null,
        secret: c ? mask(c.creds.clientSecret) : null, redirectUri: redirectUri(p),
        updatedAt: rows.get(`oauth.${p}.client_secret`)?.updatedAt.toISOString() ?? null });
    }
    return { providers: out, vault: deps.cipher != null };
  });

  const setupBody = z.object({
    clientId: z.string().trim().min(3).max(300).regex(/^[\x21-\x7e]+$/, "Ungültige Client-ID."),
    clientSecret: z.string().trim().min(8).max(500).regex(/^[\x21-\x7e]+$/, "Ungültiges Client-Secret.").optional(),
  });
  app.put("/v1/admin/auth-providers/:provider", deps.limit(20, "10 minutes"), async (req, reply) => {
    const user = await requireOwner(req, reply); if (!user) return;
    const provider = (req.params as { provider: string }).provider;
    if (!isProvider(provider)) return reply.code(404).send({ error: "not found" });
    if (!deps.cipher) return reply.code(503).send({ error: "Der Secure Vault ist auf dem Server nicht aktiv." });
    const parsed = setupBody.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: parsed.error.issues[0]?.message ?? "Ungültige Eingabe." });
    if (provider !== "apple" && !parsed.data.clientSecret) return reply.code(400).send({ error: "Das Client-Secret fehlt." });
    if (provider === "apple" && !/^[A-Za-z0-9.-]+$/.test(parsed.data.clientId)) return reply.code(400).send({ error: "Für Apple wird die Bundle-ID der App eingetragen (z. B. app.smartcode.ios)." });
    const put = async (name: string, value: string, masked: string) => accounts.putSystemSecret(name, deps.cipher!.seal(value, SYSTEM, name), masked, user.id);
    await put(`oauth.${provider}.client_id`, parsed.data.clientId, parsed.data.clientId);
    if (parsed.data.clientSecret) await put(`oauth.${provider}.client_secret`, parsed.data.clientSecret, mask(parsed.data.clientSecret));
    cache = null;
    await deps.audit?.(`user:${user.id}`, "admin.auth_provider.set", provider);
    return { ok: true };
  });

  app.delete("/v1/admin/auth-providers/:provider", async (req, reply) => {
    const user = await requireOwner(req, reply); if (!user) return;
    const provider = (req.params as { provider: string }).provider;
    if (!isProvider(provider)) return reply.code(404).send({ error: "not found" });
    await accounts.deleteSystemSecret(`oauth.${provider}.client_id`);
    await accounts.deleteSystemSecret(`oauth.${provider}.client_secret`);
    cache = null;
    await deps.audit?.(`user:${user.id}`, "admin.auth_provider.removed", provider);
    return { ok: true };
  });

  return { providerStatus };
}

export function errorText(code: string, provider: string): string {
  const name = NAMES[provider as ProviderId] ?? provider;
  switch (code) {
    case "account_exists": return `Es gibt schon ein SmartCode-Konto mit der E-Mail-Adresse deines ${name}-Kontos. Melde dich wie gewohnt an und verknüpfe ${name} unter Einstellungen › Verknüpfungen.`;
    case "identity_in_use": return `Dieses ${name}-Konto ist bereits mit einem anderen SmartCode-Konto verknüpft.`;
    case "other_account": return `Mit deinem SmartCode-Konto ist schon ein anderes ${name}-Konto verknüpft. Entferne zuerst diese Verknüpfung.`;
    case "email_required": return `Dein ${name}-Konto hat keine bestätigte E-Mail-Adresse. Bestätige sie bei ${name} oder melde dich anders an.`;
    case "registration_closed": return "Neue Konten können auf diesem Server gerade nicht erstellt werden.";
    default: return `Die Anmeldung mit ${name} hat nicht geklappt. Bitte versuche es noch einmal.`;
  }
}
