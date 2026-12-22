// SmartCode server console: owner activation code, beta codes, testers, maintenance.
// Runs inside the api container (deploy/smartcode wraps `docker compose exec`), uses the same database
// and the same rules as the app. Every change is recorded in the audit log with the actor "console".
import { createInterface } from "node:readline/promises";
import { pathToFileURL } from "node:url";
import pg from "pg";
import { codeHash, codeStatus, maskCode, newCode, newOwnerCode, type PgBetaStore } from "../betaStore.js";

type Log = (line: string) => void;

const HELP = `SmartCode Konsole

  smartcode owner-code                 Einmaligen Inhaber-Aktivierungscode erzeugen (nur solange es keinen Inhaber gibt)
  smartcode owner-recover <e-mail> [--yes]   Inhaber-Rolle auf ein anderes Konto übertragen (Wiederherstellung)
  smartcode 2fa-reset <e-mail> [--yes] Zwei-Faktor-Schutz entfernen, wenn Handy und Ersatzcodes weg sind
  smartcode beta create --name <Name> [--uses N|unlimited] [--valid 24h|3d|7d|14d|30d|60d|90d|unlimited]
                        [--days N|unlimited] [--count N] [--group G] [--description T]
  smartcode beta list                  Alle Codes (maskiert) mit Status
  smartcode beta inspect <id>          Details und wer den Code verwendet hat (E-Mail)
  smartcode beta rename <id> <Name>
  smartcode beta disable|enable <id>
  smartcode beta revoke <id> [--access]   Widerrufen (mit --access auch den Zugang der Tester)
  smartcode beta delete <id>           Aus der Übersicht entfernen (vergebener Zugang bleibt)
  smartcode beta users [Suche]         Tester mit E-Mail, Status und Ablauf
  smartcode beta stats                 Zahlen auf einen Blick
  smartcode maintenance on [Text] | off
  smartcode interactive                Geführtes Menü`;

const DURATION: Record<string, number | null> = { "24h": 24, "3d": 72, "7d": 168, "14d": 336, "30d": 720, "60d": 1440, "90d": 2160, unlimited: null };

function flag(args: string[], name: string): string | undefined {
  const i = args.indexOf(`--${name}`);
  return i >= 0 ? args[i + 1] : undefined;
}

const fmt = (d: Date | null | undefined) => (d ? d.toISOString().replace("T", " ").slice(0, 16) : "unbegrenzt");
const STATUS: Record<string, string> = { unused: "unbenutzt", partial: "teilweise benutzt", used_up: "aufgebraucht", expired: "abgelaufen", disabled: "deaktiviert", revoked: "widerrufen" };

/** Creates the one-time owner activation code (24 hours, single use, stored only as hash). Null when there is an owner. */
export async function ownerCode(beta: PgBetaStore, log: Log): Promise<string | null> {
  if (await beta.ownerExists()) {
    log("Dieser Server hat bereits einen Inhaber. Ein neuer Aktivierungscode wird nicht erzeugt.");
    log("Wiederherstellung: smartcode owner-recover <e-mail>");
    return null;
  }
  const code = newOwnerCode();
  const expires = new Date(Date.now() + 24 * 3_600_000);
  await beta.setOwnerCode(codeHash(code), expires);
  await beta.audit("console", "owner.code.created", `gültig bis ${expires.toISOString()}`);
  log("");
  log("Inhaber-Aktivierungscode (einmalig, 24 Stunden gültig):");
  log("");
  log(`    ${code}`);
  log("");
  log("In der App: Einstellungen › Konto › Aktivierungscode einlösen.");
  log("Der Code wird nur jetzt angezeigt und ist danach nicht mehr abrufbar. Ein neuer Aufruf ersetzt ihn.");
  return code;
}

export async function runCli(argv: string[], beta: PgBetaStore, log: Log, ask?: (q: string) => Promise<string>): Promise<number> {
  const [cmd, sub, ...rest] = argv;
  const audit = (action: string, detail = "") => beta.audit("console", action, detail);

  if (!cmd || cmd === "help" || cmd === "--help") { log(HELP); return 0; }

  if (cmd === "owner-code") { await ownerCode(beta, log); return 0; }

  if (cmd === "owner-recover") {
    const email = sub?.toLowerCase();
    if (!email) { log("Bitte E-Mail-Adresse angeben."); return 2; }
    const testers = await beta.testers(email);
    const target = testers.find((t) => t.email.toLowerCase() === email);
    if (!target) { log("Kein Konto mit dieser E-Mail-Adresse."); return 1; }
    if (!rest.includes("--yes")) {
      const answer = ask ? await ask(`Inhaber-Rolle auf ${target.email} übertragen? (ja/nein) `) : "";
      if (answer.trim().toLowerCase() !== "ja") { log("Abgebrochen."); return 1; }
    }
    for (const t of await beta.testers(null)) if (t.role === "owner" && t.userId !== target.userId) await beta.setRole(t.userId, null);
    await beta.setRole(target.userId, "owner");
    await beta.updateAccess(target.userId, { status: "active", expiresAt: null });
    await audit("owner.recovered", target.userId);
    log(`${target.email} ist jetzt Inhaber.`);
    return 0;
  }

  if (cmd === "2fa-reset") {
    const email = sub?.toLowerCase();
    const target = email ? (await beta.testers(email)).find((t) => t.email.toLowerCase() === email) : undefined;
    if (!target) { log("Kein Konto mit dieser E-Mail-Adresse."); return email ? 1 : 2; }
    if (!rest.includes("--yes")) {
      const answer = ask ? await ask(`Zwei-Faktor-Schutz von ${target.email} entfernen und alle Geräte abmelden? (ja/nein) `) : "";
      if (answer.trim().toLowerCase() !== "ja") { log("Abgebrochen."); return 1; }
    }
    await beta.resetTwoFactor(target.userId);
    await audit("account.2fa.reset", target.userId);
    log(`Zwei-Faktor-Schutz von ${target.email} entfernt. Bitte in der App sofort neu einrichten.`);
    return 0;
  }

  if (cmd === "maintenance") {
    const s = await beta.settings();
    if (sub === "on") s.maintenance = { enabled: true, message: rest.join(" ") || "SmartCode wird gerade gewartet.", until: null };
    else if (sub === "off") s.maintenance = { enabled: false, message: "", until: null };
    else { log(`Wartungsmodus: ${s.maintenance.enabled ? `an („${s.maintenance.message}“)` : "aus"}`); return 0; }
    await beta.saveSettings(s);
    await audit("beta.maintenance", sub);
    log(`Wartungsmodus ${sub === "on" ? "eingeschaltet" : "ausgeschaltet"}.`);
    return 0;
  }

  if (cmd === "interactive") return interactive(beta, log, ask);

  if (cmd !== "beta") { log(`Unbekannter Befehl: ${cmd}\n`); log(HELP); return 2; }

  switch (sub) {
    case "create": {
      const name = flag(rest, "name");
      if (!name) { log("Bitte --name angeben."); return 2; }
      const usesRaw = flag(rest, "uses") ?? "1";
      const maxUses = usesRaw === "unlimited" ? null : Number(usesRaw);
      const valid = flag(rest, "valid") ?? "30d";
      const daysRaw = flag(rest, "days") ?? "30";
      const accessDays = daysRaw === "unlimited" ? null : Number(daysRaw);
      const count = Number(flag(rest, "count") ?? "1");
      if ((maxUses != null && (!Number.isInteger(maxUses) || maxUses < 1)) || !(valid in DURATION)
        || (accessDays != null && (!Number.isInteger(accessDays) || accessDays < 1)) || !Number.isInteger(count) || count < 1 || count > 50) {
        log("Ungültige Werte. Siehe: smartcode help"); return 2;
      }
      const hours = DURATION[valid]!;
      const expires = hours == null ? null : new Date(Date.now() + hours * 3_600_000);
      log("Neue Codes (werden nur jetzt vollständig angezeigt):");
      for (let i = 0; i < count; i++) {
        const code = newCode();
        const n = count > 1 ? `${name} ${String(i + 1).padStart(2, "0")}` : name;
        const row = await beta.createCode({ name: n, description: flag(rest, "description") ?? "", code, maxUses, codeExpiresAt: expires,
          accessDays, group: flag(rest, "group") ?? null, features: null, limits: null, createdBy: "console" });
        log(`  ${code}   ${n}   (${row.id})`);
      }
      log(`Aktivierungen: ${maxUses ?? "unbegrenzt"} · Code gültig bis: ${fmt(expires)} · Zugang: ${accessDays ? `${accessDays} Tage` : "unbegrenzt"}`);
      await audit("beta.codes.created", `${count} × ${name}`);
      return 0;
    }
    case "list": {
      const codes = await beta.codes();
      if (!codes.length) { log("Noch keine Codes."); return 0; }
      for (const c of codes) {
        log(`${c.id}  ${maskCode(c.last4)}  ${c.name.padEnd(24)}  ${STATUS[codeStatus(c)]!.padEnd(18)}  ${c.uses}/${c.maxUses ?? "∞"}  gültig bis ${fmt(c.codeExpiresAt)}`);
      }
      return 0;
    }
    case "inspect": {
      const c = rest[0] ? await beta.codeById(rest[0]) : null;
      if (!c) { log("Code nicht gefunden."); return 1; }
      log(`${c.name}  ${maskCode(c.last4)}`);
      if (c.description) log(c.description);
      log(`Status: ${STATUS[codeStatus(c)]} · Aktivierungen ${c.uses}/${c.maxUses ?? "∞"} · gültig bis ${fmt(c.codeExpiresAt)} · Zugang ${c.accessDays ?? "unbegrenzt"} Tage`);
      log(`Erstellt ${fmt(c.createdAt)} von ${c.createdBy} · zuletzt verwendet ${c.lastUsedAt ? fmt(c.lastUsedAt) : "nie"}`);
      const who = await beta.redeemers(c.id);
      log(who.length ? "Verwendet von:" : "Noch nicht verwendet.");
      for (const r of who) log(`  ${r.email} (${r.username})  am ${r.redeemedAt.slice(0, 16).replace("T", " ")}  Zugang: ${r.accessStatus ?? "–"}`);
      return 0;
    }
    case "rename": {
      const [id, ...name] = rest;
      if (!id || !name.length) { log("Aufruf: smartcode beta rename <id> <Name>"); return 2; }
      if (!(await beta.updateCode(id, { name: name.join(" ").slice(0, 80) }))) { log("Code nicht gefunden."); return 1; }
      await audit("beta.code.updated", `${id} name`); log("Umbenannt."); return 0;
    }
    case "disable": case "enable": {
      const id = rest[0];
      if (!id || !(await beta.updateCode(id, { state: sub === "disable" ? "disabled" : "active" }))) { log("Code nicht gefunden (oder widerrufen)."); return 1; }
      await audit("beta.code.updated", `${id} ${sub}`); log(sub === "disable" ? "Deaktiviert." : "Aktiviert."); return 0;
    }
    case "revoke": {
      const id = rest[0];
      const r = id ? await beta.revokeCode(id, rest.includes("--access")) : { found: false, revoked: 0 };
      if (!r.found) { log("Code nicht gefunden."); return 1; }
      await audit("beta.code.revoked", `${id} access=${rest.includes("--access")} (${r.revoked})`);
      log(`Widerrufen.${rest.includes("--access") ? ` Zugang von ${r.revoked} Tester(n) entzogen.` : ""}`); return 0;
    }
    case "delete": {
      const id = rest[0];
      if (!id || !(await beta.deleteCode(id))) { log("Code nicht gefunden."); return 1; }
      await audit("beta.code.deleted", id); log("Gelöscht (vergebener Zugang bleibt bestehen)."); return 0;
    }
    case "users": {
      const list = await beta.testers(rest[0] ?? null);
      for (const t of list) {
        const b = t.beta;
        log(`${t.email.padEnd(32)} ${t.username.padEnd(16)} ${(t.role ?? (b ? b.status : "kein Zugang")).padEnd(12)} bis ${b?.expiresAt?.slice(0, 10) ?? (b ? "unbegrenzt" : "–")}  ${b?.label ?? ""}`);
      }
      if (!list.length) log("Keine Konten gefunden.");
      return 0;
    }
    case "stats": {
      const c = await beta.counts();
      const s = await beta.settings();
      log(`Konten: ${c.accounts} · Tester aktiv: ${c.active} · gesperrt: ${c.suspended} · widerrufen: ${c.revoked_access}`);
      log(`Aufgaben laufend: ${c.running_jobs} · heute: ${c.jobs_day} (fehlgeschlagen ${c.jobs_failed_day}) · offenes Feedback: ${c.open_feedback}`);
      log(`Beta: ${s.phase === "active" ? "aktiv" : "beendet"} · Registrierungen ${s.registrations ? "offen" : "geschlossen"} · max. Tester ${s.maxTesters ?? "∞"} · Wartung ${s.maintenance.enabled ? "an" : "aus"}`);
      return 0;
    }
    default: log(HELP); return 2;
  }
}

async function interactive(beta: PgBetaStore, log: Log, ask?: (q: string) => Promise<string>): Promise<number> {
  if (!ask) { log("Interaktiver Modus braucht ein Terminal (docker compose exec ohne -T)."); return 2; }
  for (;;) {
    log("\n1) Beta-Code erstellen  2) Codes anzeigen  3) Tester anzeigen  4) Statistik  5) Wartung an/aus  6) Inhaber-Code  0) Beenden");
    const choice = (await ask("Auswahl: ")).trim();
    if (choice === "0" || choice === "") return 0;
    if (choice === "1") {
      const name = (await ask("Name: ")).trim() || "Einladung";
      const uses = (await ask("Aktivierungen (Zahl oder unlimited) [1]: ")).trim() || "1";
      const valid = (await ask("Code gültig (24h/3d/7d/14d/30d/60d/90d/unlimited) [7d]: ")).trim() || "7d";
      const days = (await ask("Zugangsdauer in Tagen (oder unlimited) [30]: ")).trim() || "30";
      await runCli(["beta", "create", "--name", name, "--uses", uses, "--valid", valid, "--days", days], beta, log);
    } else if (choice === "2") await runCli(["beta", "list"], beta, log);
    else if (choice === "3") await runCli(["beta", "users"], beta, log);
    else if (choice === "4") await runCli(["beta", "stats"], beta, log);
    else if (choice === "5") {
      const s = await beta.settings();
      await runCli(["maintenance", s.maintenance.enabled ? "off" : "on"], beta, log);
    } else if (choice === "6") await ownerCode(beta, log);
  }
}

// Entry point (node dist/cli/admin.js …).
if (import.meta.url === pathToFileURL(process.argv[1] ?? "").href) {
  const url = process.env.DATABASE_URL;
  if (!url) { console.error("DATABASE_URL fehlt."); process.exit(2); }
  const { PgAccountStore } = await import("../accounts.js");
  const pool = new pg.Pool({ connectionString: url, max: 2 });
  const accounts = new PgAccountStore(pool);
  await accounts.migrate();
  const rl = process.stdin.isTTY ? createInterface({ input: process.stdin, output: process.stdout }) : null;
  try {
    const code = await runCli(process.argv.slice(2), accounts.betaStore(), (l) => console.log(l), rl ? (q) => rl.question(q) : undefined);
    process.exitCode = code;
  } catch (e) {
    console.error(`Fehler: ${(e as Error).message}`);
    process.exitCode = 1;
  } finally { rl?.close(); await pool.end(); }
}
