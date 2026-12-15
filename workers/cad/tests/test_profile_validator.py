"""Тести Python profile-валідатора (Hotfix 2.9.f, ADR-026).

Паритет із TS `validateProfile` + assertion'ами geometry.ts. Включає
property-based parity (hypothesis, 300 прикладів) проти незалежного oracle —
дзеркало `packages/cad-engine/src/validators/profile.property.test.ts`.
"""

from __future__ import annotations

from hypothesis import given, settings
from hypothesis import strategies as st

from flatcraft_cad.validate.bend import load_spec
from flatcraft_cad.validate.profile import validate_profile


def _codes(template_slug: str, params: dict[str, float], t: float) -> list[str]:
    return [e.code for e in validate_profile(template_slug, params, t)]


def _fields(template_slug: str, params: dict[str, float], t: float) -> set[str]:
    return {e.field for e in validate_profile(template_slug, params, t)}


def _pairs(template_slug: str, params: dict[str, float], t: float) -> list[tuple[str, str]]:
    return [(e.code, e.field) for e in validate_profile(template_slug, params, t)]


class TestProfileUnit:
    def test_corner_angle_leg_a_too_short(self) -> None:
        # legA=1 порушує і геометрію (1 < t+r=4.5 → LEG_TOO_SHORT), і
        # мінімальну полицю (1 < global.min_flange_mm=7.5 → FLANGE_TOO_SHORT,
        # issue #345) — різні коди, обидва мають дійти до результату.
        errs = validate_profile(
            "corner_angle",
            {"legA_mm": 1, "legB_mm": 60, "bend_radius_mm": 2.5},
            2,
        )
        pairs = [(e.code, e.field) for e in errs]
        assert set(pairs) == {("LEG_TOO_SHORT", "legA"), ("FLANGE_TOO_SHORT", "legA")}
        leg_too_short = next(e for e in errs if e.code == "LEG_TOO_SHORT")
        assert "4.5" in leg_too_short.detail

    def test_corner_angle_leg_on_boundary_ok(self) -> None:
        # legA = t+r = 8 не кидає геометрично (inclusive); t+r=8 >=
        # global.min_flange_mm=7.5, тож і мінімальна полиця (issue #345) не
        # порушена.
        assert (
            validate_profile("corner_angle", {"legA_mm": 8, "legB_mm": 60, "bend_radius_mm": 4}, 4)
            == []
        )

    def test_z_bracket_offset_and_flange(self) -> None:
        assert _fields(
            "z_bracket",
            {"top_flange_mm": 4.5, "bottom_flange_mm": 60, "offset_mm": 2.5, "bend_radius_mm": 2.5},
            2,
        ) == {"top_flange", "offset"}

    def test_wall_shelf_shelf_double_bend(self) -> None:
        # lip>0 → потрібно sd > 2(t+r)=9; sd=9 → SHELF_TOO_SHORT.
        assert _codes(
            "wall_shelf",
            {
                "back_height_mm": 80,
                "shelf_depth_mm": 9,
                "front_lip_mm": 20,
                "bend_radius_mm": 2.5,
            },
            2,
        ) == ["SHELF_TOO_SHORT"]

    def test_perforated_panel_valid_rib_no_error(self) -> None:
        # ADR-031: ребриста панель — валідне ребро (rib_height > t+r) → []
        assert (
            validate_profile("perforated_panel", {"rib_height_mm": 30, "bend_radius_mm": 2.5}, 2)
            == []
        )

    def test_perforated_panel_short_rib_flagged(self) -> None:
        # rib_height ≤ t+r → FLANGE_TOO_SHORT (ADR-031).
        codes = [
            e.code
            for e in validate_profile(
                "perforated_panel", {"rib_height_mm": 4, "bend_radius_mm": 2.5}, 2
            )
        ]
        assert "FLANGE_TOO_SHORT" in codes

    def test_thickness_zero_no_error(self) -> None:
        assert (
            validate_profile("corner_angle", {"legA_mm": 1, "legB_mm": 1, "bend_radius_mm": 2.5}, 0)
            == []
        )


_T = [0.5, 1.0, 1.5, 2.0, 3.0, 4.0, 6.0, 8.0]
_R = [0.5, 1.0, 2.5, 4.0, 5.0]
_DIM = [0.5, 1.0, 2.0, 4.0, 4.5, 5.0, 7.4, 7.5, 9.0, 10.0, 50.0, 100.0, 500.0]


@settings(max_examples=300)
@given(
    t=st.sampled_from(_T),
    r=st.sampled_from(_R),
    leg_a=st.sampled_from(_DIM),
    leg_b=st.sampled_from(_DIM),
)
def test_legs_property_parity(t: float, r: float, leg_a: float, leg_b: float) -> None:
    """Oracle: геометричний t+r-гейт (issue #296, дзеркало TS property) ПЛЮС
    мінімальна полиця `min_flange_mm` (issue #345) — атрибутується найменшому
    з (legA, legB). Коди різні (LEG_TOO_SHORT / FLANGE_TOO_SHORT), тож для
    одного й того ж поля можуть прийти обидва — без дедупу."""
    pairs = _pairs("corner_angle", {"legA_mm": leg_a, "legB_mm": leg_b, "bend_radius_mm": r}, t)
    expected: set[tuple[str, str]] = set()
    if leg_a < t + r:
        expected.add(("LEG_TOO_SHORT", "legA"))
    if leg_b < t + r:
        expected.add(("LEG_TOO_SHORT", "legB"))
    min_field, min_value = min((("legA", leg_a), ("legB", leg_b)), key=lambda c: c[1])
    if min_value < _MIN_FLANGE_MM:
        expected.add(("FLANGE_TOO_SHORT", min_field))
    assert set(pairs) == expected, (pairs, expected)
    assert len(pairs) == len(set(pairs)), pairs


# issue #334 (доробка #346): поріг `global.min_flange_mm` береться з
# `bend-machine-esi.yaml` через `load_spec()` — той самий паритет, що
# Fastify `export-gate.ts::bendInputFor`/`bend.ts` для wall_shelf: flangeMm =
# min(back_height, shelf_depth, front_lip якщо > 0).
_MIN_FLANGE_MM = float(load_spec()["global"]["min_flange_mm"])


@settings(max_examples=300)
@given(
    t=st.sampled_from(_T),
    r=st.sampled_from(_R),
    bh=st.sampled_from(_DIM),
    sd=st.sampled_from(_DIM),
    lip=st.sampled_from([0.0, 4.5, 6.0, 7.5, 8.0, 20.0]),
)
def test_wall_shelf_property_parity(t: float, r: float, bh: float, sd: float, lip: float) -> None:
    """Oracle: геометричний t+r-гейт (issue #296) ПЛЮС мінімальна полиця
    `min_flange_mm` (issue #334) — атрибутується лише полю з найменшим
    значенням серед (back_height, shelf_depth, front_lip якщо > 0).

    Дедуп — за парою (code, field), не за полем (доробка #346, issue #334
    п.1): SHELF_TOO_SHORT і FLANGE_TOO_SHORT для того самого shelf_depth —
    різні пари, обидві мають дійти до результату. Лише геометричний
    FLANGE_TOO_SHORT (back_height/front_lip) блокує той самий код для того
    самого поля вдруге."""
    fields = _fields(
        "wall_shelf",
        {"back_height_mm": bh, "shelf_depth_mm": sd, "front_lip_mm": lip, "bend_radius_mm": r},
        t,
    )
    pairs = _pairs(
        "wall_shelf",
        {"back_height_mm": bh, "shelf_depth_mm": sd, "front_lip_mm": lip, "bend_radius_mm": r},
        t,
    )
    shelf_threshold = 2 * (t + r) if lip > 0 else (t + r)
    back_geo_viol = bh <= t + r
    shelf_geo_viol = sd <= shelf_threshold
    front_geo_viol = lip > 0 and lip <= t + r

    candidates = [("back_height", bh), ("shelf_depth", sd)]
    if lip > 0:
        candidates.append(("front_lip", lip))
    min_field, min_value = min(candidates, key=lambda c: c[1])
    # min_flange-гейт блокується лише якщо геометричний гейт для того самого
    # поля вже дав ту саму пару FLANGE_TOO_SHORT (shelf_depth — інший код,
    # SHELF_TOO_SHORT, тож там не блокує ніколи).
    geo_flange_too_short_already = (min_field == "back_height" and back_geo_viol) or (
        min_field == "front_lip" and front_geo_viol
    )
    flange_global_viol = min_value < _MIN_FLANGE_MM and not geo_flange_too_short_already

    assert ("back_height" in fields) == (
        back_geo_viol or (flange_global_viol and min_field == "back_height")
    )
    assert ("shelf_depth" in fields) == (
        shelf_geo_viol or (flange_global_viol and min_field == "shelf_depth")
    )
    assert ("front_lip" in fields) == (
        front_geo_viol or (flange_global_viol and min_field == "front_lip")
    )

    expected_pairs: set[tuple[str, str]] = set()
    if back_geo_viol:
        expected_pairs.add(("FLANGE_TOO_SHORT", "back_height"))
    if shelf_geo_viol:
        expected_pairs.add(("SHELF_TOO_SHORT", "shelf_depth"))
    if front_geo_viol:
        expected_pairs.add(("FLANGE_TOO_SHORT", "front_lip"))
    if flange_global_viol:
        expected_pairs.add(("FLANGE_TOO_SHORT", min_field))
    assert set(pairs) == expected_pairs, (pairs, expected_pairs)
    assert len(pairs) == len(set(pairs)), pairs
