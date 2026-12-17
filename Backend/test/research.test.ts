import { describe, expect, it } from "vitest";
import {
  RobotsRules, extractHtml, hamming, isAllowedUrl, isPrivateAddress, normalizeUrl, registrableDomain, runCrawl, simhash, tokens,
  Corpus, type FetchResult, type SearchProvider,
} from "../src/research.js";
import { CancelRegistry, createProcessor } from "../src/processor.js";
import { MemoryBus, MemoryStore } from "./fakes.js";

const page = (title: string, body: string, links = "") =>
  `<html lang="en"><head><title>${title}</title></head><body><nav>Menu</nav><script>evil()</script><article>${body}${links}</article></body></html>`;

const ARTICLE = page("Solar record", `
  <p>Germany installed a record solar capacity of 16 gigawatts in 2024 according to the federal network agency.</p>
  <p>Rooftop systems and large solar parks drove the expansion of solar capacity across Germany during the whole year.</p>`,
  `<a href="/deep">solar capacity details germany</a><a href="/private/x">solar capacity germany private</a>`);

function web(): { fetchPage: (url: string) => Promise<FetchResult>; requested: string[] } {
  const pages: Record<string, FetchResult> = {
    "https://a.example.com/robots.txt": { url: "", status: 200, contentType: "text/plain", body: "User-agent: *\nDisallow: /private" },
    "https://a.example.com/article": { url: "https://a.example.com/article", status: 200, contentType: "text/html", body: ARTICLE },
    "https://c.example.net/copy": { url: "https://c.example.net/copy", status: 200, contentType: "text/html", body: ARTICLE },
    "https://a.example.com/deep": { url: "https://a.example.com/deep", status: 200, contentType: "text/html", body: page("Deep", `
      <p>Detailed statistics show that solar capacity in Germany reached more than 99 gigawatts at the end of 2024.</p>
      <p>Most of the new solar capacity in Germany in 2024 was built in Bavaria and Baden-Württemberg according to data.</p>`) },
    "https://b.example.org/report": { url: "https://b.example.org/report", status: 200, contentType: "text/html", body: page("Report", `
      <p>In 2024 Germany installed solar capacity of 16 gigawatts, the federal network agency reported in January.</p>
      <p>The solar capacity record in Germany was driven by rooftop systems and large parks in many federal states.</p>`) },
  };
  const requested: string[] = [];
  return {
    requested,
    fetchPage: async (url: string) => { requested.push(url); return pages[url] ?? { url, status: 404, contentType: "text/plain", body: "" }; },
  };
}

const stubProvider = (urls: string[]): SearchProvider => ({
  id: "stub", name: "Stub", maxPage: 0, minIntervalMs: 0,
  search: async () => urls.map((url, rank) => ({ url, title: "solar capacity germany", snippet: "2024", rank })),
});

const payload = {
  question: "How much solar capacity did Germany install in 2024?", subQuestions: ["solar capacity germany 2024"],
  queries: [{ text: "solar capacity germany 2024", language: "en" }], maxPages: 20, maxSeconds: 60, maxRounds: 2, linkDepth: 1,
  minDomains: 3, searchPagesPerQuery: 1,
};

describe("research helpers", () => {
  it("normalises URLs and removes tracking parameters", () => {
    expect(normalizeUrl("HTTPS://Example.com/a/?utm_source=x&b=2&a=1#f")).toBe("https://example.com/a?a=1&b=2");
    expect(registrableDomain("news.bbc.co.uk")).toBe("bbc.co.uk");
  });

  it("blocks private and local targets", () => {
    for (const u of ["http://localhost/", "http://127.0.0.1/", "http://10.1.2.3/", "http://169.254.169.254/", "http://[::1]/", "http://nas.local/", "https://x.com:8443/", "ftp://x.com/"]) {
      expect(isAllowedUrl(u), u).toBe(false);
    }
    expect(isAllowedUrl("https://www.destatis.de/")).toBe(true);
    expect(isPrivateAddress("192.168.0.10")).toBe(true);
    expect(isPrivateAddress("8.8.8.8")).toBe(false);
  });

  it("parses robots.txt with longest match", () => {
    const r = RobotsRules.parse("User-agent: *\nDisallow: /private\nAllow: /private/open\nDisallow: /*.json$\nCrawl-delay: 3");
    expect(r.allows("https://x.com/private/a")).toBe(false);
    expect(r.allows("https://x.com/private/open/a")).toBe(true);
    expect(r.allows("https://x.com/a.json")).toBe(false);
    expect(r.crawlDelay).toBe(3);
  });

  it("extracts readable text, metadata and links", () => {
    const e = extractHtml(ARTICLE, "https://a.example.com/article");
    expect(e.title).toBe("Solar record");
    expect(e.language).toBe("en");
    expect(e.text).toContain("16 gigawatts");
    expect(e.text).not.toContain("evil");
    expect(e.links.map((l) => l.url)).toContain("https://a.example.com/deep");
  });

  it("detects near duplicates and ranks relevant passages", () => {
    expect(hamming(simhash(ARTICLE), simhash(ARTICLE))).toBe(0);
    const c = new Corpus();
    const a = tokens("solar capacity germany grew"), b = tokens("football season spain");
    c.add(a); c.add(b);
    expect(c.score(tokens("solar germany"), a)).toBeGreaterThan(c.score(tokens("solar germany"), b));
  });
});

describe("runCrawl", () => {
  it("crawls with robots, dedup, link following and real counters", async () => {
    const w = web();
    const events: number[] = [];
    const r = await runCrawl(payload, {
      providers: [stubProvider(["https://a.example.com/article?utm_source=x", "https://b.example.org/report", "https://c.example.net/copy",
        "https://a.example.com/private/report", "http://192.168.1.1/admin"])],
      fetchPage: w.fetchPage, concurrency: 3, minHostIntervalMs: 0, sleep: async () => {},
    }, new AbortController().signal, (p) => events.push(p.fetched));

    expect(w.requested.some((u) => u.includes("/private"))).toBe(false);
    expect(w.requested.some((u) => u.includes("192.168"))).toBe(false);
    expect(w.requested).toContain("https://a.example.com/deep");
    expect(r.progress.duplicates).toBe(1);
    expect(r.progress.fetched).toBe(4);
    expect(r.progress.skipped).toBeGreaterThanOrEqual(1);
    expect(r.documents.length).toBe(3);
    expect(r.documents.every((d) => d.passages.length > 0)).toBe(true);
    expect(r.stopReason).not.toBe("");
    expect(events.length).toBeGreaterThan(0);
  });

  it("stops when cancelled", async () => {
    const ac = new AbortController();
    ac.abort();
    const r = await runCrawl(payload, { providers: [stubProvider(["https://a.example.com/article"])], fetchPage: web().fetchPage,
      concurrency: 2, minHostIntervalMs: 0, sleep: async () => {} }, ac.signal, () => {});
    expect(r.progress.fetched).toBe(0);
  });
});

describe("research.crawl job", () => {
  it("runs through the processor and stores the result with progress events", async () => {
    const store = new MemoryStore();
    const bus = new MemoryBus();
    const w = web();
    const job = await store.create("research.crawl", payload);
    const process = createProcessor({
      config: { SANDBOX_RUNTIME: "disabled", LLM_DAILY_BUDGET_USD: 0 }, store, bus, llmKeys: {},
      sandbox: { run: async () => { throw new Error("unused"); } },
      research: { providers: [stubProvider(["https://a.example.com/article", "https://b.example.org/report"])], concurrency: 2, maxPages: 50,
        minHostIntervalMs: 0, fetchPage: w.fetchPage, sleep: async () => {} },
    }, new CancelRegistry());
    await process(job.id);
    const done = await store.get(job.id);
    expect(done?.status).toBe("completed");
    const result = done?.result as { documents: unknown[]; progress: { fetched: number } };
    expect(result.progress.fetched).toBeGreaterThanOrEqual(2);
    expect((await store.events(job.id)).some((e) => e.kind === "research")).toBe(true);
  });

  it("fails clearly when DeepSearch is disabled", async () => {
    const store = new MemoryStore();
    const job = await store.create("research.crawl", payload);
    const process = createProcessor({ config: { SANDBOX_RUNTIME: "disabled", LLM_DAILY_BUDGET_USD: 0 }, store, bus: new MemoryBus(), llmKeys: {},
      sandbox: { run: async () => { throw new Error("unused"); } } }, new CancelRegistry());
    await process(job.id);
    expect((await store.get(job.id))?.error).toContain("disabled");
  });
});

describe("fallback, classification and expansion", () => {
  it("classifies provider failures and still uses the working provider", async () => {
    const { SearchFailure } = await import("../src/research.js");
    const w = web();
    const broken: SearchProvider = { id: "brave", name: "Brave", role: "web", maxPage: 0, minIntervalMs: 0,
      search: async () => { throw new SearchFailure("invalidKey", "search API key rejected", 401); } };
    const wiki: SearchProvider = { ...stubProvider(["https://a.example.com/article", "https://b.example.org/report"]), id: "wikipedia", role: "reference" };
    const r = await runCrawl(payload, { providers: [broken, wiki], fetchPage: w.fetchPage, concurrency: 2, minHostIntervalMs: 0, sleep: async () => {} },
      new AbortController().signal, () => {});
    const st = r.progress.providerStatus ?? [];
    expect(st.find((s) => s.id === "brave")?.state).toBe("invalidKey");
    expect(st.find((s) => s.id === "brave")?.lastHTTPStatus).toBe(401);
    expect(st.find((s) => s.id === "wikipedia")?.state).toBe("ok");
    expect(r.progress.fetched).toBeGreaterThan(0);
  });

  it("tries alternative keyword searches when nothing matches", async () => {
    const queries: string[] = [];
    const picky: SearchProvider = { id: "wikipedia", name: "Wikipedia", role: "reference", maxPage: 0, minIntervalMs: 0,
      search: async (q) => { queries.push(q); return q.split(" ").length <= 1 ? [{ url: "https://a.example.com/article", title: "solar", snippet: "", rank: 0 }] : []; } };
    const r = await runCrawl({ ...payload, question: "How much solar capacity did Germany install in 2024?", queries: [{ text: "solar capacity germany install 2024", language: "en" }] },
      { providers: [picky], fetchPage: web().fetchPage, concurrency: 2, minHostIntervalMs: 0, sleep: async () => {} }, new AbortController().signal, () => {});
    expect(queries.some((q) => q.split(" ").length === 1)).toBe(true);
    expect(r.progress.discovered).toBeGreaterThan(0);
  });

  it("extracts keywords instead of whole questions", async () => {
    const { keywords } = await import("../src/research.js");
    const k = keywords("Wann wurde der Kölner Dom fertiggestellt?", 6);
    expect(k).toContain("Kölner");
    expect(k).not.toContain("Wann");
  });

  it("does not match foreign robots groups by substring", () => {
    expect(RobotsRules.parse("User-agent: research\nDisallow: /\n\nUser-agent: *\nAllow: /").allows("https://x.org/a")).toBe(true);
  });
});

describe.skipIf(process.env.LIVE_RESEARCH !== "1")("live research (real APIs)", () => {
  it("finds and reads real pages via Wikipedia, OpenAlex and the Internet Archive", async () => {
    const { providersFromEnv } = await import("../src/research.js");
    const r = await runCrawl({ question: "Wann wurde der Kölner Dom fertiggestellt?", subQuestions: ["Kölner Dom Fertigstellung"],
      queries: [{ text: "Kölner Dom Fertigstellung", language: "de" }, { text: "Cologne Cathedral completion", language: "en" }],
      maxPages: 15, maxSeconds: 90, maxRounds: 2, linkDepth: 1, minDomains: 2, searchPagesPerQuery: 1 },
      { providers: providersFromEnv({}), fetchPage: (u, s) => import("../src/research.js").then((m) => m.safeFetch(u, s)), concurrency: 6, minHostIntervalMs: 1000 },
      new AbortController().signal, () => {});
    console.log(`LIVE-RESEARCH backend discovered=${r.progress.discovered} fetched=${r.progress.fetched} documents=${r.documents.length} providers=${JSON.stringify(r.progress.providerStatus?.map((p) => [p.name, p.state, p.hits]))}`);
    expect(r.progress.fetched).toBeGreaterThan(0);
    expect(r.documents.length).toBeGreaterThan(0);
  }, 120_000);
});
