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
--  7. ПИТОМЦЫ v8.25 «8 покровителей по концепции»: ростер сервера →
--     модели над падами слотов.
--
--  Сервер (PetService) шлёт JSON-ростер в StringValue «Roster_<userId>»
--  (ReplicatedStorage/PetFactoryRemotes): { Money, Research, Upgrade, dna, bonus }.
--  Модели (тело, глаза, детали вида-покровителя, аура/корона/крылья ступени
--  эволюции + BillboardGui) строит этот блок на клиенте — серверных деталей
--  он не тратит. Вид (Cat, Dog, Parrot, Fish, Panda, Fox, Rabbit, Frog),
--  цвет тела и цепочка названий эволюции — из MapConfig.Pets.Patrons;
--  ступень (Common..Mythical) задаёт размер, ауру, корону и крылья.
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
local builtSig = {}    -- ["userId|factory|slot"] = подпись (имя|вид|редкость|ур|бонус)
local rosterSync = {}  -- [StringValue] = { uid = number, seen = string }

local PET_FACTORIES = { "Money", "Research", "Upgrade" }

local function petKey(userId: number, factory: string, slot: number): string
	return string.format("%d|%s|%d", userId, factory, slot)
end

local function findPatron(spId: any)
	for _, sp in ipairs(PETCFG.Patrons or {}) do
		if sp.id == spId then return sp end
	end
	return nil
end

local function findSpecies(factory: string, spId: any)
	return findPatron(spId)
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

-- Высота короны над телом: у длинноухих/хохлатых — выше ушей.
local CROWN_Y = { Cat = 1.42, Dog = 1.42, Parrot = 1.9, Fish = 1.52, Panda = 1.42, Fox = 1.98, Rabbit = 2.5, Frog = 1.52 }

-- Детали внешности вида-покровителя (v8.25): строятся относительно body.CFrame.
local function addPatronFeatures(model: Instance, body: BasePart, patron: any)
	local shape = patron.shape
	local C = patron.body
	local function mk(name: string, partShape: Enum.PartType, size: Vector3, color: Color3, material: Enum.Material?, rel: CFrame, transparency: number?)
		local p = Instance.new("Part")
		p.Name = name
		p.Shape = partShape
		p.Size = size
		p.Color = color
		p.Material = material or Enum.Material.SmoothPlastic
		p.Transparency = transparency or 0
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.CFrame = body.CFrame * rel
		p.Parent = model
		return p
	end
	local BALL, BLOCK = Enum.PartType.Ball, Enum.PartType.Block
	local rotZ = function(deg: number) return CFrame.Angles(0, 0, math.rad(deg)) end
	local light = function(k: number) return C:lerp(Color3.new(1, 1, 1), k) end
	local dark = function(k: number) return C:lerp(Color3.new(0, 0, 0), k) end
	if shape == "Cat" then
		for _, sx in ipairs({ -1, 1 }) do
			mk("Ear", BLOCK, Vector3.new(0.56, 0.72, 0.32), C, nil, CFrame.new(sx * 0.74, 1.12, 0.0) * rotZ(-sx * 18))
			mk("EarIn", BLOCK, Vector3.new(0.3, 0.42, 0.2), Color3.fromHex("#FFB3C6"), nil, CFrame.new(sx * 0.74, 1.14, -0.13) * rotZ(-sx * 18))
		end
		mk("Muzzle", BALL, Vector3.new(0.74, 0.5, 0.4), Color3.fromHex("#FFF1E6"), nil, CFrame.new(0, -0.28, -0.95))
		mk("Nose", BALL, Vector3.new(0.22, 0.18, 0.2), Color3.fromHex("#FF8FA3"), nil, CFrame.new(0, -0.17, -1.16))
	elseif shape == "Dog" then
		for _, sx in ipairs({ -1, 1 }) do
			mk("Ear", BLOCK, Vector3.new(0.42, 0.95, 0.34), Color3.fromHex("#B86A38"), nil, CFrame.new(sx * 0.98, 0.68, 0.05) * rotZ(-sx * 22))
		end
		mk("Muzzle", BALL, Vector3.new(0.86, 0.56, 0.5), Color3.fromHex("#FFE3C2"), nil, CFrame.new(0, -0.32, -0.92))
		mk("Nose", BALL, Vector3.new(0.3, 0.26, 0.26), Color3.fromHex("#2B1A10"), nil, CFrame.new(0, -0.2, -1.14))
	elseif shape == "Parrot" then
		mk("Beak", BLOCK, Vector3.new(0.42, 0.5, 0.5), Color3.fromHex("#FF9F1C"), nil, CFrame.new(0, 0.02, -1.2) * rotZ(45))
		mk("Crest", BLOCK, Vector3.new(0.26, 0.62, 0.22), Color3.fromHex("#59E0D0"), Enum.Material.Neon, CFrame.new(0, 1.42, 0.05) * rotZ(-18))
		mk("Crest", BLOCK, Vector3.new(0.24, 0.55, 0.22), Color3.fromHex("#FF8A3D"), nil, CFrame.new(0.24, 1.34, 0.05) * rotZ(8))
		mk("Crest", BLOCK, Vector3.new(0.24, 0.55, 0.22), Color3.fromHex("#B15CFF"), nil, CFrame.new(-0.24, 1.34, 0.05) * rotZ(-38))
		for _, sx in ipairs({ -1, 1 }) do
			mk("Wing", BLOCK, Vector3.new(0.34, 0.95, 0.72), dark(0.18), nil, CFrame.new(sx * 1.12, 0.0, 0.12) * rotZ(sx * 16))
		end
	elseif shape == "Fish" then
		mk("TailU", BLOCK, Vector3.new(0.62, 0.34, 0.24), light(0.2), nil, CFrame.new(0, 0.34, 1.22) * rotZ(34))
		mk("TailD", BLOCK, Vector3.new(0.62, 0.34, 0.24), light(0.2), nil, CFrame.new(0, -0.34, 1.22) * rotZ(-34))
		mk("Fin", BLOCK, Vector3.new(0.34, 0.62, 0.24), light(0.2), nil, CFrame.new(0, 1.12, 0.15) * rotZ(16))
	elseif shape == "Panda" then
		for _, sx in ipairs({ -1, 1 }) do
			mk("Ear", BALL, Vector3.new(0.62, 0.62, 0.62), Color3.fromHex("#22262E"), nil, CFrame.new(sx * 0.86, 1.02, 0.05))
			mk("EyePatch", BLOCK, Vector3.new(0.5, 0.64, 0.2), Color3.fromHex("#22262E"), nil, CFrame.new(sx * 0.52, 0.25, -0.88) * rotZ(sx * 16))
		end
		mk("Nose", BALL, Vector3.new(0.3, 0.24, 0.24), Color3.fromHex("#22262E"), nil, CFrame.new(0, -0.32, -1.02))
	elseif shape == "Fox" then
		for _, sx in ipairs({ -1, 1 }) do
			mk("Ear", BLOCK, Vector3.new(0.6, 0.82, 0.32), C, nil, CFrame.new(sx * 0.76, 1.18, 0.0) * rotZ(-sx * 16))
			mk("EarIn", BLOCK, Vector3.new(0.32, 0.48, 0.2), Color3.fromHex("#FFF0D6"), nil, CFrame.new(sx * 0.76, 1.2, -0.13) * rotZ(-sx * 16))
		end
		mk("Muzzle", BALL, Vector3.new(0.8, 0.52, 0.46), Color3.fromHex("#FFF0D6"), nil, CFrame.new(0, -0.28, -0.95))
		mk("Nose", BALL, Vector3.new(0.28, 0.24, 0.22), Color3.fromHex("#2B1710"), nil, CFrame.new(0, -0.18, -1.16))
		mk("Tail", BALL, Vector3.new(1.0, 0.9, 0.95), C, nil, CFrame.new(0, 0.05, 1.18))
		mk("TailTip", BALL, Vector3.new(0.5, 0.5, 0.5), Color3.fromHex("#FFF0D6"), nil, CFrame.new(0, 0.22, 1.58))
	elseif shape == "Rabbit" then
		for _, sx in ipairs({ -1, 1 }) do
			mk("Ear", BLOCK, Vector3.new(0.42, 1.45, 0.3), C, nil, CFrame.new(sx * 0.48, 1.72, 0.0) * rotZ(-sx * 8))
			mk("EarIn", BLOCK, Vector3.new(0.22, 1.05, 0.2), Color3.fromHex("#FFE3F0"), nil, CFrame.new(sx * 0.48, 1.7, -0.12) * rotZ(-sx * 8))
		end
		mk("Nose", BALL, Vector3.new(0.26, 0.22, 0.2), Color3.fromHex("#FF7DAE"), nil, CFrame.new(0, -0.2, -1.12))
		mk("Tail", BALL, Vector3.new(0.6, 0.6, 0.6), Color3.new(0.96, 0.96, 0.96), nil, CFrame.new(0, -0.2, 1.16))
	elseif shape == "Frog" then
		for _, sx in ipairs({ -1, 1 }) do
			mk("EyeBump", BALL, Vector3.new(0.74, 0.74, 0.74), C, nil, CFrame.new(sx * 0.64, 1.02, -0.28))
			mk("Pupil", BALL, Vector3.new(0.28, 0.28, 0.28), Color3.fromHex("#102016"), nil, CFrame.new(sx * 0.64, 1.14, -0.66))
			mk("Foot", BALL, Vector3.new(0.52, 0.3, 0.62), C, nil, CFrame.new(sx * 0.86, -0.98, -0.45))
		end
		mk("Mouth", BLOCK, Vector3.new(1.0, 0.12, 0.22), dark(0.45), nil, CFrame.new(0, -0.36, -1.0))
	end
	-- Ступени эволюции (аура/корона/крылья) добавляются в buildPetModel.
end

local function buildPetModel(ownerUserId: number, factory: string, slot: number,
	pet: any, pad: BasePart, plot: Model, bonusPct: number?)
	local spDef = findSpecies(factory, pet.sp)
	if not spDef then return nil end
	local rar = PETCFG.Rarities[pet.r] or PETCFG.Rarities.Common
	local lvl = math.clamp(math.floor(tonumber(pet.lvl) or 1), 1, PETCFG.MaxLevel)
	local order = PETCFG.RarityOrder or { "Common" }
	local stage = math.clamp(math.floor(tonumber(rar.stage) or 0), 0, math.max(#order - 1, 0))
	local title = (spDef.evolve and spDef.evolve[stage + 1]) or spDef.ru or "Питомец"
	local bonus = math.clamp(tonumber(bonusPct) or 0, 0, PETCFG.ResearchBonusMaxPct or 0)
	local pct = ((spDef.basePct or 0) + (PETCFG.RarityBonusPct or 10) * stage + bonus)
		* (1 + (PETCFG.LevelGain or 0.1) * (lvl - 1))

	-- Сначала базовая поза над падом: все детали строятся ОТ body.CFrame,
	-- иначе они остались бы стоять на нуле, пока тело переезжает.
	local baseCF = pad.CFrame * CFrame.new(0, pad.Size.Y * 0.5 + 1.4, 0)

	local model = Instance.new("Model")
	model.Name = string.format("Pet_%s_%02d", factory, slot)
	model:SetAttribute("Patron", spDef.id)
	model:SetAttribute("Stage", stage)

	local body = Instance.new("Part")
	body.Name = "Body"
	body.Shape = Enum.PartType.Ball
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
	end

	-- Внешность вида-покровителя (уши/клюв/хвост/плавники/лапы и т.п.).
	addPatronFeatures(model, body, spDef)

	-- Ступени эволюции: Epic+ — аура, Legendary+ — корона, Mythical — крылья.
	local function stagePart(name: string, partShape: Enum.PartType, size: Vector3, color: Color3,
		material: Enum.Material, transparency: number, rel: CFrame)
		local p = Instance.new("Part")
		p.Name = name
		p.Shape = partShape
		p.Size = size
		p.Color = color
		p.Material = material
		p.Transparency = transparency
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.CastShadow = false
		p.CFrame = body.CFrame * rel
		p.Parent = model
		return p
	end
	if stage >= 2 then
		local auraD = 2.95 + 0.12 * stage
		stagePart("Aura", Enum.PartType.Ball, Vector3.new(auraD, auraD, auraD),
			rar.color, Enum.Material.Neon, 0.86, CFrame.new(0, 0, 0))
	end
	if stage >= 3 then
		local cy = (CROWN_Y[spDef.shape] or 1.42)
		local gold = Color3.fromHex("#FFD24A")
		stagePart("Crown", Enum.PartType.Cylinder, Vector3.new(0.3, 0.95, 0.95), gold, Enum.Material.Metal, 0,
			CFrame.new(0, cy, 0) * CFrame.Angles(0, 0, math.rad(90)))
		stagePart("CrownSpike", Enum.PartType.Ball, Vector3.new(0.24, 0.24, 0.24), gold, Enum.Material.Neon, 0,
			CFrame.new(0, cy + 0.28, 0))
		stagePart("CrownGem", Enum.PartType.Ball, Vector3.new(0.22, 0.22, 0.22), rar.color, Enum.Material.Neon, 0,
			CFrame.new(0, cy + 0.02, -0.42))
	end
	if stage >= 4 then
		for _, sx in ipairs({ -1, 1 }) do
			stagePart("Wing", Enum.PartType.Block, Vector3.new(1.15, 0.55, 0.26), rar.color, Enum.Material.Neon, 0.2,
				CFrame.new(sx * 1.28, 0.52, 0.5) * CFrame.Angles(0, 0, math.rad(sx * 28)))
		end
	end

	-- Имя, уровень, название ступени эволюции и производительность % — BillboardGui.
	local bb = Instance.new("BillboardGui")
	bb.Name = "PetNameGui"
	bb.Size = UDim2.fromOffset(170, 56)
	bb.StudsOffset = Vector3.new(0, 2.3 + 0.3 * stage, 0)
	bb.AlwaysOnTop = false
	bb.MaxDistance = SETTINGS.BillboardFarDistance
	local tl = Instance.new("TextLabel")
	tl.Size = UDim2.fromScale(1, 1)
	tl.BackgroundTransparency = 1
	tl.TextScaled = true
	tl.Font = Enum.Font.Gotham
	tl.TextColor3 = rar.color
	tl.TextStrokeTransparency = 0.4
	tl.Text = string.format("%s · Ур.%d\n%s · %d%%", tostring(pet.name), lvl, title, math.floor(pct + 0.5))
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

	-- Pop-in: маленький шарик вырастает до полного размера (ступень эволюции
	-- задаёт итоговый масштаб: 0.94 … 1.34).
	local finalScale = 0.94 + 0.10 * stage
	model:ScaleTo(0.05)
	task.spawn(function()
		for i = 1, 10 do
			model:ScaleTo(finalScale * (0.1 + 0.09 * i))
			task.wait(0.03)
		end
		model:ScaleTo(finalScale)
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
			builtSig[key] = nil
		end
	end
end

local function applyRoster(userId: number, json: any)
	if type(json) ~= "string" or json == "" then return end
	local ok, pets = pcall(function() return PetHttpService:JSONDecode(json) end)
	if not ok or type(pets) ~= "table" then return end
	local bonus = tonumber(pets.bonus) or 0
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
			local sig = pet and string.format("%s|%s|%s|%s|%s",
				tostring(pet.name), tostring(pet.sp), tostring(pet.r), tostring(pet.lvl), tostring(bonus)) or ""
			if pet and (not existing or builtSig[key] ~= sig) then
				if existing then
					petModels[existing] = nil
					existing:Destroy()
					builtByKey[key] = nil
				end
				local pad, plot = anchorFor(userId, factory, slot)
				if pad and plot then
					local model = buildPetModel(userId, factory, slot, pet, pad, plot, bonus)
					if model then
						builtByKey[key] = model
						builtSig[key] = sig
					end
				end
			elseif not pet and existing then
				petModels[existing] = nil
				existing:Destroy()
				builtByKey[key] = nil
				builtSig[key] = nil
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
--  7b. КИОСК v8.28: меню яиц у прилавка, инвентарь, предмет в руках,
--      открытие яйца по ЛКМ (тряска + трескание скорлупы), установка
--      питомца по E на свободное место, витрина скупки.
--  Сервер (KioskService) шлёт KioskEvent: "toast" | "openSell" | "hatched".
--  Клиент шлёт: buyEgg(index), takeEgg(index), takePet(id), putBack,
--  openEgg (яйцо в руках), sell(factory, slot) — всё проверяет сервер.
--  Ростер (Roster_<userId> JSON): { Money, Research, Upgrade, dna, bonus,
--  eggs, bag, held }. Питомцы сами не ставятся: яйцо → инвентарь → «Взять» →
--  ЛКМ (вылупление) → питомец в инвентаре → «Взять» → E у свободного места.
-- ═══════════════════════════════════════════════════════════════
local kioskUiBuilt = false
local function kioskBuildUI()
	if kioskUiBuilt or not PETCFG then return end
	kioskUiBuilt = true
	local player = game:GetService("Players").LocalPlayer
	local pg = player:WaitForChild("PlayerGui")
	local remotes = PetReplicatedStorage:WaitForChild("PetFactoryRemotes", 30)
	local kioskEvent = remotes and remotes:WaitForChild("KioskEvent", 30)
	if not kioskEvent then
		kioskUiBuilt = false
		return
	end
	local UserInputService = game:GetService("UserInputService")
	local RunService = game:GetService("RunService")

	local DARK = Color3.fromHex("#141826")
	local PANEL = Color3.fromHex("#1B2236")
	local ROW = Color3.fromHex("#232C48")
	local GOLD = Color3.fromHex("#FFD36E")
	local CREAM = Color3.fromHex("#FFF3D6")
	local MUTED = Color3.fromHex("#AAB6D3")
	local PINK = Color3.fromHex("#FF8FB8")
	local GREEN = Color3.fromHex("#6FE0A8")
	local GREY = Color3.fromHex("#55607A")
	local ORANGE = Color3.fromHex("#FF9F6E")
	local SHELL_LIGHT = Color3.fromHex("#FFF8EC")
	local CRACK_DARK = Color3.fromHex("#2A1E14")
	local EGGS = (PETMAP.Thresholds and PETMAP.Thresholds.Eggs) or {}
	local RAR = PETCFG.Rarities or {}
	local ORDER = PETCFG.RarityOrder or { "Common" }
	local COINS_PER_PCT = (PETMAP.Vault and PETMAP.Vault.CoinsPerPctPerSec) or 0

	local function fmt(n: number): string
		local out = tostring(math.floor(tonumber(n) or 0))
		while true do
			local new = out:gsub("^(%d+)(%d%d%d)", "%1 %2")
			if new == out then break end
			out = new
		end
		return out
	end

	local function getCoins(): number
		local ls = player:FindFirstChild("leaderstats")
		local cv = ls and ls:FindFirstChild("Coins")
		return (cv and tonumber(cv.Value)) or 0
	end

	local function getRoster(): (any, string)
		local sv = remotes:FindFirstChild("Roster_" .. player.UserId)
		local json = (sv and sv.Value) or ""
		local ok, tbl = pcall(function() return PetHttpService:JSONDecode(json) end)
		if ok and type(tbl) == "table" then return tbl, json end
		return {}, json
	end

	-- Производительность питомца, %: (база + 10×ступень + бонус) × (1 + 0.10×(ур−1)).
	local function petPct(pet: any, bonus: number): number
		local patron = findPatron(pet.sp)
		local rar = RAR[pet.r] or RAR.Common
		local stage = math.clamp(math.floor(tonumber(rar and rar.stage) or 0), 0, math.max(#ORDER - 1, 0))
		local lvl = math.clamp(math.floor(tonumber(pet.lvl) or 1), 1, PETCFG.MaxLevel)
		local basePct = ((patron and patron.basePct) or 0) + (PETCFG.RarityBonusPct or 10) * stage + (bonus or 0)
		return basePct * (1 + (PETCFG.LevelGain or 0.1) * (lvl - 1))
	end

	local function petTitle(pet: any): string
		local patron = findPatron(pet.sp)
		local rar = RAR[pet.r] or RAR.Common
		local stage = math.clamp(math.floor(tonumber(rar and rar.stage) or 0), 0, math.max(#ORDER - 1, 0))
		return (patron and patron.evolve and patron.evolve[stage + 1]) or (patron and patron.ru) or "Питомец"
	end

	local function findEggByRarity(rarity: any): any?
		for _, e in ipairs(EGGS) do
			if e.rarity == rarity then return e end
		end
		return nil
	end

	-- Доход банка от питомцев игрока: (монет/с, сумма % питомцев Money-цеха).
	local function rosterIncome(rosterTbl: any): (number, number)
		local bonus = tonumber(rosterTbl and rosterTbl.bonus) or 0
		local pctSum = 0
		local bySlot = type(rosterTbl) == "table" and rosterTbl.Money or nil
		if type(bySlot) == "table" then
			for _, pet in pairs(bySlot) do
				if type(pet) == "table" then pctSum += petPct(pet, bonus) end
			end
		end
		return pctSum * COINS_PER_PCT, pctSum
	end

	local function addCorner(parent: Instance, radius: any)
		local c = Instance.new("UICorner")
		if type(radius) == "table" then
			c.TopLeftRadius = UDim.new(0, radius[1] or 0)
			c.TopRightRadius = UDim.new(0, radius[2] or 0)
			c.BottomLeftRadius = UDim.new(0, radius[3] or 0)
			c.BottomRightRadius = UDim.new(0, radius[4] or 0)
		else
			c.CornerRadius = UDim.new(0, radius)
		end
		c.Parent = parent
		return c
	end

	local function addStroke(parent: Instance, color: Color3, thickness: number, transparency: number)
		local s = Instance.new("UIStroke")
		s.Color = color
		s.Thickness = thickness
		s.Transparency = transparency
		s.Parent = parent
		return s
	end

	local function newLabel(parent: Instance, name: string, pos: UDim2, size: UDim2, font: Enum.Font,
		color: Color3, align: Enum.TextXAlignment?)
		local t = Instance.new("TextLabel")
		t.Name = name
		t.BackgroundTransparency = 1
		t.Position = pos
		t.Size = size
		t.Font = font
		t.TextScaled = true
		t.TextWrapped = true
		t.TextXAlignment = align or Enum.TextXAlignment.Left
		t.TextColor3 = color
		t.Text = ""
		t.Parent = parent
		return t
	end

	local function newButton(parent: Instance, name: string, pos: UDim2, size: UDim2, anchor: Vector2,
		bg: Color3, textColor: Color3, text: string)
		local b = Instance.new("TextButton")
		b.Name = name
		b.AnchorPoint = anchor
		b.Position = pos
		b.Size = size
		b.BackgroundColor3 = bg
		b.BorderSizePixel = 0
		b.Font = Enum.Font.GothamBold
		b.TextScaled = true
		b.TextColor3 = textColor
		b.Text = text
		b.AutoButtonColor = true
		b.Parent = parent
		addCorner(b, 10)
		return b
	end

	local function newStripe(parent: Instance, color: Color3)
		local stripe = Instance.new("Frame")
		stripe.Name = "Stripe"
		stripe.Position = UDim2.new(0, 5, 0, 6)
		stripe.Size = UDim2.new(0, 6, 1, -12)
		stripe.BackgroundColor3 = color
		stripe.BorderSizePixel = 0
		stripe.Parent = parent
		addCorner(stripe, 3)
		return stripe
	end

	-- ── уведомления (toast) сверху экрана
	local toastGui = Instance.new("ScreenGui")
	toastGui.Name = "KioskToastGui"
	toastGui.ResetOnSpawn = false
	toastGui.IgnoreGuiInset = true
	toastGui.DisplayOrder = 60
	toastGui.Parent = pg

	local toast = Instance.new("TextLabel")
	toast.Name = "Toast"
	toast.AnchorPoint = Vector2.new(0.5, 0)
	toast.Position = UDim2.new(0.5, 0, 0, 92)
	toast.Size = UDim2.new(0, 760, 0, 68)
	toast.BackgroundColor3 = DARK
	toast.BackgroundTransparency = 0.08
	toast.BorderSizePixel = 0
	toast.Font = Enum.Font.GothamBold
	toast.TextScaled = true
	toast.TextWrapped = true
	toast.TextColor3 = CREAM
	toast.Text = ""
	toast.Visible = false
	toast.Parent = toastGui
	addCorner(toast, 14)
	addStroke(toast, GOLD, 2, 0.25)

	local toastToken = 0
	local function showToast(text: string, rarity: string?)
		toastToken += 1
		local my = toastToken
		local rar = rarity and RAR[rarity] or nil
		toast.TextColor3 = (rar and rar.color) or CREAM
		toast.Text = text
		toast.Visible = true
		task.delay(4.5, function()
			if toastToken == my then toast.Visible = false end
		end)
	end

	-- ═══════════════════════════════════════════════════════════
	--  1) МЕНЮ КИОСКА ЯИЦ (открывается само при подходе к прилавку)
	-- ═══════════════════════════════════════════════════════════
	local eggGui = Instance.new("ScreenGui")
	eggGui.Name = "KioskEggGui"
	eggGui.ResetOnSpawn = false
	eggGui.IgnoreGuiInset = true
	eggGui.DisplayOrder = 50
	eggGui.Enabled = false
	eggGui.Parent = pg

	local eggPanel = Instance.new("Frame")
	eggPanel.Name = "Panel"
	eggPanel.AnchorPoint = Vector2.new(1, 0.5)
	eggPanel.Position = UDim2.new(1, -16, 0.5, 0)
	eggPanel.Size = UDim2.fromOffset(540, 640)
	eggPanel.BackgroundColor3 = PANEL
	eggPanel.BackgroundTransparency = 0.03
	eggPanel.BorderSizePixel = 0
	eggPanel.Parent = eggGui
	addCorner(eggPanel, 18)
	addStroke(eggPanel, GOLD, 2.5, 0.2)

	local eggTitle = newLabel(eggPanel, "Title", UDim2.new(0, 22, 0, 12), UDim2.new(1, -86, 0, 36),
		Enum.Font.FredokaOne, Color3.fromHex("#FFE2A0"))
	eggTitle.Text = "КИОСК ЯИЦ"

	local eggClose = newButton(eggPanel, "Close", UDim2.new(1, -12, 0, 10), UDim2.fromOffset(40, 40),
		Vector2.new(1, 0), GOLD, DARK, "X")

	local eggCoins = newLabel(eggPanel, "Coins", UDim2.new(0, 22, 0, 50), UDim2.new(1, -44, 0, 26),
		Enum.Font.GothamBold, GOLD)
	eggCoins.Text = "Монеты: 0 $"

	local eggIncome = newLabel(eggPanel, "Income", UDim2.new(0, 22, 0, 76), UDim2.new(1, -44, 0, 22),
		Enum.Font.Gotham, GREEN)
	eggIncome.Text = "Доход банка: +0 $/с"

	local eggScroll = Instance.new("ScrollingFrame")
	eggScroll.Name = "List"
	eggScroll.Position = UDim2.new(0, 14, 0, 104)
	eggScroll.Size = UDim2.new(1, -28, 1, -118)
	eggScroll.BackgroundTransparency = 1
	eggScroll.BorderSizePixel = 0
	eggScroll.ScrollBarThickness = 6
	eggScroll.ScrollBarImageColor3 = GOLD
	eggScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
	eggScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	eggScroll.Parent = eggPanel
	local eggLayout = Instance.new("UIListLayout")
	eggLayout.Padding = UDim.new(0, 6)
	eggLayout.SortOrder = Enum.SortOrder.LayoutOrder
	eggLayout.Parent = eggScroll

	local eggMenu = { suppressed = false, lastSig = "" }

	local function clearChildren(parent: Instance)
		for _, ch in ipairs(parent:GetChildren()) do
			if ch:IsA("GuiObject") then ch:Destroy() end
		end
	end

	local function listHeader(parent: Instance, order: number, text: string)
		local h = Instance.new("Frame")
		h.Name = "Header"
		h.Size = UDim2.new(1, -8, 0, 24)
		h.BackgroundTransparency = 1
		h.LayoutOrder = order
		h.Parent = parent
		local t = newLabel(h, "Caption", UDim2.new(0, 6, 0, 0), UDim2.new(1, -12, 1, 0),
			Enum.Font.GothamBold, MUTED)
		t.Text = text
		local h2 = h
		return h2
	end

	local function buildEggMenuRows(rosterTbl: any, coins: number)
		clearChildren(eggScroll)
		-- 1) яйца в продаже
		listHeader(eggScroll, 0, "ЯЙЦА В ПРОДАЖЕ — КУПИТЕ, ПОТОМ ВОЗЬМИТЕ В ИНВЕНТАРЕ")
		for i, egg in ipairs(EGGS) do
			local rar = RAR[egg.rarity] or RAR.Common
			local price = math.floor(tonumber(egg.price) or 0)
			local can = coins >= price
			local row = Instance.new("Frame")
			row.Name = "EggRow_" .. tostring(egg.id or i)
			row.Size = UDim2.new(1, -8, 0, 62)
			row.LayoutOrder = i
			row.BackgroundColor3 = ROW
			row.BackgroundTransparency = 0.12
			row.BorderSizePixel = 0
			row.Parent = eggScroll
			addCorner(row, 10)
			newStripe(row, egg.color)
			local nameLbl = newLabel(row, "Name", UDim2.new(0, 20, 0, 5), UDim2.new(1, -182, 0, 26),
				Enum.Font.FredokaOne, rar.color)
			nameLbl.Text = string.format("%s · %s", tostring(egg.name), tostring(egg.rarity))
			local subLbl = newLabel(row, "Sub", UDim2.new(0, 20, 0, 32), UDim2.new(1, -182, 0, 22),
				Enum.Font.Gotham, if can then MUTED else Color3.fromHex("#FF8A8A"))
			subLbl.Text = string.format("%s — %s", tostring(egg.desc or ""), if can then "хватает монет" else "не хватает монет")
			local buyBtn = newButton(row, "Buy", UDim2.new(1, -10, 0.5, 0), UDim2.fromOffset(146, 44),
				Vector2.new(1, 0.5), if can then GOLD else GREY, DARK, string.format("Купить\n%s $", fmt(price)))
			local idx = i
			buyBtn.Activated:Connect(function()
				kioskEvent:FireServer("buyEgg", idx)
			end)
		end
		-- 2) купленные яйца в инвентаре — «Взять» в руки (открывается ЛКМ)
		listHeader(eggScroll, 50, "ЯЙЦА В ИНВЕНТАРЕ — «ВЗЯТЬ» В РУКИ, ПОТОМ ЛКМ ОТКРОЕТ ЯЙЦО")
		local owned = type(rosterTbl.eggs) == "table" and rosterTbl.eggs or {}
		local anyOwned = false
		for i, egg in ipairs(EGGS) do
			local count = math.floor(tonumber(owned[egg.rarity] or owned[egg.id]) or 0)
			if count > 0 then
				anyOwned = true
				local rar = RAR[egg.rarity] or RAR.Common
				local row = Instance.new("Frame")
				row.Name = "OwnedRow_" .. tostring(egg.id or i)
				row.Size = UDim2.new(1, -8, 0, 54)
				row.LayoutOrder = 50 + i
				row.BackgroundColor3 = Color3.fromHex("#2B3657")
				row.BackgroundTransparency = 0.08
				row.BorderSizePixel = 0
				row.Parent = eggScroll
				addCorner(row, 10)
				newStripe(row, egg.color)
				local nameLbl = newLabel(row, "Name", UDim2.new(0, 20, 0, 4), UDim2.new(1, -170, 0, 26),
					Enum.Font.FredokaOne, egg.color)
				nameLbl.Text = string.format("Яйцо «%s» ×%d", tostring(egg.name), count)
				local subLbl = newLabel(row, "Sub", UDim2.new(0, 20, 0, 29), UDim2.new(1, -170, 0, 20),
					Enum.Font.Gotham, MUTED)
				subLbl.Text = string.format("вылупится питомец ступени %s", tostring(rar and egg.rarity or "?"))
				local takeBtn = newButton(row, "Take", UDim2.new(1, -10, 0.5, 0), UDim2.fromOffset(132, 38),
					Vector2.new(1, 0.5), GREEN, DARK, "Взять")
				local idx = i
				takeBtn.Activated:Connect(function()
					kioskEvent:FireServer("takeEgg", idx)
				end)
			end
		end
		if not anyOwned then
			local hint = newLabel(eggScroll, "OwnedHint", UDim2.new(0, 8, 0, 0), UDim2.new(1, -16, 0, 34),
				Enum.Font.Gotham, MUTED)
			hint.LayoutOrder = 60
			hint.Text = "Яиц в инвентаре нет — купите яйцо выше (оно появится в рюкзаке, клавиша I)."
		end
	end

	local function refreshEggMenu(force: boolean?)
		local coins = getCoins()
		local rosterTbl, json = getRoster()
		local sig = tostring(coins) .. "|" .. json
		if not force and sig == eggMenu.lastSig then return end
		eggMenu.lastSig = sig
		eggCoins.Text = string.format("Монеты: %s $", fmt(coins))
		local perSec, pctSum = rosterIncome(rosterTbl)
		eggIncome.Text = string.format("Доход банка: +%.1f $/с · питомцы Money: %d%%", perSec, math.floor(pctSum + 0.5))
		buildEggMenuRows(rosterTbl, coins)
	end

	local function eggMenuShow()
		if eggGui.Enabled then return end
		eggGui.Enabled = true
		refreshEggMenu(true)
	end

	local function eggMenuHide()
		if not eggGui.Enabled then return end
		eggGui.Enabled = false
	end

	eggClose.Activated:Connect(function()
		eggMenu.suppressed = true
		eggMenuHide()
	end)

	-- ═══════════════════════════════════════════════════════════
	--  2) ИНВЕНТАРЬ (РЮКЗАК): кнопка слева сверху, панель, подсказка внизу
	-- ═══════════════════════════════════════════════════════════
	local bagGui = Instance.new("ScreenGui")
	bagGui.Name = "KioskBagGui"
	bagGui.ResetOnSpawn = false
	bagGui.IgnoreGuiInset = true
	bagGui.DisplayOrder = 52
	bagGui.Enabled = true
	bagGui.Parent = pg

	local bagToggle = newButton(bagGui, "Toggle", UDim2.new(0, 16, 0, 76), UDim2.fromOffset(156, 40),
		Vector2.new(0, 0), PANEL, CREAM, "РЮКЗАК [I]")
	addStroke(bagToggle, GOLD, 1.5, 0.3)

	local bagPanel = Instance.new("Frame")
	bagPanel.Name = "Panel"
	bagPanel.AnchorPoint = Vector2.new(0, 0.5)
	bagPanel.Position = UDim2.new(0, 14, 0.5, 0)
	bagPanel.Size = UDim2.fromOffset(480, 640)
	bagPanel.BackgroundColor3 = PANEL
	bagPanel.BackgroundTransparency = 0.03
	bagPanel.BorderSizePixel = 0
	bagPanel.Visible = false
	bagPanel.Parent = bagGui
	addCorner(bagPanel, 18)
	addStroke(bagPanel, GOLD, 2.5, 0.2)

	local bagTitle = newLabel(bagPanel, "Title", UDim2.new(0, 22, 0, 12), UDim2.new(1, -86, 0, 36),
		Enum.Font.FredokaOne, Color3.fromHex("#FFE2A0"))
	bagTitle.Text = "ИНВЕНТАРЬ"
	local bagClose = newButton(bagPanel, "Close", UDim2.new(1, -12, 0, 10), UDim2.fromOffset(40, 40),
		Vector2.new(1, 0), GOLD, DARK, "X")
	local bagHintTop = newLabel(bagPanel, "HintTop", UDim2.new(0, 22, 0, 50), UDim2.new(1, -44, 0, 24),
		Enum.Font.Gotham, MUTED)
	bagHintTop.Text = "Яйцо: «Взять» → ЛКМ откроет его в руках · Питомец: «Взять» → E у свободного места"

	local bagScroll = Instance.new("ScrollingFrame")
	bagScroll.Name = "List"
	bagScroll.Position = UDim2.new(0, 14, 0, 82)
	bagScroll.Size = UDim2.new(1, -28, 1, -96)
	bagScroll.BackgroundTransparency = 1
	bagScroll.BorderSizePixel = 0
	bagScroll.ScrollBarThickness = 6
	bagScroll.ScrollBarImageColor3 = GOLD
	bagScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
	bagScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	bagScroll.Parent = bagPanel
	local bagLayout = Instance.new("UIListLayout")
	bagLayout.Padding = UDim.new(0, 6)
	bagLayout.SortOrder = Enum.SortOrder.LayoutOrder
	bagLayout.Parent = bagScroll

	local bagLastSig = ""
	local function refreshBag(rosterTbl: any)
		local held = rosterTbl.held
		local bag = type(rosterTbl.bag) == "table" and rosterTbl.bag or {}
		local eggs = type(rosterTbl.eggs) == "table" and rosterTbl.eggs or {}
		local bonus = tonumber(rosterTbl.bonus) or 0
		local sigParts = { type(held) == "table" and (tostring(held.kind) .. ":" .. tostring(held.rarity or (held.pet and held.pet.id))) or "none" }
		for _, egg in ipairs(EGGS) do
			table.insert(sigParts, tostring(egg.rarity) .. "=" .. tostring(eggs[egg.rarity] or 0))
		end
		for _, p in ipairs(bag) do
			table.insert(sigParts, string.format("%s:%s:%s:%s", tostring(p.id), tostring(p.sp), tostring(p.r), tostring(p.lvl)))
		end
		local sig = table.concat(sigParts, "|")
		if sig == bagLastSig then return end
		bagLastSig = sig
		clearChildren(bagScroll)
		-- «В РУКАХ»
		listHeader(bagScroll, 0, "В РУКАХ")
		local hRow = Instance.new("Frame")
		hRow.Name = "HeldRow"
		hRow.Size = UDim2.new(1, -8, 0, 60)
		hRow.LayoutOrder = 1
		hRow.BackgroundColor3 = Color3.fromHex("#2B3657")
		hRow.BackgroundTransparency = 0.08
		hRow.BorderSizePixel = 0
		hRow.Parent = bagScroll
		addCorner(hRow, 10)
		local heldName, heldSub, heldColor = "— ничего —", "Возьмите яйцо или питомца ниже", GREY
		if type(held) == "table" and held.kind == "egg" then
			local eggInfo = findEggByRarity(held.rarity)
			heldColor = (eggInfo and eggInfo.color) or GOLD
			heldName = string.format("Яйцо «%s» (%s)", tostring(eggInfo and eggInfo.name or "?"), tostring(held.rarity))
			heldSub = "ЛКМ — открыть яйцо (оно трясётся и скорлупа трескается)"
		elseif type(held) == "table" and held.kind == "pet" and type(held.pet) == "table" then
			local p = held.pet
			local rar = RAR[p.r] or RAR.Common
			heldColor = rar.color
			heldName = string.format("%s · Ур.%d", tostring(p.name), math.floor(tonumber(p.lvl) or 1))
			heldSub = string.format("«%s» · %s · %d%% · подойдите к свободному месту и нажмите E",
				petTitle(p), tostring(p.r), math.floor(petPct(p, bonus) + 0.5))
		end
		newStripe(hRow, heldColor)
		local hName = newLabel(hRow, "Name", UDim2.new(0, 20, 0, 5), UDim2.new(1, -150, 0, 26), Enum.Font.FredokaOne, heldColor)
		hName.Text = heldName
		local hSub = newLabel(hRow, "Sub", UDim2.new(0, 20, 0, 32), UDim2.new(1, -150, 0, 22), Enum.Font.Gotham, MUTED)
		hSub.Text = heldSub
		if type(held) == "table" then
			local putBtn = newButton(hRow, "Put", UDim2.new(1, -10, 0.5, 0), UDim2.fromOffset(108, 38),
				Vector2.new(1, 0.5), ORANGE, DARK, "Убрать")
			putBtn.Activated:Connect(function()
				kioskEvent:FireServer("putBack")
			end)
		end
		-- «ЯЙЦА»
		local eggTotal = 0
		for _, egg in ipairs(EGGS) do eggTotal += math.floor(tonumber(eggs[egg.rarity]) or 0) end
		listHeader(bagScroll, 10, string.format("ЯЙЦА (%d)", eggTotal))
		local order = 11
		for i, egg in ipairs(EGGS) do
			local count = math.floor(tonumber(eggs[egg.rarity]) or 0)
			if count > 0 then
				local rar = RAR[egg.rarity] or RAR.Common
				local row = Instance.new("Frame")
				row.Name = "BagEgg_" .. tostring(egg.id or i)
				row.Size = UDim2.new(1, -8, 0, 54)
				row.LayoutOrder = order
				order += 1
				row.BackgroundColor3 = ROW
				row.BackgroundTransparency = 0.12
				row.BorderSizePixel = 0
				row.Parent = bagScroll
				addCorner(row, 10)
				newStripe(row, egg.color)
				local nameLbl = newLabel(row, "Name", UDim2.new(0, 20, 0, 4), UDim2.new(1, -150, 0, 26), Enum.Font.FredokaOne, egg.color)
				nameLbl.Text = string.format("Яйцо «%s» ×%d", tostring(egg.name), count)
				local subLbl = newLabel(row, "Sub", UDim2.new(0, 20, 0, 29), UDim2.new(1, -150, 0, 20), Enum.Font.Gotham, MUTED)
				subLbl.Text = string.format("питомец ступени %s · «Взять» → ЛКМ", tostring(rar and egg.rarity or "?"))
				local btn = newButton(row, "Take", UDim2.new(1, -10, 0.5, 0), UDim2.fromOffset(112, 38),
					Vector2.new(1, 0.5), GREEN, DARK, "Взять")
				local idx = i
				btn.Activated:Connect(function()
					kioskEvent:FireServer("takeEgg", idx)
				end)
			end
		end
		if eggTotal == 0 then
			local hint = newLabel(bagScroll, "NoEggs", UDim2.new(0, 8, 0, 0), UDim2.new(1, -16, 0, 30), Enum.Font.Gotham, MUTED)
			hint.LayoutOrder = 19
			hint.Text = "Яиц нет — купите в киоске «ПОКУПКА ЯИЦ»."
		end
		-- «ПИТОМЦЫ»
		listHeader(bagScroll, 30, string.format("ПИТОМЦЫ (%d)", #bag))
		local order2 = 31
		for _, p in ipairs(bag) do
			if type(p) == "table" then
				local rar = RAR[p.r] or RAR.Common
				local row = Instance.new("Frame")
				row.Name = "BagPet_" .. tostring(p.id)
				row.Size = UDim2.new(1, -8, 0, 58)
				row.LayoutOrder = order2
				order2 += 1
				row.BackgroundColor3 = ROW
				row.BackgroundTransparency = 0.12
				row.BorderSizePixel = 0
				row.Parent = bagScroll
				addCorner(row, 10)
				newStripe(row, rar.color)
				local nameLbl = newLabel(row, "Name", UDim2.new(0, 20, 0, 5), UDim2.new(1, -150, 0, 26), Enum.Font.FredokaOne, rar.color)
				nameLbl.Text = string.format("%s · Ур.%d", tostring(p.name), math.floor(tonumber(p.lvl) or 1))
				local subLbl = newLabel(row, "Sub", UDim2.new(0, 20, 0, 31), UDim2.new(1, -150, 0, 21), Enum.Font.Gotham, MUTED)
				subLbl.Text = string.format("«%s» · %s · %d%%", petTitle(p), tostring(p.r), math.floor(petPct(p, bonus) + 0.5))
				local btn = newButton(row, "Take", UDim2.new(1, -10, 0.5, 0), UDim2.fromOffset(112, 38),
					Vector2.new(1, 0.5), GREEN, DARK, "Взять")
				local pid = p.id
				btn.Activated:Connect(function()
					kioskEvent:FireServer("takePet", pid)
				end)
			end
		end
		if #bag == 0 then
			local hint = newLabel(bagScroll, "NoPets", UDim2.new(0, 8, 0, 0), UDim2.new(1, -16, 0, 30), Enum.Font.Gotham, MUTED)
			hint.LayoutOrder = 39
			hint.Text = "Питомцев нет — откройте яйцо (ЛКМ в руках)."
		end
	end

	local function toggleBag()
		bagPanel.Visible = not bagPanel.Visible
		if bagPanel.Visible then
			bagLastSig = ""
			refreshBag((getRoster()))
		end
	end
	bagClose.Activated:Connect(function() bagPanel.Visible = false end)
	bagToggle.Activated:Connect(toggleBag)
	UserInputService.InputBegan:Connect(function(input, gp)
		if gp then return end
		if input.KeyCode == Enum.KeyCode.I or input.KeyCode == Enum.KeyCode.Tab then
			toggleBag()
		end
	end)

	-- подсказка внизу экрана: что делать с предметом в руках
	local heldHint = Instance.new("TextLabel")
	heldHint.Name = "HeldHint"
	heldHint.AnchorPoint = Vector2.new(0.5, 1)
	heldHint.Position = UDim2.new(0.5, 0, 1, -88)
	heldHint.Size = UDim2.fromOffset(920, 44)
	heldHint.BackgroundColor3 = DARK
	heldHint.BackgroundTransparency = 0.12
	heldHint.BorderSizePixel = 0
	heldHint.Font = Enum.Font.GothamBold
	heldHint.TextScaled = true
	heldHint.TextWrapped = true
	heldHint.TextColor3 = CREAM
	heldHint.Text = ""
	heldHint.Visible = false
	heldHint.Parent = bagGui
	addCorner(heldHint, 12)
	addStroke(heldHint, GOLD, 1.5, 0.35)

	-- ═══════════════════════════════════════════════════════════
	--  3) ОТКРЫТИЕ ЯЙЦА: тряска, пошаговые трещины, раскол скорлупы, питомец
	-- ═══════════════════════════════════════════════════════════
	local hatchGui = Instance.new("ScreenGui")
	hatchGui.Name = "KioskHatchGui"
	hatchGui.ResetOnSpawn = false
	hatchGui.IgnoreGuiInset = true
	hatchGui.DisplayOrder = 70
	hatchGui.Enabled = false
	hatchGui.Parent = pg

	local hatchShade = Instance.new("Frame")
	hatchShade.Name = "Shade"
	hatchShade.Size = UDim2.fromScale(1, 1)
	hatchShade.BackgroundColor3 = Color3.fromHex("#05070D")
	hatchShade.BackgroundTransparency = 0.35
	hatchShade.BorderSizePixel = 0
	hatchShade.Parent = hatchGui

	local hatchCard = Instance.new("Frame")
	hatchCard.Name = "Card"
	hatchCard.AnchorPoint = Vector2.new(0.5, 0.5)
	hatchCard.Position = UDim2.fromScale(0.5, 0.5)
	hatchCard.Size = UDim2.fromOffset(580, 480)
	hatchCard.BackgroundColor3 = PANEL
	hatchCard.BorderSizePixel = 0
	hatchCard.Parent = hatchGui
	addCorner(hatchCard, 22)
	local hatchStroke = addStroke(hatchCard, GOLD, 3, 0.05)

	-- сцена с яйцом (верхняя часть карточки)
	local stage = Instance.new("Frame")
	stage.Name = "Stage"
	stage.AnchorPoint = Vector2.new(0.5, 0.5)
	stage.Position = UDim2.new(0.5, 0, 0.36, 0)
	stage.Size = UDim2.fromOffset(320, 290)
	stage.BackgroundTransparency = 1
	stage.Parent = hatchCard

	local function newSpot(parent: Instance, x: number, y: number, d: number, alpha: number)
		local s = Instance.new("Frame")
		s.Name = "Spot"
		s.AnchorPoint = Vector2.new(0.5, 0.5)
		s.Position = UDim2.fromScale(x, y)
		s.Size = UDim2.fromOffset(d, d)
		s.BackgroundColor3 = Color3.new(1, 1, 1)
		s.BackgroundTransparency = alpha
		s.BorderSizePixel = 0
		s.Parent = parent
		addCorner(s, d)
		return s
	end

	-- целое яйцо до раскола
	local eggWhole = Instance.new("Frame")
	eggWhole.Name = "EggWhole"
	eggWhole.AnchorPoint = Vector2.new(0.5, 0.5)
	eggWhole.Position = UDim2.new(0.5, 0, 0.5, 0)
	eggWhole.Size = UDim2.fromOffset(160, 200)
	eggWhole.BackgroundColor3 = Color3.fromHex("#EDE7D9")
	eggWhole.BorderSizePixel = 0
	eggWhole.Parent = stage
	addCorner(eggWhole, 80)
	addStroke(eggWhole, SHELL_LIGHT, 3, 0.1)
	newSpot(eggWhole, 0.31, 0.28, 28, 0.4)
	newSpot(eggWhole, 0.64, 0.4, 20, 0.5)
	newSpot(eggWhole, 0.36, 0.64, 24, 0.45)
	newSpot(eggWhole, 0.66, 0.74, 16, 0.55)

	-- трещины: группы тёмных сегментов, появляются по очереди
	local function makeCrack(name: string, points: { any }): Frame
		local c = Instance.new("Frame")
		c.Name = name
		c.AnchorPoint = Vector2.new(0.5, 0.5)
		c.Position = UDim2.fromScale(0.5, 0.5)
		c.Size = UDim2.fromScale(1, 1)
		c.BackgroundTransparency = 1
		c.Visible = false
		c.Parent = eggWhole
		for _, pt in ipairs(points) do
			local seg = Instance.new("Frame")
			seg.Name = "Seg"
			seg.AnchorPoint = Vector2.new(0.5, 0.5)
			seg.Position = UDim2.fromOffset(pt[1], pt[2])
			seg.Size = UDim2.fromOffset(pt[3] or 5, pt[4] or 24)
			seg.BackgroundColor3 = CRACK_DARK
			seg.BorderSizePixel = 0
			seg.Rotation = pt[5] or 0
			seg.Parent = c
			addCorner(seg, 2)
		end
		return c
	end
	local crack1 = makeCrack("Crack1", { { -34, -24, 5, 22, 28 }, { -24, -2, 5, 24, -30 }, { -36, 22, 5, 22, 24 }, { -24, 44, 5, 16, -18 } })
	local crack2 = makeCrack("Crack2", { { 38, -50, 5, 20, 30 }, { 28, -28, 5, 22, -28 }, { 40, -6, 5, 22, 26 }, { 30, 14, 5, 16, -20 } })
	local crack3 = makeCrack("Crack3", { { 2, 18, 6, 24, 12 }, { -6, 42, 6, 24, -22 }, { 6, 66, 6, 20, 16 }, { -2, -4, 5, 18, -10 } })
	local crack4 = makeCrack("Crack4", { { -6, -70, 5, 18, -14 }, { 10, -56, 5, 20, 28 }, { -4, 84, 5, 14, -8 } })

	-- половинки скорлупы (после раскола)
	local function makeHalf(name: string, anchor: Vector2, pos: UDim2, size: Vector2, corners: { number })
		local h = Instance.new("Frame")
		h.Name = name
		h.AnchorPoint = anchor
		h.Position = pos
		h.Size = UDim2.fromOffset(size.X, size.Y)
		h.BackgroundColor3 = Color3.fromHex("#EDE7D9")
		h.BorderSizePixel = 0
		h.Visible = false
		h.Parent = stage
		addCorner(h, corners)
		addStroke(h, SHELL_LIGHT, 3, 0.1)
		return h
	end
	local eggTop = makeHalf("ShellTop", Vector2.new(0.5, 1), UDim2.new(0.5, 0, 0.5, 2), Vector2.new(150, 92), { 75, 75, 8, 8 })
	local eggBottom = makeHalf("ShellBottom", Vector2.new(0.5, 0), UDim2.new(0.5, 0, 0.5, 2), Vector2.new(150, 102), { 8, 8, 75, 75 })
	-- зубчатые кромки скорлупы
	for i = 0, 4 do
		local t = Instance.new("Frame")
		t.Name = "Tooth"
		t.AnchorPoint = Vector2.new(0.5, 0.5)
		t.Position = UDim2.new(0.14 + i * 0.18, 0, 1, 0)
		t.Size = UDim2.fromOffset(20, 20)
		t.BackgroundColor3 = Color3.fromHex("#EDE7D9")
		t.BorderSizePixel = 0
		t.Rotation = 45
		t.Parent = eggTop
		local b = Instance.new("Frame")
		b.Name = "Tooth"
		b.AnchorPoint = Vector2.new(0.5, 0.5)
		b.Position = UDim2.new(0.14 + i * 0.18, 0, 0, 0)
		b.Size = UDim2.fromOffset(20, 20)
		b.BackgroundColor3 = Color3.fromHex("#EDE7D9")
		b.BorderSizePixel = 0
		b.Rotation = 45
		b.Parent = eggBottom
	end
	newSpot(eggTop, 0.34, 0.45, 18, 0.45)
	newSpot(eggTop, 0.64, 0.62, 14, 0.55)
	newSpot(eggBottom, 0.36, 0.55, 16, 0.45)
	newSpot(eggBottom, 0.66, 0.4, 14, 0.55)

	-- вспышка и осколки в момент раскола
	local burst = Instance.new("Frame")
	burst.Name = "Burst"
	burst.AnchorPoint = Vector2.new(0.5, 0.5)
	burst.Position = UDim2.new(0.5, 0, 0.5, 0)
	burst.Size = UDim2.fromOffset(30, 30)
	burst.BackgroundColor3 = Color3.fromHex("#FFF3D6")
	burst.BorderSizePixel = 0
	burst.Visible = false
	burst.Parent = stage
	addCorner(burst, 150)

	local shards = {}
	for i = 1, 10 do
		local sh = Instance.new("Frame")
		sh.Name = "Shard" .. i
		sh.AnchorPoint = Vector2.new(0.5, 0.5)
		sh.Position = UDim2.new(0.5, 0, 0.5, 0)
		sh.Size = UDim2.fromOffset(12 + (i % 3) * 5, 9 + (i % 2) * 7)
		sh.BackgroundColor3 = SHELL_LIGHT
		sh.BorderSizePixel = 0
		sh.Visible = false
		sh.Parent = stage
		addCorner(sh, 3)
		table.insert(shards, sh)
	end

	local hatchHint = newLabel(hatchCard, "Hint", UDim2.new(0.5, 0, 0.7, 0), UDim2.new(1, -40, 0, 40),
		Enum.Font.FredokaOne, CREAM, Enum.TextXAlignment.Center)
	hatchHint.AnchorPoint = Vector2.new(0.5, 0.5)
	hatchHint.Position = UDim2.new(0.5, 0, 0.7, 0)
	hatchHint.Text = "Яйцо трясётся…"

	-- карточка результата (после раскола)
	local hatchReveal = Instance.new("Frame")
	hatchReveal.Name = "Reveal"
	hatchReveal.Size = UDim2.fromScale(1, 1)
	hatchReveal.BackgroundTransparency = 1
	hatchReveal.Visible = false
	hatchReveal.Parent = hatchCard

	local hTitle = newLabel(hatchReveal, "Title", UDim2.new(0, 20, 0, 24), UDim2.new(1, -40, 0, 32),
		Enum.Font.FredokaOne, GOLD, Enum.TextXAlignment.Center)
	hTitle.Text = "ВЫЛУПИЛСЯ ПИТОМЕЦ!"
	local hName = newLabel(hatchReveal, "Name", UDim2.new(0, 20, 0, 64), UDim2.new(1, -40, 0, 54),
		Enum.Font.FredokaOne, CREAM, Enum.TextXAlignment.Center)
	local hSub = newLabel(hatchReveal, "Sub", UDim2.new(0, 20, 0, 122), UDim2.new(1, -40, 0, 34),
		Enum.Font.GothamBold, CREAM, Enum.TextXAlignment.Center)
	local hInfo = newLabel(hatchReveal, "Info", UDim2.new(0, 20, 0, 158), UDim2.new(1, -40, 0, 28),
		Enum.Font.Gotham, MUTED, Enum.TextXAlignment.Center)
	local hPlace = newLabel(hatchReveal, "Place", UDim2.new(0, 20, 0, 196), UDim2.new(1, -40, 0, 28),
		Enum.Font.GothamBold, Color3.fromHex("#FFE2A0"), Enum.TextXAlignment.Center)
	hPlace.Text = "Питомец добавлен в инвентарь"
	local hIncome = newLabel(hatchReveal, "Income", UDim2.new(0, 20, 0, 230), UDim2.new(1, -40, 0, 26),
		Enum.Font.Gotham, GREEN, Enum.TextXAlignment.Center)
	hIncome.Text = "Возьмите его (клавиша I) и поставьте на свободное место (E)"
	local hTake = newButton(hatchReveal, "Take", UDim2.new(0.5, 0, 1, -70), UDim2.fromOffset(240, 50),
		Vector2.new(0.5, 0), GOLD, DARK, "В инвентарь!")
	hTake.Activated:Connect(function()
		hatchGui.Enabled = false
	end)

	local hatchToken = 0
	local function showHatch(payload: any)
		if type(payload) ~= "table" then return end
		local pet = type(payload.pet) == "table" and payload.pet or {}
		local rarity = tostring(payload.rarity or pet.r or "Common")
		local rar = RAR[rarity] or RAR.Common
		local eggInfo = findEggByRarity(rarity)
		local eggColor = (eggInfo and eggInfo.color) or rar.color
		hatchToken += 1
		local token = hatchToken

		-- цвета скорлупы
		hatchStroke.Color = rar.color
		eggWhole.BackgroundColor3 = eggColor
		eggTop.BackgroundColor3 = eggColor
		eggBottom.BackgroundColor3 = eggColor
		for _, tooth in ipairs(eggTop:GetChildren()) do
			if tooth:IsA("Frame") and tooth.Name == "Tooth" then tooth.BackgroundColor3 = eggColor end
		end
		for _, tooth in ipairs(eggBottom:GetChildren()) do
			if tooth:IsA("Frame") and tooth.Name == "Tooth" then tooth.BackgroundColor3 = eggColor end
		end
		for i, sh in ipairs(shards) do
			sh.BackgroundColor3 = if i % 2 == 0 then eggColor else SHELL_LIGHT
		end

		-- сброс состояния анимации
		eggWhole.Visible = true
		eggWhole.Rotation = 0
		eggWhole.Position = UDim2.new(0.5, 0, 0.5, 0)
		eggWhole.Size = UDim2.fromOffset(160, 200)
		crack1.Visible = false
		crack2.Visible = false
		crack3.Visible = false
		crack4.Visible = false
		eggTop.Visible = false
		eggBottom.Visible = false
		eggTop.Position = UDim2.new(0.5, 0, 0.5, 2)
		eggTop.Rotation = 0
		eggBottom.Position = UDim2.new(0.5, 0, 0.5, 2)
		eggBottom.Rotation = 0
		burst.Visible = false
		for _, sh in ipairs(shards) do sh.Visible = false end
		hatchHint.Visible = true
		hatchHint.Text = string.format("Яйцо «%s» трясётся…", tostring(payload.eggName or "Яйцо"))
		hatchReveal.Visible = false

		hName.TextColor3 = rar.color
		hName.Text = string.format("%s · Ур.%d", tostring(pet.name or "Питомец"), tonumber(pet.lvl) or 1)
		hSub.Text = string.format("«%s»", tostring(pet.title or ""))
		hInfo.Text = string.format("%s · %d%% производительности", rarity, math.floor((tonumber(pet.pct) or 0) + 0.5))
		hatchGui.Enabled = true

		task.spawn(function()
			-- фаза 1: тряска усиливается, трещины появляются по очереди
			local t0 = os.clock()
			local D1 = 2.3
			while hatchToken == token and hatchGui.Enabled and os.clock() - t0 < D1 do
				local t = os.clock() - t0
				local u = t / D1
				local amp = 3 + 13 * u
				eggWhole.Rotation = math.sin(t * 36) * amp
				eggWhole.Position = UDim2.new(0.5, math.floor(math.sin(t * 43) * amp * 0.7), 0.5, 0)
				local sq = 1 + math.sin(t * 27) * 0.035
				eggWhole.Size = UDim2.fromOffset(math.floor(160 * sq), math.floor(200 * (2 - sq)))
				if t >= 0.45 and not crack1.Visible then
					crack1.Visible = true
					hatchHint.Text = "Появилась первая трещина…"
				end
				if t >= 0.95 and not crack2.Visible then
					crack2.Visible = true
					hatchHint.Text = "Скорлупа трескается…"
				end
				if t >= 1.45 and not crack3.Visible then
					crack3.Visible = true
					hatchHint.Text = "Ещё чуть-чуть!"
				end
				if t >= 1.9 and not crack4.Visible then
					crack4.Visible = true
					hatchHint.Text = "Сейчас лопнет!"
				end
				task.wait(0.03)
			end
			if hatchToken ~= token then return end

			-- фаза 2: раскол — половинки разлетаются, вспышка, осколки
			eggWhole.Visible = false
			eggTop.Visible = true
			eggBottom.Visible = true
			hatchHint.Visible = false
			burst.Visible = true
			burst.Size = UDim2.fromOffset(30, 30)
			burst.BackgroundTransparency = 0.1
			for i, sh in ipairs(shards) do
				sh.Visible = true
				sh.Position = UDim2.new(0.5, 0, 0.5, 0)
				sh.Rotation = i * 36
				sh.BackgroundTransparency = 0.05
			end
			local t1 = os.clock()
			local D2 = 0.7
			while hatchToken == token and hatchGui.Enabled and os.clock() - t1 < D2 do
				local u = math.clamp((os.clock() - t1) / D2, 0, 1)
				local e = 1 - (1 - u) * (1 - u)
				eggTop.Position = UDim2.new(0.5, math.floor(-84 * e), 0.5, 2 - math.floor(110 * e))
				eggTop.Rotation = -40 * e
				eggBottom.Position = UDim2.new(0.5, math.floor(64 * e), 0.5, 2 + math.floor(96 * e))
				eggBottom.Rotation = 34 * e
				local d = 30 + 300 * e
				burst.Size = UDim2.fromOffset(math.floor(d), math.floor(d))
				burst.BackgroundTransparency = 0.1 + 0.9 * e
				for i, sh in ipairs(shards) do
					local a = (i * 47) * math.pi / 180
					local r = 28 + 160 * e + (i % 3) * 18
					sh.Position = UDim2.new(0.5, math.floor(math.cos(a) * r), 0.5, math.floor(math.sin(a) * r * 1.05 - 30 * e * e))
					sh.Rotation = i * 36 + 280 * e
					sh.BackgroundTransparency = 0.05 + 0.7 * e
				end
				task.wait(0.03)
			end
			if hatchToken ~= token then return end

			eggTop.Visible = false
			eggBottom.Visible = false
			burst.Visible = false
			for _, sh in ipairs(shards) do sh.Visible = false end
			hatchReveal.Visible = true
		end)
	end

	-- ═══════════════════════════════════════════════════════════
	--  4) ВИТРИНА СКУПКИ ПИТОМЦЕВ (палатка «ПРОДАЖА ПИТОМЦЕВ»)
	-- ═══════════════════════════════════════════════════════════
	local sellGui = Instance.new("ScreenGui")
	sellGui.Name = "KioskSellGui"
	sellGui.ResetOnSpawn = false
	sellGui.IgnoreGuiInset = true
	sellGui.DisplayOrder = 50
	sellGui.Enabled = false
	sellGui.Parent = pg

	local panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.new(0.5, 0, 0.52, 0)
	panel.Size = UDim2.new(0, 680, 0, 540)
	panel.BackgroundColor3 = PANEL
	panel.BackgroundTransparency = 0.03
	panel.BorderSizePixel = 0
	panel.Parent = sellGui
	addCorner(panel, 18)
	addStroke(panel, PINK, 2.5, 0.15)

	local title = newLabel(panel, "Title", UDim2.new(0, 24, 0, 14), UDim2.new(1, -120, 0, 38),
		Enum.Font.FredokaOne, Color3.fromHex("#FFC2DB"))
	title.Text = "СКУПКА ПИТОМЦЕВ"

	local coinsLabel = newLabel(panel, "Coins", UDim2.new(0, 24, 0, 52), UDim2.new(1, -48, 0, 26),
		Enum.Font.GothamBold, GOLD)
	coinsLabel.Text = "Монеты: 0 $"

	local closeBtn = newButton(panel, "Close", UDim2.new(1, -14, 0, 12), UDim2.fromOffset(42, 42),
		Vector2.new(1, 0), Color3.fromHex("#FF6FA5"), Color3.fromHex("#FFFFFF"), "X")
	closeBtn.Activated:Connect(function() sellGui.Enabled = false end)

	local hint = newLabel(panel, "Hint", UDim2.new(0, 24, 0, 82), UDim2.new(1, -48, 0, 22),
		Enum.Font.Gotham, MUTED)
	hint.Text = string.format("Выберите питомца: продажа освобождает место · цена = %s $ за 1%% производительности (без бонуса исследований)",
		tostring((PETCFG.Sale and PETCFG.Sale.CoinsPerPct) or 6))

	local scroll = Instance.new("ScrollingFrame")
	scroll.Name = "List"
	scroll.Position = UDim2.new(0, 20, 0, 112)
	scroll.Size = UDim2.new(1, -40, 1, -132)
	scroll.BackgroundTransparency = 1
	scroll.BorderSizePixel = 0
	scroll.ScrollBarThickness = 6
	scroll.ScrollBarImageColor3 = PINK
	scroll.CanvasSize = UDim2.new(0, 0, 0, 0)
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scroll.Parent = panel
	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, 6)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = scroll

	local emptyLabel = newLabel(panel, "Empty", UDim2.new(0, 20, 0, 140), UDim2.new(1, -40, 0, 90),
		Enum.Font.GothamBold, MUTED, Enum.TextXAlignment.Center)
	emptyLabel.Text = "На местах пока нет питомцев.\nКупите яйцо в палатке «ПОКУПКА ЯИЦ», откройте его и поставьте питомца на место!"
	emptyLabel.Visible = false

	local function makeRow(order: number, it: any)
		local row = Instance.new("Frame")
		row.Name = string.format("Row_%s_%d", it.factory, it.slot)
		row.Size = UDim2.new(1, -8, 0, 58)
		row.LayoutOrder = order
		row.BackgroundColor3 = ROW
		row.BackgroundTransparency = 0.12
		row.BorderSizePixel = 0
		row.Parent = scroll
		addCorner(row, 10)
		newStripe(row, it.rar.color)
		local nameLbl = newLabel(row, "Name", UDim2.new(0, 22, 0, 5), UDim2.new(1, -200, 0, 26),
			Enum.Font.FredokaOne, it.rar.color)
		nameLbl.Text = string.format("%s · Ур.%d", tostring(it.pet.name), it.lvl)
		local subLbl = newLabel(row, "Sub", UDim2.new(0, 22, 0, 31), UDim2.new(1, -200, 0, 21),
			Enum.Font.Gotham, MUTED)
		subLbl.Text = string.format("%s · %s · %d%% · %s, место %d", it.title, tostring(it.pet.r),
			math.floor(it.pct + 0.5), it.factory, it.slot)
		local sellBtn = newButton(row, "Sell", UDim2.new(1, -10, 0.5, 0), UDim2.fromOffset(156, 38),
			Vector2.new(1, 0.5), GOLD, DARK, string.format("Продать · %s $", fmt(it.price)))
		local factory, slot = it.factory, it.slot
		sellBtn.Activated:Connect(function()
			kioskEvent:FireServer("sell", factory, slot)
		end)
	end

	local lastSig = ""
	local function refresh()
		local sv = remotes:FindFirstChild("Roster_" .. player.UserId)
		local json = (sv and sv.Value) or ""
		local coins = getCoins()
		local sig = tostring(coins) .. "|" .. json
		if sig == lastSig then return end
		lastSig = sig
		coinsLabel.Text = string.format("Монеты: %s $", fmt(coins))
		clearChildren(scroll)
		local ok, rosterTbl = pcall(function() return PetHttpService:JSONDecode(json) end)
		if not ok or type(rosterTbl) ~= "table" then rosterTbl = {} end
		local list = {}
		local sale = PETCFG.Sale or {}
		for _, factory in ipairs(PET_FACTORIES) do
			local bySlot = rosterTbl[factory]
			if type(bySlot) == "table" then
				for slot = 1, PETMAP.Slots.Count do
					local pet = bySlot[slot] or bySlot[tostring(slot)]
					if type(pet) == "table" then
						local rar = RAR[pet.r] or RAR.Common
						local lvl = math.clamp(math.floor(tonumber(pet.lvl) or 1), 1, PETCFG.MaxLevel)
						-- цена — как на сервере: без бонуса исследований
						local pct = petPct(pet, 0)
						local price = math.max(math.floor(sale.MinPrice or 0),
							math.floor((sale.CoinsPerPct or 6) * pct + 0.5))
						table.insert(list, { factory = factory, slot = slot, pet = pet, pct = pct, price = price,
							rar = rar, title = petTitle(pet), lvl = lvl })
					end
				end
			end
		end
		table.sort(list, function(a, b)
			if a.price ~= b.price then return a.price > b.price end
			if a.factory ~= b.factory then return a.factory < b.factory end
			return a.slot < b.slot
		end)
		emptyLabel.Visible = #list == 0
		for i, it in ipairs(list) do
			makeRow(i, it)
		end
	end

	-- ═══════════════════════════════════════════════════════════
	--  5) ПРЕДМЕТ В РУКАХ (3D-модель у правой руки), ЛКМ, PlacePrompt-ы
	-- ═══════════════════════════════════════════════════════════
	local heldVisual = nil
	local heldVisualSig = ""
	local heldVisualIsEgg = false

	local function buildHeldVisual(held: any): Model?
		if type(held) ~= "table" then return nil end
		local model = Instance.new("Model")
		model.Name = "HeldItem"
		local function part(name: string, shape: Enum.PartType, size: Vector3, color: Color3, rel: CFrame,
			material: Enum.Material?)
			local p = Instance.new("Part")
			p.Name = name
			p.Shape = shape
			p.Size = size
			p.Color = color
			p.Material = material or Enum.Material.SmoothPlastic
			p.Anchored = true
			p.CanCollide = false
			p.CanQuery = false
			p.CanTouch = false
			p.CastShadow = false
			p.CFrame = rel
			p.Parent = model
			return p
		end
		if held.kind == "egg" then
			local eggInfo = findEggByRarity(held.rarity)
			local col = (eggInfo and eggInfo.color) or Color3.fromHex("#EDE7D9")
			local light = col:Lerp(Color3.new(1, 1, 1), 0.25)
			local body = part("Egg", Enum.PartType.Ball, Vector3.new(0.66, 0.86, 0.66), col, CFrame.new())
			part("EggTip", Enum.PartType.Ball, Vector3.new(0.4, 0.46, 0.4), light, CFrame.new(0, 0.3, 0))
			part("EggSpot", Enum.PartType.Ball, Vector3.new(0.16, 0.14, 0.1), Color3.fromHex("#FFFFFF"), CFrame.new(0.12, 0.12, -0.3))
			part("EggSpot", Enum.PartType.Ball, Vector3.new(0.13, 0.12, 0.1), light, CFrame.new(-0.17, -0.08, -0.27))
			part("EggSpot", Enum.PartType.Ball, Vector3.new(0.12, 0.11, 0.1), Color3.fromHex("#FFFFFF"), CFrame.new(0.05, -0.24, -0.27))
			model.PrimaryPart = body
			heldVisualIsEgg = true
		elseif held.kind == "pet" and type(held.pet) == "table" then
			local pet = held.pet
			local patron = findPatron(pet.sp)
			if not patron then model:Destroy(); return nil end
			local body = part("Body", Enum.PartType.Ball, Vector3.new(2.2, 2.2, 2.2), patron.body, CFrame.new())
			part("EyeL", Enum.PartType.Ball, Vector3.new(0.34, 0.34, 0.34), Color3.new(0, 0, 0), CFrame.new(-0.55, 0.25, -1.0))
			part("EyeR", Enum.PartType.Ball, Vector3.new(0.34, 0.34, 0.34), Color3.new(0, 0, 0), CFrame.new(0.55, 0.25, -1.0))
			addPatronFeatures(model, body, patron)
			model.PrimaryPart = body
			model:ScaleTo(0.5)
			heldVisualIsEgg = false
		else
			model:Destroy()
			return nil
		end
		model.Parent = workspace
		return model
	end

	local function updateHeldVisual(held: any)
		local sig = ""
		if type(held) == "table" then
			if held.kind == "egg" then
				sig = "egg:" .. tostring(held.rarity)
			elseif held.kind == "pet" and type(held.pet) == "table" then
				sig = string.format("pet:%s:%s:%s", tostring(held.pet.id), tostring(held.pet.sp), tostring(held.pet.r))
			end
		end
		if sig == heldVisualSig then return end
		heldVisualSig = sig
		if heldVisual then heldVisual:Destroy(); heldVisual = nil end
		if sig ~= "" then heldVisual = buildHeldVisual(held) end
	end

	RunService.Heartbeat:Connect(function()
		if not heldVisual then return end
		local char = player.Character
		local hand = char and (char:FindFirstChild("RightHand") or char:FindFirstChild("Right Arm"))
		if not hand then return end
		local t = os.clock()
		local base = hand.CFrame * CFrame.new(0, -0.5, -0.55) * CFrame.Angles(0, 0, math.rad(-10))
		if heldVisualIsEgg then
			base = base * CFrame.Angles(0, 0, math.sin(t * 3.2) * 0.10)
		else
			base = base * CFrame.new(0, math.sin(t * 2.4) * 0.05, 0)
		end
		heldVisual:PivotTo(base)
	end)

	-- PlacePrompt-ы: клиент включает их локально, только когда в руках питомец,
	-- а место принадлежит игроку, открыто и пусто.
	local placePrompts = {}
	local function collectPlacePrompts()
		placePrompts = {}
		local map = workspace:FindFirstChild("Map")
		local plots = map and map:FindFirstChild("Plots")
		if not plots then return end
		for _, plot in ipairs(plots:GetChildren()) do
			if plot:IsA("Model") then
				for _, lab in ipairs(plot:GetChildren()) do
					if lab:IsA("Model") and lab:GetAttribute("LabKey") then
						local factory = lab:GetAttribute("LabKey")
						local slots = lab:FindFirstChild("Slots")
						if slots then
							for slot = 1, PETMAP.Slots.Count do
								local sm = slots:FindFirstChild(string.format("PetSlot_%02d", slot))
								local pad = sm and sm:FindFirstChild("SlotPad")
								local pr = pad and pad:FindFirstChild("PlacePrompt")
								if pr and pr:IsA("ProximityPrompt") then
									table.insert(placePrompts, { prompt = pr, slotModel = sm, factory = factory, slot = slot, plot = plot })
								end
							end
						end
					end
				end
			end
		end
	end

	local function refreshPlacePrompts(rosterTbl: any)
		if #placePrompts == 0 then collectPlacePrompts() end
		local uid = player.UserId
		local holdingPet = type(rosterTbl.held) == "table" and rosterTbl.held.kind == "pet"
		for _, it in ipairs(placePrompts) do
			local want = false
			if holdingPet and it.prompt and it.prompt.Parent then
				local owner = it.plot:GetAttribute("OwnerUserId")
				if owner == uid then
					local open = it.slotModel and it.slotModel:GetAttribute("SlotOpen") == true
					if open then
						local bySlot = rosterTbl[it.factory]
						local occupied = type(bySlot) == "table" and (bySlot[it.slot] ~= nil or bySlot[tostring(it.slot)] ~= nil)
						want = not occupied
					end
				end
			end
			if it.prompt and it.prompt.Parent and it.prompt.Enabled ~= want then
				it.prompt.Enabled = want
			end
		end
	end

	-- ЛКМ (или тап) в мире с яйцом в руках — открыть яйцо
	local lastOpenClick = 0
	UserInputService.InputBegan:Connect(function(input, gp)
		if gp then return end
		if input.UserInputType ~= Enum.UserInputType.MouseButton1 and input.UserInputType ~= Enum.UserInputType.Touch then return end
		if hatchGui.Enabled then return end
		if os.clock() - lastOpenClick < 0.6 then return end
		local rosterTbl = getRoster()
		local held = rosterTbl.held
		if type(held) == "table" and held.kind == "egg" then
			lastOpenClick = os.clock()
			kioskEvent:FireServer("openEgg")
		end
	end)

	-- общая подсказка/состояние рук: обновляется в общем цикле
	local function refreshHeldUi(rosterTbl: any)
		local held = rosterTbl.held
		local bonus = tonumber(rosterTbl.bonus) or 0
		if type(held) == "table" and held.kind == "egg" then
			local eggInfo = findEggByRarity(held.rarity)
			local col = (eggInfo and eggInfo.color) or GOLD
			heldHint.TextColor3 = col
			heldHint.Text = string.format("В руках: яйцо «%s» (%s) · ЛКМ — открыть", tostring(eggInfo and eggInfo.name or "?"), tostring(held.rarity))
			heldHint.Visible = true
		elseif type(held) == "table" and held.kind == "pet" and type(held.pet) == "table" then
			local p = held.pet
			local rar = RAR[p.r] or RAR.Common
			heldHint.TextColor3 = rar.color
			heldHint.Text = string.format("В руках: %s «%s» [%s] %d%% · подойдите к свободному месту и нажмите E",
				tostring(p.name), petTitle(p), tostring(p.r), math.floor(petPct(p, bonus) + 0.5))
			heldHint.Visible = true
		else
			heldHint.Visible = false
		end
		local eggCount = 0
		if type(rosterTbl.eggs) == "table" then
			for _, n in pairs(rosterTbl.eggs) do eggCount += math.floor(tonumber(n) or 0) end
		end
		local bagCount = type(rosterTbl.bag) == "table" and #rosterTbl.bag or 0
		bagToggle.Text = string.format("РЮКЗАК [I] · %d", eggCount + bagCount)
	end

	kioskEvent.OnClientEvent:Connect(function(kind, payload)
		if kind == "toast" and type(payload) == "table" then
			showToast(tostring(payload.text or ""), payload.ok and payload.rarity or nil)
		elseif kind == "openSell" then
			sellGui.Enabled = true
			lastSig = ""
			refresh()
		elseif kind == "hatched" then
			showHatch(payload)
		end
	end)

	-- общий цикл: ростер → 3D-предмет в руках, подсказка, PlacePrompt-ы, списки
	task.spawn(function()
		while true do
			task.wait(0.25)
			local rosterTbl = getRoster()
			updateHeldVisual(rosterTbl.held)
			refreshHeldUi(rosterTbl)
			refreshPlacePrompts(rosterTbl)
			if bagPanel.Visible then refreshBag(rosterTbl) end
			if eggGui.Enabled then refreshEggMenu(false) end
			if sellGui.Enabled then refresh() end
		end
	end)

	-- меню яиц открывается само при подходе к прилавку с яйцами (EggMenuPoint)
	local eggMenuPoint: BasePart? = nil
	local function findEggMenuPoint(): BasePart?
		if eggMenuPoint and eggMenuPoint.Parent then return eggMenuPoint end
		local map = workspace:FindFirstChild("Map")
		local hub = map and map:FindFirstChild("Hub")
		local tent = hub and hub:FindFirstChild("Tent_Eggs")
		local p = tent and tent:FindFirstChild("EggMenuPoint", true)
		if p and p:IsA("BasePart") then
			eggMenuPoint = p
			return p
		end
		return nil
	end
	local EGG_MENU_SHOW, EGG_MENU_HIDE = 9.5, 13.0

	task.spawn(function()
		while true do
			task.wait(0.25)
			local char = player.Character
			local hrp = char and char:FindFirstChild("HumanoidRootPart")
			local point = findEggMenuPoint()
			local dist = math.huge
			if hrp and point then
				dist = (hrp.Position - point.Position).Magnitude
			end
			if dist <= EGG_MENU_SHOW then
				-- ручное закрытие (X) держит меню скрытым, пока игрок не отойдёт
				if not eggMenu.suppressed then eggMenuShow() end
			elseif dist >= EGG_MENU_HIDE then
				eggMenu.suppressed = false
				eggMenuHide()
			end
		end
	end)
end

task.spawn(function()
	for _ = 1, 20 do
		if PETCFG then break end
		task.wait(0.5)
	end
	kioskBuildUI()
end)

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
