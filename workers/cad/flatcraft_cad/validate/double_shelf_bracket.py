"""Гейт подвійного полицетримача: матеріал, товщина, обидва кути й найменша відстань.

Спільний `validate_export` читає одне поле `bend_angle_deg`, а тут два кути
(90° і 60°), тож кути перевіряє цей гейт. Радіус і матеріал за матрицею
верстата перевіряє спільний гейт, довжину заготовки — `sheet.py`. Діапазон і
крок розмірів — Pydantic-модель.
"""

from __future__ import annotations

import math
from dataclasses import asdict, dataclass
from typing import Any

from flatcraft_cad.validate.bend import load_spec, validate_bend


@dataclass(frozen=True)
class DoubleShelfBracketError:
    """Один елемент 422-detail."""

    code: str
    field: str
    detail: str


def _number(value: Any) -> float | None:
    """Скінченне число або `None` (відсутнє, зіпсоване, `bool`)."""
    if isinstance(value, bool):
        return None
    try:
        number = float(value)
    except (TypeError, ValueError, OverflowError):
        return None
    return number if math.isfinite(number) else None


def allowed_size(value: Any, limits: tuple[int, int, int]) -> float | None:
    """Розмір, якщо він у межах (найменше, найбільше, крок), інакше `None`."""
    number = _number(value)
    low, high, step = limits
    if number is None or not low <= number <= high or number % step != 0:
        return None
    return number


def validate_double_shelf_bracket(
    template_slug: str,
    parameters: dict[str, Any],
    thickness_mm: float,
    material_code: str,
    spec: dict[str, Any] | None = None,
) -> list[DoubleShelfBracketError]:
    """Порожній список — валідно або інший шаблон."""
    if template_slug != "double_shelf_bracket":
        return []

    # Ледачий імпорт: `templates` сам імпортує пакет `validate` (цикл).
    from flatcraft_cad.templates.double_shelf_bracket import (  # noqa: PLC0415
        DOUBLE_SHELF_BRACKET_BENDS,
        DOUBLE_SHELF_BRACKET_DEPTH_MM,
        DOUBLE_SHELF_BRACKET_MATERIALS,
        DOUBLE_SHELF_BRACKET_STRAP_WIDTH_MM,
        DOUBLE_SHELF_BRACKET_THICKNESSES_MM,
        double_shelf_bracket_min_spacing_mm,
    )

    errors: list[DoubleShelfBracketError] = []
    if material_code not in DOUBLE_SHELF_BRACKET_MATERIALS:
        listed = ", ".join(DOUBLE_SHELF_BRACKET_MATERIALS)
        errors.append(
            DoubleShelfBracketError(
                code="MATERIAL_NOT_ALLOWED",
                field="material_code",
                detail=f"Подвійний полицетримач виготовляється лише з: {listed}.",
            )
        )
    if thickness_mm not in DOUBLE_SHELF_BRACKET_THICKNESSES_MM:
        listed_t = ", ".join(f"{t:g}" for t in DOUBLE_SHELF_BRACKET_THICKNESSES_MM)
        errors.append(
            DoubleShelfBracketError(
                code="THICKNESS_NOT_ALLOWED",
                field="thickness_mm",
                detail=f"Оберіть товщину подвійного полицетримача: {listed_t} мм.",
            )
        )
    else:
        for angle in sorted({bend.angle_deg for bend in DOUBLE_SHELF_BRACKET_BENDS}):
            # Матеріал і радіус уже перевірив спільний гейт: тут лише кут.
            for error in validate_bend(
                material_code=None,
                thickness_mm=thickness_mm,
                inner_radius_mm=None,
                angle_deg=angle,
                spec=spec if spec is not None else load_spec(),
            ):
                errors.append(DoubleShelfBracketError(**asdict(error)))

    # Підказка з найменшою відстанню має сенс лише за дозволених ширини й глибини:
    # інакше користувач побачив би відповідь не про те поле, яке зіпсоване.
    width = allowed_size(parameters.get("strap_width_mm"), DOUBLE_SHELF_BRACKET_STRAP_WIDTH_MM)
    depth = allowed_size(parameters.get("shelf_depth_mm"), DOUBLE_SHELF_BRACKET_DEPTH_MM)
    spacing = _number(parameters.get("shelf_spacing_mm"))
    if width is not None and depth is not None and spacing is not None:
        need = double_shelf_bracket_min_spacing_mm(width, depth)
        if spacing < need:
            errors.append(
                DoubleShelfBracketError(
                    code="SHELF_SPACING_TOO_SMALL",
                    field="shelf_spacing_mm",
                    detail=(
                        "Збільшіть відстань між полицями: за смуги "
                        f"{width:g} мм і глибини {depth:g} мм найменша дозволена — {need} мм."
                    ),
                )
            )
    return errors


def validate_export_double_shelf_bracket(
    template_slug: str, parameters: dict[str, Any], thickness_mm: float, material_code: str
) -> list[dict[str, str]]:
    """JSON-готовий список dict-ів для 422-detail (паритет з validate_export)."""
    return [
        asdict(e)
        for e in validate_double_shelf_bracket(
            template_slug, parameters, thickness_mm, material_code
        )
    ]
