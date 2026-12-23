import React from "react";
import { useVideoConfig } from "remotion";
import { useCurrentFrame } from "../lib/time";
import { easeIn, easeOut, lerp, prog } from "../lib/anim";
import { SANS } from "../lib/fonts";
import { useLayout } from "../lib/layout";
import { useTr } from "../lib/i18n";

/** Big punchy word for the hook trailer: slams in (scale + blur), holds, snaps out. Frames are output frames. */
export const Kinetic: React.FC<{ text: string; sub?: string; start: number; end: number; y?: number; size?: number; shake?: number }> = ({
  text, sub, start, end, y, size, shake = 0,
}) => {
  const f = useCurrentFrame();
  const { width, height } = useVideoConfig();
  const portrait = useLayout() === "portrait";
  const t = useTr();
  if (f < start - 1 || f > end + 1) return null;
  const inP = prog(f, start, 7, easeOut);
  const outP = prog(f, end - 5, 5, easeIn);
  const label = t(text);
  const base = size ?? (portrait ? 118 : 132);
  // shrink long (e.g. German) words so they always fit the frame
  const fs = Math.min(base, (width * 0.88) / Math.max(1, label.length * 0.62));
  const jx = shake * Math.sin(f * 2.3) * (1 - inP * 0.6), jy = shake * Math.cos(f * 3.1) * (1 - inP * 0.6);
  return (
    <div data-notr style={{ position: "absolute", left: width / 2 + jx, top: (y ?? (portrait ? height * 0.115 : height * 0.115)) + jy,
      transform: `translate(-50%,-50%) scale(${lerp(1.55, 1, inP) * lerp(1, 0.92, outP)})`, opacity: inP * (1 - outP),
      filter: inP < 0.98 || outP > 0.02 ? `blur(${(1 - inP) * 14 + outP * 10}px)` : undefined, textAlign: "center", whiteSpace: "nowrap" }}>
      <div style={{ fontFamily: SANS, fontWeight: 800, fontSize: fs, letterSpacing: -fs * 0.035, lineHeight: 1, color: "#fff", textTransform: "uppercase",
        textShadow: "0 0 40px rgba(255,255,255,0.25), 0 10px 50px rgba(0,0,0,0.8)" }}>{label}</div>
      {sub && <div style={{ marginTop: fs * 0.22, fontFamily: SANS, fontWeight: 500, fontSize: fs * 0.3, letterSpacing: 0.5, color: "#c7c7cc",
        opacity: prog(f, start + 6, 10) }}>{t(sub)}</div>}
    </div>
  );
};

/** One-frame-ish white flash used on hard cuts. */
export const Flash: React.FC<{ at: number; dur?: number; strength?: number }> = ({ at, dur = 10, strength = 0.85 }) => {
  const f = useCurrentFrame();
  const o = f < at ? 0 : strength * (1 - prog(f, at, dur, easeOut));
  return o > 0.003 ? <div style={{ position: "absolute", inset: 0, background: "#fff", opacity: o, mixBlendMode: "screen" }} /> : null;
};

/** Listicle counter ("#4") that slams in on the bar. */
export const Counter: React.FC<{ text: string; start: number; end: number; y?: number; size?: number }> = ({ text, start, end, y, size }) => {
  const f = useCurrentFrame();
  const { width, height } = useVideoConfig();
  if (f < start - 1 || f > end + 1) return null;
  const inP = prog(f, start, 6, easeOut);
  const outP = prog(f, end - 4, 4, easeIn);
  const fs = size ?? 92;
  return (
    <div data-notr style={{ position: "absolute", left: width / 2, top: y ?? height * 0.05, transform: `translate(-50%,-50%) scale(${lerp(1.8, 1, inP)}) rotate(${lerp(-8, -3, inP)}deg)`,
      opacity: inP * (1 - outP), fontFamily: SANS, fontWeight: 900, fontSize: fs, letterSpacing: -fs * 0.03, color: "#000", background: "#fff",
      padding: `${fs * 0.04}px ${fs * 0.22}px`, borderRadius: fs * 0.16, lineHeight: 1.05, boxShadow: "0 0 50px rgba(255,255,255,0.35)", whiteSpace: "nowrap" }}>
      {text}
    </div>
  );
};
