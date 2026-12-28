--!nonstrict
--[[
	ServerMain v6.2 «pet entities» (на базе фабрик Igra)
	Путь: ServerScriptService/ServerMain (Script)

	Сборка: свет → земля 520×520 → двор 260×260 с хабом, палатками и аркой
	→ восемь участков (v8.10: без кольцевой, общественных зданий, леса и холмов).
	До создания карты запускается MapConfig.validate(): SAT-проверки планировки,
	входов, зон интерьера, слотов и уровней; после сборки PlotBuilder проверяет
	каждую интерьерную BasePart против стен, дверей, слотов и её InteriorZone.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local Lighting = game:GetService("Lighting")

local MapConfig = require(ReplicatedStorage.Shared.MapConfig)
local MapBuilder = require(ReplicatedStorage.Shared.MapBuilder)
local PlotBuilder = require(ReplicatedStorage.Shared.PlotBuilder)
local PlotService = require(ServerScriptService.PlotService)
local VaultService = require(ServerScriptService.VaultService)
local ResearchService = require(ServerScriptService.ResearchService)
local PetService = require(ServerScriptService.PetService)
local SlotService = require(ServerScriptService.SlotService)
local KioskService = require(ServerScriptService.KioskService) -- v8.26: киоск яиц и скупки питомцев

local part = MapBuilder.part
local cyl = MapBuilder.cyl
local ball = MapBuilder.ball
local slope = MapBuilder.slope
local startedAt = os.clock()

local GEOMETRY_OK = MapConfig.validate()

local function darken(color: Color3, amount: number): Color3
	return color:Lerp(Color3.new(0, 0, 0), amount)
end

local function lighten(color: Color3, amount: number): Color3
	return color:Lerp(Color3.new(1, 1, 1), amount)
end

local function pointAt(x: number, y: number, z: number): Vector3
	return Vector3.new(x, y, z)
end

local function makeSignFace(adornee: BasePart, face: Enum.NormalId, text: string, color: Color3, name: string)
	local gui = Instance.new("SurfaceGui")
	gui.Name = name .. "Gui"
	gui.Face = face
	gui.CanvasSize = Vector2.new(768, 192)
	gui.LightInfluence = 0
	gui.Parent = adornee
	local label = Instance.new("TextLabel")
	label.Name = name
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.FredokaOne
	label.TextScaled = true
	label.TextWrapped = true
	label.TextColor3 = color
	label.TextStrokeColor3 = Color3.fromHex("#10131D")
	label.TextStrokeTransparency = 0.3
	label.Text = text
	label.Parent = gui
	return label
end

local function makeDoubleSign(adornee: BasePart, text: string, color: Color3, name: string)
	makeSignFace(adornee, Enum.NormalId.Front, text, color, name .. "Front")
	makeSignFace(adornee, Enum.NormalId.Back, text, color, name .. "Back")
end

local function discTop(center: Vector3, diameter: number, thickness: number, topY: number, color: Color3, material: Enum.Material, name: string, parent: Instance): Part
	return MapBuilder.discAtTop(center, diameter, thickness, topY, color, material, parent, name)
end

-- ═══════════════════════════════════════════════════════════════
--  0. СВЕТ И АТМОСФЕРА
-- ═══════════════════════════════════════════════════════════════
do
	Lighting.ClockTime = 15
	Lighting.Brightness = 2.15
	Lighting.ExposureCompensation = 0.02
	Lighting.EnvironmentDiffuseScale = 0.48
	Lighting.EnvironmentSpecularScale = 0.24
	Lighting.Ambient = Color3.fromRGB(110, 116, 120)
	Lighting.OutdoorAmbient = Color3.fromRGB(150, 162, 168)
	Lighting.GlobalShadows = true
	Lighting.ShadowSoftness = 0.42

	local atmosphere = Lighting:FindFirstChildOfClass("Atmosphere")
	if not atmosphere then
		atmosphere = Instance.new("Atmosphere")
		atmosphere.Parent = Lighting
	end
	atmosphere.Density = 0.25
	atmosphere.Haze = 0.7
	atmosphere.Glare = 0.08
	atmosphere.Color = Color3.fromRGB(204, 225, 235)
	atmosphere.Decay = Color3.fromRGB(120, 150, 156)

	local bloom = Lighting:FindFirstChildOfClass("BloomEffect")
	if not bloom then
		bloom = Instance.new("BloomEffect")
		bloom.Parent = Lighting
	end
	bloom.Intensity = 0.32
	bloom.Size = 18
	bloom.Threshold = 1.25

	local colorCorrection = Lighting:FindFirstChildOfClass("ColorCorrectionEffect")
	if not colorCorrection then
		colorCorrection = Instance.new("ColorCorrectionEffect")
		colorCorrection.Parent = Lighting
	end
	colorCorrection.Saturation = 0.06
	colorCorrection.Contrast = 0.04
	colorCorrection.Brightness = 0.01
end

-- ═══════════════════════════════════════════════════════════════
--  1. КОРЕНЬ КАРТЫ И ПАПКИ — v6.2.6: транзакционная сборка
-- ═══════════════════════════════════════════════════════════════
-- Сборка идёт в staging-папку ВНЕ workspace: карта собирается «за
-- кулисами», проходит проверку целостности и только после успеха
-- атомарно подменяет рабочую карту. Ошибка сборки больше не удаляет
-- рабочую карту — старый «Map» остаётся на месте.
local MAP_NAME = "Map"
local EXPECTED_PLOTS = MapConfig.Plots.Count
local SHOP_NAMES = { "MoneyLab", "ResearchLab", "UpgradeLab" }

local function mapIntegrity(folder: Instance): (boolean, string?)
	local plotsFolder = folder:FindFirstChild("Plots")
	if not plotsFolder then return false, "нет папки Plots" end
	local plots = 0
	for _, ch in ipairs(plotsFolder:GetChildren()) do
		if ch:IsA("Model") and ch.Name:match("^Plot") then
			plots += 1
			for _, s in ipairs(SHOP_NAMES) do
				if not ch:FindFirstChild(s) then
					return false, string.format("%s: нет цеха %s", ch.Name, s)
				end
			end
		end
	end
	if plots ~= EXPECTED_PLOTS then
		return false, string.format("участков %d, ожидалось %d", plots, EXPECTED_PLOTS)
	end
	return true, nil
end

local Map = Instance.new("Folder")
Map.Name = MAP_NAME
-- staging: НЕ parent — карта собирается «за кулисами»

local plots
local BUILD_OK, BUILD_ERR = pcall(function()
local folders = {}
for _, name in { "Ground", "Roads", "Hub", "Plots", "Collision" } do
	local folder = Instance.new("Folder")
	folder.Name = name
	folder.Parent = Map
	folders[name] = folder
end

MapBuilder.reset(MapConfig.Budgets.YieldEveryNParts)

-- ═══════════════════════════════════════════════════════════════
--  2. ОДНОТОННАЯ ЗЕМЛЯ И НЕВИДИМАЯ ГРАНИЦА
--  SmoothPlastic убирает контрастную полосатую текстуру Grass на больших полях.
-- ═══════════════════════════════════════════════════════════════
part({
	pos = Vector3.new(0, -2, 0),
	size = Vector3.new(MapConfig.World.GroundSize, 4, MapConfig.World.GroundSize),
	color = MapConfig.color("Ground"), material = Enum.Material.SmoothPlastic,
	name = "Ground", collide = true, shadow = false, parent = folders.Ground,
})
do
	local radius = MapConfig.World.FenceRadius
	for _, cfg in {
		{ Vector3.new(0, 30, radius), Vector3.new(radius * 2, 60, 4) },
		{ Vector3.new(0, 30, -radius), Vector3.new(radius * 2, 60, 4) },
		{ Vector3.new(radius, 30, 0), Vector3.new(4, 60, radius * 2) },
		{ Vector3.new(-radius, 30, 0), Vector3.new(4, 60, radius * 2) },
	} do
		part({
			pos = cfg[1], size = cfg[2], transparency = 1,
			name = "Boundary", collide = true, parent = folders.Collision,
		})
	end
end

-- ═══════════════════════════════════════════════════════════════
--  4. ДВОР 260×260 (v8.10: только площадка и базы — без кольцевой,
--     угловых скверов, леса и холмов). Базы 130×130 стоят впритык вокруг
--     двора (CourtHalf 130); внутри — каменное основание, 8 дорожек к воротам
--     и 4 клумбы-сада.
-- ═══════════════════════════════════════════════════════════════
do
	local levels = MapConfig.SurfaceLevels
	local P = MapConfig.Plots
	local H = MapConfig.Hub
	local topY = levels.RingRoadTop
	local walkTop = levels.RingInteriorTop
	local borderC = MapConfig.color("Border")
	local stoneC = MapConfig.color("Stone")
	local court = P.CourtHalf
	local half = P.Size.X / 2
	local function slab(name: string, cx: number, cz: number, sx: number, sz: number, color: Color3, material: Enum.Material, top: number, collides: boolean)
		return part({
			pos = Vector3.new(cx, top / 2, cz),
			size = Vector3.new(sx, top, sz),
			color = color, material = material,
			name = name, collide = collides == true, shadow = false, parent = folders.Roads,
		})
	end
	-- Двор: каменное основание 2×CourtHalf (260×260) на уровне улицы.
	slab("CourtBase", 0, 0, court * 2, court * 2, borderC, Enum.Material.Cobblestone, topY, true)

	-- Дорожки двора v8.24: простая плита в оттенке забора своей базы — без
	-- мрамора, неона и медальонов после выхода из базы (мраморная аллея
	-- остаётся внутри участка, PathMain). Дорожка идёт по лучу «центр хаба →
	-- ворота участка» (излом, как до v8.20), но теперь полностью и заподлицо
	-- примыкает к PathMain: у ворот — треугольный клин GateWalkKink с верхом
	-- на уровне PathMain (PlotPathTop − BaseDrop = 0.76) и шириной ровно по
	-- торцу плиты PathMain (EntryPathWidth 14, от угла до угла), дальше — прямая
	-- полоса GateWalk постоянной ширины 14·cos θ ≈ 12.52, спускающаяся от 0.76
	-- у ворот до 0.68 (RingInteriorTop) на круге хаба r = 104, где она уходит
	-- под кольцо брусчатки (r = 90…104), и выходящая к кругу точно на луче к
	-- телепорт-паду своего участка (r = 84).
	local hubR = H.Radius
	local SLAB_HALF = P.EntryPathWidth / 2                  -- 7: полуширина плиты PathMain
	local WALK_TOP = levels.PlotPathTop - P.BaseDrop        -- 0.76: верх PathMain в мире
	local WALK_THICK = 0.26                                 -- как у плиты PathMain
	local HUB_GATE_TOP = walkTop                            -- 0.68 у круга хаба (0.08 над двором)
	local KINK_ROT_Z = CFrame.Angles(0, 0, math.rad(90))    -- WedgePart: треугольник в плане, толщина по вертикали
	for i = 1, P.Count do
		local gate = MapConfig.Plots.localToWorld(i, 0, -half)
		local gx, gz = gate.X, gate.Z
		local dist = math.sqrt(gx * gx + gz * gz)
		local ux, uz = -gx / dist, -gz / dist               -- ворота → центр хаба (наружу)
		local px, pz = -uz, ux                              -- перпендикуляр к лучу
		local gv = P.frame(i).RightVector                   -- вдоль линии ворот (локальная X участка)
		local glinex, glinez = gv.X, gv.Z
		local cosT = math.abs(glinex * px + glinez * pz)    -- |g·p| = cos угла луча с нормалью ворот (0.8944)
		local sinT = math.abs(glinex * ux + glinez * uz)    -- |g·u| = sin того же угла (0.4472)
		local wHalf = SLAB_HALF * cosT                      -- ≈ 6.261: полуширина полосы (торец 14 у ворот)
		local sJoin = SLAB_HALF * sinT                      -- ≈ 3.13: стык полосы с клином (s — вдоль луча от ворот)
		local stripeC = P.avenueSlabColor(i)
		local ax, az = gx + SLAB_HALF * glinex, gz + SLAB_HALF * glinez   -- внешние углы торца PathMain
		local bx, bz = gx - SLAB_HALF * glinex, gz - SLAB_HALF * glinez
		-- B' — прямой угол клина: угол полосы на стыке (s = sJoin), лежащий снаружи
		-- участка (за линией ворот); из двух кандидатов берём наружный.
		local look = P.frame(i).LookVector
		local c1x, c1z = gx + sJoin * ux + wHalf * px, gz + sJoin * uz + wHalf * pz
		local c2x, c2z = gx + sJoin * ux - wHalf * px, gz + sJoin * uz - wHalf * pz
		local d1 = (c1x - gx) * look.X + (c1z - gz) * look.Z
		local d2 = (c2x - gx) * look.X + (c2z - gz) * look.Z
		local bpx, bpz = c1x, c1z
		if d2 > d1 then bpx, bpz = c2x, c2z end
		-- Клин GateWalkKink: треугольник A–B–B' (A и B — углы торца PathMain,
		-- правый угол в B'), верх плоский 0.76 — заподлицо с плитой PathMain.
		local eax, eaz = ax - bpx, az - bpz
		local lenA = math.sqrt(eax * eax + eaz * eaz)
		eax /= lenA
		eaz /= lenA
		local ebx, ebz = bx - bpx, bz - bpz
		local lenB = math.sqrt(ebx * ebx + ebz * ebz)
		local yaw = math.atan2(eaz, -eax)
		local yMid = WALK_TOP - WALK_THICK / 2
		local yawCF = CFrame.Angles(0, yaw, 0)
		local cornerOff = yawCF * Vector3.new(lenA / 2, 0, lenB / 2)
		local kink = part({
			pos = CFrame.new(Vector3.new(bpx, yMid, bpz) - cornerOff) * yawCF * KINK_ROT_Z,
			size = Vector3.new(WALK_THICK, lenA, lenB),
			color = stripeC, material = Enum.Material.SmoothPlastic,
			name = "GateWalkKink", collide = true, shadow = false, parent = folders.Roads,
		})
		kink.Shape = Enum.PartType.Wedge
		-- Полоса GateWalk: от стыка B–B' (s = sJoin, верх 0.76) до sEnd скрыто
		-- под кольцом брусчатки хаба; верх линейно спускается до 0.68 на круге r=104.
		local sHub = dist - hubR
		local sEnd = sHub + 2.2
		local slope = (WALK_TOP - HUB_GATE_TOP) / (sHub - sJoin)
		local mLen = sEnd - sJoin
		local sMid = (sJoin + sEnd) / 2
		local nVec = Vector3.new(slope * ux, 1, slope * uz).Unit
		local lDir = Vector3.new(ux, -slope, uz).Unit
		local vX = nVec:Cross(lDir).Unit
		local topMid = Vector3.new(gx + sMid * ux, WALK_TOP - slope * (sMid - sJoin), gz + sMid * uz)
		part({
			pos = CFrame.fromMatrix(topMid - nVec * (WALK_THICK / 2), vX, nVec, vX:Cross(nVec)),
			size = Vector3.new(2 * wHalf, WALK_THICK, mLen),
			color = stripeC, material = Enum.Material.SmoothPlastic,
			name = "GateWalk", collide = true, shadow = false, parent = folders.Roads,
		})
	end
	-- Четыре угловые клумбы-сада во дворе (симметрия поворота 90°).
	local bedOff = court - 36
	local soilC = Color3.fromHex("#6B4F36")
	local trunkC = MapConfig.color("WoodDark")
	local bedCrown = { MapConfig.color("Foliage"), MapConfig.color("FoliageAlt") }
	local bloomCols = { Color3.fromHex("#FF8FB1"), Color3.fromHex("#FFD166"), Color3.fromHex("#7FE3D2"), Color3.fromHex("#C7A0FF") }
	local bedIndex = 0
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			bedIndex += 1
			local bx, bz = sx * bedOff, sz * bedOff
			local bed = MapBuilder.model(string.format("CourtBed_%02d", bedIndex), folders.Hub)
			cyl({ pos = Vector3.new(bx, topY + 0.27, bz), diameter = 26, height = 0.54, color = stoneC, material = Enum.Material.Cobblestone, name = "BedCurb", collide = true, shadow = true, parent = bed })
			cyl({ pos = Vector3.new(bx, topY + 0.66, bz), diameter = 22.4, height = 0.24, color = soilC, material = Enum.Material.SmoothPlastic, name = "BedSoil", collide = false, shadow = false, parent = bed })
			local baseY = topY + 0.78
			cyl({ pos = Vector3.new(bx, baseY + 2.4, bz), diameter = 1.5, height = 4.8, color = trunkC, material = Enum.Material.Wood, name = "BedTrunk", collide = true, shadow = true, parent = bed })
			local crownY = baseY + 4.8
			ball({ pos = Vector3.new(bx, crownY + 2.1, bz), size = Vector3.new(8.6, 6.4, 8.6), color = bedCrown[1], material = Enum.Material.SmoothPlastic, name = "BedCrown", shadow = true, parent = bed })
			ball({ pos = Vector3.new(bx - 2.4, crownY + 1.2, bz + 1.4), size = Vector3.new(5.4, 4.6, 5.4), color = bedCrown[2], material = Enum.Material.SmoothPlastic, name = "BedCrownSide", shadow = true, parent = bed })
			ball({ pos = Vector3.new(bx + 2.6, crownY + 1.0, bz - 1.6), size = Vector3.new(5.0, 4.2, 5.0), color = bedCrown[2], material = Enum.Material.SmoothPlastic, name = "BedCrownSide", shadow = true, parent = bed })
			for f = 1, 6 do
				local fa = math.rad(f * 60 + (bedIndex % 2) * 15)
				ball({ pos = Vector3.new(bx + math.cos(fa) * 7.6, baseY + 0.35, bz + math.sin(fa) * 7.6), diameter = 1.15, color = bloomCols[(f + bedIndex) % #bloomCols + 1], material = Enum.Material.Neon, name = "BedBloom", shadow = false, parent = bed })
			end
		end
	end
end

-- ═══════════════════════════════════════════════════════════════
--  6. ХАБ «ДВЕ ПАЛАТКИ» (v8.9.1): новая площадь, медальон в центре и две
--     палатки по концепции: 180° (запад) — «ПОКУПКА ЯИЦ» (4 яйца с ценами),
--     0° (восток) — «ПРОДАЖА ПИТОМЦЕВ» (витрина питомцев и касса). Стоят
--     напротив друг друга на диаметре, коллинеарном прямой стыка заборов
--     «Кролика» (уч. 7) и «Лягушки» (уч. 8) — это прямая z = 0 через центр;
--     лицом к медальону. Ось север–юг свободна. Плюс пады, фонари и арка.
-- ═══════════════════════════════════════════════════════════════
do
	local H = MapConfig.Hub
	local L = MapConfig.SurfaceLevels
	local hubRoot = folders.Hub
	local center = Vector3.new(0, 0, 0)
	local C = MapConfig.color
	local stone = C("Stone")
	local wood, woodDark = C("Wood"), C("WoodDark")
	local hubC, hubAccent, hubDark = C("Hub"), C("HubAccent"), C("HubDark")
	local tealFloor = C("HubMosaicAlt")
	local sandFloor = C("HubMosaic")
	local lightCream = Color3.fromHex("#FBF2DE")
	local cream = Color3.fromHex("#FFF3DC")
	local trimWood = Color3.fromHex("#F3DFC0")
	local darkBoard = Color3.fromHex("#141826")
	local goldRib = Color3.fromHex("#E7B04B")
	local steel = Color3.fromHex("#3E4350")
	local neonBall = Color3.fromHex("#FFE4AE")
	local glassMat = Enum.Material.Glass
	local neonMat = Enum.Material.Neon
	local metalMat = Enum.Material.Metal
	local plastic = Enum.Material.SmoothPlastic
	local planks = Enum.Material.WoodPlanks
	local cobble = Enum.Material.Cobblestone
	local sandTop = L.HubMosaicAccentTop    -- 1.08: песочная площадь под палатками

	-- ── 6.1 ПЛОЩАДЬ: вложенные диски (граница → крем → бирюзовое кольцо → крем → песок)
	discTop(center, H.Radius * 2, L.HubCobbleTop, L.HubCobbleTop, hubDark, cobble, "HubCobble", hubRoot)
	discTop(center, H.PavedRadius * 2, 0.32, L.HubFloorTop, hubC, plastic, "HubFloor", hubRoot)
	discTop(center, H.TealRingRadius * 2, 0.16, L.HubInlayTop, tealFloor, plastic, "HubTealRing", hubRoot)
	discTop(center, H.CreamRingRadius * 2, 0.16, L.HubMosaicTop, lightCream, plastic, "HubCreamRing", hubRoot)
	discTop(center, H.PlazaRadius * 2, 0.16, L.HubMosaicAccentTop, sandFloor, plastic, "HubPlaza", hubRoot)

	-- ── 6.2 МЕДАЛЬОН В ЦЕНТРЕ (между палатками): бирюзовый круг, кремовое ядро,
	--     золотые ромбы по осям, малые ромбы по диагоналям и золотая бляха
	discTop(center, H.MedallionRadius * 2, 0.16, L.HubMedallionTop, tealFloor, plastic, "MedallionBase", hubRoot)
	discTop(center, H.MedallionCoreRadius * 2, 0.16, L.HubMedallionCoreTop, lightCream, plastic, "MedallionCore", hubRoot)
	local medY = L.HubMedallionCoreTop + 0.03
	for _, deg in { 0, 90, 180, 270 } do
		local a = math.rad(deg)
		part({
			pos = CFrame.new(math.cos(a) * 6.0, medY, math.sin(a) * 6.0) * CFrame.Angles(0, math.rad(45), 0),
			size = Vector3.new(2.3, 0.06, 2.3), color = hubAccent, material = plastic,
			name = "MedallionDiamond", parent = hubRoot,
		})
	end
	for _, deg in { 45, 135, 225, 315 } do
		local a = math.rad(deg)
		part({
			pos = CFrame.new(math.cos(a) * 6.0, medY, math.sin(a) * 6.0) * CFrame.Angles(0, math.rad(45), 0),
			size = Vector3.new(1.45, 0.06, 1.45), color = tealFloor, material = plastic,
			name = "MedallionDiamondSmall", parent = hubRoot,
		})
	end
	discTop(center, 5.2, 0.08, L.HubMedallionCoreTop + 0.08, hubAccent, plastic, "MedallionBoss", hubRoot)
	-- малые золотые ромбы на песке вокруг медальона (по 8 направлениям, перед входом в палатки)
	for _, deg in { 0, 45, 90, 135, 180, 225, 270, 315 } do
		local a = math.rad(deg)
		part({
			pos = CFrame.new(math.cos(a) * 17, sandTop + 0.03, math.sin(a) * 17) * CFrame.Angles(0, math.rad(45), 0),
			size = Vector3.new(1.4, 0.06, 1.4), color = hubAccent, material = plastic,
			name = "PlazaDiamond", parent = hubRoot,
		})
	end

	-- ═══════════════════════════════════════════════════════════
	--  ИНСТРУМЕНТЫ ПАЛАТОК
	-- ═══════════════════════════════════════════════════════════
	local function signFace(adornee: BasePart, face: Enum.NormalId, title: string, tagline: string, titleColor: Color3, tagColor: Color3, name: string)
		local gui = Instance.new("SurfaceGui")
		gui.Name = name .. "Gui"
		gui.Face = face
		gui.CanvasSize = Vector2.new(768, 192)
		gui.LightInfluence = 0
		gui.Parent = adornee
		local t = Instance.new("TextLabel")
		t.Name = name .. "Title"
		t.BackgroundTransparency = 1
		t.Position = UDim2.fromScale(0, 0.02)
		t.Size = UDim2.fromScale(1, 0.63)
		t.Font = Enum.Font.FredokaOne
		t.TextScaled = true
		t.TextWrapped = true
		t.TextColor3 = titleColor
		t.TextStrokeColor3 = Color3.fromHex("#0B0E17")
		t.TextStrokeTransparency = 0.25
		t.Text = title
		t.Parent = gui
		local s = Instance.new("TextLabel")
		s.Name = name .. "Tagline"
		s.BackgroundTransparency = 1
		s.Position = UDim2.fromScale(0, 0.70)
		s.Size = UDim2.fromScale(1, 0.25)
		s.Font = Enum.Font.GothamBold
		s.TextScaled = true
		s.TextWrapped = true
		s.TextColor3 = tagColor
		s.TextTransparency = 0.04
		s.Text = tagline
		s.Parent = gui
		return gui
	end

	local function newKit(cf: CFrame, model: Instance)
		local k = { cf = cf, model = model }
		function k.cbox(c, sx, sy, sz, color, material, name, opts)
			opts = opts or {}
			local p = cf * c
			if opts.rot then p = p * opts.rot end
			return part({
				pos = p, size = Vector3.new(sx, sy, sz), color = color,
				material = material or plastic, transparency = opts.transparency or 0,
				name = name or "Part", shadow = opts.shadow == true, collide = opts.collide == true, parent = model,
			})
		end
		function k.box(x, y, z, sx, sy, sz, color, material, name, opts)
			return k.cbox(CFrame.new(x, y, z), sx, sy, sz, color, material, name, opts)
		end
		function k.ball(x, y, z, size, color, material, name, opts)
			opts = opts or {}
			local sz = if typeof(size) == "number" then Vector3.new(size, size, size) else size
			local c = cf * CFrame.new(x, y, z)
			if opts.rot then c = c * opts.rot end
			return ball({
				pos = c, size = sz, color = color,
				material = material or plastic, transparency = opts.transparency or 0,
				name = name or "Part", shadow = opts.shadow == true, collide = opts.collide == true, parent = model,
			})
		end
		function k.cyl(x, y, z, diameter, height, color, material, name, opts)
			opts = opts or {}
			local c = cf * CFrame.new(x, y, z)
			if opts.rot then c = c * opts.rot end
			return cyl({
				pos = c, axis = opts.axis or "Y", diameter = diameter, height = height, color = color,
				material = material or plastic, transparency = opts.transparency or 0,
				name = name or "Part", shadow = opts.shadow == true, collide = opts.collide == true, parent = model,
			})
		end
		function k.beam(x1, y1, z1, x2, y2, z2, w, h, color, material, name, opts)
			opts = opts or {}
			return MapBuilder.beam(cf * Vector3.new(x1, y1, z1), cf * Vector3.new(x2, y2, z2), w, h, {
				color = color, material = material or plastic, name = name or "Beam",
				shadow = opts.shadow == true, collide = opts.collide == true, parent = model,
			})
		end
		function k.child(name: string)
			return newKit(cf, MapBuilder.model(name, model))
		end
		return k
	end

	local function fmtPrice(n: number): string
		local out = tostring(math.floor(n))
		while true do
			local new = out:gsub("^(%d+)(%d%d%d)", "%1 %2")
			if new == out then break end
			out = new
		end
		return out
	end

	-- размеры палатки (локальные координаты: −Z — вход к медальону, +Z — задняя стена)
	local TW, TD = H.TentWidth, H.TentDepth          -- 24 × 14
	local THW, THD = TW / 2, TD / 2                  -- 12 × 7
	local FY = 0.34                                  -- палуба палатки
	local CT = 2.76                                  -- столешница прилавка (0.34 + 2.2 + 0.22)
	local yE, yT = 7.25, 11.6                        -- карниз и верх шатра
	local ex, ez = 13.4, 8.4                         -- свес карниза (X, Z)
	local tx, tz = 3.2, 1.9                          -- верхняя площадка шатра

	-- ── 6.3 КАРКАС ПАЛАТКИ: подиум, столбы, полосатые стены, шатровая
	--        крыша с фестонами, вывески спереди и сзади, флажок, фонарики, прилавок
	local function buildTentFrame(k, spec, model, index: number)
		local theme = Color3.fromHex(spec.color)
		local accent = Color3.fromHex(spec.accent)
		local deep = darken(theme, 0.42)
		local soft = lighten(theme, 0.26)

		-- подиум: каменный плинтус, деревянная палуба, приступка с фронта
		k.box(0, 0.09, 0, TW + 1.4, 0.18, TD + 1.4, hubDark, cobble, "TentPlinth", { collide = true })
		k.box(0, 0.26, 0, TW, 0.16, TD, lighten(wood, 0.16), planks, "TentDeck", { collide = true })
		k.box(0, 0.08, -(THD + 1.15), 10.4, 0.16, 1.0, lighten(stone, 0.05), cobble, "TentStep", { collide = true })

		-- угловые столбы: база, столб, золотой пояс
		for _, sx in { -1, 1 } do
			for _, sz in { -1, 1 } do
				local px, pz = sx * 11.55, sz * 6.55
				k.box(px, FY + 3.825, pz, 0.62, 7.65, 0.62, woodDark, planks, "TentPost", { collide = true, shadow = true })
				k.box(px, FY + 0.25, pz, 0.95, 0.5, 0.95, deep, planks, "TentPostBase", { shadow = true })
				k.box(px, 7.15, pz, 0.72, 0.24, 0.72, accent, plastic, "TentPostBand", { shadow = true })
			end
		end

		-- боковые стены: 5 вертикальных полос (тема/крем)
		for _, sx in { -1, 1 } do
			for j = 0, 4 do
				local z = -5.6 + j * 2.8
				k.box(sx * 11.72, FY + 3.725, z, 0.24, 7.45, 2.8, if j % 2 == 0 then theme else cream, plastic, "TentWall", { collide = true, shadow = true })
			end
		end
		-- задняя стена: 8 вертикальных полос
		for j = 0, 7 do
			local x = -11.24 + 2.81 * (j + 0.5)
			k.box(x, FY + 3.775, 6.73, 2.81, 7.55, 0.24, if j % 2 == 0 then theme else cream, plastic, "TentWall", { collide = true, shadow = true })
		end

		-- шатровая крыша: 4 ската, полосы-ярусы (тема/крем) + золотые рёбра
		local faces = {
			{ b0 = Vector3.new(0, yE, -ez), t0 = Vector3.new(0, yT, -tz), half0 = ex, half1 = tx, bands = 7 },
			{ b0 = Vector3.new(0, yE, ez), t0 = Vector3.new(0, yT, tz), half0 = ex, half1 = tx, bands = 7 },
			{ b0 = Vector3.new(ex, yE, 0), t0 = Vector3.new(tx, yT, 0), half0 = ez, half1 = tz, bands = 5 },
			{ b0 = Vector3.new(-ex, yE, 0), t0 = Vector3.new(-tx, yT, 0), half0 = ez, half1 = tz, bands = 5 },
		}
		for _, f in faces do
			local dir = f.t0 - f.b0
			local len = dir.Magnitude
			local u = dir / len
			for j = 0, f.bands - 1 do
				local tm = (j + 0.5) / f.bands
				local p = f.b0 + u * (len * tm)
				local hw = f.half0 + (f.half1 - f.half0) * tm
				k.cbox(CFrame.lookAt(p, p + u), 2 * hw + 0.12, 0.26, len / f.bands + 0.04,
					if j % 2 == 0 then theme else cream, plastic, "TentRoof", { shadow = true })
			end
		end
		for _, sx in { -1, 1 } do
			for _, sz in { -1, 1 } do
				k.beam(sx * ex, yE + 0.14, sz * ez, sx * tx, yT + 0.14, sz * tz, 1.55, 0.46, goldRib, plastic, "TentHipRib", { shadow = true })
			end
		end

		-- карниз и фестоны по всем четырём скатам
		k.box(0, yE - 0.1, -ez, 2 * ex + 0.6, 0.34, 0.36, deep, plastic, "TentFascia", { shadow = true })
		k.box(0, yE - 0.1, ez, 2 * ex + 0.6, 0.34, 0.36, deep, plastic, "TentFascia", { shadow = true })
		k.box(ex, yE - 0.1, 0, 0.36, 0.34, 2 * ez + 0.6, deep, plastic, "TentFascia", { shadow = true })
		k.box(-ex, yE - 0.1, 0, 0.36, 0.34, 2 * ez + 0.6, deep, plastic, "TentFascia", { shadow = true })
		local tabW = (2 * ex) / 12
		for j = 0, 11 do
			local x = -ex + tabW * (j + 0.5)
			local col = if j % 2 == 0 then theme else cream
			k.box(x, yE - 0.63, -ez - 0.10, tabW, 0.72, 0.14, col, plastic, "TentValance")
			k.box(x, yE - 0.63, ez + 0.10, tabW, 0.72, 0.14, col, plastic, "TentValance")
		end
		local sideTabW = (2 * ez) / 7
		for j = 0, 6 do
			local z = -ez + sideTabW * (j + 0.5)
			local col = if j % 2 == 0 then theme else cream
			k.box(ex + 0.10, yE - 0.63, z, 0.14, 0.72, sideTabW, col, plastic, "TentValance")
			k.box(-ex - 0.10, yE - 0.63, z, 0.14, 0.72, sideTabW, col, plastic, "TentValance")
		end

		-- верхняя площадка шатра, флагшток с флажком и основание эмблемы
		k.box(0, yT + 0.04, 0, 8.2, 0.38, 5.4, deep, plastic, "TentCap", { shadow = true })
		k.box(0, yT + 0.31, 0, 6.6, 0.16, 4.0, accent, plastic, "TentCapPlate", { shadow = true })
		k.cyl(0, 14.2, 1.15, 0.22, 4.8, steel, metalMat, "TentFlagPole")
		k.ball(0, 16.78, 1.15, 0.42, accent, plastic, "TentFlagTop", { shadow = true })
		k.box(1.16, 15.68, 1.15, 2.1, 1.25, 0.1, theme, plastic, "TentFlag")
		k.box(1.16, 16.24, 1.15, 2.1, 0.18, 0.12, accent, plastic, "TentFlagTrim")
		k.cyl(0, 12.06, -1.2, 2.4, 0.5, accent, plastic, "TentEmblemBase", { shadow = true })

		-- главная вывеска на карнизе с фронта (двусторонняя) и табличка на задней стене
		local titleCol = lighten(theme, 0.1)
		local sign = k.box(0, 8.64, -8.35, 16.6, 2.6, 0.3, darkBoard, plastic, "TentSign", { shadow = true })
		signFace(sign, Enum.NormalId.Front, spec.title, spec.tagline, titleCol, accent, "TentTitle")
		signFace(sign, Enum.NormalId.Back, spec.title, spec.tagline, titleCol, accent, "TentTitleBack")
		for _, sy in { 7.34, 9.94 } do
			k.box(0, sy, -8.35, 16.95, 0.17, 0.38, accent, plastic, "TentSignFrame", { shadow = true })
		end
		local backSign = k.box(0, 5.25, 6.96, 15.8, 2.2, 0.22, darkBoard, plastic, "TentBackSign", { shadow = true })
		signFace(backSign, Enum.NormalId.Back, spec.title, spec.tagline, titleCol, accent, "TentBackTitle")
		for _, sy in { 4.15, 6.35 } do
			k.box(0, sy, 6.96, 16.15, 0.15, 0.3, accent, plastic, "TentBackSignFrame", { shadow = true })
		end
		for _, sx in { -1, 1 } do
			k.box(sx * 9.15, 5.25, 6.95, 1.0, 1.0, 0.14, accent, plastic, "TentBackGem", { rot = CFrame.Angles(0, 0, math.rad(45)), shadow = true })
			k.box(sx * 9.15, 5.25, 6.99, 0.56, 0.56, 0.16, theme, plastic, "TentBackGemCore", { rot = CFrame.Angles(0, 0, math.rad(45)), shadow = true })
		end

		-- фонарики под карнизом у входа: неон + тёплый PointLight (LampLight)
		local lampCfg = H.Lantern
		for _, sx in { -1, 1 } do
			k.box(sx * 9.9, 6.95, -7.55, 0.08, 1.2, 0.08, steel, metalMat, "TentLanternChain")
			k.box(sx * 9.9, 6.28, -7.55, 0.55, 0.16, 0.55, steel, metalMat, "TentLanternCap")
			local lantern = k.ball(sx * 9.9, 5.86, -7.55, 0.72, neonBall, neonMat, "TentLantern")
			MapBuilder.tag(lantern, "Pulse")
			lantern:SetAttribute("PulseAmount", 0.14)
			lantern:SetAttribute("PulsePhase", index * 0.8 + (if sx > 0 then 1.5 else 0))
			local pl = Instance.new("PointLight")
			pl.Name = "LanternLight"
			pl.Color = Color3.fromHex(lampCfg.color)
			pl.Brightness = lampCfg.brightness
			pl.Range = lampCfg.range
			pl.Shadows = false
			pl:SetAttribute("LampLight", true)
			pl.Parent = lantern
		end

		-- прилавок (общий для обеих палаток)
		k.box(0, FY + 1.1, -4.65, 19.4, 2.2, 1.7, deep, planks, "TentCounter", { collide = true, shadow = true })
		k.box(0, CT - 0.11, -4.65, 20.0, 0.22, 2.0, trimWood, planks, "TentCounterTop", { shadow = true })
		for i, px in { -7.5, -3.75, 0, 3.75, 7.5 } do
			k.box(px, FY + 1.05, -5.53, 3.25, 1.35, 0.08, if i == 3 then accent else soft, planks, "TentCounterPanel")
		end
		k.box(0, FY + 0.12, -5.52, 19.5, 0.2, 0.08, accent, plastic, "TentCounterKick")

		-- бочка и ящик у входа (на песке, локальный y = 0)
		k.cyl(-13.7, 0.62, -5.0, 1.05, 1.24, wood, planks, "TentBarrel", { collide = true, shadow = true })
		k.cyl(-13.7, 0.25, -5.0, 1.12, 0.12, steel, metalMat, "TentBarrelHoop")
		k.cyl(-13.7, 0.98, -5.0, 1.12, 0.12, steel, metalMat, "TentBarrelHoop")
		local crateCF = CFrame.new(13.85, 0.56, -4.9) * CFrame.Angles(0, math.rad(12), 0)
		k.cbox(crateCF, 1.12, 1.12, 1.12, wood, planks, "TentCrate", { collide = true, shadow = true })
		k.cbox(crateCF * CFrame.new(0, 0.59, 0), 1.2, 0.1, 1.2, woodDark, planks, "TentCrateLid", { shadow = true })
		k.cbox(crateCF, 1.17, 0.22, 1.17, accent, plastic, "TentCrateBand")
	end

	-- ═══════════════════════════════════════════════════════════
	--  v8.26: МОДЕЛЬ ЯЙЦА ПИТОМЦА (киоск «ПОКУПКА ЯИЦ»)
	--  Яйцо = три эллипсоида (широкий низ → узкая макушка) + узор своего
	--  типа: Обычное — крапинки; Редкое — волна, пузырьки и серебристый
	--  пояс; Премиум — золотые пояса и неоновые кристаллы-ромбы; VIP —
	--  золотое яйцо с короной, крыльями, рубинами, гало и искрами.
	--  Нижнее тело называется EggBuy_XX: на него KioskService вешает
	--  ProximityPrompt «Купить яйцо» (EggIndex = index).
	-- ═══════════════════════════════════════════════════════════
	local function buildPetEgg(k, xp: number, egg: any, index: number)
		local z0 = 3.5
		local y0 = 3.12                         -- верх чаши подставки (2.895 + 0.225)
		local base = egg.color or eggCream
		local kind = egg.id or "Common"
		local gold = Color3.fromHex("#FFD24A")
		local white = Color3.fromHex("#FFF8EC")
		local CY, RY = y0 + 1.06, 1.06          -- центр и полувысота нижнего эллипсоида
		local e = k.child("EggModel_" .. index)

		-- Точка на поверхности нижнего эллипсоида: lat — широта (°), lon —
		-- долгота от «лица» яйца (0° — к покупателю, −Z), scale — доля радиуса.
		local function onEgg(latDeg: number, lonDeg: number, scale: number): (number, number, number)
			local lat, lon = math.rad(latDeg), math.rad(lonDeg)
			return xp + 0.98 * scale * math.cos(lat) * math.sin(lon),
				CY + RY * scale * math.sin(lat),
				z0 - 0.98 * scale * math.cos(lat) * math.cos(lon)
		end
		-- Передняя (и задняя) поверхность яйца на высоте y — для узоров «на лице».
		local function frontZ(x: number, y: number): number
			local nx, ny = (x - xp) / 0.98, (y - CY) / RY
			local d = 1 - nx * nx - ny * ny
			return z0 - 0.98 * math.sqrt(math.max(0.04, d))
		end
		-- Ромб-кристалл на поверхности яйца (грань смотрит наружу по lon).
		local function gem(latDeg: number, lonDeg: number, size: number, color: Color3, material: Enum.Material, name: string)
			local lat, lon = math.rad(latDeg), math.rad(lonDeg)
			local gx = xp + 0.98 * 1.07 * math.cos(lat) * math.sin(lon)
			local gy = CY + RY * 1.07 * math.sin(lat)
			local gz = z0 - 0.98 * 1.07 * math.cos(lat) * math.cos(lon)
			return e.box(gx, gy, gz, size, size, 0.16, color, material, name,
				{ rot = CFrame.Angles(0, math.rad(-lonDeg), 0) * CFrame.Angles(0, 0, math.rad(45)) })
		end

		-- v8.28: неоновая окантовка-колыбель у основания яйца (на чаше подставки)
		e.cyl(xp, y0 + 0.02, z0, 2.18, 0.1, lighten(base, 0.3), neonMat, "EggCradle")
		-- 1) Силуэт яйца (снизу вверх): тело, середина, макушка.
		if kind == "Vip" then
			-- неоновая аура вокруг VIP-яйца (как Aura у Epic+ питомцев)
			e.ball(xp, y0 + 1.55, z0, Vector3.new(3.0, 3.55, 3.0), Color3.fromHex("#FFE066"), neonMat, "EggAura", { transparency = 0.84 })
		end
		local body = e.ball(xp, CY, z0, Vector3.new(1.96, 2.12, 1.96), base, plastic,
			string.format("EggBuy_%02d", index), { shadow = true })
		e.ball(xp, y0 + 1.94, z0, Vector3.new(1.56, 1.72, 1.56), lighten(base, 0.06), plastic, "EggMid", { shadow = true })
		e.ball(xp, y0 + 2.56, z0, Vector3.new(0.98, 1.08, 0.98), lighten(base, 0.16), plastic, "EggTip", { shadow = true })

		if kind == "Common" then
			-- Обычное: пастельные крапинки по всему яйцу.
			local spotCols = { Color3.fromHex("#FF9EC4"), Color3.fromHex("#9FE3C2"), Color3.fromHex("#9AD0FF"), Color3.fromHex("#FFE08A") }
			local spots = {
				{ -22, 0, 0.24 }, { 16, 34, 0.2 }, { 4, -42, 0.22 }, { 34, -14, 0.17 },
				{ -8, 80, 0.2 }, { 22, -84, 0.19 }, { -28, 142, 0.2 }, { 14, 178, 0.22 }, { 40, 108, 0.16 },
			}
			for i, sp in ipairs(spots) do
				local sx, sy, sz = onEgg(sp[1], sp[2], 0.93)
				e.ball(sx, sy, sz, sp[3] * 2, spotCols[(i - 1) % #spotCols + 1], plastic, "EggSpot")
			end
		elseif kind == "Rare" then
			-- Редкое: кремовая волна-зигзаг спереди и сзади, пузырьки и пояс.
			e.cyl(xp, y0 + 0.72, z0, 2.06, 0.2, darken(white, 0.12), metalMat, "EggBand", { shadow = true })
			for _, side in { -1, 1 } do
				for i = 0, 6 do
					local x = xp - 0.6 + i * 0.2
					local y = y0 + 1.42 + (if i % 2 == 0 then 0.14 else -0.14)
					local z = frontZ(x, y)
					e.box(x, y, z0 + side * (z - z0) - side * 0.02, 0.24, 0.34, 0.14, white, plastic, "EggWave",
						{ rot = CFrame.Angles(0, 0, math.rad(if i % 2 == 0 then 32 else -32)) })
				end
			end
			local bubbles = { { 26, 0, 0.16 }, { -24, 26, 0.13 }, { 34, -52, 0.12 }, { -18, -26, 0.11 }, { 10, 62, 0.12 } }
			for _, b in ipairs(bubbles) do
				local bx, by, bz = onEgg(b[1], b[2], 0.95)
				e.ball(bx, by, bz, b[3] * 2, lighten(base, 0.6), plastic, "EggBubble")
			end
			e.ball(xp, y0 + 2.7, z0 - 0.42, 0.3, white, metalMat, "EggTipGem")
		elseif kind == "Premium" then
			-- Премиум: два золотых пояса, неоновые ромбы-кристаллы и искры.
			e.cyl(xp, y0 + 0.7, z0, 2.07, 0.22, gold, metalMat, "EggBand", { shadow = true })
			e.cyl(xp, y0 + 1.84, z0, 1.68, 0.18, gold, metalMat, "EggBand", { shadow = true })
			gem(-16, 0, 0.62, Color3.fromHex("#FF7AE0"), neonMat, "EggGem")
			gem(16, 44, 0.36, Color3.fromHex("#7AF0FF"), neonMat, "EggGem")
			gem(16, -44, 0.36, Color3.fromHex("#7AF0FF"), neonMat, "EggGem")
			gem(-30, 62, 0.3, Color3.fromHex("#FFE066"), neonMat, "EggGem")
			gem(-30, -62, 0.3, Color3.fromHex("#FFE066"), neonMat, "EggGem")
			gem(18, 150, 0.42, Color3.fromHex("#FF7AE0"), neonMat, "EggGem")
			e.ball(xp, y0 + 2.86, z0, 0.34, gold, neonMat, "EggSpark")
			for _, s in ipairs({ { -30, 36 }, { 30, -30 }, { 4, 112 }, { -36, -108 }, { 52, 60 } }) do
				local px, py, pz = onEgg(s[1], s[2], 1.1)
				local sp = e.ball(px, py, pz, 0.2, Color3.fromHex("#FFF3A8"), neonMat, "EggSpark")
				MapBuilder.tag(sp, "Pulse")
				sp:SetAttribute("PulseAmount", 0.18)
			end
		elseif kind == "Legendary" then
			-- Легендарное (v8.27): огненно-оранжевое яйцо, багровый и золотой
			-- пояса, неоновая молния на «лице», рубины, пламенный гребень,
			-- огненные плавники-языки и пульсирующие искры.
			local fire = Color3.fromHex("#FF5A2A")
			local lemon = Color3.fromHex("#FFE45C")
			local ruby = Color3.fromHex("#E8264F")
			e.cyl(xp, y0 + 0.7, z0, 2.07, 0.22, ruby, metalMat, "EggBand", { shadow = true })
			e.cyl(xp, y0 + 1.84, z0, 1.68, 0.18, gold, metalMat, "EggBand", { shadow = true })
			-- молния: три наклонных неоновых сегмента на передней грани
			for i, bt in ipairs({ { -0.03, 1.4, 24, 0.34, 0.62 }, { 0.05, 1.04, -32, 0.34, 0.66 }, { -0.02, 0.66, 24, 0.32, 0.58 } }) do
				local bx = xp + bt[1]
				local by = y0 + bt[2]
				e.box(bx, by, frontZ(bx, by) - 0.03, bt[4], bt[5], 0.14, lemon, neonMat, "EggBolt",
					{ rot = CFrame.Angles(0, 0, math.rad(bt[3])) })
			end
			gem(-24, 52, 0.36, ruby, neonMat, "EggRuby")
			gem(-24, -52, 0.36, ruby, neonMat, "EggRuby")
			gem(22, 42, 0.3, lemon, neonMat, "EggGem")
			gem(22, -42, 0.3, lemon, neonMat, "EggGem")
			gem(10, 180, 0.5, lemon, neonMat, "EggGem")
			-- огненные плавники по бокам
			for _, sx in { -1, 1 } do
				e.box(xp + sx * 1.16, y0 + 1.5, z0 + 0.1, 0.66, 0.36, 0.5, fire, neonMat, "EggFin",
					{ rot = CFrame.Angles(0, 0, math.rad(sx * 32)), transparency = 0.1 })
				e.box(xp + sx * 1.34, y0 + 1.0, z0 + 0.14, 0.5, 0.28, 0.42, lemon, neonMat, "EggFin",
					{ rot = CFrame.Angles(0, 0, math.rad(sx * 40)), transparency = 0.2 })
			end
			-- пламенный гребень на макушке
			e.ball(xp, y0 + 2.96, z0, Vector3.new(0.5, 0.92, 0.5), fire, neonMat, "EggFlame")
			e.ball(xp + 0.24, y0 + 2.84, z0, Vector3.new(0.3, 0.58, 0.3), lemon, neonMat, "EggFlame")
			e.ball(xp - 0.24, y0 + 2.8, z0, Vector3.new(0.28, 0.52, 0.28), fire, neonMat, "EggFlame")
			for _, s in ipairs({ { -34, 30 }, { 34, -28 }, { 6, 112 }, { -36, -110 }, { 52, 64 }, { -54, 72 } }) do
				local px, py, pz = onEgg(s[1], s[2], 1.12)
				local sp = e.ball(px, py, pz, 0.2, lemon, neonMat, "EggSpark")
				MapBuilder.tag(sp, "Pulse")
				sp:SetAttribute("PulseAmount", 0.2)
			end
		elseif kind == "Vip" then
			-- VIP: золотое яйцо, корона, крылья, рубины, гало и ромбы.
			e.cyl(xp, y0 + 0.7, z0, 2.07, 0.22, Color3.fromHex("#FFF0B0"), neonMat, "EggBand")
			e.cyl(xp, y0 + 1.84, z0, 1.68, 0.18, Color3.fromHex("#FFF0B0"), neonMat, "EggBand")
			gem(-16, 0, 0.7, Color3.fromHex("#FF3B6B"), neonMat, "EggRuby")
			gem(16, 46, 0.4, white, neonMat, "EggGem")
			gem(16, -46, 0.4, white, neonMat, "EggGem")
			gem(-28, 64, 0.34, Color3.fromHex("#FF3B6B"), neonMat, "EggRuby")
			gem(-28, -64, 0.34, Color3.fromHex("#FF3B6B"), neonMat, "EggRuby")
			gem(20, 150, 0.5, Color3.fromHex("#7AF0FF"), neonMat, "EggGem")
			-- крылья (неон, как Wing у Mythical-питомцев)
			for _, sx in { -1, 1 } do
				e.box(xp + sx * 1.32, y0 + 1.55, z0 + 0.12, 1.1, 0.5, 0.7, Color3.fromHex("#FF7AD9"), neonMat, "EggWing",
					{ rot = CFrame.Angles(0, 0, math.rad(sx * 26)), transparency = 0.12 })
				e.box(xp + sx * 1.55, y0 + 1.0, z0 + 0.16, 0.8, 0.4, 0.56, white, neonMat, "EggWing",
					{ rot = CFrame.Angles(0, 0, math.rad(sx * 38)), transparency = 0.2 })
			end
			-- гало над макушкой и корона
			e.cyl(xp, y0 + 2.92, z0, 1.46, 0.1, Color3.fromHex("#FFF3A8"), neonMat, "EggHalo", { transparency = 0.2 })
			local crownY = y0 + 3.2
			e.cyl(xp, crownY, z0, 0.92, 0.2, gold, metalMat, "EggCrown", { shadow = true })
			for _, a in ipairs({ 0, 72, 144, 216, 288 }) do
				local ra = math.rad(a)
				e.ball(xp + math.sin(ra) * 0.34, crownY + 0.24, z0 - math.cos(ra) * 0.34, 0.24, gold, neonMat, "EggCrownSpike")
			end
			e.ball(xp, crownY + 0.36, z0, 0.34, gold, neonMat, "EggCrownSpike")
			e.ball(xp, crownY + 0.02, z0 - 0.44, 0.2, Color3.fromHex("#FF3B6B"), neonMat, "EggCrownGem")
			for _, s in ipairs({ { -32, 34 }, { 32, -30 }, { 6, 112 }, { -34, -110 }, { 50, 62 }, { -52, 70 } }) do
				local px, py, pz = onEgg(s[1], s[2], 1.12)
				local sp = e.ball(px, py, pz, 0.22, white, neonMat, "EggSpark")
				MapBuilder.tag(sp, "Pulse")
				sp:SetAttribute("PulseAmount", 0.2)
			end
		end
		return e, body
	end

	-- ═══════════════════════════════════════════════════════════
	--  ПАЛАТКА 1 — «ПОКУПКА ЯИЦ»: 4 яйца с ценами из Thresholds.Eggs,
	--  гнёзда и корзины на прилавке, касса, гирлянда флажков
	-- ═══════════════════════════════════════════════════════════
	local function goodsEggTent(k, tk, theme: Color3, accent: Color3)
		local deep = darken(theme, 0.42)
		local soft = lighten(theme, 0.26)
		local straw = Color3.fromHex("#E7BE63")
		local strawDark = Color3.fromHex("#B98A3E")
		local eggCream = Color3.fromHex("#FFF3DC")
		local eggGold = Color3.fromHex("#FFD36E")

		-- витрина-подиум за прилавком
		k.box(0, FY + 0.875, 3.5, 20.6, 1.75, 1.9, deep, planks, "EggRiser", { collide = true, shadow = true })
		k.box(0, 2.19, 3.5, 21.2, 0.16, 2.2, trimWood, planks, "EggRiserTop", { shadow = true })
		-- v8.27: пять панелей под пять яиц-ступеней (Common…Mythical)
		for i, px in { -8.2, -4.1, 0, 4.1, 8.2 } do
			k.box(px, 1.22, 2.52, 3.6, 1.1, 0.08, if i % 2 == 1 then accent else soft, planks, "EggRiserPanel")
		end
		k.box(0, FY + 0.14, 2.53, 20.7, 0.2, 0.1, accent, plastic, "EggRiserKick")

		-- v8.27: пять яиц-витрин — по одному на каждую ступень редкости
		-- (Обычное/Common, Редкое/Rare, Премиум/Epic, Легендарное/Legendary,
		-- VIP/Mythical): цвета, названия и цены — из MapConfig.Thresholds.Eggs;
		-- модель строит buildPetEgg, нижнее тело EggBuy_XX помечает KioskService.
		local Eggs = MapConfig.Thresholds.Eggs
		for i, egg in Eggs do
			local xp = -8.2 + (i - 1) * 4.1
			k.cyl(xp, 2.47, 3.5, 2.6, 0.4, deep, plastic, "EggPedestalBase", { shadow = true })
			k.cyl(xp, 2.895, 3.5, 2.2, 0.45, lighten(egg.color, 0.05), plastic, "EggPedestalCup", { shadow = true })
			buildPetEgg(k, xp, egg, i)
			-- Подпись над яйцом: невидимая деталь + BillboardGui (смещение 1.6 вверх).
			local tall = egg.id == "Vip" or egg.id == "Legendary"
			local labelPart = k.box(xp, if tall then 5.6 else 5.05, 3.5, 0.4, 0.4, 0.4, eggCream, plastic, "EggLabel", { transparency = 1 })
			MapBuilder.billboard(labelPart, string.format("%s\n%s $", string.upper(egg.name), fmtPrice(egg.price)), egg.color, 70)
		end
		-- v8.27: точка меню киоска — у прилавка с яйцами (перед кассой). Клиент
		-- (MapClientFX) сам открывает меню покупки, когда игрок подходит к ней.
		k.box(0, CT + 0.55, -5.38, 0.5, 0.5, 0.2, accent, plastic, "EggMenuPoint", { transparency = 1 })

		-- прилавок: гнездо с яйцами
		k.cyl(-7.3, CT + 0.25, -4.6, 3.0, 0.5, straw, plastic, "Nest")
		k.cyl(-7.3, CT + 0.53, -4.6, 2.2, 0.1, strawDark, plastic, "NestHollow")
		local nestA = { { -0.5, -0.15, eggCream }, { 0.42, -0.2, eggGold }, { -0.02, 0.38, Color3.fromHex("#BFEBD5") } }
		for _, e in nestA do
			k.ball(-7.3 + e[1], CT + 0.55 + 0.61, -4.6 + e[2], Vector3.new(0.95, 1.22, 0.95), e[3], plastic, "NestEgg")
		end
		-- ящик с крашеными яйцами
		k.box(-4.55, CT + 0.31, -4.65, 2.0, 0.62, 1.35, wood, planks, "EggCrate", { shadow = true })
		k.box(-4.55, CT + 0.62, -4.65, 2.1, 0.1, 1.45, woodDark, planks, "EggCrateRim")
		local crateEggs = { Color3.fromHex("#FFC9DE"), eggCream, Color3.fromHex("#BFE3FF") }
		for i, col in crateEggs do
			k.ball(-4.85 + (i - 1) * 0.3, CT + 1.07, -4.65 + (i % 2) * 0.18 - 0.09, Vector3.new(0.62, 0.8, 0.62), col, plastic, "CrateEgg")
		end
		-- лотки-коробки
		k.box(-2.1, CT + 0.16, -4.65, 1.9, 0.32, 1.25, Color3.fromHex("#EADCC0"), plastic, "EggCarton", { rot = CFrame.Angles(0, math.rad(6), 0) })
		k.box(-2.08, CT + 0.47, -4.62, 1.9, 0.32, 1.25, Color3.fromHex("#DCC9A8"), plastic, "EggCarton", { rot = CFrame.Angles(0, math.rad(-5), 0) })
		-- касса
		local green = Color3.fromHex("#1F6B4F")
		k.box(0.3, CT + 0.43, -4.72, 1.9, 0.86, 1.35, green, plastic, "RegisterBody", { shadow = true })
		k.box(0.3, CT + 0.94, -4.72, 2.05, 0.16, 1.5, accent, plastic, "RegisterTop")
		k.box(0.3, CT + 1.36, -5.2, 1.0, 0.62, 0.14, darkBoard, plastic, "RegisterScreen")
		for _, kx in { -0.4, 0, 0.4 } do
			k.box(0.3 + kx, CT + 1.05, -4.45, 0.26, 0.08, 0.26, accent, plastic, "RegisterKey")
		end
		-- лоток с цветными яйцами
		k.box(2.95, CT + 0.1, -4.65, 2.3, 0.2, 1.35, trimWood, planks, "EggTray")
		local trayEggs = { Color3.fromHex("#3FA9F5"), Color3.fromHex("#B15CFF"), Color3.fromHex("#FFC93C"), Color3.fromHex("#BFEBD5") }
		for i, col in trayEggs do
			k.ball(2.38 + (i - 1) * 0.37, CT + 0.55, -4.65, Vector3.new(0.58, 0.78, 0.58), col, plastic, "TrayEgg")
		end
		-- второе гнездо
		k.cyl(5.85, CT + 0.24, -4.6, 2.7, 0.48, straw, plastic, "Nest")
		k.cyl(5.85, CT + 0.5, -4.6, 2.0, 0.1, strawDark, plastic, "NestHollow")
		k.ball(5.47, CT + 1.08, -4.68, Vector3.new(0.98, 1.24, 0.98), eggGold, plastic, "NestEgg")
		k.ball(6.22, CT + 1.03, -4.52, Vector3.new(0.88, 1.12, 0.88), eggCream, plastic, "NestEgg")
		-- золотое яйцо на подставке
		k.cyl(8.55, CT + 0.26, -4.65, 1.05, 0.52, accent, plastic, "EggCup")
		k.ball(8.55, CT + 0.86, -4.65, Vector3.new(0.85, 1.1, 0.85), eggGold, plastic, "CupEgg")

		-- гирлянда флажков в цветах яиц под потолком у задней стены
		k.box(0, 6.55, 5.9, 19.0, 0.06, 0.06, Color3.fromHex("#4A3728"), plastic, "EggBuntingRope")
		local flagCols = {
			eggCream, Eggs[2] and Eggs[2].color or Color3.fromHex("#3FA9F5"), eggGold,
			Eggs[3] and Eggs[3].color or Color3.fromHex("#B15CFF"), eggCream,
			Eggs[2] and Eggs[2].color or Color3.fromHex("#3FA9F5"), eggGold,
			Eggs[3] and Eggs[3].color or Color3.fromHex("#B15CFF"), eggCream,
		}
		for i = 1, 9 do
			k.box(-8.4 + (i - 1) * 2.1, 6.1, 5.9, 0.72, 0.72, 0.07, flagCols[i], plastic, "EggBuntingFlag", { rot = CFrame.Angles(0, 0, math.rad(45)) })
		end

		-- вращающаяся эмблема наверху: золотое яйцо в крапинку
		tk.ball(0, 13.25, -1.2, Vector3.new(1.9, 2.5, 1.9), eggGold, plastic, "TopperEgg", { shadow = true })
		local spotCol = Color3.fromHex("#E8873A")
		tk.ball(0, 13.5, -2.12, Vector3.new(0.42, 0.48, 0.18), spotCol, plastic, "TopperEggSpot")
		tk.ball(0.05, 13.05, -0.28, Vector3.new(0.4, 0.44, 0.18), spotCol, plastic, "TopperEggSpot")
		tk.ball(0.92, 13.2, -1.15, Vector3.new(0.18, 0.46, 0.42), spotCol, plastic, "TopperEggSpot")
		tk.ball(-0.92, 13.45, -1.25, Vector3.new(0.18, 0.42, 0.4), spotCol, plastic, "TopperEggSpot")
	end

	-- ═══════════════════════════════════════════════════════════
	--  ПАЛАТКА 2 — «ПРОДАЖА ПИТОМЦЕВ»: витрина с котиком, щенком и
	--  попугаем на подушках, касса, весы, переноска, миски, гирлянда редкостей
	-- ═══════════════════════════════════════════════════════════
	local function goodsPetTent(k, tk, theme: Color3, accent: Color3)
		local deep = darken(theme, 0.42)
		local soft = lighten(theme, 0.26)
		local eye = Color3.fromHex("#202431")
		local fur = Color3.fromHex("#FFF4E4")

		-- витрина-подиум за прилавком
		k.box(0, FY + 0.75, 3.5, 20.6, 1.5, 1.9, deep, planks, "PetRiser", { collide = true, shadow = true })
		k.box(0, 1.92, 3.5, 21.2, 0.16, 2.2, trimWood, planks, "PetRiserTop", { shadow = true })
		for i, px in { -6.8, 0, 6.8 } do
			k.box(px, FY + 0.82, 2.52, 4.4, 0.95, 0.08, if i == 2 then soft else accent, planks, "PetRiserPanel")
		end
		k.box(0, FY + 0.14, 2.53, 20.7, 0.2, 0.1, accent, plastic, "PetRiserKick")

		local petX = { -6.8, 0, 6.8 }
		for i = 1, 3 do
			k.cyl(petX[i], 2.225, 3.5, 3.8, 0.45, deep, plastic, "PetPedestalBase", { shadow = true })
			k.ball(petX[i], 2.62, 3.5, Vector3.new(3.3, 0.6, 3.3), Color3.fromHex("#FFD1E3"), plastic, "PetCushion")
		end
		local y0 = 2.88

		-- КОТИК (рыжий, на подушке слева)
		do
			local x = petX[1]
			local ginger = Color3.fromHex("#FFAE5C")
			local pink = Color3.fromHex("#FF8FB4")
			k.ball(x, y0 + 0.85, 3.5, Vector3.new(2.0, 1.9, 1.8), ginger, plastic, "CatBody", { shadow = true })
			k.ball(x, y0 + 2.08, 3.25, 1.6, ginger, plastic, "CatHead")
			for _, sx in { -1, 1 } do
				k.ball(x + sx * 0.56, y0 + 2.86, 3.3, 0.58, ginger, plastic, "CatEar")
				k.ball(x + sx * 0.56, y0 + 2.84, 3.08, 0.3, pink, plastic, "CatEarInner")
				k.ball(x + sx * 0.34, y0 + 2.2, 2.5, 0.2, eye, plastic, "CatEye")
			end
			k.ball(x, y0 + 1.95, 2.48, Vector3.new(0.62, 0.44, 0.3), fur, plastic, "CatMuzzle")
			k.ball(x, y0 + 2.02, 2.33, 0.16, pink, plastic, "CatNose")
			k.ball(x + 1.05, y0 + 0.72, 3.85, 0.62, ginger, plastic, "CatTail")
			local lbl = k.box(x, 4.75, 3.5, 0.4, 0.4, 0.4, fur, plastic, "PetLabel", { transparency = 1 })
			MapBuilder.billboard(lbl, "КОТИК\nЖДЁТ ХОЗЯИНА", Color3.fromHex("#FFB36B"), 70)
		end

		-- ЩЕНОК (золотистый, в центре)
		do
			local x = petX[2]
			local tan = Color3.fromHex("#F2C078")
			local brown = Color3.fromHex("#B97A4B")
			k.ball(x, y0 + 0.82, 3.5, Vector3.new(2.0, 1.85, 1.75), tan, plastic, "DogBody", { shadow = true })
			k.ball(x, y0 + 2.06, 3.26, 1.62, tan, plastic, "DogHead")
			k.ball(x, y0 + 1.86, 2.5, Vector3.new(0.78, 0.56, 0.6), fur, plastic, "DogSnout")
			k.ball(x, y0 + 1.98, 2.22, 0.22, eye, plastic, "DogNose")
			for _, sx in { -1, 1 } do
				k.box(x + sx * 0.8, y0 + 2.35, 3.32, 0.52, 1.08, 0.44, brown, plastic, "DogEar", { rot = CFrame.Angles(0, 0, math.rad(14 * sx)) })
				k.ball(x + sx * 0.36, y0 + 2.22, 2.52, 0.2, eye, plastic, "DogEye")
			end
			k.cyl(x, y0 + 1.42, 3.28, 1.79, 0.28, accent, plastic, "DogCollar")
			k.ball(x + 0.95, y0 + 1.45, 3.9, Vector3.new(0.5, 0.62, 0.5), tan, plastic, "DogTail")
			local lbl = k.box(x, 4.75, 3.5, 0.4, 0.4, 0.4, fur, plastic, "PetLabel", { transparency = 1 })
			MapBuilder.billboard(lbl, "ЩЕНОК\nЖДЁТ ХОЗЯИНА", Color3.fromHex("#FFD36E"), 70)
		end

		-- ПОПУГАЙ (бирюзовый, справа)
		do
			local x = petX[3]
			local tealBird = Color3.fromHex("#3FD0B0")
			local wing = Color3.fromHex("#2AAE96")
			local belly = Color3.fromHex("#FFD36E")
			local beak = Color3.fromHex("#FF9F43")
			k.ball(x, y0 + 1.0, 3.55, Vector3.new(1.35, 1.95, 1.35), tealBird, plastic, "ParrotBody", { shadow = true })
			k.ball(x, y0 + 0.95, 3.02, Vector3.new(0.9, 1.25, 0.5), belly, plastic, "ParrotBelly")
			k.ball(x, y0 + 2.18, 3.48, 1.08, tealBird, plastic, "ParrotHead")
			k.ball(x, y0 + 2.12, 2.82, Vector3.new(0.5, 0.42, 0.52), beak, plastic, "ParrotBeak")
			for _, sx in { -1, 1 } do
				k.ball(x + sx * 0.34, y0 + 2.24, 3.0, 0.18, eye, plastic, "ParrotEye")
				k.ball(x + sx * 0.72, y0 + 1.05, 3.65, Vector3.new(0.42, 1.25, 0.85), wing, plastic, "ParrotWing")
			end
			k.ball(x, y0 + 2.82, 3.42, 0.34, theme, plastic, "ParrotCrest")
			k.ball(x - 0.24, y0 + 2.72, 3.52, 0.3, belly, plastic, "ParrotCrest")
			k.ball(x + 0.24, y0 + 2.72, 3.52, 0.3, theme, plastic, "ParrotCrest")
			local tailCols = { Color3.fromHex("#3FA9F5"), belly, wing }
			for i, col in tailCols do
				k.box(x - 0.3 + (i - 1) * 0.3, y0 + 0.55, 4.18, 0.3, 1.5, 0.12, col, plastic, "ParrotTail", { rot = CFrame.Angles(math.rad(-25), 0, 0) })
			end
			local lbl = k.box(x, 4.75, 3.5, 0.4, 0.4, 0.4, fur, plastic, "PetLabel", { transparency = 1 })
			MapBuilder.billboard(lbl, "ПОПУГАЙ\nЖДЁТ ХОЗЯИНА", Color3.fromHex("#5EEAD4"), 70)
		end

		-- прилавок: переноска для питомца
		do
			local cx = -7.5
			k.box(cx, CT + 0.75, -4.65, 2.5, 1.5, 1.8, fur, plastic, "PetCarrier", { shadow = true })
			k.box(cx, CT + 1.58, -4.65, 2.62, 0.16, 1.92, theme, plastic, "PetCarrierRim")
			k.box(cx, CT + 0.8, -5.56, 1.4, 0.95, 0.1, darkBoard, plastic, "PetCarrierWindow")
			for _, bx in { -0.25, 0.25 } do
				k.box(cx + bx, CT + 0.8, -5.6, 0.08, 1.0, 0.1, accent, plastic, "PetCarrierBar")
			end
			k.box(cx, CT + 1.75, -4.65, 1.1, 0.16, 0.22, accent, plastic, "PetCarrierHandle")
		end
		-- касса-сундук с монетами
		do
			local cx = -4.35
			k.box(cx, CT + 0.5, -4.65, 2.0, 1.0, 1.45, Color3.fromHex("#7A4B2A"), planks, "ChestBody", { shadow = true })
			k.box(cx, CT + 1.05, -4.65, 2.12, 0.18, 1.57, accent, plastic, "ChestLid")
			k.cyl(cx, CT + 0.62, -5.4, 0.34, 0.14, accent, metalMat, "ChestLock", { axis = "Z" })
			for i = 0, 2 do
				k.cyl(-3.0 + (i % 2) * 0.05, CT + 0.12 + i * 0.21, -4.7, 0.9, 0.22, Color3.fromHex("#F6C452"), metalMat, "Coin")
			end
			-- v8.26: касса скупки питомцев — точка промпта «Продать питомца».
			-- Невидимая деталь на передней грани сундука; KioskService вешает
			-- на неё ProximityPrompt и открывает клиенту витрину продажи.
			k.box(cx, CT + 0.95, -5.42, 0.5, 0.5, 0.2, accent, plastic, "PetSellPoint", { transparency = 1 })
			local sellLbl = k.box(cx, 5.35, -5.3, 0.4, 0.4, 0.4, fur, plastic, "PetSellLabel", { transparency = 1 })
			local sellBb = MapBuilder.billboard(sellLbl, "СКУПКА ПИТОМЦЕВ\nПродать · +монеты", Color3.fromHex("#FFD36E"), 70)
			sellBb.StudsOffset = Vector3.new(0, 0, 0)
		end
		-- весы
		do
			local sx0 = -1.45
			k.box(sx0, CT + 0.08, -4.65, 1.8, 0.16, 0.85, Color3.fromHex("#2A2440"), plastic, "PetScaleBase")
			k.cyl(sx0, CT + 1.16, -4.65, 0.2, 2.0, accent, metalMat, "PetScalePost")
			k.box(sx0, CT + 2.18, -4.65, 2.5, 0.14, 0.18, accent, metalMat, "PetScaleBeam", { rot = CFrame.Angles(0, 0, math.rad(4)) })
			k.cyl(sx0 - 1.25, CT + 1.83, -4.65, 0.07, 0.5, accent, metalMat, "PetScaleRod")
			k.cyl(sx0 + 1.25, CT + 2.025, -4.65, 0.07, 0.5, accent, metalMat, "PetScaleRod")
			k.cyl(sx0 - 1.25, CT + 1.52, -4.65, 1.0, 0.1, accent, metalMat, "PetScalePan")
			k.cyl(sx0 + 1.25, CT + 1.74, -4.65, 1.0, 0.1, accent, metalMat, "PetScalePan")
			k.ball(sx0 - 1.25, CT + 1.76, -4.65, 0.36, Color3.fromHex("#FF7A9C"), plastic, "PetScaleToy")
			k.ball(sx0 + 1.25, CT + 1.98, -4.65, 0.34, Color3.fromHex("#5EEAD4"), plastic, "PetScaleToy")
		end
		-- колокольчик
		k.cyl(1.05, CT + 0.06, -4.65, 0.85, 0.12, Color3.fromHex("#F6C452"), metalMat, "BellBase")
		k.ball(1.05, CT + 0.42, -4.65, Vector3.new(0.72, 0.66, 0.72), Color3.fromHex("#F6C452"), metalMat, "BellDome")
		k.ball(1.05, CT + 0.82, -4.65, 0.2, accent, plastic, "BellKnob")
		-- миски и косточка
		do
			k.cyl(2.42, CT + 0.23, -4.3, 1.15, 0.46, Color3.fromHex("#FF8FA8"), plastic, "PetBowl")
			k.cyl(2.42, CT + 0.47, -4.3, 0.88, 0.08, Color3.fromHex("#6B4226"), plastic, "PetBowlFood")
			k.cyl(3.86, CT + 0.23, -4.95, 1.15, 0.46, Color3.fromHex("#6FD6B8"), plastic, "PetBowl")
			k.cyl(3.86, CT + 0.47, -4.95, 0.88, 0.08, Color3.fromHex("#6B4226"), plastic, "PetBowlFood")
			k.box(3.15, CT + 0.56, -4.6, 0.72, 0.15, 0.2, fur, plastic, "PetBone")
			k.ball(2.78, CT + 0.56, -4.6, 0.25, fur, plastic, "PetBoneEnd")
			k.ball(3.52, CT + 0.56, -4.6, 0.25, fur, plastic, "PetBoneEnd")
		end
		-- плюшевое сердце и клубок
		do
			local heart = Color3.fromHex("#FF4F87")
			k.ball(5.35, CT + 0.9, -4.65, 0.9, heart, plastic, "PlushHeart")
			k.ball(5.87, CT + 0.9, -4.65, 0.9, heart, plastic, "PlushHeart")
			k.box(5.61, CT + 0.62, -4.65, 0.86, 0.86, 0.8, heart, plastic, "PlushHeartTip", { rot = CFrame.Angles(0, 0, math.rad(45)) })
			k.ball(6.95, CT + 0.44, -4.3, 0.88, theme, plastic, "YarnBall")
			k.box(7.5, CT + 0.05, -4.15, 0.75, 0.07, 0.11, accent, plastic, "YarnThread", { rot = CFrame.Angles(0, math.rad(24), 0) })
		end
		-- подарочная коробка
		do
			local gx = 8.65
			k.box(gx, CT + 0.48, -4.65, 1.15, 0.95, 1.05, Color3.fromHex("#FF7A9C"), plastic, "PetGift", { shadow = true })
			k.box(gx, CT + 0.485, -4.65, 0.2, 0.98, 1.08, accent, plastic, "PetGiftRibbon")
			k.box(gx, CT + 0.485, -4.65, 1.18, 0.98, 0.2, accent, plastic, "PetGiftRibbon")
			k.ball(gx, CT + 1.04, -4.65, 0.4, accent, plastic, "PetGiftBow")
		end

		-- гирлянда флажков в цветах редкостей питомцев
		k.box(0, 6.55, 5.9, 19.0, 0.06, 0.06, Color3.fromHex("#4A3728"), plastic, "PetBuntingRope")
		-- v8.25: ступени концепции Common → Rare → Epic → Legendary → Mythical (Mythical — в центре гирлянды)
		local R = MapConfig.Pets.Rarities
		local flagCols = {
			R.Common.color, R.Rare.color, R.Epic.color, R.Legendary.color, R.Mythical.color,
			R.Legendary.color, R.Epic.color, R.Rare.color, R.Common.color,
		}
		for i = 1, 9 do
			k.box(-8.4 + (i - 1) * 2.1, 6.1, 5.9, 0.72, 0.72, 0.07, flagCols[i], plastic, "PetBuntingFlag", { rot = CFrame.Angles(0, 0, math.rad(45)) })
		end

		-- вращающаяся эмблема наверху: золотая монета с лапкой на обеих сторонах
		local coin = Color3.fromHex("#F6C452")
		tk.cyl(0, 13.45, -1.2, 2.4, 0.34, coin, metalMat, "TopperCoin", { axis = "Z" })
		local pawPink = Color3.fromHex("#FF6FA5")
		for _, sz in { -1, 1 } do
			local pz = -1.2 + sz * 0.24
			tk.ball(0, 13.34, pz, Vector3.new(0.66, 0.52, 0.16), pawPink, plastic, "TopperPawPad")
			tk.ball(0, 13.72, pz, 0.28, pawPink, plastic, "TopperPawToe")
			tk.ball(-0.32, 13.62, pz, 0.26, pawPink, plastic, "TopperPawToe")
			tk.ball(0.32, 13.62, pz, 0.26, pawPink, plastic, "TopperPawToe")
		end
	end

	-- ═══════════════════════════════════════════════════════════
	--  СБОРКА ДВУХ ПАЛАТОК
	-- ═══════════════════════════════════════════════════════════
	-- v8.9.1: палатки стоят на диаметре 180° ↔ 0° (запад — яйца, восток — питомцы),
	-- их центры лежат на прямой стыка заборов «Кролика» и «Лягушки» (z = 0);
	-- лицом к медальону; ось север–юг (арка и проход к центру) свободна
	local function tentCF(spec): CFrame
		local a = math.rad(spec.angle)
		local origin = Vector3.new(math.cos(a) * spec.radius, sandTop, math.sin(a) * spec.radius)
		return CFrame.lookAt(origin, Vector3.new(0, sandTop, 0))
	end
	local TENT_SPIN = {
		Eggs = { speed = 0.8, pivotY = 13.25 },
		Pets = { speed = -1.0, pivotY = 13.45 },
	}
	local TENT_GOODS = {
		Eggs = goodsEggTent,
		Pets = goodsPetTent,
	}
	for index, spec in H.Tents do
		local cf = tentCF(spec)
		local model = MapBuilder.model("Tent_" .. spec.key, hubRoot)
		model:SetAttribute("TentIndex", index)
		model:SetAttribute("TentKey", spec.key)
		model:SetAttribute("TentTitle", spec.title)
		MapBuilder.tag(model, "HubTent")
		local theme, accent = Color3.fromHex(spec.color), Color3.fromHex(spec.accent)
		buildTentFrame(newKit(cf, model), spec, model, index)
		local topper = MapBuilder.model("TentTopper", model)
		local buildGoods = TENT_GOODS[spec.key]
		if buildGoods then
			buildGoods(newKit(cf, model), newKit(cf, topper), theme, accent)
		end
		local spin = TENT_SPIN[spec.key]
		if spin then
			topper.WorldPivot = cf * CFrame.new(0, spin.pivotY, -1.2)
			MapBuilder.tag(topper, "SpinModel")
			topper:SetAttribute("SpinSpeed", spin.speed)
			topper:SetAttribute("SpinAxis", Vector3.new(0, 1, 0))
		end
	end

	-- ── 6.4 ТЕЛЕПОРТ-ПАДЫ (8, v8.8): в кругу хаба, на лучах к воротам своих участков
	for i = 1, MapConfig.Plots.Count do
		local accentPlot = MapConfig.Plots.accent(i)
		local pos = MapConfig.Plots.padPosition(i)
		discTop(pos, H.TeleportDiameter + 1, 0.24, L.HubFloorTop + 0.24, hubDark, cobble, "PadBase", hubRoot)
		local pad = discTop(pos, H.TeleportDiameter, 0.12, L.HubFloorTop + 0.36, accentPlot.color, plastic, string.format("TeleportPad_%02d", i), hubRoot)
		pad:SetAttribute("PlotIndex", i)
		MapBuilder.prompt(pad, "Телепорт", string.format("%s · №%02d", accentPlot.name, i), Enum.KeyCode.E, 0.1)
		MapBuilder.tag(pad, "TeleportPad")
	end

	-- ── 6.5 ФОНАРИ ПЛОЩАДИ (4, на диагоналях): столб, чаша, тёплый шар, колпак
	for i = 0, H.LampCount - 1 do
		local a = math.rad(H.LampStartAngle + 360 / H.LampCount * i)
		local px, pz = math.cos(a) * H.LampRadius, math.sin(a) * H.LampRadius
		local baseY = L.HubMosaicTop
		local lm = MapBuilder.model(string.format("Lamp_%02d", i + 1), hubRoot)
		cyl({ pos = Vector3.new(px, baseY + 0.3, pz), diameter = 1.7, height = 0.6, color = hubDark, material = cobble, name = "LampBase", collide = true, shadow = true, parent = lm })
		cyl({ pos = Vector3.new(px, baseY + 4.7, pz), diameter = 0.42, height = 8.2, color = steel, material = metalMat, name = "LampPole", collide = true, shadow = true, parent = lm })
		cyl({ pos = Vector3.new(px, baseY + 8.85, pz), diameter = 1.35, height = 0.28, color = hubAccent, material = plastic, name = "LampCollar", shadow = true, parent = lm })
		local globe = ball({ pos = Vector3.new(px, baseY + 9.75, pz), diameter = 1.75, color = Color3.fromHex("#FFE2A8"), material = neonMat, name = "LampGlobe", parent = lm })
		MapBuilder.tag(globe, "Pulse")
		globe:SetAttribute("PulseAmount", 0.1)
		globe:SetAttribute("PulsePhase", i * 1.3)
		cyl({ pos = Vector3.new(px, baseY + 10.72, pz), diameter = 0.9, height = 0.3, color = steel, material = metalMat, name = "LampCap", shadow = true, parent = lm })
		ball({ pos = Vector3.new(px, baseY + 11.05, pz), diameter = 0.44, color = hubAccent, material = plastic, name = "LampFinial", shadow = true, parent = lm })
		local pl = Instance.new("PointLight")
		pl.Name = "LampLight"
		pl.Color = Color3.fromHex("#FFD08A")
		pl.Brightness = 0.75
		pl.Range = 22
		pl.Shadows = false
		pl:SetAttribute("LampLight", true)
		pl.Parent = globe
	end

	-- ── 6.6 АРКА «PET FACTORY» на северной оси двора: открытый проём не сужает дорожку
	local archAccent = hubAccent
	local archAngle = math.rad(H.ArchAngle)
	local direction = Vector3.new(math.cos(archAngle), 0, math.sin(archAngle))
	local side = Vector3.new(-direction.Z, 0, direction.X)
	local archCenter = direction * H.ArchRadius
	local pillarOffset = H.ArchWidth / 2 - 1.25
	for _, sign in { -1, 1 } do
		local pillarPos = archCenter + side * (sign * pillarOffset)
		part({
			pos = pillarPos + Vector3.new(0, H.ArchHeight / 2, 0), size = Vector3.new(2.5, H.ArchHeight, 2.5),
			color = stone, material = cobble,
			name = "ArchPillar", collide = true, shadow = true, parent = hubRoot,
		})
		ball({ pos = pillarPos + Vector3.new(0, H.ArchHeight + 0.7, 0), diameter = 2.8, color = archAccent, material = plastic, name = "ArchCap", shadow = true, parent = hubRoot })
	end
	MapBuilder.beam(
		archCenter + side * (-pillarOffset - 1.2) + Vector3.new(0, H.ArchHeight, 0),
		archCenter + side * (pillarOffset + 1.2) + Vector3.new(0, H.ArchHeight, 0),
		2.0, 2.0,
		{ color = wood, material = planks, name = "ArchBeam", shadow = true, parent = hubRoot }
	)
	local archSign = part({
		pos = archCenter + Vector3.new(0, H.ArchHeight + 3.15, 0),
		size = Vector3.new(H.ArchWidth - 7, 4.3, 0.62),
		color = darkBoard, material = plastic,
		name = "ArchSign", shadow = true, parent = hubRoot,
	})
	makeDoubleSign(archSign, "PET FACTORY", archAccent, "ArchTitle")
end

-- ═══════════════════════════════════════════════════════════════
--  8. ВОСЕМЬ УЧАСТКОВ (2 НА СТОРОНУ ВПРИТЫК, 130×130) И СИСТЕМА ВЛАДЕНИЯ
-- ═══════════════════════════════════════════════════════════════
plots = PlotBuilder.buildAll(MapConfig, folders.Plots)
-- v6.2.5: зачистка наследия старого интерьера (BullionIngot_*) до аудита:
-- генератор их не строит, пург страхует старые копии карты.
MapBuilder.PurgeLegacyIngots(Map)
end)

-- v6.2.6: проверка целостности и атомарная подмена карты.
if BUILD_OK then
	local good, why = mapIntegrity(Map)
	if good then
		local old = workspace:FindFirstChild(MAP_NAME)
		if old then old.Name = MAP_NAME .. "_old" end
		Map.Parent = workspace
		if old then old:Destroy() end
		print(("[SafeBuild] карта собрана и установлена (%d участков)"):format(EXPECTED_PLOTS))
	else
		BUILD_OK = false
		warn(("[SafeBuild] карта не прошла проверку целостности (%s) — старая карта СОХРАНЕНА"):format(tostring(why)))
	end
else
	warn(("[SafeBuild] сборка карты провалена — старая карта СОХРАНЕНА. Ошибка: %s"):format(tostring(BUILD_ERR)))
end

if not BUILD_OK then
	warn("[SafeBuild] новая карта не установлена (сборка не удалась) — рабочая карта сохранена, системы карты пропущены")
	return
end
if not workspace:FindFirstChild(MAP_NAME) then
	warn("[SafeBuild] карты нет в workspace — системы, зависящие от карты, пропущены")
	return
end

local INTERIOR_OK = PlotBuilder.validateInteriors(plots, MapConfig)
PlotService.start(Map)

-- ═══════════════════════════════════════════════════════════════
--  8b. ХРАНИЛИЩА БАНКА: доход, наполнение, створка двери и замок
-- ═══════════════════════════════════════════════════════════════
VaultService.start(Map)

-- ═══════════════════════════════════════════════════════════════
--  8c. ИССЛЕДОВАТЕЛЬСКИЕ ЛАБОРАТОРИИ: очки знаний и заполнение колбы
-- ═══════════════════════════════════════════════════════════════
ResearchService.start(Map)

-- ═══════════════════════════════════════════════════════════════
--  8d. ПИТОМЦЫ v6.2.1: сущности, редкости, мощность и ростер клиенту.
--  Старт ДО SlotService: тот при входе игрока зовёт PetService.InitPlayer,
--  а при покупке слота — SetOpenCount; Publish требует remotes-фолдер.
-- ═══════════════════════════════════════════════════════════════
PetService.start(Map)

-- ═══════════════════════════════════════════════════════════════
--  8e. МЕСТА ПИТОМЦЕВ: покупка, оплата, сохранение и синхронизация
-- ═══════════════════════════════════════════════════════════════
SlotService.start(Map)

-- ═══════════════════════════════════════════════════════════════
--  8f. КИОСК v8.26: покупка яиц питомцев (палатка «ПОКУПКА ЯИЦ») и
--  скупка питомцев (палатка «ПРОДАЖА ПИТОМЦЕВ»); промпты + KioskEvent.
-- ═══════════════════════════════════════════════════════════════
KioskService.start(Map)

-- ═══════════════════════════════════════════════════════════════
--  9. ОТЧЁТ
-- ═══════════════════════════════════════════════════════════════
local totalParts, maxPlotParts = MapBuilder.report(
	MapConfig.Budgets.ServerParts,
	MapConfig.Budgets.HardLimit,
	MapConfig.Budgets.PerPlot
)
if maxPlotParts > MapConfig.Budgets.PerPlot then
	warn(string.format("[ServerMain] Превышен лимит BasePart на участок: %d > %d", maxPlotParts, MapConfig.Budgets.PerPlot))
end
if totalParts > MapConfig.Budgets.ServerParts then
	warn(string.format("[ServerMain] Превышена целевая смета: %d > %d деталей", totalParts, MapConfig.Budgets.ServerParts))
end
if totalParts > MapConfig.Budgets.HardLimit then
	warn(string.format("[ServerMain] Превышен жёсткий бюджет: %d > %d деталей", totalParts, MapConfig.Budgets.HardLimit))
end
print(string.format(
	"[ServerMain] Карта v%s собрана за %.2f сек · участков %d · RingRadius %.1f · геометрия: %s",
	MapConfig.Version,
	os.clock() - startedAt,
	#plots,
	MapConfig.Plots.RingRadius,
	GEOMETRY_OK and INTERIOR_OK and "OK (SAT + 3D interiors + z-зазоры)" or "ЕСТЬ ПРОБЛЕМЫ (см. warn выше)"
))
