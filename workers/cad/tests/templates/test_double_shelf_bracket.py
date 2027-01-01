"""Власні тести «Подвійного полицетримача» — на додачу до приймального.

Приймальний тест (`test_double_shelf_bracket_acceptance.py`) пише Архітектор, його
не змінюють. Тут — те, чого він сам за своєю постановкою не доводить: підключення
гейтів обох кутів і габариту, накладання підписів у PDF, форма моделі.
"""

from __future__ import annotations

import copy
import io
import os
from collections.abc import Iterator
from itertools import combinations
from typing import Any

import boto3
import cadquery as cq
import pytest
from fastapi.testclient import TestClient
from moto import mock_aws
from pypdf import PdfReader

from flatcraft_cad.export.pdf import double_shelf_bracket_strip_layout
from flatcraft_cad.k_factor import compute_k_factor
from flatcraft_cad.server import app
from flatcraft_cad.templates.double_shelf_bracket import (
    DOUBLE_SHELF_BRACKET_MATERIALS,
    DOUBLE_SHELF_BRACKET_THICKNESSES_MM,
    DoubleShelfBracketBuildParameters,
    build_double_shelf_bracket,
    double_shelf_bracket_min_spacing_mm,
)
from flatcraft_cad.unfold import unfold_double_shelf_bracket
from flatcraft_cad.validate.bend import load_spec
from flatcraft_cad.validate.double_shelf_bracket import validate_double_shelf_bracket
from flatcraft_cad.validate.sheet import _double_shelf_bracket_length_mm

ALLOWED_SIZES = [
    (b, h, depth)
    for b in range(20, 36, 5)
    for depth in range(150, 351, 25)
    for h in range(200, 401, 20)
    if h >= double_shelf_bracket_min_spacing_mm(b, depth)
]


def _model(b: float, h: float, depth: float, t: float) -> DoubleShelfBracketBuildParameters:
    return DoubleShelfBracketBuildParameters.model_validate(
        {"strap_width_mm": b, "shelf_spacing_mm": h, "shelf_depth_mm": depth, "thickness_mm": t}
    )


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


def _post(client: TestClient, t: float = 2, **parameters: Any) -> Any:
    sizes = {"strap_width_mm": 25, "shelf_spacing_mm": 300, "shelf_depth_mm": 200}
    return client.post(
        "/export",
        json={
            "template_slug": "double_shelf_bracket",
            "parameters": {**sizes, **parameters},
            "thickness_mm": t,
            "material_code": "cold_rolled_steel",
            "density_kg_m3": 7850,
        },
    )


class TestGatesSeeThePart:
    """Матриця верстата підмінена — відмовити має сервер, а не лише окрема функція."""

    @pytest.mark.parametrize("missing", [60, 90])
    def test_без_кута_в_матриці_відмова_за_кутом(
        self, client: TestClient, monkeypatch: pytest.MonkeyPatch, missing: int
    ) -> None:
        angles = [a for a in load_spec()["global"]["allowed_angles_deg"] if a != missing]
        monkeypatch.setitem(load_spec()["global"], "allowed_angles_deg", angles)
        res = _post(client)
        assert res.status_code == 422, res.text
        (error,) = res.json()["detail"]
        assert error["code"] == "ANGLE_NOT_ALLOWED"
        assert f"{missing}°" in error["detail"]

    @pytest.mark.parametrize(("limit", "status"), [(1000, 422), (1150, 422), (1151, 200)])
    def test_довша_за_верстат_заготовка_відмова_за_габаритом(
        self, client: TestClient, monkeypatch: pytest.MonkeyPatch, limit: int, status: int
    ) -> None:
        row = next(r for r in load_spec()["capability_matrix"] if r["thickness_mm"] == 2)
        monkeypatch.setitem(row, "max_bend_length_mm", limit)
        res = _post(client)  # заготовка 1150.15 мм
        assert res.status_code == status, res.text
        if status == 422:
            (error,) = res.json()["detail"]
            assert error["code"] == "SHEET_EXCEEDS_MAX_LENGTH"
            assert "1150.15 мм" in error["detail"]

    def test_матриця_без_матеріалу_відмова_спільного_гейта(
        self, client: TestClient, monkeypatch: pytest.MonkeyPatch
    ) -> None:
        group = load_spec()["material_groups"]["carbon_and_stainless_and_alu_and_galv"]
        monkeypatch.setitem(group, "members", ["stainless_304"])
        res = _post(client)
        assert res.status_code == 422, res.text
        assert [e["field"] for e in res.json()["detail"]] == ["material_code"]

    @pytest.mark.parametrize(
        ("field", "value"),
        [
            ("shelf_depth_mm", 5000),
            ("strap_width_mm", 5000),
            ("shelf_spacing_mm", 9000),
            ("strap_width_mm", 22),  # поза кроком: 220 мм замало і для 22, і для 25
            ("shelf_depth_mm", 210),
        ],
    )
    def test_відмова_називає_саме_зіпсоване_поле(
        self, client: TestClient, field: str, value: int
    ) -> None:
        """Ні порада про відстань, ні габарит листа не заступають справжньої причини."""
        res = _post(client, **{"shelf_spacing_mm": 220, field: value})
        assert res.status_code == 422, res.text
        for name in ("strap_width_mm", "shelf_spacing_mm", "shelf_depth_mm"):
            assert (name in res.text) == (name == field), res.text

    def test_габарит_бере_радіус_із_переданої_матриці(self) -> None:
        spec = copy.deepcopy(load_spec())
        row = next(r for r in spec["capability_matrix"] if r["thickness_mm"] == 2)
        row["allowed_inner_radius_mm"] = [2.5]
        sizes = _model(25, 300, 200, 2).model_dump()
        args = (sizes, 2.0, "cold_rolled_steel")
        changed = _double_shelf_bracket_length_mm(*args, spec)
        assert changed is not None
        assert changed != _double_shelf_bracket_length_mm(*args, load_spec())

    @pytest.mark.parametrize("value", [True, 10**400, "NaN", None])
    def test_гейт_сам_витримує_зіпсовану_відстань(self, value: Any) -> None:
        sizes = {"strap_width_mm": 25, "shelf_spacing_mm": value, "shelf_depth_mm": 200}
        args = ("double_shelf_bracket", sizes, 2.0, "cold_rolled_steel")
        assert validate_double_shelf_bracket(*args) == []


@pytest.mark.parametrize("t", DOUBLE_SHELF_BRACKET_THICKNESSES_MM)
@pytest.mark.parametrize("material", DOUBLE_SHELF_BRACKET_MATERIALS)
def test_довжина_в_гейті_дорівнює_розгортці(t: float, material: str) -> None:
    for b, h, depth in ALLOWED_SIZES:
        params = _model(b, h, depth, t)
        k = compute_k_factor(material, t, params.bend_radius_mm)
        gate = _double_shelf_bracket_length_mm(params.model_dump(), t, material, load_spec())
        assert gate == pytest.approx(unfold_double_shelf_bracket(params, k).length_mm)


@pytest.mark.parametrize("t", DOUBLE_SHELF_BRACKET_THICKNESSES_MM)
@pytest.mark.parametrize(("b", "h", "depth"), [(25, 300, 200), (35, 380, 350), (20, 200, 150)])
def test_полиці_носики_й_стіна_на_своїх_місцях(b: int, h: int, depth: int, t: float) -> None:
    """Габарит не бачить полиці, зсунутої всередині деталі, а грані бачать."""
    params = _model(b, h, depth, t)
    faces = cq.Workplane(obj=build_double_shelf_bracket(params).val()).faces("#Z")
    top = params.finished_height_mm
    flat = []
    for face in faces.vals():
        assert isinstance(face, cq.Face)
        if face.geomType() == "PLANE":
            n, center = face.normalAt(), face.Center()
            flat.append(((round(n.x, 6), round(n.y, 6)), center.x, center.y, face.Area() / b))

    def at(normal: tuple[float, float]) -> list[tuple[float, float, float]]:
        return [f[1:] for f in flat if f[0] == normal]

    q = t + params.bend_radius_mm
    # Верх полиць: на 2b нижче від верхнього кінця і ще на H нижче.
    shelves = sorted((y, length) for _, y, length in at((0, 1)) if length > depth / 2)
    assert [y for y, _ in shelves] == pytest.approx([top - 2 * b - h, top - 2 * b])
    assert [length for _, length in shelves] == pytest.approx([depth - 2 * q] * 2)
    # Носики спереду — на глибині полиці; усі три ділянки на стіні — рівно на ній.
    assert [x for x, _, _ in at((1, 0)) if x > depth / 2] == pytest.approx([depth] * 2)
    assert [x for x, _, _ in at((-1, 0)) if x < depth / 2] == pytest.approx([0] * 3, abs=1e-6)


def _overlap(a: tuple[float, ...], b: tuple[float, ...]) -> bool:
    return a[0] < b[2] and b[0] < a[2] and a[1] < b[3] and b[1] < a[3]


@pytest.mark.parametrize("t", DOUBLE_SHELF_BRACKET_THICKNESSES_MM)
def test_підписи_в_pdf_не_накладаються_за_жодних_розмірів(t: float) -> None:
    """Підписи гибів, підписи отворів, виноски й сама смуга — по всіх 242 поєднаннях."""
    assert len(ALLOWED_SIZES) == 242
    for b, h, depth in ALLOWED_SIZES:
        params = _model(b, h, depth, t)
        k = compute_k_factor("cold_rolled_steel", t, params.bend_radius_mm)
        unfolded = unfold_double_shelf_bracket(params, k)
        layout = double_shelf_bracket_strip_layout(params, unfolded)
        texts = [(x.text, x.rect) for x in layout.holes]
        texts += [(x.text, x.rect) for bend in layout.bends for x in bend.lines]
        leaders = [
            (f"виноска {i}", (x.x_mm - 0.1, min(x.leader_y_mm), x.x_mm + 0.1, max(x.leader_y_mm)))
            for i, x in enumerate(layout.bends, start=1)
        ]
        strip = (
            layout.x0_mm,
            layout.y0_mm,
            layout.x0_mm + unfolded.length_mm * layout.scale,
            layout.y0_mm + b * layout.scale,
        )
        for (name_a, rect_a), (name_b, rect_b) in combinations(
            [*texts, *leaders, ("смуга", strip)], 2
        ):
            if {name_a[:3], name_b[:3]} == {"вин", "сму"}:
                continue  # виноска починається від краю смуги
            assert not _overlap(rect_a, rect_b), (b, h, depth, t, name_a, name_b)
        for name, (x0, y0, x1, y1) in texts:
            assert x0 >= 5, name
            assert x1 <= 292, name
            assert y0 >= 130, name  # нижче починаються таблиці
            assert y1 <= 176, name  # вище — рядки шапки


def test_pdf_показує_місця_гибів_і_обидва_ba(client: TestClient) -> None:
    res = _post(client)
    key = res.json()["artifacts"]["pdf"]["s3_key"]
    s3 = boto3.client("s3", region_name="us-east-1")
    raw = s3.get_object(Bucket=os.environ["S3_BUCKET"], Key=key)["Body"].read()
    pdf = PdfReader(io.BytesIO(raw))
    assert len(pdf.pages) == 1
    text = " ".join(pdf.pages[0].extract_text().split())
    positions = ("50.32", "246.96", "264.43", "492.51", "658.81", "855.45", "872.92", "1101.00")
    # BA = π/2·(1 + 0.34·2) і π/3·(1 + 0.34·2).
    for part in ("1150.15 × 25", "2.64", "1.76", *(f"{p} мм" for p in positions)):
        assert part in text, text
