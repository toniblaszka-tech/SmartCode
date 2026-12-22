import React from "react";
import { AbsoluteFill, Html5Audio, Sequence, staticFile } from "remotion";
import "./lib/fonts";
import { LayoutCtx } from "./lib/layout";
import { DomTranslate, LangCtx, type Lang } from "./lib/i18n";
import type { Layout } from "./lib/theme";
import { Background } from "./ui/Background";
import { SceneFade } from "./ui/Kit";
import { B1Beginning } from "./scenes/B1Beginning";
import { B2Introducing } from "./scenes/B2Introducing";
import { B3Connected } from "./scenes/B3Connected";
import { B4Discover } from "./scenes/B4Discover";
import { B5Beta } from "./scenes/B5Beta";
import { B6Shape } from "./scenes/B6Shape";
import { B7Windows } from "./scenes/B7Windows";
import { B8Final } from "./scenes/B8Final";
import { OffsetCtx, SpeedCtx } from "./lib/time";
import cut30 from "./cut30.json";

export const FPS = 60;

// Scene table (frames @ 60 fps), following the brief's timings. Scenes dip through the dark stage.
export const SCENES = [
  { id: "b1", name: "1 · The Beginning", from: 0, dur: 420, C: B1Beginning, inF: 1 },
  { id: "b2", name: "2 · Introducing SmartCode", from: 420, dur: 480, C: B2Introducing },
  { id: "b3", name: "3 · Connected Intelligence", from: 900, dur: 540, C: B3Connected },
  { id: "b4", name: "4 · Discover More", from: 1440, dur: 660, C: B4Discover },
  { id: "b5", name: "5 · The Beta Is Here", from: 2100, dur: 600, C: B5Beta },
  { id: "b6", name: "6 · Shape the Future", from: 2700, dur: 420, C: B6Shape },
  { id: "b7", name: "7 · Windows Coming Soon", from: 3120, dur: 300, C: B7Windows },
  { id: "b8", name: "8 · Final Reveal", from: 3420, dur: 480, C: B8Final, outF: 1 },
] as const;

export const DURATION = 3900; // 65 s

// 30 s cut (src/cut30.json): each scene starts at story frame `off` and plays at `speed`.
export const CUT30 = (() => {
  let at = 0;
  return cut30.scenes.map((c) => {
    const len = Math.round((c.dur - c.off) / c.speed);
    const s = SCENES.find((x) => x.id === c.id)!;
    const r = { ...s, from: at, len, off: c.off, speed: c.speed };
    at += len;
    return r;
  });
})();
export const DURATION_30 = CUT30.reduce((a, s) => a + s.len, 0); // 1800 = 30 s

export type BetaProps = { layout: Layout; lang?: Lang; withAudio?: boolean; audioFile?: string; logUntranslated?: boolean; cut?: "full" | "30" };

export const Beta: React.FC<BetaProps> = ({ layout, lang = "en", withAudio = true, audioFile = "audio/soundtrack.wav", logUntranslated = false, cut = "full" }) => (
  <LangCtx.Provider value={lang}>
    <LayoutCtx.Provider value={layout}>
      <AbsoluteFill style={{ background: "#000", overflow: "hidden" }}>
        <Background />
        {cut === "30" && CUT30.map((s) => (
          <Sequence key={s.id} from={s.from} durationInFrames={s.len} name={s.name}>
            <SceneFade dur={s.len} inF={"inF" in s ? s.inF : 12} outF={"outF" in s ? s.outF : 10}>
              <SpeedCtx.Provider value={s.speed}>
                <OffsetCtx.Provider value={s.off}>
                  <s.C dur={s.dur} />
                </OffsetCtx.Provider>
              </SpeedCtx.Provider>
            </SceneFade>
          </Sequence>
        ))}
        {cut === "full" && SCENES.map((s) => (
          <Sequence key={s.id} from={s.from} durationInFrames={s.dur} name={s.name}>
            <SceneFade dur={s.dur} inF={"inF" in s ? s.inF : 18} outF={"outF" in s ? s.outF : 16}>
              <s.C dur={s.dur} />
            </SceneFade>
          </Sequence>
        ))}
        {withAudio && <Html5Audio src={staticFile(audioFile)} />}
        {lang !== "en" && <DomTranslate log={logUntranslated} />}
      </AbsoluteFill>
    </LayoutCtx.Provider>
  </LangCtx.Provider>
);
