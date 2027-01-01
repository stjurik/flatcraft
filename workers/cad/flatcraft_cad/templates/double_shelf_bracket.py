"""Подвійний полицетримач — одна смуга з вісьмома гибами (docs/parts/double_shelf_bracket.md).

Смуга зверху вниз: кінець на стіні, полиця, носик, підкіс назад до стіни,
ділянка на стіні, друга полиця, носик, підкіс, кінець на стіні.

Перший шаблон із двома різними кутами гибу (90° і 60°), тому поля
`bend_angle_deg` тут немає: кут і напрям кожного гибу — у `bends`.
Користувач задає ширину смуги, відстань між полицями, глибину й товщину;
решта — похідні або сталі.
"""

from __future__ import annotations

import math
from typing import Any, Final, Literal

import cadquery as cq
from pydantic import (
    BaseModel,
    ConfigDict,
    Field,
    computed_field,
    field_validator,
    model_validator,
)

from flatcraft_cad.templates.base import Template
from flatcraft_cad.validate.bend import load_spec

DOUBLE_SHELF_BRACKET_THICKNESSES_MM: Final[tuple[float, ...]] = (2.0, 2.5, 3.0)
DOUBLE_SHELF_BRACKET_MATERIALS: Final[tuple[str, ...]] = (
    "cold_rolled_steel",
    "hot_rolled_steel",
    "stainless_304",
    "stainless_430",
)

# Дозволені розміри: (найменше, найбільше, крок). Ті самі межі читає гейт.
DOUBLE_SHELF_BRACKET_STRAP_WIDTH_MM: Final = (20, 35, 5)
DOUBLE_SHELF_BRACKET_SPACING_MM: Final = (200, 400, 20)
DOUBLE_SHELF_BRACKET_DEPTH_MM: Final = (150, 350, 25)

NOSE_MM: Final[float] = 20.0
CORNER_RADIUS_MM: Final[float] = 2.0
WALL_HOLE_DIAMETER_MM: Final[float] = 5.5
SHELF_HOLE_DIAMETER_MM: Final[float] = 3.5
# Підкіс стоїть під 60° до стіни, тобто під 30° до полиці.
TAN_30: Final[float] = math.tan(math.radians(30))


class DoubleShelfBracketBend(BaseModel):
    """Один гиб: кут і напрям (якщо кімнатна грань смуги дивиться вгору)."""

    model_config = ConfigDict(frozen=True)

    angle_deg: Literal[60, 90]
    direction: Literal["up", "down"]


def _bend(angle_deg: Literal[60, 90], direction: Literal["up", "down"]) -> DoubleShelfBracketBend:
    return DoubleShelfBracketBend(angle_deg=angle_deg, direction=direction)


# Обидві полиці однакові: стіна→полиця, полиця→носик, носик→підкіс, підкіс→стіна.
_ONE_SHELF_BENDS: Final = (_bend(90, "up"), _bend(90, "down"), _bend(60, "down"), _bend(60, "up"))
DOUBLE_SHELF_BRACKET_BENDS: Final[tuple[DoubleShelfBracketBend, ...]] = (
    *_ONE_SHELF_BENDS,
    *_ONE_SHELF_BENDS,
)


def double_shelf_bracket_bend_radius_mm(
    thickness_mm: float, spec: dict[str, Any] | None = None
) -> float:
    """Найменший дозволений внутрішній радіус для товщини — з `bend-machine-esi.yaml`."""
    for row in (spec if spec is not None else load_spec())["capability_matrix"]:
        if row["thickness_mm"] == thickness_mm:
            return float(min(row["allowed_inner_radius_mm"]))
    raise ValueError(f"thickness_mm={thickness_mm} is not in the bend machine matrix")


def double_shelf_bracket_min_spacing_mm(strap_width_mm: float, shelf_depth_mm: float) -> int:
    """Найменша відстань між полицями, за якої на стіні між ними вміщуються два отвори.

    Товщини у формулі навмисно немає: інакше зміна листа робила б уже вибрані
    розміри забороненими.
    """
    step = DOUBLE_SHELF_BRACKET_SPACING_MM[2]
    return math.ceil((NOSE_MM + shelf_depth_mm * TAN_30 + 4 * strap_width_mm) / step) * step


def double_shelf_bracket_drop_mm(shelf_depth_mm: float, thickness_mm: float) -> float:
    """V — від верху полиці вниз до кута, де підкіс торкається стіни."""
    return NOSE_MM + (shelf_depth_mm - 2 * thickness_mm) * TAN_30


def double_shelf_bracket_flats_mm(
    *,
    strap_width_mm: float,
    shelf_spacing_mm: float,
    shelf_depth_mm: float,
    thickness_mm: float,
    bend_radius_mm: float,
) -> tuple[float, ...]:
    """Дев'ять плоских ділянок зверху вниз (без гибів) — одне джерело для розгортки,
    моделі й гейта габариту."""
    t, r, depth = thickness_mm, bend_radius_mm, shelf_depth_mm
    q = t + r  # від зовнішнього кута до початку гибу 90°
    s = (t + r) * TAN_30  # те саме для 60°
    shelf = depth - 2 * q
    nose = NOSE_MM - q - s
    strut = (2 * depth - t) * TAN_30 - 2 * s
    wall = shelf_spacing_mm - double_shelf_bracket_drop_mm(depth, t) - r - s
    end = 2 * strap_width_mm
    return (end - r, shelf, nose, strut, wall, shelf, nose, strut, end - s)


class DoubleShelfBracketBuildParameters(BaseModel):
    """Параметри тримача. Глибина — від стіни до переду носика, відстань — між
    верхніми площинами полиць."""

    model_config = ConfigDict(frozen=True, populate_by_name=True)

    strap_width_mm: float = Field(
        ge=DOUBLE_SHELF_BRACKET_STRAP_WIDTH_MM[0],
        le=DOUBLE_SHELF_BRACKET_STRAP_WIDTH_MM[1],
        multiple_of=DOUBLE_SHELF_BRACKET_STRAP_WIDTH_MM[2],
        description="b — ширина смуги.",
    )
    shelf_spacing_mm: float = Field(
        ge=DOUBLE_SHELF_BRACKET_SPACING_MM[0],
        le=DOUBLE_SHELF_BRACKET_SPACING_MM[1],
        multiple_of=DOUBLE_SHELF_BRACKET_SPACING_MM[2],
        description="H — відстань між полицями.",
    )
    shelf_depth_mm: float = Field(
        ge=DOUBLE_SHELF_BRACKET_DEPTH_MM[0],
        le=DOUBLE_SHELF_BRACKET_DEPTH_MM[1],
        multiple_of=DOUBLE_SHELF_BRACKET_DEPTH_MM[2],
        description="D — глибина полиці.",
    )
    thickness_mm: float = Field(description="Товщина листа.")

    @field_validator("thickness_mm")
    @classmethod
    def _thickness_in_allowed_set(cls, value: float) -> float:
        if value not in DOUBLE_SHELF_BRACKET_THICKNESSES_MM:
            raise ValueError(
                "thickness_mm must be one of "
                f"{list(DOUBLE_SHELF_BRACKET_THICKNESSES_MM)}; got {value}"
            )
        return value

    @model_validator(mode="after")
    def _spacing_fits_two_wall_holes(self) -> DoubleShelfBracketBuildParameters:
        """Дублює гейт навмисно: модель викликають і напряму, без сервера."""
        need = double_shelf_bracket_min_spacing_mm(self.strap_width_mm, self.shelf_depth_mm)
        if self.shelf_spacing_mm < need:
            raise ValueError(
                f"shelf_spacing_mm must be at least {need} for "
                f"strap_width_mm={self.strap_width_mm:g}, shelf_depth_mm={self.shelf_depth_mm:g}"
            )
        return self

    # Похідні поля: значення з запиту модель відкидає, клієнт їх не задає.
    @computed_field  # type: ignore[prop-decorator]
    @property
    def bend_radius_mm(self) -> float:
        return double_shelf_bracket_bend_radius_mm(self.thickness_mm)

    @computed_field  # type: ignore[prop-decorator]
    @property
    def bends(self) -> tuple[DoubleShelfBracketBend, ...]:
        """Вісім гибів зверху вниз."""
        return DOUBLE_SHELF_BRACKET_BENDS

    @property
    def flats_mm(self) -> tuple[float, ...]:
        return double_shelf_bracket_flats_mm(
            strap_width_mm=self.strap_width_mm,
            shelf_spacing_mm=self.shelf_spacing_mm,
            shelf_depth_mm=self.shelf_depth_mm,
            thickness_mm=self.thickness_mm,
            bend_radius_mm=self.bend_radius_mm,
        )

    @property
    def finished_height_mm(self) -> float:
        """Від верхнього до нижнього кінця смуги на стіні."""
        drop = double_shelf_bracket_drop_mm(self.shelf_depth_mm, self.thickness_mm)
        return self.shelf_spacing_mm + drop + 4 * self.strap_width_mm


def build_double_shelf_bracket(params: DoubleShelfBracketBuildParameters) -> cq.Workplane:
    """3D-модель: профіль збоку у площині XY, видавлений на ширину смуги по Z.

    X — від стіни в кімнату, Y — вгору. Профіль «згинається» з тих самих плоских
    ділянок, що йдуть у розгортку: ідемо смугою зверху вниз і ведемо дві грані —
    кімнатну й тильну. Якби формули ділянок були хибні, смуга не повернулась би
    до стіни. Отвори, як і в інших шаблонах, лише у розгортці.
    """
    t, r = params.thickness_mm, params.bend_radius_mm
    flats = params.flats_mm

    # Кожен крок грані: (кінець,) — відрізок, (середина, кінець) — дуга.
    room: list[tuple[cq.Vector, ...]] = []
    back: list[tuple[cq.Vector, ...]] = []
    # heading — куди йде смуга, градуси; −90° — вниз. Кімнатна грань — ліворуч від ходу.
    heading = -90.0
    room_start = cq.Vector(t, params.finished_height_mm, 0)

    def left(angle_deg: float) -> cq.Vector:
        a = math.radians(angle_deg + 90)
        return cq.Vector(math.cos(a), math.sin(a), 0)

    back_start = room_start - left(heading) * t
    p = room_start
    for i, flat in enumerate(flats):
        a = math.radians(heading)
        p = p + cq.Vector(math.cos(a), math.sin(a), 0) * flat
        room.append((p,))
        back.append((p - left(heading) * t,))
        if i == len(params.bends):
            break
        bend = params.bends[i]
        # UP — до кімнатної грані (поворот ліворуч): вона внутрішня, радіус R.
        sign = 1 if bend.direction == "up" else -1
        center = p + left(heading) * r if sign > 0 else p - left(heading) * (t + r)
        r_room, r_back = (r, t + r) if sign > 0 else (t + r, r)
        middle = heading + sign * bend.angle_deg / 2
        heading += sign * bend.angle_deg
        room.append(
            (center - left(middle) * (sign * r_room), center - left(heading) * (sign * r_room))
        )
        back.append(
            (center - left(middle) * (sign * r_back), center - left(heading) * (sign * r_back))
        )
        p = room[-1][-1]

    edges: list[cq.Edge] = []
    for start, face in ((room_start, room), (back_start, back)):
        here = start
        for step in face:
            if len(step) == 1:
                edges.append(cq.Edge.makeLine(here, step[0]))
            else:
                edges.append(cq.Edge.makeThreePointArc(here, step[0], step[1]))
            here = step[-1]
    edges.append(cq.Edge.makeLine(room_start, back_start))
    edges.append(cq.Edge.makeLine(room[-1][-1], back[-1][-1]))
    (wire,) = cq.Wire.combine(edges)
    solid = cq.Solid.extrudeLinear(wire, [], cq.Vector(0, 0, params.strap_width_mm))
    return cq.Workplane("XY").newObject([solid])


class DoubleShelfBracketTemplate(Template[DoubleShelfBracketBuildParameters]):
    """Адаптер шаблону. У `registry.py` його додасть частина 2, разом із сайтом."""

    name = "double_shelf_bracket"

    def build(self, params: DoubleShelfBracketBuildParameters) -> cq.Workplane:
        return build_double_shelf_bracket(params)
