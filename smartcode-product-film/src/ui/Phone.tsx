import React from "react";

// Logical screen size of a 6.1" iPhone in points. All app screens are laid out in this space.
export const SW = 393;
export const SH = 852;
const BEZEL = 13;
const PW = SW + BEZEL * 2; // 419
const PH = SH + BEZEL * 2; // 878
const R_OUT = 68;
const R_SCREEN = 55;
const DEPTH = 46; // ~8 mm at this scale
const SLICES = 23;

export type PhoneProps = {
  /** rendered phone width in composition px */
  width: number;
  x?: number; // centre position in composition px
  y?: number;
  z?: number;
  rotX?: number; // degrees
  rotY?: number;
  rotZ?: number;
  opacity?: number;
  brightness?: number;
  blur?: number;
  perspective?: number;
  children?: React.ReactNode;
};

const StatusBar: React.FC = () => (
  <div style={{ position: "absolute", top: 0, left: 0, width: SW, height: 54, zIndex: 50, color: "#fff",
    fontFamily: "Inter", fontWeight: 600, fontSize: 17, letterSpacing: -0.2 }}>
    <div style={{ position: "absolute", left: 48, top: 17 }}>9:41</div>
    <svg style={{ position: "absolute", right: 30, top: 19 }} width="78" height="14" viewBox="0 0 78 14">
      {[0, 1, 2, 3].map((i) => (
        <rect key={i} x={i * 5} y={10 - i * 3 + 1} width="3.2" height={3 + i * 3} rx="1" fill="#fff" />
      ))}
      <path d="M32 5.2a9.5 9.5 0 0 1 13 0M34.3 7.8a6 6 0 0 1 8.4 0M36.6 10.3a2.6 2.6 0 0 1 3.8 0" stroke="#fff" strokeWidth="1.8" fill="none" strokeLinecap="round" />
      <rect x="51" y="1" width="23.5" height="12" rx="3.6" stroke="rgba(255,255,255,0.45)" strokeWidth="1" fill="none" />
      <rect x="53" y="3" width="19.5" height="8" rx="2.2" fill="#fff" />
      <path d="M76 5.2v3.6" stroke="rgba(255,255,255,0.45)" strokeWidth="1.6" strokeLinecap="round" />
    </svg>
  </div>
);

export const Phone: React.FC<PhoneProps> = ({
  width, x = 0, y = 0, z = 0, rotX = 0, rotY = 0, rotZ = 0, opacity = 1, brightness = 1, blur = 0, perspective = 2600, children,
}) => {
  const s = width / PW;
  const ry = (rotY * Math.PI) / 180;
  // Lighting: the edge facing the key light (upper left) gets brighter as the phone turns.
  const edgeLight = 0.35 + 0.5 * Math.abs(Math.sin(ry));
  const glare = 50 + rotY * 2.2 - rotX * 1.2;
  return (
    <div style={{ position: "absolute", left: x, top: y, width: 0, height: 0, perspective, opacity,
      filter: `${brightness !== 1 ? `brightness(${brightness})` : ""} ${blur > 0.05 ? `blur(${blur}px)` : ""}`.trim() || undefined }}>
      <div style={{ position: "absolute", left: -PW / 2, top: -PH / 2, width: PW, height: PH, transformStyle: "preserve-3d",
        transform: `translateZ(${z}px) scale(${s}) rotateZ(${rotZ}deg) rotateX(${rotX}deg) rotateY(${rotY}deg)` }}>
        {/* body thickness: stacked titanium slices */}
        {new Array(SLICES).fill(0).map((_, i) => {
          const t = i / (SLICES - 1);
          const band = 1 - Math.abs(t - 0.5) * 2; // brighter at middle of the edge (rounded side)
          const l = Math.round(18 + 34 * edgeLight * (0.55 + 0.45 * band));
          return (
            <div key={i} style={{ position: "absolute", inset: 0, borderRadius: R_OUT,
              transform: `translateZ(${-1 - t * DEPTH}px)`,
              background: `linear-gradient(90deg, rgb(${l + 14},${l + 14},${l + 16}) 0%, rgb(${l},${l},${l + 2}) 8%, rgb(${l - 8},${l - 8},${l - 6}) 50%, rgb(${l},${l},${l + 2}) 92%, rgb(${l + 14},${l + 14},${l + 16}) 100%)`,
              backfaceVisibility: "visible" }} />
          );
        })}
        {/* side buttons */}
        {[{ side: -1, top: 190, h: 34 }, { side: -1, top: 250, h: 62 }, { side: -1, top: 326, h: 62 }, { side: 1, top: 270, h: 98 }].map((b, i) => (
          <div key={i} style={{ position: "absolute", top: b.top, height: b.h, width: DEPTH * 0.5, left: b.side < 0 ? -2.5 : PW - DEPTH * 0.5 + 2.5,
            transformOrigin: b.side < 0 ? "left center" : "right center",
            transform: `translateZ(${-DEPTH * 0.25}px) rotateY(${b.side * 90}deg) ${b.side < 0 ? "" : ""}`,
            borderRadius: 3, background: `rgb(${40 + 40 * edgeLight},${40 + 40 * edgeLight},${42 + 40 * edgeLight})` }} />
        ))}
        {/* front: metal rim */}
        <div style={{ position: "absolute", inset: 0, borderRadius: R_OUT,
          background: "linear-gradient(135deg, #8a8a8e 0%, #3a3a3c 18%, #1c1c1e 45%, #2c2c2e 70%, #77777b 100%)" }} />
        {/* black glass */}
        <div style={{ position: "absolute", inset: 2.6, borderRadius: R_OUT - 2.6, background: "#030303",
          boxShadow: "inset 0 0 0 1px rgba(255,255,255,0.06)" }} />
        {/* screen */}
        <div style={{ position: "absolute", left: BEZEL, top: BEZEL, width: SW, height: SH, borderRadius: R_SCREEN, overflow: "hidden",
          background: "#191919", transform: "translateZ(0.5px)" }}>
          {children}
          <StatusBar />
          {/* Dynamic Island */}
          <div style={{ position: "absolute", top: 11, left: SW / 2 - 62, width: 124, height: 36, borderRadius: 18, background: "#000", zIndex: 60 }} />
          {/* home indicator */}
          <div style={{ position: "absolute", bottom: 8, left: SW / 2 - 70, width: 140, height: 5, borderRadius: 3, background: "rgba(255,255,255,0.85)", zIndex: 60 }} />
          {/* glass reflection */}
          <div style={{ position: "absolute", inset: 0, zIndex: 70, pointerEvents: "none",
            background: `linear-gradient(118deg, rgba(255,255,255,0) ${glare - 22}%, rgba(255,255,255,0.075) ${glare - 4}%, rgba(255,255,255,0.025) ${glare + 8}%, rgba(255,255,255,0) ${glare + 26}%)` }} />
        </div>
      </div>
    </div>
  );
};
