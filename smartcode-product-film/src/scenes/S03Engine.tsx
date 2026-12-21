import React from "react";
import { AbsoluteFill, useVideoConfig } from "remotion";
import { useCurrentFrame } from "../lib/time";
import { easeIn, easeOut, easeSoft, lerp, prog } from "../lib/anim";
import { MONO, SANS } from "../lib/fonts";
import { useLayout } from "../lib/layout";
import { icosa, project } from "../lib/proj";
import { Captions, Glass, Label, Packet, SvgDefs, Tag } from "../ui/Kit";
import { GlyphTile, PROVIDERS } from "../ui/Screens2";
import * as I from "../ui/Icons";
import { tr, useLang } from "../lib/i18n";

const PROMPT_EN = "Build a modern website, research the requirements and test the result.";
const STEPS = ["Prompt Analysis", "Context Understanding", "Task Classification", "Prompt Optimization", "Model Selection", "Agent Assignment", "Execution", "Result Generation"];
const STEP0 = 120, STEP_DT = 34;
// Example routing: the Smart Engine picks per task from the models the user has connected.
const ROUTES: [string, string, number][] = [
  ["Coding", "Claude models", 1],
  ["Research", "Perplexity", 6],
  ["Reasoning", "GPT models", 0],
  ["Image Analysis", "Gemini models", 2],
  ["Document Processing", "Mistral models", 3],
];
const ROUTE0 = 420;

/** Wireframe engine core: rotating icosahedron, two orbit rings and a glowing heart. */
export const EngineCore: React.FC<{ cx: number; cy: number; r: number; f: number; energy: number; appear: number }> = ({ cx, cy, r, f, energy, appear }) => {
  const ry = f * 0.012, rx = 0.45 + Math.sin(f * 0.01) * 0.15;
  const cam = r * 5;
  const pts = icosa.v.map((v) => project({ x: v.x * r, y: v.y * r, z: v.z * r }, ry, rx, cam, cx, cy));
  const ring = (tilt: number, rr: number, spd: number) => {
    const n = 90;
    const ps = new Array(n + 1).fill(0).map((_, i) => {
      const a = (i / n) * Math.PI * 2;
      return project({ x: Math.cos(a) * rr, y: 0, z: Math.sin(a) * rr }, f * spd, tilt, cam, cx, cy);
    });
    return ps.map((p, i) => `${i ? "L" : "M"}${p.x.toFixed(1)} ${p.y.toFixed(1)}`).join(" ");
  };
  const sc = lerp(0.6, 1, appear);
  return (
    <g opacity={appear} transform={`translate(${cx} ${cy}) scale(${sc}) translate(${-cx} ${-cy})`}>
      <circle cx={cx} cy={cy} r={r * 1.9} fill="url(#coreGlow)" opacity={0.35 + 0.5 * energy} />
      <path d={ring(1.15, r * 1.55, 0.02)} stroke="rgba(255,255,255,0.22)" strokeWidth={1.2} fill="none" />
      <path d={ring(-0.9, r * 1.35, -0.026)} stroke="rgba(255,255,255,0.16)" strokeWidth={1} fill="none" strokeDasharray="2 7" />
      {icosa.e.map(([a, b], i) => {
        const za = (pts[a].z + pts[b].z) / 2;
        return <line key={i} x1={pts[a].x} y1={pts[a].y} x2={pts[b].x} y2={pts[b].y} stroke="#fff" strokeWidth={1.4} opacity={0.2 + 0.5 * ((za / r + 1) / 2)} />;
      })}
      {pts.map((p, i) => <circle key={i} cx={p.x} cy={p.y} r={2.6 + 1.6 * ((p.z / r + 1) / 2)} fill="#fff" opacity={0.5 + 0.5 * ((p.z / r + 1) / 2)} />)}
      <circle cx={cx} cy={cy} r={r * (0.26 + 0.04 * Math.sin(f * 0.12)) * (1 + 0.25 * energy)} fill="url(#coreHeart)" />
    </g>
  );
};

export const CoreDefs: React.FC = () => (
  <defs>
    <radialGradient id="coreGlow"><stop offset="0%" stopColor="rgba(190,205,255,0.35)" /><stop offset="100%" stopColor="rgba(190,205,255,0)" /></radialGradient>
    <radialGradient id="coreHeart"><stop offset="0%" stopColor="#fff" /><stop offset="45%" stopColor="rgba(235,240,255,0.7)" /><stop offset="100%" stopColor="rgba(235,240,255,0)" /></radialGradient>
  </defs>
);

export const S03Engine: React.FC<{ dur: number }> = ({ dur }) => {
  const f = useCurrentFrame();
  const PROMPT = tr(useLang(), PROMPT_EN);
  const { width, height } = useVideoConfig();
  const portrait = useLayout() === "portrait";

  const chars = Math.floor(lerp(0, PROMPT.length, prog(f, 26, 80, (x) => x)));
  const sent = f >= 112;
  const coreIn = prog(f, 50, 60, easeOut);
  const active = Math.floor((f - STEP0) / STEP_DT);
  const energy = f > STEP0 ? 0.5 + 0.5 * Math.sin(f * 0.2) * (active < STEPS.length ? 1 : 0.4) : 0;

  const core = portrait ? { x: width / 2, y: height * 0.36, r: 118 } : { x: width * 0.5, y: height * 0.6, r: 122 };
  const card = portrait ? { x: width / 2, y: height * 0.19, w: 900 } : { x: width / 2, y: height * 0.255, w: 1000 };
  const stepsBox = portrait ? { x: 70, y: height * 0.5 } : { x: width * 0.06, y: height * 0.4 };
  const routeBox = portrait ? { x: 70, y: height * 0.68 } : { x: width * 0.64, y: height * 0.41 };
  const out = prog(f, dur - 24, 22, easeIn);

  const routeIn = (i: number) => prog(f, ROUTE0 + i * 22, 30, easeOut);

  return (
    <AbsoluteFill style={{ opacity: 1 - out }}>
      <svg width={width} height={height} style={{ position: "absolute", inset: 0 }}>
        <SvgDefs /><CoreDefs />
        <EngineCore cx={core.x} cy={core.y} r={core.r} f={f} energy={energy} appear={coreIn} />
        {sent && <Packet from={{ x: card.x, y: card.y + 50 }} to={{ x: core.x, y: core.y }} t={prog(f, 112, 26, easeSoft)} bend={0} size={5} />}
        {ROUTES.map((_, i) => {
          const to = portrait ? { x: routeBox.x + 300, y: routeBox.y + 30 + i * 74 } : { x: routeBox.x - 8, y: routeBox.y + 34 + i * 92 };
          const p = prog(f, ROUTE0 - 8 + i * 22, 30, easeSoft);
          return (
            <g key={i}>
              {!portrait && <path d={`M ${core.x + core.r * 0.9} ${core.y} C ${core.x + 260} ${core.y}, ${to.x - 160} ${to.y}, ${to.x} ${to.y}`} stroke="rgba(255,255,255,0.18)" strokeWidth={1.2} fill="none"
                strokeDasharray="1600" strokeDashoffset={1600 * (1 - p)} />}
              {!portrait && f > ROUTE0 + 30 && <Packet from={{ x: core.x + core.r, y: core.y }} to={to} t={((f - ROUTE0 + i * 17) % 80) / 80} bend={(to.y - core.y) * 0.2} size={3} />}
            </g>
          );
        })}
      </svg>

      {/* prompt card */}
      <Glass style={{ position: "absolute", left: card.x - card.w / 2, top: card.y - 52, width: card.w, height: 104, display: "flex", alignItems: "center", gap: 20, padding: "0 26px",
        boxSizing: "border-box", opacity: prog(f, 8, 24), transform: `translateY(${(1 - prog(f, 8, 30)) * 20}px) scale(${sent ? lerp(1, 0.97, prog(f, 112, 20)) : 1})` }} glow={sent ? 1 - prog(f, 112, 60) : 0}>
        <div style={{ width: 52, height: 52, borderRadius: 14, background: "#000", boxShadow: "0 0 0 1px rgba(255,255,255,0.14)", display: "flex", alignItems: "center", justifyContent: "center", flexShrink: 0 }}>
          <I.IconCode size={28} color="#fff" stroke={2.2} />
        </div>
        <div style={{ fontSize: portrait ? 25 : 26, lineHeight: 1.3, color: "#f2f2f2", flex: 1 }}>
          {PROMPT.slice(0, chars)}{!sent && <span style={{ opacity: Math.floor(f / 16) % 2 ? 0 : 1 }}>|</span>}
        </div>
        <div style={{ width: 46, height: 46, borderRadius: 23, background: chars > 4 ? "#fff" : "#3a3a3c", display: "flex", alignItems: "center", justifyContent: "center", flexShrink: 0 }}>
          <I.IconArrowUp size={24} color="#000" stroke={2.4} />
        </div>
      </Glass>

      {/* engine label */}
      <div style={{ position: "absolute", left: core.x, top: core.y + core.r * 1.75, transform: "translateX(-50%)", textAlign: "center", opacity: coreIn, whiteSpace: "nowrap" }}>
        <Label style={{ color: "#c7c7cc" }}>Smart Engine</Label>
        <div style={{ fontFamily: SANS, fontSize: 15, color: "#8e8e93", marginTop: 6 }}>Orchestrates the models you connect</div>
      </div>

      {/* pipeline steps */}
      <div style={{ position: "absolute", left: stepsBox.x, top: stepsBox.y, display: portrait ? "grid" : "flex", gridTemplateColumns: "1fr 1fr", columnGap: 30,
        flexDirection: "column", gap: portrait ? 16 : 13, width: portrait ? width - 140 : undefined, opacity: prog(f, 90, 30) }}>
        {STEPS.map((s, i) => {
          const on = active >= i, cur = active === i;
          return (
            <div key={s} style={{ display: "flex", alignItems: "center", gap: 14, fontFamily: SANS, fontSize: portrait ? 26 : 27, fontWeight: 600, letterSpacing: -0.3,
              color: on ? "#fff" : "#4e4e52", transform: `translateX(${cur ? 6 : 0}px)` }}>
              <span style={{ fontFamily: MONO, fontSize: portrait ? 17 : 15, color: on ? "#a1a1a6" : "#3e3e42", width: 26 }}>{String(i + 1).padStart(2, "0")}</span>
              <span style={{ width: 9, height: 9, borderRadius: 5, background: on ? "#fff" : "#3a3a3c", boxShadow: cur ? "0 0 14px 3px rgba(255,255,255,0.6)" : undefined }} />
              {s}
            </div>
          );
        })}
      </div>

      {/* routing */}
      <div style={{ position: "absolute", left: routeBox.x, top: routeBox.y, display: "flex", flexDirection: "column", gap: portrait ? 14 : 22 }}>
        {ROUTES.map(([task, fam, pi], i) => (
          <div key={task} style={{ display: "flex", alignItems: "center", gap: 16, opacity: routeIn(i), transform: `translateX(${(1 - routeIn(i)) * 30}px)` }}>
            <div style={{ width: portrait ? 280 : 290, fontFamily: SANS, fontSize: portrait ? 26 : 25, fontWeight: 600, color: "#fff", letterSpacing: -0.3 }}>{task}</div>
            <svg width="40" height="14"><path d="M2 7h32M28 2l6 5-6 5" stroke="#6e6e73" strokeWidth="2" fill="none" strokeLinecap="round" /></svg>
            <div style={{ display: "flex", alignItems: "center", gap: 10, padding: "8px 16px 8px 8px", borderRadius: 14, background: "rgba(255,255,255,0.06)", boxShadow: "0 0 0 1px rgba(255,255,255,0.1)",
              fontFamily: SANS, fontSize: portrait ? 22 : 20, color: "#e5e5ea", whiteSpace: "nowrap" }}>
              <GlyphTile p={PROVIDERS[pi]} size={30} radius={8} />{fam}
            </div>
          </div>
        ))}
        <div style={{ opacity: prog(f, ROUTE0 + 130, 30), marginTop: 6 }}><Tag>Example routing · depends on your connected models</Tag></div>
      </div>

      <Captions beats={portrait ? [{ lines: ["One intelligent", "engine."], start: 14, end: 210 }, { lines: ["Multiple models", "working together."], start: 228, end: 410 },
        { lines: ["The right model", "for the right task."], start: 428, end: dur - 26 }] : [{ lines: ["One intelligent engine."], start: 14, end: 210 }, { lines: ["Multiple models working together."], start: 228, end: 410 },
        { lines: ["The right model for the right task."], start: 428, end: dur - 26 }]}
        land={{ x: width / 2, y: height * 0.1, size: 64 }} port={{ x: width / 2, y: height * 0.075, size: 64 }} />
    </AbsoluteFill>
  );
};
