import "@fontsource/inter/300.css";
import "@fontsource/inter/400.css";
import "@fontsource/inter/500.css";
import "@fontsource/inter/600.css";
import "@fontsource/inter/700.css";
import "@fontsource/source-serif-4/400.css";
import "@fontsource/source-serif-4/500.css";
import "@fontsource/source-serif-4/600.css";
import "@fontsource/jetbrains-mono/400.css";
import "@fontsource/jetbrains-mono/500.css";
import { continueRender, delayRender } from "remotion";

// SmartCode uses SF Pro (UI), New York (serif headlines) and SF Mono (code) on iOS.
// Those fonts are not licensed for use outside Apple platforms, so the trailer uses the
// closest open-licensed equivalents (SIL OFL): Inter, Source Serif 4 and JetBrains Mono.
export const SANS = "Inter, system-ui, sans-serif";
export const SERIF = "'Source Serif 4', Georgia, serif";
export const MONO = "'JetBrains Mono', ui-monospace, monospace";

if (typeof document !== "undefined") {
  const handle = delayRender("Loading fonts");
  const specs = [
    "300 20px Inter", "400 20px Inter", "500 20px Inter", "600 20px Inter", "700 20px Inter",
    "400 20px 'Source Serif 4'", "500 20px 'Source Serif 4'", "600 20px 'Source Serif 4'",
    "400 20px 'JetBrains Mono'", "500 20px 'JetBrains Mono'",
  ];
  Promise.all(specs.map((s) => document.fonts.load(s)))
    .then(() => document.fonts.ready)
    .then(() => continueRender(handle))
    .catch(() => continueRender(handle));
}
