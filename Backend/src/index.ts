import { mkdir, writeFile } from "node:fs/promises";
import { existsSync } from "node:fs";
import { fileURLToPath } from "node:url";
import path from "node:path";
import { lookup } from "node:dns/promises";
import { UserFolders } from "./userFolders.js";
import { loadConfig } from "./config.js";
import { PgJobStore } from "./store.js";
import { PgAccountStore } from "./accounts.js";
import { createMailer } from "./mailer.js";
import { SecretBox } from "./totp.js";
import { ResourceKeys } from "./resourceKeys.js";
import { VaultCipher } from "./vault.js";
import { BLENDER_QUEUE_NAME, BullJobQueue, QUEUE_NAME, RedisEventBus, createRedis, startBullWorker } from "./queue.js";
import { buildServer } from "./server.js";
import { CancelRegistry, createProcessor } from "./processor.js";
import { SandboxRunner } from "./sandbox.js";
import { providersFromEnv } from "./research.js";
import { BlenderRunner } from "./blender.js";

async function main() {
  const config = loadConfig();
  await mkdir(config.DATA_DIR, { recursive: true });

  const store = new PgJobStore(config.DATABASE_URL);
  await store.migrate();
  const accounts = config.accountsEnabled ? PgAccountStore.fromUrl(config.DATABASE_URL) : undefined;
  await accounts?.migrate();

  const redis = config.REDIS_URL ? createRedis(config.REDIS_URL) : null;
  const bus = redis ? new RedisEventBus(redis) : null;
  const queue = redis ? new BullJobQueue(redis) : null;
  const closers: (() => Promise<unknown>)[] = [];

  const webDir = fileURLToPath(new URL("../web", import.meta.url));

  if (config.ROLE === "api" || config.ROLE === "all") {
    const mailer = createMailer(config);
    console.log(mailer ? `e-mail: ${mailer.provider}` : "e-mail: not configured (verification and password reset unavailable)");
    const secretBox = SecretBox.fromEnvOrFile(config.DATA_ENCRYPTION_KEY, config.DATA_DIR);
    const userFolders = accounts && config.USER_FOLDERS === "true"
      ? new UserFolders(path.join(config.DATA_DIR, "users"), accounts, 15_000, (m) => console.error(m)) : null;
    const vault = accounts ? VaultCipher.fromEnvOrFile(config.VAULT_KEYS, config.DATA_DIR) : undefined;
    if (vault) console.log(`vault: key ${vault.currentKeyId}`);
    const resourceKeys = accounts ? ResourceKeys.fromFile(config.DATA_DIR) : undefined;
    const app = await buildServer({ config, store, queue, bus, accounts, mailer, secretBox, userFolders, vault, resourceKeys,
      servers: accounts?.serverStore(), beta: accounts?.betaStore(),
      webDir: existsSync(webDir) ? webDir : undefined, dataDir: config.DATA_DIR });
    if (userFolders && accounts) {
      // Folders for everyone at start (also after an update), then after every change.
      void accounts.userIds().then((ids) => userFolders.writeAll(ids))
        .then(() => console.log(`user folders: ${path.join(config.DATA_DIR, "users")}`))
        .catch((e) => console.error(`user folders failed: ${(e as Error).message}`));
      closers.push(() => userFolders.flush());
    }
    if (accounts) {
      const clean = () => accounts.cleanup(config.UNVERIFIED_DAYS)
        .then((r) => { if (r.users || r.tokens || r.sessions) console.log(`account cleanup: ${JSON.stringify(r)}`); })
        .then(async () => { if (userFolders) await userFolders.prune(await accounts.userIds()); })
        .catch((e) => console.error(`account cleanup failed: ${(e as Error).message}`));
      void clean();
      const t = setInterval(() => void clean(), 3600_000);
      t.unref();
    }
    await app.listen({ host: config.HOST, port: config.PORT });
    closers.push(() => app.close());
  }

  if ((config.ROLE === "worker" || config.ROLE === "all") && redis && bus) {
    const sandbox = new SandboxRunner(config.DATA_DIR, {
      memory: config.SANDBOX_MEMORY,
      cpus: config.SANDBOX_CPUS,
      maxSeconds: config.SANDBOX_MAX_SECONDS,
      allowedImages: config.allowedImages,
    });
    let blender: { runner: BlenderRunner; concurrency: number } | undefined;
    if (config.BLENDER_MODE !== "disabled") {
      const runner = new BlenderRunner(config.DATA_DIR, {
        mode: config.BLENDER_MODE, blenderPath: config.BLENDER_PATH, image: config.BLENDER_IMAGE,
        maxSeconds: config.BLENDER_MAX_SECONDS, memoryMB: config.BLENDER_MEMORY_MB, cpus: config.BLENDER_CPUS, networkIsolation: true,
      });
      const status = await runner.detect();
      console.log(status.available ? `Blender ${status.version} ready (${status.mode}, network isolation: ${status.networkIsolation})` : `Blender unavailable: ${status.error}`);
      if (status.available) {
        blender = { runner, concurrency: config.BLENDER_CONCURRENCY };
        const clean = () => runner.cleanup(config.BLENDER_RETENTION_DAYS).catch(() => 0);
        void clean();
        const t = setInterval(() => void clean(), 6 * 3600_000);
        t.unref();
      }
    }
    const registry = new CancelRegistry();
    const processJob = createProcessor({
      config, store, bus, sandbox,
      llmKeys: { anthropic: config.ANTHROPIC_API_KEY, openai: config.OPENAI_API_KEY },
      isCancelled: (id) => bus.isCancelled(id),
      isPaused: (id) => bus.isPaused(id),
      blender,
      // Server Connect: SSH only runs here in the worker. The key ring is read per job (no key is created here).
      servers: accounts ? {
        servers: accounts.serverStore(),
        cipher: () => VaultCipher.fromEnvOrFile(config.VAULT_KEYS, config.DATA_DIR),
        allowPrivate: config.SERVER_CONNECT_ALLOW_PRIVATE === "true",
        ownAddresses: async () => config.PUBLIC_URL
          ? (await lookup(new URL(config.PUBLIC_URL).hostname, { all: true }).catch(() => [])).map((a) => a.address) : [],
        isOwner: async (id) => (await accounts.adminRole(id)) === "owner",
      } : undefined,
      research: config.RESEARCH_ENABLED === "true"
        ? { providers: providersFromEnv(config), concurrency: config.RESEARCH_CONCURRENCY, maxPages: config.RESEARCH_MAX_PAGES }
        : undefined,
    }, registry);
    // Which queues this worker serves: normal jobs and/or Blender (only if Blender really works here).
    const wanted = (config.WORKER_QUEUES ?? (blender ? "jobs,blender" : "jobs")).split(",").map((x) => x.trim());
    const names = [
      ...(wanted.includes("jobs") ? [QUEUE_NAME] : []),
      ...(wanted.includes("blender") && blender ? [BLENDER_QUEUE_NAME] : []),
    ];
    if (wanted.includes("blender") && !blender) console.error("WORKER_QUEUES includes blender, but Blender is unavailable – not taking Blender jobs");
    for (const name of names) {
      const concurrency = name === BLENDER_QUEUE_NAME ? config.BLENDER_CONCURRENCY : config.WORKER_CONCURRENCY;
      const worker = startBullWorker(createRedis(config.REDIS_URL!), concurrency, (id) => processJob(id), name);
      worker.on("failed", (job, err) => console.error(`job ${job?.id} failed: ${err.message}`));
      closers.push(() => worker.close());
    }
    console.log(`worker queues: ${names.join(", ") || "none"}`);
    // Heartbeat for the container health check (a worker serves no HTTP): proves the process and
    // its Redis connection are alive. Docker marks the container unhealthy when it stops.
    const beat = async () => {
      try {
        await (queue ? queue.counts() : Promise.resolve());
        await writeFile("/tmp/worker-heartbeat", new Date().toISOString());
      } catch { /* Redis unreachable: no heartbeat → unhealthy */ }
    };
    void beat();
    const hb = setInterval(() => void beat(), 30_000);
    hb.unref();
    closers.push(async () => clearInterval(hb));
  }

  const shutdown = async (signal: string) => {
    console.log(`${signal} received, shutting down`);
    for (const c of closers.reverse()) await c().catch(() => {});
    await queue?.close().catch(() => {});
    await bus?.close().catch(() => {});
    await redis?.quit().catch(() => {});
    await store.close().catch(() => {});
    process.exit(0);
  };
  process.on("SIGTERM", () => void shutdown("SIGTERM"));
  process.on("SIGINT", () => void shutdown("SIGINT"));
}

main().catch((err) => {
  console.error(err instanceof Error ? err.message : err);
  process.exit(1);
});
