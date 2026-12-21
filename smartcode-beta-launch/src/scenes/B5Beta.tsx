import React from "react";
import { AbsoluteFill, useVideoConfig } from "remotion";
import { useCurrentFrame } from "../lib/time";
import { easeIn, easeInOut, easeOut, easeSoft, lerp, prog } from "../lib/anim";
import { SANS } from "../lib/fonts";
import { useLayout } from "../lib/layout";
import { fibSphere, project } from "../lib/proj";
import { tr, useLang } from "../lib/i18n";
import { SvgDefs } from "../ui/Kit";
import { LogoScene } from "../three/LogoScene";

const NODES = ["AI Providers", "SmartCode Engine", "Agents", "DeepSearch", "Projects", "Memory", "Developer Tools", "Plugins & Skills", "Connectors", "3D Studio",
  "Prompt Intelligence", "Scheduled work", "Dynamic answers", "Worker Server"];
const COLLAPSE = 110;
const BLACK = 292, HIT = 340, BETA = 458;

/** Uppercase announcement line; sized to fit the frame for both languages. */
const Line: React.FC<{ text: string; at: number; until?: number; base: number; weight: number; track: number; y: number; sweep?: number; color?: string }> = ({
  text, at, until, base, weight, track, y, sweep, color = "#fff",
}) => {
  const f = useCurrentFrame();
  const { width } = useVideoConfig();
  const t = tr(useLang(), text);
  const p = prog(f, at, 34, easeOut);
  const o = until === undefined ? 0 : prog(f, until, 18, easeIn);
  if (p <= 0 || o >= 1) return null;
  const size = Math.min(base, (width * 0.88) / (t.length * (0.66 + track)));
  const tracking = lerp(track + 0.22, track, p);
  const grad = sweep === undefined ? undefined
    : `linear-gradient(100deg, ${color} 0%, ${color} ${sweep * 100 - 18}%, #ffffff ${sweep * 100 - 4}%, #dfe7ff ${sweep * 100}%, #ffffff ${sweep * 100 + 4}%, #9a9aa0 ${sweep * 100 + 22}%, #9a9aa0 100%)`;
  return (
    <div data-notr style={{ position: "absolute", left: 0, right: 0, top: y, transform: `translateY(-50%) scale(${lerp(1.06, 1, p) * lerp(1, 0.97, o)})`, textAlign: "center",
      fontFamily: SANS, fontWeight: weight, fontSize: size, letterSpacing: `${tracking}em`, paddingLeft: `${tracking}em`, whiteSpace: "nowrap", lineHeight: 1,
      opacity: p * (1 - o), filter: p < 0.99 || o > 0.01 ? `blur(${(1 - p) * 14 + o * 10}px)` : undefined, color,
      ...(grad ? { backgroundImage: grad, WebkitBackgroundClip: "text", backgroundClip: "text", WebkitTextFillColor: "transparent" } : {}) }}>
      {t}
    </div>
  );
};

// 6 · The Beta Is Here (35–45 s): every element converges into the mark, the screen goes black, then the announcement.
export const B5Beta: React.FC<{ dur: number }> = ({ dur }) => {
  const f = useCurrentFrame();
  const { width, height } = useVideoConfig();
  const portrait = useLayout() === "portrait";

  const logo = { x: width / 2, y: height * (portrait ? 0.44 : 0.47), w: width, h: Math.round(height * (portrait ? 0.5 : 0.8)) };
  const R = portrait ? 400 : 460;
  const pts = fibSphere(NODES.length, R);
  const collapse = prog(f, COLLAPSE, 66, easeInOut);
  const cin = prog(f, 0, 40, easeOut);
  const ry = f * 0.009 + collapse * 1.6, rx = 0.3;
  const P = pts.map((p) => project({ x: p.x * (1 - collapse), y: p.y * (1 - collapse), z: p.z * (1 - collapse) }, ry, rx, 1800, logo.x, logo.y));
  const flash = prog(f, COLLAPSE + 60, 10) * (1 - prog(f, COLLAPSE + 70, 40, easeSoft));
  const logoIn = prog(f, COLLAPSE + 56, 50, easeOut);
  const logoOut = prog(f, BLACK - 16, 16, easeIn);
  const sweep = prog(f, COLLAPSE + 60, 120, easeInOut);

  const hit = prog(f, HIT, 4) * (1 - prog(f, HIT + 4, 50, easeSoft));
  const betaFlash = prog(f, BETA, 5) * (1 - prog(f, BETA + 5, 60, easeSoft));
  const streak = prog(f, BETA, 8) * (1 - prog(f, BETA + 8, 90, easeSoft));
  const betaSweep = prog(f, BETA + 6, 110, easeInOut);
  const ambient = prog(f, BETA, 60) * (0.5 + 0.12 * Math.sin(f * 0.05));
  const big = portrait ? 118 : 150;

  return (
    <AbsoluteFill>
      {f < BLACK && (
        <AbsoluteFill style={{ opacity: 1 - logoOut, transform: `scale(${1 + logoOut * 0.08})` }}>
          {collapse < 1 && (
            <svg width={width} height={height} style={{ position: "absolute", inset: 0, opacity: cin * (1 - prog(f, COLLAPSE + 50, 18)) }}>
              <SvgDefs />
              {P.map((a, i) => P.map((b, j) => (j > i && Math.hypot(pts[i].x - pts[j].x, pts[i].y - pts[j].y, pts[i].z - pts[j].z) < R * 1.05 ? (
                <line key={`${i}-${j}`} x1={a.x} y1={a.y} x2={b.x} y2={b.y} stroke="#fff" strokeWidth={1} opacity={0.12 + 0.2 * ((a.z + b.z) / (2 * R) + 1) / 2} />
              ) : null)))}
              {P.map((a, i) => <circle key={i} cx={a.x} cy={a.y} r={4 * a.s + 1.5} fill="#fff" opacity={0.5 + 0.5 * ((a.z / R + 1) / 2)} />)}
            </svg>
          )}
          {collapse < 0.9 && P.map((a, i) => (
            <div key={i} style={{ position: "absolute", left: a.x, top: a.y - 24 * a.s, transform: `translate(-50%,-100%) scale(${a.s})`, fontFamily: SANS, fontSize: 21, fontWeight: 600,
              color: "#fff", whiteSpace: "nowrap", opacity: cin * (1 - collapse * 1.4) * (0.35 + 0.65 * ((a.z / R + 1) / 2)) }}>{NODES[i]}</div>
          ))}
          {f >= COLLAPSE + 50 && (
            <div style={{ position: "absolute", left: logo.x - logo.w / 2, top: logo.y - logo.h / 2, width: logo.w, height: logo.h, opacity: logoIn }}>
              <LogoScene width={logo.w} height={logo.h} sweep={sweep} env={0.5 * logoIn} camZ={lerp(10, 7.2, prog(f, COLLAPSE + 56, 170, easeSoft))} rotY={lerp(0.6, 0, logoIn)}
                scale={portrait ? 0.62 : 0.66} />
            </div>
          )}
          <AbsoluteFill style={{ background: `radial-gradient(circle ${320 * (1 + flash)}px at ${logo.x}px ${logo.y}px, rgba(255,255,255,${0.55 * flash}), rgba(255,255,255,0) 70%)` }} />
        </AbsoluteFill>
      )}

      {f >= BLACK && <AbsoluteFill style={{ background: "#000" }} />}
      {f >= HIT && (
        <>
          <AbsoluteFill style={{ opacity: ambient, background: `radial-gradient(ellipse ${width * 0.6}px ${height * 0.32}px at 50% ${portrait ? 47 : 50}%, rgba(210,220,255,0.16), rgba(0,0,0,0) 70%)` }} />
          <AbsoluteFill style={{ opacity: hit * 0.5, background: "radial-gradient(circle at 50% 50%, rgba(255,255,255,0.35), rgba(0,0,0,0) 60%)" }} />
          <AbsoluteFill style={{ opacity: betaFlash, background: "radial-gradient(circle at 50% 50%, rgba(255,255,255,0.55), rgba(0,0,0,0) 55%)" }} />
          {/* anamorphic light streak */}
          <div style={{ position: "absolute", left: 0, right: 0, top: portrait ? height * 0.47 : height * 0.48, height: 3, transform: `scaleX(${lerp(0.2, 1.2, streak)})`, opacity: streak,
            background: "linear-gradient(90deg, rgba(160,190,255,0), rgba(200,220,255,0.9) 50%, rgba(160,190,255,0))", boxShadow: "0 0 30px 8px rgba(170,200,255,0.35)" }} />
          <Line text="THE WAIT IS OVER." at={HIT} until={BETA - 26} base={portrait ? 64 : 84} weight={600} track={0.14} y={height * 0.5} />
          <Line text="SMARTCODE BETA" at={BETA} base={big} weight={700} track={0.08} y={height * (portrait ? 0.47 : 0.48)} sweep={betaSweep} color="#f5f5f7" />
          <Line text="NOW OPEN." at={BETA + 46} base={portrait ? 50 : 46} weight={500} track={0.42} y={height * (portrait ? 0.555 : 0.62)} color="#c7c7cc" />
        </>
      )}
    </AbsoluteFill>
  );
};
