import { defineConfig } from "vitest/config";
// Test files share one Postgres database and one Redis: run them one after another (in parallel they
// dropped each other's tables – CI has more cores than the dev machine, so it only showed there).
export default defineConfig({ test: { include: ["test/**/*.test.ts"], testTimeout: 30000, fileParallelism: false } });
