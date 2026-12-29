"""Гейт полицетримача простого: матеріал і товщина (специфікація §6).

Діапазон/крок `leg_mm` перевіряє Pydantic-модель, радіус/кут — спільний
`validate_export` (bend.py). Геометрія (ширина поличок, отвори) гарантовано
валідна для будь-якого дозволеного (leg_mm, thickness_mm, material_code) —
`test_технологія_дозволяє_кожну_комбінацію_матеріалу_й_товщини` у приймальному
тесті, тож окремого гейта «отвір — гиб»/«полиця після гибу» тут немає.
"""

from __future__ import annotations

from dataclasses import asdict, dataclass
from typing import Any


@dataclass(frozen=True)
class SimpleShelfBracketError:
    """Один елемент 422-detail."""

    code: str
    field: str
    detail: str


def validate_simple_shelf_bracket(
    template_slug: str, parameters: dict[str, Any], thickness_mm: float, material_code: str
) -> list[SimpleShelfBracketError]:
    """Порожній список — валідно або інший шаблон."""
    if template_slug != "simple_shelf_bracket":
        return []

    # Ледачий імпорт: `templates` сам імпортує пакет `validate` (цикл).
    from flatcraft_cad.templates.simple_shelf_bracket import (  # noqa: PLC0415
        SIMPLE_SHELF_BRACKET_MATERIALS,
        SIMPLE_SHELF_BRACKET_THICKNESSES_MM,
    )

    _ = parameters
    errors: list[SimpleShelfBracketError] = []
    if material_code not in SIMPLE_SHELF_BRACKET_MATERIALS:
        listed = ", ".join(SIMPLE_SHELF_BRACKET_MATERIALS)
        errors.append(
            SimpleShelfBracketError(
                code="MATERIAL_NOT_ALLOWED",
                field="material_code",
                detail=f"Полицетримач простий виготовляється лише з: {listed}.",
            )
        )
    if thickness_mm not in SIMPLE_SHELF_BRACKET_THICKNESSES_MM:
        listed_t = ", ".join(f"{t:g}" for t in SIMPLE_SHELF_BRACKET_THICKNESSES_MM)
        errors.append(
            SimpleShelfBracketError(
                code="THICKNESS_NOT_ALLOWED",
                field="thickness_mm",
                detail=f"Оберіть товщину полицетримача: {listed_t} мм.",
            )
        )
    return errors


def validate_export_simple_shelf_bracket(
    template_slug: str, parameters: dict[str, Any], thickness_mm: float, material_code: str
) -> list[dict[str, str]]:
    """JSON-готовий список dict-ів для 422-detail (паритет з validate_export)."""
    return [
        asdict(e)
        for e in validate_simple_shelf_bracket(
            template_slug, parameters, thickness_mm, material_code
        )
    ]
