// Small server-rendered pages for the links in SmartCode e-mails (verify, change e-mail, reset).
// No scripts; the token travels in a POST body so link scanners cannot use it up.
import { escapeHtml } from "./emailTemplates.js";
import { serverText, type Lang } from "./serverText.js";

const css = `body{margin:0;background:#f6f6f7;font:16px/1.55 -apple-system,Segoe UI,Roboto,Helvetica,Arial,sans-serif;color:#1d1d1f}
@media(prefers-color-scheme:dark){body{background:#000;color:#f5f5f7}.card{background:#1c1c1e!important}input{background:#2c2c2e!important;color:#f5f5f7!important;border-color:#3a3a3c!important}}
.card{max-width:420px;margin:12vh auto 0;background:#fff;border-radius:22px;padding:34px 30px}
.brand{font-weight:700;font-size:19px;margin-bottom:22px}h1{font-size:22px;margin:0 0 10px}
p{margin:0 0 18px;color:#6e6e73}label{display:block;font-size:14px;margin:14px 0 6px}
input{width:100%;box-sizing:border-box;font-size:17px;padding:13px 14px;border:1px solid #d2d2d7;border-radius:12px}
button{width:100%;margin-top:22px;font-size:17px;font-weight:600;padding:14px;border:0;border-radius:12px;background:#111;color:#fff}
.err{color:#d70015;font-size:14px;margin-top:12px}.ok{font-size:40px;margin-bottom:6px}`;

/** `title` and every text come in German and are shown in the language of the page. */
function page(lang: Lang, title: string, body: string) {
  return `<!doctype html><html lang="${lang}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="robots" content="noindex"><title>${escapeHtml(title)} – SmartCode</title><style>${css}</style></head>
<body><main class="card"><div class="brand">SmartCode</div>${body}</main></body></html>`;
}

const h = (lang: Lang, text: string) => escapeHtml(serverText(lang, text));
const hidden = (lang: Lang, token: string) => `<input type="hidden" name="t" value="${escapeHtml(token)}"><input type="hidden" name="l" value="${lang}">`;
const failure = (lang: Lang, error?: string) => (error ? `<div class="err">${h(lang, error)}</div>` : "");

export function authPage(lang: Lang, title: string, text: string, success: boolean) {
  return page(lang, serverText(lang, title), `${success ? '<div class="ok">✓</div>' : ""}<h1>${h(lang, title)}</h1><p>${h(lang, text)}</p>`);
}

export function verifyForm(lang: Lang, kind: "verify" | "email", token: string) {
  const title = kind === "verify" ? "E-Mail-Adresse bestätigen" : "Neue E-Mail-Adresse bestätigen";
  return page(lang, serverText(lang, title), `<h1>${h(lang, title)}</h1><p>${h(lang, "Tippe auf den Button, um die Bestätigung abzuschließen.")}</p>
<form method="post" action="/auth/${kind}">${hidden(lang, token)}<button type="submit">${h(lang, "Bestätigen")}</button></form>`);
}

/** Help link of the owner: the person enters their new address themselves. */
export function changeEmailForm(lang: Lang, token: string, error?: string) {
  return page(lang, serverText(lang, "Neue E-Mail-Adresse"), `<h1>${h(lang, "Neue E-Mail-Adresse")}</h1><p>${h(lang, "Wir schicken dir an die neue Adresse eine E-Mail zur Bestätigung. Erst danach wird sie geändert.")}</p>
<form method="post" action="/auth/change-email">${hidden(lang, token)}
<label for="em">${h(lang, "Neue E-Mail-Adresse")}</label><input id="em" name="email" type="email" autocomplete="email" maxlength="254" required>
<label for="em2">${h(lang, "Adresse wiederholen")}</label><input id="em2" name="confirm" type="email" autocomplete="off" maxlength="254" required>
${failure(lang, error)}<button type="submit">${h(lang, "Weiter")}</button></form>`);
}

/** Help link of the owner: replaces the lost second device, not the password. */
export function twoFactorOffForm(lang: Lang, token: string, error?: string) {
  return page(lang, serverText(lang, "Zwei-Faktor-Anmeldung"), `<h1>${h(lang, "Zwei-Faktor-Anmeldung ausschalten")}</h1><p>${h(lang, "Bestätige mit deinem SmartCode-Passwort. Danach brauchst du bei der Anmeldung keinen Code mehr.")}</p>
<form method="post" action="/auth/2fa-off">${hidden(lang, token)}
<label for="pw">${h(lang, "Passwort")}</label><input id="pw" name="password" type="password" autocomplete="current-password" maxlength="200" required>
${failure(lang, error)}<button type="submit">${h(lang, "Ausschalten")}</button></form>`);
}

export function resetForm(lang: Lang, token: string, error?: string) {
  return page(lang, serverText(lang, "Neues Passwort"), `<h1>${h(lang, "Neues Passwort festlegen")}</h1><p>${h(lang, "Mindestens 10 Zeichen, nicht leicht zu erraten.")}</p>
<form method="post" action="/auth/reset">${hidden(lang, token)}
<label for="pw">${h(lang, "Neues Passwort")}</label><input id="pw" name="password" type="password" autocomplete="new-password" minlength="10" maxlength="200" required>
<label for="pw2">${h(lang, "Passwort wiederholen")}</label><input id="pw2" name="confirm" type="password" autocomplete="new-password" minlength="10" maxlength="200" required>
${failure(lang, error)}<button type="submit">${h(lang, "Passwort speichern")}</button></form>`);
}
