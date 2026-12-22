import { mkdir, readdir, readFile, rename, rm, writeFile } from "node:fs/promises";
import path from "node:path";
import type { AccountStore, SyncThread, SyncMessage, SyncDoc } from "./accounts.js";

/**
 * One readable folder per user on the server: DATA_DIR/users/<username>/
 *
 *   profil.json            username, e-mail, created, verified (no password, tokens, 2FA or keys)
 *   profilbild.jpg|png     if set
 *   chats/<date> <title>.md one Markdown file per chat
 *   projekte/<name>/       project info + the project's files as real files
 *   gedaechtnis.md         memory
 *   agenten/<name>.json    own agents
 *   arbeitssitzungen/      work sessions (JSON)
 *   einstellungen.json     synced personal settings
 *
 * The database stays the source of truth; the folder is a copy that is rewritten (debounced) after
 * changes. It never contains secrets: the server does not store API keys at all, and password hashes,
 * session tokens, recovery codes and two-factor secrets are left out.
 */
export class UserFolders {
  private timers = new Map<string, NodeJS.Timeout>();
  private running = new Map<string, Promise<void>>();

  constructor(private readonly root: string, private readonly accounts: AccountStore,
              private readonly delayMs = 15_000, private readonly log: (m: string) => void = () => {}) {}

  /** Rewrites the user's folder after a short pause (several changes in a row cause one write). */
  schedule(userId: string) {
    clearTimeout(this.timers.get(userId));
    this.timers.set(userId, setTimeout(() => { this.timers.delete(userId); void this.write(userId); }, this.delayMs));
  }

  /** Writes all users' folders (at start-up). */
  async writeAll(userIds: string[]) {
    await mkdir(this.root, { recursive: true });
    for (const id of userIds) await this.write(id);
  }

  async write(userId: string): Promise<void> {
    const before = this.running.get(userId) ?? Promise.resolve();
    const next = before.then(() => this.writeNow(userId)).catch((e) => this.log(`user folder ${userId}: ${(e as Error).message}`));
    this.running.set(userId, next);
    await next;
    if (this.running.get(userId) === next) this.running.delete(userId);
  }

  /** Removes the folder of a deleted user. */
  async remove(userId: string) {
    clearTimeout(this.timers.get(userId));
    this.timers.delete(userId);
    await (this.running.get(userId) ?? Promise.resolve());
    for (const dir of await this.foldersOf(userId)) await rm(dir, { recursive: true, force: true });
  }

  /** Waits for scheduled writes (tests, shutdown). */
  async flush() {
    const ids = [...this.timers.keys()];
    for (const id of ids) { clearTimeout(this.timers.get(id)); this.timers.delete(id); }
    await Promise.all(ids.map((id) => this.write(id)));
    await Promise.all([...this.running.values()]);
  }

  /** Removes folders of users that no longer exist (e.g. unconfirmed accounts removed by the cleanup). */
  async prune(existingIds: string[]) {
    const keep = new Set(existingIds);
    for (const name of await readdir(this.root).catch(() => [] as string[])) {
      const dir = path.join(this.root, name);
      const marker = await readFile(path.join(dir, ".smartcode-user-id"), "utf8").catch(() => null);
      if (marker !== null && !keep.has(marker.trim())) await rm(dir, { recursive: true, force: true });
    }
  }

  stop() { for (const t of this.timers.values()) clearTimeout(t); this.timers.clear(); }

  folderName(username: string) { return safeName(username) || "benutzer"; }

  private async foldersOf(userId: string): Promise<string[]> {
    const out: string[] = [];
    for (const name of await readdir(this.root).catch(() => [] as string[])) {
      const marker = await readFile(path.join(this.root, name, ".smartcode-user-id"), "utf8").catch(() => null);
      if (marker?.trim() === userId) out.push(path.join(this.root, name));
    }
    return out;
  }

  private async writeNow(userId: string) {
    const user = await this.accounts.findUserById(userId);
    if (!user) { await this.remove(userId); return; }
    await mkdir(this.root, { recursive: true });

    const threads: SyncThread[] = [], messages: SyncMessage[] = [];
    for (let cursor = 0; ;) {
      const page = await this.accounts.changesSince(userId, cursor, 500);
      threads.push(...page.threads); messages.push(...page.messages);
      if (!page.hasMore || page.cursor === cursor) break;
      cursor = page.cursor;
    }
    const docs: SyncDoc[] = [];
    for (let cursor = 0; ;) {
      const page = await this.accounts.docsSince(userId, cursor, 300, 16 * 1024 * 1024);
      docs.push(...page.docs);
      if (!page.hasMore || page.cursor === cursor) break;
      cursor = page.cursor;
    }

    // Build the new folder next to the old one, then swap (never a half-written folder).
    // "anna" and "anna." become the same safe name: a folder that belongs to someone else is never touched.
    let name = this.folderName(user.username);
    const holder = await readFile(path.join(this.root, name, ".smartcode-user-id"), "utf8").catch(() => null);
    if (holder != null && holder.trim() !== userId) name = `${name} (${userId.slice(0, 8)})`;
    const final = path.join(this.root, name);
    const tmp = path.join(this.root, `.${name}.neu`);
    await rm(tmp, { recursive: true, force: true });
    await mkdir(tmp, { recursive: true });
    const put = async (rel: string, data: string | Buffer) => {
      const file = path.join(tmp, rel);
      if (!file.startsWith(tmp + path.sep)) return;          // never outside the user's folder
      await mkdir(path.dirname(file), { recursive: true });
      await writeFile(file, data);
    };

    await put(".smartcode-user-id", userId);
    await put("profil.json", JSON.stringify({
      id: user.id, benutzername: user.username, email: user.email, emailBestaetigt: user.emailVerified,
      registriert: user.createdAt, sprache: user.locale ?? null, zweiFaktor: user.twoFactor ?? false,
      stand: new Date().toISOString(),
    }, null, 2));
    const avatar = await this.accounts.getAvatar(userId);
    if (avatar) await put(avatar.type === "image/png" ? "profilbild.png" : "profilbild.jpg", avatar.image);

    // Chats as Markdown
    const live = threads.filter((t) => !t.deleted);
    const byThread = new Map<string, SyncMessage[]>();
    for (const m of messages) if (!m.deleted) (byThread.get(m.threadId) ?? byThread.set(m.threadId, []).get(m.threadId)!).push(m);
    const usedChat = new Set<string>();
    for (const t of live) {
      const msgs = (byThread.get(t.id) ?? []).sort((a, b) => a.createdAt.localeCompare(b.createdAt));
      const lines = [`# ${t.title || "Chat"}`, "", `Erstellt: ${t.createdAt}${t.pinned ? " · angeheftet" : ""}${t.archived ? " · archiviert" : ""}`, ""];
      for (const m of msgs) {
        const who = m.role === "user" ? "Du" : (m.modelName || "SmartCode");
        lines.push(`## ${who} – ${m.createdAt}`, "", m.text, "");
      }
      await put(path.join("chats", unique(`${t.createdAt.slice(0, 10)} ${safeName(t.title) || "Chat"}`, usedChat) + ".md"), lines.join("\n"));
    }

    // Documents
    const liveDocs = docs.filter((d) => !d.deleted);
    const parse = (d: SyncDoc) => { try { return JSON.parse(d.data) as Record<string, unknown>; } catch { return {}; } };
    const projectDir = new Map<string, string>();
    const usedProject = new Set<string>();
    for (const d of liveDocs.filter((x) => x.kind === "project")) {
      const o = parse(d);
      const dir = unique(safeName(String(o.name ?? "")) || "Projekt", usedProject);
      projectDir.set(d.id, dir);
      const { activity: _activity, ...info } = o;
      await put(path.join("projekte", dir, "projekt.json"), JSON.stringify({ id: d.id, ...info }, null, 2));
    }
    for (const d of liveDocs.filter((x) => x.kind === "projectFile")) {
      const o = parse(d);
      const dir = projectDir.get(String(o.projectId ?? ""));
      const rel = safeRelative(String(o.path ?? ""));
      if (!dir || !rel || typeof o.content !== "string") continue;
      await put(path.join("projekte", dir, "dateien", rel), Buffer.from(o.content, "base64"));
    }
    const memory = liveDocs.filter((x) => x.kind === "memory").map(parse);
    if (memory.length) {
      await put("gedaechtnis.md", ["# Gedächtnis", "", ...memory.map((m) => `- ${String(m.text ?? "").replace(/\n/g, " ")}${m.category ? ` (${String(m.category)})` : ""}`)].join("\n"));
    }
    const usedAgent = new Set<string>();
    for (const d of liveDocs.filter((x) => x.kind === "agent")) {
      const o = parse(d);
      let def: Record<string, unknown> = {};
      try { def = JSON.parse(Buffer.from(String(o.definition ?? ""), "base64").toString("utf8")) as Record<string, unknown>; } catch { /* unreadable */ }
      await put(path.join("agenten", unique(safeName(String(def.name ?? "")) || "Agent", usedAgent) + ".json"), JSON.stringify(def, null, 2));
    }
    for (const d of liveDocs.filter((x) => x.kind === "workSession")) {
      const { results: _r, files: _f, ...o } = parse(d);
      await put(path.join("arbeitssitzungen", `${safeName(d.id)}.json`), JSON.stringify(o, null, 2));
    }
    const settings = liveDocs.find((x) => x.kind === "settings");
    if (settings) await put("einstellungen.json", JSON.stringify(parse(settings), null, 2));

    // Swap in; remove folders of this user under an old name (username changed).
    const old = path.join(this.root, `.${name}.alt`);
    await rm(old, { recursive: true, force: true });
    await rename(final, old).catch(() => undefined);
    await rename(tmp, final);
    await rm(old, { recursive: true, force: true });
    for (const dir of await this.foldersOf(userId)) if (dir !== final) await rm(dir, { recursive: true, force: true });
  }
}

/** A file or folder name that is safe on Linux and Windows. */
export function safeName(s: string): string {
  return s.replace(/[\u0000-\u001f<>:"/\\|?*]/g, " ").replace(/\s+/g, " ").trim().replace(/^\.+/, "").replace(/[. ]+$/, "").slice(0, 80);
}

/** A relative path inside a folder (no absolute paths, no "..", safe parts). */
export function safeRelative(p: string): string | null {
  const parts = p.split(/[\\/]+/).map(safeName).filter((x) => x && x !== "." && x !== "..");
  return parts.length ? parts.join(path.sep) : null;
}

function unique(name: string, used: Set<string>) {
  let n = name, i = 2;
  while (used.has(n.toLowerCase())) n = `${name} (${i++})`;
  used.add(n.toLowerCase());
  return n;
}
