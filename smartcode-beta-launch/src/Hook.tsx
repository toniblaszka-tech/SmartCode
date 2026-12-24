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
import { V3Intro, V3Ten, V3_INTRO, V4Intro, V4_INTRO } from "./hook/V3Intro";
import { B6Shape } from "./scenes/B6Shape";
import { useCurrentFrame as useRawFrame } from "remotion";
import { Counter, Flash, Kinetic } from "./hook/Kinetic";
import { useTr } from "./lib/i18n";
import { Snow, XmasEnd, XmasIntro, XmasThanks, X_INTRO } from "./xmas/Xmas";

// Hook trailer (16 s, 60 fps): problem → logo slam → beat-cut montage with kinetic words → beta reveal → call to action.
// Cuts sit on a 120 BPM grid (30 frames per beat). Snippets reuse the trailer's scenes at a story offset and speed.
type Snip = { C: React.FC<{ dur: number }>; dur: number; off: number; to: number; len: number; flash?: boolean;
  words: { text: string; sub?: string; at: number; end: number }[]; counter?: { text: string; at: number }; build?: { big: string; small: string; size?: number } };
type Variant = { Intro: React.FC; introDur: number; meet: string; meetDur?: number; snips: Snip[]; noMeet?: boolean; overlay?: React.FC;
  /** output-frame ranges where every kick (every `beat` frames) punches the picture */
  pulse?: { beat: number; ranges: [number, number][] } };
const DummyScene: React.FC<{ dur: number }> = () => null;

/** TikTok-edit punch: the picture zooms in a few percent on every kick and settles before the next one. */
const Pulse: React.FC<{ cfg?: Variant["pulse"]; children: React.ReactNode }> = ({ cfg, children }) => {
  const f = useRawFrame();
  const on = cfg?.ranges.some(([a, b]) => f >= a && f < b);
  const ph = cfg ? f % cfg.beat : 0;
  const k = on ? Math.exp(-ph / 4.5) : 0;
  return <AbsoluteFill style={{ transform: `scale(${1 + 0.045 * k}) rotate(${(Math.floor(f / (cfg?.beat ?? 1)) % 2 ? 1 : -1) * 0.5 * k}deg)` }}>{children}</AbsoluteFill>;
};

const REVEAL: Snip[] = [
  { C: B5Beta, dur: 600, off: 296, to: 580, len: 150, words: [] },
  { C: B8Final, dur: 480, off: 180, to: 480, len: 120, words: [] },
];
const FEATURE_RUN = (w: [string, string, string, string]): Snip => ({ C: B4Discover, dur: 660, off: 0, to: 630, len: 180, flash: true, words: [
  { text: w[0], at: 2, end: 44 }, { text: w[1], at: 46, end: 89 }, { text: w[2], at: 91, end: 134 }, { text: w[3], at: 136, end: 178 }] });

// v1 "Too many AI apps?" (16 s) · v2 "POV: 1 task. 5 AI apps." (17.5 s) — every cut on the 120 BPM grid.
export const VARIANTS: Record<"v1" | "v2" | "v3" | "v4" | "v5", Variant> = {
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
  v3: undefined as unknown as Variant, // set below
  v4: undefined as unknown as Variant,
  v5: undefined as unknown as Variant,
};
// v3 "10 things. ONE app." (28.3 s, 144 BPM = 25 frames per beat, 100 per bar) — every item lands on a bar.
const TILE = (i: number, label: string, n: number): Snip => ({ C: B4Discover, dur: 660, off: 3 + 54 * i, to: 57 + 54 * i, len: 100, flash: true,
  words: [{ text: label, at: 3, end: 97 }], counter: { text: `#${n}`, at: 0 } });
const V3: Variant = { Intro: V3Intro, introDur: V3_INTRO, meet: "(wait for #10)", meetDur: 100, pulse: { beat: 25, ranges: [[200, 1100], [1300, 1550]] }, snips: [
  { C: B2Introducing, dur: 480, off: 60, to: 240, len: 100, flash: true, words: [{ text: "Pick your model.", at: 3, end: 97 }], counter: { text: "#1", at: 0 } },
  { C: B3Connected, dur: 540, off: 40, to: 220, len: 100, flash: true, words: [{ text: "Use your own API keys.", at: 3, end: 97 }], counter: { text: "#2", at: 0 } },
  { C: B3Connected, dur: 540, off: 300, to: 480, len: 100, flash: true, words: [{ text: "8 AI agents.", at: 3, end: 97 }], counter: { text: "#3", at: 0 } },
  TILE(0, "DeepSearch", 4), TILE(4, "Developer Tools", 5), TILE(8, "3D Studio", 6), TILE(3, "Memory", 7), TILE(6, "Plugins & Skills", 8), TILE(10, "Scheduled work", 9),
  { C: DummyScene, dur: 100, off: 0, to: 100, len: 100, words: [] },                          // #10 build-up (V3Ten overlay)
  { C: B5Beta, dur: 600, off: 300.67, to: 536.67, len: 150, words: [], counter: { text: "#10", at: 25 } },  // HIT on the beat, BETA on the bar
  { C: B6Shape, dur: 420, off: 130, to: 400, len: 100, flash: true, words: [{ text: "Explore. Test. Shape it.", at: 3, end: 97 }] },
  { C: B7Windows, dur: 300, off: 40, to: 300, len: 100, flash: true, words: [] },
  { C: B8Final, dur: 480, off: 150, to: 480, len: 150, words: [] },
] };
VARIANTS.v3 = V3;

// v4 — long cut (58 s after retiming) for the song "two faced" (148 BPM; built on the 144 grid, then retimed by
// scripts/song_cut.sh). Four 8-bar phrases after the drop at frame 200: features → build + black → beta reveal +
// half-bar recap → Windows preview, the numbers, end card exactly where the song breaks down (frame 3400).
const T4 = (i: number, label: string): Snip => ({ C: B4Discover, dur: 660, off: 3 + 54 * i, to: 57 + 54 * i, len: 100, flash: true, words: [{ text: label, at: 3, end: 97 }] });
const H4 = (i: number, word: string): Snip => ({ C: B4Discover, dur: 660, off: 28 + 54 * i, to: 54 + 54 * i, len: 50, flash: true, words: [{ text: word, at: 2, end: 48 }] });
VARIANTS.v4 = { Intro: V4Intro, introDur: V4_INTRO, meet: "Meet SmartCode.", meetDur: 100,
  pulse: { beat: 25, ranges: [[300, 1700], [1950, 3100]] }, snips: [
  // phrase 1 (bars 1-7)
  { C: B2Introducing, dur: 480, off: 60, to: 240, len: 100, flash: true, words: [{ text: "One app.", sub: "Multiple AI models.", at: 3, end: 97 }] },
  { C: B2Introducing, dur: 480, off: 0, to: 180, len: 100, flash: true, words: [{ text: "Just ask.", at: 3, end: 97 }] },
  { C: B3Connected, dur: 540, off: 40, to: 220, len: 100, flash: true, words: [{ text: "Use your own API keys.", at: 3, end: 97 }] },
  { C: B3Connected, dur: 540, off: 300, to: 480, len: 100, flash: true, words: [{ text: "8 AI agents.", at: 3, end: 97 }] },
  T4(0, "DeepSearch"), T4(1, "SmartCode Engine"), T4(2, "Prompt Intelligence"),
  // phrase 2 (bars 8-15): 7 features + build-up bar
  T4(3, "Memory"), T4(4, "Developer Tools"), T4(5, "Projects"), T4(6, "Plugins & Skills"), T4(7, "Connectors"), T4(8, "3D Studio"), T4(10, "Scheduled work"),
  { C: DummyScene, dur: 100, off: 0, to: 100, len: 100, words: [], build: { big: "BUT…", small: "the best part:", size: 190 } },
  // phrase 3 (bars 16-23): black + beta reveal, shape it, half-bar recap
  { C: B5Beta, dur: 600, off: 300.67, to: 536.67, len: 150, words: [] },
  { C: B6Shape, dur: 420, off: 130, to: 400, len: 150, flash: true, words: [{ text: "Explore. Test. Shape it.", at: 3, end: 147 }] },
  { C: B2Introducing, dur: 480, off: 0, to: 90, len: 50, flash: true, words: [{ text: "Ask.", at: 2, end: 48 }] },
  H4(0, "Search."), H4(4, "Code."), H4(8, "Create."), H4(3, "Remember."), H4(10, "Plan."), H4(7, "Connect."), H4(6, "Extend."),
  { C: B3Connected, dur: 540, off: 40, to: 130, len: 50, flash: true, words: [{ text: "Your models.", at: 2, end: 48 }] },
  { C: B3Connected, dur: 540, off: 300, to: 390, len: 50, flash: true, words: [{ text: "Your team.", at: 2, end: 48 }] },
  // phrase 4 (bars 24-31) + breakdown: Windows preview, the numbers, end card
  { C: B7Windows, dur: 300, off: 30, to: 300, len: 200, flash: true, words: [] },
  { C: B3Connected, dur: 540, off: 40, to: 220, len: 100, flash: true, words: [{ text: "10 AI providers.", at: 3, end: 97 }] },
  { C: B3Connected, dur: 540, off: 300, to: 480, len: 100, flash: true, words: [{ text: "8 agents.", at: 3, end: 97 }] },
  { C: B2Introducing, dur: 480, off: 60, to: 240, len: 100, flash: true, words: [{ text: "1 app.", at: 3, end: 97 }] },
  { C: B8Final, dur: 480, off: 40, to: 480, len: 500, words: [] },
] };

// v5 — Christmas greeting (22 s, 120 BPM: 30 frames per beat, 120 per bar), snow over everything, no logo slam.
const XTILE = (i: number, text: string, sub: string): Snip => ({ C: B4Discover, dur: 660, off: 3 + 54 * i, to: 57 + 54 * i, len: 120, words: [{ text, sub, at: 4, end: 116 }] });
VARIANTS.v5 = { Intro: XmasIntro, introDur: X_INTRO, meet: "", noMeet: true, overlay: Snow, snips: [
  { C: B2Introducing, dur: 480, off: 60, to: 240, len: 120, words: [{ text: "Gift ideas?", sub: "Just ask.", at: 4, end: 116 }] },
  XTILE(0, "Recipes?", "DeepSearch."),
  XTILE(10, "Holiday plans?", "Scheduled work."),
  { C: B3Connected, dur: 540, off: 300, to: 480, len: 120, words: [{ text: "8 AI agents.", sub: "Your AI team.", at: 4, end: 116 }] },
  { C: XmasThanks, dur: 240, off: 0, to: 240, len: 240, words: [] },
  { C: XmasEnd, dur: 360, off: 0, to: 360, len: 360, words: [] },
] };

const timing = (v: Variant) => {
  const t0 = v.introDur + (v.noMeet ? 0 : v.meetDur ?? H2_DUR);
  const starts = v.snips.reduce<number[]>((a, s, i) => [...a, i === 0 ? t0 : a[i - 1] + v.snips[i - 1].len], []);
  return { starts, total: starts[starts.length - 1] + v.snips[v.snips.length - 1].len };
};
export const hookDuration = (v: "v1" | "v2" | "v3" | "v4" | "v5") => timing(VARIANTS[v]).total; // v1 960 · v2 1050 · v3 1700 · v4 3600 · v5 1320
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

export type HookProps = { layout: Layout; lang?: Lang; withAudio?: boolean; audioFile?: string; logUntranslated?: boolean; variant?: "v1" | "v2" | "v3" | "v4" | "v5" };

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
          <Pulse cfg={v.pulse}>
          <Sequence durationInFrames={v.introDur} name="Intro"><Intro /></Sequence>
          {!v.noMeet && <Sequence from={v.introDur} durationInFrames={v.meetDur ?? H2_DUR} name="Logo slam"><H2Meet text={v.meet} dur={v.meetDur ?? H2_DUR} /></Sequence>}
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
                {s.C === DummyScene && (s.build ? <V3Ten big={s.build.big} small={s.build.small} bigSize={s.build.size} /> : <V3Ten />)}
                {s.words.map((w, k) => <Kinetic key={k} text={w.text} sub={w.sub} start={w.at} end={w.end} y={s.counter ? (layout === "portrait" ? 1920 * 0.122 : 1080 * 0.15) : undefined} />)}
                {s.counter && <Counter text={s.counter.text} start={s.counter.at} end={s.len - 2} />}
                {s.flash && <Flash at={0} dur={8} strength={0.5} />}
                {i === v.snips.length - 1 && <BetaNote />}
              </Sequence>
            );
          })}
          </Pulse>
          {v.overlay && <v.overlay />}
          {withAudio && <Html5Audio src={staticFile(audioFile ?? `audio/${{ v1: "hook", v2: "hook2", v3: "hook3", v4: "hook3", v5: "xmas" }[variant]}.wav`)} />}
          {lang !== "en" && <DomTranslate log={logUntranslated} />}
        </AbsoluteFill>
      </CaptionsOffCtx.Provider>
    </LayoutCtx.Provider>
  </LangCtx.Provider>
);
};
