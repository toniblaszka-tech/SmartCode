import type { FastifyInstance, FastifyReply, FastifyRequest } from "fastify";
import { z } from "zod";
import {
  codeHash, createCode, createLinkToken, createRefreshToken, createSessionToken, hashPassword, verifyPassword,
  type AccountStore, type SessionUser, type TokenPurpose, type User,
} from "./accounts.js";
import { bearer, sha256Hex } from "./security.js";
import type { Mailer, MailMessage } from "./mailer.js";
import * as mails from "./emailTemplates.js";
import { authPage, resetForm, verifyForm } from "./authPages.js";
import { pageLang } from "./serverText.js";
import { registerIdentityRoutes, type IdentityDeps } from "./identityRoutes.js";
import { SecretBox, newTotpSecret, otpauthUrl, recoveryCodes, verifyTotp, base32Decode } from "./totp.js";
import { randomBytes } from "node:crypto";
import type { UserFolders } from "./userFolders.js";

export type RegistrationMode = "open" | "first-user-only" | "closed";

export interface AccountRouteDeps {
  accounts: AccountStore;
  registration: RegistrationMode;
  /** Closed beta: the owner can close new registrations (also through sign-in providers). */
  betaRegistrations?: () => Promise<boolean>;
  /** Lifetime of the refresh token (sliding: renewed on every refresh). */
  sessionDays: number;
  /** Lifetime of an access token. */
  accessMinutes?: number;
  mailer?: Mailer | null;
  /** Public base URL for links in e-mails, e.g. https://api.example.com */
  publicUrl?: string;
  audit?: (actor: string, action: string, detail?: string) => Promise<void>;
  log?: (msg: string) => void;
  /** Multiplies the per-route rate limits (tests use a large factor; production keeps 1). */
  rateLimitFactor?: number;
  /** Connected accounts (Apple, Google, GitHub, Discord): provider credentials from the environment, the
   *  cipher that seals provider tokens and app-set credentials, and the app's URL scheme. Needs publicUrl. */
  identity?: Pick<IdentityDeps, "env" | "cipher" | "appScheme"> | null;
  /** Injected in tests (provider endpoints). */
  fetch?: typeof fetch;
  /** Cloud storage per account for synced documents and files. */
  quotaBytes?: number;
  /** Encrypts two-factor secrets at rest. */
  secretBox?: SecretBox;
  /** Readable copy of each user's data in DATA_DIR/users/<username>/ (no secrets). */
  userFolders?: UserFolders | null;
}

const VERIFY_MINUTES = 60 * 24;
const RESET_MINUTES = 30;
const RESEND_COOLDOWN_S = 60;
const MAX_PER_HOUR = 5;
const MAX_CODE_ATTEMPTS = 5;
const LOCK_AFTER = 10;
const LOCK_MINUTES = 15;

// ---------------------------------------------------------------------------
// Validation
// ---------------------------------------------------------------------------

const email = z.string().trim().toLowerCase().email("Bitte gib eine gültige E-Mail-Adresse ein.").max(254);
const COMMON = new Set(["password", "passwort", "1234567890", "qwertzuiop", "qwertyuiop", "0123456789", "abcdefghij", "smartcode1"]);

/** Password rules (shared by register, reset and change). Returns an error text or null. */
export function passwordProblem(pw: string, context: string[] = []): string | null {
  if (pw.length < 10) return "Das Passwort muss mindestens 10 Zeichen lang sein.";
  if (pw.length > 200) return "Das Passwort darf höchstens 200 Zeichen lang sein.";
  if (/^(.)\1+$/.test(pw)) return "Das Passwort darf nicht nur aus einem Zeichen bestehen.";
  const lower = pw.toLowerCase();
  if (COMMON.has(lower) || /^\d+$/.test(pw)) return "Dieses Passwort ist zu leicht zu erraten.";
  const classes = [/[a-z]/, /[A-Z]/, /\d/, /[^A-Za-z0-9]/].filter((r) => r.test(pw)).length;
  if (classes < 2 && pw.length < 16) return "Nutze mindestens zwei Zeichenarten (z. B. Buchstaben und Zahlen) oder 16 Zeichen.";
  for (const c of context) if (c && c.length >= 3 && lower.includes(c.toLowerCase())) return "Das Passwort darf deinen Benutzernamen oder deine E-Mail nicht enthalten.";
  return null;
}

const username = z.string().trim().min(3, "Der Benutzername braucht mindestens 3 Zeichen.").max(30, "Der Benutzername darf höchstens 30 Zeichen haben.")
  .regex(/^[\p{L}\p{N}._-]+$/u, "Erlaubt sind Buchstaben, Zahlen, Punkt, Unterstrich und Bindestrich.");
const locale = z.enum(["de", "en"]).optional();
const device = z.string().trim().max(100).optional();

const registerBody = z.object({
  username: username.optional(),
  email,
  password: z.string().max(200),
  acceptTerms: z.literal(true, { message: "Bitte stimme den Datenschutzhinweisen und Nutzungsbedingungen zu." }),
  locale,
  deviceName: device,
});
const loginBody = z.object({ email, password: z.string().max(200), deviceName: device });
const codeBody = z.object({ code: z.string().trim().regex(/^\d{6}$/, "Der Code hat 6 Ziffern.") });
const forgotBody = z.object({ email, locale });
const resetBody = z.union([
  z.object({ email, code: z.string().trim().regex(/^\d{6}$/), password: z.string().max(200) }),
  z.object({ token: z.string().min(20).max(100), password: z.string().max(200) }),
]);
const changePasswordBody = z.object({ currentPassword: z.string().max(200), newPassword: z.string().max(200) });
const profileBody = z.object({ username: username.optional(), locale });
const emailChangeBody = z.object({ email, password: z.string().max(200) });
const deleteBody = z.object({ password: z.string().max(200) });
const refreshBody = z.object({ refreshToken: z.string().startsWith("scr_").max(200) });

const iso = z.string().datetime({ offset: true });
const uuid = z.string().uuid();

const syncThread = z.object({
  id: uuid,
  title: z.string().max(500),
  pinned: z.boolean(),
  archived: z.boolean(),
  selection: z.string().max(300).default("auto"),
  projectId: uuid.nullable().optional(),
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
  /** Work summary of an answer (JSON written by the app, shown only there). */
  activity: z.string().max(64_000).nullable().default(null),
  createdAt: iso,
  updatedAt: iso,
  deleted: z.boolean().default(false),
});

/** Everything besides chats: projects with their files, memory, agents, work sessions, settings. */
export const DOC_KINDS = ["project", "projectFile", "memory", "agent", "workSession", "settings"] as const;
const syncDoc = z.object({
  kind: z.enum(DOC_KINDS),
  id: z.string().min(1).max(100).regex(/^[A-Za-z0-9._:-]+$/),
  data: z.string().max(4_500_000),
  updatedAt: iso,
  deleted: z.boolean().default(false),
});
const pushDocsBody = z.object({ docs: z.array(syncDoc).max(500) });

const pushBody = z.object({
  threads: z.array(syncThread).max(500).default([]),
  messages: z.array(syncMessage).max(2_000).default([]),
});

const firstIssue = (e: z.ZodError) => e.issues[0]?.message ?? "Ungültige Eingabe.";

/** Resolves the signed-in user from a `scs_` access token, or null. */
export async function sessionUser(req: FastifyRequest, accounts: AccountStore): Promise<SessionUser | null> {
  const token = bearer(req.headers.authorization);
  if (!token || !token.startsWith("scs_") || token.length > 200) return null;
  return accounts.userForSession(sha256Hex(token));
}

export function profileOf(u: User) {
  return { id: u.id, email: u.email, username: u.username, emailVerified: u.emailVerified, createdAt: u.createdAt,
    locale: u.locale, avatarUpdatedAt: u.avatarUpdatedAt, twoFactor: u.twoFactor ?? false };
}

const AVATAR_TYPES: Record<string, (b: Buffer) => boolean> = {
  "image/png": (b) => b.length > 8 && b.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])),
  "image/jpeg": (b) => b.length > 3 && b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff,
};

// ---------------------------------------------------------------------------
// Routes
// ---------------------------------------------------------------------------

export function registerAccountRoutes(app: FastifyInstance, deps: AccountRouteDeps) {
  const { accounts } = deps;
  const mailer = deps.mailer ?? null;
  const accessMs = (deps.accessMinutes ?? 60) * 60_000;
  const refreshMs = deps.sessionDays * 86_400_000;
  const base = (deps.publicUrl ?? "").replace(/\/$/, "");
  const factor = deps.rateLimitFactor ?? 1;
  const limit = (max: number, timeWindow: string) => ({ config: { rateLimit: { max: max * factor, timeWindow } } });
  const log = deps.log ?? (() => {});

  for (const type of Object.keys(AVATAR_TYPES)) {
    if (!app.hasContentTypeParser(type)) app.addContentTypeParser(type, { parseAs: "buffer", bodyLimit: 1_048_576 }, (_r, body, done) => done(null, body));
  }
  // HTML forms of the web pages (verify / reset).
  if (!app.hasContentTypeParser("application/x-www-form-urlencoded")) {
    app.addContentTypeParser("application/x-www-form-urlencoded", { parseAs: "string", bodyLimit: 8_192 },
      (_r, body, done) => done(null, Object.fromEntries(new URLSearchParams(body as string))));
  }

  async function send(m: MailMessage) {
    if (!mailer) throw Object.assign(new Error("mail not configured"), { statusCode: 503 });
    try {
      await mailer.send(m);
      await deps.audit?.("system", "mail.sent", m.kind);
    } catch (e) {
      log(`mail ${m.kind} failed: ${(e as Error).message}`);
      await deps.audit?.("system", "mail.failed", m.kind);
      throw Object.assign(new Error("Die E-Mail konnte gerade nicht gesendet werden. Bitte versuche es gleich noch einmal."), { statusCode: 502 });
    }
  }
  /** Security notices must never block the action they report. */
  const notify = (m: MailMessage) => { if (mailer) void mailer.send(m).catch((e) => log(`mail ${m.kind} failed: ${(e as Error).message}`)); };

  async function issueSession(user: User, deviceName?: string) {
    const access = createSessionToken();
    const refresh = createRefreshToken();
    const accessExpires = new Date(Date.now() + accessMs);
    const refreshExpires = new Date(Date.now() + refreshMs);
    const known = await accounts.sessionLabels(user.id);
    const sessionId = await accounts.createSession(user.id, {
      accessHash: access.hash, accessExpires, refreshHash: refresh.hash, refreshExpires, label: deviceName ?? "",
    });
    deps.userFolders?.schedule(user.id);   // new accounts get their folder right away
    if (user.emailVerified && known.length > 0 && !known.includes(deviceName ?? "")) {
      notify(mails.newDevice(mails.localeOf(user.locale), user.email, user.username, deviceName ?? "", new Date()));
    }
    return {
      token: access.token, expiresAt: accessExpires.toISOString(),
      refreshToken: refresh.token, refreshExpiresAt: refreshExpires.toISOString(),
      sessionId, user: profileOf(user),
    };
  }

  const box = deps.secretBox ?? SecretBox.forTests();
  const normRecovery = (c: string) => c.trim().toLowerCase().replace(/[^a-z0-9]/g, "");

  /** With two-factor authentication on, a password (or Google) only opens a short challenge. */
  async function sessionOrChallenge(user: User, deviceName?: string): Promise<Record<string, unknown>> {
    if (!user.twoFactor) return issueSession(user, deviceName);
    const challenge = randomBytes(32).toString("base64url");
    await accounts.createChallenge(sha256Hex(challenge), user.id, deviceName ?? "", new Date(Date.now() + 5 * 60_000));
    return { twoFactorRequired: true, challenge, user: { username: user.username, email: user.email } };
  }

  async function checkSecondFactor(userId: string, code?: string, recovery?: string): Promise<boolean> {
    if (recovery) return accounts.useRecoveryCode(userId, sha256Hex(normRecovery(recovery)));
    if (!code) return false;
    const state = await accounts.totpState(userId);
    if (!state.enabled || !state.secret) return false;
    const step = verifyTotp(base32Decode(box.open(state.secret)), code);
    return step != null && (await accounts.useTotpStep(userId, step));
  }

  /** Sends a verification / reset / e-mail-change message with code and link. */
  async function sendToken(user: User, purpose: TokenPurpose, to = user.email, newEmail?: string) {
    const stats = await accounts.emailTokenStats(user.id, purpose);
    if (stats.lastCreatedAt) {
      const wait = RESEND_COOLDOWN_S - Math.floor((Date.now() - stats.lastCreatedAt.getTime()) / 1000);
      if (wait > 0) return { sent: false as const, retryAfter: wait };
    }
    if (stats.lastHour >= MAX_PER_HOUR) return { sent: false as const, retryAfter: 3600 };
    const code = createCode();
    const link = createLinkToken();
    const minutes = purpose === "reset" ? RESET_MINUTES : VERIFY_MINUTES;
    await accounts.createEmailToken(user.id, purpose, link.hash, codeHash(user.id, purpose, code), new Date(Date.now() + minutes * 60_000), newEmail);
    const path = purpose === "reset" ? "reset" : purpose === "verify" ? "verify" : "email";
    const url = `${base}/auth/${path}?t=${link.token}&l=${mails.localeOf(user.locale)}`;
    const loc = mails.localeOf(user.locale);
    const m = purpose === "reset" ? mails.resetPassword(loc, to, user.username, code, url, minutes)
      : purpose === "verify" ? mails.verifyEmail(loc, to, user.username, code, url, minutes)
      : mails.emailChange(loc, to, user.username, code, url, minutes);
    await send(m);
    return { sent: true as const, retryAfter: RESEND_COOLDOWN_S };
  }

  async function requireUser(req: FastifyRequest, reply: FastifyReply): Promise<SessionUser | null> {
    const user = await sessionUser(req, accounts);
    if (!user) { await reply.code(401).send({ error: "unauthorized" }); return null; }
    return user;
  }

  const registrationState = async () => {
    if (deps.registration === "closed") return "closed";
    if (deps.betaRegistrations && !(await deps.betaRegistrations())) return "closed";
    const users = await accounts.userCount();
    if (deps.registration === "first-user-only") return users === 0 ? "open" : "closed";
    // Open registration needs working e-mail verification (spam/abuse protection).
    return mailer || users === 0 ? "open" : "closed";
  };

  // --- Public status -------------------------------------------------------

  const identity = deps.identity && base
    ? registerIdentityRoutes(app, {
        accounts, publicUrl: base, appScheme: deps.identity.appScheme, env: deps.identity.env, cipher: deps.identity.cipher,
        issueSession: sessionOrChallenge, requireUser, limit, audit: deps.audit, log, fetch: deps.fetch,
        linked: (u, name) => notify(mails.securityNotice(mails.localeOf(u.locale), u.email, u.username,
          { de: `${name} verknüpft`, en: `${name} connected` },
          { de: `mit deinem SmartCode-Konto wurde gerade ${name} verknüpft. Warst du das nicht, entferne die Verknüpfung und ändere dein Passwort.`,
            en: `${name} was just connected to your SmartCode account. If this was not you, remove the connection and change your password.` })),
        registrationOpen: async () => (await registrationState()) === "open",
      })
    : null;

  app.get("/v1/auth/status", async () => ({
    registration: await registrationState(),
    emailVerification: mailer != null,
    passwordReset: mailer != null,
    providers: identity ? await identity.providerStatus() : { apple: false, google: false, github: false, discord: false, passkeys: false },
  }));

  // --- Register / verify -------------------------------------------------

  app.post("/v1/auth/register", limit(5, "1 hour"), async (req, reply) => {
    const parsed = registerBody.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: firstIssue(parsed.error) });
    const b = parsed.data;
    const pwProblem = passwordProblem(b.password, [b.username ?? "", b.email.split("@")[0]!]);
    if (pwProblem) return reply.code(400).send({ error: pwProblem, field: "password" });
    if ((await registrationState()) !== "open") return reply.code(403).send({ error: "Registrierung ist auf diesem Server derzeit geschlossen." });
    // Without e-mail only the server owner (first account) can register; it counts as verified.
    const firstUser = (await accounts.userCount()) === 0;
    const created = await accounts.createUser(b.email, await hashPassword(b.password),
      { username: b.username, locale: b.locale ?? "de", verified: !mailer && firstUser });
    if ("conflict" in created) {
      return reply.code(409).send(created.conflict === "email"
        ? { error: "Für diese E-Mail-Adresse gibt es bereits ein Konto. Melde dich an oder setze dein Passwort zurück.", field: "email" }
        : { error: "Dieser Benutzername ist schon vergeben.", field: "username" });
    }
    const user = created.user;
    await deps.audit?.(`user:${user.id}`, "account.register");
    let mailSent = false;
    if (mailer && !user.emailVerified) {
      try { mailSent = (await sendToken(user, "verify")).sent; } catch { mailSent = false; }
    }
    return reply.code(201).send({ ...(await issueSession(user, b.deviceName)), verificationRequired: !user.emailVerified, mailSent });
  });

  app.post("/v1/auth/verify", limit(20, "10 minutes"), async (req, reply) => {
    const user = await requireUser(req, reply); if (!user) return;
    if (user.emailVerified) return { ok: true, user: profileOf(user) };
    const parsed = codeBody.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: firstIssue(parsed.error) });
    const r = await accounts.consumeCode(user.id, "verify", codeHash(user.id, "verify", parsed.data.code), MAX_CODE_ATTEMPTS);
    if (!r.ok) {
      const msg = { invalid: "Der Code ist falsch.", expired: "Der Code ist abgelaufen. Fordere einen neuen an.",
        locked: "Zu viele falsche Versuche. Fordere einen neuen Code an." }[r.reason];
      return reply.code(r.reason === "locked" ? 429 : 400).send({ error: msg, reason: r.reason });
    }
    await accounts.markVerified(user.id);
    deps.userFolders?.schedule(user.id);
    await deps.audit?.(`user:${user.id}`, "account.verified");
    notify(mails.welcome(mails.localeOf(user.locale), user.email, user.username));
    return { ok: true, user: profileOf({ ...user, emailVerified: true }) };
  });

  app.post("/v1/auth/verify/resend", limit(10, "1 hour"), async (req, reply) => {
    const user = await requireUser(req, reply); if (!user) return;
    if (user.emailVerified) return { ok: true, alreadyVerified: true };
    if (!mailer) return reply.code(503).send({ error: "E-Mail-Versand ist auf dem Server noch nicht eingerichtet." });
    const r = await sendToken(user, "verify");
    if (!r.sent) return reply.code(429).send({ error: "Bitte warte kurz, bevor du einen neuen Code anforderst.", retryAfter: r.retryAfter });
    return { ok: true, retryAfter: r.retryAfter };
  });

  // --- Login / refresh / logout -------------------------------------------

  app.post("/v1/auth/login", limit(10, "1 minute"), async (req, reply) => {
    const parsed = loginBody.safeParse(req.body);
    const wrong = { error: "Die E-Mail-Adresse oder das Passwort ist falsch.", canReset: mailer != null };
    if (!parsed.success) return reply.code(400).send(wrong);
    const found = await accounts.findUserByEmail(parsed.data.email);
    if (found?.lockedUntil && new Date(found.lockedUntil) > new Date()) {
      return reply.code(429).send({ error: "Zu viele Fehlversuche. Bitte warte ein paar Minuten oder setze dein Passwort zurück.", canReset: mailer != null });
    }
    // Always run a hash verification so timing does not reveal whether the e-mail exists.
    const ok = found ? await verifyPassword(parsed.data.password, found.passwordHash)
                     : (await hashPassword(parsed.data.password), false);
    if (!found || !ok) {
      if (found) await accounts.recordLoginFailure(found.id, LOCK_AFTER, LOCK_MINUTES);
      await deps.audit?.("anonymous", "account.login.failed");
      return reply.code(401).send(wrong);
    }
    // With two-factor on, only the second factor clears the counter – otherwise every correct password
    // would hand out new guesses for the code.
    if (!found.twoFactor) await accounts.clearLoginFailures(found.id);
    await deps.audit?.(`user:${found.id}`, "account.login");
    return { ...(await sessionOrChallenge(found, parsed.data.deviceName)), verificationRequired: !found.emailVerified };
  });

  // Second step of the sign-in with two-factor authentication.
  const twoFactorBody = z.object({ challenge: z.string().min(20).max(100), code: z.string().trim().max(10).optional(),
    recoveryCode: z.string().trim().max(20).optional() });
  app.post("/v1/auth/2fa", limit(10, "5 minutes"), async (req, reply) => {
    const parsed = twoFactorBody.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: "Bitte gib den 6-stelligen Code ein." });
    const ch = await accounts.peekChallenge(sha256Hex(parsed.data.challenge), 5);
    if (!ch) return reply.code(401).send({ error: "Die Anmeldung ist abgelaufen. Bitte melde dich erneut an.", reason: "expired" });
    if (await accounts.isLocked(ch.userId)) {
      return reply.code(429).send({ error: "Zu viele Fehlversuche. Bitte warte ein paar Minuten." });
    }
    if (!(await checkSecondFactor(ch.userId, parsed.data.code, parsed.data.recoveryCode))) {
      await accounts.recordLoginFailure(ch.userId, LOCK_AFTER, LOCK_MINUTES);
      await deps.audit?.(`user:${ch.userId}`, "account.2fa.failed");
      return reply.code(400).send({ error: parsed.data.recoveryCode ? "Dieser Wiederherstellungscode ist ungültig oder wurde schon benutzt." : "Der Code ist falsch." });
    }
    await accounts.dropChallenge(sha256Hex(parsed.data.challenge));
    await accounts.clearLoginFailures(ch.userId);
    const user = await accounts.findUserById(ch.userId);
    if (!user) return reply.code(401).send({ error: "unauthorized" });
    await deps.audit?.(`user:${user.id}`, parsed.data.recoveryCode ? "account.2fa.recovery" : "account.2fa.ok");
    return { ...(await issueSession(user, ch.deviceName || undefined)), verificationRequired: !user.emailVerified };
  });

  // Administration (Beta-Verwaltung, Security Center, sign-in providers) needs a fresh second factor in
  // this session. The role alone – or a stolen session – is not enough.
  const ELEVATED_MINUTES = 15;
  app.post("/v1/admin/elevate", limit(10, "5 minutes"), async (req, reply) => {
    const user = await requireUser(req, reply); if (!user) return;
    if (!(await accounts.adminRole(user.id))) return reply.code(403).send({ error: "Keine Berechtigung.", reason: "not_admin" });
    if (!user.twoFactor) {
      return reply.code(403).send({ reason: "2fa_required",
        error: "Aktiviere zuerst die Zwei-Faktor-Authentifizierung (Einstellungen › Konto › Sicherheit). Ohne sie bleibt die Verwaltung gesperrt." });
    }
    if (await accounts.isLocked(user.id)) return reply.code(429).send({ error: "Zu viele Fehlversuche. Bitte warte ein paar Minuten." });
    const b = (req.body ?? {}) as { code?: unknown; recoveryCode?: unknown };
    if (!(await checkSecondFactor(user.id, b.code ? String(b.code) : undefined, b.recoveryCode ? String(b.recoveryCode) : undefined))) {
      await accounts.recordLoginFailure(user.id, LOCK_AFTER, LOCK_MINUTES);
      await deps.audit?.(`user:${user.id}`, "admin.elevate.failed");
      return reply.code(400).send({ error: "Der Code ist falsch.", reason: "code" });
    }
    await accounts.clearLoginFailures(user.id);
    const until = new Date(Date.now() + ELEVATED_MINUTES * 60_000);
    await accounts.elevate(user.sessionId, until);
    await deps.audit?.(`user:${user.id}`, "admin.elevated");
    return { ok: true, until: until.toISOString() };
  });

  app.post("/v1/auth/refresh", limit(60, "1 minute"), async (req, reply) => {
    const parsed = refreshBody.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: "invalid refresh token" });
    const access = createSessionToken();
    const refresh = createRefreshToken();
    const accessExpires = new Date(Date.now() + accessMs);
    const refreshExpires = new Date(Date.now() + refreshMs);
    const r = await accounts.rotateRefresh(sha256Hex(parsed.data.refreshToken),
      { accessHash: access.hash, accessExpires, refreshHash: refresh.hash, refreshExpires }, 30);
    if (r.kind === "race") return reply.code(409).send({ error: "refresh in progress – use the newest token" });
    if (r.kind === "reuse") {
      await deps.audit?.("anonymous", "session.refresh.reuse");
      return reply.code(401).send({ error: "session revoked", reason: "reuse" });
    }
    if (r.kind === "invalid") return reply.code(401).send({ error: "session expired", reason: "expired" });
    if (r.recovered) await deps.audit?.(`user:${r.user.id}`, "session.refresh.repeated");
    return { token: access.token, expiresAt: accessExpires.toISOString(), refreshToken: refresh.token,
      refreshExpiresAt: refreshExpires.toISOString(), sessionId: r.sessionId, user: profileOf(r.user) };
  });

  app.post("/v1/auth/logout", async (req) => {
    const token = bearer(req.headers.authorization);
    if (token) await accounts.deleteSession(sha256Hex(token));
    return { ok: true };
  });

  // --- Forgot / reset password ------------------------------------------

  app.post("/v1/auth/password/forgot", limit(5, "10 minutes"), async (req, reply) => {
    const parsed = forgotBody.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: firstIssue(parsed.error) });
    if (!mailer) return reply.code(503).send({ error: "E-Mail-Versand ist auf dem Server noch nicht eingerichtet." });
    const user = await accounts.findUserByEmail(parsed.data.email);
    // Same answer whether or not the account exists (no account enumeration).
    if (user) {
      try { await sendToken(user, "reset"); } catch (e) { log(`reset mail: ${(e as Error).message}`); }
      await deps.audit?.(`user:${user.id}`, "password.reset.requested");
    }
    return reply.code(202).send({ ok: true, message: "Wenn ein Konto mit dieser Adresse existiert, ist eine E-Mail unterwegs." });
  });

  /** `mailbox`: the link came by e-mail, so using it proves control of the address. A link handed over by the owner does not. */
  async function completeReset(userId: string, password: string, mailbox = true) {
    const user = await accounts.findUserById(userId);
    if (!user) return { error: "Konto nicht gefunden." };
    const problem = passwordProblem(password, [user.username, user.email.split("@")[0]!]);
    if (problem) return { error: problem };
    await accounts.setPassword(user.id, await hashPassword(password));
    if (mailbox) await accounts.markVerified(user.id);
    await accounts.revokeTokens(user.id);
    deps.userFolders?.schedule(user.id);
    const revoked = await accounts.deleteOtherSessions(user.id, null);
    await deps.audit?.(`user:${user.id}`, "password.reset", `revoked ${revoked} sessions`);
    notify(mails.passwordChanged(mails.localeOf(user.locale), user.email, user.username));
    return { ok: true };
  }

  /** The old mailbox is told, and links that were sent there stop working. */
  async function emailWasChanged(before: User | null) {
    if (!before) return;
    await accounts.revokeTokens(before.id);
    deps.userFolders?.schedule(before.id);
    if (before.emailVerified) notify(mails.emailChanged(mails.localeOf(before.locale), before.email, before.username));
  }

  app.post("/v1/auth/password/reset", limit(10, "10 minutes"), async (req, reply) => {
    const parsed = resetBody.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: "Bitte gib den 6-stelligen Code und ein neues Passwort ein." });
    const b = parsed.data;
    let userId: string | null = null;
    if ("token" in b) {
      userId = (await accounts.consumeLinkToken("reset", sha256Hex(b.token)))?.userId ?? null;
      if (!userId) return reply.code(400).send({ error: "Der Link ist ungültig oder abgelaufen. Fordere einen neuen an." });
    } else {
      const user = await accounts.findUserByEmail(b.email);
      const problemFirst = passwordProblem(b.password);
      if (problemFirst) return reply.code(400).send({ error: problemFirst, field: "password" });
      const r = user ? await accounts.consumeCode(user.id, "reset", codeHash(user.id, "reset", b.code), MAX_CODE_ATTEMPTS)
                     : { ok: false as const, reason: "invalid" as const };
      if (!r.ok) return reply.code(r.reason === "locked" ? 429 : 400).send({ error: r.reason === "expired"
        ? "Der Code ist abgelaufen. Fordere einen neuen an." : r.reason === "locked"
        ? "Zu viele falsche Versuche. Fordere einen neuen Code an." : "Der Code ist falsch.", reason: r.reason });
      userId = user!.id;
    }
    const done = await completeReset(userId, b.password);
    if ("error" in done) return reply.code(400).send({ error: done.error, field: "password" });
    return { ok: true };
  });

  // --- Web pages for the links in e-mails (also on a PC without the app) ------
  // GET only shows a button: mail scanners that open links must not use up the token.

  app.get("/auth/verify", async (req, reply) => {
    const t = String((req.query as { t?: string }).t ?? "");
    return reply.type("text/html").send(verifyForm(pageLang(req), "verify", t));
  });
  app.get("/auth/email", async (req, reply) => {
    const t = String((req.query as { t?: string }).t ?? "");
    return reply.type("text/html").send(verifyForm(pageLang(req), "email", t));
  });
  app.post("/auth/verify", limit(20, "10 minutes"), async (req, reply) => {
    const t = String((req.body as { t?: string } | undefined)?.t ?? "");
    const r = t ? await accounts.consumeLinkToken("verify", sha256Hex(t)) : null;
    if (!r) return reply.code(400).type("text/html").send(authPage(pageLang(req), "Link ungültig", "Der Link ist ungültig, abgelaufen oder wurde schon benutzt. Fordere in der App einen neuen Code an.", false));
    await accounts.markVerified(r.userId);
    deps.userFolders?.schedule(r.userId);
    const u = await accounts.findUserById(r.userId);
    if (u) notify(mails.welcome(mails.localeOf(u.locale), u.email, u.username));
    await deps.audit?.(`user:${r.userId}`, "account.verified", "link");
    return reply.type("text/html").send(authPage(pageLang(req), "E-Mail bestätigt", "Deine E-Mail-Adresse ist bestätigt. Du kannst zur SmartCode-App zurückkehren – sie meldet dich automatisch an.", true));
  });
  app.post("/auth/email", limit(20, "10 minutes"), async (req, reply) => {
    const t = String((req.body as { t?: string } | undefined)?.t ?? "");
    const r = t ? await accounts.consumeLinkToken("email_change", sha256Hex(t)) : null;
    if (!r?.newEmail) return reply.code(400).type("text/html").send(authPage(pageLang(req), "Link ungültig", "Der Link ist ungültig, abgelaufen oder wurde schon benutzt.", false));
    const before = await accounts.findUserById(r.userId);
    if (!(await accounts.setEmail(r.userId, r.newEmail))) {
      return reply.code(409).type("text/html").send(authPage(pageLang(req), "Adresse vergeben", "Diese E-Mail-Adresse gehört inzwischen zu einem anderen Konto.", false));
    }
    await emailWasChanged(before);
    await deps.audit?.(`user:${r.userId}`, "account.email.changed", "link");
    return reply.type("text/html").send(authPage(pageLang(req), "E-Mail geändert", "Deine neue E-Mail-Adresse ist bestätigt und aktiv.", true));
  });
  app.get("/auth/reset", async (req, reply) => {
    const t = String((req.query as { t?: string }).t ?? "");
    return reply.type("text/html").send(resetForm(pageLang(req), t));
  });
  app.post("/auth/reset", limit(10, "10 minutes"), async (req, reply) => {
    const body = (req.body ?? {}) as { t?: string; password?: string; confirm?: string };
    const t = String(body.t ?? ""), pw = String(body.password ?? "");
    if (pw !== String(body.confirm ?? "")) return reply.code(400).type("text/html").send(resetForm(pageLang(req), t, "Die Passwörter stimmen nicht überein."));
    const problem = passwordProblem(pw);
    if (problem) return reply.code(400).type("text/html").send(resetForm(pageLang(req), t, problem));
    const hash = sha256Hex(t);
    const purpose = (await accounts.peekLinkToken("reset", hash)) ? "reset" as const : "reset_help" as const;
    const open = await accounts.peekLinkToken(purpose, hash);
    const owner = open ? await accounts.findUserById(open.userId) : null;
    // Checked before the link is used up, so another password can be tried right away.
    const personal = owner && passwordProblem(pw, [owner.username, owner.email.split("@")[0]!]);
    if (personal) return reply.code(400).type("text/html").send(resetForm(pageLang(req), t, personal));
    const r = await accounts.consumeLinkToken(purpose, hash);
    if (!r) return reply.code(400).type("text/html").send(authPage(pageLang(req), "Link ungültig", "Der Link ist ungültig, abgelaufen oder wurde schon benutzt. Fordere in der App einen neuen an.", false));
    const done = await completeReset(r.userId, pw, purpose === "reset");
    if ("error" in done) return reply.code(400).type("text/html").send(authPage(pageLang(req), "Nicht möglich", done.error ?? "", false));
    return reply.type("text/html").send(authPage(pageLang(req), "Passwort geändert", "Dein neues Passwort ist aktiv. Alle Geräte wurden abgemeldet – melde dich in der App mit dem neuen Passwort an.", true));
  });

  // --- Own account ---------------------------------------------------------

  app.get("/v1/me", async (req, reply) => {
    const user = await requireUser(req, reply); if (!user) return;
    return { ...profileOf(user), sessionId: user.sessionId, stats: await accounts.stats(user.id),
      recoveryCodesLeft: user.twoFactor ? await accounts.remainingRecoveryCodes(user.id) : null };
  });

  app.patch("/v1/me", async (req, reply) => {
    const user = await requireUser(req, reply); if (!user) return;
    const parsed = profileBody.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: firstIssue(parsed.error) });
    if (parsed.data.username && parsed.data.username !== user.username) {
      if (!(await accounts.setUsername(user.id, parsed.data.username))) return reply.code(409).send({ error: "Dieser Benutzername ist schon vergeben.", field: "username" });
    }
    if (parsed.data.locale) await accounts.setLocale(user.id, parsed.data.locale);
    deps.userFolders?.schedule(user.id);
    const fresh = await accounts.findUserById(user.id);
    return profileOf(fresh!);
  });

  app.put("/v1/me/avatar", { bodyLimit: 1_048_576 }, async (req, reply) => {
    const user = await requireUser(req, reply); if (!user) return;
    const type = String(req.headers["content-type"] ?? "").split(";")[0]!.trim();
    const body = req.body as Buffer;
    const check = Object.hasOwn(AVATAR_TYPES, type) ? AVATAR_TYPES[type] : undefined;
    if (!check || !Buffer.isBuffer(body) || !check(body)) return reply.code(400).send({ error: "Bitte ein PNG- oder JPEG-Bild bis 1 MB." });
    await accounts.setAvatar(user.id, body, type);
    deps.userFolders?.schedule(user.id);
    return profileOf((await accounts.findUserById(user.id))!);
  });

  app.delete("/v1/me/avatar", async (req, reply) => {
    const user = await requireUser(req, reply); if (!user) return;
    await accounts.setAvatar(user.id, null, null);
    deps.userFolders?.schedule(user.id);
    return { ok: true };
  });

  app.get("/v1/me/avatar", async (req, reply) => {
    const user = await requireUser(req, reply); if (!user) return;
    const a = await accounts.getAvatar(user.id);
    if (!a) return reply.code(404).send({ error: "no avatar" });
    return reply.type(a.type).header("cache-control", "private, max-age=300").send(a.image);
  });

  app.post("/v1/me/password", limit(10, "10 minutes"), async (req, reply) => {
    const user = await requireUser(req, reply); if (!user) return;
    const parsed = changePasswordBody.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: "Ungültige Eingabe." });
    const stored = await accounts.findUserById(user.id);
    if (!stored || !(await verifyPassword(parsed.data.currentPassword, stored.passwordHash))) {
      return reply.code(403).send({ error: "Das aktuelle Passwort ist falsch.", field: "currentPassword" });
    }
    const problem = passwordProblem(parsed.data.newPassword, [user.username, user.email.split("@")[0]!]);
    if (problem) return reply.code(400).send({ error: problem, field: "newPassword" });
    await accounts.setPassword(user.id, await hashPassword(parsed.data.newPassword));
    const revoked = await accounts.deleteOtherSessions(user.id, user.sessionId);
    await deps.audit?.(`user:${user.id}`, "password.changed", `revoked ${revoked} sessions`);
    notify(mails.passwordChanged(mails.localeOf(user.locale), user.email, user.username));
    return { ok: true, revokedSessions: revoked };
  });

  // --- Two-factor authentication ---------------------------------------

  app.post("/v1/me/2fa/setup", limit(10, "10 minutes"), async (req, reply) => {
    const user = await requireUser(req, reply); if (!user) return;
    const stored = await accounts.findUserById(user.id);
    const password = String((req.body as { password?: string } | undefined)?.password ?? "");
    if (!stored || !(await verifyPassword(password, stored.passwordHash))) {
      return reply.code(403).send({ error: stored?.passwordHash === "disabled"
        ? "Lege zuerst über „Passwort vergessen“ ein Passwort für dein Konto fest." : "Das Passwort ist falsch.", field: "password" });
    }
    if (user.twoFactor) return reply.code(409).send({ error: "Zwei-Faktor-Authentifizierung ist bereits aktiv." });
    const secret = newTotpSecret();
    await accounts.setTotpPending(user.id, box.seal(secret));
    return { secret, otpauthUrl: otpauthUrl(secret, user.email) };
  });

  app.post("/v1/me/2fa/enable", limit(10, "10 minutes"), async (req, reply) => {
    const user = await requireUser(req, reply); if (!user) return;
    const parsed = codeBody.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: firstIssue(parsed.error) });
    const state = await accounts.totpState(user.id);
    if (!state.pending) return reply.code(400).send({ error: "Bitte starte die Einrichtung neu." });
    const secret = box.open(state.pending);
    const step = verifyTotp(base32Decode(secret), parsed.data.code);
    if (step == null) return reply.code(400).send({ error: "Der Code passt nicht. Prüfe die Uhrzeit deines Geräts und versuche es erneut." });
    const codes = recoveryCodes();
    await accounts.enableTotp(user.id, box.seal(secret), codes.map((c) => sha256Hex(normRecovery(c))));
    await accounts.useTotpStep(user.id, step);
    await deps.audit?.(`user:${user.id}`, "account.2fa.enabled");
    notify(mails.securityNotice(mails.localeOf(user.locale), user.email, user.username,
      { de: "Zwei-Faktor-Authentifizierung aktiviert", en: "Two-factor authentication turned on" },
      { de: "für dein SmartCode-Konto ist jetzt die Zwei-Faktor-Authentifizierung aktiv.", en: "two-factor authentication is now on for your SmartCode account." }));
    return { ok: true, recoveryCodes: codes };
  });

  app.post("/v1/me/2fa/disable", limit(10, "10 minutes"), async (req, reply) => {
    const user = await requireUser(req, reply); if (!user) return;
    const b = (req.body ?? {}) as { password?: string; code?: string; recoveryCode?: string };
    const stored = await accounts.findUserById(user.id);
    if (!stored || !(await verifyPassword(String(b.password ?? ""), stored.passwordHash))) return reply.code(403).send({ error: "Das Passwort ist falsch.", field: "password" });
    if (!(await checkSecondFactor(user.id, b.code ? String(b.code) : undefined, b.recoveryCode ? String(b.recoveryCode) : undefined))) {
      return reply.code(400).send({ error: "Der Code ist falsch.", field: "code" });
    }
    await accounts.disableTotp(user.id);
    await deps.audit?.(`user:${user.id}`, "account.2fa.disabled");
    notify(mails.securityNotice(mails.localeOf(user.locale), user.email, user.username,
      { de: "Zwei-Faktor-Authentifizierung ausgeschaltet", en: "Two-factor authentication turned off" },
      { de: "die Zwei-Faktor-Authentifizierung für dein SmartCode-Konto wurde ausgeschaltet.", en: "two-factor authentication was turned off for your SmartCode account." }));
    return { ok: true };
  });

  app.post("/v1/me/email", limit(5, "1 hour"), async (req, reply) => {
    const user = await requireUser(req, reply); if (!user) return;
    if (!mailer) return reply.code(503).send({ error: "E-Mail-Versand ist auf dem Server noch nicht eingerichtet." });
    const parsed = emailChangeBody.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: firstIssue(parsed.error) });
    const stored = await accounts.findUserById(user.id);
    if (!stored || !(await verifyPassword(parsed.data.password, stored.passwordHash))) return reply.code(403).send({ error: "Das Passwort ist falsch.", field: "password" });
    if (parsed.data.email === user.email) return reply.code(400).send({ error: "Das ist bereits deine E-Mail-Adresse." });
    if (await accounts.findUserByEmail(parsed.data.email)) return reply.code(409).send({ error: "Diese E-Mail-Adresse gehört bereits zu einem Konto.", field: "email" });
    const r = await sendToken(user, "email_change", parsed.data.email, parsed.data.email);
    if (!r.sent) return reply.code(429).send({ error: "Bitte warte kurz, bevor du es erneut versuchst.", retryAfter: r.retryAfter });
    return { ok: true, retryAfter: r.retryAfter };
  });

  app.post("/v1/me/email/confirm", limit(20, "10 minutes"), async (req, reply) => {
    const user = await requireUser(req, reply); if (!user) return;
    const parsed = codeBody.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: firstIssue(parsed.error) });
    const r = await accounts.consumeCode(user.id, "email_change", codeHash(user.id, "email_change", parsed.data.code), MAX_CODE_ATTEMPTS);
    if (!r.ok || !r.newEmail) return reply.code(400).send({ error: r.ok ? "Kein Wechsel angefordert." : r.reason === "expired" ? "Der Code ist abgelaufen." : "Der Code ist falsch." });
    if (!(await accounts.setEmail(user.id, r.newEmail))) return reply.code(409).send({ error: "Diese E-Mail-Adresse gehört inzwischen zu einem anderen Konto." });
    await emailWasChanged(user);
    await deps.audit?.(`user:${user.id}`, "account.email.changed");
    deps.userFolders?.schedule(user.id);
    return profileOf((await accounts.findUserById(user.id))!);
  });

  app.get("/v1/me/sessions", async (req, reply) => {
    const user = await requireUser(req, reply); if (!user) return;
    const list = await accounts.listSessions(user.id);
    return { sessions: list.map((s) => ({ ...s, current: s.id === user.sessionId })) };
  });

  app.delete("/v1/me/sessions/:id", async (req, reply) => {
    const user = await requireUser(req, reply); if (!user) return;
    const id = (req.params as { id: string }).id;
    if (!uuid.safeParse(id).success) return reply.code(400).send({ error: "invalid id" });
    if (!(await accounts.deleteSessionById(user.id, id))) return reply.code(404).send({ error: "not found" });
    await deps.audit?.(`user:${user.id}`, "session.revoked");
    return { ok: true };
  });

  app.post("/v1/me/sessions/revoke-others", async (req, reply) => {
    const user = await requireUser(req, reply); if (!user) return;
    const n = await accounts.deleteOtherSessions(user.id, user.sessionId);
    await deps.audit?.(`user:${user.id}`, "session.revoked.others", String(n));
    return { ok: true, revoked: n };
  });

  app.get("/v1/me/export", limit(5, "1 hour"), async (req, reply) => {
    const user = await requireUser(req, reply); if (!user) return;
    const threads = [], messages = [];
    let cursor = 0;
    for (;;) {
      const page = await accounts.changesSince(user.id, cursor, 500);
      threads.push(...page.threads.filter((t) => !t.deleted));
      messages.push(...page.messages.filter((m) => !m.deleted));
      if (!page.hasMore || page.cursor === cursor) break;
      cursor = page.cursor;
    }
    const docs = [];
    let dcur = 0;
    for (;;) {
      const page = await accounts.docsSince(user.id, dcur, 300, 16 * 1024 * 1024);
      docs.push(...page.docs.filter((d) => !d.deleted));
      if (!page.hasMore || page.cursor === dcur) break;
      dcur = page.cursor;
    }
    await deps.audit?.(`user:${user.id}`, "account.export");
    return reply.header("content-disposition", 'attachment; filename="smartcode-export.json"')
      .send({ exportedAt: new Date().toISOString(), profile: profileOf(user), sessions: await accounts.listSessions(user.id), threads, messages, docs });
  });

  app.delete("/v1/me", limit(5, "1 hour"), async (req, reply) => {
    const user = await requireUser(req, reply); if (!user) return;
    const parsed = deleteBody.safeParse(req.body ?? {});
    const stored = await accounts.findUserById(user.id);
    if (!parsed.success || !stored || !(await verifyPassword(parsed.data.password, stored.passwordHash))) {
      return reply.code(403).send({ error: "Zum Löschen des Kontos bitte dein Passwort eingeben.", field: "password" });
    }
    await accounts.deleteUser(user.id);
    await deps.userFolders?.remove(user.id);
    await deps.audit?.(`user:${user.id}`, "account.deleted");
    notify(mails.accountDeleted(mails.localeOf(user.locale), user.email, user.username));
    return { ok: true };
  });

  // --- Sync (verified accounts only) --------------------------------------

  const verified = async (req: FastifyRequest, reply: FastifyReply) => {
    const user = await requireUser(req, reply); if (!user) return null;
    if (!user.emailVerified) { await reply.code(403).send({ error: "Bitte bestätige zuerst deine E-Mail-Adresse.", reason: "unverified" }); return null; }
    return user;
  };

  app.get("/v1/sync/changes", async (req, reply) => {
    const user = await verified(req, reply); if (!user) return;
    const since = Number((req.query as { since?: string }).since ?? 0);
    const r = await accounts.changesSince(user.id, Number.isFinite(since) && since >= 0 ? since : 0, 500);
    await accounts.touchSync(user.id);
    return { ...r, features: ["activity"] };
  });

  app.post("/v1/sync/docs/push", { bodyLimit: 12 * 1024 * 1024 }, async (req, reply) => {
    const user = await verified(req, reply); if (!user) return;
    const parsed = pushDocsBody.safeParse(req.body);
    if (!parsed.success) {
      return reply.code(400).send({ error: "invalid sync data", issues: parsed.error.issues.slice(0, 5).map((i) => `${i.path.join(".")}: ${i.message}`) });
    }
    const quota = deps.quotaBytes ?? 1024 * 1024 * 1024;
    const r = await accounts.pushDocs(user.id, parsed.data.docs, quota);
    if (!r.ok) {
      return reply.code(413).send({ error: "Dein Cloud-Speicher ist voll. Lösche alte Projekte oder Dateien, damit wieder synchronisiert werden kann.",
        reason: "quota", usedBytes: r.usedBytes, quotaBytes: quota });
    }
    await accounts.touchSync(user.id);
    deps.userFolders?.schedule(user.id);
    return { ok: true, cursor: r.cursor, usedBytes: r.usedBytes, quotaBytes: quota };
  });

  app.get("/v1/sync/docs", async (req, reply) => {
    const user = await verified(req, reply); if (!user) return;
    const since = Number((req.query as { since?: string }).since ?? 0);
    return accounts.docsSince(user.id, Number.isFinite(since) && since >= 0 ? since : 0, 300, 8 * 1024 * 1024);
  });

  app.post("/v1/sync/push", async (req, reply) => {
    const user = await verified(req, reply); if (!user) return;
    const parsed = pushBody.safeParse(req.body);
    if (!parsed.success) {
      return reply.code(400).send({ error: "invalid sync data", issues: parsed.error.issues.slice(0, 5).map((i) => `${i.path.join(".")}: ${i.message}`) });
    }
    const quota = deps.quotaBytes ?? 1024 * 1024 * 1024;
    const cursor = await accounts.pushChanges(user.id, parsed.data.threads, parsed.data.messages, quota);
    if (cursor == null) {
      return reply.code(413).send({ error: "Dein Cloud-Speicher ist voll. Lösche alte Chats, Projekte oder Dateien, damit wieder synchronisiert werden kann.",
        reason: "quota", quotaBytes: quota });
    }
    await accounts.touchSync(user.id);
    deps.userFolders?.schedule(user.id);
    return { ok: true, cursor };
  });

  return { sendToken, notify };
}
