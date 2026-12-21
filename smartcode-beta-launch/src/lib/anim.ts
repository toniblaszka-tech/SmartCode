import { Easing, interpolate, spring } from "remotion";

export const clamp = { extrapolateLeft: "clamp", extrapolateRight: "clamp" } as const;

// Apple-style easings
export const easeOut = Easing.bezier(0.16, 1, 0.3, 1); // expo-ish out
export const easeInOut = Easing.bezier(0.65, 0, 0.35, 1);
export const easeIn = Easing.bezier(0.7, 0, 0.84, 0);
export const easeSoft = Easing.bezier(0.33, 0, 0.2, 1);

/** Map frame range -> 0..1 with easing (clamped). */
export const prog = (f: number, start: number, dur: number, ease = easeOut) =>
  interpolate(f, [start, start + dur], [0, 1], { ...clamp, easing: ease });

export const lerp = (a: number, b: number, t: number) => a + (b - a) * t;

/** Smooth spring 0..1 from a start frame (fps fixed to 60 in this project). */
export const spr = (f: number, start: number, cfg: { damping?: number; stiffness?: number; mass?: number } = {}) =>
  spring({ frame: f - start, fps: 60, config: { damping: 20, stiffness: 90, mass: 1, ...cfg } });

/** In/out envelope: fades in over `inDur` from `start`, fades out over `outDur` ending at `end`. */
export const envelope = (f: number, start: number, end: number, inDur = 18, outDur = 18) =>
  Math.min(prog(f, start, inDur, easeSoft), 1 - prog(f, end - outDur, outDur, easeIn));

/** Subtle motion blur in px from a 0..1 progress function (velocity estimate). */
export const blurFromVelocity = (p: (f: number) => number, f: number, k = 60, max = 14) => {
  const v = Math.abs(p(f + 0.5) - p(f - 0.5));
  return Math.min(max, v * k);
};

/** Deterministic pseudo random in [0,1). */
export const rand = (seed: number) => {
  const x = Math.sin(seed * 12.9898 + 78.233) * 43758.5453;
  return x - Math.floor(x);
};
