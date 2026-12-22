"""Меблева ніжка: модель, розгортка, DXF, PDF, `/export` (#256, `docs/parts/furniture_leg.md`)."""

from __future__ import annotations

import io
import os
import re
from collections.abc import Iterator
from typing import Any

import boto3
import cadquery as cq
import ezdxf
import pytest
from ezdxf.entities.lwpolyline import LWPolyline
from fastapi.testclient import TestClient
from moto import mock_aws
from pydantic import ValidationError
from pypdf import PdfReader

from flatcraft_cad.export.dimensions import compute_finished_dimensions
from flatcraft_cad.export.isometry_solid import with_isometry_holes
from flatcraft_cad.export.pdf import compute_bom
from flatcraft_cad.server import app
from flatcraft_cad.templates.furniture_leg import (
    FurnitureLegBuildParameters,
    build_furniture_leg,
)
from flatcraft_cad.unfold import unfold_furniture_leg_with_holes

PARAMS: dict[str, Any] = {
    "plate_length_mm": 70,
    "height_mm": 100,
    "foot_length_mm": 35,
    "width_mm": 45,
    "hole_rows": 2,
    "hole_cols": 2,
}


def _model(**overrides: Any) -> FurnitureLegBuildParameters:
    return FurnitureLegBuildParameters.model_validate({**PARAMS, "thickness_mm": 2, **overrides})


class TestModel:
    @pytest.mark.parametrize(("t", "r"), [(2, 1.0), (3, 2.5), (4, 2.5), (5, 4.0)])
    def test_радіус_найменший_дозволений_для_товщини(self, t: float, r: float) -> None:
        assert _model(thickness_mm=t).bend_radius_mm == r

    def test_радіус_із_запиту_не_переважає_похідний(self) -> None:
        assert _model(bend_radius_mm=4).bend_radius_mm == 1.0
        assert _model(bend_radius_mm=4).model_dump()["bend_radius_mm"] == 1.0

    @pytest.mark.parametrize(
        ("field", "bad"),
        [
            ("plate_length_mm", 49),
            ("plate_length_mm", 201),
            ("height_mm", 49),
            ("height_mm", 251),
            ("foot_length_mm", 29),
            ("foot_length_mm", 151),
            ("width_mm", 0),
            ("width_mm", 121),
            ("hole_rows", 4),
            ("hole_cols", -1),
            ("thickness_mm", 2.5),
            ("thickness_mm", 6),
            ("width_mm", float("nan")),
            ("height_mm", float("inf")),
        ],
    )
    def test_поза_специфікацією_кидає(self, field: str, bad: float) -> None:
        with pytest.raises(ValidationError, match=field):
            _model(**{field: bad})


class TestBuild:
    def test_габарит_і_об_єм(self) -> None:
        solid = build_furniture_leg(_model()).val()
        assert isinstance(solid, cq.Shape)
        bb = solid.BoundingBox()
        assert (bb.xlen, bb.ylen, bb.zlen) == pytest.approx((70, 100, 45), abs=1e-6)
        assert solid.Volume() == pytest.approx((70 + 96 + 35) * 2 * 45, rel=1e-6)

    def test_отвори_ізометрії_лише_у_верхній_пластині(self) -> None:
        params = _model()
        holed = with_isometry_holes(
            params, unfold_furniture_leg_with_holes(params, 0.34), build_furniture_leg(params)
        )
        circles = [e for e in holed.Edges() if e.geomType() == "CIRCLE"]
        centers = {
            (round(e.arcCenter().x, 3), round(e.arcCenter().y, 3), round(e.arcCenter().z, 3))
            for e in circles
        }
        # Від краю A — 54 і 20 мм (§8); по товщині — обидві грані пластини.
        assert centers == {(x, y, z) for x in (54, 20) for y in (98, 100) for z in (8, 37)}


def test_розгортка_контрольного_прикладу() -> None:
    """§8: положення отворів не залежать від K; довжина — для заданого K."""
    flat = unfold_furniture_leg_with_holes(_model(), k_factor=0.40)
    assert flat.length_mm == pytest.approx(198.655, abs=0.01)
    assert sorted({h.x_mm for h in flat.holes}) == [16.0, 50.0]
    assert sorted({h.y_mm for h in flat.holes}) == [8.0, 37.0]
    assert compute_bom(flat)["mass_kg"] == pytest.approx(0.140, abs=0.001)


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


def _post(client: TestClient, body: dict[str, Any] | None = None, **params: Any) -> Any:
    return client.post(
        "/export",
        json={
            "template_slug": "furniture_leg",
            "parameters": {**PARAMS, **params},
            "thickness_mm": 2,
            "material_code": "cold_rolled_steel",
            "density_kg_m3": 7850,
            **(body or {}),
        },
    )


def _artifact(res: Any, kind: str) -> bytes:
    key = res.json()["artifacts"][kind]["s3_key"]
    s3 = boto3.client("s3", region_name="us-east-1")
    data: bytes = s3.get_object(Bucket=os.environ["S3_BUCKET"], Key=key)["Body"].read()
    return data


class TestExport:
    def test_dxf_контрольного_прикладу(self, client: TestClient) -> None:
        res = _post(client)
        assert res.status_code == 200, res.text
        doc = ezdxf.read(io.StringIO(_artifact(res, "dxf").decode()))  # type: ignore[attr-defined]
        msp = doc.modelspace()

        # Лише контур, лінії гибу й отвори: жодного TEXT чи DIMENSION (ADR-024).
        assert {e.dxftype() for e in msp} == {"LWPOLYLINE", "LINE", "CIRCLE"}
        assert {e.dxf.layer for e in msp} == {"LASER_CUT", "BEND_LINES"}

        colors = {(e.dxftype(), e.dxf.layer, e.dxf.color) for e in msp}
        assert colors == {
            ("LWPOLYLINE", "LASER_CUT", 256),
            ("LINE", "BEND_LINES", 256),
            ("CIRCLE", "LASER_CUT", 5),
        }
        layers = {name: doc.layers.get(name).dxf for name in ("LASER_CUT", "BEND_LINES")}
        assert (layers["LASER_CUT"].color, layers["BEND_LINES"].color) == (7, 3)
        assert layers["BEND_LINES"].linetype == "DASHED"

        # K = 0.40 × 0.85 (R/t = 0.5 < 1, bend-machine-esi.yaml) = 0.34 — спільне
        # правило платформи (ADR-043). BA = π/2 · (1 + 0.34·2) = 2.6389.
        (outline,) = msp.query("LWPOLYLINE")
        assert isinstance(outline, LWPolyline)
        assert max(p[0] for p in outline) == pytest.approx(193 + 2 * 2.6389, abs=0.001)
        assert max(p[1] for p in outline) == 45
        bends = sorted(line.dxf.start.x for line in msp.query("LINE"))
        assert bends == pytest.approx([67 + 1.31947, 67 + 2.6389 + 94 + 1.31947], abs=0.001)

        circles = {(c.dxf.center.x, c.dxf.center.y, c.dxf.radius) for c in msp.query("CIRCLE")}
        assert circles == {(x, y, 2.0) for x in (16.0, 50.0) for y in (8.0, 37.0)}

    def test_pdf_має_назву_габарит_і_два_гиби(self, client: TestClient) -> None:
        pdf = _artifact(_post(client), "pdf")
        text = " ".join(PdfReader(io.BytesIO(pdf)).pages[0].extract_text().split())
        for part in ("Меблева ніжка", "70 × 100 × 45 мм", "гибів: 2", "отворів: 4", "0.34"):
            assert part in text, text
        # Два підписи на розгортці + два рядки в таблиці гибів.
        assert len(re.findall(r"\bDOWN\b", text)) == 4, text

    def test_густина_доходить_до_маси(self, client: TestClient) -> None:
        def mass(density: float) -> float:
            res = _post(client, {"density_kg_m3": density, "thickness_mm": 5}, hole_rows=1)
            text = PdfReader(io.BytesIO(_artifact(res, "pdf"))).pages[0].extract_text()
            found = re.search(r"Маса: ([0-9.]+) кг", " ".join(text.split()))
            assert found, text
            return float(found[1])

        assert mass(15700) == pytest.approx(2 * mass(7850), abs=0.02)

    def test_без_отворів(self, client: TestClient) -> None:
        res = _post(client, hole_rows=0, hole_cols=0)
        assert res.status_code == 200, res.text
        assert b"CIRCLE" not in _artifact(res, "dxf")

    @pytest.mark.parametrize("t", [2, 3, 4, 5])
    @pytest.mark.parametrize("corner", ["min", "max"])
    def test_кути_діапазону_експортуються(self, client: TestClient, t: float, corner: str) -> None:
        size = (50, 50, 30, 30) if corner == "min" else (200, 250, 150, 120)
        names = ("plate_length_mm", "height_mm", "foot_length_mm", "width_mm")
        dims: dict[str, Any] = dict(zip(names, size, strict=True))
        res = _post(client, {"thickness_mm": t}, **dims, hole_rows=1, hole_cols=1)
        assert res.status_code == 200, res.text


class TestExportRejects:
    @pytest.mark.parametrize(
        ("body", "params", "code", "field"),
        [
            (
                {"material_code": "aluminum_5754"},
                {},
                "MATERIAL_NOT_ALLOWED",
                "material_code",
            ),
            ({"thickness_mm": 2.5}, {}, "THICKNESS_NOT_ALLOWED", "thickness_mm"),
            ({"thickness_mm": 6}, {}, "THICKNESS_NOT_ALLOWED", "thickness_mm"),
            ({"thickness_mm": 5}, {"plate_length_mm": 50}, "HOLES_DO_NOT_FIT", "hole_rows"),
            ({"thickness_mm": 5}, {"width_mm": 30}, "HOLES_DO_NOT_FIT", "hole_cols"),
            ({}, {"height_mm": "NaN"}, "INVALID_PARAMETER_TYPE", "height_mm"),
            ({}, {"plate_length_mm": "Infinity"}, "INVALID_PARAMETER_TYPE", "plate_length_mm"),
            ({}, {"hole_rows": True}, "INVALID_PARAMETER_TYPE", "hole_rows"),
            ({}, {"bend_angle_deg": "NaN"}, "INVALID_PARAMETER_TYPE", "bend_angle_deg"),
        ],
    )
    def test_422_з_кодом_і_полем(
        self,
        client: TestClient,
        body: dict[str, Any],
        params: dict[str, Any],
        code: str,
        field: str,
    ) -> None:
        res = _post(client, body, **params)
        assert res.status_code == 422, res.text
        assert (code, field) in {(e["code"], e["field"]) for e in res.json()["detail"]}

    @pytest.mark.parametrize(
        ("field", "bad"), [("width_mm", 0), ("width_mm", -5), ("height_mm", 251), ("hole_rows", 9)]
    )
    def test_діапазони_422_називають_поле(self, client: TestClient, field: str, bad: Any) -> None:
        res = _post(client, **{field: bad})
        assert res.status_code == 422, res.text
        assert field in res.text

    @pytest.mark.parametrize("radius", ["abc", {}, [], None, 999])
    @pytest.mark.parametrize(
        ("body", "params", "field"),
        [
            ({}, {"plate_length_mm": 40}, "plate_length_mm"),
            ({"thickness_mm": 2.5}, {}, "thickness_mm"),
        ],
    )
    def test_радіус_із_запиту_не_псує_відмову(
        self,
        client: TestClient,
        body: dict[str, Any],
        params: dict[str, Any],
        field: str,
        radius: Any,
    ) -> None:
        res = _post(client, body, **params, bend_radius_mm=radius)
        assert res.status_code == 422, res.text
        assert field in res.text
        assert "bend_radius_mm" not in res.text

    @pytest.mark.parametrize("pair", [("up", "down"), ("down", "up"), ("up", "up")])
    def test_гиби_лише_вниз(self, client: TestClient, pair: tuple[str, str]) -> None:
        res = _post(client, bends=[{"direction": d} for d in pair])
        assert res.status_code == 422, res.text
        assert "bends" in res.text


@pytest.mark.parametrize(("a", "b", "x"), [(120, 40, 120), (50, 150, 150)])
def test_габарит_за_довшою_з_пластини_й_лапки(a: float, b: float, x: float) -> None:
    dims = compute_finished_dimensions("furniture_leg", _model(plate_length_mm=a, foot_length_mm=b))
    assert (dims.x_mm, dims.y_mm, dims.z_mm) == (x, 100, 45)


def test_радіус_із_запиту_не_змінює_файлів(client: TestClient) -> None:
    plain, forged = _post(client), _post(client, bend_radius_mm=4)
    assert forged.status_code == 200, forged.text
    for kind in ("dxf", "pdf"):
        assert _artifact(plain, kind) == _artifact(forged, kind)


def test_dxf_і_pdf_байт_у_байт(client: TestClient) -> None:
    first, second = _post(client), _post(client)
    for kind in ("dxf", "pdf"):
        assert _artifact(first, kind) == _artifact(second, kind)


def test_export_приймає_тіло_сайту(client: TestClient) -> None:
    """Сайт надсилає ще кут і напрями гибів (`FurnitureLegParametersSchema`)."""
    site: dict[str, Any] = {
        "bend_angle_deg": 90,
        "bends": [{"direction": "down"}, {"direction": "down"}],
    }
    res = _post(client, **site)
    assert res.status_code == 200, res.text
    assert _artifact(res, "dxf") == _artifact(_post(client), "dxf")
