import React from "react";
import { MONO, SANS } from "../lib/fonts";
import { rand } from "../lib/anim";

/** CSS-3D server enclosure: front panel with server units, blinking status LEDs, vents; lit top and side faces. */
export const Rack: React.FC<{ x: number; y: number; w: number; h: number; d?: number; rotY?: number; rotX?: number; f: number; units?: number;
  label?: string; sub?: string; activity?: number; opacity?: number }> = ({ x, y, w, h, d = 220, rotY = -24, rotX = -8, f, units = 7, label, sub, activity = 1, opacity = 1 }) => {
  const uh = (h - 40) / units;
  const face = (extra: React.CSSProperties): React.CSSProperties => ({ position: "absolute", left: 0, top: 0, backfaceVisibility: "hidden", ...extra });
  return (
    <div style={{ position: "absolute", left: x, top: y, width: 0, height: 0, perspective: 2400, opacity }}>
      <div style={{ position: "absolute", left: -w / 2, top: -h / 2, width: w, height: h, transformStyle: "preserve-3d", transform: `rotateX(${rotX}deg) rotateY(${rotY}deg)` }}>
        {/* front */}
        <div style={face({ width: w, height: h, transform: `translateZ(${d / 2}px)`, borderRadius: 10,
          background: "linear-gradient(180deg,#2a2a2d,#161618)", boxShadow: "inset 0 0 0 1.5px rgba(255,255,255,0.12)" })}>
          {new Array(units).fill(0).map((_, i) => {
            const busy = rand(i * 3.1) < 0.75;
            return (
              <div key={i} style={{ position: "absolute", left: 14, right: 14, top: 20 + i * uh + 3, height: uh - 6, borderRadius: 5,
                background: "linear-gradient(180deg,#232326,#1b1b1d)", boxShadow: "inset 0 0 0 1px rgba(255,255,255,0.07)", display: "flex", alignItems: "center", padding: "0 12px", gap: 7 }}>
                {[0, 1, 2].map((k) => {
                  const on = busy && Math.sin(f * (0.13 + rand(i * 7 + k) * 0.35) + rand(i + k * 11) * 20) > 0.15 - 0.6 * (1 - activity) ? 1 : 0;
                  const col = k === 0 ? "142,220,170" : k === 1 ? "160,200,255" : "255,255,255";
                  return <div key={k} style={{ width: 6, height: 6, borderRadius: 3, background: `rgba(${col},${0.18 + 0.82 * on * activity})`,
                    boxShadow: on && activity > 0.3 ? `0 0 8px rgba(${col},0.9)` : undefined }} />;
                })}
                <div style={{ flex: 1 }} />
                {new Array(9).fill(0).map((_, k) => <div key={k} style={{ width: 3, height: uh * 0.42, borderRadius: 2, background: "rgba(0,0,0,0.55)", boxShadow: "1px 0 0 rgba(255,255,255,0.05)" }} />)}
              </div>
            );
          })}
        </div>
        {/* side (right) */}
        <div style={face({ width: d, height: h, left: w - d / 2, transform: `rotateY(90deg)`, borderRadius: 8,
          background: "linear-gradient(90deg,#1d1d20,#0c0c0d)", boxShadow: "inset 0 0 0 1px rgba(255,255,255,0.06)" })} />
        {/* side (left) */}
        <div style={face({ width: d, height: h, left: -d / 2, transform: `rotateY(-90deg)`, borderRadius: 8, background: "linear-gradient(90deg,#0c0c0d,#26262a)" })} />
        {/* top */}
        <div style={face({ width: w, height: d, top: -d / 2, transform: `rotateX(90deg)`, borderRadius: 8, background: "linear-gradient(180deg,#121214,#3a3a3e)" })} />
      </div>
      {label && (
        <div style={{ position: "absolute", left: 0, top: h / 2 + 34, transform: "translateX(-50%)", textAlign: "center", whiteSpace: "nowrap" }}>
          <div style={{ fontFamily: SANS, fontSize: 21, fontWeight: 650, color: "#fff" }}>{label}</div>
          {sub && <div style={{ fontFamily: MONO, fontSize: 15, color: "#8e8e93", marginTop: 5 }}>{sub}</div>}
        </div>
      )}
    </div>
  );
};
