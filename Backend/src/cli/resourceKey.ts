// Prints the public key for the encrypted app resources (safe to share; the private key stays in DATA_DIR/keys).
import { ResourceKeys } from "../resourceKeys.js";

const k = ResourceKeys.fromFile(process.env.DATA_DIR ?? "/data").publicKey();
process.stdout.write(`${k.kid}:${k.publicKey}\n`);
