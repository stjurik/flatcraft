"""Полицетримач простий — діагональний кронштейн (docs/parts/simple_shelf_bracket.md).

Геометрія (профіль у XY, extrude по Z = flange_width_mm):
- діагональна смуга (гусет) стоїть ребром до стіни: лежить у площині XY,
  товщина t — уздовж Z;
- дві кріпильні полички на кінцях гусета відігнуті на 90° "down" — їхня
  площина перпендикулярна гусету, вони виступають уздовж Z на
  `flange_width_mm`.

Користувач задає лише `leg_mm` і `thickness_mm`; ширина смуги, ширина
поличок, радіус гибу й діаметр отворів — похідні (§3 специфікації).
"""

from __future__ import annotations

import math
from typing import Literal

import cadquery as cq
from pydantic import BaseModel, ConfigDict, Field, computed_field, field_validator

from flatcraft_cad.templates.base import Template
from flatcraft_cad.validate.bend import load_spec

# §6 специфікації: товщини й матеріали, доступні для цієї деталі.
SIMPLE_SHELF_BRACKET_THICKNESSES_MM: tuple[float, ...] = (1.0, 1.5, 2.0, 2.5, 3.0)
SIMPLE_SHELF_BRACKET_MATERIALS: tuple[str, ...] = (
    "cold_rolled_steel",
    "hot_rolled_steel",
    "stainless_304",
    "stainless_430",
)


def simple_shelf_bracket_bend_radius_mm(thickness_mm: float) -> float:
    """Найменший дозволений внутрішній радіус для товщини — з `bend-machine-esi.yaml`."""
    for row in load_spec()["capability_matrix"]:
        if row["thickness_mm"] == thickness_mm:
            return float(min(row["allowed_inner_radius_mm"]))
    raise ValueError(f"thickness_mm={thickness_mm} is not in the bend machine matrix")


def simple_shelf_bracket_strap_width_mm(leg_mm: float) -> float:
    """w = ceil(44% катета, нагору до кратного 5)."""
    return math.ceil(leg_mm * 44 / 500) * 5


def simple_shelf_bracket_flange_width_mm(leg_mm: float, thickness_mm: float) -> float:
    """Постанова: 30 мм при катеті > 200; інакше 25 мм при t ≥ 2.5, інакше 20 мм."""
    if leg_mm > 200:
        return 30.0
    if thickness_mm >= 2.5:
        return 25.0
    return 20.0


def simple_shelf_bracket_hole_diameter_mm(leg_mm: float) -> float:
    return 4.5 if leg_mm > 200 else 3.5


class SimpleShelfBracketBendSpec(BaseModel):
    """Напрям гибу кронштейна — лише 'down' (обидва гиби в один бік).

    Окремий від спільного `BendSpec` (up/down) з тієї ж причини, що й
    `FurnitureLegBendSpec`: інший напрям дав би геометрично іншу деталь, тож
    креслення суперечило б 3D-моделі.
    """

    model_config = ConfigDict(frozen=True)

    direction: Literal["down"] = Field(default="down", description="Напрям згину: лише 'down'.")


class SimpleShelfBracketBuildParameters(BaseModel):
    """Параметри полицетримача. `leg_mm` — зовнішній катет (§Архітектор п.3)."""

    model_config = ConfigDict(frozen=True, populate_by_name=True)

    leg_mm: float = Field(
        ge=100, le=300, multiple_of=5, description="L — катет (зовнішній розмір)."
    )
    thickness_mm: float = Field(description="Товщина листа.")
    bend_angle_deg: Literal[90] = Field(default=90, description="Лише 90°.")
    bends: tuple[SimpleShelfBracketBendSpec, SimpleShelfBracketBendSpec] = Field(
        default=(SimpleShelfBracketBendSpec(), SimpleShelfBracketBendSpec()),
        description="Напрям гибів: [стіна, дошка]; обидва 'down'.",
    )

    @field_validator("thickness_mm")
    @classmethod
    def _thickness_in_allowed_set(cls, value: float) -> float:
        if value not in SIMPLE_SHELF_BRACKET_THICKNESSES_MM:
            raise ValueError(
                "thickness_mm must be one of "
                f"{list(SIMPLE_SHELF_BRACKET_THICKNESSES_MM)}; got {value}"
            )
        return value

    @computed_field  # type: ignore[prop-decorator]
    @property
    def bend_radius_mm(self) -> float:
        """Похідне поле: гейти й PDF читають його з `model_dump()` як звичайний параметр."""
        return simple_shelf_bracket_bend_radius_mm(self.thickness_mm)

    @computed_field  # type: ignore[prop-decorator]
    @property
    def strap_width_mm(self) -> float:
        return simple_shelf_bracket_strap_width_mm(self.leg_mm)

    @computed_field  # type: ignore[prop-decorator]
    @property
    def flange_width_mm(self) -> float:
        return simple_shelf_bracket_flange_width_mm(self.leg_mm, self.thickness_mm)

    @computed_field  # type: ignore[prop-decorator]
    @property
    def hole_diameter_mm(self) -> float:
        return simple_shelf_bracket_hole_diameter_mm(self.leg_mm)


def build_simple_shelf_bracket(params: SimpleShelfBracketBuildParameters) -> cq.Workplane:
    """Збирає 3D-модель: гусет (діагональна смуга, площина XY) union 2 поличок.

    Координати — ті самі, що в розгортці (§4 специфікації): X від стіни,
    Y вгору, корінь кута «стіна—дошка» у (0, 0). Гусет лежить у площині XY
    (товщина t — уздовж Z); поличка, зігнута на 90°, стає плитою, що
    виступає уздовж Z на `flange_width_mm`.

    Спрощення (як у `furniture_leg`/`z_bracket`): гусет і поличка — прості
    box-and-polygon union'и без точного fillet'у радіуса гибу; об'єм — для
    довідкового прев'ю, не для BOM (той рахується з розгортки).
    """
    leg = params.leg_mm
    t = params.thickness_mm
    r = params.bend_radius_mm
    s = t + r
    edge = params.strap_width_mm * math.sqrt(2)
    f = params.flange_width_mm

    # Гусет — розширений до стін/дошки (замість зупинки на `s`), щоб
    # торкатися поличок без зазору: 6-кутник = діагональна смуга між двома
    # "кроковими" трикутниками + 2 прямокутники s×edge на кінцях.
    gusset_pts = (
        (0.0, -leg),
        (0.0, edge - leg),
        (s, edge - leg),
        (leg - edge, -s),
        (leg - edge, 0.0),
        (leg, 0.0),
        (leg, -s),
        (s, -leg),
    )
    gusset_wp = cq.Workplane("XY").moveTo(*gusset_pts[0])
    for pt in gusset_pts[1:]:
        gusset_wp = gusset_wp.lineTo(*pt)
    gusset = gusset_wp.close().extrude(t)

    wall_flange = (
        cq.Workplane("XY")
        .workplane(offset=t)
        .moveTo(0.0, -leg)
        .rect(t, edge, centered=False)
        .extrude(f - t)
    )
    board_flange = (
        cq.Workplane("XY")
        .workplane(offset=t)
        .moveTo(leg - edge, -s)
        .rect(edge, t, centered=False)
        .extrude(f - t)
    )
    return gusset.union(wall_flange).union(board_flange)


class SimpleShelfBracketTemplate(Template[SimpleShelfBracketBuildParameters]):
    """Адаптер шаблону — slug збігається із seed.ts."""

    name = "simple_shelf_bracket"

    def build(self, params: SimpleShelfBracketBuildParameters) -> cq.Workplane:
        return build_simple_shelf_bracket(params)
