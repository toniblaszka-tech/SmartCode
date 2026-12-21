import React from "react";
import { AbsoluteFill, Html5Audio, Sequence, staticFile } from "remotion";
import "./lib/fonts";
import { LayoutCtx } from "./lib/layout";
import { DomTranslate, LangCtx, type Lang } from "./lib/i18n";
import type { Layout } from "./lib/theme";
import { Background } from "./ui/Background";
import { S1Logo } from "./scenes/S1Logo";
import { S2Chat } from "./scenes/S2Chat";
import { S3Agents } from "./scenes/S3Agents";
import { S4Dev } from "./scenes/S4Dev";
import { S5Features } from "./scenes/S5Features";
import { S6Final } from "./scenes/S6Final";

export const FPS = 60;
export const DURATION = 30 * FPS;

// Scene boundaries (frames @60fps). Neighbouring scenes overlap ~20 frames for cross-dissolves.
export const SCENES = {
  s1: { from: 0, dur: 250 },     // 0–4 s   Logo reveal
  s2: { from: 230, dur: 320 },   // 4–9 s   AI experience
  s3: { from: 530, dur: 380 },   // 9–15 s  Intelligent agents
  s4: { from: 890, dur: 320 },   // 15–20 s Developer experience
  s5: { from: 1190, dur: 380 },  // 20–26 s Advanced intelligence
  s6: { from: 1550, dur: 250 },  // 26–30 s Final reveal
};

export type TrailerProps = { layout: Layout; withAudio?: boolean; lang?: Lang; logUntranslated?: boolean };

export const Trailer: React.FC<TrailerProps> = ({ layout, withAudio = true, lang = "en", logUntranslated = false }) => (
  <LangCtx.Provider value={lang}>
  <LayoutCtx.Provider value={layout}>
    <AbsoluteFill style={{ background: "#000", overflow: "hidden" }}>
      <Background />
      <Sequence from={SCENES.s1.from} durationInFrames={SCENES.s1.dur} name="1 · Logo"><S1Logo dur={SCENES.s1.dur} /></Sequence>
      <Sequence from={SCENES.s2.from} durationInFrames={SCENES.s2.dur} name="2 · AI Experience"><S2Chat dur={SCENES.s2.dur} /></Sequence>
      <Sequence from={SCENES.s3.from} durationInFrames={SCENES.s3.dur} name="3 · Agents"><S3Agents dur={SCENES.s3.dur} /></Sequence>
      <Sequence from={SCENES.s4.from} durationInFrames={SCENES.s4.dur} name="4 · Developers"><S4Dev dur={SCENES.s4.dur} /></Sequence>
      <Sequence from={SCENES.s5.from} durationInFrames={SCENES.s5.dur} name="5 · Features"><S5Features dur={SCENES.s5.dur} /></Sequence>
      <Sequence from={SCENES.s6.from} durationInFrames={SCENES.s6.dur} name="6 · Final"><S6Final dur={SCENES.s6.dur} /></Sequence>
      {withAudio && <Html5Audio src={staticFile("audio/soundtrack.wav")} />}
      {lang !== "en" && <DomTranslate log={logUntranslated} />}
    </AbsoluteFill>
  </LayoutCtx.Provider>
  </LangCtx.Provider>
);
