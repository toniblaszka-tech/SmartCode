import React from "react";
import { AbsoluteFill, useVideoConfig } from "remotion";
import { useCurrentFrame } from "../lib/time";
import { easeIn, lerp, prog, rand, spr } from "../lib/anim";
import { SANS } from "../lib/fonts";
import { useLayout } from "../lib/layout";
import { useTr } from "../lib/i18n";
import { Glass } from "../ui/Kit";
import { IconBrain, IconChats, IconCode, IconCube, IconFolder, IconGlobe, IconClock, IconPeople, IconSearch, IconQuote, IconPalette, IconPuzzle } from "../ui/Icons";
import { Flash, Kinetic } from "./Kinetic";

// Hook 1 (0–2.5 s): a pile of separate AI tool windows bursts onto the screen and jitters — "Too many AI apps?" —
// then gets sucked into one point: "Stop switching." Generic labels only, no real products.
const TOOLS: [string, (c: string) => React.ReactNode][] = [
  ["Chat", (c) => <IconChats size={22} color={c} />], ["Research", (c) => <IconSearch size={22} color={c} />], ["Code", (c) => <IconCode size={22} color={c} />],
  ["Images", (c) => <IconPalette size={22} color={c} />], ["Notes", (c) => <IconQuote size={22} color={c} />], ["Agents", (c) => <IconPeople size={22} color={c} />],
  ["Tasks", (c) => <IconClock size={22} color={c} />], ["Files", (c) => <IconFolder size={22} color={c} />], ["Web search", (c) => <IconGlobe size={22} color={c} />],
  ["3D", (c) => <IconCube size={22} color={c} />], ["Prompts", (c) => <IconBrain size={22} color={c} />], ["Plugins", (c) => <IconPuzzle size={22} color={c} />],
  ["Chat", (c) => <IconChats size={22} color={c} />], ["Code", (c) => <IconCode size={22} color={c} />], ["Research", (c) => <IconSearch size={22} color={c} />],
  ["Notes", (c) => <IconQuote size={22} color={c} />],
];
export const SUCK = 74; // cards collapse into the centre
export const H1_DUR = 150;

export const H1Chaos: React.FC = () => {
  const f = useCurrentFrame();
  const { width, height } = useVideoConfig();
  const portrait = useLayout() === "portrait";
  const t = useTr();
  const cx = width / 2, cy = portrait ? height * 0.56 : height * 0.58;
  const suck = prog(f, SUCK, 52, easeIn);
  const cw = portrait ? 300 : 280, ch = portrait ? 190 : 176;
  return (
    <AbsoluteFill>
      <AbsoluteFill style={{ background: `radial-gradient(circle at 50% 58%, rgba(255,255,255,${0.05 + 0.1 * suck}), rgba(0,0,0,0) 60%)` }} />
      {TOOLS.map(([name, icon], i) => {
        const r = rand(i * 7 + 3);
        const at = 2 + i * 2.6;                       // rapid-fire pop-in
        const pop = spr(f, at, { damping: 13, stiffness: 220 });
        if (f < at) return null;
        const sx = (rand(i * 13 + 1) - 0.5) * (portrait ? 0.95 : 0.92) * width;
        const sy = (rand(i * 17 + 5) - 0.5) * (portrait ? 0.62 : 0.62) * height + (portrait ? height * 0.04 : height * 0.04);
        const jit = (1 - suck) * 3.5;
        const x = lerp(cx + sx, cx, suck) + Math.sin(f * 1.7 + i) * jit;
        const y = lerp(cy + sy, cy, suck) + Math.cos(f * 2.1 + i * 2) * jit;
        const rot = (r - 0.5) * 18 + suck * (r > 0.5 ? 140 : -140);
        const sc = lerp(0.55, 1, pop) * lerp(1, 0.05, suck) * (0.85 + 0.3 * rand(i * 5 + 2));
        const badge = Math.floor(rand(i * 3 + 9) * 9) + 1;
        return (
          <div key={i} style={{ position: "absolute", left: x, top: y, width: cw, height: ch, transform: `translate(-50%,-50%) rotate(${rot}deg) scale(${sc})`,
            opacity: Math.min(1, pop * 1.4) * (1 - prog(f, SUCK + 44, 8)), zIndex: i, filter: suck > 0.05 ? `blur(${suck * 6}px)` : undefined }}>
            <Glass style={{ width: "100%", height: "100%", padding: 18, boxSizing: "border-box", position: "relative" }} radius={20}>
              <div style={{ display: "flex", gap: 6, marginBottom: 16 }}>
                {[0, 1, 2].map((k) => <div key={k} style={{ width: 10, height: 10, borderRadius: 5, background: "rgba(255,255,255,0.22)" }} />)}
              </div>
              <div style={{ display: "flex", alignItems: "center", gap: 12 }}>
                {icon("#fff")}
                <div style={{ fontFamily: SANS, fontWeight: 650, fontSize: 24, color: "#fff" }}>{t(name)}</div>
              </div>
              {[0.82, 0.6, 0.7].map((w, k) => <div key={k} style={{ marginTop: 13, height: 9, width: `${w * 100}%`, borderRadius: 5, background: "rgba(255,255,255,0.1)" }} />)}
              <div style={{ position: "absolute", top: -10, right: -10, minWidth: 34, height: 34, borderRadius: 17, background: "#fff", color: "#000",
                fontFamily: SANS, fontWeight: 800, fontSize: 18, display: "flex", alignItems: "center", justifyContent: "center",
                transform: `scale(${spr(f, at + 8, { damping: 10, stiffness: 260 })})` }}>{badge}</div>
            </Glass>
          </div>
        );
      })}
      {/* bright core where everything collapses */}
      <div style={{ position: "absolute", left: cx, top: cy, width: 30, height: 30, borderRadius: 15, transform: `translate(-50%,-50%) scale(${1 + 10 * prog(f, SUCK + 30, 22, easeIn)})`,
        background: "radial-gradient(circle, #fff, rgba(255,255,255,0) 70%)", opacity: prog(f, SUCK + 20, 20) }} />
      <Kinetic text="Too many AI apps?" start={4} end={SUCK - 2} shake={5} y={portrait ? height * 0.17 : height * 0.13} />
      <Kinetic text="Stop switching." start={SUCK + 2} end={H1_DUR - 4} y={portrait ? height * 0.17 : height * 0.13} />
      <Flash at={H1_DUR - 6} dur={14} strength={0.95} />
    </AbsoluteFill>
  );
};
