"""Гейт меблевої ніжки: матеріал, товщина, чи вміщуються отвори (специфікація §4–§6).

Діапазони розмірів перевіряє Pydantic-модель, радіус і кут — спільний `validate_export`.
"""

from __future__ import annotations

from dataclasses import asdict, dataclass
from typing import Any

from pydantic import ValidationError


@dataclass(frozen=True)
class FurnitureLegError:
    """Один елемент 422-detail."""

    code: str
    field: str
    detail: str


def validate_furniture_leg(
    template_slug: str, parameters: dict[str, Any], thickness_mm: float, material_code: str
) -> list[FurnitureLegError]:
    """Порожній список — валідно або інший шаблон."""
    if template_slug != "furniture_leg":
        return []

    # Ледачий імпорт: `unfold`/`templates` самі імпортують пакет `validate` (цикл).
    from flatcraft_cad.templates.furniture_leg import (  # noqa: PLC0415
        FURNITURE_LEG_MATERIALS,
        FURNITURE_LEG_THICKNESSES_MM,
        FurnitureLegBuildParameters,
    )
    from flatcraft_cad.unfold import (  # noqa: PLC0415
        HoleLayoutError,
        layout_furniture_leg_holes,
    )

    errors: list[FurnitureLegError] = []
    if material_code not in FURNITURE_LEG_MATERIALS:
        errors.append(
            FurnitureLegError(
                code="MATERIAL_NOT_ALLOWED",
                field="material_code",
                detail="Меблева ніжка виготовляється лише з холоднокатаної сталі.",
            )
        )
    if thickness_mm not in FURNITURE_LEG_THICKNESSES_MM:
        listed = ", ".join(f"{t:g}" for t in FURNITURE_LEG_THICKNESSES_MM)
        errors.append(
            FurnitureLegError(
                code="THICKNESS_NOT_ALLOWED",
                field="thickness_mm",
                detail=f"Оберіть товщину меблевої ніжки: {listed} мм.",
            )
        )
        return errors

    try:
        params = FurnitureLegBuildParameters.model_validate(
            {**parameters, "thickness_mm": thickness_mm}
        )
    except ValidationError:
        return errors  # 422 із назвою поля дасть гейт типів або побудова тієї самої моделі

    try:
        layout_furniture_leg_holes(
            plate_length_mm=params.plate_length_mm,
            width_mm=params.width_mm,
            thickness_mm=params.thickness_mm,
            bend_radius_mm=params.bend_radius_mm,
            hole_rows=params.hole_rows,
            hole_cols=params.hole_cols,
        )
    except HoleLayoutError as exc:
        errors.append(FurnitureLegError(code="HOLES_DO_NOT_FIT", field=exc.field, detail=str(exc)))
    return errors


def validate_export_furniture_leg(
    template_slug: str, parameters: dict[str, Any], thickness_mm: float, material_code: str
) -> list[dict[str, str]]:
    """JSON-готовий список dict-ів для 422-detail (паритет з validate_export)."""
    return [
        asdict(e)
        for e in validate_furniture_leg(template_slug, parameters, thickness_mm, material_code)
    ]
