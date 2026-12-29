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
import cadquery as cq
import pytest
from fastapi.testclient import TestClient
from moto import mock_aws
from pydantic import ValidationError
from pypdf import PdfReader

from flatcraft_cad.bend_allowance import compute_bend_allowance
from flatcraft_cad.export.dimensions import compute_finished_dimensions
from flatcraft_cad.k_factor import compute_k_factor
from flatcraft_cad.server import app
from flatcraft_cad.templates.simple_shelf_bracket import (
    SimpleShelfBracketBuildParameters,
    build_simple_shelf_bracket,
    simple_shelf_bracket_bend_radius_mm,
    simple_shelf_bracket_flange_width_mm,
    simple_shelf_bracket_hole_diameter_mm,
    simple_shelf_bracket_strap_width_mm,
)
from flatcraft_cad.unfold import unfold_simple_shelf_bracket
from flatcraft_cad.validate.bend import load_spec
from flatcraft_cad.validate.sheet import _axis_dimensions_mm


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


@pytest.mark.parametrize(("leg", "t"), [(100, 1.0), (200, 2.0), (200, 2.5), (300, 3.0)])
def test_модель_збігається_з_собою_після_перевороту(leg: float, t: float) -> None:
    """Друга деталь комплекту — перша, перевернута на 180° навколо бісектриси кута.

    Габарит і об'єм не бачать полички, зсунутої всередину гусета (рецензія #475),
    а порівняння зі своєю перевернутою копією бачить.
    """
    solid = build_simple_shelf_bracket(_model(leg_mm=leg, thickness_mm=t)).val()
    assert isinstance(solid, cq.Shape)
    # Поворот на 180° навколо осі (1, −1, 0) міняє стіну з дошкою і напрям Z;
    # дзеркало в XY повертає полички на той самий бік.
    twin = solid.mirror("XY").rotate((0, 0, 0), (1, -1, 0), 180)
    assert solid.cut(twin).Volume() == pytest.approx(0, abs=1e-3)
    # Полички торкаються стіни (x = 0) і дошки (y = 0) по всій площині.
    face = _model(leg_mm=leg, thickness_mm=t)
    area = face.strap_width_mm * 2**0.5 * face.flange_width_mm
    for normal, axis in (("<X", 0), (">Y", 1)):
        (plane,) = cq.Workplane(obj=solid).faces(normal).vals()
        assert isinstance(plane, cq.Face)
        assert plane.Center().toTuple()[axis] == pytest.approx(0, abs=1e-6)
        assert plane.Area() == pytest.approx(area, rel=1e-6)


@pytest.mark.parametrize("material", ["cold_rolled_steel", "stainless_304"])
@pytest.mark.parametrize(("leg", "t"), [(100, 1.0), (200, 2.0), (200, 2.5), (300, 3.0)])
def test_габарит_гейта_дорівнює_розгортці(leg: float, t: float, material: str) -> None:
    model = _model(leg_mm=leg, thickness_mm=t)
    k = compute_k_factor(material, t, model.bend_radius_mm, load_spec())
    outline = unfold_simple_shelf_bracket(model, k, 2.0).outline
    size = max(x for x, _ in outline) - min(x for x, _ in outline)
    ba = compute_bend_allowance(
        angle_deg=90, inner_radius_mm=model.bend_radius_mm, thickness_mm=t, k_factor=k
    )
    dims = _axis_dimensions_mm("simple_shelf_bracket", {"leg_mm": leg}, t, model.bend_radius_mm, ba)
    assert dims == pytest.approx((size, size))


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

    @pytest.mark.parametrize(
        "extra",
        [
            {"bends": [{"direction": "up"}, {"direction": "down"}]},
            {"bend_angle_deg": 45},
        ],
    )
    def test_інший_напрям_чи_кут_дає_422(self, client: TestClient, extra: dict[str, Any]) -> None:
        res = _post(client, parameters={"leg_mm": 200, **extra})
        assert res.status_code == 422, res.text
        assert next(iter(extra)) in res.text

    def test_pdf_підписує_гиби_заготовку_й_отвори(self, client: TestClient) -> None:
        pdf = PdfReader(io.BytesIO(_artifact(_post(client), "pdf")))
        text = " ".join(pdf.pages[0].extract_text().split())
        for part in ("BEND #1 DOWN R1", "BEND #2 DOWN R1", "216.64 × 216.64", "4 отвори Ø3.5"):
            assert part in text, text

    def test_pdf_валідний_файл(self, client: TestClient) -> None:
        res = _post(client)
        assert res.status_code == 200, res.text
        assert _artifact(res, "pdf").startswith(b"%PDF")
