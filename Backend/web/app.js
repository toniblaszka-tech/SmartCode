// SmartCode Web — chats synced with the iPhone app via the SmartCode server.
// Provider API keys stay in this browser (localStorage) and are sent only to OpenAI/Anthropic.

const $ = (s) => document.querySelector(s);
const LANG = (navigator.language || "de").toLowerCase().startsWith("de") ? "de" : "en";
const T = {
  de: {
    signInSub: "Melde dich an, um deine Chats zu sehen.", signIn: "Anmelden", createAccount: "Konto erstellen",
    haveAccount: "Ich habe schon ein Konto", register: "Registrieren", registerSub: "Erstelle dein SmartCode-Konto.",
    email: "E-Mail", password: "Passwort (min. 10 Zeichen)", username: "Benutzername", terms: "Ich stimme den Datenschutzhinweisen und Nutzungsbedingungen zu.", newChat: "Neuer Chat", search: "Chats durchsuchen",
    message: "Nachricht an SmartCode", settings: "Einstellungen", done: "Fertig", account: "Konto", signOut: "Abmelden",
    apiKeys: "API-Schlüssel (nur auf diesem PC gespeichert)", saveKeys: "Schlüssel speichern & Modelle laden",
    rename: "Umbenennen", pin: "Anheften", unpin: "Loslösen", archive: "Archivieren", unarchive: "Aus Archiv holen",
    export: "Exportieren", delete: "Löschen", pinned: "Angeheftet", today: "Heute", yesterday: "Gestern",
    week: "Letzte sieben Tage", older: "Älter", archived: "Archiviert", morning: "Guten Morgen", day: "Guten Tag",
    evening: "Guten Abend", noModels: "Kein Modell – API-Schlüssel in den Einstellungen hinzufügen",
    emptyHint: "Deine Chats vom iPhone erscheinen hier automatisch.", synced: "synchronisiert", syncing: "synchronisiere…",
    offline: "offline", copy: "Kopieren", copied: "Kopiert", regenerate: "Neu generieren", newTitle: "Neuer Chat",
    confirmDelete: "Chat wirklich löschen? Das gilt auch auf dem iPhone.", renamePrompt: "Neuer Titel",
    keysSaved: "Gespeichert. %n Modelle verfügbar.", keysNone: "Keine Schlüssel gespeichert.", stopped: "Gestoppt",
    you: "Du",
  },
  en: {
    signInSub: "Sign in to see your chats.", signIn: "Sign in", createAccount: "Create account",
    haveAccount: "I already have an account", register: "Create account", registerSub: "Create your SmartCode account.",
    email: "E-mail", password: "Password (min. 10 characters)", username: "Username", terms: "I agree to the privacy notice and terms of use.", newChat: "New chat", search: "Search chats",
    message: "Message SmartCode", settings: "Settings", done: "Done", account: "Account", signOut: "Sign out",
    apiKeys: "API keys (stored on this PC only)", saveKeys: "Save keys & load models",
    rename: "Rename", pin: "Pin", unpin: "Unpin", archive: "Archive", unarchive: "Unarchive",
    export: "Export", delete: "Delete", pinned: "Pinned", today: "Today", yesterday: "Yesterday",
    week: "Previous 7 days", older: "Older", archived: "Archived", morning: "Good morning", day: "Good afternoon",
    evening: "Good evening", noModels: "No model – add an API key in settings",
    emptyHint: "Your chats from the iPhone appear here automatically.", synced: "synced", syncing: "syncing…",
    offline: "offline", copy: "Copy", copied: "Copied", regenerate: "Regenerate", newTitle: "New chat",
    confirmDelete: "Delete this chat? It is also deleted on your iPhone.", renamePrompt: "New title",
    keysSaved: "Saved. %n models available.", keysNone: "No keys saved.", stopped: "Stopped", you: "You",
  },
}[LANG];

function applyI18n() {
  document.documentElement.lang = LANG;
  document.querySelectorAll("[data-i18n]").forEach((el) => { const k = el.dataset.i18n; if (T[k]) el.textContent = T[k]; });
  document.querySelectorAll("[data-i18n-ph]").forEach((el) => { const k = el.dataset.i18nPh; if (T[k]) el.placeholder = T[k]; });
}

// ---------------------------------------------------------------- storage
const ls = {
  get(k, d = null) { try { const v = localStorage.getItem(k); return v === null ? d : JSON.parse(v); } catch { return d; } },
  set(k, v) { try { localStorage.setItem(k, JSON.stringify(v)); } catch { /* quota: cache is optional */ } },
  del(k) { try { localStorage.removeItem(k); } catch {} },
};

const state = {
  token: ls.get("sc.token"),
  email: ls.get("sc.email", ""),
  cursor: ls.get("sc.cursor", 0),
  threads: new Map(Object.entries(ls.get("sc.threads", {}))),
  messages: new Map(Object.entries(ls.get("sc.messages", {}))),
  dirtyThreads: new Set(ls.get("sc.dirtyThreads", [])),
  dirtyMessages: new Set(ls.get("sc.dirtyMessages", [])),
  current: null,
  abort: null,
  models: [],
  keys: ls.get("sc.keys", { openai: "", anthropic: "" }),
  model: ls.get("sc.model", ""),
  registerMode: false,
};

function saveCache() {
  ls.set("sc.cursor", state.cursor);
  ls.set("sc.threads", Object.fromEntries(state.threads));
  ls.set("sc.messages", Object.fromEntries(state.messages));
  ls.set("sc.dirtyThreads", [...state.dirtyThreads]);
  ls.set("sc.dirtyMessages", [...state.dirtyMessages]);
}

// ---------------------------------------------------------------- API
async function api(path, opts = {}) {
  const res = await fetch(path, {
    ...opts,
    headers: { "content-type": "application/json", ...(state.token ? { authorization: `Bearer ${state.token}` } : {}), ...(opts.headers || {}) },
  });
  const body = await res.json().catch(() => ({}));
  if (res.status === 401 && state.token && !opts._retried && (await refreshSession())) return api(path, { ...opts, _retried: true });
  if (res.status === 401 && state.token) { signOut(); throw new Error("unauthorized"); }
  if (!res.ok) throw new Error(body.error || `HTTP ${res.status}`);
  return body;
}

// Access tokens are short-lived; the refresh token renews them (rotated on every use).
let refreshing = null;
async function refreshSession() {
  const rt = ls.get("sc.refresh");
  if (!rt) return false;
  refreshing ??= (async () => {
    const res = await fetch("/v1/auth/refresh", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ refreshToken: rt }) });
    if (!res.ok) return false;
    const r = await res.json();
    state.token = r.token; ls.set("sc.token", r.token); ls.set("sc.refresh", r.refreshToken);
    return true;
  })().catch(() => false).finally(() => { setTimeout(() => { refreshing = null; }, 0); });
  return refreshing;
}

// ---------------------------------------------------------------- auth
async function showAuth() {
  $("#app").hidden = true;
  $("#auth").hidden = false;
  try {
    const { registration } = await api("/v1/auth/status");
    $("#auth-toggle").hidden = registration !== "open";
  } catch { $("#auth-toggle").hidden = true; }
  renderAuthMode();
}

function renderAuthMode() {
  $("#auth-submit").textContent = state.registerMode ? T.register : T.signIn;
  $("#auth-sub").textContent = state.registerMode ? T.registerSub : T.signInSub;
  $("#auth-toggle").textContent = state.registerMode ? T.haveAccount : T.createAccount;
  $("#password").autocomplete = state.registerMode ? "new-password" : "current-password";
  $("#username").hidden = !state.registerMode; $("#username").required = state.registerMode;
  $("#terms-row").hidden = !state.registerMode; $("#terms").required = state.registerMode;
}

$("#auth-toggle").onclick = () => { state.registerMode = !state.registerMode; renderAuthMode(); };

$("#auth-form").onsubmit = async (e) => {
  e.preventDefault();
  $("#auth-error").hidden = true;
  $("#auth-submit").disabled = true;
  try {
    const body = JSON.stringify(state.registerMode
      ? { username: $("#username").value, email: $("#email").value, password: $("#password").value, acceptTerms: $("#terms").checked, deviceName: "Web" }
      : { email: $("#email").value, password: $("#password").value, deviceName: "Web" });
    const r = await api(state.registerMode ? "/v1/auth/register" : "/v1/auth/login", { method: "POST", body });
    state.token = r.token; state.email = r.user.email;
    ls.set("sc.token", r.token); ls.set("sc.email", r.user.email); if (r.refreshToken) ls.set("sc.refresh", r.refreshToken);
    $("#password").value = "";
    startApp();
  } catch (err) {
    $("#auth-error").textContent = err.message;
    $("#auth-error").hidden = false;
  } finally { $("#auth-submit").disabled = false; }
};

function signOut() {
  api("/v1/auth/logout", { method: "POST" }).catch(() => {});
  ["sc.token", "sc.refresh", "sc.email", "sc.cursor", "sc.threads", "sc.messages", "sc.dirtyThreads", "sc.dirtyMessages"].forEach(ls.del);
  Object.assign(state, { token: null, email: "", cursor: 0, current: null });
  state.threads.clear(); state.messages.clear(); state.dirtyThreads.clear(); state.dirtyMessages.clear();
  $("#settings").close?.();
  showAuth();
}
$("#logout").onclick = signOut;

// ---------------------------------------------------------------- sync
let syncing = false, pushTimer = null;

function setSyncState(text) { $("#sync-state").textContent = text; }

async function pull() {
  let more = true;
  while (more) {
    const r = await api(`/v1/sync/changes?since=${state.cursor}`);
    for (const t of r.threads) {
      const local = state.threads.get(t.id);
      if (t.deleted) { removeThreadLocal(t.id); continue; }
      if (local && state.dirtyThreads.has(t.id) && local.updatedAt > t.updatedAt) continue;
      state.threads.set(t.id, t);
    }
    for (const m of r.messages) {
      const local = state.messages.get(m.id);
      if (m.deleted) { state.messages.delete(m.id); continue; }
      if (local && state.dirtyMessages.has(m.id) && local.updatedAt > m.updatedAt) continue;
      state.messages.set(m.id, m);
    }
    state.cursor = r.cursor;
    more = r.hasMore;
  }
}

async function push() {
  if (!state.dirtyThreads.size && !state.dirtyMessages.size) return;
  const threads = [...state.dirtyThreads].map((id) => state.threads.get(id) || tombstones.get(id)).filter(Boolean);
  const messages = [...state.dirtyMessages].map((id) => state.messages.get(id)).filter((m) => m && !m.pending);
  // Threads first so their messages are accepted in the same request.
  await api("/v1/sync/push", { method: "POST", body: JSON.stringify({ threads: threads.slice(0, 500), messages: messages.slice(0, 2000) }) });
  threads.forEach((t) => { state.dirtyThreads.delete(t.id); tombstones.delete(t.id); });
  messages.forEach((m) => state.dirtyMessages.delete(m.id));
}

async function sync() {
  if (syncing || !state.token) return;
  syncing = true;
  setSyncState(T.syncing);
  try {
    await push();
    await pull();
    saveCache();
    renderThreads();
    if (!state.abort) renderMessages();
    setSyncState(T.synced);
  } catch (e) {
    setSyncState(navigator.onLine ? e.message : T.offline);
  } finally { syncing = false; }
}

function schedulePush() {
  saveCache();
  clearTimeout(pushTimer);
  pushTimer = setTimeout(sync, 700);
}

const tombstones = new Map();
function removeThreadLocal(id) {
  state.threads.delete(id);
  for (const [mid, m] of state.messages) if (m.threadId === id) state.messages.delete(mid);
  if (state.current === id) state.current = null;
}

// ---------------------------------------------------------------- models / providers
async function loadModels() {
  const models = [];
  const errors = [];
  if (state.keys.openai) {
    try {
      const r = await fetch("https://api.openai.com/v1/models", { headers: { authorization: `Bearer ${state.keys.openai}` } });
      const j = await r.json();
      if (!r.ok) throw new Error(j.error?.message || r.status);
      j.data.map((m) => m.id)
        .filter((id) => /^(gpt|o\d|chatgpt)/.test(id) && !/(audio|realtime|tts|transcribe|image|search|embedding|moderation)/.test(id))
        .sort().reverse().forEach((id) => models.push({ id: `openai:${id}`, name: id, provider: "openai" }));
    } catch (e) { errors.push(`OpenAI: ${e.message}`); }
  }
  if (state.keys.anthropic) {
    try {
      const r = await fetch("https://api.anthropic.com/v1/models?limit=100", { headers: anthropicHeaders() });
      const j = await r.json();
      if (!r.ok) throw new Error(j.error?.message || r.status);
      j.data.forEach((m) => models.push({ id: `anthropic:${m.id}`, name: m.display_name || m.id, provider: "anthropic" }));
    } catch (e) { errors.push(`Anthropic: ${e.message}`); }
  }
  state.models = models;
  renderModelSelect();
  return { count: models.length, errors };
}

function anthropicHeaders() {
  return { "x-api-key": state.keys.anthropic, "anthropic-version": "2023-06-01",
           "anthropic-dangerous-direct-browser-access": "true", "content-type": "application/json" };
}

function renderModelSelect() {
  const sel = $("#model");
  sel.innerHTML = "";
  if (!state.models.length) {
    sel.append(new Option(T.noModels, ""));
    sel.disabled = true;
  } else {
    sel.disabled = false;
    for (const m of state.models) sel.append(new Option(m.name, m.id));
    sel.value = state.models.some((m) => m.id === state.model) ? state.model : state.models[0].id;
    state.model = sel.value;
  }
  updateSendButton();
}
$("#model").onchange = (e) => { state.model = e.target.value; ls.set("sc.model", state.model); };

async function* sseLines(response, signal) {
  const reader = response.body.getReader();
  const decoder = new TextDecoder();
  let buffer = "";
  while (true) {
    if (signal.aborted) { reader.cancel(); return; }
    const { value, done } = await reader.read();
    if (done) break;
    buffer += decoder.decode(value, { stream: true });
    let i;
    while ((i = buffer.indexOf("\n")) >= 0) {
      const line = buffer.slice(0, i).replace(/\r$/, "");
      buffer = buffer.slice(i + 1);
      if (line.startsWith("data:")) yield line.slice(5).trim();
    }
  }
}

async function streamCompletion(history, onDelta, signal) {
  const [provider, ...rest] = state.model.split(":");
  const model = rest.join(":");
  const system = "You are SmartCode, a helpful assistant. Answer in the user's language. Use Markdown.";
  if (provider === "openai") {
    const res = await fetch("https://api.openai.com/v1/responses", {
      method: "POST", signal,
      headers: { authorization: `Bearer ${state.keys.openai}`, "content-type": "application/json" },
      body: JSON.stringify({ model, instructions: system, stream: true, store: false, max_output_tokens: 8000,
        input: history.map((m) => ({ role: m.role, content: m.text })) }),
    });
    if (!res.ok) throw new Error((await res.json().catch(() => ({}))).error?.message || `OpenAI ${res.status}`);
    for await (const data of sseLines(res, signal)) {
      const j = safeJSON(data); if (!j) continue;
      if (j.type === "response.output_text.delta") onDelta(j.delta);
      if (j.type === "response.failed" || j.type === "error") throw new Error(j.response?.error?.message || j.message || "OpenAI error");
    }
    return { modelName: model, provider: "openai" };
  }
  const res = await fetch("https://api.anthropic.com/v1/messages", {
    method: "POST", signal, headers: anthropicHeaders(),
    body: JSON.stringify({ model, system, max_tokens: 8000, stream: true,
      messages: mergeRoles(history.map((m) => ({ role: m.role, content: m.text }))) }),
  });
  if (!res.ok) throw new Error((await res.json().catch(() => ({}))).error?.message || `Anthropic ${res.status}`);
  for await (const data of sseLines(res, signal)) {
    const j = safeJSON(data); if (!j) continue;
    if (j.type === "content_block_delta" && j.delta?.type === "text_delta") onDelta(j.delta.text);
    if (j.type === "error") throw new Error(j.error?.message || "Anthropic error");
  }
  return { modelName: state.models.find((m) => m.id === state.model)?.name || model, provider: "anthropic" };
}

function mergeRoles(list) {
  const out = [];
  for (const m of list) {
    if (out.length && out[out.length - 1].role === m.role) out[out.length - 1].content += "\n\n" + m.content;
    else out.push({ ...m });
  }
  while (out.length && out[0].role !== "user") out.shift();
  return out;
}

const safeJSON = (s) => { try { return JSON.parse(s); } catch { return null; } };

// ---------------------------------------------------------------- chat actions
const nowISO = () => new Date().toISOString();

function threadMessages(id) {
  return [...state.messages.values()].filter((m) => m.threadId === id && !m.deleted).sort((a, b) => a.createdAt.localeCompare(b.createdAt));
}

function touchThread(t) {
  t.updatedAt = nowISO();
  state.dirtyThreads.add(t.id);
}

async function send(text) {
  if (!state.model) { showError(T.noModels); return; }
  let thread = state.current && state.threads.get(state.current);
  if (!thread) {
    const t = nowISO();
    thread = { id: crypto.randomUUID(), title: autoTitle(text), pinned: false, archived: false, selection: "auto", createdAt: t, updatedAt: t, deleted: false };
    state.threads.set(thread.id, thread);
    state.current = thread.id;
  }
  const userMsg = { id: crypto.randomUUID(), threadId: thread.id, role: "user", text, modelName: null, provider: null, createdAt: nowISO(), updatedAt: nowISO(), deleted: false };
  state.messages.set(userMsg.id, userMsg);
  state.dirtyMessages.add(userMsg.id);
  touchThread(thread);
  renderThreads();
  renderMessages();
  await generate(thread);
}

async function generate(thread) {
  const history = threadMessages(thread.id).filter((m) => m.text);
  const reply = { id: crypto.randomUUID(), threadId: thread.id, role: "assistant", text: "", modelName: null, provider: null,
                  createdAt: nowISO(), updatedAt: nowISO(), deleted: false, pending: true };
  state.messages.set(reply.id, reply);
  renderMessages();
  state.abort = new AbortController();
  updateSendButton();
  let frame = 0;
  try {
    const info = await streamCompletion(history, (delta) => {
      reply.text += delta;
      if (!frame) frame = requestAnimationFrame(() => { frame = 0; updateStreaming(reply); });
    }, state.abort.signal);
    reply.modelName = info.modelName;
    reply.provider = info.provider;
  } catch (e) {
    if (e.name !== "AbortError") showError(e.message);
    if (!reply.text) { state.messages.delete(reply.id); }
  } finally {
    cancelAnimationFrame(frame);
    if (state.messages.has(reply.id)) {
      delete reply.pending;
      reply.updatedAt = nowISO();
      state.dirtyMessages.add(reply.id);
    }
    touchThread(thread);
    state.abort = null;
    updateSendButton();
    renderMessages();
    renderThreads();
    schedulePush();
  }
}

function autoTitle(text) {
  const line = text.split("\n")[0].trim();
  return line.length > 42 ? line.slice(0, 40) + "…" : line || T.newTitle;
}

function showError(msg) {
  const el = $("#chat-error");
  el.textContent = msg;
  el.hidden = false;
  clearTimeout(showError.t);
  showError.t = setTimeout(() => { el.hidden = true; }, 8000);
}

// ---------------------------------------------------------------- rendering
function md(text) {
  const html = window.marked ? window.marked.parse(text, { breaks: true, gfm: true }) : escapeHTML(text);
  return window.DOMPurify ? window.DOMPurify.sanitize(html) : escapeHTML(text);
}
const escapeHTML = (s) => s.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));

function decorateCode(root) {
  root.querySelectorAll("pre").forEach((pre) => {
    if (pre.querySelector(".copy-code")) return;
    const b = document.createElement("button");
    b.className = "copy-code"; b.textContent = T.copy;
    b.onclick = async () => { await navigator.clipboard.writeText(pre.innerText.replace(new RegExp(T.copy + "$|" + T.copied + "$"), "")); b.textContent = T.copied; setTimeout(() => (b.textContent = T.copy), 1500); };
    pre.append(b);
  });
}

function renderMessages() {
  const box = $("#messages");
  const list = state.current ? threadMessages(state.current) : [];
  $("#empty").hidden = list.length > 0;
  box.innerHTML = "";
  list.forEach((m, i) => box.append(messageEl(m, i === list.length - 1)));
  box.scrollTop = box.scrollHeight;
}

function messageEl(m, isLast) {
  const el = document.createElement("div");
  el.className = `msg ${m.role}${isLast ? " last" : ""}`;
  el.dataset.id = m.id;
  if (m.role === "user") {
    const b = document.createElement("div");
    b.className = "bubble"; b.textContent = m.text;
    el.append(b);
    return el;
  }
  const c = document.createElement("div");
  c.className = "content";
  if (m.pending && !m.text) c.innerHTML = '<span class="typing"><i></i><i></i><i></i></span>';
  else { c.innerHTML = md(m.text); decorateCode(c); }
  el.append(c);
  if (!m.pending) {
    const meta = document.createElement("div");
    meta.className = "meta";
    const copy = document.createElement("button");
    copy.textContent = T.copy;
    copy.onclick = async () => { await navigator.clipboard.writeText(m.text); copy.textContent = T.copied; setTimeout(() => (copy.textContent = T.copy), 1500); };
    meta.append(copy);
    if (isLast) {
      const regen = document.createElement("button");
      regen.textContent = T.regenerate;
      regen.onclick = () => regenerate(m);
      meta.append(regen);
    }
    if (m.modelName) { const s = document.createElement("span"); s.textContent = m.modelName; meta.append(s); }
    el.append(meta);
  }
  return el;
}

function updateStreaming(reply) {
  const el = document.querySelector(`.msg[data-id="${reply.id}"] .content`);
  if (!el) return;
  const box = $("#messages");
  const nearBottom = box.scrollHeight - box.scrollTop - box.clientHeight < 120;
  el.innerHTML = md(reply.text);
  if (nearBottom) box.scrollTop = box.scrollHeight;
}

async function regenerate(m) {
  if (state.abort) return;
  const thread = state.threads.get(m.threadId);
  m.deleted = true; m.text = ""; m.updatedAt = nowISO();
  state.dirtyMessages.add(m.id);
  await generate(thread);
}

function dateGroup(iso) {
  const d = new Date(iso), now = new Date();
  const start = new Date(now.getFullYear(), now.getMonth(), now.getDate());
  if (d >= start) return T.today;
  if (d >= new Date(start - 86_400_000)) return T.yesterday;
  if (d >= new Date(start - 7 * 86_400_000)) return T.week;
  return T.older;
}

function renderThreads() {
  const list = $("#thread-list");
  const q = $("#search").value.trim().toLowerCase();
  let threads = [...state.threads.values()].filter((t) => !t.deleted);
  if (q) {
    threads = threads.filter((t) => t.title.toLowerCase().includes(q) ||
      threadMessages(t.id).some((m) => m.text.toLowerCase().includes(q)));
  }
  threads.sort((a, b) => b.updatedAt.localeCompare(a.updatedAt));
  const groups = new Map();
  const add = (name, t) => { if (!groups.has(name)) groups.set(name, []); groups.get(name).push(t); };
  threads.filter((t) => t.pinned && !t.archived).forEach((t) => add(T.pinned, t));
  threads.filter((t) => !t.pinned && !t.archived).forEach((t) => add(dateGroup(t.updatedAt), t));
  threads.filter((t) => t.archived).forEach((t) => add(T.archived, t));
  list.innerHTML = "";
  for (const [name, items] of groups) {
    const h = document.createElement("div");
    h.className = "group-title"; h.textContent = name;
    list.append(h);
    for (const t of items) list.append(threadEl(t));
  }
}

function threadEl(t) {
  const el = document.createElement("div");
  el.className = "thread" + (t.id === state.current ? " active" : "");
  const name = document.createElement("span");
  name.className = "name"; name.textContent = t.title || T.newTitle;
  const more = document.createElement("button");
  more.className = "more"; more.textContent = "⋯"; more.setAttribute("aria-label", "Menu");
  el.append(name, more);
  el.onclick = (e) => {
    if (e.target === more) return;
    state.current = t.id;
    renderThreads(); renderMessages();
    document.querySelector(".app").classList.remove("sidebar-open");
  };
  more.onclick = (e) => { e.stopPropagation(); openMenu(el, t); };
  return el;
}

function openMenu(anchor, t) {
  document.querySelectorAll(".menu").forEach((m) => m.remove());
  const menu = $("#thread-menu").content.firstElementChild.cloneNode(true);
  menu.querySelectorAll("[data-i18n]").forEach((b) => (b.textContent = T[b.dataset.i18n]));
  menu.querySelector('[data-act="pin"]').textContent = t.pinned ? T.unpin : T.pin;
  menu.querySelector('[data-act="archive"]').textContent = t.archived ? T.unarchive : T.archive;
  menu.onclick = (e) => {
    const act = e.target.dataset.act;
    if (!act) return;
    e.stopPropagation();
    menu.remove();
    if (act === "rename") { const v = prompt(T.renamePrompt, t.title); if (v !== null) { t.title = v.trim(); touchThread(t); } }
    if (act === "pin") { t.pinned = !t.pinned; touchThread(t); }
    if (act === "archive") { t.archived = !t.archived; touchThread(t); }
    if (act === "export") exportThread(t);
    if (act === "delete" && confirm(T.confirmDelete)) {
      const tomb = { ...t, deleted: true, updatedAt: nowISO() };
      tombstones.set(t.id, tomb);
      state.dirtyThreads.add(t.id);
      removeThreadLocal(t.id);
      renderMessages();
    }
    renderThreads();
    schedulePush();
  };
  anchor.append(menu);
  setTimeout(() => document.addEventListener("click", () => menu.remove(), { once: true }));
}

function exportThread(t) {
  const lines = [`# ${t.title}`, ""];
  for (const m of threadMessages(t.id)) lines.push(`**${m.role === "user" ? T.you : m.modelName || "SmartCode"}**`, "", m.text, "");
  const a = document.createElement("a");
  a.href = URL.createObjectURL(new Blob([lines.join("\n")], { type: "text/markdown" }));
  a.download = `${(t.title || "Chat").replace(/[^\p{L}\p{N} _-]/gu, "")}.md`;
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 2000);
}

function renderGreeting() {
  const h = new Date().getHours();
  $("#greeting").textContent = h >= 5 && h < 12 ? T.morning : h < 18 && h >= 12 ? T.day : T.evening;
  $("#empty-hint").textContent = T.emptyHint;
}

// ---------------------------------------------------------------- composer
const input = $("#input");
function updateSendButton() {
  const btn = $("#send");
  const generating = Boolean(state.abort);
  const canSend = input.value.trim().length > 0;
  btn.classList.toggle("active", generating || canSend);
  btn.classList.toggle("generating", generating);
  btn.disabled = !(generating || canSend);
  btn.setAttribute("aria-label", generating ? T.stopped : "Send");
}
input.addEventListener("input", () => {
  input.style.height = "auto";
  input.style.height = Math.min(input.scrollHeight, 220) + "px";
  updateSendButton();
});
input.addEventListener("keydown", (e) => {
  if (e.key === "Enter" && !e.shiftKey && !e.isComposing) { e.preventDefault(); $("#composer").requestSubmit(); }
});
$("#composer").onsubmit = (e) => {
  e.preventDefault();
  if (state.abort) { state.abort.abort(); return; }
  const text = input.value.trim();
  if (!text) return;
  input.value = ""; input.style.height = "auto";
  $("#chat-error").hidden = true;
  send(text);
};

function newChat() {
  state.current = null;
  renderThreads(); renderMessages();
  document.querySelector(".app").classList.remove("sidebar-open");
  input.focus();
}
$("#new-chat").onclick = newChat;
$("#new-chat-top").onclick = newChat;
$("#search").oninput = renderThreads;
$("#toggle-sidebar").onclick = () => {
  const app = document.querySelector(".app");
  if (window.innerWidth <= 800) app.classList.toggle("sidebar-open");
  else app.classList.toggle("sidebar-collapsed");
};
$("#scrim").onclick = () => document.querySelector(".app").classList.remove("sidebar-open");

// ---------------------------------------------------------------- settings
$("#open-settings").onclick = () => {
  $("#settings-email").textContent = state.email;
  $("#key-openai").value = state.keys.openai || "";
  $("#key-anthropic").value = state.keys.anthropic || "";
  $("#keys-state").textContent = state.models.length ? T.keysSaved.replace("%n", state.models.length) : "";
  $("#settings").showModal();
};
$("#save-keys").onclick = async () => {
  state.keys = { openai: $("#key-openai").value.trim(), anthropic: $("#key-anthropic").value.trim() };
  ls.set("sc.keys", state.keys);
  if (!state.keys.openai && !state.keys.anthropic) { state.models = []; renderModelSelect(); $("#keys-state").textContent = T.keysNone; return; }
  $("#keys-state").textContent = "…";
  const { count, errors } = await loadModels();
  $("#keys-state").textContent = T.keysSaved.replace("%n", count) + (errors.length ? " " + errors.join(" · ") : "");
};

// ---------------------------------------------------------------- start
function startApp() {
  $("#auth").hidden = true;
  $("#app").hidden = false;
  $("#profile-email").textContent = state.email;
  $("#avatar").textContent = (state.email[0] || "S").toUpperCase();
  renderGreeting();
  renderThreads();
  renderMessages();
  renderModelSelect();
  loadModels();
  sync();
}

applyI18n();
setInterval(() => { if (document.visibilityState === "visible") sync(); }, 15_000);
document.addEventListener("visibilitychange", () => { if (document.visibilityState === "visible") sync(); });
window.addEventListener("online", sync);
if (state.token) startApp(); else showAuth();
