import React from "react";
import { AbsoluteFill, useVideoConfig } from "remotion";
import { useCurrentFrame } from "../lib/time";
import { easeIn, easeInOut, lerp, prog } from "../lib/anim";
import { SANS } from "../lib/fonts";
import { useTr } from "../lib/i18n";
import { Glass } from "../ui/Kit";
import { IconChats, IconCode, IconSearch, IconQuote, IconClock } from "../ui/Icons";
import { Flash, Kinetic } from "./Kinetic";

// Hook v2 intro (0–2.5 s, portrait): an app switcher frantically swipes through five separate AI tools —
// "POV: 1 task. 5 AI apps." — then "Or…" and everything zooms into one point. Generic tool names only.
const APPS: [string, (c: string) => React.ReactNode, string][] = [
  ["Chat", (c) => <IconChats size={30} color={c} />, "Explain REST vs. GraphQL."],
  ["Research", (c) => <IconSearch size={30} color={c} />, "Compare sources …"],
  ["Code", (c) => <IconCode size={30} color={c} />, "func fetch() async { … }"],
  ["Notes", (c) => <IconQuote size={30} color={c} />, "Meeting notes, draft 3"],
  ["Tasks", (c) => <IconClock size={30} color={c} />, "Every Monday, 9:00"],
];
export const V2_DUR = 150;
const SW0 = 10, SWD = 22;       // a swipe every 22 frames
const OR = 116;                 // "Or…"

export const V2Switch: React.FC = () => {
  const f = useCurrentFrame();
  const { width, height } = useVideoConfig();
  const t = useTr();
  // continuous swipe position (in cards), each swipe eases in/out
  let pos = 0;
  for (let k = 0; k < APPS.length - 1; k++) pos += prog(f, SW0 + k * SWD, 14, easeInOut);
  const zoom = prog(f, OR + 4, 26, easeIn);
  const cw = width * 0.62, ch = height * 0.5, gap = width * 0.07;
  const cy = height * 0.56;
  return (
    <AbsoluteFill>
      {APPS.map(([name, icon, line], i) => {
        const d = i - pos;
        const x = width / 2 + d * (cw + gap);
        const sc = (1 - Math.min(1, Math.abs(d)) * 0.12) * lerp(1, 0.04, zoom);
        if (Math.abs(d) > 1.6) return null;
        return (
          <div key={i} style={{ position: "absolute", left: x * (1 - zoom) + (width / 2) * zoom, top: cy, width: cw, height: ch,
            transform: `translate(-50%,-50%) scale(${sc})`, opacity: (1 - Math.min(1, Math.abs(d)) * 0.45) * (1 - prog(f, OR + 26, 6)),
            filter: zoom > 0.05 ? `blur(${zoom * 8}px)` : undefined }}>
            <Glass style={{ width: "100%", height: "100%", padding: 34, boxSizing: "border-box" }} radius={46}>
              <div style={{ display: "flex", alignItems: "center", gap: 16 }}>
                {icon("#fff")}
                <div style={{ fontFamily: SANS, fontWeight: 700, fontSize: 40, color: "#fff" }}>{t(name)}</div>
              </div>
              <div style={{ marginTop: 40, fontFamily: SANS, fontWeight: 500, fontSize: 26, color: "#c7c7cc" }}>{t(line)}</div>
              {[0.9, 0.75, 0.82, 0.55, 0.7].map((w, k) => <div key={k} style={{ marginTop: 22, height: 14, width: `${w * 100}%`, borderRadius: 7, background: "rgba(255,255,255,0.09)" }} />)}
              <div style={{ position: "absolute", left: 34, right: 34, bottom: 34, height: 64, borderRadius: 32, background: "rgba(255,255,255,0.07)",
                boxShadow: "inset 0 0 0 1px rgba(255,255,255,0.1)" }} />
            </Glass>
          </div>
        );
      })}
      {/* app counter */}
      <div data-notr style={{ position: "absolute", left: width / 2, top: height * 0.86, transform: "translate(-50%,-50%)", fontFamily: SANS, fontWeight: 700,
        fontSize: 44, color: "#fff", opacity: 1 - prog(f, OR, 8), letterSpacing: 1 }}>
        {Math.min(APPS.length, 1 + Math.floor(Math.max(0, f - SW0 + 7) / SWD))} / {APPS.length}
      </div>
      <div style={{ position: "absolute", left: width / 2, top: height * 0.56, width: 30, height: 30, borderRadius: 15,
        transform: `translate(-50%,-50%) scale(${1 + 12 * prog(f, OR + 18, 14, easeIn)})`, background: "radial-gradient(circle, #fff, rgba(255,255,255,0) 70%)",
        opacity: prog(f, OR + 12, 12) }} />
      <Kinetic text="POV:" start={2} end={OR - 2} size={150} y={height * 0.1} />
      <Kinetic text="1 task. 5 AI apps." start={8} end={OR - 2} size={96} y={height * 0.19} />
      <Kinetic text="Or…" start={OR} end={V2_DUR - 4} size={170} y={height * 0.17} />
      <Flash at={V2_DUR - 6} dur={14} strength={0.95} />
    </AbsoluteFill>
  );
};
