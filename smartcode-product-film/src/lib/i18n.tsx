import React, { createContext, useContext, useLayoutEffect } from "react";
import { useCurrentFrame as useRawFrame } from "remotion";
import APP_DE from "./de-app.json";
import { DE_EXTRA, DE_RULES } from "./de-extra";

// Language switch. UI strings come from SmartCode's own German localisation (Resources/Localizable.xcstrings,
// exported to de-app.json); marketing lines and demo content are translated in de-extra.ts.
export type Lang = "en" | "de";
export const LangCtx = createContext<Lang>("en");
export const useLang = () => useContext(LangCtx);

const APP = APP_DE as Record<string, string>;

export const trDe = (s: string): string | undefined => {
  if (DE_EXTRA[s] !== undefined) return DE_EXTRA[s];
  if (APP[s] !== undefined) return APP[s];
  for (const [re, fn] of DE_RULES) {
    const m = s.match(re);
    if (m) return fn(m);
  }
  return undefined;
};

/** Translate a string for the current language (used where text is sliced/typed or split into words). */
export const tr = (lang: Lang, s: string) => (lang === "de" ? trDe(s) ?? s : s);
export const useTr = () => {
  const lang = useLang();
  return (s: string) => tr(lang, s);
};

const LOGGED = new Set<string>();
const OUTPUTS = new Set<string>();

/**
 * Translates every rendered text node after each commit (all DOM mutations of a commit happen before layout effects).
 * Subtrees marked with data-notr (headlines, code, already-translated text) are skipped.
 * With window.__LOG_UNTRANSLATED set, untranslated text is logged once (QA).
 */
export const DomTranslate: React.FC<{ log?: boolean }> = ({ log: logProp }) => {
  const lang = useLang();
  useRawFrame(); // re-run on every frame
  useLayoutEffect(() => {
    if (lang !== "de" || typeof document === "undefined") return;
    const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, {
      acceptNode: (n) => (n.parentElement?.closest("[data-notr],script,style") ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT),
    });
    const log = logProp || (window as unknown as { __LOG_UNTRANSLATED?: boolean }).__LOG_UNTRANSLATED;
    let n: Node | null;
    while ((n = walker.nextNode())) {
      const raw = n.nodeValue ?? "";
      const s = raw.trim();
      if (!s || !/[A-Za-z]/.test(s)) continue;
      const t = trDe(s);
      if (t !== undefined && t !== s) {
        OUTPUTS.add(t);
        n.nodeValue = raw.replace(s, t);
      } else if (t === undefined && log && !LOGGED.has(s) && !OUTPUTS.has(s)) {
        LOGGED.add(s);
        console.log("UNTRANSLATED:", JSON.stringify(s));
      }
    }
  });
  return null;
};
