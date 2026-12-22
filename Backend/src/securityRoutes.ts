// Security Center (owner and admins): only values that were really measured. What is unknown is null –
// the app then says "not available" instead of showing an invented state.
import { readFile } from "node:fs/promises";
import { stat } from "node:fs/promises";
import path from "node:path";
import type { FastifyInstance, FastifyReply, FastifyRequest } from "fastify";
import type { PgBetaStore } from "./betaStore.js";
import type { AccountStore, SessionUser } from "./accounts.js";

/** Counters since this process started. */
export class SecurityCounters {
  readonly since = new Date().toISOString();
  unauthorized = 0; forbidden = 0; rateLimited = 0; serverErrors = 0;
  count(status: number) {
    if (status === 401) this.unauthorized++;
    else if (status === 403) this.forbidden++;
    else if (status === 429) this.rateLimited++;
    else if (status >= 500) this.serverErrors++;
  }
}

export interface Check { id: string; ok: boolean; severity: "critical" | "high" | "medium" | "low"; title: string; detail: string }

export interface SecurityDeps {
  beta: PgBetaStore; accounts: AccountStore; counters: SecurityCounters;
  requireAdmin: (req: FastifyRequest, reply: FastifyReply, ownerOnly?: boolean) => Promise<{ user: SessionUser; role: string } | null>;
  release: string | null;
  dataDir?: string;
  /** Folder written by the host's security check (deploy/security-check.sh), mounted read-only. */
  statusDir?: string;
  /** JSON published by the security workflow on GitHub. */
  reportUrl?: string;
  config: { SANDBOX_RUNTIME: string; NODE_ENV: string; TRUST_PROXY?: string; PUBLIC_URL?: string; REDIS_URL?: string; REGISTRATION?: string; SERVER_CONNECT_ALLOW_PRIVATE?: string };
  migrations: () => Promise<{ applied: number | null; expected: number }>;
  limit: (max: number, window: string) => object;
  fetch?: typeof fetch;
}

export function registerSecurityRoutes(app: FastifyInstance, deps: SecurityDeps) {
  let lastCheck: { at: string; checks: Check[] } | null = null;
  let report: { at: number; value: unknown } | null = null;

  const hostStatus = async () => {
    if (!deps.statusDir) return null;
    try { return JSON.parse(await readFile(path.join(deps.statusDir, "host.json"), "utf8")) as Record<string, unknown>; } catch { return null; }
  };
  const scanReport = async () => {
    if (!deps.reportUrl) return null;
    if (report && Date.now() - report.at < 10 * 60_000) return report.value;
    try {
      const r = await (deps.fetch ?? fetch)(deps.reportUrl, { signal: AbortSignal.timeout(8_000), headers: { "cache-control": "no-cache" } });
      if (!r.ok) throw new Error(`HTTP ${r.status}`);
      const text = await r.text();
      report = { at: Date.now(), value: text.length < 200_000 ? JSON.parse(text) : null };
    } catch { report = { at: Date.now(), value: null }; }
    return report.value;
  };

  app.get("/v1/admin/security", deps.limit(60, "1 minute"), async (req, reply) => {
    if (!(await deps.requireAdmin(req, reply))) return;
    const [activity, host, scan, settings] = await Promise.all([deps.beta.securityActivity(), hostStatus(), scanReport(), deps.beta.settings()]);
    const warnings: { severity: string; text: string }[] = [];
    if (activity.failedLogins24h > 50) warnings.push({ severity: "high", text: `${activity.failedLogins24h} fehlgeschlagene Anmeldungen in 24 Stunden.` });
    if (activity.tokenReuse24h > 0) warnings.push({ severity: "high", text: `${activity.tokenReuse24h}× wurde ein alter Sitzungsschlüssel wiederverwendet. Die Sitzungen wurden beendet.` });
    if (activity.adminDenied24h > 0) warnings.push({ severity: "medium", text: `${activity.adminDenied24h} abgelehnte Zugriffe auf die Verwaltung in 24 Stunden.` });
    if (activity.adminsWithoutTwoFactor > 0) warnings.push({ severity: "high", text: `${activity.adminsWithoutTwoFactor} Konto/Konten mit Verwaltungsrolle ohne Zwei-Faktor-Schutz.` });
    for (const c of lastCheck?.checks.filter((x) => !x.ok) ?? []) warnings.push({ severity: c.severity, text: `${c.title}: ${c.detail}` });
    for (const w of (host?.warnings as { severity: string; text: string }[] | undefined) ?? []) warnings.push(w);
    return { release: deps.release, uptimeSeconds: Math.round(process.uptime()), blocked: deps.counters, activity, host, scan, selfCheck: lastCheck,
      maintenance: settings.maintenance.enabled, latestBuild: settings.versions.latest, warnings };
  });

  /** Checks this running backend from the inside (nothing disruptive, no outside target). */
  app.post("/v1/admin/security/check", deps.limit(6, "10 minutes"), async (req, reply) => {
    const a = await deps.requireAdmin(req, reply, true); if (!a) return;
    const checks: Check[] = [];
    const add = (id: string, ok: boolean, severity: Check["severity"], title: string, detail: string) => checks.push({ id, ok, severity, title, detail });

    // 1. Protected routes really refuse anonymous requests – also with an encoded path.
    const open: string[] = [];
    for (const url of ["/v1/jobs", "/v1/health", "/v1/me", "/v1/vault", "/v1/vault/secrets", "/v1/sync/changes", "/v1/sync/docs", "/v1/servers", "/v1/server-actions",
      "/v1/identities", "/v1/github/repos", "/v1/diagnostics", "/v1/admin/beta/codes", "/v1/admin/beta/testers", "/v1/admin/security", "/v1/admin/auth-providers", "/v1/admin/feedback"]) {
      for (const u of [url, url.replace("/v1/", "/%761/")]) {
        const r = await app.inject({ method: "GET", url: u, remoteAddress: "127.0.0.1" });
        if (r.statusCode !== 401) open.push(`${u} (${r.statusCode})`);
      }
    }
    add("anonymous", open.length === 0, "critical", "Geschützte Schnittstellen", open.length ? `Ohne Anmeldung erreichbar: ${open.join(", ")}` : "34 Abrufe ohne Anmeldung wurden alle abgelehnt.");

    // 2. Database schema.
    const m = await deps.migrations();
    add("migrations", m.applied === m.expected, "high", "Datenbank-Stand", `${m.applied ?? "?"} von ${m.expected} Schritten angewendet.`);

    // 3. Key files are only readable by the service.
    for (const f of ["vault.json"]) {
      const s = deps.dataDir ? await stat(path.join(deps.dataDir, "keys", f)).catch(() => null) : null;
      if (s) add("key-file", (s.mode & 0o077) === 0, "high", "Tresor-Schlüssel", (s.mode & 0o077) === 0 ? "Nur für den Dienst lesbar." : "Die Schlüsseldatei ist für andere Benutzer lesbar.");
    }

    // 4. Configuration.
    const c = deps.config;
    add("sandbox", c.SANDBOX_RUNTIME === "disabled", "medium", "Code-Ausführung", c.SANDBOX_RUNTIME === "disabled" ? "Auf diesem Server ausgeschaltet." : "Eingeschaltet: Der Dienst braucht dafür Zugriff auf Docker.");
    add("production", c.NODE_ENV === "production", "medium", "Betriebsart", c.NODE_ENV);
    add("https", (c.PUBLIC_URL ?? "").startsWith("https://"), "critical", "HTTPS-Adresse", c.PUBLIC_URL ?? "nicht gesetzt");
    add("proxy", Boolean(c.TRUST_PROXY), "medium", "Proxy-Erkennung", c.TRUST_PROXY ? "Anfragelimits gelten pro echter Adresse." : "TRUST_PROXY fehlt: Limits gelten für alle gemeinsam.");
    add("redis", /^rediss?:\/\/[^@/]*:[^@/]+@/.test(c.REDIS_URL ?? ""), "medium", "Warteschlange", /@/.test(c.REDIS_URL ?? "") ? "Mit Passwort geschützt." : "Redis läuft ohne Passwort (nur im internen Netz erreichbar).");
    add("private-ssh", c.SERVER_CONNECT_ALLOW_PRIVATE !== "true", "high", "Server Connect", c.SERVER_CONNECT_ALLOW_PRIVATE !== "true" ? "Interne Adressen sind gesperrt." : "Interne Adressen sind erlaubt.");

    // 5. Accounts with administration rights.
    const act = await deps.beta.securityActivity();
    add("admin-2fa", act.adminsWithoutTwoFactor === 0, "high", "Zwei-Faktor für die Verwaltung", act.adminsWithoutTwoFactor === 0 ? "Alle Verwaltungskonten sind geschützt." : `${act.adminsWithoutTwoFactor} ohne Zwei-Faktor-Schutz.`);

    lastCheck = { at: new Date().toISOString(), checks };
    await deps.beta.audit(`user:${a.user.id}`, "security.check", `${checks.filter((x) => !x.ok).length} of ${checks.length} failed`);
    return lastCheck;
  });
}
