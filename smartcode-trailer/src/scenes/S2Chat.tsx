import React from "react";
import { AbsoluteFill, useCurrentFrame, useVideoConfig } from "remotion";
import { blurFromVelocity, easeIn, easeInOut, easeOut, easeSoft, lerp, prog, spr } from "../lib/anim";
import { useLayout } from "../lib/layout";
import { Phone } from "../ui/Phone";
import { ChatScreen, ModelSheet, ChatMsg } from "../ui/Screens";
import { Headline } from "../ui/Headline";
import { Tap } from "../ui/Tap";
import { tr, useLang } from "../lib/i18n";

// Neutral demo prompt and answer (no real user data).
export const PROMPT_EN = "Explain REST vs. GraphQL.";
export const REPLY =
  "REST exposes fixed endpoints – each one returns a predefined data structure.\n\nGraphQL uses a single endpoint: the client asks for exactly the fields it needs.";

// Scene 2 (4–9 s): the phone rises out of the dark and turns to camera; model choice and a short exchange.
export const S2Chat: React.FC<{ dur: number }> = ({ dur }) => {
  const f = useCurrentFrame();
  const PROMPT = tr(useLang(), PROMPT_EN);
  const { width, height } = useVideoConfig();
  const portrait = useLayout() === "portrait";

  // phone entrance
  const enter = (fr: number) => prog(fr, 6, 110, easeOut);
  const e = enter(f);
  const drift = prog(f, 110, dur - 110, easeInOut);
  const rotY = lerp(62, portrait ? -6 : -16, e) + drift * 6;
  const rotX = lerp(14, 3, e) - drift * 1.5;
  const z = lerp(-520, 0, e) + drift * 40;
  const exit = prog(f, dur - 24, 24, easeIn);

  // screen timeline
  const sheetOpen = spr(f, 82, { damping: 24, stiffness: 140 });
  const sheetClose = spr(f, 150, { damping: 26, stiffness: 160 });
  const sheet = Math.max(0, sheetOpen - sheetClose);
  const typed = PROMPT.slice(0, Math.max(0, Math.floor((f - 176) / 1.55)));
  const sent = f >= 230;
  const userIn = prog(f, 230, 18, easeOut);
  const typing = f >= 240 && f < 262 ? f : null;
  const replyChars = Math.max(0, (f - 262) * 3.4);
  const msgs: ChatMsg[] = [];
  if (sent) msgs.push({ role: "user", text: PROMPT, opacity: userIn, y: (1 - userIn) * 14 });
  if (f >= 262) msgs.push({ role: "assistant", text: REPLY, chars: replyChars });

  const phoneW = portrait ? 560 : 430;
  const px = portrait ? width / 2 : width * 0.665;
  const py = portrait ? height * 0.6 : height * 0.5;
  const blur = blurFromVelocity(enter, f, 260, 10);

  return (
    <AbsoluteFill style={{ opacity: prog(f, 16, 22, easeSoft) * (1 - exit) }}>
      {/* soft light behind the phone */}
      <AbsoluteFill style={{ opacity: e * 0.9,
        background: `radial-gradient(ellipse ${phoneW * 1.3}px ${phoneW * 1.9}px at ${(px / width) * 100}% ${(py / height) * 100}%, rgba(255,255,255,0.075), rgba(0,0,0,0) 70%)` }} />
      <Phone width={phoneW} x={px} y={py + exit * -40} z={z} rotX={rotX} rotY={rotY} brightness={lerp(0.05, 1, prog(f, 6, 80, easeSoft))} blur={blur}>
        <ChatScreen title="SmartCode" composer={sent ? "" : typed} caret={f >= 172 && !sent} messages={msgs}
          emptyOpacity={1 - prog(f, 228, 14)} typing={typing}
          sheet={sheet > 0.001 ? <ModelSheet progress={sheet} selected={f >= 136 ? 0 : -1} pressed={f >= 128 && f < 146 ? 0 : -1} /> : null} />
        <Tap f={f} at={76} x={196} y={82} />
        <Tap f={f} at={132} x={200} y={140} />
        <Tap f={f} at={226} x={358} y={744} />
      </Phone>
      {portrait ? (
        <Headline lines={["One app.", "Multiple AI models."]} start={46} size={92} x={width / 2} y={height * 0.17} align="center" />
      ) : (
        <Headline lines={["One app.", "Multiple AI models."]} start={46} size={98} x={width * 0.085} y={height * 0.5} />
      )}
    </AbsoluteFill>
  );
};
