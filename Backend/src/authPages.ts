// Small server-rendered pages for the links in SmartCode e-mails (verify, change e-mail, reset).
// No scripts; the token travels in a POST body so link scanners cannot use it up.
import { escapeHtml } from "./emailTemplates.js";

const css = `body{margin:0;background:#f6f6f7;font:16px/1.55 -apple-system,Segoe UI,Roboto,Helvetica,Arial,sans-serif;color:#1d1d1f}
@media(prefers-color-scheme:dark){body{background:#000;color:#f5f5f7}.card{background:#1c1c1e!important}input{background:#2c2c2e!important;color:#f5f5f7!important;border-color:#3a3a3c!important}}
.card{max-width:420px;margin:12vh auto 0;background:#fff;border-radius:22px;padding:34px 30px}
.brand{font-weight:700;font-size:19px;margin-bottom:22px}h1{font-size:22px;margin:0 0 10px}
p{margin:0 0 18px;color:#6e6e73}label{display:block;font-size:14px;margin:14px 0 6px}
input{width:100%;box-sizing:border-box;font-size:17px;padding:13px 14px;border:1px solid #d2d2d7;border-radius:12px}
button{width:100%;margin-top:22px;font-size:17px;font-weight:600;padding:14px;border:0;border-radius:12px;background:#111;color:#fff}
.err{color:#d70015;font-size:14px;margin-top:12px}.ok{font-size:40px;margin-bottom:6px}`;

function page(title: string, body: string) {
  return `<!doctype html><html lang="de"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="robots" content="noindex"><title>${escapeHtml(title)} – SmartCode</title><style>${css}</style></head>
<body><main class="card"><div class="brand">SmartCode</div>${body}</main></body></html>`;
}

export function authPage(title: string, text: string, success: boolean) {
  return page(title, `${success ? '<div class="ok">✓</div>' : ""}<h1>${escapeHtml(title)}</h1><p>${escapeHtml(text)}</p>`);
}

export function verifyForm(kind: "verify" | "email", token: string) {
  const title = kind === "verify" ? "E-Mail-Adresse bestätigen" : "Neue E-Mail-Adresse bestätigen";
  return page(title, `<h1>${title}</h1><p>Tippe auf den Button, um die Bestätigung abzuschließen.</p>
<form method="post" action="/auth/${kind}"><input type="hidden" name="t" value="${escapeHtml(token)}"><button type="submit">Bestätigen</button></form>`);
}

const failure = (error?: string) => (error ? `<div class="err">${escapeHtml(error)}</div>` : "");

/** Help link of the owner: the person enters their new address themselves. */
export function changeEmailForm(token: string, error?: string) {
  return page("Neue E-Mail-Adresse", `<h1>Neue E-Mail-Adresse</h1><p>Wir schicken dir an die neue Adresse eine E-Mail zur Bestätigung. Erst danach wird sie geändert.</p>
<form method="post" action="/auth/change-email"><input type="hidden" name="t" value="${escapeHtml(token)}">
<label for="em">Neue E-Mail-Adresse</label><input id="em" name="email" type="email" autocomplete="email" maxlength="254" required>
<label for="em2">Adresse wiederholen</label><input id="em2" name="confirm" type="email" autocomplete="off" maxlength="254" required>
${failure(error)}<button type="submit">Weiter</button></form>`);
}

/** Help link of the owner: replaces the lost second device, not the password. */
export function twoFactorOffForm(token: string, error?: string) {
  return page("Zwei-Faktor-Anmeldung", `<h1>Zwei-Faktor-Anmeldung ausschalten</h1><p>Bestätige mit deinem SmartCode-Passwort. Danach brauchst du bei der Anmeldung keinen Code mehr.</p>
<form method="post" action="/auth/2fa-off"><input type="hidden" name="t" value="${escapeHtml(token)}">
<label for="pw">Passwort</label><input id="pw" name="password" type="password" autocomplete="current-password" maxlength="200" required>
${failure(error)}<button type="submit">Ausschalten</button></form>`);
}

export function resetForm(token: string, error?: string) {
  return page("Neues Passwort", `<h1>Neues Passwort festlegen</h1><p>Mindestens 10 Zeichen, nicht leicht zu erraten.</p>
<form method="post" action="/auth/reset"><input type="hidden" name="t" value="${escapeHtml(token)}">
<label for="pw">Neues Passwort</label><input id="pw" name="password" type="password" autocomplete="new-password" minlength="10" maxlength="200" required>
<label for="pw2">Passwort wiederholen</label><input id="pw2" name="confirm" type="password" autocomplete="new-password" minlength="10" maxlength="200" required>
${error ? `<div class="err">${escapeHtml(error)}</div>` : ""}<button type="submit">Passwort speichern</button></form>`);
}
