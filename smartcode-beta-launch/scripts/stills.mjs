// usage: node scripts/stills.mjs COMP OUTDIR frame1 frame2 ...   (scale 1, audio off)
import { bundle } from "@remotion/bundler";
import { renderStill, selectComposition, openBrowser } from "@remotion/renderer";
import path from "node:path";
import fs from "node:fs";
const [comp, outDir, ...frames] = process.argv.slice(2);
fs.mkdirSync(outDir, { recursive: true });
const serveUrl = await bundle({ entryPoint: path.resolve("src/index.ts") });
const browser = await openBrowser("chrome", { browserExecutable: process.env.REMOTION_BROWSER, chromiumOptions: { gl: "swangle" } });
const inputProps = { withAudio: false, ...(process.env.LOGTR ? { logUntranslated: true } : {}) };
const composition = await selectComposition({ serveUrl, id: comp, inputProps, puppeteerInstance: browser });
for (const fr of frames) {
  await renderStill({ composition, serveUrl, frame: Number(fr), output: path.join(outDir, String(fr).padStart(5, "0") + ".png"), inputProps,
    onBrowserLog: (l) => { if (l.text.startsWith("UNTRANSLATED")) console.error(l.text); },
    puppeteerInstance: browser, browserExecutable: process.env.REMOTION_BROWSER, chromiumOptions: { gl: "swangle" }, scale: 1 });
  process.stdout.write(fr + " ");
}
await browser.close({ silent: true });
console.log("done");
