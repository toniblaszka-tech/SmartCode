// Tiny perspective projector for SVG/HTML "3D" (crisp vector output, no WebGL cost).
export type V3 = { x: number; y: number; z: number };
export type Proj = { x: number; y: number; s: number; z: number };

/** Rotate around Y then X (radians), then perspective-project with camera at distance `cam` (same units). */
export const project = (p: V3, rotY: number, rotX: number, cam: number, cx: number, cy: number, focal = cam): Proj => {
  const cY = Math.cos(rotY), sY = Math.sin(rotY);
  const x1 = p.x * cY + p.z * sY;
  const z1 = -p.x * sY + p.z * cY;
  const cX = Math.cos(rotX), sX = Math.sin(rotX);
  const y2 = p.y * cX - z1 * sX;
  const z2 = p.y * sX + z1 * cX;
  const d = cam - z2;
  const s = focal / Math.max(1, d);
  return { x: cx + x1 * s, y: cy + y2 * s, s, z: z2 };
};

/** Points evenly distributed on a sphere (Fibonacci). */
export const fibSphere = (n: number, r: number): V3[] => {
  const out: V3[] = [];
  const g = Math.PI * (3 - Math.sqrt(5));
  for (let i = 0; i < n; i++) {
    const y = 1 - (i / (n - 1)) * 2;
    const rad = Math.sqrt(1 - y * y);
    const th = g * i;
    out.push({ x: Math.cos(th) * rad * r, y: y * r, z: Math.sin(th) * rad * r });
  }
  return out;
};

/** Icosahedron vertices and edges (unit radius). */
export const icosa = (() => {
  const t = (1 + Math.sqrt(5)) / 2;
  const raw = [[-1, t, 0], [1, t, 0], [-1, -t, 0], [1, -t, 0], [0, -1, t], [0, 1, t], [0, -1, -t], [0, 1, -t], [t, 0, -1], [t, 0, 1], [-t, 0, -1], [-t, 0, 1]];
  const n = Math.sqrt(1 + t * t);
  const v = raw.map(([x, y, z]) => ({ x: x / n, y: y / n, z: z / n }));
  const e: [number, number][] = [];
  for (let i = 0; i < 12; i++) for (let j = i + 1; j < 12; j++) {
    const d = Math.hypot(v[i].x - v[j].x, v[i].y - v[j].y, v[i].z - v[j].z);
    if (d < 1.1) e.push([i, j]);
  }
  return { v, e };
})();
