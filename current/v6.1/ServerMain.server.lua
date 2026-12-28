--!nonstrict
--[[
	ServerMain v6.2 «pet entities» (на базе фабрик Igra)
	Путь: ServerScriptService/ServerMain (Script)

	Сборка: свет → земля 520×520 → двор 260×260 с дорожками к воротам, хабом и
	палатками → экстерьер баз и украшение площади (v8.38) → восемь участков.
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
for _, name in { "Ground", "Roads", "Hub", "Plots", "Collision", "Exterior" } do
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
--  4. ДВОР 260×260: каменное основание двора, 8 украшенных дорожек к воротам
--     (v8.38: возвращены после v8.37), центральная площадь-хаб и 8 баз.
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
	-- Дорожки двора v8.38 (возвращены после v8.37 и украшены): от ворот каждой базы к
	-- кольцу хаба (r = 104): клин GateWalkKink + наклонная плита GateWalk в оттенке
	-- забора базы; поверх — мраморный бегунок, неоновые канты и жила цвета базы, два
	-- шеврона-стрелки, указывающие путь к хабу.
	local hubR = H.Radius
	local WALK_TOP = levels.PlotPathTop - P.BaseDrop        -- 0.76: верх PathMain в мире
	local WALK_THICK = 0.26
	local HUB_GATE_TOP = walkTop                            -- 0.68 у круга хаба
	local KINK_ROT_Z = CFrame.Angles(0, 0, math.rad(90))
	local MARBLE_C = Color3.fromHex("#161E2E")
	local CREAM_C = Color3.fromHex("#FFF3D6")
	for i = 1, P.Count do
		local gate = MapConfig.Plots.localToWorld(i, 0, -half)
		local gx, gz = gate.X, gate.Z
		local dist = math.sqrt(gx * gx + gz * gz)
		local ux, uz = -gx / dist, -gz / dist               -- ворота → центр хаба
		local px, pz = -uz, ux                              -- перпендикуляр к лучу
		local gv = P.frame(i).RightVector                   -- вдоль линии ворот
		local glinex, glinez = gv.X, gv.Z
		local cosT = math.abs(glinex * px + glinez * pz)
		local sinT = math.abs(glinex * ux + glinez * uz)
		local wHalf = 7 * cosT                              -- ≈ 6.261: полуширина полосы (торец 14)
		local sJoin = 7 * sinT                              -- ≈ 3.13: стык полосы с клином
		local stripeC = P.avenueSlabColor(i)
		local accentC = P.accent(i).color
		local ax, az = gx + 7 * glinex, gz + 7 * glinez
		local bx, bz = gx - 7 * glinex, gz - 7 * glinez
		-- B' — прямой угол клина: угол полосы на стыке (s = sJoin), лежащий снаружи
		local look = P.frame(i).LookVector
		local c1x, c1z = gx + sJoin * ux + wHalf * px, gz + sJoin * uz + wHalf * pz
		local c2x, c2z = gx + sJoin * ux - wHalf * px, gz + sJoin * uz - wHalf * pz
		local d1 = (c1x - gx) * look.X + (c1z - gz) * look.Z
		local d2 = (c2x - gx) * look.X + (c2z - gz) * look.Z
		local bpx, bpz = c1x, c1z
		if d2 > d1 then bpx, bpz = c2x, c2z end
		-- Клин GateWalkKink: треугольник A–B–B', верх плоский 0.76 — заподлицо с PathMain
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
		-- Полоса GateWalk: от стыка B–B' до sEnd (конец скрыт под кольцом хаба)
		local sHub = dist - hubR
		local sEnd = sHub + 2.2
		local slopeV = (WALK_TOP - HUB_GATE_TOP) / (sHub - sJoin)
		local mLen = sEnd - sJoin
		local sMid = (sJoin + sEnd) / 2
		local nVec = Vector3.new(slopeV * ux, 1, slopeV * uz).Unit
		local lDir = Vector3.new(ux, -slopeV, uz).Unit
		local vX = nVec:Cross(lDir).Unit
		local topMid = Vector3.new(gx + sMid * ux, WALK_TOP - slopeV * (sMid - sJoin), gz + sMid * uz)
		part({
			pos = CFrame.fromMatrix(topMid - nVec * (WALK_THICK / 2), vX, nVec, vX:Cross(nVec)),
			size = Vector3.new(2 * wHalf, WALK_THICK, mLen),
			color = stripeC, material = Enum.Material.SmoothPlastic,
			name = "GateWalk", collide = true, shadow = false, parent = folders.Roads,
		})
		-- украшения дорожки (v8.38): бегунок, канты, жила, шевроны — лежат на плоскости плиты
		local sA, sB = sJoin + 0.4, sHub - 0.15
		local dLen = sB - sA
		local sD = (sA + sB) / 2
		local function walkPart(name: string, width: number, thick: number, sC: number, len: number, sideOff: number,
			color: Color3, material: Enum.Material, lift: number, transparency: number?)
			local top = Vector3.new(gx + sC * ux + sideOff * px, WALK_TOP - slopeV * (sC - sJoin), gz + sC * uz + sideOff * pz)
			local pos = top + nVec * (lift - thick / 2)
			return part({
				pos = CFrame.fromMatrix(pos, vX, nVec, vX:Cross(nVec)),
				size = Vector3.new(width, thick, len),
				color = color, material = material, transparency = transparency or 0,
				name = name, collide = false, shadow = false, parent = folders.Roads,
			})
		end
		walkPart("GateWalkRunner", 5.4, 0.08, sD, dLen, 0, MARBLE_C, Enum.Material.Marble, 0.07, 0)
		for _, sgn in { -1, 1 } do
			walkPart("GateWalkPiping", 0.3, 0.07, sD, dLen, sgn * (wHalf - 0.42), accentC, Enum.Material.Neon, 0.06, 0.08)
		end
		walkPart("GateWalkSpine", 0.16, 0.07, sD, dLen, 0, CREAM_C, Enum.Material.Neon, 0.08, 0.04)
		for k = 1, 2 do
			local sc = sA + dLen * (if k == 1 then 0.34 else 0.68)
			for _, sgn in { -1, 1 } do
				local top = Vector3.new(gx + (sc + 0.45) * ux + sgn * 0.65 * px, WALK_TOP - slopeV * (sc + 0.45 - sJoin), gz + (sc + 0.45) * uz + sgn * 0.65 * pz)
				local baseCF = CFrame.fromMatrix(top + nVec * 0.06, vX, nVec, vX:Cross(nVec))
				part({
					pos = baseCF * CFrame.Angles(0, math.rad(sgn * 35), 0),
					size = Vector3.new(1.75, 0.06, 0.26),
					color = accentC, material = Enum.Material.Neon, transparency = 0.05,
					name = "GateWalkChevron", collide = false, shadow = false, parent = folders.Roads,
				})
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
		local kind = egg.id or "Common"
		local e = k.child("EggModel_" .. index)
		-- v8.29: проработанную модель яйца строит общий рецепт MapConfig.EggRecipe
		-- (он же используется клиентом для яйца в руках и 3D-раскола скорлупы).
		MapBuilder.EggRecipe(kind, "full", function(shape, name, pos, size, color, material, opts)
			opts = opts or {}
			local px, py, pz = xp + pos.X, y0 + pos.Y, z0 + pos.Z
			-- нижнее тело EggBuy_XX — по нему KioskService находит витрину яйца
			if name == "EggBody" then name = string.format("EggBuy_%02d", index) end
			if shape == "ball" then
				e.ball(px, py, pz, size, color, material, name, { rot = opts.rot, transparency = opts.transparency, shadow = opts.shadow })
			elseif shape == "cyl" then
				-- в рецепте size = (высота, диаметр, диаметр), у кита cyl(diameter, height)
				e.cyl(px, py, pz, size.Y, size.X, color, material, name, { rot = opts.rot, transparency = opts.transparency, shadow = opts.shadow })
			else
				e.box(px, py, pz, size.X, size.Y, size.Z, color, material, name, { rot = opts.rot, transparency = opts.transparency, shadow = opts.shadow })
			end
		end, false)
		-- v8.28: неоновая окантовка-колыбель у основания яйца (на чаше подставки)
		e.cyl(xp, y0 + 0.02, z0, 2.18, 0.1, lighten(egg.color, 0.3), neonMat, "EggCradle")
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
	--  v8.36 ПАЛАТКА 3 — «УЛУЧШЕНИЯ» (север): буст исследования, ДНК-улучшение,
	--  VIP Буст и VIP-ракета на подиуме; монеты и свиток на прилавке; эмблема — стрелка вверх
	-- ═══════════════════════════════════════════════════════════
	local function goodsUpgradeTent(k, tk, theme: Color3, accent: Color3)
		local deep = darken(theme, 0.42)
		local soft = lighten(theme, 0.26)
		local goldC = Color3.fromHex("#FFD24A")
		local cyanC = Color3.fromHex("#5AD8FF")
		local greenC = Color3.fromHex("#7FE3A0")
		local pinkC = Color3.fromHex("#FF6FA5")

		-- витрина-подиум за прилавком
		k.box(0, FY + 0.8, 3.5, 20.6, 1.6, 1.9, deep, planks, "UpgRiser", { collide = true, shadow = true })
		k.box(0, 1.9, 3.5, 21.2, 0.16, 2.2, trimWood, planks, "UpgRiserTop", { shadow = true })
		for i, px in { -7.2, -2.4, 2.4, 7.2 } do
			k.box(px, 1.25, 2.52, 4.1, 1.0, 0.08, if i % 2 == 1 then accent else soft, planks, "UpgRiserPanel")
		end
		k.box(0, FY + 0.14, 2.53, 20.7, 0.2, 0.1, accent, plastic, "UpgRiserKick")
		local xs = { -7.2, -2.4, 2.4, 7.2 }
		for i = 1, 4 do
			k.cyl(xs[i], 2.2, 3.5, 3.4, 0.44, deep, plastic, "UpgPedestalBase", { shadow = true })
			k.cyl(xs[i], 2.5, 3.5, 2.7, 0.18, accent, plastic, "UpgPedestalTop", { shadow = true })
		end
		local labels = {
			{ "БУСТ +5%\n1 000 $", cyanC },
			{ "ДНК +10%\n2 500 $", greenC },
			{ "VIP +20%\n100 000 $", goldC },
			{ "РАКЕТА\n1 200 ₽", pinkC },
		}
		for i = 1, 4 do
			local lp = k.box(xs[i], 4.45, 2.0, 0.4, 0.4, 0.4, cream, plastic, "UpgLabel", { transparency = 1 })
			local bb = MapBuilder.billboard(lp, labels[i][1], labels[i][2], 70)
			bb.Size = UDim2.fromOffset(128, 60)
			bb.StudsOffset = Vector3.new(0, 0.9, 0)
		end

		-- 1) Буст исследования: колба с голубой жидкостью и пузырями
		k.ball(-7.2, 3.6, 3.5, Vector3.new(2.0, 2.3, 2.0), Color3.fromHex("#BDEBFF"), glassMat, "UpgFlaskGlass", { transparency = 0.5 })
		k.ball(-7.2, 3.3, 3.5, Vector3.new(1.6, 1.5, 1.6), cyanC, neonMat, "UpgFlaskLiquid")
		k.cyl(-7.2, 5.05, 3.5, 0.62, 1.0, Color3.fromHex("#BDEBFF"), glassMat, "UpgFlaskNeck")
		k.cyl(-7.2, 5.6, 3.5, 0.8, 0.18, accent, plastic, "UpgFlaskCap")
		for _, b in { { -0.5, 4.3, 0.3, 0.3 }, { 0.45, 3.9, 0.35, 0.36 }, { 0.05, 4.75, 0.1, 0.24 } } do
			k.ball(-7.2 + b[1], b[2], 3.5 + b[3], b[4], Color3.fromHex("#FFFFFF"), neonMat, "UpgBubble")
		end

		-- 2) ДНК-улучшение: золотой плюс и двойная спираль
		k.box(-2.4, 3.75, 3.5, 0.5, 2.0, 0.5, greenC, neonMat, "UpgPlusV", { shadow = true })
		k.box(-2.4, 3.75, 3.5, 2.0, 0.5, 0.5, greenC, neonMat, "UpgPlusH", { shadow = true })
		for j = 0, 3 do
			local y = 2.95 + j * 0.55
			for _, sx in { -1, 1 } do
				k.ball(-2.4 + sx * 0.95, y, 3.5, 0.34, goldC, neonMat, "UpgHelix")
			end
			k.box(-2.4, y + 0.12, 3.5, 1.9, 0.1, 0.12, Color3.fromHex("#FFFFFF"), plastic, "UpgHelixRung", { rot = CFrame.Angles(0, 0, math.rad(if j % 2 == 0 then 18 else -18)) })
		end

		-- 3) VIP Буст: золотая корона с рубинами
		k.cyl(2.4, 2.95, 3.5, 1.9, 0.42, goldC, metalMat, "UpgCrownBase", { shadow = true })
		for _, a in { -0.8, 0, 0.8 } do
			local sx = 2.4 + a * 0.8
			k.box(sx, 3.45, 3.5, 0.34, 0.75, 0.34, goldC, metalMat, "UpgCrownSpike", { rot = CFrame.Angles(0, 0, math.rad(-a * 16)), shadow = true })
			k.ball(sx - a * 0.12, 3.95, 3.5, 0.32, pinkC, neonMat, "UpgCrownGem")
		end
		k.box(2.4, 3.12, 3.16, 1.5, 0.2, 0.1, pinkC, neonMat, "UpgCrownBand")

		-- 4) VIP-ракета «Комета»: корпус, нос, окно, кили, пламя
		k.cyl(7.2, 3.95, 3.5, 1.05, 2.3, Color3.fromHex("#E8ECF5"), metalMat, "UpgRocketBody", { shadow = true })
		k.ball(7.2, 5.35, 3.5, 1.05, Color3.fromHex("#FF5A6E"), neonMat, "UpgRocketNose")
		k.ball(7.2, 4.25, 3.0, 0.46, Color3.fromHex("#8FE0FF"), neonMat, "UpgRocketWindow")
		for _, sx in { -1, 1 } do
			k.box(7.2 + sx * 0.62, 2.98, 3.5, 0.18, 0.9, 0.7, Color3.fromHex("#FF5A6E"), plastic, "UpgRocketFin", { rot = CFrame.Angles(0, 0, math.rad(sx * -18)), shadow = true })
		end
		k.ball(7.2, 2.9, 3.5, Vector3.new(0.72, 0.5, 0.72), Color3.fromHex("#FFB347"), neonMat, "UpgRocketFlame")

		-- прилавок: горка золотых монет, свиток с «+10%», маленькие колбы-бусты
		local yC = CT + 0.11
		for _, c in { { -4.95, 0.42, 0, 0.7 }, { -4.25, 0.42, 0.1, 0.7 }, { -4.6, 0.42, 0.38, 0.7 }, { -4.6, 0.86, 0.12, 0.68 } } do
			k.cyl(c[1], yC + c[2], -4.7 + c[3], 0.72, 0.14, goldC, metalMat, "UpgCoinStack")
		end
		local scrollCF = CFrame.new(0.0, yC + 0.2, -4.65) * CFrame.Angles(0, math.rad(-14), 0)
		k.cbox(scrollCF, 3.0, 0.34, 1.0, Color3.fromHex("#FFF1CC"), plastic, "UpgScroll", { shadow = true })
		k.cbox(scrollCF * CFrame.new(0, 0.18, 0), 0.9, 0.14, 0.7, greenC, neonMat, "UpgScrollSign")
		k.cbox(scrollCF * CFrame.new(0, 0.2, 0), 0.24, 0.16, 0.2, Color3.fromHex("#FFFFFF"), neonMat, "UpgScrollSignH")
		for i, bx in { 4.3, 4.85, 5.4 } do
			local col = if i == 1 then cyanC elseif i == 2 then greenC else goldC
			k.ball(bx, yC + 0.36, -4.6, 0.52, col, neonMat, "UpgMiniBottle")
			k.cyl(bx, yC + 0.68, -4.6, 0.22, 0.28, accent, plastic, "UpgMiniBottleCap")
		end
		k.box(9.1, yC + 0.48, -4.6, 1.05, 1.0, 0.5, darkBoard, plastic, "UpgPriceBoard", { shadow = true })
		k.box(9.1, yC + 0.86, -4.34, 0.66, 0.15, 0.08, accent, plastic, "UpgPriceBoardBar")
		k.box(9.1, yC + 0.5, -4.34, 0.46, 0.13, 0.08, cyanC, plastic, "UpgPriceBoardBar")
		k.ball(9.1, yC + 1.16, -4.6, 0.46, goldC, metalMat, "UpgPriceBell")

		-- v8.36: точка промпта магазина улучшений (KioskService вешает ShopMenuPrompt)
		k.box(0, CT + 0.55, -5.38, 0.5, 0.5, 0.2, accent, plastic, "ShopMenuPoint", { transparency = 1 })

		-- вращающаяся эмблема наверху: золотая монета со стрелкой вверх
		tk.cyl(0, 13.45, -1.2, 2.4, 0.34, goldC, metalMat, "TopperUpCoin", { axis = "Z" })
		for _, sz in { -1, 1 } do
			local pz = -1.2 + sz * 0.24
			tk.box(0, 13.42, pz, 0.5, 0.95, 0.16, greenC, neonMat, "TopperUpStem")
			tk.box(0, 13.72, pz, 0.95, 0.3, 0.16, greenC, neonMat, "TopperUpHeadL", { rot = CFrame.Angles(0, 0, math.rad(-45)) })
			tk.box(0, 13.72, pz, 0.95, 0.3, 0.16, greenC, neonMat, "TopperUpHeadR", { rot = CFrame.Angles(0, 0, math.rad(45)) })
		end
	end

	-- ═══════════════════════════════════════════════════════════
	--  v8.36 ПАЛАТКА 4 — «ИГРУШЕЧНОЕ ОРУЖИЕ» (юг): бита, огромная рука, кожура
	--  банана и пищалка-молоток на подиуме; щит, боксёрские перчатки и корзина
	--  молотков на прилавке; эмблема — оранжевый щит со звездой
	-- ═══════════════════════════════════════════════════════════
	local function goodsWeaponsTent(k, tk, theme: Color3, accent: Color3)
		local deep = darken(theme, 0.42)
		local soft = lighten(theme, 0.26)
		local batC = Color3.fromHex("#FF5A6E")
		local handC = Color3.fromHex("#FFB347")
		local peelC = Color3.fromHex("#FFE14A")
		local mintC = Color3.fromHex("#7FE3C4")
		local whiteC = Color3.fromHex("#FFF6E6")

		-- витрина-подиум за прилавком
		k.box(0, FY + 0.8, 3.5, 20.6, 1.6, 1.9, deep, planks, "WpnRiser", { collide = true, shadow = true })
		k.box(0, 1.9, 3.5, 21.2, 0.16, 2.2, trimWood, planks, "WpnRiserTop", { shadow = true })
		for i, px in { -7.2, -2.4, 2.4, 7.2 } do
			k.box(px, 1.25, 2.52, 4.1, 1.0, 0.08, if i % 2 == 1 then accent else soft, planks, "WpnRiserPanel")
		end
		k.box(0, FY + 0.14, 2.53, 20.7, 0.2, 0.1, accent, plastic, "WpnRiserKick")
		local xs = { -7.2, -2.4, 2.4, 7.2 }
		for i = 1, 4 do
			k.cyl(xs[i], 2.2, 3.5, 3.4, 0.44, deep, plastic, "WpnPedestalBase", { shadow = true })
			k.cyl(xs[i], 2.5, 3.5, 2.7, 0.18, accent, plastic, "WpnPedestalTop", { shadow = true })
		end
		local labels = {
			{ "БИТА\n500 $", batC },
			{ "РУКА\n750 $", handC },
			{ "БАНАН\n400 $", peelC },
			{ "МОЛОТОК\n1 000 $", mintC },
		}
		for i = 1, 4 do
			local lp = k.box(xs[i], 4.45, 2.0, 0.4, 0.4, 0.4, cream, plastic, "WpnLabel", { transparency = 1 })
			local bb = MapBuilder.billboard(lp, labels[i][1], labels[i][2], 70)
			bb.Size = UDim2.fromOffset(128, 60)
			bb.StudsOffset = Vector3.new(0, 0.9, 0)
		end

		-- 1) Надувная бита: рукоять-цилиндр и толстый дутый ствол с шариком-кончиком, наискось
		local batCF = CFrame.new(-7.2, 3.85, 3.5) * CFrame.Angles(0, 0, math.rad(-28))
		k.cbox(batCF * CFrame.new(0, -0.75, 0), 0.36, 1.2, 0.36, Color3.fromHex("#8B5A2B"), plastic, "WpnBatGrip", { shadow = true })
		k.cbox(batCF * CFrame.new(0, -1.38, 0), 0.5, 0.16, 0.5, accent, plastic, "WpnBatPommel")
		k.cbox(batCF * CFrame.new(0, 0.45, 0), 0.72, 1.7, 0.72, batC, plastic, "WpnBatBarrel", { shadow = true })
		local batTip = batCF * Vector3.new(0, 1.32, 0)
		k.ball(batTip.X, batTip.Y, batTip.Z, 0.72, batC, plastic, "WpnBatTip")
		k.cbox(batCF * CFrame.new(0, 0.15, 0), 0.78, 0.22, 0.78, whiteC, plastic, "WpnBatBand")

		-- 2) Огромная рука: поролоновая ладонь, четыре пальца и большой палец
		k.ball(-2.4, 3.55, 3.5, Vector3.new(1.7, 1.9, 1.0), handC, plastic, "WpnHandPalm", { shadow = true })
		for j = 0, 3 do
			local fx = -3.15 + j * 0.5
			k.cyl(fx, 4.55 + (if j == 1 or j == 2 then 0.22 else 0), 3.5, 0.46, 1.2, handC, plastic, "WpnHandFinger", { shadow = true })
		end
		k.cyl(-3.45, 3.6, 3.45, 0.44, 0.95, handC, plastic, "WpnHandThumb", { rot = CFrame.Angles(0, 0, math.rad(-52)), shadow = true })
		k.box(-2.4, 3.65, 3.0, 1.0, 0.24, 0.12, whiteC, plastic, "WpnHandStripe")

		-- 3) Кожура банана: жёлтая середина, три отогнутых лепестка и коричневый хвостик
		k.ball(2.4, 2.85, 3.5, Vector3.new(1.3, 0.55, 1.3), peelC, plastic, "WpnPeelCore", { shadow = true })
		for _, a in { 0, 120, 240 } do
			local r = math.rad(a)
			local flap = CFrame.new(2.4 + math.cos(r) * 0.78, 3.08, 3.5 + math.sin(r) * 0.78) * CFrame.Angles(math.rad(-32), -r, 0)
			k.cbox(flap, 0.62, 0.16, 1.35, Color3.fromHex("#FFD12E"), plastic, "WpnPeelFlap", { shadow = true })
			k.ball(2.4 + math.cos(r) * 1.38, 3.42, 3.5 + math.sin(r) * 1.38, 0.3, Color3.fromHex("#A8742E"), plastic, "WpnPeelTip")
		end
		k.cyl(2.4, 3.42, 3.5, 0.26, 0.62, Color3.fromHex("#8B5A2B"), plastic, "WpnPeelStem")

		-- 4) Пищалка-молоток: рукоять, мятная голова-цилиндр и шарик-пищалка
		local hamCF = CFrame.new(7.2, 3.85, 3.5) * CFrame.Angles(0, 0, math.rad(24))
		k.cbox(hamCF * CFrame.new(0, -0.55, 0), 0.34, 1.9, 0.34, Color3.fromHex("#FFD24A"), plastic, "WpnHammerGrip", { shadow = true })
		k.cbox(hamCF * CFrame.new(0, 0.62, 0), 1.85, 0.95, 0.95, mintC, plastic, "WpnHammerHead", { shadow = true })
		local hfL, hfR, hSq = hamCF * Vector3.new(0.98, 0.62, 0), hamCF * Vector3.new(-0.98, 0.62, 0), hamCF * Vector3.new(0, 1.2, 0)
		k.ball(hfL.X, hfL.Y, hfL.Z, 0.62, whiteC, plastic, "WpnHammerFace")
		k.ball(hfR.X, hfR.Y, hfR.Z, 0.62, whiteC, plastic, "WpnHammerFace")
		k.ball(hSq.X, hSq.Y, hSq.Z, 0.4, Color3.fromHex("#FF6FA5"), plastic, "WpnHammerSqueaker")

		-- прилавок: щит с эмблемой, боксёрские перчатки, корзина с маленькими молотками
		local yC = CT + 0.11
		local shCF = CFrame.new(-4.65, yC + 0.72, -4.45) * CFrame.Angles(math.rad(-14), math.rad(180), 0)
		k.cbox(shCF, 2.15, 2.3, 0.22, accent, plastic, "WpnShield", { shadow = true })
		k.cbox(shCF * CFrame.new(0, 0, 0.14), 1.55, 1.7, 0.12, batC, plastic, "WpnShieldField")
		k.cbox(shCF * CFrame.new(0, 0, 0.22), 0.5, 1.1, 0.08, whiteC, plastic, "WpnShieldStarV")
		k.cbox(shCF * CFrame.new(0, 0, 0.22), 1.1, 0.5, 0.08, whiteC, plastic, "WpnShieldStarH")
		for _, gx in { -0.55, 0.6 } do
			k.ball(gx, yC + 0.42, -4.6, Vector3.new(1.0, 0.95, 0.9), batC, plastic, "WpnGlove", { shadow = true })
			k.ball(gx - 0.28, yC + 0.3, -4.25, 0.46, batC, plastic, "WpnGloveThumb")
			k.cyl(gx, yC + 0.95, -4.6, 0.66, 0.24, whiteC, plastic, "WpnGloveCuff")
		end
		k.cyl(4.85, yC + 0.38, -4.6, 2.2, 0.72, Color3.fromHex("#C99357"), planks, "WpnBasket")
		k.cyl(4.85, yC + 0.7, -4.6, 2.0, 0.12, Color3.fromHex("#8B5A2B"), planks, "WpnBasketRim")
		for i, bx in { 4.25, 4.85, 5.45 } do
			k.box(bx, yC + 1.05, -4.55, 0.3, 1.3, 0.3, Color3.fromHex("#FFD24A"), plastic, "WpnMiniHammerGrip", { rot = CFrame.Angles(0, 0, math.rad(-14 + i * 14)) })
			k.box(bx + 0.08 * (i - 2), yC + 1.72, -4.55, 0.95, 0.5, 0.5, mintC, plastic, "WpnMiniHammerHead", { rot = CFrame.Angles(0, 0, math.rad(-14 + i * 14)) })
		end
		k.box(9.05, yC + 0.42, -4.6, 1.1, 0.8, 0.56, darkBoard, plastic, "WpnPriceBoard", { shadow = true })
		k.box(9.05, yC + 0.56, -4.3, 0.74, 0.15, 0.08, peelC, plastic, "WpnPriceBoardBar")
		k.box(9.05, yC + 0.26, -4.3, 0.52, 0.13, 0.08, mintC, plastic, "WpnPriceBoardBar")

		-- v8.36: точка промпта оружейного прилавка (KioskService вешает WeaponMenuPrompt)
		k.box(0, CT + 0.55, -5.38, 0.5, 0.5, 0.2, accent, plastic, "WeaponMenuPoint", { transparency = 1 })

		-- вращающаяся эмблема наверху: оранжевый щит со звездой
		tk.cyl(0, 13.45, -1.2, 2.4, 0.34, theme, metalMat, "TopperShield", { axis = "Z" })
		for _, sz in { -1, 1 } do
			local pz = -1.2 + sz * 0.24
			tk.box(0, 13.45, pz, 0.34, 1.25, 0.16, whiteC, neonMat, "TopperStarV")
			tk.box(0, 13.45, pz, 1.25, 0.34, 0.16, whiteC, neonMat, "TopperStarH")
			tk.box(0, 13.45, pz, 0.74, 0.74, 0.16, whiteC, neonMat, "TopperStarD", { rot = CFrame.Angles(0, 0, math.rad(45)) })
		end
	end

	-- ═══════════════════════════════════════════════════════════
	--  СБОРКА ПАЛАТОК (v8.36: четыре — крестом вокруг медальона)
	-- ═══════════════════════════════════════════════════════════
	-- v8.9.1: яйца (запад) и питомцы (восток) — на диаметре 180° ↔ 0° (прямая стыка
	-- заборов «Кролика» и «Лягушки», z = 0); v8.36: улучшения (север, 270°) и
	-- игрушечное оружие (юг, 90°) — на перпендикулярном диаметре, лицом к медальону
	local function tentCF(spec): CFrame
		local a = math.rad(spec.angle)
		local origin = Vector3.new(math.cos(a) * spec.radius, sandTop, math.sin(a) * spec.radius)
		return CFrame.lookAt(origin, Vector3.new(0, sandTop, 0))
	end
	local TENT_SPIN = {
		Eggs = { speed = 0.8, pivotY = 13.25 },
		Pets = { speed = -1.0, pivotY = 13.45 },
		Upgrades = { speed = 0.7, pivotY = 13.45 },
		Weapons = { speed = -0.9, pivotY = 13.45 },
	}
	local TENT_GOODS = {
		Eggs = goodsEggTent,
		Pets = goodsPetTent,
		Upgrades = goodsUpgradeTent,
		Weapons = goodsWeaponsTent,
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

	-- v8.37: арка «PET FACTORY» удалена; v8.38: возвращены дорожки, добавлены экстерьер баз и декор площади
end

-- ═══════════════════════════════════════════════════════════════
--  7. ЭКСТЕРЬЕР БАЗ И УКРАШЕНИЕ ЦЕНТРАЛЬНОЙ ПЛОЩАДИ (v8.38)
--  • у ворот каждой базы (со стороны площади): «питомец-хранитель» — статуя
--    покровителя базы (Котик, Собачка, Попугай, Рыбка, Панда, Лисёнок, Кролик,
--    Лягушка) на пьедестале с табличкой; напротив — клумба-герб с флагом и
--    щитом в цветах базы; у ворот — 2 фонаря, вдоль забора — вазоны с цветами
--    и 2 стриженых деревца по краям (папка Map.Exterior, вне бюджета участка);
--  • на площади: 8 цветочных партеров (на осях за палатками и на диагоналях за
--    фонарями) с неоновыми шарами, 4 гирлянды флажков между фонарями (цвета
--    соседних баз) и 4 обелиска-фонаря на осях у кольца хаба.
-- ═══════════════════════════════════════════════════════════════
do
	local P = MapConfig.Plots
	local H = MapConfig.Hub
	local L = MapConfig.SurfaceLevels
	local ext = folders.Exterior
	local C = MapConfig.color
	local baseY = L.RingRoadTop             -- 0.60: уровень двора
	local stoneC = C("Stone")
	local woodC, woodDark = C("Wood"), C("WoodDark")
	local goldC = Color3.fromHex("#FFD24A")
	local leafC = Color3.fromHex("#4FA85A")
	local leafC2 = Color3.fromHex("#72CC6E")
	local soilC = Color3.fromHex("#6B4F36")
	local whiteC = Color3.fromHex("#FFF6E6")
	local blackC = Color3.fromHex("#23262F")
	local pinkC = Color3.fromHex("#FF8FB8")
	local plastic = Enum.Material.SmoothPlastic
	local marbleM = Enum.Material.Marble
	local neonM = Enum.Material.Neon
	local metalM = Enum.Material.Metal
	local cobbleM = Enum.Material.Cobblestone
	local planksM = Enum.Material.WoodPlanks

	local function rz(deg: number): CFrame return CFrame.Angles(0, 0, math.rad(deg)) end
	local function rx(deg: number): CFrame return CFrame.Angles(math.rad(deg), 0, 0) end
	local function ry(deg: number): CFrame return CFrame.Angles(0, math.rad(deg), 0) end

	-- ── 7.1 ЭКСТЕРЬЕР БАЗ ──
	local STATUE_SPECIES = { "Cat", "Dog", "Parrot", "Fish", "Panda", "Fox", "Rabbit", "Frog" }
	for i = 1, P.Count do
		local f = P.frame(i)
		local acc = P.accent(i)
		local accent = acc.color
		local species = STATUE_SPECIES[i] or "Cat"
		local rotF = f - f.Position
		local origin = Vector3.new(f.Position.X, baseY, f.Position.Z)
		local model = MapBuilder.model(string.format("BaseExterior_%02d", i), ext)
		model:SetAttribute("PlotIndex", i)
		model:SetAttribute("Species", species)
		-- локальные координаты базы: lx — вдоль забора (ворота в lx=0), h — вверх от двора, lz — к площади (−Z)
		local function wp(lx: number, h: number, lz: number): Vector3
			return origin + rotF * Vector3.new(lx, h, lz)
		end
		local function P_(name: string, lx: number, h: number, lz: number, sx: number, sy: number, sz: number, color: Color3, material: Enum.Material?, opts: any?)
			opts = opts or {}
			local cf = CFrame.new(wp(lx, h, lz)) * rotF
			if opts.rot then cf = cf * opts.rot end
			return part({
				pos = cf, size = Vector3.new(sx, sy, sz), color = color, material = material or plastic,
				name = name, collide = opts.collide == true, shadow = opts.shadow ~= false,
				transparency = opts.transparency or 0, parent = model,
			})
		end
		local function B_(name: string, lx: number, h: number, lz: number, d: any, color: Color3, material: Enum.Material?, rot: CFrame?, opts: any?)
			opts = opts or {}
			local cf = CFrame.new(wp(lx, h, lz)) * rotF
			if rot then cf = cf * rot end
			local isNum = typeof(d) == "number"
			local sizeV = if isNum then nil else Vector3.new(d[1], d[2], d[3])
			return ball({
				pos = cf, diameter = if isNum then d else 3, size = sizeV,
				color = color, material = material or plastic, name = name, collide = false,
				shadow = opts.shadow ~= false, transparency = opts.transparency or 0, parent = model,
			})
		end
		local function C_(name: string, lx: number, h: number, lz: number, diameter: number, height: number, color: Color3, material: Enum.Material?, opts: any?)
			opts = opts or {}
			local cf = CFrame.new(wp(lx, h, lz)) * rotF
			if opts.rot then cf = cf * opts.rot end
			return cyl({
				pos = cf, diameter = diameter, height = height, axis = opts.axis or "Y", color = color, material = material or plastic,
				name = name, collide = opts.collide == true, shadow = opts.shadow ~= false,
				transparency = opts.transparency or 0, parent = model,
			})
		end

		-- ── статуя покровителя на пьедестале (слева от ворот, если смотреть на базу) ──
		local lxS, lzS = -25, -71.5
		P_("PedestalBase", lxS, 0.24, lzS, 5.8, 0.48, 5.8, stoneC, cobbleM, { collide = true })
		P_("PedestalShaft", lxS, 0.94, lzS, 4.3, 0.92, 4.3, Color3.fromHex("#EDE3D0"), marbleM, { collide = true })
		P_("PedestalBand", lxS, 1.36, lzS, 4.46, 0.14, 4.46, accent, plastic)
		P_("PedestalCap", lxS, 1.55, lzS, 5.1, 0.3, 5.1, stoneC, cobbleM, { collide = true })
		local plaque = P_("Plaque", lxS, 0.92, lzS - 2.19, 3.7, 0.72, 0.12, Color3.fromHex("#141826"), plastic, { shadow = false })
		makeSignFace(plaque, Enum.NormalId.Front, string.upper(acc.name), accent, "PlaqueText")
		local h0 = 1.70
		local function sb(name: string, dx: number, dy: number, dz: number, d: any, color: Color3, material: Enum.Material?, rot: CFrame?, opts: any?)
			return B_(name, lxS + dx, h0 + dy, lzS + dz, d, color, material, rot, opts)
		end
		local function pb(name: string, dx: number, dy: number, dz: number, sx: number, sy: number, sz: number, color: Color3, material: Enum.Material?, rot: CFrame?)
			return P_(name, lxS + dx, h0 + dy, lzS + dz, sx, sy, sz, color, material, { rot = rot, shadow = true })
		end
		local function sc(name: string, dx: number, dy: number, dz: number, diameter: number, height: number, color: Color3, material: Enum.Material?, rot: CFrame?)
			return C_(name, lxS + dx, h0 + dy, lzS + dz, diameter, height, color, material, { rot = rot, shadow = true })
		end

		if species == "Cat" then
			sb("StatBody", 0, 1.2, 0.3, { 2.5, 2.5, 2.3 }, accent, plastic)
			sb("StatHead", 0, 3.05, -0.15, { 2.35, 2.1, 2.1 }, accent, plastic)
			sb("StatMuzzle", 0, 2.8, -1.06, { 0.95, 0.6, 0.5 }, whiteC, plastic)
			sb("StatNose", 0, 2.9, -1.36, 0.26, pinkC, plastic)
			sb("StatTailA", 1.35, 0.85, 0.85, 0.6, accent, plastic)
			sb("StatTailB", 1.62, 1.42, 0.72, 0.52, accent, plastic)
			for _, s in { -1, 1 } do
				pb("StatEar", s * 0.74, 4.06, -0.1, 0.92, 1.05, 0.34, accent, plastic, rz(s * -22))
				pb("StatEarIn", s * 0.74, 4.02, -0.26, 0.5, 0.62, 0.14, pinkC, plastic, rz(s * -22))
				sb("StatEye", s * 0.5, 3.2, -1.12, 0.34, blackC, plastic)
				sb("StatPaw", s * 0.58, 0.34, -0.78, { 0.78, 0.52, 0.95 }, accent, plastic)
				pb("StatWhisker", s * 1.15, 2.86, -1.18, 1.0, 0.06, 0.06, whiteC, plastic, ry(s * 18))
				pb("StatWhisker", s * 1.15, 2.68, -1.18, 1.0, 0.06, 0.06, whiteC, plastic, ry(s * 18))
			end
		elseif species == "Dog" then
			sb("StatBody", 0, 1.2, 0.3, { 2.45, 2.5, 2.25 }, accent, plastic)
			sb("StatHead", 0, 3.05, -0.15, { 2.3, 2.05, 2.05 }, accent, plastic)
			sc("StatCollar", 0, 2.12, -0.05, 1.75, 0.26, goldC, metalM)
			sb("StatSnout", 0, 2.72, -1.16, { 1.0, 0.72, 0.86 }, whiteC, plastic)
			sb("StatNose", 0, 2.88, -1.56, 0.36, blackC, plastic)
			pb("StatTongue", 0, 2.42, -1.5, 0.34, 0.5, 0.12, pinkC, plastic, rx(12))
			pb("StatTail", 1.15, 1.55, 0.95, 0.42, 0.42, 1.15, accent, plastic, rx(-38))
			for _, s in { -1, 1 } do
				sb("StatEar", s * 1.14, 3.22, -0.05, { 0.55, 1.4, 0.5 }, Color3.fromHex("#8B5A2B"), plastic, rz(s * -16))
				sb("StatEye", s * 0.48, 3.22, -1.1, 0.32, blackC, plastic)
				sb("StatPaw", s * 0.58, 0.34, -0.78, { 0.8, 0.52, 0.95 }, accent, plastic)
			end
		elseif species == "Parrot" then
			sc("StatPerch", 0, 0.08, 0, 0.3, 2.6, woodDark, plastic, rz(90))
			sb("StatBody", 0, 2.2, 0.15, { 1.95, 2.55, 1.9 }, accent, plastic)
			sb("StatBelly", 0, 2.0, -0.62, { 1.25, 1.6, 0.75 }, whiteC, plastic)
			sb("StatHead", 0, 3.78, -0.05, 1.5, accent, plastic)
			sb("StatBeak", 0, 3.68, -0.92, { 0.72, 0.62, 0.78 }, Color3.fromHex("#FF8C2E"), plastic)
			sb("StatBeakTip", 0, 3.46, -1.1, 0.34, Color3.fromHex("#D9601A"), plastic)
			sb("StatCrestA", 0, 4.86, 0.0, { 0.34, 0.95, 0.3 }, Color3.fromHex("#FF5A4E"), plastic, rx(-14))
			sb("StatCrestB", -0.26, 4.7, 0.06, { 0.3, 0.8, 0.28 }, Color3.fromHex("#FF8C2E"), plastic, rz(18))
			sb("StatCrestC", 0.26, 4.7, 0.06, { 0.3, 0.8, 0.28 }, Color3.fromHex("#FFC93C"), plastic, rz(-18))
			pb("StatFeatherA", 0.24, 1.9, 0.95, 0.38, 2.9, 0.22, Color3.fromHex("#3DBE6A"), plastic, rx(-24))
			pb("StatFeatherB", -0.14, 2.0, 1.02, 0.36, 2.7, 0.22, Color3.fromHex("#FF5A4E"), plastic, rx(-28))
			pb("StatFeatherC", 0.02, 2.1, 1.1, 0.34, 2.9, 0.2, accent, plastic, rx(-32))
			for _, s in { -1, 1 } do
				sc("StatPerchPost", s * 1.0, -0.02, 0, 0.34, 0.24, woodDark, plastic)
				sb("StatFoot", s * 0.42, 0.28, -0.1, 0.42, goldC, metalM)
				sb("StatPatch", s * 0.62, 3.86, -0.42, 0.62, whiteC, plastic)
				sb("StatEye", s * 0.56, 3.92, -0.76, 0.3, blackC, plastic)
				sb("StatWing", s * 0.98, 2.2, 0.3, { 0.5, 1.95, 1.15 }, Color3.fromHex("#3DBE6A"), plastic, rz(s * -12))
			end
		elseif species == "Fish" then
			local bY, tilt = 2.75, rx(-24)
			sb("StatWave", 0, 0.3, 0.1, { 2.9, 0.6, 1.8 }, Color3.fromHex("#BDEBFF"), plastic)
			sb("StatBody", 0, bY, 0.15, { 2.55, 2.0, 1.35 }, accent, plastic, tilt)
			sb("StatBelly", 0, bY - 0.2, -0.35, { 1.55, 1.05, 0.6 }, whiteC, plastic, tilt)
			pb("StatDorsal", 0, bY + 1.12, 0.35, 0.2, 0.85, 1.2, Color3.fromHex("#FF8C2E"), plastic, tilt)
			sb("StatMouth", 0, bY - 0.42, -0.98, { 0.42, 0.24, 0.2 }, Color3.fromHex("#1E5F7A"), plastic, tilt)
			sb("StatBubbleA", 0.95, 4.7, -0.3, 0.4, Color3.fromHex("#BDEBFF"), neonM, nil, { transparency = 0.15, shadow = false })
			sb("StatBubbleB", 0.6, 5.25, -0.35, 0.28, Color3.fromHex("#BDEBFF"), neonM, nil, { transparency = 0.15, shadow = false })
			sb("StatBubbleC", 1.15, 5.55, -0.25, 0.2, Color3.fromHex("#BDEBFF"), neonM, nil, { transparency = 0.15, shadow = false })
			for _, s in { -1, 1 } do
				sb("StatEyeW", s * 0.58, bY + 0.42, -0.72, 0.64, whiteC, plastic)
				sb("StatPupil", s * 0.6, bY + 0.44, -0.98, 0.3, blackC, plastic)
				pb("StatFin", s * 1.22, bY - 0.25, -0.05, 0.2, 0.75, 0.7, Color3.fromHex("#FF8C2E"), plastic, rz(s * -38))
				pb("StatTailFin", s * 0.4, bY - 1.22, 0.92, 0.95, 0.2, 1.0, Color3.fromHex("#FF8C2E"), plastic, rz(s * 30) * rx(-24))
			end
		elseif species == "Panda" then
			sb("StatBody", 0, 1.3, 0.3, { 2.6, 2.7, 2.4 }, whiteC, plastic)
			sb("StatHead", 0, 3.15, -0.15, { 2.4, 2.15, 2.15 }, whiteC, plastic)
			sb("StatNose", 0, 2.9, -1.22, 0.32, blackC, plastic)
			for _, s in { -1, 1 } do
				sb("StatEar", s * 0.85, 4.06, -0.05, { 0.9, 0.9, 0.62 }, blackC, plastic)
				sb("StatPatch", s * 0.52, 3.24, -1.06, { 0.66, 0.84, 0.36 }, blackC, plastic, rz(s * 24))
				sb("StatPupil", s * 0.5, 3.28, -1.26, 0.18, whiteC, plastic, nil, { shadow = false })
				sb("StatArm", s * 1.18, 1.72, -0.3, { 0.72, 1.55, 0.8 }, blackC, plastic, rz(s * 14))
				sb("StatLeg", s * 0.7, 0.42, -0.52, { 1.05, 0.82, 1.35 }, blackC, plastic)
			end
		elseif species == "Fox" then
			sb("StatBody", 0, 1.22, 0.3, { 2.4, 2.5, 2.2 }, accent, plastic)
			sb("StatHead", 0, 3.05, -0.15, { 2.3, 2.0, 2.0 }, accent, plastic)
			sb("StatChin", 0, 2.52, -1.04, { 0.62, 0.5, 0.5 }, whiteC, plastic)
			sb("StatNose", 0, 2.88, -1.3, 0.3, blackC, plastic)
			sb("StatTailA", 1.32, 1.0, 0.9, 1.25, accent, plastic)
			sb("StatTailB", 1.72, 1.68, 0.95, 1.12, accent, plastic)
			sb("StatTailC", 2.0, 2.38, 0.88, 0.95, accent, plastic)
			sb("StatTailTip", 2.14, 2.9, 0.82, 0.66, whiteC, plastic)
			for _, s in { -1, 1 } do
				pb("StatEar", s * 0.74, 4.2, -0.05, 0.95, 1.25, 0.36, accent, plastic, rz(s * -20))
				pb("StatEarTip", s * 0.9, 4.7, -0.05, 0.45, 0.42, 0.38, blackC, plastic, rz(s * -20))
				sb("StatCheek", s * 0.38, 2.78, -0.92, { 0.95, 0.72, 0.62 }, whiteC, plastic)
				sb("StatEye", s * 0.5, 3.2, -1.08, 0.32, blackC, plastic)
				sb("StatPaw", s * 0.56, 0.34, -0.78, { 0.78, 0.52, 0.95 }, accent, plastic)
			end
		elseif species == "Rabbit" then
			sb("StatBody", 0, 1.15, 0.3, { 2.3, 2.4, 2.2 }, accent, plastic)
			sb("StatHead", 0, 2.95, -0.15, { 2.1, 1.95, 1.95 }, accent, plastic)
			sb("StatNose", 0, 2.84, -1.18, 0.26, pinkC, plastic)
			pb("StatTeeth", 0, 2.56, -1.1, 0.32, 0.3, 0.12, whiteC, plastic)
			sb("StatTail", 1.3, 0.72, 0.92, 0.85, whiteC, plastic)
			for _, s in { -1, 1 } do
				sb("StatEar", s * 0.5, 4.55, -0.02, { 0.64, 2.5, 0.5 }, accent, plastic, rz(s * -8))
				sb("StatEarIn", s * 0.5, 4.55, -0.22, { 0.32, 1.75, 0.22 }, Color3.fromHex("#FFF0F6"), plastic, rz(s * -8))
				sb("StatEye", s * 0.5, 3.1, -1.02, 0.32, blackC, plastic)
				sb("StatPaw", s * 0.56, 0.34, -0.76, { 0.76, 0.52, 0.95 }, accent, plastic)
				sb("StatCheek", s * 0.52, 2.6, -0.92, 0.58, whiteC, plastic)
			end
		elseif species == "Frog" then
			sb("StatBody", 0, 1.12, 0.1, { 2.95, 2.15, 2.65 }, accent, plastic)
			sb("StatBelly", 0, 0.92, -0.82, { 1.75, 1.25, 0.5 }, Color3.fromHex("#D8F5B8"), plastic)
			pb("StatMouth", 0, 1.98, -1.14, 1.5, 0.14, 0.2, Color3.fromHex("#2C7A3A"), plastic)
			for _, s in { -1, 1 } do
				sb("StatBump", s * 0.74, 3.0, -0.42, 0.98, accent, plastic)
				sb("StatEyeW", s * 0.74, 3.14, -0.7, 0.66, whiteC, plastic)
				sb("StatPupil", s * 0.74, 3.16, -0.92, 0.32, blackC, plastic)
				sb("StatCheek", s * 1.0, 1.72, -0.95, { 0.52, 0.32, 0.22 }, pinkC, plastic)
				sb("StatFrontLeg", s * 0.98, 0.3, -0.62, { 0.72, 0.56, 1.05 }, accent, plastic)
				sb("StatBackLeg", s * 1.28, 0.46, 0.58, { 1.1, 0.92, 1.35 }, accent, plastic)
			end
		end

		-- ── клумба-герб с флагом и щитом (справа от ворот) ──
		local lxF, lzF = 25, -71
		C_("BedCurb", lxF, 0.26, lzF, 7.2, 0.52, stoneC, cobbleM, { collide = true })
		C_("BedSoil", lxF, 0.46, lzF, 6.2, 0.2, soilC, plastic)
		for k = 1, 8 do
			local a = (k - 1) / 8 * math.pi * 2
			B_("Bloom", lxF + math.cos(a) * 2.35, 0.95, lzF + math.sin(a) * 2.35, 0.72, if k % 2 == 0 then accent else goldC, plastic, nil, { shadow = false })
			B_("Leaf", lxF + math.cos(a + 0.35) * 2.85, 0.7, lzF + math.sin(a + 0.35) * 2.85, 0.5, leafC, plastic, nil, { shadow = false })
		end
		C_("BannerPole", lxF, 3.2, lzF, 0.36, 5.6, woodDark, plastic, { collide = true })
		B_("BannerTop", lxF, 6.08, lzF, 0.62, goldC, metalM)
		P_("BannerShield", lxF, 5.2, lzF - 0.28, 1.5, 1.7, 0.22, accent, plastic, { rot = rz(45) })
		P_("BannerShieldCore", lxF, 5.2, lzF - 0.4, 0.9, 1.0, 0.16, goldC, plastic, { rot = rz(45) })
		P_("BannerFlag", lxF + 1.35, 4.9, lzF, 2.3, 1.5, 0.14, accent, plastic)
		P_("BannerFlagTrim", lxF + 1.35, 4.2, lzF, 2.3, 0.18, 0.16, whiteC, plastic)

		-- ── фонари у ворот ──
		for _, s in { -1, 1 } do
			C_("GateLanternPost", s * 13.6, 1.25, -67.0, 0.42, 2.5, stoneC, cobbleM, { collide = true })
			local globe = B_("GateLantern", s * 13.6, 2.95, -67.0, 0.82, accent, neonM, nil, { shadow = false })
			MapBuilder.tag(globe, "Pulse")
			globe:SetAttribute("PulseAmount", 0.12)
			globe:SetAttribute("PulsePhase", s * 0.9 + i * 0.4)
			P_("GateLanternCap", s * 13.6, 3.5, -67.0, 0.95, 0.16, 0.95, goldC, metalM)
		end

		-- ── вазоны с цветами вдоль забора (2 слева, 2 справа) ──
		for _, s in { -1, 1 } do
			for _, lx in { 40, 54 } do
				P_("PlanterBox", s * lx, 0.45, -66.6, 4.4, 0.9, 1.35, woodC, planksM, { collide = true })
				P_("PlanterRim", s * lx, 0.93, -66.6, 4.6, 0.14, 1.55, woodDark, planksM)
				for k = 1, 4 do
					local bx = s * lx - 1.5 + (k - 1) * 1.0
					local col = if k % 2 == 0 then accent elseif k == 1 then goldC else whiteC
					B_("PlanterBloom", bx, 1.32, -66.6 + (if k % 2 == 0 then 0.25 else -0.2), 0.56, col, plastic, nil, { shadow = false })
					B_("PlanterLeaf", bx + 0.28, 1.12, -66.6, 0.36, leafC2, plastic, nil, { shadow = false })
				end
			end
		end

		-- ── стриженые деревца-топиарии по краям забора ──
		for _, s in { -1, 1 } do
			local tx, tz = s * 61.2, -67.2
			C_("TopiaryTrunk", tx, 0.9, tz, 0.5, 1.8, woodDark, plastic, { collide = true })
			B_("TopiaryCrown", tx, 2.55, tz, 2.0, leafC, plastic)
			B_("TopiaryCrownTop", tx, 3.55, tz, 1.35, leafC2, plastic)
			for k = 1, 3 do
				local a = k * 2.1 + (if s > 0 then 0.7 else 0)
				B_("TopiaryBloom", tx + math.cos(a) * 0.8, 2.65 + 0.5 * math.sin(a * 2), tz + math.sin(a) * 0.8, 0.42, if k == 1 then accent else goldC, neonM, nil, { shadow = false })
			end
		end
	end

	-- ── 7.2 ЦЕНТРАЛЬНАЯ ПЛОЩАДЬ: партеры, гирлянды, обелиски ──
	local hub = folders.Hub
	local hubAccent = C("HubAccent")
	local hubDark = C("HubDark")
	local BLOOM_COLS = {
		Color3.fromHex("#FF6B6B"), Color3.fromHex("#FFA45C"), Color3.fromHex("#FFD93D"), Color3.fromHex("#4CC9F0"),
		Color3.fromHex("#C7A0FF"), Color3.fromHex("#FF8A3D"), Color3.fromHex("#FFB3D9"), Color3.fromHex("#6BD968"),
	}
	-- 8 партеров: 4 на осях (r = 74, за палатками) и 4 на диагоналях (r = 78, за фонарями)
	local PARTERRES = {}
	for k = 0, 3 do
		table.insert(PARTERRES, { angle = k * 90, r = 74 })
		table.insert(PARTERRES, { angle = 45 + k * 90, r = 78 })
	end
	for k, pt in ipairs(PARTERRES) do
		local a = math.rad(pt.angle)
		local cx, cz = math.cos(a) * pt.r, math.sin(a) * pt.r
		cyl({ pos = Vector3.new(cx, 1.05, cz), diameter = 11.4, height = 0.9, color = stoneC, material = cobbleM, name = "ParterreCurb", collide = true, shadow = true, parent = hub })
		cyl({ pos = Vector3.new(cx, 1.24, cz), diameter = 10.4, height = 0.2, color = hubDark, material = plastic, name = "ParterreInlay", parent = hub })
		cyl({ pos = Vector3.new(cx, 1.23, cz), diameter = 9.6, height = 0.3, color = soilC, material = plastic, name = "ParterreSoil", parent = hub })
		for j = 1, 8 do
			local ba = (j - 1) / 8 * math.pi * 2 + k * 0.39
			ball({ pos = Vector3.new(cx + math.cos(ba) * 3.35, 1.86, cz + math.sin(ba) * 3.35), diameter = 1.05, color = BLOOM_COLS[j], material = plastic, name = "ParterreBloom", shadow = true, parent = hub })
			ball({ pos = Vector3.new(cx + math.cos(ba + 0.3) * 2.35, 1.62, cz + math.sin(ba + 0.3) * 2.35), diameter = 0.72, color = if j % 2 == 0 then leafC else leafC2, material = plastic, name = "ParterreLeaf", parent = hub })
		end
		cyl({ pos = Vector3.new(cx, 1.72, cz), diameter = 1.7, height = 0.7, color = stoneC, material = cobbleM, name = "ParterreStand", parent = hub })
		local orb = ball({ pos = Vector3.new(cx, 2.8, cz), diameter = 1.5, color = hubAccent, material = neonM, name = "ParterreOrb", parent = hub })
		MapBuilder.tag(orb, "Pulse")
		orb:SetAttribute("PulseAmount", 0.12)
		orb:SetAttribute("PulsePhase", k * 0.9)
	end

	-- 4 гирлянды флажков между фонарями площади (r = 56, диагонали): цвета соседних баз
	local LAMP_R = H.LampRadius
	local GARLANDS = {
		{ a1 = 45, a2 = 135, c1 = Color3.fromHex("#A9B4C2"), c2 = Color3.fromHex("#FF8A3D") },   -- юг: Панда и Лисёнок
		{ a1 = 315, a2 = 45, c1 = Color3.fromHex("#FFD93D"), c2 = Color3.fromHex("#4CC9F0") },  -- восток: Попугай и Рыбка
		{ a1 = 225, a2 = 315, c1 = Color3.fromHex("#FF6B6B"), c2 = Color3.fromHex("#FFA45C") }, -- север: Котик и Собачка
		{ a1 = 135, a2 = 225, c1 = Color3.fromHex("#FFB3D9"), c2 = Color3.fromHex("#6BD968") }, -- запад: Кролик и Лягушка
	}
	local ROPE_Y = L.HubMosaicTop + 11.25
	local ROPE_SAG = 1.1
	local ROPE_C = Color3.fromHex("#2A2F3D")
	for _, g in ipairs(GARLANDS) do
		local a1, a2 = math.rad(g.a1), math.rad(g.a2)
		local p1 = Vector3.new(math.cos(a1) * LAMP_R, ROPE_Y, math.sin(a1) * LAMP_R)
		local p2 = Vector3.new(math.cos(a2) * LAMP_R, ROPE_Y, math.sin(a2) * LAMP_R)
		local mid = (p1 + p2) / 2 - Vector3.new(0, ROPE_SAG, 0)
		MapBuilder.beam(p1, mid, 0.16, 0.16, { color = ROPE_C, material = plastic, name = "GarlandRope", shadow = false, parent = hub })
		MapBuilder.beam(mid, p2, 0.16, 0.16, { color = ROPE_C, material = plastic, name = "GarlandRope", shadow = false, parent = hub })
		local dx, dz = p2.X - p1.X, p2.Z - p1.Z
		local yawF = math.atan2(-dz, dx)
		for k = 1, 12 do
			local t = (k - 0.5) / 12
			local x = p1.X + dx * t
			local z = p1.Z + dz * t
			local y = ROPE_Y - ROPE_SAG * 4 * t * (1 - t) - 0.78
			part({
				pos = CFrame.new(x, y, z) * CFrame.Angles(0, yawF, 0),
				size = Vector3.new(1.45, 1.35, 0.14),
				color = if k % 2 == 0 then g.c1 else g.c2, material = plastic,
				name = "GarlandFlag", shadow = false, parent = hub,
			})
		end
	end

	-- 4 обелиска-фонаря на осях у кольца хаба (r = 96): гранит, золото, неоновый шар
	for k = 0, 3 do
		local a = math.rad(k * 90)
		local ox, oz = math.cos(a) * 96, math.sin(a) * 96
		local oy = L.HubCobbleTop -- 0.76
		part({ pos = Vector3.new(ox, oy + 0.25, oz), size = Vector3.new(2.7, 0.5, 2.7), color = stoneC, material = cobbleM, name = "ObeliskBase", collide = true, shadow = true, parent = hub })
		part({ pos = Vector3.new(ox, oy + 0.65, oz), size = Vector3.new(2.0, 0.3, 2.0), color = hubDark, material = marbleM, name = "ObeliskPlinth", collide = true, shadow = true, parent = hub })
		cyl({ pos = Vector3.new(ox, oy + 2.35, oz), diameter = 1.1, height = 3.1, color = Color3.fromHex("#EDE3D0"), material = marbleM, name = "ObeliskColumn", collide = true, shadow = true, parent = hub })
		cyl({ pos = Vector3.new(ox, oy + 4.02, oz), diameter = 1.55, height = 0.24, color = goldC, material = metalM, name = "ObeliskCollar", parent = hub })
		local orb = ball({ pos = Vector3.new(ox, oy + 4.75, oz), diameter = 1.35, color = hubAccent, material = neonM, name = "ObeliskOrb", parent = hub })
		MapBuilder.tag(orb, "Pulse")
		orb:SetAttribute("PulseAmount", 0.14)
		orb:SetAttribute("PulsePhase", k * 1.2)
		ball({ pos = Vector3.new(ox, oy + 5.62, oz), diameter = 0.4, color = goldC, material = metalM, name = "ObeliskFinial", parent = hub })
	end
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
