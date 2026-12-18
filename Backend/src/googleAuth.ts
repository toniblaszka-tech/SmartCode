// "Sign in with Google" (official OAuth 2.0 / OpenID Connect, authorization code flow with PKCE).
// One Google "Web application" client serves both the website and the iOS app: the server talks to
// Google, the client secret never leaves the server, and the app/website only receives a one-time
// login code that it exchanges for a SmartCode session.
import { createHash, randomBytes } from "node:crypto";
import type { FastifyInstance } from "fastify";
import { z } from "zod";
import type { AccountStore, User } from "./accounts.js";
import { sha256Hex } from "./security.js";
import { authPage } from "./authPages.js";

export interface GoogleConfig {
  clientId: string;
  clientSecret: string;
  /** e.g. https://api.example.com – the redirect URI registered at Google is `${publicUrl}/auth/google/callback`. */
  publicUrl: string;
  /** Custom URL scheme of the iOS app (ASWebAuthenticationSession callback). */
  appScheme: string;
}

export interface GoogleDeps {
  accounts: AccountStore;
  google: GoogleConfig;
  registrationOpen: () => Promise<boolean>;
  issueSession: (user: User, deviceName?: string) => Promise<Record<string, unknown>>;
  audit?: (actor: string, action: string, detail?: string) => Promise<void>;
  log?: (msg: string) => void;
  /** Injected in tests; defaults to global fetch. */
  fetch?: typeof fetch;
  limit: (max: number, window: string) => object;
}

const AUTH_URL = "https://accounts.google.com/o/oauth2/v2/auth";
const TOKEN_URL = "https://oauth2.googleapis.com/token";
const ISSUERS = new Set(["https://accounts.google.com", "accounts.google.com"]);

export interface GoogleIdentity { sub: string; email: string; name: string }

/** Checks the ID token received directly from Google's token endpoint over TLS (OIDC Core 3.1.3.7:
 *  issuer, audience and expiry; the TLS connection authenticates the issuer). */
export function identityFromIdToken(idToken: string, clientId: string, now = Date.now()): GoogleIdentity {
  const parts = idToken.split(".");
  if (parts.length !== 3) throw new Error("malformed id_token");
  const claims = JSON.parse(Buffer.from(parts[1]!, "base64url").toString("utf8")) as Record<string, unknown>;
  if (!ISSUERS.has(String(claims.iss))) throw new Error("wrong issuer");
  const aud = Array.isArray(claims.aud) ? claims.aud : [claims.aud];
  if (!aud.includes(clientId)) throw new Error("wrong audience");
  if (typeof claims.exp !== "number" || claims.exp * 1000 < now - 60_000) throw new Error("expired id_token");
  if (claims.email_verified !== true && claims.email_verified !== "true") throw new Error("Google e-mail not verified");
  const email = String(claims.email ?? "").trim().toLowerCase();
  const sub = String(claims.sub ?? "");
  if (!sub || !email.includes("@")) throw new Error("missing identity");
  return { sub, email, name: String(claims.given_name ?? claims.name ?? "") };
}

const b64url = (b: Buffer) => b.toString("base64url");

export function usernameFrom(identity: GoogleIdentity): string {
  const base = (identity.name || identity.email.split("@")[0]!).normalize("NFKC")
    .replace(/[^\p{L}\p{N}._-]+/gu, "").slice(0, 22);
  return base.length >= 3 ? base : `user${base}`;
}

export function registerGoogleRoutes(app: FastifyInstance, deps: GoogleDeps) {
  const g = deps.google;
  const redirectUri = `${g.publicUrl.replace(/\/$/, "")}/auth/google/callback`;
  const http = deps.fetch ?? fetch;
  const log = deps.log ?? (() => {});

  const finish = (client: string, params: Record<string, string>) => {
    const q = new URLSearchParams(params).toString();
    return client === "app" ? `${g.appScheme}://auth/google?${q}` : `/#${q}`;
  };

  // 1. Start: remember state + PKCE verifier (hashed state as key), then go to Google.
  app.get("/auth/google/start", deps.limit(30, "10 minutes"), async (req, reply) => {
    const client = (req.query as { client?: string }).client === "app" ? "app" : "web";
    const state = b64url(randomBytes(24));
    const verifier = b64url(randomBytes(32));
    const challenge = b64url(createHash("sha256").update(verifier).digest());
    await deps.accounts.saveOAuthState(sha256Hex(state), verifier, client, new Date(Date.now() + 10 * 60_000));
    const url = new URL(AUTH_URL);
    url.search = new URLSearchParams({
      client_id: g.clientId, redirect_uri: redirectUri, response_type: "code", scope: "openid email profile",
      state, code_challenge: challenge, code_challenge_method: "S256", prompt: "select_account",
    }).toString();
    return reply.redirect(url.toString(), 302);
  });

  // 2. Callback from Google: exchange the code, find/link/create the account, hand out a one-time login code.
  app.get("/auth/google/callback", deps.limit(30, "10 minutes"), async (req, reply) => {
    const q = req.query as { code?: string; state?: string; error?: string };
    const saved = q.state ? await deps.accounts.takeOAuthState(sha256Hex(q.state)) : null;
    if (!saved) return reply.code(400).type("text/html").send(authPage("Anmeldung abgelaufen", "Bitte starte die Anmeldung mit Google noch einmal.", false));
    if (q.error || !q.code) return reply.redirect(finish(saved.client, { error: q.error === "access_denied" ? "cancelled" : "google" }), 302);
    try {
      const res = await http(TOKEN_URL, {
        method: "POST",
        headers: { "content-type": "application/x-www-form-urlencoded" },
        body: new URLSearchParams({ code: q.code, client_id: g.clientId, client_secret: g.clientSecret,
          redirect_uri: redirectUri, grant_type: "authorization_code", code_verifier: saved.verifier }).toString(),
        signal: AbortSignal.timeout(15_000),
      });
      if (!res.ok) throw new Error(`token endpoint HTTP ${res.status}`);
      const tokens = (await res.json()) as { id_token?: string };
      if (!tokens.id_token) throw new Error("no id_token");
      const identity = identityFromIdToken(tokens.id_token, g.clientId);

      let user: User | null = null;
      const found = await deps.accounts.googleUser(identity.sub, identity.email);
      if (found) {
        if (found.linked === "email") {
          // Google proved control of this mailbox. If the existing account was never confirmed,
          // whoever created it cannot keep a password on it.
          await deps.accounts.linkGoogle(found.user.id, identity.sub, !found.user.emailVerified);
          await deps.audit?.(`user:${found.user.id}`, "account.google.linked");
        }
        user = (await deps.accounts.findUserById(found.user.id))!;
      } else {
        if (!(await deps.registrationOpen())) return reply.redirect(finish(saved.client, { error: "registration_closed" }), 302);
        let created = await deps.accounts.createUser(identity.email, "disabled", { username: usernameFrom(identity), verified: true });
        if ("conflict" in created && created.conflict === "username") {
          created = await deps.accounts.createUser(identity.email, "disabled",
            { username: `${usernameFrom(identity).slice(0, 22)}-${randomBytes(2).toString("hex")}`, verified: true });
        }
        if ("conflict" in created) throw new Error(`account conflict (${created.conflict})`);
        await deps.accounts.linkGoogle(created.user.id, identity.sub, false);
        await deps.audit?.(`user:${created.user.id}`, "account.register.google");
        user = created.user;
      }
      const code = b64url(randomBytes(32));
      await deps.accounts.createLoginCode(sha256Hex(code), user.id, new Date(Date.now() + 2 * 60_000));
      return reply.redirect(finish(saved.client, { code }), 302);
    } catch (e) {
      log(`google sign-in failed: ${(e as Error).message}`);
      return reply.redirect(finish(saved.client, { error: "google" }), 302);
    }
  });

  // 3. App/website exchanges the one-time code for a normal SmartCode session.
  const exchangeBody = z.object({ code: z.string().min(20).max(100), deviceName: z.string().trim().max(100).optional() });
  app.post("/v1/auth/google/exchange", deps.limit(20, "10 minutes"), async (req, reply) => {
    const parsed = exchangeBody.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: "invalid code" });
    const userId = await deps.accounts.takeLoginCode(sha256Hex(parsed.data.code));
    const user = userId ? await deps.accounts.findUserById(userId) : null;
    if (!user) return reply.code(401).send({ error: "Die Google-Anmeldung ist abgelaufen. Bitte versuche es noch einmal." });
    await deps.audit?.(`user:${user.id}`, "account.login.google");
    return { ...(await deps.issueSession(user, parsed.data.deviceName)), verificationRequired: false };
  });
}
