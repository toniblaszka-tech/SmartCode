import React from "react";
import { AbsoluteFill, useVideoConfig } from "remotion";
import { useCurrentFrame } from "../lib/time";
import { easeIn, easeInOut, easeOut, easeSoft, lerp, prog } from "../lib/anim";
import { SANS } from "../lib/fonts";
import { useLayout } from "../lib/layout";
import { tr, useLang } from "../lib/i18n";
import { Headline } from "../ui/Headline";
import { LogoScene } from "../three/LogoScene";

// 9 · Final Reveal (57–65 s): the mark on deep black with a light sweep; name, claim and the call to join the beta.
// No URL is shown: there is no public beta link in the project.
export const B8Final: React.FC<{ dur: number }> = ({ dur }) => {
  const f = useCurrentFrame();
  const { width, height } = useVideoConfig();
  const portrait = useLayout() === "portrait";
  const join = tr(useLang(), "Join the Beta.");

  const logoIn = prog(f, 0, 70, easeOut);
  const sweep = prog(f, 10, 170, easeInOut);
  const glow = 0.2 + 0.6 * Math.sin(Math.min(1, sweep) * Math.PI);
  const end = prog(f, dur - 56, 54, easeIn);
  const logo = portrait ? { y: height * 0.34, h: Math.round(height * 0.46) } : { y: height * 0.36, h: Math.round(height * 0.62) };
  const pill = prog(f, 210, 40, easeOut);
  const textY = portrait ? [0.565, 0.615, 0.69] : [0.69, 0.775, 0.875];

  return (
    <AbsoluteFill style={{ opacity: 1 - end }}>
      <AbsoluteFill style={{ mixBlendMode: "screen", opacity: glow * 0.5,
        background: `radial-gradient(circle ${Math.min(width, height) * 0.42}px at 50% ${(logo.y / height) * 100}%, rgba(255,255,255,0.2), rgba(255,255,255,0) 70%)` }} />
      <div style={{ position: "absolute", left: 0, top: logo.y - logo.h / 2, width, height: logo.h, opacity: logoIn }}>
        <LogoScene width={width} height={logo.h} sweep={sweep} env={0.5 * logoIn} camZ={lerp(9.5, 7.4, prog(f, 0, dur, easeSoft))} rotY={lerp(0.55, 0, logoIn)}
          scale={portrait ? 0.58 : 0.62} />
      </div>
      <Headline lines={["SmartCode"]} start={86} size={portrait ? 120 : 108} x={width / 2} y={height * textY[0]} align="center" weight={600} />
      <Headline lines={["Intelligence without limits."]} start={128} size={portrait ? 36 : 32} x={width / 2} y={height * textY[1]} align="center"
        serif={false} weight={500} color="#c7c7cc" stagger={2} />
      <div data-notr style={{ position: "absolute", left: width / 2, top: height * textY[2], transform: `translate(-50%,-50%) scale(${lerp(0.9, 1, pill)})`, opacity: pill,
        padding: portrait ? "18px 40px" : "16px 38px", borderRadius: 99, fontFamily: SANS, fontWeight: 650, fontSize: portrait ? 36 : 30, letterSpacing: 0.3, color: "#fff", whiteSpace: "nowrap",
        background: "rgba(255,255,255,0.08)", boxShadow: `0 0 0 1.5px rgba(255,255,255,0.55), 0 0 ${40 * pill}px rgba(220,230,255,0.25)` }}>
        {join}
      </div>
    </AbsoluteFill>
  );
};
