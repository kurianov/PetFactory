# -*- coding: utf-8 -*-
"""Офлайн-рендер карты Pet Factory: perspective-растеризация без внешних библиотек.

Сцена берётся из tools/dump_scene.py (реальная геометрия, собранная
модулями проекта на эмуляторе Roblox API). Здесь — мини-рендер: камера,
плоское затенение, неон, стекло, туман, вывод PNG.

Запуск:
    python3 tools/render_scene.py --scene build/scene.txt --out renders
    python3 tools/render_scene.py --list
"""
import argparse
import math
import os
import struct
import sys
import zlib

# ══════════════════════════════════════════════════════════════
#  ВЕКТОРЫ
# ══════════════════════════════════════════════════════════════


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

    def dot(self, o):
        return self.x * o.x + self.y * o.y + self.z * o.z

    def cross(self, o):
        return V(self.y * o.z - self.z * o.y,
                 self.z * o.x - self.x * o.z,
                 self.x * o.y - self.y * o.x)

    def norm(self):
        m = math.sqrt(self.x * self.x + self.y * self.y + self.z * self.z)
        if m < 1e-9:
            return V(0, 0, 0)
        return V(self.x / m, self.y / m, self.z / m)


def clamp(v, lo=0.0, hi=1.0):
    return lo if v < lo else (hi if v > hi else v)


# ══════════════════════════════════════════════════════════════
#  СЦЕНА
# ══════════════════════════════════════════════════════════════


class Part:
    __slots__ = ("name", "shape", "pos", "r", "u", "l", "size", "color", "mat", "transp")

    def __init__(self, name, shape, pos, r, u, l, size, color, mat, transp):
        self.name = name
        self.shape = shape
        self.pos = pos
        self.r, self.u, self.l = r, u, l
        self.size = size
        self.color = color
        self.mat = mat
        self.transp = transp

    @property
    def radius(self):
        hx = self.size.x * 0.5
        hy = self.size.y * 0.5
        hz = self.size.z * 0.5
        return math.sqrt(hx * hx + hy * hy + hz * hz)


def load_scene(path):
    parts = []
    frames = {}
    with open(path, encoding="utf-8") as fh:
        for line in fh:
            line = line.rstrip("\n")
            if not line:
                continue
            f = line.split("\t")
            if f[0].startswith("FRAME:"):
                frames.setdefault(f[0][6:], []).append((
                    V(float(f[2]), float(f[3]), float(f[4])),
                    V(float(f[5]), float(f[6]), float(f[7])),
                    V(float(f[8]), float(f[9]), float(f[10])),
                    V(float(f[11]), float(f[12]), float(f[13])),
                ))
                continue
            name, shape = f[0], f[1]
            v = [float(x) for x in f[2:14]]
            size = V(float(f[14]), float(f[15]), float(f[16]))
            color = (float(f[17]), float(f[18]), float(f[19]))
            mat = f[20]
            transp = float(f[21])
            parts.append(Part(name, shape,
                               V(v[0], v[1], v[2]),
                               V(v[3], v[4], v[5]),
                               V(v[6], v[7], v[8]),
                               V(v[9], v[10], v[11]),
                               size, color, mat, transp))
    return parts, frames


# ══════════════════════════════════════════════════════════════
#  ГЕОМЕТРИЯ ДЕТАЛЕЙ
# ══════════════════════════════════════════════════════════════

CYL_SEGMENTS = 14
BALL_SEG = 12
BALL_RINGS = 7


def block_faces(p):
    hx, hy, hz = p.size.x * 0.5, p.size.y * 0.5, p.size.z * 0.5
    r, u, l = p.r, p.u, p.l
    # индекс угла: 4*ix + 2*iy + iz, где ix/iy/iz = 0|1
    corners = {}
    for ix in (0, 1):
        for iy in (0, 1):
            for iz in (0, 1):
                corners[(ix, iy, iz)] = (p.pos
                                         + r * ((ix * 2 - 1) * hx)
                                         + u * ((iy * 2 - 1) * hy)
                                         + l * ((iz * 2 - 1) * hz))
    out = []
    quads = (
        ((0, 0, 0), (1, 0, 0), (1, 1, 0), (0, 1, 0), (0, 0, -1)),
        ((0, 0, 1), (1, 0, 1), (1, 1, 1), (0, 1, 1), (0, 0, 1)),
        ((0, 0, 0), (0, 0, 1), (0, 1, 1), (0, 1, 0), (-1, 0, 0)),
        ((1, 0, 0), (1, 0, 1), (1, 1, 1), (1, 1, 0), (1, 0, 0)),
        ((0, 0, 0), (1, 0, 0), (1, 1, 0), (0, 1, 0), (0, -1, 0)),
        ((0, 1, 0), (1, 1, 0), (1, 1, 1), (0, 1, 1), (0, 1, 0)),
    )
    for q in quads:
        idx = q[:4]
        nrm = q[4]
        verts = [corners[i] for i in idx]
        normal = (r * nrm[0] + u * nrm[1] + l * nrm[2]).norm()
        out.append((verts, normal))
    return out


def cylinder_faces(p):
    """Цилиндр Roblox: ось вдоль локального X, высота size.x, диаметр size.y."""
    height = p.size.x
    radius = p.size.y * 0.5
    axis, up_hint = p.r, p.u
    side = axis.cross(up_hint).norm()
    up = side.cross(axis).norm()
    ring_a, ring_b = [], []
    for i in range(CYL_SEGMENTS):
        a = 2.0 * math.pi * i / CYL_SEGMENTS
        off = side * (math.cos(a) * radius) + up * (math.sin(a) * radius)
        ring_a.append(p.pos + axis * (-height * 0.5) + off)
        ring_b.append(p.pos + axis * (height * 0.5) + off)
    out = []
    for i in range(CYL_SEGMENTS):
        j = (i + 1) % CYL_SEGMENTS
        a = 2.0 * math.pi * (i + 0.5) / CYL_SEGMENTS
        normal = (side * math.cos(a) + up * math.sin(a)).norm()
        out.append(([ring_a[i], ring_a[j], ring_b[j], ring_b[i]], normal))
    for ring, sign in ((ring_a, -1.0), (ring_b, 1.0)):
        verts = list(ring)
        normal = axis * sign
        out.append((verts, normal))
    return out


def ball_faces(p):
    radius = p.size.x * 0.5
    r, u, l = p.r, p.u, p.l
    verts = []
    for j in range(BALL_RINGS + 1):
        phi = math.pi * j / BALL_RINGS
        sp, cp = math.sin(phi), math.cos(phi)
        row = []
        for i in range(BALL_SEG):
            th = 2.0 * math.pi * i / BALL_SEG
            d = (r * (sp * math.cos(th)) + u * (sp * math.sin(th)) + l * cp).norm()
            row.append(p.pos + d * radius)
        verts.append(row)
    out = []
    for j in range(BALL_RINGS):
        for i in range(BALL_SEG):
            i2 = (i + 1) % BALL_SEG
            quad = [verts[j][i], verts[j][i2], verts[j + 1][i2], verts[j + 1][i]]
            center = V(0, 0, 0)
            for q in quad:
                center = center + q
            center = (center * 0.25 - p.pos).norm()
            out.append((quad, center))
    return out


def part_faces(p):
    if p.shape == "C":
        return cylinder_faces(p)
    if p.shape == "S":
        return ball_faces(p)
    return block_faces(p)


# ══════════════════════════════════════════════════════════════
#  КАМЕРА
# ══════════════════════════════════════════════════════════════


class Camera:
    def __init__(self, pos, target, fov=55.0, up=(0, 1, 0)):
        self.pos = pos
        self.fwd = (target - pos).norm()
        self.right = self.fwd.cross(V(*up)).norm()
        self.up = self.right.cross(self.fwd).norm()
        self.fov = fov


# ══════════════════════════════════════════════════════════════
#  РАСТЕРИЗАЦИЯ
# ══════════════════════════════════════════════════════════════

SKY_TOP = (0.043, 0.055, 0.094)
SKY_BOTTOM = (0.145, 0.176, 0.235)
SUN = V(-0.42, -0.82, -0.39).norm()


def render(parts, cam, width, height, near=0.35):
    fb = bytearray(width * height * 3)
    zbuf = [1e30] * (width * height)

    # Небо: вертикальный градиент + «земляная» дымка у горизонта.
    for y in range(height):
        t = y / float(height - 1)
        if t < 0.55:
            k = t / 0.55
            col = [SKY_TOP[i] + (SKY_BOTTOM[i] - SKY_TOP[i]) * k for i in range(3)]
        else:
            k = (t - 0.55) / 0.45
            col = [SKY_BOTTOM[i] * (1.0 - 0.45 * k) for i in range(3)]
        row = bytes(int(clamp(c) * 255) for c in col)
        base = y * width * 3
        fb[base:base + width * 3] = row * width

    f = (width * 0.5) / math.tan(math.radians(cam.fov) * 0.5)
    cx, cy = width * 0.5, height * 0.5
    cam_r, cam_u, cam_f, cam_p = cam.right, cam.up, cam.fwd, cam.pos

    opaque = []
    glass = []

    for p in parts:
        if p.transp >= 0.97:
            continue
        d = p.pos - cam_p
        dist = d.dot(cam_f)
        if dist < -p.radius * 2.2:
            continue
        if dist > 900:
            continue
        alpha = 1.0 - p.transp
        emissive = p.mat == "Neon"
        for verts, normal in part_faces(p):
            # в систему координат камеры
            cs = []
            ok = True
            for v in verts:
                dd = v - cam_p
                z = dd.dot(cam_f)
                if z < near:
                    ok = False
                    break
                cs.append((dd.dot(cam_r), dd.dot(cam_u), z))
            if not ok:
                continue
            # отсечение по экрану
            xs = [c[0] / c[2] for c in cs]
            ys = [c[1] / c[2] for c in cs]
            sx = [cx + v * f for v in xs]
            sy = [cy - v * f for v in ys]
            if max(sx) < 0 or min(sx) >= width or max(sy) < 0 or min(sy) >= height:
                continue
            face = (sx, sy, [1.0 / c[2] for c in cs], normal, p, alpha, emissive)
            (glass if alpha < 0.995 else opaque).append(face)

    # непрозрачные — с z-буфером
    for sx, sy, invz, normal, p, alpha, emissive in opaque:
        _fill(fb, zbuf, width, height, sx, sy, invz, normal, p, alpha, emissive, cam_p)

    # стекло — сортировка по глубине и альфа-смешивание
    glass.sort(key=lambda f: -sum((f[0][i] * 0 + 1.0 / f[2][i]) for i in range(len(f[0]))))
    for face in glass:
        sx, sy, invz, normal, p, alpha, emissive = face
        _blend(fb, zbuf, width, height, sx, sy, invz, normal, p, alpha, emissive, cam_p)

    return fb


def _shade(normal, p, cam_p, alpha, emissive):
    if emissive:
        return (min(1.0, p.color[0] * 1.25 + 0.10),
                min(1.0, p.color[1] * 1.25 + 0.10),
                min(1.0, p.color[2] * 1.25 + 0.10))
    diff = max(0.0, normal.dot(SUN))
    amb = 0.42
    inten = amb + 0.58 * diff
    out = []
    for i in range(3):
        c = p.color[i] * inten
        if p.mat == "Metal":
            c += 0.10 * diff * diff
        out.append(min(1.0, c))
    return tuple(out)


def _fill(fb, zbuf, width, height, sx, sy, invz, normal, p, alpha, emissive, cam_p):
    n = len(sx)
    ymin = max(0, int(min(sy)))
    ymax = min(height - 1, int(max(sy)) + 1)
    if ymax < ymin:
        return
    col = _shade(normal, p, cam_p, alpha, emissive)
    r = int(clamp(col[0]) * 255)
    g = int(clamp(col[1]) * 255)
    b = int(clamp(col[2]) * 255)
    edges = []
    for i in range(n):
        j = (i + 1) % n
        edges.append((sx[i], sy[i], invz[i], sx[j], sy[j], invz[j]))
    for y in range(ymin, ymax + 1):
        yc = y + 0.5
        xs = []
        for (x0, y0, z0, x1, y1, z1) in edges:
            if (y0 <= yc < y1) or (y1 <= yc < y0):
                t = (yc - y0) / (y1 - y0)
                xs.append((x0 + (x1 - x0) * t, z0 + (z1 - z0) * t))
        if len(xs) < 2:
            continue
        xs.sort()
        for k in range(0, len(xs) - 1, 2):
            xa, za = xs[k]
            xb, zb = xs[k + 1]
            ia = int(math.ceil(xa - 0.5))
            ib = int(math.floor(xb - 0.5))
            if ib < ia:
                continue
            if ia < 0:
                ia = 0
            if ib >= width:
                ib = width - 1
            span = xb - xa
            step = (zb - za) / span if span > 1e-9 else 0.0
            base = y * width
            for x in range(ia, ib + 1):
                iz = za + (x - xa) * step
                if iz <= 0:
                    continue
                z = 1.0 / iz
                idx = base + x
                if z < zbuf[idx]:
                    zbuf[idx] = z
                    o = idx * 3
                    fb[o] = r
                    fb[o + 1] = g
                    fb[o + 2] = b


def _blend(fb, zbuf, width, height, sx, sy, invz, normal, p, alpha, emissive, cam_p):
    n = len(sx)
    ymin = max(0, int(min(sy)))
    ymax = min(height - 1, int(max(sy)) + 1)
    if ymax < ymin:
        return
    col = _shade(normal, p, cam_p, alpha, emissive)
    cr, cg, cb = [int(clamp(c) * 255) for c in col]
    edges = []
    for i in range(n):
        j = (i + 1) % n
        edges.append((sx[i], sy[i], invz[i], sx[j], sy[j], invz[j]))
    for y in range(ymin, ymax + 1):
        yc = y + 0.5
        xs = []
        for (x0, y0, z0, x1, y1, z1) in edges:
            if (y0 <= yc < y1) or (y1 <= yc < y0):
                t = (yc - y0) / (y1 - y0)
                xs.append((x0 + (x1 - x0) * t, z0 + (z1 - z0) * t))
        if len(xs) < 2:
            continue
        xs.sort()
        for k in range(0, len(xs) - 1, 2):
            xa, za = xs[k]
            xb, zb = xs[k + 1]
            ia = int(math.ceil(xa - 0.5))
            ib = int(math.floor(xb - 0.5))
            if ib < ia:
                continue
            if ia < 0:
                ia = 0
            if ib >= width:
                ib = width - 1
            span = xb - xa
            step = (zb - za) / span if span > 1e-9 else 0.0
            base = y * width
            for x in range(ia, ib + 1):
                iz = za + (x - xa) * step
                if iz <= 0:
                    continue
                z = 1.0 / iz
                idx = base + x
                # Стекло рисуется там, где оно ближе непрозрачной поверхности.
                # Обратная проверка прятала бы сосуды и жидкость на переднем плане.
                if z > zbuf[idx]:
                    continue
                o = idx * 3
                fb[o] = int(fb[o] + (cr - fb[o]) * alpha)
                fb[o + 1] = int(fb[o + 1] + (cg - fb[o + 1]) * alpha)
                fb[o + 2] = int(fb[o + 2] + (cb - fb[o + 2]) * alpha)


# ══════════════════════════════════════════════════════════════
#  PNG
# ══════════════════════════════════════════════════════════════


def write_png(path, width, height, fb):
    raw = bytearray()
    stride = width * 3
    for y in range(height):
        raw.append(0)
        raw += fb[y * stride:(y + 1) * stride]
    comp = zlib.compress(bytes(raw), 6)

    def chunk(tag, data):
        return (struct.pack(">I", len(data)) + tag + data
                + struct.pack(">I", zlib.crc32(tag + data) & 0xffffffff))

    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", comp)
    png += chunk(b"IEND", b"")
    with open(path, "wb") as fh:
        fh.write(png)


# ══════════════════════════════════════════════════════════════
#  РАКУРСЫ
# ══════════════════════════════════════════════════════════════


def lab_point(frame, x, y, z):
    """Локальные координаты цеха -> мир. В Roblox Z-ось кадра = -LookVector."""
    pos, r, u, l = frame
    return pos + r * x + u * y - l * z


# (имя, смещение камеры в системе цеха, цель, fov)
VIEWS = {
    "Money": [
        # Фасад цеха. Камера снята сбоку от оси и не заходит за границу
        # участка: по оси банка стоит неоновый маяк на площади, а сам
        # участок делит с лабораторией общую площадь — строго по оси кадр
        # закрывался бы маяком и крышей соседнего цеха.
        ("01_facade", (24, 26, -56), (0, 8, 0), 55),
        # Три четверти: двускатная кровля с неоновым коньком и открытый
        # проём, в котором видно золото хранилища.
        ("02_front_left", (-62, 22, -86), (0, 9, 4), 52),
        # Цех с крыла-хранилища: видно и крыло, примыкающее к середине
        # правой стены, и скаты кровли над залом.
        ("03_side", (78, 18, 40), (14, 10, 0), 52),
        # Зал: золотая куча у стены, тележки с пачками и неоновые жилы.
        ("04_hall", (0, 7.5, -13.5), (0, 6.5, 9), 62),
        # Крупный план круглой створки: тёмный обод маховика, шесть
        # золотых спиц и ступица на литой створке. Проём стоит в центре
        # правой стены цеха (z = 0), поэтому камера смотрит на него с −Z.
        ("05_vault", (5.0, 8.0, -7.0), (23.0, 5.12, 0.0), 50),
        # Зал хранилища за круглой дверью: золотая куча, тележки с
        # пачками, мешки и манометр на дальней стенке.
        ("06_annex", (27.0, 4.2, -6.0), (39.0, 6.0, 4.0), 68),
        # Крыло-хранилище снаружи: крыша аннекса по центру правой стены.
        ("07_annex_out", (66, 34, 40), (20, 6, 0), 52),
    ],
    "Research": [
        # Камера сбоку от оси: по оси стоит неоновый маяк площади, и он
        # перекрывал бы купол обсерватории.
        ("01_facade", (20, 24, -58), (0, 9.5, 0), 52),
        ("02_front_left", (62, 22, -86), (0, 9, 4), 52),
        ("03_side", (-86, 20, -10), (0, 8, 6), 52),
        # Зал: пустая голубая колба в центре зала.
        ("04_hall", (0, 7.5, -13.5), (0, 6.5, 9), 62),
        # Крупный план пустой голубой футуристичной колбы: стеклянная сфера
        # на пьедестале, внутри ни жидкости, ни спирали.
        ("05_flask", (6.0, 6.0, -5.0), (0, 5.4, 11.0), 50),
        # Экран лаборатории с полосой прогресса. Камера сбоку от оси:
        # по оси кабельные спуски висят прямо перед щитом.
        ("06_screen", (-6.0, 9.6, 8.0), (-13.5, 9.4, 15.85), 62),
        # Стеллаж с колбами у дальней стены.
        ("07_bench", (-8.0, 5.0, -3.0), (-19.0, 3.5, -2.0), 58),
    ],
    "Upgrade": [
        # Фасад башни ДНК с неоновым кольцом: камера сбоку от оси,
        # иначе в кадр попадает маяк площади и рекламный щит.
        ("01_facade", (30, 26, -80), (0, 10, 0), 52),
        ("02_front_left", (-30, 24, -80), (0, 9, 0), 52),
        # Боковой ракурс с тыла: крыло-хранилище банка остаётся за
        # спиной и не загораживает башню.
        ("03_side", (-58, 32, 26), (0, 16, 0), 52),
        # Зал: колба знаний стоит в центре, на пьедестале.
        ("04_hall", (0, 7.5, -13.5), (0, 6.5, 9), 62),
        # Крупный план широкой круглой колбы с фиолетовой жидкостью.
        ("05_flask", (5.0, 6.5, -4.0), (0, 6.0, 11.0), 52),
        # Перегонный котёл у дальней стены.
        ("06_boiler", (-7.0, 5.0, -2.0), (-18.6, 4.0, -8.0), 58),
    ],
}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--scene", default=os.path.join("build", "scene.txt"))
    ap.add_argument("--out", default="renders")
    ap.add_argument("--width", type=int, default=960)
    ap.add_argument("--height", type=int, default=600)
    ap.add_argument("--only", default=None, help="фильтр по имени цеха или ракурса")
    ap.add_argument("--list", action="store_true")
    args = ap.parse_args()

    if args.list:
        for lab, views in VIEWS.items():
            for name, _, _, _ in views:
                print("%s/%s" % (lab.lower(), name))
        return 0

    parts, frames = load_scene(args.scene)
    os.makedirs(args.out, exist_ok=True)

    # Ракурсы ставятся по первому участку кольца (юг): там, где видны все три цеха.
    chosen = {}
    for lab, views in VIEWS.items():
        fr = frames.get(lab + "Lab")
        if not fr:
            continue
        # участок напротив центра (0, 0, -326..-376)
        best = min(fr, key=lambda f: (f[0].x ** 2 + (f[0].z + 350) ** 2))
        chosen[lab] = best

    for lab, views in VIEWS.items():
        if lab not in chosen:
            continue
        frame = chosen[lab]
        for name, cam_off, target_off, fov in views:
            tag = "%s/%s" % (lab.lower(), name)
            if args.only and args.only not in tag:
                continue
            campos = lab_point(frame, *cam_off)
            target = lab_point(frame, *target_off)
            cam = Camera(campos, target, fov)
            fb = render(parts, cam, args.width, args.height)
            path = os.path.join(args.out, tag.replace("/", "_") + ".png")
            write_png(path, args.width, args.height, fb)
            print("ok %s" % path)
    return 0


if __name__ == "__main__":
    sys.exit(main())
