import React from "react";
import { AbsoluteFill, Html5Audio, Sequence, staticFile, useVideoConfig } from "remotion";
import "./lib/fonts";
import { LayoutCtx, useLayout } from "./lib/layout";
import { DomTranslate, LangCtx, type Lang } from "./lib/i18n";
import { OffsetCtx, SpeedCtx, useCurrentFrame } from "./lib/time";
import { prog } from "./lib/anim";
import type { Layout } from "./lib/theme";
import { Background } from "./ui/Background";
import { CaptionsOffCtx, SceneFade, Tag } from "./ui/Kit";
import { B2Introducing } from "./scenes/B2Introducing";
import { B3Connected } from "./scenes/B3Connected";
import { B4Discover } from "./scenes/B4Discover";
import { B5Beta } from "./scenes/B5Beta";
import { B7Windows } from "./scenes/B7Windows";
import { B8Final } from "./scenes/B8Final";
import { H1Chaos, H1_DUR } from "./hook/H1Chaos";
import { H2Meet, H2_DUR } from "./hook/H2Meet";
import { V2Switch, V2_DUR } from "./hook/V2Switch";
import { Flash, Kinetic } from "./hook/Kinetic";
import { useTr } from "./lib/i18n";

// Hook trailer (16 s, 60 fps): problem → logo slam → beat-cut montage with kinetic words → beta reveal → call to action.
// Cuts sit on a 120 BPM grid (30 frames per beat). Snippets reuse the trailer's scenes at a story offset and speed.
type Snip = { C: React.FC<{ dur: number }>; dur: number; off: number; to: number; len: number; flash?: boolean;
  words: { text: string; sub?: string; at: number; end: number }[] };
type Variant = { Intro: React.FC; introDur: number; meet: string; snips: Snip[] };

const REVEAL: Snip[] = [
  { C: B5Beta, dur: 600, off: 296, to: 580, len: 150, words: [] },
  { C: B8Final, dur: 480, off: 180, to: 480, len: 120, words: [] },
];
const FEATURE_RUN = (w: [string, string, string, string]): Snip => ({ C: B4Discover, dur: 660, off: 0, to: 630, len: 180, flash: true, words: [
  { text: w[0], at: 2, end: 44 }, { text: w[1], at: 46, end: 89 }, { text: w[2], at: 91, end: 134 }, { text: w[3], at: 136, end: 178 }] });

// v1 "Too many AI apps?" (16 s) · v2 "POV: 1 task. 5 AI apps." (17.5 s) — every cut on the 120 BPM grid.
export const VARIANTS: Record<"v1" | "v2", Variant> = {
  v1: { Intro: H1Chaos, introDur: H1_DUR, meet: "Meet SmartCode.", snips: [
    { C: B2Introducing, dur: 480, off: 60, to: 240, len: 90, flash: true, words: [{ text: "One app.", sub: "Multiple AI models.", at: 2, end: 88 }] },
    { C: B3Connected, dur: 540, off: 40, to: 220, len: 90, flash: true, words: [{ text: "Your providers.", at: 2, end: 88 }] },
    { C: B3Connected, dur: 540, off: 300, to: 480, len: 90, flash: true, words: [{ text: "An AI team.", at: 2, end: 88 }] },
    FEATURE_RUN(["Research.", "Build.", "Create.", "Automate."]),
    ...REVEAL] },
  v2: { Intro: V2Switch, introDur: V2_DUR, meet: "…just one.", snips: [
    { C: B2Introducing, dur: 480, off: 0, to: 180, len: 90, flash: true, words: [{ text: "Just ask.", at: 2, end: 88 }] },
    { C: B3Connected, dur: 540, off: 40, to: 220, len: 90, flash: true, words: [{ text: "Your models.", at: 2, end: 88 }] },
    { C: B3Connected, dur: 540, off: 300, to: 480, len: 90, flash: true, words: [{ text: "8 AI agents.", at: 2, end: 88 }] },
    FEATURE_RUN(["Search.", "Code.", "Create.", "Remember."]),
    { C: B7Windows, dur: 300, off: 40, to: 300, len: 90, flash: true, words: [] },
    ...REVEAL] },
};
const timing = (v: Variant) => {
  const t0 = v.introDur + H2_DUR;
  const starts = v.snips.reduce<number[]>((a, s, i) => [...a, i === 0 ? t0 : a[i - 1] + v.snips[i - 1].len], []);
  return { starts, total: starts[starts.length - 1] + v.snips[v.snips.length - 1].len };
};
export const hookDuration = (v: "v1" | "v2") => timing(VARIANTS[v]).total; // v1 960 · v2 1050
export const HOOK_DURATION = hookDuration("v1");

const BetaNote: React.FC = () => {
  const f = useCurrentFrame();
  const { width, height } = useVideoConfig();
  const portrait = useLayout() === "portrait";
  const t = useTr();
  return (
    <div data-notr style={{ position: "absolute", left: width / 2, top: portrait ? height * 0.76 : height * 0.95, transform: "translate(-50%,-50%)", opacity: prog(f, 40, 20), whiteSpace: "nowrap" }}>
      <Tag tone="amber" style={{ fontSize: portrait ? 19 : 16, padding: "7px 16px" }}>{t("Beta · in active development")}</Tag>
    </div>
  );
};

export type HookProps = { layout: Layout; lang?: Lang; withAudio?: boolean; audioFile?: string; logUntranslated?: boolean; variant?: "v1" | "v2" };

export const Hook: React.FC<HookProps> = ({ layout, lang = "en", withAudio = true, audioFile, logUntranslated = false, variant = "v1" }) => {
  const v = VARIANTS[variant];
  const { starts } = timing(v);
  const Intro = v.Intro;
  return (
  <LangCtx.Provider value={lang}>
    <LayoutCtx.Provider value={layout}>
      <CaptionsOffCtx.Provider value={true}>
        <AbsoluteFill style={{ background: "#000", overflow: "hidden" }}>
          <Background />
          <Sequence durationInFrames={v.introDur} name="Intro"><Intro /></Sequence>
          <Sequence from={v.introDur} durationInFrames={H2_DUR} name="Logo slam"><H2Meet text={v.meet} /></Sequence>
          {v.snips.map((s, i) => {
            const speed = (s.to - s.off) / s.len;
            return (
              <Sequence key={i} from={starts[i]} durationInFrames={s.len} name={`Snippet ${i + 1}`}>
                <SceneFade dur={s.len} inF={3} outF={i === v.snips.length - 1 ? 1 : 3}>
                  <SpeedCtx.Provider value={speed}>
                    <OffsetCtx.Provider value={s.off}>
                      <s.C dur={s.dur} />
                    </OffsetCtx.Provider>
                  </SpeedCtx.Provider>
                </SceneFade>
                {s.words.map((w, k) => <Kinetic key={k} text={w.text} sub={w.sub} start={w.at} end={w.end} />)}
                {s.flash && <Flash at={0} dur={8} strength={0.5} />}
                {i === v.snips.length - 1 && <BetaNote />}
              </Sequence>
            );
          })}
          {withAudio && <Html5Audio src={staticFile(audioFile ?? (variant === "v2" ? "audio/hook2.wav" : "audio/hook.wav"))} />}
          {lang !== "en" && <DomTranslate log={logUntranslated} />}
        </AbsoluteFill>
      </CaptionsOffCtx.Provider>
    </LayoutCtx.Provider>
  </LangCtx.Provider>
);
};
