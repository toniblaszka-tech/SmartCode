// Help for people who cannot get into their account any more: the owner creates a one-time link for a new password,
// another e-mail address or switching off a lost second factor – or lifts a login lock.
// Owner only. The person still has to do the step themselves: the owner never sees or sets a password.
import { randomBytes } from "node:crypto";
import type { FastifyInstance, FastifyReply, FastifyRequest } from "fastify";
import { z } from "zod";
import { codeHash, createLinkToken, verifyPassword, type AccountStore, type SessionUser, type TokenPurpose, type User } from "./accounts.js";
import { authPage, changeEmailForm, twoFactorOffForm } from "./authPages.js";
import * as mails from "./emailTemplates.js";
import type { MailMessage } from "./mailer.js";
import { sha256Hex } from "./security.js";
import { pageLang } from "./serverText.js";

export interface AccessHelpDeps {
  accounts: AccountStore;
  publicUrl: string;
  mail: boolean;
  requireAdmin: (req: FastifyRequest, reply: FastifyReply, ownerOnly?: boolean) => Promise<{ user: SessionUser; role: string } | null>;
  sendToken: (user: User, purpose: TokenPurpose, to?: string, newEmail?: string) => Promise<{ sent: boolean; retryAfter: number }>;
  notify: (m: MailMessage) => void;
  audit: (actor: string, action: string, detail?: string) => Promise<void>;
  limit: (max: number, window: string) => object;
}

/** A link that is handed over (chat, phone) lives short and works once. */
export const HELP_MINUTES = 60;
const HELP: Record<"password" | "email" | "twoFactor", { purpose: TokenPurpose; path: string; de: string; en: string }> = {
  password: { purpose: "reset_help", path: "reset", de: "ein neues Passwort", en: "a new password" },
  email: { purpose: "email_help", path: "change-email", de: "eine neue E-Mail-Adresse", en: "a new e-mail address" },
  twoFactor: { purpose: "2fa_help", path: "2fa-off", de: "das Ausschalten der Zwei-Faktor-Anmeldung", en: "switching off two-factor sign-in" },
};

const body = z.object({
  action: z.enum(["password", "email", "twoFactor", "verify"]),
  /** mail: to the address of the account. link: shown to the owner, who hands it over. */
  deliver: z.enum(["mail", "link"]).default("link"),
});
const newAddress = z.string().trim().toLowerCase().email().max(254);

export function registerAccessHelpRoutes(app: FastifyInstance, deps: AccessHelpDeps) {
  const { accounts } = deps;
  const base = deps.publicUrl.replace(/\/$/, "");

  /** Every request here: the owner, for somebody else's existing account. Has answered itself when it returns null. */
  async function target(req: FastifyRequest, reply: FastifyReply) {
    const a = await deps.requireAdmin(req, reply, true); if (!a) return null;
    const userId = (req.params as { userId: string }).userId;
    if (!z.string().uuid().safeParse(userId).success) { await reply.code(400).send({ error: "Ungültige Eingabe." }); return null; }
    const user = await accounts.findUserById(userId);
    if (!user) { await reply.code(404).send({ error: "Konto nicht gefunden." }); return null; }
    if ((await accounts.adminRole(userId)) === "owner") {
      await reply.code(403).send({ error: "Für dein eigenes Konto nutze Einstellungen › Konto." }); return null;
    }
    return { userId, user, audit: (what: string) => deps.audit(`user:${a.user.id}`, `access.help.${what}`, userId) };
  }

  app.post("/v1/admin/accounts/:userId/unlock", deps.limit(30, "1 hour"), async (req, reply) => {
    const t = await target(req, reply); if (!t) return reply;
    await accounts.clearLoginFailures(t.userId);
    await t.audit("unlock");
    return { ok: true };
  });

  app.post("/v1/admin/accounts/:userId/links/revoke", deps.limit(30, "1 hour"), async (req, reply) => {
    const t = await target(req, reply); if (!t) return reply;
    await accounts.revokeTokens(t.userId);
    await t.audit("links.revoked");
    return { ok: true };
  });

  app.post("/v1/admin/accounts/:userId/help", deps.limit(30, "1 hour"), async (req, reply) => {
    const t = await target(req, reply); if (!t) return reply;
    const { userId, user, audit } = t;
    const parsed = body.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: "Ungültige Eingabe." });
    const { action, deliver } = parsed.data;
    if (action === "twoFactor" && !user.twoFactor) return reply.code(409).send({ error: "Dieses Konto hat keine Zwei-Faktor-Anmeldung." });
    if (action === "verify" && user.emailVerified) return reply.code(409).send({ error: "Die E-Mail-Adresse ist schon bestätigt." });

    if (deliver === "mail" || action === "verify") {
      // A new address cannot be asked for in the mailbox that is lost, and only the mailbox can confirm an address.
      if (action === "email" || action === "twoFactor") return reply.code(400).send({ error: "Diesen Link kannst du nur direkt weitergeben." });
      if (!deps.mail) return reply.code(503).send({ error: "E-Mail-Versand ist auf dem Server noch nicht eingerichtet." });
      const r = await deps.sendToken(user, action === "verify" ? "verify" : "reset");
      if (!r.sent) return reply.code(429).send({ error: "Gerade wurde schon eine E-Mail gesendet. Bitte warte kurz.", retryAfter: r.retryAfter });
      await audit(`${action}.mail`);
      return { ok: true, sentTo: user.email };
    }

    const h = HELP[action as keyof typeof HELP];
    const link = createLinkToken();
    const expires = new Date(Date.now() + HELP_MINUTES * 60_000);
    // These links have no 6-digit code: the stored hash belongs to a random value nobody knows.
    await accounts.createEmailToken(userId, h.purpose, link.hash, codeHash(userId, h.purpose, randomBytes(32).toString("hex")), expires);
    await audit(`${action}.link`);
    // The person learns about it, so a link nobody asked for does not stay unnoticed.
    if (user.emailVerified) {
      deps.notify(mails.accessHelp(mails.localeOf(user.locale), user.email, user.username, { de: h.de, en: h.en }, HELP_MINUTES));
    }
    return { ok: true, url: `${base}/auth/${h.path}?t=${link.token}&l=${mails.localeOf(user.locale)}`, expiresAt: expires.toISOString() };
  });

  // --- Pages behind the links (GET only shows the form) ------------------------------------------

  const html = (reply: FastifyReply, code: number, page: string) => reply.code(code).type("text/html").send(page);
  const invalid = (req: FastifyRequest) => authPage(pageLang(req), "Link ungültig", "Der Link ist ungültig, abgelaufen oder wurde schon benutzt. Bitte frage nach einem neuen.", false);
  const token = (v: unknown) => String((v as { t?: string } | undefined)?.t ?? "");
  const userOf = async (purpose: TokenPurpose, t: string) => {
    const p = t ? await accounts.peekLinkToken(purpose, sha256Hex(t)) : null;
    return p ? accounts.findUserById(p.userId) : null;
  };

  app.get("/auth/change-email", async (req, reply) => html(reply, 200, changeEmailForm(pageLang(req), token(req.query))));
  app.post("/auth/change-email", deps.limit(10, "10 minutes"), async (req, reply) => {
    const t = token(req.body), b = (req.body ?? {}) as { email?: string; confirm?: string };
    const user = await userOf("email_help", t);
    if (!user) return html(reply, 400, invalid(req));
    const parsed = newAddress.safeParse(b.email), again = String(b.confirm ?? "").trim().toLowerCase();
    if (!parsed.success) return html(reply, 400, changeEmailForm(pageLang(req), t, "Bitte gib eine gültige E-Mail-Adresse ein."));
    if (parsed.data !== again) return html(reply, 400, changeEmailForm(pageLang(req), t, "Die Adressen stimmen nicht überein."));
    if (parsed.data === user.email) return html(reply, 400, changeEmailForm(pageLang(req), t, "Das ist bereits die Adresse dieses Kontos."));
    if (await accounts.findUserByEmail(parsed.data)) return html(reply, 409, changeEmailForm(pageLang(req), t, "Diese E-Mail-Adresse gehört bereits zu einem Konto."));
    // Only the new mailbox can confirm the change; until then nothing is different.
    let sent = false;
    try { sent = (await deps.sendToken(user, "email_change", parsed.data, parsed.data)).sent; } catch { sent = false; }
    if (!sent) return html(reply, 503, changeEmailForm(pageLang(req), t, "Die E-Mail konnte gerade nicht gesendet werden. Bitte versuche es in einer Minute noch einmal."));
    await accounts.consumeLinkToken("email_help", sha256Hex(t));
    await deps.audit(`user:${user.id}`, "account.email.requested", "help link");
    return html(reply, 200, authPage(pageLang(req), "Fast fertig", `Wir haben eine E-Mail an ${parsed.data} geschickt. Tippe dort auf „Adresse bestätigen“, dann gilt die neue Adresse.`, true));
  });

  app.get("/auth/2fa-off", async (req, reply) => html(reply, 200, twoFactorOffForm(pageLang(req), token(req.query))));
  app.post("/auth/2fa-off", deps.limit(10, "10 minutes"), async (req, reply) => {
    const t = token(req.body);
    const user = await userOf("2fa_help", t);
    if (!user) return html(reply, 400, invalid(req));
    if (await accounts.isLocked(user.id)) return html(reply, 429, twoFactorOffForm(pageLang(req), t, "Zu viele Fehlversuche. Bitte warte ein paar Minuten."));
    // The link replaces the lost device, not the password.
    const stored = await accounts.findUserById(user.id);
    if (!stored || !(await verifyPassword(String((req.body as { password?: string }).password ?? ""), stored.passwordHash))) {
      await accounts.recordLoginFailure(user.id, 10, 15);
      return html(reply, 403, twoFactorOffForm(pageLang(req), t, "Das Passwort ist falsch."));
    }
    if (!(await accounts.consumeLinkToken("2fa_help", sha256Hex(t)))) return html(reply, 400, invalid(req));
    await accounts.disableTotp(user.id);
    await accounts.clearLoginFailures(user.id);
    await deps.audit(`user:${user.id}`, "account.2fa.disabled", "help link");
    deps.notify(mails.securityNotice(mails.localeOf(user.locale), user.email, user.username,
      { de: "Zwei-Faktor-Authentifizierung ausgeschaltet", en: "Two-factor authentication turned off" },
      { de: "die Zwei-Faktor-Authentifizierung für dein SmartCode-Konto wurde über einen Hilfe-Link ausgeschaltet.",
        en: "two-factor authentication was turned off for your SmartCode account with a help link." }));
    return html(reply, 200, authPage(pageLang(req), "Zwei-Faktor-Anmeldung aus", "Du kannst dich jetzt nur mit deinem Passwort anmelden. Schalte sie in der App unter Einstellungen › Konto wieder ein, sobald du dein neues Gerät eingerichtet hast.", true));
  });
}
