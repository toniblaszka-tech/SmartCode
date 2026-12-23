import React from "react";
import { AbsoluteFill, useVideoConfig } from "remotion";
import { useCurrentFrame } from "../lib/time";
import { easeOut, prog } from "../lib/anim";
import { SANS } from "../lib/fonts";
import { Kinetic } from "./Kinetic";

// Hook v3 intro (0–1.67 s = one bar at 144 BPM): ten numbered slots light up on the 16ths — "10 things. ONE app."
export const V3_INTRO = 100;
export const V3Intro: React.FC = () => {
  const f = useCurrentFrame();
  const { width, height } = useVideoConfig();
  const cols = 2, rows = 5, w = width * 0.3, h = height * 0.075, gx = width * 0.05, gy = height * 0.02;
  const x0 = width / 2 - (cols * w + (cols - 1) * gx) / 2, y0 = height * 0.36;
  return (
    <AbsoluteFill>
      {new Array(10).fill(0).map((_, i) => {
        const on = prog(f, 4 + i * 6.25, 5, easeOut);       // one slot per 16th note
        const r = i % rows, c = Math.floor(i / rows);
        return (
          <div key={i} data-notr style={{ position: "absolute", left: x0 + c * (w + gx), top: y0 + r * (h + gy), width: w, height: h, borderRadius: 22,
            background: `rgba(255,255,255,${0.04 + 0.1 * on})`, boxShadow: `inset 0 0 0 1.5px rgba(255,255,255,${0.1 + 0.5 * on}), 0 0 ${30 * on}px rgba(255,255,255,${0.15 * on})`,
            transform: `scale(${0.9 + 0.1 * on})`, display: "flex", alignItems: "center", paddingLeft: 28, boxSizing: "border-box",
            fontFamily: SANS, fontWeight: 800, fontSize: 52, color: `rgba(255,255,255,${0.25 + 0.75 * on})` }}>
            {i === 9 ? "#10 ?" : `#${i + 1}`}
          </div>
        );
      })}
      <Kinetic text="10 things." start={1} end={V3_INTRO - 2} size={150} y={height * 0.13} />
      <Kinetic text="ONE app." start={26} end={V3_INTRO - 2} size={150} y={height * 0.235} />
    </AbsoluteFill>
  );
};

/** Build-up before #10 (one bar): the counter shakes harder and harder, then everything cuts to black. */
export const V3Ten: React.FC = () => {
  const f = useCurrentFrame();
  const { width, height } = useVideoConfig();
  const amp = 2 + 22 * prog(f, 0, 96);
  const sc = 1 + 0.5 * prog(f, 0, 98) + 0.06 * Math.exp(-((f % 12.5) / 3));
  const o = f > 96 ? 0 : 1;
  return (
    <AbsoluteFill>
      <div data-notr style={{ position: "absolute", left: width / 2 + amp * Math.sin(f * 2.7), top: height * 0.47 + amp * Math.cos(f * 3.3),
        transform: `translate(-50%,-50%) scale(${sc})`, opacity: o * prog(f, 0, 4), fontFamily: SANS, fontWeight: 900, fontSize: 330, color: "#fff",
        letterSpacing: -12, textShadow: `0 0 ${40 + 80 * prog(f, 0, 96)}px rgba(255,255,255,0.5)` }}>#10</div>
      {o > 0 && <Kinetic text="Wait for it…" start={12} end={95} size={84} y={height * 0.66} shake={6} />}
    </AbsoluteFill>
  );
};
