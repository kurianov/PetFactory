--!nonstrict
--[[
	MapClientFX — всё «дыхание» карты живёт на клиенте, сервер ничего не тратит.
	Путь: StarterPlayer/StarterPlayerScripts/MapClientFX  (LocalScript)

	Что делает:
	  1) Авто-качество: на слабых устройствах гасит частицы/свет/блум.
	  2) LOD билбордов: вблизи — полная подпись, вдали — только число, очень вдали — выкл.
	  3) Пульс неоновых колец у слотов и вращение «монет/иконок» (тег Spin).
	  4) Дистанционная чистка декора — страховка, если streaming отключён.

	Важно: НЕ трогаем ничего, что влияет на геймплей. Только визуал.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")
local Lighting = game:GetService("Lighting")
local UserInputService = game:GetService("UserInputService")

local player = Players.LocalPlayer
local camera = workspace.CurrentCamera

local CFX = {}

-- ════════════════════════════════════════════════════════
--  НАСТРОЙКИ (правь тут)
-- ══════════════════════════════════════════════════════════════
local SETTINGS = {
	BillboardFullDistance = 45,     -- ближе — крупный размер
	BillboardFarDistance  = 90,     -- дальше — выключить
	SlotPulseDistance     = 200,    -- дальше — не мигаем кольцами (30 цехов на карте!)
	PlotDetailedDistance  = 180,    -- ближе — «полный » участок (питомцы, подписи)
	PlotSummaryDistance   = 420,    -- 180..420 — только сводка участка
	DecorCullDistance     = 260,    -- дальше — скрыть декор (если нет streaming)
	UpdateInterval        = 0.2,    -- как часто пересчитываем LOD (5 раз/сек)
	PulseSpeed            = 2.2,
	PulseRange            = 0.12,   -- ±12% яркости кольца
}

-- ═════════════════════════════════════════════════════════════
--  1. АВТО-КАЧЕСТВО
-- ═══════════════════════════════════════════════════════════
local function detectLowEnd(): boolean
	-- Мобильные устройства и низкий пресет графики
	if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then
		return true
	end
	local ok, quality = pcall(function()
		return UserSettings():GetService("UserGameSettings").SavedQualityLevel
	end)
	if ok and quality == Enum.SavedQualityLevel.Low then
		return true
	end
	return false
end

local LOW_END = detectLowEnd()

local function applyQuality()
	if LOW_END then
		-- свет без теней и точечных источников дороги
		for _, d in workspace:GetDescendants() do
			if d:IsA("Light") then d.Shadows = false end
		end
		if Lighting:FindFirstChildOfClass("BloomEffect") then
			Lighting:FindFirstChildOfClass("BloomEffect").Enabled = false
		end
		if Lighting:FindFirstChildOfClass("SunRaysEffect") then
			Lighting:FindFirstChildOfClass("SunRaysEffect").Enabled = false
		end
		for _, d in workspace:GetDescendants() do
			if d:IsA("ParticleEmitter") and d.Parent and d.Parent:IsA("BasePart") then
				-- оставляем только крупные «сюжетные» эмиттеры
				if d.Rate < 20 then d.Enabled = false end
			end
		end
		Lighting.GlobalShadows = false
	end
end

task.spawn(applyQuality)

-- ═══════════════════════════════════════════════════════════
--  2. LOD БИЛБОРДОВ
-- ════════════════════════════════════════════════════════════
local billboards: { [BillboardGui]: { baseSize: UDim2, maxDist: number, fullSize: UDim2 } } = {}

local function registerBillboard(bb: BillboardGui)
	if billboards[bb] then return end
	billboards[bb] = {
		baseSize = bb.Size,
		maxDist = bb.MaxDistance > 0 and bb.MaxDistance or SETTINGS.BillboardFarDistance,
		fullSize = UDim2.fromOffset(bb.Size.X.Offset * 1.25, bb.Size.Y.Offset * 1.25),
	}
end

local function scanBillboards(root: Instance)
	for _, d in root:GetDescendants() do
		if d:IsA("BillboardGui") then registerBillboard(d) end
	end
	if root:IsA("BillboardGui") then registerBillboard(root) end
end

scanBillboards(workspace)
workspace.DescendantAdded:Connect(function(d)
	if d:IsA("BillboardGui") then
		-- ждём кадр: Adornee/Position может ещё не быть
		task.defer(registerBillboard, d)
	end
end)
workspace.DescendantRemoving:Connect(function(d)
	if d:IsA("BillboardGui") then billboards[d] = nil end
end)

-- ═══════════════════════════════════════════════════════════
--  3. АНИМАЦИИ: пульс колец, вращение иконок
-- ═══════════════════════════════════════════════════════════
local BASE_RING_COLORS: { [Instance]: Color3 } = {}

local function spinAndPulse(dt: number)
	local t = os.clock()

	local camPos = camera.CFrame.Position

	-- пульс неоновых колец слотов (только рядом — иначе на 30 цехах это лишняя работа)
	for _, ring in CollectionService:GetTagged("SlotGlow") do
		if ring:IsA("BasePart") and (ring.Position - camPos).Magnitude < SETTINGS.SlotPulseDistance then
			if not BASE_RING_COLORS[ring] then BASE_RING_COLORS[ring] = ring.Color end
			local base = BASE_RING_COLORS[ring]
			local k = 1 + math.sin(t * SETTINGS.PulseSpeed) * SETTINGS.PulseRange
			ring.Color = Color3.new(
				math.min(base.R * k, 1),
				math.min(base.G * k, 1),
				math.min(base.B * k, 1)
			)
		end
	end

	-- вращение «монет», иконок, спиралей: тег Spin
	for _, obj in CollectionService:GetTagged("Spin") do
		if obj:IsA("BasePart") and (obj.Position - camPos).Magnitude < SETTINGS.SlotPulseDistance then
			obj.CFrame = obj.CFrame * CFrame.Angles(0, dt * 0.6, 0)
		end
	end
end

-- ═══════════════════════════════════════════════════════════
--  4. LOD-ЦИКЛ (5 раз в секунду — дешевле, чем каждый кадр)
-- ═══════════════════════════════════════════════════════════
local accumulator = 0

RunService.Heartbeat:Connect(function(dt)
	-- анимации каждый кадр (они дешёвые: только цвет + поворот)
	spinAndPulse(dt)

	accumulator += dt
	if accumulator < SETTINGS.UpdateInterval then return end
	accumulator = 0

	local camPos = camera.CFrame.Position

	-- билборды
	for bb, info in billboards do
		if not bb.Parent then
			billboards[bb] = nil
			continue
		end
		local ref = bb.Adornee
		local pos = if ref then (ref :: BasePart).Position else (bb.Parent :: BasePart).Position
		local dist = (pos - camPos).Magnitude

		if dist > info.maxDist then
			bb.Enabled = false
		else
			bb.Enabled = true
			bb.Size = if dist < SETTINGS.BillboardFullDistance then info.fullSize else info.baseSize
		end
	end

	-- LOD УЧАСТКОВ: флаг "Detailed" читают рендерер питомцев и подписи
	for _, plot in CollectionService:GetTagged("Plot") do
		local pivot = plot:GetPivot().Position
		local dist = (pivot - camPos).Magnitude
		local mode = if dist < SETTINGS.PlotDetailedDistance then "full"
			elseif dist < SETTINGS.PlotSummaryDistance then "summary"
			else "off"
		if plot:GetAttribute("LOD") ~= mode then
			plot:SetAttribute("LOD", mode)
		end
	end

	-- страховка от «леса» вдали, если streaming выключен
	if not workspace.StreamingEnabled then
		for _, decor in CollectionService:GetTagged("Decor") do
			if decor:IsA("Model") and decor.PrimaryPart then
				local d = (decor.PrimaryPart.Position - camPos).Magnitude
				local shouldShow = d < SETTINGS.DecorCullDistance
				if decor:GetAttribute("Hidden") ~= (not shouldShow) then
					decor:SetAttribute("Hidden", not shouldShow)
					for _, p in decor:GetDescendants() do
						if p:IsA("BasePart") then
							p.LocalTransparencyModifier = shouldShow and 0 or 1
						end
					end
				end
			end
		end
	end
end)

return CFX
