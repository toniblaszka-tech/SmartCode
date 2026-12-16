import { createToken } from "../security.js";

// Prints a new access token (enter it in the SmartCode app) and its hash (put it in WORKER_TOKEN_HASHES).
const { token, hash } = createToken();
console.log("Access token (shown once, enter in SmartCode › Settings › Worker Server):");
console.log(`  ${token}`);
console.log("Add this hash to WORKER_TOKEN_HASHES (comma-separated):");
console.log(`  ${hash}`);
