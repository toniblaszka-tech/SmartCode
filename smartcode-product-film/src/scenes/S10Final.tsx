import React from "react";
import { AbsoluteFill, useVideoConfig } from "remotion";
import { useCurrentFrame } from "../lib/time";
import { easeIn, easeInOut, easeOut, easeSoft, lerp, prog } from "../lib/anim";
import { SANS } from "../lib/fonts";
import { useLayout } from "../lib/layout";
import { fibSphere, project } from "../lib/proj";
import { Headline } from "../ui/Headline";
import { SvgDefs } from "../ui/Kit";
import { Phone } from "../ui/Phone";
import { ChatScreen } from "../ui/Screens";
import { LogoScene } from "../three/LogoScene";

const NODES = ["AI Providers", "Smart Engine", "Agents", "Worker Server", "Projects", "Memory", "DeepSearch", "Developer Tools", "Plugins & Skills", "Connectors", "3D Studio", "Prompt Intelligence"];
const COLLAPSE = 150;

// Scene 10 (8 s): the architecture constellation converges into the SmartCode mark; final lines; fade to black.
export const S10Final: React.FC<{ dur: number }> = ({ dur }) => {
  const f = useCurrentFrame();
  const { width, height } = useVideoConfig();
  const portrait = useLayout() === "portrait";

  const logo = portrait ? { x: width / 2, y: height * 0.27, w: width, h: Math.round(height * 0.42) } : { x: width * 0.36, y: height * 0.36, w: Math.round(width * 0.62), h: Math.round(height * 0.6) };
  const R = portrait ? 380 : 420;
  const pts = fibSphere(NODES.length, R);
  const collapse = prog(f, COLLAPSE, 60, easeInOut);
  const cin = prog(f, 0, 50, easeOut);
  const ry = f * 0.006, rx = 0.3;
  const P = pts.map((p) => project({ x: p.x * (1 - collapse), y: p.y * (1 - collapse), z: p.z * (1 - collapse) }, ry, rx, 1800, logo.x, logo.y));
  const flash = prog(f, COLLAPSE + 50, 12) * (1 - prog(f, COLLAPSE + 62, 40, easeSoft));
  const logoIn = prog(f, COLLAPSE + 48, 50, easeOut);
  const sweep = prog(f, COLLAPSE + 50, 150, easeInOut);
  const phIn = prog(f, 250, 70, easeOut);
  const end = prog(f, dur - 50, 48, easeIn);

  const phone = portrait ? { x: width / 2, y: height * 0.83, w: 300 } : { x: width * 0.77, y: height * 0.55, w: 340 };
  const textX = portrait ? width / 2 : width * 0.36;

  return (
    <AbsoluteFill style={{ opacity: 1 - end }}>
      {collapse < 1 && (
        <svg width={width} height={height} style={{ position: "absolute", inset: 0, opacity: cin * (1 - prog(f, COLLAPSE + 40, 20)) }}>
          <SvgDefs />
          {P.map((a, i) => P.map((b, j) => (j > i && Math.hypot(pts[i].x - pts[j].x, pts[i].y - pts[j].y, pts[i].z - pts[j].z) < R * 1.1 ? (
            <line key={`${i}-${j}`} x1={a.x} y1={a.y} x2={b.x} y2={b.y} stroke="#fff" strokeWidth={1} opacity={0.12 + 0.18 * ((a.z + b.z) / (2 * R) + 1) / 2} />
          ) : null)))}
          {P.map((a, i) => <circle key={i} cx={a.x} cy={a.y} r={4 * a.s + 1} fill="#fff" opacity={0.5 + 0.5 * ((a.z / R + 1) / 2)} />)}
        </svg>
      )}
      {collapse < 0.9 && P.map((a, i) => (
        <div key={i} style={{ position: "absolute", left: a.x, top: a.y - 26 * a.s, transform: `translate(-50%,-100%) scale(${a.s})`, fontFamily: SANS, fontSize: 19, fontWeight: 600,
          color: "#fff", whiteSpace: "nowrap", opacity: cin * (1 - collapse * 1.4) * (0.35 + 0.65 * ((a.z / R + 1) / 2)) }}>{NODES[i]}</div>
      ))}

      {f >= COLLAPSE + 40 && (
        <div style={{ position: "absolute", left: logo.x - logo.w / 2, top: logo.y - logo.h / 2, width: logo.w, height: logo.h, opacity: logoIn }}>
          <LogoScene width={logo.w} height={logo.h} sweep={sweep} env={0.5 * logoIn} camZ={lerp(9, 7.6, logoIn)} rotY={lerp(0.5, 0, logoIn)} scale={portrait ? 0.62 : 0.62} />
        </div>
      )}
      <AbsoluteFill style={{ background: `radial-gradient(circle ${300 * (1 + flash)}px at ${logo.x}px ${logo.y}px, rgba(255,255,255,${0.5 * flash}), rgba(255,255,255,0) 70%)` }} />

      {f >= 240 && (
        <Phone width={phone.w} x={phone.x} y={phone.y + (1 - phIn) * 120} rotY={portrait ? 0 : lerp(-22, -12, phIn)} rotX={2} opacity={phIn}>
          <ChatScreen />
        </Phone>
      )}

      <Headline lines={["SmartCode"]} start={COLLAPSE + 80} size={portrait ? 112 : 104} x={textX} y={portrait ? height * 0.47 : height * 0.68} align="center" weight={600} />
      <Headline lines={portrait ? ["One app. Multiple models.", "One intelligent experience."] : ["One app. Multiple models. One intelligent experience."]} start={COLLAPSE + 120}
        size={portrait ? 34 : 30} x={textX} y={portrait ? height * 0.54 : height * 0.77} align="center" serif={false} weight={500} color="#c7c7cc" stagger={2} />
      <Headline lines={["Intelligence without limits."]} start={COLLAPSE + 170} size={portrait ? 30 : 26} x={textX} y={portrait ? height * 0.6 : height * 0.835} align="center"
        serif={false} weight={400} color="#8e8e93" tracking={0.5} />
    </AbsoluteFill>
  );
};
