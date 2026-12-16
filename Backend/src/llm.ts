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

export interface LlmKeys { anthropic?: string | undefined; openai?: string | undefined }

export async function complete(payload: LlmCompletePayload, keys: LlmKeys, signal: AbortSignal,
                               fetchImpl: typeof fetch = fetch): Promise<LlmResult> {
  if (payload.provider === "anthropic") {
    if (!keys.anthropic) throw new Error("ANTHROPIC_API_KEY is not configured on this server");
    const res = await fetchImpl("https://api.anthropic.com/v1/messages", {
      method: "POST",
      signal,
      headers: { "x-api-key": keys.anthropic, "anthropic-version": "2023-06-01", "content-type": "application/json" },
      body: JSON.stringify({ model: payload.model, max_tokens: payload.maxOutputTokens, system: payload.system, messages: payload.messages }),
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
    }),
  });
  const json = (await res.json()) as any;
  if (!res.ok) throw new Error(`OpenAI ${res.status}: ${json?.error?.message ?? "error"}`);
  const text = json.output_text ?? (json.output ?? []).flatMap((o: any) => o.content ?? []).filter((c: any) => c.type === "output_text").map((c: any) => c.text).join("");
  const inT = json.usage?.input_tokens ?? 0, outT = json.usage?.output_tokens ?? 0;
  return { text, inputTokens: inT, outputTokens: outT, estimatedCostUSD: estimateCost(payload.model, inT, outT), model: payload.model };
}
