import { Composition } from "remotion";
import { DURATION, FPS, Trailer } from "./Trailer";

// Compositions are laid out at 1920×1080 / 1080×1920 and rendered with --scale=2,
// i.e. a device pixel ratio of 2: text, UI and WebGL are rasterised natively at 3840×2160 / 2160×3840.
export const RemotionRoot: React.FC = () => (
  <>
    <Composition id="SmartCode-16x9" component={Trailer} durationInFrames={DURATION} fps={FPS} width={1920} height={1080}
      defaultProps={{ layout: "landscape" as const, withAudio: true }} />
    <Composition id="SmartCode-9x16" component={Trailer} durationInFrames={DURATION} fps={FPS} width={1080} height={1920}
      defaultProps={{ layout: "portrait" as const, withAudio: true }} />
    <Composition id="SmartCode-DE-16x9" component={Trailer} durationInFrames={DURATION} fps={FPS} width={1920} height={1080}
      defaultProps={{ layout: "landscape" as const, withAudio: true, lang: "de" as const }} />
    <Composition id="SmartCode-DE-9x16" component={Trailer} durationInFrames={DURATION} fps={FPS} width={1080} height={1920}
      defaultProps={{ layout: "portrait" as const, withAudio: true, lang: "de" as const }} />
  </>
);
