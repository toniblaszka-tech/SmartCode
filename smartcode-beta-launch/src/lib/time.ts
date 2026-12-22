import { createContext, useContext } from "react";
import { useCurrentFrame as useRawFrame } from "remotion";

// Scenes are authored in "story frames". SpeedCtx / OffsetCtx map output frames to story frames
// (story = output × speed + offset); used by the 30 s cut, which starts scenes later and plays them faster.
// Fractional values are fine — all animation is interpolated.
export const SpeedCtx = createContext(1);
export const OffsetCtx = createContext(0);
export const useCurrentFrame = () => {
  const speed = useContext(SpeedCtx);
  const offset = useContext(OffsetCtx);
  return useRawFrame() * speed + offset;
};
