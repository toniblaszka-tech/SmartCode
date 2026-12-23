import React from "react";
import { AbsoluteFill, useVideoConfig } from "remotion";
import { useCurrentFrame } from "../lib/time";
import { easeInOut, easeOut, lerp, prog } from "../lib/anim";
import { useLayout } from "../lib/layout";
import { LogoScene } from "../three/LogoScene";
import { Kinetic } from "./Kinetic";

// Hook 2 (2.5–4 s): out of the flash the mark slams in — "Meet SmartCode."
export const H2_DUR = 90;
export const H2Meet: React.FC<{ text?: string; dur?: number }> = ({ text = "Meet SmartCode.", dur = H2_DUR }) => {
  const f = useCurrentFrame();
  const { width, height } = useVideoConfig();
  const portrait = useLayout() === "portrait";
  const slam = prog(f, 0, 16, easeOut);
  const h = Math.round(height * (portrait ? 0.46 : 0.66));
  const y = portrait ? height * 0.48 : height * 0.55;
  return (
    <AbsoluteFill>
      <AbsoluteFill style={{ background: `radial-gradient(circle ${Math.min(width, height) * 0.5}px at 50% ${(y / height) * 100}%, rgba(255,255,255,${0.16 * (1 - prog(f, 10, 60))}), rgba(0,0,0,0) 70%)` }} />
      <div style={{ position: "absolute", left: 0, top: y - h / 2, width, height: h }}>
        <LogoScene width={width} height={h} sweep={prog(f, 0, 80, easeInOut)} env={0.6} camZ={lerp(5.4, 7.6, slam) + prog(f, 16, 80) * 0.5} rotY={lerp(-0.7, 0, slam)}
          scale={portrait ? 0.6 : 0.62} />
      </div>
      <Kinetic text={text} start={8} end={dur - 3} y={portrait ? height * 0.78 : height * 0.88} size={portrait ? 96 : 92} />
    </AbsoluteFill>
  );
};
