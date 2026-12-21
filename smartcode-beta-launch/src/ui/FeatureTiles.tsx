import React from "react";
import { SANS } from "../lib/fonts";
import { clamp, easeInOut, easeOut, prog, rand } from "../lib/anim";
import { interpolate } from "remotion";
import * as I from "./Icons";
import { icosa, project } from "../lib/proj";

// Each tile shows a feature from SmartCode's settings (name + icon as in the app) with a small live visual.
const sk = (w: number | string, o = 0.16, h = 9): React.CSSProperties => ({ width: w, height: h, borderRadius: h / 2, background: `rgba(255,255,255,${o})` });

const DeepSearchViz: React.FC<{ t: number }> = ({ t }) => (
  <div style={{ display: "flex", flexDirection: "column", gap: 13 }}>
    {[0, 1, 2].map((i) => {
      const p = prog(t, 10 + i * 12, 30, easeOut);
      return (
        <div key={i} style={{ display: "flex", alignItems: "center", gap: 12, opacity: p, transform: `translateY(${(1 - p) * 10}px)` }}>
          <div style={{ width: 22, height: 22, borderRadius: 6, background: "rgba(255,255,255,0.14)", display: "flex", alignItems: "center", justifyContent: "center",
            fontSize: 12, fontWeight: 600, color: "#ddd" }}>{i + 1}</div>
          <div style={{ display: "flex", flexDirection: "column", gap: 6 }}>
            <div style={sk(`${(150 + rand(i) * 110) * p}px`, 0.3, 8)} />
            <div style={sk(`${(220 + rand(i + 9) * 60) * p}px`, 0.12, 7)} />
          </div>
        </div>
      );
    })}
  </div>
);

const BarsViz: React.FC<{ t: number }> = ({ t }) => {
  const vals = [0.42, 0.66, 0.5, 0.86, 0.72, 0.95];
  return (
    <div style={{ display: "flex", alignItems: "flex-end", gap: 14, height: 112, borderBottom: "1px solid rgba(255,255,255,0.15)" }}>
      {vals.map((v, i) => {
        const p = prog(t, 8 + i * 5, 34, easeOut);
        return <div key={i} style={{ width: 30, height: 112 * v * p, borderRadius: "7px 7px 2px 2px",
          background: `linear-gradient(180deg, rgba(255,255,255,${0.55 + i * 0.07}), rgba(255,255,255,0.12))` }} />;
      })}
    </div>
  );
};

const CubeViz: React.FC<{ t: number }> = ({ t }) => {
  const s = 84;
  const faces = [
    `translateZ(${s / 2}px)`, `rotateY(180deg) translateZ(${s / 2}px)`, `rotateY(90deg) translateZ(${s / 2}px)`,
    `rotateY(-90deg) translateZ(${s / 2}px)`, `rotateX(90deg) translateZ(${s / 2}px)`, `rotateX(-90deg) translateZ(${s / 2}px)`,
  ];
  return (
    <div style={{ width: 200, height: 120, perspective: 600, display: "flex", alignItems: "center", justifyContent: "center" }}>
      <div style={{ width: s, height: s, position: "relative", transformStyle: "preserve-3d", transform: `rotateX(${-24 + Math.sin(t / 40) * 6}deg) rotateY(${30 + t * 1.3}deg)` }}>
        {faces.map((tr, i) => (
          <div key={i} style={{ position: "absolute", inset: 0, transform: tr, border: "1.5px solid rgba(255,255,255,0.75)", borderRadius: 4,
            background: `rgba(255,255,255,${0.03 + (i % 3) * 0.03})` }} />
        ))}
      </div>
    </div>
  );
};

const PromptViz: React.FC<{ t: number }> = ({ t }) => {
  const p = prog(t, 20, 40, easeInOut);
  return (
    <div style={{ display: "flex", flexDirection: "column", gap: 11, position: "relative" }}>
      {[230, 170, 260, 120].map((w, i) => {
        const target = [260, 210, 240, 180][i];
        return <div key={i} style={{ ...sk(w + (target - w) * p, 0.14 + 0.16 * p * (i === 0 ? 1 : 0.6), 9), marginLeft: i > 0 ? 18 * p : 0 }} />;
      })}
      <div style={{ position: "absolute", right: -46, top: -12, opacity: 0.4 + 0.6 * Math.abs(Math.sin(t / 14)), transform: `scale(${0.85 + 0.15 * Math.sin(t / 10)})` }}>
        <I.IconSparkles size={36} color="#fff" stroke={1.5} />
      </div>
    </div>
  );
};

const PluginsViz: React.FC<{ t: number }> = ({ t }) => {
  const p = prog(t, 10, 40, easeOut);
  return (
    <div style={{ display: "flex", gap: 18, alignItems: "center" }}>
      {[0, 1, 2].map((i) => {
        const on = prog(t, 18 + i * 12, 20, easeOut);
        return (
          <div key={i} style={{ width: 86, height: 86, borderRadius: 20, background: `rgba(255,255,255,${0.05 + 0.08 * on})`,
            border: `1px solid rgba(255,255,255,${0.1 + 0.25 * on})`, display: "flex", alignItems: "center", justifyContent: "center",
            transform: `translateY(${(1 - p) * (i - 1) * 14}px) scale(${0.9 + 0.1 * on})` }}>
            <I.IconPuzzle size={36} color={`rgba(255,255,255,${0.4 + 0.6 * on})`} stroke={1.5} />
          </div>
        );
      })}
    </div>
  );
};

const ConnectViz: React.FC<{ t: number }> = ({ t }) => {
  const nodes = [{ x: 30, y: 60 }, { x: 150, y: 18 }, { x: 150, y: 102 }, { x: 270, y: 60 }];
  const edges = [[0, 1], [0, 2], [1, 3], [2, 3]];
  return (
    <svg width="300" height="120" style={{ overflow: "visible" }}>
      {edges.map(([a, b], i) => {
        const p = prog(t, 8 + i * 7, 26, easeOut);
        const A = nodes[a], B = nodes[b];
        const pulse = ((t + i * 17) % 50) / 50;
        return (
          <g key={i}>
            <line x1={A.x} y1={A.y} x2={A.x + (B.x - A.x) * p} y2={A.y + (B.y - A.y) * p} stroke="rgba(255,255,255,0.35)" strokeWidth="1.6" />
            {p >= 1 && <circle cx={A.x + (B.x - A.x) * pulse} cy={A.y + (B.y - A.y) * pulse} r="3.5" fill="#fff" />}
          </g>
        );
      })}
      {nodes.map((n, i) => {
        const p = prog(t, i * 6, 20, easeOut);
        return <circle key={i} cx={n.x} cy={n.y} r={13 * p} fill="#2c2c2e" stroke="rgba(255,255,255,0.8)" strokeWidth="1.6" />;
      })}
    </svg>
  );
};

const MemoryViz: React.FC<{ t: number }> = ({ t }) => (
  <div style={{ display: "flex", flexWrap: "wrap", gap: 10, width: 300 }}>
    {[120, 90, 150, 70, 110, 130].map((w, i) => {
      const p = prog(t, 6 + i * 7, 22, easeOut);
      return <div key={i} style={{ width: w, height: 32, borderRadius: 16, border: "1px solid rgba(255,255,255,0.16)", background: "rgba(255,255,255,0.06)",
        opacity: p, transform: `scale(${0.8 + 0.2 * p})`, display: "flex", alignItems: "center", paddingLeft: 12 }}>
        <div style={sk(w - 34, 0.25, 7)} />
      </div>;
    })}
  </div>
);

const ScheduleViz: React.FC<{ t: number }> = ({ t }) => (
  <div style={{ display: "flex", alignItems: "center", gap: 26 }}>
    <div style={{ width: 96, height: 96, borderRadius: 48, border: "2px solid rgba(255,255,255,0.7)", position: "relative" }}>
      <div style={{ position: "absolute", left: 47, top: 14, width: 2.5, height: 35, background: "#fff", borderRadius: 2, transformOrigin: "50% 100%",
        transform: `rotate(${t * 6}deg)` }} />
      <div style={{ position: "absolute", left: 47, top: 26, width: 2.5, height: 23, background: "rgba(255,255,255,0.6)", borderRadius: 2, transformOrigin: "50% 100%",
        transform: `rotate(${60 + t * 0.5}deg)` }} />
      <div style={{ position: "absolute", left: 44, top: 44, width: 8, height: 8, borderRadius: 4, background: "#fff" }} />
    </div>
    <div style={{ display: "flex", flexDirection: "column", gap: 12 }}>
      {[0, 1, 2].map((i) => {
        const d = interpolate(t, [20 + i * 20, 30 + i * 20], [0, 1], clamp);
        return (
          <div key={i} style={{ display: "flex", alignItems: "center", gap: 10 }}>
            <div style={{ width: 20, height: 20, borderRadius: 10, border: "1.5px solid rgba(255,255,255,0.5)", background: d > 0.5 ? "#fff" : "transparent",
              display: "flex", alignItems: "center", justifyContent: "center" }}>{d > 0.5 && <I.IconCheck size={14} color="#111" stroke={3} />}</div>
            <div style={sk(110 + i * 20, 0.2 + 0.15 * d, 8)} />
          </div>
        );
      })}
    </div>
  </div>
);

const ProjectsViz: React.FC<{ t: number }> = ({ t }) => (
  <div style={{ display: "flex", flexDirection: "column", gap: 12 }}>
    {["Website Relaunch", "API Server", "Data Analysis"].map((n, i) => {
      const p = prog(t, 8 + i * 10, 26, easeOut);
      return (
        <div key={n} style={{ display: "flex", alignItems: "center", gap: 12, opacity: p, transform: `translateX(${(1 - p) * 14}px)`, fontSize: 18, color: "#d6d6d6" }}>
          <I.IconFolder size={22} color="#bbb" stroke={1.6} />{n}
        </div>
      );
    })}
  </div>
);

const DevViz: React.FC<{ t: number }> = ({ t }) => (
  <div style={{ display: "flex", flexDirection: "column", gap: 9, fontFamily: "'JetBrains Mono', monospace", fontSize: 16 }}>
    {[["{", "#ddd"], ['  "valid": true,', "#a6e3b8"], ['  "tools": 12', "#e9c28f"], ["}", "#ddd"]].map(([l, c], i) => (
      <div key={i} style={{ color: c, opacity: prog(t, 8 + i * 7, 18), whiteSpace: "pre" }}>{l}</div>
    ))}
  </div>
);

const EngineViz: React.FC<{ t: number }> = ({ t }) => {
  const r = 46, cx = 60, cy = 52;
  const pts = icosa.v.map((v) => project({ x: v.x * r, y: v.y * r, z: v.z * r }, t * 0.03, 0.5, r * 5, cx, cy));
  return (
    <svg width="320" height="104" style={{ display: "block" }}>
      {icosa.e.map(([a, b], i) => <line key={i} x1={pts[a].x} y1={pts[a].y} x2={pts[b].x} y2={pts[b].y} stroke="#fff" strokeWidth={1.2}
        opacity={(0.15 + 0.45 * (((pts[a].z + pts[b].z) / 2 / r + 1) / 2)) * prog(t, 4, 24)} />)}
      <circle cx={cx} cy={cy} r={9 + 2 * Math.sin(t * 0.15)} fill="#fff" opacity={0.85} />
      {[0, 1, 2].map((i) => {
        const p = prog(t, 18 + i * 8, 24, easeOut);
        return <g key={i} opacity={p}><path d={`M ${cx + 40} ${cy} C ${cx + 110} ${cy}, ${cx + 120} ${18 + i * 34}, ${cx + 170} ${18 + i * 34}`} stroke="rgba(255,255,255,0.3)" strokeWidth={1.3} fill="none" />
          <rect x={cx + 178} y={8 + i * 34} width={70 + i * 18} height={20} rx={10} fill="rgba(255,255,255,0.14)" /></g>;
      })}
    </svg>
  );
};

export const FEATURES: { name: string; icon: (c: string) => React.ReactNode; Viz: React.FC<{ t: number }> }[] = [
  { name: "DeepSearch", icon: (c) => <I.IconGlobe size={34} color={c} stroke={1.5} />, Viz: DeepSearchViz },
  { name: "Dynamic answers", icon: (c) => <I.IconBars size={34} color={c} stroke={1.7} />, Viz: BarsViz },
  { name: "3D Studio", icon: (c) => <I.IconCube size={34} color={c} stroke={1.5} />, Viz: CubeViz },
  { name: "Prompt Intelligence", icon: (c) => <I.IconSparkles size={34} color={c} stroke={1.4} />, Viz: PromptViz },
  { name: "Plugins & Skills", icon: (c) => <I.IconPuzzle size={34} color={c} stroke={1.5} />, Viz: PluginsViz },
  { name: "Connectors", icon: (c) => <I.IconConnect size={34} color={c} stroke={1.5} />, Viz: ConnectViz },
  { name: "Memory", icon: (c) => <I.IconBrain size={34} color={c} stroke={1.4} />, Viz: MemoryViz },
  { name: "Scheduled work", icon: (c) => <I.IconClock size={34} color={c} stroke={1.5} />, Viz: ScheduleViz },
  { name: "Projects", icon: (c) => <I.IconFolder size={34} color={c} stroke={1.5} />, Viz: ProjectsViz },
  { name: "Developer Tools", icon: (c) => <I.IconCode size={34} color={c} stroke={1.7} />, Viz: DevViz },
  { name: "SmartCode Engine", icon: (c) => (
    <svg width="34" height="34" viewBox="0 0 24 24" fill="none" stroke={c} strokeWidth="1.4" strokeLinejoin="round">
      <path d="M12 2.8l8 4.6v9.2l-8 4.6-8-4.6V7.4z" /><path d="M12 7.5l4 2.3v4.4l-4 2.3-4-2.3V9.8z" /><path d="M12 2.8v4.7M20 7.4l-4 2.4M20 16.6l-4-2.4M12 21.2v-4.7M4 16.6l4-2.4M4 7.4l4 2.4" />
    </svg>), Viz: EngineViz },
];

export const FeatureTile: React.FC<{ i: number; t: number; w: number; h: number }> = ({ i, t, w, h }) => {
  const { name, icon, Viz } = FEATURES[i];
  return (
    <div style={{ width: w, height: h, borderRadius: 30, position: "relative", overflow: "hidden", fontFamily: SANS, color: "#fff",
      background: "linear-gradient(160deg, rgba(44,44,46,0.95) 0%, rgba(26,26,28,0.95) 100%)",
      boxShadow: "0 0 0 1px rgba(255,255,255,0.08), inset 0 1px 0 rgba(255,255,255,0.08), 0 40px 90px rgba(0,0,0,0.6)" }}>
      <div style={{ position: "absolute", left: 32, top: 32, display: "flex", alignItems: "center", gap: 18 }}>
        <div style={{ width: 64, height: 64, borderRadius: 17, background: "linear-gradient(180deg,#3a3a3c,#262628)",
          boxShadow: "inset 0 1px 0 rgba(255,255,255,0.14)", display: "flex", alignItems: "center", justifyContent: "center" }}>{icon("#fff")}</div>
        <div style={{ fontSize: 34, fontWeight: 600, letterSpacing: -0.8 }}>{name}</div>
      </div>
      <div style={{ position: "absolute", left: 36, bottom: 34 }}><Viz t={t} /></div>
    </div>
  );
};
