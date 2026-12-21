import React from "react";
import { AbsoluteFill, useCurrentFrame, useVideoConfig } from "remotion";
import { easeIn, easeInOut, lerp, prog, spr } from "../lib/anim";
import { useLayout } from "../lib/layout";
import { Headline } from "../ui/Headline";
import { FeatureTile } from "../ui/FeatureTiles";
import { useLang } from "../lib/i18n";

// Scene 5 (20–26 s): eight advanced features in two calm groups of four.
export const S5Features: React.FC<{ dur: number }> = ({ dur }) => {
  const f = useCurrentFrame();
  const de = useLang() === "de";
  const { width, height } = useVideoConfig();
  const portrait = useLayout() === "portrait";
  const SWITCH = 186;
  const inP = prog(f, 22, 18);
  const cam = prog(f, 0, dur, easeInOut);

  const tw = portrait ? 470 : 600;
  const th = portrait ? 380 : 280;
  const gap = portrait ? 36 : 40;
  const gx = width / 2 - tw - gap / 2;
  const gy = portrait ? height * 0.56 - th - gap / 2 : height * 0.57 - th - gap / 2;

  const tile = (idx: number, slot: number, start: number, end: number) => {
    const s = spr(f, start + slot * 7, { damping: 19, stiffness: 95 });
    const out = prog(f, end + slot * 3, 30, easeIn);
    if (s <= 0.001 || out >= 0.999) return null;
    const col = slot % 2, row = Math.floor(slot / 2);
    const x = gx + col * (tw + gap);
    const y = gy + row * (th + gap);
    const dirX = col === 0 ? -1 : 1, dirY = row === 0 ? -1 : 1;
    return (
      <div key={idx} style={{ position: "absolute", left: x, top: y,
        transform: `translate(${out * dirX * width * 0.35}px, ${out * dirY * height * 0.2}px) translateZ(${lerp(-500, 0, s) + out * 300}px) rotateX(${(1 - s) * 18}deg)`,
        opacity: Math.min(1, s * 1.5) * (1 - out), filter: s < 0.97 || out > 0.02 ? `blur(${(1 - s) * 14 + out * 18}px)` : undefined }}>
        <FeatureTile i={idx} t={f - start - slot * 7} w={tw} h={th} />
      </div>
    );
  };

  return (
    <AbsoluteFill style={{ opacity: inP }}>
      <AbsoluteFill style={{ perspective: 2200 }}>
        <AbsoluteFill style={{ transformStyle: "preserve-3d", transform: `rotateX(${lerp(8, 2, cam)}deg) rotateY(${lerp(-5, 5, cam)}deg) scale(${lerp(0.96, 1.02, cam)})` }}>
          {[0, 1, 2, 3].map((i) => tile(i, i, 20, SWITCH - 10))}
          {[4, 5, 6, 7].map((i) => tile(i, i - 4, SWITCH, dur - 62))}
        </AbsoluteFill>
      </AbsoluteFill>
      <Headline lines={portrait && de ? ["Go beyond", "the ordinary."] : ["Go beyond the ordinary."]} start={24} end={dur - 26} size={portrait ? 88 : 92} x={width / 2} y={portrait ? height * 0.14 : height * 0.12} align="center" />
    </AbsoluteFill>
  );
};
