"""Parity sheet-size валідатор (CLAUDE.md §7 п.4).

Дзеркало TS `packages/cad-engine/src/validators/export-gate.ts`
(`sheetDimensionsFor` + `validateExportSheet`). Та сама формула розгортки, що
й `unfold.py` — bend allowance через ОДНУ спільну `compute_bend_allowance`
(не дублюється по кожному шаблону, як і в unfold.py), не грубе «сума полиць
без BA».

Остання лінія оборони у воркері: навіть якщо API-gate обійдено, воркер
відмовляє ДО CAD-операції/запису у R2 з 422 RFC 9457.
"""

from __future__ import annotations

from dataclasses import asdict, dataclass
from typing import Any

from flatcraft_cad.bend_allowance import compute_bend_allowance
from flatcraft_cad.k_factor import compute_k_factor
from flatcraft_cad.validate.bend import load_spec
from flatcraft_cad.validate.double_shelf_bracket import allowed_size


@dataclass(frozen=True)
class SheetError:
    """Один елемент 422-detail. `code` збігається з кодом TS export-gate."""

    code: str
    field: str
    detail: str


def _fmt(n: float) -> str:
    return f"{round(n, 3):g}"


def _try_float(value: Any) -> float | None:
    """`None` — значення відсутнє чи не конвертується (контракт як
    `profile.py::_try_float`): безпечний `float()` для вже type-gated/
    sanitize_for_gates-очищених `parameters`."""
    if value is None:
        return None
    try:
        return float(value)
    except (TypeError, ValueError):
        return None


def _common_bend_allowance(
    parameters: dict[str, Any], thickness_mm: float, material_code: str, spec: dict[str, Any]
) -> tuple[float, float] | tuple[None, None]:
    """(радіус, bend allowance) — спільна залежність обох осей розгортки.
    `(None, None)` — радіус/кут відсутні чи нечислові, або K-фактор не
    рахується (невідомий матеріал/ratio поза діапазоном): інший гейт
    (`validate_export`/`validate_export` bend) уже звітує реальну причину."""
    try:
        r = float(parameters["bend_radius_mm"])
        angle = float(parameters["bend_angle_deg"])
        k_factor = compute_k_factor(material_code, thickness_mm, r, spec)
        ba = compute_bend_allowance(
            angle_deg=angle, inner_radius_mm=r, thickness_mm=thickness_mm, k_factor=k_factor
        )
        return r, ba
    except (KeyError, TypeError, ValueError):
        return None, None


def _enclosed_shelf_axis_dimensions_mm(
    parameters: dict[str, Any], t: float, r: float, ba: float
) -> tuple[float | None, float | None]:
    """Х/Y bbox за формулами `unfold_enclosed_shelf` (left/right звисають за межі
    bottom/back навіть БЕЗ ребра, тож min/max — по всіх сегментах), ширина і
    висота — НЕЗАЛЕЖНІ (issue #296): ширина взагалі не читає `stiffening_rib`, а
    висота лишається `None`, якщо ребро присутнє, але його `height_mm`
    зіпсоване (значення потрібне для формули — вигадувати його небезпечно,
    тож ця вісь просто пропускається, а не рахується з дефолтом)."""
    tr = t + r
    width_mm = _try_float(parameters.get("width_mm"))
    depth_mm = _try_float(parameters.get("depth_mm"))
    rib_raw = parameters.get("stiffening_rib")
    rib: dict[str, Any] | None = rib_raw if isinstance(rib_raw, dict) else None
    rib_present = rib is not None

    width = None
    if width_mm is not None and depth_mm is not None:
        flat_left_right = depth_mm - tr
        width = width_mm - 2 * tr + 2 * ba + 2 * flat_left_right

    height = None
    if depth_mm is not None:
        rib_height = _try_float(rib.get("height_mm")) if rib is not None else None
        if not rib_present or rib_height is not None:
            flat_bottom_y = depth_mm - tr - (tr if rib_present else 0.0)
            flat_back_y = depth_mm - tr
            left_y_offset = (flat_bottom_y - depth_mm) / 2.0
            top_candidates = [
                flat_bottom_y,
                flat_bottom_y + ba + flat_back_y,
                left_y_offset + depth_mm,
            ]
            bottom_candidates = [0.0, left_y_offset]
            if rib_present and rib_height is not None:
                bottom_candidates.append(-ba - (rib_height - tr))
            height = max(top_candidates) - min(bottom_candidates)
    return width, height


def _axis_dimensions_mm(
    template_slug: str, parameters: dict[str, Any], t: float, r: float, ba: float
) -> tuple[float | None, float | None]:
    """(ширина, довжина-вздовж-профілю) розгортки — КОЖНА вісь незалежна
    (issue #296): корумповане/відсутнє поле, від якого залежить лише ОДНА
    вісь, не ховає перевірку іншої (попередня `_sheet_dimensions_mm` мала одну
    спільну `try/except` на всю деталь і губила обидві осі відразу, щойно
    перше ж поле не конвертувалось у `float`; прибрана, бо конвеєр її більше
    не кликав). Дзеркало TS `sheetDimensionsFor`. Спільні `r`/`ba` вже
    обчислені (`_common_bend_allowance`) — якщо вони не рахуються, обидві
    осі однаково невідомі (викликається лише тоді, коли обчислились)."""

    def f(key: str) -> float | None:
        return _try_float(parameters.get(key))

    if template_slug in ("l_bracket", "corner_angle"):
        width = f("width_mm")
        leg_a = f("legA_mm")
        leg_b = f("legB_mm")
        height = (
            (leg_b - t - r) + ba + (leg_a - t - r)
            if leg_a is not None and leg_b is not None
            else None
        )
        return width, height

    if template_slug == "z_bracket":
        width = f("width_mm")
        bottom = f("bottom_flange_mm")
        middle = f("offset_mm")
        top = f("top_flange_mm")
        height = None
        if bottom is not None and middle is not None and top is not None:
            height = (bottom - t - r) + ba + (middle - t - r) + ba + (top - t - r)
        return width, height

    if template_slug == "wall_shelf":
        width = f("width_mm")
        back = f("back_height_mm")
        shelf = f("shelf_depth_mm")
        lip = f("front_lip_mm")
        height = None
        if back is not None and shelf is not None and lip is not None:
            lip_present = lip > 0
            flat_back = back - t - r
            flat_shelf = shelf - (t + r) - ((t + r) if lip_present else 0.0)
            height = (
                flat_back + ba + flat_shelf + ba + (lip - t - r)
                if lip_present
                else flat_back + ba + flat_shelf
            )
        return width, height

    if template_slug == "furniture_leg":
        plate, h, foot = f("plate_length_mm"), f("height_mm"), f("foot_length_mm")
        length = (
            plate + h + foot - 4 * (t + r) + 2 * ba
            if plate is not None and h is not None and foot is not None
            else None
        )
        return f("width_mm"), length

    if template_slug == "perforated_panel":
        length = f("length_mm")
        width_p = f("width_mm")
        rib = f("rib_height_mm")
        flange = rib - (t + r) if rib is not None else None
        width = length + 2 * (ba + flange) if length is not None and flange is not None else None
        height = width_p + 2 * (ba + flange) if width_p is not None and flange is not None else None
        return width, height

    if template_slug == "enclosed_shelf":
        return _enclosed_shelf_axis_dimensions_mm(parameters, t, r, ba)

    if template_slug == "simple_shelf_bracket":
        # Заготовка квадратна: від вільного краю однієї полички (координата
        # `m = 2(t+r) − BA − f`) до зовнішнього краю другої (`L`). Та сама
        # формула, що `unfold_simple_shelf_bracket`.
        leg = f("leg_mm")
        if leg is None:
            return None, None
        # Ледачий імпорт: `templates` сам імпортує пакет `validate` (цикл).
        from flatcraft_cad.templates.simple_shelf_bracket import (  # noqa: PLC0415
            simple_shelf_bracket_flange_width_mm,
        )

        flange = simple_shelf_bracket_flange_width_mm(leg, t)
        blank = leg + flange + ba - 2 * (t + r)
        return blank, blank

    return None, None


def _double_shelf_bracket_length_mm(
    parameters: dict[str, Any], t: float, material_code: str, spec: dict[str, Any]
) -> float | None:
    """Довжина заготовки подвійного полицетримача — з BA обох кутів (90° і 60°).

    Радіус тут похідний від товщини, а `bend_angle_deg` немає, тож спільна
    `_common_bend_allowance` для цієї деталі не годиться. `None` — якогось
    розміру бракує або він поза специфікацією: тоді саме поле назве модель, а
    порада зменшити глибину була б хибною.
    """
    # Ледачий імпорт: `templates` сам імпортує пакет `validate` (цикл).
    from flatcraft_cad.templates.double_shelf_bracket import (  # noqa: PLC0415
        DOUBLE_SHELF_BRACKET_BENDS,
        DOUBLE_SHELF_BRACKET_DEPTH_MM,
        DOUBLE_SHELF_BRACKET_SPACING_MM,
        DOUBLE_SHELF_BRACKET_STRAP_WIDTH_MM,
        double_shelf_bracket_bend_radius_mm,
        double_shelf_bracket_flats_mm,
    )

    width = allowed_size(parameters.get("strap_width_mm"), DOUBLE_SHELF_BRACKET_STRAP_WIDTH_MM)
    spacing = allowed_size(parameters.get("shelf_spacing_mm"), DOUBLE_SHELF_BRACKET_SPACING_MM)
    depth = allowed_size(parameters.get("shelf_depth_mm"), DOUBLE_SHELF_BRACKET_DEPTH_MM)
    if width is None or spacing is None or depth is None:
        return None
    try:
        r = double_shelf_bracket_bend_radius_mm(t, spec)
        k_factor = compute_k_factor(material_code, t, r, spec)
    except ValueError:
        return None
    flats = double_shelf_bracket_flats_mm(
        strap_width_mm=width,
        shelf_spacing_mm=spacing,
        shelf_depth_mm=depth,
        thickness_mm=t,
        bend_radius_mm=r,
    )
    allowances = (
        compute_bend_allowance(
            angle_deg=bend.angle_deg, inner_radius_mm=r, thickness_mm=t, k_factor=k_factor
        )
        for bend in DOUBLE_SHELF_BRACKET_BENDS
    )
    return sum(flats) + sum(allowances)


def validate_sheet(
    template_slug: str,
    parameters: dict[str, Any],
    thickness_mm: float,
    material_code: str,
    spec: dict[str, Any] | None = None,
) -> list[SheetError]:
    """Габарит розгортки vs можливості верстата (CLAUDE.md §7 п.4). [] → валідно.

    K-фактор рахується за матеріалом (`compute_k_factor`, ADR-043) — та сама
    функція, якою `server.py` будує реальну розгортку, тож гейт і воркер
    завжди бачать той самий габарит.

    Issue #296: ширина і довжина вздовж профілю перевіряються НЕЗАЛЕЖНО
    (`_axis_dimensions_mm`) — зіпсоване поле, від якого залежить лише одна
    вісь, не ховає перевищення по іншій.
    """
    spec = spec if spec is not None else load_spec()
    t = thickness_mm
    row = next((r2 for r2 in spec["capability_matrix"] if r2["thickness_mm"] == thickness_mm), None)
    if row is None:
        return []  # validate_export (bend) вже звітує THICKNESS_NOT_SUPPORTED

    field = "width_mm"
    width: float | None
    height: float | None
    if template_slug == "double_shelf_bracket":
        field = "shelf_depth_mm"  # глибина найбільше впливає на довжину; `width_mm` тут немає
        width = None  # ширина смуги до 35 мм, у верстат вміщується завжди
        height = _double_shelf_bracket_length_mm(parameters, t, material_code, spec)
    else:
        r, ba = _common_bend_allowance(parameters, t, material_code, spec)
        if r is None or ba is None:
            return []
        width, height = _axis_dimensions_mm(template_slug, parameters, t, r, ba)
    known_dims = [d for d in (width, height) if d is not None]
    if not known_dims or max(known_dims) <= row["max_bend_length_mm"]:
        return []
    max_dim = max(known_dims)
    return [
        SheetError(
            code="SHEET_EXCEEDS_MAX_LENGTH",
            field=field,
            detail=(
                f"Зменшіть габарити деталі: розгорнута заготовка ({_fmt(max_dim)} мм) "
                "перевищує максимальну довжину гиба верстата для цієї товщини."
            ),
        )
    ]


def validate_export_sheet(
    template_slug: str,
    parameters: dict[str, Any],
    thickness_mm: float,
    material_code: str,
) -> list[dict[str, str]]:
    """JSON-готовий список dict-ів для 422-detail (паритет з validate_export)."""
    return [
        asdict(e) for e in validate_sheet(template_slug, parameters, thickness_mm, material_code)
    ]
