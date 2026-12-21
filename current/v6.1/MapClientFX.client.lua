--!nonstrict
--[[
	MapClientFX v6.1 — сегментный SlotGlow, локальные анимации, LOD и авто-режим качества.
	Путь: StarterPlayer/StarterPlayerScripts/MapClientFX  (LocalScript)

	Что делает:
	  1) авто-качество: на слабых устройствах гасит пульс/блум (SavedQualityLevel сравниваем ЧИСЛОМ);
	  2) Spin     — вращение одиночных деталей (монета, тарелка);
	  3) SpinModel— вращение моделей целиком (шестерёнки, вентиляторы);
	  4) Pulse    — мягкое мерцание неона и «пара» (шары с тегом Pulse);
	  5) SlotGlow — два десятисегментных SurfaceGui-ободка на слот; дальние GUI отключаются,
     скрытые места (SlotState = "hidden", их снял сервер после покупки) не светятся;
	  6) LOD      — участки: полный / сводка / выгружен + билборды по дистанции;
	  7) чистка декора, если StreamingEnabled выключен.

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
--  а двигает их клиент. Поэтому интерьер живой, а в бюджете карты не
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

-- Кривая удара пресса: быстрое падение, короткая пауза, медленный подъём.
local function pressCurve(f: number): number
	local down, hold = 0.25, 0.12
	local function smooth(u: number): number
		return u * u * (3 - 2 * u)
	end
	if f < down then return smooth(f / down) end
	if f < down + hold then return 1 end
	return 1 - smooth((f - down - hold) / (1 - down - hold))
end

local function applyMotion(p: BasePart, t: number)
	local kind = p:GetAttribute("MotionKind")
	if not kind then return end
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
		p.CFrame = base.cf * CFrame.new(vec * (amp * (f - phase)))
		if f < 0.07 then
			fade = (0.07 - f) / 0.07
		elseif f > 0.93 then
			fade = (f - 0.93) / 0.07
		end
	elseif kind == "press" then
		p.CFrame = base.cf * CFrame.new(vec * (amp * pressCurve(f)))
	elseif kind == "wave" then
		p.CFrame = base.cf * CFrame.new(vec * (amp * math.sin(2 * math.pi * f)))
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
		p.CFrame = base.cf * CFrame.new(vec * (amp * f))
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
--  7. СТАРТ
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

print(string.format("[MapClientFX] v6.1 запущен · low-end: %s · участков в LOD: %d · SlotGlow SurfaceGui: %d",
	tostring(LOW_END), #plots, #slotGlowGuis))
