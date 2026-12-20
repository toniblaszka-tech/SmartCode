import { ThreeCanvas } from "@remotion/three";
import { useThree } from "@react-three/fiber";
import React, { useEffect, useMemo } from "react";
import * as THREE from "three";
import { RoomEnvironment } from "three/examples/jsm/environments/RoomEnvironment.js";

// The SmartCode mark (</>) traced from Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png
// (1024 px artwork). Each stroke is a capsule; overlapping capsules give the rounded joins of the original.
const px = (x: number, y: number) => new THREE.Vector2((x - 512) / 512, (512 - y) / 512);
const STROKE_R = 32 / 512;
const SEGMENTS: [THREE.Vector2, THREE.Vector2][] = [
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
};

export const LogoScene: React.FC<LogoSceneProps> = ({
  width, height, sweep, env, camZ, camY = 0, rotY, rotX = 0, scale = 1, y = 0, tileOpacity = 1,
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
        <mesh geometry={glyphGeo}>
          <meshPhysicalMaterial color="#f4f4f4" roughness={0.22} metalness={0.05} clearcoat={1} clearcoatRoughness={0.12} />
        </mesh>
        <mesh geometry={tileGeo}>
          <meshPhysicalMaterial color="#070707" roughness={0.3} metalness={0.75} clearcoat={1} clearcoatRoughness={0.2}
            transparent opacity={tileOpacity} />
        </mesh>
      </group>
    </ThreeCanvas>
  );
};
