import React from "react";
import { AbsoluteFill, useVideoConfig } from "remotion";
import { useCurrentFrame } from "../lib/time";

/** Deep black stage with a slowly drifting, very soft key light and vignette. */
export const Background: React.FC<{ intensity?: number }> = ({ intensity = 1 }) => {
  const f = useCurrentFrame();
  const { width, height } = useVideoConfig();
  const cx = 50 + 12 * Math.sin(f / 260);
  const cy = 42 + 8 * Math.cos(f / 310);
  return (
    <AbsoluteFill style={{ background: "#000" }}>
      <AbsoluteFill style={{ opacity: intensity,
        background: `radial-gradient(ellipse ${Math.max(width, height) * 0.75}px ${Math.max(width, height) * 0.55}px at ${cx}% ${cy}%, #1c1c1e 0%, #0d0d0e 45%, #000 100%)` }} />
      <AbsoluteFill style={{ opacity: 0.5 * intensity,
        background: `radial-gradient(ellipse ${width * 0.5}px ${height * 0.35}px at ${100 - cx}% ${100 - cy * 0.6}%, rgba(120,130,160,0.10) 0%, rgba(0,0,0,0) 70%)` }} />
      <AbsoluteFill style={{ background: "radial-gradient(ellipse at center, rgba(0,0,0,0) 55%, rgba(0,0,0,0.65) 100%)" }} />
    </AbsoluteFill>
  );
};
