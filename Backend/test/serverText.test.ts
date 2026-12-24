import { readFileSync, readdirSync } from "node:fs";
import ts from "typescript";
import { describe, expect, it } from "vitest";
import { buildServer } from "../src/server.js";
import { changeEmailForm, resetForm, twoFactorOffForm, verifyForm } from "../src/authPages.js";
import { localizeAnswer, serverText } from "../src/serverText.js";

/** Files that write no answers for the app or a web page (e-mails have their own two languages; the admin tool runs in a terminal). */
const SKIP = new Set(["serverText.ts", "emailTemplates.ts", "research.ts", "userFolders.ts"]);
/** Parts of e-mails, and the header of a CSV file for the owner. */
const NOT_ANSWERS = [/^ein neues Passwort$/, /^eine neue E-Mail-Adresse$/, /^das Ausschalten der/, /^E-Mail,Benutzername/, / verknüpft$/, /^mit deinem SmartCode-Konto/, /^(für dein|die Zwei-Faktor-Authentifizierung für dein) /,
  /^der$/, /^Zwei-Faktor-Authentifizierung (eingeschaltet|ausgeschaltet|aktiv|aktiviert|deaktiviert)$/];
const GERMAN = /[äöüßÄÖÜ„]|\b(der|die|das|den|nicht|ist|sind|Bitte|bitte|kein|keine|keinen|und|zu|ein|eine|von|für|wurde|schon|falsch|Zugang|Eingabe|gefunden|Konto|Passwort|Anmeldung|gerade|noch|mit|ohne|Ohne|Interne|Weiter|Nur|Datenbank)\b/;

function germanTexts() {
  const dir = new URL("../src/", import.meta.url), found = new Map<string, string>();
  for (const f of readdirSync(dir).filter((x) => x.endsWith(".ts") && !SKIP.has(x))) {
    const src = ts.createSourceFile(f, readFileSync(new URL(f, dir), "utf8"), ts.ScriptTarget.Latest, true);
    const visit = (n: ts.Node) => {
      let text: string | null = null;
      if (ts.isStringLiteral(n) || ts.isNoSubstitutionTemplateLiteral(n)) text = n.text;
      else if (ts.isTemplateExpression(n)) text = n.head.text + n.templateSpans.map((s) => `X1${s.literal.text}`).join("");
      if (text && GERMAN.test(text) && !text.includes("<") && !/^(SELECT|INSERT|UPDATE|DELETE|WITH|CREATE|ALTER)\b/.test(text.trim())) found.set(text, f);
      ts.forEachChild(n, visit);
    };
    visit(src);
  }
  return found;
}

describe("English server texts", () => {
  it("exist for every German text the server can answer with", () => {
    const missing = [...germanTexts()].filter(([t]) => !NOT_ANSWERS.some((r) => r.test(t)) && serverText("en", t) === t);
    expect(missing).toEqual([]);
  });

  it("keep names and numbers, and leave everything else alone", () => {
    expect(serverText("en", "Die Datei ist zu groß (700 Bytes, höchstens 512).")).toBe("The file is too large (700 bytes, at most 512).");
    expect(serverText("en", "Dein GitHub-Konto hat keine bestätigte E-Mail-Adresse. Bestätige sie bei GitHub oder melde dich anders an."))
      .toBe("Your GitHub account has no confirmed e-mail address. Confirm it at GitHub or sign in another way.");
    expect(serverText("en", "Datenbank-Stand: 3 von 4 Schritten angewendet.")).toBe("Database schema: 3 of 4 steps applied.");
    expect(serverText("de", "Nicht gefunden.")).toBe("Nicht gefunden.");
    expect(serverText("en", "constructor")).toBe("constructor");
    expect(serverText("en", "session expired")).toBe("session expired");
  });

  it("never change the content of people", () => {
    const chat = { changes: [{ message: "Nicht gefunden.", error: "Weiter", text: "Passwort" }], title: "Passwort" };
    expect(localizeAnswer("en", chat, false)).toEqual(chat);
    expect(localizeAnswer("en", { error: "Nicht gefunden.", field: "email" }, false)).toEqual({ error: "Not found.", field: "email" });
  });

  it("the web pages have no German left", () => {
    const pages = [verifyForm("en", "verify", "x"), verifyForm("en", "email", "x"), resetForm("en", "x", "Die Passwörter stimmen nicht überein."),
      changeEmailForm("en", "x"), twoFactorOffForm("en", "x")].map((p) => p.replace(/<style>.*?<\/style>/s, "").replace(/<[^<>]*>/g, " "));
    for (const p of pages) expect(p).not.toMatch(/[äöüßÄÖÜ]|\b(Passwort|Weiter|Bestätigen|Adresse|nicht|neue)\b/);
    expect(verifyForm("en", "verify", "x")).toContain('<html lang="en">');
    expect(verifyForm("de", "verify", "x")).toContain("Bestätigen");
  });

  it("follow Accept-Language; without it the answer stays German", async () => {
    const app = await buildServer({
      config: { tokenHashes: [], RATE_LIMIT_PER_MINUTE: 1000, SANDBOX_RUNTIME: "disabled", LLM_DAILY_BUDGET_USD: 0, NODE_ENV: "test", REGISTRATION: "open" },
      store: null as never, queue: null, bus: null,
    });
    app.get("/test/answer", async (_req, reply) => reply.code(404).send({ error: "Nicht gefunden." }));
    const ask = async (h: Record<string, string>) => (await app.inject({ method: "GET", url: "/test/answer", headers: h })).json().error;
    try {
      expect(await ask({ "accept-language": "en" })).toBe("Not found.");
      expect(await ask({ "accept-language": "de-DE,de;q=0.9,en;q=0.8" })).toBe("Nicht gefunden.");
      expect(await ask({})).toBe("Nicht gefunden.");
    } finally { await app.close(); }
  });
});
