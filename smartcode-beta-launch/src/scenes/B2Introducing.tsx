import React from "react";
import { AbsoluteFill, useVideoConfig } from "remotion";
import { useCurrentFrame } from "../lib/time";
import { easeInOut, easeOut, lerp, prog, spr } from "../lib/anim";
import { useLayout } from "../lib/layout";
import { Captions, Glass, Label } from "../ui/Kit";
import { Phone } from "../ui/Phone";
import { ChatScreen, DEMO_CHATS, ModelSheet, PROJECTS, ProjectsScreen, SidebarScreen } from "../ui/Screens";
import { GlyphTile, PROVIDERS } from "../ui/Screens2";
import * as I from "../ui/Icons";

const ASK = "Explain REST vs. GraphQL.";
const REPLY = "REST exposes fixed endpoints – each one returns a predefined data structure.\n\nGraphQL uses a single endpoint: the client asks for exactly the fields it needs.";

/** A UI element that detaches from the display and floats into space. */
const Float: React.FC<{ f: number; at: number; from: { x: number; y: number }; to: { x: number; y: number }; w: number; tilt: number; children: React.ReactNode }> = ({
  f, at, from, to, w, tilt, children,
}) => {
  const p = prog(f, at, 54, easeOut);
  if (p <= 0) return null;
  const x = lerp(from.x, to.x, p), y = lerp(from.y, to.y, p) + Math.sin((f - at) * 0.03) * 8 * p;
  const v = Math.abs(prog(f + 1, at, 54, easeOut) - p) * 60;
  return (
    <div style={{ position: "absolute", left: x, top: y, width: 0, height: 0, perspective: 1400 }}>
      <div style={{ position: "absolute", left: -w / 2, width: w, transform: `translateY(-50%) translateZ(${lerp(-300, 0, p)}px) rotateY(${tilt * (1 - p * 0.4) + Math.sin((f - at) * 0.02) * 3}deg)`,
        opacity: Math.min(1, p * 1.6), filter: v > 0.3 ? `blur(${Math.min(8, v * 2)}px)` : undefined }}>
        {children}
      </div>
    </div>
  );
};

const Row: React.FC<{ children: React.ReactNode; first?: boolean }> = ({ children, first }) => (
  <div style={{ display: "flex", alignItems: "center", gap: 12, padding: "11px 0", borderTop: first ? "none" : "1px solid rgba(255,255,255,0.08)", fontSize: 18, overflow: "hidden" }}>{children}</div>
);

// 2 · Introducing SmartCode (7–15 s): the iPhone rises from the dark, the camera circles it; chat, model choice, sidebar and
// projects lift off the display and float around the device.
export const B2Introducing: React.FC<{ dur: number }> = ({ dur }) => {
  const f = useCurrentFrame();
  const { width, height } = useVideoConfig();
  const portrait = useLayout() === "portrait";

  const ph = prog(f, 0, 90, easeOut);
  const orbit = prog(f, 0, dur, easeInOut);
  const pw = portrait ? 370 : 350;
  const px = width / 2, py = portrait ? height * 0.57 : height * 0.585;
  const rotY = lerp(58, -16, orbit);
  const rotX = lerp(16, 3, ph);

  // screen timeline
  const sheet = Math.max(0, spr(f, 70, { damping: 24, stiffness: 140 }) - spr(f, 150, { damping: 26, stiffness: 160 }));
  const side = prog(f, 175, 40, easeInOut) * (1 - prog(f, 300, 26, easeInOut));
  const proj = prog(f, 300, 26, easeInOut);
  const replyChars = Math.max(0, (f - 40) * 3.2);
  const chat = (
    <ChatScreen title="SmartCode" emptyOpacity={0}
      messages={[{ role: "user", text: ASK }, { role: "assistant", text: REPLY, chars: replyChars }]}
      sheet={sheet > 0.001 ? <ModelSheet progress={sheet} selected={0} /> : undefined} />
  );

  const cw = portrait ? 272 : 330;
  const half = (pw / 2) * 0.9;
  const dx = portrait ? 366 : 470;
  const targets = portrait
    ? [{ x: px - dx, y: py - 360 }, { x: px + dx, y: py - 250 }, { x: px - dx, y: py + 210 }, { x: px + dx, y: py + 320 }]
    : [{ x: px - dx, y: py - 210 }, { x: px + dx, y: py - 170 }, { x: px - dx - 30, y: py + 170 }, { x: px + dx + 30, y: py + 200 }];
  const origin = (i: number) => ({ x: px + (i % 2 ? half * 0.4 : -half * 0.4), y: py + (i < 2 ? -120 : 120) });

  return (
    <AbsoluteFill>
      <AbsoluteFill style={{ opacity: ph, background: `radial-gradient(ellipse ${pw * 1.6}px ${pw * 2.3}px at 50% ${(py / height) * 100}%, rgba(255,255,255,0.08), rgba(0,0,0,0) 70%)` }} />
      <Phone width={pw} x={px} y={py + (1 - ph) * 160} z={lerp(-500, 0, ph)} rotX={rotX} rotY={rotY} brightness={lerp(0.08, 1, ph)}>
        {proj < 1 && (
          <div style={{ position: "absolute", inset: 0, opacity: 1 - proj }}>
            {side > 0.001 ? <SidebarScreen open={side} highlight={f > 270 ? "Projects" : undefined} behind={chat} /> : chat}
          </div>
        )}
        {proj > 0 && <div style={{ position: "absolute", inset: 0, opacity: proj }}><ProjectsScreen highlight={f > 360 ? 0 : -1} /></div>}
      </Phone>

      {/* model selection */}
      <Float f={f} at={96} from={origin(0)} to={targets[0]} w={cw} tilt={22}>
        <Glass style={{ padding: "16px 20px" }}>
          <Label style={{ marginBottom: 6 }}>Model</Label>
          <Row first><span style={{ flex: 1, fontWeight: 600 }}>Auto</span><I.IconCheck size={20} color="#fff" stroke={2.2} /></Row>
          {[[0, "GPT models"], [1, "Claude models"], [2, "Gemini models"]].map(([pi, n]) => (
            <Row key={n as string}><GlyphTile p={PROVIDERS[pi as number]} size={28} radius={8} /><span>{n}</span></Row>
          ))}
        </Glass>
      </Float>
      {/* chat */}
      <Float f={f} at={130} from={origin(1)} to={targets[1]} w={cw} tilt={-22}>
        <Glass style={{ padding: "18px 20px", fontSize: 18, lineHeight: 1.4 }}>
          <div style={{ display: "flex", justifyContent: "flex-end" }}>
            <div style={{ background: "#2f2f2f", borderRadius: 18, padding: "9px 14px" }}>{ASK}</div>
          </div>
          <div style={{ marginTop: 12, color: "#d1d1d6" }}>REST exposes fixed endpoints …</div>
        </Glass>
      </Float>
      {/* sidebar */}
      <Float f={f} at={214} from={origin(2)} to={targets[2]} w={cw} tilt={22}>
        <Glass style={{ padding: "16px 20px" }}>
          <Label style={{ marginBottom: 6 }}>Recent</Label>
          {DEMO_CHATS.slice(0, 4).map((c, i) => <Row key={c} first={i === 0}><I.IconChats size={20} color="#a1a1a6" stroke={1.6} /><span style={{ whiteSpace: "nowrap" }}>{c}</span></Row>)}
        </Glass>
      </Float>
      {/* projects */}
      <Float f={f} at={318} from={origin(3)} to={targets[3]} w={cw} tilt={-22}>
        <Glass style={{ padding: "16px 20px" }}>
          <Label style={{ marginBottom: 6 }}>Projects</Label>
          {PROJECTS.slice(0, 3).map(([n, k], i) => (
            <Row key={n} first={i === 0}><I.IconFolder size={20} color="#cfcfcf" stroke={1.5} />
              <span style={{ flex: 1 }}>{n}</span><span style={{ fontSize: 15, color: "#8e8e93" }}>{k}</span></Row>
          ))}
        </Glass>
      </Float>

      <Captions beats={[{ lines: portrait ? ["One app.", "Multiple AI models."] : ["One app. Multiple AI models."], start: 14, end: 236 },
        { lines: portrait ? ["A smarter", "way to work."] : ["A smarter way to work."], start: 252, end: dur - 14 }]}
        land={{ x: width / 2, y: height * 0.1, size: 66 }} port={{ x: width / 2, y: height * 0.085, size: 70 }} />
    </AbsoluteFill>
  );
};
