"""Приймання «Подвійного полицетримача» (креслення). Пише Архітектор до коду; виконавець не змінює.

Числа рахуються тут незалежно від воркера, із замкнених формул специфікації.
Заготовка лежить уздовж X: x = 0 — верхній кінець смуги, y = 0…b — ширина смуги.
"""

from __future__ import annotations

import io
import math
import os
import re
from collections.abc import Iterator
from itertools import pairwise
from typing import Any

import boto3
import cadquery as cq
import ezdxf
import pytest
from ezdxf.entities.lwpolyline import LWPolyline
from fastapi.testclient import TestClient
from flatcraft_cad.templates.double_shelf_bracket import (
    DoubleShelfBracketBuildParameters,
    build_double_shelf_bracket,
)
from moto import mock_aws
from pydantic import ValidationError
from pypdf import PdfReader

from flatcraft_cad.server import app

SLUG = "double_shelf_bracket"
# Матеріал → (базове K, коефіцієнт «отвір — гиб» a) з bend-machine-esi.yaml.
MATERIALS = {
    "cold_rolled_steel": (0.40, 2.0),
    "hot_rolled_steel": (0.42, 2.5),
    "stainless_304": (0.45, 2.5),
    "stainless_430": (0.44, 2.5),
}
RADIUS = {2.0: 1.0, 2.5: 2.5, 3.0: 2.5}
WIDTHS = (20, 25, 30, 35)
SPACINGS = tuple(range(200, 401, 20))
DEPTHS = tuple(range(150, 351, 25))
NOSE = 20.0
CORNER = 2.0
TAN30 = math.tan(math.radians(30))
ANGLES = (90, 90, 60, 60, 90, 90, 60, 60)
DIRECTIONS = ("up", "down", "down", "up", "up", "down", "down", "up")


def min_spacing(b: float, depth: float) -> int:
    """Найменша відстань між полицями з кроком 20, за якої вміщуються обидва отвори."""
    return math.ceil((NOSE + depth * TAN30 + 4 * b) / 20) * 20


def expected(b: float, h: float, depth: float, t: float, material: str) -> dict[str, Any]:
    k_base, a = MATERIALS[material]
    r = RADIUS[t]
    k = k_base * (0.85 if r / t < 1 else 1.0)
    s90 = t + r  # від зовнішнього кута до початку гибу 90°
    s60 = (t + r) * TAN30  # те саме для 60°
    ba90 = math.pi / 2 * (r + k * t)
    ba60 = math.pi / 3 * (r + k * t)
    drop = NOSE + (depth - 2 * t) * TAN30  # верх полиці → зовнішній кут підкосу на стіні
    flats = [
        2 * b - r,
        depth - 2 * s90,
        NOSE - s90 - s60,
        (2 * depth - t) * TAN30 - 2 * s60,
        h - drop - r - s60,
        depth - 2 * s90,
        NOSE - s90 - s60,
        (2 * depth - t) * TAN30 - 2 * s60,
        2 * b - s60,
    ]
    allowances = [ba90 if angle == 90 else ba60 for angle in ANGLES]
    start = [0.0]
    for flat, ba in zip(flats, allowances, strict=False):
        start.append(start[-1] + flat + ba)
    total = start[8] + flats[8]
    wall = [b, start[4] + 1.5 * b - s60, start[4] + flats[4] - 1.5 * b + r, total - b]
    shelf = [start[i] + depth * part - s90 for i in (1, 5) for part in (0.25, 0.75)]
    return {
        "total": total,
        "flats": flats,
        "bends": [start[i] + flats[i] + allowances[i] / 2 for i in range(8)],
        "zones": [
            (start[i] + flats[i], start[i] + flats[i] + allowances[i], s90) for i in range(8)
        ],
        "holes": sorted([(x, 5.5) for x in wall] + [(x, 3.5) for x in shelf]),
        "rule": a * t + r,
        "height": h + drop + 4 * b,
    }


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


def post(
    client: TestClient,
    b: Any = 25,
    h: Any = 300,
    depth: Any = 200,
    t: Any = 2,
    material: str = "cold_rolled_steel",
    density: float = 7850,
    extra: dict[str, Any] | None = None,
) -> Any:
    return client.post(
        "/export",
        json={
            "template_slug": SLUG,
            "parameters": {
                "strap_width_mm": b,
                "shelf_spacing_mm": h,
                "shelf_depth_mm": depth,
                **(extra or {}),
            },
            "thickness_mm": t,
            "material_code": material,
            "density_kg_m3": density,
        },
    )


def artifact(res: Any, kind: str) -> bytes:
    assert res.status_code == 200, res.text
    key = res.json()["artifacts"][kind]["s3_key"]
    s3 = boto3.client("s3", region_name="us-east-1")
    data: bytes = s3.get_object(Bucket=os.environ["S3_BUCKET"], Key=key)["Body"].read()
    return data


CASES = [
    (b, h, depth, t, material)
    for (b, h, depth) in (
        (25, 300, 200),
        (20, 200, 150),
        (20, 260, 250),
        (35, 380, 350),
        (35, 400, 150),
        (30, 400, 325),
    )
    for t in RADIUS
    for material in MATERIALS
]


@pytest.mark.parametrize(("b", "h", "depth", "t", "material"), CASES)
def test_dxf_збігається_з_формулами(
    client: TestClient, b: int, h: int, depth: int, t: float, material: str
) -> None:
    want = expected(b, h, depth, t, material)
    raw = artifact(post(client, b, h, depth, t, material), "dxf")
    msp = ezdxf.read(io.StringIO(raw.decode())).modelspace()  # type: ignore[attr-defined]

    assert {(e.dxftype(), e.dxf.layer, e.dxf.color) for e in msp} == {
        ("LWPOLYLINE", "LASER_CUT", 256),
        ("LINE", "BEND_LINES", 256),
        ("CIRCLE", "LASER_CUT", 5),
    }
    (outline,) = msp.query("LWPOLYLINE")
    assert isinstance(outline, LWPolyline)
    assert outline.closed
    points = [(float(p[0]), float(p[1]), float(p[2])) for p in outline.get_points("xyb")]
    x0, y0 = min(p[0] for p in points), min(p[1] for p in points)

    # Прямокутник L × b з чотирма дугами R2: вісім вершин, обхід без самоперетину.
    total = want["total"]
    corners = {
        (round(x + dx, 2), round(y + dy, 2))
        for x, sx in ((0.0, 1), (total, -1))
        for y, sy in ((0.0, 1), (float(b), -1))
        for dx, dy in ((sx * CORNER, 0.0), (0.0, sy * CORNER))
    }
    got = [(p[0] - x0, p[1] - y0) for p in points]
    assert len(got) == 8
    for corner in corners:
        assert min(math.dist(corner, p) for p in got) < 0.02, (corner, got)
    closed = [*points, points[0]]
    area = sum(p[0] * q[1] - q[0] * p[1] for p, q in pairwise(closed)) / 2
    bulges = [p[2] for p in points if abs(p[2]) > 1e-9]
    assert len(bulges) == 4
    for bulge in bulges:  # чверть кола, опукла назовні
        assert bulge * math.copysign(1, area) == pytest.approx(math.tan(math.pi / 8), abs=1e-6)
    for p, q in pairwise(closed):
        assert (abs(p[2]) > 1e-9) == (math.dist(p[:2], q[:2]) < CORNER * 1.5)
    assert abs(area) == pytest.approx(total * b - 4 * CORNER**2 / 2, rel=1e-5)

    lines = [(e.dxf.start, e.dxf.end) for e in msp.query("LINE")]
    assert all(p.x == pytest.approx(q.x, abs=1e-6) for p, q in lines)
    assert sorted(p.x - x0 for p, _ in lines) == pytest.approx(want["bends"], abs=0.01)
    for p, q in lines:
        assert sorted((p.y - y0, q.y - y0)) == pytest.approx([0, b], abs=0.01)

    circles = sorted(
        (c.dxf.center.x - x0, c.dxf.center.y - y0, 2 * c.dxf.radius) for c in msp.query("CIRCLE")
    )
    assert [c[0] for c in circles] == pytest.approx([x for x, _ in want["holes"]], abs=0.01)
    assert [c[1] for c in circles] == pytest.approx([b / 2] * 8, abs=0.01)
    assert [c[2] for c in circles] == pytest.approx([d for _, d in want["holes"]])


def test_технологія_дозволяє_кожну_дозволену_комбінацію() -> None:
    """Полиця ≥ 7.5 мм, отвір не ближче до гибу за a·t + R, заготовка ≤ 3000 мм."""
    allowed = 0
    for b in WIDTHS:
        for depth in DEPTHS:
            for h in SPACINGS:
                if h < min_spacing(b, depth):
                    continue
                allowed += 1
                for t in RADIUS:
                    for material in MATERIALS:
                        want = expected(b, h, depth, t, material)
                        assert min(want["flats"]) >= 7.5
                        assert want["total"] <= 3000
                        for x, d in want["holes"]:
                            for begin, end, _ in want["zones"]:
                                gap = max(begin - x, x - end) - d / 2
                                assert gap >= want["rule"] - 1e-9, (b, h, depth, t, material, x)
    assert allowed == 242


@pytest.mark.parametrize(
    ("b", "depth"), [(b, depth) for b in WIDTHS for depth in DEPTHS if min_spacing(b, depth) > 200]
)
def test_затісна_відстань_422_з_найменшою_дозволеною(
    client: TestClient, b: int, depth: int
) -> None:
    need = min_spacing(b, depth)
    res = post(client, b, need - 20, depth)
    assert res.status_code == 422, res.text
    assert "shelf_spacing_mm" in res.text
    assert re.search(rf"(?<!\d){need} мм", res.json()["detail"][0]["detail"]), res.text
    size = {"strap_width_mm": b, "shelf_depth_mm": depth, "thickness_mm": 2}
    DoubleShelfBracketBuildParameters.model_validate({**size, "shelf_spacing_mm": need})
    # Відмовляє і сама модель, а не лише гейт: її викликають і напряму.
    with pytest.raises(ValidationError):
        DoubleShelfBracketBuildParameters.model_validate({**size, "shelf_spacing_mm": need - 20})


def test_гиби_зверху_вниз() -> None:
    params = DoubleShelfBracketBuildParameters.model_validate(
        {"strap_width_mm": 25, "shelf_spacing_mm": 300, "shelf_depth_mm": 200, "thickness_mm": 2}
    )
    assert [bend.angle_deg for bend in params.bends] == list(ANGLES)
    assert [bend.direction for bend in params.bends] == list(DIRECTIONS)


@pytest.mark.parametrize("kind", ["dxf", "pdf"])
def test_файл_однаковий_двічі(client: TestClient, kind: str) -> None:
    assert artifact(post(client), kind) == artifact(post(client), kind)


@pytest.mark.parametrize(
    "extra",
    [
        {"bend_angle_deg": "abc"},
        {"bend_angle_deg": 45},
        {"bend_radius_mm": "abc"},
        {"bend_radius_mm": 5},
        {"bends": [{"angle_deg": 45, "direction": "down"}] * 8},
        {"bends": "abc"},
    ],
)
def test_гиби_і_радіус_клієнт_не_задає(client: TestClient, extra: dict[str, Any]) -> None:
    """Зайве поле або відхилено, або не впливає на креслення; 500 не буває."""
    res = post(client, extra=extra)
    assert res.status_code in (200, 422), res.text
    if res.status_code == 200:
        for kind in ("dxf", "pdf"):
            assert artifact(res, kind) == artifact(post(client), kind)


@pytest.mark.parametrize("density", [7850, 8000])
def test_pdf_контрольного_прикладу(client: TestClient, density: float) -> None:
    pdf = PdfReader(io.BytesIO(artifact(post(client, density=density), "pdf")))
    text = " ".join(pdf.pages[0].extract_text().split())
    want = expected(25, 300, 200, 2.0, "cold_rolled_steel")
    mass = (want["total"] * 25 - (4 - math.pi) * CORNER**2) * 2 * density / 1e9
    for part in ("Подвійний полицетримач", "200 × 25 × 533.2 мм", f"Маса: {mass:.2f} кг"):
        assert part in text, text
    # Підпис кожного гибу на розгортці: номер, напрям, кут, радіус.
    for number, (angle, direction) in enumerate(zip(ANGLES, DIRECTIONS, strict=True), start=1):
        assert f"#{number} {direction.upper()} {angle}° R1" in text, text


@pytest.mark.parametrize(
    ("b", "h", "depth", "t"), [(25, 300, 200, 2), (20, 260, 250, 3), (35, 380, 350, 2.5)]
)
def test_модель(b: int, h: int, depth: int, t: float) -> None:
    params = DoubleShelfBracketBuildParameters.model_validate(
        {"strap_width_mm": b, "shelf_spacing_mm": h, "shelf_depth_mm": depth, "thickness_mm": t}
    )
    solid = build_double_shelf_bracket(params).val()
    assert isinstance(solid, cq.Shape)
    assert solid.isValid()
    assert len(solid.Solids()) == 1
    want = expected(b, h, depth, t, "cold_rolled_steel")
    box = solid.BoundingBox()
    size = sorted((box.xlen, box.ylen, box.zlen))
    assert size == pytest.approx(sorted((b, depth, want["height"])), abs=0.01)
    # Порожній простір під полицями лишається порожнім: об'єм — як у смуги.
    assert solid.Volume() == pytest.approx(want["total"] * b * t, rel=0.02)


@pytest.mark.parametrize(
    ("change", "field"),
    [
        ({"b": 15}, "strap_width_mm"),
        ({"b": 40}, "strap_width_mm"),
        ({"b": 22}, "strap_width_mm"),
        ({"b": True}, "strap_width_mm"),
        ({"b": "NaN"}, "strap_width_mm"),
        ({"b": "Infinity"}, "strap_width_mm"),
        ({"b": "abc"}, "strap_width_mm"),
        ({"h": 180}, "shelf_spacing_mm"),
        ({"h": 420}, "shelf_spacing_mm"),
        ({"h": 310}, "shelf_spacing_mm"),
        ({"h": "NaN"}, "shelf_spacing_mm"),
        ({"depth": 125}, "shelf_depth_mm"),
        ({"depth": 375}, "shelf_depth_mm"),
        ({"depth": 210}, "shelf_depth_mm"),
        ({"depth": "NaN"}, "shelf_depth_mm"),
        ({"depth": "Infinity"}, "shelf_depth_mm"),
        ({"t": 1.5}, "thickness_mm"),
        ({"t": 4}, "thickness_mm"),
        ({"material": "aluminum_5754"}, "material_code"),
        ({"material": "galvanized_steel"}, "material_code"),
    ],
)
def test_поза_специфікацією_422(client: TestClient, change: dict[str, Any], field: str) -> None:
    res = post(client, **change)
    assert res.status_code == 422, res.text
    assert field in res.text
