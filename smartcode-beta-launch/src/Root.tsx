import { Composition } from "remotion";
import { Beta, DURATION, FPS } from "./Beta";

// Laid out at 1920×1080 / 1080×1920 and rendered with --scale=2: text, UI and WebGL are rasterised natively at 4K.
const V = [["EN", "en"], ["DE", "de"]] as const;
export const RemotionRoot: React.FC = () => (
  <>
    {V.map(([id, lang]) => (
      <Composition key={`${id}-16x9`} id={`SmartCodeBeta-${id}-16x9`} component={Beta} durationInFrames={DURATION} fps={FPS} width={1920} height={1080}
        defaultProps={{ layout: "landscape" as const, lang, withAudio: true }} />
    ))}
    {V.map(([id, lang]) => (
      <Composition key={`${id}-9x16`} id={`SmartCodeBeta-${id}-9x16`} component={Beta} durationInFrames={DURATION} fps={FPS} width={1080} height={1920}
        defaultProps={{ layout: "portrait" as const, lang, withAudio: true }} />
    ))}
  </>
);
