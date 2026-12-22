// The thinking level of a server job must arrive at the provider – with a value the model accepts, or not at all.
import { describe, expect, it } from "vitest";
import { complete, effortLevels, nearestEffort, type Effort } from "../src/llm.js";
import { llmCompletePayload } from "../src/schemas.js";

const send = async (provider: "openai" | "anthropic", model: string, reasoningEffort?: Effort) => {
  let body: Record<string, any> = {};
  const http = (async (_u: unknown, init: RequestInit) => {
    body = JSON.parse(String(init.body));
    return new Response(JSON.stringify(provider === "openai" ? { output_text: "ok", usage: {} } : { content: [{ type: "text", text: "ok" }], usage: {} }), { status: 200 });
  }) as unknown as typeof fetch;
  const payload = llmCompletePayload.parse({ provider, model, messages: [{ role: "user", content: "Hi" }], ...(reasoningEffort ? { reasoningEffort } : {}) });
  const r = await complete(payload, { openai: "k", anthropic: "k" }, new AbortController().signal, http);
  expect(r.text).toBe("ok");
  return body;
};

describe("thinking level of server jobs", () => {
  it("sends supported levels, lowers unsupported ones and leaves other models alone", async () => {
    expect((await send("openai", "gpt-6.3-astra", "max")).reasoning).toEqual({ effort: "max" });
    expect((await send("openai", "gpt-6.3-astra", "none")).reasoning).toEqual({ effort: "low" });
    expect((await send("openai", "gpt-5.6", "none")).reasoning).toEqual({ effort: "none" });
    expect((await send("openai", "gpt-5.4", "max")).reasoning).toEqual({ effort: "xhigh" });
    expect((await send("openai", "gpt-4.1", "high")).reasoning).toBeUndefined();
    expect((await send("openai", "gpt-6.3-astra")).reasoning).toBeUndefined();
    const claude = await send("anthropic", "claude-sonnet-4-6", "xhigh");
    expect(claude.output_config).toEqual({ effort: "high" });
    expect(claude.thinking).toEqual({ type: "adaptive" });
    expect((await send("anthropic", "claude-opus-5-6", "max")).output_config).toEqual({ effort: "max" });
    const old = await send("anthropic", "claude-haiku-4-5-20251001", "high");
    expect(old.output_config).toBeUndefined(); expect(old.thinking).toBeUndefined();
  });
  it("rejects unknown levels before anything is sent", () => {
    expect(llmCompletePayload.safeParse({ provider: "openai", model: "x", messages: [{ role: "user", content: "Hi" }], reasoningEffort: "ultra" }).success).toBe(false);
    expect(effortLevels("openai", "gpt-5-pro")).toEqual([]);
    expect(nearestEffort("low", ["medium", "high"])).toBe("medium");
  });
});
