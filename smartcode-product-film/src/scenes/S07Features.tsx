import React from "react";
import { AbsoluteFill, useVideoConfig } from "remotion";
import { useCurrentFrame } from "../lib/time";
import { easeIn, easeInOut, easeOut, lerp, prog } from "../lib/anim";
import { useLayout } from "../lib/layout";
import { Captions } from "../ui/Kit";
import { FEATURES, FeatureTile } from "../ui/FeatureTiles";

// FEATURES indices: 0 DeepSearch, 1 Dynamic answers, 2 3D Studio, 3 Prompt Intelligence, 4 Plugins & Skills, 5 Connectors,
// 6 Memory, 7 Scheduled work, 8 Projects, 9 Developer Tools
const ORDER = [0, 6, 5, 3, 8, 9, 4, 2, 1, 7];
const GROUPS: { at: number; end: number; ids: number[] }[] = [
  { at: 20, end: 200, ids: [0, 6, 5] }, // Research deeper.
  { at: 200, end: 390, ids: [3, 8, 9, 4] }, // Build smarter.
  { at: 390, end: 580, ids: [2, 1, 7] }, // Create more.
];

// Scene 7 (10 s): a slowly travelling wall of real SmartCode features; each line lights up its group.
export const S07Features: React.FC<{ dur: number }> = ({ dur }) => {
  const f = useCurrentFrame();
  const { width, height } = useVideoConfig();
  const portrait = useLayout() === "portrait";
  const cols = portrait ? 2 : 5;
  const tw = 520, th = portrait ? 330 : 300, gap = 34;
  const scale = portrait ? 0.86 : 0.66;
  const rows = Math.ceil(ORDER.length / cols);
  const gridW = cols * tw + (cols - 1) * gap, gridH = rows * th + (rows - 1) * gap;
  const drift = lerp(-1, 1, prog(f, 0, dur, (x) => x));
  const out = prog(f, dur - 24, 22, easeIn);
  const group = GROUPS.findIndex((g) => f >= g.at && f < g.end);

  return (
    <AbsoluteFill style={{ opacity: 1 - out, perspective: 2200 }}>
      <div style={{ position: "absolute", left: width / 2, top: portrait ? height * 0.57 : height * 0.6, width: 0, height: 0, transformStyle: "preserve-3d",
        transform: `scale(${scale}) rotateX(${portrait ? 10 : 14}deg) rotateY(${drift * (portrait ? 6 : 9)}deg) translateZ(${lerp(-180, 0, prog(f, 0, 120, easeOut))}px)` }}>
        {ORDER.map((id, k) => {
          const c = k % cols, r = Math.floor(k / cols);
          const x = -gridW / 2 + c * (tw + gap), y = -gridH / 2 + r * (th + gap);
          const inP = prog(f, 6 + k * 6, 36, easeOut);
          const lit = group >= 0 ? (GROUPS[group].ids.includes(id) ? 1 : 0) : 1;
          const g = GROUPS.findIndex((gg) => gg.ids.includes(id));
          const litP = group < 0 ? 1 : lit ? prog(f, GROUPS[group].at, 24, easeInOut) : 1 - prog(f, GROUPS[group].at, 24, easeInOut) * 0.72;
          const lift = lit && group >= 0 ? 60 * prog(f, GROUPS[group].at, 30, easeInOut) * (1 - prog(f, GROUPS[group].end - 20, 20)) : 0;
          return (
            <div key={id} style={{ position: "absolute", left: x, top: y, opacity: inP * Math.max(0.28, litP), transform: `translateZ(${(1 - inP) * -300 + lift}px)`,
              filter: litP < 0.6 ? `brightness(${0.5 + litP})` : undefined }} data-g={g}>
              <FeatureTile i={id} t={f - 10 - k * 6} w={tw} h={th} />
            </div>
          );
        })}
      </div>
      <Captions beats={[{ lines: ["Research deeper."], start: 22, end: 196 }, { lines: ["Build smarter."], start: 210, end: 386 }, { lines: ["Create more."], start: 400, end: dur - 26 }]}
        land={{ x: width / 2, y: height * 0.11, size: 72 }} port={{ x: width / 2, y: height * 0.1, size: 76 }} />
    </AbsoluteFill>
  );
};

export const FEATURE_COUNT = FEATURES.length;
