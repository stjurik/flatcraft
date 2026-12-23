"""Авторозкладка отворів меблевої ніжки (furniture_leg, частина 2, #208).

Числа — за формулами `docs/parts/furniture_leg.md` §4 і §5, контрольний приклад — §8.
"""

from itertools import product

import pytest

from flatcraft_cad.unfold import Hole2D, layout_furniture_leg_holes

# Авторадіус за товщиною — §2 специфікації.
RADIUS_BY_THICKNESS = {2.0: 1.0, 3.0: 2.5, 4.0: 2.5, 5.0: 4.0}


def _xs(holes: tuple[Hole2D, ...]) -> list[float]:
    return sorted({h.x_mm for h in holes})


def _ys(holes: tuple[Hole2D, ...]) -> list[float]:
    return sorted({h.y_mm for h in holes})


def test_контрольний_приклад_2x2() -> None:
    holes = layout_furniture_leg_holes(70, 45, 2.0, 1.0)
    assert [(h.x_mm, h.y_mm) for h in holes] == [(16, 8), (16, 37), (50, 8), (50, 37)]
    assert {(h.diameter_mm, h.shape) for h in holes} == {(4.0, "circle")}


def test_єдиний_ряд_стає_за_20_мм_від_вертикалі() -> None:
    holes = layout_furniture_leg_holes(70, 45, 2.0, 1.0, hole_rows=1)
    assert _xs(holes) == [50.0]
    assert _ys(holes) == [8.0, 37.0]


def test_єдина_колонка_стає_посередині_ширини() -> None:
    assert _ys(layout_furniture_leg_holes(70, 45, 2.0, 1.0, hole_cols=1)) == [22.5]


def test_три_ряди_розподілено_рівномірно() -> None:
    assert _xs(layout_furniture_leg_holes(70, 45, 2.0, 1.0, hole_rows=3)) == [16.0, 33.0, 50.0]


def test_три_колонки_розподілено_рівномірно() -> None:
    assert _ys(layout_furniture_leg_holes(70, 100, 2.0, 1.0, hole_cols=3)) == [16.0, 50.0, 84.0]


def test_отвори_що_стають_впритул_до_мінімального_кроку_приймаються() -> None:
    """Вільна зона рівно дорівнює потрібній: 14 мм по A і 28 мм по C."""
    assert _xs(layout_furniture_leg_holes(55, 45, 5.0, 4.0, hole_rows=2)) == [16.0, 30.0]
    assert _ys(layout_furniture_leg_holes(70, 60, 5.0, 4.0, hole_cols=3)) == [16.0, 30.0, 44.0]


def test_більший_радіус_відсуває_ряд_від_гибу() -> None:
    assert _xs(layout_furniture_leg_holes(70, 45, 4.0, 4.0))[-1] == 70 - (3 * 4 + 2 * 4 + 2)


def test_товстий_лист_відсуває_ряд_далі_за_20_мм() -> None:
    holes = layout_furniture_leg_holes(70, 45, 5.0, 4.0)
    assert _xs(holes) == [16.0, 45.0]
    assert _ys(holes) == [12.0, 33.0]


def test_межа_габариту_50_мм_міняє_відступ() -> None:
    assert min(_ys(layout_furniture_leg_holes(70, 49.9, 2.0, 1.0))) == 8.0
    assert min(_ys(layout_furniture_leg_holes(70, 50, 2.0, 1.0))) == 16.0


def test_коротка_пластина_з_товстого_листа_вміщує_лише_один_ряд() -> None:
    with pytest.raises(ValueError, match="ряди отворів"):
        layout_furniture_leg_holes(50, 45, 5.0, 4.0, hole_rows=2)
    assert _xs(layout_furniture_leg_holes(50, 45, 5.0, 4.0, hole_rows=1)) == [25.0]


def test_пластина_без_місця_навіть_для_одного_ряду() -> None:
    with pytest.raises(ValueError, match="занадто коротка"):
        layout_furniture_leg_holes(30, 45, 5.0, 4.0, hole_rows=1)


def test_вузька_ширина_не_вміщує_колонок() -> None:
    with pytest.raises(ValueError, match="колонки отворів"):
        layout_furniture_leg_holes(70, 30, 5.0, 4.0, hole_cols=2)


@pytest.mark.parametrize(("rows", "cols"), [(0, 2), (2, 0), (0, 0)])
def test_без_отворів(rows: int, cols: int) -> None:
    assert layout_furniture_leg_holes(70, 45, 2.0, 1.0, hole_rows=rows, hole_cols=cols) == ()


def test_обмеження_виконано_на_всьому_діапазоні() -> None:
    """§5 п.1, 2, 4 для кожної розкладки, яку функція погодилась видати."""
    checked = 0
    for a, c, (t, r), rows, cols in product(
        range(50, 201, 5),
        range(30, 121, 5),
        RADIUS_BY_THICKNESS.items(),
        (1, 2, 3),
        (1, 2, 3),
    ):
        margin_a = max(16, 2 + 2 * t)  # у діапазоні A ≥ 50 мм завжди 4·d
        margin_c = max(16 if c >= 50 else 8, 2 + 2 * t)
        from_a = max(20, 3 * t + 2 * r + 2)
        fits = a - from_a - margin_a >= (rows - 1) * (4 + 2 * t) and c - 2 * margin_c >= (
            cols - 1
        ) * (4 + 2 * t)
        try:
            holes = layout_furniture_leg_holes(a, c, t, r, hole_rows=rows, hole_cols=cols)
        except ValueError:
            assert not fits, (a, c, t, rows, cols)
            continue
        assert fits, (a, c, t, rows, cols)
        checked += 1
        xs, ys = _xs(holes), _ys(holes)
        assert (len(xs), len(ys)) == (rows, cols)
        assert {(h.x_mm, h.y_mm) for h in holes} == set(product(xs, ys))
        assert len(holes) == rows * cols
        assert xs[-1] == pytest.approx(a - from_a)
        if rows > 1:
            assert xs[0] == margin_a
        if cols > 1:
            assert (ys[0], c - ys[-1]) == pytest.approx((margin_c, margin_c))
        assert xs[0] - 2 >= 2 * t
        assert ys[0] - 2 >= 2 * t
        assert c - ys[-1] - 2 >= 2 * t
        # Край отвору — щонайменше 2t + R від тангенса гибу, що лежить за (R + t) від краю A.
        assert (a - (r + t)) - (xs[-1] + 2) >= 2 * t + r
        for line in (xs, ys):
            assert all(q - p >= 4 + 2 * t - 1e-9 for p, q in zip(line, line[1:], strict=False))
    assert checked > 10_000
