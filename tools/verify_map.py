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
    "PlotService": read(os.path.join(SRC, "PlotService.lua")),
    "VaultService": read(os.path.join(SRC, "VaultService.lua")),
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
print("7. Сценарии хранилища (PlotService + VaultService)")

local ServerScriptService = game:GetService("ServerScriptService")
local PlotService = require(ServerScriptService.PlotService)
local VaultService = require(ServerScriptService.VaultService)

local function labOf(plot, key)
	for _, child in ipairs(plot:GetChildren()) do
		if child:IsA("Model") and child:GetAttribute("LabKey") == key then return child end
	end
	return nil
end

-- 7.1. Игрок заходит и получает участок с хранилищем.
local player = MOCK.addPlayer(1001, "Тестер")
MOCK.step(2)
local index = PlotService.getPlotIndex(player)
check("игрок получил участок", index ~= nil, index)
local vault = index and VaultService.getVault(index) or nil
check("хранилище подключено", vault ~= nil)
check("владелец хранилища — игрок", index ~= nil and VaultService.getOwner(index) == player)

-- 7.2. Открытые места и доход: деньги платят только живые питомцы.
local slots = index and VaultService.getOpenSlots(index) or 0
check("на участке 9 открытых мест (3 на цех)", slots == 9, slots)
local expectedIncome = MapConfig.Vault.BaseIncome + slots * MapConfig.Vault.IncomePerSlot
check("доход = база + вклад открытых мест",
	index ~= nil and math.abs(VaultService.getIncome(index) - expectedIncome) < 0.001,
	index and VaultService.getIncome(index))

-- 7.3. Доход капает в хранилище и на счёт игрока.
MOCK.step(200) -- 200 шагов по 0.05 сек = 10 секунд
local balance = index and VaultService.getBalance(index) or 0
local coins = index and VaultService.getCoins(player) or 0
check("баланс хранилища растёт", balance > 0, string.format("%.1f", balance))
check("монеты игрока растут", coins > 0, string.format("%.1f", coins))
-- 200 шагов по 0.05 сек = 10 секунд: доход должен начислиться тиками IncomeTick
check("доход начислен целыми тиками",
	math.abs(balance - VaultService.getIncome(index) * 10) < 1,
	string.format("%.2f vs %.2f", balance, VaultService.getIncome(index) * 10))
check("leaderstats.Coins догоняет счёт", player.leaderstats.Coins.Value == math.floor(coins))
check("в хранилище уходит вся доля (VaultShare = 1)", math.abs(balance - coins) < 0.001)

-- 7.4. Дверь: промпт у пульта открывает и закрывает створку.
local plot = index and PlotService.getPlotByIndex(index) or nil
local lab = plot and labOf(plot, "Money") or nil
check("цех «БАНК» найден", lab ~= nil)
local switch = lab and lab:FindFirstChild("VaultSwitchButton") or nil
local doorPrompt = switch and switch:FindFirstChildOfClass("ProximityPrompt") or nil
check("у пульта двери есть промпт", doorPrompt ~= nil)
local leaf = vault and vault.model:FindFirstChild("VaultDoorLeaf") or nil
check("створка собрана", leaf ~= nil)
local frameRef = lab and lab:FindFirstChild("InteriorReferenceFrame") or nil
local closedX = frameRef and frameRef.Value:ToObjectSpace(leaf.CFrame).Position.X or 0
doorPrompt.Triggered:Fire(player)
check("створка открывается", VaultService.isOpen(index))
MOCK.step(20) -- 1 секунда при 110 градусах в секунду
local angle = VaultService.getDoorAngle(index)
check("створка доехала до угла", math.abs(angle - MapConfig.Vault.DoorAngle) < 0.01, string.format("%.1f", angle))
local openX = frameRef.Value:ToObjectSpace(leaf.CFrame).Position.X
check("створка ушла в аннекс (X вырос)", openX > closedX + 1, string.format("%.2f -> %.2f", closedX, openX))
check("створка осталась в аннексе",
	openX >= MapConfig.Plots.Labs.Money.vault.annexX0 - MapConfig.Plots.Labs.Money.vault.leafT / 2 - 0.01,
	openX)
doorPrompt.Triggered:Fire(player)
check("створка закрывается", not VaultService.isOpen(index))
MOCK.step(20)
check("створка вернулась в проём", math.abs(VaultService.getDoorAngle(index)) < 0.01)

-- 7.5. Замок: рычаг поста охраны.
local lever = lab and lab:FindFirstChild("GuardLever") or nil
local lockPrompt = lever and lever:FindFirstChildOfClass("ProximityPrompt") or nil
check("у рычага есть промпт", lockPrompt ~= nil)
local plate = lab and lab:FindFirstChild("VaultStatusPlate") or nil
local plateGui = plate and plate:FindFirstChild("VaultStatusPlateTextGui") or nil
local board = plateGui and plateGui:FindFirstChild("VaultStatusPlateText") or nil
check("табло состояния найдено", board ~= nil)
lockPrompt.Triggered:Fire(player)
check("хранилище заперто", VaultService.isLocked(index))
check("запертая дверь закрыта", not VaultService.isOpen(index))
check("табло пишет «ЗАПЕРТО»", board ~= nil and string.find(board.Text, "ЗАПЕРТО", 1, true) ~= nil,
	board and board.Text)
doorPrompt.Triggered:Fire(player)
check("запертую дверь не открыть", not VaultService.isOpen(index))
lockPrompt.Triggered:Fire(player)
check("замок снят", not VaultService.isLocked(index))

-- 7.6. Чужой игрок не управляет чужим хранилищем.
local stranger = MOCK.addPlayer(1002, "Чужой")
MOCK.step(2)
local otherIndex = PlotService.getPlotIndex(stranger)
check("второй игрок получил другой участок", otherIndex ~= nil and otherIndex ~= index, otherIndex)
doorPrompt.Triggered:Fire(stranger)
check("чужой не открывает чужое хранилище", not VaultService.isOpen(index))
lockPrompt.Triggered:Fire(stranger)
check("чужой не запирает чужое хранилище", not VaultService.isLocked(index))

-- 7.7. Выход игрока: участок освобождается, хранилище обнуляется.
local balanceBefore = VaultService.getBalance(index)
check("перед выходом в хранилище были деньги", balanceBefore > 0, string.format("%.1f", balanceBefore))
MOCK.removePlayer(1001)
MOCK.step(2)
check("владелец хранилища снят", VaultService.getOwner(index) == nil)
check("участок освобождён", PlotService.getPlotIndex(player) == nil)
check("баланс хранилища обнулён", VaultService.getBalance(index) == 0, VaultService.getBalance(index))
check("монеты игрока сброшены", VaultService.getCoins(player) == 0, VaultService.getCoins(player))
check("дверь закрыта", not VaultService.isOpen(index))
check("замок снят", not VaultService.isLocked(index))
local hidden = vault.model:FindFirstChild("VaultGoldLayer_2")
check("наполнение снова спрятано", hidden ~= nil and hidden.Transparency == 1,
	hidden and string.format("%.2f", hidden.Transparency))

-- 7.8. Возврат игрока: участок выдаётся заново, доход идёт с нуля.
local again = MOCK.addPlayer(1001, "Тестер")
local newIndex = PlotService.getPlotIndex(again)
check("участок выдан заново", newIndex ~= nil, newIndex)
-- счёт проверяем сразу после входа: цикл дохода ещё не делал ни одного шага
check("новый владелец начинает с нуля",
	newIndex ~= nil and VaultService.getBalance(newIndex) == 0 and VaultService.getCoins(again) == 0,
	newIndex and string.format("%.2f / %.2f", VaultService.getBalance(newIndex), VaultService.getCoins(again)))
MOCK.step(100)
check("доход пошёл заново", newIndex ~= nil and VaultService.getBalance(newIndex) > 0,
	newIndex and VaultService.getBalance(newIndex))

line()
print("ИТОГО: " .. (failures == 0 and "все проверки пройдены" or (failures .. " провалов")))
if failures > 0 then error("проверки не пройдены: " .. failures) end
'''

p = []
p.append("--!nonstrict\n-- Драйвер офлайн-проверки (генерируется build_combined.py)\n\n")
p.append("local MOCK = (loadstring(" + luau_str(mock_src) + ', "@mock.luau"))()\n')
p.append("MOCK.setup({\n")
for k in ("MapConfig", "MapBuilder", "PlotBuilder", "PlotService", "VaultService"):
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
