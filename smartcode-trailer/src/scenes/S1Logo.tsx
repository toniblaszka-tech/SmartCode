import React from "react";
import { AbsoluteFill, useCurrentFrame, useVideoConfig } from "remotion";
import { easeIn, easeInOut, easeSoft, lerp, prog } from "../lib/anim";
import { useLayout } from "../lib/layout";
import { LogoScene } from "../three/LogoScene";
import { SANS, SERIF } from "../lib/fonts";

// Scene 1 (0–4 s): black → the SmartCode mark is revealed by a sweeping light, camera dollies in,
// then "Introducing SmartCode." resolves underneath.
export const S1Logo: React.FC<{ dur: number }> = ({ dur }) => {
  const f = useCurrentFrame();
  const { width, height } = useVideoConfig();
  const portrait = useLayout() === "portrait";
  const sweep = prog(f, 8, 130, easeInOut);
  const env = 0.55 * prog(f, 40, 140, easeSoft);
  const camZ = lerp(10.5, 7.6, prog(f, 0, dur, easeSoft));
  const rotY = lerp(-0.55, 0, prog(f, 0, 170, easeSoft));
  const rotX = lerp(0.18, 0, prog(f, 0, 170, easeSoft));
  const lift = prog(f, 118, 60, easeInOut);
  const y = lift * (portrait ? 0.38 : 0.3);
  const exit = prog(f, dur - 26, 26, easeIn);
  const glow = Math.sin(Math.min(1, sweep) * Math.PI) * 0.9 + 0.25 * prog(f, 120, 80);
  const textP = prog(f, 150, 50, easeSoft);
  const fs = portrait ? 78 : 84;
  return (
    <AbsoluteFill style={{ opacity: 1 - exit, transform: `scale(${1 + exit * 0.06})`, filter: exit > 0.01 ? `blur(${exit * 12}px)` : undefined }}>
      <AbsoluteFill style={{ mixBlendMode: "screen", opacity: glow * 0.55,
        background: `radial-gradient(circle ${Math.min(width, height) * 0.45}px at 50% ${50 - y * 13}%, rgba(255,255,255,0.22), rgba(255,255,255,0) 70%)` }} />
      <LogoScene width={width} height={height} sweep={sweep} env={env} camZ={camZ} rotY={rotY} rotX={rotX}
        scale={portrait ? 0.42 : 0.66} y={y} />
      <div style={{ position: "absolute", left: 0, width, top: portrait ? height * 0.6 : height * 0.69, textAlign: "center",
        fontSize: fs, color: "#fff", letterSpacing: -fs * 0.02, opacity: textP,
        transform: `translateY(${(1 - textP) * 26}px)`, filter: textP < 0.99 ? `blur(${(1 - textP) * 10}px)` : undefined }}>
        <span style={{ fontFamily: SANS, fontWeight: 300, color: "#a9a9ad", letterSpacing: -fs * 0.03 }}>Introducing </span>
        <span style={{ fontFamily: SERIF, fontWeight: 500 }}>SmartCode.</span>
      </div>
    </AbsoluteFill>
  );
};
