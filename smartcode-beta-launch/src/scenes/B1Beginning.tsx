import React from "react";
import { AbsoluteFill, useVideoConfig } from "remotion";
import { useCurrentFrame } from "../lib/time";
import { easeIn, easeInOut, easeSoft, lerp, prog } from "../lib/anim";
import { useLayout } from "../lib/layout";
import { LogoScene } from "../three/LogoScene";
import { Captions } from "../ui/Kit";

// 1 · The Beginning (0–7 s): darkness, drifting light particles gather in 3D space and form the SmartCode mark.
export const B1Beginning: React.FC<{ dur: number }> = ({ dur }) => {
  const f = useCurrentFrame();
  const { width, height } = useVideoConfig();
  const portrait = useLayout() === "portrait";

  const converge = prog(f, 20, 200, easeInOut);
  const pAlpha = prog(f, 0, 40) * (1 - prog(f, 205, 60, easeSoft));
  const glyph = prog(f, 190, 55, easeSoft);
  const tile = prog(f, 220, 60, easeSoft);
  const sweep = prog(f, 175, 170, easeInOut);
  const env = 0.5 * prog(f, 185, 120, easeSoft);
  const push = prog(f, dur - 70, 70, easeIn);
  const camZ = lerp(12.5, 7.6, prog(f, 0, 330, easeSoft)) - push * 1.2;
  const glow = 0.25 + 0.6 * Math.sin(Math.min(1, sweep) * Math.PI);

  return (
    <AbsoluteFill>
      <AbsoluteFill style={{ mixBlendMode: "screen", opacity: glow * 0.5,
        background: `radial-gradient(circle ${Math.min(width, height) * 0.45}px at 50% ${portrait ? 40 : 42}%, rgba(255,255,255,0.2), rgba(255,255,255,0) 70%)` }} />
      <LogoScene width={width} height={height} sweep={sweep} env={env} camZ={camZ} rotY={lerp(-0.45, 0, prog(f, 120, 180, easeSoft))}
        scale={portrait ? 0.42 : 0.6} y={portrait ? 0.32 : 0.25} glyphOpacity={glyph} tileOpacity={tile}
        particles={{ converge, alpha: pAlpha, t: f }} />
      <Captions beats={[{ lines: ["It started with an idea."], start: 36, end: 200 }, { lines: ["One place for intelligence."], start: 236, end: dur - 14 }]}
        land={{ x: width / 2, y: height * 0.82, size: 74 }} port={{ x: width / 2, y: height * 0.68, size: 64 }} />
    </AbsoluteFill>
  );
};
