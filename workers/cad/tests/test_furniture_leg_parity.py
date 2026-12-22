"""Паритет ніжки TS ↔ Python: отвори, коди відмов, габарит розгортки.

Фікстуру `fixtures/furniture_leg_holes.json` рахує Python; цей тест звіряє її з кодом
воркера, а `packages/cad-engine/src/geometry/furniture-leg.test.ts` — з кодом сайту.
Перегенерувати після свідомої зміни розкладки (з `workers/cad`):
`uv run python -m tests.test_furniture_leg_parity`.
"""

import json
from itertools import product
from pathlib import Path
from typing import Any

from flatcraft_cad.k_factor import compute_k_factor
from flatcraft_cad.templates.furniture_leg import (
    FURNITURE_LEG_THICKNESSES_MM,
    FurnitureLegBuildParameters,
)
from flatcraft_cad.unfold import HoleLayoutError, unfold_furniture_leg_with_holes

FIXTURE = Path(__file__).parent / "fixtures" / "furniture_leg_holes.json"


def _case(plate: float, width: float, t: float, rows: int, cols: int) -> dict[str, Any]:
    params = FurnitureLegBuildParameters(
        plate_length_mm=plate,
        height_mm=100,
        foot_length_mm=35,
        width_mm=width,
        thickness_mm=t,
        hole_rows=rows,
        hole_cols=cols,
    )
    case: dict[str, Any] = {
        "plate_length_mm": plate,
        "width_mm": width,
        "thickness_mm": t,
        "hole_rows": rows,
        "hole_cols": cols,
        "bend_radius_mm": params.bend_radius_mm,
    }
    k = compute_k_factor(
        material_code="cold_rolled_steel", thickness_mm=t, inner_radius_mm=params.bend_radius_mm
    )
    try:
        unfolded = unfold_furniture_leg_with_holes(params, k_factor=k)
    except HoleLayoutError as exc:
        return {**case, "error_field": exc.field}
    return {
        **case,
        "holes": [[round(h.x_mm, 6), round(h.y_mm, 6)] for h in unfolded.holes],
        "length_mm": round(unfolded.length_mm, 6),
    }


def build_cases() -> list[dict[str, Any]]:
    return [
        _case(*combo)
        for combo in product(
            (50.0, 70.0, 200.0),
            (30.0, 49.9, 50.0, 120.0),
            FURNITURE_LEG_THICKNESSES_MM,
            (1, 2, 3),
            (1, 2, 3),
        )
    ]


def test_fixture_matches_worker() -> None:
    assert json.loads(FIXTURE.read_text(encoding="utf-8")) == build_cases()


def test_fixture_covers_refusals() -> None:
    # `plate_length_mm` у межах A ≥ 50 мм недосяжне: найгірший випадок (t=5) потребує 41 мм.
    fields = {c.get("error_field") for c in build_cases()}
    assert fields == {None, "hole_rows", "hole_cols"}


if __name__ == "__main__":
    body = ",\n".join(json.dumps(c) for c in build_cases())
    FIXTURE.write_text(f"[\n{body}\n]\n", encoding="utf-8")
