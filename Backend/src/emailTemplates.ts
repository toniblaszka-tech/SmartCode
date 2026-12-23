// SmartCode e-mail templates (German and English). Plain HTML with inline styles – works in every
// mail client – plus a text version. User-provided values are always HTML-escaped.
import type { MailMessage } from "./mailer.js";

export type Locale = "de" | "en";
export const localeOf = (l?: string | null): Locale => (l?.toLowerCase().startsWith("en") ? "en" : "de");

export const escapeHtml = (s: string) =>
  s.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]!);

interface Layout { title: string; intro: string; code?: string; button?: { label: string; url: string }; after?: string; footer: string }

function render(l: Layout): { html: string; text: string } {
  const code = l.code
    ? `<div style="font:600 32px/1.2 -apple-system,Segoe UI,Roboto,sans-serif;letter-spacing:8px;text-align:center;background:#f4f4f5;border-radius:14px;padding:18px 0;margin:24px 0;color:#111">${escapeHtml(l.code)}</div>`
    : "";
  const button = l.button
    ? `<p style="text-align:center;margin:28px 0"><a href="${escapeHtml(l.button.url)}" style="background:#111;color:#fff;text-decoration:none;font-weight:600;padding:14px 26px;border-radius:12px;display:inline-block">${escapeHtml(l.button.label)}</a></p>`
    : "";
  const html = `<!doctype html><html><body style="margin:0;background:#f6f6f7;padding:32px 12px">
<div style="max-width:520px;margin:0 auto;background:#fff;border-radius:20px;padding:36px 32px;font:16px/1.55 -apple-system,Segoe UI,Roboto,Helvetica,Arial,sans-serif;color:#1d1d1f">
<div style="font-weight:700;font-size:20px;letter-spacing:-0.3px;margin-bottom:24px">SmartCode</div>
<h1 style="font-size:22px;margin:0 0 12px;letter-spacing:-0.3px">${escapeHtml(l.title)}</h1>
<p style="margin:0">${l.intro}</p>${code}${button}
${l.after ? `<p style="margin:0;color:#6e6e73;font-size:14px">${l.after}</p>` : ""}
</div>
<p style="max-width:520px;margin:16px auto 0;text-align:center;color:#8e8e93;font:12px/1.5 -apple-system,Segoe UI,Roboto,sans-serif">${l.footer}</p>
</body></html>`;
  const strip = (s: string) => s.replace(/<[^<>]*>/g, "").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&amp;/g, "&");
  const text = [`SmartCode – ${l.title}`, "", strip(l.intro), l.code ? `\n${l.code}\n` : "", l.button ? `${l.button.label}: ${l.button.url}` : "",
    l.after ? `\n${strip(l.after)}` : "", "", strip(l.footer)].join("\n").replace(/\n{3,}/g, "\n\n");
  return { html, text };
}

const footer = (loc: Locale) => loc === "de"
  ? "Diese E-Mail wurde automatisch von SmartCode gesendet. Antworten werden nicht gelesen."
  : "This e-mail was sent automatically by SmartCode. Replies are not read.";

function mail(kind: string, to: string, subject: string, l: Layout): MailMessage {
  return { kind, to, subject, ...render(l) };
}

export function verifyEmail(loc: Locale, to: string, name: string, code: string, url: string, minutes: number): MailMessage {
  const n = escapeHtml(name);
  return loc === "de"
    ? mail("verify", to, `${code} ist dein SmartCode-Bestätigungscode`, {
        title: "Bestätige deine E-Mail-Adresse", intro: `Hallo ${n}, willkommen bei SmartCode! Gib diesen Code in der App ein:`, code,
        button: { label: "E-Mail-Adresse bestätigen", url },
        after: `Der Code und der Link sind ${minutes} Minuten gültig. Wenn du kein Konto erstellt hast, ignoriere diese E-Mail.`, footer: footer(loc) })
    : mail("verify", to, `${code} is your SmartCode verification code`, {
        title: "Confirm your e-mail address", intro: `Hi ${n}, welcome to SmartCode! Enter this code in the app:`, code,
        button: { label: "Confirm e-mail address", url },
        after: `The code and link are valid for ${minutes} minutes. If you did not create an account, ignore this e-mail.`, footer: footer(loc) });
}

export function emailChange(loc: Locale, to: string, name: string, code: string, url: string, minutes: number): MailMessage {
  const n = escapeHtml(name);
  return loc === "de"
    ? mail("email-change", to, `${code} – neue E-Mail-Adresse bestätigen`, {
        title: "Neue E-Mail-Adresse bestätigen", intro: `Hallo ${n}, bestätige diese Adresse für dein SmartCode-Konto:`, code,
        button: { label: "Adresse bestätigen", url }, after: `Gültig für ${minutes} Minuten.`, footer: footer(loc) })
    : mail("email-change", to, `${code} – confirm your new e-mail address`, {
        title: "Confirm your new e-mail address", intro: `Hi ${n}, confirm this address for your SmartCode account:`, code,
        button: { label: "Confirm address", url }, after: `Valid for ${minutes} minutes.`, footer: footer(loc) });
}

export function resetPassword(loc: Locale, to: string, name: string, code: string, url: string, minutes: number): MailMessage {
  const n = escapeHtml(name);
  return loc === "de"
    ? mail("reset", to, "SmartCode-Passwort zurücksetzen", {
        title: "Passwort zurücksetzen", intro: `Hallo ${n}, jemand (hoffentlich du) möchte das Passwort deines SmartCode-Kontos zurücksetzen. Dein Code:`, code,
        button: { label: "Neues Passwort festlegen", url },
        after: `Gültig für ${minutes} Minuten und nur einmal verwendbar. Wenn du das nicht warst, ignoriere diese E-Mail – dein Passwort bleibt unverändert.`, footer: footer(loc) })
    : mail("reset", to, "Reset your SmartCode password", {
        title: "Reset your password", intro: `Hi ${n}, someone (hopefully you) asked to reset the password of your SmartCode account. Your code:`, code,
        button: { label: "Set a new password", url },
        after: `Valid for ${minutes} minutes and usable once. If this was not you, ignore this e-mail – your password stays the same.`, footer: footer(loc) });
}

export function passwordChanged(loc: Locale, to: string, name: string): MailMessage {
  const n = escapeHtml(name);
  return loc === "de"
    ? mail("password-changed", to, "Dein SmartCode-Passwort wurde geändert", {
        title: "Passwort geändert", intro: `Hallo ${n}, das Passwort deines SmartCode-Kontos wurde gerade geändert. Andere Geräte wurden abgemeldet.`,
        after: "Warst du das nicht? Setze dein Passwort sofort über „Passwort vergessen“ in der App zurück.", footer: footer(loc) })
    : mail("password-changed", to, "Your SmartCode password was changed", {
        title: "Password changed", intro: `Hi ${n}, the password of your SmartCode account was just changed. Other devices were signed out.`,
        after: "Not you? Reset your password right away with “Forgot password” in the app.", footer: footer(loc) });
}

export function welcome(loc: Locale, to: string, name: string): MailMessage {
  const n = escapeHtml(name);
  return loc === "de"
    ? mail("welcome", to, "Willkommen bei SmartCode", {
        title: `Willkommen, ${n}!`, intro: "Deine E-Mail-Adresse ist bestätigt. Deine Chats, Projekte und Einstellungen werden ab jetzt mit deinem Konto synchronisiert.",
        footer: footer(loc) })
    : mail("welcome", to, "Welcome to SmartCode", {
        title: `Welcome, ${n}!`, intro: "Your e-mail address is confirmed. Your chats, projects and settings now sync with your account.", footer: footer(loc) });
}

export function newDevice(loc: Locale, to: string, name: string, device: string, when: Date): MailMessage {
  const n = escapeHtml(name), d = escapeHtml(device || (loc === "de" ? "Unbekanntes Gerät" : "Unknown device"));
  const t = when.toLocaleString(loc === "de" ? "de-DE" : "en-GB", { timeZone: "Europe/Berlin" });
  return loc === "de"
    ? mail("new-device", to, "Neue Anmeldung bei SmartCode", {
        title: "Neue Anmeldung", intro: `Hallo ${n}, dein Konto wurde am ${escapeHtml(t)} auf <b>${d}</b> angemeldet.`,
        after: "Warst du das nicht? Ändere dein Passwort und melde unter Einstellungen › Konto › Geräte alle anderen Geräte ab.", footer: footer(loc) })
    : mail("new-device", to, "New sign-in to SmartCode", {
        title: "New sign-in", intro: `Hi ${n}, your account was signed in on <b>${d}</b> at ${escapeHtml(t)}.`,
        after: "Not you? Change your password and sign out all other devices in Settings › Account › Devices.", footer: footer(loc) });
}

export function accountDeleted(loc: Locale, to: string, name: string): MailMessage {
  const n = escapeHtml(name);
  return loc === "de"
    ? mail("account-deleted", to, "Dein SmartCode-Konto wurde gelöscht", {
        title: "Konto gelöscht", intro: `Hallo ${n}, dein SmartCode-Konto und alle synchronisierten Daten wurden vom Server gelöscht. Daten auf deinen Geräten bleiben dort erhalten.`,
        footer: footer(loc) })
    : mail("account-deleted", to, "Your SmartCode account was deleted", {
        title: "Account deleted", intro: `Hi ${n}, your SmartCode account and all synced data were deleted from the server. Data on your devices stays there.`,
        footer: footer(loc) });
}

/** The owner created a help link for this account and hands it over personally. */
export function accessHelp(loc: Locale, to: string, name: string, what: { de: string; en: string }, minutes: number): MailMessage {
  const n = escapeHtml(name);
  return loc === "de"
    ? mail("access-help", to, "Hilfe-Link für dein SmartCode-Konto", { title: "Hilfe-Link erstellt",
        intro: `Hallo ${n}, das SmartCode-Team hat gerade einen Link für ${escapeHtml(what.de)} erstellt. Du bekommst ihn persönlich. Er gilt ${minutes} Minuten und nur einmal.`,
        after: "Hast du nicht um Hilfe gebeten? Dann melde dich bitte beim SmartCode-Team. Solange niemand den Link benutzt, ändert sich nichts.", footer: footer(loc) })
    : mail("access-help", to, "Help link for your SmartCode account", { title: "Help link created",
        intro: `Hi ${n}, the SmartCode team just created a link for ${escapeHtml(what.en)}. You will receive it personally. It works once and for ${minutes} minutes.`,
        after: "Did you not ask for help? Then please contact the SmartCode team. Nothing changes as long as nobody uses the link.", footer: footer(loc) });
}

/** To the old address: from now on the account belongs to another mailbox. */
export function emailChanged(loc: Locale, to: string, name: string): MailMessage {
  const n = escapeHtml(name);
  return loc === "de"
    ? mail("email-changed", to, "Deine SmartCode-E-Mail-Adresse wurde geändert", { title: "E-Mail-Adresse geändert",
        intro: `Hallo ${n}, dein SmartCode-Konto nutzt ab jetzt eine andere E-Mail-Adresse. Diese Adresse hier ist nicht mehr damit verbunden.`,
        after: "Warst du das nicht? Dann melde dich bitte sofort beim SmartCode-Team.", footer: footer(loc) })
    : mail("email-changed", to, "Your SmartCode e-mail address was changed", { title: "E-mail address changed",
        intro: `Hi ${n}, your SmartCode account now uses another e-mail address. This address is no longer connected to it.`,
        after: "Was this not you? Then please contact the SmartCode team right away.", footer: footer(loc) });
}

/** Generic security notice (2FA switched on/off, …). */
export function securityNotice(loc: Locale, to: string, name: string, title: { de: string; en: string }, text: { de: string; en: string }): MailMessage {
  const n = escapeHtml(name);
  return loc === "de"
    ? mail("security", to, `SmartCode: ${title.de}`, { title: title.de, intro: `Hallo ${n}, ${escapeHtml(text.de)}`,
        after: "Warst du das nicht? Ändere sofort dein Passwort und melde unter Einstellungen › Konto › Geräte alle anderen Geräte ab.", footer: footer(loc) })
    : mail("security", to, `SmartCode: ${title.en}`, { title: title.en, intro: `Hi ${n}, ${escapeHtml(text.en)}`,
        after: "Not you? Change your password right away and sign out all other devices in Settings › Account › Devices.", footer: footer(loc) });
}
