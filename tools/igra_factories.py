#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Генератор интерьеров фабрик в стиле Igra (папка Igra/ репозитория) + аудит геометрии.

Зачем этот файл
----------------
Интерьеры цехов в v6.1 собираются декларативно: список «пропов» (деталей) живёт в
MapConfig (единственный источник правды по геометрии), PlotBuilder только рендерит его.
Чтобы руками не считать AABB-грани, этот скрипт:

  1) хранит палитру Igra-стиля (тёмная оболочка + неон темы);
  2) собирает списки пропов трёх цехов (Money / Research / Upgrade);
  3) прогоняет тот же аудит, что и MapConfig.validate() + PlotBuilder.validateInteriors():
     стены, пол, потолок, проход двери, слотные ячейки, попарные пересечения групп;
  4) печатает готовый фрагмент Luau для MapConfig.

Запуск:  python3 tools/igra_factories.py            # аудит + печать Luau
         python3 tools/igra_factories.py --emit     # только печать Luau
         python3 tools/igra_factories.py --quiet    # только аудит (код возврата 0/1)
"""

import math
import sys

EPS = 0.05

# ════════════════════════════════════════════════════════════════════════════
#  ВЕКТОРЫ И МАТРИЦЫ (совпадают с CFrame Roblox)
# ════════════════════════════════════════════════════════════════════════════


class V:
    __slots__ = ("x", "y", "z")

    def __init__(self, x=0.0, y=0.0, z=0.0):
        self.x, self.y, self.z = float(x), float(y), float(z)

    def __add__(self, o):
        return V(self.x + o.x, self.y + o.y, self.z + o.z)

    def __sub__(self, o):
        return V(self.x - o.x, self.y - o.y, self.z - o.z)

    def __mul__(self, k):
        return V(self.x * k, self.y * k, self.z * k)

    __rmul__ = __mul__

    def __truediv__(self, k):
        return V(self.x / k, self.y / k, self.z / k)

    def dot(self, o):
        return self.x * o.x + self.y * o.y + self.z * o.z

    def cross(self, o):
        return V(
            self.y * o.z - self.z * o.y,
            self.z * o.x - self.x * o.z,
            self.x * o.y - self.y * o.x,
        )

    def length(self):
        return math.sqrt(self.dot(self))

    def unit(self):
        n = self.length()
        return V(self.x / n, self.y / n, self.z / n) if n > 1e-9 else V(0, 0, 0)

    def tup(self):
        return (self.x, self.y, self.z)

    def __repr__(self):
        return "V(%.2f, %.2f, %.2f)" % self.tup()


def mat_identity():
    return [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]]


def mat_axis(axis):
    """Поворот цилиндра Roblox: ось X -> Y (Rz90), X -> Z (Ry90), X -> X (I)."""
    if axis == "Y":
        # Rz(90): X->Y, Y->-X, Z->Z
        return [[0.0, -1.0, 0.0], [1.0, 0.0, 0.0], [0.0, 0.0, 1.0]]
    if axis == "Z":
        # Ry(90): X->-Z, Y->Y, Z->X
        return [[0.0, 0.0, 1.0], [0.0, 1.0, 0.0], [-1.0, 0.0, 0.0]]
    return mat_identity()


def mat_lookat(p, t):
    """CFrame.lookAt(p, t): Z = (p - t).Unit, X = Y x Z, Y = Z x X."""
    z = (p - t).unit()
    x = V(0, 1, 0).cross(z)
    x = x.unit() if x.length() > 1e-6 else V(1, 0, 0)
    y = z.cross(x)
    return [[x.x, y.x, z.x], [x.y, y.y, z.y], [x.z, y.z, z.z]]


def mat_mul(a, b):
    return [[sum(a[i][k] * b[k][j] for k in range(3)) for j in range(3)] for i in range(3)]


# ════════════════════════════════════════════════════════════════════════════
#  ПРОПЫ
# ════════════════════════════════════════════════════════════════════════════


class Prop:
    """Одна деталь интерьера.

    kind:  block | ball | cyl | beam
    size:  для block/ball — полный размер; для cyl — (d, d, h); для beam — (w, h, _)
    axis:  "X" | "Y" | "Z" — ориентация цилиндра
    to:    конец балки (kind = "beam")
    group: группа аудита: детали внутри одной группы могут пересекаться
    motion: клиентская анимация детали (см. MOTION ниже); None — статика
    """

    def __init__(
        self,
        name,
        group,
        kind="block",
        pos=(0, 0, 0),
        size=(1, 1, 1),
        color="#FFFFFF",
        material="SmoothPlastic",
        transparency=0.0,
        collide=False,
        shadow=False,
        axis=None,
        to=None,
        text=None,
        text_color="#FFFFFF",
        text_face="Front",
        text_size=None,
        pulse=None,
        spin=None,
        spin_axis=None,
        model=None,
        allow_door=False,
        dynamic=False,
        reveal=None,
        fill=None,
        motion=None,
        blinkDuty=None,
        blinkPeriod=None,
        blinkPhase=None,
        mount=None,
    ):
        self.name = name
        self.group = group
        self.kind = kind
        self.pos = V(*pos)
        self.size = V(*size)
        self.color = color
        self.material = material
        self.transparency = transparency
        self.collide = collide
        self.shadow = shadow
        self.axis = axis
        self.to = V(*to) if to is not None else None
        self.text = text
        self.text_color = text_color
        self.text_face = text_face
        self.text_size = text_size
        self.pulse = pulse
        self.spin = spin
        self.spin_axis = spin_axis
        self.model = model
        self.allow_door = allow_door
        self.dynamic = dynamic
        self.reveal = reveal
        # fill: "Y" | "X" — деталь, которую сервер наполняет снизу/слева.
        # Ось задаётся в локальных координатах цеха: "Y" — столбик жидкости
        # в колбе (цилиндр вдоль Y), "X" — полоса прогресса на стене.
        self.fill = fill
        # motion: клиентская анимация. Всё задаётся в локальных координатах
        # цеха; в MapConfig попадает уже в мировых осях (PlotBuilder переводит).
        self.motion = dict(motion) if motion else None
        # mount: "ceiling" — потолочный декор v6.2.3 (статика + инвариант монтажа)
        self.mount = mount
        # Канал мигания поверх основного движения (необязательный).
        if self.motion is not None:
            if blinkDuty is not None:
                self.motion["blinkDuty"] = float(blinkDuty)
            if blinkPeriod is not None:
                self.motion["blinkPeriod"] = float(blinkPeriod)
            if blinkPhase is not None:
                self.motion["blinkPhase"] = float(blinkPhase)

    # ── геометрия ──────────────────────────────────────────────────────────
    def frame(self):
        if self.kind == "beam":
            mid = (self.pos + self.to) / 2
            return mat_lookat(mid, self.to)
        if self.kind == "cyl":
            return mat_axis(self.axis or "X")
        return mat_identity()

    def part_size(self):
        if self.kind == "beam":
            return V(self.size.x, self.size.y, (self.to - self.pos).length())
        if self.kind == "cyl":
            return V(self.size.z, self.size.x, self.size.x)
        return self.size

    def center(self):
        if self.kind == "beam":
            return (self.pos + self.to) / 2
        return self.pos

    def box(self):
        """AABB детали в локальных осях цеха (та же формула, что в PlotBuilder.partBox)."""
        r = self.frame()
        s = self.part_size()
        hx, hy, hz = s.x / 2, s.y / 2, s.z / 2
        ex = abs(r[0][0]) * hx + abs(r[0][1]) * hy + abs(r[0][2]) * hz
        ey = abs(r[1][0]) * hx + abs(r[1][1]) * hy + abs(r[1][2]) * hz
        ez = abs(r[2][0]) * hx + abs(r[2][1]) * hy + abs(r[2][2]) * hz
        c = self.center()
        return {
            "x0": c.x - ex, "x1": c.x + ex,
            "y0": c.y - ey, "y1": c.y + ey,
            "z0": c.z - ez, "z1": c.z + ez,
        }


# ════════════════════════════════════════════════════════════════════════════
#  АНИМАЦИЯ ИНТЕРЬЕРА (декларативная)
#
#  Каждая анимированная деталь получает атрибут MotionKind и набор чисел.
#  Двигателем остаётся клиент (MapClientFX.client.lua): сервер только
#  раздаёт атрибуты, поэтому анимация не стоит серверу ни одного такта
#  и не плодит деталей — бюджет BasePart не растёт.
#
#  Все векторы задаются в ЛОКАЛЬНЫХ осях цеха (те же, что у координат
#  деталей). PlotBuilder переводит их в мировые оси через CFrame цеха.
#
#  kind:
#    travel — деталь едет по вектору vec на расстояние amp и замыкается
#             кругом. Сдвиг = amp * (frac(t/period + phase) - phase), поэтому
#             в момент сборки деталь стоит ровно там, где объявлена, а фаза
#             phase разводит детали по траектории. У краёв пути деталь гаснет
#             (LocalTransparencyModifier), чтобы «перемотка» не была видна.
#    press  — удар пресса: быстрое падение на amp, короткая пауза, медленный
#             подъём. Вектор vec направлен вниз.
#    wave   — плавное колебание вдоль vec: amp * sin(2π(t/period + phase)).
#    sway   — поворот детали вокруг точки pivot на оси axis на угол amp
#             (градусы). Детали с общей точкой pivot и общей осью двигаются
#             как одно жёсткое звено (манипулятор, подвесная лампа).
#    spin   — непрерывное вращение вокруг оси axis через точку pivot (если
#             pivot не задан — через центр детали). amp — скорость в
#             радианах за секунду, phase — начальный угол.
#    orbit  — деталь обходит точку pivot по окружности (радиус — расстояние
#             от pivot до детали) в плоскости, перпендикулярной оси axis.
#
#  Точка pivot задаётся АБСОЛЮТНО в локальных координатах цеха (как pos
#  у деталей), а не смещением от детали.
#    blink  — деталь гаснет и вспыхивает: включена доля amp периода.
#    steam  — клуб пара: деталь всплывает на amp вдоль vec, растёт и гаснет.
#
#  Дополнительно у ЛЮБОГО движения можно задать канал мигания:
#    blinkDuty   — доля периода, когда деталь горит (0…1);
#    blinkPeriod — период мигания в секундах;
#    blinkPhase  — фаза мигания (0…1).
#  Каналы не конфликтуют: движение меняет позу, мигание — прозрачность.
# ════════════════════════════════════════════════════════════════════════════


def snap_prop(pr, step=0.25):
    """v6.2.4 «interior-beauty»: привязка позиции пропа к сетке (x, z)."""
    def s(v):
        return math.floor(v / step + 0.5) * step
    pr.pos = V(s(pr.pos.x), pr.pos.y, s(pr.pos.z))
    if pr.to is not None:
        pr.to = V(s(pr.to.x), pr.to.y, s(pr.to.z))


def snap_interior(props, step=0.25):
    """Снап интерьерных пропов (эстетика «стоит ровно по сетке»).

    Дверь хранилища и всё динамическое (петля/маховик/стрелка) —
    функциональная геометрия: её не трогаем.
    """
    for pr in props:
        if not pr.dynamic and pr.group != "door":
            snap_prop(pr, step)
    return props


def motion(kind, vec=None, amp=1.0, period=4.0, phase=0.0, pivot=None, axis=None, **extra):
    """Спецификация клиентской анимации детали (локальные оси цеха)."""
    mo = {"kind": kind, "amp": float(amp), "period": float(period), "phase": float(phase)}
    if vec is not None:
        mo["vec"] = V(*vec)
    if pivot is not None:
        mo["pivot"] = V(*pivot)
    if axis is not None:
        mo["axis"] = V(*axis)
    for key, value in extra.items():
        mo[key] = float(value)
    return mo


def overlap(a, b):
    px = min(a["x1"], b["x1"]) - max(a["x0"], b["x0"])
    py = min(a["y1"], b["y1"]) - max(a["y0"], b["y0"])
    pz = min(a["z1"], b["z1"]) - max(a["z0"], b["z0"])
    return min(px, py, pz)


# ════════════════════════════════════════════════════════════════════════════
#  ПАЛИТРА Igra (тёмная оболочка + неон темы)
# ════════════════════════════════════════════════════════════════════════════

PAL = {
    # тёмная база оболочки (как в Igra: D0…D3)
    "shell0": "#0E131E",
    "shell1": "#161D2C",
    "shell2": "#20293C",
    "shell3": "#2E3A52",
    "shell4": "#3B4966",
    # неон тем
    "gold": "#FFC642",
    "goldDeep": "#C08A1E",
    "cyan": "#35C9F2",
    "cyanDeep": "#1C7FA8",
    "violet": "#A855F7",
    "violetDeep": "#6B34B8",
    # вспомогательные
    "steel": "#8E99A8",
    "steelDark": "#4A5261",
    "glass": "#CFE9F5",
    "green": "#5BE39B",
    "red": "#FF5A4E",
}


# ════════════════════════════════════════════════════════════════════════════
#  ЦЕХА: размеры, слоты, проход
# ════════════════════════════════════════════════════════════════════════════

WALL_T = 0.8
MIN_GAP = 0.08
FLOOR_Y = 1.32
DOOR_TOP = 11.6

# ── АННЕКС-ХРАНИЛИЩЕ БАНКА ──────────────────────────────────────────────
#  Круглый проём в ПРАВОЙ стене цеха (локально +X), за стеной — отдельный
#  аннекс с наполнением. Створка вращается вокруг вертикальной петли и
#  уходит внутрь аннекса; в зале цеха она не ходит.
#
#  ЦЕНТРИРОВАННЫЙ ВАРИАНТ: проём стоит ровно посередине правой стены
#  (doorZ = 0), а аннекс симметричен относительно оси цеха (annexZ0/annexZ1
#  равноудалены от нуля). Раньше аннекс висел на дальнем углу и уходил за
#  угол корпуса — теперь это крыло-хранилище, посаженное по центру стены.
#  В координатах участка аннекс стоит внутри отмостки и не задевает дорожки
#  (проверяется audit_vault_site).
VAULT = {
    # ── проём в правой стене цеха ─────────────────────────────────────
    "wallX": 22.6,        # центр плоскости правой стены цеха
    "holeR": 3.8,         # радиус круглого проёма (апогема 16-угольника)
    "holeY": 5.12,        # центр проёма по высоте; низ проёма = пол цеха
    "doorZ": 0.0,         # центр проёма вдоль стены (середина стены)
    "leafR": 4.2,         # радиус створки (перекрывает проём)
    "leafT": 0.5,         # толщина створки
    "leafX": 23.25,       # плоскость створки (у наружной грани стены цеха)
    "hingeZ": -4.55,      # вертикальная петля створки
    # ЗНАКОВЫЙ угол открывания (градусы):
    #   + — створка уходит в аннекс (в системе координат цеха это +X),
    #   − — створка уходит в зал цеха (−X).
    # Петля стоит на краю проёма со стороны −Z (hingeZ < doorZ), а аннекс
    # вынесен за стену цеха (+X), поэтому створка уходит в аннекс: +105°.
    # Отрицательный угол здесь недопустим: створка ушла бы в зал цеха
    # (проверяется check_door_sweep — она бы упала).
    "openAngle": 105,

    # ── аннекс-хранилище за правой стеной ────────────────────────────
    "annexX0": 23.0,      # внутренняя грань аннекса (наружная грань стены)
    "annexX1": 47.0,      # центр наружной стены аннекса
    "annexZ0": -8.3,      # центр передней стены аннекса (симметрия проёму)
    "annexZ1": 8.3,       # центр задней стены аннекса (симметрия проёму)
    "ceilY": 13.0,        # потолок хранилища
    "gaugeX": 40.0,       # манометр на задней стене аннекса
    "gaugeY": 7.4,
    "gaugeZ": 7.1,        # плоскость стрелки манометра

    # ── пост охраны в зале цеха (у края проёма) ─────────────────────
    "leverX": 20.9,       # вертикальная ось рычага замка
    "leverY": 5.0,
    "leverZ": 5.1,
}

# Границы аудита для деталей аннекса-хранилища (локальные координаты цеха).
# Проём и створка лежат у правой стены, поэтому граница шире по X.
VAULT_BOUNDS = {
    "x0": 22.2, "x1": 46.2,
    "z0": -7.5, "z1": 7.5,
    "y0": 0.8, "y1": VAULT["ceilY"],
}

LABS = {
    "Money": {
        "size": (46, 16, 34),
        "offset": (-50, 0, 0),
        "rotY": -90,
        "label": "БАНК",
        "signEn": "MONEY FACTORY",
        "silhouette": "vault",
        "accent": PAL["gold"],
        "accent2": PAL["goldDeep"],
        "wall": "#1A1F2E",
        "aisle": (-4.5, 4.5, FLOOR_Y, 6.4, -16.12, 14.0),
        "slots": [
            (-10.5, -11.6), (-10.5, -5.8), (-10.5, 0.0), (-10.5, 5.8), (-10.5, 11.6),
            (10.5, -11.6), (10.5, -5.8), (10.5, 0.0), (10.5, 5.8), (10.5, 11.6),
        ],
    },
    "Research": {
        "size": (46, 15, 34),
        "offset": (50, 0, 0),
        "rotY": 90,
        "label": "ЛАБОРАТОРИЯ",
        "signEn": "RESEARCH LAB",
        "silhouette": "core",
        "accent": PAL["cyan"],
        "accent2": PAL["cyanDeep"],
        "wall": "#141D2E",
        "aisle": (-4.5, 4.5, FLOOR_Y, 6.4, -16.12, 7.0),
        "slots": [
            (-10.5, -11.6), (-10.5, -5.8), (-10.5, 0.0), (-10.5, 5.8), (-10.5, 11.6),
            (10.5, -11.6), (10.5, -5.8), (10.5, 0.0), (10.5, 5.8), (10.5, 11.6),
        ],
    },
    "Upgrade": {
        "size": (44, 16, 34),
        "offset": (0, 0, 50),
        "rotY": 0,
        "label": "БАШНЯ ДНК",
        "signEn": "DNA UPGRADE LAB",
        "silhouette": "flask",
        "accent": PAL["violet"],
        "accent2": PAL["violetDeep"],
        "wall": "#1A1626",
        "aisle": (-5.0, 5.0, FLOOR_Y, 6.4, -16.12, 6.8),
        "slots": [
            (-10.0, -11.6), (-10.0, -5.8), (-10.0, 0.0), (-10.0, 5.8), (-10.0, 11.6),
            (10.0, -11.6), (10.0, -5.8), (10.0, 0.0), (10.0, 5.8), (10.0, 11.6),
        ],
    },
}

PAD_RADIUS = 2.4
CELL_HALF = 2.9
LOCK_TOP = 2.62

# ── УЧАСТОК: дорожки и границы (зеркало MapConfig.Plots) ───────────────
#  Дорожки заданы в координатах участка: x0/z0/x1/z1 — прямоугольник.
PATHS = {
    "PathMain":  (-5.0, -79.0, 5.0, -20.0),
    "PathSideL": (-29.745, -7.0, -20.0, 7.0),
    "PathSideR": (20.0, -7.0, 29.745, 7.0),
    "PathBack":  (-8.0, 20.0, 8.0, 29.745),
}
PLOT_HALF = 79.0        # половина участка: 158×158
PLOT_BORDER = 3.0       # отмостка по периметру участка


def cell_box(x, z):
    return {
        "x0": x - CELL_HALF, "x1": x + CELL_HALF,
        "y0": FLOOR_Y, "y1": LOCK_TOP,
        "z0": z - CELL_HALF, "z1": z + CELL_HALF,
    }


# ════════════════════════════════════════════════════════════════════════════
#  ОБЩИЕ ПОМОЩНИКИ
# ════════════════════════════════════════════════════════════════════════════


def ring_points(center, radius, count, tilt_deg=0.0, phase=0.0, axis="Z"):
    """Точки окружности (для балок-наклонных колец)."""
    out = []
    t = math.radians(tilt_deg)
    for i in range(count):
        a = phase + 2 * math.pi * i / count
        if axis == "Z":
            p = V(center.x + radius * math.cos(a), center.y + radius * math.sin(a) * math.cos(t),
                  center.z + radius * math.sin(a) * math.sin(t))
        else:  # кольцо в плоскости XZ, наклонённое по X
            p = V(center.x + radius * math.cos(a), center.y + radius * math.sin(a) * math.sin(t),
                  center.z + radius * math.sin(a) * math.cos(t))
        out.append(p)
    return out


def add_ring(props, name, group, center, radius, count, color, material="Neon",
             thickness=0.16, tilt=0.0, phase=0.0, plane="Z", collide=False, shadow=False,
             motion=None):
    pts = ring_points(center, radius, count, tilt, phase, plane)
    for i in range(count):
        a, b = pts[i], pts[(i + 1) % count]
        props.append(Prop("%s_%02d" % (name, i + 1), group, kind="beam", pos=a.tup(), to=b.tup(),
                          size=(thickness, thickness, 0), color=color, material=material,
                          collide=collide, shadow=shadow, motion=motion))


def add_ring_of_balls(props, name, group, center, radius, count, diameter, color,
                      material="Metal", plane="Z", shadow=True):
    for i in range(count):
        a = 2 * math.pi * i / count
        if plane == "Z":
            p = (center.x + radius * math.cos(a), center.y + radius * math.sin(a), center.z)
        else:
            p = (center.x + radius * math.cos(a), center.y, center.z + radius * math.sin(a))
        props.append(Prop("%s_%02d" % (name, i + 1), group, kind="ball", pos=p,
                          size=(diameter, diameter, diameter), color=color, material=material,
                          shadow=shadow))


# ════════════════════════════════════════════════════════════════════════════
#  ЦЕХ «ДЕНЕЖНАЯ ФАБРИКА» (Igra: Money Factory Lab)
# ════════════════════════════════════════════════════════════════════════════


def money_props():
    p = []
    gold = PAL["gold"]
    gold_deep = PAL["goldDeep"]
    d1, d2, d3 = PAL["shell1"], PAL["shell2"], PAL["shell3"]

    # ── пульт управления дверью у круглого проёма (правый бок цеха) ───────
    #    Стойка стоит перед стеной: проём в стене на x = 22.6, z = 0 (центр).
    #    Пульт смещён к −Z, чтобы не загораживать круглый проём.
    p.append(Prop("VaultSwitchStand", "vault", kind="block", pos=(20.8, 2.22, -5.6),
                  size=(0.8, 1.8, 0.8), color=d2, material="Metal", collide=True, shadow=True))
    p.append(Prop("VaultSwitchBox", "vault", kind="block", pos=(20.8, 3.62, -5.6),
                  size=(0.7, 1.0, 1.2), color=d2, material="Metal", collide=True, shadow=True))
    p.append(Prop("VaultSwitchButton", "vault", kind="ball", pos=(20.8, 3.62, -6.6),
                  size=(0.5, 0.5, 0.5), color=gold, material="Neon", pulse=0.15))
    p.append(Prop("VaultSwitchPlate", "vault", kind="block", pos=(20.4, 4.5, -5.6),
                  size=(0.16, 0.7, 2.2), color="#10141F", material="SmoothPlastic", shadow=True,
                  text="ДВЕРЬ", text_color=gold, text_face="Left"))

    # ── табло и лампа состояния хранилища над проёмом ─────────────────────
    #  Проём стал крупнее (holeR = 3.8), поэтому табло ушло выше его края.
    p.append(Prop("VaultStatusPlate", "vault", kind="block", pos=(21.95, 10.8, VAULT["doorZ"]),
                  size=(0.2, 1.6, 4.4), color="#10141F", material="SmoothPlastic", shadow=True,
                  text="ХРАНИЛИЩЕ\nЗАЩИЩЕНО", text_color=gold, text_face="Left"))
    p.append(Prop("VaultStatusLamp", "vault", kind="ball", pos=(21.7, 12.4, VAULT["doorZ"]),
                  size=(0.8, 0.8, 0.8), color=PAL["green"], material="Neon", pulse=0.18))


    # ── денежное ядро: подвесной шар с орбом и кольцами ───────────────────
    p.append(Prop("CoreMount", "core", kind="cyl", axis="Y", pos=(0, 15.1, 7.0),
                  size=(5.2, 5.2, 0.5), color=d2, material="Metal", shadow=True))
    p.append(Prop("CoreMountRing", "core", kind="cyl", axis="Y", pos=(0, 14.75, 7.0),
                  size=(4.2, 4.2, 0.2), color=gold, material="Neon"))
    for i in range(3):
        a = math.radians(i * 120 + 30)
        p.append(Prop("CoreHanger_%d" % (i + 1), "core", kind="beam",
                      pos=(math.cos(a) * 1.7, 14.7, 7.0 + math.sin(a) * 1.7),
                      to=(math.cos(a) * 0.9, 11.8, 7.0 + math.sin(a) * 0.9),
                      size=(0.18, 0.18, 0), color=PAL["steelDark"], material="Metal", shadow=True))
    p.append(Prop("CoreGlass", "core", kind="ball", pos=(0, 9.8, 7.0),
                  size=(4.8, 4.8, 4.8), color=PAL["glass"], material="Glass", transparency=0.55))
    p.append(Prop("CoreOrb", "core", kind="ball", pos=(0, 9.8, 7.0),
                  size=(1.9, 1.9, 1.9), color=gold, material="Neon", pulse=0.12,
                  motion=motion("wave", vec=(0, 1, 0), amp=0.35, period=3.0, phase=0.1)))
    p.append(Prop("CorePupil", "core", kind="ball", pos=(0, 9.8, 6.6),
                  size=(0.8, 0.8, 0.8), color="#10141F", material="SmoothPlastic"))
    # Гироскоп денежного ядра: два кольца вращаются вокруг общей оси
    # в противоположные стороны — ядро перестаёт быть статичной сферой.
    add_ring(p, "CoreRingA", "core", V(0, 9.8, 7.0), 3.1, 4, gold, thickness=0.14, tilt=24, plane="Z",
             motion=motion("spin", axis=(0, 1, 0), pivot=(0, 9.8, 7.0), amp=0.42))
    add_ring(p, "CoreRingB", "core", V(0, 9.8, 7.0), 3.4, 4, gold_deep, thickness=0.12, tilt=-26,
             phase=math.pi / 8, plane="Z",
             motion=motion("spin", axis=(0, 1, 0), pivot=(0, 9.8, 7.0), amp=-0.31))
    p.append(Prop("CoreBeam", "core", kind="cyl", axis="Y", pos=(0, 4.375, 7.0),
                  size=(1.7, 1.7, 6.05), color=gold, material="Neon", transparency=0.82,
                  allow_door=True))
    p.append(Prop("CoreMedallion", "core", kind="cyl", axis="Y", pos=(0, 1.37, 7.0),
                  size=(3.6, 3.6, 0.1), color=gold_deep, material="Neon", transparency=0.5,
                  allow_door=True))

    # ── производственная линия у западной стены ──────────────────────────
    p.append(Prop("ConveyorBase", "line", pos=(-18.6, 2.17, 0.0), size=(3.2, 0.7, 24.0),
                  color=d2, material="Metal", collide=True, shadow=True))
    p.append(Prop("ConveyorBelt", "line", pos=(-18.6, 2.61, 0.0), size=(2.9, 0.18, 24.0),
                  color="#232B3C", material="SmoothPlastic", shadow=True))
    for i in range(2):
        z = -8.0 + i * 8.0
        p.append(Prop("ConveyorLeg_%d" % (i + 1), "line", pos=(-18.6, 1.57, z), size=(2.6, 0.5, 0.6),
                      color=d1, material="Metal", shadow=True))
    for i in range(5):
        z = -9.0 + i * 3.0
        p.append(Prop("ConveyorRoller_%02d" % (i + 1), "line", kind="cyl", axis="X",
                      pos=(-18.6, 2.95, z), size=(0.5, 0.5, 3.0), color=PAL["steel"], material="Metal",
                      motion=motion("spin", axis=(1, 0, 0), amp=3.6)))
    # Лента конвейера: пачки и слитки едут от пресса к счётной машине.
    # v6.2.4 «conveyor-sync»: скорость одна у обоих потоков = 23/10.2 studs/с,
    # период ленты 10.2 с = 3 × период штампа (3.4 с); инвариант трека
    # base + amp×φ = 11.5 (правый край ленты), путь [−11.5, 11.5].
    # Слитки (φ = 0.25 + k/3) появляются (f=0) строго в момент удара штампа
    # (t ≡ 0.85 mod 3.4), пачки (φ = k/3) — на 0.85 с раньше, между ударами;
    # при равной скорости потоки всегда на расстоянии 5.75 studs.
    # Снап базы к сетке 0.25 сдвигает её ≤0.13 — на фазы/синхронность не влияет.
    for i, phase in enumerate((0.0, 1.0 / 3.0, 2.0 / 3.0)):
        z = 11.5 - 23.0 * phase
        p.append(Prop("CashPack_%d" % (i + 1), "line", pos=(-18.6, 3.51, z), size=(1.3, 0.62, 0.9),
                      color=gold, material="Metal", shadow=True,
                      motion=motion("travel", vec=(0, 0, -1), amp=23.0, period=10.2,
                                    phase=phase)))
    for i, phase in enumerate((0.25, 0.25 + 1.0 / 3.0, 0.25 + 2.0 / 3.0)):
        z = 11.5 - 23.0 * phase
        # v6.2.5: слитки переименованы в PressIngot — наследие старого
        # интерьера (BullionIngot_*) больше не строится, его вычищает пург.
        p.append(Prop("PressIngot_%d" % (i + 1), "line", pos=(-18.6, 3.38, z), size=(1.5, 0.36, 0.95),
                      color=gold, material="Metal", shadow=True,
                      motion=motion("travel", vec=(0, 0, -1), amp=23.0, period=10.2,
                                    phase=phase)))

    # чеканный пресс
    for sx in (-1.25, 1.25):
        p.append(Prop("PressColumn_%s" % ("L" if sx < 0 else "R"), "press",
                      pos=(-18.6 + sx, 4.6, 13.2), size=(0.7, 6.6, 0.7),
                      color=d3, material="Metal", collide=True, shadow=True))
    # Голова пресса бьёт по штампу: падение занимает четверть цикла,
    # в момент удара (f = 0.25) штамп вздрагивает, а красная лампа горит
    # ровно пока голова идёт вниз.
    p.append(Prop("PressHead", "press", pos=(-18.6, 8.2, 13.2), size=(3.4, 0.9, 2.0),
                  color=d3, material="Metal", shadow=True,
                  motion=motion("press", vec=(0, -1, 0), amp=3.4, period=3.4)))
    p.append(Prop("PressDie", "press", pos=(-18.6, 3.4, 13.2), size=(2.6, 1.6, 1.6),
                  color=gold_deep, material="Metal", shadow=True,
                  motion=motion("wave", vec=(0, 1, 0), amp=0.09, period=3.4, phase=0.0)))
    p.append(Prop("PressAnvil", "press", pos=(-18.6, 2.4, 13.2), size=(3.0, 0.5, 1.8),
                  color=PAL["steelDark"], material="Metal", shadow=True))
    p.append(Prop("PressLamp", "press", kind="ball", pos=(-18.6, 9.1, 13.2),
                  size=(0.7, 0.7, 0.7), color=PAL["red"], material="Neon", pulse=0.35,
                  motion=motion("blink", amp=0.25, period=3.4)))
    p.append(Prop("PressPlate", "press", pos=(-18.6, 9.9, 13.05), size=(2.4, 0.8, 0.16),
                  color="#10141F", material="SmoothPlastic", shadow=True,
                  text="ЧЕКАНКА", text_color=gold, text_face="Front"))

    # счётная машина
    p.append(Prop("CounterBody", "counter", pos=(-18.4, 2.6, -13.6), size=(3.2, 2.6, 2.8),
                  color=d2, material="Metal", collide=True, shadow=True))
    p.append(Prop("CounterScreen", "counter", pos=(-16.7, 3.9, -13.6), size=(0.16, 1.5, 2.2),
                  color="#0C1A22", material="SmoothPlastic", shadow=True,
                  text="1 250\nМОНЕТ", text_color=gold, text_face="Right"))
    p.append(Prop("CounterFunnel", "counter", kind="cyl", axis="Y", pos=(-18.4, 4.3, -13.6),
                  size=(2.4, 2.4, 1.0), color=gold_deep, material="Metal", shadow=True))
    p.append(Prop("CounterVent", "counter", kind="cyl", axis="Y", pos=(-18.4, 4.95, -13.6),
                  size=(1.2, 1.2, 0.4), color=PAL["steel"], material="Metal", shadow=True))

    # золотая труба: от машины вверх, под потолком и вниз в хранилище
    p.append(Prop("PipeRiser", "pipe", kind="cyl", axis="Y", pos=(-18.4, 9.7, -13.6),
                  size=(0.8, 0.8, 8.8), color=gold, material="Metal", shadow=True))
    p.append(Prop("PipeElbowA", "pipe", kind="cyl", axis="Z", pos=(-18.4, 13.2, -13.6),
                  size=(0.8, 0.8, 1.4), color=gold, material="Metal", shadow=True))
    p.append(Prop("PipeRun", "pipe", kind="cyl", axis="Z", pos=(-18.4, 13.2, 0.9),
                  size=(0.8, 0.8, 29.0), color=gold, material="Metal", shadow=True))
    p.append(Prop("PipeElbowB", "pipe", kind="cyl", axis="X", pos=(-9.2, 13.2, 14.9),
                  size=(0.8, 0.8, 1.4), color=gold, material="Metal", shadow=True))
    p.append(Prop("PipeCross", "pipe", kind="cyl", axis="X", pos=(-9.2, 13.2, 14.9),
                  size=(0.8, 0.8, 19.2), color=gold, material="Metal", shadow=True))
    p.append(Prop("PipeDown", "pipe", kind="cyl", axis="Y", pos=(0, 13.05, 14.9),
                  size=(0.8, 0.8, 2.1), color=gold, material="Metal", shadow=True))
    p.append(Prop("PipeFunnel", "pipe", kind="cyl", axis="Y", pos=(0, 11.5, 14.9),
                  size=(2.0, 2.0, 1.0), color=gold_deep, material="Metal", shadow=True))
    for z in (-8.7, 8.7):
        p.append(Prop("PipeHanger_%s" % str(z).replace("-", "m").replace(".", "p"), "pipe", kind="beam",
                      pos=(-18.4, 15.3, z), to=(-18.4, 13.6, z),
                      size=(0.16, 0.16, 0), color=PAL["steelDark"], material="Metal"))

    # ── большой циферблат на восточной стене ──────────────────────────────
    #    Циферблат ушёл за проём (проём теперь в центре стены, z = 0):
    #    теперь он стоит у дальнего ребра стены, z = 11.
    p.append(Prop("GaugeCase", "gauge", kind="cyl", axis="X", pos=(21.5, 8.0, 11.0),
                  size=(4.6, 4.6, 0.6), color=d2, material="Metal", shadow=True))
    p.append(Prop("GaugeFace", "gauge", kind="cyl", axis="X", pos=(21.15, 8.0, 11.0),
                  size=(3.9, 3.9, 0.14), color="#0E1420", material="SmoothPlastic", shadow=True))
    p.append(Prop("GaugeNeedle", "gauge", kind="beam", pos=(21.0, 8.0, 11.0),
                  to=(21.0, 9.6, 10.2), size=(0.16, 0.16, 0), color=PAL["red"], material="Neon",
                  motion=motion("sway", axis=(1, 0, 0), pivot=(21.0, 8.0, 11.0),
                                amp=32.0, period=7.0, phase=0.12)))
    p.append(Prop("GaugeHub", "gauge", kind="cyl", axis="X", pos=(20.95, 8.0, 11.0),
                  size=(0.6, 0.6, 0.2), color=gold, material="Metal"))
    for i in range(2):
        a = math.radians(120 + i * 60)
        p.append(Prop("GaugeTick_%d" % (i + 1), "gauge", kind="ball",
                      pos=(21.0, 8.0 + math.sin(a) * 1.7, 11.0 + math.cos(a) * 1.7),
                      size=(0.22, 0.22, 0.22), color=gold, material="Neon"))
    p.append(Prop("GaugePlate", "gauge", pos=(21.2, 11.2, 11.0), size=(0.2, 1.0, 3.0),
                  color="#10141F", material="SmoothPlastic", shadow=True,
                  text="0 · 5 · MAX", text_color=gold, text_face="Left"))

    # ── терминал ускорения ────────────────────────────────────────────────
    p.append(Prop("BoostBody", "boost", pos=(19.6, 2.4, -8.0), size=(2.4, 2.2, 2.2),
                  color=d2, material="Metal", collide=True, shadow=True))
    p.append(Prop("BoostScreen", "boost", pos=(18.3, 3.4, -8.0), size=(0.14, 1.4, 1.8),
                  color="#0C1A22", material="SmoothPlastic", shadow=True,
                  text="+5%  +10%\n+20%", text_color=gold, text_face="Left"))
    p.append(Prop("BoostMast", "boost", kind="cyl", axis="Y", pos=(19.6, 4.4, -8.0),
                  size=(0.3, 0.3, 2.2), color=PAL["steelDark"], material="Metal", shadow=True))
    p.append(Prop("BoostBeacon", "boost", kind="ball", pos=(19.6, 5.7, -8.0),
                  size=(0.6, 0.6, 0.6), color=gold, material="Neon", pulse=0.25,
                  motion=motion("blink", amp=0.35, period=1.8, phase=0.0)))
    for i in range(2):
        p.append(Prop("BoostButton_%d" % (i + 1), "boost", kind="ball",
                      pos=(18.35, 2.1, -8.6 + i * 0.6), size=(0.3, 0.3, 0.3),
                      color=gold, material="Neon"))

    # ── пост охраны у круглого проёма (правый бок цеха) ───────────────────
    #    Пост стоит по другую сторону проёма, чем пульт: проём в центре стены.
    p.append(Prop("GuardPedestal", "guard", pos=(20.9, 1.82, 5.4), size=(1.4, 1.0, 1.4),
                  color=d2, material="Metal", collide=True, shadow=True))
    p.append(Prop("GuardPost", "guard", kind="cyl", axis="Y", pos=(20.9, 4.05, 5.4),
                  size=(0.5, 0.5, 3.4), color=PAL["steelDark"], material="Metal", shadow=True))
    p.append(Prop("GuardLamp", "guard", kind="ball", pos=(20.9, 6.3, 5.4),
                  size=(0.7, 0.7, 0.7), color=PAL["green"], material="Neon", pulse=0.2,
                  motion=motion("blink", amp=0.45, period=2.6, phase=0.0)))
    p.append(Prop("GuardLever", "guard", kind="block",
                  pos=(VAULT["leverX"], VAULT["leverY"], VAULT["leverZ"] - 0.7),
                  size=(0.35, 0.35, 1.4), color=gold, material="Metal", shadow=True,
                  dynamic=True))
    p.append(Prop("GuardPlate", "guard", pos=(20.5, 4.6, 5.4), size=(0.16, 0.6, 1.6),
                  color="#10141F", material="SmoothPlastic", shadow=True,
                  text="ПОСТ ОХРАНЫ", text_color=gold, text_face="Left"))

    # ── золотые трофеи у входа (передняя стена) ───────────────────────────
    #    Раньше трофеи стояли вдоль восточной стены и закрывали проём —
    #    теперь витрина трофеев переехала к входу, где она не мешает
    #    ни проёму хранилища, ни посту охраны.
    for i, (x, col) in enumerate(((15.0, "#B87333"), (17.8, "#C8D0DA"), (20.6, gold))):
        p.append(Prop("TrophyPedestal_%d" % (i + 1), "trophy", pos=(x, 2.0, -14.6),
                      size=(2.4, 1.4, 2.4), color=d2, material="Metal", shadow=True))
        p.append(Prop("TrophyCup_%d" % (i + 1), "trophy", kind="cyl", axis="Y",
                      pos=(x, 3.2, -14.6), size=(1.1, 1.1, 0.9), color=col, material="Metal",
                      shadow=True, pulse=0.1))
        p.append(Prop("TrophyGlow_%d" % (i + 1), "trophy", kind="cyl", axis="Y",
                      pos=(x, 1.36, -14.6), size=(2.8, 2.8, 0.08), color=col, material="Neon",
                      transparency=0.55, allow_door=True))

    # ── доска рекордов на задней стене ────────────────────────────────────
    p.append(Prop("RankBoard", "board", pos=(-13.5, 9.5, 15.85), size=(7.4, 4.6, 0.2),
                  color="#10141F", material="SmoothPlastic", shadow=True,
                  text="РЕЙТИНГ ФАБРИК\n1. —\n2. —\n3. —", text_color=gold, text_face="Front"))

    # ── неоновая разметка пола ─────────────────────────────────────────────
    for sx in (-1, 1):
        p.append(Prop("RunwayLine_%s" % ("L" if sx < 0 else "R"), "floor",
                      pos=(sx * 3.6, 1.35, 0.0), size=(0.22, 0.06, 28.0),
                      color=gold, material="Neon", allow_door=True))
    for i in range(3):
        z = -13.0 + i * 4.0
        p.append(Prop("RunwayDash_%d" % (i + 1), "floor", pos=(0, 1.35, z), size=(0.22, 0.06, 1.8),
                      color=gold, material="Neon", allow_door=True))

    # ── кабельные лотки под потолком и спуски к слотам ────────────────────
    p.append(Prop("CableTrayW", "cable", pos=(-21.4, 14.8, 0.0), size=(0.5, 0.4, 30.0),
                  color=d1, material="Metal", shadow=True))
    p.append(Prop("CableTrayE", "cable", pos=(21.4, 14.8, 0.0), size=(0.5, 0.4, 30.0),
                  color=d1, material="Metal", shadow=True))
    p.append(Prop("CableTrayGlowW", "cable", pos=(-21.4, 14.55, 0.0), size=(0.3, 0.12, 29.0),
                  color=gold, material="Neon"))
    p.append(Prop("CableTrayGlowE", "cable", pos=(21.4, 14.55, 0.0), size=(0.3, 0.12, 29.0),
                  color=gold, material="Neon"))
    # Спуски кабеля к слотам убраны: неоновые «жилы» больше не висят
    # в воздухе — их место заняли подвесные светильники (money_dressing).

    # ── обстановка зала: банк, обмен валют, хранилище, диван, сейф ───────
    p += money_dressing()

    return p


# ════════════════════════════════════════════════════════════════════════════
#  ЦЕХ «ИССЛЕДОВАТЕЛЬСКАЯ ЛАБОРАТОРИЯ» (Igra: Research Lab)
# ════════════════════════════════════════════════════════════════════════════


def money_vault_props():
    """Аннекс-хранилище за правой стеной банка.

    Круглая створка в проёме боковой стены, манометр на дальней стене
    аннекса и наполнение, которое растёт ступенями по накоплению денег
    (порог `reveal` — см. MapConfig.Vault.Thresholds).

    Створка и её маховик помечены `dynamic`: сервер вращает их вокруг
    вертикальной петли. Всё остальное — статичная обвязка и наполнение.
    """
    p = []
    gold = PAL["gold"]
    gold_deep = PAL["goldDeep"]
    d2 = PAL["shell2"]
    steel = PAL["steel"]
    v = VAULT

    hole_y = v["holeY"]
    door_z = v["doorZ"]
    leaf_x = v["leafX"]
    leaf_t = v["leafT"]
    face_x = leaf_x - leaf_t / 2          # плоскость створки со стороны зала

    # ── створка двери: круглая пластина в проёме боковой стены ─────────
    p.append(Prop("VaultDoorLeaf", "door", kind="cyl", axis="X",
                  pos=(leaf_x, hole_y, door_z),
                  size=(v["leafR"] * 2, v["leafR"] * 2, leaf_t),
                  color="#39445A", material="Metal", collide=True, shadow=True,
                  dynamic=True))
    p.append(Prop("VaultDoorFace", "door", kind="cyl", axis="X",
                  pos=(face_x - 0.05, hole_y, door_z),
                  size=(v["leafR"] * 2 - 1.0, v["leafR"] * 2 - 1.0, 0.12),
                  color="#232B3D", material="Metal",
                  shadow=True, dynamic=True))
    bolt_r = v["leafR"] - 1.0
    for i in range(5):
        a = math.radians(i * 72 + 36)
        p.append(Prop("VaultBolt_%02d" % (i + 1), "door", kind="ball",
                      pos=(face_x - 0.14,
                           hole_y + math.sin(a) * bolt_r,
                           door_z + math.cos(a) * bolt_r),
                      size=(0.34, 0.34, 0.34), color="#F2DC9A", material="Metal",
                      shadow=True, dynamic=True))
    # Крупный маховик: золотой обод из сегментов, ступица и шесть спиц.
    # Полотно створки тёмное — маховик читается на нём сразу.
    wheel_r = 2.7
    p.append(Prop("VaultWheelHub", "door", kind="cyl", axis="X",
                  pos=(face_x - 0.34, hole_y, door_z),
                  size=(1.5, 1.5, 0.5), color=gold, material="Metal",
                  shadow=True, dynamic=True))
    rim_segments = 8
    for i in range(rim_segments):
        a0 = 2 * math.pi * i / rim_segments
        a1 = 2 * math.pi * (i + 1) / rim_segments
        p.append(Prop("VaultWheelRim_%02d" % (i + 1), "door", kind="beam",
                      pos=(face_x - 0.34,
                           hole_y + math.sin(a0) * wheel_r,
                           door_z + math.cos(a0) * wheel_r),
                      to=(face_x - 0.34,
                          hole_y + math.sin(a1) * wheel_r,
                          door_z + math.cos(a1) * wheel_r),
                      size=(0.32, 0.32, 0), color=gold, material="Metal",
                      shadow=True, dynamic=True))
    for i in range(4):
        a = math.radians(i * 90)
        p.append(Prop("VaultWheelSpoke_%d" % (i + 1), "door", kind="beam",
                      pos=(face_x - 0.42,
                           hole_y + math.sin(a) * 0.75, door_z + math.cos(a) * 0.75),
                      to=(face_x - 0.42,
                          hole_y + math.sin(a) * 2.6, door_z + math.cos(a) * 2.6),
                      size=(0.30, 0.30, 0), color=gold, material="Metal",
                      shadow=True, dynamic=True))

    # ── вертикальная петля створки (статичная) ─────────────────────────
    p.append(Prop("VaultHingePost", "frame", kind="cyl", axis="Y",
                  pos=(leaf_x, hole_y + 0.13, v["hingeZ"]),
                  size=(0.55, 0.55, 7.9), color="#4A5261", material="Metal",
                  shadow=True))
    p.append(Prop("VaultHingeCap", "frame", kind="cyl", axis="Y",
                  pos=(leaf_x, hole_y + 4.1, v["hingeZ"]),
                  size=(0.6, 0.6, 0.4), color=gold, material="Metal", shadow=True))

    # ── манометр на задней стене аннекса ──────────────────────────────
    gx, gy, gz = v["gaugeX"], v["gaugeY"], v["gaugeZ"]
    p.append(Prop("VaultGaugeFrame", "gauge", kind="cyl", axis="Z",
                  pos=(gx, gy, gz + 0.25), size=(6.4, 6.4, 0.18),
                  color=gold_deep, material="Metal", shadow=True))
    p.append(Prop("VaultGaugeDial", "gauge", kind="cyl", axis="Z",
                  pos=(gx, gy, gz + 0.1), size=(5.5, 5.5, 0.14),
                  color="#10141F", material="SmoothPlastic", shadow=True))
    for i, (tx, ty) in enumerate(((0, gy + 2.6), (-2.2, gy - 1.35))):
        p.append(Prop("VaultGaugeTick_%d" % (i + 1), "gauge", kind="block",
                      pos=(gx + tx, ty, gz + 0.03), size=(0.55, 0.18, 0.09),
                      color=steel, material="Neon"))
    p.append(Prop("VaultGaugeNeedle", "gaugeNeedle", kind="beam",
                  pos=(gx, gy, gz - 0.07), to=(gx, gy + 2.4, gz - 0.07),
                  size=(0.2, 0.2, 0), color=PAL["red"], material="Neon",
                  dynamic=True))
    p.append(Prop("VaultGaugeHub", "gaugeNeedle", kind="cyl", axis="Z",
                  pos=(gx, gy, gz - 0.12), size=(0.6, 0.6, 0.22),
                  color=steel, material="Metal", shadow=True, dynamic=True))

    # ── наполнение: золотая куча в дальней части аннекса ───────────────
    #  В просторном зале куча собрана из крупных ступенчатых плит: она
    #  занимает середину зала и читается объёмом, а не плоским ковром.
    pile_x, pile_z = 38.5, 0.0
    for i in range(6):
        w = 6.6 - i * 0.8
        p.append(Prop("VaultGoldLayer_%d" % (i + 1), "fillPile", kind="block",
                      pos=(pile_x, FLOOR_Y + 0.35 + i * 0.7, pile_z),
                      size=(w, 0.7, w * 0.8), color=gold_deep if i % 2 == 0 else gold,
                      material="Metal", shadow=True,
                      reveal=(0, 100, 500, 2000, 8000, 30000)[i]))

    # ── наполнение: тележки с пачками денег ────────────────────────────
    for i, (cx, cz) in enumerate(((34.0, -5.7), (34.0, 6.3), (44.6, 0.0))):
        group = "fillCart%d" % (i + 1)
        reveal = (8000, 30000, 100000)[i]
        p.append(Prop("VaultCartTub_%d" % (i + 1), group, kind="block",
                      pos=(cx, FLOOR_Y + 0.95, cz), size=(2.8, 1.2, 2.0),
                      color=d2, material="Metal", collide=True, shadow=True,
                      reveal=reveal))
        p.append(Prop("VaultCartLoad_%d" % (i + 1), group, kind="block",
                      pos=(cx, FLOOR_Y + 1.8, cz), size=(2.2, 0.5, 1.4),
                      color=gold, material="Metal", shadow=True, reveal=reveal))
        for j, (ox, oz) in enumerate(((-1.1, -0.8), (1.1, -0.8))):
            p.append(Prop("VaultCartWheel_%d_%d" % (i + 1, j + 1), group,
                          kind="cyl", axis="X",
                          pos=(cx + ox, FLOOR_Y + 0.3, cz + oz), size=(0.6, 0.6, 0.3),
                          color=PAL["steelDark"], material="Metal", shadow=True,
                          reveal=reveal))

    # ── наполнение: мешки ──────────────────────────────────────────────
    for i, (bx, bz) in enumerate(((43.0, -6.1), (43.0, -3.7), (37.0, 6.3), (39.6, 6.3))):
        group = "fillBag%d" % (i + 1)
        reveal = (2000, 8000, 30000, 100000)[i]
        p.append(Prop("VaultBag_%d" % (i + 1), group, kind="ball",
                      pos=(bx, FLOOR_Y + 0.75, bz), size=(1.5, 1.5, 1.5),
                      color="#6B5A3A", material="Fabric", shadow=True, reveal=reveal))

    # ── наполнение: пачки купюр на полу ─────────────────────────────────
    for i, (px, pz) in enumerate(((36.6, -6.1), (39.8, -6.1), (33.6, -2.1),
                                  (33.6, 1.1), (44.6, 2.9), (41.6, 6.3))):
        group = "fillPack%d" % (i + 1)
        reveal = (100, 500, 2000, 8000, 30000, 100000)[i]
        p.append(Prop("VaultPack_%d" % (i + 1), group, kind="block",
                      pos=(px, FLOOR_Y + 0.225, pz), size=(1.8, 0.45, 1.1),
                      color="#3E8E68", material="SmoothPlastic", shadow=True,
                      reveal=reveal))

    # ── наполнение: башни купюр (верхние пороги) ───────────────────────
    for i, (tx, tz) in enumerate(((33.8, 3.1), (38.0, -4.5), (44.5, 4.9))):
        group = "fillTower%d" % (i + 1)
        reveal = (300000, 1000000, 3000000)[i]
        for k in range(2):
            p.append(Prop("VaultTower_%d_%d" % (i + 1, k + 1), group, kind="block",
                          pos=(tx, FLOOR_Y + 0.25 + k * 0.5, tz), size=(2.6, 0.5, 1.8),
                          color=gold if k == 2 else "#3E8E68", material="Metal",
                          shadow=True, reveal=reveal))
    return p


def band_ring(prefix, group, cx, cy, cz, radius, count, offset_deg, size,
              color, material, shadow=False):
    """Ободок сосуда кольцом из отдельных сегментов.

    Сплошной тонкий диск внутри стеклянного сосуда читается как уровень
    жидкости (особенно у пустой колбы реактора), поэтому ободок собран из
    коротких цилиндров по окружности: кольцо видно с любой точки, а
    содержимое сосуда остаётся видно насквозь.
    """
    out = []
    for i in range(count):
        a = math.radians(offset_deg + i * 360.0 / count)
        out.append(Prop("%s_%d" % (prefix, i + 1), group, kind="cyl", axis="Y",
                        pos=(cx + math.cos(a) * radius, cy, cz + math.sin(a) * radius),
                        size=size, color=color, material=material, shadow=shadow))
    return out


def research_props():
    p = []
    cyan = PAL["cyan"]
    cyan_deep = PAL["cyanDeep"]
    d1, d2, d3 = PAL["shell1"], PAL["shell2"], PAL["shell3"]

    # ── ПУСТАЯ ФУТУРИСТИЧНАЯ КОЛБА в центре зала ──────────────────────────
    # Стеклянная сфера на пьедестале: горлышко, металлический воротник и
    # неоновая крышка, вокруг — каркас и сканирующая арка. Внутри пусто:
    # ни жидкости, ни спирали — сосуд показывает только форму цеха.
    FZ = 11.0
    p.append(Prop("ResearchFlaskSocket", "socket", kind="cyl", axis="Y", pos=(0, 1.36, FZ),
                  size=(8.0, 8.0, 0.08), color=cyan, material="Neon", transparency=0.55))
    p.append(Prop("ResearchFlaskSocketPlate", "socket", kind="cyl", axis="Y", pos=(0, 1.35, FZ),
                  size=(7.2, 7.2, 0.06), color=d2, material="Metal"))
    p.append(Prop("ResearchFlaskPlinth", "flask", kind="cyl", axis="Y", pos=(0, 1.70, FZ),
                  size=(7.0, 7.0, 0.6), color=d2, material="Metal", collide=True, shadow=True))
    p.append(Prop("ResearchFlaskPlinthRing", "flask", kind="cyl", axis="Y", pos=(0, 2.10, FZ),
                  size=(6.0, 6.0, 0.2), color=cyan, material="Neon"))
    p.append(Prop("ResearchFlaskGlass", "flask", kind="ball", pos=(0, 4.7, FZ),
                  size=(6.4, 6.4, 6.4), color=PAL["glass"], material="Glass", transparency=0.55))
    p.append(Prop("ResearchFlaskNeck", "flask", kind="cyl", axis="Y", pos=(0, 8.6, FZ),
                  size=(2.4, 2.4, 1.4), color=PAL["glass"], material="Glass", transparency=0.4))
    p.append(Prop("ResearchFlaskCollar", "flask", kind="cyl", axis="Y", pos=(0, 9.5, FZ),
                  size=(3.2, 3.2, 0.4), color=PAL["steel"], material="Metal", shadow=True))
    p.append(Prop("ResearchFlaskCap", "flask", kind="cyl", axis="Y", pos=(0, 10.0, FZ),
                  size=(2.0, 2.0, 0.6), color=cyan, material="Neon"))
    # Ободки по контуру сферы — сегментами по окружности: сплошной диск
    # внутри стекла читался бы как уровень жидкости, а колба пустая.
    for k, (by, br) in enumerate(((3.0, 2.80), (6.2, 2.92))):
        p += band_ring("ResearchFlaskBand_%d" % (k + 1), "flask", 0.0, by, FZ, br, 5, 22.5,
                       (0.44, 0.44, 0.3), d3, "Metal", shadow=True)
        p += band_ring("ResearchFlaskBandGlow_%d" % (k + 1), "flask", 0.0, by - 0.22, FZ, br + 0.12,
                       5, 0.0, (0.26, 0.26, 0.12), cyan, "Neon")
    # Каркас вокруг колбы.
    for i in range(4):
        a = math.radians(i * 90 + 45)
        p.append(Prop("ResearchFlaskRail_%d" % (i + 1), "flask", kind="cyl", axis="Y",
                      pos=(math.cos(a) * 3.6, 5.35, FZ + math.sin(a) * 3.3),
                      size=(0.34, 0.34, 7.9), color=PAL["steelDark"], material="Metal", shadow=True))
    # Сканирующая арка вокруг колбы: без неё сосуд выглядит пустым баканом.
    # Арки качаются вокруг своих оснований, фазы зеркальны — левая и правая
    # идут навстречу друг другу, как настоящие сканирующие штанги.
    for sx in (-1, 1):
        arc_motion = motion("sway", axis=(0, 0, 1), pivot=(sx * 4.6, 1.32, FZ),
                            amp=2.6, period=6.2, phase=0.0 if sx < 0 else 0.5)
        p.append(Prop("ResearchFlaskArc_%s" % ("L" if sx < 0 else "R"), "flask", kind="cyl",
                      axis="Y", pos=(sx * 4.6, 5.42, FZ),
                      size=(0.44, 0.44, 8.2), color=PAL["steelDark"], material="Metal",
                      shadow=True, motion=arc_motion))
        p.append(Prop("ResearchFlaskArcGlow_%s" % ("L" if sx < 0 else "R"), "flask", kind="cyl",
                      axis="Y", pos=(sx * 4.6, 5.42, FZ - 0.24),
                      size=(0.2, 0.2, 7.4), color=cyan, material="Neon", motion=arc_motion))

    # ── экран исследования и вывеска ──────────────────────────────────────
    p.append(Prop("ResearchScreen", "screen", pos=(-13.5, 10.2, 15.85), size=(10.0, 4.8, 0.2),
                  color="#0A1420", material="SmoothPlastic", shadow=True,
                  text="RESEARCH LAB\nЗНАНИЙ  0\nПРОГРЕСС  0%", text_color=cyan, text_face="Front"))
    # Полоса прогресса на стене: сервер тянет её слева направо (fill = "X").
    p.append(Prop("ResearchProgress", "screen", pos=(-13.5, 8.2, 15.6), size=(8.4, 0.4, 0.12),
                  color=cyan, material="Neon", fill="X", dynamic=True))
    p.append(Prop("LabWallSign", "screen", pos=(0, 14.1, 15.85), size=(21.0, 2.2, 0.2),
                  color="#0A1420", material="SmoothPlastic", shadow=True,
                  text="ИССЛЕДОВАТЕЛЬСКАЯ ЛАБОРАТОРИЯ", text_color=cyan, text_face="Front"))

    # ── лабораторный стол с микроскопом (западная стена) ──────────────────
    p.append(Prop("BenchTop", "bench", pos=(-19.4, 2.5, -2.0), size=(4.4, 0.3, 8.0),
                  color="#D8E4EE", material="Marble", collide=True, shadow=True))
    p.append(Prop("BenchBase", "bench", pos=(-19.4, 1.85, -2.0), size=(4.0, 1.0, 7.6),
                  color=d2, material="Metal", shadow=True))
    p.append(Prop("BenchGlow", "bench", pos=(-17.1, 2.5, -2.0), size=(0.14, 0.3, 8.0),
                  color=cyan, material="Neon"))
    p.append(Prop("MicroscopeFoot", "bench", pos=(-19.4, 2.8, -4.0), size=(1.6, 0.3, 1.4),
                  color=PAL["steel"], material="Metal", shadow=True))
    p.append(Prop("MicroscopeStand", "bench", kind="cyl", axis="Y", pos=(-19.4, 3.9, -4.0),
                  size=(0.22, 0.22, 2.0), color=d3, material="Metal", shadow=True))
    p.append(Prop("MicroscopeHead", "bench", kind="cyl", axis="X", pos=(-19.4, 4.9, -4.0),
                  size=(0.7, 0.7, 1.5), color=PAL["steel"], material="Metal", shadow=True))
    p.append(Prop("MicroscopeLens", "bench", kind="ball", pos=(-19.4, 4.5, -4.0),
                  size=(0.5, 0.5, 0.5), color=cyan, material="Neon", pulse=0.15))
    for i in range(2):
        p.append(Prop("TestTube_%d" % (i + 1), "bench", kind="cyl", axis="Y",
                      pos=(-19.9 + i * 0.8, 3.35, 0.6), size=(0.42, 0.42, 1.4),
                      color=("#7DE8FF", "#A97DF0", "#5BE39B")[i],
                      material="Glass", transparency=0.25))

    # ── голографические панели-«API» на восточной стене ───────────────────
    for i, z in enumerate((-5.0, 5.0)):
        p.append(Prop("ApiPanel_%d" % (i + 1), "api", pos=(21.6, 5.2, z), size=(0.3, 2.6, 3.6),
                      color="#0A1420", material="SmoothPlastic", shadow=True))
        for k in range(2):
            p.append(Prop("ApiButton_%d_%d" % (i + 1, k + 1), "api", kind="ball",
                          pos=(21.35, 4.4, z - 1.0 + k * 1.0), size=(0.36, 0.36, 0.36),
                          color=cyan if k % 2 == 0 else "#7DE8FF", material="Neon"))
        p.append(Prop("ApiSlider_%d" % (i + 1), "api", pos=(21.4, 6.2, z), size=(0.16, 0.22, 2.4),
                      color=cyan, material="Neon"))
        p.append(Prop("ApiLabel_%d" % (i + 1), "api", pos=(21.5, 7.4, z), size=(0.16, 0.9, 2.4),
                      color="#0A1420", material="SmoothPlastic", shadow=True,
                      text=("ФОРМУЛА", "СИМУЛЯЦИЯ")[i], text_color=cyan, text_face="Left"))

    # ── неоновая разметка пола и «взлётная полоса» ────────────────────────
    p.append(Prop("PathStrip", "floor", pos=(0, 1.34, -5.0), size=(6.4, 0.04, 20.0),
                  color="#1E2C40", material="SmoothPlastic", allow_door=True))
    for sx in (-1, 1):
        p.append(Prop("PathEdge_%s" % ("L" if sx < 0 else "R"), "floor",
                      pos=(sx * 3.5, 1.36, -5.0), size=(0.2, 0.06, 20.0),
                      color=cyan, material="Neon", allow_door=True))
    for i in range(3):
        z = -13.0 + i * 4.0
        p.append(Prop("PathDash_%d" % (i + 1), "floor", pos=(0, 1.37, z), size=(0.2, 0.06, 1.8),
                      color=cyan, material="Neon", allow_door=True))

    # ── кабельные лотки и спуски к станциям ───────────────────────────────
    p.append(Prop("CableTrayW", "cable", pos=(-21.4, 13.6, 0.0), size=(0.5, 0.4, 30.0),
                  color=d1, material="Metal", shadow=True))
    p.append(Prop("CableTrayE", "cable", pos=(21.4, 13.6, 0.0), size=(0.5, 0.4, 30.0),
                  color=d1, material="Metal", shadow=True))
    p.append(Prop("CableTrayGlowW", "cable", pos=(-21.4, 13.35, 0.0), size=(0.3, 0.12, 29.0),
                  color=cyan, material="Neon"))
    p.append(Prop("CableTrayGlowE", "cable", pos=(21.4, 13.35, 0.0), size=(0.3, 0.12, 29.0),
                  color=cyan, material="Neon"))
    # Спуски кабеля к слотам убраны: неоновые «жилы» больше не висят
    # в воздухе — их место заняли подвесные светильники (research_dressing).

    # ── голографические консоли над открытыми местами ─────────────────────
    for i, (x, z) in enumerate(((-10.5, -11.6), (-10.5, -5.8))):
        p.append(Prop("StationDesk_%d" % (i + 1), "station", pos=(x, 3.6, z),
                      size=(2.6, 0.3, 2.0), color=d2, material="Metal", shadow=True))
        p.append(Prop("StationScreen_%d" % (i + 1), "station", pos=(x, 4.7, z),
                      size=(2.4, 1.7, 0.12), color="#0A1420", material="SmoothPlastic", shadow=True,
                      text=("УРОВЕНЬ 1", "УРОВЕНЬ 2", "УРОВЕНЬ 3")[i], text_color=cyan,
                      text_face="Front"))
        p.append(Prop("StationBeam_%d" % (i + 1), "station", kind="cyl", axis="Y",
                      pos=(x, 3.05, z), size=(0.5, 0.5, 0.6), color=cyan, material="Neon",
                      transparency=0.75))

    # ── обстановка зала: шкаф, центрифуга, манипулятор, инкубатор ────────
    p += research_dressing()

    return p


# ════════════════════════════════════════════════════════════════════════════
#  ЦЕХ «БИОЛАБОРАТОРИЯ / БАШНЯ ДНК» (Igra: Pet Upgrade Lab)
# ════════════════════════════════════════════════════════════════════════════


def upgrade_props():
    p = []
    violet = PAL["violet"]
    violet_deep = PAL["violetDeep"]
    cyan = PAL["cyan"]
    d1, d2, d3 = PAL["shell1"], PAL["shell2"], PAL["shell3"]

    # ── КОЛБА ЗНАНИЙ в центре зала ────────────────────────────────────────
    # Широкая круглая стеклянная колба: цилиндрическое тело со сферическим
    # куполом, без узкого горлышка. Фиолетовая жидкость в ней наполняется
    # снизу вверх (fill = "Y"): сервер ведёт её размер от накопленных очков
    # знаний, 0 % → 100 %.
    RZ = 11.0
    p.append(Prop("UpgradeFlaskPlinth", "flask", kind="cyl", axis="Y", pos=(0, 1.85, RZ),
                  size=(8.0, 8.0, 1.0), color=d2, material="Metal", collide=True, shadow=True))
    p.append(Prop("UpgradeFlaskPlinthRing", "flask", kind="cyl", axis="Y", pos=(0, 2.45, RZ),
                  size=(7.0, 7.0, 0.2), color=violet, material="Neon"))
    p.append(Prop("UpgradeFlaskBody", "flask", kind="cyl", axis="Y", pos=(0, 5.15, RZ),
                  size=(7.4, 7.4, 5.6), color=PAL["glass"], material="Glass", transparency=0.42))
    p.append(Prop("UpgradeFlaskDome", "flask", kind="ball", pos=(0, 7.95, RZ),
                  size=(7.4, 7.4, 7.4), color=PAL["glass"], material="Glass", transparency=0.42))
    p.append(Prop("UpgradeFlaskOrb", "flask", kind="ball", pos=(0, 11.25, RZ),
                  size=(1.9, 1.9, 1.9), color=violet, material="Neon",
                  motion=motion("wave", vec=(0, 1, 0), amp=0.45, period=3.4, phase=0.2)))
    # Ободок на стыке корпуса и купола — кольцо из сегментов по окружности:
    # сплошной диск внутри стекла читался бы как уровень жидкости.
    p += band_ring("UpgradeFlaskBand", "flask", 0.0, 7.80, RZ, 3.82, 5, 22.5,
                   (0.5, 0.5, 0.34), PAL["steel"], "Metal", shadow=True)
    p += band_ring("UpgradeFlaskBandGlow", "flask", 0.0, 7.58, RZ, 3.94, 5, 0.0,
                   (0.3, 0.3, 0.12), violet, "Neon")
    # Засечки уровня 25 / 50 / 75 % на корпусе колбы.
    for i, frac in enumerate((0.25,)):
        p.append(Prop("UpgradeFlaskTick_%d" % (i + 1), "flask", kind="block",
                      pos=(3.95, 2.50 + 5.30 * frac, RZ), size=(0.55, 0.14, 0.55),
                      color="#E3CBFF", material="Neon"))
    # Жидкость: сервер тянет её размер снизу вверх по мере роста знаний.
    p.append(Prop("UpgradeFlaskLiquid", "flask", kind="cyl", axis="Y", pos=(0, 5.15, RZ),
                  size=(6.2, 6.2, 5.30), color=violet, material="Neon", transparency=0.15,
                  fill="Y", dynamic=True))
    # Мениск: тонкий диск, который едет по поверхности жидкости.
    p.append(Prop("UpgradeFlaskMeniscus", "flask", kind="cyl", axis="Y", pos=(0, 5.15, RZ),
                  size=(6.6, 6.6, 0.16), color="#E3CBFF", material="Neon", dynamic=True))

    # ── экран биолаборатории ───────────────────────────────────────────────
    p.append(Prop("BioScreen", "screen", pos=(12.0, 9.6, 15.85), size=(8.4, 4.4, 0.2),
                  color="#120A1F", material="SmoothPlastic", shadow=True,
                  text="ЭВОЛЮЦИЯ\nРЕДКОСТЬ\n0%", text_color=violet, text_face="Front"))
    p.append(Prop("BioWallSign", "screen", pos=(-12.0, 12.6, 15.85), size=(15.0, 2.2, 0.2),
                  color="#120A1F", material="SmoothPlastic", shadow=True,
                  text="БИОЛАБОРАТОРИЯ", text_color=violet, text_face="Front"))

    # ── котёл и шланги (западная стена) ────────────────────────────────────
    p.append(Prop("BoilerBody", "boiler", kind="cyl", axis="Y", pos=(-18.6, 3.52, -8.0),
                  size=(4.0, 4.0, 4.4), color=d2, material="Metal", collide=True, shadow=True))
    p.append(Prop("BoilerCap", "boiler", kind="cyl", axis="Y", pos=(-18.6, 6.0, -8.0),
                  size=(3.4, 3.4, 0.5), color=PAL["steel"], material="Metal", shadow=True))
    p.append(Prop("BoilerStack", "boiler", kind="cyl", axis="Y", pos=(-18.6, 7.45, -8.0),
                  size=(0.9, 0.9, 2.4), color=d1, material="Metal", shadow=True))
    p.append(Prop("BoilerGauge", "boiler", kind="cyl", axis="X", pos=(-16.4, 4.2, -8.0),
                  size=(1.3, 1.3, 0.2), color="#E3E8E9", material="Metal", shadow=True))
    p.append(Prop("BoilerHose", "boiler", kind="beam", pos=(-17.6, 2.4, -9.4),
                  to=(-16.2, 4.6, -9.4), size=(0.3, 0.3, 0), color=violet_deep, material="SmoothPlastic"))
    p.append(Prop("BoilerVent", "boiler", kind="cyl", axis="Y", pos=(-18.6, 1.52, -8.0),
                  size=(4.6, 4.6, 0.4), color=d1, material="Metal", shadow=True))

    # ── пульт сканирования (восточная стена) ───────────────────────────────
    p.append(Prop("ConsoleBody", "console", pos=(18.6, 2.45, -2.0), size=(3.0, 2.2, 5.0),
                  color=d2, material="Metal", collide=True, shadow=True))
    p.append(Prop("ConsoleTop", "console", pos=(18.6, 3.6, -2.0), size=(3.2, 0.3, 5.2),
                  color=d3, material="Metal", shadow=True))
    p.append(Prop("ConsoleScreen", "console", pos=(16.9, 4.9, -2.0), size=(0.16, 1.8, 3.4),
                  color="#120A1F", material="SmoothPlastic", shadow=True,
                  text="СКАНИРОВАНИЕ\nДНК  100%", text_color=violet, text_face="Left"))
    p.append(Prop("ConsoleStrip", "console", pos=(16.95, 3.75, -2.0), size=(0.14, 0.2, 4.4),
                  color=violet, material="Neon"))
    for i in range(1):
        p.append(Prop("ConsoleButton_%d" % (i + 1), "console", kind="ball",
                      pos=(16.9, 3.9, -3.4 + i * 1.4), size=(0.34, 0.34, 0.34),
                      color=violet if i % 2 == 0 else PAL["green"], material="Neon",
                      motion=motion("blink", amp=0.3, period=1.4, phase=0.0)))

    # ── неоновая разметка пола ─────────────────────────────────────────────
    for sx in (-1, 1):
        p.append(Prop("RunwayLine_%s" % ("L" if sx < 0 else "R"), "floor",
                      pos=(sx * 4.0, 1.35, -4.0), size=(0.22, 0.06, 18.0),
                      color=violet, material="Neon", allow_door=True))
    for i in range(3):
        z = -12.0 + i * 4.0
        p.append(Prop("RunwayDash_%d" % (i + 1), "floor", pos=(0, 1.35, z), size=(0.22, 0.06, 1.8),
                      color=violet, material="Neon", allow_door=True))

    # ── кабельные лотки и спуски ───────────────────────────────────────────
    p.append(Prop("CableTrayW", "cable", pos=(-20.4, 14.6, 0.0), size=(0.5, 0.4, 30.0),
                  color=d1, material="Metal", shadow=True))
    p.append(Prop("CableTrayE", "cable", pos=(20.4, 14.6, 0.0), size=(0.5, 0.4, 30.0),
                  color=d1, material="Metal", shadow=True))
    p.append(Prop("CableTrayGlowW", "cable", pos=(-20.4, 14.35, 0.0), size=(0.3, 0.12, 29.0),
                  color=violet, material="Neon"))
    p.append(Prop("CableTrayGlowE", "cable", pos=(20.4, 14.35, 0.0), size=(0.3, 0.12, 29.0),
                  color=violet, material="Neon"))
    for i, (sx, z) in enumerate(((-1, -11.6), (-1, -5.8), (-1, 0.0), (-1, 5.8), (-1, 11.6),
                                 (1, -11.6), (1, -5.8), (1, 0.0), (1, 5.8), (1, 11.6))):
        # Спуски кабеля к слотам убраны: неоновые «жилы» больше не висят
        # в воздухе — их место заняли подвесные светильники (upgrade_dressing).
        pass

    # ── обстановка зала: спираль ДНК, сепаратор, криокамера, манипулятор ──
    p += upgrade_dressing()

    return p


# ════════════════════════════════════════════════════════════════════════════
#  ОБСТАНОВКА ИНТЕРЬЕРОВ: мебель, оборудование, механизмы и декор
#
#  Главное правило: ничего не висит в воздухе. Подвесные светильники идут
#  от потолочных планок, полки и трубы — от стен, мебель и механизмы стоят
#  на полу. Неоновые «жилы», которые раньше болтались в пустоте, заменены
#  предметами обстановки по теме цеха.
#
#  У каждого предмета своя группа аудита: детали внутри одного предмета
#  могут соприкасаться (стол и его ножка), но разные предметы — нет.
# ════════════════════════════════════════════════════════════════════════════


def add_pendant(props, prefix, group, x, z, ceil_y, accent, shade, drop=3.8):
    """Подвесной светильник: штанга от потолочной планки, плафон, неон.

    v6.2.3 «ceiling-mounted decor»: потолочный декор статичен — штанга
    крепится к потолочной планке (rod_top = ceil_y), анимации нет; все три
    детали помечаются mount="ceiling", чтобы сервер выдал им CeilingMount,
    а аудит следил за неподвижностью (MountTopY).
    """
    shade_y = ceil_y - drop
    rod_top = ceil_y
    rod_bottom = shade_y + 0.4
    props.append(Prop(prefix + "_Rod", group, kind="cyl", axis="Y",
                      pos=(x, (rod_top + rod_bottom) / 2, z),
                      size=(0.18, 0.18, rod_top - rod_bottom),
                      color=PAL["steelDark"], material="Metal", shadow=True,
                      mount="ceiling"))
    props.append(Prop(prefix + "_Shade", group, kind="cyl", axis="Y",
                      pos=(x, shade_y, z), size=(3.0, 3.0, 0.8),
                      color=shade, material="Metal", shadow=True, mount="ceiling"))
    props.append(Prop(prefix + "_Glow", group, kind="cyl", axis="Y",
                      pos=(x, shade_y - 0.52, z), size=(2.3, 2.3, 0.14),
                      color=accent, material="Neon", mount="ceiling"))


def add_pot_plant(props, prefix, group, x, z, leaf, base_y=None):
    """Пальма в кадке: кадка, ствол и два листа."""
    F = FLOOR_Y if base_y is None else base_y
    props.append(Prop(prefix + "_Pot", group, kind="cyl", axis="Y",
                      pos=(x, F + 0.8, z), size=(1.8, 1.8, 1.6),
                      color=PAL["shell2"], material="Metal", collide=True, shadow=True))
    props.append(Prop(prefix + "_Trunk", group, kind="cyl", axis="Y",
                      pos=(x, F + 2.2, z), size=(0.4, 0.4, 1.2),
                      color=PAL["steelDark"], material="Wood", shadow=True))
    props.append(Prop(prefix + "_Leaf_A", group, kind="beam",
                      pos=(x, F + 2.7, z), to=(x - 1.5, F + 4.0, z - 0.9),
                      size=(0.5, 0.16, 0), color=leaf, material="Grass"))


def add_wall_pipes(props, prefix, group, x, z0, z1, y, color, deep):
    """Трубы вдоль стены: две нитки и хомуты."""
    props.append(Prop(prefix + "_Main", group, kind="beam",
                      pos=(x, y, z0), to=(x, y, z1), size=(0.5, 0.5),
                      color=PAL["steelDark"], material="Metal", shadow=True))
    props.append(Prop(prefix + "_Second", group, kind="beam",
                      pos=(x, y - 1.3, z0), to=(x, y - 1.3, z1), size=(0.34, 0.34),
                      color=deep, material="SmoothPlastic", shadow=True))
    n = 3
    for i in range(n):
        z = z0 + (z1 - z0) * (i + 0.5) / n
        props.append(Prop(prefix + "_Clamp_%d" % (i + 1), group,
                          pos=(x, y - 0.65, z), size=(0.5, 2.0, 0.5),
                          color=PAL["shell3"], material="Metal", shadow=True))


def add_chair(props, prefix, group, x, z, accent, back_at=-0.6):
    """Офисное кресло: пятка, стойка, сиденье, спинка."""
    F = FLOOR_Y
    props.append(Prop(prefix + "_Base", group, kind="cyl", axis="Y",
                      pos=(x, F + 0.08, z), size=(1.4, 1.4, 0.16),
                      color=PAL["steelDark"], material="Metal", shadow=True))
    props.append(Prop(prefix + "_Post", group, kind="cyl", axis="Y",
                      pos=(x, F + 0.47, z), size=(0.3, 0.3, 0.94),
                      color=PAL["steel"], material="Metal", shadow=True))
    props.append(Prop(prefix + "_Seat", group,
                      pos=(x, F + 1.05, z), size=(1.4, 0.22, 1.4),
                      color=PAL["shell2"], material="SmoothPlastic", shadow=True))
    props.append(Prop(prefix + "_Back", group,
                      pos=(x, F + 1.75, z + back_at), size=(1.4, 1.4, 0.2),
                      color=accent, material="SmoothPlastic", shadow=True))


# ════════════════════════════════════════════════════════════════════════════
#  БАНК: кассовая стойка, диван клиента, сейф, слитки, пальмы, лампы
# ════════════════════════════════════════════════════════════════════════════


def money_dressing():
    p = []
    gold = PAL["gold"]
    gold_deep = PAL["goldDeep"]
    d2, d3 = PAL["shell2"], PAL["shell3"]
    F = FLOOR_Y
    CEIL = 16.32          # низ потолочных планок
    STRIP = 16.18         # низ световых полос (z = −7, 0, 7)

    # ── подвесные светильники: штанга от потолочной планки ────────────────
    #    v6.2.3: светильники статичны и прикреплены штангой к потолочной
    #    планке (mount="ceiling") — анимации sway у потолочного декора нет.
    for i, (x, z) in enumerate(((-10.5, -10.5), (10.5, -10.5), (-10.5, 3.5),
                                (10.5, 3.5))):
        add_pendant(p, "MoneyPendant_%d" % (i + 1), "pendant", x, z, CEIL, gold, d3)

    # ── кассовая стойка у восточной стены ─────────────────────────────────
    g = "teller"
    p.append(Prop("MoneyTellerFront", g, pos=(15.6, F + 1.0, 0.0), size=(0.4, 2.0, 7.0),
                  color=d2, material="Metal", collide=True, shadow=True))
    p.append(Prop("MoneyTellerTop", g, pos=(17.0, F + 2.12, 0.0), size=(3.2, 0.24, 7.4),
                  color=PAL["shell3"], material="Marble", collide=True, shadow=True))
    p.append(Prop("MoneyTellerSide_L", g, pos=(17.0, F + 1.0, -3.5), size=(3.2, 2.0, 0.4),
                  color=d2, material="Metal", shadow=True))
    p.append(Prop("MoneyTellerSide_R", g, pos=(17.0, F + 1.0, 3.5), size=(3.2, 2.0, 0.4),
                  color=d2, material="Metal", shadow=True))
    p.append(Prop("MoneyTellerGlow", g, pos=(15.35, F + 1.9, 0.0), size=(0.12, 0.16, 6.6),
                  color=gold, material="Neon"))
    p.append(Prop("MoneyTellerMonitor", g, pos=(18.2, F + 3.3, -1.4), size=(0.16, 1.5, 2.0),
                  color="#0C1A22", material="SmoothPlastic", shadow=True,
                  text="БАЛАНС\n12 480", text_color=gold, text_face="Left"))
    p.append(Prop("MoneyTellerMonitorStand", g, pos=(18.2, F + 2.45, -1.4), size=(0.5, 0.5, 0.9),
                  color=PAL["steelDark"], material="Metal", shadow=True))
    p.append(Prop("MoneyTellerBell", g, kind="cyl", axis="Y", pos=(16.4, F + 2.62, 1.6),
                  size=(0.6, 0.6, 0.4), color=gold, material="Metal", shadow=True))
    p.append(Prop("MoneyTellerCoins", g, kind="cyl", axis="Y", pos=(16.4, F + 2.49, 2.6),
                  size=(1.1, 1.1, 0.5), color=gold, material="Metal", shadow=True))

    # ── диван клиента и столик у прохода ──────────────────────────────────
    g = "lounge"
    p.append(Prop("MoneySofaBase", g, pos=(-6.0, F + 0.35, 6.0), size=(2.6, 0.7, 5.4),
                  color=d2, material="SmoothPlastic", collide=True, shadow=True))
    p.append(Prop("MoneySofaSeat", g, pos=(-6.0, F + 0.85, 6.0), size=(2.2, 0.3, 4.8),
                  color=PAL["shell1"], material="Fabric", shadow=True))
    p.append(Prop("MoneySofaBack", g, pos=(-7.05, F + 1.35, 6.0), size=(0.5, 2.4, 5.4),
                  color=gold_deep, material="Fabric", shadow=True))
    p.append(Prop("MoneySofaArm_L", g, pos=(-6.0, F + 1.1, 3.45), size=(2.6, 1.6, 0.5),
                  color=d2, material="SmoothPlastic", shadow=True))
    p.append(Prop("MoneySofaArm_R", g, pos=(-6.0, F + 1.1, 8.55), size=(2.6, 1.6, 0.5),
                  color=d2, material="SmoothPlastic", shadow=True))
    p.append(Prop("MoneyCushion_1", g, pos=(-6.2, F + 1.2, 4.6), size=(1.6, 0.5, 1.4),
                  color=gold, material="Fabric", shadow=True))
    p.append(Prop("MoneyTableTop", g, pos=(-6.0, F + 0.82, 11.2), size=(2.2, 0.16, 1.8),
                  color=PAL["shell3"], material="Marble", shadow=True))
    p.append(Prop("MoneyTableLeg", g, pos=(-6.0, F + 0.38, 11.2), size=(0.6, 0.76, 0.6),
                  color=PAL["steelDark"], material="Metal", shadow=True))
    p.append(Prop("MoneyTableLamp", g, kind="cyl", axis="Y", pos=(-6.0, F + 1.1, 11.2),
                  size=(0.7, 0.7, 0.3), color=gold, material="Neon"))

    # ── пальмы в кадках ───────────────────────────────────────────────────
    #    Пальмы стоят зеркально по обе стороны оси зала: восточная — у кассовой
    #    стойки, западная — напротив неё, симметрично оси прохода.
    add_pot_plant(p, "MoneyPalm_A", "plant", 15.0, 8.0, "#3E7A3A")
    add_pot_plant(p, "MoneyPalm_B", "plant", -15.0, 8.0, "#3E7A3A")

    # ── стена слитков на задней стене ─────────────────────────────────────
    g = "bullion"
    p.append(Prop("MoneyBullionBack", g, pos=(6.0, 6.6, 15.98), size=(6.4, 4.6, 0.24),
                  color="#10141F", material="SmoothPlastic", shadow=True))
    p.append(Prop("MoneyBullionShelf_1", g, pos=(6.0, 5.0, 15.6), size=(6.0, 0.18, 1.0),
                  color=gold_deep, material="Metal", shadow=True))
    for row, (yy, x0) in enumerate(((5.45, 4.5),)):
        for i, dx in enumerate((0.0, 2.5)):
            p.append(Prop("MoneyBullionBar_%d_%d" % (row + 1, i + 1), g,
                          pos=(x0 + dx, yy, 15.6), size=(1.3, 0.55, 0.8),
                          color=gold, material="Metal", shadow=True,
                          motion=motion("travel", vec=(1, 0, 0), amp=2.0, period=6.0,
                                        phase=0.25 * i)))

    # ── табло курса валют ─────────────────────────────────────────────────
    g = "fx"
    p.append(Prop("MoneyFxBoard", g, pos=(13.5, 10.4, 15.98), size=(6.6, 4.0, 0.24),
                  color="#10141F", material="SmoothPlastic", shadow=True,
                  text="КУРС ВАЛЮТ\n₿ 120 000\n₽ 90 000\n¥ 45 000",
                  text_color=gold, text_face="Front"))
    p.append(Prop("MoneyFxFrame", g, pos=(13.5, 10.4, 15.84), size=(7.2, 4.6, 0.16),
                  color=gold_deep, material="Metal", shadow=True))

    # ── подвесная вывеска «БАНК» над проходом ─────────────────────────────
    #    Вывеска и её штанги качаются как одно целое вокруг точки подвеса
    #    на потолочной планке.
    # v6.2.3: вывеска статична (mount="ceiling"), штанги уже держат её
    # под световой полосой — новые подвесы не нужны.
    g = "sign"
    p.append(Prop("MoneyHangingSign", g, pos=(0, 11.6, 0), size=(7.0, 1.4, 0.3),
                  color="#10141F", material="SmoothPlastic", shadow=True,
                  text="БАНК", text_color=gold, text_face="Front", mount="ceiling"))
    for i, sx in enumerate((-2.6, 2.6)):
        p.append(Prop("MoneyHangingRod_%d" % (i + 1), g, kind="cyl", axis="Y",
                      pos=(sx, (12.3 + STRIP) / 2, 0), size=(0.16, 0.16, STRIP - 12.3),
                      color=PAL["steelDark"], material="Metal", shadow=True,
                      mount="ceiling"))

    # ── сейф у северной стены ─────────────────────────────────────────────
    g = "safe"
    p.append(Prop("MoneySafeBody", g, pos=(18.4, F + 1.6, 15.0), size=(2.8, 3.2, 2.2),
                  color=d2, material="Metal", collide=True, shadow=True))
    p.append(Prop("MoneySafeDoor", g, pos=(18.4, F + 1.5, 13.82), size=(2.4, 2.8, 0.2),
                  color=PAL["steel"], material="Metal", shadow=True))
    p.append(Prop("MoneySafeDial", g, kind="cyl", axis="Z", pos=(17.6, F + 1.7, 13.68),
                  size=(0.8, 0.8, 0.24), color=gold, material="Metal", shadow=True))
    p.append(Prop("MoneySafeHandle", g, kind="beam",
                  pos=(19.3, F + 0.9, 13.7), to=(19.3, F + 2.1, 13.7),
                  size=(0.18, 0.18, 0), color=gold, material="Metal", shadow=True))

    # ── ящик с пачками денег ──────────────────────────────────────────────
    g = "crate"
    p.append(Prop("MoneyCrate", g, pos=(16.0, F + 0.8, -10.5), size=(2.6, 1.6, 2.2),
                  color=d2, material="Wood", collide=True, shadow=True))
    for i, dx in enumerate((-0.8,)):
        p.append(Prop("MoneyCrateBundle_%d" % (i + 1), g,
                      pos=(16.0 + dx, F + 1.9, -10.5), size=(0.7, 0.6, 1.4),
                      color=gold, material="SmoothPlastic", shadow=True))

    # ── кресло оператора у счётной машины ────────────────────────────────
    add_chair(p, "MoneyOperatorChair", "chair", -15.6, -13.6, gold_deep, back_at=-0.7)

    return p


# ════════════════════════════════════════════════════════════════════════════
#  ЛАБОРАТОРИЯ: вытяжной шкаф, центрифуга, манипулятор, стеллажи, инкубатор
# ════════════════════════════════════════════════════════════════════════════


def research_dressing():
    p = []
    cyan = PAL["cyan"]
    cyan_deep = PAL["cyanDeep"]
    d2, d3 = PAL["shell2"], PAL["shell3"]
    F = FLOOR_Y
    CEIL = 15.32          # низ потолочных планок

    # ── подвесные светильники над проходом ───────────────────────────────
    for i, (x, z) in enumerate(((-10.5, -10.5), (10.5, -10.5), (-10.5, 3.5),
                                (10.5, 3.5))):
        add_pendant(p, "ResearchPendant_%d" % (i + 1), "pendant", x, z, CEIL, cyan, d3)

    # ── стеллаж с реактивами вдоль западной стены ─────────────────────────
    g = "shelf"
    for i, z in enumerate((4.0, 13.0)):
        p.append(Prop("ResearchShelfPost_%d" % (i + 1), g, kind="beam",
                      # v6.2.4: −21.75 — узел сетки 0.25 (со снапом −21.9
                      # уходил за внутреннюю грань стены на 0.08)
                      pos=(-21.75, F, z), to=(-21.75, 9.0, z),
                      size=(0.4, 0.4, 0), color=PAL["steelDark"], material="Metal", shadow=True))
    for i, yy in enumerate((3.6, 5.6)):
        p.append(Prop("ResearchShelfBoard_%d" % (i + 1), g,
                      pos=(-21.0, yy, 8.5), size=(1.6, 0.16, 9.0),
                      color=d3, material="Metal", shadow=True))
    for i, (zz, yy) in enumerate(((5.5, 3.6), (8.5, 3.6))):
        p.append(Prop("ResearchShelfJar_%d" % (i + 1), g, kind="cyl", axis="Y",
                      pos=(-20.9, yy + 0.55, zz), size=(0.5, 0.5, 1.0),
                      color=PAL["glass"], material="Glass", transparency=0.25))
        p.append(Prop("ResearchShelfJarCap_%d" % (i + 1), g, kind="cyl", axis="Y",
                      pos=(-20.9, yy + 1.12, zz), size=(0.34, 0.34, 0.14),
                      color=cyan, material="Neon"))

    # ── вытяжной шкаф у западной стены ────────────────────────────────────
    g = "hood"
    p.append(Prop("ResearchHoodBody", g, pos=(-21.0, F + 2.1, -10.0), size=(2.0, 4.2, 4.0),
                  color=d2, material="Metal", collide=True, shadow=True))
    p.append(Prop("ResearchHoodSash", g, pos=(-19.9, F + 2.9, -10.0), size=(0.14, 1.6, 3.4),
                  color=PAL["glass"], material="Glass", transparency=0.35))
    p.append(Prop("ResearchHoodLamp", g, pos=(-19.88, F + 3.9, -10.0), size=(0.1, 0.12, 3.2),
                  color=cyan, material="Neon",
                  motion=motion("blink", amp=0.4, period=2.2, phase=0.0)))
    p.append(Prop("ResearchHoodDuct", g, kind="cyl", axis="Y", pos=(-20.4, 10.41, -10.0),
                  size=(1.2, 1.2, 9.82), color=PAL["shell1"], material="Metal", shadow=True))
    for i, dz in enumerate((-0.9,)):
        p.append(Prop("ResearchHoodFlask_%d" % (i + 1), g, kind="cyl", axis="Y",
                      pos=(-20.6, F + 0.55, -10.0 + dz), size=(0.6, 0.6, 1.1),
                      color=PAL["glass"], material="Glass", transparency=0.25))

    # ── центрифуга ────────────────────────────────────────────────────────
    g = "centrifuge"
    p.append(Prop("ResearchCentrifugeCabinet", g, pos=(17.6, F + 0.9, -10.0), size=(2.6, 1.8, 2.6),
                  color=d2, material="Metal", collide=True, shadow=True))
    p.append(Prop("ResearchCentrifugeDrum", g, kind="cyl", axis="Y",
                  pos=(17.6, F + 2.1, -10.0), size=(2.2, 2.2, 0.7),
                  color=PAL["steel"], material="Metal", shadow=True))
    p.append(Prop("ResearchCentrifugeLid", g, kind="cyl", axis="Y",
                  pos=(17.6, F + 2.62, -10.0), size=(2.4, 2.4, 0.3),
                  color=PAL["glass"], material="Glass", transparency=0.4))
    p.append(Prop("ResearchCentrifugePanel", g, pos=(16.25, F + 1.2, -10.0), size=(0.14, 1.2, 2.0),
                  color="#0A1420", material="SmoothPlastic", shadow=True,
                  text="ЦЕНТРИФУГА\n1200 об/мин", text_color=cyan, text_face="Left"))
    p.append(Prop("ResearchCentrifugeGlow", g, pos=(16.3, F + 1.95, -10.0), size=(0.1, 0.12, 1.8),
                  color=cyan, material="Neon"))
    for i in range(3):
        a = math.radians(45 + i * 120)
        p.append(Prop("ResearchCentrifugeTube_%d" % (i + 1), g, kind="cyl", axis="Y",
                      pos=(17.6 + math.cos(a) * 0.85, F + 2.62, -10.0 + math.sin(a) * 0.85),
                      size=(0.34, 0.34, 0.6), color=cyan, material="Neon",
                      motion=motion("orbit", axis=(0, 1, 0), pivot=(17.6, F + 2.62, -10.0),
                                    period=2.6, phase=i / 3.0)))

    # ── робот-манипулятор ─────────────────────────────────────────────────
    #    Стрела и захват качаются вокруг основания манипулятора: детали
    #    делят общую точку опоры, поэтому рука двигается как одно звено.
    g = "arm"
    p.append(Prop("ResearchArmBase", g, kind="cyl", axis="Y", pos=(16.5, F + 0.6, 6.0),
                  size=(2.2, 2.2, 1.2), color=d2, material="Metal", collide=True, shadow=True))
    p.append(Prop("ResearchArmColumn", g, kind="cyl", axis="Y", pos=(16.5, F + 1.8, 6.0),
                  size=(0.8, 0.8, 1.4), color=PAL["steel"], material="Metal", shadow=True))
    arm_motion = motion("sway", axis=(0, 0, 1), pivot=(16.5, F + 0.6, 6.0),
                        amp=11.0, period=4.6, phase=0.0)
    p.append(Prop("ResearchArmUpper", g, kind="beam", pos=(16.5, 3.9, 6.0), to=(18.0, 5.8, 5.0),
                  size=(0.55, 0.55, 0), color=PAL["steel"], material="Metal", shadow=True,
                  motion=arm_motion))
    p.append(Prop("ResearchArmFore", g, kind="beam", pos=(18.0, 5.8, 5.0), to=(16.6, 6.9, 3.9),
                  size=(0.45, 0.45, 0), color=PAL["steel"], material="Metal", shadow=True,
                  motion=arm_motion))
    p.append(Prop("ResearchArmGripper", g, pos=(16.4, 7.0, 3.7), size=(0.7, 0.7, 0.7),
                  color=PAL["shell3"], material="Metal", shadow=True, motion=arm_motion))
    p.append(Prop("ResearchArmGlow", g, kind="ball", pos=(16.4, 7.0, 3.7),
                  size=(0.4, 0.4, 0.4), color=cyan, material="Neon", pulse=0.2,
                  motion=arm_motion))

    # ── лабораторный стол у восточной стены ───────────────────────────────
    g = "table"
    p.append(Prop("ResearchTableTop", g, pos=(17.0, F + 1.3, 12.0), size=(3.0, 0.2, 4.4),
                  color="#D8E4EE", material="Marble", collide=True, shadow=True))
    for i, z in enumerate((10.2,)):
        p.append(Prop("ResearchTableLeg_%d" % (i + 1), g, pos=(17.0, F + 0.65, z),
                      size=(2.6, 1.3, 0.4), color=d2, material="Metal", shadow=True))
    p.append(Prop("ResearchTableDevice", g, pos=(17.0, F + 1.9, 12.0), size=(1.8, 1.0, 1.8),
                  color=d3, material="Metal", shadow=True))
    p.append(Prop("ResearchTableScreen", g, pos=(16.0, F + 2.3, 12.0), size=(0.14, 1.3, 1.6),
                  color="#0A1420", material="SmoothPlastic", shadow=True,
                  text="АНАЛИЗ\nСПЕКТР", text_color=cyan, text_face="Left"))

    # ── доска с формулами на задней стене ────────────────────────────────
    g = "formula"
    p.append(Prop("ResearchFormulaBoard", g, pos=(6.5, 7.4, 15.98), size=(7.0, 4.4, 0.24),
                  color="#E8F4FB", material="SmoothPlastic", shadow=True,
                  text="E = mc²\nΔG = ΔH − TΔS\n[H₂O] = 1", text_color="#123A52",
                  text_face="Front"))

    # ── инкубатор у задней стены ──────────────────────────────────────────
    g = "incubator"
    p.append(Prop("ResearchIncubatorBody", g, pos=(17.0, F + 1.9, 15.3), size=(3.0, 3.8, 1.6),
                  color=d2, material="Metal", collide=True, shadow=True))
    p.append(Prop("ResearchIncubatorGlass", g, pos=(17.0, F + 1.9, 14.45), size=(2.6, 3.2, 0.12),
                  color=PAL["glass"], material="Glass", transparency=0.35))
    p.append(Prop("ResearchIncubatorShelf", g, pos=(17.0, F + 1.1, 15.3), size=(2.6, 0.12, 1.4),
                  color=PAL["steelDark"], material="Metal", shadow=True))
    for i, x in enumerate((16.5,)):
        p.append(Prop("ResearchIncubatorEgg_%d" % (i + 1), g, kind="ball",
                      pos=(x, F + 1.6, 15.0), size=(1.0, 1.0, 1.0),
                      color=cyan, material="Neon", pulse=0.15,
                      motion=motion("blink", amp=0.3, period=1.6, phase=0.0)))

    # ── табуреты у лабораторного стола ────────────────────────────────────
    for i, z in enumerate((-4.0,)):
        p.append(Prop("ResearchStoolSeat_%d" % (i + 1), "stool", kind="cyl", axis="Y",
                      pos=(-16.0, F + 1.0, z), size=(1.2, 1.2, 0.2),
                      color=d3, material="SmoothPlastic", shadow=True))
        p.append(Prop("ResearchStoolLeg_%d" % (i + 1), "stool", kind="cyl", axis="Y",
                      pos=(-16.0, F + 0.5, z), size=(0.26, 0.26, 1.0),
                      color=PAL["steelDark"], material="Metal", shadow=True))

    # ── витрины с образцами у входа ──────────────────────────────────────
    # ── витрины с образцами у входа ──────────────────────────────────────
    #    Витрины стоят зеркально по обе стороны оси прохода.
    for i, x in enumerate((-6.0, 6.0)):
        p.append(Prop("ResearchSamplePedestal_%d" % (i + 1), "sample", kind="cyl", axis="Y",
                      pos=(x, F + 0.6, -13.0), size=(1.8, 1.8, 1.2),
                      color=d2, material="Metal", collide=True, shadow=True))
        p.append(Prop("ResearchSampleJar_%d" % (i + 1), "sample", kind="cyl", axis="Y",
                      pos=(x, F + 2.0, -13.0), size=(1.2, 1.2, 1.6),
                      color=PAL["glass"], material="Glass", transparency=0.3))
        p.append(Prop("ResearchSampleGlow_%d" % (i + 1), "sample", kind="ball",
                      pos=(x, F + 2.0, -13.0), size=(0.8, 0.8, 0.8),
                      color=cyan, material="Neon", pulse=0.18,
                      motion=motion("blink", amp=0.25, period=2.4, phase=0.5 * i)))

    # ── трубы охлаждения вдоль восточной стены ────────────────────────────
    add_wall_pipes(p, "ResearchPipe", "pipes", 21.85, -15.5, -7.0, 9.5, PAL["steel"], cyan_deep)

    # ── пар над центрифугой и вытяжным шкафом ─────────────────────────────
    #    Клубы пара поднимаются, растут и гаснут — это и есть «дым» цеха.
    g = "steam"
    p.append(Prop("ResearchSteamCentrifuge", g, kind="ball",
                  pos=(17.6, F + 3.3, -10.0), size=(0.9, 0.9, 0.9),
                  color="#DFF3FF", material="SmoothPlastic", transparency=0.45,
                  motion=motion("steam", vec=(0, 1, 0), amp=2.4, period=3.4, phase=0.0)))
    p.append(Prop("ResearchSteamHood", g, kind="ball",
                  pos=(-21.5, F + 4.75, -10.0), size=(0.8, 0.8, 0.8),
                  color="#DFF3FF", material="SmoothPlastic", transparency=0.45,
                  motion=motion("steam", vec=(0, 1, 0), amp=2.0, period=4.2, phase=0.5)))

    return p


# ════════════════════════════════════════════════════════════════════════════
#  БАШНЯ ДНК: спираль на стене, сепаратор, манипулятор, криокамера, стойки
# ════════════════════════════════════════════════════════════════════════════


def upgrade_dressing():
    p = []
    violet = PAL["violet"]
    violet_deep = PAL["violetDeep"]
    d2, d3 = PAL["shell2"], PAL["shell3"]
    F = FLOOR_Y
    CEIL = 16.32          # низ потолочных планок
    STRIP = 16.18         # низ световых полос (z = −7, 0, 7)

    # ── подвесные светильники над проходом ───────────────────────────────
    for i, (x, z) in enumerate(((-10.0, -10.5), (10.0, -10.5), (-10.0, 3.5),
                                (10.0, 3.5))):
        add_pendant(p, "UpgradePendant_%d" % (i + 1), "pendant", x, z, CEIL, violet, d3)

    # ── двойная спираль ДНК на задней стене ───────────────────────────────
    g = "helix"
    helix_x = -16.0
    # Спираль качается в плоскости стены вокруг своего центра: ось вращения
    # — нормаль к стене, поэтому ДНК не уходит в стену и не в зал.
    helix_motion = motion("sway", axis=(0, 0, 1), pivot=(helix_x, 5.3, 15.6),
                          amp=4.0, period=6.8, phase=0.0)
    for i in range(4):
        yy = 2.6 + i * 1.8
        a = i * 0.8
        xa = helix_x + 4.4 * math.cos(a)
        xb = helix_x + 4.4 * math.cos(a + math.pi)
        p.append(Prop("UpgradeHelixA_%d" % (i + 1), g, kind="ball",
                      pos=(xa, yy, 15.6), size=(1.0, 1.0, 1.0),
                      color=violet, material="Neon", motion=helix_motion,
                      blinkDuty=0.4, blinkPeriod=2.0, blinkPhase=((4 - i) % 4) / 4.0))
        p.append(Prop("UpgradeHelixB_%d" % (i + 1), g, kind="ball",
                      pos=(xb, yy, 15.6), size=(1.0, 1.0, 1.0),
                      color=violet_deep, material="SmoothPlastic", shadow=True,
                      motion=helix_motion))
        if i < 3:
            p.append(Prop("UpgradeHelixRung_%d" % (i + 1), g, kind="beam",
                          pos=(xa, yy, 15.6), to=(xb, yy + 0.2, 15.6),
                          size=(0.34, 0.34, 0), color="#E3CBFF", material="SmoothPlastic",
                          motion=helix_motion))

    # ── сепаратор у западной стены ────────────────────────────────────────
    g = "separator"
    p.append(Prop("UpgradeSeparatorBody", g, kind="cyl", axis="Y", pos=(-17.0, F + 1.9, 6.0),
                  size=(4.2, 4.2, 3.8), color=d2, material="Metal", collide=True, shadow=True))
    p.append(Prop("UpgradeSeparatorRing", g, kind="cyl", axis="Y", pos=(-17.0, F + 3.62, 6.0),
                  size=(4.4, 4.4, 0.12), color=violet, material="Neon",
                  motion=motion("blink", amp=0.45, period=2.0, phase=0.0)))
    p.append(Prop("UpgradeSeparatorCap", g, kind="cyl", axis="Y", pos=(-17.0, F + 4.0, 6.0),
                  size=(3.6, 3.6, 0.6), color=PAL["steel"], material="Metal", shadow=True))
    p.append(Prop("UpgradeSeparatorStack", g, kind="cyl", axis="Y", pos=(-17.0, 8.0, 6.0),
                  size=(1.2, 1.2, 5.8), color=PAL["shell1"], material="Metal", shadow=True))
    p.append(Prop("UpgradeSeparatorVent", g, kind="cyl", axis="Y", pos=(-17.0, 11.4, 6.0),
                  size=(2.2, 2.2, 1.2), color=d3, material="Metal", shadow=True))
    p.append(Prop("UpgradeSeparatorPanel", g, pos=(-14.85, F + 1.5, 6.0), size=(0.14, 1.6, 2.6),
                  color="#120A1F", material="SmoothPlastic", shadow=True,
                  text="СЕПАРАЦИЯ\nДНК 87%", text_color=violet, text_face="Right"))

    # ── робот-манипулятор ─────────────────────────────────────────────────
    g = "arm"
    p.append(Prop("UpgradeArmBase", g, kind="cyl", axis="Y", pos=(15.5, F + 0.6, 6.0),
                  size=(2.2, 2.2, 1.2), color=d2, material="Metal", collide=True, shadow=True))
    p.append(Prop("UpgradeArmColumn", g, kind="cyl", axis="Y", pos=(15.5, F + 1.8, 6.0),
                  size=(0.8, 0.8, 1.4), color=PAL["steel"], material="Metal", shadow=True))
    arm_motion = motion("sway", axis=(0, 0, 1), pivot=(15.5, F + 0.6, 6.0),
                        amp=11.0, period=4.6, phase=0.5)
    p.append(Prop("UpgradeArmUpper", g, kind="beam", pos=(15.5, 3.9, 6.0), to=(13.9, 5.8, 5.0),
                  size=(0.55, 0.55, 0), color=PAL["steel"], material="Metal", shadow=True,
                  motion=arm_motion))
    p.append(Prop("UpgradeArmFore", g, kind="beam", pos=(13.9, 5.8, 5.0), to=(15.3, 6.9, 3.9),
                  size=(0.45, 0.45, 0), color=PAL["steel"], material="Metal", shadow=True,
                  motion=arm_motion))
    p.append(Prop("UpgradeArmGripper", g, pos=(15.5, 7.0, 3.7), size=(0.7, 0.7, 0.7),
                  color=d3, material="Metal", shadow=True, motion=arm_motion))
    p.append(Prop("UpgradeArmGlow", g, kind="ball", pos=(15.5, 7.0, 3.7),
                  size=(0.4, 0.4, 0.4), color=violet, material="Neon", pulse=0.2,
                  motion=arm_motion))

    # ── стойка с пробирками у восточной стены ─────────────────────────────
    g = "rack"
    for i, z in enumerate((8.0, 12.0)):
        p.append(Prop("UpgradeRackPost_%d" % (i + 1), g, kind="beam",
                      pos=(20.7, F, z), to=(20.7, 6.0, z),
                      size=(0.4, 0.4, 0), color=PAL["steelDark"], material="Metal", shadow=True))
    for i, yy in enumerate((3.4,)):
        p.append(Prop("UpgradeRackBoard_%d" % (i + 1), g,
                      pos=(19.9, yy, 10.0), size=(1.6, 0.16, 4.4),
                      color=d3, material="Metal", shadow=True))
    for i, (zz, yy) in enumerate(((9.0, 3.4),)):
        p.append(Prop("UpgradeRackTube_%d" % (i + 1), g, kind="cyl", axis="Y",
                      pos=(19.6, yy + 0.5, zz), size=(0.5, 0.5, 1.0),
                      color=PAL["glass"], material="Glass", transparency=0.25))
        p.append(Prop("UpgradeRackTubeCap_%d" % (i + 1), g, kind="cyl", axis="Y",
                      pos=(19.6, yy + 1.07, zz), size=(0.34, 0.34, 0.14),
                      color=violet, material="Neon"))

    # ── криокамера у задней стены ─────────────────────────────────────────
    g = "cryo"
    p.append(Prop("UpgradeCryoBody", g, pos=(-17.0, F + 2.0, 12.0), size=(3.4, 4.0, 1.6),
                  color=d2, material="Metal", collide=True, shadow=True))
    p.append(Prop("UpgradeCryoGlass", g, pos=(-17.0, F + 2.0, 11.15), size=(3.0, 3.4, 0.12),
                  color=PAL["glass"], material="Glass", transparency=0.35))
    p.append(Prop("UpgradeCryoCore", g, kind="cyl", axis="Y", pos=(-17.0, F + 1.6, 12.0),
                  size=(1.6, 1.6, 2.6), color=violet, material="Neon", pulse=0.12))
    p.append(Prop("UpgradeCryoCap", g, kind="cyl", axis="Y", pos=(-17.0, F + 3.2, 12.0),
                  size=(2.0, 2.0, 0.4), color=PAL["steel"], material="Metal", shadow=True))

    # ── рабочее место оператора ───────────────────────────────────────────
    g = "desk"
    p.append(Prop("UpgradeDeskTop", g, pos=(17.0, F + 1.3, -8.0), size=(3.0, 0.2, 4.0),
                  color="#D8E4EE", material="Marble", collide=True, shadow=True))
    for i, z in enumerate((-9.8,)):
        p.append(Prop("UpgradeDeskLeg_%d" % (i + 1), g, pos=(17.0, F + 0.65, z),
                      size=(2.6, 1.3, 0.4), color=d2, material="Metal", shadow=True))
    p.append(Prop("UpgradeDeskScreen", g, pos=(16.0, F + 2.3, -8.0), size=(0.14, 1.3, 1.8),
                  color="#120A1F", material="SmoothPlastic", shadow=True,
                  text="ГЕНОМ\n98%", text_color=violet, text_face="Left"))
    add_chair(p, "UpgradeOperatorChair", "chair", 13.8, -8.0, violet_deep, back_at=0.7)

    # ── подвесная вывеска «ЭВОЛЮЦИЯ» над проходом ────────────────────────
    # v6.2.3: вывеска статична (mount="ceiling"), штанги уже держат её.
    g = "sign"
    p.append(Prop("UpgradeHangingSign", g, pos=(0, 11.6, 0), size=(7.4, 1.4, 0.3),
                  color="#120A1F", material="SmoothPlastic", shadow=True,
                  text="ЭВОЛЮЦИЯ", text_color=violet, text_face="Front", mount="ceiling"))
    for i, sx in enumerate((-2.8, 2.8)):
        p.append(Prop("UpgradeHangingRod_%d" % (i + 1), g, kind="cyl", axis="Y",
                      pos=(sx, (12.3 + STRIP) / 2, 0), size=(0.16, 0.16, STRIP - 12.3),
                      color=PAL["steelDark"], material="Metal", shadow=True,
                      mount="ceiling"))

    # ── ящики с образцами у входа ────────────────────────────────────────
    #    Ящики стоят зеркально у обоих входных углов: западный и восточный.
    #    Крышек нет — видно образцы, а зал читается симметрично.
    g = "crates"
    for i, x in enumerate((-19.5, 19.5)):
        p.append(Prop("UpgradeCrate_%d" % (i + 1), g, pos=(x, F + 0.7, -14.0),
                      size=(2.4, 1.4, 2.0), color=d2, material="Wood", collide=True, shadow=True))

    # ── трубы вдоль западнойстены ────────────────────────────────────────
    add_wall_pipes(p, "UpgradePipe", "pipes", -20.85, 10.0, 15.0, 9.0, PAL["steel"], violet_deep)

    # ── пар над котлом, криокамерой и сепаратором ─────────────────────────
    g = "steam"
    p.append(Prop("UpgradeSteamBoiler", g, kind="ball",
                  pos=(-18.6, 9.2, -8.0), size=(0.95, 0.95, 0.95),
                  color="#EAD9FF", material="SmoothPlastic", transparency=0.45,
                  motion=motion("steam", vec=(0, 1, 0), amp=2.6, period=3.8, phase=0.0)))
    p.append(Prop("UpgradeSteamCryo", g, kind="ball",
                  pos=(-17.0, 5.8, 12.0), size=(0.85, 0.85, 0.85),
                  color="#E4F4FF", material="SmoothPlastic", transparency=0.42,
                  motion=motion("steam", vec=(0, 1, 0), amp=2.2, period=4.6, phase=0.4)))
    p.append(Prop("UpgradeSteamSeparator", g, kind="ball",
                  pos=(-17.0, 12.5, 6.0), size=(0.8, 0.8, 0.8),
                  color="#EAD9FF", material="SmoothPlastic", transparency=0.45,
                  motion=motion("steam", vec=(0, 1, 0), amp=1.8, period=3.2, phase=0.7)))

    return p






EXTERIOR_BUILDERS = {
}


PROP_BUILDERS = {
    "Money": money_props,
    "Research": research_props,
    "Upgrade": upgrade_props,
}


# ════════════════════════════════════════════════════════════════════════════
#  АУДИТ (зеркалит MapConfig.validate + PlotBuilder.validateInteriors)
# ════════════════════════════════════════════════════════════════════════════


def audit_lab(key, props, problems):
    spec = LABS[key]
    sx, sy, sz = spec["size"]
    hx, hz = sx / 2, sz / 2
    clear_x = hx - WALL_T - MIN_GAP
    clear_z = hz - WALL_T - MIN_GAP
    ceiling = sy + 0.65 - MIN_GAP
    aisle = dict(zip(("x0", "x1", "y0", "y1", "z0", "z1"), spec["aisle"]))
    cells = [cell_box(x, z) for x, z in spec["slots"]]

    boxes = []
    for pr in props:
        b = pr.box()
        boxes.append((pr, b))
        tag = "%s/%s" % (key, pr.name)
        if b["x0"] < -clear_x - EPS:
            problems.append("%s: за левой стеной (%.2f)" % (tag, -clear_x - b["x0"]))
        if b["x1"] > clear_x + EPS:
            problems.append("%s: за правой стеной (%.2f)" % (tag, b["x1"] - clear_x))
        if b["z0"] < -clear_z - EPS:
            problems.append("%s: за передней стеной (%.2f)" % (tag, -clear_z - b["z0"]))
        if b["z1"] > clear_z + EPS:
            problems.append("%s: за задней стеной (%.2f)" % (tag, b["z1"] - clear_z))
        if b["y0"] < FLOOR_Y - EPS:
            problems.append("%s: ниже пола (%.2f)" % (tag, FLOOR_Y - b["y0"]))
        if b["y1"] > ceiling + EPS:
            problems.append("%s: выше потолка (%.2f)" % (tag, b["y1"] - ceiling))
        if not pr.allow_door:
            ov = overlap(b, aisle)
            if ov > EPS:
                problems.append("%s: пересекает проход (%.2f)" % (tag, ov))
        for i, cell in enumerate(cells):
            ov = overlap(b, cell)
            if ov > EPS:
                problems.append("%s: пересекает ячейку слота %d (%.2f)" % (tag, i + 1, ov))

    for i in range(len(boxes)):
        pa, ba = boxes[i]
        for j in range(i + 1, len(boxes)):
            pb, bb = boxes[j]
            if pa.group == pb.group:
                continue
            if bb["x0"] >= ba["x1"] - EPS:
                continue
            ov = overlap(ba, bb)
            if ov > EPS:
                problems.append("%s × %s: пересечение %.2f" % (pa.name, pb.name, ov))
    return len(boxes)


def sweep_sector():
    """Сектор, который обходит створка двери при открывании (плоскость XZ).

    Петля стоит в точке (leafX, hingeZ), центр створки — в (leafX, doorZ).
    При повороте на openAngle створка описывает кольцевой сектор.

    Угол ЗНАКОВЫЙ: отсчитывается от оси +Z (от петли к центру проёма) в
    сторону +X (внутрь аннекса) при положительном openAngle и в сторону −X
    (в зал цеха) при отрицательном.
    """
    v = VAULT
    r_mid = v["doorZ"] - v["hingeZ"]
    return {
        "hx": v["leafX"],
        "hz": v["hingeZ"],
        "r_in": r_mid - v["leafR"],
        "r_out": r_mid + v["leafR"],
        "ang": math.radians(v["openAngle"]),
    }


def sweep_hit(box, sw, margin=0.15):
    """Пересекает ли AABB сектор, который обходит створка двери.

    Углы считаются в (−π, π]: 0 — направление +Z от петли, положительные
    углы — поворот в сторону +X (в аннекс), отрицательные — в сторону −X
    (в зал цеха). Сектор закрытый: от 0 до angMax по короткой дуге.
    """
    x = box["x0"]
    while x <= box["x1"] + 1e-9:
        z = box["z0"]
        while z <= box["z1"] + 1e-9:
            dx = x - sw["hx"]
            dz = z - sw["hz"]
            r = math.hypot(dx, dz)
            if sw["r_in"] - margin <= r <= sw["r_out"] + margin:
                if r < 1e-6:
                    return True
                ang = math.atan2(dx, dz)          # (−π, π]
                slack = math.asin(min(1.0, margin / r))
                if sw["ang"] >= 0:
                    lo, hi = 0.0, sw["ang"] + slack
                else:
                    lo, hi = sw["ang"] - slack, 0.0
                if lo <= ang <= hi:
                    return True
            z += 0.2
        x += 0.2
    return False


def door_sweep_box():
    """AABB, который занимает створка за весь ход открывания.

    Сворка — диск радиуса leafR и толщины leafT, висящий на петле: при
    повороте на угол θ её центр уходит из (leafX, doorZ) по дуге радиуса
    doorZ − hingeZ, а сам диск наклоняется. Считаем габариты по
    направлениям u (в плоскости диска) и n (нормаль к нему).
    """
    v = VAULT
    r_mid = v["doorZ"] - v["hingeZ"]
    half_t = v["leafT"] / 2.0
    ang = math.radians(v["openAngle"])
    box = {"x0": None, "x1": None, "z0": None, "z1": None}
    steps = 180
    for i in range(steps + 1):
        theta = ang * (i / float(steps))
        sin_t, cos_t = math.sin(theta), math.cos(theta)
        # центр створки: поворот вектора (0, r_mid) на угол θ
        cx = v["leafX"] + r_mid * sin_t
        cz = v["hingeZ"] + r_mid * cos_t
        # u — направление в плоскости диска, n — нормаль (толщина)
        ex = v["leafR"] * abs(sin_t) + half_t * abs(cos_t)
        ez = v["leafR"] * abs(cos_t) + half_t * abs(sin_t)
        for key, value in (("x0", cx - ex), ("x1", cx + ex),
                           ("z0", cz - ez), ("z1", cz + ez)):
            if box[key] is None:
                box[key] = value
            else:
                box[key] = min(box[key], value) if key in ("x0", "z0") else max(box[key], value)
    return box


def check_door_sweep(problems):
    """Ход створки не должен выходить из аннекса и заходить в зал цеха."""
    v = VAULT
    b = VAULT_BOUNDS
    box = door_sweep_box()
    if box["x0"] < b["x0"] - EPS:
        problems.append("ход створки: заходит в зал цеха (x=%.2f < %.2f)"
                        % (box["x0"], b["x0"]))
    if box["x1"] > b["x1"] + EPS:
        problems.append("ход створки: выходит за дальнюю стенку аннекса (x=%.2f)" % box["x1"])
    if box["z0"] < b["z0"] - EPS:
        problems.append("ход створки: перед проёмом (z=%.2f < %.2f)" % (box["z0"], b["z0"]))
    if box["z1"] > b["z1"] + EPS:
        problems.append("ход створки: за дальней стеной аннекса (z=%.2f)" % box["z1"])
    if v["openAngle"] > 0 and box["x0"] < v["annexX0"] - EPS:
        problems.append("ход створки: створка пересекает стену цеха (x=%.2f < %.2f)"
                        % (box["x0"], v["annexX0"]))
    return box


def audit_vault(props, hall_props, problems):
    """Аудит аннекса-хранилища: свои границы, пересечения и ход створки."""
    b = VAULT_BOUNDS
    sw = sweep_sector()
    leaf_y0 = VAULT["holeY"] - VAULT["leafR"]
    leaf_y1 = VAULT["holeY"] + VAULT["leafR"]
    boxes = []
    for pr in props:
        pb = pr.box()
        boxes.append((pr, pb))
        tag = "Money/vault/%s" % pr.name
        if pb["x0"] < b["x0"] - EPS:
            problems.append("%s: левее стенки хранилища (%.2f)" % (tag, b["x0"] - pb["x0"]))
        if pb["x1"] > b["x1"] + EPS:
            problems.append("%s: правее стенки хранилища (%.2f)" % (tag, pb["x1"] - b["x1"]))
        if pb["z0"] < b["z0"] - EPS:
            problems.append("%s: перед проёмом (%.2f)" % (tag, b["z0"] - pb["z0"]))
        if pb["z1"] > b["z1"] + EPS:
            problems.append("%s: за дальней стеной (%.2f)" % (tag, pb["z1"] - b["z1"]))
        if pb["y0"] < b["y0"] - EPS:
            problems.append("%s: ниже пола (%.2f)" % (tag, b["y0"] - pb["y0"]))
        if pb["y1"] > b["y1"] + EPS:
            problems.append("%s: выше потолка (%.2f)" % (tag, pb["y1"] - b["y1"]))
        # Ход створки: статичные детали не должны попадать в сектор вращения.
        # Группа "frame" (петля) стоит на самой оси вращения — её пропускаем.
        if pr.group not in ("door", "frame"):
            if pb["y1"] > leaf_y0 and pb["y0"] < leaf_y1 and sweep_hit(pb, sw):
                problems.append("%s: попадает в ход створки двери" % tag)

    # пересечения внутри аннекса
    for i in range(len(boxes)):
        pa, ba = boxes[i]
        for j in range(i + 1, len(boxes)):
            pb, bb = boxes[j]
            if pa.group == pb.group:
                continue
            if bb["x0"] >= ba["x1"] - EPS:
                continue
            ov = overlap(ba, bb)
            if ov > EPS:
                problems.append("%s × %s: пересечение %.2f" % (pa.name, pb.name, ov))

    # пересечения аннекса с залом цеха
    hall_boxes = [(pr, pr.box()) for pr in hall_props]
    for pr, pbx in boxes:
        for hr, hbx in hall_boxes:
            if pr.group == hr.group:
                continue
            if hbx["x0"] >= pbx["x1"] - EPS or pbx["x0"] >= hbx["x1"] - EPS:
                continue
            if hbx["y0"] >= pbx["y1"] - EPS or pbx["y0"] >= hbx["y1"] - EPS:
                continue
            if hbx["z0"] >= pbx["z1"] - EPS or pbx["z0"] >= hbx["z1"] - EPS:
                continue
            ov = overlap(pbx, hbx)
            if ov > EPS:
                problems.append("%s × %s: пересечение %.2f" % (pr.name, hr.name, ov))

    # ход створки не должен задевать и зал цеха
    for hr, hbx in hall_boxes:
        if hbx["y1"] > leaf_y0 and hbx["y0"] < leaf_y1 and sweep_hit(hbx, sw):
            problems.append("Money/%s: попадает в ход створки двери" % hr.name)

    # весь ход створки должен помещаться в аннекс
    check_door_sweep(problems)
    return len(boxes)


def audit_exterior(key, props, problems):
    """Аудит наружных деталей цеха.

    Наружные детали не проверяются стенами зала (они снаружи), но не
    должны попадать в проём, на ступени, на дорожку к фасаду или за
    границу участка.
    """
    spec = LABS[key]
    sx, sy, sz = spec["size"]
    hx, hz = sx / 2, sz / 2
    door_w = 12.0                      # MapConfig.Plots.DoorWidth
    step_offset = 2.58                # MapConfig.Plots.EntryStepOuterOffset
    step_depth = 1.35                 # MapConfig.Plots.EntryStepOuterDepth

    # Зона входа (локальные координаты цеха): проём, наличники, порог,
    # ступени и болларды. Колба должна стоять строго в стороне.
    entry = {
        "x0": -(door_w / 2 + 5.5), "x1": door_w / 2 + 5.5,
        "y0": 0.0, "y1": 24.0,
        "z0": -(hz + step_offset + step_depth), "z1": -(hz - 0.1),
    }
    # Дорожка к фасаду (PathBack) в локальных координатах цеха.
    path_back = {"x0": -8.0, "x1": 8.0, "y0": 0.0, "y1": 24.0,
                 "z0": -(50.0 - 29.745), "z1": -(50.0 - 20.0)}
    # Границы участка: участок 158×158, отмостка 3.
    plot_half = 79.0 - 3.0

    boxes = []
    for pr in props:
        b = pr.box()
        boxes.append((pr, b))
        tag = "%s/%s" % (key, pr.name)
        if b["y0"] < EXTERIOR_GROUND - EPS:
            problems.append("%s: ниже земли участка (%.2f)" % (tag, EXTERIOR_GROUND - b["y0"]))
        if b["x0"] < -plot_half or b["x1"] > plot_half:
            problems.append("%s: за границей участка" % tag)
        if overlap(b, entry) > EPS:
            problems.append("%s: попадает в зону входа (%.2f)" % (tag, overlap(b, entry)))
        if overlap(b, path_back) > EPS:
            problems.append("%s: попадает на дорожку к фасаду (%.2f)" % (tag, overlap(b, path_back)))

    for i in range(len(boxes)):
        pa, ba = boxes[i]
        for j in range(i + 1, len(boxes)):
            pb, bb = boxes[j]
            if pa.group == pb.group:
                continue
            if bb["x0"] >= ba["x1"] - EPS:
                continue
            ov = overlap(ba, bb)
            if ov > EPS:
                problems.append("%s × %s: пересечение %.2f" % (pa.name, pb.name, ov))
    return len(boxes)


def lab_to_plot(key, lx, lz):
    """Локальная точка цеха → координаты участка (та же формула, что в MapConfig)."""
    spec = LABS[key]
    r = math.radians(spec["rotY"])
    c, s = math.cos(r), math.sin(r)
    return (spec["offset"][0] + lx * c + lz * s,
            spec["offset"][2] - lx * s + lz * c)


def lab_footprint(key):
    """Габариты корпуса цеха в координатах участка (ось X/Z меняется местами)."""
    spec = LABS[key]
    sx, sz = spec["size"][0], spec["size"][2]
    if abs(spec["rotY"]) == 90:
        sx, sz = sz, sx
    ox, oz = spec["offset"][0], spec["offset"][2]
    return (ox - sx / 2, oz - sz / 2, ox + sx / 2, oz + sz / 2)


def annex_site_box():
    """Габариты аннекса-хранилища в координатах участка."""
    v = VAULT
    corners = []
    for lx in (v["annexX0"] - WALL_T, v["annexX1"] + WALL_T / 2):
        for lz in (v["annexZ0"] - WALL_T / 2, v["annexZ1"] + WALL_T / 2):
            corners.append(lab_to_plot("Money", lx, lz))
    xs = [c[0] for c in corners]
    zs = [c[1] for c in corners]
    return (min(xs), min(zs), max(xs), max(zs))


def box_overlap(a, b):
    """Нахлёст двух прямоугольников на плоскости (x0, z0, x1, z1)."""
    ox = min(a[2], b[2]) - max(a[0], b[0])
    oz = min(a[3], b[3]) - max(a[1], b[1])
    if ox <= 0 or oz <= 0:
        return 0.0
    return min(ox, oz)


def audit_vault_site(problems):
    """Аннекс-хранилище должно стоять внутри участка и не задевать дорожки.

    Аннекс — крыло за правой стеной цеха, то есть за пределами корпуса.
    В координатах участка (а не цеха) его габариты проверяются на:
      • отмостку участка (158×158 минус бордюр 3);
      • дорожки к фасадам (PathMain/PathSideL/PathSideR/PathBack);
      • корпуса соседних цехов.
    """
    box = annex_site_box()
    usable = PLOT_HALF - PLOT_BORDER
    # Крыло посажено по центру правой стены: проём — в середине стены,
    # аннекс — симметричен относительно оси цеха.
    if abs(VAULT["doorZ"]) > EPS:
        problems.append("аннекс хранилища: проём не в центре правой стены (z=%.2f)"
                        % VAULT["doorZ"])
    if abs(VAULT["annexZ0"] + VAULT["annexZ1"]) > EPS:
        problems.append("аннекс хранилища: крыло не симметрично оси цеха (%.2f..%.2f)"
                        % (VAULT["annexZ0"], VAULT["annexZ1"]))
    for axis, value in (("x", box[0]), ("x", box[2]), ("z", box[1]), ("z", box[3])):
        if abs(value) > usable + EPS:
            problems.append("аннекс хранилища: %s=%.2f за границей участка (%.1f)"
                            % (axis, value, usable))
    for pname, (px0, pz0, px1, pz1) in PATHS.items():
        ov = box_overlap(box, (px0, pz0, px1, pz1))
        if ov > EPS:
            problems.append("аннекс хранилища × %s: пересечение %.2f" % (pname, ov))
    for key in LABS:
        if key == "Money":
            continue
        ov = box_overlap(box, lab_footprint(key))
        if ov > EPS:
            problems.append("аннекс хранилища × %s: пересечение %.2f" % (key, ov))
    return box


# ─── Симметрия ритма цеха ─────────────────────────────────────────────────
#
# Цеха функционально асимметричны: слева станок, справа обслуживание —
# это осознанная планировка, и её не надо выравнивать. Но «ритм» цеха —
# подвесные светильники, кабельные лотки, кадки с растениями, стойки
# образцов — читается глазом как симметрия. Если такой элемент сдвинется
# или потеряет пару, зал сразу выглядит собранным наполовину.
#
# Инвариант жёсткий: группы ритма обязаны быть зеркально симметричны
# относительно оси цеха (X = 0). Одна-sided декоративная мебель (слева
# диван, справа касса) — это планировка, и она в отчёт попадает, но
# ошибкой не считается.
RHYTHM_GROUPS = {
    "Money": {"cable", "pendant", "plant"},
    "Research": {"cable", "pendant", "sample"},
    "Upgrade": {"cable", "crates", "pendant"},
}


def _mirror_of(props, pr):
    """Ищет зеркальную пару среди props (тот же размер, x -> -x)."""
    for q in props:
        if q is pr:
            continue
        if abs(q.pos.x + pr.pos.x) > 0.4:
            continue
        if abs(q.pos.y - pr.pos.y) > 0.4:
            continue
        if abs(q.pos.z - pr.pos.z) > 0.4:
            continue
        if abs(q.size.x - pr.size.x) > 0.4:
            continue
        if abs(q.size.y - pr.size.y) > 0.4:
            continue
        if abs(q.size.z - pr.size.z) > 0.4:
            continue
        return q
    return None


def audit_rhythm_symmetry(key, props, problems):
    """Проверяет, что группы ритма цеха зеркально симметричны."""
    groups = RHYTHM_GROUPS.get(key, set())
    for g in sorted(groups):
        rhythm = [pr for pr in props if pr.group == g]
        if not rhythm:
            problems.append("%s: группа ритма %s пуста" % (key, g))
            continue
        paired = set()
        singles = []
        for pr in rhythm:
            if id(pr) in paired:
                continue
            mate = _mirror_of(rhythm, pr)
            if mate is None:
                singles.append(pr)
            else:
                paired.add(id(pr))
                paired.add(id(mate))
        for pr in singles:
            problems.append(
                "%s: деталь ритма %s (%s) не имеет зеркальной пары "
                "относительно оси цеха" % (key, pr.name, pr.group))


def audit_all():
    problems = []
    total = 0
    for key in ("Money", "Research", "Upgrade"):
        props = snap_interior(PROP_BUILDERS[key]())
        total += audit_lab(key, props, problems)
        audit_rhythm_symmetry(key, props, problems)
    total += audit_vault(snap_interior(money_vault_props()),
                         snap_interior(PROP_BUILDERS["Money"]()), problems)
    audit_vault_site(problems)
    for key, builder in EXTERIOR_BUILDERS.items():
        total += audit_exterior(key, builder(), problems)
    return total, problems


# ════════════════════════════════════════════════════════════════════════════
#  ВЫВОД LUAU
# ════════════════════════════════════════════════════════════════════════════


def num(v):
    s = ("%.4f" % v).rstrip("0").rstrip(".")
    return s if s not in ("", "-0") else "0"


def vec(v):
    return "Vector3.new(%s, %s, %s)" % (num(v.x), num(v.y), num(v.z))


def luau_prop(pr):
    fields = ['name = "%s"' % pr.name, 'group = "%s"' % pr.group, 'kind = "%s"' % pr.kind]
    fields.append("pos = %s" % vec(pr.pos))
    if pr.kind == "beam":
        fields.append("to = %s" % vec(pr.to))
        fields.append("size = Vector3.new(%s, %s, 0)" % (num(pr.size.x), num(pr.size.y)))
    else:
        fields.append("size = Vector3.new(%s, %s, %s)" % (num(pr.size.x), num(pr.size.y), num(pr.size.z)))
    if pr.axis:
        fields.append('axis = "%s"' % pr.axis)
    fields.append('color = Color3.fromHex("%s")' % pr.color)
    fields.append("material = Enum.Material.%s" % pr.material)
    if pr.transparency:
        fields.append("transparency = %s" % num(pr.transparency))
    if pr.collide:
        fields.append("collide = true")
    if pr.shadow:
        fields.append("shadow = true")
    if pr.text:
        fields.append('text = "%s"' % pr.text.replace("\n", "\\n"))
        fields.append('textColor = Color3.fromHex("%s")' % pr.text_color)
        fields.append('textFace = "%s"' % pr.text_face)
    if pr.pulse is not None:
        fields.append("pulse = %s" % num(pr.pulse))
    if pr.spin is not None:
        fields.append("spin = %s" % num(pr.spin))
    if pr.allow_door:
        fields.append("allowDoor = true")
    if pr.dynamic:
        fields.append("dynamic = true")
    if pr.reveal is not None:
        fields.append("reveal = %s" % num(pr.reveal))
    if pr.fill:
        fields.append('fill = "%s"' % pr.fill)
    if pr.mount:
        fields.append('mount = "%s"' % pr.mount)
    if pr.motion:
        mo = pr.motion
        mparts = ['kind = "%s"' % mo["kind"], "amp = %s" % num(mo["amp"]),
                  "period = %s" % num(mo["period"]), "phase = %s" % num(mo["phase"])]
        if "vec" in mo:
            mparts.append("vec = %s" % vec(mo["vec"]))
        if "pivot" in mo:
            mparts.append("pivot = %s" % vec(mo["pivot"]))
        if "axis" in mo:
            mparts.append("axis = %s" % vec(mo["axis"]))
        for key in ("blinkDuty", "blinkPeriod", "blinkPhase"):
            if key in mo:
                mparts.append("%s = %s" % (key, num(mo[key])))
        fields.append("motion = { %s }" % ", ".join(mparts))
    return "\t\t{ %s }," % ", ".join(fields)


def emit():
    out = []
    out.append("-- ════════════════════════════════════════════════════════════════════════════")
    out.append("--  ИНТЕРЬЕРЫ ЦЕХОВ v6.1 «фабрики Igra»")
    out.append("--  Сгенерировано tools/igra_factories.py и проверено тем же аудитом,")
    out.append("--  что крутит MapConfig.validate() и PlotBuilder.validateInteriors().")
    out.append("-- ════════════════════════════════════════════════════════════════════════════")
    for key in ("Money", "Research", "Upgrade"):
        spec = LABS[key]
        out.append("")
        out.append("\t%s = {" % key)
        out.append("\t\tkey = \"%s\"," % key)
        out.append("\t\toffset = Vector3.new(%s, %s, %s)," % tuple(num(v) for v in spec["offset"]))
        out.append("\t\tsize   = Vector3.new(%s, %s, %s)," % tuple(num(v) for v in spec["size"]))
        out.append("\t\trotY   = %s," % num(spec["rotY"]))
        out.append("\t\tlabel  = \"%s\"," % spec["label"])
        out.append("\t\tsignEn = \"%s\"," % spec["signEn"])
        out.append("\t\tsilhouette = \"%s\"," % spec["silhouette"])
        out.append("\t\taccent  = \"%s\"," % spec["accent"])
        out.append("\t\taccent2 = \"%s\"," % spec["accent2"])
        out.append("\t\twall = \"%s\"," % spec["wall"])
        out.append("\t\tslots = {")
        for x, z in spec["slots"]:
            out.append("\t\t\t{ x = %s, z = %s }," % (num(x), num(z)))
        out.append("\t\t},")
        out.append("\t\taisle = { x0 = %s, x1 = %s, y0 = %s, y1 = %s, z0 = %s, z1 = %s }," % (
            num(spec["aisle"][0]), num(spec["aisle"][1]), num(spec["aisle"][2]),
            num(spec["aisle"][3]), num(spec["aisle"][4]), num(spec["aisle"][5])))
        out.append("\t\tprops = {")
        for pr in snap_interior(PROP_BUILDERS[key]()):
            out.append(luau_prop(pr))
        out.append("\t\t},")
        if key in EXTERIOR_BUILDERS:
            out.append("\t\t-- Наружные детали цеха: стоят снаружи здания и не")
            out.append("\t\t-- проверяются стенами зала, но не залезают в проём,")
            out.append("\t\t-- на ступени и на дорожку к фасаду.")
            out.append("\t\texterior = {")
            for pr in EXTERIOR_BUILDERS[key]():
                out.append(luau_prop(pr))
            out.append("\t\t},")
        if key == "Money":
            out.append("\t\t-- Аннекс-хранилище за правой стеной цеха. Створка круглая,")
            out.append("\t\t-- openAngle — ЗНАКОВЫЙ угол: «+» = уходит в аннекс (+X),")
            out.append("\t\t-- «−» = уходит в зал цеха (−X). Здесь +105°: петля стоит")
            out.append("\t\t-- на краю проёма со стороны −Z, аннекс — за стеной (+X).")
            out.append("\t\t-- Проём стоит в середине правой стены цеха (doorZ = 0),")
            out.append("\t\t-- аннекс симметричен относительно оси цеха: крыло-хранилище")
            out.append("\t\t-- посажено по центру, а не висит на дальнем углу.")
            out.append("\t\tvault = {")
            for field in ("wallX", "holeR", "holeY", "doorZ", "leafR", "leafT",
                          "leafX", "hingeZ", "openAngle", "annexX0", "annexX1",
                          "annexZ0", "annexZ1", "ceilY", "gaugeX", "gaugeY",
                          "gaugeZ", "leverX", "leverY", "leverZ"):
                out.append("\t\t\t%s = %s," % (field, num(VAULT[field])))
            out.append("\t\t},")
            out.append("\t\tvaultProps = {")
            for pr in snap_interior(money_vault_props()):
                out.append(luau_prop(pr))
            out.append("\t\t},")
        out.append("\t},")
    return "\n".join(out)


if __name__ == "__main__":
    total, problems = audit_all()
    if "--quiet" not in sys.argv:
        print(emit())
    if problems:
        print("ПРОБЛЕМ: %d" % len(problems))
        for pr in problems:
            print("  • " + pr)
        sys.exit(1)
    # В счёт цеха входят и детали аннекса-хранилища.
    per_lab = {
        "Money": len(PROP_BUILDERS["Money"]()) + len(money_vault_props()),
        "Research": len(PROP_BUILDERS["Research"]()),
        "Upgrade": len(PROP_BUILDERS["Upgrade"]()),
    }
    print("АУДИТ OK · пропов всего %d (Money %d / Research %d / Upgrade %d)"
          % (total, per_lab["Money"], per_lab["Research"], per_lab["Upgrade"]))
