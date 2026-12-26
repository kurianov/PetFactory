# -*- coding: utf-8 -*-
"""Выгружает построенную карту в текстовый файл для офлайн-рендера.

Сцена собирается настоящими модулями проекта на эмуляторе Roblox API
(tools/roblox_mock.luau): MapBuilder + PlotBuilder + ServerMain. Дальше
все BasePart выписываются в файл — по одной строке на деталь:

    имя \t форма \t позиция \t базис (right/up/look) \t размер \t цвет \t материал \t прозрачность

Форма: B — блок, C — цилиндр, S — шар. Отдельно выписываются опорные
кадры цехов (InteriorReferenceFrame) с префиксом «FRAME:».

Запуск:
    python3 tools/dump_scene.py                     # -> build/scene.txt
    python3 tools/dump_scene.py --out /tmp/scene.txt
"""
import argparse
import io
import os
import subprocess
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(REPO, "current", "v6.1")
MOCK = os.path.join(REPO, "tools", "roblox_mock.luau")

DUMP_LUAU = r'''
local ServerScriptService = game:GetService("ServerScriptService")
LoadScript(SERVERMAIN, "@ServerMain.server.lua")()

-- Демонстрационное заполнение колбы знаний: офлайн-рендер должен показать
-- сосуд с жидкостью в цехе Upgrade, а не пустое стекло.
local ResearchService = require(ServerScriptService.ResearchService)
for index = 1, 10 do
	ResearchService.setProgress(index, RESEARCH_FILL)
end

-- Содержимое хранилища в офлайн-сцене раскрыто целиком: без игрока
-- баланс пуст, и золотые кучи, тележки и башни купюр остались бы
-- невидимыми — рендер аннекса показал бы пустую комнату.
for _, inst in ipairs(workspace:GetDescendants()) do
	if inst:IsA("BasePart") and inst:GetAttribute("RevealAt") ~= nil then
		inst.Transparency = 0
		inst.CanCollide = false
		inst.CanQuery = true
	end
end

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
		emit(table.concat({
			inst.Name, shape,
			fmt(p.X), fmt(p.Y), fmt(p.Z),
			fmt(r.X), fmt(r.Y), fmt(r.Z),
			fmt(u.X), fmt(u.Y), fmt(u.Z),
			fmt(l.X), fmt(l.Y), fmt(l.Z),
			fmt(s.X), fmt(s.Y), fmt(s.Z),
			fmt(c.R), fmt(c.G), fmt(c.B),
			inst.Material.Name, fmt(inst.Transparency),
		}, "\t"))
	end
end

-- Опорные кадры цехов: по ним рендер ставит камеры.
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


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=os.path.join(REPO, "build", "scene.txt"))
    ap.add_argument("--luau", default="luau", help="путь к интерпретатору Luau")
    ap.add_argument("--fill", type=float, default=0.62,
                    help="заполнение колбы знаний для рендера (0…1)")
    args = ap.parse_args()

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

    driver = []
    driver.append("--!nonstrict\n")
    driver.append("local MOCK = (loadstring(%s, \"@mock.luau\"))()\n" % luau_str(read(MOCK)))
    driver.append("MOCK.setup({\n")
    for k, v in modules.items():
        driver.append("\t%s = %s,\n" % (k, luau_str(v)))
    driver.append("})\n\n")
    driver.append("MOCK.ENV.SERVERMAIN = %s\n\n" % luau_str(modules["ServerMain"]))
    dump_src = DUMP_LUAU.replace("RESEARCH_FILL", "%.4f" % args.fill)
    driver.append("local chunk = MOCK.loadWithEnv(%s, \"@dump.luau\")\n" % luau_str(dump_src))
    driver.append("chunk()\n")

    tmp = os.path.join(os.path.dirname(os.path.abspath(args.out)), "_dump_driver.luau")
    os.makedirs(os.path.dirname(os.path.abspath(args.out)), exist_ok=True)
    io.open(tmp, "w", encoding="utf-8").write("".join(driver))

    proc = subprocess.run([args.luau, tmp], capture_output=True, text=True)
    os.remove(tmp)
    if proc.returncode != 0:
        sys.stderr.write(proc.stdout[-4000:] + "\n" + proc.stderr[-4000:] + "\n")
        raise SystemExit("сборка сцены упала")

    out = proc.stdout
    i = out.find("===SCENE_START===")
    j = out.find("===SCENE_END===")
    if i < 0 or j < 0:
        sys.stderr.write(out[-4000:] + "\n")
        raise SystemExit("в выводе нет сцены")
    body = out[i + len("===SCENE_START==="):j].strip("\n")
    io.open(args.out, "w", encoding="utf-8").write(body + "\n")
    lines = body.split("\n")
    parts = sum(1 for line in lines if not line.startswith("FRAME:"))
    frames = len(lines) - parts
    print("сцена выгружена: %s (%d деталей, %d опорных кадров)" % (args.out, parts, frames))


if __name__ == "__main__":
    main()
