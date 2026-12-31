import { describe, expect, it } from "vitest";

import {
  buildSimpleShelfBracketStrapCommands,
  SIMPLE_SHELF_BRACKET_THICKNESSES_MM,
  simpleShelfBracketBendRadiusMm,
  simpleShelfBracketEdgeMm,
  simpleShelfBracketFlangeWidthMm,
  simpleShelfBracketHoleCenters,
  simpleShelfBracketHoleDiameterMm,
} from "./simple-shelf-bracket.js";

const LEGS = Array.from({ length: 41 }, (_, i) => 100 + 5 * i);

describe("полицетримач простий: 3D-прев'ю", () => {
  it("контур смуги симетричний відносно бісектриси кута", () => {
    const points = buildSimpleShelfBracketStrapCommands(200, 2, 1).flatMap((c) =>
      "x" in c ? [[c.x, c.y] as const] : [],
    );
    const key = ([x, y]: readonly [number, number]) => `${x.toFixed(6)}:${y.toFixed(6)}`;
    // Дзеркало відносно y = −x міняє стіну з дошкою. `+ 0` прибирає −0.
    const mirrored = points.map(([x, y]) => key([-y + 0, -x + 0]));
    expect(points).toHaveLength(8);
    expect(mirrored.sort()).toEqual(points.map(([x, y]) => key([x + 0, y + 0])).sort());
  });

  it("контрольний приклад: отвір за 8.5 мм від вільного краю, через третини полички", () => {
    const holes = simpleShelfBracketHoleCenters(200, 2, 1);
    const edge = 90 * Math.SQRT2;
    expect(holes.map((h) => h.flange)).toEqual(["wall", "wall", "board", "board"]);
    for (const { position } of holes) expect(20 - position[2]).toBeCloseTo(8.5, 9);
    expect(holes[0]?.position[1]).toBeCloseTo(edge / 3 - 200, 9);
    expect(holes[1]?.position[1]).toBeCloseTo((2 * edge) / 3 - 200, 9);
    expect(holes[2]?.position[0]).toBeCloseTo(200 - edge / 3, 9);
    expect(holes[3]?.position[0]).toBeCloseTo(200 - (2 * edge) / 3, 9);
  });

  it("лист 3 мм, катет 200: отвір зсунуто до вільного краю", () => {
    // Від початку гибу: 2.5·3 + 2.5 + 3.5/2 = 11.75 замість середини 9.75.
    expect(simpleShelfBracketHoleCenters(200, 3, 2.5)[0]?.position[2]).toBeCloseTo(17.25, 9);
  });

  it("отвори лежать на поличці для кожного дозволеного поєднання", () => {
    for (const t of SIMPLE_SHELF_BRACKET_THICKNESSES_MM) {
      const r = simpleShelfBracketBendRadiusMm(t);
      if (r === null) throw new Error(`немає радіуса для ${t} мм`);
      for (const leg of LEGS) {
        const flange = simpleShelfBracketFlangeWidthMm(leg, t);
        const radius = simpleShelfBracketHoleDiameterMm(leg) / 2;
        for (const { position } of simpleShelfBracketHoleCenters(leg, t, r)) {
          expect(flange - position[2] - radius).toBeGreaterThanOrEqual(2 * t - 1e-9);
        }
        expect(simpleShelfBracketEdgeMm(leg)).toBeLessThan(leg);
      }
    }
  });

  it("товщина не для цієї деталі → радіуса немає, навіть якщо вона є в матриці", () => {
    expect([1.8, 4, 0.5].map((t) => simpleShelfBracketBendRadiusMm(t))).toEqual([null, null, null]);
  });
});
