import { z } from "zod";

const csv = (s: string | undefined) => (s ?? "").split(",").map((x) => x.trim()).filter(Boolean);

const schema = z.object({
  NODE_ENV: z.enum(["development", "production", "test"]).default("production"),
  ROLE: z.enum(["api", "worker", "all"]).default("all"),
  HOST: z.string().default("0.0.0.0"),
  /** Behind a reverse proxy (Caddy): trust X-Forwarded-For from these addresses/CIDRs so rate limits see real clients. */
  TRUST_PROXY: z.string().optional(),
  PORT: z.coerce.number().int().min(1).max(65535).default(8787),
  DATABASE_URL: z.string().url(),
  /** Optional: without Redis the server runs accounts + sync + web app only (no job queue). */
  REDIS_URL: z.string().url().optional(),
  /** Comma-separated SHA-256 hex hashes of allowed worker bearer tokens (never the tokens themselves). */
  WORKER_TOKEN_HASHES: z.string().default(""),
  /** SmartCode accounts: who may register. first-user-only = only the owner's account. */
  REGISTRATION: z.enum(["open", "first-user-only", "closed"]).default("first-user-only"),
  SESSION_DAYS: z.coerce.number().int().min(1).max(365).default(90),
  /** Lifetime of access tokens; the app renews them with its refresh token. */
  ACCESS_TOKEN_MINUTES: z.coerce.number().int().min(5).max(24 * 60).default(60),
  /** 64 hex characters; encrypts two-factor secrets. Without it a key file is created in DATA_DIR/keys. */
  DATA_ENCRYPTION_KEY: z.string().regex(/^[0-9a-fA-F]{64}$/).optional(),
  /** Secure Vault key ring "id:64hex[,id:64hex]" (last = current). Unset: DATA_DIR/keys/vault.json is created. */
  VAULT_KEYS: z.string().optional(),
  /** Cloud storage per account (synced projects, files, settings …). */
  SYNC_QUOTA_MB: z.coerce.number().int().min(10).max(1_000_000).default(1024),
  /** Accounts that never confirmed their e-mail are deleted after this many days. */
  UNVERIFIED_DAYS: z.coerce.number().int().min(1).max(90).default(7),
  /** Transactional e-mail (verification, password reset): none | resend | brevo | smtp. */
  MAIL_PROVIDER: z.enum(["none", "resend", "brevo", "smtp", "capture"]).default("none"),
  MAIL_API_KEY: z.string().optional(),
  MAIL_FROM: z.string().optional(),
  SMTP_URL: z.string().optional(),
  /** "Sign in with Google": OAuth client of type "Web application" (redirect URI: PUBLIC_URL/auth/google/callback). */
  GOOGLE_CLIENT_ID: z.string().optional(),
  GOOGLE_CLIENT_SECRET: z.string().optional(),
  /** "Sign in with GitHub": OAuth app (callback URL: PUBLIC_URL/auth/github/callback). Can also be set in the app. */
  GITHUB_CLIENT_ID: z.string().optional(),
  GITHUB_CLIENT_SECRET: z.string().optional(),
  /** "Sign in with Discord": OAuth2 application (redirect: PUBLIC_URL/auth/discord/callback). Can also be set in the app. */
  DISCORD_CLIENT_ID: z.string().optional(),
  DISCORD_CLIENT_SECRET: z.string().optional(),
  /** Server Connect: also allow private/loopback target addresses (tests, LAN setups). Default: public addresses only. */
  SERVER_CONNECT_ALLOW_PRIVATE: z.enum(["true", "false"]).default("false"),
  /** Folder with host.json from deploy/security-check.sh (mounted read-only). */
  HOST_STATUS_DIR: z.string().optional(),
  /** Result of the last security scan on GitHub, shown in the Security Center. */
  SECURITY_REPORT_URL: z.string().url().default("https://raw.githubusercontent.com/toniblaszka-tech/SmartCode/ci-security/security.json"),
  /** Release (git commit) of this build, set by deploy.sh; shown in /v1/diagnostics. */
  SMARTCODE_RELEASE: z.string().optional(),
  /** "Sign in with Apple": bundle id of the iOS app (audience of Apple's identity tokens). */
  APPLE_BUNDLE_ID: z.string().optional(),
  /** URL scheme of the iOS app for returning from the Google sign-in. */
  APP_URL_SCHEME: z.string().regex(/^[a-z][a-z0-9+.-]*$/).default("smartcode"),
  /** Public HTTPS base URL of this server, used in e-mail links (e.g. https://api.example.com). */
  PUBLIC_URL: z.string().url().optional(),
  /** "true": the beta administration and the Security Center also need a fresh second factor (15 minutes per session). Default: the role decides. */
  ADMIN_SECOND_FACTOR: z.enum(["true", "false"]).default("false"),
  ACCOUNTS_ENABLED: z.enum(["true", "false"]).default("true"),
  DATA_DIR: z.string().default("/var/lib/smartcode"),
  /** Readable copy of every user's data in DATA_DIR/users/<username>/ (no secrets). "false" turns it off. */
  USER_FOLDERS: z.enum(["true", "false"]).default("true"),
  WORKER_CONCURRENCY: z.coerce.number().int().min(1).max(32).default(2),
  /** Queues this worker serves: "jobs", "blender" or both (default: jobs, plus blender when Blender works). */
  WORKER_QUEUES: z.string().optional(),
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
  /** DeepSearch: official search APIs (billed to the key owner). Wikipedia + OpenAlex work without keys. */
  BRAVE_API_KEY: z.string().optional(),
  TAVILY_API_KEY: z.string().optional(),
  SEARXNG_URL: z.string().url().optional(),
  RESEARCH_ENABLED: z.enum(["true", "false"]).default("true"),
  RESEARCH_MAX_PAGES: z.coerce.number().int().min(1).max(10_000).default(10_000),
  RESEARCH_CONCURRENCY: z.coerce.number().int().min(1).max(64).default(16),
  /** Blender AI worker: local = Blender binary on this machine, docker = image with /opt/blender/blender. */
  BLENDER_MODE: z.enum(["disabled", "local", "docker"]).default("disabled"),
  BLENDER_PATH: z.string().default("/opt/blender/blender"),
  BLENDER_IMAGE: z.string().default("smartcode-blender:4.5"),
  BLENDER_MAX_SECONDS: z.coerce.number().int().min(10).max(3600).default(900),
  BLENDER_MEMORY_MB: z.coerce.number().int().min(512).max(65536).default(8192),
  BLENDER_CPUS: z.string().default("2"),
  BLENDER_RETENTION_DAYS: z.coerce.number().int().min(1).max(365).default(14),
  BLENDER_CONCURRENCY: z.coerce.number().int().min(1).max(8).default(1),
});

export type Config = z.infer<typeof schema> & {
  tokenHashes: string[];
  allowedImages: string[];
  accountsEnabled: boolean;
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
  if (tokenHashes.length === 0 && parsed.data.ACCOUNTS_ENABLED === "false") {
    throw new Error("Invalid configuration: set WORKER_TOKEN_HASHES (npm run token:create) or enable accounts");
  }
  if (parsed.data.ROLE !== "api" && !parsed.data.REDIS_URL) {
    // Without Redis there is no queue, so only the API role makes sense.
    parsed.data.ROLE = "api";
  }
  return { ...parsed.data, tokenHashes, allowedImages: csv(parsed.data.SANDBOX_ALLOWED_IMAGES),
           accountsEnabled: parsed.data.ACCOUNTS_ENABLED === "true" };
}

export const VERSION = "1.0.0";
