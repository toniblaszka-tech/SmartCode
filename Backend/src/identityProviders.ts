// Sign-in providers for connected accounts. Only the official OAuth 2.0 / OpenID Connect endpoints of each
// provider are used. Client secrets stay on the server; the app only ever sees a one-time SmartCode code.
import { createHash, createPublicKey, verify as verifySignature, type JsonWebKey } from "node:crypto";

export type ProviderId = "google" | "github" | "discord" | "apple";
export const PROVIDERS: ProviderId[] = ["apple", "google", "github", "discord"];
/** Providers that sign in through the browser sheet (Apple signs in natively in the app). */
export const WEB_PROVIDERS = ["google", "github", "discord"] as const;
export type WebProviderId = (typeof WEB_PROVIDERS)[number];

/** What a link is for: plain sign-in, or extra permissions asked for only when a feature needs them. */
export type Intent = "login" | "link" | "repo" | "guilds";

export interface ExternalProfile {
  subject: string;
  email: string | null;
  emailVerified: boolean;
  displayName: string | null;
  username: string | null;
  avatarUrl: string | null;
}

export interface TokenSet {
  accessToken: string | null;
  refreshToken: string | null;
  expiresAt: Date | null;
  scopes: string;
  idToken?: string;
}

export interface ClientCredentials { clientId: string; clientSecret: string }

type Http = typeof fetch;

export interface WebProvider {
  id: WebProviderId;
  name: string;
  authUrl: string;
  tokenUrl: string;
  pkce: boolean;
  /** OpenID Connect nonce in the ID token. */
  nonce: boolean;
  scopes(intent: Intent): string;
  extraAuthParams?: Record<string, string>;
  /** Reads the profile with the fresh tokens (ID token or the provider's user API). */
  profile(tokens: TokenSet, creds: ClientCredentials, http: Http, nonce: string | null): Promise<ExternalProfile>;
  /** Keeps the access token on the server (encrypted) – only where SmartCode features use it. */
  keepTokens: boolean;
  refresh?(refreshToken: string, creds: ClientCredentials, http: Http): Promise<TokenSet>;
  revoke?(tokens: { accessToken: string | null; refreshToken: string | null }, creds: ClientCredentials, http: Http): Promise<void>;
}

const timeout = () => AbortSignal.timeout(15_000);

async function json<T>(res: Response, what: string): Promise<T> {
  if (!res.ok) throw new ProviderError(res.status === 401 || res.status === 403 ? "unauthorized" : "unavailable", `${what}: HTTP ${res.status}`);
  return (await res.json()) as T;
}

export class ProviderError extends Error {
  constructor(readonly kind: "unauthorized" | "unavailable" | "invalid" | "email", message: string) { super(message); }
}

// --- Google (OpenID Connect) -------------------------------------------------------------------

const GOOGLE_ISSUERS = new Set(["https://accounts.google.com", "accounts.google.com"]);

/** Checks the ID token received directly from Google's token endpoint over TLS (OIDC Core 3.1.3.7:
 *  issuer, audience, expiry and nonce; the TLS connection authenticates the issuer). */
export function googleIdentity(idToken: string, clientId: string, nonce: string | null, now = Date.now()): ExternalProfile {
  const claims = jwtClaims(idToken);
  if (!GOOGLE_ISSUERS.has(String(claims.iss))) throw new ProviderError("invalid", "wrong issuer");
  const aud = Array.isArray(claims.aud) ? claims.aud : [claims.aud];
  if (!aud.includes(clientId)) throw new ProviderError("invalid", "wrong audience");
  if (typeof claims.exp !== "number" || claims.exp * 1000 < now - 60_000) throw new ProviderError("invalid", "expired id_token");
  if (nonce != null && claims.nonce !== nonce) throw new ProviderError("invalid", "nonce mismatch");
  const verified = claims.email_verified === true || claims.email_verified === "true";
  if (!verified) throw new ProviderError("email", "Google e-mail not verified");
  const email = String(claims.email ?? "").trim().toLowerCase();
  const sub = String(claims.sub ?? "");
  if (!sub || !email.includes("@")) throw new ProviderError("invalid", "missing identity");
  return { subject: sub, email, emailVerified: true, displayName: String(claims.name ?? claims.given_name ?? "") || null,
    username: String(claims.given_name ?? "") || null, avatarUrl: typeof claims.picture === "string" ? claims.picture : null };
}

const google: WebProvider = {
  id: "google", name: "Google",
  authUrl: "https://accounts.google.com/o/oauth2/v2/auth",
  tokenUrl: "https://oauth2.googleapis.com/token",
  pkce: true, nonce: true, keepTokens: false,
  scopes: () => "openid email profile",
  extraAuthParams: { prompt: "select_account" },
  async profile(tokens, creds, _http, nonce) {
    if (!tokens.idToken) throw new ProviderError("invalid", "no id_token");
    return googleIdentity(tokens.idToken, creds.clientId, nonce);
  },
};

// --- GitHub (OAuth App) ------------------------------------------------------------------------

const GH_API = "https://api.github.com";
const ghHeaders = (token: string) => ({ authorization: `Bearer ${token}`, accept: "application/vnd.github+json",
  "x-github-api-version": "2022-11-28", "user-agent": "SmartCode" });

const github: WebProvider = {
  id: "github", name: "GitHub",
  authUrl: "https://github.com/login/oauth/authorize",
  tokenUrl: "https://github.com/login/oauth/access_token",
  pkce: true, nonce: false, keepTokens: true,
  // Sign-in only needs the profile and the e-mail. Repository access ("repo", "workflow") is asked for
  // separately, when the user turns on GitHub for coding.
  scopes: (intent) => intent === "repo" ? "read:user user:email repo workflow" : "read:user user:email",
  extraAuthParams: { allow_signup: "true" },
  async profile(tokens, _creds, http) {
    if (!tokens.accessToken) throw new ProviderError("invalid", "no access token");
    const user = await json<{ id: number; login: string; name: string | null; avatar_url: string | null }>(
      await http(`${GH_API}/user`, { headers: ghHeaders(tokens.accessToken), signal: timeout() }), "GitHub /user");
    let email: string | null = null; let verified = false;
    const emails = await http(`${GH_API}/user/emails`, { headers: ghHeaders(tokens.accessToken), signal: timeout() });
    if (emails.ok) {
      const list = (await emails.json()) as { email: string; primary: boolean; verified: boolean }[];
      const best = list.find((e) => e.primary && e.verified) ?? list.find((e) => e.verified);
      if (best) { email = best.email.trim().toLowerCase(); verified = true; }
    }
    return { subject: String(user.id), email, emailVerified: verified, displayName: user.name || user.login,
      username: user.login, avatarUrl: user.avatar_url };
  },
  // OAuth apps may use expiring user tokens (opt-in today, the only kind for apps registered from 2027).
  async refresh(refreshToken, creds, http) {
    const res = await http("https://github.com/login/oauth/access_token", {
      method: "POST", signal: timeout(), headers: { "content-type": "application/x-www-form-urlencoded", accept: "application/json" },
      body: new URLSearchParams({ grant_type: "refresh_token", refresh_token: refreshToken, client_id: creds.clientId, client_secret: creds.clientSecret }).toString(),
    });
    return tokenSet(await json<RawTokens>(res, "GitHub refresh"));
  },
  async revoke(tokens, creds, http) {
    // Deletes the whole authorisation of SmartCode at GitHub (the GitHub account itself stays).
    if (!tokens.accessToken) return;
    const basic = Buffer.from(`${creds.clientId}:${creds.clientSecret}`).toString("base64");
    await http(`${GH_API}/applications/${encodeURIComponent(creds.clientId)}/grant`, {
      method: "DELETE", signal: timeout(),
      headers: { authorization: `Basic ${basic}`, accept: "application/vnd.github+json", "user-agent": "SmartCode", "content-type": "application/json" },
      body: JSON.stringify({ access_token: tokens.accessToken }),
    });
  },
};

// --- Discord (OAuth2) --------------------------------------------------------------------------

const DISCORD_API = "https://discord.com/api/v10";

const discord: WebProvider = {
  id: "discord", name: "Discord",
  authUrl: "https://discord.com/oauth2/authorize",
  tokenUrl: "https://discord.com/api/oauth2/token",
  pkce: false, nonce: false, keepTokens: true,
  scopes: (intent) => intent === "guilds" ? "identify email guilds" : "identify email",
  extraAuthParams: { prompt: "consent" },
  async profile(tokens, _creds, http) {
    if (!tokens.accessToken) throw new ProviderError("invalid", "no access token");
    const u = await json<{ id: string; username: string; global_name: string | null; avatar: string | null; email?: string | null; verified?: boolean }>(
      await http(`${DISCORD_API}/users/@me`, { headers: { authorization: `Bearer ${tokens.accessToken}` }, signal: timeout() }), "Discord /users/@me");
    const avatar = u.avatar ? `https://cdn.discordapp.com/avatars/${u.id}/${u.avatar}.png?size=128` : null;
    return { subject: u.id, email: u.email ? u.email.trim().toLowerCase() : null, emailVerified: u.verified === true,
      displayName: u.global_name || u.username, username: u.username, avatarUrl: avatar };
  },
  async refresh(refreshToken, creds, http) {
    const res = await http("https://discord.com/api/oauth2/token", {
      method: "POST", signal: timeout(), headers: { "content-type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({ grant_type: "refresh_token", refresh_token: refreshToken, client_id: creds.clientId, client_secret: creds.clientSecret }).toString(),
    });
    return tokenSet(await json<RawTokens>(res, "Discord refresh"));
  },
  async revoke(tokens, creds, http) {
    const token = tokens.refreshToken ?? tokens.accessToken;
    if (!token) return;
    await http("https://discord.com/api/oauth2/token/revoke", {
      method: "POST", signal: timeout(), headers: { "content-type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({ token, client_id: creds.clientId, client_secret: creds.clientSecret }).toString(),
    });
  },
};

export const WEB: Record<WebProviderId, WebProvider> = { google, github, discord };

export interface RawTokens { access_token?: string; refresh_token?: string; expires_in?: number; scope?: string; id_token?: string; error?: string }

export function tokenSet(r: RawTokens): TokenSet {
  if (r.error) throw new ProviderError("invalid", `token error: ${r.error}`);
  return { accessToken: r.access_token ?? null, refreshToken: r.refresh_token ?? null,
    expiresAt: r.expires_in ? new Date(Date.now() + r.expires_in * 1000) : null,
    scopes: (r.scope ?? "").replace(/[,+]/g, " ").trim(), idToken: r.id_token };
}

/** Code → tokens at the provider's token endpoint (client secret from the server, PKCE verifier if used). */
export async function exchangeCode(p: WebProvider, code: string, redirectUri: string, verifier: string, creds: ClientCredentials, http: Http): Promise<TokenSet> {
  const body: Record<string, string> = { grant_type: "authorization_code", code, redirect_uri: redirectUri,
    client_id: creds.clientId, client_secret: creds.clientSecret };
  if (p.pkce) body.code_verifier = verifier;
  const res = await http(p.tokenUrl, {
    method: "POST", signal: timeout(),
    headers: { "content-type": "application/x-www-form-urlencoded", accept: "application/json" },
    body: new URLSearchParams(body).toString(),
  });
  return tokenSet(await json<RawTokens>(res, `${p.name} token endpoint`));
}

// --- Apple (native "Sign in with Apple") -------------------------------------------------------

export function jwtClaims(token: string): Record<string, unknown> {
  const parts = token.split(".");
  if (parts.length !== 3) throw new ProviderError("invalid", "malformed token");
  try { return JSON.parse(Buffer.from(parts[1]!, "base64url").toString("utf8")) as Record<string, unknown>; }
  catch { throw new ProviderError("invalid", "malformed token"); }
}

export interface Jwk extends JsonWebKey { kid?: string; alg?: string }

const APPLE_ISSUER = "https://appleid.apple.com";
export const APPLE_KEYS_URL = "https://appleid.apple.com/auth/keys";

/** Verifies an Apple identity token: RS256 signature with Apple's published keys, issuer, audience
 *  (the app's bundle id), expiry and the nonce the app generated for this sign-in (SHA-256, hex). */
export function appleIdentity(idToken: string, keys: Jwk[], audience: string, rawNonce: string, now = Date.now()): ExternalProfile & { privateEmail: boolean } {
  const [h, p, sig] = idToken.split(".");
  if (!h || !p || !sig) throw new ProviderError("invalid", "malformed token");
  const header = JSON.parse(Buffer.from(h, "base64url").toString("utf8")) as { kid?: string; alg?: string };
  if (header.alg !== "RS256") throw new ProviderError("invalid", "unexpected algorithm");
  const jwk = keys.find((k) => k.kid === header.kid);
  if (!jwk) throw new ProviderError("invalid", "unknown signing key");
  const key = createPublicKey({ key: jwk, format: "jwk" });
  if (!verifySignature("RSA-SHA256", Buffer.from(`${h}.${p}`), key, Buffer.from(sig, "base64url"))) throw new ProviderError("invalid", "bad signature");
  const c = jwtClaims(idToken);
  if (c.iss !== APPLE_ISSUER) throw new ProviderError("invalid", "wrong issuer");
  const aud = Array.isArray(c.aud) ? c.aud : [c.aud];
  if (!aud.includes(audience)) throw new ProviderError("invalid", "wrong audience");
  if (typeof c.exp !== "number" || c.exp * 1000 < now - 60_000) throw new ProviderError("invalid", "expired token");
  const expected = createHash("sha256").update(rawNonce).digest("hex");
  if (c.nonce !== expected) throw new ProviderError("invalid", "nonce mismatch");
  const sub = String(c.sub ?? "");
  if (!sub) throw new ProviderError("invalid", "missing identity");
  const email = typeof c.email === "string" ? c.email.trim().toLowerCase() : null;
  const verified = c.email_verified === true || c.email_verified === "true";
  const priv = c.is_private_email === true || c.is_private_email === "true";
  return { subject: sub, email, emailVerified: verified, displayName: null, username: null, avatarUrl: null, privateEmail: priv };
}
