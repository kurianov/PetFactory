--!nonstrict
--[[
	ServerMain v6.2 «pet entities» (на базе фабрик Igra)
	Путь: ServerScriptService/ServerMain (Script)

	Сборка: свет → спокойная земля и лесной горизонт → кольцевая без нахлёстов
	→ авеню → мозаичный хаб и фонтан → крытые общественные здания → участки.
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
for _, name in { "Ground", "Roads", "Hub", "Public", "Plots", "Decor", "Collision" } do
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
--  3. ДАЛЬНИЙ ЛЕСНОЙ ПОЯС И ХОЛМИСТЫЙ ЗАДНИК
--  Декорации не коллизионные: это силуэтный горизонт, не новая стена для игрока.
-- ═══════════════════════════════════════════════════════════════
local function buildFir(position: Vector3, scale: number, parent: Instance, index: number)
	local tree = MapBuilder.model(string.format("HorizonFir_%03d", index), parent, Enum.ModelStreamingMode.Nonatomic)
	cyl({
		pos = position + Vector3.new(0, 3.2 * scale, 0), diameter = 1.25 * scale, height = 6.4 * scale,
		color = MapConfig.color("WoodDark"), material = Enum.Material.Wood,
		name = "Trunk", shadow = true, parent = tree,
	})
	for layer = 1, 3 do
		local crown = ball({
			pos = position + Vector3.new(0, (4.0 + layer * 3.0) * scale, 0),
			size = Vector3.new((9.5 - layer * 1.6) * scale, (8.5 - layer * 1.2) * scale, (9.5 - layer * 1.6) * scale),
			color = MapConfig.color(if layer % 2 == 0 then "FoliageAlt" else "Foliage"),
			material = Enum.Material.SmoothPlastic, name = "Crown", shadow = true, parent = tree,
		})
		crown.CanCollide = false
		crown.CanQuery = false
	end
	MapBuilder.tag(tree, "Decor")
	return tree
end

do
	local random = Random.new(MapConfig.Seed)
	local treeIndex = 0
	local rings = {
		{ radius = 456, count = 58, scaleMin = 1.05, scaleMax = 1.45, offset = 0.0 },
		{ radius = 474, count = 80, scaleMin = 1.20, scaleMax = 1.72, offset = 0.5 },
	}
	for ringIndex, ring in rings do
		for i = 0, ring.count - 1 do
			local angle = (i / ring.count) * math.pi * 2 + ring.offset * math.pi / ring.count
			local degrees = math.deg(angle) % 360
			-- Чистая просека перед хабом и кристальным гротом.
			local nearGrotto = math.abs(((degrees - 180 + 180) % 360) - 180) < 11
			if not nearGrotto then
				treeIndex += 1
				local radius = ring.radius + random:NextNumber(-2.2, 2.2)
				local position = Vector3.new(math.cos(angle) * radius, 0, math.sin(angle) * radius)
				local scale = random:NextNumber(ring.scaleMin, ring.scaleMax)
				buildFir(position, scale, folders.Decor, treeIndex)
			end
		end
	end

	-- Скруглённые холмы перекрывают пустой серо-синий край за лесом.
	-- Это гладкие Part-изображения, поэтому между холмами нет coplanar-плоскостей.
	local hillCount = 44
	for i = 0, hillCount - 1 do
		local angle = (i / hillCount) * math.pi * 2
		local radius = 514 + random:NextNumber(-1.0, 1.0)
		local position = Vector3.new(math.cos(angle) * radius, 14 + random:NextNumber(-2, 2), math.sin(angle) * radius)
		local hill = ball({
			pos = CFrame.new(position) * CFrame.Angles(0, angle, 0),
			size = Vector3.new(78, random:NextNumber(34, 42), 78),
			color = MapConfig.color(if i % 3 == 0 then "HillAlt" else "Hill"),
			material = Enum.Material.SmoothPlastic, name = "HorizonHill", shadow = true, parent = folders.Decor,
		})
		hill.CanCollide = false
		hill.CanQuery = false
	end
end

-- ═══════════════════════════════════════════════════════════════
--  4. КВАДРАТНАЯ КОЛЬЦЕВАЯ ДОРОГА + ДВОР (v8.4: базы 130×130 впритык,
--     без 4 центральных осевых дорожек)
--     Квадрат баз: полуширина BlockHalf 260, полотно 260…278 (ширина 18).
--     Двор 260×260 (CourtHalf 130) на каменном основании; участки стоят впритык
--     (Gap 0) — заборы соседних баз соприкасаются. 8 дорожек к воротам и 4 клумбы.
-- ═══════════════════════════════════════════════════════════════
do
	local road = MapConfig.RingRoad
	local levels = MapConfig.SurfaceLevels
	local P = MapConfig.Plots
	local H = MapConfig.Hub
	local inner, outer = road.InnerHalf, road.OuterHalf
	local width = road.Width
	local topY = levels.RingRoadTop
	local walkTop = levels.RingInteriorTop
	local roadC = MapConfig.color("Road")
	local lineC = MapConfig.color("RoadLine")
	local borderC = MapConfig.color("Border")
	local pathC = MapConfig.color("Path")
	local stoneC = MapConfig.color("Stone")
	local centerOff = (inner + outer) / 2
	local blockHalf = P.BlockHalf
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
	slab("SquareRoadNorth", 0, -centerOff, outer * 2, width, roadC, Enum.Material.Concrete, topY, true)
	slab("SquareRoadSouth", 0, centerOff, outer * 2, width, roadC, Enum.Material.Concrete, topY, true)
	slab("SquareRoadWest", -centerOff, 0, width, inner * 2, roadC, Enum.Material.Concrete, topY, true)
	slab("SquareRoadEast", centerOff, 0, width, inner * 2, roadC, Enum.Material.Concrete, topY, true)
	-- Разметка по центру полотна (тонкие светлые полосы, без коллизии).
	local ly = topY + 0.02
	local th = 0.04
	for _, szn in { -1, 1 } do
		part({ pos = Vector3.new(0, ly, szn * centerOff), size = Vector3.new(outer * 2 - 6, th, 0.30), color = lineC, material = Enum.Material.SmoothPlastic, name = "SquareRoadLine", shadow = false, parent = folders.Roads })
	end
	for _, sxn in { -1, 1 } do
		part({ pos = Vector3.new(sxn * centerOff, ly, 0), size = Vector3.new(0.30, th, inner * 2 - 6), color = lineC, material = Enum.Material.SmoothPlastic, name = "SquareRoadLine", shadow = false, parent = folders.Roads })
	end
	-- Двор: каменное основание 2×CourtHalf (260×260) на уровне дороги.
	slab("CourtBase", 0, 0, court * 2, court * 2, borderC, Enum.Material.Cobblestone, topY, true)

	-- Дорожки двора: ширина WalkWidth 12, верх RingInteriorTop (0.08 над двором и дорогой).
	-- Только 8 дорожек к воротам — от хаба к центру входа каждого из 8 участков.
	-- 4 центральные (осевые) дорожки убраны в v8.3; просветы между парными базами — газон.
	local walkW = P.WalkWidth
	local function walkStrip(name: string, dx: number, dz: number, fromR: number, toR: number)
		local len = toR - fromR
		local mid = (fromR + toR) / 2
		return part({
			pos = CFrame.new(dx * mid, walkTop / 2, dz * mid) * CFrame.Angles(0, math.atan2(dx, dz), 0),
			size = Vector3.new(walkW, walkTop, len),
			color = pathC, material = Enum.Material.Concrete,
			name = name, collide = true, shadow = false, parent = folders.Roads,
		})
	end
	local hubR = H.Radius
	-- Дорожки к воротам: конец подрезается так, чтобы торец не выходил за кромку двора.
	local lim = court - 0.5
	local hw = walkW / 2
	for i = 1, P.Count do
		local gate = MapConfig.Plots.localToWorld(i, 0, -half)
		local dist = math.sqrt(gate.X * gate.X + gate.Z * gate.Z)
		local dx, dz = gate.X / dist, gate.Z / dist
		local px, pz = -dz, dx
		local maxD = math.huge
		for _, sgn in { -1, 1 } do
			if math.abs(dx) > 1e-4 then maxD = math.min(maxD, (lim - math.abs(px * hw * sgn)) / math.abs(dx)) end
			if math.abs(dz) > 1e-4 then maxD = math.min(maxD, (lim - math.abs(pz * hw * sgn)) / math.abs(dz)) end
		end
		walkStrip("GateWalk", dx, dz, hubR - 3, math.min(dist, maxD))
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
	-- Четыре угловых сквера внутри кольцевой (пустые углы квадрата 644×644):
	-- круглая клумба-газон с деревом и цветами, симметрично по 4 углам.
	local pocket = (court + blockHalf) / 2   -- 243: центр углового сквера
	local lawnC = MapConfig.color("GroundLight")
	local gardenIndex = 0
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			gardenIndex += 1
			local gx, gz = sx * pocket, sz * pocket
			local garden = MapBuilder.model(string.format("RingGarden_%02d", gardenIndex), folders.Decor)
			cyl({ pos = Vector3.new(gx, 0.16, gz), diameter = 54, height = 0.32, color = stoneC, material = Enum.Material.Cobblestone, name = "GardenCurb", collide = false, shadow = true, parent = garden })
			cyl({ pos = Vector3.new(gx, 0.34, gz), diameter = 49, height = 0.16, color = lawnC, material = Enum.Material.SmoothPlastic, name = "GardenLawn", collide = false, shadow = false, parent = garden })
			cyl({ pos = Vector3.new(gx, 0.5, gz), diameter = 22, height = 0.3, color = soilC, material = Enum.Material.SmoothPlastic, name = "GardenBed", collide = false, shadow = false, parent = garden })
			local gTrunkY = 0.65
			cyl({ pos = Vector3.new(gx, gTrunkY + 2.6, gz), diameter = 1.7, height = 5.2, color = trunkC, material = Enum.Material.Wood, name = "GardenTrunk", collide = false, shadow = true, parent = garden })
			local gCrownY = gTrunkY + 5.2
			ball({ pos = Vector3.new(gx, gCrownY + 2.4, gz), size = Vector3.new(10.4, 7.8, 10.4), color = bedCrown[1], material = Enum.Material.SmoothPlastic, name = "GardenCrown", shadow = true, parent = garden })
			ball({ pos = Vector3.new(gx - 3.0, gCrownY + 1.3, gz + 1.8), size = Vector3.new(6.4, 5.2, 6.4), color = bedCrown[2], material = Enum.Material.SmoothPlastic, name = "GardenCrownSide", shadow = true, parent = garden })
			ball({ pos = Vector3.new(gx + 3.2, gCrownY + 1.1, gz - 1.9), size = Vector3.new(6.0, 4.8, 6.0), color = bedCrown[2], material = Enum.Material.SmoothPlastic, name = "GardenCrownSide", shadow = true, parent = garden })
			for f = 1, 6 do
				local fa = math.rad(f * 60 + 30)
				ball({ pos = Vector3.new(gx + math.cos(fa) * 8.2, 0.86, gz + math.sin(fa) * 8.2), diameter = 1.3, color = bloomCols[f % #bloomCols + 1], material = Enum.Material.Neon, name = "GardenBloom", shadow = false, parent = garden })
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
		for i, px in { -7.35, -2.45, 2.45, 7.35 } do
			k.box(px, 1.22, 2.52, 3.9, 1.1, 0.08, if i % 2 == 1 then accent else soft, planks, "EggRiserPanel")
		end
		k.box(0, FY + 0.14, 2.53, 20.7, 0.2, 0.1, accent, plastic, "EggRiserKick")

		-- 4 яйца-витрины: цвета, названия и цены — из MapConfig.Thresholds.Eggs
		local Eggs = MapConfig.Thresholds.Eggs
		for i, egg in Eggs do
			local xp = -7.35 + (i - 1) * 4.9
			k.cyl(xp, 2.47, 3.5, 2.6, 0.4, deep, plastic, "EggPedestalBase", { shadow = true })
			k.cyl(xp, 2.895, 3.5, 2.2, 0.45, lighten(egg.color, 0.05), plastic, "EggPedestalCup", { shadow = true })
			k.ball(xp, 4.27, 3.5, Vector3.new(2.05, 2.7, 2.05), egg.color, plastic, "TentEgg", { shadow = true })
			local labelPart = k.box(xp, 4.75, 3.5, 0.4, 0.4, 0.4, eggCream, plastic, "EggLabel", { transparency = 1 })
			MapBuilder.billboard(labelPart, string.format("%s\n%s $", string.upper(egg.name), fmtPrice(egg.price)), egg.color, 70)
		end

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
		local R = MapConfig.Pets.Rarities
		local flagCols = {
			R.Common.color, R.Uncommon.color, R.Rare.color, R.Epic.color, R.Legendary.color,
			R.Epic.color, R.Rare.color, R.Uncommon.color, R.Common.color,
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
--  7. ОБЩЕСТВЕННЫЕ ЗДАНИЯ: крыши видны сверху, у каждого свой силуэт
-- ═══════════════════════════════════════════════════════════════
local function signPanel(parent: Instance, cf: CFrame, width: number, text: string, color: Color3, y: number, depth: number)
	local sign = part({
		pos = cf * CFrame.new(0, y, -(depth / 2 + 0.42)), size = Vector3.new(width, 3.6, 0.52),
		color = Color3.fromHex("#141826"), material = Enum.Material.SmoothPlastic,
		name = "PublicSign", shadow = true, parent = parent,
	})
	makeDoubleSign(sign, text, color, "PublicSignText")
	return sign
end

local function buildPublic(building)
	local root = MapBuilder.model(building.name, folders.Public, Enum.ModelStreamingMode.Atomic)
	local angle = math.rad(building.angle)
	local position = Vector3.new(math.cos(angle) * building.radius, 0, math.sin(angle) * building.radius)
	local cf = CFrame.lookAt(position, Vector3.new(0, 0, 0))
	local color = MapConfig.color(building.colorKey)
	local stone = MapConfig.color("Stone")
	local width, depth, height = building.size.X, building.size.Y, building.height

	part({
		pos = cf * CFrame.new(0, 0.55, 0), size = Vector3.new(width, 1.1, depth),
		color = darken(color, 0.48), material = Enum.Material.Cobblestone,
		name = "Platform", collide = true, shadow = true, parent = root,
	})

	if building.style == "colonnade" then
		part({ pos = cf * CFrame.new(0, 1.25, 0), size = Vector3.new(width - 2, 0.3, depth - 2), color = stone, material = Enum.Material.Cobblestone, name = "MuseumFloor", collide = true, parent = root })
		for i = 0, 3 do
			part({ pos = cf * CFrame.new(0, 1.48 - i * 0.12, -depth / 2 - 1.2 - i * 1.3), size = Vector3.new(width * 0.68, 0.32, 1.3), color = stone, material = Enum.Material.Cobblestone, name = "MuseumStep", collide = true, parent = root })
		end
		for i = 0, 5 do
			local x = (i - 2.5) * ((width - 12) / 5)
			cyl({
				pos = cf * CFrame.new(x, 1.40 + (height - 2) / 2, -depth / 2 + 4), diameter = 3.0, height = height - 2,
				color = stone, material = Enum.Material.Cobblestone, name = "MuseumColumn", collide = true, shadow = true, parent = root,
			})
			local columnTop = 1.40 + (height - 2)
			part({ pos = cf * CFrame.new(x, columnTop + 0.4, -depth / 2 + 4), size = Vector3.new(4, 0.8, 4), color = color, material = Enum.Material.SmoothPlastic, name = "MuseumCapital", shadow = true, parent = root })
		end
		part({ pos = cf * CFrame.new(0, height + 1.0, -depth / 2 + 4), size = Vector3.new(width - 6, 1.6, 8), color = color, material = Enum.Material.SmoothPlastic, name = "MuseumEntablature", shadow = true, parent = root })
		-- Полная крыша закрывает колоннаду; фронтон остаётся заметным выше неё.
		part({ pos = cf * CFrame.new(0, height + 2.25, 0), size = Vector3.new(width + 2, 0.9, depth + 4), color = darken(color, 0.28), material = Enum.Material.Metal, name = "MuseumRoofDeck", shadow = true, parent = root })
		for _, sx in { -1, 1 } do
			slope({
				pos = cf * CFrame.new(sx * (width / 6 + 1), height + 4.1, -depth / 2 + 4),
				size = Vector3.new(width / 2 + 3, 0.7, 8), tilt = -26 * sx, tiltAxis = "Z",
				color = darken(color, 0.22), material = Enum.Material.Metal,
				name = "MuseumPediment", shadow = true, parent = root,
			})
		end
		part({ pos = cf * CFrame.new(0, height + 5.7, 0), size = Vector3.new(2.0, 0.75, depth + 4), color = lighten(color, 0.15), material = Enum.Material.Metal, name = "MuseumRidge", shadow = true, parent = root })
		part({ pos = cf * CFrame.new(0, 1.40 + (height - 2) / 2, depth / 2 - 1.8), size = Vector3.new(width - 6, height - 2, 1.5), color = darken(color, 0.16), material = Enum.Material.SmoothPlastic, name = "MuseumBackWall", collide = true, shadow = true, parent = root })
		for _, sx in { -1, 1 } do
			part({ pos = cf * CFrame.new(sx * (width / 2 - 3), 1.40 + (height - 2) / 2, 0), size = Vector3.new(1.5, height - 2, depth - 6), color = darken(color, 0.16), material = Enum.Material.SmoothPlastic, name = "MuseumSideWall", collide = true, shadow = true, parent = root })
		end
		signPanel(root, cf, width - 20, building.name, color, height + 1.0, depth)

	elseif building.style == "stall" then
		for _, sx in { -1, 1 } do
			for _, sz in { -1, 1 } do
				cyl({ pos = cf * CFrame.new(sx * (width / 2 - 2), height / 2 + 1.1, sz * (depth / 2 - 2)), diameter = 1.2, height = height, color = MapConfig.color("WoodDark"), material = Enum.Material.WoodPlanks, name = "MarketPost", collide = true, shadow = true, parent = root })
			end
		end
		part({ pos = cf * CFrame.new(0, 2.9, depth / 2 - 3), size = Vector3.new(width - 4, 3.6, 3), color = MapConfig.color("Wood"), material = Enum.Material.WoodPlanks, name = "MarketCounter", collide = true, shadow = true, parent = root })
		part({ pos = cf * CFrame.new(0, height + 1.28, 0), size = Vector3.new(width + 2, 0.36, depth + 2), color = darken(color, 0.24), material = Enum.Material.WoodPlanks, name = "MarketRoofDeck", shadow = true, parent = root })
		for _, sign in { -1, 1 } do
			slope({
				pos = cf * CFrame.new(0, height + 2.6, sign * (depth / 4)),
				size = Vector3.new(width + 2, 0.5, depth / 2 + 2), tilt = 16 * sign, tiltAxis = "X",
				color = if sign < 0 then color else lighten(color, 0.3),
				material = Enum.Material.SmoothPlastic, name = "MarketAwning", shadow = true, parent = root,
			})
		end
		part({ pos = cf * CFrame.new(0, height + 3.75, 0), size = Vector3.new(1.2, 0.55, depth + 2), color = color, material = Enum.Material.SmoothPlastic, name = "MarketRidge", shadow = true, parent = root })
		for i = 0, 3 do
			part({ pos = cf * CFrame.new((i - 1.5) * (width / 4), height + 4.5, -depth / 2 + 4), size = Vector3.new(1.5, 1.2, 0.18), color = if i % 2 == 0 then color else MapConfig.color("HubAccent"), material = Enum.Material.SmoothPlastic, name = "MarketFlag", parent = root })
		end
		signPanel(root, cf, width - 14, building.name, color, height + 6.1, depth)

	elseif building.style == "pergola" then
		discTop(position, width - 6, 0.16, 1.18, MapConfig.color("GroundLight"), Enum.Material.SmoothPlastic, "ParkFloor", root)
		for _, sx in { -1, 1 } do
			for _, sz in { -1, 1 } do
				cyl({ pos = cf * CFrame.new(sx * (width / 2 - 4), height / 2 + 1.1, sz * (depth / 2 - 4)), diameter = 1.6, height = height, color = MapConfig.color("Wood"), material = Enum.Material.WoodPlanks, name = "PergolaPost", collide = true, shadow = true, parent = root })
			end
		end
		for i = 0, 3 do
			part({ pos = cf * CFrame.new((i - 1.5) * (width / 5), height + 1.2, 0), size = Vector3.new(1.2, 0.7, depth - 6), color = MapConfig.color("WoodDark"), material = Enum.Material.WoodPlanks, name = "PergolaBeam", shadow = true, parent = root })
		end
		-- Сверху читается решётчатая крыша, но тень и воздух остаются перголой.
		for i = 0, 6 do
			part({ pos = cf * CFrame.new(0, height + 1.64, (i - 3) * ((depth - 10) / 6)), size = Vector3.new(width - 10, 0.18, 2.2), color = if i % 2 == 0 then MapConfig.color("Wood") else MapConfig.color("WoodDark"), material = Enum.Material.WoodPlanks, name = "PergolaRoofSlat", shadow = true, parent = root })
		end
		for _, sx in { -1, 1 } do
			part({ pos = cf * CFrame.new(sx * (width / 2 - 5), height / 2 + 1.1, depth / 2 - 6), size = Vector3.new(1, height, 1), color = MapConfig.color("Metal"), material = Enum.Material.Metal, name = "SwingFrame", shadow = true, parent = root })
		end
		local swing = cf * CFrame.new(0, height / 2 + 1.1, depth / 2 - 6)
		MapBuilder.beam((swing * CFrame.new(-(width / 2 - 5), height / 2, 0)).Position, (swing * CFrame.new(width / 2 - 5, height / 2, 0)).Position, 0.8, 0.8, { color = MapConfig.color("Metal"), material = Enum.Material.Metal, name = "SwingBar", parent = root })
		part({ pos = swing * CFrame.new(0, 2, 0), size = Vector3.new(5, 0.6, 2), color = color, material = Enum.Material.WoodPlanks, name = "SwingSeat", shadow = true, parent = root })
		signPanel(root, cf, width - 20, building.name, color, height + 4.7, depth)

	elseif building.style == "stage" then
		part({ pos = cf * CFrame.new(0, 2, 0), size = Vector3.new(width - 4, 2, depth - 4), color = MapConfig.color("Wood"), material = Enum.Material.WoodPlanks, name = "StageDeck", collide = true, shadow = true, parent = root })
		part({ pos = cf * CFrame.new(0, height / 2 + 2, depth / 2 - 2), size = Vector3.new(width - 4, height, 1.5), color = darken(color, 0.48), material = Enum.Material.SmoothPlastic, name = "StageBackWall", collide = true, shadow = true, parent = root })
		for _, sx in { -1, 1 } do
			slope({ pos = cf * CFrame.new(sx * (width / 5), height - 2, depth / 2 - 4), size = Vector3.new(width / 2.4, 0.5, 3), tilt = 0, tiltAxis = "X", color = darken(color, 0.22), material = Enum.Material.SmoothPlastic, name = "StageCurtain", shadow = true, parent = root })
			part({ pos = cf * CFrame.new(sx * (width / 2 - 3), height / 2 + 2, -depth / 2 + 3), size = Vector3.new(1.4, height + 2, 1.4), color = MapConfig.color("MetalDark"), material = Enum.Material.Metal, name = "StageLightPost", shadow = true, parent = root })
			ball({ pos = cf * CFrame.new(sx * (width / 2 - 3), height + 3.4, -depth / 2 + 3), diameter = 2.4, color = color, material = Enum.Material.Neon, name = "StageLight", parent = root })
		end
		for i = 0, 2 do
			part({ pos = cf * CFrame.new((i - 1) * (width / 3.4), 3.2, depth / 2 - 4), size = Vector3.new(3, 0.4, 3), color = color, material = Enum.Material.Neon, name = "StageNeon", parent = root })
		end
		-- Навес с верхним контуром — сцена имеет отдельный силуэт сверху.
		part({ pos = cf * CFrame.new(0, height + 2.65, 0), size = Vector3.new(width + 3, 0.72, depth + 3), color = darken(color, 0.26), material = Enum.Material.Metal, name = "StageRoof", shadow = true, parent = root })
		part({ pos = cf * CFrame.new(0, height + 3.22, -depth / 2 - 1.2), size = Vector3.new(width + 2, 0.16, 0.24), color = color, material = Enum.Material.Neon, name = "StageRoofNeon", parent = root })
		part({ pos = cf * CFrame.new(0, height + 3.6, 0), size = Vector3.new(width + 5, 0.8, 1.0), color = MapConfig.color("MetalDark"), material = Enum.Material.Metal, name = "StageTruss", shadow = true, parent = root })
		signPanel(root, cf, width - 18, building.name, color, height + 5.3, depth)
	end

	return root
end

for _, building in MapConfig.PublicBuildings do
	if building.style ~= "crystal" then
		buildPublic(building)
	end
end

-- Кристальный грот: отдельные кристаллы стоят на скальном основании.
do
	local grotto = MapConfig.PublicBuildings[5]
	local a = math.rad(grotto.angle)
	local position = Vector3.new(math.cos(a) * grotto.radius, 0, math.sin(a) * grotto.radius)
	local model = MapBuilder.model("CrystalGrotto", folders.Public, Enum.ModelStreamingMode.Atomic)
	discTop(position, grotto.size.X, 1.0, 1.0, Color3.fromHex("#0E2C38"), Enum.Material.Slate, "GrottoFloor", model)
	for i, diameter in { 22, 16, 10 } do
		cyl({
			pos = position + Vector3.new(0, 3.25 + (i - 1) * 2.1, 0), diameter = diameter, height = 4.5,
			color = Color3.fromHex("#123A4A"), material = Enum.Material.Slate,
			name = "RockRing", collide = i == 1, shadow = true, parent = model,
		})
	end
	for i = 0, 4 do
		local angle = math.rad(i * 72 + 18)
		local crystalPosition = position + Vector3.new(math.cos(angle) * 6, 7, math.sin(angle) * 6)
		local crystal = part({
			pos = CFrame.new(crystalPosition) * CFrame.Angles(math.rad(12), angle, 0),
			size = Vector3.new(1.6, 9 + (i % 3) * 2, 1.6),
			color = MapConfig.color("Grotto"), material = Enum.Material.Neon,
			name = "Crystal", shadow = true, parent = model,
		})
		MapBuilder.tag(crystal, "Pulse")
		crystal:SetAttribute("PulseAmount", 0.12)
	end
	local label = part({ pos = position + Vector3.new(0, 16, 0), size = Vector3.new(4, 0.5, 4), transparency = 1, name = "GrottoLabel", parent = model })
	MapBuilder.billboard(label, "КРИСТАЛЬНЫЙ ГРОТ\n(нужен Mythical)", MapConfig.color("Grotto"), 150)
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
