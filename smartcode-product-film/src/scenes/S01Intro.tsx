import React from "react";
import { AbsoluteFill, useVideoConfig } from "remotion";
import { useCurrentFrame } from "../lib/time";
import { easeIn, easeInOut, easeOut, easeSoft, lerp, prog } from "../lib/anim";
import { useLayout } from "../lib/layout";
import { LogoScene } from "../three/LogoScene";
import { Phone } from "../ui/Phone";
import { ChatScreen } from "../ui/Screens";
import { Captions } from "../ui/Kit";

// Scene 1 (0–8 s): particles form the mark → metallic logo → iPhone turns to camera → camera dives into the display.
export const S01Intro: React.FC<{ dur: number }> = ({ dur }) => {
  const f = useCurrentFrame();
  const { width, height } = useVideoConfig();
  const portrait = useLayout() === "portrait";

  const converge = prog(f, 14, 190, easeInOut);
  const pAlpha = prog(f, 0, 30) * (1 - prog(f, 190, 60, easeSoft));
  const glyph = prog(f, 175, 55, easeSoft);
  const tile = prog(f, 205, 60, easeSoft);
  const sweep = prog(f, 160, 150, easeInOut);
  const env = 0.5 * prog(f, 170, 120, easeSoft);
  const logoOut = prog(f, 250, 44, easeIn);
  const camZ = lerp(12, 7.4, prog(f, 0, 300, easeSoft)) + logoOut * 4;
  const glow = 0.25 + 0.6 * Math.sin(Math.min(1, sweep) * Math.PI);

  // iPhone
  const ph = prog(f, 296, 96, easeOut);
  const dive = prog(f, 396, dur - 396, easeIn);
  const baseW = portrait ? 520 : 400;
  const w = baseW * (1 + dive * 11);
  const rotY = lerp(48, 0, ph) * (1 - dive) + (1 - ph) * 0;
  const rotX = lerp(12, 4, ph) * (1 - dive);
  const py = height / 2 + (portrait ? 70 : 10) + dive * (portrait ? 160 : 70);

  return (
    <AbsoluteFill>
      {f < 300 && (
        <AbsoluteFill style={{ opacity: 1 - logoOut }}>
          <AbsoluteFill style={{ mixBlendMode: "screen", opacity: glow * 0.5,
            background: `radial-gradient(circle ${Math.min(width, height) * 0.45}px at 50% 46%, rgba(255,255,255,0.2), rgba(255,255,255,0) 70%)` }} />
          <LogoScene width={width} height={height} sweep={sweep} env={env} camZ={camZ} rotY={lerp(-0.4, 0, prog(f, 120, 160, easeSoft))}
            scale={portrait ? 0.42 : 0.62} y={portrait ? 0.3 : 0.22} glyphOpacity={glyph} tileOpacity={tile}
            particles={{ converge, alpha: pAlpha, t: f }} />
        </AbsoluteFill>
      )}
      {f >= 292 && (
        <>
          <AbsoluteFill style={{ opacity: ph * (1 - dive),
            background: `radial-gradient(ellipse ${baseW * 1.5}px ${baseW * 2.1}px at 50% ${(py / height) * 100}%, rgba(255,255,255,0.08), rgba(0,0,0,0) 70%)` }} />
          <Phone width={w} x={portrait ? width / 2 : lerp(width * 0.665, width / 2, prog(f, 380, 60, easeInOut))} y={py} rotX={rotX} rotY={rotY} z={lerp(-400, 0, ph)} brightness={lerp(0.1, 1, ph)} perspective={2600 + dive * 8000}>
            <ChatScreen />
          </Phone>
        </>
      )}
      <Captions beats={[{ lines: ["Introducing SmartCode."], start: 196, end: 286 }]}
        land={{ x: width / 2, y: height * 0.84, size: 76 }} port={{ x: width / 2, y: height * 0.7, size: 72 }} />
      <Captions beats={[{ lines: ["A new way", "to work with AI."], start: 306, end: 400 }]}
        land={{ x: width * 0.085, y: height * 0.5, align: "left", size: 92 }} port={{ x: width / 2, y: height * 0.13, size: 80 }} />
    </AbsoluteFill>
  );
};
