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
    "PetService": read(os.path.join(SRC, "PetService.lua")),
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
-- v6.2.6: транзакционная сборка — карта установлена в workspace и
-- прошла integrity-проверку (Map + Plots + 10 участков с тремя цехами).
local safeMap = workspace:FindFirstChild("Map")
local safeOk = safeMap ~= nil and safeMap:FindFirstChild("Plots") ~= nil
if safeOk then
	local safePlots = 0
	for _, ch in ipairs(safeMap.Plots:GetChildren()) do
		if ch:IsA("Model") and ch.Name:match("^Plot") then safePlots += 1 end
	end
	safeOk = safePlots == 10
end
check("[SafeBuild] карта установлена атомарно (Map + 10 участков)", safeOk,
	safeMap and "Map=" .. tostring(safeMap:FindFirstChild("Plots") ~= nil))

line()
print("7. Сценарии хранилища (PlotService + VaultService)")

local ServerScriptService = game:GetService("ServerScriptService")
local PlotService = require(ServerScriptService.PlotService)
local VaultService = require(ServerScriptService.VaultService)
local PetService = require(ServerScriptService.PetService)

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
-- v6.2.1: на входе питомцы НЕ выдаются — ростер пуст, слоты ждут покупки.
local function petTotalOf(pets)
	local n = 0
	if type(pets) == "table" then
		for _, f in ipairs({ "Money", "Research", "Upgrade" }) do
			for _ in pairs(pets[f] or {}) do n += 1 end
		end
	end
	return n
end
check("на входе ростер пуст — питомцы не выдаются бесплатно",
	petTotalOf(PetService.GetPets(player)) == 0, petTotalOf(PetService.GetPets(player)))
check("пустой слот без питомца — CanPlacePet разрешает",
	select(1, PetService.CanPlacePet(player, "Money", 1)) == true)
-- Покупка питомца через PlacePet — API будущей механики покупки (v6.3).
local placedMoney = PetService.PlacePet(player, "Money", 1)
check("PlacePet поставил Money-питомца в открытый слот", placedMoney ~= nil,
	placedMoney and placedMoney.name)
check("занятый слот не принимает второго питомца",
	select(1, PetService.CanPlacePet(player, "Money", 1)) == false)
check("закрытый слот не принимает питомца",
	select(1, PetService.CanPlacePet(player, "Money", 4)) == false)
-- v6.2: купленный Money-питомец → множитель дохода > 1.
local incomeMult = PetService.GetIncomeMultiplier(player)
check("Money-питомцы умножают доход", incomeMult > 1, string.format("×%.3f", incomeMult))

-- 7.3. Доход капает в хранилище и на счёт игрока.
MOCK.step(200) -- 200 шагов по 0.05 сек = 10 секунд
local balance = index and VaultService.getBalance(index) or 0
local coins = index and VaultService.getCoins(player) or 0
check("баланс хранилища растёт", balance > 0, string.format("%.1f", balance))
check("монеты игрока растут", coins > 0, string.format("%.1f", coins))
-- 200 шагов по 0.05 сек = 10 секунд: доход должен начислиться тиками
-- IncomeTick, умноженный на мощность Money-питомцев (v6.2).
local expectedBalance = VaultService.getIncome(index) * incomeMult * 10
check("доход начислен целыми тиками с учётом питомцев",
	math.abs(balance - expectedBalance) < 1,
	string.format("%.2f vs %.2f", balance, expectedBalance))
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
-- v6.2.1: питомцы покупаются — ставим Research-питомца для замера.
local placedResearch = PetService.PlacePet(again, "Research", 1)
check("PlacePet поставил Research-питомца", placedResearch ~= nil, placedResearch and placedResearch.name)
local researchMult = PetService.GetResearchSpeedMultiplier(again)
check("Research-питомцы умножают скорость", researchMult > 1, string.format("×%.3f", researchMult))
-- Замер идёт с чистой шкалы, иначе можно перескочить через 100 %.
ResearchService.setProgress(newIndex, 0)
local points0 = ResearchService.getPoints(newIndex)
local progress0 = ResearchService.getProgress(newIndex)
local height0 = liquid and liquid.Size.X or 0
MOCK.step(200) -- 200 шагов по 0.05 сек = 10 секунд
local points1 = ResearchService.getPoints(newIndex)
local progress1 = ResearchService.getProgress(newIndex)
local height1 = liquid and liquid.Size.X or 0
-- За 200 шагов по 0.05 сек: points0 + rate × множитель × 10 сек.
local pointsExpected = points0 + rate * researchMult * (200 * 0.05)
check("очки знаний растут с учётом питомцев",
	math.abs(points1 - pointsExpected) < 0.5,
	string.format("%.1f -> %.1f (ждали %.1f)", points0, points1, pointsExpected))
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
-- v6.2.1: для теста скидки (9.3) покупаем Upgrade-питомца в открытый слот.
local placedUpgrade = PetService.PlacePet(buyer, "Upgrade", 1)
check("PlacePet поставил Upgrade-питомца (скидка для 9.3)", placedUpgrade ~= nil,
	placedUpgrade and placedUpgrade.name)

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
-- v6.2: цена со скидкой от Upgrade-питомцев — её и платим.
local price4 = SlotService.getPrice(4)
local price4pay = math.max(1, math.floor(price4 * PetService.GetSlotPriceMultiplier(buyer) + 0.5))
check("скидка Upgrade-питомцев уменьшает цену", price4pay < price4,
	string.format("%d -> %d", price4, price4pay))
VaultService.addCoins(buyer, price4pay)
coinsBefore = VaultService.getCoins(buyer)
prompt4.Triggered:Fire(buyer)
check("место 4 куплено", SlotService.getOpenSlots(buyerIndex, "Money") == 4, SlotService.getOpenSlots(buyerIndex, "Money"))
check("монеты списаны со скидкой", math.abs(VaultService.getCoins(buyer) - (coinsBefore - price4pay)) < 0.001,
	string.format("%.1f -> %.1f", VaultService.getCoins(buyer), coinsBefore - price4pay))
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

-- 9.11. Сущности питомцев (PetService v6.2.1): на входе НИКТО не
-- выдаёт питомцев — открытые слоты ждут покупки; PlacePet (API
-- будущей покупки, v6.3) заселяет слот, ростер уходит клиенту JSON'ом.
local viewer = MOCK.addPlayer(1001, "Тестер")
MOCK.step(2)
local viewerIndex = PlotService.getPlotIndex(viewer)
check("зритель получил участок", viewerIndex ~= nil, viewerIndex)
local viewerCounts = SlotService.getOpenCounts(viewer)
check("открытые места зрителя учтены",
	viewerCounts.Money == 4 and viewerCounts.Research == 4 and viewerCounts.Upgrade == 3,
	string.format("M=%d R=%d U=%d", viewerCounts.Money, viewerCounts.Research, viewerCounts.Upgrade))

local viewerPets = PetService.GetPets(viewer)
check("ростер зрителя есть", type(viewerPets) == "table")
local function countFactory(pets, f)
	local n = 0
	for _ in pairs((pets and pets[f]) or {}) do n += 1 end
	return n
end
-- На входе ничего не додостраивается: с собой только купленные ранее
-- Money[1] (7.2), Research[1] (8.2) и Upgrade[1] (пролог 9).
-- Все открытые слоты без питомцев остаются пустыми.
check("на входе ничего не додостраивается: слоты 2 всех цехов пусты",
	PetService.GetPet(viewer, "Money", 2) == nil
	and PetService.GetPet(viewer, "Research", 2) == nil
	and PetService.GetPet(viewer, "Upgrade", 2) == nil)
check("с собой только ранее купленные питомцы (по одному на цех)",
	petTotalOf(viewerPets) == 3, petTotalOf(viewerPets))
-- CanPlacePet — контракт будущей покупки: все отказы без побочных эффектов.
check("CanPlacePet: свободный открытый слот — можно",
	select(1, PetService.CanPlacePet(viewer, "Money", 2)) == true)
check("CanPlacePet: занятый слот — нельзя",
	select(1, PetService.CanPlacePet(viewer, "Money", 1)) == false)
check("CanPlacePet: закрытый слот — нельзя",
	select(1, PetService.CanPlacePet(viewer, "Money", 5)) == false)
check("CanPlacePet: слот вне 1..10 — нельзя",
	select(1, PetService.CanPlacePet(viewer, "Money", 11)) == false)
check("CanPlacePet: неизвестный цех — нельзя",
	select(1, PetService.CanPlacePet(viewer, "Unknown", 1)) == false)
check("CanPlacePet: нет сессии — нельзя",
	select(1, PetService.CanPlacePet({ UserId = 999999 }, "Money", 1)) == false)
check("PlacePet отклоняет то же, что CanPlacePet",
	PetService.PlacePet(viewer, "Money", 5) == nil)
-- Покупка заселяет открытый слот.
local placedM2 = PetService.PlacePet(viewer, "Money", 2)
check("PlacePet заселил Money-слот 2", placedM2 ~= nil, placedM2 and placedM2.name)

local petTotal, petNames, petsOk = 0, {}, true
local expectedPets = { Money = 2, Research = 1, Upgrade = 1 }
for _, f in ipairs({ "Money", "Research", "Upgrade" }) do
	local n = 0
	for slot, pet in pairs((viewerPets and viewerPets[f]) or {}) do
		n += 1
		local spOk, rarOk, lvlOk, nameOk = false, false, false, false
		for _, sp in ipairs(MapConfig.Pets.Species[f]) do
			if sp.id == pet.sp then spOk = true end
		end
		rarOk = MapConfig.Pets.Rarities[pet.r] ~= nil
		lvlOk = type(pet.lvl) == "number" and pet.lvl >= 1 and pet.lvl <= MapConfig.Pets.MaxLevel
		nameOk = type(pet.name) == "string" and utf8.len(pet.name) ~= nil
			and utf8.len(pet.name) <= MapConfig.Pets.NameMaxLen
		if not (spOk and rarOk and lvlOk and nameOk) then petsOk = false end
		if petNames[pet.name] then petsOk = false end
		petNames[pet.name] = true
		if type(slot) ~= "number" or slot < 1 or slot > viewerCounts[f] then petsOk = false end
	end
	check("в цехе " .. f .. " только купленные валидные питомцы", n == expectedPets[f],
		string.format("%d из %d", n, expectedPets[f]))
	petTotal += n
end
check("все питомцы валидны и имена уникальны", petsOk)
check("всего купленных питомцев — 4", petTotal == 4, petTotal)
local rosterJSON = PetService.GetRosterJSON(viewer)
check("ростер опубликован в ReplicatedStorage", type(rosterJSON) == "string" and #rosterJSON > 0)
local jsonOk, jsonPets = pcall(function() return game:GetService("HttpService"):JSONDecode(rosterJSON) end)
check("JSON ростера декодируется и полон",
	jsonOk and type(jsonPets) == "table" and jsonPets.Money ~= nil
		and (jsonPets.Money[1] ~= nil or jsonPets.Money["1"] ~= nil))
check("питомец из 7.2 живёт в слоте 1 банка", PetService.GetPet(viewer, "Money", 1) ~= nil)
check("купленный слот 4 банка ПУСТ — ждёт покупки питомца",
	PetService.GetPet(viewer, "Money", 4) == nil)

-- 9.12. Кепы множителей: сильнейший возможный ростер упирается в потолок.
stored["slots_1005"] = {
	Money = { ["4"] = true, ["5"] = true, ["6"] = true, ["7"] = true, ["8"] = true, ["9"] = true, ["10"] = true },
	Upgrade = { ["4"] = true, ["5"] = true, ["6"] = true, ["7"] = true, ["8"] = true, ["9"] = true, ["10"] = true },
}
do
	local whaleMoney, whaleUpgrade = {}, {}
	for i = 1, 10 do
		whaleMoney[i] = { sp = "Coinpup", r = "Legendary", lvl = 25, name = "Кит" .. i, born = 1 }
		whaleUpgrade[i] = { sp = "Helix", r = "Legendary", lvl = 25, name = "Тюнинг" .. i, born = 1 }
	end
	local petStore = MOCK.getStoreData(MapConfig.Pets.StoreName)
	petStore["pets_1005"] = { Money = whaleMoney, Upgrade = whaleUpgrade }
end
local whale = MOCK.addPlayer(1005, "Кит")
MOCK.step(2)
check("кеп дохода: множитель не выше MaxEffectBonus",
	math.abs(PetService.GetIncomeMultiplier(whale) - MapConfig.Pets.MaxEffectBonus) < 0.001,
	string.format("×%.3f", PetService.GetIncomeMultiplier(whale)))
check("кеп скидки: не ниже 1 − MaxDiscount",
	math.abs(PetService.GetSlotPriceMultiplier(whale) - (1 - MapConfig.Pets.MaxDiscount)) < 0.001,
	string.format("×%.3f", PetService.GetSlotPriceMultiplier(whale)))

-- 9.13. Битый сейв питомцев чинится при входе (зеркало a5abcec).
local petStore = MOCK.getStoreData(MapConfig.Pets.StoreName)
petStore["pets_1004"] = {
	Money = {
		[1] = { sp = "Coinpup", r = "Common", lvl = 1, name = "Хороший", born = 1 },
		[2] = { sp = "NoSuch", r = "Common", lvl = 1, name = "БитыйВид", born = 1 },
		[5] = { sp = "Piggy", r = "Rare", lvl = 1, name = "Лишний", born = 1 },
	},
	Research = {
		[1] = { sp = "Owlby", r = "Hack", lvl = 1, name = "БитаяРедкость", born = 1 },
	},
	Upgrade = {
		[1] = { sp = "Helix", r = "Legendary", lvl = 999, name = "" },
	},
}
local broken = MOCK.addPlayer(1004, "БитыйСейв")
MOCK.step(2)
local brokenPets = PetService.GetPets(broken)
check("битый сейв загрузился", type(brokenPets) == "table")
-- v6.2.1: автовылупления нет — битый питомец просто выбрасывается,
-- слот остаётся пустым и ждёт покупки.
check("неизвестный вид выброшен, слот остался пустым",
	brokenPets ~= nil and brokenPets.Money[2] == nil,
	brokenPets and brokenPets.Money[2] and brokenPets.Money[2].sp)
check("питомец вне открытого слота выброшен",
	brokenPets ~= nil and brokenPets.Money[5] == nil)
check("битая редкость выброшена, слот Research пуст",
	brokenPets ~= nil and brokenPets.Research[1] == nil,
	brokenPets and brokenPets.Research[1] and brokenPets.Research[1].r)
check("урезанный уровень приведён к валидному",
	brokenPets ~= nil and brokenPets.Upgrade[1] ~= nil
		and brokenPets.Upgrade[1].lvl >= 1 and brokenPets.Upgrade[1].lvl <= MapConfig.Pets.MaxLevel,
	brokenPets and brokenPets.Upgrade[1] and brokenPets.Upgrade[1].lvl)
check("пустое имя перегенерировано",
	brokenPets ~= nil and brokenPets.Upgrade[1] ~= nil
		and utf8.len(brokenPets.Upgrade[1].name) ~= nil and utf8.len(brokenPets.Upgrade[1].name) >= 1,
	brokenPets and brokenPets.Upgrade[1] and brokenPets.Upgrade[1].name)
local brokenTotal = 0
for _, f in ipairs({ "Money", "Research", "Upgrade" }) do
	for _ in brokenPets[f] do brokenTotal += 1 end
end
check("после починки остались только валидные (Money 1 + Upgrade 1)",
	brokenTotal == 2, brokenTotal)

-- 9.14. Переименование: пресет, только своё имя, rate-limit 1/сек.
local remotesFolder = game:GetService("ReplicatedStorage"):FindFirstChild("PetFactoryRemotes")
local petEvent = remotesFolder and remotesFolder:FindFirstChild("PetEvent")
check("RemoteEvent PetEvent создан", petEvent ~= nil)
local named = PetService.GetPet(viewer, "Money", 1)
local oldName = named and named.name
petEvent:FireServer(viewer, "rerollName", "Money", 1)
local newName = PetService.GetPet(viewer, "Money", 1).name
check("переименование сменило имя", newName ~= oldName, string.format("%s -> %s", oldName, newName))
petEvent:FireServer(viewer, "rerollName", "Money", 1)
check("rate-limit блокирует мгновенный повтор",
	PetService.GetPet(viewer, "Money", 1).name == newName,
	PetService.GetPet(viewer, "Money", 1).name)
petEvent:FireServer(viewer, "rerollName", "Money", 99)
check("слот вне диапазона не трогается",
	PetService.GetPet(viewer, "Money", 1).name == newName)
petEvent:FireServer(viewer, "rerollName", "UnknownFactory", 1)
check("неизвестный цех не трогает ростер",
	PetService.GetPet(viewer, "Money", 1).name == newName)

-- 9.15. Персистентность: ростер переживает перезаход байт в байт.
local jsonBefore = PetService.GetRosterJSON(viewer)
MOCK.removePlayer(1001)
MOCK.step(2)
local viewerBack = MOCK.addPlayer(1001, "Тестер")
MOCK.step(2)
local jsonAfter = PetService.GetRosterJSON(viewerBack)
check("питомцы пережили перезаход без изменений",
	type(jsonBefore) == "string" and jsonBefore == jsonAfter,
	jsonAfter and #jsonAfter)

-- Клиентскому разделу нужен ровно один владелец с ростером:
-- убираем всех, кроме зрителя 1001 (в том числе «Чужой» ещё из раздела 7).
do
	local playersSvc = game:GetService("Players")
	for _, pl in ipairs(playersSvc:GetPlayers()) do
		if pl.UserId ~= 1001 then MOCK.removePlayer(pl.UserId) end
	end
end
MOCK.step(2)
check("для клиентского рендера остался один владелец",
	#game:GetService("Players"):GetPlayers() == 1,
	#game:GetService("Players"):GetPlayers())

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
check("анимированных деталей в цехах много", motionParts > 50, motionParts)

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
-- v6.2.1: MotionVector хранится в МИРОВЫХ осях — пачка едет вдоль него,
-- а не вдоль локальной оси цеха. На повёрнутых участках это разные
-- направления: до фикса (base.cf * CFrame.new(vec)) направление
-- удваивалось и груз уезжал за стену, вплоть до вылета за участок.
local packDelta = cashPack.Position - packPos0
local packVec = cashPack:GetAttribute("MotionVector")
local packDot = if (packDelta.Magnitude > 0.1 and packVec)
	then packDelta.Unit:Dot(packVec.Unit) else 0
check("пачка едет вдоль МИРОВОГО вектора движения", packDot > 0.9,
	string.format("dot=%.2f", packDot))
check("кольцо ядра вращается", (coreRing.Position - ringPos0).Magnitude > 0.4,
	string.format("%.2f", (coreRing.Position - ringPos0).Magnitude))
-- v6.2.3: потолочный декор статичен — лампа не двигается за секунду симуляции.
check("подвесная лампа статична (потолочный декор)", pendant ~= nil and (pendant.Position - pendantPos0).Magnitude < 0.01,
	pendant and string.format("%.3f", (pendant.Position - pendantPos0).Magnitude))
check("потолочный декор помечен CeilingMount",
	pendant ~= nil and pendant:GetAttribute("CeilingMount") == true
	and pendant:GetAttribute("MountTopY") ~= nil)

-- 10.6. v6.2.4: конвейер синхронен со штампом, обод хранилища слитный,
-- красота (плинтус и мягкий свет) на месте.
lookInto(moneyLab)
local ingot1 = partIn(moneyLab, "PressIngot_1")
local pressHead2 = partIn(moneyLab, "PressHead")
local pP = pressHead2:GetAttribute("MotionPeriod")
local iP = ingot1:GetAttribute("MotionPeriod")
local iPh = ingot1:GetAttribute("MotionPhase")
check("период ленты = 3 × период штампа (10.2 = 3 × 3.4)", math.abs(iP - 3 * pP) < 1e-3,
	string.format("%.2f / %.2f", iP, pP))
local spawn = ((-iPh * iP) % pP + pP) % pP
local hit = 0.25 * pP -- удар: конец фазы DownFrac = 0.25 цикла
check("слиток появляется в момент удара штампа",
	math.min(math.abs(spawn - hit), pP - math.abs(spawn - hit)) < 0.02,
	string.format("%.3f vs %.3f", spawn, hit))
local collarN, weldN, trimN, lightN = 0, 0, 0, 0
for _, d in ipairs(moneyLab:GetDescendants()) do
	if d:IsA("BasePart") and d.Name == "VaultCollar" then collarN += 1 end
	if d:IsA("WeldConstraint") then weldN += 1 end
	if d:IsA("BasePart") and d.Name:sub(1, 4) == "Trim" then trimN += 1 end
	if d:IsA("PointLight") and d:GetAttribute("LampLight") == true then lightN += 1 end
end
check("обод хранилища слитный (11 сегментов, 10 сварок)", collarN == 11 and weldN == 10,
	string.format("%d сегментов / %d сварок", collarN, weldN))
-- v6.2.6: NoSnap — сегменты слитной рамы не должны участвовать в snap.
local noSnapN = 0
for _, d in ipairs(moneyLab:GetDescendants()) do
	if d:IsA("BasePart") and d.Name == "VaultCollar" and d:GetAttribute("NoSnap") == true then
		noSnapN += 1
	end
end
check("сегменты обода помечены NoSnap (11/11)", noSnapN == 11,
	string.format("%d/11", noSnapN))
-- v6.2.6: resolveOverlap — ковёр и прилавок не пересекаются (локальный AABB).
local rugPart, counterPart = nil, nil
for _, d in ipairs(moneyLab:GetDescendants()) do
	if d:IsA("BasePart") and d.Name == "DecoRug" then rugPart = d end
	if d:IsA("BasePart") and d.Name == "CounterBody" then counterPart = d end
end
local rugOk = true
local rugPen = 0
if rugPart and counterPart then
	local ref = moneyLab:FindFirstChild("InteriorReferenceFrame")
	local fr = ref and ref.Value
	if fr then
		local lr = fr:ToObjectSpace(rugPart.CFrame)
		local lc = fr:ToObjectSpace(counterPart.CFrame)
		local px = math.min(lr.X + rugPart.Size.X / 2, lc.X + counterPart.Size.X / 2)
			- math.max(lr.X - rugPart.Size.X / 2, lc.X - counterPart.Size.X / 2)
		local py = math.min(lr.Y + rugPart.Size.Y / 2, lc.Y + counterPart.Size.Y / 2)
			- math.max(lr.Y - rugPart.Size.Y / 2, lc.Y - counterPart.Size.Y / 2)
		local pz = math.min(lr.Z + rugPart.Size.Z / 2, lc.Z + counterPart.Size.Z / 2)
			- math.max(lr.Z - rugPart.Size.Z / 2, lc.Z - counterPart.Size.Z / 2)
		rugPen = math.min(px, py, pz)
		rugOk = rugPen <= 0
	end
end
check("resolveOverlap: ковёр и прилавок не пересекаются", rugOk,
	string.format("пенетрация %.2f студ.", rugPen))
check("плинтус и мягкий свет на месте (5 + 4)", trimN == 5 and lightN == 4,
	string.format("%d плинтус / %d свет", trimN, lightN))
check("лампа пресса мигает по такту удара", pressLamp.LocalTransparencyModifier > 0.5,
	string.format("%.2f", pressLamp.LocalTransparencyModifier))

-- 10.7. v6.2.5: наследие удалено, PressIngot на ленте, стиль интерьера.
local legacyN = 0
for _, d in ipairs(moneyLab:GetDescendants()) do
	if d:IsA("BasePart") and string.find(d.Name, "^BullionIngot") then legacyN += 1 end
end
check("наследие старых слитков BullionIngot удалено (0)", legacyN == 0, legacyN)
local ingotN = 0
for _, d in ipairs(moneyLab:GetDescendants()) do
	if d:IsA("BasePart") and string.find(d.Name, "^PressIngot") then ingotN += 1 end
end
check("на ленте три синхронных PressIngot", ingotN == 3, ingotN)
-- Палитра по цехам: роли деталей и цвета ламп.
local function labColor(lab, role)
	for _, d in ipairs(lab:GetDescendants()) do
		if d:IsA("BasePart") and d:GetAttribute("Role") == role then
			return d.Color
		end
	end
	return nil
end
local function labLight(lab)
	for _, d in ipairs(lab:GetDescendants()) do
		if d:IsA("PointLight") and d:GetAttribute("LampLight") == true then
			return d.Color
		end
	end
	return nil
end
check("Money: стены с role Wall и плинтус с role Trim",
	labColor(moneyLab, "Wall") ~= nil and labColor(moneyLab, "Trim") ~= nil)
check("Money: свет лампы тёплый (Из InteriorStyle.Money.Light)",
	labLight(moneyLab) ~= nil and labLight(moneyLab).R > labLight(moneyLab).B,
	labLight(moneyLab) and string.format("%.2f/%.2f/%.2f",
		labLight(moneyLab).R, labLight(moneyLab).G, labLight(moneyLab).B))
check("Research: свет лампы холодный",
	labLight(researchLab) ~= nil and labLight(researchLab).B > labLight(researchLab).R,
	labLight(researchLab) and string.format("%.2f/%.2f/%.2f",
		labLight(researchLab).R, labLight(researchLab).G, labLight(researchLab).B))
check("Upgrade: свет лампы фиолетовый (B > G)",
	labLight(upgradeLab) ~= nil and labLight(upgradeLab).B > labLight(upgradeLab).G,
	labLight(upgradeLab) and string.format("%.2f/%.2f/%.2f",
		labLight(upgradeLab).R, labLight(upgradeLab).G, labLight(upgradeLab).B))
local decoM, decoR, decoU = 0, 0, 0
for _, d in ipairs(moneyLab:GetDescendants()) do
	if d:IsA("BasePart") and d:GetAttribute("Category") == "Deco" then decoM += 1 end
end
for _, d in ipairs(researchLab:GetDescendants()) do
	if d:IsA("BasePart") and d:GetAttribute("Category") == "Deco" then decoR += 1 end
end
for _, d in ipairs(upgradeLab:GetDescendants()) do
	if d:IsA("BasePart") and d:GetAttribute("Category") == "Deco" then decoU += 1 end
end
check("декор-наборы: 3 детали на каждый цех (3/3/3)",
	decoM == 3 and decoR == 3 and decoU == 3,
	string.format("%d/%d/%d", decoM, decoR, decoU))
check("в синем цехе подсвечены экраны (ScreenGlow)",
	(partIn(researchLab, "ResearchScreen") or partIn(researchLab, "LabWallSign"))
	and partIn(researchLab, "ResearchScreen").Material == Enum.Material.Neon)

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
-- v6.2.4: период ленты 10.2 с — ищем окно fade (f > 0.93) короткими шагами.
lookInto(moneyLab)
local faded = 0
for _ = 1, 60 do -- до 60 × 0.5 с = 30 с ≈ 3 цикла ленты (10.2 с)
	MOCK.step(10)
	for _, d in ipairs(moneyLab:GetChildren()) do
		if d:IsA("BasePart") and d:GetAttribute("MotionKind") == "travel" then
			if d.LocalTransparencyModifier > 0.01 then faded += 1 end
		end
	end
	if faded > 0 then break end
end
check("груз гаснет у края ленты", faded > 0, faded)

line()
print("11. Питомцы: клиентский рендер (MapClientFX)")

-- Модели питомцев строятся ТОЛЬКО на клиенте из JSON-ростера:
-- серверный бюджет деталей не вырос ни на одну BasePart.
local builtPets = {}
for _, d in ipairs(workspace:GetDescendants()) do
	if d:IsA("Model") and d:GetAttribute("IsPet") then
		table.insert(builtPets, d)
	end
end
check("модели питомцев построены на клиенте", #builtPets == 4, #builtPets)

local completePets = 0
for _, m in ipairs(builtPets) do
	local body = m:FindFirstChild("Body")
	local gui = body and body:FindFirstChildOfClass("BillboardGui")
	local label = gui and gui:FindFirstChildWhichIsA("TextLabel")
	local eyeL = m:FindFirstChild("EyeL")
	local eyeR = m:FindFirstChild("EyeR")
	if body and gui and label and eyeL and eyeR and m.PrimaryPart == body then
		completePets += 1
	end
end
check("у каждого питомца тело, глаза и табличка с именем", completePets == #builtPets,
	string.format("%d из %d", completePets, #builtPets))

-- Табличка несёт имя, уровень и цвет редкости.
local sampleModel, sampleLabel
for _, m in ipairs(builtPets) do
	if m.Name == "Pet_Money_01" then
		sampleModel = m
		local body = m:FindFirstChild("Body")
		local gui = body and body:FindFirstChildOfClass("BillboardGui")
		sampleLabel = gui and gui:FindFirstChildWhichIsA("TextLabel")
	end
end
check("питомец Money-слота 1 найден по имени модели", sampleModel ~= nil, sampleModel and sampleModel.Name)
check("на табличке имя, уровень и вид",
	sampleLabel ~= nil and string.find(sampleLabel.Text, "· Ур.", 1, true) ~= nil,
	sampleLabel and sampleLabel.Text)

-- Тело стоит над падом своего слота (базовая поза до bob-анимации).
local ownerPlot = PlotService.getPlotByIndex(viewerIndex)
local ownerMoney = ownerPlot and labOf(ownerPlot, "Money") or nil
local ownerPad = ownerMoney and slotModel(ownerMoney, 1)
		and slotModel(ownerMoney, 1):FindFirstChild("SlotPad") or nil
local sampleBody = sampleModel and sampleModel:FindFirstChild("Body")
check("питомец висит над своим падом",
	ownerPad ~= nil and sampleBody ~= nil
		and math.abs(sampleBody.CFrame.Position.X - ownerPad.CFrame.Position.X) < 0.01
		and math.abs(sampleBody.CFrame.Position.Z - ownerPad.CFrame.Position.Z) < 0.01
		and sampleBody.CFrame.Position.Y > ownerPad.CFrame.Position.Y,
	sampleBody and string.format("ΔY=%.2f", sampleBody.CFrame.Position.Y - ownerPad.CFrame.Position.Y))

-- Pop-in завершился: масштаб вернулся к единице.
local fullScale = 0
for _, m in ipairs(builtPets) do
	if m:GetScale() == 1 then fullScale += 1 end
end
check("pop-in завершился у всех питомцев", fullScale == #builtPets,
	string.format("%d из %d", fullScale, #builtPets))

-- Чужим игрокам (LocalPlayer ≠ владельцу) ClickDetector не ставится.
local detectors = 0
for _, m in ipairs(builtPets) do
	for _, d in ipairs(m:GetDescendants()) do
		if d:IsA("ClickDetector") then detectors += 1 end
	end
end
check("без владельца ClickDetector не создаётся", detectors == 0, detectors)

-- Серверный бюджет не вырос: клиентские тела питомцев живут в Model с
-- атрибутом IsPet и в счёт MapBuilder не входят (RenderMode = "client").
local function underPetModel(inst)
	local node = inst
	while node do
		if node:IsA("Model") and node:GetAttribute("IsPet") then return true end
		node = node.Parent
	end
	return false
end
local mapRoot = workspace:FindFirstChild("Map")
local serverParts = 0
if mapRoot then
	for _, d in ipairs(mapRoot:GetDescendants()) do
		if d:IsA("BasePart") and not underPetModel(d) then serverParts += 1 end
	end
end
check("после клиентского рендера серверный бюджет не вырос (9877)",
	serverParts == 9877, serverParts)

line()
print("ИТОГО: " .. (failures == 0 and "все проверки пройдены" or (failures .. " провалов")))
if failures > 0 then error("проверки не пройдены: " .. failures) end
'''

p = []
p.append("--!nonstrict\n-- Драйвер офлайн-проверки (генерируется build_combined.py)\n\n")
p.append("local MOCK = (loadstring(" + luau_str(mock_src) + ', "@mock.luau"))()\n')
p.append("MOCK.setup({\n")
for k in ("MapConfig", "MapBuilder", "PlotBuilder", "PlotService", "VaultService", "ResearchService", "PetService", "SlotService"):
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
