import React from "react";
import { AbsoluteFill, useVideoConfig } from "remotion";
import { useCurrentFrame } from "../lib/time";
import { easeInOut, easeOut, lerp, prog } from "../lib/anim";
import { SANS } from "../lib/fonts";
import { useLayout } from "../lib/layout";
import { Captions, Packet, SvgDefs, Tag } from "../ui/Kit";
import { Phone } from "../ui/Phone";
import { ChatScreen } from "../ui/Screens";
import * as I from "../ui/Icons";

const LOOP: [string, (c: string) => React.ReactNode][] = [
  ["Explore", (c) => <I.IconGlobe size={30} color={c} stroke={1.6} />],
  ["Test", (c) => <I.IconCheck size={30} color={c} stroke={2} />],
  ["Feedback", (c) => <I.IconChats size={30} color={c} stroke={1.6} />],
  ["Improve", (c) => <I.IconSparkles size={30} color={c} stroke={1.5} />],
];

// 7 · Shape the Future (45–52 s): the app with a Beta badge; the beta loop — explore, test, feedback, improve — keeps turning.
// Clearly states that SmartCode is in active development and that bugs can occur.
export const B6Shape: React.FC<{ dur: number }> = ({ dur }) => {
  const f = useCurrentFrame();
  const { width, height } = useVideoConfig();
  const portrait = useLayout() === "portrait";

  const ph = prog(f, 0, 60, easeOut);
  const phone = portrait ? { x: width / 2, y: height * 0.73, w: 330 } : { x: width * 0.3, y: height * 0.57, w: 360 };
  const ring = portrait ? { x: width / 2, y: height * 0.335, r: 230 } : { x: width * 0.68, y: height * 0.55, r: 250 };
  const ringIn = prog(f, 30, 60, easeOut);
  const badge = prog(f, 40, 40, easeOut);
  const shine = ((f - 40) % 120) / 120;
  const node = (i: number) => {
    const a = -Math.PI / 2 + (i / 4) * Math.PI * 2 + f * 0.003;
    return { x: ring.x + Math.cos(a) * ring.r, y: ring.y + Math.sin(a) * ring.r };
  };
  const lit = (i: number) => prog(f, 70 + i * 26, 24, easeOut);
  const cycle = ((f - 160) / 90) % 1;
  const ph2 = phone.w * (878 / 419) / 2;

  return (
    <AbsoluteFill>
      <AbsoluteFill style={{ opacity: ph, background: `radial-gradient(ellipse ${phone.w * 1.6}px ${phone.w * 2.3}px at ${(phone.x / width) * 100}% ${(phone.y / height) * 100}%, rgba(255,255,255,0.07), rgba(0,0,0,0) 70%)` }} />
      <Phone width={phone.w} x={phone.x} y={phone.y + (1 - ph) * 140} rotY={portrait ? lerp(-14, 4, prog(f, 0, dur, easeInOut)) : lerp(18, 8, prog(f, 0, dur, easeInOut))} rotX={2} opacity={ph}>
        <ChatScreen />
      </Phone>
      {/* Beta badge, floating just above the device */}
      <div style={{ position: "absolute", left: phone.x + phone.w * 0.32, top: phone.y - ph2 - 6 + (1 - badge) * 20, transform: `translate(-50%,-50%) scale(${lerp(0.7, 1, badge)})`, opacity: badge,
        padding: "9px 20px", borderRadius: 99, fontFamily: SANS, fontWeight: 800, fontSize: 24, letterSpacing: 3, color: "#0b0b0c", overflow: "hidden",
        background: "linear-gradient(180deg,#ffffff,#d9dbe2)", boxShadow: `0 0 ${30 + 20 * Math.sin(f * 0.08)}px rgba(220,230,255,0.45), 0 10px 30px rgba(0,0,0,0.5)` }}>
        <span style={{ position: "relative", zIndex: 1 }}>BETA</span>
        <div style={{ position: "absolute", top: 0, bottom: 0, width: 40, opacity: 0.55, left: `${-30 + shine * 160}%`, background: "linear-gradient(90deg, rgba(255,255,255,0), rgba(255,255,255,0.9), rgba(255,255,255,0))", transform: "skewX(-20deg)" }} />
      </div>

      {/* beta loop */}
      <svg width={width} height={height} style={{ position: "absolute", inset: 0, opacity: ringIn }}>
        <SvgDefs />
        <circle cx={ring.x} cy={ring.y} r={ring.r} fill="none" stroke="rgba(255,255,255,0.14)" strokeWidth={1.5} strokeDasharray="3 8" strokeDashoffset={-f * 0.8} />
        <circle cx={ring.x} cy={ring.y} r={ring.r} fill="none" stroke="rgba(255,255,255,0.55)" strokeWidth={2} strokeLinecap="round"
          strokeDasharray={`${2 * Math.PI * ring.r * prog(f, 70, 110, easeInOut)} 9999`} transform={`rotate(${-90 + f * 0.003 * 57.3} ${ring.x} ${ring.y})`} />
        {f > 160 && [0, 0.33, 0.66].map((o, k) => {
          const a = -Math.PI / 2 + ((cycle + o) % 1) * Math.PI * 2 + f * 0.003;
          return <circle key={k} cx={ring.x + Math.cos(a) * ring.r} cy={ring.y + Math.sin(a) * ring.r} r={5} fill="#fff" />;
        })}
        {f > 200 && [0, 1, 2].map((k) => <Packet key={k} from={{ x: phone.x + (portrait ? 0 : phone.w * 0.45), y: phone.y - (portrait ? ph2 * 0.85 : 0) }} to={ring}
          t={((f - 200 + k * 26) % 78) / 78} bend={portrait ? 0 : -80} size={3.6} color="#cfe0ff" />)}
      </svg>
      <div style={{ position: "absolute", left: ring.x, top: ring.y, transform: "translate(-50%,-50%)", textAlign: "center", opacity: ringIn, fontFamily: SANS }}>
        <div style={{ fontSize: portrait ? 44 : 46, fontWeight: 700, letterSpacing: -0.5, color: "#fff" }}>SmartCode</div>
        <div style={{ fontSize: 20, fontWeight: 600, letterSpacing: 3, color: "#a1a1a6", marginTop: 6 }}>BETA</div>
      </div>
      {LOOP.map(([name, icon], i) => {
        const p = node(i), l = lit(i);
        return (
          <div key={name} style={{ position: "absolute", left: p.x, top: p.y, transform: `translate(-50%,-50%) scale(${lerp(0.8, 1, l)})`, opacity: 0.25 + 0.75 * l,
            display: "flex", alignItems: "center", gap: 12, padding: "12px 20px 12px 14px", borderRadius: 20, fontFamily: SANS, fontSize: 24, fontWeight: 650, color: "#fff", whiteSpace: "nowrap",
            background: "linear-gradient(160deg, rgba(52,52,56,0.97), rgba(26,26,28,0.97))", boxShadow: `0 0 0 1px rgba(255,255,255,${0.1 + 0.2 * l}), 0 18px 40px rgba(0,0,0,0.5), 0 0 ${30 * l}px rgba(220,230,255,${0.15 * l})` }}>
            <div style={{ width: 44, height: 44, borderRadius: 12, background: "linear-gradient(180deg,#3a3a3c,#262628)", display: "flex", alignItems: "center", justifyContent: "center" }}>{icon("#fff")}</div>
            {name}
          </div>
        );
      })}
      <div style={{ position: "absolute", left: portrait ? width / 2 : ring.x, top: portrait ? height * 0.493 : ring.y + ring.r + 92, transform: "translateX(-50%)", opacity: prog(f, 120, 30), whiteSpace: "nowrap" }}>
        <Tag tone="amber" style={{ fontSize: portrait ? 17 : 16, padding: "7px 16px" }}>In active development · bugs may occur</Tag>
      </div>

      <Captions beats={[{ lines: ["Be among the first."], start: 14, end: 186 },
        { lines: portrait ? ["Explore. Test.", "Shape the future."] : ["Explore. Test. Shape the future."], start: 200, end: dur - 12 }]}
        land={{ x: width / 2, y: height * 0.1, size: 66 }} port={{ x: width / 2, y: height * 0.08, size: 70 }} />
    </AbsoluteFill>
  );
};
