import { describe, expect, it } from "vitest";

import { computeBendAllowanceMm, computeKFactor } from "./k-factor.js";
import { loadSpecFromFile } from "./spec-node.js";

const spec = await loadSpecFromFile();

describe("computeKFactor", () => {
  it("cold_rolled_steel t=2, R=2 → ratio=1.0, multiplier=1.0, K=0.40", () => {
    const k = computeKFactor(
      { materialCode: "cold_rolled_steel", thicknessMm: 2, innerRadiusMm: 2 },
      spec,
    );
    expect(k).toBeCloseTo(0.4, 5);
  });

  it("cold_rolled_steel t=2, R=1 → ratio=0.5, multiplier=0.85", () => {
    const k = computeKFactor(
      { materialCode: "cold_rolled_steel", thicknessMm: 2, innerRadiusMm: 1 },
      spec,
    );
    expect(k).toBeCloseTo(0.4 * 0.85, 5);
  });

  it("aluminum_5754 t=2, R=10 → ratio=5, multiplier=1.10", () => {
    const k = computeKFactor(
      { materialCode: "aluminum_5754", thicknessMm: 2, innerRadiusMm: 10 },
      spec,
    );
    expect(k).toBeCloseTo(0.33 * 1.1, 5);
  });

  it("stainless_304 t=1, R=2.5 → ratio=2.5, multiplier=1.0", () => {
    const k = computeKFactor(
      { materialCode: "stainless_304", thicknessMm: 1, innerRadiusMm: 2.5 },
      spec,
    );
    expect(k).toBeCloseTo(0.45, 5);
  });

  it("кидає на невідомому матеріалі", () => {
    expect(() =>
      computeKFactor({ materialCode: "unobtanium", thicknessMm: 2, innerRadiusMm: 2 }, spec),
    ).toThrowError(/material/i);
  });

  it("кидає на нульовій або від'ємній товщині (ділення на 0)", () => {
    expect(() =>
      computeKFactor({ materialCode: "cold_rolled_steel", thicknessMm: 0, innerRadiusMm: 2 }, spec),
    ).toThrow();
  });

  it("кидає на ratio поза будь-яким діапазоном (>=999)", () => {
    expect(() =>
      computeKFactor(
        { materialCode: "cold_rolled_steel", thicknessMm: 1, innerRadiusMm: 1000 },
        spec,
      ),
    ).toThrowError(/ratio/i);
  });

  it("межа діапазону: ratio=1.0 → multiplier=1.0 (inclusive lower)", () => {
    const k = computeKFactor(
      { materialCode: "cold_rolled_steel", thicknessMm: 2, innerRadiusMm: 2 },
      spec,
    );
    // Якщо це попало у [0, 1), результат був би 0.4*0.85=0.34 — перевіряємо що ні.
    expect(k).toBeGreaterThan(0.34);
  });

  // Паритет TS↔Python (issue #246): ОДНАКОВІ числа дзеркалить
  // `workers/cad/tests/test_k_factor.py::test_parity_table` — обидва файли
  // рахують (material, t, R) незалежно, і якщо один з них розійдеться з
  // bend-machine-esi.yaml, збіжність зникне.
  it.each([
    ["cold_rolled_steel", 2, 1, 0.34],
    ["hot_rolled_steel", 2, 2.5, 0.42],
    ["galvanized_steel", 1, 4, 0.44],
    ["stainless_304", 2, 2, 0.45],
    ["stainless_430", 2.5, 1, 0.374],
    ["aluminum_5754", 2, 10, 0.363],
    ["aluminum_amg3", 4, 4, 0.33],
    ["galvanized_steel", 2, 1, 0.34],
    ["hot_rolled_steel", 1, 4, 0.462],
  ] as const)("%s t=%s R=%s → K=%s", (materialCode, thicknessMm, innerRadiusMm, expectedK) => {
    const k = computeKFactor({ materialCode, thicknessMm, innerRadiusMm }, spec);
    expect(k).toBeCloseTo(expectedK, 9);
  });
});

describe("computeBendAllowanceMm", () => {
  // Числа дзеркалять `workers/cad/tests/test_unfold.py::TestBendAllowance` —
  // той самий YAML, та сама формула, рахована в Python.
  it("angle=90, R=2.5, t=2, K=0.4 → (π/2)·3.3", () => {
    const ba = computeBendAllowanceMm(90, 2.5, 2, 0.4);
    expect(ba).toBeCloseTo((Math.PI / 2) * 3.3, 9);
  });

  it("angle=60, R=2, t=1.5, K=0.5 → (π/3)·2.75", () => {
    const ba = computeBendAllowanceMm(60, 2, 1.5, 0.5);
    expect(ba).toBeCloseTo((Math.PI / 3) * (2 + 0.75), 9);
  });

  it("angle=180 → півколо: π·(R + K·t)", () => {
    const ba = computeBendAllowanceMm(180, 1, 1, 0.4);
    expect(ba).toBeCloseTo(Math.PI * 1.4, 9);
  });

  it.each([-1, 0, 181])("невалідний angleDeg=%d кидає", (angle) => {
    expect(() => computeBendAllowanceMm(angle, 2.5, 2, 0.4)).toThrowError(/angleDeg/);
  });

  it("невалідний innerRadiusMm (<0) кидає", () => {
    expect(() => computeBendAllowanceMm(90, -1, 2, 0.4)).toThrowError(/innerRadiusMm/);
  });

  it("невалідний thicknessMm (<=0) кидає", () => {
    expect(() => computeBendAllowanceMm(90, 2, 0, 0.4)).toThrowError(/thicknessMm/);
  });

  it("невалідний kFactor (>1) кидає", () => {
    expect(() => computeBendAllowanceMm(90, 2, 2, 1.5)).toThrowError(/kFactor/);
  });
});
