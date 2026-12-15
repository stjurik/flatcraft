"""Тести issue #345: паритет `min_flange_mm` у воркері для l_bracket,
corner_angle, z_bracket, perforated_panel, enclosed_shelf.

Fastify-гейт (`packages/cad-engine/src/validators/export-gate.ts::bendInputFor`
+ `bend.ts`) рахує представницький `flangeMm` для КОЖНОГО шаблону і відхиляє
`flangeMm < global.min_flange_mm` (7.5 мм) кодом `FLANGE_TOO_SHORT`:
  - l_bracket/corner_angle: min(legA_mm, legB_mm);
  - z_bracket: min(top_flange_mm, bottom_flange_mm, offset_mm);
  - perforated_panel: rib_height_mm;
  - enclosed_shelf: depth_mm.
На main (issue #345) воркер цього не перевіряє для жодного з п'яти шаблонів —
лише wall_shelf (issue #334) мав паритет. Через звичайний API такі значення не
доходять (мінімуми Zod вищі за 7.5 мм для цих полів), тож це захист прямого
виклику `/export` повз Fastify-гейт (ADR-019).

Якщо реалізацію (`flatcraft_cad/validate/profile.py`) повернути в стан main,
цей файл має почервоніти.
"""

from __future__ import annotations

from collections.abc import Iterator
from typing import Any

import boto3
import pytest
from fastapi.testclient import TestClient
from moto import mock_aws

import flatcraft_cad.validate.profile as profile_module
from flatcraft_cad.server import app
from flatcraft_cad.validate.bend import load_spec
from flatcraft_cad.validate.profile import validate_profile

from .test_server import (
    CORNER_VALID_PARAMS,
    ENCLOSED_SHELF_VALID_PARAMS,
    PERFORATED_PANEL_VALID_PARAMS,
    VALID_PARAMS,
    Z_VALID_PARAMS,
)

M = float(load_spec()["global"]["min_flange_mm"])

BASE: dict[str, dict[str, object]] = {
    "l_bracket": VALID_PARAMS,
    "corner_angle": CORNER_VALID_PARAMS,
    "z_bracket": Z_VALID_PARAMS,
    "perforated_panel": PERFORATED_PANEL_VALID_PARAMS,
    "enclosed_shelf": ENCLOSED_SHELF_VALID_PARAMS,
}


@pytest.fixture(autouse=True)
def _s3(monkeypatch: pytest.MonkeyPatch) -> Iterator[None]:
    monkeypatch.delenv("S3_ENDPOINT", raising=False)
    monkeypatch.setenv("S3_ACCESS_KEY_ID", "test")
    monkeypatch.setenv("S3_SECRET_ACCESS_KEY", "test")
    monkeypatch.setenv("S3_BUCKET", "flatcraft-test")
    monkeypatch.setenv("S3_REGION", "us-east-1")
    with mock_aws():
        boto3.client("s3", region_name="us-east-1").create_bucket(Bucket="flatcraft-test")
        yield


@pytest.fixture
def client() -> TestClient:
    return TestClient(app, raise_server_exceptions=False)


def _export(client: TestClient, slug: str, over: dict[str, Any], thickness_mm: float) -> Any:
    return client.post(
        "/export",
        json={
            "template_slug": slug,
            "parameters": {**BASE[slug], **over},
            "thickness_mm": thickness_mm,
            "material_code": "cold_rolled_steel",
            "density_kg_m3": 7850,
        },
    )


def _codes_fields(body: Any) -> list[tuple[str, str]]:
    detail = body["detail"]
    assert isinstance(detail, list)
    return [(e["code"], e["field"]) for e in detail]


SHORT_422 = [
    ("l_bracket", {"legA_mm": 7.4}, "legA"),
    ("l_bracket", {"legB_mm": 7.4}, "legB"),
    ("corner_angle", {"legA_mm": 7.4}, "legA"),
    ("corner_angle", {"legB_mm": 7.4}, "legB"),
    ("z_bracket", {"top_flange_mm": 7.4}, "top_flange"),
    ("z_bracket", {"bottom_flange_mm": 7.4}, "bottom_flange"),
    ("z_bracket", {"offset_mm": 7.4}, "offset"),
    ("perforated_panel", {"rib_height_mm": 7.4}, "rib_height"),
    ("enclosed_shelf", {"depth_mm": 7.4}, "depth"),
]


@pytest.mark.parametrize(("slug", "over", "field"), SHORT_422)
def test_7_4mm_422_flange_too_short(
    client: TestClient, slug: str, over: dict[str, Any], field: str
) -> None:
    res = _export(client, slug, over, 2)
    assert res.status_code == 422, res.text
    assert ("FLANGE_TOO_SHORT", field) in _codes_fields(res.json())


@pytest.mark.parametrize("slug", sorted(BASE))
def test_типові_параметри_200(client: TestClient, slug: str) -> None:
    res = _export(client, slug, {}, 2)
    assert res.status_code == 200, res.text


RIVNO_M_PARAMS = [
    ("l_bracket", {"legA_mm": M, "legB_mm": 60, "bend_radius_mm": 2.5}, "legA"),
    ("corner_angle", {"legA_mm": M, "legB_mm": 50, "bend_radius_mm": 2.5}, "legA"),
    (
        "z_bracket",
        {"top_flange_mm": M, "bottom_flange_mm": 60, "offset_mm": 40, "bend_radius_mm": 2.5},
        "top_flange",
    ),
    ("perforated_panel", {"rib_height_mm": M, "bend_radius_mm": 2.5}, "rib_height"),
    ("enclosed_shelf", {"depth_mm": M, "bend_radius_mm": 2.5}, "depth"),
]


@pytest.mark.parametrize(("slug", "params", "field"), RIVNO_M_PARAMS)
def test_рівно_min_flange_mm_не_помилка(slug: str, params: dict[str, Any], field: str) -> None:
    # Рівно global.min_flange_mm — не помилка (`value < min_flange`, не `<=`).
    # Через пряму валідацію (не повний /export), бо за межами мінімальної
    # полиці у деяких шаблонів лежать ширші Pydantic-мінімуми поля (ge=15/20/
    # 100), не пов'язані з issue #345.
    pairs = {(e.code, e.field) for e in validate_profile(slug, params, 2)}
    assert ("FLANGE_TOO_SHORT", field) not in pairs, pairs


def test_independent_of_broken_bend_radius_l_bracket() -> None:
    """Issue #296: зіпсований bend_radius_mm не ховає перевірку min_flange_mm."""
    pairs = {
        (e.code, e.field)
        for e in validate_profile(
            "l_bracket", {"legA_mm": 7.4, "legB_mm": 60, "bend_radius_mm": None}, 2
        )
    }
    assert ("FLANGE_TOO_SHORT", "legA") in pairs, pairs


def test_independent_of_broken_bend_radius_z_bracket() -> None:
    pairs = {
        (e.code, e.field)
        for e in validate_profile(
            "z_bracket",
            {
                "top_flange_mm": 7.4,
                "bottom_flange_mm": 60,
                "offset_mm": 40,
                "bend_radius_mm": None,
            },
            2,
        )
    }
    assert ("FLANGE_TOO_SHORT", "top_flange") in pairs, pairs


def test_independent_of_broken_bend_radius_perforated_panel() -> None:
    pairs = {
        (e.code, e.field)
        for e in validate_profile(
            "perforated_panel", {"rib_height_mm": 7.4, "bend_radius_mm": None}, 2
        )
    }
    assert ("FLANGE_TOO_SHORT", "rib_height") in pairs, pairs


def test_independent_of_broken_bend_radius_enclosed_shelf() -> None:
    pairs = {
        (e.code, e.field)
        for e in validate_profile("enclosed_shelf", {"depth_mm": 7.4, "bend_radius_mm": None}, 2)
    }
    assert ("FLANGE_TOO_SHORT", "depth") in pairs, pairs


class TestDedupByPairNotByField:
    """Доробка #346 (issue #334 п.1), той самий дедуп тепер для нових
    шаблонів: якщо геометричний (t+r) гейт уже дав FLANGE_TOO_SHORT для цього
    самого поля, min_flange-гейт не додає його вдруге. Інші коди
    (LEG_TOO_SHORT/OFFSET_TOO_SMALL) для того самого поля — лишаються поруч,
    бо це різні пари (code, field)."""

    def test_perforated_panel_rib_не_дублюється(self) -> None:
        # rib_height=4 порушує і геометрію (t+r=4.5), і min_flange (7.5) —
        # той самий код FLANGE_TOO_SHORT має прийти рівно раз.
        pairs = [
            (e.code, e.field)
            for e in validate_profile(
                "perforated_panel", {"rib_height_mm": 4, "bend_radius_mm": 2.5}, 2
            )
        ]
        assert pairs.count(("FLANGE_TOO_SHORT", "rib_height")) == 1, pairs

    def test_z_bracket_top_flange_не_дублюється(self) -> None:
        pairs = [
            (e.code, e.field)
            for e in validate_profile(
                "z_bracket",
                {
                    "top_flange_mm": 4,
                    "bottom_flange_mm": 60,
                    "offset_mm": 40,
                    "bend_radius_mm": 2.5,
                },
                2,
            )
        ]
        assert pairs.count(("FLANGE_TOO_SHORT", "top_flange")) == 1, pairs

    def test_l_bracket_leg_too_short_і_flange_too_short_разом(self) -> None:
        # legA=1: геометрично LEG_TOO_SHORT (1 < t+r=4.5) і окремо
        # FLANGE_TOO_SHORT (1 < min_flange_mm=7.5) — різні коди, обидва мають
        # дійти до detail (Fastify-гейт дав би теж обидва).
        pairs = [
            (e.code, e.field)
            for e in validate_profile(
                "l_bracket", {"legA_mm": 1, "legB_mm": 60, "bend_radius_mm": 2.5}, 2
            )
        ]
        assert pairs.count(("LEG_TOO_SHORT", "legA")) == 1, pairs
        assert pairs.count(("FLANGE_TOO_SHORT", "legA")) == 1, pairs

    def test_z_bracket_offset_too_small_і_flange_too_short_разом(self) -> None:
        # offset=1: OFFSET_TOO_SMALL (1 <= r=2.5) і FLANGE_TOO_SHORT
        # (1 < min_flange_mm=7.5) — різні коди, обидва мають дійти.
        pairs = [
            (e.code, e.field)
            for e in validate_profile(
                "z_bracket",
                {
                    "top_flange_mm": 60,
                    "bottom_flange_mm": 60,
                    "offset_mm": 1,
                    "bend_radius_mm": 2.5,
                },
                2,
            )
        ]
        assert pairs.count(("OFFSET_TOO_SMALL", "offset")) == 1, pairs
        assert pairs.count(("FLANGE_TOO_SHORT", "offset")) == 1, pairs


def test_min_flange_mm_читається_зі_spec(monkeypatch: pytest.MonkeyPatch) -> None:
    """Поріг `min_flange_mm` читається з `load_spec()`, не з константи в
    коді — підміна spec зі значенням 10 змінює межу 9/10 мм, для всіх п'яти
    шаблонів."""
    base_spec = load_spec()
    custom_spec = {**base_spec, "global": {**base_spec["global"], "min_flange_mm": 10}}
    monkeypatch.setattr(profile_module, "load_spec", lambda: custom_spec)

    cases = [
        ("l_bracket", "legA_mm", "legA"),
        ("corner_angle", "legA_mm", "legA"),
        ("z_bracket", "top_flange_mm", "top_flange"),
        ("perforated_panel", "rib_height_mm", "rib_height"),
        ("enclosed_shelf", "depth_mm", "depth"),
    ]
    for slug, param_name, field in cases:
        params_9 = {**BASE[slug], param_name: 9}
        errs_9 = {(e.code, e.field) for e in validate_profile(slug, params_9, 2)}
        assert ("FLANGE_TOO_SHORT", field) in errs_9, (slug, errs_9)

        params_10 = {**BASE[slug], param_name: 10}
        errs_10 = {(e.code, e.field) for e in validate_profile(slug, params_10, 2)}
        assert ("FLANGE_TOO_SHORT", field) not in errs_10, (slug, errs_10)


def test_enclosed_shelf_depth_label_глибина() -> None:
    errs = validate_profile("enclosed_shelf", {"depth_mm": 7.4, "bend_radius_mm": 2.5}, 2)
    assert any("«Глибина»" in e.detail for e in errs), errs
