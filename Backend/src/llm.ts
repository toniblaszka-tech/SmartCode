import type { LlmCompletePayload } from "./schemas.js";

/**
 * Server-side LLM calls for background jobs. Uses ONLY official APIs with API keys
 * configured by the server owner (billed to that key). Consumer subscription credentials
 * are never accepted here.
 */

export interface LlmResult {
  text: string;
  inputTokens: number;
  outputTokens: number;
  estimatedCostUSD: number;
  model: string;
}

/** Conservative USD/MTok estimates by family (used for budget enforcement only). */
export function estimatePricing(model: string): { input: number; output: number } {
  const m = model.toLowerCase();
  if (m.includes("haiku") || m.includes("mini") || m.includes("nano")) return { input: 1, output: 5 };
  if (m.includes("opus") || m.includes("-pro") || /^o\d/.test(m)) return { input: 15, output: 75 };
  return { input: 3, output: 15 };
}

export function estimateCost(model: string, inputTokens: number, outputTokens: number): number {
  const p = estimatePricing(model);
  return (inputTokens / 1e6) * p.input + (outputTokens / 1e6) * p.output;
}

export function estimateInputTokens(payload: LlmCompletePayload): number {
  const chars = (payload.system?.length ?? 0) + payload.messages.reduce((n, m) => n + m.content.length, 0);
  return Math.ceil(chars / 4) + 16 * payload.messages.length;
}

const LEVELS = ["none", "minimal", "low", "medium", "high", "xhigh", "max"] as const;
export type Effort = (typeof LEVELS)[number];

/** Levels a model accepts (providers' documentation, December 2026; same table as Core/ThinkingSupport.swift). Unknown = none. */
export function effortLevels(provider: "openai" | "anthropic", model: string): Effort[] {
  const m = model.toLowerCase();
  const up = (from: Effort, to: Effort): Effort[] => LEVELS.slice(LEVELS.indexOf(from), LEVELS.indexOf(to) + 1);
  if (provider === "anthropic") {
    const v = /^claude-([a-z]+)-(\d+)(?:-(\d{1,2}))?(?:-|$)/.exec(m);
    if (!v) return [];
    const major = Number(v[2]), minor = Number(v[3] ?? 0);
    if (major < 4 || (major === 4 && minor < 6)) return [];
    return major === 4 && minor === 6 ? ["low", "medium", "high", "max"] : up("low", "max");
  }
  if (/deep-research|-chat|^o1-(preview|mini)/.test(m)) return [];
  if (/^o[134]/.test(m)) return up("low", "high");
  const v = /^gpt-(\d+)(?:\.(\d+))?/.exec(m);
  if (!v) return [];
  const major = Number(v[1]), minor = Number(v[2] ?? 0), codex = m.includes("codex"), pro = /-pro(-|$)/.test(m);
  if (major < 5) return [];
  if (major === 5 && minor === 0) return pro ? [] : codex ? up("low", "high") : up("minimal", "high");
  if (major === 5 && minor === 1) return codex ? up("low", m.includes("max") ? "xhigh" : "high") : ["none", ...up("low", "high")];
  if (major === 5) return pro ? up("medium", "xhigh") : [...(codex ? [] : ["none" as const]), ...up("low", minor >= 6 ? "max" : "xhigh")];
  return [...(/luna|terra/.test(m) || (m.includes("sol") && major === 6 && minor === 0) ? ["none" as const] : []), ...up("low", "max")];
}

/** The level to send: the wanted one, else the next lower, else the lowest. undefined = send nothing. */
export function nearestEffort(wanted: Effort | undefined, levels: Effort[]): Effort | undefined {
  if (!wanted || levels.length < 2) return undefined;
  if (levels.includes(wanted)) return wanted;
  const thinking = levels.filter((l) => l !== "none");
  return thinking.filter((l) => LEVELS.indexOf(l) < LEVELS.indexOf(wanted)).at(-1) ?? thinking[0];
}

export interface LlmKeys { anthropic?: string | undefined; openai?: string | undefined }

export async function complete(payload: LlmCompletePayload, keys: LlmKeys, signal: AbortSignal,
                               fetchImpl: typeof fetch = fetch): Promise<LlmResult> {
  const effort = nearestEffort(payload.reasoningEffort, effortLevels(payload.provider, payload.model));
  if (payload.provider === "anthropic") {
    if (!keys.anthropic) throw new Error("ANTHROPIC_API_KEY is not configured on this server");
    const res = await fetchImpl("https://api.anthropic.com/v1/messages", {
      method: "POST",
      signal,
      headers: { "x-api-key": keys.anthropic, "anthropic-version": "2023-06-01", "content-type": "application/json" },
      body: JSON.stringify({ model: payload.model, max_tokens: payload.maxOutputTokens, system: payload.system, messages: payload.messages,
        ...(effort ? { thinking: { type: "adaptive" }, output_config: { effort } } : {}) }),
    });
    const json = (await res.json()) as any;
    if (!res.ok) throw new Error(`Anthropic ${res.status}: ${json?.error?.message ?? "error"}`);
    const text = (json.content ?? []).filter((b: any) => b.type === "text").map((b: any) => b.text).join("");
    const inT = json.usage?.input_tokens ?? 0, outT = json.usage?.output_tokens ?? 0;
    return { text, inputTokens: inT, outputTokens: outT, estimatedCostUSD: estimateCost(payload.model, inT, outT), model: payload.model };
  }
  if (!keys.openai) throw new Error("OPENAI_API_KEY is not configured on this server");
  const res = await fetchImpl("https://api.openai.com/v1/responses", {
    method: "POST",
    signal,
    headers: { authorization: `Bearer ${keys.openai}`, "content-type": "application/json" },
    body: JSON.stringify({
      model: payload.model,
      instructions: payload.system,
      max_output_tokens: payload.maxOutputTokens,
      store: false,
      input: payload.messages.map((m) => ({ role: m.role, content: m.content })),
      ...(effort ? { reasoning: { effort } } : {}),
    }),
  });
  const json = (await res.json()) as any;
  if (!res.ok) throw new Error(`OpenAI ${res.status}: ${json?.error?.message ?? "error"}`);
  const text = json.output_text ?? (json.output ?? []).flatMap((o: any) => o.content ?? []).filter((c: any) => c.type === "output_text").map((c: any) => c.text).join("");
  const inT = json.usage?.input_tokens ?? 0, outT = json.usage?.output_tokens ?? 0;
  return { text, inputTokens: inT, outputTokens: outT, estimatedCostUSD: estimateCost(payload.model, inT, outT), model: payload.model };
}
