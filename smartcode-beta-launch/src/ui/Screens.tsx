import React from "react";
import { C } from "../lib/theme";
import { SANS, SERIF } from "../lib/fonts";
import { SH, SW } from "./Phone";
import * as I from "./Icons";
import { useTr } from "../lib/i18n";

// Faithful recreations of the SmartCode iOS screens (dark mode), measured from the app screenshots
// (920 px wide → 393 pt). Personal data (name, e-mail, chat history, project names) is replaced by neutral demo content.

const glass: React.CSSProperties = {
  background: "linear-gradient(180deg, #3a3a3a 0%, #2a2a2a 100%)",
  boxShadow: "inset 0 1px 0 rgba(255,255,255,0.14), inset 0 -1px 0 rgba(0,0,0,0.3), 0 4px 14px rgba(0,0,0,0.45)",
};

export const Screen: React.FC<{ children: React.ReactNode; style?: React.CSSProperties }> = ({ children, style }) => (
  <div style={{ position: "absolute", inset: 0, width: SW, height: SH, background: C.bg, color: C.text, fontFamily: SANS,
    overflow: "hidden", WebkitFontSmoothing: "antialiased", ...style }}>
    {children}
  </div>
);

export const GlassCircle: React.FC<{ x: number; y: number; size?: number; children: React.ReactNode; white?: boolean }> = ({ x, y, size = 43, children, white }) => (
  <div style={{ position: "absolute", left: x - size / 2, top: y - size / 2, width: size, height: size, borderRadius: size,
    display: "flex", alignItems: "center", justifyContent: "center", ...(white ? { background: "#fff" } : glass) }}>
    {children}
  </div>
);

export type Tab = "chat" | "projects" | "agents" | "tools" | "settings";
const TAB_X = [50, 123.5, 196.5, 270, 343];
export const TabBar: React.FC<{ active: Tab }> = ({ active }) => {
  const tabs: Tab[] = ["chat", "projects", "agents", "tools", "settings"];
  return (
    <div style={{ position: "absolute", left: 0, top: 772, width: SW, height: 60, zIndex: 20,
      background: "linear-gradient(180deg, rgba(25,25,25,0) 0%, #191919 30%)" }}>
      {tabs.map((t, i) => {
        const on = t === active;
        const col = on ? "#fff" : "#a4a4a4";
        const icon = t === "chat" ? <I.IconChats size={27} color={col} filled={on} stroke={1.6} />
          : t === "projects" ? <I.IconFolder size={26} color={col} filled={on} stroke={1.6} />
          : t === "agents" ? <I.IconPeople size={26} color={col} filled={on} stroke={1.6} />
          : t === "tools" ? <I.IconCode size={26} color={col} stroke={1.8} />
          : <I.IconGear size={26} color={col} stroke={1.6} />;
        return (
          <div key={t} style={{ position: "absolute", left: TAB_X[i] - 32, top: 7, width: 64, height: 40, borderRadius: 20,
            background: on ? "#2c2c2c" : "transparent", display: "flex", alignItems: "center", justifyContent: "center" }}>
            {icon}
          </div>
        );
      })}
    </div>
  );
};

export const LargeTitle: React.FC<{ children: React.ReactNode; top?: number }> = ({ children, top = 118 }) => (
  <div style={{ position: "absolute", left: 16, top, fontFamily: SERIF, fontWeight: 600, fontSize: 34, letterSpacing: -0.6, color: "#fff" }}>{children}</div>
);

export const MenuButton: React.FC = () => (
  <GlassCircle x={37} y={82}><I.IconMenu size={22} color="#9a9a9a" stroke={2} /></GlassCircle>
);

// ───────────────────────────────── Chat ─────────────────────────────────

export type ChatMsg = { role: "user" | "assistant"; text: string; chars?: number; opacity?: number; y?: number };

export const Composer: React.FC<{ text?: string; caret?: boolean; sendReady?: boolean }> = ({ text = "", caret, sendReady }) => (
  <div style={{ position: "absolute", left: 12, top: 722, width: 369, height: 44, borderRadius: 22, zIndex: 22,
    background: "linear-gradient(180deg, #2e2e2e, #262626)", boxShadow: "inset 0 1px 0 rgba(255,255,255,0.1), 0 0 0 0.6px rgba(255,255,255,0.12)" }}>
    <GlassCircle x={22} y={22} size={34}><I.IconPlus size={20} color="#e8e8e8" stroke={1.8} /></GlassCircle>
    <div style={{ position: "absolute", left: 30, top: 6, width: 7, height: 7, borderRadius: 4, background: "#D97757" }} />
    <div style={{ position: "absolute", left: 48, top: 0, height: 44, right: 96, display: "flex", alignItems: "center",
      fontSize: 16.5, color: text ? "#fff" : C.placeholder, whiteSpace: "nowrap", overflow: "hidden" }}>
      <span style={{ overflow: "hidden", textOverflow: "clip", direction: "rtl", textAlign: "left" }}>
        <bdi>{text || "Ask SmartCode"}</bdi>
      </span>
      {caret && <span style={{ display: "inline-block", width: 2, height: 20, background: "#D97757", marginLeft: 1, borderRadius: 1 }} />}
    </div>
    <GlassCircle x={302} y={22} size={34}><I.IconMic size={19} color="#e8e8e8" stroke={1.7} /></GlassCircle>
    <GlassCircle x={346} y={22} size={38} white>
      {sendReady ? <I.IconArrowUp size={20} color="#111" stroke={2.4} /> : <I.IconWave size={20} color="#111" stroke={2} />}
    </GlassCircle>
  </div>
);

export const ChatTop: React.FC<{ title?: string }> = ({ title = "SmartCode" }) => (
  <>
    <MenuButton />
    <div style={{ position: "absolute", left: 0, width: SW, top: 70, display: "flex", justifyContent: "center", alignItems: "center", gap: 5,
      fontSize: 16.5, fontWeight: 600 }}>
      {title}<I.IconChevronDown size={17} color="#bbb" stroke={2.2} />
    </div>
    <div style={{ position: "absolute", left: 277, top: 61, width: 100, height: 43, borderRadius: 22, ...glass,
      display: "flex", alignItems: "center", justifyContent: "space-around", padding: "0 8px" }}>
      <I.IconCopy size={22} color="#e8e8e8" stroke={1.7} />
      <I.IconMore size={20} color="#e8e8e8" />
    </div>
  </>
);

export const TypingDots: React.FC<{ t: number }> = ({ t }) => (
  <div style={{ display: "flex", gap: 6 }}>
    {[0, 1, 2].map((i) => (
      <div key={i} style={{ width: 8, height: 8, borderRadius: 4, background: "#bdbdbd",
        opacity: 0.3 + 0.7 * (0.5 + 0.5 * Math.sin(t * 0.18 - i * 0.9)) }} />
    ))}
  </div>
);

export const ChatScreen: React.FC<{
  composer?: string; caret?: boolean; messages?: ChatMsg[]; emptyOpacity?: number; typing?: number | null; title?: string;
  sheet?: React.ReactNode;
}> = ({ composer = "", caret, messages = [], emptyOpacity = 1, typing = null, title, sheet }) => {
  const t = useTr();
  return (
  <Screen>
    <ChatTop title={title} />
    <div style={{ position: "absolute", left: 0, width: SW, top: 362, textAlign: "center", fontFamily: SERIF, fontWeight: 500, fontSize: 29,
      letterSpacing: -0.4, opacity: emptyOpacity }}>
      What can I help with?
    </div>
    <div style={{ position: "absolute", left: 0, top: 122, width: SW, padding: "0 18px", boxSizing: "border-box" }}>
      {messages.map((m, i) => {
        // Typed messages: translate first, then type the same fraction of the (possibly longer) translation.
        const full = t(m.text);
        const txt = m.chars === undefined ? full : full.slice(0, Math.floor((m.chars * full.length) / Math.max(1, m.text.length)));
        return m.role === "user" ? (
          <div key={i} style={{ display: "flex", justifyContent: "flex-end", marginBottom: 22, opacity: m.opacity ?? 1,
            transform: `translateY(${m.y ?? 0}px)` }}>
            <div style={{ maxWidth: 290, background: C.surface, borderRadius: 20, padding: "10px 15px", fontSize: 16.5, lineHeight: 1.38 }}>{txt}</div>
          </div>
        ) : (
          <div key={i} style={{ fontSize: 16.5, lineHeight: 1.5, color: "#ececec", opacity: m.opacity ?? 1, whiteSpace: "pre-wrap",
            transform: `translateY(${m.y ?? 0}px)` }}>{txt}</div>
        );
      })}
      {typing !== null && <div style={{ marginTop: 4 }}><TypingDots t={typing} /></div>}
    </div>
    <Composer text={composer} caret={caret} sendReady={composer.length > 0} />
    <TabBar active="chat" />
    {sheet}
  </Screen>
  );
};

// Provider glyphs: the app uses neutral SF Symbols, no third-party logos (Core/Models.swift).
export const ProviderGlyph: React.FC<{ kind: string }> = ({ kind }) => {
  const c = "#fff";
  if (kind === "openai") return (<svg width="16" height="16" viewBox="0 0 16 16">{[0, 60, 120, 180, 240, 300].map((a) => (
    <circle key={a} cx={8 + 4.6 * Math.cos((a * Math.PI) / 180)} cy={8 + 4.6 * Math.sin((a * Math.PI) / 180)} r="1.9" fill={c} />))}<circle cx="8" cy="8" r="1.9" fill={c} /></svg>);
  if (kind === "anthropic") return (<svg width="16" height="16" viewBox="0 0 16 16" stroke={c} strokeWidth="2" strokeLinecap="round">
    <path d="M8 2v12M2.8 5l10.4 6M2.8 11l10.4-6" /></svg>);
  if (kind === "gemini") return (<svg width="16" height="16" viewBox="0 0 16 16"><path d="M8 1c.6 3.6 3.4 6.4 7 7-3.6.6-6.4 3.4-7 7-.6-3.6-3.4-6.4-7-7 3.6-.6 6.4-3.4 7-7z" fill={c} /></svg>);
  return (<svg width="16" height="16" viewBox="0 0 16 16" stroke={c} strokeWidth="1.8" fill="none" strokeLinecap="round">
    <path d="M2 5.5h8a2 2 0 1 0-2-2M2 8.5h11a2 2 0 1 1-2 2M2 11.5h5" /></svg>);
};

export const ModelSheet: React.FC<{ progress: number; selected?: number; pressed?: number }> = ({ progress, selected = 0, pressed = -1 }) => {
  const top = 110 + (1 - progress) * 760;
  const modes = [
    ["Auto", "Smart Engine picks the best available model."],
    ["Agent", "One specialised agent works on the task."],
    ["Multi-Agent", "A team of agents plans, builds and reviews."],
    ["Deep Research", "Searches the web in depth and answers with sources."],
  ];
  const providers: [string, string, string][] = [
    ["GPT models", "openai", "#10A37F"],
    ["Claude models", "anthropic", "#D97757"],
    ["Gemini models", "gemini", "#4285F4"],
    ["Mistral models", "mistral", "#FA520F"],
  ];
  return (
    <>
      <div style={{ position: "absolute", inset: 0, background: `rgba(0,0,0,${0.5 * progress})`, zIndex: 30 }} />
      <div style={{ position: "absolute", left: 0, top, width: SW, height: SH, zIndex: 31, background: "#1f1f1f", borderRadius: "34px 34px 0 0",
        boxShadow: "0 -10px 40px rgba(0,0,0,0.5)" }}>
        <div style={{ position: "absolute", top: 7, left: SW / 2 - 18, width: 36, height: 5, borderRadius: 3, background: "#4a4a4a" }} />
        <div style={{ position: "absolute", top: 24, width: SW, textAlign: "center", fontSize: 17, fontWeight: 600 }}>Model</div>
        <div style={{ position: "absolute", top: 66, left: 16, width: SW - 32, borderRadius: 16, background: C.surface, overflow: "hidden" }}>
          {modes.map(([t, s], i) => (
            <div key={t} style={{ position: "relative", padding: "11px 16px", minHeight: 40, background: pressed === i ? C.surfaceRaised : "transparent",
              borderTop: i ? `0.5px solid ${C.hairline}` : "none" }}>
              <div style={{ fontSize: 16.5, fontWeight: 500 }}>{t}</div>
              <div style={{ fontSize: 13, color: C.text2, marginTop: 2, paddingRight: 28 }}>{s}</div>
              {selected === i && <div style={{ position: "absolute", right: 14, top: 18 }}><I.IconCheck size={20} color="#fff" stroke={2.2} /></div>}
            </div>
          ))}
        </div>
        <div style={{ position: "absolute", top: 392, left: 32, fontSize: 13, color: C.text2, fontWeight: 600, letterSpacing: 0.2 }}>MODELS</div>
        <div style={{ position: "absolute", top: 414, left: 16, width: SW - 32, borderRadius: 16, background: C.surface, overflow: "hidden" }}>
          {providers.map(([t, k, col], i) => (
            <div key={t} style={{ display: "flex", alignItems: "center", gap: 12, padding: "0 14px", height: 50, borderTop: i ? `0.5px solid ${C.hairline}` : "none" }}>
              <div style={{ width: 30, height: 30, borderRadius: 8, background: col, display: "flex", alignItems: "center", justifyContent: "center" }}>
                <ProviderGlyph kind={k} />
              </div>
              <div style={{ fontSize: 16.5, flex: 1 }}>{t}</div>
              <I.IconChevronRight size={16} color="#777" stroke={2.2} />
            </div>
          ))}
        </div>
      </div>
    </>
  );
};

// ───────────────────────────── Grouped list ─────────────────────────────

export type Row = { icon?: React.ReactNode; title: string; subtitle?: string; highlight?: number };

export const Group: React.FC<{ rows: Row[]; top: number; rowH?: number; iconCol?: boolean }> = ({ rows, top, rowH = 51, iconCol = true }) => (
  <div style={{ position: "absolute", left: 16, top, width: SW - 32, borderRadius: 20, background: C.surface, overflow: "hidden" }}>
    {rows.map((r, i) => (
      <div key={r.title} style={{ position: "relative", height: r.subtitle ? undefined : rowH, display: "flex", alignItems: "center",
        padding: r.subtitle ? "13px 0" : 0 }}>
        {r.highlight ? <div style={{ position: "absolute", inset: 0, background: `rgba(255,255,255,${0.09 * r.highlight})` }} /> : null}
        {iconCol && <div style={{ width: 62, display: "flex", justifyContent: "center", position: "relative" }}>{r.icon}</div>}
        <div style={{ flex: 1, position: "relative", paddingLeft: iconCol ? 0 : 20 }}>
          <div style={{ fontSize: r.subtitle ? 17.5 : 17, fontWeight: r.subtitle ? 500 : 450 }}>{r.title}</div>
          {r.subtitle && <div style={{ fontSize: 13.5, color: C.text2, marginTop: 3, paddingRight: 18, lineHeight: 1.3 }}>{r.subtitle}</div>}
        </div>
        {!r.subtitle && <div style={{ width: 40, position: "relative" }}><I.IconChevronRight size={17} color="#7a7a7a" stroke={2.2} /></div>}
        {i < rows.length - 1 && <div style={{ position: "absolute", bottom: 0, left: iconCol ? 62 : 20, right: r.subtitle ? 20 : 20, height: 0.6, background: "rgba(255,255,255,0.09)" }} />}
      </div>
    ))}
  </div>
);

// ───────────────────────────── Projects ─────────────────────────────

export const PROJECTS: [string, number][] = [["Website Relaunch", 128], ["iOS App", 342], ["API Server", 96], ["Data Analysis", 41]];

export const ProjectsScreen: React.FC<{ reveal?: number[]; highlight?: number }> = ({ reveal = [1, 1, 1, 1], highlight = -1 }) => (
  <Screen>
    <MenuButton />
    <GlassCircle x={356} y={82}><I.IconPlus size={22} color="#fff" stroke={2.3} /></GlassCircle>
    <LargeTitle>Projects</LargeTitle>
    {PROJECTS.map(([name, n], i) => (
      <div key={name} style={{ position: "absolute", left: 16, top: 165 + i * 78, width: SW - 32, height: 68, borderRadius: 20,
        background: highlight === i ? C.surfaceRaised : C.surface, display: "flex", alignItems: "center",
        opacity: reveal[i] ?? 1, transform: `translateY(${(1 - (reveal[i] ?? 1)) * 16}px)` }}>
        <div style={{ width: 66, display: "flex", justifyContent: "center" }}><I.IconFolder size={24} color="#cfcfcf" stroke={1.5} /></div>
        <div style={{ flex: 1 }}>
          <div style={{ fontSize: 17, fontWeight: 500 }}>{name}</div>
          <div style={{ fontSize: 14, color: C.text2, marginTop: 2, fontWeight: 500 }}>{n} files</div>
        </div>
        <div style={{ width: 44 }}><I.IconChevronRight size={18} color="#7a7a7a" stroke={2.2} /></div>
      </div>
    ))}
    <TabBar active="projects" />
  </Screen>
);

// ───────────────────────────── Developer tools ─────────────────────────────

export const DEV_TOOLS: [string, (c: string) => React.ReactNode][] = [
  ["JSON Formatter", (c) => <I.IconBraces size={22} color={c} stroke={1.7} />],
  ["Base64", () => null],
  ["URL Encode", (c) => <I.IconLink size={22} color={c} stroke={1.7} />],
  ["JWT Decoder", (c) => <I.IconKey size={24} color={c} stroke={1.6} />],
  ["Hash (SHA/MD5)", (c) => <I.IconHash size={21} color={c} stroke={1.8} />],
  ["UUID Generator", (c) => <I.IconBarcode size={21} color={c} stroke={1.4} />],
  ["Unix Timestamp", (c) => <I.IconClock size={22} color={c} stroke={1.7} />],
  ["Regex Tester", (c) => <div style={{ fontSize: 15, color: c, borderBottom: `1.5px dotted ${c}`, lineHeight: 1 }}>Abc</div>],
  ["Text Diff", (c) => <I.IconDiff size={20} color={c} stroke={1.7} />],
  ["Case Converter", (c) => <div style={{ fontSize: 16, color: c }}>Aa</div>],
  ["Color Converter", (c) => <I.IconPalette size={22} color={c} stroke={1.6} />],
];

export const DevToolsScreen: React.FC<{ highlights?: Record<number, number> }> = ({ highlights = {} }) => (
  <Screen>
    <MenuButton />
    <LargeTitle>Developer Tools</LargeTitle>
    <Group top={165} rows={DEV_TOOLS.map(([t, ic], i) => ({ title: t, icon: ic("#b5b5b5"), highlight: highlights[i] }))} />
    <div style={{ position: "absolute", top: 736, left: 36, fontSize: 13, color: C.text2 }}>Work offline – nothing is sent to an AI.</div>
    <TabBar active="tools" />
  </Screen>
);

// ───────────────────────────── Settings ─────────────────────────────

export const SETTINGS_ROWS: [string, React.ReactNode][] = [
  ["Connectors", <I.IconConnect key="a" size={22} color="#b5b5b5" stroke={1.6} />],
  ["DeepSearch", <I.IconGlobe key="b" size={22} color="#b5b5b5" stroke={1.6} />],
  ["Dynamic answers", <I.IconBars key="c" size={22} color="#b5b5b5" stroke={1.8} />],
  ["3D Studio", <I.IconCube key="d" size={22} color="#b5b5b5" stroke={1.6} />],
  ["Prompt Intelligence", <I.IconSparkles key="e" size={22} color="#b5b5b5" stroke={1.5} />],
  ["Plugins & Skills", <I.IconPuzzle key="f" size={22} color="#b5b5b5" stroke={1.6} />],
  ["Personal Instructions", <I.IconQuote key="g" size={22} color="#b5b5b5" stroke={1.8} />],
  ["Memory", <I.IconBrain key="h" size={22} color="#b5b5b5" stroke={1.5} />],
];

export const SettingsScreen: React.FC<{ scroll?: number; highlights?: Record<string, number> }> = ({ scroll = 0, highlights = {} }) => (
  <Screen>
    <div style={{ position: "absolute", inset: 0, transform: `translateY(${-scroll}px)` }}>
      <Group top={150} rows={[
        { title: "AI Providers", icon: <svg width="22" height="22" viewBox="0 0 22 22" fill="none" stroke="#b5b5b5" strokeWidth="1.6"><rect x="3" y="3" width="7" height="7" rx="2" /><rect x="12" y="3" width="7" height="7" rx="2" /><rect x="3" y="12" width="7" height="7" rx="2" /><rect x="12" y="12" width="7" height="7" rx="2" /></svg>, highlight: highlights["AI Providers"] },
        { title: "Usage & Costs", icon: <I.IconBars size={22} color="#b5b5b5" stroke={2.2} />, highlight: highlights["Usage & Costs"] },
      ]} />
      <Group top={290} rows={SETTINGS_ROWS.map(([t, ic]) => ({ title: t, icon: ic, highlight: highlights[t] }))} />
    </div>
    <div style={{ position: "absolute", top: 0, left: 0, width: SW, height: 112, background: "linear-gradient(180deg,#191919 75%,rgba(25,25,25,0))" }} />
    <div style={{ position: "absolute", top: 70, width: SW, textAlign: "center", fontSize: 17.5, fontWeight: 700 }}>Settings</div>
    <TabBar active="settings" />
  </Screen>
);

// ───────────────────────────── Sidebar ─────────────────────────────

export const DEMO_CHATS = ["REST vs. GraphQL explained", "Lisbon travel plan", "Optimise a SwiftUI animation", "Outline a presentation", "Visualise quarterly numbers", "Regex for date formats"];

export const SidebarScreen: React.FC<{ highlight?: string; open?: number; behind?: React.ReactNode }> = ({ highlight, open = 1, behind }) => {
  const more: [string, React.ReactNode][] = [
    ["Projects", <I.IconFolder key="p" size={25} color="#fff" stroke={1.5} />],
    ["Agents", <I.IconPeople key="a" size={25} color="#fff" stroke={1.5} />],
    ["Scheduled work", <I.IconClock key="g" size={24} color="#fff" stroke={1.6} />],
    ["Developer Tools", <I.IconCode key="e" size={24} color="#fff" stroke={1.8} />],
    ["Plugins", <I.IconPuzzle key="pl" size={24} color="#fff" stroke={1.6} />],
  ];
  const panelX = (open - 1) * 345;
  return (
    <Screen style={{ background: "#141414" }}>
      {/* main content pushed aside */}
      <div style={{ position: "absolute", inset: 0, transform: `translateX(${open * 345}px) scale(${1 - open * 0.04})`, borderRadius: 44,
        overflow: "hidden", boxShadow: "-10px 0 40px rgba(0,0,0,0.5)", filter: `brightness(${1 - open * 0.35})` }}>
        {behind}
      </div>
      <div style={{ position: "absolute", inset: 0, width: 345, transform: `translateX(${panelX}px)`, opacity: Math.min(1, open * 1.4) }}>
        <div style={{ position: "absolute", left: 24, top: 64, fontFamily: SERIF, fontWeight: 600, fontSize: 30, letterSpacing: -0.5 }}>SmartCode</div>
        <div style={{ position: "absolute", left: 24, top: 141, fontSize: 15, fontWeight: 600, color: C.text2 }}>Recent</div>
        {DEMO_CHATS.map((c, i) => (
          <div key={c} style={{ position: "absolute", left: 24, top: 182 + i * 45, fontSize: 16.5, fontWeight: 500, whiteSpace: "nowrap" }}>{c}</div>
        ))}
        <div style={{ position: "absolute", left: 24, top: 485, fontSize: 15, fontWeight: 600, color: C.text2 }}>More</div>
        {more.map(([t, ic], i) => (
          <div key={t} style={{ position: "absolute", left: 12, top: 516 + i * 45, width: 310, height: 42, borderRadius: 12,
            background: highlight === t ? "rgba(255,255,255,0.1)" : "transparent", display: "flex", alignItems: "center", gap: 14, paddingLeft: 12 }}>
            {ic}<span style={{ fontSize: 17, fontWeight: 500 }}>{t}</span>
          </div>
        ))}
        <GlassCircle x={42} y={787} size={45}><I.IconGear size={22} color="#fff" stroke={1.7} /></GlassCircle>
        <div style={{ position: "absolute", left: 77, top: 765, width: 190, height: 44, borderRadius: 22, ...glass, display: "flex", alignItems: "center",
          paddingLeft: 18, fontSize: 16.5, color: "#777" }}>Search</div>
        <GlassCircle x={300} y={787} size={45} white>
          <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="#111" strokeWidth="2.2" strokeLinecap="round"><path d="M12 4H6.5A2.5 2.5 0 0 0 4 6.5v11A2.5 2.5 0 0 0 6.5 20h11a2.5 2.5 0 0 0 2.5-2.5V12" /><path d="M17.5 3.5l3 3-8 8H9.5v-3z" /></svg>
        </GlassCircle>
      </div>
    </Screen>
  );
};

// ───────────────────────────── Agents ─────────────────────────────

export const AGENTS: [string, string][] = [
  ["Manager", "Analyses the goal, plans, delegates and summarises."],
  ["Planning", "Defines requirements and breaks work down."],
  ["Coding", "Writes and edits source code, fixes bugs."],
  ["Research", "Researches, checks and compares sources."],
  ["Review", "Reviews results and improves quality."],
  ["Testing", "Writes tests and runs approved tests on a worker."],
  ["Security", "Finds security issues and checks permissions."],
  ["Worker", "Executes delegated jobs in an isolated worker environment."],
];

export const AgentsScreen: React.FC = () => (
  <Screen>
    <MenuButton />
    <LargeTitle>Agents</LargeTitle>
    <div style={{ position: "absolute", left: 36, top: 176, fontSize: 15, fontWeight: 600, color: C.text2 }}>Built-in</div>
    <Group top={202} iconCol={false} rows={AGENTS.map(([t, s]) => ({ title: t, subtitle: s }))} />
    <TabBar active="agents" />
  </Screen>
);
