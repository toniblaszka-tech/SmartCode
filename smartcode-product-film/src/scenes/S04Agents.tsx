import React from "react";
import { AbsoluteFill, useVideoConfig } from "remotion";
import { useCurrentFrame } from "../lib/time";
import { easeIn, easeOut, easeSoft, lerp, prog } from "../lib/anim";
import { MONO, SANS } from "../lib/fonts";
import { useLayout } from "../lib/layout";
import { Captions, Packet, SvgDefs, Tag } from "../ui/Kit";
import { Phone } from "../ui/Phone";
import { AgentsScreen } from "../ui/Screens";

const TEAM: [string, string][] = [
  ["Planning", "Define requirements"],
  ["Research", "Research the requirements"],
  ["Coding", "Build the website"],
  ["Testing", "Write and run tests"],
  ["Review", "Review the result"],
  ["Security", "Check permissions"],
  ["Worker", "Run long jobs"],
];
const SEND0 = 70, SEND_DT = 16, WORK = 120, BACK = 34;

// Scene 4 (12 s): the Manager breaks the goal down, delegates to seven agents, collects results; then the real agent list.
export const S04Agents: React.FC<{ dur: number }> = ({ dur }) => {
  const f = useCurrentFrame();
  const { width, height } = useVideoConfig();
  const portrait = useLayout() === "portrait";

  const netIn = prog(f, 4, 50, easeOut);
  const netOut = prog(f, 396, 40, easeIn);
  const cx = width / 2, cy = portrait ? height * 0.53 : height * 0.585;
  const nodes = TEAM.map((t, i) => {
    const a = (i / TEAM.length) * Math.PI * 2 - Math.PI / 2 + Math.sin(f * 0.004) * 0.04;
    const rx = portrait ? 360 : 640, ry = portrait ? 610 : 310;
    const depth = Math.sin(a);
    const p = { x: cx + Math.cos(a) * rx, y: cy + Math.sin(a) * ry + Math.sin(f * 0.02 + i) * 6, s: 1 + depth * 0.06, z: depth };
    const sendAt = SEND0 + i * SEND_DT;
    const doneAt = sendAt + 30 + WORK + (i % 3) * 18;
    return { t, i, p, sendAt, doneAt };
  });
  const done = nodes.filter((n) => f >= n.doneAt + BACK).length;

  const phIn = prog(f, 420, 60, easeOut);
  const pw = portrait ? 480 : 392;
  const px = portrait ? width / 2 : width * 0.7;
  const py = portrait ? height * 0.58 : height * 0.535;
  const out = prog(f, dur - 24, 22, easeIn);

  return (
    <AbsoluteFill style={{ opacity: 1 - out }}>
      {netOut < 1 && (
        <AbsoluteFill style={{ opacity: netIn * (1 - netOut), transform: `scale(${lerp(0.94, 1, netIn) * lerp(1, 0.85, netOut)})`, filter: netOut > 0.02 ? `blur(${netOut * 10}px)` : undefined }}>
          <svg width={width} height={height} style={{ position: "absolute", inset: 0 }}>
            <SvgDefs />
            {nodes.map((n) => (
              <line key={n.i} x1={cx} y1={cy} x2={n.p.x} y2={n.p.y} stroke={f >= n.doneAt + BACK ? "rgba(143,220,170,0.35)" : "rgba(255,255,255,0.16)"} strokeWidth={1.3}
                strokeDasharray="4 6" strokeDashoffset={-f} opacity={prog(f, n.sendAt - 20, 20)} />
            ))}
            {nodes.map((n) => (
              <g key={n.i}>
                <Packet from={{ x: cx, y: cy }} to={n.p} t={prog(f, n.sendAt, 30, easeSoft)} bend={-40} size={4.5} />
                <Packet from={n.p} to={{ x: cx, y: cy }} t={prog(f, n.doneAt, BACK, easeSoft)} bend={40} size={4.5} color="#a6f0c0" />
              </g>
            ))}
          </svg>
          {/* manager */}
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
              {f < SEND0 ? "Planning 7 tasks…" : done === TEAM.length ? "All results collected · summarising" : `Results ${done}/${TEAM.length}`}
            </div>
          </div>
          {nodes.map((n) => {
            const vis = prog(f, n.sendAt - 26, 26);
            const working = f >= n.sendAt + 30 && f < n.doneAt;
            const ok = f >= n.doneAt;
            const s = n.p.s;
            return (
              <div key={n.i} style={{ position: "absolute", left: n.p.x, top: n.p.y, transform: `translate(-50%,-50%) scale(${s * lerp(0.85, 1, vis)})`, opacity: vis,
                width: portrait ? 280 : 280, padding: "14px 18px", borderRadius: 18, boxSizing: "border-box", fontFamily: SANS, color: "#fff",
                background: "linear-gradient(160deg, rgba(48,48,52,0.96), rgba(24,24,26,0.96))",
                boxShadow: `0 0 0 1px ${ok ? "rgba(143,220,170,0.4)" : working ? "rgba(255,255,255,0.28)" : "rgba(255,255,255,0.1)"}, 0 18px 44px rgba(0,0,0,0.55)` }}>
                <div style={{ display: "flex", alignItems: "center", gap: 9, fontSize: 22, fontWeight: 650 }}>
                  <span style={{ width: 8, height: 8, borderRadius: 4, background: ok ? "#8fdcaa" : working ? "#fff" : "#5a5a5e",
                    opacity: working ? 0.4 + 0.6 * (0.5 + 0.5 * Math.sin(f * 0.25 + n.i)) : 1 }} />
                  {n.t[0]}
                  <span style={{ flex: 1 }} />
                  <span style={{ fontSize: 13, fontWeight: 600, letterSpacing: 0.6, textTransform: "uppercase", color: ok ? "#8fdcaa" : working ? "#e5e5ea" : "#6e6e73" }}>
                    {ok ? "Done" : working ? "Working" : f >= n.sendAt ? "Assigned" : ""}
                  </span>
                </div>
                <div style={{ fontSize: 16.5, color: "#a1a1a6", marginTop: 5 }}>{n.t[1]}</div>
              </div>
            );
          })}
        </AbsoluteFill>
      )}

      {f >= 410 && (
        <AbsoluteFill style={{ opacity: phIn }}>
          <AbsoluteFill style={{ background: `radial-gradient(ellipse ${pw * 1.4}px ${pw * 2}px at ${(px / width) * 100}% ${(py / height) * 100}%, rgba(255,255,255,0.07), rgba(0,0,0,0) 70%)` }} />
          <Phone width={pw} x={px} y={py + (1 - phIn) * 120} rotY={portrait ? 0 : lerp(-16, -7, prog(f, 410, 300, easeSoft))} rotX={2}>
            <AgentsScreen />
          </Phone>
          {!portrait && (
            <div style={{ position: "absolute", left: width * 0.085, top: height * 0.62, opacity: prog(f, 520, 30), display: "flex", flexDirection: "column", gap: 12, alignItems: "flex-start" }}>
              <Tag>8 built-in agents</Tag><Tag>Parallel tasks · retries · cost limit</Tag><Tag>Pause · resume · cancel</Tag>
            </div>
          )}
        </AbsoluteFill>
      )}

      <Captions beats={[{ lines: ["Not just an assistant."], start: 16, end: 190 }, { lines: ["An entire AI team."], start: 206, end: 392 }]}
        land={{ x: width / 2, y: height * 0.1, size: 66 }} port={{ x: width / 2, y: height * 0.08, size: 66 }} />
      <Captions beats={[{ lines: portrait ? ["Plan. Research. Build.", "Test. Review."] : ["Plan. Research.", "Build. Test.", "Review."], start: 446, end: dur - 26 }]}
        land={{ x: width * 0.085, y: height * 0.38, align: "left", size: 76 }} port={{ x: width / 2, y: height * 0.1, size: 66 }} />
    </AbsoluteFill>
  );
};

