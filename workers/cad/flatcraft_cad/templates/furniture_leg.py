"""Меблева ніжка — C-профіль (`docs/parts/furniture_leg.md`).

Координати профілю у XY-площині (extrude по Z = width_mm):
- вертикальна стінка H: x ∈ [0, t], y ∈ [0, height]
- опорна лапка B (низ):  x ∈ [0, foot_length], y ∈ [0, t]
- монтажна пластина A (верх, з отворами): x ∈ [0, plate_length], y ∈ [height - t, height]

Радіус гиба користувач не задає: він завжди найменший дозволений для товщини
(§2 специфікації). Контракт параметрів збігається з
`packages/types/src/templates/furniture-leg.ts`.
"""

from typing import Literal

import cadquery as cq
from pydantic import BaseModel, ConfigDict, Field, computed_field, field_validator

from flatcraft_cad.templates.base import Template
from flatcraft_cad.validate.bend import load_spec

# §6 специфікації: інші товщини й матеріали у v1 не пропонуються.
FURNITURE_LEG_THICKNESSES_MM: tuple[float, ...] = (2.0, 3.0, 4.0, 5.0)
FURNITURE_LEG_MATERIALS: tuple[str, ...] = ("cold_rolled_steel",)
FURNITURE_LEG_HOLE_DIAMETER_MM = 4.0


def furniture_leg_bend_radius_mm(thickness_mm: float) -> float:
    """Найменший дозволений внутрішній радіус для товщини — з `bend-machine-esi.yaml`."""
    for row in load_spec()["capability_matrix"]:
        if row["thickness_mm"] == thickness_mm:
            return float(min(row["allowed_inner_radius_mm"]))
    raise ValueError(f"thickness_mm={thickness_mm} is not in the bend machine matrix")


class FurnitureLegBendSpec(BaseModel):
    """Напрям гибу ніжки — лише 'down' (§2 специфікації). Окремий від спільного
    `BendSpec` (up/down): різні напрями означали б Z-профіль, а деталь — C-профіль,
    тож креслення суперечило б 3D-моделі. Той самий прийом, що й `EnclosedShelfBendSpec`.
    """

    model_config = ConfigDict(frozen=True)

    direction: Literal["down"] = Field(default="down", description="Напрям згину: лише 'down'.")


class FurnitureLegBuildParameters(BaseModel):
    """Параметри меблевої ніжки. A / H / B — зовнішні габарити (§8 специфікації)."""

    model_config = ConfigDict(frozen=True, populate_by_name=True)

    plate_length_mm: float = Field(ge=50, le=200, description="A — монтажна пластина.")
    height_mm: float = Field(ge=50, le=250, description="H — висота ніжки.")
    foot_length_mm: float = Field(ge=30, le=150, description="B — опорна лапка.")
    width_mm: float = Field(ge=30, le=120, description="C — ширина (= довжина гибу).")
    thickness_mm: float = Field(description="Товщина листа.")
    hole_rows: int = Field(ge=0, le=3, description="Рядів отворів уздовж пластини A.")
    hole_cols: int = Field(ge=0, le=3, description="Колонок отворів уздовж ширини C.")
    bend_angle_deg: Literal[90] = Field(default=90, description="Лише 90°.")
    bends: tuple[FurnitureLegBendSpec, FurnitureLegBendSpec] = Field(
        default=(FurnitureLegBendSpec(), FurnitureLegBendSpec()),
        description="Напрям гибів: [пластина→стінка, стінка→лапка]; обидва в один бік.",
    )

    @field_validator("thickness_mm")
    @classmethod
    def _thickness_in_allowed_set(cls, value: float) -> float:
        if value not in FURNITURE_LEG_THICKNESSES_MM:
            raise ValueError(
                f"thickness_mm must be one of {list(FURNITURE_LEG_THICKNESSES_MM)}; got {value}"
            )
        return value

    @computed_field  # type: ignore[prop-decorator]
    @property
    def bend_radius_mm(self) -> float:
        """Похідне поле: гейти й PDF читають його з `model_dump()` як звичайний параметр."""
        return furniture_leg_bend_radius_mm(self.thickness_mm)


def build_furniture_leg(params: FurnitureLegBuildParameters) -> cq.Workplane:
    """Збирає 3D-модель із трьох плит. Отвори, як і в інших шаблонах, лише у розгортці."""
    t, h, c = params.thickness_mm, params.height_mm, params.width_mm

    def plate(x: float, y: float) -> cq.Workplane:
        return cq.Workplane("XY").box(x, y, c, centered=(False, False, False))

    return (
        plate(t, h)
        .union(plate(params.foot_length_mm, t))
        .union(plate(params.plate_length_mm, t).translate((0, h - t, 0)))
    )


class FurnitureLegTemplate(Template[FurnitureLegBuildParameters]):
    """Адаптер шаблону — slug збігається з seed.ts."""

    name = "furniture_leg"

    def build(self, params: FurnitureLegBuildParameters) -> cq.Workplane:
        return build_furniture_leg(params)
