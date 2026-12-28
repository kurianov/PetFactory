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

-- v8.33: множитель бустов магазина по ростера (сроки boosts = unix-время).
local function boostMultOf(pets: any): number
	local mult = 1
	local boosts = type(pets) == "table" and pets.boosts or nil
	if type(boosts) == "table" then
		local now = os.time()
		local shop = (PETMAP and PETMAP.Shop) or {}
		local rb, vb = shop.ResearchBoost, shop.VipBoost
		if rb and (tonumber(boosts.research) or 0) > now then mult += tonumber(rb.mult) or 0 end
		if vb and (tonumber(boosts.vip) or 0) > now then mult += tonumber(vb.mult) or 0 end
	end
	return mult
end

local function buildPetModel(ownerUserId: number, factory: string, slot: number,
	pet: any, pad: BasePart, plot: Model, bonusPct: number?, boostMult: number?)
	local spDef = findSpecies(factory, pet.sp)
	if not spDef then return nil end
	local rar = PETCFG.Rarities[pet.r] or PETCFG.Rarities.Common
	local lvl = math.clamp(math.floor(tonumber(pet.lvl) or 1), 1, PETCFG.MaxLevel)
	local order = PETCFG.RarityOrder or { "Common" }
	local stage = math.clamp(math.floor(tonumber(rar.stage) or 0), 0, math.max(#order - 1, 0))
	local title = (spDef.evolve and spDef.evolve[stage + 1]) or spDef.ru or "Питомец"
	local bonus = math.clamp(tonumber(bonusPct) or 0, 0, PETCFG.ResearchBonusMaxPct or 0)
	local dnaBonus = math.clamp(tonumber(pet.bonus) or 0, 0, PETCFG.DnaUpgradeBonusPct or 10)
	local pct = ((spDef.basePct or 0) + (PETCFG.RarityBonusPct or 10) * stage + bonus + dnaBonus)
		* (1 + (PETCFG.LevelGain or 0.1) * (lvl - 1)) * (tonumber(boostMult) or 1)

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
	-- v8.34: сезонный (лимитированный) питомец — золотое гало и звёзды вокруг
	if pet.season then
		local star = Color3.fromHex("#FFE98A")
		stagePart("SeasonHalo", Enum.PartType.Cylinder, Vector3.new(0.16, 1.5, 1.5), star, Enum.Material.Neon, 0.1,
			CFrame.new(0, 2.0, 0) * CFrame.Angles(0, 0, math.rad(90)))
		for i = 1, 5 do
			local a = (i - 1) / 5 * math.pi * 2
			stagePart("SeasonStar", Enum.PartType.Ball, Vector3.new(0.26, 0.26, 0.26), star, Enum.Material.Neon, 0.05,
				CFrame.new(math.cos(a) * 1.05, 1.5 + 0.28 * math.sin(a * 2), math.sin(a) * 1.05))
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
	local mult = boostMultOf(pets)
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
			local sig = pet and string.format("%s|%s|%s|%s|%s|%s|%s|%s",
				tostring(pet.name), tostring(pet.sp), tostring(pet.r), tostring(pet.lvl), tostring(bonus),
				tostring(pet.bonus), tostring(mult), tostring(pet.r)) or ""
			if pet and (not existing or builtSig[key] ~= sig) then
				if existing then
					petModels[existing] = nil
					existing:Destroy()
					builtByKey[key] = nil
				end
				local pad, plot = anchorFor(userId, factory, slot)
				if pad and plot then
					local model = buildPetModel(userId, factory, slot, pet, pad, plot, bonus, mult)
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
--  7b. КИОСК v8.29: меню яиц у прилавка, инвентарь, БЫСТРОЕ МЕНЮ (1…9, 0),
--      проработанное 3D-яйцо в руках, открытие по ЛКМ с 3D-расколом
--      скорлупы (модели яиц из общего рецепта MapConfig.EggRecipe),
--      установка питомца по E на свободное место, витрина скупки.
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
	-- v8.29: общий рецепт проработанных моделей яиц (MapBuilder.EggRecipe)
	local EggKit = nil
	pcall(function() EggKit = require(PetReplicatedStorage.Shared.MapBuilder) end)

	-- своё быстрое меню на цифрах 1…9, 0: штатный рюкзак Roblox не нужен
	pcall(function()
		game:GetService("StarterGui"):SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false)
	end)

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
	local RAR = PETCFG.Rarities or {}
	local ORDER = PETCFG.RarityOrder or { "Common" }
	local COINS_PER_PCT = (PETMAP.Vault and PETMAP.Vault.CoinsPerPctPerSec) or 0
	-- v8.34: сезонное яйцо (индекс #EGGS + 1): продаётся, пока сезон активен
	local SEASON = PETMAP.Season or {}
	local function seasonWindow(): (boolean, number)
		local startT = tonumber(SEASON.Start) or 0
		local days = tonumber(SEASON.Days) or 0
		local now = os.time()
		if startT <= 0 or days <= 0 then return false, 0 end
		local ends = startT + days * 86400
		if now < startT or now >= ends then return false, 0 end
		return true, math.max(0, math.ceil((ends - now) / 86400))
	end
	-- v8.35: сезонное яйцо всегда есть в списке (индекс #EGGS + 1), даже после
	-- окончания сезона — чтобы купленные яйца в инвентаре/быстром меню были видны;
	-- active = сезон идёт (только тогда показываем строку «Купить»).
	local function seasonEgg(): any?
		if (tonumber(SEASON.Number) or 0) <= 0 then return nil end
		local active, leftDays = seasonWindow()
		local ends = (tonumber(SEASON.Start) or 0) + (tonumber(SEASON.Days) or 0) * 86400
		return { id = "Season1", name = SEASON.EggName or "Сезонное яйцо", rarity = "Season1", price = tonumber(SEASON.Price) or 75000,
			color = SEASON.Color or Color3.fromHex("#FFD24A"), desc = SEASON.EggDesc or "лимитированный питомец сезона",
			season = true, active = active, seasonNumber = math.floor(tonumber(SEASON.Number) or 1), leftDays = leftDays, endsAt = ends }
	end
	local EGGS = {}
	for _, e in ipairs((PETMAP.Thresholds and PETMAP.Thresholds.Eggs) or {}) do table.insert(EGGS, e) end
	do
		local se = seasonEgg()
		if se then table.insert(EGGS, se) end
	end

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

	-- v8.33: множитель бустов магазина из ростера (boosts = unix-время окончания).
	local function rosterMult(rosterTbl: any): number
		local mult = 1
		local boosts = type(rosterTbl) == "table" and rosterTbl.boosts or nil
		if type(boosts) == "table" then
			local now = os.time()
			local shop = PETMAP.Shop or {}
			local rb, vb = shop.ResearchBoost, shop.VipBoost
			if rb and (tonumber(boosts.research) or 0) > now then mult += tonumber(rb.mult) or 0 end
			if vb and (tonumber(boosts.vip) or 0) > now then mult += tonumber(vb.mult) or 0 end
		end
		return mult
	end

	-- Производительность питомца, % (v8.33):
	--   (база + 10×ступень + бонус исследований + бонус ДНК-улучшения) × (1 + 0.10×(ур−1)) × бусты магазина.
	local function petPct(pet: any, bonus: number, mult: number?): number
		local patron = findPatron(pet.sp)
		local rar = RAR[pet.r] or RAR.Common
		local stage = math.clamp(math.floor(tonumber(rar and rar.stage) or 0), 0, math.max(#ORDER - 1, 0))
		local lvl = math.clamp(math.floor(tonumber(pet.lvl) or 1), 1, PETCFG.MaxLevel)
		local dnaBonus = math.clamp(tonumber(pet.bonus) or 0, 0, PETCFG.DnaUpgradeBonusPct or 10)
		local basePct = ((patron and patron.basePct) or 0) + (PETCFG.RarityBonusPct or 10) * stage + (bonus or 0) + dnaBonus
		return basePct * (1 + (PETCFG.LevelGain or 0.1) * (lvl - 1)) * (tonumber(mult) or 1)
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
		local mult = rosterMult(rosterTbl)
		local pctSum = 0
		local bySlot = type(rosterTbl) == "table" and rosterTbl.Money or nil
		if type(bySlot) == "table" then
			for _, pet in pairs(bySlot) do
				if type(pet) == "table" then pctSum += petPct(pet, bonus, mult) end
			end
		end
		-- v8.34: бонус полноты коллекции (музей) — как на сервере
		local colBonus = tonumber(rosterTbl and rosterTbl.collectionBonus) or 0
		return pctSum * COINS_PER_PCT * (1 + colBonus), pctSum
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
		return h
	end

	-- ═══════════════════════════════════════════════════════════
	--  МОДЕЛИ ЯИЦ (v8.29): общий рецепт MapConfig.EggRecipe → детали.
	--  Витрина киоска строится сервером из того же рецепта; здесь —
	--  проработанное яйцо в руках и 3D-раскол скорлупы при открытии.
	-- ═══════════════════════════════════════════════════════════
	local function buildEggModel(kind: string, half: string, withCracks: boolean, parent: Instance, hideCracks: boolean?): Model
		local model = Instance.new("Model")
		model.Name = "EggModel_" .. tostring(kind)
		local function add(shape, name, pos, size, color, material, opts)
			opts = opts or {}
			local p = Instance.new("Part")
			p.Name = name
			p.Anchored = true
			p.CanCollide = false
			p.CanQuery = false
			p.CanTouch = false
			p.CastShadow = false
			p.Color = color
			p.Material = material or Enum.Material.SmoothPlastic
			p.TopSurface = Enum.SurfaceType.Smooth
			p.BottomSurface = Enum.SurfaceType.Smooth
			local rot = opts.rot or CFrame.new()
			-- v8.32: яйцо менее вытянутое — высота сжата к центру (y=1.5) в 0.8 раза
			-- (высота/ширина ≈ 1.24 вместо 1.56); центр и линия раскола не сдвигаются
			local SQUASH = 0.8
			local py = 1.5 + (pos.Y - 1.5) * SQUASH
			if shape == "ball" then
				p.Shape = Enum.PartType.Ball
				p.Size = Vector3.new(size.X, size.Y * SQUASH, size.Z)
				p.CFrame = CFrame.new(pos.X, py, pos.Z) * rot
			elseif shape == "cyl" then
				p.Shape = Enum.PartType.Cylinder
				-- X — высота (ось цилиндра), Y/Z — диаметр
				p.Size = Vector3.new(size.X * SQUASH, size.Y, size.Z)
				p.CFrame = CFrame.new(pos.X, py, pos.Z) * rot * CFrame.Angles(0, 0, math.rad(90))
			else
				p.Shape = Enum.PartType.Block
				p.Size = Vector3.new(size.X, size.Y * SQUASH, size.Z)
				p.CFrame = CFrame.new(pos.X, py, pos.Z) * rot
			end
			p.Transparency = opts.transparency or 0
			if opts.crack then
				p:SetAttribute("CrackGroup", opts.crack)
				if hideCracks then p.Transparency = 1 end
			end
			p.Parent = model
			return p
		end
		if EggKit then EggKit.EggRecipe(kind, half, add, withCracks) end
		model.WorldPivot = CFrame.new(0, 1.5, 0)
		model.Parent = parent
		return model
	end

	-- ═══════════════════════════════════════════════════════════
	--  v8.32: ПРЕВЬЮ ВНЕШНЕГО ВИДА В ИНВЕНТАРЕ И ОКНЕ ВЫЛУПЛЕНИЯ.
	--  ViewportFrame + WorldModel; модели те же, что в мире: питомец —
	--  тело, глаза, детали вида (addPatronFeatures), аура/корона/крылья
	--  ступени; яйцо — та же модель из рецепта EggRecipe.
	-- ═══════════════════════════════════════════════════════════
	local function buildPetLook(pet: any): Model?
		local patron = type(pet) == "table" and findPatron(pet.sp) or nil
		if not patron then return nil end
		local rar = RAR[pet.r] or RAR.Common
		local order = PETCFG.RarityOrder or { "Common" }
		local stage = math.clamp(math.floor(tonumber(rar and rar.stage) or 0), 0, math.max(#order - 1, 0))
		local model = Instance.new("Model")
		model.Name = "PetLook"
		local body = Instance.new("Part")
		body.Name = "Body"
		body.Shape = Enum.PartType.Ball
		body.Size = Vector3.new(2.2, 2.2, 2.2)
		body.Color = patron.body
		body.Material = Enum.Material.SmoothPlastic
		body.Anchored = true
		body.CanCollide = false
		body.CanQuery = false
		body.CanTouch = false
		body.CastShadow = false
		body.CFrame = CFrame.new()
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
			eye.CastShadow = false
			eye.CFrame = body.CFrame * CFrame.new(sx, 0.25, -1.0)
			eye.Parent = model
		end
		addPatronFeatures(model, body, patron)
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
			stagePart("Aura", Enum.PartType.Ball, Vector3.new(auraD, auraD, auraD), rar.color, Enum.Material.Neon, 0.86, CFrame.new(0, 0, 0))
		end
		if stage >= 3 then
			local cy = (CROWN_Y[patron.shape] or 1.42)
			local gold = Color3.fromHex("#FFD24A")
			stagePart("Crown", Enum.PartType.Cylinder, Vector3.new(0.3, 0.95, 0.95), gold, Enum.Material.Metal, 0, CFrame.new(0, cy, 0) * CFrame.Angles(0, 0, math.rad(90)))
			stagePart("CrownSpike", Enum.PartType.Ball, Vector3.new(0.24, 0.24, 0.24), gold, Enum.Material.Neon, 0, CFrame.new(0, cy + 0.28, 0))
			stagePart("CrownGem", Enum.PartType.Ball, Vector3.new(0.22, 0.22, 0.22), rar.color, Enum.Material.Neon, 0, CFrame.new(0, cy + 0.02, -0.42))
		end
		if stage >= 4 then
			for _, sx in ipairs({ -1, 1 }) do
				stagePart("Wing", Enum.PartType.Block, Vector3.new(1.15, 0.55, 0.26), rar.color, Enum.Material.Neon, 0.2, CFrame.new(sx * 1.28, 0.52, 0.5) * CFrame.Angles(0, 0, math.rad(sx * 28)))
			end
		end
		-- v8.34: сезонный питомец — золотое гало и звёзды (как в мире)
		if pet.season then
			local star = Color3.fromHex("#FFE98A")
			stagePart("SeasonHalo", Enum.PartType.Cylinder, Vector3.new(0.16, 1.5, 1.5), star, Enum.Material.Neon, 0.1, CFrame.new(0, 2.0, 0) * CFrame.Angles(0, 0, math.rad(90)))
			for i = 1, 5 do
				local a = (i - 1) / 5 * math.pi * 2
				stagePart("SeasonStar", Enum.PartType.Ball, Vector3.new(0.26, 0.26, 0.26), star, Enum.Material.Neon, 0.05, CFrame.new(math.cos(a) * 1.05, 1.5 + 0.28 * math.sin(a * 2), math.sin(a) * 1.05))
			end
		end
		model.WorldPivot = CFrame.new(0, 0, 0)
		return model
	end

	-- ViewportFrame с моделью: kind = "pet" (data — питомец) или "egg" (data — ступень/rarity)
	local function makePreview(kind: string, data: any, sizePx: number, parent: Instance, pos: UDim2): ViewportFrame
		local vp = Instance.new("ViewportFrame")
		vp.Name = "Preview"
		vp.Position = pos
		vp.Size = UDim2.fromOffset(sizePx, sizePx)
		vp.BackgroundColor3 = Color3.fromHex("#10141F")
		vp.BackgroundTransparency = 0.25
		vp.BorderSizePixel = 0
		vp.Ambient = Color3.fromRGB(190, 190, 205)
		vp.LightColor = Color3.fromRGB(255, 250, 240)
		vp.LightDirection = Vector3.new(0.35, -0.9, -0.8)
		vp.Parent = parent
		addCorner(vp, 9)
		local world = Instance.new("WorldModel")
		world.Name = "World"
		world.Parent = vp
		local cam = Instance.new("Camera")
		cam.FieldOfView = 38
		cam.Parent = vp
		vp.CurrentCamera = cam
		if kind == "pet" then
			local look = buildPetLook(data)
			if look then
				look.Parent = world
				cam.CFrame = CFrame.lookAt(Vector3.new(0, 0.75, -7.8), Vector3.new(0, 0.55, 0))
			end
		else
			-- v8.34: сезонное яйцо (Season1) рисуем золотым яйцом ступени VIP
			buildEggModel(if data == "Season1" then "Vip" else data, "full", false, world)
			cam.CFrame = CFrame.lookAt(Vector3.new(0, 1.65, -5.4), Vector3.new(0, 1.55, 0))
		end
		return vp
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

	local eggMenu = { lastSig = "" }

	local function buildEggMenuRows(rosterTbl: any, coins: number)
		clearChildren(eggScroll)
		-- 1) яйца в продаже
		listHeader(eggScroll, 0, "ЯЙЦА В ПРОДАЖЕ — КУПИТЕ, ПОТОМ ВОЗЬМИТЕ В ИНВЕНТАРЕ (1…0)")
		for i, egg in ipairs(EGGS) do
			-- v8.35: завершённый сезон не продаётся (в инвентаре яйцо остаётся видно ниже)
			if not (egg.season and not egg.active) then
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
				Enum.Font.FredokaOne, if egg.season then Color3.fromHex("#FFD24A") else rar.color)
			-- v8.34: сезонное яйцо — «Звёздное яйцо · СЕЗОН 1 · осталось N дн.»
			nameLbl.Text = if egg.season then string.format("%s · СЕЗОН %d · осталось %d дн.", tostring(egg.name), egg.seasonNumber or 1, egg.leftDays or 0)
				else string.format("%s · %s", tostring(egg.name), tostring(egg.rarity))
			local subLbl = newLabel(row, "Sub", UDim2.new(0, 20, 0, 32), UDim2.new(1, -182, 0, 22),
				Enum.Font.Gotham, if can then MUTED else Color3.fromHex("#FF8A8A"))
			subLbl.Text = if egg.season then string.format("%s — %s", tostring(egg.desc or ""), if can then "хватает монет" else "не хватает монет")
				else string.format("%s — %s", tostring(egg.desc or ""), if can then "хватает монет" else "не хватает монет")
			local buyBtn = newButton(row, "Buy", UDim2.new(1, -10, 0.5, 0), UDim2.fromOffset(146, 44),
				Vector2.new(1, 0.5), if can then GOLD else GREY, DARK, string.format("Купить\n%s $", fmt(price)))
			local idx = i
			buyBtn.Activated:Connect(function()
				kioskEvent:FireServer("buyEgg", idx)
			end)
			end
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
				subLbl.Text = if egg.season then string.format("сезон %d%s: питомец ступени %s (шанс Mythical %d%%)", egg.seasonNumber or 1, if egg.active then "" else " (завершён)", tostring(SEASON.Rarity or "Legendary"), math.floor((tonumber(SEASON.MythicalChance) or 0) * 100 + 0.5))
					else string.format("вылупится питомец ступени %s", tostring(rar and egg.rarity or "?"))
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
			hint.Text = "Яиц в инвентаре нет — купите яйцо выше (оно появится в рюкзаке и в быстром меню 1…0)."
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
	bagHintTop.Text = "Яйцо: «Взять» → ЛКМ откроет в руках · Питомец: «Взять» → E у свободного места · «Спутник» — летает рядом · клавиши 1…0"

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
		local mult = rosterMult(rosterTbl)
		local sigParts = { type(held) == "table" and (tostring(held.kind) .. ":" .. tostring(held.rarity or (held.pet and held.pet.id))) or "none",
			tostring(bonus) .. ":" .. tostring(mult), "comp:" .. tostring(rosterTbl.companion) }
		for _, egg in ipairs(EGGS) do
			table.insert(sigParts, tostring(egg.rarity) .. "=" .. tostring(eggs[egg.rarity] or 0))
		end
		for _, p in ipairs(bag) do
			table.insert(sigParts, string.format("%s:%s:%s:%s:%s", tostring(p.id), tostring(p.sp), tostring(p.r), tostring(p.lvl), tostring(p.bonus)))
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
		local heldName, heldSub, heldColor = "— ничего —", "Возьмите яйцо или питомца ниже (или клавишей 1…0)", GREY
		if type(held) == "table" and held.kind == "egg" then
			local eggInfo = findEggByRarity(held.rarity)
			heldColor = (eggInfo and eggInfo.color) or GOLD
			heldName = string.format("Яйцо «%s» (%s)", tostring(eggInfo and eggInfo.name or "?"), tostring(held.rarity))
			heldSub = "ЛКМ — открыть: яйцо трясётся, скорлупа трескается и лопается"
		elseif type(held) == "table" and held.kind == "pet" and type(held.pet) == "table" then
			local p = held.pet
			local rar = RAR[p.r] or RAR.Common
			heldColor = rar.color
			heldName = string.format("%s · Ур.%d", tostring(p.name), math.floor(tonumber(p.lvl) or 1))
			heldSub = string.format("«%s» · %s · %d%% · подойдите к свободному месту и нажмите E",
				petTitle(p), tostring(p.r), math.floor(petPct(p, bonus, mult) + 0.5))
		end
		newStripe(hRow, heldColor)
		-- v8.32: внешний вид предмета в руках (питомец или яйцо)
		if type(held) == "table" then
			if held.kind == "pet" and type(held.pet) == "table" then
				makePreview("pet", held.pet, 50, hRow, UDim2.new(0, 15, 0, 5))
			elseif held.kind == "egg" then
				makePreview("egg", held.rarity, 50, hRow, UDim2.new(0, 15, 0, 5))
			end
		end
		local hName = newLabel(hRow, "Name", UDim2.new(0, 74, 0, 5), UDim2.new(1, -204, 0, 26), Enum.Font.FredokaOne, heldColor)
		hName.Text = heldName
		local hSub = newLabel(hRow, "Sub", UDim2.new(0, 74, 0, 32), UDim2.new(1, -204, 0, 22), Enum.Font.Gotham, MUTED)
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
				makePreview("egg", egg.rarity, 46, row, UDim2.new(0, 16, 0, 4))
				local nameLbl = newLabel(row, "Name", UDim2.new(0, 68, 0, 4), UDim2.new(1, -198, 0, 26), Enum.Font.FredokaOne, egg.color)
				nameLbl.Text = string.format("Яйцо «%s» ×%d", tostring(egg.name), count)
				local subLbl = newLabel(row, "Sub", UDim2.new(0, 68, 0, 29), UDim2.new(1, -198, 0, 20), Enum.Font.Gotham, MUTED)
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
				-- v8.32: внешний вид животного (модель питомца в ViewportFrame)
				local isCompanion = rosterTbl.companion == p.id
				if isCompanion then
					row.BackgroundColor3 = Color3.fromHex("#2B3A5E")
					row.BackgroundTransparency = 0.05
				end
				makePreview("pet", p, 50, row, UDim2.new(0, 15, 0, 4))
				local nameLbl = newLabel(row, "Name", UDim2.new(0, 72, 0, 4), UDim2.new(1, -290, 0, 24), Enum.Font.FredokaOne, rar.color)
				nameLbl.Text = string.format("%s · Ур.%d%s", tostring(p.name), math.floor(tonumber(p.lvl) or 1), if p.season then " ★" else "")
				local subLbl = newLabel(row, "Sub", UDim2.new(0, 72, 0, 28), UDim2.new(1, -290, 0, 24), Enum.Font.Gotham, if isCompanion then GREEN else MUTED)
				subLbl.Text = if isCompanion then string.format("СПУТНИК · «%s» · %d%%", petTitle(p), math.floor(petPct(p, bonus, mult) + 0.5))
					else string.format("«%s» · %s · %d%%", petTitle(p), tostring(p.r), math.floor(petPct(p, bonus, mult) + 0.5))
				-- v8.34: «Спутник» — питомец летает рядом и собирает пылинки (+монеты/ДНК)
				local compBtn = newButton(row, "Companion", UDim2.new(1, -106, 0.5, 0), UDim2.fromOffset(98, 38),
					Vector2.new(1, 0.5), if isCompanion then GOLD else Color3.fromHex("#5C7CFF"), if isCompanion then DARK else Color3.fromHex("#FFFFFF"),
					if isCompanion then "Снять" else "Спутник")
				local pid = p.id
				compBtn.Activated:Connect(function()
					kioskEvent:FireServer("setCompanion", if isCompanion then 0 else pid)
				end)
				local btn = newButton(row, "Take", UDim2.new(1, -8, 0.5, 0), UDim2.fromOffset(92, 38),
					Vector2.new(1, 0.5), GREEN, DARK, "Взять")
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
	heldHint.Position = UDim2.new(0.5, 0, 1, -178)
	heldHint.Size = UDim2.fromOffset(920, 42)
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
	--  2b) БЫСТРОЕ МЕНЮ (HOTBAR): яйца и питомцы на клавишах 1…9, 0.
	--  Цифра (или клик) берёт предмет в руки; повторное нажатие — убирает.
	-- ═══════════════════════════════════════════════════════════
	local hotbarGui = Instance.new("ScreenGui")
	hotbarGui.Name = "KioskHotbarGui"
	hotbarGui.ResetOnSpawn = false
	hotbarGui.IgnoreGuiInset = true
	hotbarGui.DisplayOrder = 54
	hotbarGui.Parent = pg

	local HOTBAR_N = math.clamp(math.floor(tonumber(PETMAP.Hotbar and PETMAP.Hotbar.Slots) or 10), 1, 10)
	local HOTBAR_W, HOTBAR_H, HOTBAR_GAP = 58, 64, 6
	local hotbarFrame = Instance.new("Frame")
	hotbarFrame.Name = "Bar"
	hotbarFrame.AnchorPoint = Vector2.new(0.5, 1)
	hotbarFrame.Position = UDim2.new(0.5, 0, 1, -96)
	hotbarFrame.Size = UDim2.fromOffset(HOTBAR_N * HOTBAR_W + (HOTBAR_N - 1) * HOTBAR_GAP + 12, HOTBAR_H + 8)
	hotbarFrame.BackgroundColor3 = DARK
	hotbarFrame.BackgroundTransparency = 0.25
	hotbarFrame.BorderSizePixel = 0
	hotbarFrame.Parent = hotbarGui
	addCorner(hotbarFrame, 14)

	local activateHotbar: (number) -> ()
	local hotbarSlots = {}
	for i = 1, HOTBAR_N do
		local btn = Instance.new("TextButton")
		btn.Name = "Slot_" .. i
		btn.Position = UDim2.fromOffset(6 + (i - 1) * (HOTBAR_W + HOTBAR_GAP), 4)
		btn.Size = UDim2.fromOffset(HOTBAR_W, HOTBAR_H)
		btn.BackgroundColor3 = ROW
		btn.BackgroundTransparency = 0.35
		btn.BorderSizePixel = 0
		btn.Text = ""
		btn.AutoButtonColor = true
		btn.Parent = hotbarFrame
		addCorner(btn, 10)
		local stroke = addStroke(btn, GREY, 2, 0.6)
		local keyLbl = newLabel(btn, "Key", UDim2.new(0, 5, 0, 2), UDim2.fromOffset(18, 16), Enum.Font.GothamBold, MUTED)
		keyLbl.TextWrapped = false
		keyLbl.Text = if i < 10 then tostring(i) else "0"
		local countLbl = newLabel(btn, "Count", UDim2.new(1, -28, 0, 2), UDim2.fromOffset(24, 16), Enum.Font.GothamBold, CREAM, Enum.TextXAlignment.Right)
		countLbl.TextWrapped = false
		local icon = Instance.new("Frame")
		icon.Name = "Icon"
		icon.AnchorPoint = Vector2.new(0.5, 0)
		icon.Position = UDim2.new(0.5, 0, 0, 19)
		icon.Size = UDim2.fromOffset(32, 26)
		icon.BackgroundColor3 = GREY
		icon.BackgroundTransparency = 0.45
		icon.BorderSizePixel = 0
		icon.Parent = btn
		addCorner(icon, 9)
		local iconTxt = newLabel(icon, "Letter", UDim2.new(0, 0, 0, 0), UDim2.fromScale(1, 1), Enum.Font.FredokaOne, CREAM, Enum.TextXAlignment.Center)
		iconTxt.TextWrapped = false
		local cap = newLabel(btn, "Caption", UDim2.new(0, 2, 1, -18), UDim2.new(1, -4, 0, 16), Enum.Font.Gotham, MUTED, Enum.TextXAlignment.Center)
		cap.TextWrapped = false
		local idx = i
		btn.Activated:Connect(function()
			if activateHotbar then activateHotbar(idx) end
		end)
		hotbarSlots[i] = { btn = btn, stroke = stroke, key = keyLbl, count = countLbl, icon = icon, iconTxt = iconTxt, cap = cap }
	end

	local hotbarList = {}
	local hotbarLastSig = ""

	local function buildHotbarList(rosterTbl: any): { any }
		local list = {}
		local held = rosterTbl.held
		if type(held) == "table" and held.kind == "egg" then
			local eggInfo = findEggByRarity(held.rarity)
			table.insert(list, { kind = "egg", held = true, rarity = held.rarity, name = tostring(eggInfo and eggInfo.name or "?"), color = (eggInfo and eggInfo.color) or GOLD })
		elseif type(held) == "table" and held.kind == "pet" and type(held.pet) == "table" then
			local p = held.pet
			local rar = RAR[p.r] or RAR.Common
			table.insert(list, { kind = "pet", held = true, id = p.id, pet = p, color = rar.color })
		end
		local eggs = type(rosterTbl.eggs) == "table" and rosterTbl.eggs or {}
		for i, egg in ipairs(EGGS) do
			local count = math.floor(tonumber(eggs[egg.rarity]) or 0)
			if count > 0 then
				table.insert(list, { kind = "egg", eggIndex = i, rarity = egg.rarity, name = tostring(egg.name), color = egg.color, count = count })
			end
		end
		local bag = type(rosterTbl.bag) == "table" and rosterTbl.bag or {}
		for _, p in ipairs(bag) do
			if type(p) == "table" then
				local rar = RAR[p.r] or RAR.Common
				table.insert(list, { kind = "pet", id = p.id, pet = p, color = rar.color })
			end
		end
		return list
	end

	local function refreshHotbar(rosterTbl: any, json: string)
		hotbarList = buildHotbarList(rosterTbl)
		if json == hotbarLastSig then return end
		hotbarLastSig = json
		for i = 1, HOTBAR_N do
			local slot = hotbarSlots[i]
			local it = hotbarList[i]
			if not it then
				slot.btn.BackgroundColor3 = ROW
				slot.btn.BackgroundTransparency = 0.35
				slot.stroke.Color = GREY
				slot.stroke.Transparency = 0.6
				slot.stroke.Thickness = 2
				slot.count.Text = ""
				slot.icon.BackgroundColor3 = GREY
				slot.icon.BackgroundTransparency = 0.45
				slot.iconTxt.Text = ""
				slot.cap.Text = ""
			else
				slot.btn.BackgroundColor3 = if it.held then Color3.fromHex("#3A3050") else ROW
				slot.btn.BackgroundTransparency = if it.held then 0.02 else 0.1
				slot.stroke.Color = if it.held then GOLD else it.color
				slot.stroke.Transparency = if it.held then 0.05 else 0.3
				slot.stroke.Thickness = if it.held then 3 else 2
				slot.icon.BackgroundColor3 = it.color
				slot.icon.BackgroundTransparency = 0
				local caption, letter, countTxt
				if it.kind == "egg" then
					letter = "Я"
					caption = if it.held then "в руках" else it.name
					countTxt = if (it.count or 0) > 1 then "×" .. tostring(it.count) else ""
				else
					letter = string.sub(tostring(it.pet.name or "П"), 1, 1)
					caption = if it.held then "в руках" else string.sub(tostring(it.pet.name or "?"), 1, 7)
					countTxt = ""
				end
				slot.iconTxt.Text = letter
				slot.iconTxt.TextColor3 = if it.kind == "egg" then DARK else CREAM
				slot.count.Text = countTxt
				slot.cap.Text = caption
				slot.cap.TextColor3 = if it.held then GOLD else MUTED
			end
		end
	end

	activateHotbar = function(idx: number)
		local it = hotbarList[idx]
		if not it then return end
		if it.held then
			kioskEvent:FireServer("putBack")
		elseif it.kind == "egg" then
			kioskEvent:FireServer("takeEgg", it.eggIndex)
		elseif it.kind == "pet" then
			kioskEvent:FireServer("takePet", it.id)
		end
	end

	-- клавиши 1…9, 0 → слоты быстрого меню
	local HOTBAR_KEYS = {
		[Enum.KeyCode.One] = 1, [Enum.KeyCode.Two] = 2, [Enum.KeyCode.Three] = 3, [Enum.KeyCode.Four] = 4,
		[Enum.KeyCode.Five] = 5, [Enum.KeyCode.Six] = 6, [Enum.KeyCode.Seven] = 7, [Enum.KeyCode.Eight] = 8,
		[Enum.KeyCode.Nine] = 9, [Enum.KeyCode.Zero] = 10,
	}
	UserInputService.InputBegan:Connect(function(input, gp)
		if gp then return end
		local idx = HOTBAR_KEYS[input.KeyCode]
		if idx and idx <= HOTBAR_N then
			activateHotbar(idx)
		end
	end)

	-- ═══════════════════════════════════════════════════════════
	--  3) ОТКРЫТИЕ ЯЙЦА v8.31: многофазная 3D-анимация проработанного яйца
	--  (модель из рецепта MapBuilder.EggRecipe):
	--    Фаза 0 (0.55 с) — яйцо «выезжает» из тёплого кольца (подъём + наезд камеры,
	--                      растворение, орбита искр);
	--    Фаза 1 (1.5 с)  — тряска и нагрев: амплитуда растёт, кольцо пульсирует,
	--                      проявляется неоновая оболочка-свечение, вокруг летают искры;
	--    Фаза 2 (1.95 с) — трещины на 3D-скорлупе по очереди (4 группы): вспышка в
	--                      месте трещины, пыль из трещины, тряска всё сильнее;
	--    Фаза 3 (1.25 с) — РАСКОЛ: половинки Top/Bottom разлетаются с кувырком и
	--                      тают, внутри вспыхивает ядро-свет, 12 лучей, ударная
	--                      волна-диск, 24 осколка скорлупы, 14 цветных частиц узора,
	--                      вспышка и залп 46 искр; затем карточка питомца «выпрыгивает».
	--  Все детали эффектов — клиентские (в камере), серверный бюджет не растёт.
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
	hatchShade.BackgroundTransparency = 0.5
	hatchShade.BorderSizePixel = 0
	hatchShade.Parent = hatchGui

	local hatchHint = newLabel(hatchGui, "Hint", UDim2.new(0.5, 0, 0.74, 0), UDim2.fromOffset(760, 46),
		Enum.Font.FredokaOne, CREAM, Enum.TextXAlignment.Center)
	hatchHint.AnchorPoint = Vector2.new(0.5, 0.5)
	hatchHint.Position = UDim2.new(0.5, 0, 0.74, 0)
	hatchHint.BackgroundColor3 = DARK
	hatchHint.BackgroundTransparency = 0.15
	hatchHint.Text = "Яйцо трясётся…"
	addCorner(hatchHint, 12)
	local hatchHintStroke = addStroke(hatchHint, GOLD, 1.5, 0.3)

	-- карточка результата (после раскола скорлупы)
	local hatchCard = Instance.new("Frame")
	hatchCard.Name = "Card"
	hatchCard.AnchorPoint = Vector2.new(0.5, 0.5)
	hatchCard.Position = UDim2.fromScale(0.5, 0.5)
	hatchCard.Size = UDim2.fromOffset(580, 600)
	hatchCard.BackgroundColor3 = PANEL
	hatchCard.BorderSizePixel = 0
	hatchCard.Visible = false
	hatchCard.Parent = hatchGui
	addCorner(hatchCard, 22)
	local hatchStroke = addStroke(hatchCard, GOLD, 3, 0.05)
	local hatchCardScale = Instance.new("UIScale")
	hatchCardScale.Scale = 1
	hatchCardScale.Parent = hatchCard

	-- v8.32: окно питомца — внешний вид вылупившегося животного (ViewportFrame)
	local hTitle = newLabel(hatchCard, "Title", UDim2.new(0, 20, 0, 194), UDim2.new(1, -40, 0, 30),
		Enum.Font.FredokaOne, GOLD, Enum.TextXAlignment.Center)
	hTitle.Text = "ВЫЛУПИЛСЯ ПИТОМЕЦ!"
	local hName = newLabel(hatchCard, "Name", UDim2.new(0, 20, 0, 228), UDim2.new(1, -40, 0, 50),
		Enum.Font.FredokaOne, CREAM, Enum.TextXAlignment.Center)
	local hSub = newLabel(hatchCard, "Sub", UDim2.new(0, 20, 0, 280), UDim2.new(1, -40, 0, 32),
		Enum.Font.GothamBold, CREAM, Enum.TextXAlignment.Center)
	local hInfo = newLabel(hatchCard, "Info", UDim2.new(0, 20, 0, 314), UDim2.new(1, -40, 0, 26),
		Enum.Font.Gotham, MUTED, Enum.TextXAlignment.Center)
	local hPlace = newLabel(hatchCard, "Place", UDim2.new(0, 20, 0, 344), UDim2.new(1, -40, 0, 26),
		Enum.Font.GothamBold, Color3.fromHex("#FFE2A0"), Enum.TextXAlignment.Center)
	hPlace.Text = "Питомец добавлен в инвентарь"
	local hIncome = newLabel(hatchCard, "Income", UDim2.new(0, 20, 0, 374), UDim2.new(1, -40, 0, 26),
		Enum.Font.Gotham, GREEN, Enum.TextXAlignment.Center)
	hIncome.Text = "Возьмите его (клавиша I или быстрый слот 1…0) и поставьте на свободное место (E)"
	local hTake = newButton(hatchCard, "Take", UDim2.new(0.5, 0, 1, -70), UDim2.fromOffset(240, 50),
		Vector2.new(0.5, 0), GOLD, DARK, "В инвентарь!")

	-- состояние 3D-анимации (модели-половинки и эффекты в камере)
	local hatchToken = 0
	local hatchAnim = nil -- { container, cracks = {[g] = {parts}}, top, bottom }

	local function clearHatchAnim()
		if hatchAnim and hatchAnim.container then
			hatchAnim.container:Destroy()
		end
		hatchAnim = nil
	end

	hTake.Activated:Connect(function()
		hatchGui.Enabled = false
		clearHatchAnim()
	end)

	-- вспомогательная деталь эффекта (якорная, без коллизий, в камере)
	local function mkFx(parent: Instance, name: string, shape: Enum.PartType, size: Vector3, color: Color3,
		material: Enum.Material, transparency: number)
		local p = Instance.new("Part")
		p.Name = name
		p.Shape = shape
		p.Size = size
		p.Color = color
		p.Material = material
		p.Transparency = transparency
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.CastShadow = false
		p.TopSurface = Enum.SurfaceType.Smooth
		p.BottomSurface = Enum.SurfaceType.Smooth
		p.Parent = parent
		return p
	end

	local function showHatch(payload: any)
		if type(payload) ~= "table" then return end
		local pet = type(payload.pet) == "table" and payload.pet or {}
		local rarity = tostring(payload.rarity or pet.r or "Common")
		local rar = RAR[rarity] or RAR.Common
		local eggInfo = findEggByRarity(rarity)
		local eggColor = (eggInfo and eggInfo.color) or rar.color
		local eggLight = eggColor:Lerp(Color3.new(1, 1, 1), 0.45)
		local white = Color3.new(1, 1, 1)
		local gold = Color3.fromHex("#FFD24A")
		hatchToken += 1
		local token = hatchToken
		clearHatchAnim()

		-- тексты и оформление
		hatchStroke.Color = rar.color
		hatchHintStroke.Color = rar.color
		hatchCard.Visible = false
		hatchCardScale.Scale = 1
		hatchShade.Visible = true
		hatchShade.BackgroundTransparency = 0.55
		hatchHint.Visible = true
		hatchHint.TextColor3 = eggLight
		hatchHint.Text = string.format("Яйцо «%s» появляется…", tostring(payload.eggName or "Яйцо"))
		hName.TextColor3 = rar.color
		hName.Text = string.format("%s · Ур.%d%s", tostring(pet.name or "Питомец"), tonumber(pet.lvl) or 1, if pet.season then " ★" else "")
		hSub.Text = string.format("«%s»", tostring(pet.title or ""))
		hInfo.Text = string.format("%s · %d%% производительности", rarity, math.floor((tonumber(pet.pct) or 0) + 0.5))
		-- v8.32: внешний вид вылупившегося животного в окне карточки
		local oldLook = hatchCard:FindFirstChild("HatchLook")
		if oldLook then oldLook:Destroy() end
		-- v8.35: в превью карточки — сезонный (звёздный) вид, если питомец лимитированный
		local lookVp = makePreview("pet", { sp = pet.sp, r = rarity, season = pet.season }, 168, hatchCard, UDim2.new(0.5, -84, 0, 12))
		lookVp.Name = "HatchLook"
		hatchGui.Enabled = true

		local cam = workspace.CurrentCamera
		local container = Instance.new("Model")
		container.Name = "HatchEggAnim"
		container.Parent = cam
		local topHalf = buildEggModel(rarity, "top", true, container, true)
		local bottomHalf = buildEggModel(rarity, "bottom", true, container, true)
		local cracks = { {}, {}, {}, {} }
		local shellParts = {}
		for _, p in ipairs(container:GetDescendants()) do
			if p:IsA("BasePart") then
				table.insert(shellParts, p)
				local g = p:GetAttribute("CrackGroup")
				if type(g) == "number" and cracks[g] then table.insert(cracks[g], p) end
			end
		end
		container.WorldPivot = CFrame.new(0, 1.5, 0) -- центр яйца (локально y = 1.5)

		-- подсветка + эмиттер искр
		local lightPart = mkFx(container, "HatchLight", Enum.PartType.Ball, Vector3.new(0.2, 0.2, 0.2), white, Enum.Material.SmoothPlastic, 1)
		lightPart.CFrame = CFrame.new(0, 1.5, -2.4)
		local pl = Instance.new("PointLight")
		pl.Color = Color3.new(1, 0.96, 0.88)
		pl.Brightness = 1.35
		pl.Range = 10
		pl.Shadows = false
		pl.Parent = lightPart
		pcall(function()
			local pe = Instance.new("ParticleEmitter")
			pe.Color = ColorSequence.new(eggLight)
			pe.LightEmission = 1
			pe.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.16), NumberSequenceKeypoint.new(0.5, 0.1), NumberSequenceKeypoint.new(1, 0) })
			pe.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 1) })
			pe.Lifetime = NumberRange.new(0.5, 1.1)
			pe.Speed = NumberRange.new(1.2, 3.2)
			pe.SpreadAngle = Vector2.new(180, 180)
			pe.Rate = 12
			pe.Acceleration = Vector3.new(0, -1.2, 0)
			pe.Parent = lightPart
		end)

		-- орбита искр вокруг яйца
		local sparkles = {}
		for i = 1, 12 do
			local sp = mkFx(container, "Sparkle", Enum.PartType.Ball, Vector3.new(0.13, 0.13, 0.13), if i % 3 == 0 then white else eggLight, Enum.Material.Neon, 1)
			table.insert(sparkles, { part = sp, phase = i * 0.7, radius = 1.75 + (i % 4) * 0.22, speed = 2.2 + (i % 3) * 0.5, y = (i % 5 - 2) * 0.42 })
		end
		-- тепло-кольцо у основания яйца (пульсирует)
		local heatRing = mkFx(container, "HeatRing", Enum.PartType.Cylinder, Vector3.new(0.08, 2.3, 2.3), eggLight, Enum.Material.Neon, 0.4)
		heatRing.CFrame = CFrame.new(0, 0.05, 0) * CFrame.Angles(0, 0, math.rad(90))
		-- неоновая оболочка-свечение (проявляется к трещинам)
		local glowShell = mkFx(container, "GlowShell", Enum.PartType.Ball, Vector3.new(3.4, 3.9, 3.4), eggLight, Enum.Material.Neon, 1)
		glowShell.CFrame = CFrame.new(0, 1.5, 0)
		-- вспышка в месте трещины
		local crackGlow = mkFx(container, "CrackGlow", Enum.PartType.Ball, Vector3.new(0.5, 0.5, 0.5), Color3.fromHex("#FFF6D8"), Enum.Material.Neon, 1)
		crackGlow.CFrame = CFrame.new(0, 1.5, -0.9)
		-- ядро-свет, лучи, ударная волна, вспышка
		local core = mkFx(container, "Core", Enum.PartType.Ball, Vector3.new(0.5, 0.5, 0.5), Color3.fromHex("#FFF6D8"), Enum.Material.Neon, 1)
		core.CFrame = CFrame.new(0, 1.5, 0)
		local rays = {}
		for i = 1, 12 do
			local ray = mkFx(container, "Ray", Enum.PartType.Block, Vector3.new(0.12, 0.12, 1.7), if i % 2 == 0 then eggLight else white, Enum.Material.Neon, 1)
			table.insert(rays, { part = ray, angle = i * 30 + (i % 2) * 8, yOff = ((i % 3) - 1) * 0.55, speed = 3.0 + (i % 3) * 0.6 })
		end
		local shock = mkFx(container, "Shockwave", Enum.PartType.Cylinder, Vector3.new(0.06, 0.8, 0.8), eggLight, Enum.Material.Neon, 1)
		shock.CFrame = CFrame.new(0, 1.15, 0) * CFrame.Angles(0, 0, math.rad(90))
		local flash = mkFx(container, "Flash", Enum.PartType.Ball, Vector3.new(0.6, 0.6, 0.6), Color3.fromHex("#FFF6D8"), Enum.Material.Neon, 1)
		flash.CFrame = CFrame.new(0, 1.5, 0)
		-- осколки скорлупы (24) и цветные частицы узора (14)
		local shards = {}
		for i = 1, 24 do
			local a = i * 2.399963
			local yy = ((i * 0.37) % 1.0) * 1.9 - 0.95
			local rr = math.sqrt(math.max(0, 1 - (yy * yy) / 1.15))
			local off = Vector3.new(math.cos(a) * rr * 0.95, 1.5 + yy, math.sin(a) * rr * 0.95)
			local dir = Vector3.new(math.cos(a) * (0.6 + (i % 5) * 0.18), 0.35 + (i % 4) * 0.22, math.sin(a) * (0.6 + (i % 3) * 0.2)).Unit
			local sh = mkFx(container, "Shard", Enum.PartType.Block,
				Vector3.new(0.16 + (i % 3) * 0.08, 0.12 + (i % 2) * 0.07, 0.08 + (i % 4) * 0.02),
				if i % 4 == 0 then eggLight else eggColor:Lerp(Color3.new(0, 0, 0), 0.05 * (i % 3)), Enum.Material.SmoothPlastic, 1)
			sh.CFrame = CFrame.new(off)
			table.insert(shards, { part = sh, off = Vector3.new(off.X, off.Y - 1.5, off.Z), dir = dir, spin = Vector3.new((i % 5 - 2) * 4.2, (i % 3 - 1) * 3.4, (i % 4 - 1.5) * 4.6), dist = 2.0 + (i % 4) * 0.55 })
		end
		local gems = {}
		local gemCols = { gold, eggLight, white, eggColor:Lerp(gold, 0.5) }
		for i = 1, 14 do
			local a = i * 1.9
			local yy = ((i * 0.53) % 1.0) * 1.6 - 0.8
			local dir = Vector3.new(math.cos(a), 0.55 + (i % 3) * 0.3, math.sin(a)).Unit
			local gm = mkFx(container, "Gem", Enum.PartType.Ball, Vector3.new(0.16, 0.16, 0.16), gemCols[(i - 1) % #gemCols + 1], Enum.Material.Neon, 1)
			gm.CFrame = CFrame.new(math.cos(a) * 0.6, 1.5 + yy, math.sin(a) * 0.6)
			table.insert(gems, { part = gm, off = Vector3.new(math.cos(a) * 0.6, yy, math.sin(a) * 0.6), dir = dir, dist = 3.2 + (i % 3) * 0.7 })
		end
		-- пыль из трещин
		local dust = {}
		for i = 1, 20 do
			local d = mkFx(container, "Dust", Enum.PartType.Ball, Vector3.new(0.09, 0.09, 0.09), eggLight, Enum.Material.Neon, 1)
			d.CFrame = CFrame.new(0, 1.5, 0)
			table.insert(dust, { part = d, active = false, pos = Vector3.new(), vel = Vector3.new(), life = 0 })
		end
		hatchAnim = { container = container, cracks = cracks, top = topHalf, bottom = bottomHalf }

		-- позиция ЦЕНТРА яйца перед камерой (чуть выше центра экрана)
		local function baseCF(dist: number, yOff: number): CFrame
			return cam.CFrame * CFrame.new(0, yOff, -dist) * CFrame.Angles(0, math.pi, 0)
		end
		local function setShellAlpha(mul: number)
			for _, p in ipairs(shellParts) do
				if p:GetAttribute("CrackGroup") then
					p.Transparency = 1
				else
					p.Transparency = math.clamp(mul, 0, 1)
				end
			end
		end
		local function setSparkles(t: number, base: CFrame, alpha: number, radiusMul: number)
			for _, sp in ipairs(sparkles) do
				local a = sp.phase + t * sp.speed
				local r = sp.radius * radiusMul * (1 + 0.12 * math.sin(t * 3 + sp.phase))
				local y = sp.y + 0.22 * math.sin(t * 2.2 + sp.phase * 1.7)
				sp.part.CFrame = base * CFrame.new(math.cos(a) * r, y, math.sin(a) * r)
				sp.part.Transparency = alpha
			end
		end

		task.spawn(function()
			-- ── ФАЗА 0 (0.55 с): яйцо появляется — выезжает из тёплого кольца
			local t0 = os.clock()
			while hatchToken == token and hatchGui.Enabled and os.clock() - t0 < 0.55 do
				local u = math.clamp((os.clock() - t0) / 0.55, 0, 1)
				local e = 1 - (1 - u) ^ 3
				local B = baseCF(6.2 - 1.3 * e, 0.42 - 0.9 * (1 - e))
				container:PivotTo(B)
				setShellAlpha(0.85 * (1 - e))
				heatRing.Transparency = 0.62 - 0.2 * e
				local hr = 2.0 + 1.3 * e
				heatRing.Size = Vector3.new(0.08, hr, hr)
				heatRing.CFrame = B * CFrame.new(0, -1.45, 0) * CFrame.Angles(0, 0, math.rad(90))
				lightPart.CFrame = B * CFrame.new(0, 0, -2.4)
				setSparkles(os.clock(), B, 0.15 + 0.65 * (1 - e), 0.7 + 0.3 * e)
				task.wait(0.03)
			end
			if hatchToken ~= token then return end
			setShellAlpha(0)

			-- ── ФАЗА 1 (1.5 с): тряска и нагрев
			hatchHint.Text = string.format("Яйцо «%s» трясётся…", tostring(payload.eggName or "Яйцо"))
			local t1 = os.clock()
			local D1 = 1.5
			local heated = false
			while hatchToken == token and hatchGui.Enabled and os.clock() - t1 < D1 do
				local t = os.clock() - t1
				local u = math.clamp(t / D1, 0, 1)
				local amp = 2.5 + 6.5 * u
				local B = baseCF(4.9, 0.42) * CFrame.new(math.sin(t * 43) * amp * 0.012, 0, 0) * CFrame.Angles(0, 0, math.rad(math.sin(t * 34) * amp))
				container:PivotTo(B)
				heatRing.Transparency = 0.5 + 0.08 * math.sin(t * 14)
				local hr = 2.4 + 0.25 * math.sin(t * 14) + 0.25 * u
				heatRing.Size = Vector3.new(0.08, hr, hr)
				heatRing.CFrame = B * CFrame.new(0, -1.45, 0) * CFrame.Angles(0, 0, math.rad(90))
				glowShell.Transparency = 0.995 - 0.045 * u
				glowShell.CFrame = B
				lightPart.CFrame = B * CFrame.new(0, 0, -2.4)
				setSparkles(t + 0.55, B, 0.08, 1 + 0.15 * u)
				if not heated and t >= 0.7 then
					heated = true
					hatchHint.Text = "Яйцо нагревается…"
				end
				task.wait(0.03)
			end
			if hatchToken ~= token then return end

			-- ── ФАЗА 2 (1.95 с): трещины по очереди — вспышка, пыль, тряска сильнее
			local CRACK_TIMES = { 0.25, 0.75, 1.25, 1.7 }
			local CRACK_HINTS = { "Появилась первая трещина…", "Скорлупа трескается…", "Трещины всё шире!", "Сейчас лопнет!" }
			-- позиции трещин относительно центра яйца (передняя грань, −Z)
			local CRACK_POS = { Vector3.new(-0.3, 0.2, -0.92), Vector3.new(0.32, 0.52, -0.8), Vector3.new(0.0, -0.4, -0.9), Vector3.new(-0.02, 1.02, -0.42) }
			local t2 = os.clock()
			local D2 = 1.95
			local shown = { false, false, false, false }
			local crackGlowT = -1
			local crackGlowPos = Vector3.new()
			while hatchToken == token and hatchGui.Enabled and os.clock() - t2 < D2 do
				local t = os.clock() - t2
				local u = math.clamp(t / D2, 0, 1)
				local amp = 9 + 13 * u
				local B = baseCF(4.9, 0.42) * CFrame.new(math.sin(t * 46) * amp * 0.014, math.sin(t * 31) * amp * 0.006, 0) * CFrame.Angles(0, 0, math.rad(math.sin(t * 36) * amp))
				container:PivotTo(B)
				heatRing.Transparency = 0.46 + 0.08 * math.sin(t * 18)
				local hr = 2.65 + 0.25 * math.sin(t * 18) + 0.3 * u
				heatRing.Size = Vector3.new(0.08, hr, hr)
				heatRing.CFrame = B * CFrame.new(0, -1.45, 0) * CFrame.Angles(0, 0, math.rad(90))
				glowShell.Transparency = 0.95 - 0.09 * u - 0.02 * math.sin(t * 20)
				glowShell.CFrame = B
				lightPart.CFrame = B * CFrame.new(0, 0, -2.4)
				setSparkles(t + 2.05, B, 0.05, 1.1 + 0.2 * u)
				for i = 1, 4 do
					if not shown[i] and t >= CRACK_TIMES[i] then
						shown[i] = true
						for _, p in ipairs(cracks[i]) do p.Transparency = 0 end
						hatchHint.Text = CRACK_HINTS[i]
						crackGlowT = 0
						crackGlowPos = CRACK_POS[i]
						local spawned = 0
						for _, d in ipairs(dust) do
							if not d.active and spawned < 5 then
								spawned += 1
								d.active = true
								d.life = 0.55 + math.random() * 0.25
								d.pos = CRACK_POS[i] + Vector3.new((math.random() - 0.5) * 0.25, (math.random() - 0.5) * 0.3, 0)
								d.vel = Vector3.new((math.random() - 0.5) * 1.8, 0.4 + math.random() * 1.3, -0.5 - math.random() * 0.9)
								d.part.Position = Vector3.new(0, 0, 0)
							end
						end
						pcall(function()
							local fx = lightPart:FindFirstChildOfClass("ParticleEmitter")
							if fx then fx:Emit(10) end
						end)
					end
				end
				if crackGlowT >= 0 then
					crackGlowT += 0.03
					local gu = math.clamp(crackGlowT / 0.24, 0, 1)
					crackGlow.CFrame = B * CFrame.new(crackGlowPos)
					local gs = 0.4 + 0.9 * gu
					crackGlow.Size = Vector3.new(gs, gs, gs)
					crackGlow.Transparency = 0.05 + 0.95 * gu
					if gu >= 1 then
						crackGlowT = -1
						crackGlow.Transparency = 1
					end
				end
				for _, d in ipairs(dust) do
					if d.active then
						d.life -= 0.03
						if d.life <= 0 then
							d.active = false
							d.part.Transparency = 1
						else
							d.vel = d.vel + Vector3.new(0, -2.6 * 0.03, 0)
							d.pos = d.pos + d.vel * 0.03
							d.part.CFrame = B * CFrame.new(d.pos)
							d.part.Transparency = math.clamp(1 - d.life / 0.5, 0, 1) * 0.9 + 0.1
						end
					end
				end
				task.wait(0.03)
			end
			if hatchToken ~= token then return end
			for g = 1, 4 do
				for _, p in ipairs(cracks[g]) do p.Transparency = 0 end
			end
			crackGlow.Transparency = 1
			for _, d in ipairs(dust) do
				d.active = false
				d.part.Transparency = 1
			end
			hatchHint.Text = "Скорлупа лопается!"

			-- ── ФАЗА 3 (1.25 с): РАСКОЛ — половинки разлетаются, ядро-свет, лучи,
			--    ударная волна, 24 осколка, 14 цветных частиц узора, вспышка
			local baseNow = baseCF(4.9, 0.42)
			container:PivotTo(baseNow)
			topHalf.WorldPivot = baseNow
			bottomHalf.WorldPivot = baseNow
			lightPart.CFrame = baseNow * CFrame.new(0, 0, -2.4)
			local D3 = 1.25
			local t3 = os.clock()
			local emitted = false
			while hatchToken == token and hatchGui.Enabled and os.clock() - t3 < D3 do
				local t = os.clock() - t3
				local u = math.clamp(t / D3, 0, 1)
				local e = 1 - (1 - u) ^ 3
				-- половинки: верхняя вверх-назад с кувырком, нижняя вниз-в сторону
				topHalf:PivotTo(baseNow * CFrame.new(-1.15 * e, 2.0 * e, 0.9 * e) * CFrame.Angles(math.rad(-24 * e), math.rad(38 * e), math.rad(-74 * e)))
				bottomHalf:PivotTo(baseNow * CFrame.new(0.85 * e, -1.55 * e, 0.6 * e) * CFrame.Angles(math.rad(22 * e), math.rad(-28 * e), math.rad(44 * e)))
				local fade = math.clamp((u - 0.35) / 0.65, 0, 1)
				for _, m in ipairs({ topHalf, bottomHalf }) do
					for _, p in ipairs(m:GetChildren()) do
						if p:IsA("BasePart") then
							p.Transparency = if p:GetAttribute("CrackGroup") then fade else fade * 0.96
						end
					end
				end
				-- ядро-свет
				local cs = 0.5 + 2.5 * math.min(1, u * 2.2)
				core.Size = Vector3.new(cs, cs, cs)
				core.Transparency = math.clamp((u - 0.45) / 0.55, 0, 1) * 0.95 + 0.05
				core.CFrame = baseNow
				-- лучи из центра
				for _, r in ipairs(rays) do
					local ang = math.rad(r.angle)
					local len = r.speed * (0.6 + 1.6 * e)
					r.part.CFrame = baseNow * CFrame.Angles(0, ang, 0) * CFrame.new(0, r.yOff * (0.4 + e), -(0.5 + len * 0.5))
					r.part.Transparency = math.clamp(0.05 + 0.95 * u, 0, 1)
				end
				-- ударная волна (плоский диск расходится внизу)
				local sd = 0.8 + 10.5 * e
				shock.Size = Vector3.new(0.06, sd, sd)
				shock.CFrame = baseNow * CFrame.new(0, -0.35 - 0.5 * e, 0) * CFrame.Angles(0, 0, math.rad(90))
				shock.Transparency = math.clamp(0.15 + 0.85 * u, 0, 1)
				-- вспышка
				local fs = 0.6 + 5.4 * e
				flash.Size = Vector3.new(fs, fs, fs)
				flash.Transparency = math.clamp(0.03 + 1.05 * math.min(1, u * 2.0), 0, 1)
				-- осколки скорлупы
				for _, s in ipairs(shards) do
					local off = s.off * (1 + s.dist * e) + Vector3.new(0, s.dir.Y * s.dist * 0.9 * e - 2.6 * e * e, 0)
					s.part.CFrame = baseNow * CFrame.new(off) * CFrame.Angles(s.spin.X * e, s.spin.Y * e, s.spin.Z * e)
					s.part.Transparency = math.clamp((u - 0.4) / 0.6, 0, 1)
				end
				-- цветные частицы узора
				for _, gm in ipairs(gems) do
					local off = gm.off + gm.dir * (gm.dist * e) + Vector3.new(0, -1.8 * e * e, 0)
					local gs = 0.16 * (1 - 0.5 * u)
					gm.part.Size = Vector3.new(gs, gs, gs)
					gm.part.CFrame = baseNow * CFrame.new(off)
					gm.part.Transparency = math.clamp(u * 1.15, 0, 1)
				end
				-- тепло-кольцо и свечение гаснут
				heatRing.Transparency = math.clamp(0.1 + 0.9 * math.min(1, u * 1.8), 0, 1)
				glowShell.Transparency = math.clamp(0.62 + 0.38 * math.min(1, u * 1.6), 0, 1)
				glowShell.CFrame = baseNow
				-- искры-орбиты разлетаются
				for _, sp in ipairs(sparkles) do
					local a = sp.phase + (t3 + t) * sp.speed
					local r = sp.radius * (1.1 + 3.2 * e)
					sp.part.CFrame = baseNow * CFrame.new(math.cos(a) * r, sp.y * (1 + 2 * e), math.sin(a) * r)
					sp.part.Transparency = math.clamp(0.1 + 0.9 * u, 0, 1)
				end
				-- залп частиц в момент раскола
				if not emitted and u > 0.02 then
					emitted = true
					pcall(function()
						local fx = lightPart:FindFirstChildOfClass("ParticleEmitter")
						if fx then
							fx.Rate = 0
							fx.Speed = NumberRange.new(4, 8)
							fx.Lifetime = NumberRange.new(0.5, 1.0)
							fx.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.24), NumberSequenceKeypoint.new(0.4, 0.16), NumberSequenceKeypoint.new(1, 0) })
							fx:Emit(46)
						end
					end)
				end
				task.wait(0.03)
			end
			if hatchToken ~= token then return end
			clearHatchAnim()
			hatchHint.Visible = false
			hatchShade.BackgroundTransparency = 0.4
			-- карточка питомца «выпрыгивает» (easeOutBack)
			hatchCard.Visible = true
			hatchCardScale.Scale = 0.62
			local tc = os.clock()
			while hatchToken == token and hatchGui.Enabled and os.clock() - tc < 0.34 do
				local u = math.clamp((os.clock() - tc) / 0.34, 0, 1)
				local e = 1 + 2.70158 * (u - 1) ^ 3 + 1.70158 * (u - 1) ^ 2
				hatchCardScale.Scale = 0.62 + 0.38 * e
				task.wait(0.02)
			end
			hatchCardScale.Scale = 1
		end)
	end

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
	--  4b) v8.33: ОКНА КОНЦЕПЦИИ — магазин улучшений, лаборатория
	--  эволюции, журнал исследований, музей коллекции, рейтинг фабрик,
	--  обмен питомцами. Все окна клиентские; каждое действие проверяет
	--  сервер (KioskEvent: buyBoost, upgradePet, evolvePet, trade).
	-- ═══════════════════════════════════════════════════════════
	local MarketplaceService = game:GetService("MarketplaceService")
	local SHOP = PETMAP.Shop or {}
	local SHOP_ORDER = SHOP.Order or {}
	local PATRONS = PETCFG.Patrons or {}
	local RAR_SHORT = { Common = "Обычн.", Rare = "Редк.", Epic = "Эпич.", Legendary = "Легенд.", Mythical = "Мифич." }
	local featureTimer = 0

	local function fmtTime(seconds: number): string
		local s = math.max(0, math.floor(seconds))
		local h = math.floor(s / 3600)
		local m = math.floor((s % 3600) / 60)
		local sec = s % 60
		if h > 0 then return string.format("%d ч %02d мин", h, m) end
		if m > 0 then return string.format("%d мин %02d с", m, sec) end
		return string.format("%d с", sec)
	end

	local function fmtPrice(n: number): string
		n = tonumber(n) or 0
		if n >= 1000000 then return string.format("%.1fM", n / 1000000) end
		if n >= 10000 then return string.format("%dK", math.floor(n / 1000 + 0.5)) end
		return fmt(n)
	end

	local function newScroll(parent: Instance, name: string, pos: UDim2, size: UDim2, barColor: Color3): ScrollingFrame
		local sc = Instance.new("ScrollingFrame")
		sc.Name = name
		sc.Position = pos
		sc.Size = size
		sc.BackgroundTransparency = 1
		sc.BorderSizePixel = 0
		sc.ScrollBarThickness = 6
		sc.ScrollBarImageColor3 = barColor
		sc.CanvasSize = UDim2.new(0, 0, 0, 0)
		sc.AutomaticCanvasSize = Enum.AutomaticSize.Y
		sc.Parent = parent
		local lay = Instance.new("UIListLayout")
		lay.Padding = UDim.new(0, 6)
		lay.SortOrder = Enum.SortOrder.LayoutOrder
		lay.Parent = sc
		return sc
	end

	local function makeWindow(name: string, titleText: string, w: number, h: number, accent: Color3, onClose: (() -> ())?)
		local gui = Instance.new("ScreenGui")
		gui.Name = name
		gui.ResetOnSpawn = false
		gui.IgnoreGuiInset = true
		gui.DisplayOrder = 58
		gui.Enabled = false
		gui.Parent = pg
		local wpanel = Instance.new("Frame")
		wpanel.Name = "Panel"
		wpanel.AnchorPoint = Vector2.new(0.5, 0.5)
		wpanel.Position = UDim2.new(0.5, 0, 0.52, 0)
		wpanel.Size = UDim2.fromOffset(w, h)
		wpanel.BackgroundColor3 = PANEL
		wpanel.BackgroundTransparency = 0.03
		wpanel.BorderSizePixel = 0
		wpanel.Parent = gui
		addCorner(wpanel, 18)
		addStroke(wpanel, accent, 2.5, 0.15)
		local wtitle = newLabel(wpanel, "Title", UDim2.new(0, 24, 0, 12), UDim2.new(1, -110, 0, 38), Enum.Font.FredokaOne, accent)
		wtitle.Text = titleText
		local wclose = newButton(wpanel, "Close", UDim2.new(1, -14, 0, 12), UDim2.fromOffset(42, 42), Vector2.new(1, 0), accent, DARK, "X")
		wclose.Activated:Connect(function()
			gui.Enabled = false
			if onClose then onClose() end
		end)
		return gui, wpanel
	end

	-- ── МАГАЗИН УЛУЧШЕНИЙ (донат-модель концепции) ──
	local shopGui, shopPanel = makeWindow("KioskShopGui", "МАГАЗИН УЛУЧШЕНИЙ", 700, 620, Color3.fromHex("#7FE3C4"))
	local shopCoins = newLabel(shopPanel, "Coins", UDim2.new(0, 24, 0, 52), UDim2.new(1, -48, 0, 26), Enum.Font.GothamBold, GOLD)
	local shopSub = newLabel(shopPanel, "Sub", UDim2.new(0, 24, 0, 80), UDim2.new(1, -48, 0, 22), Enum.Font.Gotham, MUTED)
	shopSub.Text = "Бусты действуют на всех питомцев и складываются · ДНК-улучшение — питомцу в руках · цены в монетах"
	local shopScroll = newScroll(shopPanel, "List", UDim2.new(0, 18, 0, 108), UDim2.new(1, -36, 1, -122), Color3.fromHex("#7FE3C4"))
	local shopSig = ""

	local function shopItemStatus(item: any, coins: number, rosterTbl: any): (string, Color3, string, boolean)
		local now = os.time()
		local boosts = type(rosterTbl.boosts) == "table" and rosterTbl.boosts or {}
		if item.id == "ResearchBoost" or item.id == "VipBoost" then
			local key = if item.id == "ResearchBoost" then "research" else "vip"
			local left = (tonumber(boosts[key]) or 0) - now
			if left > 0 then
				return string.format("Активен ещё %s · общий множитель ×%.2f", fmtTime(left), rosterMult(rosterTbl)), GREEN,
					string.format("Продлить · %s $", fmtPrice(item.price)), coins >= (tonumber(item.price) or 0)
			end
			return string.format("Не активен · %s", tostring(item.desc)), MUTED,
				string.format("Купить · %s $", fmtPrice(item.price)), coins >= (tonumber(item.price) or 0)
		elseif item.id == "DnaUpgrade" then
			local held = type(rosterTbl.held) == "table" and rosterTbl.held or nil
			local pet = held and held.kind == "pet" and held.pet or nil
			if type(pet) == "table" then
				local bonusPct = PETCFG.DnaUpgradeBonusPct or 10
				if (tonumber(pet.bonus) or 0) >= bonusPct then
					return string.format("В руках: %s «%s» — улучшение уже есть (+%d%%)", tostring(pet.name), petTitle(pet), bonusPct), GREEN, "Уже улучшен", false
				end
				return string.format("В руках: %s «%s» [%s] %d%% → +%d%% навсегда", tostring(pet.name), petTitle(pet), tostring(pet.r),
					math.floor(petPct(pet, 0, 1) + 0.5), bonusPct), Color3.fromHex("#FFE07A"),
					string.format("Купить · %s $", fmtPrice(item.price)), coins >= (tonumber(item.price) or 0)
			end
			return "Возьмите питомца в руки (инвентарь I → «Взять») — улучшение достанется ему", MUTED,
				string.format("Купить · %s $", fmtPrice(item.price)), false
		elseif item.id == "VipRocket" then
			local passId = math.floor(tonumber(item.passId) or 0)
			if passId <= 0 then
				return "Скоро в продаже: Game Pass за Robux (нужно вписать passId в MapConfig.Shop.VipRocket)", MUTED, "Скоро", false
			end
			return string.format("%s · %d ₽ (Game Pass Roblox)", tostring(item.desc), math.floor(tonumber(item.robux) or 1200)), MUTED,
				string.format("Купить · %d ₽", math.floor(tonumber(item.robux) or 1200)), true
		end
		return tostring(item.desc), MUTED, string.format("Купить · %s $", fmtPrice(item.price)), coins >= (tonumber(item.price) or 0)
	end

	local function refreshShop(rosterTbl: any)
		local coins = getCoins()
		local boosts = type(rosterTbl.boosts) == "table" and rosterTbl.boosts or {}
		local held = type(rosterTbl.held) == "table" and rosterTbl.held or nil
		local heldSig = "none"
		if held then
			heldSig = tostring(held.kind) .. ":" .. tostring(held.rarity or (held.pet and held.pet.id)) .. ":" .. tostring(held.pet and held.pet.bonus)
		end
		local sig = string.format("%d|%s|%s|%s|%d", coins, tostring(boosts.research or 0), tostring(boosts.vip or 0), heldSig, math.floor(os.time()))
		if sig == shopSig then return end
		shopSig = sig
		shopCoins.Text = string.format("Монеты: %s $", fmt(coins))
		clearChildren(shopScroll)
		for i, key in ipairs(SHOP_ORDER) do
			local item = SHOP[key]
			if type(item) == "table" then
				local row = Instance.new("Frame")
				row.Name = "Item_" .. tostring(item.id)
				row.Size = UDim2.new(1, -8, 0, 104)
				row.LayoutOrder = i
				row.BackgroundColor3 = ROW
				row.BackgroundTransparency = 0.1
				row.BorderSizePixel = 0
				row.Parent = shopScroll
				addCorner(row, 12)
				newStripe(row, if item.id == "VipRocket" then GOLD elseif item.id == "VipBoost" then PINK else GREEN)
				local nm = newLabel(row, "Name", UDim2.new(0, 20, 0, 6), UDim2.new(1, -240, 0, 28), Enum.Font.FredokaOne, CREAM)
				nm.Text = tostring(item.name)
				local ds = newLabel(row, "Desc", UDim2.new(0, 20, 0, 32), UDim2.new(1, -240, 0, 24), Enum.Font.Gotham, MUTED)
				ds.Text = string.format("%s · %s", tostring(item.desc), (item.price and (fmt(item.price) .. " $")) or (tostring(item.robux or 0) .. " ₽"))
				local stText, stColor, btnText, btnOn = shopItemStatus(item, coins, rosterTbl)
				local st = newLabel(row, "Status", UDim2.new(0, 20, 0, 60), UDim2.new(1, -240, 0, 36), Enum.Font.GothamBold, stColor)
				st.Text = stText
				local buy = newButton(row, "Buy", UDim2.new(1, -12, 0.5, 0), UDim2.fromOffset(204, 46), Vector2.new(1, 0.5),
					if btnOn then GOLD else GREY, if btnOn then DARK else CREAM, btnText)
				buy.Active = btnOn
				local itemId = item.id
				buy.Activated:Connect(function()
					kioskEvent:FireServer("buyBoost", itemId)
				end)
			end
		end
	end

	-- ── ЛАБОРАТОРИЯ ЭВОЛЮЦИИ (Башня ДНК): уровень и эволюция за ДНК ──
	local bioGui, bioPanel = makeWindow("KioskBioGui", "ЛАБОРАТОРИЯ ЭВОЛЮЦИИ", 830, 620, Color3.fromHex("#8FE0FF"))
	local bioInfo = newLabel(bioPanel, "Info", UDim2.new(0, 24, 0, 52), UDim2.new(1, -48, 0, 26), Enum.Font.GothamBold, GOLD)
	local bioSub = newLabel(bioPanel, "Sub", UDim2.new(0, 24, 0, 80), UDim2.new(1, -48, 0, 22), Enum.Font.Gotham, MUTED)
	bioSub.Text = "Питомцы Башни ДНК (цех Upgrade): уровень +10% за ДНК · эволюция — новая ступень, имя и вид (+10%)"
	local bioScroll = newScroll(bioPanel, "List", UDim2.new(0, 18, 0, 108), UDim2.new(1, -36, 1, -122), Color3.fromHex("#8FE0FF"))
	local bioEmpty = newLabel(bioPanel, "Empty", UDim2.new(0, 30, 0, 150), UDim2.new(1, -60, 0, 100), Enum.Font.GothamBold, MUTED, Enum.TextXAlignment.Center)
	bioEmpty.Text = "В Башне ДНК нет питомцев.\nВозьмите питомца в инвентаре и нажмите E у свободного места в цехе Upgrade — здесь его можно прокачивать и развивать."
	local bioSig = ""

	local function refreshBio(rosterTbl: any)
		local dna = tonumber(rosterTbl.dna) or 0
		local bonus = tonumber(rosterTbl.bonus) or 0
		local mult = rosterMult(rosterTbl)
		local up = type(rosterTbl.Upgrade) == "table" and rosterTbl.Upgrade or {}
		local sigParts = { tostring(math.floor(dna)) .. ":" .. tostring(bonus) .. ":" .. tostring(mult) }
		for slot = 1, PETMAP.Slots.Count do
			local pet = up[slot] or up[tostring(slot)]
			if type(pet) == "table" then
				table.insert(sigParts, string.format("%d:%s:%s:%s:%s:%s:%s", slot, tostring(pet.id), tostring(pet.sp), tostring(pet.r), tostring(pet.lvl), tostring(pet.bonus), tostring(pet.name)))
			end
		end
		local sig = table.concat(sigParts, "|")
		if sig == bioSig then return end
		bioSig = sig
		bioInfo.Text = string.format("ДНК: %s · бонус исследований: +%d%% · множитель бустов: ×%.2f", fmt(dna), math.floor(bonus + 0.5), mult)
		clearChildren(bioScroll)
		local rows = 0
		for slot = 1, PETMAP.Slots.Count do
			local pet = up[slot] or up[tostring(slot)]
			if type(pet) == "table" then
				rows += 1
				local rar = RAR[pet.r] or RAR.Common
				local lvl = math.clamp(math.floor(tonumber(pet.lvl) or 1), 1, PETCFG.MaxLevel)
				local lvlCost = if lvl >= PETCFG.MaxLevel then 0 else math.floor((PETCFG.DnaLevelBase or 40) * ((PETCFG.DnaLevelGrowth or 1.35) ^ (lvl - 1)) + 0.5)
				local stage = math.clamp(math.floor(tonumber(rar.stage) or 0), 0, math.max(#ORDER - 1, 0))
				local nextRar = ORDER[stage + 2]
				local evoCost = if nextRar then math.floor((PETCFG.DnaEvolveBase or 250) * ((PETCFG.DnaEvolveGrowth or 2.2) ^ stage) + 0.5) else 0
				local row = Instance.new("Frame")
				row.Name = string.format("BioRow_%02d", slot)
				row.Size = UDim2.new(1, -8, 0, 96)
				row.LayoutOrder = slot
				row.BackgroundColor3 = ROW
				row.BackgroundTransparency = 0.1
				row.BorderSizePixel = 0
				row.Parent = bioScroll
				addCorner(row, 12)
				newStripe(row, rar.color)
				makePreview("pet", pet, 72, row, UDim2.new(0, 16, 0, 12))
				-- текстовая колонка заканчивается ДО кнопок (кнопки занимают 412 px справа)
				local nm = newLabel(row, "Name", UDim2.new(0, 98, 0, 8), UDim2.new(1, -526, 0, 28), Enum.Font.FredokaOne, rar.color)
				nm.Text = string.format("%s · Ур.%d · место %d", tostring(pet.name), lvl, slot)
				local ti = newLabel(row, "Title", UDim2.new(0, 98, 0, 36), UDim2.new(1, -526, 0, 24), Enum.Font.GothamBold, CREAM)
				ti.Text = string.format("«%s» [%s]", petTitle(pet), tostring(pet.r))
				local inf = newLabel(row, "Info", UDim2.new(0, 98, 0, 62), UDim2.new(1, -526, 0, 26), Enum.Font.Gotham, MUTED)
				inf.Text = string.format("%d%% · ур. %d/%d · ДНК-бонус +%d%%", math.floor(petPct(pet, bonus, mult) + 0.5), lvl, PETCFG.MaxLevel, math.floor(tonumber(pet.bonus) or 0))
				local canLvl = lvlCost > 0 and dna >= lvlCost
				local lvlBtn = newButton(row, "LevelUp", UDim2.new(1, -412, 0, 24), UDim2.fromOffset(198, 48), Vector2.new(0, 0),
					if canLvl then GREEN else GREY, if canLvl then DARK else CREAM,
					if lvlCost > 0 then string.format("Ур. +1 · %s ДНК", fmt(lvlCost)) else "Макс. уровень")
				lvlBtn.Active = canLvl
				lvlBtn.Activated:Connect(function() kioskEvent:FireServer("upgradePet", "Upgrade", slot) end)
				local canEvo = evoCost > 0 and dna >= evoCost
				local evoBtn = newButton(row, "Evolve", UDim2.new(1, -206, 0, 24), UDim2.fromOffset(198, 48), Vector2.new(0, 0),
					if canEvo then Color3.fromHex("#C08BFF") else GREY, if canEvo then DARK else CREAM,
					if evoCost > 0 then string.format("Эволюция · %s ДНК", fmt(evoCost)) else "Высшая ступень")
				evoBtn.Active = canEvo
				evoBtn.Activated:Connect(function() kioskEvent:FireServer("evolvePet", "Upgrade", slot) end)
			end
		end
		bioEmpty.Visible = rows == 0
	end

	-- ── ЖУРНАЛ ИССЛЕДОВАНИЙ (каждое открытие = +2% всем питомцам, максимум +20%) ──
	local researchGui, researchPanel = makeWindow("KioskResearchGui", "ЖУРНАЛ ИССЛЕДОВАНИЙ", 660, 600, Color3.fromHex("#8FE0FF"))
	local resInfo = newLabel(researchPanel, "Info", UDim2.new(0, 24, 0, 52), UDim2.new(1, -48, 0, 26), Enum.Font.GothamBold, GOLD)
	local resSub = newLabel(researchPanel, "Sub", UDim2.new(0, 24, 0, 80), UDim2.new(1, -48, 0, 22), Enum.Font.Gotham, MUTED)
	local resScroll = newScroll(researchPanel, "List", UDim2.new(0, 18, 0, 110), UDim2.new(1, -36, 1, -170), Color3.fromHex("#8FE0FF"))
	local resBarBack = Instance.new("Frame")
	resBarBack.Name = "BarBack"
	resBarBack.Position = UDim2.new(0, 24, 1, -52)
	resBarBack.Size = UDim2.new(1, -48, 0, 16)
	resBarBack.BackgroundColor3 = ROW
	resBarBack.BorderSizePixel = 0
	resBarBack.Parent = researchPanel
	addCorner(resBarBack, 8)
	local resBarFill = Instance.new("Frame")
	resBarFill.Name = "Fill"
	resBarFill.Size = UDim2.new(0, 0, 1, 0)
	resBarFill.BackgroundColor3 = Color3.fromHex("#8FE0FF")
	resBarFill.BorderSizePixel = 0
	resBarFill.Parent = resBarBack
	addCorner(resBarFill, 8)
	local resFoot = newLabel(researchPanel, "Foot", UDim2.new(0, 24, 1, -32), UDim2.new(1, -48, 0, 24), Enum.Font.GothamBold, CREAM, Enum.TextXAlignment.Center)
	local researchData: any = nil

	local function renderResearch()
		local d = researchData
		if type(d) ~= "table" then return end
		local names = type(d.techNames) == "table" and d.techNames or {}
		local step = tonumber(d.step) or 2
		local maxBonus = tonumber(d.maxBonus) or 20
		local techs = math.floor(tonumber(d.techs) or 0)
		local bonus = math.floor((tonumber(d.bonus) or 0) + 0.5)
		resInfo.Text = string.format("Открыто технологий: %d · бонус ко всем питомцам: +%d%% из +%d%% · +%.1f знаний/с", techs, bonus, maxBonus, tonumber(d.rate) or 0)
		if d.owned then
			resSub.Text = "Каждое открытие = +2% к производительности всех ваших питомцев. Колба знаний в цехе Research наполняется от питомцев-исследователей."
		else
			resSub.Text = "У вас пока нет участка — исследования идут в вашей лаборатории Research на участке после его получения."
		end
		clearChildren(resScroll)
		local total = math.max(#names, techs, 10)
		for i = 1, total do
			local open = i <= techs
			local row = Instance.new("Frame")
			row.Name = "Tech_" .. i
			row.Size = UDim2.new(1, -8, 0, 34)
			row.LayoutOrder = i
			row.BackgroundColor3 = if open then ROW else Color3.fromHex("#1A2033")
			row.BackgroundTransparency = 0.1
			row.BorderSizePixel = 0
			row.Parent = resScroll
			addCorner(row, 8)
			local nm = newLabel(row, "Name", UDim2.new(0, 14, 0, 4), UDim2.new(1, -128, 1, -8), Enum.Font.GothamBold, if open then CREAM else GREY)
			nm.Text = string.format("%d. %s", i, if open then tostring(names[i] or ("Технология " .. i)) else "???")
			local st = newLabel(row, "State", UDim2.new(1, -112, 0, 4), UDim2.fromOffset(100, 26), Enum.Font.GothamBold, if open then GREEN else GREY, Enum.TextXAlignment.Right)
			st.Text = if open then string.format("+%d%% ✓", step) else "не открыта"
		end
		local prog = math.clamp(tonumber(d.progress) or 0, 0, 1)
		resBarFill.Size = UDim2.new(prog, 0, 1, 0)
		local perTech = tonumber(d.perTech) or 120
		local cur = math.floor((tonumber(d.points) or 0) % perTech + 0.5)
		if cur >= perTech then cur = 0 end
		resFoot.Text = string.format("Колба знаний: %d%% · накоплено %s из %s очков до следующей технологии",
			math.floor(prog * 100 + 0.5), fmt(cur), fmt(perTech))
	end

	-- ── МУЗЕЙ КОЛЛЕКЦИИ: 8 видов × 5 ступеней, превью выбранного питомца ──
	local museumGui, museumPanel = makeWindow("KioskMuseumGui", "МУЗЕЙ КОЛЛЕКЦИИ", 920, 720, Color3.fromHex("#B39BFF"))
	local museumInfo = newLabel(museumPanel, "Info", UDim2.new(0, 24, 0, 52), UDim2.new(1, -48, 0, 26), Enum.Font.GothamBold, GOLD)
	local museumSub = newLabel(museumPanel, "Sub", UDim2.new(0, 24, 0, 80), UDim2.new(1, -48, 0, 22), Enum.Font.Gotham, MUTED)
	museumSub.Text = "Каждый вылупленный питомец попадает в альбом: 8 видов × 5 ступеней эволюции. Нажмите на ячейку, чтобы увидеть питомца."
	local MUSEUM_X, MUSEUM_Y, CELL_W, CELL_H, CELL_STEP_X, CELL_STEP_Y = 22, 112, 130, 48, 138, 54
	local museumSelected: any = nil
	local museumPreviewHost = Instance.new("Frame")
	museumPreviewHost.Name = "PreviewHost"
	museumPreviewHost.Position = UDim2.new(0, 726, 0, 112)
	museumPreviewHost.Size = UDim2.fromOffset(170, 170)
	museumPreviewHost.BackgroundColor3 = Color3.fromHex("#10141F")
	museumPreviewHost.BackgroundTransparency = 0.2
	museumPreviewHost.BorderSizePixel = 0
	museumPreviewHost.Parent = museumPanel
	addCorner(museumPreviewHost, 12)
	local museumPreview: ViewportFrame? = nil
	local museumSelName = newLabel(museumPanel, "SelName", UDim2.new(0, 716, 0, 290), UDim2.new(0, 190, 0, 54), Enum.Font.FredokaOne, CREAM, Enum.TextXAlignment.Center)
	local museumSelInfo = newLabel(museumPanel, "SelInfo", UDim2.new(0, 716, 0, 348), UDim2.new(0, 190, 0, 130), Enum.Font.Gotham, MUTED, Enum.TextXAlignment.Center)
	local museumCells: { [string]: TextButton } = {}
	local museumSig = ""

	local function museumShowSelected()
		if type(museumSelected) ~= "table" then return end
		local code = museumSelected.code
		local patron = museumSelected.patron
		local rarity = museumSelected.rarity
		local rar = RAR[rarity] or RAR.Common
		local rosterTbl = getRoster()
		local col = type(rosterTbl.collection) == "table" and rosterTbl.collection or {}
		local unlocked = col[code] == true
		local stage = math.clamp(math.floor(tonumber(rar.stage) or 0), 0, math.max(#ORDER - 1, 0))
		local title = (patron.evolve and patron.evolve[stage + 1]) or patron.ru or "Питомец"
		museumSelName.TextColor3 = if unlocked then rar.color else GREY
		museumSelName.Text = if unlocked then string.format("«%s»", tostring(title)) else "Не открыт"
		museumSelInfo.Text = string.format("%s · ступень %s\n%s", tostring(patron.ru or patron.id), tostring(rarity),
			if unlocked then "Есть в коллекции ✓" else "Вылупите питомца этой ступени из яйца — и он появится здесь")
		if museumPreview then
			museumPreview:Destroy()
			museumPreview = nil
		end
		museumPreviewHost:SetAttribute("Kind", if unlocked then "pet" else "lock")
		if unlocked then
			museumPreview = makePreview("pet", { sp = patron.id, r = rarity }, 166, museumPreviewHost, UDim2.new(0, 2, 0, 2))
		end
	end

	for pi, patron in ipairs(PATRONS) do
		for ri, rarity in ipairs(ORDER) do
			local code = tostring(patron.id) .. ":" .. tostring(rarity)
			local cell = Instance.new("TextButton")
			cell.Name = "Cell_" .. tostring(patron.id) .. "_" .. tostring(rarity)
			cell.Position = UDim2.new(0, MUSEUM_X + (ri - 1) * CELL_STEP_X, 0, MUSEUM_Y + (pi - 1) * CELL_STEP_Y)
			cell.Size = UDim2.fromOffset(CELL_W, CELL_H)
			cell.BackgroundColor3 = Color3.fromHex("#1A2033")
			cell.BorderSizePixel = 0
			cell.Font = Enum.Font.GothamBold
			cell.TextScaled = true
			cell.TextColor3 = GREY
			cell.Text = "???"
			cell.AutoButtonColor = true
			cell.Parent = museumPanel
			addCorner(cell, 8)
			local sel = { code = code, patron = patron, rarity = rarity }
			cell.Activated:Connect(function()
				museumSelected = sel
				museumShowSelected()
			end)
			museumCells[code] = cell
		end
	end

	-- v8.34: скины цехов (открываются очками музея) — ряд кнопок под сеткой
	local SKINS = PETMAP.Skins or {}
	local SKIN_ORDER = type(SKINS.Order) == "table" and SKINS.Order or {}
	local skinButtons: { [string]: TextButton } = {}
	local museumSkinsInfo = newLabel(museumPanel, "SkinsInfo", UDim2.new(0, 24, 0, 548), UDim2.new(1, -48, 0, 26), Enum.Font.GothamBold, GOLD)
	local skinsNote = newLabel(museumPanel, "SkinsNote", UDim2.new(0, 24, 0, 650), UDim2.new(1, -48, 0, 42), Enum.Font.Gotham, MUTED)
	skinsNote.Text = "Скин перекрашивает неоновые элементы ваших цехов (видно только вам). Бонус полноты коллекции: +1% к монетам, знаниям и ДНК за каждые 5 открытых видов (до +8%)."
	for si, sid in ipairs(SKIN_ORDER) do
		local sdef = SKINS[sid]
		if type(sdef) == "table" then
			local btn = newButton(museumPanel, "Skin_" .. tostring(sid), UDim2.new(0, 22 + (si - 1) * 176, 0, 580), UDim2.fromOffset(170, 60), Vector2.new(0, 0),
				ROW, CREAM, string.format("%s\nнужно %d", tostring(sdef.name), math.floor(tonumber(sdef.points) or 0)))
			local id = sid
			btn.Activated:Connect(function() kioskEvent:FireServer("setSkin", id) end)
			skinButtons[sid] = btn
		end
	end

	local function refreshMuseum(rosterTbl: any)
		local col = type(rosterTbl.collection) == "table" and rosterTbl.collection or {}
		local seasonNo = math.floor(tonumber(SEASON.Number) or 1)
		local seasAll = type(rosterTbl.seasonal) == "table" and rosterTbl.seasonal or {}
		local seas = type(seasAll[tostring(seasonNo)]) == "table" and seasAll[tostring(seasonNo)] or {}
		local skin = tostring(rosterTbl.skin or "classic")
		local points = math.floor(tonumber(rosterTbl.museumPoints) or 0)
		local bonus = tonumber(rosterTbl.collectionBonus) or 0
		local sigParts = { skin, tostring(points) }
		for _, patron in ipairs(PATRONS) do
			for _, rarity in ipairs(ORDER) do
				local code = tostring(patron.id) .. ":" .. tostring(rarity)
				table.insert(sigParts, (if col[code] then "1" else "0") .. (if seas[code] then "*" else ""))
			end
		end
		local sig = table.concat(sigParts)
		if sig == museumSig then return end
		museumSig = sig
		local unlockedN, firstPick, seasonN = 0, nil, 0
		for _, patron in ipairs(PATRONS) do
			for _, rarity in ipairs(ORDER) do
				local code = tostring(patron.id) .. ":" .. tostring(rarity)
				local cell = museumCells[code]
				if cell then
					local open = col[code] == true
					local star = seas[code] == true
					local rar = RAR[rarity] or RAR.Common
					if open then
						unlockedN += 1
						if not firstPick then firstPick = { code = code, patron = patron, rarity = rarity } end
					end
					if star then seasonN += 1 end
					cell.BackgroundColor3 = if open then rar.color else Color3.fromHex("#1A2033")
					cell.BackgroundTransparency = if open then 0.25 else 0.35
					cell.TextColor3 = if open then Color3.fromHex("#10141F") else GREY
					cell.Text = if open then string.format("%s%s\n%s ✓", tostring(patron.ru or patron.id), if star then " ★" else "", tostring(RAR_SHORT[rarity] or rarity)) else "???"
				end
			end
		end
		local openSkins = 0
		for sid, btn in pairs(skinButtons) do
			local sd = SKINS[sid]
			local need = math.floor(tonumber(sd.points) or 0)
			local unlocked = points >= need
			local chosen = skin == sid
			if unlocked then openSkins += 1 end
			btn.BackgroundColor3 = if chosen then (sd.color or GOLD) elseif unlocked then ROW else Color3.fromHex("#1A2033")
			btn.TextColor3 = if chosen then DARK elseif unlocked then CREAM else GREY
			btn.Text = string.format("%s%s\n%s", if chosen then "✓ " else "", tostring(sd.name),
				if chosen then "выбран" elseif unlocked then "открыт · выбрать" else ("нужно " .. tostring(need) .. " очков"))
		end
		museumInfo.Text = string.format("Открыто %d из %d видов коллекции · очки музея: %d · бонус к доходу: +%d%%", unlockedN, #PATRONS * #ORDER, points, math.floor(bonus * 100 + 0.5))
		museumSub.Text = string.format("★ — лимитированный питомец сезона %d «%s»: %d из %d · скины цехов открываются очками музея", seasonNo, tostring(SEASON.Name or ""), seasonN, #PATRONS * #ORDER)
		museumSkinsInfo.Text = string.format("СКИНЫ ЦЕХОВ · очки музея: %d из %d · открыто скинов: %d из %d", points, #PATRONS * #ORDER, openSkins, #SKIN_ORDER)
		if type(museumSelected) ~= "table" then museumSelected = firstPick end
		museumShowSelected()
	end

	-- ── РЕЙТИНГ ФАБРИК: суммарная производительность питомцев всех игроков ──
	local ratingGui, ratingPanel = makeWindow("KioskRatingGui", "РЕЙТИНГ ФАБРИК", 680, 640, Color3.fromHex("#FFC93C"))
	local ratingInfo = newLabel(ratingPanel, "Info", UDim2.new(0, 24, 0, 52), UDim2.new(1, -48, 0, 26), Enum.Font.GothamBold, GOLD)
	local ratingSub = newLabel(ratingPanel, "Sub", UDim2.new(0, 24, 0, 80), UDim2.new(0, 640, 0, 22), Enum.Font.Gotham, MUTED)
	ratingSub.Text = "Суммарная производительность питомцев на всех трёх цехах (с бонусами исследований, ДНК и бустов). Обновляется каждую секунду."
	local ratingScroll = newScroll(ratingPanel, "List", UDim2.new(0, 18, 0, 110), UDim2.new(1, -36, 1, -124), Color3.fromHex("#FFC93C"))

	-- ── РЕЙТИНГ ФАБРИК: свой сервер + мировой топ (OrderedDataStore, v8.34) ──
	local function renderRating(d: any)
		if type(d) ~= "table" then return end
		local list = type(d.list) == "table" and d.list or {}
		local rosterTbl = getRoster()
		ratingInfo.Text = string.format("Игроков на сервере: %d · ваша фабрика: %s%%", #list, fmt(tonumber(rosterTbl.power) or 0))
		clearChildren(ratingScroll)
		local order = 0
		local function addHeader(text: string, color: Color3)
			order += 1
			local h = Instance.new("Frame")
			h.Name = "Header_" .. order
			h.Size = UDim2.new(1, -8, 0, 26)
			h.LayoutOrder = order
			h.BackgroundTransparency = 1
			h.Parent = ratingScroll
			local t = newLabel(h, "Caption", UDim2.new(0, 6, 0, 0), UDim2.new(1, -12, 1, 0), Enum.Font.GothamBold, color)
			t.Text = text
		end
		addHeader("ВАШ СЕРВЕР", GOLD)
		if #list == 0 then
			order += 1
			local hint = newLabel(ratingScroll, "Empty", UDim2.new(0, 0, 0, 0), UDim2.new(1, 0, 0, 34), Enum.Font.GothamBold, MUTED)
			hint.LayoutOrder = order
			hint.Text = "Пока ни у кого нет питомцев на фабрике — поставьте питомца на место и попадите в рейтинг!"
		end
		for i, it in ipairs(list) do
			local mine = it.me == true
			order += 1
			local row = Instance.new("Frame")
			row.Name = "Place_" .. i
			row.Size = UDim2.new(1, -8, 0, 42)
			row.LayoutOrder = order
			row.BackgroundColor3 = if mine then Color3.fromHex("#3A3350") else ROW
			row.BackgroundTransparency = 0.1
			row.BorderSizePixel = 0
			row.Parent = ratingScroll
			addCorner(row, 10)
			local nm = newLabel(row, "Name", UDim2.new(0, 14, 0, 7), UDim2.new(1, -330, 1, -14), Enum.Font.FredokaOne, if mine then GOLD else CREAM)
			nm.Text = string.format("%d. %s%s", i, tostring(it.name), if mine then " (вы)" else "")
			local val = newLabel(row, "Value", UDim2.new(1, -310, 0, 7), UDim2.fromOffset(296, 28), Enum.Font.GothamBold, if mine then GOLD else CREAM, Enum.TextXAlignment.Right)
			val.Text = string.format("%s%% · %.1f монет/с", fmt(tonumber(it.pct) or 0), tonumber(it.coins) or 0)
		end
		addHeader(string.format("ГЛОБАЛЬНЫЙ РЕЙТИНГ · ТОП-%d ВСЕХ СЕРВЕРОВ", tonumber(d.showTop) or 20), Color3.fromHex("#8FE0FF"))
		if d.globalEnabled ~= true then
			order += 1
			local hint = newLabel(ratingScroll, "GlobalOff", UDim2.new(0, 0, 0, 0), UDim2.new(1, 0, 0, 40), Enum.Font.Gotham, MUTED)
			hint.LayoutOrder = order
			hint.Text = "Мировой рейтинг включится после публикации игры: в Studio без публикации DataStore недоступен."
		else
			local glist = type(d.global) == "table" and d.global or {}
			if #glist == 0 then
				order += 1
				local hint = newLabel(ratingScroll, "GlobalEmpty", UDim2.new(0, 0, 0, 0), UDim2.new(1, 0, 0, 34), Enum.Font.Gotham, MUTED)
				hint.LayoutOrder = order
				hint.Text = "Мировой топ пока пуст — станьте первым!"
			end
			for i, it in ipairs(glist) do
				order += 1
				local row = Instance.new("Frame")
				row.Name = "Global_" .. i
				row.Size = UDim2.new(1, -8, 0, 38)
				row.LayoutOrder = order
				row.BackgroundColor3 = Color3.fromHex("#1D2A44")
				row.BackgroundTransparency = 0.1
				row.BorderSizePixel = 0
				row.Parent = ratingScroll
				addCorner(row, 10)
				local nm = newLabel(row, "Name", UDim2.new(0, 14, 0, 5), UDim2.new(1, -200, 1, -10), Enum.Font.GothamBold, CREAM)
				nm.Text = string.format("%d. %s", i, tostring(it.name))
				local val = newLabel(row, "Value", UDim2.new(1, -190, 0, 5), UDim2.fromOffset(180, 28), Enum.Font.GothamBold, Color3.fromHex("#8FE0FF"), Enum.TextXAlignment.Right)
				val.Text = string.format("%s%%", fmt(tonumber(it.pct) or 0))
			end
		end
	end

	-- ── ОБМЕН ПИТОМЦАМИ: приглашение → сессия (по питомцу с каждой стороны) → «Готов» ──
	local tradeGui, tradePanel = makeWindow("KioskTradeGui", "ОБМЕН ПИТОМЦАМИ", 760, 640, Color3.fromHex("#FF9F6E"), function()
		kioskEvent:FireServer("trade", "cancel")
	end)
	local tradeInfo = newLabel(tradePanel, "Info", UDim2.new(0, 24, 0, 52), UDim2.new(1, -48, 0, 26), Enum.Font.GothamBold, GOLD)
	local tradeSub = newLabel(tradePanel, "Sub", UDim2.new(0, 24, 0, 80), UDim2.new(1, -48, 0, 22), Enum.Font.Gotham, MUTED)
	local tradeScroll = newScroll(tradePanel, "List", UDim2.new(0, 18, 0, 110), UDim2.new(1, -36, 1, -124), Color3.fromHex("#FF9F6E"))

	local function tradePreviewRow(order: number, caption: string, pet: any): Frame
		local row = Instance.new("Frame")
		row.Name = "Offer_" .. tostring(order)
		row.Size = UDim2.new(1, -8, 0, 74)
		row.LayoutOrder = order
		row.BackgroundColor3 = ROW
		row.BackgroundTransparency = 0.1
		row.BorderSizePixel = 0
		row.Parent = tradeScroll
		addCorner(row, 10)
		local cap = newLabel(row, "Caption", UDim2.new(0, 12, 0, 4), UDim2.new(1, -24, 0, 18), Enum.Font.Gotham, MUTED)
		cap.Text = caption
		if type(pet) == "table" then
			local rar = RAR[pet.r] or RAR.Common
			makePreview("pet", pet, 44, row, UDim2.new(0, 12, 0, 24))
			local nm = newLabel(row, "Name", UDim2.new(0, 64, 0, 22), UDim2.new(1, -76, 0, 26), Enum.Font.FredokaOne, rar.color)
			nm.Text = string.format("%s «%s» [%s] · ур.%d", tostring(pet.name), petTitle(pet), tostring(pet.r), math.floor(tonumber(pet.lvl) or 1))
			local sub = newLabel(row, "Sub", UDim2.new(0, 64, 0, 48), UDim2.new(1, -76, 0, 22), Enum.Font.Gotham, MUTED)
			sub.Text = string.format("%s · %d%% · %s", petTitle(pet), math.floor(petPct(pet, 0, 1) + 0.5), if pet.bonus then "+" .. tostring(pet.bonus) .. "% ДНК-бонус" else "без ДНК-бонуса")
		else
			local nm = newLabel(row, "Name", UDim2.new(0, 12, 0, 24), UDim2.new(1, -24, 0, 40), Enum.Font.GothamBold, GREY)
			nm.Text = "— питомец не выбран —"
		end
		return row
	end

	local function renderTrade(p: any)
		if type(p) ~= "table" then return end
		local state = tostring(p.state or "closed")
		-- v8.35: приглашение, сессию и итог показываем всегда (даже если окно приглашающего
		-- успели закрыть — обмен на сервере уже идёт); список/ожидание — только в открытом окне
		if state == "invite" or state == "session" or state == "done" then
			tradeGui.Enabled = true
		end
		if not tradeGui.Enabled then return end
		tradeGui.Enabled = true
		clearChildren(tradeScroll)
		local oldBar = tradePanel:FindFirstChild("Buttons")
		if oldBar then oldBar:Destroy() end
		tradeScroll.Size = UDim2.new(1, -36, 1, -124)
		if state == "list" then
			tradeInfo.Text = "Выберите игрока рядом, чтобы предложить обмен"
			tradeSub.Text = "Обменяться можно с игроком, который стоит рядом (до 45 студов). Каждый выбирает по одному питомцу из инвентаря."
			local players = type(p.players) == "table" and p.players or {}
			if type(p.invite) == "table" then
				local row = Instance.new("Frame")
				row.Name = "Incoming"
				row.Size = UDim2.new(1, -8, 0, 70)
				row.LayoutOrder = 0
				row.BackgroundColor3 = Color3.fromHex("#3A3350")
				row.BorderSizePixel = 0
				row.Parent = tradeScroll
				addCorner(row, 10)
				local t = newLabel(row, "Text", UDim2.new(0, 14, 0, 8), UDim2.new(1, -260, 1, -16), Enum.Font.GothamBold, GOLD)
				t.Text = string.format("%s предлагает обмен питомцами!", tostring(p.invite.name))
				local acc = newButton(row, "Accept", UDim2.new(1, -232, 0.5, 0), UDim2.fromOffset(108, 40), Vector2.new(0, 0.5), GREEN, DARK, "Принять")
				acc.Activated:Connect(function() kioskEvent:FireServer("trade", "accept", p.invite.id) end)
				local dec = newButton(row, "Decline", UDim2.new(1, -118, 0.5, 0), UDim2.fromOffset(108, 40), Vector2.new(0, 0.5), GREY, CREAM, "Отклонить")
				dec.Activated:Connect(function() kioskEvent:FireServer("trade", "decline", p.invite.id) end)
			end
			if #players == 0 then
				local hint = newLabel(tradeScroll, "Empty", UDim2.new(0, 8, 0, 0), UDim2.new(1, -16, 0, 44), Enum.Font.GothamBold, MUTED)
				hint.LayoutOrder = 1
				hint.Text = "Рядом никого нет. Позовите друга на торговую площадь (южная точка хаба) и встаньте рядом."
			end
			for i, pl in ipairs(players) do
				local row = Instance.new("Frame")
				row.Name = "Player_" .. tostring(pl.id)
				row.Size = UDim2.new(1, -8, 0, 52)
				row.LayoutOrder = i + 1
				row.BackgroundColor3 = ROW
				row.BackgroundTransparency = 0.1
				row.BorderSizePixel = 0
				row.Parent = tradeScroll
				addCorner(row, 10)
				local nm = newLabel(row, "Name", UDim2.new(0, 14, 0, 10), UDim2.new(1, -220, 1, -20), Enum.Font.FredokaOne, CREAM)
				nm.Text = string.format("%s · %d студов", tostring(pl.name), math.floor(tonumber(pl.dist) or 0))
				local btn = newButton(row, "Offer", UDim2.new(1, -10, 0.5, 0), UDim2.fromOffset(170, 36), Vector2.new(1, 0.5), ORANGE, DARK, "Предложить обмен")
				local pid = pl.id
				btn.Activated:Connect(function() kioskEvent:FireServer("trade", "request", pid) end)
			end
		elseif state == "invite" then
			tradeInfo.Text = string.format("%s предлагает обмен питомцами", tostring(p.from or "Игрок"))
			tradeSub.Text = "Примите приглашение — откроется окно обмена: каждый выбирает питомца из инвентаря и жмёт «Готов»."
			local acc = newButton(tradeScroll, "Accept", UDim2.new(0.5, -170, 0, 10), UDim2.fromOffset(160, 52), Vector2.new(0, 0), GREEN, DARK, "Принять")
			local fromId = p.fromId
			acc.Activated:Connect(function() kioskEvent:FireServer("trade", "accept", fromId) end)
			local dec = newButton(tradeScroll, "Decline", UDim2.new(0.5, 10, 0, 10), UDim2.fromOffset(160, 52), Vector2.new(0, 0), GREY, CREAM, "Отклонить")
			dec.Activated:Connect(function() kioskEvent:FireServer("trade", "decline", fromId) end)
		elseif state == "waiting" then
			tradeInfo.Text = string.format("Ждём ответа: %s", tostring(p.target or "игрок"))
			tradeSub.Text = "Приглашение действует 30 секунд. Игрок должен стоять рядом."
			local cancel = newButton(tradeScroll, "Cancel", UDim2.new(0.5, -90, 0, 10), UDim2.fromOffset(180, 48), Vector2.new(0, 0), Color3.fromHex("#FF6B6B"), Color3.fromHex("#FFFFFF"), "Отменить")
			cancel.Activated:Connect(function() kioskEvent:FireServer("trade", "cancel") end)
		elseif state == "session" then
			tradeInfo.Text = string.format("Обмен с %s · %s", tostring(p.partner or "—"), if p.myReady then "вы готовы ✓" else "вы не готовы")
			tradeSub.Text = "Выберите ОДНОГО питомца из инвентаря ниже и нажмите «Готов». Когда оба будут готовы — питомцы поменяются местами."
			tradePreviewRow(0, "ВАШЕ ПРЕДЛОЖЕНИЕ", p.myOffer)
			tradePreviewRow(1, string.format("ПРЕДЛАГАЕТ %s", string.upper(tostring(p.partner or ""))), p.theirOffer)
			local rosterTbl = getRoster()
			local bag = type(rosterTbl.bag) == "table" and rosterTbl.bag or {}
			local myId = type(p.myOffer) == "table" and p.myOffer.id or nil
			listHeader(tradeScroll, 2, string.format("ВАШ ИНВЕНТАРЬ ПИТОМЦЕВ (%d)", #bag))
			if #bag == 0 then
				local hint = newLabel(tradeScroll, "NoPets", UDim2.new(0, 8, 0, 0), UDim2.new(1, -16, 0, 30), Enum.Font.Gotham, MUTED)
				hint.LayoutOrder = 3
				hint.Text = "В инвентаре нет питомцев: снимите питомца с места (E на месте) или откройте яйцо."
			end
			local order = 10
			for _, pet in ipairs(bag) do
				if type(pet) == "table" then
					local rar = RAR[pet.r] or RAR.Common
					local row = Instance.new("Frame")
					row.Name = "BagPet_" .. tostring(pet.id)
					row.Size = UDim2.new(1, -8, 0, 54)
					row.LayoutOrder = order
					order += 1
					row.BackgroundColor3 = ROW
					row.BackgroundTransparency = 0.1
					row.BorderSizePixel = 0
					row.Parent = tradeScroll
					addCorner(row, 10)
					newStripe(row, rar.color)
					makePreview("pet", pet, 44, row, UDim2.new(0, 16, 0, 5))
					local nm = newLabel(row, "Name", UDim2.new(0, 68, 0, 5), UDim2.new(1, -270, 0, 24), Enum.Font.FredokaOne, rar.color)
					nm.Text = string.format("%s · Ур.%d", tostring(pet.name), math.floor(tonumber(pet.lvl) or 1))
					local sb = newLabel(row, "Sub", UDim2.new(0, 68, 0, 29), UDim2.new(1, -270, 0, 20), Enum.Font.Gotham, MUTED)
					sb.Text = string.format("«%s» · %s · %d%%", petTitle(pet), tostring(pet.r), math.floor(petPct(pet, 0, 1) + 0.5))
					local chosen = myId == pet.id
					local btn = newButton(row, "Pick", UDim2.new(1, -10, 0.5, 0), UDim2.fromOffset(170, 38), Vector2.new(1, 0.5),
						if chosen then GOLD else GREEN, DARK, if chosen then "Выбран ✓ (убрать)" else "Предложить")
					local pid = pet.id
					btn.Activated:Connect(function()
						kioskEvent:FireServer("trade", "offer", if chosen then 0 else pid)
					end)
				end
			end
			local bar = Instance.new("Frame")
			bar.Name = "Buttons"
			bar.Position = UDim2.new(0, 18, 1, -82)
			bar.Size = UDim2.new(1, -36, 0, 64)
			bar.BackgroundTransparency = 1
			bar.Parent = tradePanel
			local ready = newButton(bar, "Ready", UDim2.new(0.5, -230, 0, 4), UDim2.fromOffset(220, 54), Vector2.new(0, 0),
				if p.myReady then GREEN else GOLD, DARK, if p.myReady then "ВЫ ГОТОВЫ ✓ (отменить)" else "ГОТОВ")
			ready.Activated:Connect(function() kioskEvent:FireServer("trade", "ready") end)
			local cancel = newButton(bar, "Cancel", UDim2.new(0.5, 10, 0, 4), UDim2.fromOffset(220, 54), Vector2.new(0, 0), Color3.fromHex("#FF6B6B"), Color3.fromHex("#FFFFFF"), "ОТМЕНА")
			cancel.Activated:Connect(function() kioskEvent:FireServer("trade", "cancel") end)
			tradeScroll.Size = UDim2.new(1, -36, 1, -200)
		elseif state == "done" then
			tradeInfo.Text = "Обмен состоялся!"
			tradeSub.Text = "Питомец уже в вашем инвентаре (клавиша I)."
			tradePreviewRow(0, "ВЫ ПОЛУЧИЛИ", p.got)
			tradePreviewRow(1, "ВЫ ОТДАЛИ", p.gave)
			local ok = newButton(tradeScroll, "Close", UDim2.new(0.5, -90, 0, 4), UDim2.fromOffset(180, 48), Vector2.new(0, 0), GOLD, DARK, "Отлично!")
			ok.Activated:Connect(function() tradeGui.Enabled = false end)
		else
			tradeInfo.Text = tostring(p.text or "Обмен закрыт.")
			tradeSub.Text = ""
			local ok = newButton(tradeScroll, "Close", UDim2.new(0.5, -90, 0, 4), UDim2.fromOffset(180, 48), Vector2.new(0, 0), GOLD, DARK, "Закрыть")
			ok.Activated:Connect(function() tradeGui.Enabled = false end)
		end
	end

	-- ── ОГРАБЛЕНИЕ ХРАНИЛИЩА (v8.33): клиент показывает «Украсть деньги» ЧУЖИМ
	-- игрокам у открытого и не запертого хранилища с деньгами (по атрибутам
	-- VaultOpen / VaultLocked / VaultBalance / VaultOwnerUserId). Сервер всё равно
	-- проверяет каждое нажатие сам (VaultService.trySteal).
	local stealPrompts = {}
	local lastStealCollect = 0
	local function refreshStealPrompts()
		local alive = 0
		for _, it in ipairs(stealPrompts) do
			if it.prompt.Parent and it.vault.Parent then alive += 1 end
		end
		if alive < 8 and os.clock() - lastStealCollect > 2 then
			lastStealCollect = os.clock()
			stealPrompts = {}
			local map = workspace:FindFirstChild("Map")
			local plots = map and map:FindFirstChild("Plots")
			for _, plot in ipairs(plots and plots:GetChildren() or {}) do
				if plot:IsA("Model") then
					for _, d in ipairs(plot:GetDescendants()) do
						if d:IsA("ProximityPrompt") and d.Name == "StealPrompt" then
							local vault = d.Parent and d.Parent.Parent
							if vault and vault:IsA("Model") then
								table.insert(stealPrompts, { prompt = d, vault = vault })
							end
						end
					end
				end
			end
		end
		local stealCfg = (PETMAP.Vault and PETMAP.Vault.Steal) or {}
		local minBal = tonumber(stealCfg.MinBalance) or 50
		local uid = player.UserId
		for _, it in ipairs(stealPrompts) do
			local pr, vault = it.prompt, it.vault
			if pr.Parent and vault.Parent then
				local owner = tonumber(vault:GetAttribute("VaultOwnerUserId")) or 0
				local want = owner ~= 0 and owner ~= uid and vault:GetAttribute("VaultOpen") == true
					and vault:GetAttribute("VaultLocked") ~= true and (tonumber(vault:GetAttribute("VaultBalance")) or 0) >= minBal
				if pr.Enabled ~= want then pr.Enabled = want end
				-- Пульт двери видит только владелец (чужому показываем «Украсть деньги»)
				local lab = vault.Parent
				local switchBtn = lab and lab:FindFirstChild("VaultSwitchButton")
				local doorPr = switchBtn and switchBtn:FindFirstChildOfClass("ProximityPrompt")
				if doorPr then
					local wantDoor = (owner == 0) or (owner == uid)
					if doorPr.Enabled ~= wantDoor then doorPr.Enabled = wantDoor end
				end
			end
		end
	end

	-- ── VIP-РАКЕТА «КОМЕТА» (Game Pass): ранец за спиной; R — полёт над двором ──
	--    В полёте ракета встаёт под ноги, персонаж управляется WASD относительно
	--    камеры (Пробел — вверх, Shift — вниз), BodyVelocity держит скорость, пол
	--    и потолок ограничены. Всё это — клиентская физика своего персонажа.
	local ROCKET_CFG = SHOP.VipRocket or {}
	local rocketOwned = false
	local rocketFlying = false
	local rocketModel: Model? = nil
	local rocketFlame: Part? = nil
	local rocketBV: BodyVelocity? = nil
	local rocketHint = Instance.new("TextLabel")
	rocketHint.Name = "RocketHint"
	rocketHint.AnchorPoint = Vector2.new(1, 1)
	rocketHint.Position = UDim2.new(1, -16, 1, -60)
	rocketHint.Size = UDim2.fromOffset(320, 30)
	rocketHint.BackgroundColor3 = DARK
	rocketHint.BackgroundTransparency = 0.12
	rocketHint.BorderSizePixel = 0
	rocketHint.Font = Enum.Font.GothamBold
	rocketHint.TextScaled = true
	rocketHint.TextColor3 = GOLD
	rocketHint.Text = "VIP-ракета: R — полёт / посадка"
	rocketHint.Visible = false
	rocketHint.Parent = pg
	addCorner(rocketHint, 8)

	local function rocketHintDefault()
		rocketHint.Text = "VIP-ракета: R — полёт / посадка"
	end

	local function stopFlight()
		if not rocketFlying then return end
		rocketFlying = false
		if rocketBV then
			rocketBV:Destroy()
			rocketBV = nil
		end
		local char = player.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if hum then
			hum.PlatformStand = false
			pcall(function() hum:ChangeState(Enum.HumanoidStateType.GettingUp) end)
		end
		rocketHintDefault()
	end

	local function startFlight()
		local char = player.Character
		local hrp = char and char:FindFirstChild("HumanoidRootPart")
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if not (hrp and hum) then return end
		rocketFlying = true
		hum.PlatformStand = true
		local bv = Instance.new("BodyVelocity")
		bv.Name = "RocketVelocity"
		bv.MaxForce = Vector3.new(1e6, 1e6, 1e6)
		bv.P = 6000
		bv.Velocity = Vector3.new(0, 12, 0)
		bv.Parent = hrp
		rocketBV = bv
		rocketHint.Text = "Полёт: WASD — манёвр · Пробел — вверх · Shift — вниз · R — посадка"
	end

	local function toggleFlight()
		if not rocketOwned then
			showToast("VIP-ракета «Комета» продаётся в «Магазине улучшений» на торговой площади (Game Pass).", nil)
			return
		end
		if rocketFlying then stopFlight() else startFlight() end
	end

	local function setRocket(owned: boolean)
		rocketOwned = owned
		rocketHint.Visible = owned
		if owned then
			if rocketModel then return end
			local m = Instance.new("Model")
			m.Name = "VipRocket"
			local function rpart(name: string, shape: Enum.PartType, size: Vector3, color: Color3, material: Enum.Material, rel: CFrame): Part
				local p = Instance.new("Part")
				p.Name = name
				p.Shape = shape
				p.Size = size
				p.Color = color
				p.Material = material
				p.Anchored = true
				p.CanCollide = false
				p.CanQuery = false
				p.CanTouch = false
				p.CastShadow = false
				p.TopSurface = Enum.SurfaceType.Smooth
				p.BottomSurface = Enum.SurfaceType.Smooth
				p.CFrame = rel
				p.Parent = m
				return p
			end
			rpart("Body", Enum.PartType.Cylinder, Vector3.new(2.6, 1.0, 1.0), Color3.fromHex("#E8ECF5"), Enum.Material.Metal, CFrame.new(0, 0, 0.4) * CFrame.Angles(0, 0, math.rad(90)))
			rpart("Nose", Enum.PartType.Ball, Vector3.new(1.0, 1.0, 1.0), Color3.fromHex("#FF5A6E"), Enum.Material.Neon, CFrame.new(0, 1.55, 0.4))
			rpart("Window", Enum.PartType.Ball, Vector3.new(0.46, 0.46, 0.46), Color3.fromHex("#8FE0FF"), Enum.Material.Neon, CFrame.new(0, 0.6, 0.88))
			rpart("FinL", Enum.PartType.Block, Vector3.new(0.16, 0.9, 0.7), Color3.fromHex("#FF5A6E"), Enum.Material.Metal, CFrame.new(-0.62, -1.0, 0.55) * CFrame.Angles(0, 0, math.rad(-18)))
			rpart("FinR", Enum.PartType.Block, Vector3.new(0.16, 0.9, 0.7), Color3.fromHex("#FF5A6E"), Enum.Material.Metal, CFrame.new(0.62, -1.0, 0.55) * CFrame.Angles(0, 0, math.rad(18)))
			local flame = rpart("Flame", Enum.PartType.Ball, Vector3.new(0.72, 0.72, 0.72), Color3.fromHex("#FFB347"), Enum.Material.Neon, CFrame.new(0, -1.5, 0.4))
			local fl = Instance.new("PointLight")
			fl.Color = Color3.fromHex("#FFB347")
			fl.Brightness = 2.2
			fl.Range = 9
			fl.Parent = flame
			m.Parent = workspace
			rocketModel = m
			rocketFlame = flame
		else
			stopFlight()
			if rocketModel then
				rocketModel:Destroy()
				rocketModel = nil
				rocketFlame = nil
			end
		end
	end

	-- Полёт: направление относительно камеры (WASD), высота (Пробел/Shift).
	RunService.Heartbeat:Connect(function()
		if not rocketFlying then return end
		local char = player.Character
		local hrp = char and char:FindFirstChild("HumanoidRootPart")
		if not (hrp and rocketBV and rocketBV.Parent) then
			stopFlight()
			return
		end
		local cam = workspace.CurrentCamera
		local look = cam and cam.CFrame.LookVector or hrp.CFrame.LookVector
		local flat = Vector3.new(look.X, 0, look.Z)
		if flat.Magnitude < 0.05 then flat = Vector3.new(0, 0, -1) end
		flat = flat.Unit
		local right = Vector3.new(-flat.Z, 0, flat.X)
		local move = Vector3.new(0, 0, 0)
		if UserInputService:IsKeyDown(Enum.KeyCode.W) then move += flat end
		if UserInputService:IsKeyDown(Enum.KeyCode.S) then move -= flat end
		if UserInputService:IsKeyDown(Enum.KeyCode.D) then move += right end
		if UserInputService:IsKeyDown(Enum.KeyCode.A) then move -= right end
		local up = 0
		if UserInputService:IsKeyDown(Enum.KeyCode.Space) then up += 1 end
		if UserInputService:IsKeyDown(Enum.KeyCode.LeftShift) or UserInputService:IsKeyDown(Enum.KeyCode.RightShift) then up -= 1 end
		local speed = math.max(10, tonumber(ROCKET_CFG.flySpeed) or 55)
		local vel = move * speed
		if up ~= 0 then
			vel = vel + Vector3.new(0, up * speed * 0.5, 0)
		elseif move.Magnitude < 0.05 then
			vel = Vector3.new(0, 2.5, 0) -- без ввода — лёгкое парение
		end
		-- потолок 140 студов, пол 3.2 студента над нулём
		local y = hrp.Position.Y
		if y > 140 and vel.Y > 0 then vel = Vector3.new(vel.X, 0, vel.Z) end
		if y < 3.2 and vel.Y < 0 then vel = Vector3.new(vel.X, 0, vel.Z) end
		rocketBV.Velocity = vel
	end)

	UserInputService.InputBegan:Connect(function(input, gp)
		if gp then return end
		if input.KeyCode == Enum.KeyCode.R and rocketOwned and not hatchGui.Enabled then
			toggleFlight()
		end
	end)
	player.CharacterRemoving:Connect(function()
		stopFlight()
	end)
	pcall(function()
		MarketplaceService.PromptGamePassPurchaseFinished:Connect(function(plr, passId, wasPurchased)
			if plr == player and wasPurchased then
				local expect = math.floor(tonumber(ROCKET_CFG.passId) or 0)
				if expect <= 0 or passId == expect then
					kioskEvent:FireServer("checkPass")
				end
			end
		end)
	end)

	local function updateRocket()
		if not rocketModel then return end
		local char = player.Character
		local root = char and (char:FindFirstChild("UpperTorso") or char:FindFirstChild("Torso") or char:FindFirstChild("HumanoidRootPart"))
		if not (root and root:IsA("BasePart")) then return end
		if rocketFlying then
			-- в полёте ракета под ногами, персонаж «стоит» на ней, пламя пульсирует
			rocketModel:PivotTo(root.CFrame * CFrame.new(0, -2.15, 0.25))
			if rocketFlame then rocketFlame.Size = Vector3.new(0.95 + 0.22 * math.sin(os.clock() * 24), 0.95, 0.95) end
		else
			rocketModel:PivotTo(root.CFrame * CFrame.new(0, 0.1, 1.0))
			if rocketFlame then rocketFlame.Size = Vector3.new(0.72, 0.72, 0.72) end
		end
	end

	-- ── ПИТОМЕЦ-СПУТНИК (v8.34): модель питомца из инвентаря летает рядом ──
	local companionModel: Model? = nil
	local companionSig = ""
	local function updateCompanion(rosterTbl: any)
		local bag = type(rosterTbl.bag) == "table" and rosterTbl.bag or {}
		local cid = rosterTbl.companion
		local pet = nil
		if cid ~= nil then
			for _, p in ipairs(bag) do
				if type(p) == "table" and p.id == cid then pet = p break end
			end
		end
		if not pet then
			if companionModel then
				companionModel:Destroy()
				companionModel = nil
			end
			companionSig = ""
			return
		end
		local sig = string.format("%s|%s|%s|%s|%s", tostring(pet.id), tostring(pet.sp), tostring(pet.r), tostring(pet.season), tostring(pet.bonus))
		if not companionModel or companionSig ~= sig then
			if companionModel then companionModel:Destroy() end
			companionModel = buildPetLook(pet)
			companionSig = sig
			if companionModel then
				companionModel.Name = "PetCompanion"
				companionModel.Parent = workspace
			end
		end
		local char = player.Character
		local hrp = char and char:FindFirstChild("HumanoidRootPart")
		if companionModel and hrp then
			local t = os.clock()
			local bob = math.sin(t * 2.2) * 0.35
			-- парит справа-сзади над плечом; в полёте на ракете — чуть выше и сбоку
			local off = if rocketFlying then CFrame.new(2.8, 2.3 + bob, 2.4) else CFrame.new(1.9, 2.1 + bob, 1.5)
			companionModel:PivotTo(hrp.CFrame * off * CFrame.Angles(0, math.rad(16 * math.sin(t * 1.3)), 0))
		end
	end

	-- ── СКИНЫ ЦЕХОВ (v8.34): перекрас неоновых элементов СВОИХ цехов ──
	local skinsApplied = ""
	local skinParts: { any }? = nil
	local SKIN_PATTERNS = { "DoorNeon", "CeilingLightStrip", "FloorLightRing", "WallLightSeam", "VaultPathGlow", "VaultCeilStrip", "VaultFloorGlow", "BandGlow", "FlaskOrb", "FlaskLiquid", "FlaskMeniscus", "FlaskFill" }
	local function collectSkinParts(): { any }
		local out = {}
		local map = workspace:FindFirstChild("Map")
		local plots = map and map:FindFirstChild("Plots")
		local uid = player.UserId
		for _, plot in ipairs(plots and plots:GetChildren() or {}) do
			if plot:IsA("Model") and plot:GetAttribute("OwnerUserId") == uid then
				for _, d in ipairs(plot:GetDescendants()) do
					if d:IsA("BasePart") then
						for _, pat in ipairs(SKIN_PATTERNS) do
							if string.find(d.Name, pat, 1, true) then
								table.insert(out, { part = d, color = d.Color })
								break
							end
						end
					end
				end
			end
		end
		return out
	end
	local function applySkin(rosterTbl: any)
		local map = workspace:FindFirstChild("Map")
		if not (map and map:FindFirstChild("Plots")) then return end
		local skinId = tostring(rosterTbl.skin or "classic")
		local cfg = (PETMAP.Skins and PETMAP.Skins[skinId]) or nil
		local target = if skinId ~= "classic" and type(cfg) == "table" then skinId else "classic"
		-- участок могли пересобрать (перезаход/смена владельца) — пересобираем список деталей
		if not skinParts or #skinParts == 0 or (skinParts[1] and not skinParts[1].part.Parent) then
			skinParts = collectSkinParts()
			skinsApplied = ""
			if #skinParts == 0 then return end
		end
		if target == skinsApplied then return end
		local color = if target ~= "classic" then cfg.color else nil
		for _, it in ipairs(skinParts) do
			if it.part.Parent then
				local newColor = color or it.color
				if it.part.Color ~= newColor then it.part.Color = newColor end
			end
		end
		skinsApplied = target
	end

	-- ── ЕЖЕДНЕВНЫЕ ЗАДАНИЯ И СТРИК (v8.34) ──
	local questsGui, questsPanel = makeWindow("KioskQuestsGui", "ЕЖЕДНЕВНЫЕ ЗАДАНИЯ", 720, 600, Color3.fromHex("#FFD36E"))
	local questsInfo = newLabel(questsPanel, "Info", UDim2.new(0, 24, 0, 52), UDim2.new(1, -48, 0, 26), Enum.Font.GothamBold, GOLD)
	local questsSub = newLabel(questsPanel, "Sub", UDim2.new(0, 24, 0, 80), UDim2.new(1, -48, 0, 22), Enum.Font.Gotham, MUTED)
	questsSub.Text = "Задания обновляются каждый день в 00:00 UTC. Награда растёт со стриком: +10% за каждый день подряд (до +100%)."
	local questsScroll = newScroll(questsPanel, "List", UDim2.new(0, 18, 0, 108), UDim2.new(1, -36, 1, -122), Color3.fromHex("#FFD36E"))
	local questsSig = ""

	local function refreshQuests(rosterTbl: any)
		local q = type(rosterTbl.quests) == "table" and rosterTbl.quests or {}
		local qcfg = PETMAP.Quests or {}
		local list = type(qcfg.List) == "table" and qcfg.List or {}
		local streak = math.floor(tonumber(q.streak) or 0)
		local best = math.floor(tonumber(q.best) or 0)
		local qProg = type(q.progress) == "table" and q.progress or {}
		local qDone = type(q.done) == "table" and q.done or {}
		local qClaimed = type(q.claimed) == "table" and q.claimed or {}
		local sigParts = { tostring(q.day), tostring(streak), tostring(best) }
		for _, qd in ipairs(list) do
			table.insert(sigParts, string.format("%s=%s/%s/%s", tostring(qd.id), tostring(qProg[qd.id] or 0), tostring(qDone[qd.id]), tostring(qClaimed[qd.id])))
		end
		local sig = table.concat(sigParts, "|")
		if sig == questsSig then return end
		questsSig = sig
		local mult = 1 + math.min(qcfg.StreakBonusMax or 1, math.max(0, streak - 1) * (qcfg.StreakBonusPerDay or 0.1))
		questsInfo.Text = string.format("Стрик: %d дн. · рекорд: %d дн. · бонус к награде: +%d%%", streak, best, math.floor((mult - 1) * 100 + 0.5))
		clearChildren(questsScroll)
		for i, qd in ipairs(list) do
			local prog = math.floor(tonumber(qProg[qd.id]) or 0)
			local target = math.max(1, math.floor(tonumber(qd.target) or 1))
			local done = qDone[qd.id] == true or prog >= target
			local claimed = qClaimed[qd.id] == true
			local coins = math.floor((tonumber(qd.rewardCoins) or 0) * mult + 0.5)
			local dna = math.floor((tonumber(qd.rewardDna) or 0) * mult + 0.5)
			local row = Instance.new("Frame")
			row.Name = "Quest_" .. tostring(qd.id)
			row.Size = UDim2.new(1, -8, 0, 92)
			row.LayoutOrder = i
			row.BackgroundColor3 = if claimed then Color3.fromHex("#1A2033") else ROW
			row.BackgroundTransparency = 0.1
			row.BorderSizePixel = 0
			row.Parent = questsScroll
			addCorner(row, 12)
			newStripe(row, if claimed then GREY elseif done then GREEN else GOLD)
			local nm = newLabel(row, "Name", UDim2.new(0, 20, 0, 6), UDim2.new(1, -240, 0, 28), Enum.Font.FredokaOne, if claimed then GREY else CREAM)
			nm.Text = string.format("%d. %s%s", i, tostring(qd.name), if claimed then " ✓" else "")
			local sub = newLabel(row, "Sub", UDim2.new(0, 20, 0, 36), UDim2.new(1, -240, 0, 22), Enum.Font.Gotham, MUTED)
			sub.Text = string.format("Прогресс: %d из %d · награда: +%s $ и +%d ДНК", math.min(prog, target), target, fmt(coins), dna)
			local bar = Instance.new("Frame")
			bar.Name = "Bar"
			bar.Position = UDim2.new(0, 20, 0, 64)
			bar.Size = UDim2.new(1, -240, 0, 12)
			bar.BackgroundColor3 = Color3.fromHex("#151B2C")
			bar.BorderSizePixel = 0
			bar.Parent = row
			addCorner(bar, 6)
			local fill = Instance.new("Frame")
			fill.Name = "Fill"
			fill.Size = UDim2.new(math.clamp(prog / target, 0, 1), 0, 1, 0)
			fill.BackgroundColor3 = if done then GREEN else GOLD
			fill.BorderSizePixel = 0
			fill.Parent = bar
			addCorner(fill, 6)
			local canClaim = done and not claimed
			local btn = newButton(row, "Claim", UDim2.new(1, -12, 0.5, 0), UDim2.fromOffset(200, 48), Vector2.new(1, 0.5),
				if canClaim then GREEN else GREY, if canClaim then DARK else CREAM,
				if claimed then "Получено ✓" elseif done then string.format("Забрать · +%s $", fmt(coins)) else string.format("%d / %d", math.min(prog, target), target))
			btn.Active = canClaim
			local qid = qd.id
			btn.Activated:Connect(function()
				if canClaim then kioskEvent:FireServer("claimQuest", qid) end
			end)
		end
	end

	local function openFeatureWindow(kind: string, info: any)
		if kind == "shop" then
			shopSig = ""
			shopGui.Enabled = true
			refreshShop((getRoster()))
		elseif kind == "bio" then
			bioSig = ""
			bioGui.Enabled = true
			refreshBio((getRoster()))
		elseif kind == "research" then
			researchData = info
			researchGui.Enabled = true
			renderResearch()
			kioskEvent:FireServer("researchInfo")
		elseif kind == "museum" then
			museumSig = ""
			museumGui.Enabled = true
			refreshMuseum((getRoster()))
		elseif kind == "rating" then
			ratingGui.Enabled = true
			renderRating(info)
			kioskEvent:FireServer("ratingInfo")
		elseif kind == "trade" then
			tradeGui.Enabled = true
			kioskEvent:FireServer("trade", "open")
		elseif kind == "quests" then
			questsSig = ""
			questsGui.Enabled = true
			refreshQuests((getRoster()))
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
		if held.kind == "egg" then
			-- v8.29: в руках — та же проработанная модель яйца (рецепт), масштаб 0.34
			buildEggModel(if held.rarity == "Season1" then "Vip" else held.rarity, "full", false, model)
			model.WorldPivot = CFrame.new(0, 1.5, 0)
			model:ScaleTo(0.34)
			heldVisualIsEgg = true
		elseif held.kind == "pet" and type(held.pet) == "table" then
			local pet = held.pet
			local patron = findPatron(pet.sp)
			if not patron then model:Destroy(); return nil end
			local body = Instance.new("Part")
			body.Name = "Body"
			body.Shape = Enum.PartType.Ball
			body.Size = Vector3.new(2.2, 2.2, 2.2)
			body.Color = patron.body
			body.Material = Enum.Material.SmoothPlastic
			body.Anchored = true
			body.CanCollide = false
			body.CanQuery = false
			body.CanTouch = false
			body.CastShadow = false
			body.CFrame = CFrame.new()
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
				eye.CastShadow = false
				eye.CFrame = body.CFrame * CFrame.new(sx, 0.25, -1.0)
				eye.Parent = model
			end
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
	local lastPlaceCollect = 0
	local PLACE_PROMPTS_EXPECTED = ((PETMAP.Plots and PETMAP.Plots.Count) or 8) * 3 * ((PETMAP.Slots and PETMAP.Slots.Count) or 10)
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
								local placePr = pad and pad:FindFirstChild("PlacePrompt")
								local takePr = pad and pad:FindFirstChild("TakePrompt")
								if (placePr and placePr:IsA("ProximityPrompt")) or (takePr and takePr:IsA("ProximityPrompt")) then
									table.insert(placePrompts, {
										place = placePr, take = takePr,
										slotModel = sm, factory = factory, slot = slot, plot = plot,
									})
								end
							end
						end
					end
				end
			end
		end
	end

	local function refreshPlacePrompts(rosterTbl: any)
		-- пока не собраны все PlacePrompt-ы (репликация идёт по кадрам) — пересобираем
		if #placePrompts < PLACE_PROMPTS_EXPECTED and os.clock() - lastPlaceCollect > 1.5 then
			lastPlaceCollect = os.clock()
			collectPlacePrompts()
		end
		local uid = player.UserId
		local holdingPet = type(rosterTbl.held) == "table" and rosterTbl.held.kind == "pet"
		for _, it in ipairs(placePrompts) do
			local owner = it.plot:GetAttribute("OwnerUserId")
			local mine = owner == uid
			local open = it.slotModel and it.slotModel:GetAttribute("SlotOpen") == true
			local bySlot = rosterTbl[it.factory]
			local occupied = type(bySlot) == "table" and (bySlot[it.slot] ~= nil or bySlot[tostring(it.slot)] ~= nil)
			-- «Поставить питомца» — в руках питомец, место моё, открыто и пусто
			local wantPlace = holdingPet and mine and open and not occupied
			-- «Снять питомца» (v8.30) — место моё, открыто и занято (руки могут быть пусты или с предметом)
			local wantTake = mine and open and occupied
			if it.place and it.place.Parent and it.place.Enabled ~= wantPlace then
				it.place.Enabled = wantPlace
			end
			if it.take and it.take.Parent and it.take.Enabled ~= wantTake then
				it.take.Enabled = wantTake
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
		local mult = rosterMult(rosterTbl)
		if type(held) == "table" and held.kind == "egg" then
			local eggInfo = findEggByRarity(held.rarity)
			local col = (eggInfo and eggInfo.color) or GOLD
			heldHint.TextColor3 = col
			-- v8.35: у сезонного яйца — «(сезон N)» вместо технического ключа Season1
			local eggTag = if eggInfo and eggInfo.season then string.format("сезон %d", eggInfo.seasonNumber or 1) else tostring(held.rarity)
			heldHint.Text = string.format("В руках: яйцо «%s» (%s) · ЛКМ — открыть", tostring(eggInfo and eggInfo.name or "?"), eggTag)
			heldHint.Visible = true
		elseif type(held) == "table" and held.kind == "pet" and type(held.pet) == "table" then
			local p = held.pet
			local rar = RAR[p.r] or RAR.Common
			heldHint.TextColor3 = rar.color
			heldHint.Text = string.format("В руках: %s%s «%s» [%s] %d%% · подойдите к свободному месту и нажмите E",
				tostring(p.name), if p.season then " ★" else "", petTitle(p), tostring(p.r), math.floor(petPct(p, bonus, mult) + 0.5))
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
		elseif kind == "openEggMenu" then
			-- v8.31: меню покупки яиц открывается по E у прилавка (промпт «Открыть меню»)
			eggMenuShow()
		elseif kind == "hatched" then
			showHatch(payload)
		elseif kind == "openFeature" and type(payload) == "table" then
			-- v8.33: промпты концепции (магазин, лаборатория эволюции, журнал, музей, рейтинг, обмен)
			openFeatureWindow(tostring(payload.kind or ""), payload.info)
		elseif kind == "researchInfo" and type(payload) == "table" then
			researchData = payload
			renderResearch()
		elseif kind == "ratingInfo" and type(payload) == "table" then
			renderRating(payload)
		elseif kind == "tradeState" and type(payload) == "table" then
			renderTrade(payload)
		elseif kind == "rocketState" and type(payload) == "table" then
			setRocket(payload.owned == true)
		elseif kind == "promptPass" and type(payload) == "table" then
			pcall(function() MarketplaceService:PromptGamePassPurchase(player, payload.passId) end)
		elseif kind == "companionPixie" and type(payload) == "table" then
			-- v8.34: спутник нашёл «пылинку» (+монеты, +ДНК)
			showToast(string.format("Спутник %s нашёл пылинку: +%d $ и +%d ДНК", tostring(payload.name or "—"), math.floor(tonumber(payload.coins) or 0), math.floor(tonumber(payload.dna) or 0)), "Rare")
		end
	end)

	-- общий цикл: ростер → 3D-предмет в руках, подсказка, PlacePrompt-ы, hotbar, списки
	task.spawn(function()
		while true do
			task.wait(0.25)
			local rosterTbl, json = getRoster()
			updateHeldVisual(rosterTbl.held)
			refreshHeldUi(rosterTbl)
			refreshPlacePrompts(rosterTbl)
			refreshHotbar(rosterTbl, json)
			if bagPanel.Visible then refreshBag(rosterTbl) end
			if eggGui.Enabled then refreshEggMenu(false) end
			if sellGui.Enabled then refresh() end
			-- v8.33: окна концепции
			if shopGui.Enabled then refreshShop(rosterTbl) end
			if bioGui.Enabled then refreshBio(rosterTbl) end
			if museumGui.Enabled then refreshMuseum(rosterTbl) end
			if questsGui.Enabled then refreshQuests(rosterTbl) end
			refreshStealPrompts()
			updateCompanion(rosterTbl)
			applySkin(rosterTbl)
			updateRocket()
			featureTimer += 0.25
			if featureTimer >= 1.0 then
				featureTimer = 0
				if researchGui.Enabled then kioskEvent:FireServer("researchInfo") end
				if ratingGui.Enabled then kioskEvent:FireServer("ratingInfo") end
			end
		end
	end)

	-- меню яиц по E у прилавка (EggMenuPoint) закрывается при уходе дальше 18 студов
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
	local EGG_MENU_HIDE = 18.0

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
			-- v8.31: меню само НЕ открывается — только по E на промпте киоска;
			-- если игрок ушёл далеко от прилавка, открытое меню закрывается
			if dist >= EGG_MENU_HIDE then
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
