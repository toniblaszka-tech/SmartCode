import { createDecipheriv, generateKeyPairSync } from "node:crypto";
import { mkdtempSync, readFileSync, statSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { describe, expect, it } from "vitest";
import { betaExempt } from "../src/betaRoutes.js";
import { ResourceKeys, resourceLabel } from "../src/resourceKeys.js";
// The script of the release build itself, so both sides are tested together.
import { seal } from "../../.github/scripts/seal_rules.mjs";

const open = (f: { id: string; sealed: string }, key: Buffer) => {
  const b = Buffer.from(f.sealed, "base64");
  const d = createDecipheriv("aes-256-gcm", key, b.subarray(0, 12), { authTagLength: 16 });
  d.setAAD(resourceLabel(f.id));
  d.setAuthTag(b.subarray(-16));
  return Buffer.concat([d.update(b.subarray(12, -16)), d.final()]).toString("utf8");
};

describe("encrypted app resources", () => {
  const dir = mkdtempSync(path.join(tmpdir(), "res-"));
  const keys = ResourceKeys.fromFile(dir);

  it("keeps the private key in a file only the service can read, and does not replace it", () => {
    const file = path.join(dir, "keys", "resources.json");
    expect(statSync(file).mode & 0o077).toBe(0);
    expect(ResourceKeys.fromFile(dir).publicKey()).toEqual(keys.publicKey());
    expect(JSON.stringify(keys.publicKey())).not.toContain("PRIVATE");
    expect(readFileSync(file, "utf8")).toContain("PRIVATE KEY");
  });

  it("opens exactly what the release build sealed for this server", () => {
    const a = seal(Buffer.from("internal rules"), keys.publicKey()), b = seal(Buffer.from("internal rules"), keys.publicKey());
    expect(a.sealed).not.toBe(b.sealed);
    expect(Buffer.from(a.sealed, "base64").includes("internal rules")).toBe(false);
    const key = keys.unwrap(a.kid, a.id, a.wrappedKey)!;
    expect(key.length).toBe(32);
    expect(open(a, key)).toBe("internal rules");
    expect(() => open(b, key)).toThrow();                                   // every build has its own key
    expect(() => open({ ...a, id: b.id }, key)).toThrow();
    expect(keys.unwrap(a.kid, b.id, a.wrappedKey)).toBeNull();              // a wrapped key belongs to one file
    expect(keys.unwrap("r1", a.id, a.wrappedKey)).toBeNull();
    expect(keys.unwrap(a.kid, a.id, "AAAA")).toBeNull();
    const other = ResourceKeys.fromFile(mkdtempSync(path.join(tmpdir(), "res-")));
    expect(other.unwrap(other.current, a.id, a.wrappedKey)).toBeNull();     // another server cannot open it
  });

  it("refuses to seal with a weak key", () => {
    const { publicKey } = generateKeyPairSync("rsa", { modulusLength: 2048 });
    expect(() => seal(Buffer.from("x"), { kid: "r1", publicKey: publicKey.export({ type: "spki", format: "der" }).toString("base64") })).toThrow(/3072/);
  });

  it("is not on the list of routes that work without beta access", () => {
    expect(betaExempt("POST", "/v1/resources/unlock")).toBe(false);
  });
});
