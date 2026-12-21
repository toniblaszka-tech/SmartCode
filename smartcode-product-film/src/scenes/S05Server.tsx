import React from "react";
import { AbsoluteFill, useVideoConfig } from "remotion";
import { useCurrentFrame } from "../lib/time";
import { easeIn, easeInOut, easeOut, easeSoft, lerp, prog } from "../lib/anim";
import { MONO, SANS } from "../lib/fonts";
import { useLayout } from "../lib/layout";
import { Captions, Glass, Label, Packet, SvgDefs, Tag } from "../ui/Kit";
import { Phone } from "../ui/Phone";
import { Rack } from "../ui/Rack";
import { ChatScreen } from "../ui/Screens";
import { HomeScreen, NotificationBanner } from "../ui/Screens2";
import { tr, useLang } from "../lib/i18n";

const ASK_EN = "Research current web performance best practices and summarise them.";
const CLOSE = 150, NOTIFY = 520;

// Scene 5 (11 s): the user closes the app; the job keeps running on the server; a notification brings the result.
export const S05Server: React.FC<{ dur: number }> = ({ dur }) => {
  const f = useCurrentFrame();
  const ASK = tr(useLang(), ASK_EN);
  const { width, height } = useVideoConfig();
  const portrait = useLayout() === "portrait";

  const ph = prog(f, 0, 50, easeOut);
  const close = prog(f, CLOSE, 34, easeInOut);
  const phone = portrait ? { x: width * 0.3, y: height * 0.6, w: 350 } : { x: width * 0.22, y: height * 0.55, w: 330 };
  const rack = portrait ? { x: width * 0.76, y: height * 0.55, w: 230, h: 470 } : { x: width * 0.51, y: height * 0.56, w: 250, h: 500 };
  const rackIn = prog(f, 60, 60, easeOut);
  const progress = prog(f, 190, 300, (x) => x);
  const job = f < 210 ? "waiting" : f < 490 ? "active" : "completed";
  const out = prog(f, dur - 24, 22, easeIn);
  const bannerIn = prog(f, NOTIFY, 26, easeOut);

  const rows: [string, React.ReactNode][] = [
    ["Task Queue", <span key="q" style={{ fontFamily: MONO }}>{job === "waiting" ? "1 waiting" : job === "active" ? "1 active · 2 waiting" : "0 active · 2 waiting"}</span>],
    ["Background Jobs", <span key="b" style={{ fontFamily: MONO }}>research.crawl · <span style={{ color: job === "completed" ? "#8fdcaa" : job === "active" ? "#e9c28f" : "#a1a1a6" }}>{job}</span></span>],
    ["Worker Execution", <span key="w" style={{ display: "flex", gap: 4 }}>{new Array(4).fill(0).map((_, i) => <span key={i} style={{ width: 22, height: 8, borderRadius: 4,
      background: job === "active" && Math.sin(f * 0.2 + i) > -0.2 ? "#fff" : "rgba(255,255,255,0.15)" }} />)}</span>],
    ["Progress Tracking", <span key="p" style={{ display: "flex", alignItems: "center", gap: 10 }}><span style={{ width: 120, height: 6, borderRadius: 3, background: "rgba(255,255,255,0.12)", overflow: "hidden" }}>
      <span style={{ display: "block", width: `${progress * 100}%`, height: "100%", background: progress >= 1 ? "#8fdcaa" : "#fff" }} /></span><span style={{ fontFamily: MONO }}>{Math.round(progress * 100)}%</span></span>],
    ["Server Synchronization", <span key="s" style={{ color: f > 300 ? "#8fdcaa" : "#a1a1a6" }}>{f > 300 ? "Synced" : "Syncing…"}</span>],
    ["Result Storage", <span key="r" style={{ fontFamily: MONO, color: job === "completed" ? "#8fdcaa" : "#6e6e73" }}>{job === "completed" ? "result saved" : "—"}</span>],
  ];
  const panel = portrait ? { x: 60, y: height * 0.815, w: width - 120 } : { x: width * 0.655, y: height * 0.3, w: 560 };

  return (
    <AbsoluteFill style={{ opacity: 1 - out }}>
      <svg width={width} height={height} style={{ position: "absolute", inset: 0 }}>
        <SvgDefs />
        <path d={`M ${phone.x + phone.w * 0.55} ${phone.y} C ${phone.x + 260} ${phone.y - 120}, ${rack.x - 260} ${rack.y - 120}, ${rack.x - rack.w * 0.6} ${rack.y}`}
          stroke="rgba(255,255,255,0.14)" strokeWidth={1.4} strokeDasharray="4 7" strokeDashoffset={-f} fill="none" opacity={rackIn} />
        {[0, 1, 2, 3, 4, 5].map((i) => {
          const per = 48, t0 = 100 + i * 8;
          if (f < t0 || f > CLOSE + 10) return null;
          return <Packet key={i} from={{ x: phone.x + phone.w * 0.55, y: phone.y }} to={{ x: rack.x - rack.w * 0.6, y: rack.y }} t={((f - t0) % per) / per} bend={-120} size={4} />;
        })}
        {!portrait && [0, 1, 2].map((i) => {
          const per = 60;
          if (f < 220 || f > 500) return null;
          return <Packet key={"r" + i} from={{ x: rack.x + rack.w * 0.65, y: rack.y - 40 }} to={{ x: panel.x - 10, y: panel.y + 60 + i * 70 }} t={((f + i * 20) % per) / per} bend={-30} size={3} color="#cfe0ff" />;
        })}
        {f >= NOTIFY - 30 && <Packet from={{ x: rack.x - rack.w * 0.6, y: rack.y }} to={{ x: phone.x + phone.w * 0.55, y: phone.y - 200 }} t={prog(f, NOTIFY - 30, 30, easeSoft)} bend={-140} size={5} color="#a6f0c0" />}
      </svg>

      <Phone width={phone.w} x={phone.x} y={phone.y + (1 - ph) * 80} rotY={portrait ? 8 : 12} rotX={2} opacity={ph}>
        <HomeScreen />
        {close < 1 && (
          <div style={{ position: "absolute", inset: 0, transformOrigin: "142px 199px", transform: `scale(${lerp(1, 0.16, close)})`, opacity: 1 - prog(f, CLOSE + 16, 18),
            borderRadius: 55 * close, overflow: "hidden" }}>
            <ChatScreen title="SmartCode" messages={[{ role: "user", text: ASK.slice(0, Math.floor(lerp(0, ASK.length, prog(f, 20, 60, (x) => x)))) }]}
              typing={f > 96 ? f : null} emptyOpacity={0} />
          </div>
        )}
        {f >= NOTIFY && <NotificationBanner y={lerp(-110, 58, bannerIn)} title="Web performance research" body="Here is a summary of current best practices: optimise images, reduce JavaScript, …" />}
      </Phone>

      <Rack x={rack.x} y={rack.y + (1 - rackIn) * 60} w={rack.w} h={rack.h} d={portrait ? 180 : 220} rotY={portrait ? -26 : -22} f={f} opacity={rackIn}
        activity={f < 200 ? 0.5 : f < 500 ? 1 : 0.55} label="Server" sub="Background jobs" />

      <Glass style={{ position: "absolute", left: panel.x, top: panel.y, width: panel.w, padding: portrait ? "18px 24px" : "22px 28px", boxSizing: "border-box",
        opacity: prog(f, 140, 30), transform: `translateY(${(1 - prog(f, 140, 34)) * 20}px)`,
        display: portrait ? "grid" : "block", gridTemplateColumns: "1fr 1fr", columnGap: 26 }}>
        {!portrait && <Label style={{ marginBottom: 12 }}>Running on the server</Label>}
        {rows.map(([k, v], i) => (
          <div key={k} style={{ display: "flex", flexDirection: portrait ? "column" : "row", alignItems: portrait ? "flex-start" : "center", gap: portrait ? 6 : 0,
            padding: portrait ? "9px 0" : "13px 0", borderTop: i > (portrait ? 1 : 0) ? "1px solid rgba(255,255,255,0.07)" : "none", fontFamily: SANS, fontSize: portrait ? 19 : 21,
            opacity: prog(f, 150 + i * 14, 20) }}>
            <span style={{ flex: 1, fontWeight: 600 }}>{k}</span>
            <span style={{ color: "#c7c7cc", fontSize: portrait ? 17 : 18 }}>{v}</span>
          </div>
        ))}
      </Glass>

      <div style={{ position: "absolute", left: 0, right: 0, top: portrait ? height * 0.955 : height * 0.92, display: "flex", justifyContent: "center", opacity: prog(f, 300, 30) }}>
        <Tag>Server-side background jobs (OpenAI API) · or your own Worker Server</Tag>
      </div>

      <Captions beats={[{ lines: ["Close the app."], start: 16, end: 186 }, { lines: ["Keep the work going."], start: 204, end: 400 },
        { lines: portrait ? ["Your tasks continue", "on the server."] : ["Your tasks continue on the server."], start: 420, end: dur - 26 }]}
        land={{ x: width / 2, y: height * 0.1, size: 64 }} port={{ x: width / 2, y: height * 0.09, size: 64 }} />
    </AbsoluteFill>
  );
};
