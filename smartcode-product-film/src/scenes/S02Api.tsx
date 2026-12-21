import React from "react";
import { AbsoluteFill, useVideoConfig } from "remotion";
import { useCurrentFrame } from "../lib/time";
import { easeIn, easeInOut, easeOut, easeSoft, lerp, prog } from "../lib/anim";
import { SANS } from "../lib/fonts";
import { useLayout } from "../lib/layout";
import { project } from "../lib/proj";
import { Captions, Packet, SvgDefs, Tag } from "../ui/Kit";
import { Phone } from "../ui/Phone";
import { GlyphTile, PROVIDERS, ProviderDetailScreen, ProvidersScreen, type DetailState } from "../ui/Screens2";
import { Tap } from "../ui/Tap";
import * as I from "../ui/Icons";

const STEPS = ["Choose provider", "Add API key", "Verify", "Fetch models", "Select"];
const STEP_AT = [290, 370, 450, 565, 640];

// Scene 2 (12 s): the provider network in 3D, then the real five-step connection flow in the app.
export const S02Api: React.FC<{ dur: number }> = ({ dur }) => {
  const f = useCurrentFrame();
  const { width, height } = useVideoConfig();
  const portrait = useLayout() === "portrait";

  // ── Part A: 3D provider network ──
  const netIn = prog(f, 6, 70, easeOut);
  const netOut = prog(f, 200, 40, easeIn);
  const cx = width / 2, cy = portrait ? height * 0.56 : height * 0.6;
  const R = portrait ? 390 : 640;
  const rotY = -0.9 + f * 0.0045;
  const rotX = portrait ? 0.3 : 0.26;
  const cam = 1700;
  const nodes = PROVIDERS.map((p, i) => {
    const a = (i / PROVIDERS.length) * Math.PI * 2;
    const yy = (i % 2 ? -1 : 1) * (portrait ? 150 : 95);
    return { p, ...project({ x: Math.cos(a) * R, y: yy, z: Math.sin(a) * R }, rotY, rotX, cam, cx, cy) };
  });
  const order = nodes.map((n, i) => ({ n, i })).sort((a, b) => a.n.z - b.n.z);

  // ── Part B: phone flow ──
  const phIn = prog(f, 246, 56, easeOut);
  const push = prog(f, 338, 32, easeInOut);
  const st: DetailState = {
    keyChars: Math.floor(lerp(0, 28, prog(f, 380, 44, (x) => x))),
    keySaved: f >= 440 ? 1 : 0,
    urlChars: Math.floor(lerp(0, 30, prog(f, 456, 34, (x) => x))),
    check: f < 498 ? "idle" : f < 540 ? "checking" : "saved",
    connected: f >= 546 ? 1 : 0,
    models: prog(f, 584, 46, easeSoft),
    selected: f >= 652 ? 0 : -1,
    paid: 0,
    scroll: lerp(0, 270, prog(f, 552, 36, easeInOut)),
    press: f >= 432 && f < 444 ? "save" : f >= 492 && f < 504 ? "check" : f >= 574 && f < 586 ? "update" : undefined,
    t: f,
  };
  const active = STEP_AT.reduce((acc, a, i) => (f >= a ? i : acc), -1);

  const pw = portrait ? 470 : 392;
  const px = portrait ? width / 2 : width * 0.69;
  const py = portrait ? height * 0.545 : height * 0.535;
  const out = prog(f, dur - 24, 22, easeIn);

  return (
    <AbsoluteFill>
      {netOut < 1 && (
        <AbsoluteFill style={{ opacity: netIn * (1 - netOut), transform: `scale(${lerp(0.92, 1, netIn) * lerp(1, 0.7, netOut)})`, filter: netOut > 0.02 ? `blur(${netOut * 12}px)` : undefined }}>
          <svg width={width} height={height} style={{ position: "absolute", inset: 0 }}>
            <SvgDefs />
            {nodes.map((n, i) => (
              <line key={i} x1={cx} y1={cy} x2={n.x} y2={n.y} stroke="rgba(255,255,255,0.16)" strokeWidth={1.2} strokeDasharray="3 6"
                strokeDashoffset={-f * 0.8} opacity={prog(f, 20 + i * 6, 30)} />
            ))}
            {nodes.map((n, i) => {
              const per = 70, ph = (f + i * 23) % per;
              return f > 40 ? <Packet key={i} from={{ x: cx, y: cy }} to={{ x: n.x, y: n.y }} t={ph / per} bend={0} size={3.2} trail={6} /> : null;
            })}
          </svg>
          {/* hub */}
          <div style={{ position: "absolute", left: cx - 62, top: cy - 62, width: 124, height: 124, borderRadius: 30,
            background: "linear-gradient(160deg,#2c2c2e,#0a0a0a)", boxShadow: "0 0 0 1px rgba(255,255,255,0.14), 0 0 90px rgba(255,255,255,0.14), 0 30px 60px rgba(0,0,0,0.6)",
            display: "flex", alignItems: "center", justifyContent: "center" }}>
            <I.IconCode size={64} color="#fff" stroke={2.3} />
          </div>
          {order.map(({ n, i }) => {
            const s = n.s * (portrait ? 1.02 : 1.08);
            const depth = Math.max(0.35, Math.min(1, 0.55 + n.z / (R * 1.8)));
            return (
              <div key={i} style={{ position: "absolute", left: n.x, top: n.y, transform: `translate(-50%,-50%) scale(${s})`, opacity: prog(f, 14 + i * 6, 34) * depth,
                filter: depth < 0.6 ? `blur(${(0.6 - depth) * 5}px)` : undefined,
                display: "flex", alignItems: "center", gap: 12, padding: "10px 18px 10px 10px", borderRadius: 18, whiteSpace: "nowrap",
                background: "linear-gradient(160deg, rgba(50,50,54,0.95), rgba(26,26,28,0.95))", boxShadow: "0 0 0 1px rgba(255,255,255,0.1), 0 16px 40px rgba(0,0,0,0.5)",
                fontFamily: SANS, color: "#fff", fontSize: 22, fontWeight: 600, letterSpacing: -0.3 }}>
                <GlyphTile p={n.p} size={40} radius={11} />
                {n.p.name}
              </div>
            );
          })}
        </AbsoluteFill>
      )}

      {f >= 242 && (
        <AbsoluteFill style={{ opacity: phIn * (1 - out) }}>
          <AbsoluteFill style={{ background: `radial-gradient(ellipse ${pw * 1.4}px ${pw * 2}px at ${(px / width) * 100}% ${(py / height) * 100}%, rgba(255,255,255,0.07), rgba(0,0,0,0) 70%)` }} />
          <Phone width={pw} x={px} y={py + (1 - phIn) * 120} rotY={lerp(portrait ? 0 : -14, portrait ? 0 : -6, prog(f, 236, 460, easeSoft))} rotX={2}>
            <div style={{ position: "absolute", inset: 0, transform: `translateX(${-push * 393 * 0.3}px)`, filter: push > 0 ? `brightness(${1 - push * 0.4})` : undefined }}>
              <ProvidersScreen hl={f >= 304 && f < 352 ? "Mistral" : undefined} />
            </div>
            {push > 0 && (
              <div style={{ position: "absolute", inset: 0, transform: `translateX(${(1 - push) * 393}px)`, boxShadow: "-10px 0 30px rgba(0,0,0,0.5)" }}>
                <ProviderDetailScreen s={st} />
              </div>
            )}
            <Tap f={f} at={316} x={200} y={367} />
            <Tap f={f} at={436} x={120} y={334} />
            <Tap f={f} at={496} x={160} y={488} />
            <Tap f={f} at={578} x={150} y={620 - 270} />
            <Tap f={f} at={652} x={180} y={666 - 270} />
          </Phone>
          {/* step rail */}
          {portrait ? (
            <div style={{ position: "absolute", left: 60, right: 60, top: height * 0.885, display: "flex", justifyContent: "space-between" }}>
              {STEPS.map((s, i) => <Step key={s} i={i} label={s} active={active} f={f} compact />)}
            </div>
          ) : (
            <div style={{ position: "absolute", left: width * 0.085, top: height * 0.44, display: "flex", flexDirection: "column", gap: 22 }}>
              {STEPS.map((s, i) => <Step key={s} i={i} label={s} active={active} f={f} />)}
              <div style={{ marginTop: 14, opacity: prog(f, 470, 30) }}>
                <Tag>Custom endpoint · example.com</Tag> <Tag style={{ marginLeft: 8 }}>Keys masked</Tag>
              </div>
            </div>
          )}
        </AbsoluteFill>
      )}

      <Captions beats={[{ lines: ["Your providers.", "Your models."], start: 30, end: 222 }]}
        land={{ x: width / 2, y: height * 0.12, size: 66 }} port={{ x: width / 2, y: height * 0.13, size: 74 }} />
      <Captions beats={[{ lines: ["Connected", "through APIs."], start: 272, end: 470 }, { lines: ["One unified", "experience."], start: 492, end: dur - 18 }]}
        land={{ x: width * 0.085, y: height * 0.27, align: "left", size: 76 }} port={{ x: width / 2, y: height * 0.1, size: 74 }} />
    </AbsoluteFill>
  );
};

const Step: React.FC<{ i: number; label: string; active: number; f: number; compact?: boolean }> = ({ i, label, active, f, compact }) => {
  const on = i <= active;
  const cur = i === active;
  const pulse = cur ? 0.5 + 0.5 * Math.sin(f * 0.15) : 0;
  const dot = (
    <div style={{ width: compact ? 40 : 34, height: compact ? 40 : 34, borderRadius: 40, flexShrink: 0, display: "flex", alignItems: "center", justifyContent: "center",
      background: on ? "#fff" : "rgba(255,255,255,0.06)", color: on ? "#000" : "#8e8e93", fontFamily: SANS, fontWeight: 700, fontSize: compact ? 18 : 16,
      boxShadow: cur ? `0 0 0 ${4 + pulse * 4}px rgba(255,255,255,${0.12 + pulse * 0.08})` : "0 0 0 1px rgba(255,255,255,0.14)" }}>
      {on && !cur ? <I.IconCheck size={compact ? 20 : 18} color="#000" stroke={2.6} /> : i + 1}
    </div>
  );
  if (compact) {
    return (
      <div style={{ display: "flex", flexDirection: "column", alignItems: "center", gap: 12, width: 150 }}>
        {dot}
        <div style={{ fontFamily: SANS, fontSize: 21, fontWeight: 600, color: on ? "#fff" : "#6e6e73", textAlign: "center", lineHeight: 1.2 }}>{label}</div>
      </div>
    );
  }
  return (
    <div style={{ display: "flex", alignItems: "center", gap: 18 }}>
      {dot}
      <div style={{ fontFamily: SANS, fontSize: 28, fontWeight: 600, letterSpacing: -0.4, color: on ? "#fff" : "#5e5e63" }}>{label}</div>
    </div>
  );
};
