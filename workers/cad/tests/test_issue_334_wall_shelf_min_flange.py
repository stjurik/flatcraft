"""Тести issue #334: wall_shelf — паритет `min_flange_mm` у воркері.

Fastify-гейт (`packages/cad-engine/src/validators/export-gate.ts::bendInputFor`
+ `bend.ts`) для wall_shelf рахує `flangeMm = min(back_height_mm,
shelf_depth_mm, front_lip_mm якщо > 0)` і відхиляє `flangeMm <
global.min_flange_mm` (7.5 мм) кодом `FLANGE_TOO_SHORT`. На main воркер цього
не перевіряє взагалі для `front_lip_mm` і не ловить `t+r`-замалу губу —
прямий виклик `/export` (повз Fastify) давав 200 з короткою губою або 500
(`unfold_wall_shelf` кидає `ValueError`, не оброблений у `_generate_wall_shelf`).

Якщо реалізацію (`flatcraft_cad/validate/profile.py`,
`flatcraft_cad/server.py`) повернути в стан main, цей файл має почервоніти.
"""

from __future__ import annotations

from collections.abc import Iterator
from typing import Any

import boto3
import pytest
from fastapi.testclient import TestClient
from moto import mock_aws

from flatcraft_cad.server import app

from .test_server import WALL_SHELF_VALID_PARAMS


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


def _export(client: TestClient, over: dict[str, Any], thickness_mm: float) -> Any:
    return client.post(
        "/export",
        json={
            "template_slug": "wall_shelf",
            "parameters": {**WALL_SHELF_VALID_PARAMS, **over},
            "thickness_mm": thickness_mm,
            "material_code": "cold_rolled_steel",
            "density_kg_m3": 7850,
        },
    )


def _codes_fields(body: Any) -> list[tuple[str, str]]:
    detail = body["detail"]
    assert isinstance(detail, list)
    return [(e["code"], e["field"]) for e in detail]


class TestFrontLipMinFlange:
    """front_lip_mm < 7.5 (global.min_flange_mm) → 422 FLANGE_TOO_SHORT, не 200."""

    def test_lip_6mm_t2_422_flange_too_short(self, client: TestClient) -> None:
        res = _export(client, {"front_lip_mm": 6}, 2)
        assert res.status_code == 422, res.text
        assert ("FLANGE_TOO_SHORT", "front_lip") in _codes_fields(res.json())

    def test_lip_just_under_threshold_422(self, client: TestClient) -> None:
        res = _export(client, {"front_lip_mm": 7.4}, 2)
        assert res.status_code == 422, res.text
        assert ("FLANGE_TOO_SHORT", "front_lip") in _codes_fields(res.json())

    def test_lip_exactly_threshold_200(self, client: TestClient) -> None:
        res = _export(client, {"front_lip_mm": 7.5}, 2)
        assert res.status_code == 200, res.text

    def test_lip_6mm_t4_422_not_500(self, client: TestClient) -> None:
        # t=4, r=2.5 (дефолт): t+r=6.5, губа 6 <= 6.5 — немає плоскої
        # частини (unfold_wall_shelf кидав ValueError → 500 на main).
        res = _export(client, {"front_lip_mm": 6}, 4)
        assert res.status_code == 422, res.text
        pairs = _codes_fields(res.json())
        assert ("FLANGE_TOO_SHORT", "front_lip") in pairs
        assert len(pairs) == len(set(pairs))


def test_lip_рівно_t_плюс_r_не_500(client: TestClient) -> None:
    """t=4, r=4.0 (дозволена пара), губа=8: не менша за min_flange_mm (7.5),
    але плоскої частини 8-4-4=0 — структурний гейт має зловити це як 422,
    не 500."""
    res = _export(client, {"front_lip_mm": 8, "bend_radius_mm": 4.0}, 4)
    assert res.status_code == 422, res.text
    assert _codes_fields(res.json())


def test_back_height_6mm_t2_422_flange_too_short(client: TestClient) -> None:
    # back_height=6 > t+r=4.5 (геометрично ОК), але < global.min_flange_mm=7.5.
    res = _export(client, {"back_height_mm": 6}, 2)
    assert res.status_code == 422, res.text
    assert ("FLANGE_TOO_SHORT", "back_height") in _codes_fields(res.json())


def test_shelf_depth_6mm_nolip_t2_422_flange_too_short(client: TestClient) -> None:
    # shelf_depth=6, front_lip=0: SHELF_TOO_SHORT-порог t+r=4.5 не порушено
    # (6 > 4.5), але 6 < min_flange_mm=7.5.
    res = _export(client, {"shelf_depth_mm": 6, "front_lip_mm": 0}, 2)
    assert res.status_code == 422, res.text
    assert ("FLANGE_TOO_SHORT", "shelf_depth") in _codes_fields(res.json())


def test_independent_of_broken_bend_radius(client: TestClient) -> None:
    """Issue #296: зіпсований bend_radius_mm не ховає перевірку min_flange_mm."""
    res = _export(client, {"front_lip_mm": 6, "bend_radius_mm": "nan"}, 2)
    assert res.status_code == 422, res.text
    pairs = _codes_fields(res.json())
    assert ("FLANGE_TOO_SHORT", "front_lip") in pairs
    assert ("INVALID_PARAMETER_TYPE", "bend_radius_mm") in pairs
    assert len(pairs) == len(set(pairs))


@pytest.mark.parametrize("lip", [7.5, 20])
def test_typical_params_200(client: TestClient, lip: float) -> None:
    res = _export(client, {"front_lip_mm": lip}, 2)
    assert res.status_code == 200, res.text
