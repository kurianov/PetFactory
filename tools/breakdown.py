# -*- coding: utf-8 -*-
"""Диагностика бюджета деталей: сколько BasePart на участок и по каким
именам (префиксам). Только чтение — карту не меняет.

    python3 tools/breakdown.py            # собрать и напечатать путь
    luau <путь>                            # прогнать разбор
"""
import os, sys, tempfile

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MOCK = os.path.join(os.path.dirname(os.path.abspath(__file__)), "roblox_mock.luau")
OUT = os.path.join(tempfile.gettempdir(), "petfactory_breakdown.luau")
SRC = sys.argv[1] if len(sys.argv) > 1 else os.path.join(REPO, "current", "v6.1")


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
    return open(path, encoding="utf-8").read()


runner = r'''
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local MapConfig = require(ReplicatedStorage.Shared.MapConfig)
local PlotBuilder = require(ReplicatedStorage.Shared.PlotBuilder)

local plotsFolder = Instance.new("Folder")
plotsFolder.Name = "Plots"
plotsFolder.Parent = workspace
local plots = PlotBuilder.buildAll(MapConfig, plotsFolder)

local function countParts(root)
	local n = 0
	for _, d in ipairs(root:GetDescendants()) do
		if d:IsA("BasePart") then n += 1 end
	end
	return n
end

-- группировка по имени: префикс до первой "_"
local function prefix(name)
	local i = string.find(name, "_", 1, true)
	if i then return string.sub(name, 1, i - 1) end
	return name
end

local total, maxPlot, maxName = 0, 0, ""
local byPrefix = {}
for _, p in ipairs(plots) do
	local c = countParts(p)
	total += c
	if c > maxPlot then maxPlot, maxName = c, p.Name end
	for _, d in ipairs(p:GetDescendants()) do
		if d:IsA("BasePart") then
			local k = prefix(d.Name)
			byPrefix[k] = (byPrefix[k] or 0) + 1
		end
	end
end
print(string.format("ВСЕГО участки: %d, максимум %d (%s)", total, maxPlot, maxName))

local keys = {}
for k in pairs(byPrefix) do table.insert(keys, k) end
table.sort(keys, function(a, b) return byPrefix[a] > byPrefix[b] end)
print("--- по префиксам имён (на 10 участках) ---")
for _, k in ipairs(keys) do
	print(string.format("%-28s %6d   (%5.1f на участок)", k, byPrefix[k], byPrefix[k] / #plots))
end

-- по цехам (лабораториям)
print("--- по цехам ---")
for _, p in ipairs(plots) do
	local per = {}
	for _, d in ipairs(p:GetDescendants()) do
		if d:IsA("Model") and d:GetAttribute("LabKey") then
			local k = d:GetAttribute("LabKey")
			per[k] = countParts(d)
		end
	end
	local extra = countParts(p)
	for _, v in pairs(per) do extra -= v end
	print(string.format("%s: Money=%d Research=%d Upgrade=%d прочее=%d всего=%d",
		p.Name, per.Money or 0, per.Research or 0, per.Upgrade or 0, extra, countParts(p)))
	break
end
'''

p = []
p.append("--!nonstrict\n\n")
p.append("local MOCK = (loadstring(" + luau_str(read(MOCK)) + ', "@mock.luau"))()\n')
p.append("MOCK.setup({\n")
for k in ("MapConfig", "MapBuilder", "PlotBuilder"):
    p.append("\t%s = %s,\n" % (k, luau_str(read(os.path.join(SRC, k + ".lua")))))
p.append("})\n\n")
p.append("local chunk = MOCK.loadWithEnv(" + luau_str(runner) + ', "@runner.luau")\n')
p.append("chunk()\n")

open(OUT, "w", encoding="utf-8").write("".join(p))
print("driver готов:", OUT)
