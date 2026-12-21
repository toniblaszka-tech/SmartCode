import React from "react";
import { AbsoluteFill, useVideoConfig } from "remotion";
import { useCurrentFrame } from "../lib/time";
import { easeIn, easeInOut, easeOut, easeSoft, lerp, prog } from "../lib/anim";
import { SANS } from "../lib/fonts";
import { useLayout } from "../lib/layout";
import { Captions, Packet, SvgDefs } from "../ui/Kit";
import { Headline } from "../ui/Headline";
import { Phone } from "../ui/Phone";
import { ChatScreen } from "../ui/Screens";
import { DesktopConcept, Monitor } from "../ui/Desktop";

// Planned only — none of these exist as a Windows app today.
const PLANNED = ["Native Windows app", "Desktop UI", "Extended coding workspace", "AI model selection & API connections", "Multi-agent system",
  "Local project & file management", "Integrated terminal", "Remote server management", "Cross-device sync", "Continue tasks between iPhone and Windows", "SmartCode Engine"];

const MSGS = [
  { role: "user" as const, text: "Build a modern website, research the requirements and test the result." },
  { role: "assistant" as const, text: "The team planned 7 tasks. Coding and testing are in progress." },
];

// Scene 9 (13 s): SmartCode for Windows — Coming Soon. Clearly marked as a concept preview with planned features; no release date.
export const S09Windows: React.FC<{ dur: number }> = ({ dur }) => {
  const f = useCurrentFrame();
  const { width, height } = useVideoConfig();
  const portrait = useLayout() === "portrait";

  const ph = prog(f, 0, 50, easeOut);
  const pull = prog(f, 110, 150, easeInOut);
  const p0 = portrait ? { x: width / 2, y: height * 0.55, w: 480 } : { x: width / 2, y: height * 0.55, w: 400 };
  const p1 = portrait ? { x: width * 0.24, y: height * 0.73, w: 290 } : { x: width * 0.2, y: height * 0.56, w: 270 };
  const phone = { x: lerp(p0.x, p1.x, pull), y: lerp(p0.y, p1.y, pull), w: lerp(p0.w, p1.w, pull) };
  const mon = portrait ? { x: width / 2, y: height * 0.36, w: 990 } : { x: width * 0.6, y: height * 0.47, w: 1010 };
  const monIn = prog(f, 150, 110, easeOut);
  const chatFly = prog(f, 300, 90, easeInOut);
  const chatIn = prog(f, 385, 30, easeOut);
  const net = prog(f, 520, 80, easeSoft);
  const out = prog(f, dur - 30, 28, easeIn);

  const from = { x: phone.x + phone.w * 0.3, y: phone.y - phone.w * 0.6 };
  const to = { x: mon.x + mon.w * 0.33, y: mon.y - mon.w * 0.1 };
  const monH = mon.w * (924 / 1624);

  return (
    <AbsoluteFill style={{ opacity: 1 - out }}>
      <Monitor x={mon.x} y={mon.y + (1 - monIn) * 140} width={mon.w * lerp(0.9, 1, monIn)} rotY={portrait ? 0 : lerp(-26, -10, monIn) + net * 4} rotX={lerp(8, 2, monIn)} opacity={monIn}>
        <DesktopConcept f={f - 150} chatIn={chatIn} />
        <div style={{ position: "absolute", left: "50%", top: 4, transform: "translateX(-50%)", padding: "7px 18px", borderRadius: 99, background: "rgba(233,194,143,0.18)", boxShadow: "0 0 0 1.5px rgba(233,194,143,0.5)",
          color: "#f0cfa0", fontFamily: SANS, fontSize: 20, fontWeight: 700, letterSpacing: 1.4 }}>CONCEPT PREVIEW · NOT FINAL</div>
      </Monitor>

      <svg width={width} height={height} style={{ position: "absolute", inset: 0 }}>
        <SvgDefs />
        {chatFly > 0 && chatFly < 1 && [0, 1, 2, 3, 4].map((k) => <Packet key={k} from={from} to={to} t={chatFly - k * 0.05} bend={-160} size={4} color="#cfe0ff" />)}
        {net > 0 && [0, 1, 2].map((k) => {
          const bend = -110 - k * 70;
          const a = { x: phone.x + phone.w * 0.45, y: phone.y - 40 + k * 40 }, b = { x: mon.x - mon.w * 0.48, y: mon.y - 40 + k * 60 };
          const pa = portrait ? { x: phone.x + phone.w * 0.5, y: phone.y - phone.w * 0.6 + k * 60 } : a;
          const pb = portrait ? { x: mon.x - mon.w * 0.2 + k * 200, y: mon.y + monH * 0.55 } : b;
          const mx = (pa.x + pb.x) / 2, my = (pa.y + pb.y) / 2 + bend * (portrait ? 0.3 : 1);
          return (
            <g key={k} opacity={net}>
              <path d={`M ${pa.x} ${pa.y} Q ${mx} ${my} ${pb.x} ${pb.y}`} stroke="rgba(255,255,255,0.2)" strokeWidth={1.3} strokeDasharray="3 7" strokeDashoffset={-f * (k % 2 ? 1 : -1)} fill="none" />
              <Packet from={pa} to={pb} t={((f + k * 22) % 70) / 70} bend={my - (pa.y + pb.y) / 2} size={3.4} />
              <Packet from={pb} to={pa} t={((f + k * 22 + 35) % 70) / 70} bend={my - (pa.y + pb.y) / 2} size={3.4} color="#cfe0ff" />
            </g>
          );
        })}
      </svg>

      {/* the chat travelling from iPhone to PC */}
      {chatFly > 0 && chatFly < 1 && (() => {
        const t = chatFly, mx = (from.x + to.x) / 2, my = (from.y + to.y) / 2 - 160;
        const x = (1 - t) ** 2 * from.x + 2 * (1 - t) * t * mx + t * t * to.x, y = (1 - t) ** 2 * from.y + 2 * (1 - t) * t * my + t * t * to.y;
        return (
          <div style={{ position: "absolute", left: x, top: y, transform: `translate(-50%,-50%) scale(${lerp(0.8, 1.1, Math.sin(t * Math.PI))})`, opacity: Math.sin(t * Math.PI) * 1.4,
            padding: "12px 18px", borderRadius: 16, background: "#2a2a2a", boxShadow: "0 0 0 1px rgba(255,255,255,0.18), 0 0 40px rgba(200,220,255,0.25)", fontFamily: SANS, fontSize: 18,
            color: "#fff", whiteSpace: "nowrap" }}>Website project · chat</div>
        );
      })()}

      <Phone width={phone.w} x={phone.x} y={phone.y + (1 - ph) * 80} rotY={lerp(0, portrait ? 8 : 14, pull)} rotX={2} opacity={ph}>
        <ChatScreen title="Website project" messages={MSGS} emptyOpacity={0} />
      </Phone>

      {/* planned features */}
      {portrait ? (
        <div style={{ position: "absolute", left: width * 0.47, top: height * 0.6, display: "flex", flexDirection: "column", gap: 9 }}>
          <div style={{ fontFamily: SANS, fontSize: 16, fontWeight: 700, letterSpacing: 1.6, color: "#e9c28f", marginBottom: 4, opacity: prog(f, 400, 20) }}>PLANNED FEATURES</div>
          {PLANNED.map((p, i) => (
            <div key={p} style={{ fontFamily: SANS, fontSize: 21, color: "#e5e5ea", opacity: prog(f, 410 + i * 9, 20), display: "flex", gap: 10, alignItems: "center" }}>
              <span style={{ width: 6, height: 6, borderRadius: 3, background: "#e9c28f" }} />{p}
            </div>
          ))}
        </div>
      ) : (
        <div style={{ position: "absolute", left: 0, right: 0, top: height * 0.905, height: 56, overflow: "hidden", opacity: prog(f, 400, 30),
          maskImage: "linear-gradient(90deg, transparent, #000 12%, #000 88%, transparent)", WebkitMaskImage: "linear-gradient(90deg, transparent, #000 12%, #000 88%, transparent)" }}>
          <div style={{ display: "flex", gap: 14, alignItems: "center", transform: `translateX(${width * 0.9 - (f - 400) * 3.2}px)`, whiteSpace: "nowrap" }}>
            <span style={{ fontFamily: SANS, fontSize: 17, fontWeight: 700, letterSpacing: 1.6, color: "#e9c28f", marginRight: 8 }}>PLANNED FEATURES</span>
            {PLANNED.map((p) => (
              <span key={p} style={{ padding: "10px 18px", borderRadius: 99, background: "rgba(255,255,255,0.06)", boxShadow: "0 0 0 1px rgba(255,255,255,0.12)", fontFamily: SANS, fontSize: 19, color: "#e5e5ea" }}>{p}</span>
            ))}
          </div>
        </div>
      )}

      <Captions beats={[{ lines: ["Beyond mobile."], start: 16, end: 150 }, { lines: ["A new desktop experience."], start: 166, end: 320 },
        { lines: portrait ? ["Your intelligence.", "Across devices."] : ["Your intelligence. Across devices."], start: 336, end: 510 }]}
        land={{ x: width / 2, y: height * 0.09, size: 62 }} port={{ x: width / 2, y: height * 0.085, size: 66 }} />
      {f >= 520 && (
        <>
          <Headline lines={["SmartCode for Windows"]} start={528} end={dur - 20} size={portrait ? 70 : 66} x={width / 2} y={portrait ? height * 0.07 : height * 0.075} align="center" />
          <Headline lines={["Coming Soon."]} start={570} end={dur - 20} size={portrait ? 34 : 30} x={width / 2} y={portrait ? height * 0.115 : height * 0.14} align="center"
            serif={false} weight={500} color="#c7c7cc" tracking={2} />
        </>
      )}
    </AbsoluteFill>
  );
};
