import React from "react";
import { AbsoluteFill, Html5Audio, Sequence, staticFile } from "remotion";
import "./lib/fonts";
import { LayoutCtx } from "./lib/layout";
import { DomTranslate, LangCtx, type Lang } from "./lib/i18n";
import { SpeedCtx } from "./lib/time";
import type { Layout } from "./lib/theme";
import { Background } from "./ui/Background";
import { SceneFade } from "./ui/Kit";
import { S01Intro } from "./scenes/S01Intro";
import { S02Api } from "./scenes/S02Api";
import { S03Engine } from "./scenes/S03Engine";
import { S04Agents } from "./scenes/S04Agents";
import { S05Server } from "./scenes/S05Server";
import { S06Remote } from "./scenes/S06Remote";
import { S07Features } from "./scenes/S07Features";
import { S08Security } from "./scenes/S08Security";
import { S09Windows } from "./scenes/S09Windows";
import { S10Final } from "./scenes/S10Final";

export const FPS = 60;

// Scene table (frames @ 60 fps). Scenes dip through the dark stage: each fades itself in and out, no overlaps.
export const SCENES = [
  { id: "s01", name: "1 · Intro", from: 0, dur: 480, C: S01Intro, inF: 1 },
  { id: "s02", name: "2 · API Connections", from: 480, dur: 720, C: S02Api },
  { id: "s03", name: "3 · SmartCode Engine", from: 1200, dur: 720, C: S03Engine },
  { id: "s04", name: "4 · Multi-Agent", from: 1920, dur: 720, C: S04Agents },
  { id: "s05", name: "5 · Server-Side Execution", from: 2640, dur: 660, C: S05Server },
  { id: "s06", name: "6 · Remote Infrastructure", from: 3300, dur: 600, C: S06Remote },
  { id: "s07", name: "7 · Beyond a Chatbot", from: 3900, dur: 600, C: S07Features },
  { id: "s08", name: "8 · Security & Control", from: 4500, dur: 540, C: S08Security },
  { id: "s09", name: "9 · Windows – Coming Soon", from: 5040, dur: 780, C: S09Windows },
  { id: "s10", name: "10 · Final Reveal", from: 5820, dur: 480, C: S10Final, outF: 1 },
] as const;

export const DURATION = 6300; // 105 s
// German cut: same story, played 9.4 % faster → 5760 frames = 1:36.
export const DURATION_DE = 5760;
export const SPEED_DE = DURATION / DURATION_DE;

export type FilmProps = { layout: Layout; withAudio?: boolean; audioFile?: string; lang?: Lang; speed?: number; logUntranslated?: boolean };

export const Film: React.FC<FilmProps> = ({ layout, withAudio = true, audioFile = "audio/soundtrack.wav", lang = "en", speed = 1, logUntranslated = false }) => (
  <LangCtx.Provider value={lang}>
  <SpeedCtx.Provider value={speed}>
  <LayoutCtx.Provider value={layout}>
    <AbsoluteFill style={{ background: "#000", overflow: "hidden" }}>
      <Background />
      {SCENES.map((s) => (
        <Sequence key={s.id} from={Math.round(s.from / speed)} durationInFrames={Math.round((s.from + s.dur) / speed) - Math.round(s.from / speed)} name={s.name}>
          <SceneFade dur={s.dur} inF={"inF" in s ? s.inF : 18} outF={"outF" in s ? s.outF : 16}>
            <s.C dur={s.dur} />
          </SceneFade>
        </Sequence>
      ))}
      {withAudio && <Html5Audio src={staticFile(audioFile)} />}
      {lang !== "en" && <DomTranslate log={logUntranslated} />}
    </AbsoluteFill>
  </LayoutCtx.Provider>
  </SpeedCtx.Provider>
  </LangCtx.Provider>
);
