// DeepSearch crawler for the Worker Server (job type "research.crawl").
// Mirrors the app's Research engine: official search APIs and public databases only, robots.txt,
// per-host pacing, retries, size limits, SSRF protection (DNS-checked), URL + content dedup,
// BM25 passage ranking. No model calls and no user API keys: the app plans and writes the answer.
import { lookup } from "node:dns/promises";
import { isIP } from "node:net";

export const USER_AGENT = "SmartCodeResearch/1.0 (+https://github.com/toniblaszka-tech/SmartCode)";

export interface ResearchQuery { text: string; language?: string | null }

export interface CrawlPayload {
  question: string;
  subQuestions: string[];
  queries: ResearchQuery[];
  maxPages: number;
  maxSeconds: number;
  maxRounds: number;
  linkDepth: number;
  minDomains: number;
  searchPagesPerQuery: number;
}

export interface CrawlProgress {
  phase: "searching" | "fetching" | "analyzing" | "paused" | "done";
  discovered: number;
  fetched: number;
  failed: number;
  skipped: number;
  duplicates: number;
  analyzed: number;
  queries: number;
  activeWorkers: number;
  current: string[];
  step?: string;
  providers: string[];
  providerStatus?: ProviderStatus[];
}

export interface CrawlDocument {
  url: string;
  title: string;
  published?: string;
  language?: string;
  kind: string;
  textLength: number;
  passages: string[];
}

export interface CrawlResult { documents: CrawlDocument[]; progress: CrawlProgress; stopReason: string }

export interface SearchHit { url: string; title: string; snippet: string; rank: number }

export type ProviderState = "waiting" | "ok" | "noResults" | "invalidKey" | "rateLimited" | "networkError" | "timeout" | "serverError" | "badResponse";

export interface ProviderStatus { id: string; name: string; state: ProviderState; queries: number; hits: number; lastHTTPStatus?: number; lastError?: string }

export interface SearchProvider {
  id: string;
  name: string;
  role?: "web" | "reference" | "scholarly" | "archive";
  maxPage: number;
  minIntervalMs: number;
  search(query: string, language: string | undefined, page: number, signal: AbortSignal): Promise<SearchHit[]>;
}

export interface FetchResult { url: string; status: number; contentType: string; body: string; retryAfter?: number }

export interface CrawlDeps {
  providers: SearchProvider[];
  fetchPage: (url: string, signal: AbortSignal) => Promise<FetchResult>;
  concurrency: number;
  minHostIntervalMs: number;
  isPaused?: () => Promise<boolean>;
  sleep?: (ms: number) => Promise<void>;
}

const sleepReal = (ms: number) => new Promise<void>((r) => setTimeout(r, ms));

// ---------------------------------------------------------------- text analysis

const STOPWORDS = new Set(("the a an and or of to in on for with is are was were be been by at as it its this that these those from but not what " +
  "which who how why when where do does did can could should would will about into than then there their they them has have had i you we he she " +
  "his her our your all any more most some such also if so no yes may might one two der die das den dem des ein eine einer eines einem einen und " +
  "oder zu im am an auf für mit von vom zum zur ist sind war waren wird werden wurde wurden nicht auch als wie was wer wo warum wann welche " +
  "welcher welches bei aus nach über unter durch es sie er wir ich du ihr sein seine ihre dass sich noch nur schon sehr kann können soll sollte " +
  "hat haben hatte mehr dieser diese dieses gibt bis um ob man alle jede jeder").split(" "));

export function normalizeTerm(t: string): string {
  if (t.length <= 4 || /^\d+$/.test(t)) return t;
  for (const suffix of ["ungen", "ies", "en", "es", "er", "s", "e", "n"]) {
    if (t.endsWith(suffix) && t.length - suffix.length >= 4) return t.slice(0, -suffix.length) + (suffix === "ies" ? "y" : "");
  }
  return t;
}

export function tokens(text: string): string[] {
  const out: string[] = [];
  for (const raw of text.toLowerCase().split(/[^\p{L}\p{N}]+/u)) {
    if (raw.length >= 2 && raw.length <= 40 && !STOPWORDS.has(raw)) out.push(normalizeTerm(raw));
  }
  return out;
}

const QUESTION_WORDS = new Set(("wann wo wie was wer warum wieso weshalb welche welcher welches when where how what who why which bitte please " +
  "erkläre explain zeige show finde find suche search gibt gab viel viele much many infos informationen information über about mir me tell sag kannst can").split(" "));

/** Search keywords in original spelling: stopwords/question words removed, names, years and long words preferred. */
export function keywords(text: string, max: number): string[] {
  const seen = new Set<string>();
  const words: { i: number; w: string; weight: number }[] = [];
  text.split(/[^\p{L}\p{N}'’-]+/u).forEach((raw, i) => {
    const w = raw.replace(/^[-'’]+|[-'’]+$/g, "");
    const lower = w.toLowerCase();
    if (w.length < 2 || STOPWORDS.has(lower) || QUESTION_WORDS.has(lower) || seen.has(lower)) return;
    seen.add(lower);
    let weight = Math.min(w.length, 12) / 12;
    if (i > 0 && /^\p{Lu}/u.test(w)) weight += 0.6;
    if (/^\d{4}$/.test(w)) weight += 0.8;
    words.push({ i, w, weight });
  });
  return words.sort((a, b) => b.weight - a.weight).slice(0, max).sort((a, b) => a.i - b.i).map((x) => x.w);
}

export function coverage(query: string[], terms: string[]): number {
  const q = new Set(query);
  if (q.size === 0) return 0;
  const t = new Set(terms);
  let n = 0;
  for (const x of q) if (t.has(x)) n++;
  return n / q.size;
}

export class Corpus {
  docs = 0;
  totalLength = 0;
  private df = new Map<string, number>();
  add(terms: string[]) {
    this.docs++;
    this.totalLength += terms.length;
    for (const t of new Set(terms)) this.df.set(t, (this.df.get(t) ?? 0) + 1);
  }
  idf(t: string) {
    const n = Math.max(this.docs, 1), d = this.df.get(t) ?? 0;
    return Math.log(1 + (n - d + 0.5) / (d + 0.5));
  }
  score(query: string[], terms: string[], k1 = 1.2, b = 0.75) {
    if (!terms.length) return 0;
    const tf = new Map<string, number>();
    for (const t of terms) tf.set(t, (tf.get(t) ?? 0) + 1);
    const avg = this.docs ? this.totalLength / this.docs : 1;
    let s = 0;
    for (const q of new Set(query)) {
      const f = tf.get(q);
      if (!f) continue;
      s += this.idf(q) * (f * (k1 + 1)) / (f + k1 * (1 - b + (b * terms.length) / avg));
    }
    return s;
  }
}

export function passages(text: string, size = 700, max = 400): string[] {
  const out: string[] = [];
  let current = "";
  for (const para of text.split("\n")) {
    const p = para.trim();
    if (!p) continue;
    if (current.length + p.length + 1 <= size) { current += (current ? "\n" : "") + p; continue; }
    if (current) { out.push(current); current = ""; }
    if (p.length <= size) { current = p; continue; }
    let buf = "";
    for (const s of p.split(/(?<=[.!?])\s+/)) {
      if (buf.length + s.length > size && buf) { out.push(buf.trim()); buf = ""; }
      buf += s + " ";
    }
    current = buf.trim();
    if (out.length >= max) break;
  }
  if (current) out.push(current);
  return out.filter((p) => p.length >= 80).slice(0, max);
}

function fnv32(s: string, seed: number): number {
  let h = seed >>> 0;
  for (let i = 0; i < s.length; i++) { h ^= s.charCodeAt(i); h = Math.imul(h, 16777619) >>> 0; }
  return h >>> 0;
}

/** 64-bit SimHash as two 32-bit halves over word 3-shingles. */
export function simhash(text: string): [number, number] {
  const w = tokens(text.slice(0, 40_000));
  const v = new Array<number>(64).fill(0);
  for (let i = 0; i + 2 < w.length; i++) {
    const sh = `${w[i]} ${w[i + 1]} ${w[i + 2]}`;
    const a = fnv32(sh, 2166136261), b = fnv32(sh, 3735928559);
    for (let bit = 0; bit < 32; bit++) {
      v[bit] = (v[bit] ?? 0) + (((a >>> bit) & 1) ? 1 : -1);
      v[bit + 32] = (v[bit + 32] ?? 0) + (((b >>> bit) & 1) ? 1 : -1);
    }
  }
  let lo = 0, hi = 0;
  for (let bit = 0; bit < 32; bit++) {
    if ((v[bit] ?? 0) > 0) lo |= 1 << bit;
    if ((v[bit + 32] ?? 0) > 0) hi |= 1 << bit;
  }
  return [lo >>> 0, hi >>> 0];
}

function popcount(n: number) { let c = 0; while (n) { n &= n - 1; c++; } return c; }
export function hamming(a: [number, number], b: [number, number]) { return popcount((a[0] ^ b[0]) >>> 0) + popcount((a[1] ^ b[1]) >>> 0); }

// ---------------------------------------------------------------- URLs and network guard

const TRACKING = new Set(["fbclid", "gclid", "dclid", "msclkid", "mc_cid", "mc_eid", "igshid", "ref", "ref_src", "ref_url", "spm", "_hsenc", "_hsmi", "yclid", "si", "feature"]);

export function normalizeUrl(raw: string, base?: string): string | null {
  let u: URL;
  try { u = new URL(raw, base); } catch { return null; }
  if (u.protocol !== "http:" && u.protocol !== "https:") return null;
  u.hash = "";
  const keep = [...u.searchParams.entries()].filter(([k]) => !k.toLowerCase().startsWith("utm_") && !TRACKING.has(k.toLowerCase()))
    .sort(([a], [b]) => a.localeCompare(b));
  u.search = keep.length ? "?" + keep.map(([k, v]) => `${encodeURIComponent(k)}=${encodeURIComponent(v)}`).join("&") : "";
  if (u.pathname.length > 1 && u.pathname.endsWith("/")) u.pathname = u.pathname.slice(0, -1);
  return u.toString();
}

export function urlKey(url: string): string {
  const u = new URL(url);
  const host = u.hostname.replace(/^(www|m|mobile)\./, "");
  return host + u.pathname + u.search;
}

export function registrableDomain(host: string): string {
  const l = host.toLowerCase().split(".");
  if (l.length <= 2) return l.join(".");
  const second = new Set(["co", "com", "ac", "gov", "org", "net", "edu", "gv", "or", "ne", "go", "mil", "nic"]);
  const take = second.has(l[l.length - 2] ?? "") && (l[l.length - 1] ?? "").length === 2 ? 3 : 2;
  return l.slice(-take).join(".");
}

export function isPrivateAddress(ip: string): boolean {
  if (isIP(ip) === 4) {
    const o = ip.split(".").map(Number);
    const [a = 0, b = 0] = o;
    return a === 0 || a === 10 || a === 127 || (a === 169 && b === 254) || (a === 172 && b >= 16 && b <= 31) ||
      (a === 192 && b === 168) || (a === 100 && b >= 64 && b <= 127) || (a === 198 && (b === 18 || b === 19)) || a >= 224;
  }
  const l = ip.toLowerCase();
  return l === "::1" || l === "::" || l.startsWith("fc") || l.startsWith("fd") || /^fe[89ab]/.test(l) || l.startsWith("::ffff:");
}

/** Static checks (scheme, port, local names, IP literals). DNS is checked in `safeFetch`. */
export function isAllowedUrl(raw: string): boolean {
  let u: URL;
  try { u = new URL(raw); } catch { return false; }
  if (u.protocol !== "http:" && u.protocol !== "https:") return false;
  if (u.port && u.port !== "80" && u.port !== "443") return false;
  const host = u.hostname.toLowerCase().replace(/^\[|\]$/g, "");
  if (host === "localhost" || /\.(localhost|local|internal|lan|home\.arpa)$/.test(host)) return false;
  if (isIP(host)) return !isPrivateAddress(host);
  return host.includes(".");
}

const BINARY = /\.(jpe?g|png|gif|webp|svg|mp4|mov|mp3|wav|zip|gz|tar|dmg|exe|apk|ipa|iso|woff2?|ttf|css|js|ico|xlsx?|pptx?|docx?)$/i;

// ---------------------------------------------------------------- HTML

const ENTITIES: Record<string, string> = { amp: "&", lt: "<", gt: ">", quot: "\"", apos: "'", nbsp: " ", ndash: "–", mdash: "—", hellip: "…",
  auml: "ä", ouml: "ö", uuml: "ü", Auml: "Ä", Ouml: "Ö", Uuml: "Ü", szlig: "ß", euro: "€", rsquo: "’", lsquo: "‘", rdquo: "”", ldquo: "“" };

export function decodeEntities(s: string): string {
  return s.replace(/&(#x[0-9a-f]{1,6}|#\d{1,7}|[a-z]{2,8});/gi, (m, n: string) => {
    try {
      if (n.startsWith("#x") || n.startsWith("#X")) return String.fromCodePoint(parseInt(n.slice(2), 16));
      if (n.startsWith("#")) return String.fromCodePoint(parseInt(n.slice(1), 10));
    } catch { return m; }
    return ENTITIES[n] ?? m;
  });
}

function attrs(tag: string): Record<string, string> {
  const out: Record<string, string> = {};
  for (const m of tag.matchAll(/([a-zA-Z:_-]+)\s*=\s*("([^"]*)"|'([^']*)'|([^\s>]+))/g)) {
    out[(m[1] ?? "").toLowerCase()] = decodeEntities(m[3] ?? m[4] ?? m[5] ?? "");
  }
  return out;
}

const clean = (s: string) => decodeEntities(s).replace(/\s+/g, " ").trim();
const stripTags = (s: string) => s.replace(/<[^>]+>/g, " ");

export interface Extracted { title: string; text: string; published?: string; language?: string; links: { url: string; text: string }[] }

export function extractHtml(rawHtml: string, baseUrl: string): Extracted {
  const html = rawHtml.length > 3_000_000 ? rawHtml.slice(0, 3_000_000) : rawHtml;
  let title = clean(/<title[^>]*>([\s\S]*?)<\/title>/i.exec(html)?.[1] ?? "");
  let published: string | undefined;
  for (const m of html.matchAll(/<meta\b[^>]*>/gi)) {
    const a = attrs(m[0]);
    const key = (a.property ?? a.name ?? a.itemprop ?? "").toLowerCase();
    const content = a.content;
    if (!content) continue;
    if (key === "og:title" && !title) title = content;
    if (!published && ["article:published_time", "datepublished", "date", "dc.date", "dc.date.issued", "citation_publication_date", "pubdate"].includes(key)) published = content;
  }
  published ??= /"datePublished"\s*:\s*"([^"]{6,40})"/.exec(html)?.[1] ?? /<time\b[^>]*\bdatetime\s*=\s*["']([^"']{6,40})["']/i.exec(html)?.[1];
  const language = /<html\b[^>]*\blang\s*=\s*["']?([a-zA-Z-]{2,12})/i.exec(html)?.[1]?.toLowerCase();

  const links: { url: string; text: string }[] = [];
  const seen = new Set<string>();
  for (const m of html.matchAll(/<a\b([^>]*)>([\s\S]*?)<\/a\s*>/gi)) {
    if (links.length >= 400) break;
    const href = attrs(`<a ${m[1] ?? ""}>`).href;
    if (!href || href.startsWith("#") || /^(javascript|mailto):/i.test(href)) continue;
    const n = normalizeUrl(href, baseUrl);
    if (!n || seen.has(n)) continue;
    seen.add(n);
    links.push({ url: n, text: clean(stripTags(m[2] ?? "")).slice(0, 160) });
  }

  let body = html.replace(/<!--[\s\S]*?-->/g, " ")
    .replace(/<(script|style|noscript|svg|template|iframe|nav|footer|aside|form|button|select|canvas|object|header)\b[^>]*>[\s\S]*?<\/\1\s*>/gi, " ");
  let best = "";
  for (const m of body.matchAll(/<(article|main)\b[^>]*>([\s\S]*?)<\/\1\s*>/gi)) if ((m[2] ?? "").length > best.length) best = m[2] ?? "";
  if (stripTags(best).length > 600) body = best;
  const text = decodeEntities(stripTags(body.replace(/<\/?(p|div|br|li|h[1-6]|tr|section|article|blockquote|pre|table|ul|ol|dd|dt|figcaption|main|hr)\b[^>]*>/gi, "\n")))
    .split("\n").map((l) => l.replace(/[ \t\r\u00a0]+/g, " ").trim())
    .filter((l) => { const w = l.split(" ").filter(Boolean).length; return w >= 5 || (w >= 3 && /[.:!?;)]$/.test(l)); })
    .join("\n").slice(0, 250_000);
  return { title: title || new URL(baseUrl).hostname, text, published, language, links };
}

// ---------------------------------------------------------------- robots.txt

export class RobotsRules {
  constructor(public allow: string[] = [], public disallow: string[] = [], public crawlDelay?: number) {}
  static allowAll = new RobotsRules();
  static disallowAll = new RobotsRules([], ["/"]);

  static parse(text: string): RobotsRules {
    type G = { agents: string[]; allow: string[]; disallow: string[]; delay?: number; hasRules: boolean };
    const groups: G[] = [];
    let cur: G = { agents: [], allow: [], disallow: [], hasRules: false };
    for (const raw of text.split(/\r?\n/)) {
      const line = (raw.split("#")[0] ?? "").trim();
      const i = line.indexOf(":");
      if (i < 0) continue;
      const field = line.slice(0, i).trim().toLowerCase(), value = line.slice(i + 1).trim();
      if (field === "user-agent") { if (cur.hasRules) { groups.push(cur); cur = { agents: [], allow: [], disallow: [], hasRules: false }; } cur.agents.push(value.toLowerCase()); }
      else if (field === "allow") { cur.hasRules = true; if (value) cur.allow.push(value); }
      else if (field === "disallow") { cur.hasRules = true; if (value) cur.disallow.push(value); }
      else if (field === "crawl-delay") { cur.hasRules = true; const d = Number(value); if (Number.isFinite(d)) cur.delay = d; }
    }
    if (cur.agents.length) groups.push(cur);
    // RFC 9309: match our product token, not arbitrary substrings such as "search".
    const specific = groups.filter((g) => g.agents.some((a) => a === "smartcoderesearch" || a === "smartcode" || a.startsWith("smartcoderesearch/")));
    const chosen = specific.length ? specific : groups.filter((g) => g.agents.includes("*"));
    if (!chosen.length) return RobotsRules.allowAll;
    const delays = chosen.map((g) => g.delay).filter((d): d is number => d !== undefined);
    return new RobotsRules(chosen.flatMap((g) => g.allow), chosen.flatMap((g) => g.disallow), delays.length ? Math.max(...delays) : undefined);
  }

  allows(url: string): boolean {
    const u = new URL(url);
    const path = (u.pathname || "/") + u.search;
    const len = (list: string[]) => Math.max(-1, ...list.filter((p) => RobotsRules.matches(p, path)).map((p) => p.length));
    const a = len(this.allow), d = len(this.disallow);
    return d < 0 || a >= d;
  }

  static matches(pattern: string, path: string): boolean {
    const anchored = pattern.endsWith("$");
    const p = anchored ? pattern.slice(0, -1) : pattern;
    if (!p.includes("*")) return anchored ? path === p : path.startsWith(p);
    const re = new RegExp("^" + p.replace(/[.+?^${}()|[\]\\]/g, "\\$&").replace(/\*/g, ".*") + (anchored ? "$" : ""));
    return re.test(path);
  }
}

// ---------------------------------------------------------------- fetching

/** fetch() with DNS-based SSRF protection, manual redirects (each hop re-checked) and a size cap. */
export async function safeFetch(url: string, signal: AbortSignal, maxBytes = 6 * 1024 * 1024): Promise<FetchResult> {
  let current = url;
  for (let hop = 0; hop < 5; hop++) {
    if (!isAllowedUrl(current)) throw new Error("blocked address");
    const host = new URL(current).hostname.replace(/^\[|\]$/g, "");
    if (!isIP(host)) {
      const addrs = await lookup(host, { all: true });
      if (!addrs.length || addrs.some((a) => isPrivateAddress(a.address))) throw new Error("blocked address");
    }
    const res = await fetch(current, {
      redirect: "manual",
      signal: AbortSignal.any([signal, AbortSignal.timeout(20_000)]),
      headers: { "user-agent": USER_AGENT, accept: "text/html,application/xhtml+xml,text/plain;q=0.8", "accept-language": "de,en;q=0.8,*;q=0.5" },
    });
    if (res.status >= 300 && res.status < 400 && res.headers.get("location")) {
      const next = normalizeUrl(res.headers.get("location")!, current);
      await res.body?.cancel();
      if (!next) throw new Error("bad redirect");
      current = next;
      continue;
    }
    const contentType = (res.headers.get("content-type") ?? "").toLowerCase();
    const retryAfter = Number(res.headers.get("retry-after")) || undefined;
    if (!res.body || res.status >= 400 || !(contentType.includes("html") || contentType.includes("xml") || contentType.includes("text/plain") || !contentType)) {
      await res.body?.cancel();
      return { url: current, status: res.status >= 400 ? res.status : 415, contentType, body: "", retryAfter };
    }
    const reader = res.body.getReader();
    const chunks: Uint8Array[] = [];
    let size = 0;
    for (;;) {
      const { value, done } = await reader.read();
      if (done) break;
      size += value.byteLength;
      if (size > maxBytes) { await reader.cancel(); return { url: current, status: 413, contentType, body: "" }; }
      chunks.push(value);
    }
    return { url: current, status: res.status, contentType, body: Buffer.concat(chunks).toString("utf8"), retryAfter };
  }
  throw new Error("too many redirects");
}

// ---------------------------------------------------------------- search providers

export class SearchFailure extends Error {
  constructor(public state: ProviderState, message: string, public status?: number, public retryAfter?: number) { super(message); }
  get fatal() { return this.state === "invalidKey"; }
}

async function getJson(url: string, init: RequestInit, signal: AbortSignal): Promise<Record<string, unknown>> {
  let res: Response;
  try {
    res = await fetch(url, { ...init, signal: AbortSignal.any([signal, AbortSignal.timeout(25_000)]) });
  } catch (e) {
    if (signal.aborted) throw e;
    const name = (e as { name?: string }).name;
    throw new SearchFailure(name === "TimeoutError" ? "timeout" : "networkError", name === "TimeoutError" ? "timeout" : `network error (${(e as Error).message})`);
  }
  if (res.status === 401 || res.status === 403) throw new SearchFailure("invalidKey", "search API key rejected", res.status);
  if (res.status === 429) throw new SearchFailure("rateLimited", "search rate limit", 429, Number(res.headers.get("retry-after")) || 2);
  if (!res.ok) throw new SearchFailure("serverError", `search error ${res.status}`, res.status);
  try { return (await res.json()) as Record<string, unknown>; } catch { throw new SearchFailure("badResponse", "invalid JSON", res.status); }
}

type Item = Record<string, unknown>;
const str = (v: unknown) => (typeof v === "string" ? v : "");

export function braveProvider(key: string): SearchProvider {
  return {
    id: "brave", name: "Brave Search", role: "web", maxPage: 9, minIntervalMs: 1100,
    async search(q, lang, page, signal) {
      const u = new URL("https://api.search.brave.com/res/v1/web/search");
      u.searchParams.set("q", q.slice(0, 380)); u.searchParams.set("count", "20"); u.searchParams.set("offset", String(page));
      if (lang && lang.length === 2) u.searchParams.set("search_lang", lang);
      let j: Record<string, unknown>;
      try {
        j = await getJson(u.toString(), { headers: { accept: "application/json", "x-subscription-token": key } }, signal);
      } catch (e) {
        // Brave answers an invalid token with 422 (SUBSCRIPTION_TOKEN_INVALID).
        if (e instanceof SearchFailure && e.status === 422) throw new SearchFailure("invalidKey", "search API key rejected", 422);
        throw e;
      }
      const results = ((j.web as Item | undefined)?.results as Item[] | undefined) ?? [];
      return results.map((r, i) => ({ url: str(r.url), title: clean(stripTags(str(r.title))), snippet: clean(stripTags(str(r.description))), rank: page * 20 + i }));
    },
  };
}

export function tavilyProvider(key: string): SearchProvider {
  return {
    id: "tavily", name: "Tavily", role: "web", maxPage: 0, minIntervalMs: 300,
    async search(q, _lang, page, signal) {
      if (page > 0) return [];
      const j = await getJson("https://api.tavily.com/search", {
        method: "POST", headers: { "content-type": "application/json", authorization: `Bearer ${key}` },
        body: JSON.stringify({ query: q.slice(0, 380), max_results: 20, search_depth: "basic", include_answer: false }),
      }, signal);
      return ((j.results as Item[] | undefined) ?? []).map((r, i) => ({ url: str(r.url), title: str(r.title), snippet: str(r.content).slice(0, 400), rank: i }));
    },
  };
}

export function searxngProvider(base: string): SearchProvider {
  return {
    id: "searxng", name: "SearXNG", role: "web", maxPage: 4, minIntervalMs: 500,
    async search(q, lang, page, signal) {
      const u = new URL("search", base.endsWith("/") ? base : base + "/");
      u.searchParams.set("q", q); u.searchParams.set("format", "json"); u.searchParams.set("pageno", String(page + 1));
      if (lang) u.searchParams.set("language", lang);
      const j = await getJson(u.toString(), { headers: { accept: "application/json", "user-agent": USER_AGENT } }, signal);
      return ((j.results as Item[] | undefined) ?? []).map((r, i) => ({ url: str(r.url), title: str(r.title), snippet: str(r.content), rank: page * 20 + i }));
    },
  };
}

export function wikipediaProvider(): SearchProvider {
  const run = async (q: string, l: string, page: number, signal: AbortSignal): Promise<SearchHit[]> => {
    const u = new URL(`https://${l}.wikipedia.org/w/api.php`);
    for (const [k, v] of Object.entries({ action: "query", list: "search", srsearch: q.slice(0, 300), srlimit: "10", sroffset: String(page * 10), format: "json", utf8: "1" })) u.searchParams.set(k, v);
    const j = await getJson(u.toString(), { headers: { "user-agent": USER_AGENT } }, signal);
    const results = ((j.query as Item | undefined)?.search as Item[] | undefined) ?? [];
    return results.map((r, i) => ({ url: `https://${l}.wikipedia.org/wiki/${encodeURIComponent(str(r.title).replace(/ /g, "_"))}`, title: str(r.title), snippet: clean(stripTags(str(r.snippet))), rank: page * 10 + i }));
  };
  return {
    id: "wikipedia", name: "Wikipedia", role: "reference", maxPage: 2, minIntervalMs: 200,
    // MediaWiki needs every word to match: use keywords and relax step by step.
    async search(q, lang, page, signal) {
      const l = lang && /^[a-z]{2}$/.test(lang) ? lang : "en";
      const words = keywords(q, 8);
      const attempts = [words.join(" ")];
      if (words.length > 4) attempts.push(words.slice(0, 4).join(" "));
      if (words.length > 2) attempts.push(words.slice(0, 2).join(" "));
      if (!attempts[0]) attempts.splice(0, 1, q.slice(0, 200));
      for (const a of attempts) {
        const hits = await run(a, l, page, signal);
        if (hits.length || page > 0) return hits;
      }
      return [];
    },
  };
}

export function internetArchiveProvider(): SearchProvider {
  return {
    id: "internetarchive", name: "Internet Archive", role: "archive", maxPage: 1, minIntervalMs: 300,
    async search(q, _lang, page, signal) {
      const words = keywords(q, 5);
      if (!words.length) return [];
      const u = new URL("https://archive.org/advancedsearch.php");
      u.searchParams.set("q", `${words.join(" AND ")} AND mediatype:(texts)`);
      for (const f of ["identifier", "title", "date", "description"]) u.searchParams.append("fl[]", f);
      u.searchParams.set("rows", "15"); u.searchParams.set("page", String(page + 1)); u.searchParams.set("output", "json");
      const j = await getJson(u.toString(), { headers: { "user-agent": USER_AGENT } }, signal);
      const docs = ((j.response as Item | undefined)?.docs as Item[] | undefined) ?? [];
      return docs.map((d, i) => ({ url: `https://archive.org/details/${encodeURIComponent(str(d.identifier))}`, title: str(d.title) || str(d.identifier),
        snippet: clean(stripTags(Array.isArray(d.description) ? str(d.description[0]) : str(d.description))).slice(0, 300), rank: page * 15 + i }))
        .filter((h) => !h.url.endsWith("/details/"));
    },
  };
}

export function openAlexProvider(): SearchProvider {
  return {
    id: "openalex", name: "OpenAlex", role: "scholarly", maxPage: 3, minIntervalMs: 200,
    async search(q, _lang, page, signal) {
      const u = new URL("https://api.openalex.org/works");
      for (const [k, v] of Object.entries({ search: q.slice(0, 300), "per-page": "15", page: String(page + 1), filter: "is_oa:true", select: "display_name,publication_date,open_access,doi,primary_location" })) u.searchParams.set(k, v);
      const j = await getJson(u.toString(), { headers: { "user-agent": USER_AGENT } }, signal);
      return ((j.results as Item[] | undefined) ?? []).map((r, i) => {
        const oa = str((r.open_access as Item | undefined)?.oa_url);
        const landing = str((r.primary_location as Item | undefined)?.landing_page_url);
        return { url: oa || landing || str(r.doi), title: str(r.display_name), snippet: "", rank: page * 15 + i };
      }).filter((h) => h.url);
    },
  };
}

export function providersFromEnv(env: { BRAVE_API_KEY?: string; TAVILY_API_KEY?: string; SEARXNG_URL?: string }): SearchProvider[] {
  const list: SearchProvider[] = [];
  if (env.BRAVE_API_KEY) list.push(braveProvider(env.BRAVE_API_KEY));
  if (env.TAVILY_API_KEY) list.push(tavilyProvider(env.TAVILY_API_KEY));
  if (env.SEARXNG_URL) list.push(searxngProvider(env.SEARXNG_URL));
  list.push(wikipediaProvider(), openAlexProvider(), internetArchiveProvider());
  return list;
}

// ---------------------------------------------------------------- crawl

interface Doc { url: string; title: string; domain: string; published?: string; language?: string; textLength: number; passages: { text: string; terms: string[]; best: number }[] }
interface FrontierItem { url: string; key: string; host: string; priority: number; depth: number }

export async function runCrawl(payload: CrawlPayload, deps: CrawlDeps, signal: AbortSignal, onProgress: (p: CrawlProgress) => void): Promise<CrawlResult> {
  const sleep = deps.sleep ?? sleepReal;
  const deadline = Date.now() + payload.maxSeconds * 1000;
  const progress: CrawlProgress = { phase: "searching", discovered: 0, fetched: 0, failed: 0, skipped: 0, duplicates: 0, analyzed: 0, queries: 0,
    activeWorkers: 0, current: [], providers: deps.providers.map((p) => p.name), providerStatus: [] };
  let lastEmit = 0;
  const emit = (force = false, step?: string) => {
    const now = Date.now();
    if (!force && !step && now - lastEmit < 400) return;
    lastEmit = now;
    onProgress({ ...progress, current: [...progress.current], providerStatus: progress.providerStatus?.map((x) => ({ ...x })), step });
  };

  const queryTerms = tokens(payload.question + " " + payload.subQuestions.join(" "));
  const subTerms = payload.subQuestions.map(tokens).filter((t) => t.length);
  if (!subTerms.length) subTerms.push(tokens(payload.question));
  const seen = new Set<string>();
  let frontier: FrontierItem[] = [];
  const docs: Doc[] = [];
  const hashes: [number, number][] = [];
  const robots = new Map<string, Promise<RobotsRules>>();
  const hostNext = new Map<string, number>();
  const hostCount = new Map<string, number>();
  const perHostCap = Math.max(8, Math.floor(payload.maxPages / 15));
  const usedQueries = new Set<string>();
  const disabled = new Set<string>();
  const novelty: boolean[] = [];
  let active = 0;
  let concurrency = Math.min(deps.concurrency, 6);
  const log: { ok: boolean; ms: number }[] = [];

  const push = (item: FrontierItem) => {
    let lo = 0, hi = frontier.length;
    while (lo < hi) { const mid = (lo + hi) >> 1; if ((frontier[mid]?.priority ?? 0) >= item.priority) lo = mid + 1; else hi = mid; }
    frontier.splice(lo, 0, item);
    if (frontier.length > 80_000) frontier.length = 80_000;
  };

  const addUrl = (raw: string, priority: number, depth: number) => {
    const n = normalizeUrl(raw);
    if (!n || !isAllowedUrl(n) || BINARY.test(new URL(n).pathname)) return false;
    const key = urlKey(n);
    if (seen.has(key)) return false;
    seen.add(key);
    progress.discovered++;
    push({ url: n, key, host: new URL(n).hostname, priority, depth });
    return true;
  };

  const status = new Map<string, ProviderStatus>(deps.providers.map((p) => [p.id, { id: p.id, name: p.name, state: "waiting" as ProviderState, queries: 0, hits: 0 }]));
  const statusList = () => [...status.values()].map((x) => ({ ...x }));
  const rateLimitedUntil = new Map<string, number>();
  const usable = (roles: Set<string>) => deps.providers.filter((p) => roles.has(p.role ?? "web") && !disabled.has(p.id) && (rateLimitedUntil.get(p.id) ?? 0) < Date.now());

  /** Runs queries on providers (parallel per provider, sequential within one). Returns new URLs. */
  const runSearches = async (queries: ResearchQuery[], providers: SearchProvider[]) => {
    let added = 0;
    await Promise.all(providers.map(async (provider) => {
      const st = status.get(provider.id)!;
      let failuresInARow = 0;
      outer: for (const q of queries) {
        for (let page = 0; page < Math.max(1, Math.min(payload.searchPagesPerQuery, provider.maxPage + 1)); page++) {
          if (signal.aborted) return;
          let hits: SearchHit[] = [];
          let failure: SearchFailure | null = null;
          for (let attempt = 0; ; attempt++) {
            try { hits = await provider.search(q.text, q.language ?? undefined, page, signal); failure = null; break; }
            catch (e) {
              if (signal.aborted) return;
              failure = e instanceof SearchFailure ? e : new SearchFailure("badResponse", (e as Error).message ?? "error");
              const max = failure.state === "timeout" || failure.state === "networkError" ? 1 : 2;
              if (failure.fatal || failure.state === "badResponse" || attempt >= max) break;
              await sleep(Math.min(10, failure.retryAfter ?? attempt + 1) * 1000);
            }
          }
          st.queries++;
          progress.queries++;
          if (failure) {
            st.lastError = failure.message; st.lastHTTPStatus = failure.status;
            if (st.state !== "ok") st.state = failure.state;
            emit(true, `${provider.name}: ${failure.message}`);
            failuresInARow++;
            if (failure.fatal) disabled.add(provider.id);
            if (failure.state === "rateLimited") rateLimitedUntil.set(provider.id, Date.now() + 30_000);
            if (failure.fatal || failure.state === "rateLimited" || failuresInARow >= 2) break outer;
            break;
          }
          failuresInARow = 0;
          st.hits += hits.length; st.lastHTTPStatus = 200;
          st.state = hits.length ? "ok" : st.state === "ok" ? "ok" : "noResults";
          for (const h of hits) {
            const cov = coverage(queryTerms, tokens(`${h.title} ${h.snippet}`));
            if (addUrl(h.url, 1 - Math.min(h.rank, 100) / 200 + cov * 0.8, 0)) added++;
          }
          progress.providerStatus = statusList();
          emit();
          if (hits.length < 8) break;
          await sleep(provider.minIntervalMs);
        }
      }
    }));
    progress.providerStatus = statusList();
    return added;
  };

  /** Alternative queries when results are thin: fewer keywords, sub-questions, then single distinctive terms. */
  const alternatives = (failed: ResearchQuery[], attempt: number): ResearchQuery[] => {
    const langs = [...new Set([...payload.queries.map((q) => q.language ?? "en"), "en"])].slice(0, 3);
    const base = keywords(payload.question, 8);
    const out: ResearchQuery[] = [];
    if (attempt === 1) {
      if (base.length > 3) for (const l of langs) out.push({ text: base.slice(0, 3).join(" "), language: l });
      for (const sub of payload.subQuestions.slice(0, 4)) { const k = keywords(sub, 4).join(" "); if (k) out.push({ text: k, language: langs[0] ?? "en" }); }
    } else {
      const distinct = base.filter((w) => /^\p{Lu}/u.test(w) || /^\d+$/.test(w) || w.length >= 8);
      for (const w of distinct.slice(0, 3)) for (const l of langs) out.push({ text: w, language: l });
    }
    const tried = new Set(failed.map((q) => q.text.toLowerCase()));
    return out.filter((q) => q.text && !tried.has(q.text.toLowerCase()));
  };

  const search = async (queries: ResearchQuery[], round: number) => {
    const fresh = queries.filter((q) => { const k = `${q.language ?? ""}|${q.text.toLowerCase()}`; if (usedQueries.has(k)) return false; usedQueries.add(k); return true; });
    if (!fresh.length) return;
    progress.phase = "searching";
    emit(true, `${fresh.length} searches`);
    const roles = new Set(["web", "reference"]);
    if (round > 1 || /histor|geschicht|jahrhundert|century|archiv/i.test(payload.question)) roles.add("archive");
    if (round > 1 || /stud|research|forschung|wissenschaft|science/i.test(payload.question)) roles.add("scholarly");
    let added = await runSearches(fresh, usable(roles));
    if (added < 10) added += await runSearches(fresh, usable(new Set(["scholarly", "archive"])).filter((p) => !roles.has(p.role ?? "web")));
    for (let attempt = 1; attempt <= 2 && added < 10 && !signal.aborted; attempt++) {
      const alt = alternatives(fresh, attempt).filter((q) => { const k = `${q.language ?? ""}|${q.text.toLowerCase()}`; if (usedQueries.has(k)) return false; usedQueries.add(k); return true; });
      if (!alt.length) continue;
      emit(true, `Too few results – trying ${alt.length} alternative searches`);
      added += await runSearches(alt, usable(new Set(["web", "reference", "scholarly", "archive"])));
    }
  };

  const robotsFor = (url: string) => {
    const origin = new URL(url).origin;
    let p = robots.get(origin);
    if (!p) {
      p = (async () => {
        try {
          const r = await deps.fetchPage(origin + "/robots.txt", signal);
          if (r.status >= 200 && r.status < 300) return RobotsRules.parse(r.body.slice(0, 500_000));
          if (r.status >= 400 && r.status < 500) return RobotsRules.allowAll;
          return RobotsRules.disallowAll;
        } catch { return RobotsRules.disallowAll; }
      })();
      robots.set(origin, p);
    }
    return p;
  };

  const next = (): FrontierItem | number | null => {
    if (!frontier.length) return null;
    const now = Date.now();
    let soonest = Infinity;
    const scan = Math.min(frontier.length, 500);
    for (let i = 0; i < scan; i++) {
      const it = frontier[i]!;
      if ((hostCount.get(it.host) ?? 0) >= perHostCap) continue;
      const t = hostNext.get(it.host) ?? 0;
      if (t <= now) {
        frontier.splice(i, 1);
        hostNext.set(it.host, now + deps.minHostIntervalMs);
        hostCount.set(it.host, (hostCount.get(it.host) ?? 0) + 1);
        return it;
      }
      soonest = Math.min(soonest, t - now);
    }
    if (soonest === Infinity) { frontier = frontier.filter((f) => (hostCount.get(f.host) ?? 0) < perHostCap); return frontier.length ? 50 : null; }
    return soonest;
  };

  const processItem = async (item: FrontierItem) => {
    const rules = await robotsFor(item.url);
    if (!rules.allows(item.url)) { progress.skipped++; return; }
    if (rules.crawlDelay) hostNext.set(item.host, Date.now() + Math.min(10, rules.crawlDelay) * 1000);
    const started = Date.now();
    let page: FetchResult | null = null;
    for (let attempt = 0; attempt < 3; attempt++) {
      try {
        page = await deps.fetchPage(item.url, signal);
        if ([429, 500, 502, 503, 504].includes(page.status) && attempt < 2) { await sleep(Math.min(10, page.retryAfter ?? attempt + 1) * 1000); continue; }
        break;
      } catch { if (attempt >= 1 || signal.aborted) { page = null; break; } await sleep(1500); }
    }
    log.push({ ok: !!page && page.status < 400, ms: Date.now() - started });
    if (log.length > 60) log.shift();
    if (log.length >= 12 && log.length % 6 === 0) {
      const w = log.slice(-24), err = w.filter((x) => !x.ok).length / w.length, ms = w.reduce((a, x) => a + x.ms, 0) / w.length;
      if (err > 0.3 || ms > 8000) concurrency = Math.max(2, concurrency - 2);
      else if (err < 0.1 && ms < 4000) concurrency = Math.min(deps.concurrency, concurrency + 2);
    }
    if (!page || page.status >= 400 || page.status === 415) { if (page?.status === 415 || page?.status === 413) progress.skipped++; else progress.failed++; return; }
    if (!page.body) { progress.skipped++; return; }
    progress.fetched++;
    const ex = page.contentType.includes("text/plain")
      ? { title: new URL(page.url).pathname, text: page.body.slice(0, 250_000), links: [] as { url: string; text: string }[], published: undefined, language: undefined }
      : extractHtml(page.body, page.url);
    if (ex.text.length < 200) { progress.skipped++; return; }
    const h = simhash(ex.text);
    if (hashes.some((x) => hamming(x, h) <= 3)) { progress.duplicates++; novelty.push(false); return; }
    hashes.push(h);
    const ps = passages(ex.text).map((text) => { const terms = tokens(text); return { text, terms, best: coverage(queryTerms, terms) }; })
      .sort((a, b) => b.best - a.best).slice(0, 10);
    if (!ps.length) return;
    progress.analyzed++;
    const best = ps[0]?.best ?? 0;
    novelty.push(best >= 0.5);
    if (novelty.length > 30) novelty.shift();
    const host = new URL(page.url).hostname;
    docs.push({ url: page.url, title: ex.title.slice(0, 300), domain: registrableDomain(host), published: ex.published, language: ex.language, textLength: ex.text.length, passages: ps });
    if (item.depth < payload.linkDepth && best >= 0.4) {
      let added = 0;
      for (const l of ex.links) {
        if (added >= 25) break;
        const cov = coverage(queryTerms, tokens(`${l.text} ${new URL(l.url).pathname}`));
        if (cov >= 0.25 && addUrl(l.url, 0.2 + cov * 0.6 + best * 0.3 - item.depth * 0.1, item.depth + 1)) added++;
      }
    }
  };

  const crawl = async (target: number) => {
    progress.phase = "fetching";
    emit(true);
    const worker = async (index: number) => {
      for (;;) {
        if (signal.aborted || Date.now() > deadline) return;
        if (deps.isPaused && (await deps.isPaused())) {
          progress.phase = "paused"; emit(true);
          while (deps.isPaused && (await deps.isPaused()) && !signal.aborted) await sleep(500);
          progress.phase = "fetching";
        }
        if (progress.fetched + active >= target) return;
        if (index >= concurrency) { if (!frontier.length && !active) return; await sleep(200); continue; }
        const it = next();
        if (it === null) { if (!active) return; await sleep(200); continue; }
        if (typeof it === "number") { await sleep(Math.max(50, Math.min(1000, it))); continue; }
        active++;
        progress.activeWorkers = active;
        progress.current = [it.url, ...progress.current].slice(0, 6);
        emit();
        try { await processItem(it); } finally {
          active--;
          progress.activeWorkers = active;
          progress.current = progress.current.filter((u) => u !== it.url);
          emit();
        }
      }
    };
    await Promise.all(Array.from({ length: deps.concurrency }, (_, i) => worker(i)));
  };

  const coverageByQuestion = () => subTerms.map((t) => new Set(docs.filter((d) => d.passages.some((p) => coverage(t, p.terms) >= 0.5)).map((d) => d.domain)).size);

  let stopReason = "";
  let queries = payload.queries;
  const rounds = Math.max(1, payload.maxRounds);
  for (let round = 1; round <= rounds; round++) {
    if (signal.aborted || Date.now() > deadline) break;
    await search(queries, round);
    const target = round === rounds ? payload.maxPages : Math.max(Math.min(payload.maxPages, 10), Math.floor(payload.maxPages * round / rounds));
    await crawl(target);
    if (signal.aborted) break;
    if (progress.fetched >= payload.maxPages) { stopReason = "Page limit reached"; break; }
    if (Date.now() > deadline) { stopReason = "Time limit reached"; break; }
    const cov = coverageByQuestion();
    const nov = novelty.length ? novelty.filter(Boolean).length / novelty.length : 1;
    emit(true, `Round ${round}: ${progress.fetched} pages read, coverage ${cov.join(" / ")} domains`);
    if (cov.every((c) => c >= payload.minDomains) && (nov < 0.25 || round >= 2)) { stopReason = "Enough independent sources found"; break; }
    if (round === rounds) break;
    // Pseudo-relevance feedback for thin sub-questions.
    progress.phase = "analyzing";
    const followUps: ResearchQuery[] = [];
    payload.subQuestions.forEach((sub, i) => {
      if ((cov[i] ?? 0) >= payload.minDomains) return;
      const base = new Set(tokens(sub));
      const freq = new Map<string, number>();
      for (const d of docs.slice(-300)) for (const p of d.passages.slice(0, 2)) {
        if (coverage([...base], p.terms) < 0.5) continue;
        for (const t of new Set(p.terms)) if (!base.has(t) && t.length > 3 && !/^\d+$/.test(t)) freq.set(t, (freq.get(t) ?? 0) + 1);
      }
      const extra = [...freq.entries()].sort((a, b) => b[1] - a[1]).slice(0, 3).map(([t]) => t);
      const langs = [...new Set(payload.queries.map((q) => q.language ?? undefined))].slice(0, 2);
      for (const lang of langs) followUps.push({ text: [sub, ...extra].join(" "), language: lang ?? null });
    });
    queries = followUps;
    if (!queries.length && !frontier.length) { stopReason = "No further relevant sources"; break; }
  }
  if (!stopReason) stopReason = frontier.length ? "Research plan completed" : "All relevant results processed";

  // Bounded result: best documents with their best passages (the app ranks and cites them).
  const corpus = new Corpus();
  for (const d of docs) for (const p of d.passages) corpus.add(p.terms);
  const ranked = docs.map((d) => ({ d, s: Math.max(0, ...d.passages.map((p) => corpus.score(queryTerms, p.terms))) }))
    .sort((a, b) => b.s - a.s).slice(0, 400);
  progress.phase = "done";
  progress.activeWorkers = 0;
  progress.current = [];
  emit(true, `Finished: ${progress.fetched} pages read, ${docs.length} analysed`);
  return {
    documents: ranked.map(({ d }) => ({ url: d.url, title: d.title, published: d.published, language: d.language, kind: "html", textLength: d.textLength,
      passages: d.passages.slice(0, 4).map((p) => p.text) })),
    progress: { ...progress },
    stopReason,
  };
}
