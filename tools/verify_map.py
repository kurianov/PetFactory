# -*- coding: utf-8 -*-
"""Офлайн-проверка карты Pet Factory (Luau).

Собирает единый Luau-скрипт: эмулятор Roblox API (tools/roblox_mock.luau)
+ реальные модули из current/v6.1 (или из src/ в распакованной поставке).
Запуск:

    python3 tools/verify_map.py            # собрать и напечатать путь к скрипту
    luau <путь>                            # прогнать проверки

Нужен интерпретатор Luau (сборка из исходников: make config=release luau).
"""
import io, os, sys, tempfile

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MOCK = os.path.join(os.path.dirname(os.path.abspath(__file__)), "roblox_mock.luau")
OUT = os.path.join(tempfile.gettempdir(), "petfactory_map_check.luau")


def default_src():
    """Папка с модулями: репозиторий или распакованная поставка."""
    for cand in (
        os.path.join(REPO, "current", "v6.1"),
        os.path.join(REPO, "src"),
        os.path.join(os.path.dirname(REPO), "src"),
    ):
        if os.path.exists(os.path.join(cand, "MapConfig.lua")):
            return cand
    return os.path.join(REPO, "current", "v6.1")


SRC = sys.argv[1] if len(sys.argv) > 1 else default_src()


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
    "ResearchService": read(os.path.join(SRC, "ResearchService.lua")),
    "SlotService": read(os.path.join(SRC, "SlotService.lua")),
    "ServerMain": read(os.path.join(SRC, "ServerMain.server.lua")),
    "MapClientFX": read(os.path.join(SRC, "MapClientFX.client.lua")),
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
print("5. Слоты: открытые, следующее к покупке и скрытые")
local slotCount, openCount, nextCount, hiddenCount = 0, 0, 0, 0
local ghostShown, ghostHidden = 0, 0
for _, p in ipairs(plots) do
	for _, d in ipairs(p:GetDescendants()) do
		if d:IsA("Model") and string.find(d.Name, "PetSlot_", 1, true) then
			slotCount += 1
			local state = d:GetAttribute("SlotState")
			if state == "open" then
				openCount += 1
			elseif state == "next" then
				nextCount += 1
			elseif state == "hidden" then
				hiddenCount += 1
			end
			for _, s in ipairs(d:GetChildren()) do
				if s:IsA("BasePart") and s.Name == "SlotGhost" then
					if s.Transparency < 1 then ghostShown += 1 else ghostHidden += 1 end
				end
			end
		end
	end
end
print(string.format("    мест: %d, открытых: %d, следующих: %d, скрытых: %d", slotCount, openCount, nextCount, hiddenCount))
local labs = 3
check("10 мест на каждый цех", slotCount == MapConfig.Slots.Count * labs * #plots, slotCount)
check("открытых мест = OpenCount на цех", openCount == MapConfig.Slots.OpenCount * labs * #plots, openCount)
check("следующее к покупке место одно на цех", nextCount == labs * #plots, nextCount)
check("скрытых мест = остальные", hiddenCount == (MapConfig.Slots.Count - MapConfig.Slots.OpenCount - 1) * labs * #plots, hiddenCount)
check("призрачная плита видна только у следующего места", ghostShown == labs * #plots, ghostShown)
check("у скрытых мест призрачной плиты не видно", ghostHidden == (MapConfig.Slots.Count - MapConfig.Slots.OpenCount - 1) * labs * #plots, ghostHidden)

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
print("8. Сценарии исследовательской лаборатории (ResearchService)")

local ResearchService = require(ServerScriptService.ResearchService)

-- 8.1. Сосуды собраны: пустая колба в Research, колба знаний с жидкостью — в Upgrade.
local researchPlot = newIndex and PlotService.getPlotByIndex(newIndex) or nil
local researchLab = researchPlot and labOf(researchPlot, "Research") or nil
local upgradeLab0 = researchPlot and labOf(researchPlot, "Upgrade") or nil
check("цех «ЛАБОРАТОРИЯ» найден", researchLab ~= nil)
check("цех «БАШНЯ ДНК» найден", upgradeLab0 ~= nil)
-- Жидкость и мениск — в цехе Upgrade, полоса прогресса остаётся в Research.
local liquid = upgradeLab0 and upgradeLab0:FindFirstChild("UpgradeFlaskLiquid") or nil
local meniscus = upgradeLab0 and upgradeLab0:FindFirstChild("UpgradeFlaskMeniscus") or nil
local bar = researchLab and researchLab:FindFirstChild("ResearchProgress") or nil
check("колба знаний собрана в цехе Upgrade", liquid ~= nil)
check("мениск собран в цехе Upgrade", meniscus ~= nil)
check("полоса прогресса собрана в Research", bar ~= nil)
check("в Research жидкости больше нет", researchLab == nil or researchLab:FindFirstChild("ResearchFlaskLiquid") == nil)
check("жидкость помечена как наполняемая по Y", liquid ~= nil and liquid:GetAttribute("FillAxis") == "Y")
check("полоса помечена как наполняемая по X", bar ~= nil and bar:GetAttribute("FillAxis") == "X")
local liquidBase = liquid and liquid:GetAttribute("FillBase") or 0
local liquidLength = liquid and liquid:GetAttribute("FillLength") or 0
check("у жидкости есть основание и длина", liquidBase > 0 and liquidLength > 0,
	liquidBase and string.format("%.2f / %.2f", liquidBase, liquidLength))
-- Колба знаний в Upgrade — большая и круглая: широкое тело плюс сферический купол.
local flaskBody = upgradeLab0 and upgradeLab0:FindFirstChild("UpgradeFlaskBody") or nil
local flaskDome = upgradeLab0 and upgradeLab0:FindFirstChild("UpgradeFlaskDome") or nil
-- У цилиндра диаметр лежит в Size.Y/Size.Z, высота — в Size.X.
local flaskWide = flaskBody and math.max(flaskBody.Size.Y, flaskBody.Size.Z) or 0
local domeWide = flaskDome and math.max(flaskDome.Size.X, flaskDome.Size.Y, flaskDome.Size.Z) or 0
check("колба знаний широкая и круглая",
	flaskBody ~= nil and flaskDome ~= nil and flaskWide >= 7 and domeWide >= 7,
	string.format("тело %.1f, купол %.1f", flaskWide, domeWide))
-- В Research — пустая голубая футуристичная колба: стеклянная сфера без жидкости.
local researchGlass = researchLab and researchLab:FindFirstChild("ResearchFlaskGlass") or nil
check("пустая колба в Research собрана", researchGlass ~= nil)
check("в пустой колбе нет жидкости", researchLab == nil or researchLab:FindFirstChild("ResearchFlaskLiquid") == nil)
check("в пустой колбе нет мениска", researchLab == nil or researchLab:FindFirstChild("ResearchFlaskMeniscus") == nil)
check("в цехе Upgrade нет пустой колбы Research",
	upgradeLab0 == nil or upgradeLab0:FindFirstChild("ResearchFlaskGlass") == nil)
check("в цехе Upgrade нет старой жидкости Research",
	upgradeLab0 == nil or upgradeLab0:FindFirstChild("ResearchFlaskLiquid") == nil)
check("в цехе Upgrade нет старой колбы реактора",
	upgradeLab0 == nil or upgradeLab0:FindFirstChild("ReactorGlass") == nil)

-- 8.2. Пока владелец на участке, знания капают и колба наполняется.
check("лаборатория привязана к владельцу", ResearchService.getOwner(newIndex) == again)
local rate = ResearchService.getRate(newIndex)
check("скорость = база + места", rate > MapConfig.Research.BaseRate, string.format("%.2f", rate))
-- Замер идёт с чистой шкалы, иначе можно перескочить через 100 %.
ResearchService.setProgress(newIndex, 0)
local points0 = ResearchService.getPoints(newIndex)
local progress0 = ResearchService.getProgress(newIndex)
local height0 = liquid and liquid.Size.X or 0
MOCK.step(200) -- 200 шагов по 0.05 сек = 10 секунд
local points1 = ResearchService.getPoints(newIndex)
local progress1 = ResearchService.getProgress(newIndex)
local height1 = liquid and liquid.Size.X or 0
check("очки знаний растут", points1 > points0, string.format("%.1f -> %.1f", points0, points1))
check("заполнение растёт", progress1 > progress0, string.format("%.3f -> %.3f", progress0, progress1))
check("жидкость в колбе поднялась", height1 > height0 + 0.01, string.format("%.2f -> %.2f", height0, height1))
check("мениск едет по поверхности жидкости",
	meniscus ~= nil and meniscus.Position.Y > (liquid and liquid.Position.Y or 0),
	meniscus and string.format("%.2f", meniscus.Position.Y))
check("жидкость не выше полной длины", height1 <= liquidLength + 0.01, string.format("%.2f", height1))

-- 8.3. Экран лаборатории показывает живой процент.
local screen = researchLab and researchLab:FindFirstChild("ResearchScreen") or nil
local screenGui = screen and screen:FindFirstChild("ResearchScreenTextGui") or nil
local screenText = screenGui and screenGui:FindFirstChild("ResearchScreenText") or nil
check("табло лаборатории найдено", screenText ~= nil)
check("табло пишет «ПРОГРЕСС»", screenText ~= nil and string.find(screenText.Text, "ПРОГРЕСС", 1, true) ~= nil,
	screenText and screenText.Text)
local shownPercent = screenText and tonumber(string.match(screenText.Text, "ПРОГРЕСС%s+(%d+)%%")) or nil
check("процент на табло совпадает с заполнением",
	shownPercent ~= nil and math.abs(shownPercent / 100 - progress1) < 0.02,
	shownPercent and string.format("%d %% vs %.1f %%", shownPercent, progress1 * 100))

-- 8.4. Шкала доходит до 100 % и переходит на следующую технологию.
local techs0 = ResearchService.getTechs(newIndex)
ResearchService.addKnowledge(newIndex, MapConfig.Research.PointsPerTech)
local techs1 = ResearchService.getTechs(newIndex)
check("полная шкала открывает технологию", techs1 == techs0 + 1, string.format("%d -> %d", techs0, techs1))
local need = (1 - ResearchService.getProgress(newIndex)) * MapConfig.Research.PointsPerTech
ResearchService.addKnowledge(newIndex, need)
local techs2 = ResearchService.getTechs(newIndex)
check("шкала переходит на следующую технологию", techs2 == techs1 + 1, string.format("%d -> %d", techs1, techs2))
check("заполнение началось заново", ResearchService.getProgress(newIndex) < 0.05,
	string.format("%.3f", ResearchService.getProgress(newIndex)))

-- 8.5. Пустая голубая колба в Research, колба знаний с фиолетовой жидкостью — в Upgrade.
local researchSocket = researchLab and researchLab:FindFirstChild("ResearchFlaskSocket") or nil
check("гнездо пустой колбы в Research на месте", researchSocket ~= nil)
if researchGlass and researchSocket then
	local rFrame = researchLab:FindFirstChild("InteriorReferenceFrame")
	local glassLocal = rFrame.Value:ToObjectSpace(researchGlass.CFrame).Position
	local socketLocal = rFrame.Value:ToObjectSpace(researchSocket.CFrame).Position
	check("пустая колба стоит в центре зала Research", math.abs(glassLocal.X) < 1 and glassLocal.Z > 6,
		string.format("x=%.1f z=%.1f", glassLocal.X, glassLocal.Z))
	check("пустая колба стоит на круге гнезда",
		math.abs(glassLocal.X - socketLocal.X) < 0.6 and math.abs(glassLocal.Z - socketLocal.Z) < 0.6,
		string.format("x=%.1f z=%.1f", socketLocal.X, socketLocal.Z))
end
-- Жидкость в колбе знаний Upgrade — фиолетовая и наполняется снизу вверх.
if liquid then
	local upFrame = upgradeLab0:FindFirstChild("InteriorReferenceFrame")
	local liquidLocal = upFrame.Value:ToObjectSpace(liquid.CFrame).Position
	local liquidBaseLocal = liquidBase
	check("колба знаний стоит в центре зала Upgrade", math.abs(liquidLocal.X) < 1 and liquidLocal.Z > 6,
		string.format("x=%.1f z=%.1f", liquidLocal.X, liquidLocal.Z))
	check("жидкость наполняется снизу вверх от основания колбы",
		liquidBaseLocal > 0 and liquidBaseLocal < liquidLocal.Y,
		string.format("основание %.2f, центр %.2f", liquidBaseLocal, liquidLocal.Y))
	local liquidColor = liquid.Color
	local r, g, b = liquidColor.R, liquidColor.G, liquidColor.B
	check("жидкость фиолетовая", r > 0.3 and b > 0.5 and g < r,
		string.format("%.2f/%.2f/%.2f", r, g, b))
end
check("старой жидкости больше нет", upgradeLab0 == nil or upgradeLab0:FindFirstChild("FlaskLiquid") == nil)
check("спирали внутри больше нет", upgradeLab0 == nil or upgradeLab0:FindFirstChild("HelixHub") == nil)
check("наружной колбы больше нет", upgradeLab0 == nil or upgradeLab0:FindFirstChild("ExteriorFlaskBody") == nil)

-- 8.6. Без владельца знания не капают, но накопленное остаётся.
MOCK.removePlayer(1001)
check("владелец снят с лаборатории", ResearchService.getOwner(newIndex) == nil,
	ResearchService.getOwner(newIndex))
MOCK.step(60)
local pointsLeft = ResearchService.getPoints(newIndex)
MOCK.step(120)
check("без владельца знания не капают", math.abs(ResearchService.getPoints(newIndex) - pointsLeft) < 0.001,
	string.format("%.2f", ResearchService.getPoints(newIndex)))
check("накопленные знания остались", ResearchService.getPoints(newIndex) > 0,
	string.format("%.1f", ResearchService.getPoints(newIndex)))

line()
print("9. Покупка мест питомцев (SlotService)")

local SlotService = require(ServerScriptService.SlotService)

local buyer = MOCK.addPlayer(1001, "Тестер")
MOCK.step(2)
local buyerIndex = PlotService.getPlotIndex(buyer)
check("покупатель получил участок", buyerIndex ~= nil, buyerIndex)

local buyerPlot = buyerIndex and PlotService.getPlotByIndex(buyerIndex) or nil
local buyerMoney = buyerPlot and labOf(buyerPlot, "Money") or nil
local buyerResearch = buyerPlot and labOf(buyerPlot, "Research") or nil

local function slotModel(lab, index)
	local slots = lab and lab:FindFirstChild("Slots")
	return slots and slots:FindFirstChild(string.format("PetSlot_%02d", index)) or nil
end
local function promptOf(lab, index)
	local slot = slotModel(lab, index)
	local crystal = slot and slot:FindFirstChild("SlotLockCrystal")
	return crystal and crystal:FindFirstChildOfClass("ProximityPrompt") or nil
end

-- 9.1. Начальное состояние мест: 3 открытых, следующее — «призрачное».
check("в цехе БАНК открыто OpenCount мест",
	SlotService.getOpenSlots(buyerIndex, "Money") == MapConfig.Slots.OpenCount,
	SlotService.getOpenSlots(buyerIndex, "Money"))
check("в цехе ЛАБОРАТОРИЯ открыто OpenCount мест",
	SlotService.getOpenSlots(buyerIndex, "Research") == MapConfig.Slots.OpenCount,
	SlotService.getOpenSlots(buyerIndex, "Research"))
local money4, money5, money6 = slotModel(buyerMoney, 4), slotModel(buyerMoney, 5), slotModel(buyerMoney, 6)
check("место 4 — следующее к покупке", money4:GetAttribute("SlotState") == "next", money4:GetAttribute("SlotState"))
check("место 5 скрыто", money5:GetAttribute("SlotState") == "hidden", money5:GetAttribute("SlotState"))
check("место 6 скрыто", money6:GetAttribute("SlotState") == "hidden", money6:GetAttribute("SlotState"))
check("у следующего места есть промпт", promptOf(buyerMoney, 4) ~= nil)
check("промпт следующего места включён", promptOf(buyerMoney, 4).Enabled == true)
check("промпт дальнего места выключен", promptOf(buyerMoney, 6).Enabled == false)

-- 9.2. Без денег купить нельзя.
local prompt4 = promptOf(buyerMoney, 4)
local coinsBefore = VaultService.getCoins(buyer)
prompt4.Triggered:Fire(buyer)
check("без денег место не открылось", SlotService.getOpenSlots(buyerIndex, "Money") == MapConfig.Slots.OpenCount,
	SlotService.getOpenSlots(buyerIndex, "Money"))
check("без денег монеты не списались", VaultService.getCoins(buyer) == coinsBefore)

-- 9.3. Покупка за монеты: место становится обычным, следующим идёт 5-е.
local price4 = SlotService.getPrice(4)
VaultService.addCoins(buyer, price4)
coinsBefore = VaultService.getCoins(buyer)
prompt4.Triggered:Fire(buyer)
check("место 4 куплено", SlotService.getOpenSlots(buyerIndex, "Money") == 4, SlotService.getOpenSlots(buyerIndex, "Money"))
check("монеты списаны", math.abs(VaultService.getCoins(buyer) - (coinsBefore - price4)) < 0.001,
	string.format("%.1f -> %.1f", coinsBefore, VaultService.getCoins(buyer)))
check("купленное место стало обычным", money4:GetAttribute("SlotState") == "open", money4:GetAttribute("SlotState"))
check("следующим стало место 5", money5:GetAttribute("SlotState") == "next", money5:GetAttribute("SlotState"))
check("место 6 осталось скрытым", money6:GetAttribute("SlotState") == "hidden", money6:GetAttribute("SlotState"))
check("промпт переехал на место 5", promptOf(buyerMoney, 5).Enabled == true and promptOf(buyerMoney, 4).Enabled == false)
check("атрибут участка синхронизирован", buyerPlot:GetAttribute("SlotsOpen") ~= nil, buyerPlot:GetAttribute("SlotsOpen"))

-- 9.4. Открытое место сразу приносит деньги.
local openTotal = VaultService.getOpenSlots(buyerIndex)
check("на участке открыто 10 мест", openTotal == 10, openTotal)
local incomeAfter = MapConfig.Vault.BaseIncome + openTotal * MapConfig.Vault.IncomePerSlot
check("доход хранилища пересчитан", math.abs(VaultService.getIncome(buyerIndex) - incomeAfter) < 0.001,
	string.format("%.1f vs %.1f", VaultService.getIncome(buyerIndex), incomeAfter))

-- 9.5. Покупка в лаборатории ускоряет знания.
local rateBefore = ResearchService.getRate(buyerIndex)
VaultService.addCoins(buyer, SlotService.getPrice(4))
promptOf(buyerResearch, 4).Triggered:Fire(buyer)
check("место 4 в ЛАБОРАТОРИИ куплено", SlotService.getOpenSlots(buyerIndex, "Research") == 4,
	SlotService.getOpenSlots(buyerIndex, "Research"))
check("скорость знаний выросла", ResearchService.getRate(buyerIndex) > rateBefore,
	string.format("%.2f -> %.2f", rateBefore, ResearchService.getRate(buyerIndex)))
check("открытых мест в лаборатории пересчитано", ResearchService.getOpenSlots(buyerIndex) == 4,
	ResearchService.getOpenSlots(buyerIndex))

-- 9.6. Чужой игрок не покупает места на чужом участке.
local intruder = MOCK.addPlayer(1002, "Чужой")
MOCK.step(2)
local intruderIndex = PlotService.getPlotIndex(intruder)
check("чужой получил другой участок", intruderIndex ~= nil and intruderIndex ~= buyerIndex, intruderIndex)
local moneyBeforeIntruder = VaultService.getCoins(intruder)
promptOf(buyerMoney, 5).Triggered:Fire(intruder)
check("чужой не открыл место на чужом участке", SlotService.getOpenSlots(buyerIndex, "Money") == 4,
	SlotService.getOpenSlots(buyerIndex, "Money"))
check("у чужого монеты не списались", VaultService.getCoins(intruder) == moneyBeforeIntruder)

-- 9.7. Покупки сохранены в DataStore.
local stored = MOCK.getStoreData(MapConfig.Slots.StoreName)
local saved = stored and stored["slots_1001"]
check("покупки записаны в DataStore", saved ~= nil and saved["Money"] ~= nil)
check("в хранилище видно место 4", saved ~= nil and saved["Money"] ~= nil and saved["Money"]["4"] == true)
check("в хранилище видно место 4 лаборатории",
	saved ~= nil and saved["Research"] ~= nil and saved["Research"]["4"] == true)

-- 9.8. Перезаход: купленные места остаются открытыми.
MOCK.removePlayer(1001)
MOCK.step(2)
local comeback = MOCK.addPlayer(1001, "Тестер")
MOCK.step(2)
local comebackIndex = PlotService.getPlotIndex(comeback)
check("после перезахода участок тот же", comebackIndex == buyerIndex, comebackIndex)
check("купленное место в банке осталось открытым", SlotService.getOpenSlots(comebackIndex, "Money") == 4,
	SlotService.getOpenSlots(comebackIndex, "Money"))
check("купленное место в лаборатории осталось открытым", SlotService.getOpenSlots(comebackIndex, "Research") == 4,
	SlotService.getOpenSlots(comebackIndex, "Research"))

-- 9.9. Участок освободился — вернулись базовые места.
MOCK.removePlayer(1001)
MOCK.step(2)
check("после выхода участок вернулся к базовым местам",
	SlotService.getOpenSlots(buyerIndex, "Money") == MapConfig.Slots.OpenCount,
	SlotService.getOpenSlots(buyerIndex, "Money"))
check("промпт покупки погашен", promptOf(buyerMoney, 4).Enabled == false)

-- 9.10. Повреждённые данные не должны открывать «дырки» и неизвестные цеха.
-- Покупки всегда идут по порядку: 4 без 5 означает только место 4,
-- а место 6 уже не становится доступным задним числом.
stored["slots_1003"] = {
	Money = { ["4"] = true, ["6"] = true, ["99"] = true },
	Research = { ["5"] = true },
	Unknown = { ["4"] = true },
}
local malformed = MOCK.addPlayer(1003, "Проверка данных")
MOCK.step(2)
local malformedIndex = PlotService.getPlotIndex(malformed)
local malformedOwned = SlotService.getOwned(malformed)
check("игрок с повреждёнными данными получил участок", malformedIndex ~= nil, malformedIndex)
check("пропуск не открывает последующие места банка",
	malformedIndex and SlotService.getOpenSlots(malformedIndex, "Money") == 4,
	malformedIndex and SlotService.getOpenSlots(malformedIndex, "Money"))
check("отсутствие предыдущего места оставляет базовые места лаборатории",
	malformedIndex and SlotService.getOpenSlots(malformedIndex, "Research") == MapConfig.Slots.OpenCount,
	malformedIndex and SlotService.getOpenSlots(malformedIndex, "Research"))
check("нормализованный банк содержит только место 4",
	malformedOwned.Money ~= nil and malformedOwned.Money[4] == true
		and malformedOwned.Money[6] == nil and malformedOwned.Money[99] == nil)
check("неизвестный цех отфильтрован", malformedOwned.Unknown == nil)
MOCK.removePlayer(1003)
MOCK.step(2)

line()
print("10. Анимация интерьера (MapClientFX.client.lua)")

-- Клиентский скрипт — LocalScript: он один раз подписывается на Heartbeat
-- и дальше двигает детали цехов по атрибутам Motion*.
local clientOk, clientErr = pcall(function()
	MOCK.loadWithEnv(CLIENTFX, "@MapClientFX.client.lua")()
end)
check("клиентский скрипт загрузился", clientOk, clientErr)

local animPlot = plots[1]
local moneyLab = labOf(animPlot, "Money")
local researchLab = labOf(animPlot, "Research")
local upgradeLab = labOf(animPlot, "Upgrade")

local function partIn(lab, name)
	return lab and lab:FindFirstChild(name)
end

-- 10.1. Сервер раздал деталям атрибуты движения.
local pressHead = partIn(moneyLab, "PressHead")
local cashPack = partIn(moneyLab, "CashPack_1")
local coreRing = partIn(moneyLab, "CoreRingA_01")
local pressLamp = partIn(moneyLab, "PressLamp")
check("у головы пресса задан вид движения", pressHead ~= nil and pressHead:GetAttribute("MotionKind") == "press")
check("у пачки денег задан вектор движения", cashPack ~= nil and cashPack:GetAttribute("MotionVector") ~= nil)
check("у кольца ядра задана точка вращения", coreRing ~= nil and coreRing:GetAttribute("MotionPivot") ~= nil)
check("у лампы пресса задан период мигания", pressLamp ~= nil and pressLamp:GetAttribute("MotionPeriod") ~= nil)

local motionParts = 0
for _, d in ipairs(animPlot:GetDescendants()) do
	if d:IsA("BasePart") and d:GetAttribute("MotionKind") ~= nil then
		motionParts += 1
	end
end
check("анимированных деталей в цехах много", motionParts > 80, motionParts)

-- 10.2. Камера в цехе «БАНК»: пресс, лента, гироскоп, лампы.
local cam = workspace.CurrentCamera
local function lookInto(lab)
	local frame = lab:FindFirstChild("InteriorReferenceFrame").Value
	cam.CFrame = frame * CFrame.new(0, 7, -13)
end

lookInto(moneyLab)
local headY0 = pressHead.Position.Y
local packPos0 = cashPack.Position
local ringPos0 = coreRing.Position
local pendant = partIn(moneyLab, "MoneyPendant_1_Shade")
local pendantPos0 = pendant and pendant.Position
MOCK.step(60) -- 1 секунда
check("голова пресса бьёт вниз", pressHead.Position.Y < headY0 - 2.5,
	string.format("%.2f -> %.2f", headY0, pressHead.Position.Y))
check("пачка денег едет по ленте", (cashPack.Position - packPos0).Magnitude > 1.5,
	string.format("%.2f", (cashPack.Position - packPos0).Magnitude))
check("кольцо ядра вращается", (coreRing.Position - ringPos0).Magnitude > 0.4,
	string.format("%.2f", (coreRing.Position - ringPos0).Magnitude))
check("подвесная лампа качается", pendant ~= nil and (pendant.Position - pendantPos0).Magnitude > 0.05,
	pendant and string.format("%.3f", (pendant.Position - pendantPos0).Magnitude))
check("лампа пресса мигает по такту удара", pressLamp.LocalTransparencyModifier > 0.5,
	string.format("%.2f", pressLamp.LocalTransparencyModifier))

-- 10.3. Цех «ЛАБОРАТОРИЯ»: центрифуга, манипулятор, пар.
lookInto(researchLab)
local tube = partIn(researchLab, "ResearchCentrifugeTube_1")
local gripper = partIn(researchLab, "ResearchArmGripper")
local rSteam = partIn(researchLab, "ResearchSteamCentrifuge")
local tubePos0 = tube.Position
local gripPos0 = gripper.Position
local steamPos0 = rSteam.Position
local steamSize0 = rSteam.Size.X
MOCK.step(60)
check("пробирки центрифуги обходят барабан", (tube.Position - tubePos0).Magnitude > 0.5,
	string.format("%.2f", (tube.Position - tubePos0).Magnitude))
check("манипулятор качается", (gripper.Position - gripPos0).Magnitude > 0.2,
	string.format("%.2f", (gripper.Position - gripPos0).Magnitude))
check("пар поднимается", rSteam.Position.Y > steamPos0.Y + 0.3,
	string.format("%.2f -> %.2f", steamPos0.Y, rSteam.Position.Y))
check("пар растёт", rSteam.Size.X > steamSize0 + 0.05,
	string.format("%.2f -> %.2f", steamSize0, rSteam.Size.X))

-- 10.4. Цех «БАШНЯ ДНК»: спираль, ядро колбы, пар над котлом.
lookInto(upgradeLab)
local helix = partIn(upgradeLab, "UpgradeHelixA_1")
local flaskOrb = partIn(upgradeLab, "UpgradeFlaskOrb")
local uSteam = partIn(upgradeLab, "UpgradeSteamBoiler")
local helixPos0 = helix.Position
local orbPos0 = flaskOrb.Position
local uSteamPos0 = uSteam.Position
MOCK.step(60)
check("спираль ДНК качается", (helix.Position - helixPos0).Magnitude > 0.05,
	string.format("%.3f", (helix.Position - helixPos0).Magnitude))
check("ядро колбы пульсирует", (flaskOrb.Position - orbPos0).Magnitude > 0.05,
	string.format("%.3f", (flaskOrb.Position - orbPos0).Magnitude))
check("пар над котлом поднимается", uSteam.Position.Y > uSteamPos0.Y + 0.3,
	string.format("%.2f -> %.2f", uSteamPos0.Y, uSteam.Position.Y))

-- 10.5. Лента замыкается кругом: у края пути груз гаснет, «перемотки» не видно.
lookInto(moneyLab)
MOCK.step(360) -- 6 секунд: с 3-й до 9-й — ровно круг ленты
local faded = 0
for _, d in ipairs(moneyLab:GetChildren()) do
	if d:IsA("BasePart") and d:GetAttribute("MotionKind") == "travel" then
		if d.LocalTransparencyModifier > 0.5 then faded += 1 end
	end
end
check("груз гаснет у края ленты", faded > 0, faded)

line()
print("ИТОГО: " .. (failures == 0 and "все проверки пройдены" or (failures .. " провалов")))
if failures > 0 then error("проверки не пройдены: " .. failures) end
'''

p = []
p.append("--!nonstrict\n-- Драйвер офлайн-проверки (генерируется build_combined.py)\n\n")
p.append("local MOCK = (loadstring(" + luau_str(mock_src) + ', "@mock.luau"))()\n')
p.append("MOCK.setup({\n")
for k in ("MapConfig", "MapBuilder", "PlotBuilder", "PlotService", "VaultService", "ResearchService", "SlotService"):
    p.append("\t%s = %s,\n" % (k, luau_str(modules[k])))
p.append("})\n\n")
p.append("MOCK.ENV.SERVERMAIN = %s\n\n" % luau_str(modules["ServerMain"]))
p.append("MOCK.ENV.CLIENTFX = %s\n\n" % luau_str(modules["MapClientFX"]))
p.append("local chunk = MOCK.loadWithEnv(RUNNER, \"@runner.luau\")\n")
p.append("chunk()\n")

body = "".join(p)
body = body.replace("local chunk = MOCK.loadWithEnv(RUNNER", "local chunk = MOCK.loadWithEnv(" + luau_str(runner) + ", \"@runner.luau\"")
body = body.replace(", \"@runner.luau\")\nchunk()", ")\nchunk()")

io.open(OUT, "w", encoding="utf-8").write(body)
print("driver.luau готов:", OUT)
