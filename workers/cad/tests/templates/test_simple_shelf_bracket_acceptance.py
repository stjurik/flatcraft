"""Приймання «Полицетримача простого» (креслення). Пише Архітектор до коду; виконавець не змінює.

Числа рахуються тут незалежно від воркера, із замкнених формул специфікації §4 і §8.
"""

from __future__ import annotations

import io
import math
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
from pypdf import PdfReader

from flatcraft_cad.server import app
from flatcraft_cad.templates.simple_shelf_bracket import (
    SimpleShelfBracketBuildParameters,
    build_simple_shelf_bracket,
)

SLUG = "simple_shelf_bracket"
# Матеріал → (базове K, коефіцієнт «отвір — гиб» a) з bend-machine-esi.yaml.
MATERIALS = {
    "cold_rolled_steel": (0.40, 2.0),
    "hot_rolled_steel": (0.42, 2.5),
    "stainless_304": (0.45, 2.5),
    "stainless_430": (0.44, 2.5),
}
RADIUS = {1.0: 1.0, 1.5: 1.0, 2.0: 1.0, 2.5: 2.5, 3.0: 2.5}
Point = tuple[float, float]


def expected(leg: float, t: float, material: str) -> dict[str, Any]:
    k_base, a = MATERIALS[material]
    r = RADIUS[t]
    ba = math.pi / 2 * (r + k_base * (0.85 if r / t < 1 else 1.0) * t)
    strap = math.ceil(leg * 44 / 500) * 5
    flange = 30.0 if leg > 200 else 25.0 if t >= 2.5 else 20.0
    d = 4.5 if leg > 200 else 3.5
    edge = strap * math.sqrt(2)
    s = t + r  # від кута до початку плоскої частини
    flat = flange - s
    free = s - ba - flat  # координата вільного краю полички
    # Від початку гибу до центра отвору: посередині полички, але не ближче за a·t + R.
    c = max(flat / 2, a * t + r + d / 2)
    wall: list[Point] = [(free, -leg), (free, edge - leg), (s, edge - leg)]
    board: list[Point] = [(leg - edge, -s), (leg - edge, -free), (leg, -free), (leg, -s)]
    outline = [*wall, *board, (s, -leg)]
    hole = s - ba - c
    return {
        "outline": outline,
        "bends": [
            ((s - ba / 2, -leg), (s - ba / 2, edge - leg)),
            ((leg - edge, ba / 2 - s), (leg, ba / 2 - s)),
        ],
        "holes": [(hole, edge * i / 3 - leg) for i in (1, 2)]
        + [(leg - edge * i / 3, -hole) for i in (1, 2)],
        "d": d,
        "flat_edge": flat - c - d / 2,
        "flange": flange,
        "edge": edge,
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
    client: TestClient, leg: Any = 200, t: Any = 2, material: str = "cold_rolled_steel"
) -> Any:
    return client.post(
        "/export",
        json={
            "template_slug": SLUG,
            "parameters": {"leg_mm": leg},
            "thickness_mm": t,
            "material_code": material,
            "density_kg_m3": 7850,
        },
    )


def artifact(res: Any, kind: str) -> bytes:
    assert res.status_code == 200, res.text
    key = res.json()["artifacts"][kind]["s3_key"]
    s3 = boto3.client("s3", region_name="us-east-1")
    data: bytes = s3.get_object(Bucket=os.environ["S3_BUCKET"], Key=key)["Body"].read()
    return data


def close(actual: list[Point], want: list[Point], origin: Point) -> None:
    """Ті самі точки без огляду на порядок; креслення можна зсунути, але не повернути."""
    got = sorted((round(x - origin[0], 3), round(y - origin[1], 3)) for x, y in actual)
    exp = sorted((round(x, 3), round(y, 3)) for x, y in want)
    assert len(got) == len(exp), (got, exp)
    for g, e in zip(got, exp, strict=True):
        assert g == pytest.approx(e, abs=0.01), (got, exp)


CASES = [
    (leg, t, material)
    for leg in (100, 105, 200, 205, 300)
    for t in RADIUS
    for material in MATERIALS
]


@pytest.mark.parametrize(("leg", "t", "material"), CASES)
def test_dxf_збігається_з_формулами(client: TestClient, leg: int, t: float, material: str) -> None:
    want = expected(leg, t, material)
    raw = artifact(post(client, leg, t, material), "dxf")
    msp = ezdxf.read(io.StringIO(raw.decode())).modelspace()  # type: ignore[attr-defined]

    assert {(e.dxftype(), e.dxf.layer, e.dxf.color) for e in msp} == {
        ("LWPOLYLINE", "LASER_CUT", 256),
        ("LINE", "BEND_LINES", 256),
        ("CIRCLE", "LASER_CUT", 5),
    }
    (outline,) = msp.query("LWPOLYLINE")
    assert isinstance(outline, LWPolyline)
    assert outline.closed
    points = [(float(p[0]), float(p[1])) for p in outline.get_points("xy")]
    wanted = want["outline"]
    origin = (
        min(p[0] for p in points) - min(p[0] for p in wanted),
        min(p[1] for p in points) - min(p[1] for p in wanted),
    )
    close(points, wanted, origin)
    # Порядок вершин теж важить: ті самі точки можна з'єднати навхрест.
    area = abs(
        sum(a[0] * b[1] - b[0] * a[1] for a, b in zip(points, points[1:] + points[:1], strict=True))
    )
    exp = abs(
        sum(a[0] * b[1] - b[0] * a[1] for a, b in zip(wanted, wanted[1:] + wanted[:1], strict=True))
    )
    assert area == pytest.approx(exp, rel=1e-5)

    lines = list(msp.query("LINE"))
    assert len(lines) == 2
    ends = [(e.dxf.start, e.dxf.end) for e in lines]
    close(
        [(p.x, p.y) for pair in ends for p in pair], [p for b in want["bends"] for p in b], origin
    )

    circles = list(msp.query("CIRCLE"))
    close([(c.dxf.center.x, c.dxf.center.y) for c in circles], want["holes"], origin)
    assert {c.dxf.radius for c in circles} == {want["d"] / 2}


def test_технологія_дозволяє_кожну_комбінацію_матеріалу_й_товщини() -> None:
    for leg in range(100, 301, 5):
        for t in RADIUS:
            for material in MATERIALS:
                want = expected(leg, t, material)
                assert want["flat_edge"] >= 2 * t - 1e-9, (leg, t, material)
                assert want["edge"] < leg


def test_dxf_однаковий_двічі(client: TestClient) -> None:
    assert artifact(post(client), "dxf") == artifact(post(client), "dxf")


def test_pdf_контрольного_прикладу(client: TestClient) -> None:
    pdf = PdfReader(io.BytesIO(artifact(post(client), "pdf")))
    text = " ".join(pdf.pages[0].extract_text().split())
    for part in ("Полицетримач простий", "200 × 200 × 20 мм", "Маса: 0.34 кг", "Комплект: 2"):
        assert part in text, text
    assert len(re.findall(r"\bDOWN\b", text)) >= 2, text


def test_модель_контрольного_прикладу() -> None:
    params = SimpleShelfBracketBuildParameters.model_validate({"leg_mm": 200, "thickness_mm": 2})
    solid = build_simple_shelf_bracket(params).val()
    assert isinstance(solid, cq.Shape)
    assert solid.isValid()
    assert len(solid.Solids()) == 1
    box = solid.BoundingBox()
    assert sorted((box.xlen, box.ylen, box.zlen)) == pytest.approx([20, 200, 200], abs=1e-6)
    edge = 90 * math.sqrt(2)
    body = ((200 - 3) ** 2 - (200 - edge - 3) ** 2) / 2 + 2 * edge * 3
    assert solid.Volume() == pytest.approx(2 * (body + 2 * edge * 18), rel=0.01)


@pytest.mark.parametrize(
    ("leg", "t", "material", "field"),
    [
        (99, 2, "cold_rolled_steel", "leg_mm"),
        (301, 2, "cold_rolled_steel", "leg_mm"),
        (202, 2, "cold_rolled_steel", "leg_mm"),
        ("NaN", 2, "cold_rolled_steel", "leg_mm"),
        (True, 2, "cold_rolled_steel", "leg_mm"),
        (200, 1.8, "cold_rolled_steel", "thickness_mm"),
        (200, 4, "cold_rolled_steel", "thickness_mm"),
        (200, 2, "aluminum_5754", "material_code"),
        (200, 2, "galvanized_steel", "material_code"),
    ],
)
def test_поза_специфікацією_422(
    client: TestClient, leg: Any, t: Any, material: str, field: str
) -> None:
    res = post(client, leg, t, material)
    assert res.status_code == 422, res.text
    assert field in res.text
