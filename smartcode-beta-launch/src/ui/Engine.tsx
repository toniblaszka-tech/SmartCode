import React from "react";
import { lerp } from "../lib/anim";
import { icosa, project } from "../lib/proj";

/** Wireframe engine core: rotating icosahedron, two orbit rings and a glowing heart. */
export const EngineCore: React.FC<{ cx: number; cy: number; r: number; f: number; energy: number; appear: number }> = ({ cx, cy, r, f, energy, appear }) => {
  const ry = f * 0.012, rx = 0.45 + Math.sin(f * 0.01) * 0.15;
  const cam = r * 5;
  const pts = icosa.v.map((v) => project({ x: v.x * r, y: v.y * r, z: v.z * r }, ry, rx, cam, cx, cy));
  const ring = (tilt: number, rr: number, spd: number) => {
    const n = 90;
    const ps = new Array(n + 1).fill(0).map((_, i) => {
      const a = (i / n) * Math.PI * 2;
      return project({ x: Math.cos(a) * rr, y: 0, z: Math.sin(a) * rr }, f * spd, tilt, cam, cx, cy);
    });
    return ps.map((p, i) => `${i ? "L" : "M"}${p.x.toFixed(1)} ${p.y.toFixed(1)}`).join(" ");
  };
  const sc = lerp(0.6, 1, appear);
  return (
    <g opacity={appear} transform={`translate(${cx} ${cy}) scale(${sc}) translate(${-cx} ${-cy})`}>
      <circle cx={cx} cy={cy} r={r * 1.9} fill="url(#coreGlow)" opacity={0.35 + 0.5 * energy} />
      <path d={ring(1.15, r * 1.55, 0.02)} stroke="rgba(255,255,255,0.22)" strokeWidth={1.2} fill="none" />
      <path d={ring(-0.9, r * 1.35, -0.026)} stroke="rgba(255,255,255,0.16)" strokeWidth={1} fill="none" strokeDasharray="2 7" />
      {icosa.e.map(([a, b], i) => {
        const za = (pts[a].z + pts[b].z) / 2;
        return <line key={i} x1={pts[a].x} y1={pts[a].y} x2={pts[b].x} y2={pts[b].y} stroke="#fff" strokeWidth={1.4} opacity={0.2 + 0.5 * ((za / r + 1) / 2)} />;
      })}
      {pts.map((p, i) => <circle key={i} cx={p.x} cy={p.y} r={2.6 + 1.6 * ((p.z / r + 1) / 2)} fill="#fff" opacity={0.5 + 0.5 * ((p.z / r + 1) / 2)} />)}
      <circle cx={cx} cy={cy} r={r * (0.26 + 0.04 * Math.sin(f * 0.12)) * (1 + 0.25 * energy)} fill="url(#coreHeart)" />
    </g>
  );
};

export const CoreDefs: React.FC = () => (
  <defs>
    <radialGradient id="coreGlow"><stop offset="0%" stopColor="rgba(190,205,255,0.35)" /><stop offset="100%" stopColor="rgba(190,205,255,0)" /></radialGradient>
    <radialGradient id="coreHeart"><stop offset="0%" stopColor="#fff" /><stop offset="45%" stopColor="rgba(235,240,255,0.7)" /><stop offset="100%" stopColor="rgba(235,240,255,0)" /></radialGradient>
  </defs>
);

