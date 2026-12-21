import React from "react";
import { AbsoluteFill, useVideoConfig } from "remotion";
import { useCurrentFrame } from "../lib/time";
import { easeIn, easeOut, lerp, prog } from "../lib/anim";
import { SANS } from "../lib/fonts";
import { useLayout } from "../lib/layout";
import { Captions, Packet, SvgDefs, Tag } from "../ui/Kit";
import { Phone } from "../ui/Phone";
import { Rack } from "../ui/Rack";
import { ApprovalSheet, WorkerServerScreen } from "../ui/Screens2";
import { Tap } from "../ui/Tap";

const CONNECT = 150, SHEET = 330, ALLOW = 468;

// Scene 6 (10 s): connect a self-hosted Worker Server (neutral demo host) and approve a tool action — always with consent.
export const S06Remote: React.FC<{ dur: number }> = ({ dur }) => {
  const f = useCurrentFrame();
  const { width, height } = useVideoConfig();
  const portrait = useLayout() === "portrait";

  const ph = prog(f, 0, 50, easeOut);
  const phone = portrait ? { x: width / 2, y: height * 0.67, w: 420 } : { x: width * 0.3, y: height * 0.54, w: 380 };
  const r1 = portrait ? { x: width * 0.3, y: height * 0.27, w: 170, h: 300 } : { x: width * 0.66, y: height * 0.5, w: 210, h: 420 };
  const r2 = portrait ? { x: width * 0.72, y: height * 0.27, w: 150, h: 250 } : { x: width * 0.86, y: height * 0.53, w: 180, h: 340 };
  const racksIn = prog(f, 30, 60, easeOut);
  const connected = f >= CONNECT + 44 ? 1 : f >= CONNECT ? 0.5 : 0;
  const sheet = prog(f, SHEET, 34, easeOut) * (1 - prog(f, ALLOW + 18, 30, easeIn));
  const allowed = f >= ALLOW + 6;
  const out = prog(f, dur - 24, 22, easeIn);
  const jobs = [{ type: "research.crawl", status: f > 300 ? "completed" : "active" }, { type: "llm.complete", status: f > 260 ? "active" : "waiting" }];
  const anchor = { x: phone.x + (portrait ? 0 : phone.w * 0.55), y: portrait ? phone.y - phone.w * 1.05 : phone.y };

  return (
    <AbsoluteFill style={{ opacity: 1 - out }}>
      <svg width={width} height={height} style={{ position: "absolute", inset: 0 }}>
        <SvgDefs />
        {[r1, r2].map((r, i) => {
          const to = portrait ? { x: r.x, y: r.y + r.h / 2 + 70 } : { x: r.x - r.w * 0.62, y: r.y };
          const live = i === 0 ? connected >= 1 : allowed;
          return (
            <g key={i} opacity={racksIn}>
              <path d={`M ${anchor.x} ${anchor.y} Q ${(anchor.x + to.x) / 2} ${Math.min(anchor.y, to.y) - 80} ${to.x} ${to.y}`} stroke={live ? "rgba(143,220,170,0.45)" : "rgba(255,255,255,0.14)"}
                strokeWidth={1.4} strokeDasharray="4 7" strokeDashoffset={-f} fill="none" />
              {live && [0, 1].map((k) => <Packet key={k} from={anchor} to={to} t={((f + k * 30 + i * 13) % 60) / 60} bend={Math.min(anchor.y, to.y) - 80 - (anchor.y + to.y) / 2} size={3.5} color="#a6f0c0" />)}
            </g>
          );
        })}
      </svg>
      <Rack x={r1.x} y={r1.y} w={r1.w} h={r1.h} d={portrait ? 140 : 190} rotY={portrait ? 22 : -26} f={f} units={portrait ? 5 : 6} opacity={racksIn}
        activity={connected >= 1 ? 1 : 0.3} label="Worker Server" sub="worker.example.com" />
      <Rack x={r2.x} y={r2.y} w={r2.w} h={r2.h} d={portrait ? 120 : 170} rotY={portrait ? -22 : -30} f={f + 40} units={4} opacity={racksIn}
        activity={allowed ? 1 : 0.35} label="Build Server" sub="mcp.example.com" />

      <Phone width={phone.w} x={phone.x} y={phone.y + (1 - ph) * 80} rotY={portrait ? 0 : 10} rotX={2} opacity={ph}>
        <WorkerServerScreen urlChars={Math.floor(lerp(0, 26, prog(f, 40, 50, (x) => x)))} tokenChars={Math.floor(lerp(0, 24, prog(f, 96, 36, (x) => x)))}
          connected={connected} press={f >= CONNECT - 4 && f < CONNECT + 8 ? "connect" : undefined} jobs={jobs} queue={[1, f > 300 ? 0 : 1, 0]} t={f} />
        <ApprovalSheet progress={sheet} press={f >= ALLOW - 4 && f < ALLOW + 10 ? "allow" : undefined} />
        <Tap f={f} at={CONNECT} x={70} y={252} />
        <Tap f={f} at={ALLOW} x={196} y={632} />
      </Phone>

      {allowed && (
        <div style={{ position: "absolute", left: portrait ? width / 2 : phone.x, top: portrait ? height * 0.93 : phone.y + phone.w * 1.15, transform: "translateX(-50%)",
          opacity: prog(f, ALLOW + 10, 20) * (1 - prog(f, dur - 60, 30)), fontFamily: SANS, fontSize: 20, color: "#8fdcaa", whiteSpace: "nowrap" }}>
          ✓ Allowed once · written to site/index.html
        </div>
      )}
      <div style={{ position: "absolute", left: portrait ? 0 : width * 0.55, right: portrait ? 0 : width * 0.03, top: portrait ? height * 0.4 : height * 0.86, display: "flex",
        justifyContent: "center", gap: 10, flexWrap: "wrap", opacity: prog(f, 210, 30) }}>
        <Tag>HTTPS only</Tag><Tag>Token in the iOS Keychain</Tag><Tag>Self-hosted · optional</Tag>
      </div>

      <Captions beats={[{ lines: portrait ? ["Connect your", "infrastructure."] : ["Connect your infrastructure."], start: 14, end: 196 },
        { lines: portrait ? ["Work beyond", "your device."] : ["Work beyond your device."], start: 212, end: 380 },
        { lines: portrait ? ["Always under", "your control."] : ["Always under your control."], start: 398, end: dur - 26 }]}
        land={{ x: width / 2, y: height * 0.1, size: 64 }} port={{ x: width / 2, y: height * 0.085, size: 66 }} />
    </AbsoluteFill>
  );
};

