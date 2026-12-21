// SmartCode account website: sign in, register, confirm e-mail, reset password, manage the account.
// No chat here – chats live in the SmartCode apps. Tokens: short-lived access token + rotating refresh token.
"use strict";

const EN = {
  welcome: "Welcome back", signinSub: "Sign in with your SmartCode account.", email: "E-mail", password: "Password",
  resetOffer: "Reset password", signin: "Sign in", or: "or", google: "Sign in with Google", googleUp: "Sign up with Google",
  forgot: "Forgot password?", create: "Create account", createTitle: "Create account", createSub: "One account for SmartCode on iPhone and PC.",
  username: "Username", repeat: "Repeat password", terms: "I agree to the privacy notice and terms of use.", haveAccount: "I already have an account",
  verifyTitle: "Confirm your e-mail", verifySub: "Enter the 6-digit code we sent to", verifySub2: ".", confirm: "Confirm", resend: "Send new code",
  verifyHint: "You can also click the link in the e-mail – this page notices it automatically.", otherAccount: "Use a different account",
  resetTitle: "Reset password", forgotSub: "We will send you a code to set a new password.", sendCode: "Send code", back: "Back to sign in",
  resetSub: "If an account exists for this address, an e-mail with a code is on its way.", newPassword: "New password", savePassword: "Save new password",
  newCode: "Request a new code", verification: "Verification", memberSince: "Member since", storage: "Cloud storage", lastSync: "Last sync",
  devices: "Signed-in devices", revokeOthers: "Sign out all other devices", changePassword: "Change password",
  appHint: "Your chats, projects and settings are in the SmartCode app.", export: "Export my data", signout: "Sign out",
  deleteAccount: "Delete account", deleteHint: "Your account and all synced data are deleted from the server. This cannot be undone.",
  deleteForever: "Delete account permanently", twofaTitle: "Verification code",
  twofaSub: "Enter the 6-digit code from your authenticator app.", useRecovery: "Use a recovery code",
};
const DE_MSG = {
  noMatch: "Die Passwörter stimmen nicht überein.", terms: "Bitte stimme den Datenschutzhinweisen und Nutzungsbedingungen zu.",
  offline: "Keine Verbindung zum Server. Bitte versuche es gleich noch einmal.", confirmed: "Bestätigt", notConfirmed: "Nicht bestätigt",
  thisDevice: "Dieses Gerät", signOutDevice: "Abmelden", unknownDevice: "Unbekanntes Gerät", changed: "Passwort geändert. Andere Geräte wurden abgemeldet.",
  resendIn: (s) => `Neuer Code in ${s} s`, googleCancelled: "Die Anmeldung mit Google wurde abgebrochen.",
  googleFailed: "Die Anmeldung hat nicht geklappt. Bitte versuche es noch einmal.",
  accountExists: "Es gibt schon ein Konto mit dieser E-Mail-Adresse. Melde dich wie gewohnt an und verknüpfe den Anbieter in der App unter Einstellungen › Verknüpfungen.",
  googleClosed: "Die Registrierung ist derzeit geschlossen.", never: "—", weak: ["Zu kurz", "Schwach", "Okay", "Gut", "Stark"],
};
const EN_MSG = {
  noMatch: "The passwords do not match.", terms: "Please agree to the privacy notice and terms of use.",
  offline: "No connection to the server. Please try again.", confirmed: "Confirmed", notConfirmed: "Not confirmed",
  thisDevice: "This device", signOutDevice: "Sign out", unknownDevice: "Unknown device", changed: "Password changed. Other devices were signed out.",
  resendIn: (s) => `New code in ${s} s`, googleCancelled: "Google sign-in was cancelled.",
  googleFailed: "Sign-in did not work. Please try again.",
  accountExists: "An account with this e-mail already exists. Sign in as usual and connect the provider in the app under Settings › Connected accounts.", googleClosed: "Registration is currently closed.", never: "—",
  weak: ["Too short", "Weak", "Okay", "Good", "Strong"],
};
const isEN = !navigator.language.toLowerCase().startsWith("de");
const M = isEN ? EN_MSG : DE_MSG;

const $ = (s, root = document) => root.querySelector(s);
const $$ = (s, root = document) => [...root.querySelectorAll(s)];
const store = {
  get: (k) => { try { return localStorage.getItem(k); } catch { return null; } },
  set: (k, v) => { try { localStorage.setItem(k, v); } catch { /* private mode */ } },
  del: (k) => { try { localStorage.removeItem(k); } catch { /* ignore */ } },
};
const state = { status: null, profile: null, resetEmail: "", cooldown: 0, challenge: null };

/** A sign-in answer is either a session or – with two-factor authentication – a challenge. */
async function afterSignIn(r) {
  if (r.twoFactorRequired) { state.challenge = r.challenge; show("twofa"); return; }
  saveSession(r);
  await loadAccount();
}

// ---------------------------------------------------------------- API

let refreshing = null;
async function refreshSession() {
  const rt = store.get("sc.refresh");
  if (!rt) return false;
  refreshing ??= (async () => {
    const res = await fetch("/v1/auth/refresh", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ refreshToken: rt }) });
    if (res.status === 409) return true;
    if (!res.ok) return false;
    saveSession(await res.json());
    return true;
  })().catch(() => true).finally(() => setTimeout(() => { refreshing = null; }, 0));
  return refreshing;
}

async function api(path, { method = "GET", body, raw, retried } = {}) {
  const token = store.get("sc.token");
  const headers = {};
  if (token) headers.authorization = `Bearer ${token}`;
  let payload;
  if (raw) { payload = raw; headers["content-type"] = raw.type; }
  else if (body !== undefined) { payload = JSON.stringify(body); headers["content-type"] = "application/json"; }
  let res;
  try { res = await fetch(path, { method, headers, body: payload }); }
  catch { throw Object.assign(new Error(M.offline), { offline: true }); }
  if (res.status === 401 && token && !retried && !path.startsWith("/v1/auth/")) {
    if (await refreshSession()) return api(path, { method, body, raw, retried: true });
    clearSession();
    show("signin");
  }
  const type = res.headers.get("content-type") || "";
  const data = type.includes("json") ? await res.json().catch(() => ({})) : await res.blob();
  if (!res.ok) throw Object.assign(new Error(data.error || `HTTP ${res.status}`), { status: res.status, data });
  return data;
}

function saveSession(r) {
  store.set("sc.token", r.token);
  if (r.refreshToken) store.set("sc.refresh", r.refreshToken);
  if (r.user) state.profile = r.user;
}
function clearSession() { ["sc.token", "sc.refresh"].forEach(store.del); state.profile = null; }

// ---------------------------------------------------------------- UI helpers

function show(view) {
  $$("section[data-view]").forEach((s) => { s.hidden = s.dataset.view !== view; });
  $$(".error, .ok").forEach((e) => { e.hidden = true; });
  const p = state.status?.providers ?? {};
  $$(".google-wrap").forEach((g) => { g.hidden = !(p.google || p.github || p.discord); });
  $$("a.google").forEach((a) => { a.hidden = !p.google; });
  $$("a.github").forEach((a) => { a.hidden = !p.github; });
  $$("a.discord").forEach((a) => { a.hidden = !p.discord; });
  const first = $(`section[data-view="${view}"] input:not([type=hidden]):not([type=checkbox])`);
  if (first && !first.value) setTimeout(() => first.focus(), 50);
}

function fail(form, err) {
  const e = $(".error", form) || $(".error", form.closest("section"));
  e.textContent = err.message || String(err);
  e.hidden = false;
  if (form.id === "signin-form") $(".reset-offer").hidden = !(err.data && err.data.canReset);
}

function busy(form, on) { $$("button, input", form).forEach((b) => { b.disabled = on; }); }

async function submit(form, work) {
  busy(form, true);
  $$(".error", form.closest("section")).forEach((e) => { e.hidden = true; });
  try { await work(); } catch (err) { fail(form, err); } finally { busy(form, false); }
}

function strength(pw) {
  if (pw.length < 10) return 0;
  const classes = [/[a-z]/, /[A-Z]/, /\d/, /[^A-Za-z0-9]/].filter((r) => r.test(pw)).length;
  if (/^(.)\1+$/.test(pw) || /^\d+$/.test(pw) || (classes < 2 && pw.length < 16)) return 1;
  let s = 2;
  if (pw.length >= 14) s++;
  if (classes >= 3 || pw.length >= 20) s++;
  return Math.min(s, 4);
}

function initials(name) {
  const parts = (name || "").split(/[\s._\-@]+/).filter(Boolean).slice(0, 2);
  return (parts.map((p) => p[0].toUpperCase()).join("") || "S");
}

// ---------------------------------------------------------------- Account view

async function loadAccount() {
  const me = await api("/v1/me");
  state.profile = me;
  if (!me.emailVerified) { $("#verify-email").textContent = me.email; show("verify"); pollVerified(); return; }
  $("#acc-username").textContent = me.username;
  $("#acc-email").textContent = me.email;
  $("#avatar-initials").textContent = initials(me.username);
  $("#acc-verified").textContent = me.emailVerified ? `✓ ${M.confirmed}` : M.notConfirmed;
  const locale = isEN ? "en-GB" : "de-DE";
  $("#acc-since").textContent = new Date(me.createdAt).toLocaleDateString(locale, { dateStyle: "long" });
  const bytes = me.stats?.storageBytes ?? 0;
  $("#acc-storage").textContent = bytes < 1024 * 1024 ? `${(bytes / 1024).toFixed(1)} KB` : `${(bytes / 1048576).toFixed(1)} MB`;
  $("#acc-sync").textContent = me.stats?.lastSyncAt ? new Date(me.stats.lastSyncAt).toLocaleString(locale) : M.never;
  if (me.avatarUpdatedAt) {
    try {
      const blob = await api("/v1/me/avatar");
      $("#avatar-img").src = URL.createObjectURL(blob);
      $("#avatar-img").hidden = false;
    } catch { $("#avatar-img").hidden = true; }
  } else { $("#avatar-img").hidden = true; }
  await loadSessions();
  show("account");
}

async function loadSessions() {
  const { sessions } = await api("/v1/me/sessions");
  const list = $("#sessions");
  list.replaceChildren();
  for (const s of sessions) {
    const li = document.createElement("li");
    const name = document.createElement("span");
    name.textContent = s.label || M.unknownDevice;
    const meta = document.createElement("small");
    meta.textContent = s.current ? M.thisDevice : new Date(s.lastUsedAt).toLocaleString(isEN ? "en-GB" : "de-DE");
    li.append(name, meta);
    if (!s.current) {
      const b = document.createElement("button");
      b.className = "link danger";
      b.textContent = M.signOutDevice;
      b.onclick = async () => { await api(`/v1/me/sessions/${s.id}`, { method: "DELETE" }); loadSessions(); };
      li.append(b);
    }
    list.append(li);
  }
  $("#revoke-others").hidden = !sessions.some((s) => !s.current);
}

let polling = null;
function pollVerified() {
  clearInterval(polling);
  polling = setInterval(async () => {
    if ($('section[data-view="verify"]').hidden) { clearInterval(polling); return; }
    try { const me = await api("/v1/me"); if (me.emailVerified) { clearInterval(polling); loadAccount(); } } catch { /* offline */ }
  }, 5000);
}

// ---------------------------------------------------------------- Wiring

function wire() {
  if (isEN) {
    document.documentElement.lang = "en";
    $$("[data-t]").forEach((el) => { if (EN[el.dataset.t]) el.textContent = EN[el.dataset.t]; });
    $("#pw-current").placeholder = "Current password"; $("#pw-new").placeholder = "New password"; $("#del-password").placeholder = "Password";
  }
  $$("[data-go]").forEach((b) => b.addEventListener("click", () => show(b.dataset.go)));
  $$("[data-eye]").forEach((b) => b.addEventListener("click", () => {
    const input = $(`#${b.dataset.eye}`);
    input.type = input.type === "password" ? "text" : "password";
  }));
  $$('[data-action="signout"]').forEach((b) => b.addEventListener("click", async () => {
    await api("/v1/auth/logout", { method: "POST", body: {} }).catch(() => {});
    clearSession();
    show("signin");
  }));
  $('[data-action="export"]').addEventListener("click", async () => {
    const blob = await api("/v1/me/export");
    const a = document.createElement("a");
    a.href = URL.createObjectURL(blob instanceof Blob ? blob : new Blob([JSON.stringify(blob, null, 2)], { type: "application/json" }));
    a.download = "smartcode-export.json";
    a.click();
  });

  $("#re-password").addEventListener("input", (e) => {
    const s = strength(e.target.value);
    $("#meter").hidden = !e.target.value;
    $("#meter").dataset.score = String(s);
    $("#meter span").textContent = M.weak[s];
  });

  $("#signin-form").addEventListener("submit", (e) => {
    e.preventDefault();
    const form = e.target;
    submit(form, async () => {
      const r = await api("/v1/auth/login", { method: "POST", body: { email: $("#si-email").value, password: $("#si-password").value, deviceName: "Web" } });
      $("#si-password").value = "";
      await afterSignIn(r);
    });
  });

  $("#register-form").addEventListener("submit", (e) => {
    e.preventDefault();
    const form = e.target;
    submit(form, async () => {
      if ($("#re-password").value !== $("#re-confirm").value) throw new Error(M.noMatch);
      if (!$("#re-terms").checked) throw new Error(M.terms);
      const r = await api("/v1/auth/register", { method: "POST", body: {
        username: $("#re-username").value.trim(), email: $("#re-email").value.trim(), password: $("#re-password").value,
        acceptTerms: true, locale: isEN ? "en" : "de", deviceName: "Web" } });
      saveSession(r);
      $("#re-password").value = ""; $("#re-confirm").value = "";
      await loadAccount();
    });
  });

  $("#verify-form").addEventListener("submit", (e) => {
    e.preventDefault();
    submit(e.target, async () => {
      await api("/v1/auth/verify", { method: "POST", body: { code: $("#ve-code").value.trim() } });
      await loadAccount();
    });
  });
  $("#ve-code").addEventListener("input", (e) => {
    e.target.value = e.target.value.replace(/\D/g, "").slice(0, 6);
    if (e.target.value.length === 6) $("#verify-form").requestSubmit();
  });
  $("#resend").addEventListener("click", async () => {
    const btn = $("#resend");
    try {
      const r = await api("/v1/auth/verify/resend", { method: "POST", body: {} });
      startCooldown(r.retryAfter ?? 60);
    } catch (err) {
      if (err.data?.retryAfter) startCooldown(err.data.retryAfter);
      fail($("#verify-form"), err);
    }
    function startCooldown(s) {
      state.cooldown = s;
      btn.disabled = true;
      const t = setInterval(() => {
        state.cooldown -= 1;
        btn.textContent = state.cooldown > 0 ? M.resendIn(state.cooldown) : (isEN ? EN.resend : "Neuen Code senden");
        if (state.cooldown <= 0) { clearInterval(t); btn.disabled = false; }
      }, 1000);
    }
  });

  $("#forgot-form").addEventListener("submit", (e) => {
    e.preventDefault();
    submit(e.target, async () => {
      state.resetEmail = $("#fo-email").value.trim();
      await api("/v1/auth/password/forgot", { method: "POST", body: { email: state.resetEmail, locale: isEN ? "en" : "de" } });
      show("reset");
    });
  });

  $("#reset-form").addEventListener("submit", (e) => {
    e.preventDefault();
    submit(e.target, async () => {
      if ($("#rs-password").value !== $("#rs-confirm").value) throw new Error(M.noMatch);
      await api("/v1/auth/password/reset", { method: "POST", body: { email: state.resetEmail, code: $("#rs-code").value.trim(), password: $("#rs-password").value } });
      const r = await api("/v1/auth/login", { method: "POST", body: { email: state.resetEmail, password: $("#rs-password").value, deviceName: "Web" } });
      $("#rs-password").value = ""; $("#rs-confirm").value = "";
      await afterSignIn(r);
    });
  });

  $("#twofa-form").addEventListener("submit", (e) => {
    e.preventDefault();
    submit(e.target, async () => {
      const recovery = !$("#tf-recovery").hidden;
      const r = await api("/v1/auth/2fa", { method: "POST", body: recovery
        ? { challenge: state.challenge, recoveryCode: $("#tf-recovery").value }
        : { challenge: state.challenge, code: $("#tf-code").value.trim() } });
      if (r.error && r.reason === "expired") { show("signin"); return; }
      saveSession(r);
      $("#tf-code").value = ""; $("#tf-recovery").value = "";
      await loadAccount();
    });
  });
  $("#tf-code").addEventListener("input", (e) => {
    e.target.value = e.target.value.replace(/\D/g, "").slice(0, 6);
    if (e.target.value.length === 6) $("#twofa-form").requestSubmit();
  });
  $("#tf-toggle").addEventListener("click", () => {
    const show2 = $("#tf-recovery").hidden;
    $("#tf-recovery").hidden = !show2; $("#tf-code").hidden = show2;
  });

  $("#password-form").addEventListener("submit", (e) => {
    e.preventDefault();
    const form = e.target;
    submit(form, async () => {
      await api("/v1/me/password", { method: "POST", body: { currentPassword: $("#pw-current").value, newPassword: $("#pw-new").value } });
      $("#pw-current").value = ""; $("#pw-new").value = "";
      const ok = $(".ok", form); ok.textContent = M.changed; ok.hidden = false;
      loadSessions();
    });
  });

  $("#revoke-others").addEventListener("click", async () => { await api("/v1/me/sessions/revoke-others", { method: "POST", body: {} }); loadSessions(); });

  $("#avatar-file").addEventListener("change", async (e) => {
    const file = e.target.files?.[0];
    if (!file) return;
    try { await api("/v1/me/avatar", { method: "PUT", raw: await squareJpeg(file) }); await loadAccount(); }
    catch (err) { alertBox(err.message); }
  });

  $("#delete-form").addEventListener("submit", (e) => {
    e.preventDefault();
    submit(e.target, async () => {
      await api("/v1/me", { method: "DELETE", body: { password: $("#del-password").value } });
      clearSession();
      show("signin");
    });
  });
}

function alertBox(text) {
  const e = $('section[data-view="account"] .error') || document.createElement("p");
  e.textContent = text;
  e.hidden = false;
}

/** Profile pictures are cropped to a 512 px square JPEG in the browser (always below the 1 MB limit). */
async function squareJpeg(file) {
  const bitmap = await createImageBitmap(file);
  const side = Math.min(bitmap.width, bitmap.height);
  const canvas = document.createElement("canvas");
  canvas.width = canvas.height = 512;
  canvas.getContext("2d").drawImage(bitmap, (bitmap.width - side) / 2, (bitmap.height - side) / 2, side, side, 0, 0, 512, 512);
  return await new Promise((resolve) => canvas.toBlob(resolve, "image/jpeg", 0.85));
}

async function start() {
  wire();
  try { state.status = await api("/v1/auth/status"); } catch { state.status = null; }
  // Return from Google: one-time code in the fragment (never in the server logs).
  const hash = new URLSearchParams(location.hash.slice(1));
  if (hash.has("code") || hash.has("error")) {
    history.replaceState(null, "", "/");
    if (hash.has("code")) {
      try {
        const provider = ["google", "github", "discord"].includes(hash.get("provider")) ? hash.get("provider") : "google";
        const r = await api(`/v1/auth/${provider}/exchange`, { method: "POST", body: { code: hash.get("code"), deviceName: "Web" } });
        if (r.twoFactorRequired) { await afterSignIn(r); return; }
        saveSession(r);
      } catch (err) { show("signin"); fail($("#signin-form"), err); return; }
    } else {
      show("signin");
      const err = hash.get("error");
      fail($("#signin-form"), new Error(err === "cancelled" ? M.googleCancelled : err === "registration_closed" ? M.googleClosed
        : err === "account_exists" ? M.accountExists : M.googleFailed));
      return;
    }
  }
  if (store.get("sc.token") || store.get("sc.refresh")) {
    try { await loadAccount(); return; } catch (err) { if (!err.offline) clearSession(); }
  }
  show(state.status?.registration === "open" && location.pathname === "/register" ? "register" : "signin");
}

document.addEventListener("DOMContentLoaded", start);
