import React from "react";
import { AbsoluteFill, useVideoConfig } from "remotion";
import { useCurrentFrame } from "../lib/time";
import { easeIn, easeOut, easeSoft, lerp, prog } from "../lib/anim";
import { MONO, SANS } from "../lib/fonts";
import { useLayout } from "../lib/layout";
import { Captions, Label, Packet, SvgDefs, Tag } from "../ui/Kit";
import { CoreDefs, EngineCore } from "../ui/Engine";
import { GlyphTile, PROVIDERS } from "../ui/Screens2";

const STEPS = ["Add API key", "Verify", "Fetch models", "Model Selection", "Agent Assignment"];
const TEAM: [string, string][] = [
  ["Planning", "Define requirements"], ["Research", "Research the requirements"], ["Coding", "Build the website"], ["Testing", "Write and run tests"],
  ["Review", "Review the result"], ["Security", "Check permissions"], ["Worker", "Run long jobs"],
];
const B = 292; // agents part starts
const SEND0 = 40, SEND_DT = 10, WORK = 70, BACK = 24;

// 3 · Connected Intelligence (15–24 s): providers dock onto the SmartCode Engine via API streams; then the eight built-in agents
// work on one goal together — the Manager plans and delegates, the agents work in parallel, results flow back.
export const B3Connected: React.FC<{ dur: number }> = ({ dur }) => {
  const f = useCurrentFrame();
  const { width, height } = useVideoConfig();
  const portrait = useLayout() === "portrait";

  // ── part A: engine + providers ──
  const core = { x: width / 2, y: portrait ? height * 0.47 : height * 0.55, r: portrait ? 120 : 108 };
  const aOut = prog(f, B - 50, 50, easeIn);
  const coreIn = prog(f, 6, 60, easeOut);
  const rx = portrait ? 380 : 650, ry = portrait ? 560 : 300;
  const mods = PROVIDERS.slice(0, 10).map((p, i) => {
    const a = (i / 10) * Math.PI * 2 - Math.PI / 2 + f * 0.0016;
    const inP = prog(f, 18 + i * 7, 46, easeOut);
    const k = lerp(1.5, 1, inP) * lerp(1, 0.15, aOut);
    return { p, i, x: core.x + Math.cos(a) * rx * k, y: core.y + Math.sin(a) * ry * k, inP, conn: prog(f, 70 + i * 9, 26, easeSoft), z: Math.sin(a) };
  });
  const step = Math.floor((f - 60) / 42);
  const energy = f > 60 ? 0.55 + 0.45 * Math.sin(f * 0.2) : 0;

  // ── part B: agents ──
  const b = f - B;
  const netIn = prog(b, 0, 40, easeOut);
  const cx = width / 2, cy = portrait ? height * 0.53 : height * 0.585;
  const nodes = TEAM.map((t, i) => {
    const a = (i / TEAM.length) * Math.PI * 2 - Math.PI / 2 + Math.sin(f * 0.004) * 0.04;
    const arx = portrait ? 360 : 640, ary = portrait ? 610 : 310;
    const sendAt = SEND0 + i * SEND_DT, doneAt = sendAt + 26 + WORK + (i % 3) * 12;
    return { t, i, p: { x: cx + Math.cos(a) * arx, y: cy + Math.sin(a) * ary + Math.sin(f * 0.02 + i) * 6, s: 1 + Math.sin(a) * 0.06 }, sendAt, doneAt };
  });
  const done = nodes.filter((n) => b >= n.doneAt + BACK).length;

  return (
    <AbsoluteFill>
      {aOut < 1 && (
        <AbsoluteFill style={{ opacity: 1 - aOut * 0.9 }}>
          <svg width={width} height={height} style={{ position: "absolute", inset: 0 }}>
            <SvgDefs /><CoreDefs />
            {mods.map((m) => (
              <g key={m.i} opacity={m.inP}>
                <line x1={core.x} y1={core.y} x2={m.x} y2={m.y} stroke={m.conn > 0.99 ? m.p.color : "rgba(255,255,255,0.2)"} strokeOpacity={m.conn > 0.99 ? 0.45 : 1}
                  strokeWidth={1.4} strokeDasharray="5 7" strokeDashoffset={-f * 1.2} />
                {m.conn > 0 && m.conn < 1 && <Packet from={m} to={core} t={m.conn} bend={0} size={5} color={m.p.color} />}
                {m.conn >= 1 && <Packet from={core} to={m} t={((f + m.i * 13) % 60) / 60} bend={0} size={3.5} />}
                {m.conn >= 1 && <Packet from={m} to={core} t={((f + m.i * 13 + 30) % 60) / 60} bend={0} size={3.5} color={m.p.color} />}
              </g>
            ))}
            <EngineCore cx={core.x} cy={core.y} r={core.r * lerp(1, 0.4, aOut)} f={f} energy={energy} appear={coreIn} />
          </svg>
          {mods.map((m) => (
            <div key={m.i} style={{ position: "absolute", left: m.x, top: m.y, transform: `translate(-50%,-50%) scale(${(1 + m.z * 0.05) * lerp(0.7, 1, m.inP) * lerp(1, 0.4, aOut)})`,
              opacity: m.inP * (1 - aOut), display: "flex", alignItems: "center", gap: 12, padding: "10px 18px 10px 10px", borderRadius: 18, whiteSpace: "nowrap",
              background: "linear-gradient(160deg, rgba(50,50,54,0.95), rgba(26,26,28,0.95))", fontFamily: SANS, fontSize: portrait ? 23 : 22, fontWeight: 600, color: "#fff",
              boxShadow: `0 0 0 1px ${m.conn >= 1 ? m.p.color + "88" : "rgba(255,255,255,0.12)"}, 0 18px 40px rgba(0,0,0,0.5), 0 0 ${m.conn >= 1 ? 30 : 0}px ${m.p.color}33` }}>
              <GlyphTile p={m.p} size={36} radius={10} />{m.p.name}
            </div>
          ))}
          <div style={{ position: "absolute", left: core.x, top: core.y + core.r * 1.7, transform: "translateX(-50%)", opacity: coreIn * (1 - aOut), textAlign: "center", whiteSpace: "nowrap" }}>
            <Label style={{ color: "#e5e5ea", fontSize: 15 }}>SmartCode Engine</Label>
          </div>
          {/* connection steps */}
          <div style={{ position: "absolute", left: width / 2, top: portrait ? height * 0.9 : height * 0.92, transform: "translateX(-50%)", display: "flex", gap: portrait ? 10 : 14,
            opacity: prog(f, 56, 24) * (1 - aOut), flexWrap: portrait ? "wrap" : "nowrap", justifyContent: "center", width: portrait ? width * 0.9 : undefined }}>
            {STEPS.map((s, i) => {
              const on = step >= i;
              return (
                <div key={s} style={{ display: "flex", alignItems: "center", gap: 9, padding: "8px 15px", borderRadius: 99, fontFamily: SANS, fontSize: portrait ? 19 : 18, fontWeight: 600,
                  whiteSpace: "nowrap", color: on ? "#fff" : "#636366", background: on ? "rgba(255,255,255,0.1)" : "rgba(255,255,255,0.03)", boxShadow: `0 0 0 1px rgba(255,255,255,${on ? 0.22 : 0.06})` }}>
                  <span style={{ fontFamily: MONO, fontSize: 14, color: on ? "#8fdcaa" : "#48484a" }}>{on ? "✓" : i + 1}</span>{s}
                </div>
              );
            })}
          </div>
        </AbsoluteFill>
      )}

      {b > -4 && (
        <AbsoluteFill style={{ opacity: netIn, transform: `scale(${lerp(0.92, 1, netIn)})` }}>
          <svg width={width} height={height} style={{ position: "absolute", inset: 0 }}>
            <SvgDefs />
            {nodes.map((n) => (
              <line key={n.i} x1={cx} y1={cy} x2={n.p.x} y2={n.p.y} stroke={b >= n.doneAt + BACK ? "rgba(143,220,170,0.4)" : "rgba(255,255,255,0.16)"} strokeWidth={1.3}
                strokeDasharray="4 6" strokeDashoffset={-f} opacity={prog(b, n.sendAt - 18, 18)} />
            ))}
            {nodes.map((n) => (
              <g key={n.i}>
                <Packet from={{ x: cx, y: cy }} to={n.p} t={prog(b, n.sendAt, 26, easeSoft)} bend={-40} size={4.5} />
                <Packet from={n.p} to={{ x: cx, y: cy }} t={prog(b, n.doneAt, BACK, easeSoft)} bend={40} size={4.5} color="#a6f0c0" />
              </g>
            ))}
          </svg>
          <div style={{ position: "absolute", left: cx, top: cy, transform: "translate(-50%,-50%)", width: portrait ? 400 : 380, padding: "22px 26px", borderRadius: 26, boxSizing: "border-box",
            background: "linear-gradient(160deg, rgba(58,58,62,0.97), rgba(28,28,30,0.97))", boxShadow: "0 0 0 1px rgba(255,255,255,0.2), 0 0 80px rgba(255,255,255,0.1), 0 30px 70px rgba(0,0,0,0.6)",
            fontFamily: SANS, color: "#fff" }}>
            <div style={{ display: "flex", alignItems: "center", gap: 10, fontSize: 30, fontWeight: 700, letterSpacing: -0.5 }}>
              <span style={{ width: 11, height: 11, borderRadius: 6, background: "#fff", boxShadow: "0 0 12px #fff" }} />Manager
            </div>
            <div style={{ fontSize: 17, color: "#a1a1a6", marginTop: 6 }}>Analyses the goal, plans, delegates and summarises.</div>
            <div style={{ marginTop: 14, height: 6, borderRadius: 3, background: "rgba(255,255,255,0.1)", overflow: "hidden" }}>
              <div style={{ width: `${(done / TEAM.length) * 100}%`, height: "100%", background: "#8fdcaa" }} />
            </div>
            <div style={{ marginTop: 9, fontFamily: MONO, fontSize: 15, color: done === TEAM.length ? "#8fdcaa" : "#c7c7cc" }}>
              {b < SEND0 ? "Planning 7 tasks…" : done === TEAM.length ? "All results collected · summarising" : `Results ${done}/${TEAM.length}`}
            </div>
          </div>
          {nodes.map((n) => {
            const vis = prog(b, n.sendAt - 22, 22);
            const working = b >= n.sendAt + 26 && b < n.doneAt, ok = b >= n.doneAt;
            return (
              <div key={n.i} style={{ position: "absolute", left: n.p.x, top: n.p.y, transform: `translate(-50%,-50%) scale(${n.p.s * lerp(0.85, 1, vis)})`, opacity: vis,
                width: 280, padding: "14px 18px", borderRadius: 18, boxSizing: "border-box", fontFamily: SANS, color: "#fff",
                background: "linear-gradient(160deg, rgba(48,48,52,0.96), rgba(24,24,26,0.96))",
                boxShadow: `0 0 0 1px ${ok ? "rgba(143,220,170,0.4)" : working ? "rgba(255,255,255,0.28)" : "rgba(255,255,255,0.1)"}, 0 18px 44px rgba(0,0,0,0.55)` }}>
                <div style={{ display: "flex", alignItems: "center", gap: 9, fontSize: 22, fontWeight: 650 }}>
                  <span style={{ width: 8, height: 8, borderRadius: 4, background: ok ? "#8fdcaa" : working ? "#fff" : "#5a5a5e", opacity: working ? 0.4 + 0.6 * (0.5 + 0.5 * Math.sin(f * 0.25 + n.i)) : 1 }} />
                  {n.t[0]}<span style={{ flex: 1 }} />
                  <span style={{ fontSize: 13, fontWeight: 600, letterSpacing: 0.6, textTransform: "uppercase", color: ok ? "#8fdcaa" : working ? "#e5e5ea" : "#6e6e73" }}>
                    {ok ? "Done" : working ? "Working" : b >= n.sendAt ? "Assigned" : ""}
                  </span>
                </div>
                <div style={{ fontSize: 16.5, color: "#a1a1a6", marginTop: 5 }}>{n.t[1]}</div>
              </div>
            );
          })}
          <div style={{ position: "absolute", left: width / 2, top: portrait ? height * 0.955 : height * 0.95, transform: "translateX(-50%)", opacity: prog(b, 60, 24) }}><Tag>8 built-in agents</Tag></div>
        </AbsoluteFill>
      )}

      <Captions beats={[{ lines: portrait ? ["Your models.", "Your providers."] : ["Your models. Your providers."], start: 14, end: B - 30 }, { lines: ["An entire AI team."], start: B + 8, end: dur - 14 }]}
        land={{ x: width / 2, y: height * 0.09, size: 64 }} port={{ x: width / 2, y: height * 0.075, size: 68 }} />
    </AbsoluteFill>
  );
};
