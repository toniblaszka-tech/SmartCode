import { Composition } from "remotion";
import { Beta, DURATION, DURATION_30, FPS } from "./Beta";
import { Hook, HOOK_DURATION, hookDuration } from "./Hook";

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
    {V.map(([id, lang]) => (
      <Composition key={`30-${id}-16x9`} id={`SmartCodeBeta30-${id}-16x9`} component={Beta} durationInFrames={DURATION_30} fps={FPS} width={1920} height={1080}
        defaultProps={{ layout: "landscape" as const, lang, withAudio: true, cut: "30" as const, audioFile: "audio/soundtrack_30.wav" }} />
    ))}
    {V.map(([id, lang]) => (
      <Composition key={`30-${id}-9x16`} id={`SmartCodeBeta30-${id}-9x16`} component={Beta} durationInFrames={DURATION_30} fps={FPS} width={1080} height={1920}
        defaultProps={{ layout: "portrait" as const, lang, withAudio: true, cut: "30" as const, audioFile: "audio/soundtrack_30.wav" }} />
    ))}
    {V.map(([id, lang]) => (
      <Composition key={`hook-${id}-9x16`} id={`SmartCodeHook-${id}-9x16`} component={Hook} durationInFrames={HOOK_DURATION} fps={FPS} width={1080} height={1920}
        defaultProps={{ layout: "portrait" as const, lang, withAudio: true }} />
    ))}
    {V.map(([id, lang]) => (
      <Composition key={`hook-${id}-16x9`} id={`SmartCodeHook-${id}-16x9`} component={Hook} durationInFrames={HOOK_DURATION} fps={FPS} width={1920} height={1080}
        defaultProps={{ layout: "landscape" as const, lang, withAudio: true }} />
    ))}
    {V.map(([id, lang]) => (
      <Composition key={`hook2-${id}-9x16`} id={`SmartCodeHook2-${id}-9x16`} component={Hook} durationInFrames={hookDuration("v2")} fps={FPS} width={1080} height={1920}
        defaultProps={{ layout: "portrait" as const, lang, withAudio: true, variant: "v2" as const }} />
    ))}
    {V.map(([id, lang]) => (
      <Composition key={`hook3-${id}-9x16`} id={`SmartCodeHook3-${id}-9x16`} component={Hook} durationInFrames={hookDuration("v3")} fps={FPS} width={1080} height={1920}
        defaultProps={{ layout: "portrait" as const, lang, withAudio: true, variant: "v3" as const }} />
    ))}
    {V.map(([id, lang]) => (
      <Composition key={`hook4-${id}-9x16`} id={`SmartCodeHook4-${id}-9x16`} component={Hook} durationInFrames={hookDuration("v4")} fps={FPS} width={1080} height={1920}
        defaultProps={{ layout: "portrait" as const, lang, withAudio: false, variant: "v4" as const }} />
    ))}
    {V.map(([id, lang]) => (
      <Composition key={`xmas-${id}-9x16`} id={`SmartCodeXmas-${id}-9x16`} component={Hook} durationInFrames={hookDuration("v5")} fps={FPS} width={1080} height={1920}
        defaultProps={{ layout: "portrait" as const, lang, withAudio: true, variant: "v5" as const }} />
    ))}
  </>
);
