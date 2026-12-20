import React from "react";
import { AbsoluteFill, useCurrentFrame, useVideoConfig } from "remotion";
import { easeInOut, easeOut, easeSoft, lerp, prog } from "../lib/anim";
import { useLayout } from "../lib/layout";
import { LogoScene } from "../three/LogoScene";
import { SANS, SERIF } from "../lib/fonts";

// Scene 6 (26–30 s): the mark returns centre stage with a soft glow, wordmark and claim.
export const S6Final: React.FC<{ dur: number }> = ({ dur }) => {
  const f = useCurrentFrame();
  const { width, height } = useVideoConfig();
  const portrait = useLayout() === "portrait";
  const inP = prog(f, 10, 26, easeSoft);
  const sweep = lerp(0.15, 1, prog(f, 4, 90, easeInOut));
  const env = 0.55 * prog(f, 0, 70, easeSoft);
  const camZ = lerp(9.4, 7.9, prog(f, 0, dur, easeOut));
  const rotY = lerp(0.6, 0, prog(f, 0, 110, easeOut)) + 0.03 * Math.sin(f / 50);
  const y = portrait ? 0.42 : 0.36;
  const glow = 0.35 + 0.65 * prog(f, 20, 80, easeSoft) - 0.15 * prog(f, 160, 80);
  const word = prog(f, 62, 46, easeOut);
  const claim = prog(f, 96, 46, easeOut);
  const wfs = portrait ? 120 : 112;
  const cfs = portrait ? 44 : 40;
  const top = portrait ? height * 0.56 : height * 0.645;
  return (
    <AbsoluteFill style={{ opacity: inP }}>
      <AbsoluteFill style={{ mixBlendMode: "screen", opacity: glow * 0.6,
        background: `radial-gradient(ellipse ${width * (portrait ? 0.7 : 0.4)}px ${height * (portrait ? 0.3 : 0.45)}px at 50% ${portrait ? 38 : 36}%, rgba(255,255,255,0.20), rgba(255,255,255,0) 70%)` }} />
      <LogoScene width={width} height={height} sweep={sweep} env={env} camZ={camZ} rotY={rotY} scale={portrait ? 0.4 : 0.5} y={y} />
      <div style={{ position: "absolute", left: 0, width, top, textAlign: "center" }}>
        <div style={{ fontFamily: SERIF, fontWeight: 500, fontSize: wfs, letterSpacing: -wfs * 0.022, color: "#fff", lineHeight: 1.05,
          opacity: word, transform: `translateY(${(1 - word) * 30}px) scale(${lerp(1.04, 1, word)})`,
          filter: word < 0.99 ? `blur(${(1 - word) * 12}px)` : undefined }}>SmartCode</div>
        <div style={{ fontFamily: SANS, fontWeight: 300, fontSize: cfs, letterSpacing: -cfs * 0.01, color: "#b4b4b8", marginTop: portrait ? 26 : 20,
          opacity: claim, transform: `translateY(${(1 - claim) * 20}px)`, filter: claim < 0.99 ? `blur(${(1 - claim) * 8}px)` : undefined }}>
          Intelligence without limits.
        </div>
      </div>
    </AbsoluteFill>
  );
};
