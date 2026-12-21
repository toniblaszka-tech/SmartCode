import React from "react";
import { AbsoluteFill, useVideoConfig } from "remotion";
import { useCurrentFrame } from "../lib/time";
import { easeIn, easeOut, easeSoft, lerp, prog } from "../lib/anim";
import { SANS } from "../lib/fonts";
import { useLayout } from "../lib/layout";
import { Captions, Glass } from "../ui/Kit";
import { Phone } from "../ui/Phone";
import { PrivacyScreen, UsageScreen } from "../ui/Screens2";
import * as I from "../ui/Icons";

// Scene 8 (9 s): only measures the app really implements — Keychain storage, consent before switching providers,
// Face ID lock, audit log, approval for tools that write files or run code, cost limits. Usage numbers are labelled demo data.
export const S08Security: React.FC<{ dur: number }> = ({ dur }) => {
  const f = useCurrentFrame();
  const { width, height } = useVideoConfig();
  const portrait = useLayout() === "portrait";

  const a = prog(f, 0, 50, easeOut), b = prog(f, 30, 50, easeOut);
  const pw = portrait ? 420 : 330;
  const p1 = portrait ? { x: width * 0.3, y: height * 0.52 } : { x: width * 0.37, y: height * 0.5 };
  const p2 = portrait ? { x: width * 0.7, y: height * 0.56 } : { x: width * 0.63, y: height * 0.52 };
  const out = prog(f, dur - 24, 22, easeIn);
  const drift = prog(f, 0, dur, (x) => x);

  return (
    <AbsoluteFill style={{ opacity: 1 - out }}>
      <AbsoluteFill style={{ background: `radial-gradient(ellipse ${width * 0.5}px ${height * 0.5}px at 50% 58%, rgba(255,255,255,0.06), rgba(0,0,0,0) 70%)` }} />
      <Phone width={pw} x={p2.x} y={p2.y + (1 - b) * 90} rotY={lerp(-22, -16, drift)} rotX={3} opacity={b} brightness={0.92}>
        <UsageScreen bars={prog(f, 70, 80, easeSoft)} />
      </Phone>
      <Phone width={pw} x={p1.x} y={p1.y + (1 - a) * 90} rotY={lerp(20, 14, drift)} rotX={3} opacity={a}>
        <PrivacyScreen reveal={prog(f, 40, 140, easeSoft)} faceId={prog(f, 300, 16, easeSoft)} />
      </Phone>
      <Glass style={{ position: "absolute", left: width / 2, top: portrait ? height * 0.88 : height * 0.885, transform: `translate(-50%, ${(1 - prog(f, 200, 30)) * 20}px)`,
        opacity: prog(f, 200, 30), padding: "16px 26px", display: "flex", alignItems: "center", gap: 14, whiteSpace: "nowrap", fontSize: portrait ? 22 : 23 }} radius={20}>
        <I.IconShield size={26} color="#8ab4ff" stroke={1.7} />
        {portrait ? "Tools that write files or run code ask first." : "Tools that write files or run code always ask for your approval."}
      </Glass>
      <div style={{ position: "absolute", left: 0, right: 0, top: portrait ? height * 0.93 : height * 0.955, textAlign: "center", fontFamily: SANS, fontSize: 15, color: "#6e6e73",
        opacity: prog(f, 120, 30) }}>
        Usage figures shown are demo data.
      </div>
      <Captions beats={[{ lines: ["Your access."], start: 16, end: 170 }, { lines: ["Your decisions."], start: 184, end: 340 }, { lines: ["Your control."], start: 354, end: dur - 26 }]}
        land={{ x: width / 2, y: height * 0.1, size: 72 }} port={{ x: width / 2, y: height * 0.1, size: 76 }} />
    </AbsoluteFill>
  );
};
