import { z } from "zod";

const csv = (s: string | undefined) => (s ?? "").split(",").map((x) => x.trim()).filter(Boolean);

const schema = z.object({
  NODE_ENV: z.enum(["development", "production", "test"]).default("production"),
  ROLE: z.enum(["api", "worker", "all"]).default("all"),
  HOST: z.string().default("0.0.0.0"),
  PORT: z.coerce.number().int().min(1).max(65535).default(8787),
  DATABASE_URL: z.string().url(),
  REDIS_URL: z.string().url(),
  /** Comma-separated SHA-256 hex hashes of allowed bearer tokens (never the tokens themselves). */
  WORKER_TOKEN_HASHES: z.string().min(64, "Set WORKER_TOKEN_HASHES (npm run token:create)"),
  DATA_DIR: z.string().default("/var/lib/smartcode"),
  WORKER_CONCURRENCY: z.coerce.number().int().min(1).max(32).default(2),
  SANDBOX_RUNTIME: z.enum(["docker", "disabled"]).default("docker"),
  SANDBOX_ALLOWED_IMAGES: z.string().default("node:22-alpine,python:3.12-alpine,alpine:3.20"),
  SANDBOX_MEMORY: z.string().default("1g"),
  SANDBOX_CPUS: z.string().default("1"),
  SANDBOX_MAX_SECONDS: z.coerce.number().int().min(10).max(7200).default(1800),
  RATE_LIMIT_PER_MINUTE: z.coerce.number().int().min(1).default(120),
  /** Optional: API keys for server-side LLM jobs. Billed to the key owner. */
  ANTHROPIC_API_KEY: z.string().optional(),
  OPENAI_API_KEY: z.string().optional(),
  LLM_DAILY_BUDGET_USD: z.coerce.number().min(0).default(0),
});

export type Config = z.infer<typeof schema> & {
  tokenHashes: string[];
  allowedImages: string[];
};

export function loadConfig(env: NodeJS.ProcessEnv = process.env): Config {
  const parsed = schema.safeParse(env);
  if (!parsed.success) {
    const issues = parsed.error.issues.map((i) => `${i.path.join(".")}: ${i.message}`).join("; ");
    throw new Error(`Invalid configuration: ${issues}`);
  }
  const tokenHashes = csv(parsed.data.WORKER_TOKEN_HASHES).map((h) => h.toLowerCase());
  for (const h of tokenHashes) {
    if (!/^[0-9a-f]{64}$/.test(h)) throw new Error("WORKER_TOKEN_HASHES must contain SHA-256 hex digests");
  }
  return { ...parsed.data, tokenHashes, allowedImages: csv(parsed.data.SANDBOX_ALLOWED_IMAGES) };
}

export const VERSION = "1.0.0";
