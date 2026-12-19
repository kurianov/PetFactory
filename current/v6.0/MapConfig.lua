--!nonstrict
--[[
	═══════════════════════════════════════════════════════════════════════════
	MapConfig v6.0 «storybook factories» — ЕДИНЫЙ ИСТОЧНИК ПРАВДЫ ПО ГЕОМЕТРИИ
	Путь: ReplicatedStorage/Shared/MapConfig  (ModuleScript)

	Что нового в v6.0:
	  • три сюжетных интерьера со строгими InteriorZones и аудитом фактических 3D AABB;
	  • десять слотов на цех с двумя сегментными SurfaceGui-ободками без лишних BasePart;
	  • SAT-планировщик проверяет кольцо, участки, корпуса, дорожки, заборы и хаб;
	  • бюджеты: цель 9 650, жёсткий лимит 9 900, не более 900 BasePart на участок;
	  • validate() выводит warn только при найденных нарушениях.

	Соглашение: Y=0 — земля, мир центрирован в (0,0,0), +Z — «юг».
	В локальных координатах участка −Z ВСЕГДА смотрит в центр карты (на ворота).
]]

local MapConfig = {}

MapConfig.Version = "6.0-storybook-factories"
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
--  УЧАСТОК 158×158 — v6.0: компактные корпуса и сюжетные фабрики
--  Money/Research 46×16/15×34 на X=±50; Upgrade 44×16×34 на Z=50.
--  Двери смотрят к центру, ступени касаются дорожек, а крупные зоны интерьера
--  описаны AABB в локальных координатах цеха для SAT/3D-проверки ниже.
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
	WallThickness  = 0.8,
	DoorWidth      = 12,
	DoorTop        = 11.6,
	EntryStepOuterOffset = 2.58,
	EntryStepOuterDepth  = 1.35,
	EntryPathWidth       = 14,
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
			offset = Vector3.new(-50, 0, 0),
			size   = Vector3.new(46, 16, 34),
			rotY   = -90,                 -- дверь на +X (к площади)
			label  = "БАНК",
			silhouette = "stepped",       -- крыша-скос + труба + монета
			device = "safe",
		},
		Research = {
			key = "Research", colorKey = "Research", wallKey = "WallResearch",
			offset = Vector3.new(50, 0, 0),
			size   = Vector3.new(46, 15, 34),
			rotY   = 90,                  -- дверь на −X
			label  = "ЛАБОРАТОРИЯ",
			silhouette = "dome",          -- стеклянный купол + антенна + колбы
			device = "terminal",
		},
		Upgrade = {
			key = "Upgrade", colorKey = "Upgrade", wallKey = "WallUpgrade",
			offset = Vector3.new(0, 0, 50),
			size   = Vector3.new(44, 16, 34),
			rotY   = 0,                   -- дверь на −Z (к площади)
			label  = "БАШНЯ ДНК",
			silhouette = "tower",         -- колба-башня + воронка + пар
			device = "vat",
		},
	},

	-- Дорожки подходят к ступеням, не заходя под них и под корпус.
	-- Границы x/z рассчитаны по наружной кромке внешней ступени.
	Paths = {
		{ name = "PathMain",  x0 = -5,      z0 = -79,    x1 = 5,       z1 = -20 },
		{ name = "PathSideL", x0 = -29.745, z0 = -7,     x1 = -20,     z1 = 7 },
		{ name = "PathSideR", x0 = 20,      z0 = -7,     x1 = 29.745,  z1 = 7 },
		{ name = "PathBack",  x0 = -8,      z0 = 20,     x1 = 8,       z1 = 29.745 },
	},

	Decor   = { Vector2.new(-68, -60), Vector2.new(68, -60), Vector2.new(-68, 56), Vector2.new(68, 56) },
	Lamps   = { Vector2.new(-18, -70), Vector2.new(18, -70) },
	SpawnPos = Vector3.new(0, 1.5, -66), -- нижняя грань ровно на PlotFloorTop
	TotemSize = Vector2.new(8, 8),

	-- Слоты — две компактные линии-капсулы по пять ячеек.
	SlotLayout = { rows = 2, perRow = 5, origin = Vector3.new(-14, 0, -9), stepX = 7, stepZ = 18 },

	-- Крупные внутренние узлы; координаты локальные для каждого цеха.
	-- AABB используются и строителями интерьера, и validate() (3D-пересечения).
	InteriorZones = {
		Money = {
			{ name = "ковровая дорожка", x0 = -2.4, x1 = 2.4, z0 = -15.8, z1 = -12.6, y0 = 1.32, y1 = 1.42, allowDoorSurface = true },
			{ name = "кассовый зал", x0 = -8.0, x1 = 8.0, z0 = -3.9, z1 = 1.2, y0 = 1.32, y1 = 5.6 },
			{ name = "ограждение очереди", x0 = -8.2, x1 = 8.2, z0 = -5.6, z1 = -4.25, y0 = 1.32, y1 = 3.8 },
			{ name = "круглое хранилище", x0 = -3.8, x1 = 3.8, z0 = 11.95, z1 = 16.12, y0 = 1.32, y1 = 10.0 },
			{ name = "левый золотой стеллаж", x0 = -21.4, x1 = -18.0, z0 = -4.5, z1 = 4.5, y0 = 1.32, y1 = 7.2 },
			{ name = "сейфовые ячейки", x0 = 18.0, x1 = 21.4, z0 = -4.5, z1 = 4.5, y0 = 1.32, y1 = 7.2 },
			{ name = "станок чеканки", x0 = 10.0, x1 = 12.8, z0 = -3.7, z1 = 3.7, y0 = 1.32, y1 = 9.2 },
			{ name = "плавильная печь", x0 = -12.8, x1 = -7.6, z0 = 11.95, z1 = 15.6, y0 = 1.32, y1 = 11.8 },
			{ name = "табло курсов", x0 = 4.2, x1 = 9.0, z0 = 15.75, z1 = 16.12, y0 = 8.0, y1 = 13.4 },
			{ name = "герб и портрет", x0 = 11.0, x1 = 16.3, z0 = 15.35, z1 = 16.12, y0 = 8.0, y1 = 13.4 },
			{ name = "часы банка", x0 = -17.2, x1 = -13.3, z0 = 15.25, z1 = 16.12, y0 = 8.0, y1 = 13.4 },
			{ name = "мраморные колонны слева", x0 = -21.2, x1 = -18.1, z0 = 6.8, z1 = 11.6, y0 = 1.32, y1 = 12.6 },
			{ name = "мраморные колонны справа", x0 = 18.1, x1 = 21.2, z0 = 6.8, z1 = 11.6, y0 = 1.32, y1 = 12.6 },
			{ name = "люстра банка", x0 = -2.0, x1 = 2.0, z0 = -2.0, z1 = 2.0, y0 = 11.6, y1 = 14.2 },
			{ name = "кессонный потолок слева", x0 = -17.0, x1 = -4.5, z0 = -12.0, z1 = 12.0, y0 = 14.6, y1 = 16.1 },
			{ name = "кессонный потолок справа", x0 = 4.5, x1 = 17.0, z0 = -12.0, z1 = 12.0, y0 = 14.6, y1 = 16.1 },
		},
		Research = {
			{ name = "лабораторный стол и микроскоп", x0 = -9.8, x1 = 9.8, z0 = -2.2, z1 = 2.2, y0 = 1.32, y1 = 5.7 },
			{ name = "левая реактивная стойка и трубы", x0 = -21.4, x1 = -18.0, z0 = -5.2, z1 = 5.2, y0 = 1.32, y1 = 14.6 },
			{ name = "правая реактивная стойка и трубы", x0 = 18.0, x1 = 21.4, z0 = -5.2, z1 = 5.2, y0 = 1.32, y1 = 14.6 },
			{ name = "терминал", x0 = -5.2, x1 = 5.2, z0 = 12.0, z1 = 15.6, y0 = 1.32, y1 = 6.8 },
			{ name = "доска формул", x0 = -6.5, x1 = 6.5, z0 = 15.7, z1 = 16.12, y0 = 7.5, y1 = 14.8 },
			{ name = "телескоп у окна", x0 = 9.0, x1 = 16.4, z0 = -15.9, z1 = -12.0, y0 = 1.32, y1 = 11.2 },
			{ name = "вращающаяся модель ДНК", x0 = 10.0, x1 = 15.4, z0 = -3.0, z1 = 3.0, y0 = 1.32, y1 = 11.6 },
			{ name = "вытяжной шкаф", x0 = 10.0, x1 = 16.5, z0 = 11.9, z1 = 15.6, y0 = 1.32, y1 = 9.0 },
			{ name = "верхние лампы лаборатории", x0 = -16.5, x1 = 16.5, z0 = -11.5, z1 = 11.5, y0 = 12.9, y1 = 15.4 },
		},
		Upgrade = {
			{ name = "высокий реактор", x0 = -5.0, x1 = 5.0, z0 = -5.0, z1 = 5.0, y0 = 1.32, y1 = 12.8 },
			{ name = "левая галерея", x0 = -11.2, x1 = -7.0, z0 = -5.2, z1 = 5.2, y0 = 9.5, y1 = 11.35 },
			{ name = "правая галерея", x0 = 7.0, x1 = 11.2, z0 = -5.2, z1 = 5.2, y0 = 9.5, y1 = 11.35 },
			{ name = "опора левой галереи", x0 = -9.35, x1 = -8.85, z0 = -0.25, z1 = 0.25, y0 = 1.32, y1 = 9.5 },
			{ name = "опора правой галереи", x0 = 8.85, x1 = 9.35, z0 = -0.25, z1 = 0.25, y0 = 1.32, y1 = 9.5 },
			{ name = "лестница на второй уровень", x0 = 5.2, x1 = 7.6, z0 = -6.1, z1 = 0.5, y0 = 1.32, y1 = 9.45 },
			{ name = "пульт управления", x0 = 17.4, x1 = 21.0, z0 = -5.2, z1 = 5.2, y0 = 1.32, y1 = 7.2 },
			{ name = "манометры и верхние клапаны", x0 = 17.4, x1 = 21.0, z0 = -5.5, z1 = 5.5, y0 = 7.4, y1 = 15.45 },
			{ name = "левая трубная гребёнка", x0 = -21.0, x1 = -17.4, z0 = -5.5, z1 = 5.5, y0 = 1.32, y1 = 15.45 },
			{ name = "котёл и шланги", x0 = -16.8, x1 = -11.6, z0 = 11.9, z1 = 15.8, y0 = 1.32, y1 = 9.4 },
			{ name = "пар над реактором", x0 = -2.4, x1 = 2.4, z0 = -2.4, z1 = 2.4, y0 = 13.05, y1 = 15.45 },
		},
	},
}

-- ═══════════════════════════════════════════════════════════════
--  СЛОТЫ / ПОРОГИ / LOD / БЮДЖЕТЫ v6
-- ═══════════════════════════════════════════════════════════════
MapConfig.Slots = {
	Count = 10,
	PedestalSize = Vector3.new(4.6, 0.9, 4.6),
	RingRadius = 2.35,
	HoverHeight = 4,
	BayDiameter = 5.0,
	BayHeight = 2.7,
	BayHaloDiameter = 5.4, -- консервативный радиус для AABB-аудита верхнего GUI-ободка
	BayHaloThickness = 0.12, -- виртуальный вертикальный запас ободка для проверок зон
	PulseDistance = 105,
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
	ServerParts      = 9650,   -- цель v6.0: 30 фабрик с расширенными тематическими интерьерами
	HardLimit        = 9900,   -- жёсткий предел с запасом для 3D-декора и эффектов
	PerPlot          = 900,
	DecorPerPlotMax  = 6,
	MaxPointLights   = 0,      -- в фабриках только Neon-панели, PointLight не создаются
	MaxEmitters      = 8,
	MaxHighlights    = 2,
	YieldEveryNParts = 150,
	BuildSeconds     = 5,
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
	SlotPedestalBottom = 1.32,
	SlotPedestalTop = 2.22,
	SlotPlateBottom = 2.22,
	SlotPlateTop = 2.62,
	SlotCapsuleBottom = 2.62,
	SlotCapsuleTop = 5.32,
	SlotHaloBottom = 5.32,
	SlotHaloTop = 5.44,
	Stacks = {
		{ name = "земля → хаб", levels = { "GroundTop", "HubCobbleTop", "HubFloorTop", "HubInlayTop", "HubMosaicTop", "HubMosaicAccentTop" } },
		{ name = "земля → участок", levels = { "GroundTop", "PlotFloorTop", "PlotBorderTop", "PlotPathTop", "PlotPlazaTrimTop", "PlotPlazaTop", "PlotPlazaInlayTop" } },
		{ name = "земля → кольцевая, внутренний грунт и разметка", levels = { "GroundTop", "RingRoadTop", "RingInteriorTop", "RingStripeTop" } },
		{ name = "земля → авеню и разметка", levels = { "GroundTop", "AvenueTop", "AvenueLineTop" } },
		{ name = "пол и цельная номерная пластина слота", levels = { "LabFloorTop", "SlotPedestalTop", "SlotPlateTop" } },
		{ name = "капсула и виртуальный сегментный SlotGlow", levels = { "SlotPlateTop", "SlotCapsuleTop", "SlotHaloTop" } },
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

	-- ── 3. капсулы, стены, дверной коридор и все интерьерные зоны (3D AABB)
	local sl = P.SlotLayout
	local wallT = P.WallThickness
	local cellHalf = math.max(MapConfig.Slots.BayDiameter, MapConfig.Slots.BayHaloDiameter) / 2
	local cellY0 = MapConfig.SurfaceLevels.SlotPedestalBottom
	local cellY1 = MapConfig.SurfaceLevels.SlotHaloTop
	local function penBox3(a, b)
		local px = math.min(a.x1, b.x1) - math.max(a.x0, b.x0)
		local py = math.min(a.y1, b.y1) - math.max(a.y0, b.y0)
		local pz = math.min(a.z1, b.z1) - math.max(a.z0, b.z0)
		return math.min(px, py, pz)
	end
	local function zoneBox(z)
		return { x0 = z.x0, x1 = z.x1, y0 = z.y0, y1 = z.y1, z0 = z.z0, z1 = z.z1 }
	end
	local slotBoxes = {}
	local orderedLabKeys = {}
	for key in P.Labs do table.insert(orderedLabKeys, key) end
	table.sort(orderedLabKeys)
	for _, key in orderedLabKeys do
		local L = P.Labs[key]
		local hx, hz = L.size.X / 2, L.size.Z / 2
		local innerX, innerZ = hx - wallT, hz - wallT
		local cells = {}
		for r = 0, sl.rows - 1 do
			for c = 0, sl.perRow - 1 do
				local px = sl.origin.X + c * sl.stepX
				local pz = sl.origin.Z + r * sl.stepZ
				local cell = {
					x0 = px - cellHalf, x1 = px + cellHalf,
					y0 = cellY0, y1 = cellY1,
					z0 = pz - cellHalf, z1 = pz + cellHalf,
				}
				cell.name = string.format("%s: ячейка %d-%d", key, r + 1, c + 1)
				table.insert(cells, cell)
				chk(cell.name .. " × левая стена", -innerX - cell.x0)
				chk(cell.name .. " × правая стена", cell.x1 - innerX)
				chk(cell.name .. " × передняя стена", -innerZ - cell.z0)
				chk(cell.name .. " × задняя стена", cell.z1 - innerZ)
			end
		end
		for i = 1, #cells do
			for j = i + 1, #cells do
				chk(cells[i].name .. " × " .. cells[j].name, penBox3(cells[i], cells[j]))
			end
		end
		slotBoxes[key] = cells

		local zones = P.InteriorZones[key]
		local entryX0, entryX1 = -P.DoorWidth / 2, P.DoorWidth / 2
		local entryZ0 = -hz + wallT
		local entryZ1 = sl.origin.Z - cellHalf
		local doorway = {
			x0 = entryX0, x1 = entryX1,
			y0 = MapConfig.SurfaceLevels.LabFloorTop, y1 = P.DoorTop,
			z0 = entryZ0, z1 = entryZ1,
		}
		for i, z in zones do
			local name = key .. ": " .. z.name
			local clearX = innerX - MapConfig.SurfaceLevels.MinGap
			local clearZ = innerZ - MapConfig.SurfaceLevels.MinGap
			chk(name .. " × левая стена", -clearX - z.x0)
			chk(name .. " × правая стена", z.x1 - clearX)
			chk(name .. " × передняя стена", -clearZ - z.z0)
			chk(name .. " × задняя стена", z.z1 - clearZ)
			chk(name .. " ниже пола участка", MapConfig.SurfaceLevels.PlotFloorTop - z.y0)
			local ceilingY = L.size.Y + 0.65
			if key == "Money" then
				ceilingY += (L.size.X / 2 + 0.45) * math.tan(math.rad(16)) - 0.05
			end
			chk(name .. " × потолок", z.y1 - ceilingY)
			local box = zoneBox(z)
			for _, cell in cells do
				chk(name .. " × " .. cell.name, penBox3(box, cell))
			end
			if not z.allowDoorSurface then
				chk(name .. " × проход двери", penBox3(box, doorway))
			end
			for j = i + 1, #zones do
				chk(name .. " × " .. key .. ": " .. zones[j].name, penBox3(box, zoneBox(zones[j])))
			end
		end
	end

	-- Внешние ступени и дорожки касаются кромка-к-кромке; шаг построен из
	-- тех же параметров, которые использует PlotBuilder.buildEntrance().
	local stepOffset = P.EntryStepOuterOffset
	local stepDepth = P.EntryStepOuterDepth
	local stepReach = P.Labs.Money.size.Z / 2 + stepOffset + stepDepth / 2
	local sideEnd = math.abs(P.Labs.Money.offset.X) - stepReach
	local backEnd = P.Labs.Upgrade.offset.Z - stepReach
	local pathsByName = {}
	for _, path in P.Paths do pathsByName[path.name] = path end
	local sideL, sideR, back = pathsByName.PathSideL, pathsByName.PathSideR, pathsByName.PathBack
	if sideL and sideR and back then
		chk("ступень банка × PathSideL", penOBB(plotOBB2(idx, P.Labs.Money.offset.X + P.Labs.Money.size.Z / 2 + stepOffset - stepDepth / 2, -P.DoorWidth / 2 - 2, P.Labs.Money.offset.X + P.Labs.Money.size.Z / 2 + stepOffset + stepDepth / 2, P.DoorWidth / 2 + 2), plotOBB2(idx, sideL.x0, sideL.z0, sideL.x1, sideL.z1)))
		chk("ступень лаборатории × PathSideR", penOBB(plotOBB2(idx, P.Labs.Research.offset.X - P.Labs.Research.size.Z / 2 - stepOffset - stepDepth / 2, -P.DoorWidth / 2 - 2, P.Labs.Research.offset.X - P.Labs.Research.size.Z / 2 - stepOffset + stepDepth / 2, P.DoorWidth / 2 + 2), plotOBB2(idx, sideR.x0, sideR.z0, sideR.x1, sideR.z1)))
		chk("ступень башни × PathBack", penOBB(plotOBB2(idx, -P.DoorWidth / 2 - 2, P.Labs.Upgrade.offset.Z - P.Labs.Upgrade.size.Z / 2 - stepOffset - stepDepth / 2, P.DoorWidth / 2 + 2, P.Labs.Upgrade.offset.Z - P.Labs.Upgrade.size.Z / 2 - stepOffset + stepDepth / 2), plotOBB2(idx, back.x0, back.z0, back.x1, back.z1)))
		chk("PathSideL: кромка ступени", math.abs(sideL.x0 + sideEnd) - EPS)
		chk("PathSideR: кромка ступени", math.abs(sideR.x1 - sideEnd) - EPS)
		chk("PathBack: кромка ступени", math.abs(back.z1 - backEnd) - EPS)
		chk("ширина боковой двери × дорожки", P.DoorWidth / 2 - P.EntryPathWidth / 2)
		chk("ширина задней двери × дорожки", P.DoorWidth / 2 - (back.x1 - back.x0) / 2)
	else
		table.insert(problems, "не найдены все дорожки входов")
	end
	if MapConfig.Slots.BayHeight + 0.001 < MapConfig.SurfaceLevels.MinGap
		or math.abs((MapConfig.SurfaceLevels.SlotCapsuleTop - MapConfig.SurfaceLevels.SlotCapsuleBottom) - MapConfig.Slots.BayHeight) > EPS
		or math.abs(MapConfig.Slots.BayHaloThickness - (MapConfig.SurfaceLevels.SlotHaloTop - MapConfig.SurfaceLevels.SlotHaloBottom)) > EPS then
		table.insert(problems, "слот: размеры капсулы/ободка не совпадают с уровнями SurfaceLevels")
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
