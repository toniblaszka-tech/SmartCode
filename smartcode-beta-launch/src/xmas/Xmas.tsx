import React from "react";
import { AbsoluteFill, useVideoConfig } from "remotion";
import { useCurrentFrame as useRawFrame } from "remotion";
import { useCurrentFrame } from "../lib/time";
import { easeInOut, easeOut, lerp, prog, rand } from "../lib/anim";
import { SANS, SERIF } from "../lib/fonts";
import { useTr } from "../lib/i18n";
import { LogoScene } from "../three/LogoScene";
import { Kinetic } from "../hook/Kinetic";

// Christmas greeting (22 s, 120 BPM = 30 frames per beat, 120 per bar). Brand look: black, white light, a little warm amber.

/** Soft snowfall over the whole video (raw frames, so it never jumps at cuts). */
export const Snow: React.FC<{ count?: number }> = ({ count = 140 }) => {
  const f = useRawFrame();
  const { width, height } = useVideoConfig();
  return (
    <AbsoluteFill style={{ pointerEvents: "none" }}>
      {new Array(count).fill(0).map((_, i) => {
        const depth = 0.35 + 0.65 * rand(i * 7.1);                // far flakes: small, slow, dim
        const speed = (0.9 + 1.6 * depth) * (height / 1920);
        const y = ((rand(i * 3.3) * (height + 80) + f * speed * 1.6) % (height + 80)) - 40;
        const x = rand(i * 5.7) * width + Math.sin(f * 0.02 * (0.5 + depth) + i) * 22 * depth;
        const s = 2 + 6 * depth * depth;
        return <div key={i} style={{ position: "absolute", left: x, top: y, width: s, height: s, borderRadius: "50%",
          background: "#fff", opacity: 0.18 + 0.55 * depth, filter: depth < 0.55 ? "blur(1px)" : undefined,
          boxShadow: depth > 0.8 ? "0 0 8px rgba(255,255,255,0.6)" : undefined }} />;
      })}
    </AbsoluteFill>
  );
};

const ROWS = 12;
const TREE = (() => {
  const pts: { x: number; y: number; row: number; warm: boolean; seed: number }[] = [];
  for (let r = 0; r < ROWS; r++) {
    const n = 1 + r * 2;
    for (let k = 0; k < n; k++) {
      const seed = r * 31 + k * 7;
      pts.push({ x: (k - (n - 1) / 2) * 1.0 + (rand(seed) - 0.5) * 0.35, y: r * 1.0 + (rand(seed + 1) - 0.5) * 0.3, row: r, warm: rand(seed + 2) < 0.28, seed });
    }
  }
  return pts;
})();

/** Christmas tree made of light points: rows switch on top-down on the 8ths, the star lands on the bar. */
export const DotTree: React.FC<{ cx: number; top: number; unit: number; start?: number; step?: number; starAt?: number; full?: boolean }> = ({
  cx, top, unit, start = 20, step = 15, starAt = 210, full = false }) => {
  const f = useCurrentFrame();
  const star = full ? 1 : prog(f, starAt, 14, easeOut);
  const d = unit * 0.34;
  return (
    <>
      {TREE.map((p, i) => {
        const on = full ? 1 : prog(f, start + p.row * step + rand(p.seed + 3) * 6, 8, easeOut);
        const tw = 0.7 + 0.3 * Math.sin(f * 0.12 + p.seed);
        const c = p.warm ? "255,206,140" : "255,255,255";
        return <div key={i} style={{ position: "absolute", left: cx + p.x * unit - d / 2, top: top + (p.y + 1.2) * unit - d / 2, width: d, height: d, borderRadius: "50%",
          background: `rgba(${c},${on * tw})`, boxShadow: `0 0 ${unit * 0.5}px rgba(${c},${0.55 * on * tw})`, transform: `scale(${lerp(0.2, 1, on)})` }} />;
      })}
      {[0, 1].map((k) => <div key={k} style={{ position: "absolute", left: cx - unit * 0.6, top: top + (ROWS + 1.25 + k * 0.7) * unit, width: unit * 1.2, height: unit * 0.45,
        borderRadius: unit * 0.1, background: `rgba(255,255,255,${0.12 * (full ? 1 : prog(f, start + ROWS * step, 10))})` }} />)}
      <svg style={{ position: "absolute", left: cx - unit * 1.1, top: top - unit * 0.2, width: unit * 2.2, height: unit * 2.2, overflow: "visible",
        transform: `scale(${lerp(2.4, 1, star)}) rotate(${lerp(-40, 0, star)}deg)`, opacity: star, filter: `drop-shadow(0 0 ${unit * 0.8}px rgba(255,214,150,0.9))` }} viewBox="-1 -1 2 2">
        <polygon fill="#fff4dd" points={new Array(10).fill(0).map((_, k) => { const a = -Math.PI / 2 + (k * Math.PI) / 5, r = k % 2 ? 0.42 : 1; return `${r * Math.cos(a)},${r * Math.sin(a)}`; }).join(" ")} />
      </svg>
    </>
  );
};

/** 0–4 s: the tree lights up row by row — "It's that time of year." */
export const X_INTRO = 240;
export const XmasIntro: React.FC = () => {
  const { width, height } = useVideoConfig();
  const unit = width * 0.052;
  return (
    <AbsoluteFill>
      <DotTree cx={width / 2} top={height * 0.3} unit={unit} />
      <Kinetic text="It's that time of year." start={24} end={X_INTRO - 4} size={86} y={height * 0.17} />
    </AbsoluteFill>
  );
};

/** Thank-you card (two bars): the lit tree, then the line. */
export const XmasThanks: React.FC<{ dur: number }> = ({ dur }) => {
  const f = useCurrentFrame();
  const { width, height } = useVideoConfig();
  const t = useTr();
  const a = prog(f, 20, 30), b = prog(f, 50, 30), out = prog(f, dur - 14, 14);
  return (
    <AbsoluteFill style={{ opacity: 1 - out }}>
      <DotTree cx={width / 2} top={height * 0.2} unit={width * 0.04} full />
      <div data-notr style={{ position: "absolute", top: height * 0.66, width, textAlign: "center", color: "#fff" }}>
        <div style={{ fontFamily: SERIF, fontSize: 104, opacity: a, transform: `translateY(${(1 - a) * 24}px)`, letterSpacing: -1 }}>{t("Thank you")}</div>
        <div style={{ fontFamily: SANS, fontSize: 40, fontWeight: 500, opacity: b * 0.85, marginTop: 22, transform: `translateY(${(1 - b) * 16}px)` }}>{t("for shaping SmartCode with us.")}</div>
      </div>
    </AbsoluteFill>
  );
};

/** End card: the mark, "Merry Christmas", "& a happy new year." (no dates, no claims). */
export const XmasEnd: React.FC<{ dur: number }> = ({ dur }) => {
  const f = useCurrentFrame();
  const { width, height } = useVideoConfig();
  const t = useTr();
  const h = Math.round(height * 0.34), y = height * 0.33;
  const a = prog(f, 40, 30), b = prog(f, 80, 30), end = prog(f, dur - 40, 40, easeInOut);
  return (
    <AbsoluteFill style={{ opacity: 1 - end }}>
      <AbsoluteFill style={{ background: `radial-gradient(circle ${width * 0.6}px at 50% 36%, rgba(255,214,150,${0.1 * prog(f, 0, 40)}), rgba(0,0,0,0) 70%)` }} />
      <div style={{ position: "absolute", left: 0, top: y - h / 2, width, height: h }}>
        <LogoScene width={width} height={h} sweep={prog(f, 0, 90, easeInOut)} env={0.6} camZ={lerp(6.4, 7.6, prog(f, 0, 40, easeOut))} rotY={lerp(-0.5, 0, prog(f, 0, 40, easeOut))} scale={0.6} />
      </div>
      <div data-notr style={{ position: "absolute", top: height * 0.54, width, textAlign: "center", color: "#fff" }}>
        <div style={{ fontFamily: SERIF, fontSize: t("Merry Christmas").length > 16 ? 104 : 122, letterSpacing: -1.5, opacity: a, transform: `translateY(${(1 - a) * 26}px)`,
          textShadow: "0 0 50px rgba(255,214,150,0.35)", whiteSpace: "nowrap" }}>{t("Merry Christmas")}</div>
        <div style={{ fontFamily: SANS, fontSize: 44, fontWeight: 500, opacity: b * 0.85, marginTop: 20, transform: `translateY(${(1 - b) * 16}px)` }}>{t("& a happy new year.")}</div>
        <div style={{ fontFamily: SANS, fontSize: 30, fontWeight: 600, letterSpacing: 6, opacity: b * 0.6, marginTop: 70 }}>SMARTCODE</div>
      </div>
    </AbsoluteFill>
  );
};
