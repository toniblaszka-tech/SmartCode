import React from "react";
import { AbsoluteFill, useVideoConfig } from "remotion";
import { useCurrentFrame } from "../lib/time";
import { easeInOut, prog, rand } from "../lib/anim";
import { useLayout } from "../lib/layout";
import { Captions } from "../ui/Kit";
import { FeatureTile } from "../ui/FeatureTiles";

// Order follows the three lines: research → build → create.
// FEATURES: 0 DeepSearch, 1 Dynamic answers, 2 3D Studio, 3 Prompt Intelligence, 4 Plugins & Skills, 5 Connectors, 6 Memory,
// 7 Scheduled work, 8 Projects, 9 Developer Tools, 10 SmartCode Engine
const ORDER = [0, 10, 3, 6, 9, 8, 4, 5, 2, 1, 7];
const T0 = 34, STEP = 54;

// 4 · Discover More (24–35 s): a flight through space past eleven feature modules; each one has its own live visual.
export const B4Discover: React.FC<{ dur: number }> = ({ dur }) => {
  const f = useCurrentFrame();
  const { width, height } = useVideoConfig();
  const portrait = useLayout() === "portrait";

  // camera position in "tiles": eases from one tile to the next and holds briefly on each
  const cam = (fr: number) => {
    const u = (fr - T0) / STEP;
    const k = Math.floor(u), fr_ = u - k;
    return k + easeInOut(Math.min(1, Math.max(0, (fr_ - 0.42) / 0.58)));
  };
  const last = ORDER.length - 1;
  const c = Math.min(last, cam(f));
  const speed = Math.abs(Math.min(last, cam(f + 1)) - c);
  const cx = width / 2, cy = portrait ? height * 0.53 : height * 0.56;
  const TW = 560, TH = 380;
  const focusScale = portrait ? 1.42 : 1.2;
  const offX = portrait ? 300 : 620, offY = portrait ? 420 : 170;

  const tiles = ORDER.map((fi, i) => {
    const d = i - c; // >0: ahead of the camera, <0: passed
    const z = d * 900;
    const s = (1500 / (1500 + Math.max(-1350, z))) * focusScale;
    const side = i % 2 ? 1 : -1;
    const spread = Math.min(1, Math.abs(d));
    const x = cx + side * offX * spread * (d < 0 ? 2.4 : 1) * Math.min(1.6, s / focusScale);
    const y = cy + ((i % 3) - 1) * offY * 0.35 * spread + (d < 0 ? -d * 120 : 0);
    const op = d < 0 ? Math.max(0, 1 + d * 2.2) : Math.max(0, Math.min(1, (3.2 - d) / 1.2));
    return { fi, i, d, s, x, y, op };
  }).filter((t) => t.op > 0.01 && t.d > -0.6).sort((a, b) => b.d - a.d);

  // light streaks for the sense of speed
  const streaks = new Array(70).fill(0).map((_, i) => {
    const ang = rand(i) * Math.PI * 2, rr = 0.25 + rand(i + 50) * 0.9;
    const zz = ((rand(i + 100) * 5 - c * 1.6) % 5 + 5) % 5; // 0..5
    const k = 1 / (0.25 + zz);
    return { x: cx + Math.cos(ang) * rr * width * 0.35 * k, y: cy + Math.sin(ang) * rr * height * 0.35 * k, k, ang, zz };
  });
  const out = prog(f, dur - 26, 26);

  return (
    <AbsoluteFill style={{ opacity: 1 - out * 0.4 }}>
      <svg width={width} height={height} style={{ position: "absolute", inset: 0 }}>
        {streaks.map((p, i) => {
          const len = 6 + speed * 900 * p.k;
          return <line key={i} x1={p.x} y1={p.y} x2={p.x + Math.cos(p.ang) * len} y2={p.y + Math.sin(p.ang) * len} stroke="#fff" strokeWidth={1 + p.k * 0.6}
            strokeLinecap="round" opacity={Math.min(0.5, 0.08 + p.k * 0.12) * Math.min(1, p.zz)} />;
        })}
      </svg>
      {tiles.map((t) => {
        const blur = Math.max(0, t.d - 0.6) * 2.2 + speed * 40 * Math.min(1, Math.abs(t.d) + 0.3);
        const local = f - (T0 + (t.i - 1) * STEP);
        return (
          <div key={t.i} style={{ position: "absolute", left: t.x, top: t.y, width: 0, height: 0 }}>
            <div style={{ position: "absolute", left: -TW / 2, top: -TH / 2, transform: `scale(${t.s}) rotateY(${t.d * (t.i % 2 ? -10 : 10)}deg)`, opacity: t.op,
              filter: blur > 0.3 ? `blur(${Math.min(14, blur)}px)` : undefined }}>
              <FeatureTile i={t.fi} t={Math.max(0, local)} w={TW} h={TH} />
            </div>
          </div>
        );
      })}
      <Captions beats={[{ lines: ["Research deeper."], start: 16, end: 236 }, { lines: ["Build smarter."], start: 252, end: 452 }, { lines: ["Create more."], start: 468, end: dur - 12 }]}
        land={{ x: width / 2, y: height * 0.1, size: 70 }} port={{ x: width / 2, y: height * 0.085, size: 74 }} />
    </AbsoluteFill>
  );
};
