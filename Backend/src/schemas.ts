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
  /** Thinking level (same names as in the app). A level the model does not have becomes the next lower one it has. */
  reasoningEffort: z.enum(["none", "minimal", "low", "medium", "high", "xhigh", "max"]).optional(),
  /** Hard cost cap for this job (USD). */
  maxCostUSD: z.number().min(0).max(100).default(1),
});

export const researchCrawlPayload = z.object({
  question: z.string().min(1).max(8_000),
  subQuestions: z.array(z.string().max(500)).max(12).default([]),
  queries: z.array(z.object({ text: z.string().min(1).max(400), language: z.string().max(12).nullish() })).min(1).max(60),
  maxPages: z.number().int().min(1).max(10_000).default(1_000),
  maxSeconds: z.number().int().min(10).max(4 * 3600).default(1_200),
  maxRounds: z.number().int().min(1).max(8).default(4),
  linkDepth: z.number().int().min(0).max(4).default(2),
  minDomains: z.number().int().min(1).max(20).default(4),
  searchPagesPerQuery: z.number().int().min(1).max(10).default(3),
});

/** Blender AI: run an AI-written bpy script on the server's Blender and export/render the scene. */
export const blenderExportFormats = ["glb", "blend", "fbx", "usdz", "obj", "stl", "png", "mp4"] as const;
export const blenderRunPayload = z.object({
  /** bpy script (checked by validator.py before it runs). Empty = only export/render the base model. */
  script: z.string().max(200_000).default(""),
  /** Continue from the .blend of an earlier job on this server (edits). */
  baseJobId: z.string().uuid().optional(),
  /** Or send the .blend (base64, at most ~8 MB). */
  baseBlend: z.string().max(11_200_000).optional(),
  exports: z.array(z.enum(blenderExportFormats)).min(1).max(8).default(["glb", "blend"]),
  quality: z.enum(["draft", "standard", "high"]).default("standard"),
  timeoutSeconds: z.number().int().min(10).max(1_800).default(300),
}).refine((p) => p.script.trim().length > 0 || p.baseJobId || p.baseBlend, "script or base model required");

export const createJobBody = z.discriminatedUnion("type", [
  z.object({ type: z.literal("sandbox.exec"), payload: sandboxExecPayload }),
  z.object({ type: z.literal("llm.complete"), payload: llmCompletePayload }),
  z.object({ type: z.literal("research.crawl"), payload: researchCrawlPayload }),
  z.object({ type: z.literal("blender.run"), payload: blenderRunPayload }),
]);

export type CreateJob = z.infer<typeof createJobBody>;
export type SandboxExecPayload = z.infer<typeof sandboxExecPayload>;
export type LlmCompletePayload = z.infer<typeof llmCompletePayload>;
export type ResearchCrawlPayload = z.infer<typeof researchCrawlPayload>;
export type BlenderRunPayload = z.infer<typeof blenderRunPayload>;
/** "server.ssh" is internal: only the Server Connect routes create it (never the public job API). */
export type JobType = CreateJob["type"] | "server.ssh";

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
