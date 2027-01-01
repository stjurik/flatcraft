"""Розкладка підписів уздовж довгої вузької смуги (Подвійний полицетримач).

Смуга до 1851 × 35 мм на аркуші має кілька міліметрів заввишки, а сусідні гиби
біля носика стоять за 2–5 мм один від одного. Тому підписи гибів рознесено
по черзі над і під смугою з виносками, а підпис отвору ставиться навпроти
найближчої виноски. Pure-функція: відсутність накладань перевіряє тест на всіх
дозволених розмірах. Усі координати — мм аркуша.
"""

from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass
from typing import Final, Literal

BEND_FONT_PT: Final[float] = 7.0
HOLE_FONT_PT: Final[float] = 6.0
_PT_MM: Final[float] = 25.4 / 72
_LEADER_MM: Final[float] = 7.0
_LINE_STEP_MM: Final[float] = 3.2
_GAP_MM: Final[float] = 1.2
_PAGE_MARGIN_MM: Final[tuple[float, float]] = (8.0, 289.0)

TextWidthMm = Callable[[str, float], float]
"""(текст, кегль у pt) → ширина в мм."""


@dataclass(frozen=True)
class TextBox:
    """Рядок тексту: центр по X, базова лінія, ширина; висота — за кеглем."""

    text: str
    font_pt: float
    center_x_mm: float
    baseline_mm: float
    width_mm: float

    @property
    def rect(self) -> tuple[float, float, float, float]:
        """(x0, y0, x1, y1) з виступами літер під базову лінію."""
        height = self.font_pt * _PT_MM
        return (
            self.center_x_mm - self.width_mm / 2,
            self.baseline_mm - 0.22 * height,
            self.center_x_mm + self.width_mm / 2,
            self.baseline_mm + 0.78 * height,
        )


@dataclass(frozen=True)
class BendCallout:
    x_mm: float
    leader_y_mm: tuple[float, float]
    lines: tuple[TextBox, ...]


@dataclass(frozen=True)
class StripLayout:
    scale: float
    x0_mm: float
    y0_mm: float
    """Нижній лівий кут смуги."""
    bends: tuple[BendCallout, ...]
    holes: tuple[TextBox, ...]


def _bend_side(index: int) -> Literal[1, -1]:
    """+1 — над смугою, −1 — під нею; сусідні гиби завжди по різні боки."""
    return 1 if index % 2 == 0 else -1


def layout_strip_callouts(
    *,
    length_mm: float,
    width_mm: float,
    bends: tuple[tuple[float, tuple[str, ...]], ...],
    holes: tuple[tuple[float, str], ...],
    x0_mm: float,
    drawn_length_mm: float,
    center_y_mm: float,
    text_width_mm: TextWidthMm,
) -> StripLayout:
    """`bends` — (позиція, рядки підпису), `holes` — (позиція, підпис), від лівого краю."""
    scale = drawn_length_mm / length_mm
    half = width_mm * scale / 2
    line_h = BEND_FONT_PT * _PT_MM

    callouts = []
    for i, (position, texts) in enumerate(bends):
        side = _bend_side(i)
        x = x0_mm + position * scale
        edge = center_y_mm + side * half
        end = edge + side * _LEADER_MM
        # Над смугою перший рядок — верхній, під смугою — найближчий до виноски.
        first = (
            end + 0.8 + (len(texts) - 1) * _LINE_STEP_MM if side > 0 else end - 0.6 - 0.78 * line_h
        )
        widths = [text_width_mm(text, BEND_FONT_PT) for text in texts]
        widest = max(widths)
        center = min(
            max(x, _PAGE_MARGIN_MM[0] + widest / 2),
            _PAGE_MARGIN_MM[1] - widest / 2,
        )
        callouts.append(
            BendCallout(
                x_mm=x,
                leader_y_mm=(edge, end),
                lines=tuple(
                    TextBox(text, BEND_FONT_PT, center, first - n * _LINE_STEP_MM, width)
                    for n, (text, width) in enumerate(zip(texts, widths, strict=True))
                ),
            )
        )

    hole_boxes = []
    for position, text in holes:
        nearest = min(range(len(bends)), key=lambda i: abs(bends[i][0] - position))
        baseline = (
            center_y_mm - half - _GAP_MM - 0.78 * HOLE_FONT_PT * _PT_MM
            if _bend_side(nearest) > 0
            else center_y_mm + half + _GAP_MM
        )
        hole_boxes.append(
            TextBox(
                text,
                HOLE_FONT_PT,
                x0_mm + position * scale,
                baseline,
                text_width_mm(text, HOLE_FONT_PT),
            )
        )
    return StripLayout(
        scale=scale,
        x0_mm=x0_mm,
        y0_mm=center_y_mm - half,
        bends=tuple(callouts),
        holes=tuple(hole_boxes),
    )
