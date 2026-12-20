import React from "react";
import { AbsoluteFill, useCurrentFrame, useVideoConfig } from "remotion";
import { clamp, easeIn, easeInOut, easeOut, lerp, prog, rand, spr } from "../lib/anim";
import { interpolate } from "remotion";
import { useLayout } from "../lib/layout";
import { AGENTS } from "../ui/Screens";
import { Headline } from "../ui/Headline";
import { SANS } from "../lib/fonts";
import { IconCheck } from "../ui/Icons";

type Node = { name: string; desc: string; x: number; y: number };


// Scene 3 (9–15 s): the Manager delegates to seven specialist agents; work flows out and results flow back.
export const S3Agents: React.FC<{ dur: number }> = ({ dur }) => {
  const f = useCurrentFrame();
  const { width, height } = useVideoConfig();
  const portrait = useLayout() === "portrait";

  const center = portrait ? { x: width / 2, y: height * 0.585 } : { x: width / 2, y: height * 0.575 };
  const CARD_W = portrait ? 286 : 330;
  const rx = portrait ? 318 : 640;
  const ry = portrait ? 560 : 262;
  const others: Node[] = AGENTS.slice(1).map(([name, desc], i) => {
    const a = portrait ? ((-90 + 30 + i * (300 / 6)) * Math.PI) / 180 : ((-90 + 51.43 * i + 25.7) * Math.PI) / 180;
    // portrait: two columns, alternating sides
    if (portrait) {
      const side = i % 2 === 0 ? -1 : 1;
      const row = i;
      return { name, desc, x: center.x + side * rx, y: center.y - 520 + row * 175 };
    }
    return { name, desc, x: center.x + rx * Math.cos(a), y: center.y + ry * Math.sin(a) };
  });
  const manager: Node = { name: AGENTS[0][0], desc: AGENTS[0][1], x: center.x, y: center.y };

  const exit = prog(f, dur - 22, 18, easeIn);
  const cam = prog(f, 0, dur, easeInOut);
  const tiltX = portrait ? lerp(10, 4, cam) : lerp(16, 6, cam);
  const tiltZ = portrait ? 0 : lerp(-1.2, 0.6, cam);
  const camScale = lerp(0.93, 1.03, cam) + exit * 0.08;

  const mIn = spr(f, 26, { damping: 18, stiffness: 120 });
  const done = prog(f, 300, 20, easeOut);

  const card = (n: Node, i: number, isManager = false) => {
    const t0 = isManager ? 26 : 60 + i * 9;
    const s = isManager ? mIn : spr(f, t0, { damping: 17, stiffness: 110 });
    const fly = isManager ? 1 : s;
    const x = lerp(center.x, n.x, fly);
    const y = lerp(center.y, n.y, fly);
    const arrive = isManager ? 0 : 158 + i * 7; // delegation pulse arrives
    const work = isManager ? prog(f, 150, 170, easeInOut) : prog(f, arrive, 60 + rand(i) * 50, easeInOut);
    const active = isManager ? prog(f, 140, 20) : prog(f, arrive, 10) * (1 - prog(f, arrive + 90 + rand(i) * 30, 20));
    const check = isManager ? done : prog(f, arrive + 70 + rand(i) * 50, 14, easeOut);
    const w = isManager ? CARD_W + (portrait ? 20 : 30) : CARD_W;
    return (
      <div key={n.name} style={{ position: "absolute", left: x - w / 2, top: y - 58, width: w, opacity: Math.min(1, s * 1.4),
        transform: `scale(${lerp(0.7, 1, s)}) translateZ(${isManager ? 40 : 0}px)`,
        filter: s < 0.98 ? `blur(${(1 - s) * 10}px)` : undefined }}>
        <div style={{ position: "relative", borderRadius: 20, padding: "18px 20px 20px", background: isManager ? "rgba(46,46,48,0.96)" : "rgba(34,34,36,0.94)",
          boxShadow: `0 0 0 1px rgba(255,255,255,${0.07 + 0.12 * active}), 0 20px 50px rgba(0,0,0,0.55), 0 0 ${40 * active}px rgba(255,255,255,${0.06 * active})`,
          fontFamily: SANS }}>
          <div style={{ display: "flex", alignItems: "center", gap: 10 }}>
            <div style={{ width: 9, height: 9, borderRadius: 5, background: check > 0.5 ? "#7fd39b" : `rgba(255,255,255,${0.25 + 0.75 * active})`,
              boxShadow: active > 0.1 ? `0 0 12px rgba(255,255,255,${0.5 * active})` : undefined }} />
            <div style={{ fontSize: isManager ? 26 : 23, fontWeight: 600, color: "#fff", letterSpacing: -0.4, flex: 1 }}>{n.name}</div>
            <div style={{ opacity: check, transform: `scale(${lerp(0.5, 1, check)})` }}><IconCheck size={22} color="#7fd39b" stroke={2.4} /></div>
          </div>
          <div style={{ fontSize: 15.5, color: "#9c9c9c", marginTop: 7, lineHeight: 1.35, height: portrait ? 63 : 42, overflow: "hidden" }}>{n.desc}</div>
          <div style={{ marginTop: 12, height: 3, borderRadius: 2, background: "rgba(255,255,255,0.08)", overflow: "hidden" }}>
            <div style={{ width: `${work * 100}%`, height: "100%", background: "linear-gradient(90deg, rgba(255,255,255,0.35), #fff)" }} />
          </div>
        </div>
      </div>
    );
  };

  // connection lines + pulses
  const lines = others.map((n, i) => {
    const drawP = prog(f, 74 + i * 9, 34, easeOut);
    const sx = manager.x, sy = manager.y, ex = n.x, ey = n.y;
    const mx = (sx + ex) / 2, my = (sy + ey) / 2 - (portrait ? 0 : 40);
    const d = `M ${sx} ${sy} Q ${mx} ${my} ${ex} ${ey}`;
    const len = Math.hypot(ex - sx, ey - sy) * 1.05;
    const q = (t: number) => ({
      x: (1 - t) * (1 - t) * sx + 2 * (1 - t) * t * mx + t * t * ex,
      y: (1 - t) * (1 - t) * sy + 2 * (1 - t) * t * my + t * t * ey,
    });
    const outT = interpolate(f, [128 + i * 7, 158 + i * 7], [0, 1], { ...clamp, easing: easeInOut });
    const backStart = 228 + rand(i + 3) * 40;
    const backT = interpolate(f, [backStart, backStart + 34], [1, 0], { ...clamp, easing: easeInOut });
    const showOut = f >= 128 + i * 7 && f <= 160 + i * 7;
    const showBack = f >= backStart && f <= backStart + 36;
    const pt = showOut ? q(outT) : showBack ? q(backT) : null;
    return (
      <g key={n.name}>
        <path d={d} fill="none" stroke="rgba(255,255,255,0.16)" strokeWidth={1.6} strokeDasharray={len} strokeDashoffset={len * (1 - drawP)} />
        {pt && (
          <g>
            <circle cx={pt.x} cy={pt.y} r={16} fill="url(#pulseGlow)" />
            <circle cx={pt.x} cy={pt.y} r={4.2} fill={showBack ? "#c9f0d6" : "#fff"} />
          </g>
        )}
      </g>
    );
  });

  return (
    <AbsoluteFill style={{ opacity: 1 - exit }}>
      <AbsoluteFill style={{ perspective: 2400 }}>
        <AbsoluteFill style={{ transformStyle: "preserve-3d", transform: `rotateX(${tiltX}deg) rotateZ(${tiltZ}deg) scale(${camScale})`,
          transformOrigin: `${center.x}px ${center.y}px` }}>
          <svg width={width} height={height} style={{ position: "absolute", inset: 0 }}>
            <defs>
              <radialGradient id="pulseGlow"><stop offset="0%" stopColor="rgba(255,255,255,0.55)" /><stop offset="100%" stopColor="rgba(255,255,255,0)" /></radialGradient>
            </defs>
            {lines}
          </svg>
          {others.map((n, i) => card(n, i))}
          {card(manager, 0, true)}
        </AbsoluteFill>
      </AbsoluteFill>
      <Headline lines={["Meet your AI team."]} start={14} size={portrait ? 92 : 96} x={width / 2} y={portrait ? height * 0.115 : height * 0.12} align="center" />
    </AbsoluteFill>
  );
};
