import React from "react";
import { C } from "../lib/theme";
import { MONO, SANS } from "../lib/fonts";
import { SW } from "./Phone";
import * as I from "./Icons";
import { GlassCircle, ProviderGlyph, Screen, TabBar } from "./Screens";

// Additional SmartCode screens for the product film, recreated from the app's SwiftUI sources
// (Settings/ProvidersView, AgentsSettingsView › WorkerServerSettingsView, ToolApprovalSheet, UsageView, PrivacySecurityView).
// Every string is the official English UI string; all data is neutral demo data.

// ── Providers (names, neutral glyphs and colours as defined in the app's AIProvider enum) ──
export type Prov = { name: string; key: string; color: string };
export const PROVIDERS: Prov[] = [
  { name: "OpenAI", key: "openai", color: "#10A37F" },
  { name: "Anthropic", key: "anthropic", color: "#D97757" },
  { name: "Google Gemini", key: "gemini", color: "#4285F4" },
  { name: "Mistral", key: "mistral", color: "#FA520F" },
  { name: "DeepSeek", key: "deepseek", color: "#4D6BFE" },
  { name: "xAI Grok", key: "xai", color: "#3a3a3a" },
  { name: "Perplexity", key: "perplexity", color: "#20808D" },
  { name: "Groq", key: "groq", color: "#F55036" },
  { name: "OpenRouter", key: "openrouter", color: "#6467F2" },
  { name: "Apple Intelligence", key: "apple", color: "#8E5CF7" },
];

export const Glyph: React.FC<{ k: string; size?: number }> = ({ k, size = 16 }) => {
  const c = "#fff";
  const sw = 1.9;
  const wrap = (el: React.ReactNode) => <svg width={size} height={size} viewBox="0 0 16 16" fill="none" stroke={c} strokeWidth={sw} strokeLinecap="round" strokeLinejoin="round">{el}</svg>;
  if (["openai", "anthropic", "gemini", "mistral"].includes(k)) return <div style={{ transform: `scale(${size / 16})`, display: "flex" }}><ProviderGlyph kind={k} /></div>;
  if (k === "deepseek") return wrap(<path d="M1.5 6c2-1.6 3.5-1.6 5.5 0s3.5 1.6 5.5 0M1.5 10.5c2-1.6 3.5-1.6 5.5 0s3.5 1.6 5.5 0" />);
  if (k === "xai") return wrap(<path d="M3.5 3.5l9 9M12.5 3.5l-9 9" />);
  if (k === "perplexity") return wrap(<><circle cx="7" cy="7" r="4.2" /><path d="M10.2 10.2L14 14" /></>);
  if (k === "groq") return <svg width={size} height={size} viewBox="0 0 16 16"><path d="M9.5 1L3 9.2h4.4L6.5 15 13 6.8H8.6z" fill={c} /></svg>;
  if (k === "openrouter") return wrap(<path d="M8 14V8M8 8L3.5 3.5M8 8l4.5-4.5M3.5 3.5v3M3.5 3.5h3M12.5 3.5v3M12.5 3.5h-3" />);
  if (k === "apple") return wrap(<><circle cx="8" cy="8" r="5.5" /><path d="M8 4.5c.3 1.8 1.7 3.2 3.5 3.5-1.8.3-3.2 1.7-3.5 3.5-.3-1.8-1.7-3.2-3.5-3.5 1.8-.3 3.2-1.7 3.5-3.5z" fill={c} stroke="none" /></>);
  return wrap(<circle cx="8" cy="8" r="5" />);
};

export const GlyphTile: React.FC<{ p: Prov; size?: number; radius?: number }> = ({ p, size = 30, radius = 8 }) => (
  <div style={{ width: size, height: size, borderRadius: radius, background: p.color, display: "flex", alignItems: "center", justifyContent: "center",
    boxShadow: "inset 0 1px 0 rgba(255,255,255,0.18)" }}>
    <Glyph k={p.key} size={size * 0.54} />
  </div>
);

// ── Form primitives (SCSection look) ──
const Section: React.FC<{ header?: string; footer?: string; top: number; children: React.ReactNode }> = ({ header, footer, top, children }) => (
  <div style={{ position: "absolute", left: 16, top, width: SW - 32 }}>
    {header && <div style={{ fontSize: 13, color: C.text2, fontWeight: 600, letterSpacing: 0.2, margin: "0 0 7px 16px", textTransform: "uppercase" }}>{header}</div>}
    <div style={{ borderRadius: 20, background: C.surface, overflow: "hidden" }}>{children}</div>
    {footer && <div style={{ fontSize: 12.5, color: C.text2, margin: "7px 16px 0", lineHeight: 1.35 }}>{footer}</div>}
  </div>
);

const FRow: React.FC<{ children: React.ReactNode; last?: boolean; h?: number; hl?: number; style?: React.CSSProperties }> = ({ children, last, h = 48, hl = 0, style }) => (
  <div style={{ position: "relative", minHeight: h, display: "flex", alignItems: "center", padding: "0 16px", fontSize: 16.5, ...style }}>
    {hl > 0 && <div style={{ position: "absolute", inset: 0, background: `rgba(255,255,255,${0.1 * hl})` }} />}
    <div style={{ position: "relative", flex: 1, display: "flex", alignItems: "center", gap: 12 }}>{children}</div>
    {!last && <div style={{ position: "absolute", bottom: 0, left: 16, right: 0, height: 0.6, background: "rgba(255,255,255,0.09)" }} />}
  </div>
);

const NavBar: React.FC<{ title: string; back?: string }> = ({ title, back }) => (
  <>
    <div style={{ position: "absolute", top: 0, left: 0, width: SW, height: 108, background: "linear-gradient(180deg,#191919 80%,rgba(25,25,25,0))", zIndex: 5 }} />
    {back && <GlassCircle x={37} y={82}><svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="#cfcfcf" strokeWidth="2.2" strokeLinecap="round"><path d="M15 5l-7 7 7 7" /></svg></GlassCircle>}
    <div style={{ position: "absolute", top: 70, width: SW, textAlign: "center", fontSize: 17.5, fontWeight: 700, zIndex: 6 }}>{title}</div>
  </>
);

const Toggle: React.FC<{ on: number }> = ({ on }) => (
  <div style={{ width: 51, height: 31, borderRadius: 16, background: `rgb(${Math.round(57 + (52 - 57) * on)},${Math.round(57 + (199 - 57) * on)},${Math.round(61 + (89 - 61) * on)})`, position: "relative" }}>
    <div style={{ position: "absolute", top: 2, left: 2 + 20 * on, width: 27, height: 27, borderRadius: 14, background: "#fff", boxShadow: "0 2px 6px rgba(0,0,0,0.3)" }} />
  </div>
);

const Spinner: React.FC<{ t: number }> = ({ t }) => (
  <svg width="16" height="16" viewBox="0 0 16 16" style={{ transform: `rotate(${t * 9}deg)` }}>
    {new Array(8).fill(0).map((_, i) => <path key={i} d={`M8 1.5v3`} stroke="#bbb" strokeWidth="1.6" strokeLinecap="round" opacity={0.2 + (i / 8) * 0.8} transform={`rotate(${i * 45} 8 8)`} />)}
  </svg>
);

// ── AI Providers list ──
export const ProvidersScreen: React.FC<{ hl?: string; connected?: string[] }> = ({ hl, connected = ["OpenAI", "Anthropic", "Google Gemini"] }) => (
  <Screen>
    <NavBar title="AI Providers" back="Settings" />
    <Section top={124} header="Connect with API key" footer="Connect any provider with your own API key. Usage is billed by the provider and stays off until you allow it.">
      {PROVIDERS.slice(0, 9).map((p, i) => (
        <FRow key={p.name} last={i === 8} h={52} hl={hl === p.name ? 1 : 0}>
          <GlyphTile p={p} />
          <div style={{ flex: 1 }}>
            <div>{p.name}</div>
            <div style={{ fontSize: 12.5, color: connected.includes(p.name) ? "#8fdcaa" : C.text2, marginTop: 1 }}>{connected.includes(p.name) ? "Connected" : "Not connected"}</div>
          </div>
          <I.IconChevronRight size={16} color="#777" stroke={2.2} />
        </FRow>
      ))}
    </Section>
    <TabBar active="settings" />
  </Screen>
);

// ── Provider detail: the five-step connection flow ──
export type DetailState = {
  keyChars: number; // 0..N typed (masked)
  keySaved: number; // 0..1
  urlChars: number; // custom base URL typed
  check: "idle" | "checking" | "saved";
  connected: number; // 0..1
  models: number; // how many model rows revealed
  selected: number; // -1 none
  paid: number; // 0..1 toggle
  scroll?: number;
  press?: string;
  t: number;
};
const MODEL_IDS = ["mistral-large-latest", "mistral-medium-latest", "mistral-small-latest", "codestral-latest", "pixtral-large-latest"];
const BASE_URL = "https://gateway.example.com/v1";

export const ProviderDetailScreen: React.FC<{ s: DetailState }> = ({ s }) => {
  const p = PROVIDERS[3];
  const mask = "•".repeat(Math.min(28, s.keyChars));
  const url = BASE_URL.slice(0, s.urlChars);
  const press = (k: string) => (s.press === k ? 1 : 0);
  return (
    <Screen>
      <div style={{ position: "absolute", inset: 0, transform: `translateY(${-(s.scroll ?? 0)}px)` }}>
        <div style={{ position: "absolute", top: 120, width: SW, display: "flex", flexDirection: "column", alignItems: "center", gap: 10 }}>
          <GlyphTile p={p} size={60} radius={16} />
          <div style={{ fontSize: 22, fontWeight: 700 }}>{p.name}</div>
          <div style={{ fontSize: 13.5, color: s.connected > 0.5 ? "#8fdcaa" : C.text2, height: 18 }}>
            {s.connected > 0.5 ? `Connected · ${Math.max(5, s.models * 3 - 3)} models` : s.keySaved > 0.5 ? "Key stored · usage not allowed yet" : "Not connected"}
          </div>
        </div>
        <Section top={262} header="Connect with API key">
          <FRow>
            <I.IconKey size={20} color="#9a9a9a" stroke={1.6} />
            <span style={{ flex: 1, fontFamily: s.keyChars ? MONO : SANS, fontSize: s.keyChars ? 15 : 16.5, color: s.keyChars ? "#e5e5e5" : C.placeholder, letterSpacing: s.keyChars ? 1 : 0 }}>
              {s.keyChars ? mask : "Paste API key"}
            </span>
          </FRow>
          <FRow last hl={press("save")}>
            <span style={{ color: s.keyChars ? "#fff" : "#666", fontWeight: 500 }}>{s.keySaved > 0.5 ? "Saved" : "Save key"}</span>
            <span style={{ flex: 1 }} />
            {s.keySaved > 0.5 && <I.IconCheck size={18} color="#8fdcaa" stroke={2.4} />}
          </FRow>
        </Section>
        <Section top={392} header="Custom base URL (optional)" footer="Empty = official endpoint. Use it for a proxy, gateway or local server (e.g. LM Studio, Ollama).">
          <FRow>
            <I.IconLink size={20} color="#9a9a9a" stroke={1.6} />
            <span style={{ flex: 1, fontFamily: MONO, fontSize: 14, color: url ? "#e5e5e5" : C.placeholder }}>{url || "https://"}</span>
          </FRow>
          <FRow last hl={press("check")}>
            <span style={{ fontWeight: 500 }}>{s.check === "checking" ? "Checking…" : s.check === "saved" ? "Saved" : "Check and save base URL"}</span>
            <span style={{ flex: 1 }} />
            {s.check === "checking" && <Spinner t={s.t} />}
            {s.check === "saved" && <I.IconCheck size={18} color="#8fdcaa" stroke={2.4} />}
          </FRow>
        </Section>
        <Section top={566} header="Models">
          <FRow hl={press("update")}>
            <span style={{ fontWeight: 500 }}>Update model list</span>
            <span style={{ flex: 1 }} />
            {s.models > 0 && s.models < 1 && <Spinner t={s.t} />}
          </FRow>
          {MODEL_IDS.map((m, i) => {
            const vis = Math.max(0, Math.min(1, s.models * MODEL_IDS.length - i));
            return (
              <div key={m} style={{ height: 46 * Math.min(1, vis * 1.6), opacity: vis, overflow: "hidden" }}>
                <FRow h={46} last={i === MODEL_IDS.length - 1} hl={s.selected === i ? 0.7 : 0}>
                  <span style={{ fontFamily: MONO, fontSize: 14 }}>{m}</span>
                  <span style={{ flex: 1 }} />
                  {s.selected === i && <I.IconCheck size={18} color="#fff" stroke={2.4} />}
                </FRow>
              </div>
            );
          })}
        </Section>
        <Section top={884} footer="Requests are billed by Mistral per token. Your cost limits in Settings › Subscriptions & Usage apply.">
          <FRow last>
            <span style={{ flex: 1 }}>Allow paid usage</span>
            <Toggle on={s.paid} />
          </FRow>
        </Section>
      </div>
      <NavBar title="" back="AI Providers" />
    </Screen>
  );
};

// ── Worker Server (Settings › Advanced › Worker Server) ──
export const WorkerServerScreen: React.FC<{ urlChars: number; tokenChars: number; connected: number; press?: string; jobs: { type: string; status: string }[]; queue: [number, number, number]; t: number }> = ({
  urlChars, tokenChars, connected, press, jobs, queue, t,
}) => {
  const url = "https://worker.example.com".slice(0, urlChars);
  return (
    <Screen>
      <NavBar title="Worker Server" back="Advanced" />
      <Section top={124} header="Server">
        <FRow><span style={{ fontFamily: MONO, fontSize: 14.5, color: url ? "#e5e5e5" : C.placeholder }}>{url || "https://worker.example.com"}</span></FRow>
        <FRow><span style={{ color: tokenChars ? "#e5e5e5" : C.placeholder, fontFamily: tokenChars ? MONO : SANS, letterSpacing: tokenChars ? 1 : 0 }}>{tokenChars ? "•".repeat(Math.min(24, tokenChars)) : "Access token"}</span></FRow>
        <FRow last hl={press === "connect" ? 1 : 0}><span style={{ color: "#fff", fontWeight: 500 }}>Connect</span></FRow>
      </Section>
      <Section top={316} header="Status">
        {connected > 0.5 ? (
          <>
            <FRow><span style={{ flex: 1 }}>Status</span><span style={{ color: "#8fdcaa" }}>ok</span></FRow>
            <FRow><span style={{ flex: 1 }}>Queue</span><span style={{ color: C.text2, fontSize: 15 }}>{`${queue[0]} active · ${queue[1]} waiting · ${queue[2]} failed`}</span></FRow>
          </>
        ) : (
          <FRow><span style={{ color: C.text2 }}>{connected > 0 ? "Connecting…" : "Not connected"}</span>{connected > 0 && <><span style={{ flex: 1 }} /><Spinner t={t} /></>}</FRow>
        )}
        <FRow last><span style={{ color: "#fff", fontWeight: 500 }}>Check</span></FRow>
      </Section>
      {connected > 0.5 && jobs.length > 0 && (
        <Section top={516} header="Recent jobs">
          {jobs.map((j, i) => (
            <FRow key={i} last={i === jobs.length - 1} h={46}>
              <span style={{ fontSize: 15, fontFamily: MONO }}>{j.type}</span>
              <span style={{ fontSize: 15, color: j.status === "completed" ? "#8fdcaa" : j.status === "active" ? "#e9c28f" : C.text2 }}>· {j.status}</span>
            </FRow>
          ))}
        </Section>
      )}
      <TabBar active="settings" />
    </Screen>
  );
};

// ── Tool approval sheet (Integrations/ToolApprovalSheet.swift) ──
export const ApprovalSheet: React.FC<{ progress: number; press?: "allow" | "deny" }> = ({ progress, press }) => {
  const top = 380 + (1 - progress) * 520;
  return (
    <>
      <div style={{ position: "absolute", inset: 0, background: `rgba(0,0,0,${0.45 * progress})`, zIndex: 30 }} />
      <div style={{ position: "absolute", left: 0, top, width: SW, height: 520, zIndex: 31, background: "#1f1f1f", borderRadius: "34px 34px 0 0",
        boxShadow: "0 -10px 40px rgba(0,0,0,0.5)", padding: "0 24px", boxSizing: "border-box", color: "#fff", fontFamily: SANS }}>
        <div style={{ position: "absolute", top: 7, left: SW / 2 - 18, width: 36, height: 5, borderRadius: 3, background: "#4a4a4a" }} />
        <div style={{ display: "flex", gap: 12, alignItems: "center", marginTop: 34 }}>
          <div style={{ width: 44, height: 44, borderRadius: 12, background: "#2563EB", display: "flex", alignItems: "center", justifyContent: "center" }}>
            <svg width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#fff" strokeWidth="1.8"><rect x="4" y="4" width="16" height="6" rx="1.5" /><rect x="4" y="14" width="16" height="6" rx="1.5" /><circle cx="8" cy="7" r="0.8" fill="#fff" /><circle cx="8" cy="17" r="0.8" fill="#fff" /></svg>
          </div>
          <div>
            <div style={{ fontSize: 17, fontWeight: 600 }}>Allow Build Server action?</div>
            <div style={{ fontSize: 14, fontFamily: MONO, color: C.text2, marginTop: 2 }}>write_file</div>
          </div>
        </div>
        <div style={{ fontSize: 13, color: C.text2, marginTop: 16, lineHeight: 1.35 }}>Writes a file into the project workspace on the server.</div>
        <div style={{ marginTop: 14, borderRadius: 12, background: "rgba(142,142,147,0.12)", padding: 12, fontFamily: MONO, fontSize: 12, lineHeight: 1.5, color: "#d8d8d8", whiteSpace: "pre" }}>
          {`{\n  "path": "site/index.html",\n  "bytes": 4812\n}`}
        </div>
        <div style={{ marginTop: 22, height: 46, borderRadius: 23, background: press === "allow" ? "#d8d8d8" : "#fff", color: "#000", fontWeight: 600, fontSize: 16.5,
          display: "flex", alignItems: "center", justifyContent: "center", transform: `scale(${press === "allow" ? 0.97 : 1})` }}>Allow</div>
        <div style={{ display: "flex", gap: 10, marginTop: 10 }}>
          {["Deny", "Always allow"].map((b) => (
            <div key={b} style={{ flex: 1, height: 42, borderRadius: 21, background: press === "deny" && b === "Deny" ? "#3a3a3c" : "#2c2c2e", fontSize: 15.5, fontWeight: 500,
              display: "flex", alignItems: "center", justifyContent: "center" }}>{b}</div>
          ))}
        </div>
      </div>
    </>
  );
};

// ── Usage & Costs (demo data) ──
export const UsageScreen: React.FC<{ bars: number }> = ({ bars }) => {
  const days = [0.18, 0.32, 0.22, 0.5, 0.41, 0.66, 0.38];
  return (
    <Screen>
      <NavBar title="Usage & Costs" back="Settings" />
      <div style={{ position: "absolute", top: 112, width: SW, display: "flex", justifyContent: "center", zIndex: 7 }}>
        <span style={{ padding: "4px 10px", borderRadius: 99, background: "rgba(233,194,143,0.16)", color: "#e9c28f", fontSize: 11.5, fontWeight: 700, letterSpacing: 0.8 }}>DEMO DATA</span>
      </div>
      <Section top={160} header="Estimated API costs" footer="Estimates based on token counts. Actual costs are shown in your provider's billing dashboard.">
        <FRow><span style={{ flex: 1 }}>Today</span><span style={{ color: C.text2 }}>$0.42</span></FRow>
        <FRow last><span style={{ flex: 1 }}>This month</span><span style={{ color: C.text2 }}>$6.18</span></FRow>
      </Section>
      <div style={{ position: "absolute", left: 16, top: 352, width: SW - 32, height: 120, borderRadius: 20, background: C.surface, display: "flex", alignItems: "flex-end", gap: 12, padding: "16px 22px", boxSizing: "border-box" }}>
        {days.map((d, i) => (
          <div key={i} style={{ flex: 1, height: `${d * 100 * Math.min(1, Math.max(0, bars * 1.4 - i * 0.06))}%`, borderRadius: 6, background: i === 6 ? "#fff" : "#4a4a4c" }} />
        ))}
      </div>
      <Section top={512} header="By model">
        {[["mistral-large-latest", "38 requests · 61,204 tokens · $0.21"], ["GPT models", "22 requests · 30,118 tokens · $0.14"], ["Claude models", "9 requests · 18,940 tokens · $0.07"]].map(([a, b], i) => (
          <FRow key={a} h={58} last={i === 2}>
            <div><div style={{ fontSize: 15.5, fontFamily: i === 0 ? MONO : SANS }}>{a}</div><div style={{ fontSize: 12.5, color: C.text2, marginTop: 2 }}>{b}</div></div>
          </FRow>
        ))}
      </Section>
      <TabBar active="settings" />
    </Screen>
  );
};

// ── Privacy & Security (Settings › Privacy & Security › How SmartCode handles data) ──
export const PRIVACY_LINES: [string, string][] = [
  ["Chats are stored locally on this device.", "phone"],
  ["Tokens and API keys are stored in the iOS Keychain.", "key"],
  ["Messages go only to the provider you use, over HTTPS.", "lock"],
  ["Switching providers in a chat asks for consent first.", "hand"],
  ["No analytics or tracking.", "eye"],
];
const PIcon: React.FC<{ k: string }> = ({ k }) => {
  const s = { width: 22, height: 22, viewBox: "0 0 24 24", fill: "none", stroke: "#8ab4ff", strokeWidth: 1.7, strokeLinecap: "round" as const, strokeLinejoin: "round" as const };
  if (k === "phone") return <svg {...s}><rect x="6.5" y="2.5" width="11" height="19" rx="2.5" /><path d="M10.5 18.5h3" /></svg>;
  if (k === "key") return <svg {...s}><circle cx="8" cy="12" r="3.5" /><path d="M11.5 12H21M18 12v3M15.5 12v2" /></svg>;
  if (k === "lock") return <svg {...s}><rect x="5" y="10.5" width="14" height="10" rx="2" /><path d="M8 10.5V8a4 4 0 0 1 8 0v2.5" /></svg>;
  if (k === "hand") return <svg {...s}><path d="M8 13V5.5a1.5 1.5 0 0 1 3 0V11M11 11V4a1.5 1.5 0 0 1 3 0v7M14 11V5.5a1.5 1.5 0 0 1 3 0V14c0 4-2.5 7-6 7-2.5 0-4-1.2-5.2-3L3.5 14a1.5 1.5 0 0 1 2.5-1.6L8 15" /></svg>;
  return <svg {...s}><path d="M3 12s3.5-6 9-6c2 0 3.6.8 5 1.8M21 12s-3.5 6-9 6c-2 0-3.6-.8-5-1.8M4 20L20 4" /></svg>;
};

export const PrivacyScreen: React.FC<{ reveal: number; faceId: number }> = ({ reveal, faceId }) => (
  <Screen>
    <NavBar title="Privacy & Security" back="Settings" />
    <Section top={124}>
      <FRow last h={54}><span style={{ flex: 1 }}>Lock app with Face ID</span><Toggle on={faceId} /></FRow>
    </Section>
    <Section top={214} header="How SmartCode handles data">
      {PRIVACY_LINES.map(([t, k], i) => {
        const v = Math.max(0, Math.min(1, reveal * PRIVACY_LINES.length - i));
        return (
          <FRow key={t} h={58} last={i === PRIVACY_LINES.length - 1} style={{ opacity: 0.25 + 0.75 * v }}>
            <PIcon k={k} />
            <span style={{ fontSize: 15.5, lineHeight: 1.3 }}>{t}</span>
          </FRow>
        );
      })}
    </Section>
    <Section top={560} header="Audit log">
      {[["apikey.saved", "Today, 9:38 mistral"], ["baseurl.saved", "Today, 9:39 mistral"]].map(([a, b], i) => (
        <FRow key={a} h={56} last={i === 1}><div><div style={{ fontSize: 14.5, fontFamily: MONO }}>{a}</div><div style={{ fontSize: 12.5, color: C.text2, marginTop: 2 }}>{b}</div></div></FRow>
      ))}
    </Section>
    <TabBar active="settings" />
  </Screen>
);

// ── iOS notification banner ──
export const NotificationBanner: React.FC<{ y: number; title: string; body: string }> = ({ y, title, body }) => (
  <div style={{ position: "absolute", left: 10, top: y, width: SW - 20, borderRadius: 24, zIndex: 60, padding: "12px 14px", boxSizing: "border-box",
    background: "rgba(58,58,60,0.92)", boxShadow: "0 10px 30px rgba(0,0,0,0.5), inset 0 0.5px 0 rgba(255,255,255,0.2)", display: "flex", gap: 11, fontFamily: SANS, color: "#fff" }}>
    <div style={{ width: 38, height: 38, borderRadius: 9, background: "linear-gradient(180deg,#2b2b2b,#0b0b0b)", display: "flex", alignItems: "center", justifyContent: "center", flexShrink: 0,
      boxShadow: "inset 0 0 0 0.5px rgba(255,255,255,0.15)" }}>
      <I.IconCode size={22} color="#fff" stroke={2.2} />
    </div>
    <div style={{ flex: 1, minWidth: 0 }}>
      <div style={{ display: "flex", fontSize: 14.5 }}><span style={{ fontWeight: 600, flex: 1 }}>{title}</span><span style={{ color: "#a0a0a5", fontSize: 13 }}>now</span></div>
      <div style={{ fontSize: 14, color: "#e8e8e8", marginTop: 1, lineHeight: 1.3 }}>{body}</div>
    </div>
  </div>
);

// ── iOS home screen (app closed) — generic, no third-party icons ──
export const HomeScreen: React.FC = () => (
  <div style={{ position: "absolute", inset: 0, background: "radial-gradient(ellipse at 30% 20%, #2a2d36 0%, #121318 55%, #07070a 100%)" }}>
    <div style={{ position: "absolute", left: 24, top: 80, display: "grid", gridTemplateColumns: "repeat(4, 62px)", gap: "26px 25px" }}>
      {new Array(16).fill(0).map((_, i) => (
        <div key={i} style={{ width: 62, height: 62, borderRadius: 15, background: i === 5 ? "linear-gradient(180deg,#2b2b2b,#0b0b0b)" : `rgba(255,255,255,${0.07 + (i % 3) * 0.025})`,
          display: "flex", alignItems: "center", justifyContent: "center", boxShadow: i === 5 ? "inset 0 0 0 0.5px rgba(255,255,255,0.2)" : undefined }}>
          {i === 5 && <I.IconCode size={32} color="#fff" stroke={2.2} />}
        </div>
      ))}
    </div>
    <div style={{ position: "absolute", left: 16, bottom: 22, width: SW - 32, height: 92, borderRadius: 32, background: "rgba(255,255,255,0.08)" }} />
  </div>
);
