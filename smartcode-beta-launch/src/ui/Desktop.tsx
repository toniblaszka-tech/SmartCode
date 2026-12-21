import React from "react";
import { MONO, SANS, SERIF } from "../lib/fonts";
import { prog } from "../lib/anim";
import * as I from "./Icons";

// CONCEPT of a future SmartCode desktop app for Windows. Not an existing product: shown with a permanent
// "Concept preview" badge. Generic window chrome only (no Windows logo or OS branding).
export const DW = 1600, DH = 900;

export const DesktopConcept: React.FC<{ f: number; chatIn: number }> = ({ f, chatIn }) => {
  const side = ["Chats", "Projects", "Agents", "Terminal", "Servers", "Settings"];
  const code = [
    ["<section", " class=\"hero\">"], ["  <h1>", "Fast by default</h1>"], ["  <p>", "Built with SmartCode.</p>"], ["</section>", ""],
    ["", ""], ["<script", " type=\"module\">"], ["  import", " { init } from \"./app.js\";"], ["  init", "();"], ["</script>", ""],
  ];
  const typed = Math.floor(prog(f, 40, 200, (x) => x) * code.length);
  return (
    <div style={{ position: "absolute", inset: 0, width: DW, height: DH, background: "#141414", fontFamily: SANS, color: "#fff", overflow: "hidden" }}>
      {/* title bar */}
      <div style={{ height: 44, display: "flex", alignItems: "center", padding: "0 0 0 18px", background: "#1b1b1b", borderBottom: "1px solid rgba(255,255,255,0.06)" }}>
        <div style={{ width: 22, height: 22, borderRadius: 6, background: "#000", boxShadow: "0 0 0 1px rgba(255,255,255,0.18)", display: "flex", alignItems: "center", justifyContent: "center" }}>
          <I.IconCode size={14} color="#fff" stroke={2.4} />
        </div>
        <div style={{ marginLeft: 12, fontSize: 15, fontWeight: 600, color: "#d8d8d8" }}>SmartCode</div>
        <div style={{ flex: 1 }} />
        <div style={{ display: "flex", height: 44 }}>
          {["min", "max", "close"].map((k) => (
            <div key={k} style={{ width: 54, display: "flex", alignItems: "center", justifyContent: "center" }}>
              <svg width="12" height="12" viewBox="0 0 12 12" stroke="#bbb" strokeWidth="1.2" fill="none">
                {k === "min" ? <path d="M1 6h10" /> : k === "max" ? <rect x="1.5" y="1.5" width="9" height="9" /> : <path d="M1.5 1.5l9 9M10.5 1.5l-9 9" />}
              </svg>
            </div>
          ))}
        </div>
      </div>
      <div style={{ position: "absolute", top: 44, bottom: 0, left: 0, right: 0, display: "flex" }}>
        {/* sidebar */}
        <div style={{ width: 220, background: "#171717", borderRight: "1px solid rgba(255,255,255,0.06)", padding: "18px 12px", boxSizing: "border-box" }}>
          {side.map((s, i) => (
            <div key={s} style={{ padding: "10px 14px", borderRadius: 10, fontSize: 17, color: i === 1 ? "#fff" : "#a0a0a0", background: i === 1 ? "#2a2a2a" : "transparent", marginBottom: 4 }}>{s}</div>
          ))}
          <div style={{ marginTop: 26, fontSize: 12, color: "#6e6e73", letterSpacing: 1.2, fontWeight: 600, padding: "0 14px" }}>PROJECT FILES</div>
          {["index.html", "app.js", "styles.css", "tests/"].map((n, i) => (
            <div key={n} style={{ padding: "7px 14px", fontFamily: MONO, fontSize: 14, color: i === 0 ? "#fff" : "#8e8e93" }}>{n}</div>
          ))}
        </div>
        {/* editor + terminal */}
        <div style={{ flex: 1, display: "flex", flexDirection: "column" }}>
          <div style={{ height: 42, display: "flex", alignItems: "flex-end", gap: 2, padding: "0 12px", borderBottom: "1px solid rgba(255,255,255,0.06)" }}>
            {["index.html", "app.js"].map((t, i) => (
              <div key={t} style={{ padding: "8px 16px", fontFamily: MONO, fontSize: 13.5, color: i === 0 ? "#fff" : "#8e8e93", background: i === 0 ? "#1d1d1d" : "transparent", borderRadius: "8px 8px 0 0" }}>{t}</div>
            ))}
          </div>
          <div style={{ flex: 1, padding: "18px 0", fontFamily: MONO, fontSize: 17, lineHeight: 1.75 }}>
            {code.slice(0, typed).map(([a, b], i) => (
              <div key={i} style={{ display: "flex" }}>
                <span style={{ width: 54, textAlign: "right", paddingRight: 18, color: "#4a4a4e" }}>{i + 1}</span>
                <span style={{ color: "#8ab4ff" }}>{a}</span><span style={{ color: "#e3e3e3", whiteSpace: "pre" }}>{b}</span>
              </div>
            ))}
          </div>
          <div style={{ height: 190, borderTop: "1px solid rgba(255,255,255,0.08)", background: "#101010", padding: "12px 20px", boxSizing: "border-box", fontFamily: MONO, fontSize: 15, color: "#c7c7cc" }}>
            <div style={{ fontSize: 12, color: "#6e6e73", letterSpacing: 1.2, fontWeight: 600, fontFamily: SANS, marginBottom: 8 }}>TERMINAL</div>
            {["$ npm test", "  ✓ renders hero section", "  ✓ loads app module", f > 200 ? "  2 passing" : ""].map((l, i) => (
              <div key={i} style={{ opacity: prog(f, 120 + i * 22, 14), color: l.includes("✓") || l.includes("passing") ? "#8fdcaa" : "#c7c7cc" }}>{l}</div>
            ))}
          </div>
        </div>
        {/* right: chat + agents */}
        <div style={{ width: 420, borderLeft: "1px solid rgba(255,255,255,0.06)", background: "#171717", padding: 20, boxSizing: "border-box", display: "flex", flexDirection: "column", gap: 14 }}>
          <div style={{ display: "flex", alignItems: "center", gap: 10, padding: "10px 14px", borderRadius: 12, background: "#232323", fontSize: 15 }}>
            <span style={{ color: "#8e8e93" }}>Model</span><span style={{ flex: 1 }} /><span style={{ fontWeight: 600 }}>Auto · Smart Engine</span>
          </div>
          <div style={{ fontFamily: SERIF, fontSize: 22, fontWeight: 600, marginTop: 4 }}>Website project</div>
          <div style={{ opacity: chatIn, transform: `translateY(${(1 - chatIn) * 16}px)`, display: "flex", flexDirection: "column", gap: 12 }}>
            <div style={{ alignSelf: "flex-end", maxWidth: 320, background: "#2a2a2a", borderRadius: 16, padding: "10px 14px", fontSize: 15.5, lineHeight: 1.4 }}>
              Build a modern website, research the requirements and test the result.
            </div>
            <div style={{ fontSize: 15.5, lineHeight: 1.5, color: "#e3e3e3" }}>The team planned 7 tasks. Coding and testing are in progress.</div>
          </div>
          <div style={{ marginTop: "auto", fontSize: 12, color: "#6e6e73", letterSpacing: 1.2, fontWeight: 600 }}>AGENTS</div>
          {["Planning", "Coding", "Testing", "Review"].map((a, i) => (
            <div key={a} style={{ display: "flex", alignItems: "center", gap: 10, fontSize: 15 }}>
              <span style={{ width: 7, height: 7, borderRadius: 4, background: i < 1 ? "#8fdcaa" : "#fff", opacity: i < 1 ? 1 : 0.4 + 0.6 * (0.5 + 0.5 * Math.sin(f * 0.2 + i)) }} />
              {a}<span style={{ flex: 1 }} /><span style={{ color: "#8e8e93", fontSize: 13 }}>{i < 1 ? "Done" : "Working"}</span>
            </div>
          ))}
        </div>
      </div>
      <div style={{ position: "absolute", inset: 0, background: `linear-gradient(115deg, rgba(255,255,255,0) 30%, rgba(255,255,255,0.05) 46%, rgba(255,255,255,0) 60%)`, pointerEvents: "none" }} />
    </div>
  );
};

/** Ultra-thin monitor (CSS 3D) with stand. `width` is the rendered screen width in composition px. */
export const Monitor: React.FC<{ x: number; y: number; width: number; rotY?: number; rotX?: number; opacity?: number; children: React.ReactNode }> = ({
  x, y, width, rotY = 0, rotX = 0, opacity = 1, children,
}) => {
  const s = width / (DW + 24);
  const W = DW + 24, H = DH + 24;
  return (
    <div style={{ position: "absolute", left: x, top: y, width: 0, height: 0, perspective: 3000, opacity }}>
      <div style={{ position: "absolute", left: -W / 2, top: -H / 2, width: W, height: H, transformStyle: "preserve-3d", transform: `scale(${s}) rotateX(${rotX}deg) rotateY(${rotY}deg)` }}>
        {/* stand */}
        <div style={{ position: "absolute", left: W / 2 - 60, top: H - 10, width: 120, height: 230, background: "linear-gradient(90deg,#2a2a2c,#4a4a4e 50%,#2a2a2c)", transform: "translateZ(-40px)", borderRadius: 6 }} />
        <div style={{ position: "absolute", left: W / 2 - 260, top: H + 205, width: 520, height: 40, background: "linear-gradient(180deg,#5a5a5e,#232325)", borderRadius: 14,
          transform: "translateZ(-40px) rotateX(70deg)", transformOrigin: "center top" }} />
        {/* back slab */}
        {[1, 2, 3, 4, 5, 6].map((i) => <div key={i} style={{ position: "absolute", inset: 0, borderRadius: 18, transform: `translateZ(${-i * 2}px)`, background: `rgb(${40 - i * 3},${40 - i * 3},${42 - i * 3})` }} />)}
        <div style={{ position: "absolute", inset: 0, borderRadius: 18, background: "linear-gradient(135deg,#6a6a6e,#1c1c1e 30%,#2a2a2c 70%,#5a5a5e)" }} />
        <div style={{ position: "absolute", inset: 2, borderRadius: 16, background: "#050505" }} />
        <div style={{ position: "absolute", left: 12, top: 12, width: DW, height: DH, borderRadius: 8, overflow: "hidden", transform: "translateZ(0.5px)" }}>{children}</div>
      </div>
    </div>
  );
};
