# -*- coding: utf-8 -*-
"""Инвентаризация деталей: сколько BasePart на участок и по каким именам,
с разбивкой по цехам (Money / Research / Upgrade) и по «прочим» деталям.

    python3 tools/inventory.py [папка_модулей]   # собрать драйвер
    luau <путь>                                 # прогнать инвентаризацию
"""
import os, sys, tempfile

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MOCK = os.path.join(os.path.dirname(os.path.abspath(__file__)), "roblox_mock.luau")
OUT = os.path.join(tempfile.gettempdir(), "petfactory_inventory.luau")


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

-- Полное имя без индекса: MoneyPendant_3 -> MoneyPendant
local function stem(name)
	return (string.gsub(name, "_%d+$", ""))
end

-- Считаем по стему: одно имя на любой номер
local function tally(root)
	local t = {}
	for _, d in ipairs(root:GetDescendants()) do
		if d:IsA("BasePart") then
			local s = stem(d.Name)
			t[s] = (t[s] or 0) + 1
		end
	end
	return t
end

local plot = plots[1]
local labs, other = {}, {}
for _, child in ipairs(plot:GetChildren()) do
	if child:IsA("Model") and child:GetAttribute("LabKey") then
		labs[child:GetAttribute("LabKey")] = tally(child)
	else
		for _, d in ipairs(child:GetDescendants()) do
			if d:IsA("BasePart") then
				local s = stem(d.Name)
				other[s] = (other[s] or 0) + 1
			end
		end
	end
end

local function dump(title, t)
	local keys = {}
	for k in pairs(t) do table.insert(keys, k) end
	table.sort(keys, function(a, b) return t[a] > t[b] or (t[a] == t[b] and a < b) end)
	print("=== " .. title .. " ===")
	local sum = 0
	for _, k in ipairs(keys) do
		print(string.format("%-32s %3d", k, t[k]))
		sum += t[k]
	end
	print(string.format("%-32s %3d", "ИТОГО", sum))
end

for _, key in ipairs({ "Money", "Research", "Upgrade" }) do
	dump(key, labs[key] or {})
end
dump("прочее (вне цехов)", other)
print(string.format("УЧАСТОК ВСЕГО: %d", countParts(plot)))
'''

p = []
p.append("--!nonstrict\n\n")
p.append("local MOCK = (loadstring(" + luau_str(read(MOCK)) + ', "@mock.luau"))()\n')
p.append("MOCK.setup({\n")
SRC = sys.argv[1] if len(sys.argv) > 1 else os.path.join(REPO, "current", "v6.1")
for k in ("MapConfig", "MapBuilder", "PlotBuilder"):
    p.append("\t%s = %s,\n" % (k, luau_str(read(os.path.join(SRC, k + ".lua")))))
p.append("})\n\n")
p.append("local chunk = MOCK.loadWithEnv(" + luau_str(runner) + ', "@runner.luau")\n')
p.append("chunk()\n")

open(OUT, "w", encoding="utf-8").write("".join(p))
print("driver готов:", OUT)
