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
		{ radius = 448, count = 58, scaleMin = 1.05, scaleMax = 1.45, offset = 0.0 },
		{ radius = 466, count = 82, scaleMin = 1.20, scaleMax = 1.72, offset = 0.5 },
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
	local hillCount = 42
	for i = 0, hillCount - 1 do
		local angle = (i / hillCount) * math.pi * 2
		local radius = 496 + random:NextNumber(-1.0, 1.0)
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
--  4. КОЛЬЦЕВАЯ ДОРОГА: единая annulus-иллюзия без перекрытия сегментов
--  Одна большая плита + поднятый внутренний газон образуют чистое кольцо;
--  центральные дashes разнесены по высоте и не лежат на coplanar-поверхности.
-- ═══════════════════════════════════════════════════════════════
do
	local road = MapConfig.RingRoad
	local levels = MapConfig.SurfaceLevels
	local radius, width, count = road.Radius, road.Width, road.Segments
	local outerRadius = radius + width / 2
	local innerRadius = radius - width / 2
	local center = Vector3.new(0, 0, 0)

	discTop(center, outerRadius * 2, levels.RingRoadTop, levels.RingRoadTop,
		MapConfig.color("Road"), Enum.Material.Concrete, "RingRoadAnnulus", folders.Roads)
	-- Верх внутреннего газона на 0.08 выше асфальта: видимое кольцо остаётся annulus,
	-- а верхние плоскости нигде не совпадают.
	discTop(center, innerRadius * 2, levels.RingInteriorTop, levels.RingInteriorTop,
		MapConfig.color("Ground"), Enum.Material.SmoothPlastic, "RingInteriorGround", folders.Ground)

	for i = 0, count - 1 do
		local a1 = math.rad(360 / count * i)
		local a2 = math.rad(360 / count * (i + 1))
		local p1 = Vector3.new(math.cos(a1) * radius, 0, math.sin(a1) * radius)
		local p2 = Vector3.new(math.cos(a2) * radius, 0, math.sin(a2) * radius)
		local mid = (p1 + p2) / 2
		local cf = CFrame.lookAt(mid, p2)
		local stripeThickness = 0.10
		local stripe = part({
			pos = cf * CFrame.new(0, levels.RingStripeTop - stripeThickness / 2, 0),
			size = Vector3.new(0.34, stripeThickness, 7.0),
			color = MapConfig.color("RoadLine"), material = Enum.Material.SmoothPlastic,
			name = "RingLaneDash", shadow = false, parent = folders.Roads,
		})
		stripe.CanCollide = false

		-- Внешний бордюр стоит сбоку полотна, на уровне земли, не поверх дороги.
		local midAngle = (a1 + a2) / 2
		local curbWidth = 0.50
		local curbRadius = outerRadius + curbWidth / 2 + road.SegmentGap / 2
		local curbChord = 2 * curbRadius * math.sin(math.pi / count) - road.SegmentGap
		local curbCenter = Vector3.new(math.cos(midAngle) * curbRadius, 0.30, math.sin(midAngle) * curbRadius)
		local tangent = Vector3.new(-math.sin(midAngle), 0, math.cos(midAngle))
		part({
			pos = CFrame.lookAt(curbCenter, curbCenter + tangent),
			size = Vector3.new(curbWidth, 0.60, curbChord),
			color = MapConfig.color("Border"), material = Enum.Material.SmoothPlastic,
			name = "RingOuterCurb", shadow = false, parent = folders.Roads,
		})
	end
end

-- ═══════════════════════════════════════════════════════════════
--  5. АВЕНЮ: линия на полотне вынесена по высоте, торцы не заходят внутрь хаба
-- ═══════════════════════════════════════════════════════════════
for _, degrees in MapConfig.Avenues.angles do
	local angle = math.rad(degrees)
	local from = Vector3.new(math.cos(angle) * MapConfig.Avenues.innerRadius, 0, math.sin(angle) * MapConfig.Avenues.innerRadius)
	local to = Vector3.new(math.cos(angle) * MapConfig.Avenues.outerRadius, 0, math.sin(angle) * MapConfig.Avenues.outerRadius)
	MapBuilder.avenue({ from = from, to = to, width = MapConfig.Avenues.width, colorKey = "Road" }, MapConfig, folders.Roads)
end

-- ═══════════════════════════════════════════════════════════════
--  6. ХАБ: спокойная мозаика, многоярусный фонтан и читаемая арка
-- ═══════════════════════════════════════════════════════════════
do
	local H = MapConfig.Hub
	local L = MapConfig.SurfaceLevels
	local center = Vector3.new(0, 0, 0)
	local stone = MapConfig.color("Stone")
	local hub = MapConfig.color("Hub")
	local accent = MapConfig.color("HubAccent")

	-- Четыре основания: нижний каменный круг касается земли; верхние пояса имеют отдельные отметки.
	discTop(center, H.Radius * 2, L.HubCobbleTop, L.HubCobbleTop, MapConfig.color("HubDark"), Enum.Material.Cobblestone, "HubCobble", folders.Hub)
	discTop(center, H.PavedRadius * 2, 0.32, L.HubFloorTop, hub, Enum.Material.SmoothPlastic, "HubFloor", folders.Hub)
	discTop(center, H.InlayRadius * 2, 0.16, L.HubInlayTop, MapConfig.color("HubMosaic"), Enum.Material.SmoothPlastic, "HubInlay", folders.Hub)
	discTop(center, 66, 0.12, L.HubMosaicTop, MapConfig.color("HubMosaicAlt"), Enum.Material.SmoothPlastic, "HubMosaicCenter", folders.Hub)
	for i = 0, 7 do
		local a = math.rad(i * 45 + 22.5)
		local x, z = math.cos(a) * 40, math.sin(a) * 40
		local ray = part({
			pos = CFrame.new(x, L.HubMosaicAccentTop - 0.05, z) * CFrame.Angles(0, -a, 0),
			size = Vector3.new(24, 0.10, 2.6),
			color = if i % 2 == 0 then MapConfig.color("HubAccent") else MapConfig.color("HubMosaicAlt"),
			material = Enum.Material.SmoothPlastic, name = "HubMosaicRay", shadow = false, parent = folders.Hub,
		})
		ray.CanCollide = false
	end

	-- Фонтан: нижняя чаша, вода, 4 уступа, центральная струя и статуя питомца.
	cyl({
		pos = Vector3.new(0, 1.60, 0), diameter = H.FountainBase * 2, height = 1.20,
		color = stone, material = Enum.Material.Cobblestone,
		name = "FountainBase", collide = true, shadow = true, parent = folders.Hub,
	})
	discTop(center, 30, 0.16, 2.34, lighten(stone, 0.08), Enum.Material.Cobblestone, "FountainBowl", folders.Hub)
	discTop(center, 25, 0.08, 2.42, Color3.fromHex("#89C8D4"), Enum.Material.Glass, "FountainWater", folders.Hub)
	cyl({
		pos = Vector3.new(0, 5.22, 0), diameter = 2.0, height = 5.6,
		color = lighten(stone, 0.05), material = Enum.Material.Cobblestone,
		name = "FountainStem", collide = true, shadow = true, parent = folders.Hub,
	})
	for i, radius in { 14, 10, 6, 3 } do
		local y = 3.05 + (i - 1) * 1.45
		cyl({
			pos = Vector3.new(0, y, 0), diameter = radius * 2, height = 0.48,
			color = if i % 2 == 0 then MapConfig.color("Stone") else lighten(stone, 0.10),
			material = Enum.Material.Cobblestone, name = "FountainTier", collide = true, shadow = true, parent = folders.Hub,
		})
	end
	cyl({
		pos = Vector3.new(0, 9.0, 0), diameter = 0.72, height = 3.4,
		color = Color3.fromHex("#B9EDF2"), material = Enum.Material.Neon,
		name = "FountainJet", parent = folders.Hub,
	})
	for i = 0, 5 do
		local a = math.rad(i * 60)
		local stream = cyl({
			pos = CFrame.new(math.cos(a) * 6.0, 5.0, math.sin(a) * 6.0) * CFrame.Angles(0, 0, math.rad(12)),
			diameter = 0.32, height = 2.8, axis = Vector3.new(math.cos(a) * 0.22, 1, math.sin(a) * 0.22),
			color = Color3.fromHex("#C5EEF2"), material = Enum.Material.Glass, transparency = 0.28,
			name = "FountainSpill", parent = folders.Hub,
		})
		stream.CanCollide = false
	end
	ball({ pos = Vector3.new(0, 11.8, 0), diameter = 4.0, color = accent, material = Enum.Material.SmoothPlastic, name = "PetStatueBody", shadow = true, parent = folders.Hub })
	ball({ pos = Vector3.new(0, 14.1, 0), diameter = 3.0, color = accent, material = Enum.Material.SmoothPlastic, name = "PetStatueHead", shadow = true, parent = folders.Hub })
	for _, sx in { -1, 1 } do
		part({ pos = Vector3.new(sx * 0.95, 15.45, 0), size = Vector3.new(0.9, 1.55, 0.65), color = MapConfig.color("HubDark"), material = Enum.Material.SmoothPlastic, name = "PetStatueEar", shadow = true, parent = folders.Hub })
		ball({ pos = Vector3.new(sx * 0.72, 14.25, -1.18), size = Vector3.new(0.48, 0.48, 0.22), color = Color3.fromHex("#202431"), material = Enum.Material.SmoothPlastic, name = "PetStatueEye", parent = folders.Hub })
	end
	ball({ pos = Vector3.new(0, 13.72, -1.38), size = Vector3.new(0.72, 0.40, 0.24), color = Color3.fromHex("#FFF2D8"), material = Enum.Material.SmoothPlastic, name = "PetStatueMuzzle", parent = folders.Hub })

	-- Яйца и подиумы.
	for i, degrees in H.EggPodiumAngles do
		local a = math.rad(degrees)
		local pos = Vector3.new(math.cos(a) * H.EggPodiumRadius, 0, math.sin(a) * H.EggPodiumRadius)
		local egg = MapConfig.Thresholds.Eggs[i]
		discTop(pos, H.EggPodiumDiameter, 0.24, 1.16, egg.color, Enum.Material.SmoothPlastic, "EggPodium", folders.Hub)
		discTop(pos, H.EggPodiumDiameter - 3, 0.24, 1.40, stone, Enum.Material.Cobblestone, "EggStand", folders.Hub)
		ball({
			pos = pos + Vector3.new(0, 4.15, 0), size = Vector3.new(4.2, 5.5, 4.2),
			color = egg.color, material = Enum.Material.SmoothPlastic,
			name = "Egg", collide = true, shadow = true, parent = folders.Hub,
		})
		local labelPart = part({
			pos = pos + Vector3.new(0, 8.2, 0), size = Vector3.new(4, 0.4, 4),
			transparency = 1, name = "EggLabel", parent = folders.Hub,
		})
		MapBuilder.billboard(labelPart, string.format("%s\n$%d", egg.name, egg.price), egg.color, 80)
	end

	-- 10 телепорт-падов: основание и верхняя плитка разнесены по Y.
	for i = 1, MapConfig.Plots.Count do
		local accentPlot = MapConfig.Plots.accent(i)
		local pos = MapConfig.Plots.padPosition(i)
		discTop(pos, H.TeleportDiameter + 2, 0.24, 1.08, MapConfig.color("HubDark"), Enum.Material.Cobblestone, "PadBase", folders.Hub)
		local pad = discTop(pos, H.TeleportDiameter, 0.12, 1.20, accentPlot.color, Enum.Material.SmoothPlastic, string.format("TeleportPad_%02d", i), folders.Hub)
		pad:SetAttribute("PlotIndex", i)
		MapBuilder.prompt(pad, "Телепорт", string.format("%s · №%02d", accentPlot.name, i), Enum.KeyCode.E, 0.1)
		MapBuilder.tag(pad, "TeleportPad")
	end

	-- Ежедневная награда.
	local shrineAngle = math.rad(H.DailyShrineAngle)
	local shrinePos = Vector3.new(math.cos(shrineAngle) * H.DailyShrineRadius, 0, math.sin(shrineAngle) * H.DailyShrineRadius)
	discTop(shrinePos, 15, 0.32, 1.16, accent, Enum.Material.SmoothPlastic, "ShrineRing", folders.Hub)
	part({ pos = shrinePos + Vector3.new(0, 2.66, 0), size = Vector3.new(5.0, 3.0, 4.0), color = MapConfig.color("Wood"), material = Enum.Material.WoodPlanks, name = "DailyChest", collide = true, shadow = true, parent = folders.Hub })
	part({ pos = shrinePos + Vector3.new(0, 4.51, 0), size = Vector3.new(5.4, 0.7, 4.4), color = MapConfig.color("WoodDark"), material = Enum.Material.WoodPlanks, name = "DailyChestLid", shadow = true, parent = folders.Hub })
	local dailyLabel = part({ pos = shrinePos + Vector3.new(0, 6.8, 0), size = Vector3.new(4, 0.5, 4), transparency = 1, name = "DailyLabel", parent = folders.Hub })
	MapBuilder.billboard(dailyLabel, "ЕЖЕДНЕВНАЯ\nНАГРАДА", accent, 90)

	-- Табло рейтинга, повернутое к хабу и читаемое с обеих сторон.
	local boardAngle = math.rad(H.BoardAngle)
	local boardPos = Vector3.new(math.cos(boardAngle) * H.BoardRadius, 0, math.sin(boardAngle) * H.BoardRadius)
	part({ pos = boardPos + Vector3.new(0, 5.9, 0), size = Vector3.new(H.ArchWidth - 8, 7.8, 0.8), color = Color3.fromHex("#1B2030"), material = Enum.Material.SmoothPlastic, name = "RatingBoard", collide = true, shadow = true, parent = folders.Hub })
	for _, dx in { -6, 6 } do
		part({ pos = boardPos + Vector3.new(dx, 3.74, 0.5), size = Vector3.new(1, 5.8, 1), color = MapConfig.color("MetalDark"), material = Enum.Material.Metal, name = "BoardLeg", shadow = true, parent = folders.Hub })
	end
	local boardLabel = part({ pos = boardPos + Vector3.new(0, 10.1, 0), size = Vector3.new(4, 0.5, 4), transparency = 1, name = "BoardLabel", parent = folders.Hub })
	MapBuilder.billboard(boardLabel, "РЕЙТИНГ", accent, 90)

	-- Фонари хаба: это Neon-модели без PointLight.
	for i = 0, H.LampCount - 1 do
		local a = math.rad(H.LampStartAngle + 360 / H.LampCount * i)
		MapBuilder.lamp(
			Vector3.new(math.cos(a) * H.LampRadius, L.HubFloorTop, math.sin(a) * H.LampRadius),
			accent, folders.Hub, 9.5
		)
	end

	-- Арка PET FACTORY на северном авеню: открытый проём не сужает дорогу.
	local archAngle = math.rad(H.ArchAngle)
	local direction = Vector3.new(math.cos(archAngle), 0, math.sin(archAngle))
	local side = Vector3.new(-direction.Z, 0, direction.X)
	local archCenter = direction * H.ArchRadius
	local pillarOffset = H.ArchWidth / 2 - 1.25
	for _, sign in { -1, 1 } do
		local pillarPos = archCenter + side * (sign * pillarOffset)
		part({
			pos = pillarPos + Vector3.new(0, H.ArchHeight / 2, 0), size = Vector3.new(2.5, H.ArchHeight, 2.5),
			color = MapConfig.color("Stone"), material = Enum.Material.Cobblestone,
			name = "ArchPillar", collide = true, shadow = true, parent = folders.Hub,
		})
		ball({ pos = pillarPos + Vector3.new(0, H.ArchHeight + 0.7, 0), diameter = 2.8, color = accent, material = Enum.Material.SmoothPlastic, name = "ArchCap", shadow = true, parent = folders.Hub })
	end
	MapBuilder.beam(
		archCenter + side * (-pillarOffset - 1.2) + Vector3.new(0, H.ArchHeight, 0),
		archCenter + side * (pillarOffset + 1.2) + Vector3.new(0, H.ArchHeight, 0),
		2.0, 2.0,
		{ color = MapConfig.color("Wood"), material = Enum.Material.WoodPlanks, name = "ArchBeam", shadow = true, parent = folders.Hub }
	)
	local signBoard = part({
		pos = archCenter + Vector3.new(0, H.ArchHeight + 3.15, 0),
		size = Vector3.new(H.ArchWidth - 7, 4.3, 0.62),
		color = Color3.fromHex("#141826"), material = Enum.Material.SmoothPlastic,
		name = "ArchSign", shadow = true, parent = folders.Hub,
	})
	makeDoubleSign(signBoard, "PET FACTORY", accent, "ArchTitle")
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
--  8. ДЕСЯТЬ УЧАСТКОВ И СИСТЕМА ВЛАДЕНИЯ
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
