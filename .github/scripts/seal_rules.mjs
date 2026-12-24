// Seals Protected/rules.json for a release build:  node seal_rules.mjs <rules.json> <resource-key.json> <out>
// AES-256-GCM with a random key per run; the key is wrapped for the SmartCode server (RSA-OAEP, SHA-256) and then forgotten.
// Nothing secret is needed to run this. Opened by Core/ProtectedRules.swift with Apple CryptoKit.
import { constants, createCipheriv, createPublicKey, publicEncrypt, randomBytes } from "node:crypto";
import { readFileSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

export function seal(plain, { kid, publicKey }) {
  const id = randomBytes(16).toString("hex"), key = randomBytes(32), nonce = randomBytes(12);
  const label = Buffer.from(`smartcode-rules:1:${id}`, "utf8");
  const c = createCipheriv("aes-256-gcm", key, nonce);
  c.setAAD(label);
  const data = Buffer.concat([c.update(plain), c.final()]);
  const pub = createPublicKey({ key: Buffer.from(publicKey, "base64"), format: "der", type: "spki" });
  if (pub.asymmetricKeyType !== "rsa" || pub.asymmetricKeyDetails.modulusLength < 3072) throw new Error("RSA key with at least 3072 bits expected");
  const wrappedKey = publicEncrypt({ key: pub, padding: constants.RSA_PKCS1_OAEP_PADDING, oaepHash: "sha256", oaepLabel: label }, key).toString("base64");
  key.fill(0);
  return { v: 1, id, kid, wrappedKey, sealed: Buffer.concat([nonce, data, c.getAuthTag()]).toString("base64") };
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const [rules, key, out] = process.argv.slice(2);
  // Compact JSON, checked first: a broken file must stop the build here.
  const parsed = JSON.parse(readFileSync(rules, "utf8"));
  if (!Object.keys(parsed).length || !Object.values(parsed).every((v) => typeof v === "string" && v)) throw new Error("rules.json: texts expected");
  const sealed = seal(Buffer.from(JSON.stringify(parsed), "utf8"), JSON.parse(readFileSync(key, "utf8")));
  writeFileSync(out, JSON.stringify(sealed));
  console.log(`sealed ${Object.keys(parsed).length} texts, file ${sealed.id.slice(0, 8)}, key ${sealed.kid}`);
}
