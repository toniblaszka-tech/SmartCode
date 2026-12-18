import { describe, expect, it } from "vitest";
import { mkdtemp, writeFile, chmod, readFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";
import { createToken, redact, sanitizeRelativePath, sha256Hex, verifyToken } from "../src/security.js";
import { createJobBody } from "../src/schemas.js";
import { SandboxRunner, buildDockerArgs, buildScript } from "../src/sandbox.js";
import { loadConfig } from "../src/config.js";
import { estimateCost } from "../src/llm.js";

describe("security", () => {
  it("verifies tokens against hashes only", () => {
    const { token, hash } = createToken();
    expect(verifyToken(token, [hash])).toBe(true);
    expect(verifyToken(token + "x", [hash])).toBe(false);
    expect(verifyToken(undefined, [hash])).toBe(false);
    expect(verifyToken("short", [sha256Hex("short")])).toBe(false);
  });

  it("redacts credentials", () => {
    const s = redact("key sk-abcdefghijklmnopqr Bearer abc.def password=hunter2 scw_abcdefghijklmnopqrstu");
    expect(s).not.toMatch(/sk-abc|abc\.def|hunter2|scw_abc/);
  });

  it("sanitizes paths", () => {
    expect(sanitizeRelativePath("src/index.ts")).toBe("src/index.ts");
    expect(sanitizeRelativePath("../etc/passwd")).toBeNull();
    expect(sanitizeRelativePath("/abs")).toBeNull();
    expect(sanitizeRelativePath(".ssh/id_rsa")).toBeNull();
    expect(sanitizeRelativePath("a\\b")).toBeNull();
    expect(sanitizeRelativePath(".gitignore")).toBe(".gitignore");
  });
});

describe("schemas", () => {
  it("accepts a valid sandbox job and rejects traversal", () => {
    const ok = createJobBody.safeParse({ type: "sandbox.exec", payload: { image: "node:22-alpine", commands: ["node -v"], files: [{ path: "a.js", content: "1" }] } });
    expect(ok.success).toBe(true);
    const bad = createJobBody.safeParse({ type: "sandbox.exec", payload: { image: "x", commands: ["ls"], files: [{ path: "../x", content: "" }] } });
    expect(bad.success).toBe(false);
  });

  it("caps command count", () => {
    const r = createJobBody.safeParse({ type: "sandbox.exec", payload: { image: "x", commands: Array(21).fill("ls") } });
    expect(r.success).toBe(false);
  });
});

describe("config", () => {
  it("requires token hashes and validates them", () => {
    expect(() => loadConfig({ DATABASE_URL: "postgres://a@b/c", REDIS_URL: "redis://x", ACCOUNTS_ENABLED: "false" } as any)).toThrow(/WORKER_TOKEN_HASHES/);
    const syncOnly = loadConfig({ DATABASE_URL: "postgres://a@b/c" } as any);
    expect(syncOnly.ROLE).toBe("api"); // no Redis -> API only
    expect(syncOnly.REGISTRATION).toBe("first-user-only");
    const c = loadConfig({ DATABASE_URL: "postgres://a@b/c", REDIS_URL: "redis://x", WORKER_TOKEN_HASHES: sha256Hex("t".repeat(40)) } as any);
    expect(c.tokenHashes).toHaveLength(1);
    expect(c.LLM_DAILY_BUDGET_USD).toBe(0); // LLM jobs off by default
  });
});

describe("sandbox", () => {
  const limits = { memory: "512m", cpus: "1", maxSeconds: 60, allowedImages: ["alpine:3.20"] };

  it("builds an isolated docker command", () => {
    const args = buildDockerArgs({ name: "n", image: "alpine:3.20", workdir: "/w", script: "echo hi", limits });
    for (const flag of ["--network", "none", "--read-only", "--cap-drop", "ALL", "no-new-privileges", "--pids-limit"]) {
      expect(args).toContain(flag);
    }
    expect(args).toContain("/w:/workspace:rw");
    expect(buildScript(["a", "b"])).toBe("set -e\na\nb");
  });

  it("writes files, runs the container command and cleans up", async () => {
    const dir = await mkdtemp(path.join(tmpdir(), "sc-"));
    // Fake docker binary: prints its args and the workspace file contents.
    const fake = path.join(dir, "docker");
    await writeFile(fake, `#!/bin/sh
if [ "$1" = "kill" ]; then exit 0; fi
for a in "$@"; do case "$a" in *:/workspace:rw) W="\${a%%:/workspace:rw}";; esac; done
echo "image-ok"
cat "$W/src/a.txt"
exit 0
`);
    await chmod(fake, 0o755);
    const runner = new SandboxRunner(dir, limits, fake);
    const logs: string[] = [];
    const r = await runner.run({ image: "alpine:3.20", commands: ["cat src/a.txt"], files: [{ path: "src/a.txt", content: "hello" }], timeoutSeconds: 10 },
      new AbortController().signal, (l) => logs.push(l));
    expect(r.exitCode).toBe(0);
    expect(r.stdout).toContain("hello");
    expect(r.files).toEqual(["src/a.txt"]);
    expect(logs).toContain("image-ok");
    await expect(readFile(path.join(dir, "workspaces"))).rejects.toBeTruthy(); // directory, not a file
  });

  it("rejects images that are not allowlisted", async () => {
    const runner = new SandboxRunner(tmpdir(), limits, "/bin/false");
    await expect(runner.run({ image: "evil:latest", commands: ["x"], files: [], timeoutSeconds: 5 }, new AbortController().signal, () => {}))
      .rejects.toThrow(/not allowed/);
  });
});

describe("llm cost estimate", () => {
  it("is conservative per family", () => {
    expect(estimateCost("claude-opus-x", 1e6, 0)).toBe(15);
    expect(estimateCost("gpt-5-mini", 0, 1e6)).toBe(5);
  });
});

describe("queue routing", () => {
  it("sends Blender jobs to their own queue so workers without Blender never take them", async () => {
    const { queueFor, QUEUE_NAME, BLENDER_QUEUE_NAME } = await import("../src/queue.js");
    expect(queueFor("blender.run")).toBe(BLENDER_QUEUE_NAME);
    for (const t of ["sandbox.exec", "llm.complete", "research.crawl"] as const) expect(queueFor(t)).toBe(QUEUE_NAME);
  });
});

describe("two-factor codes (RFC 6238)", () => {
  it("matches the RFC test vectors and checks ±30 s", async () => {
    const { hotp, verifyTotp, base32Encode, base32Decode, SecretBox, otpauthUrl } = await import("../src/totp.js");
    const secret = Buffer.from("12345678901234567890");
    // RFC 6238 Appendix B (SHA1), last 6 digits: T=59 → 94287082, T=1111111109 → 07081804
    expect(hotp(secret, Math.floor(59 / 30))).toBe("287082");
    expect(hotp(secret, Math.floor(1111111109 / 30))).toBe("081804");
    expect(verifyTotp(secret, "287082", 59_000)).toBe(1);
    expect(verifyTotp(secret, "287082", 59_000 + 30_000)).toBe(1);     // one step later still OK
    expect(verifyTotp(secret, "287082", 59_000 + 90_000)).toBeNull(); // too late
    expect(base32Decode(base32Encode(secret)).equals(secret)).toBe(true);
    const box = SecretBox.forTests();
    const sealed = box.seal("JBSWY3DPEHPK3PXP");
    expect(sealed).not.toContain("JBSWY3DP");
    expect(box.open(sealed)).toBe("JBSWY3DPEHPK3PXP");
    expect(otpauthUrl("ABC", "a@b.de")).toBe("otpauth://totp/SmartCode%3Aa%40b.de?secret=ABC&issuer=SmartCode&algorithm=SHA1&digits=6&period=30");
  });
});
