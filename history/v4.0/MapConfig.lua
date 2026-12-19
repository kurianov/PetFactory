--!nonstrict
--[[
	═══════════════════════════════════════════════════════════════════════════
	MapConfig v4.0 «layered» — ЕДИНЫЙ ИСТОЧНИК ПРАВДЫ ПО ГЕОМЕТРИИ
	Путь: ReplicatedStorage/Shared/MapConfig  (ModuleScript)

	Что нового против v3.0:
	  • планировка компактнее v2.x: земля 1080 (было 1300), хаб r=96 (130),
	    кольцевая R=238 (268), участок 158×158 (220), RingRadius 326 (388);
	  • ЦЕХА НАСТОЯЩИЕ: 54×19×40 / 50×20×40 с крышей-скосом (деньги), куполом (наука)
	    и колбой-башней (апгрейд) — геометрия задаётся полем `silhouette`;
	  • ИСПРАВЛЕНА ФОРМУЛА КОЛЬЦА. Раньше требовали 2·R·sin(π/N) ≥ Size+Gap — это
	    верно только для НЕповёрнутых квадратов. Участки повёрнуты друг к другу на 36°,
	    поэтому нужно: 2·R·sin(π/N) ≥ (Size/2)·(1 + cos θ + sin θ) + Gap.
	    Именно из-за старой формулы заборы соседей почти касались.
	  • validate() = полноценный SAT-тест коллизий (OBB против OBB + круги):
	    проверяет footprint-коллизии и зазоры поверхностей; warn только при нарушениях.

	Соглашение: Y=0 — земля, мир центрирован в (0,0,0), +Z — «юг».
	В локальных координатах участка −Z ВСЕГДА смотрит в центр карты (на ворота).
]]

local MapConfig = {}

MapConfig.Version = "4.0-layered"
MapConfig.Seed = 20261219

-- ═══════════════════════════════════════════════════════════════
--  МИР
-- ═══════════════════════════════════════════════════════════════
MapConfig.World = {
	Center      = Vector3.new(0, 0, 0),
	GroundSize  = 1080,   -- ровное спокойное поле + запас под дальний холмистый задник
	PlayRadius  = 476,    -- край декоративного лесного кольца
	FenceRadius = 512,    -- невидимые стены за задником
}

MapConfig.Server = {
	MaxPlayers     = 10,
	AllowVisitors  = true,
	SpawnAtOwnPlot = true,
}

-- ═══════════════════════════════════════════════════════════════
--  ПАЛИТРА (больше материалов и оттенков, чем в v2.x)
-- ═══════════════════════════════════════════════════════════════
MapConfig.Palette = {
	Ground      = Color3.fromHex("#789B67"),
	GroundLight = Color3.fromHex("#83A86F"),
	Foliage     = Color3.fromHex("#356C45"),
	FoliageAlt  = Color3.fromHex("#4D8651"),
	Hill        = Color3.fromHex("#547D5A"),
	HillAlt     = Color3.fromHex("#668D62"),
	Path        = Color3.fromHex("#C9B896"),
	Border      = Color3.fromHex("#A89474"),
	Road        = Color3.fromHex("#5A6070"),
	RoadLine    = Color3.fromHex("#F5F7FF"),

	Hub         = Color3.fromHex("#F6E7CC"),
	HubAccent   = Color3.fromHex("#D7A85F"),
	HubMosaic   = Color3.fromHex("#D8C5A4"),
	HubMosaicAlt= Color3.fromHex("#9CCBC2"),
	HubDark     = Color3.fromHex("#A98762"),

	WallMoney    = Color3.fromHex("#F0E2BE"),   -- тёплый песочный (монетный двор)
	WallResearch = Color3.fromHex("#DDE9F2"),   -- светлая сталь (лаборатория)
	WallUpgrade  = Color3.fromHex("#463A63"),   -- тёмный сланец (башня)
	Trim         = Color3.fromHex("#FFF6E6"),

	Metal       = Color3.fromHex("#9AA3B0"),
	MetalDark   = Color3.fromHex("#4C5361"),
	Wood        = Color3.fromHex("#B07D4F"),
	WoodDark    = Color3.fromHex("#7A5433"),
	Stone       = Color3.fromHex("#CFC6B4"),
	Glass       = Color3.fromHex("#DFF4FF"),

	Money       = Color3.fromHex("#FFC93C"),
	Research    = Color3.fromHex("#4CC9F0"),
	Upgrade     = Color3.fromHex("#B15CFF"),

	Museum      = Color3.fromHex("#8B7BFF"),
	Trading     = Color3.fromHex("#59D9A4"),
	Park        = Color3.fromHex("#7ED957"),
	Event       = Color3.fromHex("#FF7A9C"),
	Grotto      = Color3.fromHex("#57E0FF"),

	Rarity = {
		Common    = Color3.fromHex("#B9BEC7"),
		Rare      = Color3.fromHex("#3FA9F5"),
		Epic      = Color3.fromHex("#B15CFF"),
		Legendary = Color3.fromHex("#FFB000"),
		Mythical  = Color3.fromHex("#FF4FD8"),
	},
}

-- ═══════════════════════════════════════════════════════════════
--  ХАБ  (r = 96)
--  Всё, что стоит на земле, укладывается в концентрические пояса:
--  0–21 фонтан · 45–59 яйца · 60 табло/награда · 74.5–85.5 телепорты · 86.8–89.2 фонари
-- ═══════════════════════════════════════════════════════════════
MapConfig.Hub = {
	Radius            = 96,
	PavedRadius       = 90,     -- внутренний круг плитки, 90–96 — брусчатка
	InlayRadius       = 56,     -- мозаичное кольцо на полу

	FountainRadius    = 14,
	FountainBase      = 21,
	FountainTiers     = { 14, 10, 6, 3 },   -- радиусы ярусов-«торта»
	FountainHeight    = 17,

	EggPodiumRadius   = 52,
	EggPodiumAngles   = { 45, 135, 225, 315 },
	EggPodiumDiameter = 14,

	TeleportRadius    = 80,
	TeleportDiameter  = 11,

	DailyShrineRadius = 64,
	DailyShrineAngle  = 90,

	BoardRadius       = 60,
	BoardAngle        = 270,

	LampCount         = 6,
	LampRadius        = 88,
	LampStartAngle    = 30,

	ArchRadius        = 104,    -- арка «PET FACTORY» на северном авеню
	ArchAngle         = 270,
	ArchWidth         = 26,
	ArchHeight        = 19,
}

-- ═══════════════════════════════════════════════════════════════
--  КОЛЬЦЕВАЯ ДОРОГА  (R=238, ширина 18, 28 сегментов)
--  Внутренний край 229 = авеню касается кольца. Внешний 247 = ворота участков.
-- ═══════════════════════════════════════════════════════════════
MapConfig.RingRoad = {
	Radius   = 238,
	Width    = 18,
	Segments = 28,       -- сегменты стыкуются встык, без положительного нахлёста
	SegmentOverlap = 0,
	SegmentGap = 0.08, -- шаг визуальных стыков/разметки; само полотно в v4 — единая плита
}

-- ═══════════════════════════════════════════════════════════════
--  АВЕНЮ  (хаб → кольцевая, без наложений с обоих концов)
-- ═══════════════════════════════════════════════════════════════
MapConfig.Avenues = {
	angles      = { 0, 90, 180, 270 },
	innerRadius = 96,     -- = Hub.Radius (дорога начинается у края хаба)
	outerRadius = 229,    -- = RingRoad.Radius − Width/2 (внутренний край кольцевой)
	width       = 18,
}

-- ═══════════════════════════════════════════════════════════════
--  ОБЩЕСТВЕННЫЕ ЗДАНИЯ (пояс 96…229, диагонали)
--  Углы проверены: внутренний ≤ 118 (> 96), внешний ≤ 206 (< 229)
-- ═══════════════════════════════════════════════════════════════
MapConfig.PublicBuildings = {
	{ key = "Museum",  name = "МУЗЕЙ",    angle = 45,  radius = 160, size = Vector2.new(68, 48), colorKey = "Museum",  height = 22, style = "colonnade" },
	{ key = "Trading", name = "ОБМЕН",    angle = 135, radius = 160, size = Vector2.new(54, 54), colorKey = "Trading", height = 14, style = "stall" },
	{ key = "Park",    name = "PET PARK", angle = 225, radius = 160, size = Vector2.new(72, 56), colorKey = "Park",    height = 10, style = "pergola" },
	{ key = "Event",   name = "СЦЕНА",    angle = 315, radius = 160, size = Vector2.new(64, 48), colorKey = "Event",   height = 16, style = "stage" },
	{ key = "Grotto",  name = "КРИСТАЛЛ", angle = 180, radius = 415, size = Vector2.new(46, 46), colorKey = "Grotto",  height = 20, style = "crystal" },
}

-- ═══════════════════════════════════════════════════════════════
--  УЧАСТОК 158×158
--  Цеха: Money 54×19×40 @(−48, 6) rot −90 · Research 54×19×40 @(48, 6) rot +90
--         Upgrade 50×20×40 @(0, 48) rot 0
--  Зазоры: цех↔цех 3, цех↔забор 10.2, дорожки упираются в порог (касание, без нахлёста)
-- ═══════════════════════════════════════════════════════════════
MapConfig.Plots = {
	Count          = 10,
	StartAngle     = -90,
	Size           = Vector2.new(158, 158),
	Gap            = 12,      -- требуемый просвет между участками (по нормали к стороне)
	FenceHeight    = 3.4,
	FenceThickness = 0.8,
	GateWidth      = 20,
	PathWidth      = 10,
	PlazaRadius    = 16,
	PlazaTrim      = 20,      -- окаймление площади (дорожки заканчиваются на r=20)
	BorderWidth    = 3,       -- отмостка по периметру
	RingRadius     = nil,     -- считается ниже (= 326)

	Accents = {
		{ name = "Котик",    color = Color3.fromHex("#FF6B6B") },
		{ name = "Собачка",  color = Color3.fromHex("#FFA45C") },
		{ name = "Попугай",  color = Color3.fromHex("#FFD93D") },
		{ name = "Рыбка",    color = Color3.fromHex("#4CC9F0") },
		{ name = "Панда",    color = Color3.fromHex("#A9B4C2") },
		{ name = "Лисёнок",  color = Color3.fromHex("#FF8A3D") },
		{ name = "Кролик",   color = Color3.fromHex("#FFB3D9") },
		{ name = "Лягушка",  color = Color3.fromHex("#6BD968") },
		{ name = "Мишка",    color = Color3.fromHex("#B07D4F") },
		{ name = "Единорог", color = Color3.fromHex("#C77DFF") },
	},

	-- Цеха. offset = (X, Z); footprint после rotY ±90 меняет местами X и Z.
	Labs = {
		Money = {
			key = "Money", colorKey = "Money", wallKey = "WallMoney",
			offset = Vector3.new(-48, 0, 6),
			size   = Vector3.new(54, 19, 40),
			rotY   = -90,                 -- дверь на +X (к площади)
			label  = "МОНЕТНЫЙ ДВОР",
			silhouette = "stepped",       -- крыша-скос + труба + монета
			device = "safe",
		},
		Research = {
			key = "Research", colorKey = "Research", wallKey = "WallResearch",
			offset = Vector3.new(48, 0, 6),
			size   = Vector3.new(54, 19, 40),
			rotY   = 90,                  -- дверь на −X
			label  = "ЛАБОРАТОРИЯ",
			silhouette = "dome",          -- стеклянный купол + антенна + колбы
			device = "terminal",
		},
		Upgrade = {
			key = "Upgrade", colorKey = "Upgrade", wallKey = "WallUpgrade",
			offset = Vector3.new(0, 0, 48),
			size   = Vector3.new(50, 20, 40),
			rotY   = 0,                   -- дверь на −Z (к площади)
			label  = "БАШНЯ ДНК",
			silhouette = "tower",         -- колба-башня + воронка + пар
			device = "vat",
		},
	},

	-- Дорожки: прямоугольники в локальных координатах {x0, z0, x1, z1}
	-- конец дорожки = плоскость стены цеха (касание, не нахлёст)
	Paths = {
		{ name = "PathMain",  x0 = -5,  z0 = -79, x1 = 5,   z1 = -20 },
		{ name = "PathSideL", x0 = -28, z0 = -1,  x1 = -20, z1 = 13 },
		{ name = "PathSideR", x0 = 20,  z0 = -1,  x1 = 28,  z1 = 13 },
		{ name = "PathBack",  x0 = -5,  z0 = 20,  x1 = 5,   z1 = 28 },
	},

	Decor   = { Vector2.new(-68, -60), Vector2.new(68, -60), Vector2.new(-68, 56), Vector2.new(68, 56) },
	Lamps   = { Vector2.new(-18, -70), Vector2.new(18, -70) },
	SpawnPos = Vector3.new(0, 1.5, -66), -- нижняя грань ровно на PlotFloorTop
	TotemSize = Vector2.new(8, 8),

	-- слоты внутри цеха (2 ряда по 5)
	SlotLayout = { rows = 2, perRow = 5, origin = Vector3.new(-20, 0, -6), stepX = 10, stepZ = 12 },
}

-- ═══════════════════════════════════════════════════════════════
--  СЛОТЫ / ПОРОГИ / LOD / БЮДЖЕТЫ
-- ═══════════════════════════════════════════════════════════════
MapConfig.Slots = {
	Count = 10,
	PedestalSize = Vector3.new(5, 0.8, 5),
	RingRadius = 2.5,
	HoverHeight = 4,
	OpenPrice = { 0, 0, 0, 2500, 5000, 10000, 25000, 50000, 100000, 250000 },
	BillboardMaxDistance = 70,
}

MapConfig.Thresholds = {
	Trophies = {
		{ key = "BRONZE", amount = 1000,      color = Color3.fromHex("#CD7F32"), height = 1 },
		{ key = "SILVER", amount = 100000,    color = Color3.fromHex("#C8D0DA"), height = 2 },
		{ key = "GOLD",   amount = 10000000,  color = Color3.fromHex("#FFC93C"), height = 3 },
	},
	Eggs = {
		{ name = "Обычное", price = 100,     color = Color3.fromHex("#EDE7D9") },
		{ name = "Редкое",  price = 1000,    color = Color3.fromHex("#3FA9F5") },
		{ name = "Премиум", price = 10000,   color = Color3.fromHex("#B15CFF") },
		{ name = "VIP",     price = 200000,  color = Color3.fromHex("#FFC93C") },
	},
}

MapConfig.LOD = {
	PlotDetailedDistance = 120,
	PlotSummaryDistance  = 300,
	PetHideDistance      = 80,
	SlotLabelDistance    = 60,
	DecorCullDistance    = 200,
	UpdateInterval       = 0.2,
}

MapConfig.Budgets = {
	ServerParts      = 6450,   -- расчётная цель v4.0; жёсткий предел 6500
	HardLimit        = 6500,
	PerPlot          = 560,
	DecorPerPlotMax  = 6,
	MaxPointLights   = 6,
	MaxEmitters      = 8,
	MaxHighlights    = 2,
	YieldEveryNParts = 150,
	BuildSeconds     = 3,
}

MapConfig.Streaming = {
	TargetRadius = 380,
	MinRadius    = 96,
}

-- Все открытые горизонтальные поверхности карты задаются верхней отметкой.
-- Соседние уровни одной стопки разнесены минимум на 0.08 студов, а не
-- на 0.01–0.04, поэтому пластины не конкурируют за один depth-buffer plane.
MapConfig.SurfaceLevels = {
	MinGap = 0.08,
	GroundTop = 0.00,
	RingRoadTop = 0.60,
	RingInteriorTop = 0.68,
	RingStripeTop = 0.78,
	AvenueTop = 0.92,
	AvenueLineTop = 1.08,
	HubCobbleTop = 0.76,
	HubFloorTop = 0.84,
	HubInlayTop = 0.92,
	HubMosaicTop = 1.00,
	HubMosaicAccentTop = 1.08,
	PlotFloorTop = 1.00,
	PlotBorderTop = 1.08,
	PlotPathTop = 1.16,
	PlotPlazaTrimTop = 1.24,
	PlotPlazaTop = 1.32,
	PlotPlazaInlayTop = 1.40,
	LabFloorTop = 1.32,
	SlotPedestalBottom = 1.42,
	SlotPedestalTop = 2.22,
	SlotRingBottom = 2.30,
	SlotRingTop = 2.42,
	SlotPlateBottom = 2.50,
	SlotPlateTop = 2.62,
	Stacks = {
		{ name = "земля → хаб", levels = { "GroundTop", "HubCobbleTop", "HubFloorTop", "HubInlayTop", "HubMosaicTop", "HubMosaicAccentTop" } },
		{ name = "земля → участок", levels = { "GroundTop", "PlotFloorTop", "PlotBorderTop", "PlotPathTop", "PlotPlazaTrimTop", "PlotPlazaTop", "PlotPlazaInlayTop" } },
		{ name = "земля → кольцевая, внутренний грунт и разметка", levels = { "GroundTop", "RingRoadTop", "RingInteriorTop", "RingStripeTop" } },
		{ name = "земля → авеню и разметка", levels = { "GroundTop", "AvenueTop", "AvenueLineTop" } },
		{ name = "пол и слоты цеха", levels = { "LabFloorTop", "SlotPedestalBottom", "SlotPedestalTop", "SlotRingBottom", "SlotRingTop", "SlotPlateBottom", "SlotPlateTop" } },
	},
}

-- ═══════════════════════════════════════════════════════════════
--  ФУНКЦИИ ГЕОМЕТРИИ
-- ═══════════════════════════════════════════════════════════════
function MapConfig.color(key: string): Color3
	return MapConfig.Palette[key] or Color3.new(1, 1, 1)
end

function MapConfig.Plots.computeRingRadius(): number
	local P = MapConfig.Plots
	return MapConfig.RingRoad.Radius + MapConfig.RingRoad.Width / 2 + P.Size.X / 2
end
MapConfig.Plots.RingRadius = MapConfig.Plots.computeRingRadius()   -- ≈ 326

function MapConfig.Plots.angle(index: number): number
	local P = MapConfig.Plots
	return math.rad(P.StartAngle + 360 / P.Count * (index - 1))
end

function MapConfig.Plots.frame(index: number): CFrame
	local P = MapConfig.Plots
	local a = MapConfig.Plots.angle(index)
	local pos = Vector3.new(math.cos(a), 0, math.sin(a)) * P.RingRadius
	return CFrame.lookAt(pos, Vector3.zero)   -- local −Z → к центру карты
end

function MapConfig.Plots.accent(index: number)
	local P = MapConfig.Plots
	return P.Accents[(index - 1) % #P.Accents + 1]
end

function MapConfig.Plots.padPosition(index: number): Vector3
	local a = math.rad(MapConfig.Plots.StartAngle + 360 / MapConfig.Plots.Count * (index - 1))
	return Vector3.new(
		math.cos(a) * MapConfig.Hub.TeleportRadius,
		0,
		math.sin(a) * MapConfig.Hub.TeleportRadius
	)
end

-- ═══════════════════════════════════════════════════════════════
--  ПРОВЕРКА КОЛЛИЗИЙ (SAT: OBB × OBB + круг × OBB + круг × круг)
-- ═══════════════════════════════════════════════════════════════
local EPS = 0.05          -- допуск: касание разрешено, нахлёст — нет

local function makeOBB(cx, cz, hx, hz, ux, uz)
	-- ux/uz — орт локальной X в мире; локальная Z = перпендикуляр
	return { cx = cx, cz = cz, hx = hx, hz = hz, ux = ux, uz = uz, vx = -uz, vz = ux }
end

local function penOBB(a, b): number
	local dx, dz = b.cx - a.cx, b.cz - a.cz
	local best = math.huge
	local axes = {
		{ a.ux, a.uz }, { a.vx, a.vz },
		{ b.ux, b.uz }, { b.vx, b.vz },
	}
	for _, n in axes do
		local ra = a.hx * math.abs(a.ux * n[1] + a.uz * n[2]) + a.hz * math.abs(a.vx * n[1] + a.vz * n[2])
		local rb = b.hx * math.abs(b.ux * n[1] + b.uz * n[2]) + b.hz * math.abs(b.vx * n[1] + b.vz * n[2])
		local d = math.abs(dx * n[1] + dz * n[2])
		best = math.min(best, ra + rb - d)
		if best <= EPS then return best end
	end
	return best
end

local function penCircleOBB(cx, cz, r, b): number
	local dx, dz = cx - b.cx, cz - b.cz
	local lx = dx * b.ux + dz * b.uz
	local lz = dx * b.vx + dz * b.vz
	local qx = math.clamp(lx, -b.hx, b.hx)
	local qz = math.clamp(lz, -b.hz, b.hz)
	return r - math.sqrt((lx - qx) ^ 2 + (lz - qz) ^ 2)
end

local function penCircleCircle(ax, az, ar, bx, bz, br): number
	return (ar + br) - math.sqrt((ax - bx) ^ 2 + (az - bz) ^ 2)
end

-- OBB по локальному прямоугольнику участка (локальная X = RightVector, локальная Z = −LookVector)
local function plotOBB2(index: number, x0: number, z0: number, x1: number, z1: number)
	local cf = MapConfig.Plots.frame(index)
	local c = cf * CFrame.new((x0 + x1) / 2, 0, (z0 + z1) / 2)
	local rx, rz = cf.RightVector.X, cf.RightVector.Z          -- локальная +X
	local bx, bz = -cf.LookVector.X, -cf.LookVector.Z          -- локальная +Z (назад)
	-- проверяем ортогональность (на всякий случай)
	local dot = math.abs(rx * bx + rz * bz)
	assert(dot < 0.001, "[MapConfig] Оси участка не ортогональны")
	return makeOBB(c.X, c.Z, math.abs(x1 - x0) / 2, math.abs(z1 - z0) / 2, rx, rz)
end

function MapConfig.Plots.localToWorld(index: number, lx: number, lz: number): Vector3
	return MapConfig.Plots.frame(index) * Vector3.new(lx, 0, lz)
end

-- ═══════════════════════════════════════════════════════════════
--  VALIDATE — полный прогон коллизий
-- ═══════════════════════════════════════════════════════════════
function MapConfig.validate(): boolean
	local P = MapConfig.Plots
	local half = P.Size.X / 2
	local problems = {}
	local pairs = 0

	local function chk(name: string, pen: number)
		pairs += 1
		if pen > EPS then
			table.insert(problems, string.format("%s: нахлёст %.2f студ.", name, pen))
		end
	end

	-- ── 1. участок × участок (все пары, мировые координаты)
	for i = 1, P.Count do
		for j = i + 1, P.Count do
			pairs += 1
			local a = plotOBB2(i, -half, -half, half, half)
			local b = plotOBB2(j, -half, -half, half, half)
			if penOBB(a, b) > EPS then
				table.insert(problems, string.format("участки %d и %d пересекаются (%.2f)", i, j, penOBB(a, b)))
			end
		end
	end

	-- ── 2. внутри участка (участки идентичны → проверяем №1)
	local idx = 1
	local f = P.FenceThickness
	local gw = P.GateWidth / 2
	local boxes = {}
	for key, L in P.Labs do
		local sx, _, sz = L.size.X, L.size.Y, L.size.Z
		if math.abs(L.rotY) == 90 then sx, sz = sz, sx end
		boxes[key] = { L.offset.X - sx / 2, L.offset.Z - sz / 2, L.offset.X + sx / 2, L.offset.Z + sz / 2 }
	end
	-- цеха между собой
	local keys = {}
	for k in boxes do table.insert(keys, k) end
	table.sort(keys)
	for i = 1, #keys do
		for j = i + 1, #keys do
			local a, b = boxes[keys[i]], boxes[keys[j]]
			chk(string.format("%s × %s", keys[i], keys[j]), penOBB(plotOBB2(idx, table.unpack(a)), plotOBB2(idx, table.unpack(b))))
		end
	end
	-- забор (5 сегментов) и цеха/дорожки
	local fences = {
		{ "забор-зад",      -half, half - f, half, half },
		{ "забор-перед-L",  -half, -half, -gw, -half + f },
		{ "забор-перед-R",   gw,   -half, half, -half + f },
		{ "забор-лево",     -half, -half + f, -half + f, half - f },
		{ "забор-право",     half - f, -half + f, half, half - f },
	}
	for _, key in keys do
		for _, fr in fences do
			chk(string.format("%s × %s", key, fr[1]),
				penOBB(plotOBB2(idx, table.unpack(boxes[key])), plotOBB2(idx, fr[2], fr[3], fr[4], fr[5])))
		end
		-- цех × площадь
		local w = MapConfig.Plots.localToWorld(idx, 0, 0)
		chk(string.format("%s × площадь", key), penCircleOBB(w.X, w.Z, P.PlazaTrim, plotOBB2(idx, table.unpack(boxes[key]))))
	end
	-- дорожки
	for _, path in P.Paths do
		local po = plotOBB2(idx, path.x0, path.z0, path.x1, path.z1)
		for _, key in keys do
			chk(string.format("%s × %s", path.name, key), penOBB(po, plotOBB2(idx, table.unpack(boxes[key]))))
		end
		local w = MapConfig.Plots.localToWorld(idx, 0, 0)
		chk(string.format("%s × площадь", path.name), penCircleOBB(w.X, w.Z, P.PlazaTrim, po))
		for _, fr in fences do
			chk(string.format("%s × %s", path.name, fr[1]), penOBB(po, plotOBB2(idx, fr[2], fr[3], fr[4], fr[5])))
		end
	end
	-- дорожки между собой
	for i = 1, #P.Paths do
		for j = i + 1, #P.Paths do
			local a, b = P.Paths[i], P.Paths[j]
			chk(string.format("%s × %s", a.name, b.name),
				penOBB(plotOBB2(idx, a.x0, a.z0, a.x1, a.z1), plotOBB2(idx, b.x0, b.z0, b.x1, b.z1)))
		end
	end
	-- декор и фонари
	for i, d in P.Decor do
		local wd = MapConfig.Plots.localToWorld(idx, d.X, d.Y)
		for _, key in keys do
			chk(string.format("декор%d × %s", i, key), penCircleOBB(wd.X, wd.Z, 4.5, plotOBB2(idx, table.unpack(boxes[key]))))
		end
		for _, path in P.Paths do
			chk(string.format("декор%d × %s", i, path.name), penCircleOBB(wd.X, wd.Z, 4.5, plotOBB2(idx, path.x0, path.z0, path.x1, path.z1)))
		end
		local w0 = MapConfig.Plots.localToWorld(idx, 0, 0)
		chk(string.format("декор%d × площадь", i), penCircleCircle(wd.X, wd.Z, 4.5, w0.X, w0.Z, P.PlazaTrim))
		for j, d2 in P.Decor do
			if j > i then
				local w2 = MapConfig.Plots.localToWorld(idx, d2.X, d2.Y)
				chk(string.format("декор%d × декор%d", i, j), penCircleCircle(wd.X, wd.Z, 4.5, w2.X, w2.Z, 4.5))
			end
		end
	end
	for i, l in P.Lamps do
		local wl = MapConfig.Plots.localToWorld(idx, l.X, l.Y)
		for _, key in keys do
			chk(string.format("фонарь%d × %s", i, key), penCircleOBB(wl.X, wl.Z, 1.2, plotOBB2(idx, table.unpack(boxes[key]))))
		end
		for _, path in P.Paths do
			chk(string.format("фонарь%d × %s", i, path.name), penCircleOBB(wl.X, wl.Z, 1.2, plotOBB2(idx, path.x0, path.z0, path.x1, path.z1)))
		end
	end

	-- ── 3. слоты внутри цеха (проверяем худший — самый широкий, 54×40)
	local L = P.Labs.Money
	local lx, lz = L.size.X / 2, L.size.Z / 2
	local wallT = 1.5
	local sl = P.SlotLayout
	for r = 0, sl.rows - 1 do
		for c = 0, sl.perRow - 1 do
			local px = sl.origin.X + c * sl.stepX
			local pz = sl.origin.Z + r * sl.stepZ
			local h = MapConfig.Slots.PedestalSize.X / 2
			local name = string.format("слот %d-%d", r + 1, c + 1)
			chk(name .. " × стена L", (-lx + wallT) - (px - h))
			chk(name .. " × стена R", (px + h) - (lx - wallT))
			chk(name .. " × стена F", (-lz + wallT) - (pz - h))
			chk(name .. " × стена B", (pz + h) - (lz - wallT))
		end
	end

	-- ── 4. участок × кольцевая: ворота должны касаться внешнего края дороги
	local roadOuter = MapConfig.RingRoad.Radius + MapConfig.RingRoad.Width / 2
	local plotInner = P.RingRadius - half
	if math.abs(plotInner - roadOuter) > 0.5 then
		table.insert(problems, string.format("ворота (R=%.1f) не на краю кольцевой (R=%.1f)", plotInner, roadOuter))
	end
	-- авеню × участки и × кольцевая
	if MapConfig.Avenues.outerRadius > MapConfig.RingRoad.Radius - MapConfig.RingRoad.Width / 2 + EPS then
		table.insert(problems, "авеню наезжает на кольцевую дорогу")
	end
	if MapConfig.Avenues.outerRadius > plotInner - EPS then
		table.insert(problems, "авеню наезжает на участки")
	end
	if MapConfig.Avenues.innerRadius < MapConfig.Hub.Radius - EPS then
		table.insert(problems, "авеню наезжает на хаб")
	end

	-- ── 5. кольцо участков: формула повёрнутых квадратов
	local theta = math.rad(360 / P.Count)
	local chord = 2 * P.RingRadius * math.sin(theta / 2)
	local need = half * (1 + math.cos(theta) + math.sin(theta)) + P.Gap
	if chord < need - EPS then
		table.insert(problems, string.format("участки соседей близко: хорда %.1f < нужно %.1f", chord, need))
	end

	-- ── 6. общественные здания: углы не должны лезть в хаб/кольцо/участки
	for _, b in MapConfig.PublicBuildings do
		if b.key ~= "Grotto" then
			local a = math.rad(b.angle)
			local cx, cz = math.cos(a) * b.radius, math.sin(a) * b.radius
			local ob = makeOBB(cx, cz, b.size.X / 2, b.size.Y / 2, -math.sin(a), math.cos(a))
			chk(b.name .. " × хаб", penCircleOBB(0, 0, MapConfig.Hub.Radius, ob))
			-- внешние углы
			local maxR = 0
			for sx = -1, 1, 2 do
				for sz = -1, 1, 2 do
					local x = cx + ob.ux * sx * b.size.X / 2 + ob.vx * sz * b.size.Y / 2
					local z = cz + ob.uz * sx * b.size.X / 2 + ob.vz * sz * b.size.Y / 2
					maxR = math.max(maxR, math.sqrt(x * x + z * z))
				end
			end
			chk(b.name .. " × кольцевая", maxR - (MapConfig.RingRoad.Radius - MapConfig.RingRoad.Width / 2))
			chk(b.name .. " × участки", maxR - plotInner)
			-- авеню
			for _, deg in MapConfig.Avenues.angles do
				local ar = math.rad(deg)
				local proj = cx * math.cos(ar) + cz * math.sin(ar)
				if proj > MapConfig.Avenues.innerRadius - 10 and proj < MapConfig.Avenues.outerRadius + 10 then
					local perp = math.abs(-cx * math.sin(ar) + cz * math.cos(ar))
					chk(string.format("%s × авеню %d°", b.name, deg),
						(MapConfig.Avenues.width / 2 + b.size.X / 2) - perp)
				end
			end
		else
			-- грот: снаружи кольца, проверяем участки и границу мира
			local a = math.rad(b.angle)
			local cx, cz = math.cos(a) * b.radius, math.sin(a) * b.radius
			for i = 1, P.Count do
				local po = plotOBB2(i, -half, -half, half, half)
				chk(string.format("грот × участок %d", i), penCircleOBB(cx, cz, b.size.X * 0.62, po))
			end
			if b.radius + b.size.X / 2 > MapConfig.World.PlayRadius then
				table.insert(problems, "грот выходит за границу мира")
			end
		end
	end

	-- ── 7. хаб: всё по концентрическим поясам
	local H = MapConfig.Hub
	local hubItems = { { "фонтан", 0, 0, H.FountainBase } }
	for i, deg in H.EggPodiumAngles do
		local a = math.rad(deg)
		table.insert(hubItems, { "яйцо" .. i, math.cos(a) * H.EggPodiumRadius, math.sin(a) * H.EggPodiumRadius, H.EggPodiumDiameter / 2 })
	end
	for i = 1, P.Count do
		local a = MapConfig.Plots.angle(i)
		table.insert(hubItems, { "пад" .. i, math.cos(a) * H.TeleportRadius, math.sin(a) * H.TeleportRadius, H.TeleportDiameter / 2 })
	end
	local sa = math.rad(H.DailyShrineAngle)
	table.insert(hubItems, { "награда", math.cos(sa) * H.DailyShrineRadius, math.sin(sa) * H.DailyShrineRadius, 5 })
	local ba = math.rad(H.BoardAngle)
	table.insert(hubItems, { "табло", math.cos(ba) * H.BoardRadius, math.sin(ba) * H.BoardRadius, H.ArchWidth / 2 - 4 })
	for i = 0, H.LampCount - 1 do
		local a = math.rad(H.LampStartAngle + 360 / H.LampCount * i)
		table.insert(hubItems, { "фонарь" .. (i + 1), math.cos(a) * H.LampRadius, math.sin(a) * H.LampRadius, 1.2 })
	end
	for i = 1, #hubItems do
		for j = i + 1, #hubItems do
			local a, b = hubItems[i], hubItems[j]
			chk(string.format("хаб: %s × %s", a[1], b[1]), penCircleCircle(a[2], a[3], a[4], b[2], b[3], b[4]))
		end
		local it = hubItems[i]
		chk("хаб: " .. it[1] .. " × край", (math.sqrt(it[2] ^ 2 + it[3] ^ 2) + it[4]) - H.Radius)
	end

	-- арка на авеню: столбы вне дороги и вне хаба
	local AR = MapConfig.Hub
	local pillarR = math.sqrt(AR.ArchRadius ^ 2 + (AR.ArchWidth / 2 - 1.25) ^ 2) - 1.25
	if pillarR < AR.Radius - EPS then
		table.insert(problems, "арка: столбы заходят в хаб")
	end
	if AR.ArchWidth / 2 - 1.25 < MapConfig.Avenues.width / 2 - EPS then
		table.insert(problems, "арка: столбы стоят на проезжей части")
	end

	-- ── 8. z-fighting: проверяем минимальные вертикальные интервалы слоёв
	local levels = MapConfig.SurfaceLevels
	for _, stack in levels.Stacks do
		for i = 2, #stack.levels do
			local lowerName = stack.levels[i - 1]
			local upperName = stack.levels[i]
			local gap = levels[upperName] - levels[lowerName]
			pairs += 1
			if gap < levels.MinGap - 0.001 then
				table.insert(problems, string.format("z-fighting: слои %s/%s в стопке «%s» разнесены на %.3f (нужно ≥ %.2f)",
					lowerName, upperName, stack.name, gap, levels.MinGap))
			end
		end
	end
	if math.abs(MapConfig.RingRoad.SegmentOverlap) > 0.001 then
		table.insert(problems, string.format("кольцевая: SegmentOverlap=%.3f должен быть 0", MapConfig.RingRoad.SegmentOverlap))
	end
	if MapConfig.RingRoad.Segments < 3 or MapConfig.RingRoad.Segments % 1 ~= 0 then
		table.insert(problems, "кольцевая: нужно целое число сегментов ≥ 3")
	end
	if MapConfig.RingRoad.Width <= 0 or MapConfig.RingRoad.Width >= MapConfig.RingRoad.Radius * 2 then
		table.insert(problems, "кольцевая: ширина должна быть положительной и меньше диаметра")
	end
	if MapConfig.RingRoad.SegmentGap < 0.06 then
		table.insert(problems, string.format("кольцевая: технологический шов %.3f меньше 0.06", MapConfig.RingRoad.SegmentGap))
	end
	if MapConfig.World.GroundSize / 2 - MapConfig.World.FenceRadius < 8 then
		table.insert(problems, "земля: нет запаса за внешней границей для задника")
	end

	-- ── 9. вывод
	if #problems == 0 then
		print(string.format("[MapConfig] validate v%s: геометрия и слои OK (%d проверок, RingRadius=%.1f).",
			MapConfig.Version, pairs, P.RingRadius))
		return true
	else
		warn(string.format("[MapConfig] validate: НАЙДЕНО %d проблем из %d проверок:", #problems, pairs))
		for _, p in problems do
			warn("   • " .. p)
		end
		return false
	end
end

-- ═══════════════════════════════════════════════════════════════
--  ГОРЯЧИЕ ФУНКЦИИ ДЛЯ СБОРКИ
-- ═══════════════════════════════════════════════════════════════
function MapConfig.hubItemPosition(radius: number, angleDeg: number): Vector3
	local a = math.rad(angleDeg)
	return Vector3.new(math.cos(a) * radius, 0, math.sin(a) * radius)
end

return MapConfig
