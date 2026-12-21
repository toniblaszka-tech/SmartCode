import React from "react";

// Line icons redrawn to match the SF Symbols used in the SmartCode screenshots.
type P = { size?: number; color?: string; stroke?: number; style?: React.CSSProperties };

const Svg: React.FC<P & { children: React.ReactNode; fill?: string }> = ({ size = 24, color = "#fff", stroke = 1.7, style, children, fill = "none" }) => (
  <svg width={size} height={size} viewBox="0 0 24 24" fill={fill} stroke={color} strokeWidth={stroke}
    strokeLinecap="round" strokeLinejoin="round" style={{ display: "block", flexShrink: 0, ...style }}>
    {children}
  </svg>
);

export const IconMenu: React.FC<P> = (p) => <Svg {...p}><path d="M5 8.5h14M5 13.5h8" /></Svg>;
export const IconChevronDown: React.FC<P> = (p) => <Svg {...p}><path d="M6 9.5l6 6 6-6" /></Svg>;
export const IconChevronRight: React.FC<P> = (p) => <Svg {...p}><path d="M9.5 6l6 6-6 6" /></Svg>;
export const IconCopy: React.FC<P> = (p) => <Svg {...p}><rect x="8" y="8" width="12" height="12" rx="3" /><path d="M16 8V6.5A2.5 2.5 0 0 0 13.5 4h-7A2.5 2.5 0 0 0 4 6.5v7A2.5 2.5 0 0 0 6.5 16H8" /></Svg>;
export const IconMore: React.FC<P> = ({ color = "#fff", ...p }) => (
  <Svg {...p} color={color} fill={color} stroke={0}><circle cx="5" cy="12" r="1.9" /><circle cx="12" cy="12" r="1.9" /><circle cx="19" cy="12" r="1.9" /></Svg>
);
export const IconPlus: React.FC<P> = (p) => <Svg {...p}><path d="M12 5v14M5 12h14" /></Svg>;
export const IconMic: React.FC<P> = (p) => <Svg {...p}><rect x="9" y="3" width="6" height="11" rx="3" /><path d="M5.5 11a6.5 6.5 0 0 0 13 0M12 17.5V21M9 21h6" /></Svg>;
export const IconWave: React.FC<P> = (p) => <Svg {...p}><path d="M4 10v4M7 7v10M10 4v16M13 7v10M16 9v6M19 11v2" /></Svg>;
export const IconArrowUp: React.FC<P> = (p) => <Svg {...p}><path d="M12 19V5M6 11l6-6 6 6" /></Svg>;
export const IconChats: React.FC<P & { filled?: boolean }> = ({ filled, ...p }) => (
  <Svg {...p} fill={filled ? p.color ?? "#fff" : "none"}>
    <path d="M14.5 6.5h3A2.5 2.5 0 0 1 20 9v5a2.5 2.5 0 0 1-2.5 2.5H17v2.5l-3-2.5h-3A2.5 2.5 0 0 1 8.5 14" />
    <path d="M4 6.5A2.5 2.5 0 0 1 6.5 4h6A2.5 2.5 0 0 1 15 6.5v4.5a2.5 2.5 0 0 1-2.5 2.5H8l-3 2.5v-2.7A2.5 2.5 0 0 1 4 11z" />
  </Svg>
);
export const IconFolder: React.FC<P & { filled?: boolean }> = ({ filled, ...p }) => (
  <Svg {...p} fill={filled ? p.color ?? "#fff" : "none"}><path d="M3.5 7.5A2 2 0 0 1 5.5 5.5h4l2 2h7a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2h-13a2 2 0 0 1-2-2z" />{!filled && <path d="M3.5 10h17" />}</Svg>
);
export const IconPeople: React.FC<P & { filled?: boolean }> = ({ filled, ...p }) => (
  <Svg {...p} fill={filled ? p.color ?? "#fff" : "none"}>
    <circle cx="8.5" cy="8" r="3" /><circle cx="16" cy="8" r="3" />
    <path d="M2.5 19c0-3.2 2.7-5.5 6-5.5s6 2.3 6 5.5zM13.5 13.8c.8-.2 1.6-.3 2.5-.3 3.3 0 5.5 2.3 5.5 5.5h-5" />
  </Svg>
);
export const IconCode: React.FC<P> = (p) => <Svg {...p}><path d="M8 7l-5 5 5 5M16 7l5 5-5 5M13.5 4.5l-3 15" /></Svg>;
export const IconGear: React.FC<P> = (p) => (
  <Svg {...p}><circle cx="12" cy="12" r="3.2" />
    <path d="M12 2.8l1.6 2.1 2.6-.6.6 2.6 2.4 1.2-1.1 2.4 1.1 2.4-2.4 1.2-.6 2.6-2.6-.6L12 21.2l-1.6-2.1-2.6.6-.6-2.6-2.4-1.2 1.1-2.4-1.1-2.4 2.4-1.2.6-2.6 2.6.6z" />
  </Svg>
);
export const IconBraces: React.FC<P> = (p) => <Svg {...p}><path d="M8 4c-2 0-2.5 1-2.5 3v2c0 1.5-1 2.5-2.5 3 1.5.5 2.5 1.5 2.5 3v2c0 2 .5 3 2.5 3M16 4c2 0 2.5 1 2.5 3v2c0 1.5 1 2.5 2.5 3-1.5.5-2.5 1.5-2.5 3v2c0 2-.5 3-2.5 3" /></Svg>;
export const IconLink: React.FC<P> = (p) => <Svg {...p}><path d="M10 14a4 4 0 0 0 5.7 0l3-3a4 4 0 0 0-5.7-5.7l-1 1M14 10a4 4 0 0 0-5.7 0l-3 3a4 4 0 0 0 5.7 5.7l1-1" /></Svg>;
export const IconKey: React.FC<P> = (p) => <Svg {...p}><circle cx="16.5" cy="12" r="3.5" /><path d="M13 12H3.5l-1 1.5 1 1.5h2l1-1 1 1h2l1-1.5M10 12" /></Svg>;
export const IconHash: React.FC<P> = (p) => <Svg {...p}><path d="M9 3.5L7.5 20.5M16.5 3.5L15 20.5M4 8.5h16.5M3.5 15.5H20" /></Svg>;
export const IconBarcode: React.FC<P> = (p) => <Svg {...p}><path d="M4 5v14M6.5 5v14M9 5v14M10.5 5v14M13 5v14M15.5 5v14M17 5v14M20 5v14" /></Svg>;
export const IconClock: React.FC<P & { hand?: number }> = ({ hand = 0, ...p }) => (
  <Svg {...p}><circle cx="12" cy="12" r="8.5" />
    <path d={`M12 12V7`} transform={`rotate(${hand} 12 12)`} /><path d="M12 12l3.2 2.2" />
  </Svg>
);
export const IconDiff: React.FC<P> = (p) => <Svg {...p}><path d="M6 4v6M3 7h6M18 4L6 20M15 17h6" /></Svg>;
export const IconPalette: React.FC<P> = (p) => (
  <Svg {...p}><path d="M12 3.5c-5 0-8.5 3.6-8.5 8.2 0 4.5 3.6 8.3 8 8.3 1.4 0 2-.8 2-1.7 0-1.2-1-1.6-1-2.8 0-1 .8-1.7 1.8-1.7h2.2c2.6 0 4-1.6 4-4C20.5 6.4 16.8 3.5 12 3.5z" />
    <circle cx="7.5" cy="11" r="1.1" /><circle cx="10.5" cy="7.5" r="1.1" /><circle cx="15" cy="7.8" r="1.1" /></Svg>
);
export const IconGlobe: React.FC<P> = (p) => <Svg {...p}><circle cx="12" cy="12" r="8.5" /><path d="M3.5 12h17M12 3.5c2.5 2.6 3.5 5.5 3.5 8.5s-1 5.9-3.5 8.5c-2.5-2.6-3.5-5.5-3.5-8.5s1-5.9 3.5-8.5z" /></Svg>;
export const IconBars: React.FC<P> = (p) => <Svg {...p}><path d="M5 20V12M9.5 20V6M14 20V9M18.5 20V13M3 20.5h18" /></Svg>;
export const IconCube: React.FC<P> = (p) => <Svg {...p}><path d="M12 2.8l8 4.4v9.6l-8 4.4-8-4.4V7.2z" /><path d="M4 7.2l8 4.4 8-4.4M12 11.6v9.6" /></Svg>;
export const IconSparkles: React.FC<P> = (p) => <Svg {...p}><path d="M13 4l1.6 4.6L19 10.2l-4.4 1.6L13 16.4l-1.6-4.6L7 10.2l4.4-1.6zM6 15l.8 2.2L9 18l-2.2.8L6 21l-.8-2.2L3 18l2.2-.8z" /></Svg>;
export const IconPuzzle: React.FC<P> = (p) => <Svg {...p}><path d="M4 8h4a2 2 0 1 1 4 0h4v4a2 2 0 1 1 0 4v4H4v-4a2 2 0 1 0 0-4z" /></Svg>;
export const IconQuote: React.FC<P> = (p) => <Svg {...p}><path d="M4 6.5h3.5M4 10.5h16M4 14.5h16M4 18.5h11M12 6.5h8" /></Svg>;
export const IconBrain: React.FC<P> = (p) => (
  <Svg {...p}><path d="M9 4.5a3 3 0 0 0-3 3 3 3 0 0 0-2 5 3 3 0 0 0 2 4.5 3 3 0 0 0 6 .5V6.5A2.5 2.5 0 0 0 9 4.5zM15 4.5a3 3 0 0 1 3 3 3 3 0 0 1 2 5 3 3 0 0 1-2 4.5 3 3 0 0 1-6 .5" />
    <path d="M9 10.5a2 2 0 0 0 3 0M15 13a2 2 0 0 1-3 0" /></Svg>
);
export const IconConnect: React.FC<P> = (p) => <Svg {...p}><circle cx="5" cy="6" r="2" /><circle cx="19" cy="6" r="2" /><circle cx="12" cy="18" r="2" /><path d="M7 6h10M6 8l5 8.3M18 8l-5 8.3" strokeDasharray="1.5 2" /></Svg>;
export const IconCheck: React.FC<P> = (p) => <Svg {...p}><path d="M5 12.5l4.5 4.5L19 7.5" /></Svg>;
export const IconShield: React.FC<P> = (p) => <Svg {...p}><path d="M12 3l7.5 3v5.5c0 4.5-3.2 8-7.5 9.5-4.3-1.5-7.5-5-7.5-9.5V6z" /></Svg>;
export const IconSearch: React.FC<P> = (p) => <Svg {...p}><circle cx="10.5" cy="10.5" r="6.5" /><path d="M15.5 15.5L20 20" /></Svg>;
