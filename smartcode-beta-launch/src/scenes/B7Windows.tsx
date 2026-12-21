import React from "react";
import { AbsoluteFill, useVideoConfig } from "remotion";
import { useCurrentFrame } from "../lib/time";
import { easeInOut, easeOut, lerp, prog } from "../lib/anim";
import { SANS } from "../lib/fonts";
import { useLayout } from "../lib/layout";
import { Packet, SvgDefs } from "../ui/Kit";
import { Headline } from "../ui/Headline";
import { Phone } from "../ui/Phone";
import { ChatScreen } from "../ui/Screens";
import { DesktopConcept, Monitor } from "../ui/Desktop";

const MSGS = [
  { role: "user" as const, text: "Build a modern website, research the requirements and test the result." },
  { role: "assistant" as const, text: "The team planned 7 tasks. Coding and testing are in progress." },
];

// 8 · Windows Coming Soon (52–57 s): iPhone, camera pulls back to reveal a concept preview of the planned Windows app,
// both connected by a data stream. Marked as a preview; no release date.
export const B7Windows: React.FC<{ dur: number }> = ({ dur }) => {
  const f = useCurrentFrame();
  const { width, height } = useVideoConfig();
  const portrait = useLayout() === "portrait";

  const ph = prog(f, 0, 36, easeOut);
  const pull = prog(f, 24, 110, easeInOut);
  const p0 = portrait ? { x: width / 2, y: height * 0.55, w: 470 } : { x: width / 2, y: height * 0.55, w: 390 };
  const p1 = portrait ? { x: width * 0.25, y: height * 0.74, w: 290 } : { x: width * 0.2, y: height * 0.58, w: 270 };
  const phone = { x: lerp(p0.x, p1.x, pull), y: lerp(p0.y, p1.y, pull), w: lerp(p0.w, p1.w, pull) };
  const mon = portrait ? { x: width / 2, y: height * 0.4, w: 990 } : { x: width * 0.6, y: height * 0.53, w: 980 };
  const monIn = prog(f, 50, 100, easeOut);
  const net = prog(f, 120, 60, easeOut);
  const monH = mon.w * (924 / 1624);

  return (
    <AbsoluteFill>
      <Monitor x={mon.x} y={mon.y + (1 - monIn) * 140} width={mon.w * lerp(0.9, 1, monIn)} rotY={portrait ? 0 : lerp(-26, -10, monIn)} rotX={lerp(8, 2, monIn)} opacity={monIn}>
        <DesktopConcept f={f - 40} chatIn={prog(f, 150, 30, easeOut)} />
        <div style={{ position: "absolute", left: "50%", top: 4, transform: "translateX(-50%)", padding: "7px 18px", borderRadius: 99, background: "rgba(233,194,143,0.18)", boxShadow: "0 0 0 1.5px rgba(233,194,143,0.5)",
          color: "#f0cfa0", fontFamily: SANS, fontSize: 20, fontWeight: 700, letterSpacing: 1.4, whiteSpace: "nowrap" }}>CONCEPT PREVIEW · NOT FINAL</div>
      </Monitor>
      <svg width={width} height={height} style={{ position: "absolute", inset: 0 }}>
        <SvgDefs />
        {net > 0 && [0, 1, 2].map((k) => {
          const pa = portrait ? { x: phone.x + phone.w * 0.5, y: phone.y - phone.w * 0.6 + k * 60 } : { x: phone.x + phone.w * 0.45, y: phone.y - 40 + k * 40 };
          const pb = portrait ? { x: mon.x - mon.w * 0.2 + k * 200, y: mon.y + monH * 0.55 } : { x: mon.x - mon.w * 0.48, y: mon.y - 40 + k * 60 };
          const bend = (-110 - k * 70) * (portrait ? 0.3 : 1);
          const mx = (pa.x + pb.x) / 2, my = (pa.y + pb.y) / 2 + bend;
          return (
            <g key={k} opacity={net}>
              <path d={`M ${pa.x} ${pa.y} Q ${mx} ${my} ${pb.x} ${pb.y}`} stroke="rgba(255,255,255,0.22)" strokeWidth={1.3} strokeDasharray="3 7" strokeDashoffset={-f * (k % 2 ? 1 : -1)} fill="none" />
              <Packet from={pa} to={pb} t={((f + k * 22) % 60) / 60} bend={bend} size={3.6} />
              <Packet from={pb} to={pa} t={((f + k * 22 + 30) % 60) / 60} bend={bend} size={3.6} color="#cfe0ff" />
            </g>
          );
        })}
      </svg>
      <Phone width={phone.w} x={phone.x} y={phone.y + (1 - ph) * 80} rotY={lerp(0, portrait ? 8 : 14, pull)} rotX={2} opacity={ph}>
        <ChatScreen title="Website project" messages={MSGS} emptyOpacity={0} />
      </Phone>
      <Headline lines={["SmartCode for Windows"]} start={70} end={dur + 40} size={portrait ? 74 : 66} x={width / 2} y={portrait ? height * 0.075 : height * 0.085} align="center" />
      <Headline lines={["Coming soon."]} start={104} end={dur + 40} size={portrait ? 36 : 30} x={width / 2} y={portrait ? height * 0.125 : height * 0.155} align="center"
        serif={false} weight={500} color="#c7c7cc" tracking={2} />
    </AbsoluteFill>
  );
};
