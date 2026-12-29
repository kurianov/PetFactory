--!nonstrict
--[[
	ResearchService v6.1 — очки знаний и заполнение колбы знаний.
	Путь: ServerScriptService/ResearchService  (ModuleScript)
	Запуск из ServerMain (Script):
		local ResearchService = require(ServerScriptService.ResearchService)
		ResearchService.start(Map)

	Как это работает
	----------------
1) v8.27: знания приносят ТОЛЬКО питомцы Research-цеха (пассивных знаний
   нет). Скорость = сумма производительностей (%) этих питомцев ×
   MapConfig.Research.PointsPerPctPerSec (v8.40: 0.01333 — в ~19 раз
   медленнее, чем было 0.25): пустая лаборатория даёт 0 очков в секунду,
   Котёнок 10% → 0.1333 очка/с, колба знаний (120 очков) наполняется
   примерно за 15 минут. Скорость живая —
   PetService.GetResearchPerSec пересчитывается каждый тик (ступень,
   уровень, бонус исследований). Закрытые места без питомцев ничего не дают.
   ResearchService.refreshOpenSlots по-прежнему обновляет счётчик открытых
   мест (его зовёт SlotService), но на скорость он больше не влияет.
	2) v8.40: колба знаний стоит в СВОЕЙ синей лаборатории Research (раньше
	   жидкость по ошибке наполнялась в фиолетовой Башне ДНК). Круглая
	   колба наполняется снизу вверх: шар-жидкость (fill = "S") растёт от
	   нижней точки стекла, по её верху едет мениск. Заполнение идёт от
	   0 % до 100 %; когда шкала дошла до конца, открывается очередная
	   технология, счётчик технологий растёт, и заполнение начинается заново.
	   В Башне ДНК (цех Upgrade) жидкостью колбы-реактора управляет клиент
	   (MapClientFX): она показывает прогресс ДНК питомца, стоящего в реакторе.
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
	-- v8.40: колба знаний — в самой лаборатории Research (шар-жидкость
	-- ResearchFlaskLiquid + мениск ResearchFlaskMeniscus), поэтому сосуд
	-- считается в системе координат Research-цеха.
	local vesselLab = lab
	local vesselFrame = frameValue.Value

	-- Табло на стене: SurfaceGui внутри экрана.
	local board = nil
	local screen = lab:FindFirstChild("ResearchScreen")
	if screen then
		local gui = screen:FindFirstChild("ResearchScreenTextGui")
		board = gui and gui:FindFirstChild("ResearchScreenText") or nil
	end

	-- Локальные X/Z жидкости и мениска (для заполнения-шара они не меняются).
	local liquid = vesselLab:FindFirstChild("ResearchFlaskLiquid")
	local meniscus = vesselLab:FindFirstChild("ResearchFlaskMeniscus")
	local liquidX, liquidZ, menX, menZ = 0, 11, 0, 11
	if liquid and liquid:IsA("BasePart") then
		local lp = vesselFrame:ToObjectSpace(liquid.CFrame).Position
		liquidX, liquidZ = lp.X, lp.Z
	end
	if meniscus and meniscus:IsA("BasePart") then
		local mp = vesselFrame:ToObjectSpace(meniscus.CFrame).Position
		menX, menZ = mp.X, mp.Z
	end

	return {
		index = plot:GetAttribute("PlotIndex") or 0,
		plot = plot,
		lab = lab,
		frame = frameValue.Value,
		-- Сосуд с жидкостью — в самой лаборатории Research (v8.40).
		vesselLab = vesselLab,
		vesselFrame = vesselFrame,
		liquid = liquid,
		meniscus = meniscus,
		liquidX = liquidX, liquidZ = liquidZ, menX = menX, menZ = menZ,
		bar = lab:FindFirstChild("ResearchProgress"),
		board = board,
		points = 0,
		techs = 0,
		progress = 0,
		rate = 0, -- v8.27: очков в секунду от питомцев Research-цеха (пусто = 0)
		openSlots = 0,
		owner = nil,
	}
end

-- ════════════════════════════════════════════════════════════════════════════
--  ПРИМЕНЕНИЕ СОСТОЯНИЯ
-- ════════════════════════════════════════════════════════════════════════════

-- v8.27: знания в leaderstats (видно в списке игроков как «Research»).
local function ensureResearchValue(player: Player?, points: number)
	if not player or not player.Parent then return end
	local stats = player:FindFirstChild("leaderstats")
	if not stats then
		stats = Instance.new("Folder")
		stats.Name = "leaderstats"
		stats.Parent = player
	end
	local v = stats:FindFirstChild("Research")
	if not v then
		v = Instance.new("IntValue")
		v.Name = "Research"
		v.Parent = stats
	end
	local whole = math.floor((tonumber(points) or 0) + 0.5)
	if v.Value ~= whole then v.Value = whole end
end

local function applyVisuals(lab)
	local p = math.clamp(lab.progress, 0, 1)
	if lab.owner then ensureResearchValue(lab.owner, lab.points) end
	if lab.liquid then
		local base = lab.liquid:GetAttribute("FillBase")
		local length = lab.liquid:GetAttribute("FillLength")
		if base and length then
			-- Жидкость и мениск живут в цехе Research, поэтому считаем
			-- заполнение в его локальных координатах.
			if lab.liquid:GetAttribute("FillAxis") == "S" then
				-- v8.42: шар-жидкость виден с самого начала изучения: нижняя точка — на
				-- верху плинта (base + 0.14), диаметр растёт от 0.7 до полного 5.6 по мере
				-- накопления знаний (p = 0…1), мениск-диск едет по верху шара.
				local visBase = base + 0.14
				local d = 0.7 + (length - 0.7) * math.clamp(p, 0, 1)
				local lx, lz = lab.liquidX or 0, lab.liquidZ or 11
				lab.liquid.Size = Vector3.new(d, d, d)
				lab.liquid.Position = (lab.vesselFrame * CFrame.new(lx, visBase + d / 2, lz)).Position
				if lab.meniscus then
					local md = math.max(d * 0.62, 0.24)
					lab.meniscus.Size = Vector3.new(0.14, md, md)
					lab.meniscus.Position = (lab.vesselFrame * CFrame.new(lab.menX or lx, visBase + d * 0.9, lab.menZ or lz)).Position
				end
			else
				local h = applyFill(lab.liquid, lab.vesselFrame, base, length, p)
				if lab.meniscus then
					applyMeniscus(lab.meniscus, lab.vesselFrame, base + h)
				end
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

-- Счётчик открытых мест лаборатории (вызывает SlotService после покупки
-- места). v8.27: на скорость знаний больше не влияет — её задают питомцы.
local function refreshLab(lab): number
	local open = countOpenSlots(lab.lab)
	if open ~= lab.openSlots then
		lab.openSlots = open
	end
	return lab.openSlots
end

local function update(dt: number)
	for _, lab in pairs(labs) do
		refreshLab(lab)
		if lab.owner then
			-- v8.27: знания/с = Σ Pct(%) питомцев Research-цеха × PointsPerPctPerSec (v8.40: 0.01333).
			-- Пустая лаборатория (или без питомцев) — 0, пассивного дохода нет.
			lab.rate = PetService.GetResearchPerSec(lab.owner)
			if lab.rate > 0 then
				lab.points += lab.rate * dt
				recompute(lab)
				pushPetBonus(lab) -- v8.25: технологии → бонус производительности питомцев
			end
		else
			lab.rate = 0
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
				lab.rate = 0 -- v8.27: скорость появится только от питомцев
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

	-- v8.27: dt — реальное время между шагами (os.clock), чтобы «очков в
	-- секунду» совпадали с секундой.
	task.spawn(function()
		local last = os.clock()
		while true do
			task.wait(STEP)
			local now = os.clock()
			local dt = math.clamp(now - last, 0, 0.5)
			last = now
			ResearchService._step(dt)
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

-- v8.33: данные журнала исследований для клиента (KioskService).
function ResearchService.getLabInfo(plotIndex: number): any?
	local lab = labs[plotIndex]
	if not lab then return nil end
	return { techs = lab.techs or 0, progress = lab.progress or 0, points = lab.points or 0 }
end

return ResearchService
