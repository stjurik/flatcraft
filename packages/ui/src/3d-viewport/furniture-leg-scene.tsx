"use client";

import {
  buildFurnitureLegShapeCommands,
  FURNITURE_LEG_HOLE_DIAMETER_MM,
  furnitureLegBendRadiusMm,
  layoutFurnitureLegHoles,
} from "@flatcraft/cad-engine/geometry";
import type { FurnitureLegParameters } from "@flatcraft/types";
import { OrbitControls } from "@react-three/drei";
import { Canvas } from "@react-three/fiber";
import { useMemo } from "react";
import { CylinderGeometry, ExtrudeGeometry } from "three";

import { useIsMobile } from "../hooks/use-is-mobile.js";
import { useReducedMotion } from "../hooks/use-reduced-motion.js";
import { viewportQuality } from "../lib/viewport-quality.js";
import { computeCameraPlacement } from "./camera-placement.js";
import { compileShape } from "./extrude-scene.js";

interface SceneProps {
  readonly parameters: FurnitureLegParameters;
  readonly thicknessMm: number;
}

/**
 * Меблева ніжка: C-профіль (XY, extrude по Z = width_mm) і отвори монтажної
 * пластини на тих самих координатах, що у DXF. Монтується лише після
 * `validateFurnitureLeg` (render-gate, ADR-026), тому радіус тут завжди є.
 */
function FurnitureLeg({
  parameters,
  thicknessMm,
  curveSegments,
}: SceneProps & { readonly curveSegments: number }) {
  const { profile, hole, holePositions } = useMemo(() => {
    const bendRadiusMm = furnitureLegBendRadiusMm(thicknessMm) ?? 0;
    const layout = layoutFurnitureLegHoles(parameters, thicknessMm, bendRadiusMm);
    const holeRadius = FURNITURE_LEG_HOLE_DIAMETER_MM / 2;
    return {
      profile: new ExtrudeGeometry(
        compileShape(buildFurnitureLegShapeCommands({ parameters, thicknessMm, bendRadiusMm })),
        { depth: parameters.width_mm, bevelEnabled: false, curveSegments },
      ),
      hole: new CylinderGeometry(holeRadius, holeRadius, thicknessMm * 1.5, 16),
      holePositions: (layout.ok ? layout.holes : []).map(
        ({ xMm, yMm }) =>
          [parameters.plate_length_mm - xMm, parameters.height_mm - thicknessMm / 2, yMm] as const,
      ),
    };
  }, [parameters, thicknessMm, curveSegments]);

  const lengthMm = Math.max(parameters.plate_length_mm, parameters.foot_length_mm);
  return (
    <group position={[-lengthMm / 2, -parameters.height_mm / 2, -parameters.width_mm / 2]}>
      <mesh geometry={profile}>
        <meshStandardMaterial color="#94a3b8" metalness={0.5} roughness={0.45} />
      </mesh>
      {holePositions.map((position) => (
        <mesh key={position.join(":")} geometry={hole} position={position}>
          <meshStandardMaterial color="#fb923c" />
        </mesh>
      ))}
    </group>
  );
}

export function FurnitureLegScene({ parameters, thicknessMm }: SceneProps) {
  const isMobile = useIsMobile();
  const reduced = useReducedMotion();
  const quality = useMemo(() => viewportQuality({ isMobile, reduced }), [isMobile, reduced]);

  const lengthMm = Math.max(parameters.plate_length_mm, parameters.foot_length_mm);
  const placement = useMemo(
    () => computeCameraPlacement({ x: lengthMm, y: parameters.height_mm, z: parameters.width_mm }),
    [lengthMm, parameters.height_mm, parameters.width_mm],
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
      data-testid="furniture-leg-canvas"
    >
      <ambientLight intensity={0.55} />
      <directionalLight position={[1, 2, 1.5]} intensity={1.2} />
      <FurnitureLeg
        parameters={parameters}
        thicknessMm={thicknessMm}
        curveSegments={quality.curveSegments}
      />
      <OrbitControls
        enablePan={false}
        enableZoom={quality.enableZoom}
        enableRotate={quality.enableRotate}
      />
    </Canvas>
  );
}
