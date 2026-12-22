import React from "react";
import { AbsoluteFill, useVideoConfig } from "remotion";
import { useCurrentFrame } from "../lib/time";
import { easeIn, easeOut, easeSoft, prog } from "../lib/anim";
import { MONO, SANS, SERIF } from "../lib/fonts";
import { useLayout } from "../lib/layout";
import { Headline } from "./Headline";

/** Fades a whole scene in and out (dip through the dark stage between scenes). */
export const SceneFade: React.FC<{ dur: number; inF?: number; outF?: number; children: React.ReactNode; style?: React.CSSProperties }> = ({
  dur, inF = 18, outF = 16, children, style,
}) => {
  const f = useCurrentFrame();
  const o = prog(f, 0, inF, easeSoft) * (1 - prog(f, dur - outF, outF, easeIn));
  return <AbsoluteFill style={{ opacity: o, ...style }}>{children}</AbsoluteFill>;
};

export type Beat = { lines: string[]; start: number; end: number };

/** The hook trailer lays its own kinetic words over scene snippets and switches the scenes' captions off. */
export const CaptionsOffCtx = React.createContext(false);

/** A sequence of marketing lines, one after the other, at a fixed position. */
export const Captions: React.FC<{ beats: Beat[]; land?: { x: number; y: number; align?: "left" | "center"; size?: number };
  port?: { x: number; y: number; align?: "left" | "center"; size?: number } }> = ({ beats, land, port }) => {
  const { width, height } = useVideoConfig();
  const portrait = useLayout() === "portrait";
  const p = portrait ? (port ?? { x: width / 2, y: height * 0.12, align: "center" as const }) : (land ?? { x: width / 2, y: height * 0.11, align: "center" as const });
  const f = useCurrentFrame();
  if (React.useContext(CaptionsOffCtx)) return null;
  return (
    <>
      {beats.map((b, i) => (f >= b.start - 2 && f <= b.end + 2 ? (
        <Headline key={i} lines={b.lines} start={b.start} end={b.end} size={p.size ?? (portrait ? 80 : 84)} x={p.x} y={p.y} align={p.align ?? "center"} />
      ) : null))}
    </>
  );
};

/** Dark glass card used for floating modules. */
export const Glass: React.FC<{ children: React.ReactNode; style?: React.CSSProperties; glow?: number; radius?: number }> = ({ children, style, glow = 0, radius = 22 }) => (
  <div style={{ borderRadius: radius, background: "linear-gradient(160deg, rgba(48,48,52,0.92) 0%, rgba(24,24,27,0.94) 100%)",
    boxShadow: `0 0 0 1px rgba(255,255,255,${0.08 + 0.14 * glow}), inset 0 1px 0 rgba(255,255,255,0.08), 0 30px 70px rgba(0,0,0,0.55), 0 0 ${50 * glow}px rgba(255,255,255,${0.08 * glow})`,
    color: "#fff", fontFamily: SANS, ...style }}>
    {children}
  </div>
);

/** Small uppercase label. */
export const Label: React.FC<{ children: React.ReactNode; style?: React.CSSProperties }> = ({ children, style }) => (
  <div style={{ fontFamily: SANS, fontSize: 13, fontWeight: 600, letterSpacing: 1.6, textTransform: "uppercase", color: "#8e8e93", ...style }}>{children}</div>
);

/** Pill tag ("Planned", "Preview", "Demo data"). */
export const Tag: React.FC<{ children: React.ReactNode; tone?: "neutral" | "amber" | "green"; style?: React.CSSProperties }> = ({ children, tone = "neutral", style }) => {
  const c = tone === "amber" ? ["rgba(233,194,143,0.14)", "#e9c28f"] : tone === "green" ? ["rgba(127,211,155,0.14)", "#8fdcaa"] : ["rgba(255,255,255,0.08)", "#c7c7cc"];
  return <span style={{ display: "inline-block", padding: "4px 10px", borderRadius: 99, background: c[0], color: c[1], fontFamily: SANS, fontSize: 12.5,
    fontWeight: 600, letterSpacing: 0.6, textTransform: "uppercase", ...style }}>{children}</span>;
};

/** Data packet travelling along a quadratic curve. t: 0..1 (hidden outside). */
export const Packet: React.FC<{ from: { x: number; y: number }; to: { x: number; y: number }; t: number; bend?: number; size?: number; color?: string; trail?: number }> = ({
  from, to, t, bend = -60, size = 5, color = "#fff", trail = 5,
}) => {
  if (t <= 0 || t >= 1) return null;
  const mx = (from.x + to.x) / 2, my = (from.y + to.y) / 2 + bend;
  const q = (u: number) => ({ x: (1 - u) ** 2 * from.x + 2 * (1 - u) * u * mx + u * u * to.x, y: (1 - u) ** 2 * from.y + 2 * (1 - u) * u * my + u * u * to.y });
  return (
    <g>
      {new Array(trail).fill(0).map((_, i) => {
        const u = t - i * 0.018;
        if (u <= 0) return null;
        const p = q(u);
        return <circle key={i} cx={p.x} cy={p.y} r={size * (1 - i / trail) * (i === 0 ? 1 : 0.8)} fill={color} opacity={i === 0 ? 1 : 0.5 * (1 - i / trail)} />;
      })}
      <circle cx={q(t).x} cy={q(t).y} r={size * 4} fill="url(#pkGlow)" />
    </g>
  );
};

export const SvgDefs: React.FC = () => (
  <defs>
    <radialGradient id="pkGlow"><stop offset="0%" stopColor="rgba(255,255,255,0.45)" /><stop offset="100%" stopColor="rgba(255,255,255,0)" /></radialGradient>
  </defs>
);

/** Curve path between two points (same curve as Packet). */
export const curve = (from: { x: number; y: number }, to: { x: number; y: number }, bend = -60) => {
  const mx = (from.x + to.x) / 2, my = (from.y + to.y) / 2 + bend;
  return `M ${from.x} ${from.y} Q ${mx} ${my} ${to.x} ${to.y}`;
};

/** Element that rises in with blur. */
export const Rise: React.FC<{ at: number; children: React.ReactNode; dy?: number; style?: React.CSSProperties; dur?: number }> = ({ at, children, dy = 18, style, dur = 26 }) => {
  const f = useCurrentFrame();
  const p = prog(f, at, dur, easeOut);
  if (p <= 0) return null;
  return <div style={{ opacity: p, transform: `translateY(${(1 - p) * dy}px)`, filter: p < 0.98 ? `blur(${(1 - p) * 8}px)` : undefined, ...style }}>{children}</div>;
};

export const Mono: React.FC<{ children: React.ReactNode; style?: React.CSSProperties }> = ({ children, style }) => (
  <span style={{ fontFamily: MONO, ...style }}>{children}</span>
);

export const Serif: React.FC<{ children: React.ReactNode; style?: React.CSSProperties }> = ({ children, style }) => (
  <span style={{ fontFamily: SERIF, ...style }}>{children}</span>
);

export const Fill: React.FC<{ children?: React.ReactNode; style?: React.CSSProperties }> = ({ children, style }) => <AbsoluteFill style={style}>{children}</AbsoluteFill>;
