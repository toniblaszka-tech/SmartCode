import React from "react";
import { AbsoluteFill, useCurrentFrame, useVideoConfig } from "remotion";
import { easeIn, easeInOut, easeOut, easeSoft, lerp, prog, spr } from "../lib/anim";
import { useLayout } from "../lib/layout";
import { Phone } from "../ui/Phone";
import { DevToolsScreen, ProjectsScreen, SidebarScreen } from "../ui/Screens";
import { Headline } from "../ui/Headline";
import { Tap } from "../ui/Tap";
import { DiffCard, JsonCard, JwtCard, RegexCard } from "../ui/DevCards";
import { useLang } from "../lib/i18n";

// Scene 4 (15–20 s): sidebar → Projects → Developer tools, with the tools floating out as live cards.
export const S4Dev: React.FC<{ dur: number }> = ({ dur }) => {
  const f = useCurrentFrame();
  const de = useLang() === "de";
  const { width, height } = useVideoConfig();
  const portrait = useLayout() === "portrait";
  const exit = prog(f, dur - 24, 24, easeIn);
  const inP = prog(f, 14, 24, easeSoft);
  const cam = prog(f, 0, dur, easeInOut);

  // phone: enters from below with a slight turn, then slowly orbits
  const e = prog(f, 0, 60, easeOut);
  const phoneW = portrait ? 420 : 390;
  const px = width / 2;
  const py = (portrait ? height * 0.55 : height * 0.565) + (1 - e) * 160;
  const rotY = lerp(-22, 10, cam);
  const rotX = lerp(10, 4, e);

  // screen flow
  const sidebarOpen = 1 - spr(f, 54, { damping: 24, stiffness: 150 });
  const devIn = spr(f, 150, { damping: 26, stiffness: 150 });
  const projReveal = [0, 1, 2, 3].map((i) => prog(f, 62 + i * 6, 20, easeOut));
  const hl = (at: number) => prog(f, at, 8) * (1 - prog(f, at + 26, 18));

  const screen = (
    <>
      {f < 72 ? (
        <SidebarScreen open={sidebarOpen} highlight={f >= 38 ? "Projects" : undefined} behind={<ProjectsScreen reveal={projReveal} />} />
      ) : (
        <ProjectsScreen reveal={projReveal} highlight={f >= 120 && f < 160 ? 1 : -1} />
      )}
      {devIn > 0.001 && (
        <div style={{ position: "absolute", inset: 0, zIndex: 40, transform: `translateX(${(1 - devIn) * 393}px)`, boxShadow: "-20px 0 40px rgba(0,0,0,0.5)" }}>
          <DevToolsScreen highlights={{ 0: hl(172), 3: hl(196), 7: hl(220), 8: hl(244) }} />
        </div>
      )}
      <Tap f={f} at={38} x={100} y={537} />
      <Tap f={f} at={124} x={200} y={320} />
      <Tap f={f} at={172} x={180} y={190} />
      <Tap f={f} at={196} x={180} y={313} />
      <Tap f={f} at={220} x={180} y={518} />
      <Tap f={f} at={244} x={180} y={559} />
    </>
  );

  // floating cards
  const cw = portrait ? 470 : 430;
  const pos = portrait
    ? [
        { x: 36, y: 330, ry: 12 }, { x: width - 36 - cw, y: 1580, ry: -12 },
        { x: width - 36 - cw, y: 400, ry: -12 }, { x: 36, y: 1540, ry: 12 },
      ]
    : [
        { x: 150, y: 250, ry: 16 }, { x: 150, y: 640, ry: 16 },
        { x: width - 150 - cw, y: 260, ry: -16 }, { x: width - 150 - cw, y: 650, ry: -16 },
      ];
  const starts = [172, 196, 220, 244];
  const cards = [JsonCard, JwtCard, RegexCard, DiffCard];
  const bob = (i: number) => Math.sin((f + i * 40) / 38) * 6;

  return (
    <AbsoluteFill style={{ opacity: inP * (1 - exit), transform: `scale(${1 + exit * 0.05})` }}>
      <AbsoluteFill style={{ opacity: 0.9,
        background: `radial-gradient(ellipse ${phoneW * 1.4}px ${phoneW * 2}px at 50% ${(py / height) * 100}%, rgba(255,255,255,0.07), rgba(0,0,0,0) 70%)` }} />
      <Phone width={phoneW} x={px} y={py} rotX={rotX} rotY={rotY} rotZ={lerp(2, -1, cam)}>{screen}</Phone>
      <AbsoluteFill style={{ perspective: 2000 }}>
        {cards.map((Card, i) => {
          const s = spr(f, starts[i], { damping: 18, stiffness: 100 });
          if (f < starts[i]) return null;
          const p = pos[i];
          const fromX = px - p.x - cw / 2;
          return (
            <div key={i} style={{ position: "absolute", left: p.x, top: p.y + bob(i),
              transform: `translate(${(1 - s) * fromX}px, ${(1 - s) * 60}px) translateZ(${lerp(-400, 0, s)}px) rotateY(${p.ry + (1 - s) * -p.ry * 2}deg) scale(${lerp(0.6, 1, s)})`,
              opacity: Math.min(1, s * 1.6), filter: s < 0.97 ? `blur(${(1 - s) * 12}px)` : undefined }}>
              <Card t={f - starts[i]} w={cw} />
            </div>
          );
        })}
      </AbsoluteFill>
      <Headline lines={portrait && de ? ["Built for", "developers."] : ["Built for developers."]} start={18} size={portrait ? 92 : 90} x={width / 2} y={portrait ? height * 0.1 : height * 0.1} align="center" />
    </AbsoluteFill>
  );
};
