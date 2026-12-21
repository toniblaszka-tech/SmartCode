import { createContext, useContext } from "react";
import { useCurrentFrame as useRawFrame } from "remotion";

// Playback speed of the film's timeline. 1 = authored timing; the German cut runs at 6300/5760 (1:45 → 1:36).
// Scenes are authored in "story frames"; this maps output frames to story frames (fractional values are fine,
// all animation is interpolated).
export const SpeedCtx = createContext(1);
export const useCurrentFrame = () => {
  const speed = useContext(SpeedCtx);
  return useRawFrame() * speed;
};
