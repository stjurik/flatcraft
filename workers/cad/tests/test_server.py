"""Тести FastAPI /export — Pydantic-валідація + flow з mock'ed S3."""

from __future__ import annotations

import io
import math
import os
import re
from collections.abc import Iterator
from tempfile import NamedTemporaryFile

import boto3
import ezdxf
import pytest
from ezdxf import bbox
from fastapi.testclient import TestClient
from moto import mock_aws

from flatcraft_cad.server import app


@pytest.fixture(autouse=True)
def _s3_env(monkeypatch: pytest.MonkeyPatch) -> None:
    """moto перехоплює boto3 виклики; ENV-и потрібні лише як placeholder."""
    # S3_ENDPOINT не виставляємо — server fallback на None дає AWS-resolver,
    # який перехоплює moto. У dev/prod значення береться з .env (MinIO/R2).
    monkeypatch.delenv("S3_ENDPOINT", raising=False)
    monkeypatch.setenv("S3_ACCESS_KEY_ID", "test")
    monkeypatch.setenv("S3_SECRET_ACCESS_KEY", "test")
    monkeypatch.setenv("S3_BUCKET", "flatcraft-test")
    monkeypatch.setenv("S3_REGION", "us-east-1")


@pytest.fixture
def aws_with_bucket() -> Iterator[None]:
    """moto перехоплює всі boto3 виклики у scope. Створюємо bucket для тестів."""
    with mock_aws():
        s3 = boto3.client("s3", region_name="us-east-1")
        s3.create_bucket(Bucket="flatcraft-test")
        yield


@pytest.fixture
def client() -> TestClient:
    return TestClient(app)


VALID_PARAMS: dict[str, object] = {
    "legA_mm": 60,
    "legB_mm": 60,
    "bend_radius_mm": 2.5,
    "bend_angle_deg": 90,
    "width_mm": 100,
    "holes": [],
}

Z_VALID_PARAMS: dict[str, object] = {
    "top_flange_mm": 60,
    "bottom_flange_mm": 60,
    "offset_mm": 40,
    "bend_radius_mm": 2.5,
    "bend_angle_deg": 90,
    "width_mm": 100,
    "holes": [],
}


class TestHealth:
    def test_health_повертає_ok(self, client: TestClient) -> None:
        res = client.get("/health")
        assert res.status_code == 200
        assert res.json() == {"status": "ok"}


CORNER_VALID_PARAMS: dict[str, object] = {
    "legA_mm": 50,
    "legB_mm": 50,
    "bend_radius_mm": 2.5,
    "bend_angle_deg": 90,
    "width_mm": 80,
    "hole_diameter_mm": 5,
    "hole_rows": 1,
    "hole_cols": 2,
    "hole_margin_mm": 12,
}


WALL_SHELF_VALID_PARAMS: dict[str, object] = {
    "back_height_mm": 80,
    "shelf_depth_mm": 150,
    "front_lip_mm": 20,
    "bend_radius_mm": 2.5,
    "bend_angle_deg": 90,
    "width_mm": 300,
    "mount_hole_diameter_mm": 6,
    "mount_hole_rows": 2,
    "mount_hole_cols": 2,
    "mount_hole_margin_mm": 15,
}


PERFORATED_PANEL_VALID_PARAMS: dict[str, object] = {
    "length_mm": 200,
    "width_mm": 150,
    "hole_shape": "square",
    "hole_size_mm": 8,
    "pitch_x_mm": 20,
    "pitch_y_mm": 20,
    "margin_mm": 15,
    "rib_height_mm": 30,
    "bend_radius_mm": 2.5,
    "bend_angle_deg": 90,
}

ENCLOSED_SHELF_VALID_PARAMS: dict[str, object] = {
    "width_mm": 600,
    "depth_mm": 200,
    "bend_radius_mm": 2.5,
    "bend_angle_deg": 90,
    "bends": [
        {"direction": "up"},
        {"direction": "up"},
        {"direction": "up"},
        {"direction": "up"},
    ],
    "side_perforation": None,
    "stiffening_rib": None,
}


class TestExportValidation:
    def test_невалідний_template_slug_422(self, client: TestClient) -> None:
        res = client.post(
            "/export",
            json={
                "template_slug": "non_existent_template",
                "parameters": VALID_PARAMS,
                "thickness_mm": 2,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
            },
        )
        assert res.status_code == 422
        assert res.json()["detail"][0]["type"] == "literal_error", res.text

    def test_leg_a_за_межами_422(self, client: TestClient) -> None:
        res = client.post(
            "/export",
            json={
                "template_slug": "l_bracket",
                "parameters": {**VALID_PARAMS, "legA_mm": 10},
                "thickness_mm": 2,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
            },
        )
        assert res.status_code == 422
        assert res.json()["detail"].startswith("invalid_parameters"), res.text
        assert "\nlegA_mm\n" in res.json()["detail"], res.text

    @pytest.mark.parametrize(
        "density",
        [0, -1, 25000.01, True, False, None],
        ids=["нуль", "мінус", "понад-25000", "true", "false", "null"],
    )
    def test_невалідна_густина_422(self, client: TestClient, density: object) -> None:
        """PR #335 (рецензія Flash): межі `density_kg_m3` (> 0, ≤ 25000, не bool)
        були лише в оракулі задачі 062, а не в тестах воркера. Воркер —
        остання лінія (ADR-019): густина, що прийшла повз api, не дає 200."""
        res = client.post(
            "/export",
            json={
                "template_slug": "l_bracket",
                "parameters": VALID_PARAMS,
                "thickness_mm": 2,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": density,
            },
        )
        assert res.status_code == 422, res.text

    def test_без_густини_422_а_не_дефолт_7850(self, client: TestClient) -> None:
        res = client.post(
            "/export",
            json={
                "template_slug": "l_bracket",
                "parameters": VALID_PARAMS,
                "thickness_mm": 2,
                "material_code": "cold_rolled_steel",
            },
        )
        assert res.status_code == 422, res.text

    def test_невідоме_поле_у_request_422(self, client: TestClient) -> None:
        res = client.post(
            "/export",
            json={
                "template_slug": "l_bracket",
                "parameters": VALID_PARAMS,
                "thickness_mm": 2,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
                "extra_garbage": "x",
            },
        )
        assert res.status_code == 422
        assert res.json()["detail"][0]["type"] == "extra_forbidden", res.text


class TestExportHappy:
    def test_успішний_експорт_заливає_dxf_і_pdf_артефакти(
        self, client: TestClient, aws_with_bucket: None
    ) -> None:
        res = client.post(
            "/export",
            json={
                "template_slug": "l_bracket",
                "parameters": VALID_PARAMS,
                "thickness_mm": 2,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
            },
        )
        assert res.status_code == 200, res.text
        body = res.json()
        assert "artifacts" in body
        assert set(body["artifacts"].keys()) == {"dxf", "pdf"}

        s3 = boto3.client("s3", region_name="us-east-1")

        for kind, content_type in [("dxf", "application/dxf"), ("pdf", "application/pdf")]:
            art = body["artifacts"][kind]
            assert art["bytes"] > 0
            assert art["s3_key"].startswith("exports/")
            assert art["s3_key"].endswith(f"_l_bracket.{kind}")
            # SigV2 (Signature=) або SigV4 (X-Amz-Signature) — обидва ОК.
            assert "Signature=" in art["url"] or "X-Amz-Signature" in art["url"]
            head = s3.head_object(Bucket=os.environ["S3_BUCKET"], Key=art["s3_key"])
            assert head["ContentLength"] == art["bytes"]
            assert head["ContentType"] == content_type

    def test_dxf_і_pdf_мають_спільний_timestamp_у_s3_key(
        self, client: TestClient, aws_with_bucket: None
    ) -> None:
        """Один HTTP-виклик → один timestamp prefix для обох артефактів,
        щоб у бакеті dxf і pdf лежали поруч одного export'у."""
        res = client.post(
            "/export",
            json={
                "template_slug": "l_bracket",
                "parameters": VALID_PARAMS,
                "thickness_mm": 2,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
            },
        )
        body = res.json()
        dxf_prefix = body["artifacts"]["dxf"]["s3_key"].rsplit(".", 1)[0]
        pdf_prefix = body["artifacts"]["pdf"]["s3_key"].rsplit(".", 1)[0]
        assert dxf_prefix == pdf_prefix

    def test_детермінізм_однакові_params_однакові_байти(
        self, client: TestClient, aws_with_bucket: None
    ) -> None:
        payload = {
            "template_slug": "l_bracket",
            "parameters": VALID_PARAMS,
            "thickness_mm": 2,
            "material_code": "cold_rolled_steel",
            "density_kg_m3": 7850,
        }
        a = client.post("/export", json=payload).json()
        b = client.post("/export", json=payload).json()
        assert a["artifacts"]["dxf"]["bytes"] == b["artifacts"]["dxf"]["bytes"]
        assert a["artifacts"]["pdf"]["bytes"] == b["artifacts"]["pdf"]["bytes"]
        s3 = boto3.client("s3", region_name="us-east-1")
        for kind in ("dxf", "pdf"):
            body_a = s3.get_object(
                Bucket=os.environ["S3_BUCKET"], Key=a["artifacts"][kind]["s3_key"]
            )["Body"].read()
            body_b = s3.get_object(
                Bucket=os.environ["S3_BUCKET"], Key=b["artifacts"][kind]["s3_key"]
            )["Body"].read()
            assert body_a == body_b, f"{kind} not deterministic"


class TestZBracketExport:
    def test_z_bracket_успішний_експорт_dxf_і_pdf(
        self, client: TestClient, aws_with_bucket: None
    ) -> None:
        res = client.post(
            "/export",
            json={
                "template_slug": "z_bracket",
                "parameters": Z_VALID_PARAMS,
                "thickness_mm": 2,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
            },
        )
        assert res.status_code == 200, res.text
        body = res.json()
        assert "artifacts" in body
        for kind in ("dxf", "pdf"):
            art = body["artifacts"][kind]
            assert art["bytes"] > 0
            assert art["s3_key"].endswith(f"_z_bracket.{kind}")

    def test_z_bracket_offset_за_межами_422(
        self, client: TestClient, aws_with_bucket: None
    ) -> None:
        res = client.post(
            "/export",
            json={
                "template_slug": "z_bracket",
                "parameters": {**Z_VALID_PARAMS, "offset_mm": 10},
                "thickness_mm": 2,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
            },
        )
        assert res.status_code == 422
        assert res.json()["detail"].startswith("invalid_parameters"), res.text
        assert "\noffset_mm\n" in res.json()["detail"], res.text

    def test_l_і_z_bracket_дають_різні_артефакти(
        self, client: TestClient, aws_with_bucket: None
    ) -> None:
        l_res = client.post(
            "/export",
            json={
                "template_slug": "l_bracket",
                "parameters": VALID_PARAMS,
                "thickness_mm": 2,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
            },
        ).json()
        z_res = client.post(
            "/export",
            json={
                "template_slug": "z_bracket",
                "parameters": Z_VALID_PARAMS,
                "thickness_mm": 2,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
            },
        ).json()
        s3 = boto3.client("s3", region_name="us-east-1")
        l_dxf = s3.get_object(
            Bucket=os.environ["S3_BUCKET"], Key=l_res["artifacts"]["dxf"]["s3_key"]
        )["Body"].read()
        z_dxf = s3.get_object(
            Bucket=os.environ["S3_BUCKET"], Key=z_res["artifacts"]["dxf"]["s3_key"]
        )["Body"].read()
        assert l_dxf != z_dxf


class TestCornerAngleExport:
    def test_corner_angle_успішний_експорт_dxf_і_pdf(
        self, client: TestClient, aws_with_bucket: None
    ) -> None:
        res = client.post(
            "/export",
            json={
                "template_slug": "corner_angle",
                "parameters": CORNER_VALID_PARAMS,
                "thickness_mm": 2,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
            },
        )
        assert res.status_code == 200, res.text
        body = res.json()
        for kind in ("dxf", "pdf"):
            art = body["artifacts"][kind]
            assert art["bytes"] > 0
            assert art["s3_key"].endswith(f"_corner_angle.{kind}")

    def test_corner_angle_hole_rows_за_межами_422(
        self, client: TestClient, aws_with_bucket: None
    ) -> None:
        res = client.post(
            "/export",
            json={
                "template_slug": "corner_angle",
                "parameters": {**CORNER_VALID_PARAMS, "hole_rows": 6},
                "thickness_mm": 2,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
            },
        )
        assert res.status_code == 422
        assert res.json()["detail"].startswith("invalid_parameters"), res.text
        assert "\nhole_rows\n" in res.json()["detail"], res.text

    def test_corner_angle_dxf_має_inner_cuts_layer(
        self, client: TestClient, aws_with_bucket: None
    ) -> None:
        """1×2 grid × 2 полиці = 4 отвори → DXF має CIRCLE entities на LASER_CUT (ADR-024)."""
        res = client.post(
            "/export",
            json={
                "template_slug": "corner_angle",
                "parameters": CORNER_VALID_PARAMS,
                "thickness_mm": 2,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
            },
        ).json()
        s3 = boto3.client("s3", region_name="us-east-1")
        dxf_bytes = s3.get_object(
            Bucket=os.environ["S3_BUCKET"], Key=res["artifacts"]["dxf"]["s3_key"]
        )["Body"].read()
        dxf_text = dxf_bytes.decode("utf-8")
        # 4 CIRCLE entities, всі на LASER_CUT (ADR-024: 2 шари, отвори color 5).
        assert dxf_text.count("\nCIRCLE\n") == 4
        assert "LASER_CUT" in dxf_text
        assert "INNER_CUTS" not in dxf_text

    def test_l_і_corner_angle_дають_різні_артефакти(
        self, client: TestClient, aws_with_bucket: None
    ) -> None:
        """corner_angle і L-bracket з однаковими розмірами полиць мають
        різні DXF через grid отворів у corner_angle."""
        l_res = client.post(
            "/export",
            json={
                "template_slug": "l_bracket",
                "parameters": {**VALID_PARAMS, "legA_mm": 50, "legB_mm": 50, "width_mm": 80},
                "thickness_mm": 2,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
            },
        ).json()
        c_res = client.post(
            "/export",
            json={
                "template_slug": "corner_angle",
                "parameters": CORNER_VALID_PARAMS,
                "thickness_mm": 2,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
            },
        ).json()
        s3 = boto3.client("s3", region_name="us-east-1")
        l_dxf = s3.get_object(
            Bucket=os.environ["S3_BUCKET"], Key=l_res["artifacts"]["dxf"]["s3_key"]
        )["Body"].read()
        c_dxf = s3.get_object(
            Bucket=os.environ["S3_BUCKET"], Key=c_res["artifacts"]["dxf"]["s3_key"]
        )["Body"].read()
        assert l_dxf != c_dxf


class TestWallShelfExport:
    def test_wall_shelf_успішний_експорт_dxf_і_pdf(
        self, client: TestClient, aws_with_bucket: None
    ) -> None:
        res = client.post(
            "/export",
            json={
                "template_slug": "wall_shelf",
                "parameters": WALL_SHELF_VALID_PARAMS,
                "thickness_mm": 2,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
            },
        )
        assert res.status_code == 200, res.text
        body = res.json()
        for kind in ("dxf", "pdf"):
            art = body["artifacts"][kind]
            assert art["bytes"] > 0
            assert art["s3_key"].endswith(f"_wall_shelf.{kind}")

    def test_wall_shelf_back_за_межами_422(self, client: TestClient, aws_with_bucket: None) -> None:
        res = client.post(
            "/export",
            json={
                "template_slug": "wall_shelf",
                "parameters": {**WALL_SHELF_VALID_PARAMS, "back_height_mm": 10},
                "thickness_mm": 2,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
            },
        )
        assert res.status_code == 422
        assert res.json()["detail"].startswith("invalid_parameters"), res.text
        assert "\nback_height_mm\n" in res.json()["detail"], res.text

    def test_wall_shelf_без_lip_має_1_bend(self, client: TestClient, aws_with_bucket: None) -> None:
        """front_lip=0 → DXF має лише 1 лінію гибу (не 2). ADR-024: рахуємо
        LINE-entities на BEND_LINES, бо текстових BEND-анотацій у DXF немає."""
        # З lip: 2 bend lines.
        with_lip_res = client.post(
            "/export",
            json={
                "template_slug": "wall_shelf",
                "parameters": WALL_SHELF_VALID_PARAMS,
                "thickness_mm": 2,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
            },
        ).json()
        # Без lip: 1 bend line.
        without_lip_res = client.post(
            "/export",
            json={
                "template_slug": "wall_shelf",
                "parameters": {**WALL_SHELF_VALID_PARAMS, "front_lip_mm": 0},
                "thickness_mm": 2,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
            },
        ).json()
        s3 = boto3.client("s3", region_name="us-east-1")
        with_lip = (
            s3.get_object(
                Bucket=os.environ["S3_BUCKET"],
                Key=with_lip_res["artifacts"]["dxf"]["s3_key"],
            )["Body"]
            .read()
            .decode("utf-8")
        )
        without_lip = (
            s3.get_object(
                Bucket=os.environ["S3_BUCKET"],
                Key=without_lip_res["artifacts"]["dxf"]["s3_key"],
            )["Body"]
            .read()
            .decode("utf-8")
        )
        # Лінії гибу = LINE-entities (outer — LWPOLYLINE, отвори — CIRCLE).
        assert with_lip.count("\nLINE\n") == 2
        assert without_lip.count("\nLINE\n") == 1

    def test_wall_shelf_dxf_має_4_inner_cuts_circles(
        self, client: TestClient, aws_with_bucket: None
    ) -> None:
        """2×2 mount holes = 4 CIRCLE entities на LASER_CUT (ADR-024)."""
        res = client.post(
            "/export",
            json={
                "template_slug": "wall_shelf",
                "parameters": WALL_SHELF_VALID_PARAMS,
                "thickness_mm": 2,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
            },
        ).json()
        s3 = boto3.client("s3", region_name="us-east-1")
        dxf = (
            s3.get_object(Bucket=os.environ["S3_BUCKET"], Key=res["artifacts"]["dxf"]["s3_key"])[
                "Body"
            ]
            .read()
            .decode("utf-8")
        )
        assert dxf.count("\nCIRCLE\n") == 4
        assert "LASER_CUT" in dxf
        assert "INNER_CUTS" not in dxf


class TestPerforatedPanelExport:
    def test_perforated_panel_успішний_експорт_dxf_і_pdf(
        self, client: TestClient, aws_with_bucket: None
    ) -> None:
        res = client.post(
            "/export",
            json={
                "template_slug": "perforated_panel",
                "parameters": PERFORATED_PANEL_VALID_PARAMS,
                "thickness_mm": 2,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
            },
        )
        assert res.status_code == 200, res.text
        body = res.json()
        for kind in ("dxf", "pdf"):
            art = body["artifacts"][kind]
            assert art["bytes"] > 0
            assert art["s3_key"].endswith(f"_perforated_panel.{kind}")

    def test_perforated_panel_pitch_x_за_межами_422(
        self, client: TestClient, aws_with_bucket: None
    ) -> None:
        res = client.post(
            "/export",
            json={
                "template_slug": "perforated_panel",
                "parameters": {**PERFORATED_PANEL_VALID_PARAMS, "pitch_x_mm": 5},
                "thickness_mm": 2,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
            },
        )
        assert res.status_code == 422
        # Відмовляє гейт перфорації (validate_export_perforation), а не схема.
        assert {(e["code"], e["field"]) for e in res.json()["detail"]} == {
            ("HOLES_OVERLAP", "pitch_x_mm")
        }, res.text

    def test_perforated_panel_dxf_layers_and_holes(
        self, client: TestClient, aws_with_bucket: None
    ) -> None:
        """Ребриста панель (ADR-031): square-перфо → LWPOLYLINE; 4 кутові Ø5.5 →
        CIRCLE; є BEND_LINES (4 ребра); ADR-024: жодного TEXT у DXF."""
        res = client.post(
            "/export",
            json={
                "template_slug": "perforated_panel",
                "parameters": PERFORATED_PANEL_VALID_PARAMS,
                "thickness_mm": 2,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
            },
        ).json()
        s3 = boto3.client("s3", region_name="us-east-1")
        dxf = (
            s3.get_object(Bucket=os.environ["S3_BUCKET"], Key=res["artifacts"]["dxf"]["s3_key"])[
                "Body"
            ]
            .read()
            .decode("utf-8")
        )
        # ADR-024: у DXF немає TEXT/BEND-анотацій.
        assert dxf.count("BEND ") == 0
        assert "\nTEXT\n" not in dxf
        # Квадратна перфо → LWPOLYLINE; рівно 4 CIRCLE — кутові установочні отвори.
        assert dxf.count("\nCIRCLE\n") == 4
        # Лоток має 4 лінії гибу.
        assert "BEND_LINES" in dxf
        assert "LASER_CUT" in dxf
        assert "INNER_CUTS" not in dxf

    def test_perforated_panel_pitch_впливає_на_кількість_отворів(
        self, client: TestClient, aws_with_bucket: None
    ) -> None:
        """Більший pitch → менше отворів у DXF (square-перфо → LWPOLYLINE)."""
        small_pitch = client.post(
            "/export",
            json={
                "template_slug": "perforated_panel",
                "parameters": PERFORATED_PANEL_VALID_PARAMS,
                "thickness_mm": 2,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
            },
        ).json()
        big_pitch = client.post(
            "/export",
            json={
                "template_slug": "perforated_panel",
                "parameters": {
                    **PERFORATED_PANEL_VALID_PARAMS,
                    "pitch_x_mm": 50,
                    "pitch_y_mm": 50,
                },
                "thickness_mm": 2,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
            },
        ).json()
        s3 = boto3.client("s3", region_name="us-east-1")
        small = (
            s3.get_object(
                Bucket=os.environ["S3_BUCKET"], Key=small_pitch["artifacts"]["dxf"]["s3_key"]
            )["Body"]
            .read()
            .decode("utf-8")
        )
        big = (
            s3.get_object(
                Bucket=os.environ["S3_BUCKET"], Key=big_pitch["artifacts"]["dxf"]["s3_key"]
            )["Body"]
            .read()
            .decode("utf-8")
        )
        assert small.count("\nLWPOLYLINE\n") > big.count("\nLWPOLYLINE\n")


class TestEnclosedShelfExport:
    """Issue #237 п.1 (рішення yurii 2026-10-14 «3а»): лише 'up'."""

    def test_enclosed_shelf_успішний_експорт_dxf_і_pdf(
        self, client: TestClient, aws_with_bucket: None
    ) -> None:
        res = client.post(
            "/export",
            json={
                "template_slug": "enclosed_shelf",
                "parameters": ENCLOSED_SHELF_VALID_PARAMS,
                "thickness_mm": 2,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
            },
        )
        assert res.status_code == 200, res.text
        body = res.json()
        for kind in ("dxf", "pdf"):
            art = body["artifacts"][kind]
            assert art["bytes"] > 0
            assert art["s3_key"].endswith(f"_enclosed_shelf.{kind}")

    def test_enclosed_shelf_down_422(self, client: TestClient, aws_with_bucket: None) -> None:
        res = client.post(
            "/export",
            json={
                "template_slug": "enclosed_shelf",
                "parameters": {
                    **ENCLOSED_SHELF_VALID_PARAMS,
                    "bends": [
                        {"direction": "up"},
                        {"direction": "down"},
                        {"direction": "up"},
                        {"direction": "up"},
                    ],
                },
                "thickness_mm": 2,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
            },
        )
        assert res.status_code == 422
        # Саме через напрям: шлях `bends.1.direction` дає лише Pydantic-валідатор шаблону
        # (у вхідному JSON, який FastAPI повторює в 422, такого рядка немає).
        assert "bends.1.direction" in res.json()["detail"], res.text


class TestExportIdPermalink:
    """Issue #70: export_id → QR-permalink {BASE_URL}/f/{export_id} у PDF."""

    def test_export_id_плюс_base_url_дає_permalink_у_pdf(
        self, client: TestClient, aws_with_bucket: None, monkeypatch: pytest.MonkeyPatch
    ) -> None:
        monkeypatch.setenv("BASE_URL", "https://hart.crimea.ua")
        export_id = "00000000-1111-2222-3333-444444444444"
        res = client.post(
            "/export",
            json={
                "template_slug": "l_bracket",
                "parameters": VALID_PARAMS,
                "thickness_mm": 2,
                "export_id": export_id,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
            },
        )
        assert res.status_code == 200, res.text
        pdf_key = res.json()["artifacts"]["pdf"]["s3_key"]
        s3 = boto3.client("s3", region_name="us-east-1")
        pdf_bytes = s3.get_object(Bucket=os.environ["S3_BUCKET"], Key=pdf_key)["Body"].read()

        from pypdf import PdfReader

        with NamedTemporaryFile(suffix=".pdf") as f:
            f.write(pdf_bytes)
            f.flush()
            text = PdfReader(f.name).pages[0].extract_text() or ""
        # QR-текстова мітка обрізана до 48 символів (_draw_qr) — перевіряємо
        # префікс permalink, повний export_id закодований лише у самому QR-зображенні.
        assert "QR: https://hart.crimea.ua/f/" in text
        assert "flatcraft://" not in text

    def test_без_export_id_лишається_fallback_scheme(
        self, client: TestClient, aws_with_bucket: None, monkeypatch: pytest.MonkeyPatch
    ) -> None:
        monkeypatch.setenv("BASE_URL", "https://hart.crimea.ua")
        res = client.post(
            "/export",
            json={
                "template_slug": "l_bracket",
                "parameters": VALID_PARAMS,
                "thickness_mm": 2,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
            },
        )
        assert res.status_code == 200, res.text
        pdf_key = res.json()["artifacts"]["pdf"]["s3_key"]
        s3 = boto3.client("s3", region_name="us-east-1")
        pdf_bytes = s3.get_object(Bucket=os.environ["S3_BUCKET"], Key=pdf_key)["Body"].read()

        from pypdf import PdfReader

        with NamedTemporaryFile(suffix=".pdf") as f:
            f.write(pdf_bytes)
            f.flush()
            text = PdfReader(f.name).pages[0].extract_text() or ""
        assert "flatcraft://l_bracket/" in text
        # BETA-watermark footer (feedback@hart.crimea.ua) теж містить домен —
        # перевіряємо саме відсутність QR-permalink шляху, а не домену взагалі.
        assert "QR: https://hart.crimea.ua/f/" not in text


class TestSheetAndHolesGateParity:
    """Воркер дублює TS export-gate (CLAUDE.md §7 п.4, docs/07 §3, рішення
    yurii 2026-10-11: правило — від краю отвору, поле — від центру): та сама
    межа, що й API-gate. Остання лінія оборони, навіть якщо API обійдено."""

    def test_enclosed_shelf_t8_r5_900x300_sheet_exceeds_max_length_422(
        self, client: TestClient
    ) -> None:
        # flat_bottom + 2·BA + 2·(depth-tr) ≈ 1472мм > max_bend_length_mm=1000 для t=8.
        res = client.post(
            "/export",
            json={
                "template_slug": "enclosed_shelf",
                "parameters": {
                    **ENCLOSED_SHELF_VALID_PARAMS,
                    "width_mm": 900,
                    "depth_mm": 300,
                    "bend_radius_mm": 5,
                },
                "thickness_mm": 8,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
            },
        )
        assert res.status_code == 422, res.text
        assert any(e["code"] == "SHEET_EXCEEDS_MAX_LENGTH" for e in res.json()["detail"])

    @pytest.mark.parametrize(
        ("distance_from_bend_mm", "diameter_mm", "expected_status"),
        [
            (9.4, 6, 422),  # a·t+R − 0.1 (край 6.4 < 6.5)
            (6.5, 6, 422),  # головний регресійний кейс — «від центру» пройшло б
            (9.5, 6, 200),  # рівно межа (край 6.5) — допустимо
            (9.5, 8, 422),  # той самий D, більший діаметр → край 5.5 < 6.5
            (30, 6, 200),  # контроль, далеко від межі
            # 9.7 - 6.4/2 = 6.499999999999999 (IEEE-754) — без допуску 1e-9
            # хибно блокує геометрично валідний отвір (рівно на межі 6.5).
            (9.7, 6.4, 200),
            (9.69, 6.4, 422),  # дійсно ближче за межу — допуск не маскує
        ],
    )
    def test_l_bracket_cold_rolled_hole_edge_parity(
        self,
        client: TestClient,
        aws_with_bucket: None,
        distance_from_bend_mm: float,
        diameter_mm: float,
        expected_status: int,
    ) -> None:
        res = client.post(
            "/export",
            json={
                "template_slug": "l_bracket",
                "parameters": {
                    **VALID_PARAMS,
                    "holes": [
                        {
                            "leg": "A",
                            "distance_from_edge_mm": 20,
                            "distance_from_bend_mm": distance_from_bend_mm,
                            "diameter_mm": diameter_mm,
                        }
                    ],
                },
                "thickness_mm": 2,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
            },
        )
        assert res.status_code == expected_status, res.text
        if expected_status == 422:
            assert any(e["code"] == "HOLE_TOO_CLOSE_TO_BEND" for e in res.json()["detail"])

    def test_l_bracket_aluminum_5754_d85_ok(
        self, client: TestClient, aws_with_bucket: None
    ) -> None:
        # aluminum_5754 a=1.5, t=2, R=2.5 → мінімум від краю 5.5; D=8.5,Ø6 → край=5.5 — межа.
        res = client.post(
            "/export",
            json={
                "template_slug": "l_bracket",
                "parameters": {
                    **VALID_PARAMS,
                    "holes": [
                        {
                            "leg": "A",
                            "distance_from_edge_mm": 20,
                            "distance_from_bend_mm": 8.5,
                            "diameter_mm": 6,
                        }
                    ],
                },
                "thickness_mm": 2,
                "material_code": "aluminum_5754",
                "density_kg_m3": 7850,
            },
        )
        assert res.status_code == 200, res.text

    def test_z_bracket_segment_t_d65_422(self, client: TestClient) -> None:
        res = client.post(
            "/export",
            json={
                "template_slug": "z_bracket",
                "parameters": {
                    **Z_VALID_PARAMS,
                    "holes": [
                        {
                            "segment": "T",
                            "distance_from_edge_mm": 20,
                            "distance_from_bend_mm": 6.5,
                            "diameter_mm": 6,
                        }
                    ],
                },
                "thickness_mm": 2,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
            },
        )
        assert res.status_code == 422, res.text
        assert any(e["code"] == "HOLE_TOO_CLOSE_TO_BEND" for e in res.json()["detail"])

    def test_z_bracket_segment_t_d12_control_ok(
        self, client: TestClient, aws_with_bucket: None
    ) -> None:
        res = client.post(
            "/export",
            json={
                "template_slug": "z_bracket",
                "parameters": {
                    **Z_VALID_PARAMS,
                    "holes": [
                        {
                            "segment": "T",
                            "distance_from_edge_mm": 20,
                            "distance_from_bend_mm": 12,
                            "diameter_mm": 6,
                        }
                    ],
                },
                "thickness_mm": 2,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
            },
        )
        assert res.status_code == 200, res.text

    def test_enclosed_shelf_t2_defaults_control_ok(
        self, client: TestClient, aws_with_bucket: None
    ) -> None:
        res = client.post(
            "/export",
            json={
                "template_slug": "enclosed_shelf",
                "parameters": ENCLOSED_SHELF_VALID_PARAMS,
                "thickness_mm": 2,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
            },
        )
        assert res.status_code == 200, res.text

    def test_export_id_без_base_url_env_теж_fallback(
        self, client: TestClient, aws_with_bucket: None, monkeypatch: pytest.MonkeyPatch
    ) -> None:
        monkeypatch.delenv("BASE_URL", raising=False)
        res = client.post(
            "/export",
            json={
                "template_slug": "l_bracket",
                "parameters": VALID_PARAMS,
                "thickness_mm": 2,
                "export_id": "00000000-1111-2222-3333-444444444444",
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
            },
        )
        assert res.status_code == 200, res.text
        pdf_key = res.json()["artifacts"]["pdf"]["s3_key"]
        s3 = boto3.client("s3", region_name="us-east-1")
        pdf_bytes = s3.get_object(Bucket=os.environ["S3_BUCKET"], Key=pdf_key)["Body"].read()

        from pypdf import PdfReader

        with NamedTemporaryFile(suffix=".pdf") as f:
            f.write(pdf_bytes)
            f.flush()
            text = PdfReader(f.name).pages[0].extract_text() or ""
        assert "flatcraft://l_bracket/" in text

    # z_bracket t=10 R=5 (max_bend_length_mm=1000, allowed_inner_radius_mm=[5.0]
    # — тож ratio=R/t=0.5 фіксований для будь-якої геометрії при цій товщині),
    # top=bottom=400, offset=219: flat_sum=(400-15)+(219-15)+(400-15)=974.
    # BA(K) = (π/2)·(5+10·K); ratio=0.5 ∈ [0,1) → multiplier 0.85 для ВСІХ
    # материалів групи "carbon_alu_galv_only" (t=10 не допускає stainless).
    # hot_rolled_steel: K=0.42·0.85=0.357 → heightMm=974+2·BA≈1000.923 (>1000)
    #   → SHEET_EXCEEDS_MAX_LENGTH.
    # aluminum_5754: K=0.33·0.85=0.2805 → heightMm≈998.520 (<1000) → валідно.
    #
    # Регресія (issue #246, ADR-043, рішення yurii 2026-10-14 «1а»): гейт і
    # воркер мають рахувати ОДНАКОВИЙ K, виведений з `material_code` через
    # `compute_k_factor` — не фіксований. Якщо гейт замінити на хардкод,
    # результат не залежатиме від матеріалу, хоча реальна розгортка — залежить.
    PARAMS_T10_R5 = {
        **Z_VALID_PARAMS,
        "top_flange_mm": 400,
        "bottom_flange_mm": 400,
        "offset_mm": 219,
        "bend_radius_mm": 5,
    }

    def test_z_bracket_t10_hot_rolled_steel_перевищує_max_length_422(
        self, client: TestClient, aws_with_bucket: None
    ) -> None:
        # `aws_with_bucket` тут не для happy-path — захист від мутанта, що
        # пропускає SHEET-гейт: якщо валідація помилково не впаде у 422, код
        # піде далі у CAD-генерацію + S3-upload, а без мокнутого `mock_aws()`
        # boto3 намагається реальний network call (у сендбоксі — зависання
        # на connect-timeout) замість швидкого AssertionError.
        res = client.post(
            "/export",
            json={
                "template_slug": "z_bracket",
                "parameters": self.PARAMS_T10_R5,
                "thickness_mm": 10,
                "material_code": "hot_rolled_steel",
                "density_kg_m3": 7850,
            },
        )
        assert res.status_code == 422, res.text
        assert any(e["code"] == "SHEET_EXCEEDS_MAX_LENGTH" for e in res.json()["detail"])

    def test_z_bracket_t10_aluminum_5754_контроль_не_перевищує_max_length(
        self, client: TestClient, aws_with_bucket: None
    ) -> None:
        """Та сама геометрія, інший матеріал (менший базовий K) → габарит
        ≈998.52мм < 1000мм → не SHEET_EXCEEDS_MAX_LENGTH (контроль до
        попереднього теста: різниця лише у material_code)."""
        res = client.post(
            "/export",
            json={
                "template_slug": "z_bracket",
                "parameters": self.PARAMS_T10_R5,
                "thickness_mm": 10,
                "material_code": "aluminum_5754",
                "density_kg_m3": 7850,
            },
        )
        assert res.status_code == 200, res.text


class TestKFactorAffectsRealGeometry:
    """Issue #246 (ADR-043, рішення yurii 2026-10-14 «1а»): K-фактор реальної
    розгортки, записаної у DXF, залежить від `material_code` — не лише
    результат sheet-гейту (`TestSheetGateUsesComputeKFactorByMaterial` у
    test_sheet_holes_gate.py перевіряє гейт; тут — САМ артефакт).

    Мутант, який цей тест ловить: якщо `server.py::_generate_l_bracket`
    замінити `k_factor = compute_k_factor(...)` на хардкод (напр. `0.4`),
    гейт (окремий виклик `validate_export_sheet`) цього не помітить — і
    раніше ніщо в тестах не перевіряло, що РЕАЛЬНИЙ DXF теж змінюється.

    legA=60, legB=50, width=30, t=2 — довжина розгортки L = (legB-t-R) +
    BA(K) + (legA-t-R); Δ між двома материалами при тих самих (t, R) =
    (π/2)·(K1−K2)·t (кут 90°, той самий доданок, що й `computeBendAllowanceMm`).
    """

    def _blank_length_mm(self, client: TestClient, material_code: str, r: float) -> float:
        width_mm = 30.0
        res = client.post(
            "/export",
            json={
                "template_slug": "l_bracket",
                "parameters": {
                    "legA_mm": 60,
                    "legB_mm": 50,
                    "bend_radius_mm": r,
                    "bend_angle_deg": 90,
                    "width_mm": width_mm,
                    "holes": [],
                },
                "thickness_mm": 2,
                "material_code": material_code,
                "density_kg_m3": 7850,
            },
        )
        assert res.status_code == 200, res.text
        key = res.json()["artifacts"]["dxf"]["s3_key"]
        s3 = boto3.client("s3", region_name="us-east-1")
        data = s3.get_object(Bucket=os.environ["S3_BUCKET"], Key=key)["Body"].read().decode()
        doc = ezdxf.read(io.StringIO(data))  # type: ignore[attr-defined]
        ext = bbox.extents(doc.modelspace().query('*[layer=="LASER_CUT"]'))
        sx, sy = float(ext.size.x), float(ext.size.y)
        assert min(abs(sx - width_mm), abs(sy - width_mm)) < 1e-6, ("ширина не знайдена", sx, sy)
        return sx if abs(sy - width_mm) < 1e-6 else sy

    @pytest.mark.parametrize(
        ("material1", "material2", "r", "expected_delta"),
        [
            # ratio=R/t=1.25 ∈ [1,3) → multiplier 1.0 для обох.
            ("aluminum_amg3", "cold_rolled_steel", 2.5, math.pi / 2 * (0.33 - 0.40) * 2.0),
            ("stainless_304", "cold_rolled_steel", 2.5, math.pi / 2 * (0.45 - 0.40) * 2.0),
            # ratio=R/t=0.5 ∈ [0,1) → multiplier 0.85 для обох.
            ("aluminum_5754", "cold_rolled_steel", 1.0, math.pi / 2 * (0.33 - 0.40) * 0.85 * 2.0),
        ],
    )
    def test_l_bracket_довжина_dxf_залежить_від_материалу(
        self,
        client: TestClient,
        aws_with_bucket: None,
        material1: str,
        material2: str,
        r: float,
        expected_delta: float,
    ) -> None:
        length1 = self._blank_length_mm(client, material1, r)
        length2 = self._blank_length_mm(client, material2, r)
        assert length1 - length2 == pytest.approx(expected_delta, abs=1e-6)

    def test_l_bracket_однаковий_k_для_galvanized_і_cold_rolled(
        self, client: TestClient, aws_with_bucket: None
    ) -> None:
        """Контроль: galvanized_steel і cold_rolled_steel мають однаковий
        базовий K=0.40 — довжина розгортки має бути ІДЕНТИЧНОЮ (Δ=0)."""
        length_galvanized = self._blank_length_mm(client, "galvanized_steel", 2.5)
        length_cold_rolled = self._blank_length_mm(client, "cold_rolled_steel", 2.5)
        assert length_galvanized == pytest.approx(length_cold_rolled, abs=1e-9)


class TestKFactorByMaterialAllTemplates:
    """Issue #246, рецензія Flash до PR #260: K за матеріалом — у КОЖНОМУ шаблоні,
    не лише l_bracket. Мутант «k_factor = 0.4 у `_generate_<шаблон>`» або
    «"0.40" у таблиці гибів PDF» тепер червоніє для свого шаблону.

    Алюміній (K=0.33 при 1 ≤ R/t < 3) проти холоднокатаної сталі (K=0.40) на тих
    самих параметрах: кожен гиб коротшає, тож сума габаритів розгортки менша.
    """

    TEMPLATES = [
        ("l_bracket", VALID_PARAMS),
        ("z_bracket", Z_VALID_PARAMS),
        ("corner_angle", CORNER_VALID_PARAMS),
        ("wall_shelf", WALL_SHELF_VALID_PARAMS),
        ("perforated_panel", PERFORATED_PANEL_VALID_PARAMS),
        ("enclosed_shelf", ENCLOSED_SHELF_VALID_PARAMS),
    ]
    # Шаблони з колонкою «K» у таблиці гибів PDF.
    BEND_TABLE_TEMPLATES = ["l_bracket", "z_bracket", "corner_angle", "wall_shelf"]

    def _export(
        self, client: TestClient, slug: str, params: dict[str, object], material: str
    ) -> tuple[str, str]:
        res = client.post(
            "/export",
            json={
                "template_slug": slug,
                "parameters": params,
                "thickness_mm": 2,
                "material_code": material,
                "density_kg_m3": 7850,
            },
        )
        assert res.status_code == 200, res.text
        s3 = boto3.client("s3", region_name="us-east-1")
        art = res.json()["artifacts"]
        dxf = s3.get_object(Bucket=os.environ["S3_BUCKET"], Key=art["dxf"]["s3_key"])
        pdf = s3.get_object(Bucket=os.environ["S3_BUCKET"], Key=art["pdf"]["s3_key"])
        from pypdf import PdfReader

        with NamedTemporaryFile(suffix=".pdf") as f:
            f.write(pdf["Body"].read())
            f.flush()
            text = PdfReader(f.name).pages[0].extract_text() or ""
        return dxf["Body"].read().decode(), text

    @staticmethod
    def _extent_sum_mm(dxf_text: str) -> float:
        doc = ezdxf.read(io.StringIO(dxf_text))  # type: ignore[attr-defined]
        ext = bbox.extents(doc.modelspace().query('*[layer=="LASER_CUT"]'))
        return float(ext.size.x) + float(ext.size.y)

    @pytest.mark.parametrize(("slug", "params"), TEMPLATES)
    def test_розгортка_алюмінію_менша_за_сталеву(
        self,
        client: TestClient,
        aws_with_bucket: None,
        slug: str,
        params: dict[str, object],
    ) -> None:
        alu, _ = self._export(client, slug, params, "aluminum_5754")
        steel, _ = self._export(client, slug, params, "cold_rolled_steel")
        assert self._extent_sum_mm(alu) < self._extent_sum_mm(steel) - 1e-3

    @pytest.mark.parametrize("slug", BEND_TABLE_TEMPLATES)
    def test_pdf_колонка_k_за_матеріалом(
        self, client: TestClient, aws_with_bucket: None, slug: str
    ) -> None:
        params = dict(self.TEMPLATES)[slug]
        _, alu_text = self._export(client, slug, params, "aluminum_5754")
        _, steel_text = self._export(client, slug, params, "cold_rolled_steel")
        assert "0.33" in alu_text
        assert "0.40" not in alu_text
        assert "0.40" in steel_text

    def test_помилка_k_фактора_дає_422_а_не_500(
        self, client: TestClient, aws_with_bucket: None, monkeypatch: pytest.MonkeyPatch
    ) -> None:
        """Рецензія Flash до PR #260: матеріал є в групі матриці, але немає в
        `k_factor.default_by_material` (розбіжність YAML) — `compute_k_factor`
        кидає ValueError. Відповідь — 422 з причиною, не 500."""
        import flatcraft_cad.server as server

        def broken(*_: object) -> float:
            raise ValueError("compute_k_factor: no base K-factor")

        monkeypatch.setattr(server, "compute_k_factor", broken)
        res = client.post(
            "/export",
            json={
                "template_slug": "l_bracket",
                "parameters": VALID_PARAMS,
                "thickness_mm": 2,
                "material_code": "cold_rolled_steel",
                "density_kg_m3": 7850,
            },
        )
        assert res.status_code == 422, res.text
        assert "K-factor" in res.text


class TestMassFromDensityAllTemplates:
    """Issue #261 / PR #335: маса в PDF — з густини матеріалу, яку Fastify бере з
    бази й передає воркеру (`density_kg_m3`), а не з 7850 для будь-якого.

    Рецензія #335 (Flash, Argon): мутація «не прокидати `density_kg_m3` у
    `export_*_pdf`» у server.py проходила в усіх шести шаблонах — дефолт 7850
    у pdf.py ховав її, а тести маси були лише на рівні `compute_bom`. Тут — через
    `/export` і текст самого PDF: та сама деталь із густиною 2660 мусить мати
    масу в 2660/7850 разів меншу (з точністю округлення PDF до 0.01 кг).
    """

    TEMPLATES = [
        ("l_bracket", VALID_PARAMS),
        ("z_bracket", Z_VALID_PARAMS),
        ("corner_angle", CORNER_VALID_PARAMS),
        ("wall_shelf", WALL_SHELF_VALID_PARAMS),
        ("perforated_panel", PERFORATED_PANEL_VALID_PARAMS),
        ("enclosed_shelf", ENCLOSED_SHELF_VALID_PARAMS),
    ]

    def _pdf_mass_kg(
        self, client: TestClient, slug: str, params: dict[str, object], density: float
    ) -> float:
        res = client.post(
            "/export",
            json={
                "template_slug": slug,
                "parameters": params,
                "thickness_mm": 2,
                "material_code": "aluminum_5754",
                "density_kg_m3": density,
            },
        )
        assert res.status_code == 200, res.text
        s3 = boto3.client("s3", region_name="us-east-1")
        art = res.json()["artifacts"]
        pdf = s3.get_object(Bucket=os.environ["S3_BUCKET"], Key=art["pdf"]["s3_key"])

        from pypdf import PdfReader

        with NamedTemporaryFile(suffix=".pdf") as f:
            f.write(pdf["Body"].read())
            f.flush()
            text = " ".join((PdfReader(f.name).pages[0].extract_text() or "").split())
        found = re.findall(r"Маса: ([0-9]+(?:\.[0-9]+)?) кг", text)
        assert len(found) == 1, text
        return float(found[0])

    @pytest.mark.parametrize(("slug", "params"), TEMPLATES)
    def test_маса_в_pdf_пропорційна_густині(
        self,
        client: TestClient,
        aws_with_bucket: None,
        slug: str,
        params: dict[str, object],
    ) -> None:
        steel = self._pdf_mass_kg(client, slug, params, 7850)
        alu = self._pdf_mass_kg(client, slug, params, 2660)
        assert steel > 0.05, steel  # інакше округлення до 0.01 кг з'їло б різницю
        assert alu != steel
        assert alu == pytest.approx(steel * 2660 / 7850, abs=0.011)


class TestMaterialLabelByMaterialAllTemplates:
    """Issue #261 ч.1: PDF писав «Матеріал: ... холоднокатана сталь» для
    будь-якого material_code — `_generate_<шаблон>` у server.py не передавав
    `material_label` у `export_*_pdf` (дефолт `cold_rolled_steel` у pdf.py).

    Мутант «material_label="cold_rolled_steel"» замість `req.material_code`
    у server.py мусить зробити цей тест червоним для кожного шаблону.
    """

    TEMPLATES = [
        ("l_bracket", VALID_PARAMS),
        ("z_bracket", Z_VALID_PARAMS),
        ("corner_angle", CORNER_VALID_PARAMS),
        ("wall_shelf", WALL_SHELF_VALID_PARAMS),
        ("perforated_panel", PERFORATED_PANEL_VALID_PARAMS),
        ("enclosed_shelf", ENCLOSED_SHELF_VALID_PARAMS),
    ]

    def _pdf_text(
        self, client: TestClient, slug: str, params: dict[str, object], material: str
    ) -> str:
        res = client.post(
            "/export",
            json={
                "template_slug": slug,
                "parameters": params,
                "thickness_mm": 2,
                "material_code": material,
                "density_kg_m3": 7850,
            },
        )
        assert res.status_code == 200, res.text
        s3 = boto3.client("s3", region_name="us-east-1")
        art = res.json()["artifacts"]
        pdf = s3.get_object(Bucket=os.environ["S3_BUCKET"], Key=art["pdf"]["s3_key"])

        from pypdf import PdfReader

        with NamedTemporaryFile(suffix=".pdf") as f:
            f.write(pdf["Body"].read())
            f.flush()
            return PdfReader(f.name).pages[0].extract_text() or ""

    @pytest.mark.parametrize(("slug", "params"), TEMPLATES)
    def test_pdf_матеріал_алюміній_не_холоднокатана(
        self,
        client: TestClient,
        aws_with_bucket: None,
        slug: str,
        params: dict[str, object],
    ) -> None:
        from flatcraft_cad.materials.industry_names import format_material_label

        text = " ".join(self._pdf_text(client, slug, params, "aluminum_5754").split())
        want = " ".join(f"Матеріал: {format_material_label('aluminum_5754')}".split())
        assert want in text, text
        assert "холоднокатана" not in text

    @pytest.mark.parametrize(("slug", "params"), TEMPLATES)
    def test_pdf_матеріал_нержавійка_не_холоднокатана(
        self,
        client: TestClient,
        aws_with_bucket: None,
        slug: str,
        params: dict[str, object],
    ) -> None:
        from flatcraft_cad.materials.industry_names import format_material_label

        text = " ".join(self._pdf_text(client, slug, params, "stainless_304").split())
        want = " ".join(f"Матеріал: {format_material_label('stainless_304')}".split())
        assert want in text, text
        assert "холоднокатана" not in text

    @pytest.mark.parametrize(("slug", "params"), TEMPLATES)
    def test_pdf_матеріал_холоднокатана_сталь_незмінно(
        self,
        client: TestClient,
        aws_with_bucket: None,
        slug: str,
        params: dict[str, object],
    ) -> None:
        from flatcraft_cad.materials.industry_names import format_material_label

        text = " ".join(self._pdf_text(client, slug, params, "cold_rolled_steel").split())
        want = " ".join(f"Матеріал: {format_material_label('cold_rolled_steel')}".split())
        assert want in text, text

    # Рецензії Flash і Argon до PR #267: (1) тести вище бачать лише 3 матеріали з 7 —
    # мутант «хардкод для решти матеріалів» виживав; (2) очікування будувалось тією
    # самою format_material_label, що й код, — мутант у ній теж виживав. Тут —
    # усі 7 матеріалів матриці верстата × 6 шаблонів (контрприклади
    # Sonnet 5.5) і назви дослівно (не через format_material_label).
    @pytest.mark.parametrize(
        ("material", "label"),
        [
            ("cold_rolled_steel", "DC01 (ДСТУ EN 10130) — холоднокатана сталь"),
            ("hot_rolled_steel", "S235JR (ДСТУ EN 10025-2) — гарячекатана сталь"),
            ("galvanized_steel", "DX51D+Z (ДСТУ EN 10346) — оцинкована сталь"),
            ("stainless_304", "AISI 304 (ДСТУ EN 10088-2) — нержавіюча сталь"),
            ("stainless_430", "AISI 430 (ДСТУ EN 10088-2) — нержавіюча сталь"),
            ("aluminum_5754", "5754-H22 (EN 573-3) — алюмінієвий сплав"),
            ("aluminum_amg3", "АМг3 (ДСТУ 4400-86) — алюмінієвий сплав"),
        ],
    )
    @pytest.mark.parametrize(("slug", "params"), TEMPLATES)
    def test_pdf_назва_кожного_матеріалу_дослівно(
        self,
        client: TestClient,
        aws_with_bucket: None,
        slug: str,
        params: dict[str, object],
        material: str,
        label: str,
    ) -> None:
        text = " ".join(self._pdf_text(client, slug, params, material).split())
        assert f"Матеріал: {label}" in text, text
        assert text.count("Матеріал:") == 1
