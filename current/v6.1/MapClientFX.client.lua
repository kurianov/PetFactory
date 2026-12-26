--!nonstrict
--[[
	MapClientFX v6.2 — сегментный SlotGlow, локальные анимации, LOD,
	авто-режим качества и КЛИЕНТСКИЙ РЕНДЕР ПИТОМЦЕВ.
	Путь: StarterPlayer/StarterPlayerScripts/MapClientFX  (LocalScript)

	Что делает:
	  1) авто-качество: на слабых устройствах гасит пульс/блум (SavedQualityLevel сравниваем ЧИСЛОМ);
	  2) Spin     — вращение одиночных деталей (монета, тарелка);
	  3) SpinModel— вращение моделей целиком (шестерёнки, вентиляторы);
	  4) Pulse    — мягкое мерцание неона и «пара» (шары с тегом Pulse);
	  5) SlotGlow — два десятисегментных SurfaceGui-ободка на слот; дальние GUI отключаются,
     скрытые места (SlotState = "hidden", их снял сервер после покупки) не светятся;
	  6) LOD      — участки: полный / сводка / выгружен + билборды по дистанции;
	  7) чистка декора, если StreamingEnabled выключен;
	  8) питомцы v6.2 — ростер из ReplicatedStorage/PetFactoryRemotes
	     (StringValue «Roster_<userId>», JSON от PetService): модели
	     строятся ТОЛЬКО на клиенте (бюджет сервера не растёт), стоят
	     над падами своих слотов, подпрыгивают и моргают; своё имя
	     меняется кликом (RemoteEvent PetEvent → сервер, пресет).

	Всё значения — из MapConfig.LOD (один источник правды с сервером).
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")
local Lighting = game:GetService("Lighting")
local UserInputService = game:GetService("UserInputService")
local UserSettings = UserSettings

local player = Players.LocalPlayer
local camera = workspace.CurrentCamera
workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
	camera = workspace.CurrentCamera
end)

local SETTINGS = {
	BillboardFullDistance = 40,
	BillboardFarDistance  = 70,
	SlotPulseDistance     = 105,
	PlotDetailedDistance  = 120,
	PlotSummaryDistance   = 300,
	DecorCullDistance     = 200,
	MotionDistance        = 150,
	UpdateInterval        = 0.2,
	PulseSpeed            = 2.2,
	PulseRange            = 0.14,
}

-- LOD: значения берём из MapConfig (сервер и клиент смотрят в одну таблицу)
do
	local ok, cfg = pcall(function()
		return require(game:GetService("ReplicatedStorage").Shared.MapConfig)
	end)
	if ok and cfg and cfg.LOD then
		SETTINGS.PlotDetailedDistance = cfg.LOD.PlotDetailedDistance
		SETTINGS.PlotSummaryDistance  = cfg.LOD.PlotSummaryDistance
		SETTINGS.DecorCullDistance    = cfg.LOD.DecorCullDistance
		SETTINGS.UpdateInterval       = cfg.LOD.UpdateInterval
		SETTINGS.MotionDistance       = cfg.LOD.MotionDistance or SETTINGS.MotionDistance
	end
	if ok and cfg and cfg.Slots then
		SETTINGS.SlotPulseDistance = cfg.Slots.PulseDistance or SETTINGS.SlotPulseDistance
	end
end

-- ═══════════════════════════════════════════════════════════════
--  1. АВТО-КАЧЕСТВО  (SavedQualityLevel — ЧИСЛО, не Enum!)
-- ═══════════════════════════════════════════════════════════════
local function detectLowEnd(): boolean
	if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then
		return true
	end
	local ok, q = pcall(function()
		return UserSettings():GetService("UserGameSettings").SavedQualityLevel
	end)
	if not ok then return false end
	local numericLevel
	if type(q) == "number" then
		numericLevel = q
	else
		-- Roblox может вернуть EnumItem; извлекаем только числовое Value/имя.
		-- Сравнение ниже выполняется только с числовым уровнем качества.
		local valueOk, value = pcall(function() return q.Value end)
		if valueOk and type(value) == "number" then
			numericLevel = value
		else
			local nameOk, name = pcall(function() return q.Name end)
			if nameOk and type(name) == "string" then
				numericLevel = tonumber(string.match(name, "%d+"))
			end
		end
	end
	return numericLevel ~= nil and numericLevel >= 1 and numericLevel <= 3
end

local LOW_END = detectLowEnd()

local function applyQuality()
	if not LOW_END then return end
	local bloom = Lighting:FindFirstChildOfClass("BloomEffect")
	if bloom then bloom.Enabled = false end
	local atmos = Lighting:FindFirstChildOfClass("Atmosphere")
	if atmos then atmos.Density = 0.15 end
	SETTINGS.PulseSpeed = 1.2
	SETTINGS.PulseRange = 0.06
	SETTINGS.SlotPulseDistance = 80
end
applyQuality()

-- ═══════════════════════════════════════════════════════════════
--  2-4. ВРАЩЕНИЕ И ПУЛЬС
-- ═══════════════════════════════════════════════════════════════
local spinParts, spinModels, pulseParts = {}, {}, {}

local function watch(tagName: string, list: { Instance }, onlyClass: string?)
	local function add(inst)
		if onlyClass and inst:IsA(onlyClass) then
			table.insert(list, inst)
		elseif not onlyClass then
			table.insert(list, inst)
		end
	end
	for _, inst in CollectionService:GetTagged(tagName) do add(inst) end
	CollectionService:GetInstanceAddedSignal(tagName):Connect(add)
end

watch("Spin", spinParts, "BasePart")
watch("SpinModel", spinModels, "Model")
watch("Pulse", pulseParts)

-- запомнить базовую прозрачность для Pulse
for _, p in pulseParts do
	if p:IsA("BasePart") and not p:GetAttribute("BaseTransparency") then
		p:SetAttribute("BaseTransparency", p.Transparency)
	end
end

-- ════════════════════════════════════════════════════════════════════════════
--  2б. АНИМАЦИЯ ИНТЕРЬЕРА (двигатель по атрибутам Motion*)
--
--  Сервер раздаёт деталям интерьера атрибуты MotionKind / MotionAmp /
--  MotionPeriod / MotionPhase / MotionVector / MotionAxis / MotionPivot,
--  а двигает их клиент. Все атрибуты — в МИРОВЫХ осях (PlotBuilder
--  переводит их через CFrame цеха при сборке): смещения(vec) делаются
--  мировым сдвигом CFrame + Vector3, повороты — вокруг мировых
--  pivot/axis. Поэтому интерьер живой, а в бюджете карты не
--  добавилось ни одной лишней детали.
--
--  Виды движения:
--    travel — едет по вектору на amp и замыкается кругом, гаснет у краёв;
--    press  — удар пресса: падение, пауза, подъём;
--    wave   — плавное колебание вдоль вектора;
--    sway   — поворот вокруг точки pivot на оси axis (манипулятор, лампа);
--    spin   — непрерывное вращение вокруг оси axis через pivot;
--    orbit  — обход точки pivot по окружности (ротор центрифуги);
--    blink  — вспышка: горит доля amp периода;
--    steam  — клуб пара: всплывает, растёт и гаснет.
-- ════════════════════════════════════════════════════════════════════════════
local motionParts = {}
watch("Motion", motionParts, "BasePart")

-- Базовая поза детали: от неё считается каждое движение, поэтому цикл
-- не уезжает и не накапливает ошибку за минуты работы.
local motionBase = {}

local function baseOf(p: BasePart)
	local b = motionBase[p]
	if not b then
		b = { cf = p.CFrame, size = p.Size }
		motionBase[p] = b
	end
	return b
end

-- v6.2.4: фазы удара — из MapConfig.Conveyor.Press (тот же конфиг, что
-- validate сверяет с данными штампа: DownFrac заканчивается ударом).
local PRESS_DOWN, PRESS_HOLD = 0.25, 0.12
do
	local ok, cfg = pcall(function()
		return require(game:GetService("ReplicatedStorage").Shared.MapConfig)
	end)
	if ok and cfg and cfg.Conveyor and cfg.Conveyor.Press then
		PRESS_DOWN = cfg.Conveyor.Press.DownFrac
		PRESS_HOLD = cfg.Conveyor.Press.HoldFrac
	end
end

-- Кривая удара пресса: быстрое падение, короткая пауза, медленный подъём.
local function pressCurve(f: number): number
	local down, hold = PRESS_DOWN, PRESS_HOLD
	local function smooth(u: number): number
		return u * u * (3 - 2 * u)
	end
	if f < down then return smooth(f / down) end
	if f < down + hold then return 1 end
	return 1 - smooth((f - down - hold) / (1 - down - hold))
end

-- v6.2.1: MotionVector хранится в МИРОВЫХ осях (так его отдаёт
-- PlotBuilder.applyMotion — там vec переводится через CFrame цеха,
-- как и MotionPivot с MotionAxis). Смещение обязано быть мировым:
-- старая запись base.cf * CFrame.new(vec * k) трактовала бы vec как
-- ЛОКАЛЬНОЕ смещение цеха — на повёрнутых участках направление
-- удваивалось, и детали (лента, пар) уезжали не в ту сторону,
-- вплоть до вылета за стену и за границы участка.
-- CFrame + Vector3 — сдвиг в мировых осях с сохранением ориентации.
local function translated(baseCF: CFrame, offset: Vector3): CFrame
	return baseCF + offset
end

local function applyMotion(p: BasePart, t: number)
	local kind = p:GetAttribute("MotionKind")
	if not kind then return end
	-- v6.2.3: потолочный декор (CeilingMount) статичен по дизайну —
	-- гарда и на регистрации, и на каждом такте: лампы и вывески не двигаются.
	if p:GetAttribute("CeilingMount") == true then return end
	local base = baseOf(p)
	local amp = p:GetAttribute("MotionAmp") or 1
	local period = p:GetAttribute("MotionPeriod") or 4
	local phase = p:GetAttribute("MotionPhase") or 0
	local vec = p:GetAttribute("MotionVector") or Vector3.new(0, 0, 1)
	local axis = p:GetAttribute("MotionAxis") or Vector3.new(0, 1, 0)
	local pivot = p:GetAttribute("MotionPivot") or base.cf.Position
	local f = (t / period + phase) % 1
	local fade = 0

	if kind == "travel" then
		-- Сдвиг = amp * (f − phase): в момент сборки деталь стоит там, где
		-- объявлена, а фаза разводит детали по траектории.
		p.CFrame = translated(base.cf, vec * (amp * (f - phase)))
		if f < 0.07 then
			fade = (0.07 - f) / 0.07
		elseif f > 0.93 then
			fade = (f - 0.93) / 0.07
		end
	elseif kind == "press" then
		p.CFrame = translated(base.cf, vec * (amp * pressCurve(f)))
	elseif kind == "wave" then
		p.CFrame = translated(base.cf, vec * (amp * math.sin(2 * math.pi * f)))
	elseif kind == "sway" then
		local ang = math.rad(amp) * math.sin(2 * math.pi * f)
		p.CFrame = CFrame.new(pivot) * CFrame.fromAxisAngle(axis, ang)
			* CFrame.new(-pivot) * base.cf
	elseif kind == "spin" then
		local ang = amp * t + phase
		p.CFrame = CFrame.new(pivot) * CFrame.fromAxisAngle(axis, ang)
			* CFrame.new(-pivot) * base.cf
	elseif kind == "orbit" then
		local ang = 2 * math.pi * f
		p.CFrame = CFrame.new(pivot) * CFrame.fromAxisAngle(axis, ang)
			* CFrame.new(-pivot) * base.cf
	elseif kind == "blink" then
		fade = f >= amp and 1 or 0
	elseif kind == "steam" then
		p.CFrame = translated(base.cf, vec * (amp * f))
		p.Size = base.size * (1 + 0.8 * f)
		fade = math.min(1, f * 6) * f
	end

	-- Канал мигания поверх основного движения: горит доля blinkDuty периода.
	local duty = p:GetAttribute("MotionBlinkDuty")
	if duty then
		local bp = p:GetAttribute("MotionBlinkPeriod") or 2
		local bph = p:GetAttribute("MotionBlinkPhase") or 0
		if ((t / bp + bph) % 1) >= duty then fade = 1 end
	end
	p.LocalTransparencyModifier = fade
end

local t = 0
RunService.Heartbeat:Connect(function(dt)
	t += dt
	-- одиночные детали
	for _, p in spinParts do
		if p.Parent and p:IsA("BasePart") then
			local spd = p:GetAttribute("SpinSpeed") or 1
			local axis = p:GetAttribute("SpinAxis") or Vector3.new(0, 1, 0)
			p.CFrame = p.CFrame * CFrame.fromAxisAngle(axis, spd * dt)
		end
	end
	-- модели целиком
	for _, m in spinModels do
		if m.Parent and m:IsA("Model") then
			local spd = m:GetAttribute("SpinSpeed") or 1
			local axis = m:GetAttribute("SpinAxis") or Vector3.new(0, 1, 0)
			m:PivotTo(m:GetPivot() * CFrame.fromAxisAngle(axis, spd * dt))
		end
	end
	-- пульс неона / пара
	for _, p in pulseParts do
		if p.Parent and p:IsA("BasePart") then
			local base = p:GetAttribute("BaseTransparency") or 0
			local amt = p:GetAttribute("PulseAmount") or 0.2
			local ph = p:GetAttribute("PulsePhase") or 0
			local k = 0.5 + 0.5 * math.sin((t * SETTINGS.PulseSpeed) + ph)
			p.Transparency = math.clamp(base + (k - 0.5) * amt, 0, 1)
		end
	end
	-- анимация интерьера: близкие детали цехов (дальние не считаем)
	local camPos = if camera then camera.CFrame.Position else nil
	for _, p in motionParts do
		if p.Parent and p:IsA("BasePart") then
			local near = camPos == nil
				or (p.Position - camPos).Magnitude <= SETTINGS.MotionDistance
			if near then
				applyMotion(p, t)
			end
		end
	end
end)

-- ═══════════════════════════════════════════════════════════════
--  5. СЕГМЕНТНЫЙ SLOTGLOW (SurfaceGui отключаются за пределом дистанции)
-- ═══════════════════════════════════════════════════════════════
local slotGlowGuis = {}
watch("SlotGlow", slotGlowGuis, "SurfaceGui")

local function pulseSlotGlows(camPos: Vector3)
	for _, gui in slotGlowGuis do
		if gui.Parent then
			local anchor = gui.Adornee
			if not anchor or not anchor:IsA("BasePart") then anchor = gui.Parent end
			if anchor and anchor:IsA("BasePart") then
				-- Скрытое место не светится: сервер снял его, когда игрок
				-- купил предыдущее (SlotState = "hidden").
				local slotModel = anchor.Parent
				local slotState = slotModel and slotModel:GetAttribute("SlotState")
				local hidden = slotState == "hidden"
				local inRange = (anchor.Position - camPos).Magnitude <= SETTINGS.SlotPulseDistance
				local show = inRange and not hidden
				if gui.Enabled ~= show then gui.Enabled = show end
				if show then
					for _, segment in gui:GetChildren() do
						if segment:IsA("Frame") and segment.Name == "SlotGlowSegment" then
							local base = segment:GetAttribute("BaseTransparency") or 0.20
						local amount = math.min(segment:GetAttribute("PulseAmount") or 0.11, SETTINGS.PulseRange)
						local phase = segment:GetAttribute("PulsePhase") or 0
						local k = 0.5 + 0.5 * math.sin(t * SETTINGS.PulseSpeed + phase)
						segment.BackgroundTransparency = math.clamp(base + (k - 0.5) * amount, 0, 1)
						end
					end
				end
			else
				gui.Enabled = false
			end
		end
	end
end

-- ═══════════════════════════════════════════════════════════════
--  5б. ПЕРЕЛИВАЮЩИЕСЯ НЕКУПЛЕННЫЕ МЕСТА (v8.19)
--  Переливаются ТОЛЬКО некупленные места (SlotState = "next"; open — плотные
--  и не переливаются, hidden — скрыты) и строго СВОИМ цветом фабрики:
--  оттенок hue остаётся цветом цеха, гуляют насыщенность и яркость, а по паду,
--  плите, кристаллу, кольцу (волной по сегментам) и номеру бежит белый блик.
--  Только визуал клиента: при переходе в "open" цвета возвращаются к accent.
-- ═══════════════════════════════════════════════════════════════
local petSlots = {}
watch("PetSlot", petSlots, "Model")
local nextSlotCache = {}
local nextSlotActive = {}

local function nextSlotParts(slot: Model)
	local c = nextSlotCache[slot]
	if c then return c end
	local pad = slot:FindFirstChild("SlotPad")
	local ring = pad and pad:FindFirstChild("SlotGlowRing")
	local numGui = pad and pad:FindFirstChild("SlotNumberGui")
	c = {
		pad = pad,
		ghost = slot:FindFirstChild("SlotGhost"),
		crystal = slot:FindFirstChild("SlotLockCrystal"),
		ring = ring,
		num = numGui and numGui:FindFirstChild("SlotNumber") or nil,
		accent = slot:GetAttribute("SlotAccent"),
	}
	nextSlotCache[slot] = c
	return c
end

local function resetNextSlotColors(c)
	local accent = c.accent
	if typeof(accent) ~= "Color3" then return end
	if c.ghost then c.ghost.Color = accent end
	if c.crystal then c.crystal.Color = accent end
	if c.num then c.num.TextColor3 = accent end
	if c.ring then
		for _, seg in ipairs(c.ring:GetChildren()) do
			if seg:IsA("Frame") and seg.Name == "SlotGlowSegment" then
				seg.BackgroundColor3 = accent
			end
		end
	end
end

local function iridesceNextSlots(t: number, camPos: Vector3)
	for _, slot in ipairs(petSlots) do
		if slot.Parent then
			local state = slot:GetAttribute("SlotState")
			if state == "next" then
				local pad = slot:FindFirstChild("SlotPad")
				if pad and (pad.Position - camPos).Magnitude <= SETTINGS.SlotPulseDistance then
					local c = nextSlotParts(slot)
					nextSlotActive[slot] = true
					local accent = c.accent
					if typeof(accent) ~= "Color3" then accent = pad.Color end
					local h, s, v = accent:ToHSV()
					local function sheen(phase: number, _spread: number): Color3
						-- v8.19: hue не меняется (свой цвет фабрики); переливаются
						-- насыщенность, яркость и бегущий белый блик.
						local w1 = math.sin(t * 2.0 + phase)
						local w2 = math.sin(t * 3.3 + phase * 1.7)
						local sat = math.clamp(s * (0.78 + 0.18 * w1), 0.35, 1)
						local val = math.clamp(v * (0.88 + 0.16 * (0.5 + 0.5 * w2)), 0, 1)
						local glint = math.clamp(w1 * 0.5 + 0.5, 0, 1) ^ 3 * 0.35
						return Color3.fromHSV(h, sat, val):Lerp(Color3.new(1, 1, 1), glint)
					end
					pad.Color = sheen(0, 0)
					if c.ghost then
						c.ghost.Color = sheen(1.25, 0)
						c.ghost.Transparency = math.clamp(0.72 + 0.08 * math.sin(t * 2.6 + 0.6), 0.60, 0.84)
					end
					if c.crystal then
						c.crystal.Color = sheen(2.4, 0)
						c.crystal.Transparency = math.clamp(0.45 + 0.10 * math.sin(t * 2.9 + 1.4), 0.32, 0.60)
					end
					if c.ring then
						local idx = 0
						for _, seg in ipairs(c.ring:GetChildren()) do
							if seg:IsA("Frame") and seg.Name == "SlotGlowSegment" then
								idx += 1
								seg.BackgroundColor3 = sheen(idx * (math.pi * 2 / 10), 0)
							end
						end
					end
					if c.num then c.num.TextColor3 = sheen(0.8, 0) end
				end
			elseif nextSlotActive[slot] then
				nextSlotActive[slot] = nil
				resetNextSlotColors(nextSlotParts(slot))
			end
		end
	end
end

-- Переливание — каждый кадр (плавно), только для ближайших следующих мест.
RunService.Heartbeat:Connect(function()
	if not camera then camera = workspace.CurrentCamera end
	if not camera then return end
	iridesceNextSlots(t, camera.CFrame.Position)
end)

-- ═══════════════════════════════════════════════════════════════
--  6. LOD УЧАСТКОВ И ПОДПИСЕЙ
-- ═══════════════════════════════════════════════════════════════
local plots = {}
watch("Plot", plots, "Model")
local decor = {}
watch("Decor", decor)

local billboards = {}
local function collectBillboards()
	for _, b in workspace:GetDescendants() do
		if b:IsA("BillboardGui") and b.MaxDistance > 0 then
			billboards[b] = b.MaxDistance
		end
	end
end

local acc = 0
RunService.Heartbeat:Connect(function(dt)
	acc += dt
	if acc < SETTINGS.UpdateInterval then return end
	acc = 0

	if not camera then camera = workspace.CurrentCamera end
	if not camera then return end
	local camPos = camera.CFrame.Position
	pulseSlotGlows(camPos)

	-- участки: full / summary / hidden
	for _, plot in plots do
		if plot:IsA("Model") and plot.Parent then
			local d = (plot:GetPivot().Position - camPos).Magnitude
			local mode = if d < SETTINGS.PlotDetailedDistance then "full"
				elseif d < SETTINGS.PlotSummaryDistance then "summary"
				else "hidden"
			if plot:GetAttribute("LOD") ~= mode then
				plot:SetAttribute("LOD", mode)
				for _, desc in plot:GetDescendants() do
					if desc:IsA("BillboardGui") then
						desc.Enabled = mode == "full"
					end
				end
			end
		end
	end

	-- билборды по дистанции
	for bb, maxD in billboards do
		if bb.Parent then
			local adornee = bb.Adornee or bb.Parent
			if adornee and adornee:IsA("BasePart") then
				local d = (adornee.Position - camPos).Magnitude
				bb.Enabled = d < math.min(maxD, SETTINGS.BillboardFarDistance * 6)
			end
		end
	end

	-- декор: скрыть далёкое (страховка без streaming)
	for _, d in decor do
		local root = if d:IsA("Model") then d.PrimaryPart or d:FindFirstChildWhichIsA("BasePart") else d
		if root and root:IsA("BasePart") then
			local dist = (root.Position - camPos).Magnitude
			local show = dist < SETTINGS.DecorCullDistance
			if d:IsA("Model") then
				if d:GetAttribute("Culled") ~= (not show) then
					d:SetAttribute("Culled", not show)
					for _, desc in d:GetDescendants() do
						if desc:IsA("BasePart") then desc.LocalTransparencyModifier = show and 0 or 0.98 end
					end
				end
			end
		end
	end
end)

-- ═══════════════════════════════════════════════════════════════
--  7. ПИТОМЦЫ v6.2: ростер сервера → модели над падами слотов
--
--  Сервер (PetService) шлёт JSON-ростер в StringValue «Roster_<userId>»
--  (ReplicatedStorage/PetFactoryRemotes) и не строит НИ ОДНОЙ детали —
--  модели (5 частей + BillboardGui) создаёт этот блок на клиенте.
--  Обновление ростера опрашивается по тику (Value/существование),
--  потому что PropertySignal'ы эмулятора не стреляют; в Roblox тот же
--  код работает через обычное чтение свойства.
-- ═══════════════════════════════════════════════════════════════
local PetHttpService = game:GetService("HttpService")
local PetReplicatedStorage = game:GetService("ReplicatedStorage")

local PETCFG, PETMAP
do
	local ok, cfg = pcall(function()
		return require(game:GetService("ReplicatedStorage").Shared.MapConfig)
	end)
	if ok and cfg and cfg.Pets then
		PETCFG = cfg.Pets
		PETMAP = cfg
	end
end

local petModels = {}   -- [Model] = базовый CFrame (опора для bob)
local builtByKey = {}  -- ["userId|factory|slot"] = Model
local rosterSync = {}  -- [StringValue] = { uid = number, seen = string }

local PET_FACTORIES = { "Money", "Research", "Upgrade" }

local function petKey(userId: number, factory: string, slot: number): string
	return string.format("%d|%s|%d", userId, factory, slot)
end

local function findSpecies(factory: string, spId: any)
	for _, sp in ipairs(PETCFG.Species[factory] or {}) do
		if sp.id == spId then return sp end
	end
	return nil
end

-- Якорь — пад слота: участок (OwnerUserId) → цех (LabKey) →
-- PetSlot_XX → SlotPad. Дополнительных атрибутов не нужно.
local function anchorFor(userId: number, factory: string, slot: number)
	for _, plot in plots do
		if plot:IsA("Model") and plot:GetAttribute("OwnerUserId") == userId then
			for _, child in plot:GetChildren() do
				if child:IsA("Model") and child:GetAttribute("LabKey") == factory then
					local slots = child:FindFirstChild("Slots")
					local slotModel = slots and slots:FindFirstChild(string.format("PetSlot_%02d", slot))
					local pad = slotModel and slotModel:FindFirstChild("SlotPad")
					if pad then return pad, plot end
				end
			end
		end
	end
	return nil, nil
end

local function buildPetModel(ownerUserId: number, factory: string, slot: number,
	pet: any, pad: BasePart, plot: Model)
	local spDef = findSpecies(factory, pet.sp)
	if not spDef then return nil end
	local rar = PETCFG.Rarities[pet.r] or PETCFG.Rarities.Common
	local lvl = math.clamp(math.floor(tonumber(pet.lvl) or 1), 1, PETCFG.MaxLevel)

	-- Сначала базовая поза над падом: глаза и уши строятся ОТ body.CFrame,
	-- иначе они остались бы стоять на нуле, пока тело переезжает.
	local baseCF = pad.CFrame * CFrame.new(0, pad.Size.Y * 0.5 + 1.4, 0)

	local model = Instance.new("Model")
	model.Name = string.format("Pet_%s_%02d", factory, slot)

	local body = Instance.new("Part")
	body.Name = "Body"
	body.Shape = if spDef.shape == "Bot" then Enum.PartType.Block else Enum.PartType.Ball
	body.Size = Vector3.new(2.2, 2.2, 2.2)
	body.Color = spDef.body
	body.Material = Enum.Material.SmoothPlastic
	body.Anchored = true
	body.CanCollide = false
	body.CanQuery = false
	body.CanTouch = false
	body.CFrame = baseCF
	body.Parent = model

	for _, sx in ipairs({ -0.55, 0.55 }) do
		local eye = Instance.new("Part")
		eye.Name = if sx < 0 then "EyeL" else "EyeR"
		eye.Shape = Enum.PartType.Ball
		eye.Size = Vector3.new(0.34, 0.34, 0.34)
		eye.Color = Color3.new(0, 0, 0)
		eye.Anchored = true
		eye.CanCollide = false
		eye.CanQuery = false
		eye.CanTouch = false
		eye.CFrame = body.CFrame * CFrame.new(sx, 0.25, -1.0)
		eye.Parent = model

		if spDef.shape ~= "Blob" then
			local ear = Instance.new("Part")
			ear.Name = if sx < 0 then "EarL" else "EarR"
			ear.Shape = Enum.PartType.Block
			ear.Size = Vector3.new(0.4, 0.7, 0.25)
			ear.Color = spDef.body
			ear.Anchored = true
			ear.CanCollide = false
			ear.CanQuery = false
			ear.CanTouch = false
			ear.CFrame = body.CFrame * CFrame.new(sx * 0.9, 1.25, 0)
				* CFrame.Angles(0, 0, math.rad(if sx > 0 then -15 else 15))
			ear.Parent = model
		end
	end

	-- Имя, уровень и цвет редкости — BillboardGui, без лишних BasePart.
	local bb = Instance.new("BillboardGui")
	bb.Name = "PetNameGui"
	bb.Size = UDim2.fromOffset(120, 44)
	bb.StudsOffset = Vector3.new(0, 2.2, 0)
	bb.AlwaysOnTop = false
	bb.MaxDistance = SETTINGS.BillboardFarDistance
	local tl = Instance.new("TextLabel")
	tl.Size = UDim2.fromScale(1, 1)
	tl.BackgroundTransparency = 1
	tl.TextScaled = true
	tl.Font = Enum.Font.Gotham
	tl.TextColor3 = rar.color
	tl.TextStrokeTransparency = 0.4
	tl.Text = string.format("%s · Ур.%d\n%s", tostring(pet.name), lvl, spDef.ru)
	tl.Parent = bb
	bb.Parent = body

	model.PrimaryPart = body
	model:SetAttribute("IsPet", true)
	model:SetAttribute("Phase", math.random() * math.pi * 2)
	model.Parent = plot -- под LOD участка: сводка/выгрузка гасит BillboardGui
	petModels[model] = baseCF

	-- Переименование — только СВОИМ питомцем и только пресет (сервер
	-- проверяет владельца и rate-limit; свободного текста нет).
	if ownerUserId == player.UserId then
		local cd = Instance.new("ClickDetector")
		cd.MaxActivationDistance = 10
		cd.Parent = body
		cd.MouseClick:Connect(function()
			local remotes = PetReplicatedStorage:FindFirstChild("PetFactoryRemotes")
			local ev = remotes and remotes:FindFirstChild("PetEvent")
			if ev then ev:FireServer("rerollName", factory, slot) end
		end)
	end

	-- Pop-in: маленький шарик вырастает до полного размера.
	model:ScaleTo(0.05)
	task.spawn(function()
		for i = 1, 10 do
			model:ScaleTo(0.1 + 0.09 * i)
			task.wait(0.03)
		end
		model:ScaleTo(1)
	end)
	return model
end

local function removeRosterModels(userId: number)
	local prefix = tostring(userId) .. "|"
	for key, model in builtByKey do
		if key:sub(1, #prefix) == prefix then
			petModels[model] = nil
			model:Destroy()
			builtByKey[key] = nil
		end
	end
end

local function applyRoster(userId: number, json: any)
	if type(json) ~= "string" or json == "" then return end
	local ok, pets = pcall(function() return PetHttpService:JSONDecode(json) end)
	if not ok or type(pets) ~= "table" then return end
	for _, factory in ipairs(PET_FACTORIES) do
		local bySlot = pets[factory]
		for slot = 1, PETMAP.Slots.Count do
			local pet = nil
			if type(bySlot) == "table" then
				-- JSON: слоты — массив (числовые ключи) или объект (строковые).
				local candidate = bySlot[slot] or bySlot[tostring(slot)]
				if type(candidate) == "table" then pet = candidate end
			end
			local key = petKey(userId, factory, slot)
			local existing = builtByKey[key]
			if pet and not existing then
				local pad, plot = anchorFor(userId, factory, slot)
				if pad and plot then
					local model = buildPetModel(userId, factory, slot, pet, pad, plot)
					if model then builtByKey[key] = model end
				end
			elseif not pet and existing then
				petModels[existing] = nil
				existing:Destroy()
				builtByKey[key] = nil
			end
		end
	end
end

-- Опрос ростеров: ушедший владелец → StringValue удалён → модели убраны;
-- обновлённый JSON → точечный дифф (только изменившиеся слоты).
local function syncRosters()
	local remotes = PetReplicatedStorage:FindFirstChild("PetFactoryRemotes")
	if not remotes then return end
	-- Сначала уборка: ростер пересоздался тем же uid после перезахода —
	-- старый StringValue уничтожен, модели старого ростера сняты до сборки.
	for sv, watch in rosterSync do
		if not sv.Parent then
			rosterSync[sv] = nil
			removeRosterModels(watch.uid)
		end
	end
	for _, child in remotes:GetChildren() do
		if child:IsA("StringValue") and child.Name:sub(1, 7) == "Roster_" then
			local uid = tonumber(child.Name:sub(8))
			local watch = rosterSync[child]
			if uid and (not watch or watch.seen ~= child.Value) then
				rosterSync[child] = { uid = uid, seen = child.Value }
				applyRoster(uid, child.Value)
			end
		end
	end
end

-- Движение питомцев: покачивание, лёгкий поворот и моргание —
-- девятый вид движения, идёт отдельным каналом от интерьера.
local petAcc = 0
RunService.Heartbeat:Connect(function(dt)
	if not PETCFG then return end
	petAcc += dt
	if petAcc >= 0.15 then
		petAcc = 0
		syncRosters()
	end
	local now = os.clock()
	for model, baseCF in pairs(petModels) do
		if model.Parent then
			local phase = model:GetAttribute("Phase") or 0
			local tt = now * 1.6 + phase
			model:PivotTo(baseCF
				* CFrame.new(0, math.sin(tt) * 0.15, 0)
				* CFrame.Angles(0, math.sin(tt * 0.5) * 0.1, 0))
			local blink = (tt % 3.7) < 0.12
			for _, ch in model:GetChildren() do
				if ch.Name == "EyeL" or ch.Name == "EyeR" then
					ch.Transparency = blink and 1 or 0
				end
			end
		else
			petModels[model] = nil
		end
	end
end)

-- Первичная сборка сразу при загрузке (не ждём первый тик).
if PETCFG then syncRosters() end

-- ═══════════════════════════════════════════════════════════════
--  8. СТАРТ
-- ═══════════════════════════════════════════════════════════════
task.defer(collectBillboards)
workspace.DescendantAdded:Connect(function(inst)
	if inst:IsA("BillboardGui") then
		task.defer(function()
			if inst.Parent and inst.MaxDistance > 0 then billboards[inst] = inst.MaxDistance end
		end)
	end
	if inst:IsA("BasePart") and CollectionService:HasTag(inst, "Pulse") then
		inst:SetAttribute("BaseTransparency", inst.Transparency)
	end
end)

-- ═══════════════════════════════════════════════════════════════
--  9. СТРАХОВКА НАСЛЕДИЯ v6.2.5
--  Старые статичные слитки BullionIngot_* (наследие v5.0) больше не
--  строятся сервером, но клиент может получить их из старой копии
--  карты до зачистки. Удаляем по паттерну из MapConfig.LegacyCleanup.
-- ═══════════════════════════════════════════════════════════════
do
	local L = nil
	local ok, cfg = pcall(function()
		return require(game:GetService("ReplicatedStorage").Shared.MapConfig)
	end)
	if ok and cfg and cfg.LegacyCleanup and cfg.LegacyCleanup.Enabled then
		L = cfg.LegacyCleanup.IngotNamePattern
	end
	if L then
		local function killLegacyIngot(inst: Instance)
			if type(inst.Name) == "string" and string.find(inst.Name, L) then
				inst:Destroy()
			end
		end
		local mapFolder = workspace:WaitForChild("Map")
		if mapFolder then
			for _, d in ipairs(mapFolder:GetDescendants()) do killLegacyIngot(d) end
		end
	end
end

print(string.format("[MapClientFX] v6.2 запущен · low-end: %s · участков в LOD: %d · SlotGlow SurfaceGui: %d · питомцы: %s",
	tostring(LOW_END), #plots, #slotGlowGuis, PETCFG and "клиентский рендер" or "нет конфига"))
