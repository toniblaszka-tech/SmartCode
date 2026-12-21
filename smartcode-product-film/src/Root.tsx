import { Composition } from "remotion";
import { DURATION, DURATION_DE, FPS, Film, SPEED_DE } from "./Film";

// Laid out at 1920×1080 / 1080×1920 and rendered with --scale=2 (device pixel ratio 2):
// text, UI and WebGL are rasterised natively at 3840×2160 / 2160×3840.
export const RemotionRoot: React.FC = () => (
  <>
    <Composition id="SmartCodeFilm-16x9" component={Film} durationInFrames={DURATION} fps={FPS} width={1920} height={1080}
      defaultProps={{ layout: "landscape" as const, withAudio: true }} />
    <Composition id="SmartCodeFilm-9x16" component={Film} durationInFrames={DURATION} fps={FPS} width={1080} height={1920}
      defaultProps={{ layout: "portrait" as const, withAudio: true }} />
    <Composition id="SmartCodeFilm-DE-16x9" component={Film} durationInFrames={DURATION_DE} fps={FPS} width={1920} height={1080}
      defaultProps={{ layout: "landscape" as const, withAudio: true, lang: "de" as const, speed: SPEED_DE, audioFile: "audio/soundtrack_de.wav" }} />
    <Composition id="SmartCodeFilm-DE-9x16" component={Film} durationInFrames={DURATION_DE} fps={FPS} width={1080} height={1920}
      defaultProps={{ layout: "portrait" as const, withAudio: true, lang: "de" as const, speed: SPEED_DE, audioFile: "audio/soundtrack_de.wav" }} />
  </>
);
