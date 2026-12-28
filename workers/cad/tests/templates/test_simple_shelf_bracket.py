"""Юніт/регресійні тести «Полицетримача простого» (на додачу до приймального тесту).

Приймальний тест (`test_simple_shelf_bracket_acceptance.py`) — контракт із
Архітектором і не змінюється. Цей файл перевіряє деталі реалізації:
Pydantic-межі, 422-поведінку сервера на забороненому напрямку/куті, і
детерміновану повторюваність PDF.
"""

from __future__ import annotations

import io
import os
from collections.abc import Iterator
from typing import Any

import boto3
import pytest
from fastapi.testclient import TestClient
from moto import mock_aws
from pydantic import ValidationError

from flatcraft_cad.export.dimensions import compute_finished_dimensions
from flatcraft_cad.server import app
from flatcraft_cad.templates.simple_shelf_bracket import (
    SimpleShelfBracketBuildParameters,
    simple_shelf_bracket_bend_radius_mm,
    simple_shelf_bracket_flange_width_mm,
    simple_shelf_bracket_hole_diameter_mm,
    simple_shelf_bracket_strap_width_mm,
)


def _model(**overrides: Any) -> SimpleShelfBracketBuildParameters:
    return SimpleShelfBracketBuildParameters.model_validate(
        {"leg_mm": 200, "thickness_mm": 2, **overrides}
    )


class TestDerivedFields:
    @pytest.mark.parametrize(
        ("t", "r"), [(1.0, 1.0), (1.5, 1.0), (2.0, 1.0), (2.5, 2.5), (3.0, 2.5)]
    )
    def test_радіус_найменший_дозволений_для_товщини(self, t: float, r: float) -> None:
        assert simple_shelf_bracket_bend_radius_mm(t) == r
        assert _model(thickness_mm=t).bend_radius_mm == r

    @pytest.mark.parametrize(
        ("leg", "width"), [(100, 45), (105, 50), (200, 90), (205, 95), (300, 135)]
    )
    def test_ширина_смуги(self, leg: float, width: float) -> None:
        assert simple_shelf_bracket_strap_width_mm(leg) == width

    def test_поличка_і_отвір_за_катетом_і_товщиною(self) -> None:
        assert simple_shelf_bracket_flange_width_mm(200, 2.0) == 20.0
        assert simple_shelf_bracket_flange_width_mm(200, 2.5) == 25.0
        assert simple_shelf_bracket_flange_width_mm(201, 2.0) == 30.0
        assert simple_shelf_bracket_hole_diameter_mm(200) == 3.5
        assert simple_shelf_bracket_hole_diameter_mm(201) == 4.5

    def test_похідні_поля_не_можна_підмінити_із_запиту(self) -> None:
        # Так само, як furniture_leg: похідне поле ігнорує зовнішнє значення.
        model = _model(bend_radius_mm=4.0, strap_width_mm=999, flange_width_mm=999)
        assert model.bend_radius_mm == 1.0
        assert model.strap_width_mm == 90.0
        assert model.flange_width_mm == 20.0


class TestModelBounds:
    @pytest.mark.parametrize(
        ("field", "bad"),
        [
            ("leg_mm", 99),
            ("leg_mm", 301),
            ("leg_mm", 202),
            ("thickness_mm", 1.8),
            ("thickness_mm", 4),
        ],
    )
    def test_поза_специфікацією_кидає(self, field: str, bad: float) -> None:
        with pytest.raises(ValidationError, match=field):
            _model(**{field: bad})

    def test_напрям_гибу_лише_down(self) -> None:
        with pytest.raises(ValidationError):
            _model(bends=[{"direction": "up"}, {"direction": "down"}])


def test_габарити_готового_виробу() -> None:
    dims = compute_finished_dimensions("simple_shelf_bracket", _model())
    assert (dims.x_mm, dims.y_mm, dims.z_mm) == (200, 200, 20)


@pytest.fixture
def client(monkeypatch: pytest.MonkeyPatch) -> Iterator[TestClient]:
    monkeypatch.delenv("S3_ENDPOINT", raising=False)
    monkeypatch.setenv("S3_ACCESS_KEY_ID", "test")
    monkeypatch.setenv("S3_SECRET_ACCESS_KEY", "test")
    monkeypatch.setenv("S3_BUCKET", "flatcraft-test")
    monkeypatch.setenv("S3_REGION", "us-east-1")
    with mock_aws():
        boto3.client("s3", region_name="us-east-1").create_bucket(Bucket="flatcraft-test")
        yield TestClient(app)


def _post(client: TestClient, **overrides: Any) -> Any:
    body: dict[str, Any] = {
        "template_slug": "simple_shelf_bracket",
        "parameters": {"leg_mm": 200},
        "thickness_mm": 2,
        "material_code": "cold_rolled_steel",
        "density_kg_m3": 7850,
    }
    body.update(overrides)
    return client.post("/export", json=body)


def _artifact(res: Any, kind: str) -> bytes:
    key = res.json()["artifacts"][kind]["s3_key"]
    s3 = boto3.client("s3", region_name="us-east-1")
    data: bytes = s3.get_object(Bucket=os.environ["S3_BUCKET"], Key=key)["Body"].read()
    return data


class TestExport:
    def test_dxf_і_pdf_детерміновані(self, client: TestClient) -> None:
        res1 = _post(client)
        res2 = _post(client)
        assert res1.status_code == 200, res1.text
        assert _artifact(res1, "dxf") == _artifact(res2, "dxf")
        assert _artifact(res1, "pdf") == _artifact(res2, "pdf")

    def test_шари_dxf_відповідають_adr_024(self, client: TestClient) -> None:
        import ezdxf  # noqa: PLC0415

        raw = _artifact(_post(client), "dxf")
        doc = ezdxf.read(io.StringIO(raw.decode()))  # type: ignore[attr-defined]
        layers = {name: doc.layers.get(name).dxf for name in ("LASER_CUT", "BEND_LINES")}
        assert (layers["LASER_CUT"].color, layers["BEND_LINES"].color) == (7, 3)
        assert layers["BEND_LINES"].linetype == "DASHED"
        assert {e.dxftype() for e in doc.modelspace()} == {"LWPOLYLINE", "LINE", "CIRCLE"}

    def test_відсутнє_leg_mm_дає_422(self, client: TestClient) -> None:
        res = _post(client, parameters={})
        assert res.status_code == 422, res.text

    def test_pdf_валідний_файл(self, client: TestClient) -> None:
        res = _post(client)
        assert res.status_code == 200, res.text
        assert _artifact(res, "pdf").startswith(b"%PDF")
