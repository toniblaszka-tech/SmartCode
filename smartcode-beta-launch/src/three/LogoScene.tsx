import { ThreeCanvas } from "@remotion/three";
import { useThree } from "@react-three/fiber";
import React, { useEffect, useMemo } from "react";
import * as THREE from "three";
import { RoomEnvironment } from "three/examples/jsm/environments/RoomEnvironment.js";

// The SmartCode mark (</>) traced from Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png
// (1024 px artwork). Each stroke is a capsule; overlapping capsules give the rounded joins of the original.
const px = (x: number, y: number) => new THREE.Vector2((x - 512) / 512, (512 - y) / 512);
export const STROKE_R = 32 / 512;
export const SEGMENTS: [THREE.Vector2, THREE.Vector2][] = [
  [px(372, 352), px(219, 512)],
  [px(219, 512), px(372, 672)],
  [px(652, 352), px(805, 512)],
  [px(805, 512), px(652, 672)],
  [px(566, 300), px(458, 722)],
];

const capsuleShape = (a: THREE.Vector2, b: THREE.Vector2, r: number) => {
  const d = b.clone().sub(a);
  const ang = Math.atan2(d.y, d.x);
  const s = new THREE.Shape();
  s.absarc(b.x, b.y, r, ang - Math.PI / 2, ang + Math.PI / 2, false);
  s.absarc(a.x, a.y, r, ang + Math.PI / 2, ang + (3 * Math.PI) / 2, false);
  s.closePath();
  return s;
};

const roundedRect = (size: number, radius: number) => {
  const h = size / 2;
  const s = new THREE.Shape();
  s.moveTo(-h + radius, -h);
  s.lineTo(h - radius, -h);
  s.quadraticCurveTo(h, -h, h, -h + radius);
  s.lineTo(h, h - radius);
  s.quadraticCurveTo(h, h, h - radius, h);
  s.lineTo(-h + radius, h);
  s.quadraticCurveTo(-h, h, -h, h - radius);
  s.lineTo(-h, -h + radius);
  s.quadraticCurveTo(-h, -h, -h + radius, -h);
  return s;
};

const Env: React.FC<{ intensity: number }> = ({ intensity }) => {
  const { gl, scene } = useThree();
  const env = useMemo(() => {
    const pm = new THREE.PMREMGenerator(gl);
    const tex = pm.fromScene(new RoomEnvironment(), 0.04).texture;
    pm.dispose();
    return tex;
  }, [gl]);
  useEffect(() => {
    scene.environment = env;
  }, [env, scene]);
  scene.environmentIntensity = intensity;
  return null;
};

const Camera: React.FC<{ z: number; y: number }> = ({ z, y }) => {
  const { camera } = useThree();
  camera.position.set(0, y, z);
  camera.lookAt(0, y, 0);
  camera.updateProjectionMatrix();
  return null;
};

export type LogoSceneProps = {
  width: number;
  height: number;
  /** 0..1: how lit the glyph is (light sweep progress) */
  sweep: number;
  /** environment light intensity */
  env: number;
  camZ: number;
  camY?: number;
  rotY: number;
  rotX?: number;
  /** world-space scale of the mark */
  scale?: number;
  /** vertical offset of the mark in world units */
  y?: number;
  tileOpacity?: number;
  glyphOpacity?: number;
  /** optional particle swarm that forms the mark: converge 0..1, alpha 0..1 */
  particles?: { converge: number; alpha: number; t: number };
  children?: React.ReactNode;
};

export const LogoScene: React.FC<LogoSceneProps> = ({
  width, height, sweep, env, camZ, camY = 0, rotY, rotX = 0, scale = 1, y = 0, tileOpacity = 1, glyphOpacity = 1, particles, children,
}) => {
  const glyphGeo = useMemo(() => {
    const shapes = SEGMENTS.map(([a, b]) => capsuleShape(a, b, STROKE_R));
    const g = new THREE.ExtrudeGeometry(shapes, {
      depth: 0.07, bevelEnabled: true, bevelThickness: 0.025, bevelSize: 0.018, bevelSegments: 6, curveSegments: 32,
    });
    g.translate(0, 0, 0.05);
    return g;
  }, []);
  const tileGeo = useMemo(() => {
    const g = new THREE.ExtrudeGeometry(roundedRect(2, 0.447), {
      depth: 0.12, bevelEnabled: true, bevelThickness: 0.04, bevelSize: 0.04, bevelSegments: 8, curveSegments: 48,
    });
    g.translate(0, 0, -0.16);
    return g;
  }, []);

  // A soft key light sweeps from left to right across the mark: the "light reveal".
  const lightX = THREE.MathUtils.lerp(-5, 3.2, sweep);
  const lightI = 60 * Math.sin(Math.min(1, sweep) * Math.PI * 0.5 + 0.0001);

  return (
    <ThreeCanvas width={width} height={height} gl={{ antialias: true, toneMapping: THREE.ACESFilmicToneMapping }}
      camera={{ fov: 28, position: [0, 0, camZ], near: 0.1, far: 100 }} style={{ position: "absolute", inset: 0 }}>
      <Camera z={camZ} y={camY} />
      <Env intensity={env} />
      <pointLight position={[lightX, 1.6, 2.2]} intensity={lightI} distance={0} decay={2} color="#ffffff" />
      <pointLight position={[-lightX * 0.6, -1.8, 1.4]} intensity={lightI * 0.25} decay={2} color="#cfd8ff" />
      <directionalLight position={[0, 4, 3]} intensity={0.35 * sweep} />
      <group position={[0, y, 0]} rotation={[rotX, rotY, 0]} scale={scale}>
        <mesh geometry={glyphGeo} visible={glyphOpacity > 0.001}>
          <meshPhysicalMaterial color="#f4f4f4" roughness={0.22} metalness={0.05} clearcoat={1} clearcoatRoughness={0.12}
            transparent={glyphOpacity < 1} opacity={glyphOpacity} depthWrite={glyphOpacity > 0.98} />
        </mesh>
        {particles && particles.alpha > 0.001 && <Swarm {...particles} />}
        <mesh geometry={tileGeo} visible={tileOpacity > 0.001}>
          <meshPhysicalMaterial color="#070707" roughness={0.3} metalness={0.75} clearcoat={1} clearcoatRoughness={0.2}
            transparent opacity={tileOpacity} />
        </mesh>
      </group>
      {children}
    </ThreeCanvas>
  );
};

// ── Particle swarm: points drift in a 3D cloud and converge onto the strokes of the mark ──
const COUNT = 2600;
const seeded = (i: number) => { const x = Math.sin(i * 127.1 + 311.7) * 43758.5453; return x - Math.floor(x); };

const Swarm: React.FC<{ converge: number; alpha: number; t: number }> = ({ converge, alpha, t }) => {
  const data = useMemo(() => {
    const start = new Float32Array(COUNT * 3);
    const target = new Float32Array(COUNT * 3);
    const delay = new Float32Array(COUNT);
    const lens = SEGMENTS.map(([a, b]) => a.distanceTo(b) + Math.PI * STROKE_R);
    const total = lens.reduce((x, y) => x + y, 0);
    for (let i = 0; i < COUNT; i++) {
      // start: shell around the camera axis
      const th = seeded(i) * Math.PI * 2, ph = Math.acos(2 * seeded(i + 9e3) - 1), r = 2.2 + seeded(i + 7e3) * 3.5;
      start[i * 3] = r * Math.sin(ph) * Math.cos(th);
      start[i * 3 + 1] = r * Math.sin(ph) * Math.sin(th) * 0.7;
      start[i * 3 + 2] = r * Math.cos(ph) - 1.5;
      // target: a random point inside one of the capsule strokes (area-weighted by length)
      let pick = seeded(i + 3e3) * total, k = 0;
      while (pick > lens[k] && k < lens.length - 1) { pick -= lens[k]; k++; }
      const [a, b] = SEGMENTS[k];
      const u = seeded(i + 5e3);
      const d = b.clone().sub(a);
      const n = new THREE.Vector2(-d.y, d.x).normalize();
      const off = (seeded(i + 6e3) * 2 - 1) * STROKE_R * 0.95;
      target[i * 3] = a.x + d.x * u + n.x * off;
      target[i * 3 + 1] = a.y + d.y * u + n.y * off;
      target[i * 3 + 2] = 0.2 + (seeded(i + 8e3) - 0.5) * 0.04;
      delay[i] = seeded(i + 4e3) * 0.35;
    }
    return { start, target, delay };
  }, []);
  const geo = useMemo(() => {
    const g = new THREE.BufferGeometry();
    g.setAttribute("position", new THREE.BufferAttribute(new Float32Array(COUNT * 3), 3));
    return g;
  }, []);
  const mat = useMemo(() => new THREE.ShaderMaterial({
    transparent: true, depthWrite: false, blending: THREE.AdditiveBlending,
    uniforms: { uAlpha: { value: 1 }, uSize: { value: 9 } },
    vertexShader: `uniform float uSize; void main(){ vec4 mv = modelViewMatrix * vec4(position,1.0); gl_PointSize = uSize * (6.0 / -mv.z); gl_Position = projectionMatrix * mv; }`,
    fragmentShader: `uniform float uAlpha; void main(){ float d = length(gl_PointCoord - 0.5); float a = smoothstep(0.5, 0.0, d); gl_FragColor = vec4(vec3(1.0, 0.98, 0.95) * a, a * uAlpha); }`,
  }), []);
  const pos = geo.getAttribute("position") as THREE.BufferAttribute;
  const arr = pos.array as Float32Array;
  for (let i = 0; i < COUNT; i++) {
    const c = Math.min(1, Math.max(0, (converge - data.delay[i]) / (1 - 0.35)));
    const e = 1 - Math.pow(1 - c, 3);
    const swirl = (1 - e) * 0.6;
    const ang = t * 0.004 * (0.5 + seeded(i + 1e3)) + seeded(i) * 6.28;
    for (let k = 0; k < 3; k++) {
      arr[i * 3 + k] = data.start[i * 3 + k] + (data.target[i * 3 + k] - data.start[i * 3 + k]) * e;
    }
    arr[i * 3] += Math.cos(ang) * swirl * 0.3;
    arr[i * 3 + 1] += Math.sin(ang * 1.3) * swirl * 0.3;
  }
  pos.needsUpdate = true;
  mat.uniforms.uAlpha.value = alpha;
  return <points geometry={geo} material={mat} frustumCulled={false} />;
};
