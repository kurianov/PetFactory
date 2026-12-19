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

LABS = {
    "Money": {
        "size": (46, 16, 34),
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
             thickness=0.16, tilt=0.0, phase=0.0, plane="Z", collide=False, shadow=False):
    pts = ring_points(center, radius, count, tilt, phase, plane)
    for i in range(count):
        a, b = pts[i], pts[(i + 1) % count]
        props.append(Prop("%s_%02d" % (name, i + 1), group, kind="beam", pos=a.tup(), to=b.tup(),
                          size=(thickness, thickness, 0), color=color, material=material,
                          collide=collide, shadow=shadow))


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

    # ── круглый сейф в проёме задней стены ────────────────────────────────
    p.append(Prop("VaultRimOuter", "vault", kind="cyl", axis="Z", pos=(0, 6.6, 15.55),
                  size=(8.6, 8.6, 0.5), color=d3, material="Metal", collide=True, shadow=True))
    p.append(Prop("VaultRimGlow", "vault", kind="cyl", axis="Z", pos=(0, 6.6, 15.35),
                  size=(7.8, 7.8, 0.2), color=gold, material="Neon"))
    p.append(Prop("VaultDoorLeaf", "vault", kind="cyl", axis="Z", pos=(0, 6.6, 15.0),
                  size=(6.8, 6.8, 0.45), color="#39445A", material="Metal", collide=True, shadow=True))
    p.append(Prop("VaultDoorFace", "vault", kind="cyl", axis="Z", pos=(0, 6.6, 14.72),
                  size=(5.4, 5.4, 0.14), color=gold_deep, material="Metal", shadow=True))
    add_ring_of_balls(p, "VaultBolt", "vault", V(0, 6.6, 14.6), 2.9, 6, 0.24, "#F2DC9A")
    p.append(Prop("VaultWheelHub", "vault", kind="cyl", axis="Z", pos=(0, 6.6, 14.4),
                  size=(0.9, 0.9, 0.3), color=gold, material="Metal", shadow=True))
    for i in range(4):
        a = math.radians(i * 90 + 45)
        p.append(Prop("VaultWheelSpoke_%d" % (i + 1), "vault", kind="beam",
                      pos=(math.cos(a) * 0.45, 6.6 + math.sin(a) * 0.45, 14.36),
                      to=(math.cos(a) * 1.9, 6.6 + math.sin(a) * 1.9, 14.36),
                      size=(0.16, 0.16, 0), color=gold, material="Metal", shadow=True))
    p.append(Prop("VaultStatusLamp", "vault", kind="ball", pos=(-6.2, 11.8, 15.6),
                  size=(0.8, 0.8, 0.8), color=PAL["green"], material="Neon", pulse=0.18))
    p.append(Prop("VaultStatusPlate", "vault", kind="block", pos=(0, 13.0, 15.85),
                  size=(4.4, 1.0, 0.2), color="#10141F", material="SmoothPlastic", shadow=True,
                  text="ХРАНИЛИЩЕ\nЗАЩИЩЕНО", text_color=gold, text_face="Front"))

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
                  size=(1.9, 1.9, 1.9), color=gold, material="Neon", pulse=0.12))
    p.append(Prop("CorePupil", "core", kind="ball", pos=(0, 9.8, 6.6),
                  size=(0.8, 0.8, 0.8), color="#10141F", material="SmoothPlastic"))
    add_ring(p, "CoreRingA", "core", V(0, 9.8, 7.0), 3.1, 6, gold, thickness=0.14, tilt=24, plane="Z")
    add_ring(p, "CoreRingB", "core", V(0, 9.8, 7.0), 3.4, 6, gold_deep, thickness=0.12, tilt=-26,
             phase=math.pi / 8, plane="Z")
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
    for i in range(3):
        z = -8.0 + i * 8.0
        p.append(Prop("ConveyorLeg_%d" % (i + 1), "line", pos=(-18.6, 1.57, z), size=(2.6, 0.5, 0.6),
                      color=d1, material="Metal", shadow=True))
    for i in range(7):
        z = -9.0 + i * 3.0
        p.append(Prop("ConveyorRoller_%02d" % (i + 1), "line", kind="cyl", axis="X",
                      pos=(-18.6, 2.95, z), size=(0.5, 0.5, 3.0), color=PAL["steel"], material="Metal"))
    for i in range(4):
        z = -8.0 + i * 5.0
        p.append(Prop("CashPack_%d" % (i + 1), "line", pos=(-18.6, 3.51, z), size=(1.3, 0.62, 0.9),
                      color=gold, material="Metal", shadow=True))
    p.append(Prop("CashPackStack", "line", pos=(-18.6, 4.13, 4.0), size=(1.3, 0.62, 0.9),
                  color=gold_deep, material="Metal", shadow=True))

    # чеканный пресс
    for sx in (-1.25, 1.25):
        p.append(Prop("PressColumn_%s" % ("L" if sx < 0 else "R"), "press",
                      pos=(-18.6 + sx, 4.6, 13.2), size=(0.7, 6.6, 0.7),
                      color=d3, material="Metal", collide=True, shadow=True))
    p.append(Prop("PressHead", "press", pos=(-18.6, 8.2, 13.2), size=(3.4, 0.9, 2.0),
                  color=d3, material="Metal", shadow=True))
    p.append(Prop("PressDie", "press", pos=(-18.6, 3.4, 13.2), size=(2.6, 1.6, 1.6),
                  color=gold_deep, material="Metal", shadow=True))
    p.append(Prop("PressAnvil", "press", pos=(-18.6, 2.4, 13.2), size=(3.0, 0.5, 1.8),
                  color=PAL["steelDark"], material="Metal", shadow=True))
    p.append(Prop("PressLamp", "press", kind="ball", pos=(-18.6, 9.1, 13.2),
                  size=(0.7, 0.7, 0.7), color=PAL["red"], material="Neon", pulse=0.35))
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
    for z in (-8.7, -2.9, 2.9, 8.7):
        p.append(Prop("PipeHanger_%s" % str(z).replace("-", "m").replace(".", "p"), "pipe", kind="beam",
                      pos=(-18.4, 15.3, z), to=(-18.4, 13.6, z),
                      size=(0.16, 0.16, 0), color=PAL["steelDark"], material="Metal"))

    # ── большой циферблат на восточной стене ──────────────────────────────
    p.append(Prop("GaugeCase", "gauge", kind="cyl", axis="X", pos=(21.5, 8.0, 1.0),
                  size=(4.6, 4.6, 0.6), color=d2, material="Metal", shadow=True))
    p.append(Prop("GaugeFace", "gauge", kind="cyl", axis="X", pos=(21.15, 8.0, 1.0),
                  size=(3.9, 3.9, 0.14), color="#0E1420", material="SmoothPlastic", shadow=True))
    p.append(Prop("GaugeNeedle", "gauge", kind="beam", pos=(21.0, 8.0, 1.0),
                  to=(21.0, 9.6, 0.2), size=(0.16, 0.16, 0), color=PAL["red"], material="Neon"))
    p.append(Prop("GaugeHub", "gauge", kind="cyl", axis="X", pos=(20.95, 8.0, 1.0),
                  size=(0.6, 0.6, 0.2), color=gold, material="Metal"))
    for i in range(3):
        a = math.radians(120 + i * 60)
        p.append(Prop("GaugeTick_%d" % (i + 1), "gauge", kind="ball",
                      pos=(21.0, 8.0 + math.sin(a) * 1.7, 1.0 + math.cos(a) * 1.7),
                      size=(0.22, 0.22, 0.22), color=gold, material="Neon"))
    p.append(Prop("GaugePlate", "gauge", pos=(21.2, 11.2, 1.0), size=(0.2, 1.0, 3.0),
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
                  size=(0.6, 0.6, 0.6), color=gold, material="Neon", pulse=0.25))
    for i in range(3):
        p.append(Prop("BoostButton_%d" % (i + 1), "boost", kind="ball",
                      pos=(18.35, 2.1, -8.6 + i * 0.6), size=(0.3, 0.3, 0.3),
                      color=gold, material="Neon"))

    # ── пост охраны у хранилища ───────────────────────────────────────────
    p.append(Prop("GuardPedestal", "guard", pos=(6.0, 1.92, 13.0), size=(1.6, 1.2, 1.6),
                  color=d2, material="Metal", collide=True, shadow=True))
    p.append(Prop("GuardPost", "guard", kind="cyl", axis="Y", pos=(6.0, 3.4, 13.0),
                  size=(0.4, 0.4, 2.0), color=PAL["steelDark"], material="Metal", shadow=True))
    p.append(Prop("GuardLamp", "guard", kind="ball", pos=(6.0, 4.6, 13.0),
                  size=(0.6, 0.6, 0.6), color=PAL["green"], material="Neon", pulse=0.2))
    p.append(Prop("GuardLever", "guard", kind="beam", pos=(6.0, 2.9, 13.0),
                  to=(6.7, 3.4, 13.0), size=(0.18, 0.18, 0), color=gold, material="Metal"))
    p.append(Prop("GuardPlate", "guard", pos=(6.0, 5.4, 12.75), size=(1.8, 0.8, 0.16),
                  color="#10141F", material="SmoothPlastic", shadow=True,
                  text="ПОСТ ОХРАНЫ", text_color=gold, text_face="Front"))

    # ── золотые трофеи у восточной стены ──────────────────────────────────
    for i, (z, col) in enumerate(((-2.0, "#B87333"), (3.0, "#C8D0DA"), (8.0, gold))):
        p.append(Prop("TrophyPedestal_%d" % (i + 1), "trophy", pos=(19.8, 2.0, z),
                      size=(2.4, 1.4, 2.4), color=d2, material="Metal", shadow=True))
        p.append(Prop("TrophyCup_%d" % (i + 1), "trophy", kind="cyl", axis="Y",
                      pos=(19.8, 3.2, z), size=(1.1, 1.1, 0.9), color=col, material="Metal",
                      shadow=True, pulse=0.1))
        p.append(Prop("TrophyGlow_%d" % (i + 1), "trophy", kind="cyl", axis="Y",
                      pos=(19.8, 1.36, z), size=(2.8, 2.8, 0.08), color=col, material="Neon",
                      transparency=0.55, allow_door=True))

    # ── доска рекордов на задней стене ────────────────────────────────────
    p.append(Prop("RankBoard", "board", pos=(-13.5, 9.5, 15.85), size=(7.4, 4.6, 0.2),
                  color="#10141F", material="SmoothPlastic", shadow=True,
                  text="РЕЙТИНГ ФАБРИК\n1. —\n2. —\n3. —", text_color=gold, text_face="Front"))
    p.append(Prop("RankBoardFrame", "board", pos=(-13.5, 9.5, 15.65), size=(8.0, 5.2, 0.16),
                  color=gold_deep, material="Metal", shadow=True))

    # ── неоновая разметка пола ─────────────────────────────────────────────
    for sx in (-1, 1):
        p.append(Prop("RunwayLine_%s" % ("L" if sx < 0 else "R"), "floor",
                      pos=(sx * 3.6, 1.35, 0.0), size=(0.22, 0.06, 28.0),
                      color=gold, material="Neon", allow_door=True))
    for i in range(5):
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
    for sx in (-1, 1):
        p.append(Prop("CableCollector_%s" % ("W" if sx < 0 else "E"), "cable", kind="beam",
                      pos=(sx * 13.8, 14.8, -13.0), to=(sx * 13.8, 14.8, 13.0),
                      size=(0.34, 0.34, 0), color=gold_deep, material="Metal"))
        p.append(Prop("CableLink_%s" % ("W" if sx < 0 else "E"), "cable", kind="beam",
                      pos=(sx * 21.4, 14.8, 0.0), to=(sx * 13.8, 14.8, 0.0),
                      size=(0.34, 0.34, 0), color=gold_deep, material="Metal"))
    for i, (sx, z) in enumerate(((-1, -11.6), (-1, -5.8), (-1, 0.0), (-1, 5.8), (-1, 11.6),
                                 (1, -11.6), (1, -5.8), (1, 0.0), (1, 5.8), (1, 11.6))):
        p.append(Prop("CableDrop_%02d" % (i + 1), "cable", kind="cyl", axis="Y",
                      pos=(sx * 13.8, 8.6, z), size=(0.26, 0.26, 12.4),
                      color=gold, material="Neon"))

    return p


# ════════════════════════════════════════════════════════════════════════════
#  ЦЕХ «ИССЛЕДОВАТЕЛЬСКАЯ ЛАБОРАТОРИЯ» (Igra: Research Lab)
# ════════════════════════════════════════════════════════════════════════════


def research_props():
    p = []
    cyan = PAL["cyan"]
    cyan_deep = PAL["cyanDeep"]
    d1, d2, d3 = PAL["shell1"], PAL["shell2"], PAL["shell3"]

    # ── голографическое ядро у дальней стены ──────────────────────────────
    p.append(Prop("CorePedestal", "core", kind="cyl", axis="Y", pos=(0, 1.85, 10.5),
                  size=(7.0, 7.0, 1.0), color=d2, material="Metal", collide=True, shadow=True))
    p.append(Prop("CorePedestalRing", "core", kind="cyl", axis="Y", pos=(0, 2.45, 10.5),
                  size=(6.0, 6.0, 0.2), color=cyan, material="Neon"))
    p.append(Prop("CoreColumn", "core", kind="cyl", axis="Y", pos=(0, 5.3, 10.5),
                  size=(1.8, 1.8, 5.4), color=d3, material="Metal", shadow=True))
    p.append(Prop("CoreCollar", "core", kind="cyl", axis="Y", pos=(0, 8.2, 10.5),
                  size=(2.8, 2.8, 0.5), color=d1, material="Metal", shadow=True))
    p.append(Prop("CoreGlass", "core", kind="ball", pos=(0, 10.0, 10.5),
                  size=(5.6, 5.6, 5.6), color=PAL["glass"], material="Glass", transparency=0.5))
    p.append(Prop("CoreOrb", "core", kind="ball", pos=(0, 10.0, 10.5),
                  size=(2.5, 2.5, 2.5), color=cyan, material="Neon", pulse=0.1))
    p.append(Prop("CorePupil", "core", kind="ball", pos=(0, 10.0, 10.0),
                  size=(0.9, 0.9, 0.9), color="#0A1420", material="SmoothPlastic"))
    add_ring(p, "CoreRingA", "core", V(0, 10.0, 10.5), 3.5, 6, cyan, thickness=0.14, tilt=22, plane="Z")
    add_ring(p, "CoreRingB", "core", V(0, 10.0, 10.5), 3.9, 6, cyan_deep, thickness=0.12, tilt=-24,
             phase=math.pi / 10, plane="Z")
    for i, (dx, dy, dz, col) in enumerate((
            (3.4, 0.9, 0.0, cyan), (-3.2, -1.1, 0.6, "#7DE8FF"),
            (0.0, 1.3, -3.4, cyan), (0.5, -1.4, 3.2, "#7DE8FF"))):
        p.append(Prop("CoreIcon_%d" % (i + 1), "core", kind="ball", pos=(dx, 10.0 + dy, 10.5 + dz),
                      size=(0.7, 0.7, 0.7), color=col, material="Neon", pulse=0.22))
    p.append(Prop("CoreBeam", "core", kind="cyl", axis="Y", pos=(0, 4.9, 10.5),
                  size=(1.8, 1.8, 4.6), color=cyan, material="Neon", transparency=0.82,
                  allow_door=True))
    p.append(Prop("CoreMedallion", "core", kind="cyl", axis="Y", pos=(0, 1.37, 10.5),
                  size=(4.0, 4.0, 0.1), color=cyan_deep, material="Neon", transparency=0.5,
                  allow_door=True))
    p.append(Prop("CoreScale", "core", kind="beam", pos=(0, 2.6, 10.5), to=(0, 3.4, 10.5),
                  size=(1.2, 1.2, 0), color=cyan, material="Neon"))

    # ── экран исследования и вывеска ──────────────────────────────────────
    p.append(Prop("ResearchScreen", "screen", pos=(-13.5, 10.2, 15.85), size=(10.0, 4.8, 0.2),
                  color="#0A1420", material="SmoothPlastic", shadow=True,
                  text="RESEARCH LAB\nЗНАНИЙ  0%\nПРОГРЕСС  0%", text_color=cyan, text_face="Front"))
    p.append(Prop("ResearchScreenFrame", "screen", pos=(-13.5, 10.2, 15.68), size=(10.8, 5.6, 0.14),
                  color=d3, material="Metal", shadow=True))
    p.append(Prop("ResearchProgress", "screen", pos=(-13.5, 8.2, 15.6), size=(8.4, 0.4, 0.12),
                  color=cyan, material="Neon"))
    p.append(Prop("LabWallSign", "screen", pos=(0, 14.1, 15.85), size=(21.0, 2.2, 0.2),
                  color="#0A1420", material="SmoothPlastic", shadow=True,
                  text="ИССЛЕДОВАТЕЛЬСКАЯ ЛАБОРАТОРИЯ", text_color=cyan, text_face="Front"))
    p.append(Prop("LabWallSignGlow", "screen", pos=(0, 12.8, 15.7), size=(21.0, 0.16, 0.12),
                  color=cyan, material="Neon"))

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
    for i in range(3):
        p.append(Prop("TestTube_%d" % (i + 1), "bench", kind="cyl", axis="Y",
                      pos=(-19.9 + i * 0.8, 3.35, 0.6), size=(0.42, 0.42, 1.4),
                      color=("#7DE8FF", "#A97DF0", "#5BE39B")[i],
                      material="Glass", transparency=0.25))

    # ── голографические панели-«API» на восточной стене ───────────────────
    for i, z in enumerate((-5.0, 5.0)):
        p.append(Prop("ApiPanel_%d" % (i + 1), "api", pos=(21.6, 5.2, z), size=(0.3, 2.6, 3.6),
                      color="#0A1420", material="SmoothPlastic", shadow=True))
        for k in range(3):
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
    for i in range(5):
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
    for sx in (-1, 1):
        p.append(Prop("CableCollector_%s" % ("W" if sx < 0 else "E"), "cable", kind="beam",
                      pos=(sx * 13.6, 13.6, -13.0), to=(sx * 13.6, 13.6, 13.0),
                      size=(0.34, 0.34, 0), color=cyan_deep, material="Metal"))
        p.append(Prop("CableLink_%s" % ("W" if sx < 0 else "E"), "cable", kind="beam",
                      pos=(sx * 21.4, 13.6, 0.0), to=(sx * 13.6, 13.6, 0.0),
                      size=(0.34, 0.34, 0), color=cyan_deep, material="Metal"))
    for i, (sx, z) in enumerate(((-1, -11.6), (-1, -5.8), (-1, 0.0), (-1, 5.8), (-1, 11.6),
                                 (1, -11.6), (1, -5.8), (1, 0.0), (1, 5.8), (1, 11.6))):
        p.append(Prop("CableDrop_%02d" % (i + 1), "cable", kind="cyl", axis="Y",
                      pos=(sx * 13.6, 8.5, z), size=(0.26, 0.26, 10.6),
                      color=cyan, material="Neon"))

    # ── голографические консоли над открытыми местами ─────────────────────
    for i, (x, z) in enumerate(((-10.5, -11.6), (-10.5, -5.8), (-10.5, 0.0))):
        p.append(Prop("StationDesk_%d" % (i + 1), "station", pos=(x, 3.6, z),
                      size=(2.6, 0.3, 2.0), color=d2, material="Metal", shadow=True))
        p.append(Prop("StationScreen_%d" % (i + 1), "station", pos=(x, 4.7, z),
                      size=(2.4, 1.7, 0.12), color="#0A1420", material="SmoothPlastic", shadow=True,
                      text=("УРОВЕНЬ 1", "УРОВЕНЬ 2", "УРОВЕНЬ 3")[i], text_color=cyan,
                      text_face="Front"))
        p.append(Prop("StationBeam_%d" % (i + 1), "station", kind="cyl", axis="Y",
                      pos=(x, 3.05, z), size=(0.5, 0.5, 0.6), color=cyan, material="Neon",
                      transparency=0.75))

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

    # ── колба-реактор с двойной спиралью ──────────────────────────────────
    p.append(Prop("FlaskPlinth", "flask", kind="cyl", axis="Y", pos=(0, 1.62, 11.0),
                  size=(8.4, 8.4, 0.6), color=d2, material="Metal", collide=True, shadow=True))
    p.append(Prop("FlaskPlinthRing", "flask", kind="cyl", axis="Y", pos=(0, 2.02, 11.0),
                  size=(7.2, 7.2, 0.2), color=violet, material="Neon"))
    p.append(Prop("FlaskGlass", "flask", kind="ball", pos=(0, 4.7, 11.0),
                  size=(6.4, 6.6, 6.4), color=PAL["glass"], material="Glass", transparency=0.55))
    p.append(Prop("FlaskLiquid", "flask", kind="ball", pos=(0, 4.2, 11.0),
                  size=(4.8, 5.0, 4.8), color=violet, material="Neon", transparency=0.35, pulse=0.1))
    p.append(Prop("FlaskNeck", "flask", kind="cyl", axis="Y", pos=(0, 8.6, 11.0),
                  size=(2.4, 2.4, 1.4), color=PAL["glass"], material="Glass", transparency=0.4))
    p.append(Prop("FlaskCollar", "flask", kind="cyl", axis="Y", pos=(0, 9.5, 11.0),
                  size=(3.2, 3.2, 0.4), color=PAL["steel"], material="Metal", shadow=True))
    p.append(Prop("FlaskCap", "flask", kind="cyl", axis="Y", pos=(0, 10.0, 11.0),
                  size=(2.0, 2.0, 0.6), color=violet, material="Neon"))
    for y in (3.0, 6.2):
        p.append(Prop("FlaskBand_%.0f" % y, "flask", kind="cyl", axis="Y", pos=(0, y, 11.0),
                      size=(6.8, 6.8, 0.24), color=d3, material="Metal", shadow=True))
        p.append(Prop("FlaskBandGlow_%.0f" % y, "flask", kind="cyl", axis="Y", pos=(0, y + 0.2, 11.0),
                      size=(6.9, 6.9, 0.1), color=violet, material="Neon"))
    for i in range(4):
        a = math.radians(i * 90 + 45)
        p.append(Prop("FlaskRail_%d" % (i + 1), "flask", kind="cyl", axis="Y",
                      pos=(math.cos(a) * 3.6, 5.5, 11.0 + math.sin(a) * 3.3),
                      size=(0.34, 0.34, 7.4), color=PAL["steelDark"], material="Metal", shadow=True))

    # двойная спираль внутри колбы
    helix_center = V(0, 2.6, 11.0)
    nodes = [[], []]
    for strand in range(2):
        for step in range(6):
            a = step * math.radians(45) + strand * math.pi
            pt = V(helix_center.x + math.cos(a) * 2.3,
                   helix_center.y + step * 0.72,
                   helix_center.z + math.sin(a) * 2.1)
            nodes[strand].append(pt)
    for strand in range(2):
        for i in range(len(nodes[strand]) - 1):
            p.append(Prop("HelixLink_%d_%d" % (strand + 1, i + 1), "flask", kind="beam",
                          pos=nodes[strand][i].tup(), to=nodes[strand][i + 1].tup(),
                          size=(0.18, 0.18, 0),
                          color=violet if strand == 0 else cyan, material="Neon"))
    for step in range(1, 6, 2):
        p.append(Prop("HelixRung_%d" % (step + 1), "flask", kind="beam",
                      pos=nodes[0][step].tup(), to=nodes[1][step].tup(),
                      size=(0.14, 0.14, 0), color=PAL["glass"], material="Metal"))
    p.append(Prop("HelixHub", "flask", kind="cyl", axis="Y", pos=(0, 2.55, 11.0),
                  size=(1.0, 1.0, 0.6), color=violet_deep, material="Metal", shadow=True))

    # ── экран биолаборатории ───────────────────────────────────────────────
    p.append(Prop("BioScreen", "screen", pos=(12.0, 9.6, 15.85), size=(8.4, 4.4, 0.2),
                  color="#120A1F", material="SmoothPlastic", shadow=True,
                  text="ЭВОЛЮЦИЯ\nРЕДКОСТЬ\n0%", text_color=violet, text_face="Front"))
    p.append(Prop("BioScreenFrame", "screen", pos=(12.0, 9.6, 15.68), size=(9.2, 5.2, 0.14),
                  color=d3, material="Metal", shadow=True))
    p.append(Prop("BioWallSign", "screen", pos=(-12.0, 12.6, 15.85), size=(15.0, 2.2, 0.2),
                  color="#120A1F", material="SmoothPlastic", shadow=True,
                  text="БИОЛАБОРАТОРИЯ", text_color=violet, text_face="Front"))
    p.append(Prop("BioWallSignGlow", "screen", pos=(-12.0, 11.3, 15.7), size=(15.0, 0.16, 0.12),
                  color=violet, material="Neon"))

    # ── сканирующая арка вокруг колбы ──────────────────────────────────────
    for sx in (-1, 1):
        p.append(Prop("ScannerPost_%s" % ("L" if sx < 0 else "R"), "scanner",
                      pos=(sx * 5.6, 5.05, 11.0), size=(0.6, 7.4, 0.6),
                      color=d3, material="Metal", collide=True, shadow=True))
        p.append(Prop("ScannerStrip_%s" % ("L" if sx < 0 else "R"), "scanner",
                      pos=(sx * 5.6, 5.05, 10.6), size=(0.2, 6.6, 0.14),
                      color=violet, material="Neon"))
    p.append(Prop("ScannerTop", "scanner", pos=(0, 11.2, 11.0), size=(11.8, 0.6, 0.8),
                  color=d3, material="Metal", shadow=True))
    p.append(Prop("ScannerTopGlow", "scanner", pos=(0, 10.8, 10.6), size=(11.0, 0.16, 0.14),
                  color=violet, material="Neon"))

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
    for i in range(3):
        p.append(Prop("ConsoleButton_%d" % (i + 1), "console", kind="ball",
                      pos=(16.9, 3.9, -3.4 + i * 1.4), size=(0.34, 0.34, 0.34),
                      color=violet if i % 2 == 0 else PAL["green"], material="Neon"))

    # ── неоновая разметка пола ─────────────────────────────────────────────
    for sx in (-1, 1):
        p.append(Prop("RunwayLine_%s" % ("L" if sx < 0 else "R"), "floor",
                      pos=(sx * 4.0, 1.35, -4.0), size=(0.22, 0.06, 18.0),
                      color=violet, material="Neon", allow_door=True))
    for i in range(5):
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
    for sx in (-1, 1):
        p.append(Prop("CableCollector_%s" % ("W" if sx < 0 else "E"), "cable", kind="beam",
                      pos=(sx * 13.4, 14.6, -13.0), to=(sx * 13.4, 14.6, 13.0),
                      size=(0.34, 0.34, 0), color=violet_deep, material="Metal"))
        p.append(Prop("CableLink_%s" % ("W" if sx < 0 else "E"), "cable", kind="beam",
                      pos=(sx * 20.4, 14.6, 0.0), to=(sx * 13.4, 14.6, 0.0),
                      size=(0.34, 0.34, 0), color=violet_deep, material="Metal"))
    for i, (sx, z) in enumerate(((-1, -11.6), (-1, -5.8), (-1, 0.0), (-1, 5.8), (-1, 11.6),
                                 (1, -11.6), (1, -5.8), (1, 0.0), (1, 5.8), (1, 11.6))):
        p.append(Prop("CableDrop_%02d" % (i + 1), "cable", kind="cyl", axis="Y",
                      pos=(sx * 13.4, 8.6, z), size=(0.26, 0.26, 12.4),
                      color=violet, material="Neon"))

    return p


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


def audit_all():
    problems = []
    total = 0
    for key in ("Money", "Research", "Upgrade"):
        props = PROP_BUILDERS[key]()
        total += audit_lab(key, props, problems)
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
        out.append("\t\taccent = \"%s\"," % spec["accent"])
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
        for pr in PROP_BUILDERS[key]():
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
    print("АУДИТ OK · пропов всего %d" % total)
