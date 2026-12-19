# -*- coding: utf-8 -*-
"""Офлайн-проверка карты Pet Factory (Luau).

Собирает единый Luau-скрипт: эмулятор Roblox API (tools/roblox_mock.luau)
+ реальные модули из current/v6.1. Запуск:

    python3 tools/verify_map.py            # собрать и напечатать путь к скрипту
    luau <путь>                            # прогнать проверки

Нужен интерпретатор Luau (сборка из исходников: make config=release luau).
"""
import io, os, sys, tempfile

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = sys.argv[1] if len(sys.argv) > 1 else os.path.join(REPO, "current", "v6.1")
MOCK = os.path.join(os.path.dirname(os.path.abspath(__file__)), "roblox_mock.luau")
OUT = os.path.join(tempfile.gettempdir(), "petfactory_map_check.luau")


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


mock_src = read(MOCK)
modules = {
    "MapConfig": read(os.path.join(SRC, "MapConfig.lua")),
    "MapBuilder": read(os.path.join(SRC, "MapBuilder.lua")),
    "PlotBuilder": read(os.path.join(SRC, "PlotBuilder.lua")),
    "ServerMain": read(os.path.join(SRC, "ServerMain.server.lua")),
}

runner = r'''
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local MapConfig = require(ReplicatedStorage.Shared.MapConfig)
local MapBuilder = require(ReplicatedStorage.Shared.MapBuilder)
local PlotBuilder = require(ReplicatedStorage.Shared.PlotBuilder)

local function line(ch)
	print("")
	print(string.rep("=", 60))
end

local failures = 0
local function check(label, ok, extra)
	print(string.format("[%s] %s%s", ok and "OK" or "FAIL", label, extra and (" — " .. tostring(extra)) or ""))
	if not ok then failures += 1 end
	return ok
end

line()
print("1. MapConfig.validate()")
local configOk = MapConfig.validate()
check("validate()", configOk)

line()
print("2. Сборка 10 участков")
local t0 = os.clock()
local plotsFolder = Instance.new("Folder")
plotsFolder.Name = "Plots"
plotsFolder.Parent = workspace
local plots = PlotBuilder.buildAll(MapConfig, plotsFolder)
print(string.format("    время: %.2f сек, участков: %d", os.clock() - t0, #plots))
check("buildAll вернул 10 участков", #plots == 10, #plots)

line()
print("3. Runtime-аудит интерьеров")
local interiorOk = PlotBuilder.validateInteriors(plots, MapConfig)
check("validateInteriors()", interiorOk)

line()
print("4. Бюджет деталей")
local function countParts(root)
	local n = 0
	for _, d in ipairs(root:GetDescendants()) do
		if d:IsA("BasePart") then n += 1 end
	end
	return n
end
local total, maxPlot, maxName = 0, 0, ""
for _, p in ipairs(plots) do
	local c = countParts(p)
	total += c
	if c > maxPlot then maxPlot, maxName = c, p.Name end
end
print(string.format("    участки: %d деталей всего, максимум %d (%s)", total, maxPlot, maxName))
check("на участок не больше " .. MapConfig.Budgets.PerPlot, maxPlot <= MapConfig.Budgets.PerPlot, maxPlot)

line()
print("5. Слоты: открытые и закрытые")
local slotCount, openCount, lockedCount = 0, 0, 0
for _, p in ipairs(plots) do
	for _, d in ipairs(p:GetDescendants()) do
		if d:IsA("Model") and string.find(d.Name, "PetSlot_", 1, true) then
			slotCount += 1
			local isGhost = false
			for _, s in ipairs(d:GetDescendants()) do
				if s:IsA("BasePart") and string.find(s.Name, "SlotGhost", 1, true) then isGhost = true end
			end
			if isGhost then lockedCount += 1 else openCount += 1 end
		end
	end
end
print(string.format("    мест: %d, открытых: %d, закрытых: %d", slotCount, openCount, lockedCount))
local labs = 3
check("10 мест на каждый цех", slotCount == MapConfig.Slots.Count * labs * #plots, slotCount)
check("открытых мест = OpenCount на цех", openCount == MapConfig.Slots.OpenCount * labs * #plots, openCount)
check("закрытых мест = остальные", lockedCount == (MapConfig.Slots.Count - MapConfig.Slots.OpenCount) * labs * #plots, lockedCount)

line()
print("6. Полная сборка карты (ServerMain)")
local t1 = os.clock()
local Map = nil
local okServer, errServer = pcall(function()
	LoadScript(SERVERMAIN, "@ServerMain.server.lua")()
end)
print(string.format("    время: %.2f сек", os.clock() - t1))
if not okServer then
	print("    ОШИБКА: " .. tostring(errServer))
	failures += 1
end

line()
print("ИТОГО: " .. (failures == 0 and "все проверки пройдены" or (failures .. " провалов")))
if failures > 0 then error("проверки не пройдены: " .. failures) end
'''

p = []
p.append("--!nonstrict\n-- Драйвер офлайн-проверки (генерируется build_combined.py)\n\n")
p.append("local MOCK = (loadstring(" + luau_str(mock_src) + ', "@mock.luau"))()\n')
p.append("MOCK.setup({\n")
for k in ("MapConfig", "MapBuilder", "PlotBuilder"):
    p.append("\t%s = %s,\n" % (k, luau_str(modules[k])))
p.append("})\n\n")
p.append("MOCK.ENV.SERVERMAIN = %s\n\n" % luau_str(modules["ServerMain"]))
p.append("local chunk = MOCK.loadWithEnv(RUNNER, \"@runner.luau\")\n")
p.append("chunk()\n")

body = "".join(p)
body = body.replace("local chunk = MOCK.loadWithEnv(RUNNER", "local chunk = MOCK.loadWithEnv(" + luau_str(runner) + ", \"@runner.luau\"")
body = body.replace(", \"@runner.luau\")\nchunk()", ")\nchunk()")

io.open(OUT, "w", encoding="utf-8").write(body)
print("driver.luau готов:", OUT)
