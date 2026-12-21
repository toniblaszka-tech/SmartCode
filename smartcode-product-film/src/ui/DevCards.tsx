import React from "react";
import { MONO, SANS } from "../lib/fonts";
import { easeOut, prog } from "../lib/anim";
import { DEV_TOOLS } from "./Screens";

// Floating cards showing what the built-in developer tools do (all run offline on the device).
const K = "#d7d7db"; // keys / plain
const S = "#a8d5b5"; // strings (muted green)
const N = "#e9c28f"; // numbers (muted amber)
const P = "#8c8c92"; // punctuation

export const CardShell: React.FC<{ tool: number; children: React.ReactNode; w: number }> = ({ tool, children, w }) => (
  <div style={{ width: w, borderRadius: 22, background: "rgba(32,32,34,0.92)", fontFamily: SANS, color: "#fff",
    boxShadow: "0 0 0 1px rgba(255,255,255,0.08), inset 0 1px 0 rgba(255,255,255,0.06), 0 30px 80px rgba(0,0,0,0.6)", overflow: "hidden" }}>
    <div style={{ display: "flex", alignItems: "center", gap: 12, padding: "16px 20px", borderBottom: "1px solid rgba(255,255,255,0.06)" }}>
      <div style={{ width: 34, height: 34, borderRadius: 9, background: "#2f2f31", display: "flex", alignItems: "center", justifyContent: "center" }}>
        {DEV_TOOLS[tool][1]("#e6e6e6")}
      </div>
      <div style={{ fontSize: 20, fontWeight: 600, letterSpacing: -0.3 }}>{DEV_TOOLS[tool][0]}</div>
    </div>
    <div style={{ padding: "16px 20px 20px", fontFamily: MONO, fontSize: 16.5, lineHeight: 1.55 }}>{children}</div>
  </div>
);

const line = (t: number, i: number, content: React.ReactNode, key: string) => {
  const p = prog(t, i * 4, 16, easeOut);
  return <div key={key} style={{ opacity: p, transform: `translateX(${(1 - p) * 10}px)`, whiteSpace: "pre" }}>{content}</div>;
};

export const JsonCard: React.FC<{ t: number; w: number }> = ({ t, w }) => {
  const minified = '{"app":"SmartCode","version":2,"agents":8,"offline":true}';
  const fmt = prog(t, 30, 1);
  return (
    <CardShell tool={0} w={w}>
      {fmt < 1 ? (
        <div style={{ color: P, wordBreak: "break-all", whiteSpace: "normal", fontSize: 15 }}>{minified.slice(0, Math.floor(t * 2.2))}</div>
      ) : (
        <>
          {line(t - 30, 0, <span style={{ color: P }}>{"{"}</span>, "a")}
          {line(t - 30, 1, <>  <span style={{ color: K }}>"app"</span><span style={{ color: P }}>: </span><span style={{ color: S }}>"SmartCode"</span><span style={{ color: P }}>,</span></>, "b")}
          {line(t - 30, 2, <>  <span style={{ color: K }}>"version"</span><span style={{ color: P }}>: </span><span style={{ color: N }}>2</span><span style={{ color: P }}>,</span></>, "c")}
          {line(t - 30, 3, <>  <span style={{ color: K }}>"agents"</span><span style={{ color: P }}>: </span><span style={{ color: N }}>8</span><span style={{ color: P }}>,</span></>, "d")}
          {line(t - 30, 4, <>  <span style={{ color: K }}>"offline"</span><span style={{ color: P }}>: </span><span style={{ color: N }}>true</span></>, "e")}
          {line(t - 30, 5, <span style={{ color: P }}>{"}"}</span>, "f")}
        </>
      )}
    </CardShell>
  );
};

export const JwtCard: React.FC<{ t: number; w: number }> = ({ t, w }) => {
  const dec = prog(t, 26, 20, easeOut);
  return (
    <CardShell tool={3} w={w}>
      <div style={{ fontSize: 14.5, wordBreak: "break-all", whiteSpace: "normal", lineHeight: 1.45, opacity: 1 - dec * 0.55 }}>
        <span style={{ color: "#e9a0a0" }}>eyJhbGciOiJIUzI1NiJ9</span><span style={{ color: P }}>.</span>
        <span style={{ color: "#b9a6e8" }}>eyJzdWIiOiJkZW1vIn0</span><span style={{ color: P }}>.</span>
        <span style={{ color: "#9cc8e8" }}>c2lnbmF0dXJl</span>
      </div>
      <div style={{ height: 1, background: "rgba(255,255,255,0.07)", margin: "12px 0" }} />
      {line(t - 30, 0, <><span style={{ color: P }}>header  </span><span style={{ color: K }}>alg</span><span style={{ color: P }}>: </span><span style={{ color: S }}>"HS256"</span></>, "h")}
      {line(t - 30, 1, <><span style={{ color: P }}>payload </span><span style={{ color: K }}>sub</span><span style={{ color: P }}>: </span><span style={{ color: S }}>"demo"</span></>, "p")}
    </CardShell>
  );
};

export const RegexCard: React.FC<{ t: number; w: number }> = ({ t, w }) => {
  const text = "Release 2026-12-20 · Patch 2027-01-15";
  const matches = [[8, 18], [27, 37]];
  const sweep = prog(t, 18, 40, easeOut) * text.length;
  return (
    <CardShell tool={7} w={w}>
      <div style={{ color: "#e9c28f" }}>/\d{"{4}"}-\d{"{2}"}-\d{"{2}"}/g</div>
      <div style={{ marginTop: 10, color: K, fontSize: 16 }}>
        {text.split("").map((ch, i) => {
          const m = matches.find(([a, b]) => i >= a && i < b);
          const on = m && i < sweep;
          return <span key={i} style={{ background: on ? "rgba(255,255,255,0.16)" : "transparent", color: on ? "#fff" : K,
            borderRadius: 3, boxShadow: on ? "inset 0 -2px 0 rgba(255,255,255,0.6)" : undefined }}>{ch}</span>;
        })}
      </div>
      <div style={{ marginTop: 10, fontFamily: SANS, fontSize: 15, color: "#9c9c9c", opacity: prog(t, 56, 12) }}>2 matches</div>
    </CardShell>
  );
};

export const DiffCard: React.FC<{ t: number; w: number }> = ({ t, w }) => {
  const rows: [string, string][] = [
    [" ", "const retries = 3"],
    ["-", "const timeout = 30"],
    ["+", "const timeout = 60"],
    [" ", "export { retries }"],
  ];
  return (
    <CardShell tool={8} w={w}>
      {rows.map(([s, txt], i) => {
        const p = prog(t, 8 + i * 6, 16, easeOut);
        const bg = s === "-" ? "rgba(233,110,110,0.14)" : s === "+" ? "rgba(127,211,155,0.14)" : "transparent";
        const col = s === "-" ? "#f0a3a3" : s === "+" ? "#a8dcb8" : "#b8b8bc";
        return (
          <div key={i} style={{ display: "flex", gap: 12, background: bg, borderRadius: 6, padding: "0 8px", margin: "0 -8px",
            opacity: p, transform: `translateY(${(1 - p) * 8}px)`, whiteSpace: "pre" }}>
            <span style={{ color: col, width: 10 }}>{s}</span><span style={{ color: col }}>{txt}</span>
          </div>
        );
      })}
    </CardShell>
  );
};
