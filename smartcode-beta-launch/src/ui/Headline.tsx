import React from "react";
import { useCurrentFrame } from "../lib/time";
import { SANS, SERIF } from "../lib/fonts";
import { useTr } from "../lib/i18n";
import { easeIn, easeOut, prog } from "../lib/anim";

type Props = {
  lines: string[];
  start: number;
  end?: number;
  size: number;
  x: number;
  y: number;
  align?: "left" | "center";
  serif?: boolean;
  weight?: number;
  color?: string;
  stagger?: number;
  lineHeight?: number;
  tracking?: number;
};

/** Marketing headline: words rise out of a mask with a soft blur, Apple-keynote style. */
export const Headline: React.FC<Props> = ({
  lines: rawLines, start, end, size, x, y, align = "left", serif = true, weight = 500, color = "#fff", stagger = 4, lineHeight = 1.08, tracking,
}) => {
  const f = useCurrentFrame();
  const t = useTr();
  const lines = rawLines.map(t);
  const out = end === undefined ? 0 : prog(f, end - 22, 22, easeIn);
  let wi = 0;
  return (
    <div data-notr style={{ position: "absolute", left: x, top: y,
      textAlign: align, fontFamily: serif ? SERIF : SANS, fontWeight: weight, fontSize: size, lineHeight, color,
      letterSpacing: tracking ?? (serif ? -size * 0.018 : -size * 0.025), whiteSpace: "nowrap",
      opacity: 1 - out, filter: out > 0.01 ? `blur(${out * 10}px)` : undefined }}>
      <div style={{ transform: `${align === "center" ? "translate(-50%, -50%)" : "translateY(-50%)"} translateY(${-out * 20}px)`, position: "relative" }}>
        {lines.map((line, li) => (
          <div key={li}>
            {line.split(" ").map((w, i) => {
              const k = wi++;
              const p = prog(f, start + k * stagger, 34, easeOut);
              return (
                <span key={i} style={{ display: "inline-block", overflow: "hidden", verticalAlign: "top", paddingBottom: size * 0.12, marginBottom: -size * 0.12 }}>
                  <span style={{ display: "inline-block", transform: `translateY(${(1 - p) * 70}%)`, opacity: p,
                    filter: p < 0.99 ? `blur(${(1 - p) * 8}px)` : undefined }}>
                    {w}{i < line.split(" ").length - 1 ? "\u00A0" : ""}
                  </span>
                </span>
              );
            })}
          </div>
        ))}
      </div>
    </div>
  );
};
