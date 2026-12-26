# -*- coding: utf-8 -*-
"""Визуальный QA анимаций интерьера (MapClientFX.client.lua).

Сцена собирается настоящими модулями проекта на эмуляторе Roblox API
(tools/roblox_mock.luau), потом поднимается клиентский движок движения
и сцена выгружается НЕСКОЛЬКО РАЗ — на разных моментах времени.
Рендер кладёт кадры в горизонтальную ленту: видно, куда реально едет
каждая деталь.

Запуск:
    python3 tools/motion_qa.py                     # -> renders/motion/
    python3 tools/motion_qa.py --only press        # только пресс
"""
import argparse
import io
import os
import subprocess
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(REPO, "current", "v6.1")
LUAU = os.path.join(REPO, "build", "luau", "luau")

# Моменты времени, в которые снимаются кадры (секунды).
# Моменты времени, в которые снимаются кадры (секунды). Восемь кадров на
# семь секунд: этого хватает, чтобы увидеть полный цикл самого медленного
# движения (лента, период 9 сек — почти целиком) и несколько циклов
# быстрых (мигание, период 1.4 сек).
TIMES = (0.0, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0)

# Тело драйвера: выполняется внутри окружения mock (MOCK, LoadScript, ...).
RUNNER = r'''
local ServerScriptService = game:GetService("ServerScriptService")

LoadScript(SERVERMAIN, "@ServerMain.server.lua")()

local ResearchService = require(ServerScriptService.ResearchService)
for index = 1, 10 do
	ResearchService.setProgress(index, RESEARCH_FILL)
end

for _, inst in ipairs(workspace:GetDescendants()) do
	if inst:IsA("BasePart") and inst:GetAttribute("RevealAt") ~= nil then
		inst.Transparency = 0
		inst.CanCollide = false
		inst.CanQuery = true
	end
end

-- Камера встаёт внутрь цеха: движок анимирует только детали ближе
-- MotionDistance (150 студов), а цеха стоят на кольце радиусом 326.
-- Стоит камера в центре кольца — анимируется всё, и результат врёт.
local cam = workspace.CurrentCamera
local labFrame, labParent = nil, nil
for _, inst in ipairs(workspace:GetDescendants()) do
	if inst:IsA("Model") and inst.Name == "MoneyLab" then
		local ref = inst:FindFirstChild("InteriorReferenceFrame")
		-- В эмуляторе CFrameValue зарегистрирован как обычный Instance,
		-- поэтому проверяем не класс, а наличие поля Value.
		if ref and ref.Value then
			labFrame = ref.Value
			labParent = inst.Parent
			break
		end
	end
end
if labFrame then cam.CFrame = labFrame * CFrame.new(0, 7, -13) end
-- Кадр цеха, где стоит камера, выдаём отдельной строкой: рендер должен
-- снимать ИМЕННО этот цех, иначе кадры будут из другого участка кольца.

-- Клиентский движок анимации: тот же файл MapClientFX.client.lua, что
-- и в игре, только подключённый вручную.
MOCK.loadWithEnv(CLIENTFX, "@MapClientFX.client.lua")()

-- Прокручиваем симуляцию до нужного момента: движок двигает детали по
-- своему внутреннему таймеру, поэтому кадр снимается «с середины» работы.
MOCK.step(FRAME_COUNT)

local lines = {}
local function emit(s)
	lines[#lines + 1] = s
end

local function fmt(v)
	return string.format("%.4f", v)
end

for _, inst in ipairs(workspace:GetDescendants()) do
	if inst:IsA("BasePart") then
		local cf = inst.CFrame
		local p, r, u, l = cf.Position, cf.RightVector, cf.UpVector, cf.LookVector
		local s = inst.Size
		local c = inst.Color
		local shape = "B"
		if inst.Shape == Enum.PartType.Cylinder then
			shape = "C"
		elseif inst.Shape == Enum.PartType.Ball then
			shape = "S"
		end
		local tr = inst.Transparency
		local ltm = inst.LocalTransparencyModifier
		if ltm and ltm > 0 then tr = math.min(1, tr + ltm) end
		emit(table.concat({
			inst.Name, shape,
			fmt(p.X), fmt(p.Y), fmt(p.Z),
			fmt(r.X), fmt(r.Y), fmt(r.Z),
			fmt(u.X), fmt(u.Y), fmt(u.Z),
			fmt(l.X), fmt(l.Y), fmt(l.Z),
			fmt(s.X), fmt(s.Y), fmt(s.Z),
			fmt(c.R), fmt(c.G), fmt(c.B),
			inst.Material.Name, fmt(tr),
		}, "\t"))
	end
end

for _, inst in ipairs(workspace:GetDescendants()) do
	if inst:IsA("CFrameValue") and inst.Name == "InteriorReferenceFrame" then
		local parent = inst.Parent
		local cf = inst.Value
		local p, r, u, l = cf.Position, cf.RightVector, cf.UpVector, cf.LookVector
		emit(table.concat({
			"FRAME:" .. (parent and parent.Name or "?"), "F",
			fmt(p.X), fmt(p.Y), fmt(p.Z),
			fmt(r.X), fmt(r.Y), fmt(r.Z),
			fmt(u.X), fmt(u.Y), fmt(u.Z),
			fmt(l.X), fmt(l.Y), fmt(l.Z),
			"0", "0", "0", "0", "0", "0", "None", "0",
		}, "\t"))
	end
end

-- Кадры всех трёх цехов того же участка: анимация идёт сразу в трёх
-- цехах (они стоят рядом), а рендер снимает каждый своим кадром.
if labParent then
	for _, child in ipairs(labParent:GetChildren()) do
		local ref = child:FindFirstChild("InteriorReferenceFrame")
		if ref and ref.Value then
			local p, r, u, l = ref.Value.Position, ref.Value.RightVector,
				ref.Value.UpVector, ref.Value.LookVector
			emit(table.concat({
				"FRAME:LAB_" .. child.Name, "F",
				fmt(p.X), fmt(p.Y), fmt(p.Z),
				fmt(r.X), fmt(r.Y), fmt(r.Z),
				fmt(u.X), fmt(u.Y), fmt(u.Z),
				fmt(l.X), fmt(l.Y), fmt(l.Z),
				"0", "0", "0", "0", "0", "0", "None", "0",
			}, "\t"))
		end
	end
end

print("===SCENE_START===")
print(table.concat(lines, "\n"))
print("===SCENE_END===")
'''


def luau_str(s):
    out = ['"']
    for ch in s:
        if ch == "\\":
            out.append("\\\\")
        elif ch == '"':
            out.append('\\"')
        elif ch == "\n":
            out.append("\\n")
        elif ch == "\r":
            out.append("\\r")
        elif ch == "\t":
            out.append("\\t")
        elif ord(ch) < 32:
            out.append("\\%d" % ord(ch))
        else:
            out.append(ch)
    out.append('"')
    return "".join(out)


def read(path):
    return io.open(path, encoding="utf-8").read()


def _source_signature():
    """Отпечаток исходников: сцена пересобирается только если они менялись."""
    import hashlib
    h = hashlib.sha256()
    files = [os.path.join(SRC, n) for n in (
        "MapConfig.lua", "MapBuilder.lua", "PlotBuilder.lua", "PlotService.lua",
        "VaultService.lua", "ResearchService.lua", "SlotService.lua",
        "ServerMain.server.lua", "MapClientFX.client.lua")]
    files.append(os.path.join(REPO, "tools", "roblox_mock.luau"))
    for f in files:
        h.update(os.path.basename(f).encode("utf-8"))
        h.update(read(f).encode("utf-8"))
    return h.hexdigest()


def dump_scene(frames, luau_bin, fill):
    """Собирает карту, гоняет клиентский движок `frames` тиков и пишет сцену.

    Готовый кадр кэшируется: перерисовка ленты не должна заново собирать
    всю карту — только если исходники действительно изменились.
    """
    build = os.path.join(REPO, "build")
    os.makedirs(build, exist_ok=True)
    out = os.path.join(build, "motion_scene_%03d.txt" % frames)
    stamp = out + ".stamp"
    source_sig = _source_signature()
    if os.path.exists(out) and os.path.exists(stamp):
        if io.open(stamp, encoding="utf-8").read() == source_sig:
            print("сцена t=%.2f (%d тиков) — из кэша" % (frames / 60.0, frames))
            return out
    modules = {
        "MapConfig": read(os.path.join(SRC, "MapConfig.lua")),
        "MapBuilder": read(os.path.join(SRC, "MapBuilder.lua")),
        "PlotBuilder": read(os.path.join(SRC, "PlotBuilder.lua")),
        "PlotService": read(os.path.join(SRC, "PlotService.lua")),
        "VaultService": read(os.path.join(SRC, "VaultService.lua")),
        "ResearchService": read(os.path.join(SRC, "ResearchService.lua")),
        "SlotService": read(os.path.join(SRC, "SlotService.lua")),
        "ServerMain": read(os.path.join(SRC, "ServerMain.server.lua")),
    }
    client = read(os.path.join(SRC, "MapClientFX.client.lua"))
    mock_src = read(os.path.join(REPO, "tools", "roblox_mock.luau"))

    runner = RUNNER.replace("RESEARCH_FILL", repr(float(fill)))
    runner = runner.replace("FRAME_COUNT", str(int(frames)))

    p = ["--!nonstrict\n\n"]
    p.append("local MOCK = (loadstring(%s, \"@mock.luau\"))()\n" % luau_str(mock_src))
    p.append("MOCK.setup({\n")
    for k in ("MapConfig", "MapBuilder", "PlotBuilder", "PlotService",
              "VaultService", "ResearchService", "SlotService"):
        p.append("\t%s = %s,\n" % (k, luau_str(modules[k])))
    p.append("})\n\n")
    p.append("MOCK.ENV.SERVERMAIN = %s\n\n" % luau_str(modules["ServerMain"]))
    p.append("MOCK.ENV.CLIENTFX = %s\n\n" % luau_str(client))
    p.append("local chunk = MOCK.loadWithEnv(%s, \"@runner.luau\")\n" % luau_str(runner))
    p.append("chunk()\n")

    script_path = os.path.join(build, "motion_dump.luau")
    io.open(script_path, "w", encoding="utf-8").write("".join(p))

    res = subprocess.run([luau_bin, script_path], capture_output=True, text=True)
    if res.returncode != 0:
        sys.stderr.write(res.stdout[-3000:] + "\n" + res.stderr[-3000:])
        raise SystemExit("ошибка сборки сцены (%d тиков)" % frames)
    text = res.stdout
    a = text.index("===SCENE_START===") + len("===SCENE_START===")
    b = text.index("===SCENE_END===")
    with io.open(out, "w", encoding="utf-8") as fh:
        fh.write(text[a:b])
    with io.open(stamp, "w", encoding="utf-8") as fh:
        fh.write(source_sig)
    return out


# ── Список объектов для визуальной проверки ───────────────────────────────
#
# (подпись, цех, цель в локальных координатах цеха, смещение камеры от
# цели, fov). Камера ставится вручную: нужно видеть конкретную деталь
# крупным планом, а не весь зал.
#
# Смещение камеры считается от цели: так камера всегда смотрит точно на
# движущуюся деталь, а её положение внутри зала остаётся осмысленным.
SHOTS = [
    # Пресс: голова бьёт вниз (press) — голова на (-18.6, 8.2, 13.2).
    ("01_press", "Money", (-18.6, 7.0, 13.2), (7.0, 1.5, -5.0), 42),
    # Пачка денег едет по конвейеру (travel) — по оси x = -18.6.
    ("02_conveyor", "Money", (-18.6, 3.5, 0.0), (7.0, 2.5, -5.0), 45),
    # Кольца ядра вращаются (spin) — вокруг (0, 9.8, 7).
    ("03_core", "Money", (0.0, 9.8, 7.0), (0.0, 1.0, -9.0), 46),
    # Подвесная лампа качается (sway) — на (-10.5, 12.5, -10.5).
    ("04_pendant", "Money", (-10.5, 12.3, -10.5), (3.2, -1.6, 3.4), 45),
    # Центрифуга: пробирки обходят барабан (orbit) — вокруг (17.6, 3.9, -10).
    ("05_centrifuge", "Research", (17.6, 3.9, -10.0), (-5.0, 2.2, 3.5), 45),
    # Манипулятор качается (sway) — у (16.5, 5.0, 5.0).
    ("06_arm", "Research", (16.5, 5.2, 5.0), (-5.5, 1.5, -3.5), 45),
    # Пар поднимается над котлом (steam) — у (-18.6, 9.2, -8).
    ("07_boiler", "Upgrade", (-18.6, 9.6, -8.0), (6.0, 0.5, 4.0), 45),
    # Спираль ДНК качается (sway) — вдоль z = 15.6, у западной стены.
    ("08_helix", "Upgrade", (-15.8, 5.3, 15.6), (0.0, 1.2, -11.0), 42),
]


def render_strip(scenes, out_dir, only):
    """Рендерит ленту кадров по одной движущейся детали."""
    sys.path.insert(0, os.path.join(REPO, "tools"))
    import render_scene as rs

    os.makedirs(out_dir, exist_ok=True)
    w, h = 240, 180
    written = []
    loaded = [rs.load_scene(s) for s in scenes]
    for tag, lab, target_off, cam_off, fov in SHOTS:
        if only and only not in tag:
            continue
        # Кадр цеха из того же участка, где шла анимация: он помечен
        # LAB_<Key>Lab. Иначе снимали бы участок с другой стороны кольца.
        fr = None
        cams = loaded[0][1].get("LAB_%sLab" % lab)
        if cams:
            fr = cams[0]
        else:
            labs = [k for k in loaded[0][1] if k.startswith(lab)]
            if not labs:
                print("пропуск %s: нет кадра цеха %s" % (tag, lab))
                continue
            fr = loaded[0][1][labs[0]][0]
        target = rs.lab_point(fr, *target_off)
        campos = rs.lab_point(fr, *(target_off[0] + cam_off[0],
                                      target_off[1] + cam_off[1],
                                      target_off[2] + cam_off[2]))
        cam = rs.Camera(campos, target, fov)

        strips = [rs.render(parts, cam, w, h) for parts, _ in loaded]

        # Склеиваем кадры в горизонтальную ленту. Буфер кадра построчный
        # (ряд = w*3 байт), поэтому каждый кадр кладётся построчно, а не
        # одним куском — иначе лента собирается в кашу.
        n = len(strips)
        fb = bytearray(w * n * h * 3)
        stride = w * n * 3
        for i, buf in enumerate(strips):
            for y in range(h):
                dst = y * stride + i * w * 3
                src = y * w * 3
                fb[dst:dst + w * 3] = buf[src:src + w * 3]
        path = os.path.join(out_dir, "%s.png" % tag)
        rs.write_png(path, w * n, h, fb)
        written.append(path)
        print("ok %s" % path)
    return written


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=os.path.join(REPO, "renders", "motion"))
    ap.add_argument("--luau", default=LUAU)
    ap.add_argument("--fill", type=float, default=0.62)
    ap.add_argument("--only", default=None)
    args = ap.parse_args()

    scenes = []
    for t in TIMES:
        frames = int(round(t * 60))
        path = dump_scene(frames, args.luau, args.fill)
        print("сцена t=%.2f (%d тиков) -> %s" % (t, frames, path))
        scenes.append(path)
    render_strip(scenes, args.out, args.only)
    return 0


if __name__ == "__main__":
    sys.exit(main())
