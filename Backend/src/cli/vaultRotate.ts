import { loadConfig } from "../config.js";
import { PgAccountStore } from "../accounts.js";
import { VaultCipher } from "../vault.js";
import { resealVault } from "../vaultRoutes.js";

// Secure Vault key rotation: adds a new key to DATA_DIR/keys/vault.json and re-seals every entry with it.
// Old keys stay in the file (entries sealed with them remain readable until re-sealed). Prints counts only.
// With VAULT_KEYS set in the environment, add a new "id:hex" there instead and run with --reseal-only.
const config = loadConfig();
const accounts = PgAccountStore.fromUrl(config.DATABASE_URL);
const cipher = VaultCipher.fromEnvOrFile(config.VAULT_KEYS, config.DATA_DIR);
const resealOnly = process.argv.includes("--reseal-only");
if (!resealOnly) {
  if (config.VAULT_KEYS) {
    console.error("VAULT_KEYS is set: add a new id:hex at the end of VAULT_KEYS, restart, then run with --reseal-only.");
    process.exit(1);
  }
  console.log(`new vault key: ${cipher.rotate()}`);
}
await accounts.migrate();
const n = await resealVault(accounts, cipher);
console.log(`re-sealed ${n} entries with key ${cipher.currentKeyId}`);
process.exit(0);
