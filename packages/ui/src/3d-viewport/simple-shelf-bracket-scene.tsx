"use client";

import {
  buildSimpleShelfBracketStrapCommands,
  simpleShelfBracketBendRadiusMm,
  simpleShelfBracketEdgeMm,
  simpleShelfBracketFlangeWidthMm,
  simpleShelfBracketHoleCenters,
  simpleShelfBracketHoleDiameterMm,
} from "@flatcraft/cad-engine/geometry";
import type { SimpleShelfBracketParameters } from "@flatcraft/types";
import { OrbitControls } from "@react-three/drei";
import { Canvas } from "@react-three/fiber";
import { useMemo } from "react";
import { BoxGeometry, CylinderGeometry, ExtrudeGeometry } from "three";

import { useIsMobile } from "../hooks/use-is-mobile.js";
import { useReducedMotion } from "../hooks/use-reduced-motion.js";
import { viewportQuality } from "../lib/viewport-quality.js";
import { computeCameraPlacement } from "./camera-placement.js";
import { compileShape } from "./extrude-scene.js";

interface SceneProps {
  readonly parameters: SimpleShelfBracketParameters;
  readonly thicknessMm: number;
}

/**
 * Похила смуга (XY, товщина по Z) і дві полички, що виступають по Z. Кути гибів
 * без радіуса, як у моделі воркера. Монтується лише після
 * `validateSimpleShelfBracket` (render-gate, ADR-026), тому радіус тут завжди є.
 */
function SimpleShelfBracket({ parameters, thicknessMm: t }: SceneProps) {
  const leg = parameters.leg_mm;
  const flange = simpleShelfBracketFlangeWidthMm(leg, t);
  const edge = simpleShelfBracketEdgeMm(leg);

  const { strap, wall, board, hole, holes } = useMemo(() => {
    const bendRadiusMm = simpleShelfBracketBendRadiusMm(t) ?? 0;
    const holeRadius = simpleShelfBracketHoleDiameterMm(leg) / 2;
    return {
      strap: new ExtrudeGeometry(
        compileShape(buildSimpleShelfBracketStrapCommands(leg, t, bendRadiusMm)),
        { depth: t, bevelEnabled: false },
      ),
      wall: new BoxGeometry(t, edge, flange - t),
      board: new BoxGeometry(edge, t, flange - t),
      hole: new CylinderGeometry(holeRadius, holeRadius, t * 1.5, 16),
      holes: simpleShelfBracketHoleCenters(leg, t, bendRadiusMm),
    };
  }, [leg, t, edge, flange]);

  const flangeZ = (t + flange) / 2;
  const steel = <meshStandardMaterial color="#94a3b8" metalness={0.15} roughness={0.55} />;
  return (
    <group position={[-leg / 2, leg / 2, -flange / 2]}>
      <mesh geometry={strap}>{steel}</mesh>
      <mesh geometry={wall} position={[t / 2, edge / 2 - leg, flangeZ]}>
        {steel}
      </mesh>
      <mesh geometry={board} position={[leg - edge / 2, -t / 2, flangeZ]}>
        {steel}
      </mesh>
      {holes.map(({ flange: side, position }) => (
        // Вісь циліндра — Y: для полички на стіні повертаємо її вздовж X.
        <mesh
          key={position.join(":")}
          geometry={hole}
          position={position}
          rotation={side === "wall" ? [0, 0, Math.PI / 2] : [0, 0, 0]}
        >
          <meshStandardMaterial color="#3b3a37" />
        </mesh>
      ))}
    </group>
  );
}

export function SimpleShelfBracketScene({ parameters, thicknessMm }: SceneProps) {
  const isMobile = useIsMobile();
  const reduced = useReducedMotion();
  const quality = useMemo(() => viewportQuality({ isMobile, reduced }), [isMobile, reduced]);

  const leg = parameters.leg_mm;
  const flange = simpleShelfBracketFlangeWidthMm(leg, thicknessMm);
  const placement = useMemo(
    () => computeCameraPlacement({ x: leg, y: leg, z: flange }),
    [leg, flange],
  );

  return (
    <Canvas
      dpr={[...quality.dpr]}
      camera={{
        position: [...placement.position],
        fov: placement.fov,
        near: placement.near,
        far: placement.far,
      }}
      data-testid="simple-shelf-bracket-canvas"
    >
      <ambientLight intensity={0.55} />
      <directionalLight position={[1, 2, 1.5]} intensity={1.2} />
      <SimpleShelfBracket parameters={parameters} thicknessMm={thicknessMm} />
      <OrbitControls
        enablePan={false}
        enableZoom={quality.enableZoom}
        enableRotate={quality.enableRotate}
      />
    </Canvas>
  );
}
