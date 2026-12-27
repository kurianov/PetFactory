--!nonstrict
--[[
	ResearchService v6.1 — очки знаний и заполнение колбы знаний.
	Путь: ServerScriptService/ResearchService  (ModuleScript)
	Запуск из ServerMain (Script):
		local ResearchService = require(ServerScriptService.ResearchService)
		ResearchService.start(Map)

	Как это работает
	----------------
1) Питомцы на открытых местах лаборатории копят очки знаний. Скорость
   задаёт MapConfig.Research: база плюс вклад каждого открытого места
   питомца. Закрытые места («призрачные» плиты под замком) знаний
   не дают, пока их не купят. Питомцы и открытые места считаются в цехе
   Research — это игровое правило, и оно никуда не переносится.
   После покупки места скорость пересчитывается явно
   (ResearchService.refreshOpenSlots — его зовёт SlotService).
   С v6.2 базовая скорость умножается на мощность Research-питомцев
   владельца (PetService.GetResearchSpeedMultiplier, кеп
   MapConfig.Pets.MaxEffectBonus): lab.rate остаётся базовым,
   множитель применяется в момент накопления каждого тика.
	2) Колба знаний стоит в цехе Upgrade (широкая круглая биолабораторная
	   колба) и наполняется снизу вверх: сервер тянет высоту столбика
	   жидкости (fill = "Y"), а по поверхности едет мениск. Заполнение идёт
	   от 0 % до 100 %; когда шкала дошла до конца, открывается очередная
	   технология, счётчик технологий растёт, и заполнение начинается заново.
	3) Та же доля показана полосой на стене лаборатории Research
	   (fill = "X") и числом на экране: «ЗНАНИЙ 1234 · ПРОГРЕСС 42 %».
	4) Знания копятся, пока за участком стоит владелец: без питомцев колба
	   не растёт. Накопленные очки остаются в лаборатории и после ухода
	   владельца — знания не уносят с собой.

	Безопасность
	------------
	Сервис не слушает ни одного RemoteEvent: клиент не может прислать очки
	знаний или процент заполнения. Единственный вход — серверные тики и
	отладочный API ResearchService.addKnowledge / setProgress для студии.

	Зависимости: ReplicatedStorage/Shared/MapConfig,
	ServerScriptService/PlotService, /PetService (v6.2)
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local MapConfig = require(ReplicatedStorage.Shared.MapConfig)
local PlotService = require(ServerScriptService.PlotService)
local PetService = require(ServerScriptService.PetService)

local ResearchService = {}

local R = MapConfig.Research
local STEP = 0.05                      -- шаг цикла обновления, сек
local UI_STEP = 0.1                    -- как часто обновляются колба и табло
local labs: { [number]: any } = {}     -- индекс участка → состояние лаборатории

-- ════════════════════════════════════════════════════════════════════════════
--  ПОИСК ДЕТАЛЕЙ
-- ════════════════════════════════════════════════════════════════════════════

local function findLab(plot: Instance, key: string): Instance?
	for _, child in ipairs(plot:GetDescendants()) do
		if child:IsA("Model") and child:GetAttribute("LabKey") == key then
			return child
		end
	end
	return nil
end

-- Открытые рабочие места ВНУТРИ цеха: знания дают только живые питомцы.
local function countOpenSlots(lab: Instance): number
	local open = 0
	for _, child in ipairs(lab:GetDescendants()) do
		if child:IsA("Model") and child:GetAttribute("SlotIndex") then
			if child:GetAttribute("SlotOpen") == true then open += 1 end
		end
	end
	return open
end

-- ════════════════════════════════════════════════════════════════════════════
--  ЗАПОЛНЕНИЕ ДЕТАЛЕЙ
--  Деталь с признаком FillAxis — сосуд, который сервер наполняет сам.
--  Размер и положение считаются в локальных координатах цеха, поэтому
--  одинаково работают на всех участках кольца (у цехов разный поворот).
-- ════════════════════════════════════════════════════════════════════════════

-- Поднять столбик жидкости (ось Y) или растянуть полосу (ось X).
-- Возвращает новую длину по оси заполнения.
local function applyFill(part: BasePart, frame: CFrame, base: number, length: number, progress: number): number
	local size = part.Size
	local h = math.max(length * progress, 0.05)
	local localPos = frame:ToObjectSpace(part.CFrame).Position
	part.Size = Vector3.new(h, size.Y, size.Z)
	if part:GetAttribute("FillAxis") == "Y" then
		part.Position = (frame * CFrame.new(localPos.X, base + h / 2, localPos.Z)).Position
	else
		part.Position = (frame * CFrame.new(base + h / 2, localPos.Y, localPos.Z)).Position
	end
	return h
end

-- Мениск едет по поверхности жидкости: тонкий диск, лежащий на её верху.
local function applyMeniscus(part: BasePart, frame: CFrame, topY: number)
	local localPos = frame:ToObjectSpace(part.CFrame).Position
	local size = part.Size
	part.Position = (frame * CFrame.new(localPos.X, topY + size.X / 2, localPos.Z)).Position
end

-- ════════════════════════════════════════════════════════════════════════════
--  СБОР СОСТОЯНИЯ ЛАБОРАТОРИИ
-- ════════════════════════════════════════════════════════════════════════════

local function collectLab(plot: Instance): any?
	local lab = findLab(plot, "Research")
	if not lab then return nil end
	local frameValue = lab:FindFirstChild("InteriorReferenceFrame")
	if not frameValue or not frameValue:IsA("CFrameValue") then return nil end

	-- Колба знаний стоит в цехе Upgrade: наполнять её нужно в системе
	-- координат этого цеха, иначе столбик жидкости встанет не туда.
	local vesselLab = findLab(plot, "Upgrade")
	local vesselFrame = nil
	if vesselLab then
		local vesselFrameValue = vesselLab:FindFirstChild("InteriorReferenceFrame")
		if vesselFrameValue and vesselFrameValue:IsA("CFrameValue") then
			vesselFrame = vesselFrameValue.Value
		end
	end

	-- Табло на стене: SurfaceGui внутри экрана.
	local board = nil
	local screen = lab:FindFirstChild("ResearchScreen")
	if screen then
		local gui = screen:FindFirstChild("ResearchScreenTextGui")
		board = gui and gui:FindFirstChild("ResearchScreenText") or nil
	end

	return {
		index = plot:GetAttribute("PlotIndex") or 0,
		plot = plot,
		lab = lab,
		frame = frameValue.Value,
		-- Сосуд с жидкостью — в цехе Upgrade.
		vesselLab = vesselLab,
		vesselFrame = vesselFrame or frameValue.Value,
		liquid = vesselLab and vesselLab:FindFirstChild("UpgradeFlaskLiquid") or nil,
		meniscus = vesselLab and vesselLab:FindFirstChild("UpgradeFlaskMeniscus") or nil,
		bar = lab:FindFirstChild("ResearchProgress"),
		board = board,
		points = 0,
		techs = 0,
		progress = 0,
		rate = R.BaseRate,
		openSlots = 0,
		owner = nil,
	}
end

-- ════════════════════════════════════════════════════════════════════════════
--  ПРИМЕНЕНИЕ СОСТОЯНИЯ
-- ════════════════════════════════════════════════════════════════════════════

local function applyVisuals(lab)
	local p = math.clamp(lab.progress, 0, 1)
	if lab.liquid then
		local base = lab.liquid:GetAttribute("FillBase")
		local length = lab.liquid:GetAttribute("FillLength")
		if base and length then
			-- Жидкость и мениск живут в цехе Upgrade, поэтому считаем
			-- заполнение в его локальных координатах.
			local h = applyFill(lab.liquid, lab.vesselFrame, base, length, p)
			if lab.meniscus then
				applyMeniscus(lab.meniscus, lab.vesselFrame, base + h)
			end
		end
	end
	if lab.bar then
		local base = lab.bar:GetAttribute("FillBase")
		local length = lab.bar:GetAttribute("FillLength")
		if base and length then
			applyFill(lab.bar, lab.frame, base, length, p)
		end
	end
	if lab.board then
		lab.board.Text = string.format(
			"RESEARCH LAB\nЗНАНИЙ  %d\nПРОГРЕСС  %d%%",
			math.floor(lab.points + 0.5),
			math.floor(p * 100 + 0.5))
	end
end

-- Пересчитать технологии и долю заполнения по накопленным очкам.
local function recompute(lab)
	local techs = math.floor(lab.points / R.PointsPerTech)
	lab.techs = techs
	lab.progress = lab.points / R.PointsPerTech - techs
end

-- ════════════════════════════════════════════════════════════════════════════
--  ВЛАДЕЛЕЦ УЧАСТКА
-- ════════════════════════════════════════════════════════════════════════════

-- v8.25: каждое открытие технологии (lab.techs) даёт +ResearchStepPct к
-- производительности ВСЕХ питомцев владельца (кеп ResearchBonusMaxPct = 20%).
local function pushPetBonus(lab)
	if not (lab and lab.owner) then return end
	local pcfg = MapConfig.Pets
	if not (pcfg and pcfg.ResearchStepPct) then return end
	local bonus = math.min(pcfg.ResearchBonusMaxPct or 20, (lab.techs or 0) * pcfg.ResearchStepPct)
	if lab.petBonus ~= bonus or lab.petBonusOwner ~= lab.owner then
		lab.petBonus = bonus
		lab.petBonusOwner = lab.owner
		PetService.SetResearchBonus(lab.owner, bonus)
	end
end

local function bindPlayer(player: Player)
	local index = PlotService.getPlotIndex and PlotService.getPlotIndex(player) or nil
	if index and labs[index] then
		labs[index].owner = player
		pushPetBonus(labs[index])
	end
end

-- Владелец ушёл: знания остаются в лаборатории, но капать перестают —
-- копать некому.
local function onPlayerRemoving(player: Player)
	for _, lab in pairs(labs) do
		if lab.owner == player then
			lab.owner = nil
		end
	end
end

-- ════════════════════════════════════════════════════════════════════════════
--  ЦИКЛ ОБНОВЛЕНИЯ
-- ════════════════════════════════════════════════════════════════════════════

-- Пересчитать вклад открытых мест лаборатории: после покупки места
-- скорость знаний меняется сразу (вызывает SlotService).
local function refreshLab(lab): number
	local open = countOpenSlots(lab.lab)
	if open ~= lab.openSlots then
		lab.openSlots = open
		lab.rate = R.BaseRate + open * R.RatePerSlot
	end
	return lab.openSlots
end

local function update(dt: number)
	for _, lab in pairs(labs) do
		refreshLab(lab)
		if lab.owner then
			-- v6.2: Research-питомцы умножают базовую скорость (кеп в
			-- MapConfig.Pets.MaxEffectBonus); lab.rate остаётся базовым,
			-- множитель считается по ростеру владельца на каждом тике.
			lab.points += lab.rate * dt
				* PetService.GetResearchSpeedMultiplier(lab.owner)
			recompute(lab)
			pushPetBonus(lab) -- v8.25: технологии → бонус производительности питомцев
		end
	end

	-- Колба, мениск, полоса и табло обновляются не чаще десяти раз в секунду.
	ResearchService._uiTimer = (ResearchService._uiTimer or 0) + dt
	if ResearchService._uiTimer >= UI_STEP then
		ResearchService._uiTimer = 0
		for _, lab in pairs(labs) do
			applyVisuals(lab)
		end
	end
end

-- ════════════════════════════════════════════════════════════════════════════
--  ЗАПУСК
-- ════════════════════════════════════════════════════════════════════════════

function ResearchService.start(mapFolder: Instance)
	local plotsFolder = mapFolder and mapFolder:FindFirstChild("Plots")
	if not plotsFolder then
		warn("[ResearchService] Нет workspace.Map.Plots — лаборатории не запущены.")
		return
	end

	local count = 0
	for _, plot in ipairs(plotsFolder:GetChildren()) do
		if plot:IsA("Model") then
			local lab = collectLab(plot)
			if lab then
				labs[lab.index] = lab
				lab.openSlots = countOpenSlots(lab.lab)
				lab.rate = R.BaseRate + lab.openSlots * R.RatePerSlot
				applyVisuals(lab)
				count += 1
			end
		end
	end
	print(string.format("[ResearchService] Лабораторий подключено: %d", count))

	-- Владелец участка назначается событием PlotService: участок могут
	-- занять и после старта сервиса.
	if PlotService.plotClaimed then
		PlotService.plotClaimed:Connect(function(index, player)
			local lab = labs[index]
			if lab and player then
				lab.owner = player
				pushPetBonus(lab)
			end
		end)
	end

	Players.PlayerAdded:Connect(bindPlayer)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in ipairs(Players:GetPlayers()) do
		bindPlayer(player)
	end

	task.spawn(function()
		while true do
			ResearchService._step(STEP)
			task.wait(STEP)
		end
	end)
end

-- Один шаг симуляции (вынесено отдельно, чтобы тесты шли по времени).
function ResearchService._step(dt: number)
	update(dt or STEP)
end

-- ════════════════════════════════════════════════════════════════════════════
--  ПУБЛИЧНЫЙ API
-- ════════════════════════════════════════════════════════════════════════════

function ResearchService.getLab(plotIndex: number): any?
	return labs[plotIndex]
end

-- Всего накоплено очков знаний.
function ResearchService.getPoints(plotIndex: number): number
	local lab = labs[plotIndex]
	return lab and lab.points or 0
end

-- Доля заполнения колбы: 0…1.
function ResearchService.getProgress(plotIndex: number): number
	local lab = labs[plotIndex]
	return lab and lab.progress or 0
end

-- Сколько технологий открыто.
function ResearchService.getTechs(plotIndex: number): number
	local lab = labs[plotIndex]
	return lab and lab.techs or 0
end

-- Скорость накопления очков знаний (в секунду).
function ResearchService.getRate(plotIndex: number): number
	local lab = labs[plotIndex]
	return lab and lab.rate or 0
end

-- Открытых рабочих мест в лаборатории.
function ResearchService.getOpenSlots(plotIndex: number): number
	local lab = labs[plotIndex]
	return lab and lab.openSlots or 0
end

-- Пересчитать открытые места и скорость знаний: вызывается сервером
-- после покупки места питомца (SlotService).
function ResearchService.refreshOpenSlots(plotIndex: number): number
	local lab = labs[plotIndex]
	if not lab then return 0 end
	return refreshLab(lab)
end

-- Владелец участка, за которым закреплена лаборатория.
function ResearchService.getOwner(plotIndex: number): Player?
	local lab = labs[plotIndex]
	return lab and lab.owner or nil
end

-- Ручная выдача очков знаний (для отладочных команд в Studio и для тестов).
function ResearchService.addKnowledge(plotIndex: number, amount: number)
	local lab = labs[plotIndex]
	if not lab then return end
	lab.points += amount
	recompute(lab)
	applyVisuals(lab)
end

-- Поставить заполнение колбы вручную (для студии и офлайн-рендеров).
function ResearchService.setProgress(plotIndex: number, fraction: number)
	local lab = labs[plotIndex]
	if not lab then return end
	lab.progress = math.clamp(fraction, 0, 1)
	lab.points = (lab.techs + lab.progress) * R.PointsPerTech
	applyVisuals(lab)
end

return ResearchService
