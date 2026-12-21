import React from "react";
import { easeOut, prog } from "../lib/anim";

/** Touch feedback in screen points: a soft disc that blooms and fades. */
export const Tap: React.FC<{ f: number; at: number; x: number; y: number }> = ({ f, at, x, y }) => {
  if (f < at - 6 || f > at + 30) return null;
  const pin = prog(f, at - 6, 6);
  const p = prog(f, at, 24, easeOut);
  const r = 18 + 20 * p;
  return (
    <div style={{ position: "absolute", left: x - r, top: y - r, width: r * 2, height: r * 2, borderRadius: r, zIndex: 90,
      background: "rgba(255,255,255,0.22)", opacity: pin * (1 - p) }} />
  );
};
