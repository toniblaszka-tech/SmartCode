import { z } from "zod";
import { sanitizeRelativePath } from "./security.js";

const MAX_TOTAL_FILE_BYTES = 10 * 1024 * 1024;

const fileSchema = z.object({
  path: z.string().min(1).max(240).refine((p) => sanitizeRelativePath(p) !== null, "invalid path"),
  content: z.string().max(2 * 1024 * 1024),
});

export const sandboxExecPayload = z
  .object({
    image: z.string().min(1).max(200),
    commands: z.array(z.string().min(1).max(4000)).min(1).max(20),
    files: z.array(fileSchema).max(500).default([]),
    timeoutSeconds: z.number().int().min(5).max(7200).default(300),
  })
  .refine((p) => p.files.reduce((n, f) => n + Buffer.byteLength(f.content), 0) <= MAX_TOTAL_FILE_BYTES, "files too large");

export const llmCompletePayload = z.object({
  provider: z.enum(["anthropic", "openai"]),
  model: z.string().min(1).max(200),
  system: z.string().max(100_000).optional(),
  messages: z
    .array(z.object({ role: z.enum(["user", "assistant"]), content: z.string().min(1).max(400_000) }))
    .min(1)
    .max(200),
  maxOutputTokens: z.number().int().min(1).max(32_000).default(4_000),
  /** Hard cost cap for this job (USD). */
  maxCostUSD: z.number().min(0).max(100).default(1),
});

export const createJobBody = z.discriminatedUnion("type", [
  z.object({ type: z.literal("sandbox.exec"), payload: sandboxExecPayload }),
  z.object({ type: z.literal("llm.complete"), payload: llmCompletePayload }),
]);

export type CreateJob = z.infer<typeof createJobBody>;
export type SandboxExecPayload = z.infer<typeof sandboxExecPayload>;
export type LlmCompletePayload = z.infer<typeof llmCompletePayload>;
export type JobType = CreateJob["type"];

export type JobStatus = "waiting" | "active" | "completed" | "failed" | "cancelled";

export interface JobRecord {
  id: string;
  type: JobType;
  status: JobStatus;
  progress: number;
  error: string | null;
  result: unknown;
  createdAt: string;
  updatedAt: string;
}
