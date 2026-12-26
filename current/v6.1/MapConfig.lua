--!nonstrict
--[[
	═══════════════════════════════════════════════════════════════════════════
	MapConfig v6.1 «фабрики Igra» — ЕДИНЫЙ ИСТОЧНИК ПРАВДЫ ПО ГЕОМЕТРИИ
	Путь: ReplicatedStorage/Shared/MapConfig  (ModuleScript)

	Что нового в v6.1:
	  • все три цеха переведены на стиль Igra: тёмная панельная оболочка
	    (Shell0…Shell4) + неон темы (золото / голубой / фиолетовый);
	  • интерьеры описаны декларативно: Labs[key].props — список деталей,
	    Labs[key].slots — места питомцев, Labs[key].aisle — чистый проход;
	  • validate() считает AABB каждой детали по той же формуле, что и сборщик,
	    и проверяет стены, пол, потолок, проход, слотные ячейки и нахлёсты групп;
	  • три места питомцев открыты сразу, семь закрыты «призрачной» плитой
	    с кристаллом-замком (как в Igra);
	  • бюджеты: цель 9 650, жёсткий лимит 9 900, не более 900 BasePart на участок.

	Таблица пропов и геометрический аудит генерируются tools/igra_factories.py:
	скрипт собирает те же детали, считает их AABB и печатает готовый Luau.

	Соглашение: Y=0 — земля, мир центрирован в (0,0,0), +Z — «юг».
	В локальных координатах участка −Z ВСЕГДА смотрит в центр карты (на ворота).
]]

local MapConfig = {}

MapConfig.Version = "6.4-interior-elegance"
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

	-- Тёмная техно-оболочка Igra: все три цеха — тёмно-синий корпус,
	-- различаются только неоном темы (золото / голубой / фиолетовый).
	WallMoney    = Color3.fromHex("#1A1F2E"),   -- графит (денежная фабрика)
	WallResearch = Color3.fromHex("#141D2E"),   -- индиго (исследовательская)
	WallUpgrade  = Color3.fromHex("#1A1626"),   -- аметист (биолаборатория)
	Shell0       = Color3.fromHex("#0E131E"),   -- D0 — самый тёмный
	Shell1       = Color3.fromHex("#161D2C"),   -- D1 — панели
	Shell2       = Color3.fromHex("#20293C"),   -- D2 — рёбра и обшивка
	Shell3       = Color3.fromHex("#2E3A52"),   -- D3 — каркас
	Shell4       = Color3.fromHex("#3B4966"),   -- D4 — световые швы
	Pilaster     = Color3.fromHex("#8FA9C8"),   -- светло-голубые пилястры фасада
	Trim         = Color3.fromHex("#FFF6E6"),

	Metal       = Color3.fromHex("#9AA3B0"),
	MetalDark   = Color3.fromHex("#4C5361"),
	Wood        = Color3.fromHex("#B07D4F"),
	WoodDark    = Color3.fromHex("#7A5433"),
	Stone       = Color3.fromHex("#CFC6B4"),
	Glass       = Color3.fromHex("#DFF4FF"),

	Money       = Color3.fromHex("#FFC642"),   -- золото Igra
	Research    = Color3.fromHex("#35C9F2"),   -- голубой неон Igra
	Upgrade     = Color3.fromHex("#A855F7"),   -- фиолетовый неон Igra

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
--  УЧАСТОК 158×158 — v6.1: компактные корпуса и фабрики Igra
--  Money/Research 46×16/15×34 на X=±50; Upgrade 44×16×34 на Z=50.
--  Двери смотрят к центру, ступени касаются дорожек, а крупные зоны интерьера
--  описаны AABB в локальных координатах цеха для SAT/3D-проверки ниже.
-- ═══════════════════════════════════════════════════════════════
-- ── ПОТОЛОЧНЫЙ ДЕКОР v6.2.3 «ceiling-mounted decor» ──
-- Лампы и вывески висят на потолке и статичны: у деталей с mount="ceiling"
-- сервер выдаёт атрибуты CeilingMount/MountTopY, клиент их не анимирует,
-- аудит следит, что верхняя грань не сдвинулась и MotionKind не появился.
MapConfig.CeilingDecor = {
	Animate = false,             -- потолочный декор НЕ анимируется (был sway — убран)
	CeilingMountEpsilon = 0.15,  -- допуск «верхняя грань на заявленной высоте», studs
}

-- ── КОНВЕЙЕР БАНКА v6.2.4 «conveyor-sync» ──
-- Зеркало данных Labs.Money.props (штамп/слитки/пачки): validate сверяет,
-- что движение в данных согласовано с этим конфигом. Синхронность достигнута
-- кратностью периода ленты периоду штампа и посадкой фаз слитков на момент
-- удара — новых деталей конвейер не добавляет (рендер тот же, что у пропов).
MapConfig.Conveyor = {
	Enabled = true,
	Press = {
		Period   = 3.4,  -- полный цикл штампа, сек (MotionPeriod PressHead)
		DownFrac = 0.25, -- доля цикла на быстрое опускание: конец фазы = УДАР
		HoldFrac = 0.12, -- доля цикла на удержание внизу (см. pressCurve)
		Stroke   = 3.4,  -- ход штампа, studs (MotionAmp PressHead)
	},
	Belt  = { Speed = 2.2549, Length = 23 }, -- studs/с = 23/10.2; Length = амплитуда travel
	Ingot = { MaxOnBelt = 6 },                -- пул на ленте в данных (3 пачки + 3 слитка)
	MaxPartsPerShop = 0,                      -- лента/пресс уже в данных — новых деталей нет
}

-- ── РАМА ДВЕРИ ХРАНИЛИЩА v6.2.4 «vault-frame» ──
-- Проём круглый (Labs.Money.vault.holeR) — плановая прямоугольная рама
-- (3 детали) на такой геометрии не собирается. Рама = золотой обод из
-- сегментов, посаженных ВСТЫК (перекрытие длины закрывает шов) и
-- сваренных в одну сборку (WeldConstraint) — одна слитная деталь.
MapConfig.VaultDoor = {
	HoleR = 3.8,  -- радиус проёма, studs (зеркало Labs.Money.vault.holeR)
	HoleY = 5.12, -- центр проёма по Y (зеркало vault.holeY)
	Frame = {
		Solid = true,       -- ОДНА рама: сегменты встык + сварка
		Segments = 11,      -- дуга без нижнего сегмента (там порог проёма)
		SeamOverlap = 0.15, -- перекрытие соседних сегментов, studs (ширина дуги 30°)
		GapEpsilon = 0.02,  -- допуск на шов, studs (≤0.1)
	},
}

-- ── КРАСОТА ИНТЕРЬЕРА v6.2.4 «interior-beauty» ──
-- Снап пропов по сетке выполняет генератор данных (tools/igra_factories.py,
-- snap_interior) — серверная геометрия и python-аудит видят одно и то же.
-- Плинтус и свет собирает PlotBuilder.buildInterior.
MapConfig.Beauty = {
	Enabled = true,
	SnapStep = 0.25, -- сетка привязки позиций пропов, studs
	Trim = {
		Enabled = true,
		Height = 0.8,        -- высота плинтуса, studs (вдоль стен, ниже панелей)
		Thickness = 0.3,     -- толщина, studs
		ColorShade = 0.7,    -- цвет = стены × ColorShade (темнее стен)
		MaxPartsPerShop = 6, -- деталей плинтуса на цех (строим 5)
	},
	Lights = {
		Enabled = true,
		Range = 18,          -- радиус PointLight, studs (v6.4: ещё мягче и шире)
		Brightness = 1.3,
		Shadows = false,     -- мягкий свет без теней
		MaxPerShop = 8,      -- v6.3: 4 лампы + до 4 цветных акцентов арт-декора
	},
}

-- ── НАСЛЕДИЕ СТАРОГО ИНТЕРЬЕРА v6.2.5 «legacy-cleanup» ──
-- В синхронном конвейере v6.2.4 слитки конвейера — это PressIngot_*
-- (данные пропов, клиентский рендер). Раньше в интерьере Bank лежали
-- старые крупные статичные BullionIngot_* из наследия v5.0: они больше
-- не строятся, а остатки старой постройки (старая сессия/старая копия
-- карты) вычищаются пургом: сервер — до аудита (MapBuilder.PurgeLegacyIngots),
-- клиент — страховка (MapClientFX), аудит — считает остатки.
MapConfig.LegacyCleanup = {
	Enabled          = true,
	IngotNamePattern = "^BullionIngot", -- паттерн наследия (PressIngot не попадает)
}

-- ── КРАСОТА ИНТЕРЬЕРА v6.2.5 «interior-style» ──
-- Палитра по цехам: стены, пол, плинтус, акценты и мягкий свет —
-- каждый цех в своей гамме (Money — жёлтая/латунь, Research — синяя/стекло,
-- Upgrade — фиолетовая/неон). PlotBuilder проставляет Role-роли деталям
-- (Wall/Floor/Trim/Accent) и подкрашивает из этих цветов; свет ламп
-- берёт Light. Ни на какую серверную геометрию, кроме плинтуса и
-- декор-набора DecoKit, это не влияет.
MapConfig.InteriorStyle = {
	Enabled = true,
	Money = {  -- жёлтый: тёмный мрамор, латунь, изумрудный бархат
		Wall      = Color3.fromHex("#252B45"),  -- синий графит
		Floor     = Color3.fromHex("#6B5137"),  -- v6.3.1: весь пол — тёмный ореховый мрамор
		FloorAlt  = Color3.fromHex("#6B5137"),  -- (из двух цветов оставлен тёмный)
		FloorMat  = Enum.Material.Marble,       -- v6.3: полированный мрамор
		Trim      = Color3.fromHex("#C08A1E"),  -- латунь
		Accent    = Color3.fromHex("#FFC642"),  -- золото
		Light     = Color3.fromHex("#FFE3A8"),  -- тёплый свет
	},
	Research = { -- синий: тёмный мрамор, сталь, лабораторное стекло
		Wall      = Color3.fromHex("#182A45"),
		Floor     = Color3.fromHex("#2F4E69"),  -- v6.3.1: весь пол — тёмный синий мрамор
		FloorAlt  = Color3.fromHex("#2F4E69"),
		FloorMat  = Enum.Material.Marble,
		Trim      = Color3.fromHex("#5FA8D8"),
		Accent    = Color3.fromHex("#35C9F2"),
		Light     = Color3.fromHex("#CFE8FF"),
	},
	Upgrade = {  -- фиолетовый: тёмный аметистовый мрамор, биолюминесценция
		Wall      = Color3.fromHex("#241C3E"),
		Floor     = Color3.fromHex("#241C3A"),  -- v6.3.1: весь пол — тёмный аметистовый мрамор
		FloorAlt  = Color3.fromHex("#241C3A"),
		FloorMat  = Enum.Material.Marble,
		Trim      = Color3.fromHex("#A855F7"),
		Accent    = Color3.fromHex("#D9A6FF"),
		Light     = Color3.fromHex("#E3C8FF"),
	},
		-- DecoKit: декор-наборы красоты (детали на цех, группа "deco").
		-- 3 детали × 3 цеха × 10 участков = 90 → в рамках HardLimit.
		DecoKit = {
			Enabled         = true,
			MaxPartsPerShop = 3,
			PaletteOnly     = true, -- цвета — из InteriorStyle/Palette (наследует v6.2.4)
			-- база сметы до декора (факт v6.2.6 после чистки CashPack): 9847 − 90.
			BaseServerParts = 9757,
		},
		-- v6.3 «interior renaissance» + v6.4 «elegance pass»: авторский арт-декор
		-- цехов (люстры, колонны, атом-голограммы, спираль ДНК, сады, арки,
		-- карнизы, балки, филёнки, порталы, дорожки, панно). Каждый ансамбль
		-- проходит AABB-сито PlotBuilder.buildMakeover; бюджет — MaxPartsPerShop
		-- на цех, смета — в пределах HardLimit.
		Makeover = {
			Enabled         = true,
			MaxPartsPerShop = 260,
			BaseServerParts = 9757,
		},
}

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
	AuditEpsilon   = 0.2,     -- допуск аудита границ участка, studs
	                            -- (колпак забора FenceCap выступает на 0.15 — по дизайну)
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
	-- Интерьер описан декларативно: props — детали, slots — места питомцев,
	-- aisle — проход, который обязан остаться пустым. Таблица и аудит
	-- генерируются tools/igra_factories.py.
	Labs = {
-- ════════════════════════════════════════════════════════════════════════════
--  ИНТЕРЬЕРЫ ЦЕХОВ v6.1 «фабрики Igra»
--  Сгенерировано tools/igra_factories.py и проверено тем же аудитом,
--  что крутит MapConfig.validate() и PlotBuilder.validateInteriors().
-- ════════════════════════════════════════════════════════════════════════════

	Money = {
		key = "Money",
		offset = Vector3.new(-50, 0, 0),
		size   = Vector3.new(46, 16, 34),
		rotY   = -90,
		label  = "БАНК",
		signEn = "MONEY FACTORY",
		silhouette = "vault",
		accent  = "#FFC642",
		accent2 = "#C08A1E",
		wall = "#1A1F2E",
		slots = {
			{ x = -10.5, z = -11.6 },
			{ x = -10.5, z = -5.8 },
			{ x = -10.5, z = 0 },
			{ x = -10.5, z = 5.8 },
			{ x = -10.5, z = 11.6 },
			{ x = 10.5, z = -11.6 },
			{ x = 10.5, z = -5.8 },
			{ x = 10.5, z = 0 },
			{ x = 10.5, z = 5.8 },
			{ x = 10.5, z = 11.6 },
		},
		aisle = { x0 = -4.5, x1 = 4.5, y0 = 1.32, y1 = 6.4, z0 = -16.12, z1 = 14 },
		props = {
		{ name = "VaultSwitchStand", group = "vault", kind = "block", pos = Vector3.new(20.75, 2.22, -5.5), size = Vector3.new(0.8, 1.8, 0.8), color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, collide = true, shadow = true },
		{ name = "VaultSwitchBox", group = "vault", kind = "block", pos = Vector3.new(20.75, 3.62, -5.5), size = Vector3.new(0.7, 1, 1.2), color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, collide = true, shadow = true },
		{ name = "VaultSwitchButton", group = "vault", kind = "ball", pos = Vector3.new(20.75, 3.62, -6.5), size = Vector3.new(0.5, 0.5, 0.5), color = Color3.fromHex("#FFC642"), material = Enum.Material.Neon, pulse = 0.15 },
		{ name = "VaultSwitchPlate", group = "vault", kind = "block", pos = Vector3.new(20.5, 4.5, -5.5), size = Vector3.new(0.16, 0.7, 2.2), color = Color3.fromHex("#10141F"), material = Enum.Material.SmoothPlastic, shadow = true, text = "ДВЕРЬ", textColor = Color3.fromHex("#FFC642"), textFace = "Left" },
		{ name = "VaultStatusPlate", group = "vault", kind = "block", pos = Vector3.new(22, 10.8, 0), size = Vector3.new(0.2, 1.6, 4.4), color = Color3.fromHex("#10141F"), material = Enum.Material.SmoothPlastic, shadow = true, text = "ХРАНИЛИЩЕ\nЗАЩИЩЕНО", textColor = Color3.fromHex("#FFC642"), textFace = "Left" },
		{ name = "VaultStatusLamp", group = "vault", kind = "ball", pos = Vector3.new(21.75, 12.4, 0), size = Vector3.new(0.8, 0.8, 0.8), color = Color3.fromHex("#5BE39B"), material = Enum.Material.Neon, pulse = 0.18 },
		{ name = "CoreMount", group = "core", kind = "cyl", pos = Vector3.new(0, 15.1, 7), size = Vector3.new(5.2, 5.2, 0.5), axis = "Y", color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, shadow = true },
		{ name = "CoreMountRing", group = "core", kind = "cyl", pos = Vector3.new(0, 14.75, 7), size = Vector3.new(4.2, 4.2, 0.2), axis = "Y", color = Color3.fromHex("#FFC642"), material = Enum.Material.Neon },
		{ name = "CoreHanger_1", group = "core", kind = "beam", pos = Vector3.new(1.5, 14.7, 7.75), to = Vector3.new(0.75, 11.8, 7.5), size = Vector3.new(0.18, 0.18, 0), color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true },
		{ name = "CoreHanger_2", group = "core", kind = "beam", pos = Vector3.new(-1.5, 14.7, 7.75), to = Vector3.new(-0.75, 11.8, 7.5), size = Vector3.new(0.18, 0.18, 0), color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true },
		{ name = "CoreHanger_3", group = "core", kind = "beam", pos = Vector3.new(0, 14.7, 5.25), to = Vector3.new(0, 11.8, 6), size = Vector3.new(0.18, 0.18, 0), color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true },
		{ name = "CoreGlass", group = "core", kind = "ball", pos = Vector3.new(0, 9.8, 7), size = Vector3.new(4.8, 4.8, 4.8), color = Color3.fromHex("#CFE9F5"), material = Enum.Material.Glass, transparency = 0.55 },
		{ name = "CoreOrb", group = "core", kind = "ball", pos = Vector3.new(0, 9.8, 7), size = Vector3.new(1.9, 1.9, 1.9), color = Color3.fromHex("#FFC642"), material = Enum.Material.Neon, pulse = 0.12, motion = { kind = "wave", amp = 0.35, period = 3, phase = 0.1, vec = Vector3.new(0, 1, 0) } },
		{ name = "CorePupil", group = "core", kind = "ball", pos = Vector3.new(0, 9.8, 6.5), size = Vector3.new(0.8, 0.8, 0.8), color = Color3.fromHex("#10141F"), material = Enum.Material.SmoothPlastic },
		{ name = "CoreRingA_01", group = "core", kind = "beam", pos = Vector3.new(3, 9.8, 7), to = Vector3.new(0, 12.632, 8.25), size = Vector3.new(0.14, 0.14, 0), color = Color3.fromHex("#FFC642"), material = Enum.Material.Neon, motion = { kind = "spin", amp = 0.42, period = 4, phase = 0, pivot = Vector3.new(0, 9.8, 7), axis = Vector3.new(0, 1, 0) } },
		{ name = "CoreRingA_02", group = "core", kind = "beam", pos = Vector3.new(0, 12.632, 8.25), to = Vector3.new(-3, 9.8, 7), size = Vector3.new(0.14, 0.14, 0), color = Color3.fromHex("#FFC642"), material = Enum.Material.Neon, motion = { kind = "spin", amp = 0.42, period = 4, phase = 0, pivot = Vector3.new(0, 9.8, 7), axis = Vector3.new(0, 1, 0) } },
		{ name = "CoreRingA_03", group = "core", kind = "beam", pos = Vector3.new(-3, 9.8, 7), to = Vector3.new(0, 6.968, 5.75), size = Vector3.new(0.14, 0.14, 0), color = Color3.fromHex("#FFC642"), material = Enum.Material.Neon, motion = { kind = "spin", amp = 0.42, period = 4, phase = 0, pivot = Vector3.new(0, 9.8, 7), axis = Vector3.new(0, 1, 0) } },
		{ name = "CoreRingA_04", group = "core", kind = "beam", pos = Vector3.new(0, 6.968, 5.75), to = Vector3.new(3, 9.8, 7), size = Vector3.new(0.14, 0.14, 0), color = Color3.fromHex("#FFC642"), material = Enum.Material.Neon, motion = { kind = "spin", amp = 0.42, period = 4, phase = 0, pivot = Vector3.new(0, 9.8, 7), axis = Vector3.new(0, 1, 0) } },
		{ name = "CoreRingB_01", group = "core", kind = "beam", pos = Vector3.new(3.25, 10.9694, 6.5), to = Vector3.new(-1.25, 12.6233, 5.5), size = Vector3.new(0.12, 0.12, 0), color = Color3.fromHex("#C08A1E"), material = Enum.Material.Neon, motion = { kind = "spin", amp = -0.31, period = 4, phase = 0, pivot = Vector3.new(0, 9.8, 7), axis = Vector3.new(0, 1, 0) } },
		{ name = "CoreRingB_02", group = "core", kind = "beam", pos = Vector3.new(-1.25, 12.6233, 5.5), to = Vector3.new(-3.25, 8.6306, 7.5), size = Vector3.new(0.12, 0.12, 0), color = Color3.fromHex("#C08A1E"), material = Enum.Material.Neon, motion = { kind = "spin", amp = -0.31, period = 4, phase = 0, pivot = Vector3.new(0, 9.8, 7), axis = Vector3.new(0, 1, 0) } },
		{ name = "CoreRingB_03", group = "core", kind = "beam", pos = Vector3.new(-3.25, 8.6306, 7.5), to = Vector3.new(1.25, 6.9767, 8.5), size = Vector3.new(0.12, 0.12, 0), color = Color3.fromHex("#C08A1E"), material = Enum.Material.Neon, motion = { kind = "spin", amp = -0.31, period = 4, phase = 0, pivot = Vector3.new(0, 9.8, 7), axis = Vector3.new(0, 1, 0) } },
		{ name = "CoreRingB_04", group = "core", kind = "beam", pos = Vector3.new(1.25, 6.9767, 8.5), to = Vector3.new(3.25, 10.9694, 6.5), size = Vector3.new(0.12, 0.12, 0), color = Color3.fromHex("#C08A1E"), material = Enum.Material.Neon, motion = { kind = "spin", amp = -0.31, period = 4, phase = 0, pivot = Vector3.new(0, 9.8, 7), axis = Vector3.new(0, 1, 0) } },
		{ name = "CoreBeam", group = "core", kind = "cyl", pos = Vector3.new(0, 4.375, 7), size = Vector3.new(1.7, 1.7, 6.05), axis = "Y", color = Color3.fromHex("#FFC642"), material = Enum.Material.Neon, transparency = 0.82, allowDoor = true },
		{ name = "CoreMedallion", group = "core", kind = "cyl", pos = Vector3.new(0, 1.37, 7), size = Vector3.new(3.6, 3.6, 0.1), axis = "Y", color = Color3.fromHex("#C08A1E"), material = Enum.Material.Neon, transparency = 0.5, allowDoor = true },
		{ name = "ConveyorBase", group = "line", kind = "block", pos = Vector3.new(-18.5, 2.17, 0), size = Vector3.new(3.2, 0.7, 24), color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, collide = true, shadow = true },
		{ name = "ConveyorBelt", group = "line", kind = "block", pos = Vector3.new(-18.5, 2.61, 0), size = Vector3.new(2.9, 0.18, 24), color = Color3.fromHex("#232B3C"), material = Enum.Material.SmoothPlastic, shadow = true },
		{ name = "ConveyorLeg_1", group = "line", kind = "block", pos = Vector3.new(-18.5, 1.57, -8), size = Vector3.new(2.6, 0.5, 0.6), color = Color3.fromHex("#161D2C"), material = Enum.Material.Metal, shadow = true },
		{ name = "ConveyorLeg_2", group = "line", kind = "block", pos = Vector3.new(-18.5, 1.57, 0), size = Vector3.new(2.6, 0.5, 0.6), color = Color3.fromHex("#161D2C"), material = Enum.Material.Metal, shadow = true },
		{ name = "ConveyorRoller_01", group = "line", kind = "cyl", pos = Vector3.new(-18.5, 2.95, -9), size = Vector3.new(0.5, 0.5, 3), axis = "X", color = Color3.fromHex("#8E99A8"), material = Enum.Material.Metal, motion = { kind = "spin", amp = 3.6, period = 4, phase = 0, axis = Vector3.new(1, 0, 0) } },
		{ name = "ConveyorRoller_02", group = "line", kind = "cyl", pos = Vector3.new(-18.5, 2.95, -6), size = Vector3.new(0.5, 0.5, 3), axis = "X", color = Color3.fromHex("#8E99A8"), material = Enum.Material.Metal, motion = { kind = "spin", amp = 3.6, period = 4, phase = 0, axis = Vector3.new(1, 0, 0) } },
		{ name = "ConveyorRoller_03", group = "line", kind = "cyl", pos = Vector3.new(-18.5, 2.95, -3), size = Vector3.new(0.5, 0.5, 3), axis = "X", color = Color3.fromHex("#8E99A8"), material = Enum.Material.Metal, motion = { kind = "spin", amp = 3.6, period = 4, phase = 0, axis = Vector3.new(1, 0, 0) } },
		{ name = "ConveyorRoller_04", group = "line", kind = "cyl", pos = Vector3.new(-18.5, 2.95, 0), size = Vector3.new(0.5, 0.5, 3), axis = "X", color = Color3.fromHex("#8E99A8"), material = Enum.Material.Metal, motion = { kind = "spin", amp = 3.6, period = 4, phase = 0, axis = Vector3.new(1, 0, 0) } },
		{ name = "ConveyorRoller_05", group = "line", kind = "cyl", pos = Vector3.new(-18.5, 2.95, 3), size = Vector3.new(0.5, 0.5, 3), axis = "X", color = Color3.fromHex("#8E99A8"), material = Enum.Material.Metal, motion = { kind = "spin", amp = 3.6, period = 4, phase = 0, axis = Vector3.new(1, 0, 0) } },
		{ name = "PressIngot_1", group = "line", kind = "block", pos = Vector3.new(-18.5, 3.38, 5.75), size = Vector3.new(1.5, 0.36, 0.95), color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true, motion = { kind = "travel", amp = 23, period = 10.2, phase = 0.25, vec = Vector3.new(0, 0, -1) } },
		{ name = "PressIngot_2", group = "line", kind = "block", pos = Vector3.new(-18.5, 3.38, -2), size = Vector3.new(1.5, 0.36, 0.95), color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true, motion = { kind = "travel", amp = 23, period = 10.2, phase = 0.5833, vec = Vector3.new(0, 0, -1) } },
		{ name = "PressIngot_3", group = "line", kind = "block", pos = Vector3.new(-18.5, 3.38, -9.5), size = Vector3.new(1.5, 0.36, 0.95), color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true, motion = { kind = "travel", amp = 23, period = 10.2, phase = 0.9167, vec = Vector3.new(0, 0, -1) } },
		{ name = "PressColumn_L", group = "press", kind = "block", pos = Vector3.new(-19.75, 4.6, 13.25), size = Vector3.new(0.7, 6.6, 0.7), color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, collide = true, shadow = true },
		{ name = "PressColumn_R", group = "press", kind = "block", pos = Vector3.new(-17.25, 4.6, 13.25), size = Vector3.new(0.7, 6.6, 0.7), color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, collide = true, shadow = true },
		{ name = "PressHead", group = "press", kind = "block", pos = Vector3.new(-18.5, 8.2, 13.25), size = Vector3.new(3.4, 0.9, 2), color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true, motion = { kind = "press", amp = 3.4, period = 3.4, phase = 0, vec = Vector3.new(0, -1, 0) } },
		{ name = "PressDie", group = "press", kind = "block", pos = Vector3.new(-18.5, 3.4, 13.25), size = Vector3.new(2.6, 1.6, 1.6), color = Color3.fromHex("#C08A1E"), material = Enum.Material.Metal, shadow = true, motion = { kind = "wave", amp = 0.09, period = 3.4, phase = 0, vec = Vector3.new(0, 1, 0) } },
		{ name = "PressAnvil", group = "press", kind = "block", pos = Vector3.new(-18.5, 2.4, 13.25), size = Vector3.new(3, 0.5, 1.8), color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true },
		{ name = "PressLamp", group = "press", kind = "ball", pos = Vector3.new(-18.5, 9.1, 13.25), size = Vector3.new(0.7, 0.7, 0.7), color = Color3.fromHex("#FF5A4E"), material = Enum.Material.Neon, pulse = 0.35, motion = { kind = "blink", amp = 0.25, period = 3.4, phase = 0 } },
		{ name = "PressPlate", group = "press", kind = "block", pos = Vector3.new(-18.5, 9.9, 13), size = Vector3.new(2.4, 0.8, 0.16), color = Color3.fromHex("#10141F"), material = Enum.Material.SmoothPlastic, shadow = true, text = "ЧЕКАНКА", textColor = Color3.fromHex("#FFC642"), textFace = "Front" },
		{ name = "CounterBody", group = "counter", kind = "block", pos = Vector3.new(-18.5, 2.6, -13.5), size = Vector3.new(3.2, 2.6, 2.8), color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, collide = true, shadow = true },
		{ name = "CounterScreen", group = "counter", kind = "block", pos = Vector3.new(-16.75, 3.9, -13.5), size = Vector3.new(0.16, 1.5, 2.2), color = Color3.fromHex("#0C1A22"), material = Enum.Material.SmoothPlastic, shadow = true, text = "1 250\nМОНЕТ", textColor = Color3.fromHex("#FFC642"), textFace = "Right" },
		{ name = "CounterFunnel", group = "counter", kind = "cyl", pos = Vector3.new(-18.5, 4.3, -13.5), size = Vector3.new(2.4, 2.4, 1), axis = "Y", color = Color3.fromHex("#C08A1E"), material = Enum.Material.Metal, shadow = true },
		{ name = "CounterVent", group = "counter", kind = "cyl", pos = Vector3.new(-18.5, 4.95, -13.5), size = Vector3.new(1.2, 1.2, 0.4), axis = "Y", color = Color3.fromHex("#8E99A8"), material = Enum.Material.Metal, shadow = true },
		{ name = "PipeRiser", group = "pipe", kind = "cyl", pos = Vector3.new(-18.5, 9.7, -13.5), size = Vector3.new(0.8, 0.8, 8.8), axis = "Y", color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true },
		{ name = "PipeElbowA", group = "pipe", kind = "cyl", pos = Vector3.new(-18.5, 13.2, -13.5), size = Vector3.new(0.8, 0.8, 1.4), axis = "Z", color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true },
		{ name = "PipeRun", group = "pipe", kind = "cyl", pos = Vector3.new(-18.5, 13.2, 1), size = Vector3.new(0.8, 0.8, 29), axis = "Z", color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true },
		{ name = "PipeElbowB", group = "pipe", kind = "cyl", pos = Vector3.new(-9.25, 13.2, 15), size = Vector3.new(0.8, 0.8, 1.4), axis = "X", color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true },
		{ name = "PipeCross", group = "pipe", kind = "cyl", pos = Vector3.new(-9.25, 13.2, 15), size = Vector3.new(0.8, 0.8, 19.2), axis = "X", color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true },
		{ name = "PipeDown", group = "pipe", kind = "cyl", pos = Vector3.new(0, 13.05, 15), size = Vector3.new(0.8, 0.8, 2.1), axis = "Y", color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true },
		{ name = "PipeFunnel", group = "pipe", kind = "cyl", pos = Vector3.new(0, 11.5, 15), size = Vector3.new(2, 2, 1), axis = "Y", color = Color3.fromHex("#C08A1E"), material = Enum.Material.Metal, shadow = true },
		{ name = "PipeHanger_m8p7", group = "pipe", kind = "beam", pos = Vector3.new(-18.5, 15.3, -8.75), to = Vector3.new(-18.5, 13.6, -8.75), size = Vector3.new(0.16, 0.16, 0), color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal },
		{ name = "PipeHanger_8p7", group = "pipe", kind = "beam", pos = Vector3.new(-18.5, 15.3, 8.75), to = Vector3.new(-18.5, 13.6, 8.75), size = Vector3.new(0.16, 0.16, 0), color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal },
		{ name = "GaugeCase", group = "gauge", kind = "cyl", pos = Vector3.new(21.5, 8, 11), size = Vector3.new(4.6, 4.6, 0.6), axis = "X", color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, shadow = true },
		{ name = "GaugeFace", group = "gauge", kind = "cyl", pos = Vector3.new(21.25, 8, 11), size = Vector3.new(3.9, 3.9, 0.14), axis = "X", color = Color3.fromHex("#0E1420"), material = Enum.Material.SmoothPlastic, shadow = true },
		{ name = "GaugeNeedle", group = "gauge", kind = "beam", pos = Vector3.new(21, 8, 11), to = Vector3.new(21, 9.6, 10.25), size = Vector3.new(0.16, 0.16, 0), color = Color3.fromHex("#FF5A4E"), material = Enum.Material.Neon, motion = { kind = "sway", amp = 32, period = 7, phase = 0.12, pivot = Vector3.new(21, 8, 11), axis = Vector3.new(1, 0, 0) } },
		{ name = "GaugeHub", group = "gauge", kind = "cyl", pos = Vector3.new(21, 8, 11), size = Vector3.new(0.6, 0.6, 0.2), axis = "X", color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal },
		{ name = "GaugeTick_1", group = "gauge", kind = "ball", pos = Vector3.new(21, 9.4722, 10.25), size = Vector3.new(0.22, 0.22, 0.22), color = Color3.fromHex("#FFC642"), material = Enum.Material.Neon },
		{ name = "GaugeTick_2", group = "gauge", kind = "ball", pos = Vector3.new(21, 8, 9.25), size = Vector3.new(0.22, 0.22, 0.22), color = Color3.fromHex("#FFC642"), material = Enum.Material.Neon },
		{ name = "GaugePlate", group = "gauge", kind = "block", pos = Vector3.new(21.25, 11.2, 11), size = Vector3.new(0.2, 1, 3), color = Color3.fromHex("#10141F"), material = Enum.Material.SmoothPlastic, shadow = true, text = "0 · 5 · MAX", textColor = Color3.fromHex("#FFC642"), textFace = "Left" },
		{ name = "BoostBody", group = "boost", kind = "block", pos = Vector3.new(19.5, 2.4, -8), size = Vector3.new(2.4, 2.2, 2.2), color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, collide = true, shadow = true },
		{ name = "BoostScreen", group = "boost", kind = "block", pos = Vector3.new(18.25, 3.4, -8), size = Vector3.new(0.14, 1.4, 1.8), color = Color3.fromHex("#0C1A22"), material = Enum.Material.SmoothPlastic, shadow = true, text = "+5%  +10%\n+20%", textColor = Color3.fromHex("#FFC642"), textFace = "Left" },
		{ name = "BoostMast", group = "boost", kind = "cyl", pos = Vector3.new(19.5, 4.4, -8), size = Vector3.new(0.3, 0.3, 2.2), axis = "Y", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true },
		{ name = "BoostBeacon", group = "boost", kind = "ball", pos = Vector3.new(19.5, 5.7, -8), size = Vector3.new(0.6, 0.6, 0.6), color = Color3.fromHex("#FFC642"), material = Enum.Material.Neon, pulse = 0.25, motion = { kind = "blink", amp = 0.35, period = 1.8, phase = 0 } },
		{ name = "BoostButton_1", group = "boost", kind = "ball", pos = Vector3.new(18.25, 2.1, -8.5), size = Vector3.new(0.3, 0.3, 0.3), color = Color3.fromHex("#FFC642"), material = Enum.Material.Neon },
		{ name = "BoostButton_2", group = "boost", kind = "ball", pos = Vector3.new(18.25, 2.1, -8), size = Vector3.new(0.3, 0.3, 0.3), color = Color3.fromHex("#FFC642"), material = Enum.Material.Neon },
		{ name = "GuardPedestal", group = "guard", kind = "block", pos = Vector3.new(21, 1.82, 5.5), size = Vector3.new(1.4, 1, 1.4), color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, collide = true, shadow = true },
		{ name = "GuardPost", group = "guard", kind = "cyl", pos = Vector3.new(21, 4.05, 5.5), size = Vector3.new(0.5, 0.5, 3.4), axis = "Y", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true },
		{ name = "GuardLamp", group = "guard", kind = "ball", pos = Vector3.new(21, 6.3, 5.5), size = Vector3.new(0.7, 0.7, 0.7), color = Color3.fromHex("#5BE39B"), material = Enum.Material.Neon, pulse = 0.2, motion = { kind = "blink", amp = 0.45, period = 2.6, phase = 0 } },
		{ name = "GuardLever", group = "guard", kind = "block", pos = Vector3.new(20.9, 5, 4.4), size = Vector3.new(0.35, 0.35, 1.4), color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true, dynamic = true },
		{ name = "GuardPlate", group = "guard", kind = "block", pos = Vector3.new(20.5, 4.6, 5.5), size = Vector3.new(0.16, 0.6, 1.6), color = Color3.fromHex("#10141F"), material = Enum.Material.SmoothPlastic, shadow = true, text = "ПОСТ ОХРАНЫ", textColor = Color3.fromHex("#FFC642"), textFace = "Left" },
		{ name = "TrophyPedestal_1", group = "trophy", kind = "block", pos = Vector3.new(15, 2, -14.5), size = Vector3.new(2.4, 1.4, 2.4), color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, shadow = true },
		{ name = "TrophyCup_1", group = "trophy", kind = "cyl", pos = Vector3.new(15, 3.2, -14.5), size = Vector3.new(1.1, 1.1, 0.9), axis = "Y", color = Color3.fromHex("#B87333"), material = Enum.Material.Metal, shadow = true, pulse = 0.1 },
		{ name = "TrophyGlow_1", group = "trophy", kind = "cyl", pos = Vector3.new(15, 1.36, -14.5), size = Vector3.new(2.8, 2.8, 0.08), axis = "Y", color = Color3.fromHex("#B87333"), material = Enum.Material.Neon, transparency = 0.55, allowDoor = true },
		{ name = "TrophyPedestal_2", group = "trophy", kind = "block", pos = Vector3.new(17.75, 2, -14.5), size = Vector3.new(2.4, 1.4, 2.4), color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, shadow = true },
		{ name = "TrophyCup_2", group = "trophy", kind = "cyl", pos = Vector3.new(17.75, 3.2, -14.5), size = Vector3.new(1.1, 1.1, 0.9), axis = "Y", color = Color3.fromHex("#C8D0DA"), material = Enum.Material.Metal, shadow = true, pulse = 0.1 },
		{ name = "TrophyGlow_2", group = "trophy", kind = "cyl", pos = Vector3.new(17.75, 1.36, -14.5), size = Vector3.new(2.8, 2.8, 0.08), axis = "Y", color = Color3.fromHex("#C8D0DA"), material = Enum.Material.Neon, transparency = 0.55, allowDoor = true },
		{ name = "TrophyPedestal_3", group = "trophy", kind = "block", pos = Vector3.new(20.5, 2, -14.5), size = Vector3.new(2.4, 1.4, 2.4), color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, shadow = true },
		{ name = "TrophyCup_3", group = "trophy", kind = "cyl", pos = Vector3.new(20.5, 3.2, -14.5), size = Vector3.new(1.1, 1.1, 0.9), axis = "Y", color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true, pulse = 0.1 },
		{ name = "TrophyGlow_3", group = "trophy", kind = "cyl", pos = Vector3.new(20.5, 1.36, -14.5), size = Vector3.new(2.8, 2.8, 0.08), axis = "Y", color = Color3.fromHex("#FFC642"), material = Enum.Material.Neon, transparency = 0.55, allowDoor = true },
		{ name = "RankBoard", group = "board", kind = "block", pos = Vector3.new(-13.5, 9.5, 15.75), size = Vector3.new(7.4, 4.6, 0.2), color = Color3.fromHex("#10141F"), material = Enum.Material.SmoothPlastic, shadow = true, text = "РЕЙТИНГ ФАБРИК\n1. —\n2. —\n3. —", textColor = Color3.fromHex("#FFC642"), textFace = "Front" },
		{ name = "PromBase", group = "floor", kind = "block", pos = Vector3.new(0, 1.33, -5.45), size = Vector3.new(7.2, 0.02, 21.3), color = Color3.fromHex("#3B2C1E"), material = Enum.Material.Marble, allowDoor = true },
		{ name = "PromRail_L", group = "floor", kind = "block", pos = Vector3.new(-3.75, 1.365, -5.45), size = Vector3.new(0.5, 0.05, 21.3), color = Color3.fromHex("#FFC642"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromRail_R", group = "floor", kind = "block", pos = Vector3.new(3.75, 1.365, -5.45), size = Vector3.new(0.5, 0.05, 21.3), color = Color3.fromHex("#FFC642"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromInner_L", group = "floor", kind = "block", pos = Vector3.new(-2.45, 1.355, -5.45), size = Vector3.new(0.14, 0.03, 20.4), color = Color3.fromHex("#FFE3A8"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromInner_R", group = "floor", kind = "block", pos = Vector3.new(2.45, 1.355, -5.45), size = Vector3.new(0.14, 0.03, 20.4), color = Color3.fromHex("#FFE3A8"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromCapStart", group = "floor", kind = "block", pos = Vector3.new(0, 1.365, -15.875), size = Vector3.new(8, 0.05, 0.45), color = Color3.fromHex("#FFC642"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromCapEnd", group = "floor", kind = "block", pos = Vector3.new(0, 1.365, 4.975), size = Vector3.new(8, 0.05, 0.45), color = Color3.fromHex("#FFC642"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromDash_1", group = "floor", kind = "block", pos = Vector3.new(0, 1.36, -13.9), size = Vector3.new(0.3, 0.04, 2.2), color = Color3.fromHex("#FFC642"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromDash_2", group = "floor", kind = "block", pos = Vector3.new(0, 1.36, -9.675), size = Vector3.new(0.3, 0.04, 2.2), color = Color3.fromHex("#FFC642"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromDash_3", group = "floor", kind = "block", pos = Vector3.new(0, 1.36, -5.45), size = Vector3.new(0.3, 0.04, 2.2), color = Color3.fromHex("#FFC642"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromDash_4", group = "floor", kind = "block", pos = Vector3.new(0, 1.36, -1.225), size = Vector3.new(0.3, 0.04, 2.2), color = Color3.fromHex("#FFC642"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromDash_5", group = "floor", kind = "block", pos = Vector3.new(0, 1.36, 3), size = Vector3.new(0.3, 0.04, 2.2), color = Color3.fromHex("#FFC642"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "CableTrayW", group = "cable", kind = "block", pos = Vector3.new(-21.5, 14.8, 0), size = Vector3.new(0.5, 0.4, 30), color = Color3.fromHex("#161D2C"), material = Enum.Material.Metal, shadow = true },
		{ name = "CableTrayE", group = "cable", kind = "block", pos = Vector3.new(21.5, 14.8, 0), size = Vector3.new(0.5, 0.4, 30), color = Color3.fromHex("#161D2C"), material = Enum.Material.Metal, shadow = true },
		{ name = "CableTrayGlowW", group = "cable", kind = "block", pos = Vector3.new(-21.5, 14.55, 0), size = Vector3.new(0.3, 0.12, 29), color = Color3.fromHex("#FFC642"), material = Enum.Material.Neon },
		{ name = "CableTrayGlowE", group = "cable", kind = "block", pos = Vector3.new(21.5, 14.55, 0), size = Vector3.new(0.3, 0.12, 29), color = Color3.fromHex("#FFC642"), material = Enum.Material.Neon },
		{ name = "MoneyPendant_1_Rod", group = "pendant", kind = "cyl", pos = Vector3.new(-10.5, 14.62, -10.5), size = Vector3.new(0.18, 0.18, 3.4), axis = "Y", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true, mount = "ceiling" },
		{ name = "MoneyPendant_1_Shade", group = "pendant", kind = "cyl", pos = Vector3.new(-10.5, 12.52, -10.5), size = Vector3.new(3, 3, 0.8), axis = "Y", color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true, mount = "ceiling" },
		{ name = "MoneyPendant_1_Glow", group = "pendant", kind = "cyl", pos = Vector3.new(-10.5, 12, -10.5), size = Vector3.new(2.3, 2.3, 0.14), axis = "Y", color = Color3.fromHex("#FFC642"), material = Enum.Material.Neon, mount = "ceiling" },
		{ name = "MoneyPendant_2_Rod", group = "pendant", kind = "cyl", pos = Vector3.new(10.5, 14.62, -10.5), size = Vector3.new(0.18, 0.18, 3.4), axis = "Y", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true, mount = "ceiling" },
		{ name = "MoneyPendant_2_Shade", group = "pendant", kind = "cyl", pos = Vector3.new(10.5, 12.52, -10.5), size = Vector3.new(3, 3, 0.8), axis = "Y", color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true, mount = "ceiling" },
		{ name = "MoneyPendant_2_Glow", group = "pendant", kind = "cyl", pos = Vector3.new(10.5, 12, -10.5), size = Vector3.new(2.3, 2.3, 0.14), axis = "Y", color = Color3.fromHex("#FFC642"), material = Enum.Material.Neon, mount = "ceiling" },
		{ name = "MoneyPendant_3_Rod", group = "pendant", kind = "cyl", pos = Vector3.new(-10.5, 14.62, 3.5), size = Vector3.new(0.18, 0.18, 3.4), axis = "Y", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true, mount = "ceiling" },
		{ name = "MoneyPendant_3_Shade", group = "pendant", kind = "cyl", pos = Vector3.new(-10.5, 12.52, 3.5), size = Vector3.new(3, 3, 0.8), axis = "Y", color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true, mount = "ceiling" },
		{ name = "MoneyPendant_3_Glow", group = "pendant", kind = "cyl", pos = Vector3.new(-10.5, 12, 3.5), size = Vector3.new(2.3, 2.3, 0.14), axis = "Y", color = Color3.fromHex("#FFC642"), material = Enum.Material.Neon, mount = "ceiling" },
		{ name = "MoneyPendant_4_Rod", group = "pendant", kind = "cyl", pos = Vector3.new(10.5, 14.62, 3.5), size = Vector3.new(0.18, 0.18, 3.4), axis = "Y", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true, mount = "ceiling" },
		{ name = "MoneyPendant_4_Shade", group = "pendant", kind = "cyl", pos = Vector3.new(10.5, 12.52, 3.5), size = Vector3.new(3, 3, 0.8), axis = "Y", color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true, mount = "ceiling" },
		{ name = "MoneyPendant_4_Glow", group = "pendant", kind = "cyl", pos = Vector3.new(10.5, 12, 3.5), size = Vector3.new(2.3, 2.3, 0.14), axis = "Y", color = Color3.fromHex("#FFC642"), material = Enum.Material.Neon, mount = "ceiling" },
		{ name = "MoneyTellerFront", group = "teller", kind = "block", pos = Vector3.new(15.5, 2.32, 0), size = Vector3.new(0.4, 2, 7), color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, collide = true, shadow = true },
		{ name = "MoneyTellerTop", group = "teller", kind = "block", pos = Vector3.new(17, 3.44, 0), size = Vector3.new(3.2, 0.24, 7.4), color = Color3.fromHex("#2E3A52"), material = Enum.Material.Marble, collide = true, shadow = true },
		{ name = "MoneyTellerSide_L", group = "teller", kind = "block", pos = Vector3.new(17, 2.32, -3.5), size = Vector3.new(3.2, 2, 0.4), color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, shadow = true },
		{ name = "MoneyTellerSide_R", group = "teller", kind = "block", pos = Vector3.new(17, 2.32, 3.5), size = Vector3.new(3.2, 2, 0.4), color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, shadow = true },
		{ name = "MoneyTellerGlow", group = "teller", kind = "block", pos = Vector3.new(15.25, 3.22, 0), size = Vector3.new(0.12, 0.16, 6.6), color = Color3.fromHex("#FFC642"), material = Enum.Material.Neon },
		{ name = "MoneyTellerMonitor", group = "teller", kind = "block", pos = Vector3.new(18.25, 4.62, -1.5), size = Vector3.new(0.16, 1.5, 2), color = Color3.fromHex("#0C1A22"), material = Enum.Material.SmoothPlastic, shadow = true, text = "БАЛАНС\n12 480", textColor = Color3.fromHex("#FFC642"), textFace = "Left" },
		{ name = "MoneyTellerMonitorStand", group = "teller", kind = "block", pos = Vector3.new(18.25, 3.77, -1.5), size = Vector3.new(0.5, 0.5, 0.9), color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true },
		{ name = "MoneyTellerBell", group = "teller", kind = "cyl", pos = Vector3.new(16.5, 3.94, 1.5), size = Vector3.new(0.6, 0.6, 0.4), axis = "Y", color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true },
		{ name = "MoneyTellerCoins", group = "teller", kind = "cyl", pos = Vector3.new(16.5, 3.81, 2.5), size = Vector3.new(1.1, 1.1, 0.5), axis = "Y", color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true },
		{ name = "MoneySofaBase", group = "lounge", kind = "block", pos = Vector3.new(-6, 1.67, 6), size = Vector3.new(2.6, 0.7, 5.4), color = Color3.fromHex("#20293C"), material = Enum.Material.SmoothPlastic, collide = true, shadow = true },
		{ name = "MoneySofaSeat", group = "lounge", kind = "block", pos = Vector3.new(-6, 2.17, 6), size = Vector3.new(2.2, 0.3, 4.8), color = Color3.fromHex("#161D2C"), material = Enum.Material.Fabric, shadow = true },
		{ name = "MoneySofaBack", group = "lounge", kind = "block", pos = Vector3.new(-7, 2.67, 6), size = Vector3.new(0.5, 2.4, 5.4), color = Color3.fromHex("#C08A1E"), material = Enum.Material.Fabric, shadow = true },
		{ name = "MoneySofaArm_L", group = "lounge", kind = "block", pos = Vector3.new(-6, 2.42, 3.5), size = Vector3.new(2.6, 1.6, 0.5), color = Color3.fromHex("#20293C"), material = Enum.Material.SmoothPlastic, shadow = true },
		{ name = "MoneySofaArm_R", group = "lounge", kind = "block", pos = Vector3.new(-6, 2.42, 8.5), size = Vector3.new(2.6, 1.6, 0.5), color = Color3.fromHex("#20293C"), material = Enum.Material.SmoothPlastic, shadow = true },
		{ name = "MoneyCushion_1", group = "lounge", kind = "block", pos = Vector3.new(-6.25, 2.52, 4.5), size = Vector3.new(1.6, 0.5, 1.4), color = Color3.fromHex("#FFC642"), material = Enum.Material.Fabric, shadow = true },
		{ name = "MoneyTableTop", group = "lounge", kind = "block", pos = Vector3.new(-6, 2.14, 11.25), size = Vector3.new(2.2, 0.16, 1.8), color = Color3.fromHex("#2E3A52"), material = Enum.Material.Marble, shadow = true },
		{ name = "MoneyTableLeg", group = "lounge", kind = "block", pos = Vector3.new(-6, 1.7, 11.25), size = Vector3.new(0.6, 0.76, 0.6), color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true },
		{ name = "MoneyTableLamp", group = "lounge", kind = "cyl", pos = Vector3.new(-6, 2.42, 11.25), size = Vector3.new(0.7, 0.7, 0.3), axis = "Y", color = Color3.fromHex("#FFC642"), material = Enum.Material.Neon },
		{ name = "MoneyPalm_A_Pot", group = "plant", kind = "cyl", pos = Vector3.new(15, 2.12, 8), size = Vector3.new(1.8, 1.8, 1.6), axis = "Y", color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, collide = true, shadow = true },
		{ name = "MoneyPalm_A_Trunk", group = "plant", kind = "cyl", pos = Vector3.new(15, 3.52, 8), size = Vector3.new(0.4, 0.4, 1.2), axis = "Y", color = Color3.fromHex("#4A5261"), material = Enum.Material.Wood, shadow = true },
		{ name = "MoneyPalm_A_Leaf_A", group = "plant", kind = "beam", pos = Vector3.new(15, 4.02, 8), to = Vector3.new(13.5, 5.32, 7), size = Vector3.new(0.5, 0.16, 0), color = Color3.fromHex("#3E7A3A"), material = Enum.Material.Grass },
		{ name = "MoneyPalm_B_Pot", group = "plant", kind = "cyl", pos = Vector3.new(-15, 2.12, 8), size = Vector3.new(1.8, 1.8, 1.6), axis = "Y", color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, collide = true, shadow = true },
		{ name = "MoneyPalm_B_Trunk", group = "plant", kind = "cyl", pos = Vector3.new(-15, 3.52, 8), size = Vector3.new(0.4, 0.4, 1.2), axis = "Y", color = Color3.fromHex("#4A5261"), material = Enum.Material.Wood, shadow = true },
		{ name = "MoneyPalm_B_Leaf_A", group = "plant", kind = "beam", pos = Vector3.new(-15, 4.02, 8), to = Vector3.new(-16.5, 5.32, 7), size = Vector3.new(0.5, 0.16, 0), color = Color3.fromHex("#3E7A3A"), material = Enum.Material.Grass },
		{ name = "MoneyBullionBack", group = "bullion", kind = "block", pos = Vector3.new(6, 6.6, 16), size = Vector3.new(6.4, 4.6, 0.24), color = Color3.fromHex("#10141F"), material = Enum.Material.SmoothPlastic, shadow = true },
		{ name = "MoneyBullionShelf_1", group = "bullion", kind = "block", pos = Vector3.new(6, 5, 15.5), size = Vector3.new(6, 0.18, 1), color = Color3.fromHex("#C08A1E"), material = Enum.Material.Metal, shadow = true },
		{ name = "MoneyBullionBar_1_1", group = "bullion", kind = "block", pos = Vector3.new(4.5, 5.45, 15.5), size = Vector3.new(1.3, 0.55, 0.8), color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true, motion = { kind = "travel", amp = 2, period = 6, phase = 0, vec = Vector3.new(1, 0, 0) } },
		{ name = "MoneyBullionBar_1_2", group = "bullion", kind = "block", pos = Vector3.new(7, 5.45, 15.5), size = Vector3.new(1.3, 0.55, 0.8), color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true, motion = { kind = "travel", amp = 2, period = 6, phase = 0.25, vec = Vector3.new(1, 0, 0) } },
		{ name = "MoneyFxBoard", group = "fx", kind = "block", pos = Vector3.new(13.5, 10.4, 16), size = Vector3.new(6.6, 4, 0.24), color = Color3.fromHex("#10141F"), material = Enum.Material.SmoothPlastic, shadow = true, text = "КУРС ВАЛЮТ\n₿ 120 000\n₽ 90 000\n¥ 45 000", textColor = Color3.fromHex("#FFC642"), textFace = "Front" },
		{ name = "MoneyFxFrame", group = "fx", kind = "block", pos = Vector3.new(13.5, 10.4, 15.75), size = Vector3.new(7.2, 4.6, 0.16), color = Color3.fromHex("#C08A1E"), material = Enum.Material.Metal, shadow = true },
		{ name = "MoneyHangingSign", group = "sign", kind = "block", pos = Vector3.new(0, 11.6, 0), size = Vector3.new(7, 1.4, 0.3), color = Color3.fromHex("#10141F"), material = Enum.Material.SmoothPlastic, shadow = true, text = "БАНК", textColor = Color3.fromHex("#FFC642"), textFace = "Front", mount = "ceiling" },
		{ name = "MoneyHangingRod_1", group = "sign", kind = "cyl", pos = Vector3.new(-2.5, 14.24, 0), size = Vector3.new(0.16, 0.16, 3.88), axis = "Y", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true, mount = "ceiling" },
		{ name = "MoneyHangingRod_2", group = "sign", kind = "cyl", pos = Vector3.new(2.5, 14.24, 0), size = Vector3.new(0.16, 0.16, 3.88), axis = "Y", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true, mount = "ceiling" },
		{ name = "MoneySafeBody", group = "safe", kind = "block", pos = Vector3.new(18.5, 2.92, 15), size = Vector3.new(2.8, 3.2, 2.2), color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, collide = true, shadow = true },
		{ name = "MoneySafeDoor", group = "safe", kind = "block", pos = Vector3.new(18.5, 2.82, 13.75), size = Vector3.new(2.4, 2.8, 0.2), color = Color3.fromHex("#8E99A8"), material = Enum.Material.Metal, shadow = true },
		{ name = "MoneySafeDial", group = "safe", kind = "cyl", pos = Vector3.new(17.5, 3.02, 13.75), size = Vector3.new(0.8, 0.8, 0.24), axis = "Z", color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true },
		{ name = "MoneySafeHandle", group = "safe", kind = "beam", pos = Vector3.new(19.25, 2.22, 13.75), to = Vector3.new(19.25, 3.42, 13.75), size = Vector3.new(0.18, 0.18, 0), color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true },
		{ name = "MoneyCrate", group = "crate", kind = "block", pos = Vector3.new(16, 2.12, -10.5), size = Vector3.new(2.6, 1.6, 2.2), color = Color3.fromHex("#20293C"), material = Enum.Material.Wood, collide = true, shadow = true },
		{ name = "MoneyCrateBundle_1", group = "crate", kind = "block", pos = Vector3.new(15.25, 3.22, -10.5), size = Vector3.new(0.7, 0.6, 1.4), color = Color3.fromHex("#FFC642"), material = Enum.Material.SmoothPlastic, shadow = true },
		{ name = "MoneyOperatorChair_Base", group = "chair", kind = "cyl", pos = Vector3.new(-15.5, 1.4, -13.5), size = Vector3.new(1.4, 1.4, 0.16), axis = "Y", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true },
		{ name = "MoneyOperatorChair_Post", group = "chair", kind = "cyl", pos = Vector3.new(-15.5, 1.79, -13.5), size = Vector3.new(0.3, 0.3, 0.94), axis = "Y", color = Color3.fromHex("#8E99A8"), material = Enum.Material.Metal, shadow = true },
		{ name = "MoneyOperatorChair_Seat", group = "chair", kind = "block", pos = Vector3.new(-15.5, 2.37, -13.5), size = Vector3.new(1.4, 0.22, 1.4), color = Color3.fromHex("#20293C"), material = Enum.Material.SmoothPlastic, shadow = true },
		{ name = "MoneyOperatorChair_Back", group = "chair", kind = "block", pos = Vector3.new(-15.5, 3.07, -14.25), size = Vector3.new(1.4, 1.4, 0.2), color = Color3.fromHex("#C08A1E"), material = Enum.Material.SmoothPlastic, shadow = true },
		},
		-- Аннекс-хранилище за правой стеной цеха. Створка круглая,
		-- openAngle — ЗНАКОВЫЙ угол: «+» = уходит в аннекс (+X),
		-- «−» = уходит в зал цеха (−X). Здесь +105°: петля стоит
		-- на краю проёма со стороны −Z, аннекс — за стеной (+X).
		-- Проём стоит в середине правой стены цеха (doorZ = 0),
		-- аннекс симметричен относительно оси цеха: крыло-хранилище
		-- посажено по центру, а не висит на дальнем углу.
		vault = {
			wallX = 22.6,
			holeR = 3.8,
			holeY = 5.12,
			doorZ = 0,
			leafR = 4.2,
			leafT = 0.5,
			leafX = 23.25,
			hingeZ = -4.55,
			openAngle = 105,
			annexX0 = 23,
			annexX1 = 47,
			annexZ0 = -8.3,
			annexZ1 = 8.3,
			ceilY = 13,
			gaugeX = 40,
			gaugeY = 7.4,
			gaugeZ = 7.1,
			leverX = 20.9,
			leverY = 5,
			leverZ = 5.1,
		},
		vaultProps = {
		{ name = "VaultDoorLeaf", group = "door", kind = "cyl", pos = Vector3.new(23.25, 5.12, 0), size = Vector3.new(8.4, 8.4, 0.5), axis = "X", color = Color3.fromHex("#39445A"), material = Enum.Material.Metal, collide = true, shadow = true, dynamic = true },
		{ name = "VaultDoorFace", group = "door", kind = "cyl", pos = Vector3.new(22.95, 5.12, 0), size = Vector3.new(7.4, 7.4, 0.12), axis = "X", color = Color3.fromHex("#232B3D"), material = Enum.Material.Metal, shadow = true, dynamic = true },
		{ name = "VaultBolt_01", group = "door", kind = "ball", pos = Vector3.new(22.86, 7.0009, 2.5889), size = Vector3.new(0.34, 0.34, 0.34), color = Color3.fromHex("#F2DC9A"), material = Enum.Material.Metal, shadow = true, dynamic = true },
		{ name = "VaultBolt_02", group = "door", kind = "ball", pos = Vector3.new(22.86, 8.1634, -0.9889), size = Vector3.new(0.34, 0.34, 0.34), color = Color3.fromHex("#F2DC9A"), material = Enum.Material.Metal, shadow = true, dynamic = true },
		{ name = "VaultBolt_03", group = "door", kind = "ball", pos = Vector3.new(22.86, 5.12, -3.2), size = Vector3.new(0.34, 0.34, 0.34), color = Color3.fromHex("#F2DC9A"), material = Enum.Material.Metal, shadow = true, dynamic = true },
		{ name = "VaultBolt_04", group = "door", kind = "ball", pos = Vector3.new(22.86, 2.0766, -0.9889), size = Vector3.new(0.34, 0.34, 0.34), color = Color3.fromHex("#F2DC9A"), material = Enum.Material.Metal, shadow = true, dynamic = true },
		{ name = "VaultBolt_05", group = "door", kind = "ball", pos = Vector3.new(22.86, 3.2391, 2.5889), size = Vector3.new(0.34, 0.34, 0.34), color = Color3.fromHex("#F2DC9A"), material = Enum.Material.Metal, shadow = true, dynamic = true },
		{ name = "VaultWheelHub", group = "door", kind = "cyl", pos = Vector3.new(22.66, 5.12, 0), size = Vector3.new(1.5, 1.5, 0.5), axis = "X", color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true, dynamic = true },
		{ name = "VaultWheelRim_01", group = "door", kind = "beam", pos = Vector3.new(22.66, 5.12, 2.7), to = Vector3.new(22.66, 7.0292, 1.9092), size = Vector3.new(0.32, 0.32, 0), color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true, dynamic = true },
		{ name = "VaultWheelRim_02", group = "door", kind = "beam", pos = Vector3.new(22.66, 7.0292, 1.9092), to = Vector3.new(22.66, 7.82, 0), size = Vector3.new(0.32, 0.32, 0), color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true, dynamic = true },
		{ name = "VaultWheelRim_03", group = "door", kind = "beam", pos = Vector3.new(22.66, 7.82, 0), to = Vector3.new(22.66, 7.0292, -1.9092), size = Vector3.new(0.32, 0.32, 0), color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true, dynamic = true },
		{ name = "VaultWheelRim_04", group = "door", kind = "beam", pos = Vector3.new(22.66, 7.0292, -1.9092), to = Vector3.new(22.66, 5.12, -2.7), size = Vector3.new(0.32, 0.32, 0), color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true, dynamic = true },
		{ name = "VaultWheelRim_05", group = "door", kind = "beam", pos = Vector3.new(22.66, 5.12, -2.7), to = Vector3.new(22.66, 3.2108, -1.9092), size = Vector3.new(0.32, 0.32, 0), color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true, dynamic = true },
		{ name = "VaultWheelRim_06", group = "door", kind = "beam", pos = Vector3.new(22.66, 3.2108, -1.9092), to = Vector3.new(22.66, 2.42, 0), size = Vector3.new(0.32, 0.32, 0), color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true, dynamic = true },
		{ name = "VaultWheelRim_07", group = "door", kind = "beam", pos = Vector3.new(22.66, 2.42, 0), to = Vector3.new(22.66, 3.2108, 1.9092), size = Vector3.new(0.32, 0.32, 0), color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true, dynamic = true },
		{ name = "VaultWheelRim_08", group = "door", kind = "beam", pos = Vector3.new(22.66, 3.2108, 1.9092), to = Vector3.new(22.66, 5.12, 2.7), size = Vector3.new(0.32, 0.32, 0), color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true, dynamic = true },
		{ name = "VaultWheelSpoke_1", group = "door", kind = "beam", pos = Vector3.new(22.58, 5.12, 0.75), to = Vector3.new(22.58, 5.12, 2.6), size = Vector3.new(0.3, 0.3, 0), color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true, dynamic = true },
		{ name = "VaultWheelSpoke_2", group = "door", kind = "beam", pos = Vector3.new(22.58, 5.87, 0), to = Vector3.new(22.58, 7.72, 0), size = Vector3.new(0.3, 0.3, 0), color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true, dynamic = true },
		{ name = "VaultWheelSpoke_3", group = "door", kind = "beam", pos = Vector3.new(22.58, 5.12, -0.75), to = Vector3.new(22.58, 5.12, -2.6), size = Vector3.new(0.3, 0.3, 0), color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true, dynamic = true },
		{ name = "VaultWheelSpoke_4", group = "door", kind = "beam", pos = Vector3.new(22.58, 4.37, 0), to = Vector3.new(22.58, 2.52, 0), size = Vector3.new(0.3, 0.3, 0), color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true, dynamic = true },
		{ name = "VaultHingePost", group = "frame", kind = "cyl", pos = Vector3.new(23.25, 5.25, -4.5), size = Vector3.new(0.55, 0.55, 7.9), axis = "Y", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true },
		{ name = "VaultHingeCap", group = "frame", kind = "cyl", pos = Vector3.new(23.25, 9.22, -4.5), size = Vector3.new(0.6, 0.6, 0.4), axis = "Y", color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true },
		{ name = "VaultGaugeFrame", group = "gauge", kind = "cyl", pos = Vector3.new(40, 7.4, 7.25), size = Vector3.new(6.4, 6.4, 0.18), axis = "Z", color = Color3.fromHex("#C08A1E"), material = Enum.Material.Metal, shadow = true },
		{ name = "VaultGaugeDial", group = "gauge", kind = "cyl", pos = Vector3.new(40, 7.4, 7.25), size = Vector3.new(5.5, 5.5, 0.14), axis = "Z", color = Color3.fromHex("#10141F"), material = Enum.Material.SmoothPlastic, shadow = true },
		{ name = "VaultGaugeTick_1", group = "gauge", kind = "block", pos = Vector3.new(40, 10, 7.25), size = Vector3.new(0.55, 0.18, 0.09), color = Color3.fromHex("#8E99A8"), material = Enum.Material.Neon },
		{ name = "VaultGaugeTick_2", group = "gauge", kind = "block", pos = Vector3.new(37.75, 6.05, 7.25), size = Vector3.new(0.55, 0.18, 0.09), color = Color3.fromHex("#8E99A8"), material = Enum.Material.Neon },
		{ name = "VaultGaugeNeedle", group = "gaugeNeedle", kind = "beam", pos = Vector3.new(40, 7.4, 7.03), to = Vector3.new(40, 9.8, 7.03), size = Vector3.new(0.2, 0.2, 0), color = Color3.fromHex("#FF5A4E"), material = Enum.Material.Neon, dynamic = true },
		{ name = "VaultGaugeHub", group = "gaugeNeedle", kind = "cyl", pos = Vector3.new(40, 7.4, 6.98), size = Vector3.new(0.6, 0.6, 0.22), axis = "Z", color = Color3.fromHex("#8E99A8"), material = Enum.Material.Metal, shadow = true, dynamic = true },
		{ name = "VaultGoldLayer_1", group = "fillPile", kind = "block", pos = Vector3.new(38.5, 1.67, 0), size = Vector3.new(6.6, 0.7, 5.28), color = Color3.fromHex("#C08A1E"), material = Enum.Material.Metal, shadow = true, reveal = 0 },
		{ name = "VaultGoldLayer_2", group = "fillPile", kind = "block", pos = Vector3.new(38.5, 2.37, 0), size = Vector3.new(5.8, 0.7, 4.64), color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true, reveal = 100 },
		{ name = "VaultGoldLayer_3", group = "fillPile", kind = "block", pos = Vector3.new(38.5, 3.07, 0), size = Vector3.new(5, 0.7, 4), color = Color3.fromHex("#C08A1E"), material = Enum.Material.Metal, shadow = true, reveal = 500 },
		{ name = "VaultGoldLayer_4", group = "fillPile", kind = "block", pos = Vector3.new(38.5, 3.77, 0), size = Vector3.new(4.2, 0.7, 3.36), color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true, reveal = 2000 },
		{ name = "VaultGoldLayer_5", group = "fillPile", kind = "block", pos = Vector3.new(38.5, 4.47, 0), size = Vector3.new(3.4, 0.7, 2.72), color = Color3.fromHex("#C08A1E"), material = Enum.Material.Metal, shadow = true, reveal = 8000 },
		{ name = "VaultGoldLayer_6", group = "fillPile", kind = "block", pos = Vector3.new(38.5, 5.17, 0), size = Vector3.new(2.6, 0.7, 2.08), color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true, reveal = 30000 },
		{ name = "VaultCartTub_1", group = "fillCart1", kind = "block", pos = Vector3.new(34, 2.27, -5.75), size = Vector3.new(2.8, 1.2, 2), color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, collide = true, shadow = true, reveal = 8000 },
		{ name = "VaultCartLoad_1", group = "fillCart1", kind = "block", pos = Vector3.new(34, 3.12, -5.75), size = Vector3.new(2.2, 0.5, 1.4), color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true, reveal = 8000 },
		{ name = "VaultCartWheel_1_1", group = "fillCart1", kind = "cyl", pos = Vector3.new(33, 1.62, -6.5), size = Vector3.new(0.6, 0.6, 0.3), axis = "X", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true, reveal = 8000 },
		{ name = "VaultCartWheel_1_2", group = "fillCart1", kind = "cyl", pos = Vector3.new(35, 1.62, -6.5), size = Vector3.new(0.6, 0.6, 0.3), axis = "X", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true, reveal = 8000 },
		{ name = "VaultCartTub_2", group = "fillCart2", kind = "block", pos = Vector3.new(34, 2.27, 6.25), size = Vector3.new(2.8, 1.2, 2), color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, collide = true, shadow = true, reveal = 30000 },
		{ name = "VaultCartLoad_2", group = "fillCart2", kind = "block", pos = Vector3.new(34, 3.12, 6.25), size = Vector3.new(2.2, 0.5, 1.4), color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true, reveal = 30000 },
		{ name = "VaultCartWheel_2_1", group = "fillCart2", kind = "cyl", pos = Vector3.new(33, 1.62, 5.5), size = Vector3.new(0.6, 0.6, 0.3), axis = "X", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true, reveal = 30000 },
		{ name = "VaultCartWheel_2_2", group = "fillCart2", kind = "cyl", pos = Vector3.new(35, 1.62, 5.5), size = Vector3.new(0.6, 0.6, 0.3), axis = "X", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true, reveal = 30000 },
		{ name = "VaultCartTub_3", group = "fillCart3", kind = "block", pos = Vector3.new(44.5, 2.27, 0), size = Vector3.new(2.8, 1.2, 2), color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, collide = true, shadow = true, reveal = 100000 },
		{ name = "VaultCartLoad_3", group = "fillCart3", kind = "block", pos = Vector3.new(44.5, 3.12, 0), size = Vector3.new(2.2, 0.5, 1.4), color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true, reveal = 100000 },
		{ name = "VaultCartWheel_3_1", group = "fillCart3", kind = "cyl", pos = Vector3.new(43.5, 1.62, -0.75), size = Vector3.new(0.6, 0.6, 0.3), axis = "X", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true, reveal = 100000 },
		{ name = "VaultCartWheel_3_2", group = "fillCart3", kind = "cyl", pos = Vector3.new(45.75, 1.62, -0.75), size = Vector3.new(0.6, 0.6, 0.3), axis = "X", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true, reveal = 100000 },
		{ name = "VaultBag_1", group = "fillBag1", kind = "ball", pos = Vector3.new(43, 2.07, -6), size = Vector3.new(1.5, 1.5, 1.5), color = Color3.fromHex("#6B5A3A"), material = Enum.Material.Fabric, shadow = true, reveal = 2000 },
		{ name = "VaultBag_2", group = "fillBag2", kind = "ball", pos = Vector3.new(43, 2.07, -3.75), size = Vector3.new(1.5, 1.5, 1.5), color = Color3.fromHex("#6B5A3A"), material = Enum.Material.Fabric, shadow = true, reveal = 8000 },
		{ name = "VaultBag_3", group = "fillBag3", kind = "ball", pos = Vector3.new(37, 2.07, 6.25), size = Vector3.new(1.5, 1.5, 1.5), color = Color3.fromHex("#6B5A3A"), material = Enum.Material.Fabric, shadow = true, reveal = 30000 },
		{ name = "VaultBag_4", group = "fillBag4", kind = "ball", pos = Vector3.new(39.5, 2.07, 6.25), size = Vector3.new(1.5, 1.5, 1.5), color = Color3.fromHex("#6B5A3A"), material = Enum.Material.Fabric, shadow = true, reveal = 100000 },
		{ name = "VaultPack_1", group = "fillPack1", kind = "block", pos = Vector3.new(36.5, 1.545, -6), size = Vector3.new(1.8, 0.45, 1.1), color = Color3.fromHex("#3E8E68"), material = Enum.Material.SmoothPlastic, shadow = true, reveal = 100 },
		{ name = "VaultPack_2", group = "fillPack2", kind = "block", pos = Vector3.new(39.75, 1.545, -6), size = Vector3.new(1.8, 0.45, 1.1), color = Color3.fromHex("#3E8E68"), material = Enum.Material.SmoothPlastic, shadow = true, reveal = 500 },
		{ name = "VaultPack_3", group = "fillPack3", kind = "block", pos = Vector3.new(33.5, 1.545, -2), size = Vector3.new(1.8, 0.45, 1.1), color = Color3.fromHex("#3E8E68"), material = Enum.Material.SmoothPlastic, shadow = true, reveal = 2000 },
		{ name = "VaultPack_4", group = "fillPack4", kind = "block", pos = Vector3.new(33.5, 1.545, 1), size = Vector3.new(1.8, 0.45, 1.1), color = Color3.fromHex("#3E8E68"), material = Enum.Material.SmoothPlastic, shadow = true, reveal = 8000 },
		{ name = "VaultPack_5", group = "fillPack5", kind = "block", pos = Vector3.new(44.5, 1.545, 3), size = Vector3.new(1.8, 0.45, 1.1), color = Color3.fromHex("#3E8E68"), material = Enum.Material.SmoothPlastic, shadow = true, reveal = 30000 },
		{ name = "VaultPack_6", group = "fillPack6", kind = "block", pos = Vector3.new(41.5, 1.545, 6.25), size = Vector3.new(1.8, 0.45, 1.1), color = Color3.fromHex("#3E8E68"), material = Enum.Material.SmoothPlastic, shadow = true, reveal = 100000 },
		{ name = "VaultTower_1_1", group = "fillTower1", kind = "block", pos = Vector3.new(33.75, 1.57, 3), size = Vector3.new(2.6, 0.5, 1.8), color = Color3.fromHex("#3E8E68"), material = Enum.Material.Metal, shadow = true, reveal = 300000 },
		{ name = "VaultTower_1_2", group = "fillTower1", kind = "block", pos = Vector3.new(33.75, 2.07, 3), size = Vector3.new(2.6, 0.5, 1.8), color = Color3.fromHex("#3E8E68"), material = Enum.Material.Metal, shadow = true, reveal = 300000 },
		{ name = "VaultTower_2_1", group = "fillTower2", kind = "block", pos = Vector3.new(38, 1.57, -4.5), size = Vector3.new(2.6, 0.5, 1.8), color = Color3.fromHex("#3E8E68"), material = Enum.Material.Metal, shadow = true, reveal = 1000000 },
		{ name = "VaultTower_2_2", group = "fillTower2", kind = "block", pos = Vector3.new(38, 2.07, -4.5), size = Vector3.new(2.6, 0.5, 1.8), color = Color3.fromHex("#3E8E68"), material = Enum.Material.Metal, shadow = true, reveal = 1000000 },
		{ name = "VaultTower_3_1", group = "fillTower3", kind = "block", pos = Vector3.new(44.5, 1.57, 5), size = Vector3.new(2.6, 0.5, 1.8), color = Color3.fromHex("#3E8E68"), material = Enum.Material.Metal, shadow = true, reveal = 3000000 },
		{ name = "VaultTower_3_2", group = "fillTower3", kind = "block", pos = Vector3.new(44.5, 2.07, 5), size = Vector3.new(2.6, 0.5, 1.8), color = Color3.fromHex("#3E8E68"), material = Enum.Material.Metal, shadow = true, reveal = 3000000 },
		},
	},

	Research = {
		key = "Research",
		offset = Vector3.new(50, 0, 0),
		size   = Vector3.new(46, 15, 34),
		rotY   = 90,
		label  = "ЛАБОРАТОРИЯ",
		signEn = "RESEARCH LAB",
		silhouette = "core",
		accent  = "#35C9F2",
		accent2 = "#1C7FA8",
		wall = "#141D2E",
		slots = {
			{ x = -10.5, z = -11.6 },
			{ x = -10.5, z = -5.8 },
			{ x = -10.5, z = 0 },
			{ x = -10.5, z = 5.8 },
			{ x = -10.5, z = 11.6 },
			{ x = 10.5, z = -11.6 },
			{ x = 10.5, z = -5.8 },
			{ x = 10.5, z = 0 },
			{ x = 10.5, z = 5.8 },
			{ x = 10.5, z = 11.6 },
		},
		aisle = { x0 = -4.5, x1 = 4.5, y0 = 1.32, y1 = 6.4, z0 = -16.12, z1 = 7 },
		props = {
		{ name = "ResearchFlaskSocket", group = "socket", kind = "cyl", pos = Vector3.new(0, 1.36, 11), size = Vector3.new(8, 8, 0.08), axis = "Y", color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, transparency = 0.55 },
		{ name = "ResearchFlaskSocketPlate", group = "socket", kind = "cyl", pos = Vector3.new(0, 1.35, 11), size = Vector3.new(7.2, 7.2, 0.06), axis = "Y", color = Color3.fromHex("#20293C"), material = Enum.Material.Metal },
		{ name = "ResearchFlaskPlinth", group = "flask", kind = "cyl", pos = Vector3.new(0, 1.7, 11), size = Vector3.new(7, 7, 0.6), axis = "Y", color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, collide = true, shadow = true },
		{ name = "ResearchFlaskPlinthRing", group = "flask", kind = "cyl", pos = Vector3.new(0, 2.1, 11), size = Vector3.new(6, 6, 0.2), axis = "Y", color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon },
		{ name = "ResearchFlaskGlass", group = "flask", kind = "ball", pos = Vector3.new(0, 4.7, 11), size = Vector3.new(6.4, 6.4, 6.4), color = Color3.fromHex("#CFE9F5"), material = Enum.Material.Glass, transparency = 0.55 },
		{ name = "ResearchFlaskNeck", group = "flask", kind = "cyl", pos = Vector3.new(0, 8.6, 11), size = Vector3.new(2.4, 2.4, 1.4), axis = "Y", color = Color3.fromHex("#CFE9F5"), material = Enum.Material.Glass, transparency = 0.4 },
		{ name = "ResearchFlaskCollar", group = "flask", kind = "cyl", pos = Vector3.new(0, 9.5, 11), size = Vector3.new(3.2, 3.2, 0.4), axis = "Y", color = Color3.fromHex("#8E99A8"), material = Enum.Material.Metal, shadow = true },
		{ name = "ResearchFlaskCap", group = "flask", kind = "cyl", pos = Vector3.new(0, 10, 11), size = Vector3.new(2, 2, 0.6), axis = "Y", color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon },
		{ name = "ResearchFlaskBand_1_1", group = "flask", kind = "cyl", pos = Vector3.new(2.5, 3, 12), size = Vector3.new(0.44, 0.44, 0.3), axis = "Y", color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true },
		{ name = "ResearchFlaskBand_1_2", group = "flask", kind = "cyl", pos = Vector3.new(-0.25, 3, 13.75), size = Vector3.new(0.44, 0.44, 0.3), axis = "Y", color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true },
		{ name = "ResearchFlaskBand_1_3", group = "flask", kind = "cyl", pos = Vector3.new(-2.75, 3, 11.75), size = Vector3.new(0.44, 0.44, 0.3), axis = "Y", color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true },
		{ name = "ResearchFlaskBand_1_4", group = "flask", kind = "cyl", pos = Vector3.new(-1.5, 3, 8.5), size = Vector3.new(0.44, 0.44, 0.3), axis = "Y", color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true },
		{ name = "ResearchFlaskBand_1_5", group = "flask", kind = "cyl", pos = Vector3.new(1.75, 3, 8.75), size = Vector3.new(0.44, 0.44, 0.3), axis = "Y", color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true },
		{ name = "ResearchFlaskBandGlow_1_1", group = "flask", kind = "cyl", pos = Vector3.new(3, 2.78, 11), size = Vector3.new(0.26, 0.26, 0.12), axis = "Y", color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon },
		{ name = "ResearchFlaskBandGlow_1_2", group = "flask", kind = "cyl", pos = Vector3.new(1, 2.78, 13.75), size = Vector3.new(0.26, 0.26, 0.12), axis = "Y", color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon },
		{ name = "ResearchFlaskBandGlow_1_3", group = "flask", kind = "cyl", pos = Vector3.new(-2.25, 2.78, 12.75), size = Vector3.new(0.26, 0.26, 0.12), axis = "Y", color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon },
		{ name = "ResearchFlaskBandGlow_1_4", group = "flask", kind = "cyl", pos = Vector3.new(-2.25, 2.78, 9.25), size = Vector3.new(0.26, 0.26, 0.12), axis = "Y", color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon },
		{ name = "ResearchFlaskBandGlow_1_5", group = "flask", kind = "cyl", pos = Vector3.new(1, 2.78, 8.25), size = Vector3.new(0.26, 0.26, 0.12), axis = "Y", color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon },
		{ name = "ResearchFlaskBand_2_1", group = "flask", kind = "cyl", pos = Vector3.new(2.75, 6.2, 12), size = Vector3.new(0.44, 0.44, 0.3), axis = "Y", color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true },
		{ name = "ResearchFlaskBand_2_2", group = "flask", kind = "cyl", pos = Vector3.new(-0.25, 6.2, 14), size = Vector3.new(0.44, 0.44, 0.3), axis = "Y", color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true },
		{ name = "ResearchFlaskBand_2_3", group = "flask", kind = "cyl", pos = Vector3.new(-2.75, 6.2, 11.75), size = Vector3.new(0.44, 0.44, 0.3), axis = "Y", color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true },
		{ name = "ResearchFlaskBand_2_4", group = "flask", kind = "cyl", pos = Vector3.new(-1.5, 6.2, 8.5), size = Vector3.new(0.44, 0.44, 0.3), axis = "Y", color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true },
		{ name = "ResearchFlaskBand_2_5", group = "flask", kind = "cyl", pos = Vector3.new(2, 6.2, 8.75), size = Vector3.new(0.44, 0.44, 0.3), axis = "Y", color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true },
		{ name = "ResearchFlaskBandGlow_2_1", group = "flask", kind = "cyl", pos = Vector3.new(3, 5.98, 11), size = Vector3.new(0.26, 0.26, 0.12), axis = "Y", color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon },
		{ name = "ResearchFlaskBandGlow_2_2", group = "flask", kind = "cyl", pos = Vector3.new(1, 5.98, 14), size = Vector3.new(0.26, 0.26, 0.12), axis = "Y", color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon },
		{ name = "ResearchFlaskBandGlow_2_3", group = "flask", kind = "cyl", pos = Vector3.new(-2.5, 5.98, 12.75), size = Vector3.new(0.26, 0.26, 0.12), axis = "Y", color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon },
		{ name = "ResearchFlaskBandGlow_2_4", group = "flask", kind = "cyl", pos = Vector3.new(-2.5, 5.98, 9.25), size = Vector3.new(0.26, 0.26, 0.12), axis = "Y", color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon },
		{ name = "ResearchFlaskBandGlow_2_5", group = "flask", kind = "cyl", pos = Vector3.new(1, 5.98, 8), size = Vector3.new(0.26, 0.26, 0.12), axis = "Y", color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon },
		{ name = "ResearchFlaskRail_1", group = "flask", kind = "cyl", pos = Vector3.new(2.5, 5.35, 13.25), size = Vector3.new(0.34, 0.34, 7.9), axis = "Y", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true },
		{ name = "ResearchFlaskRail_2", group = "flask", kind = "cyl", pos = Vector3.new(-2.5, 5.35, 13.25), size = Vector3.new(0.34, 0.34, 7.9), axis = "Y", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true },
		{ name = "ResearchFlaskRail_3", group = "flask", kind = "cyl", pos = Vector3.new(-2.5, 5.35, 8.75), size = Vector3.new(0.34, 0.34, 7.9), axis = "Y", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true },
		{ name = "ResearchFlaskRail_4", group = "flask", kind = "cyl", pos = Vector3.new(2.5, 5.35, 8.75), size = Vector3.new(0.34, 0.34, 7.9), axis = "Y", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true },
		{ name = "ResearchFlaskArc_L", group = "flask", kind = "cyl", pos = Vector3.new(-4.5, 5.42, 11), size = Vector3.new(0.44, 0.44, 8.2), axis = "Y", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true, motion = { kind = "sway", amp = 2.6, period = 6.2, phase = 0, pivot = Vector3.new(-4.6, 1.32, 11), axis = Vector3.new(0, 0, 1) } },
		{ name = "ResearchFlaskArcGlow_L", group = "flask", kind = "cyl", pos = Vector3.new(-4.5, 5.42, 10.75), size = Vector3.new(0.2, 0.2, 7.4), axis = "Y", color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, motion = { kind = "sway", amp = 2.6, period = 6.2, phase = 0, pivot = Vector3.new(-4.6, 1.32, 11), axis = Vector3.new(0, 0, 1) } },
		{ name = "ResearchFlaskArc_R", group = "flask", kind = "cyl", pos = Vector3.new(4.5, 5.42, 11), size = Vector3.new(0.44, 0.44, 8.2), axis = "Y", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true, motion = { kind = "sway", amp = 2.6, period = 6.2, phase = 0.5, pivot = Vector3.new(4.6, 1.32, 11), axis = Vector3.new(0, 0, 1) } },
		{ name = "ResearchFlaskArcGlow_R", group = "flask", kind = "cyl", pos = Vector3.new(4.5, 5.42, 10.75), size = Vector3.new(0.2, 0.2, 7.4), axis = "Y", color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, motion = { kind = "sway", amp = 2.6, period = 6.2, phase = 0.5, pivot = Vector3.new(4.6, 1.32, 11), axis = Vector3.new(0, 0, 1) } },
		{ name = "ResearchScreen", group = "screen", kind = "block", pos = Vector3.new(-13.5, 10.2, 15.75), size = Vector3.new(10, 4.8, 0.2), color = Color3.fromHex("#0A1420"), material = Enum.Material.SmoothPlastic, shadow = true, text = "RESEARCH LAB\nЗНАНИЙ  0\nПРОГРЕСС  0%", textColor = Color3.fromHex("#35C9F2"), textFace = "Front" },
		{ name = "ResearchProgress", group = "screen", kind = "block", pos = Vector3.new(-13.5, 8.2, 15.6), size = Vector3.new(8.4, 0.4, 0.12), color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, dynamic = true, fill = "X" },
		{ name = "LabWallSign", group = "screen", kind = "block", pos = Vector3.new(0, 14.1, 15.75), size = Vector3.new(21, 2.2, 0.2), color = Color3.fromHex("#0A1420"), material = Enum.Material.SmoothPlastic, shadow = true, text = "ИССЛЕДОВАТЕЛЬСКАЯ ЛАБОРАТОРИЯ", textColor = Color3.fromHex("#35C9F2"), textFace = "Front" },
		{ name = "BenchTop", group = "bench", kind = "block", pos = Vector3.new(-19.5, 2.5, -2), size = Vector3.new(4.4, 0.3, 8), color = Color3.fromHex("#D8E4EE"), material = Enum.Material.Marble, collide = true, shadow = true },
		{ name = "BenchBase", group = "bench", kind = "block", pos = Vector3.new(-19.5, 1.85, -2), size = Vector3.new(4, 1, 7.6), color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, shadow = true },
		{ name = "BenchGlow", group = "bench", kind = "block", pos = Vector3.new(-17, 2.5, -2), size = Vector3.new(0.14, 0.3, 8), color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon },
		{ name = "MicroscopeFoot", group = "bench", kind = "block", pos = Vector3.new(-19.5, 2.8, -4), size = Vector3.new(1.6, 0.3, 1.4), color = Color3.fromHex("#8E99A8"), material = Enum.Material.Metal, shadow = true },
		{ name = "MicroscopeStand", group = "bench", kind = "cyl", pos = Vector3.new(-19.5, 3.9, -4), size = Vector3.new(0.22, 0.22, 2), axis = "Y", color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true },
		{ name = "MicroscopeHead", group = "bench", kind = "cyl", pos = Vector3.new(-19.5, 4.9, -4), size = Vector3.new(0.7, 0.7, 1.5), axis = "X", color = Color3.fromHex("#8E99A8"), material = Enum.Material.Metal, shadow = true },
		{ name = "MicroscopeLens", group = "bench", kind = "ball", pos = Vector3.new(-19.5, 4.5, -4), size = Vector3.new(0.5, 0.5, 0.5), color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, pulse = 0.15 },
		{ name = "TestTube_1", group = "bench", kind = "cyl", pos = Vector3.new(-20, 3.35, 0.5), size = Vector3.new(0.42, 0.42, 1.4), axis = "Y", color = Color3.fromHex("#7DE8FF"), material = Enum.Material.Glass, transparency = 0.25 },
		{ name = "TestTube_2", group = "bench", kind = "cyl", pos = Vector3.new(-19, 3.35, 0.5), size = Vector3.new(0.42, 0.42, 1.4), axis = "Y", color = Color3.fromHex("#A97DF0"), material = Enum.Material.Glass, transparency = 0.25 },
		{ name = "ApiPanel_1", group = "api", kind = "block", pos = Vector3.new(21.5, 5.2, -5), size = Vector3.new(0.3, 2.6, 3.6), color = Color3.fromHex("#0A1420"), material = Enum.Material.SmoothPlastic, shadow = true },
		{ name = "ApiButton_1_1", group = "api", kind = "ball", pos = Vector3.new(21.25, 4.4, -6), size = Vector3.new(0.36, 0.36, 0.36), color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon },
		{ name = "ApiButton_1_2", group = "api", kind = "ball", pos = Vector3.new(21.25, 4.4, -5), size = Vector3.new(0.36, 0.36, 0.36), color = Color3.fromHex("#7DE8FF"), material = Enum.Material.Neon },
		{ name = "ApiSlider_1", group = "api", kind = "block", pos = Vector3.new(21.5, 6.2, -5), size = Vector3.new(0.16, 0.22, 2.4), color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon },
		{ name = "ApiLabel_1", group = "api", kind = "block", pos = Vector3.new(21.5, 7.4, -5), size = Vector3.new(0.16, 0.9, 2.4), color = Color3.fromHex("#0A1420"), material = Enum.Material.SmoothPlastic, shadow = true, text = "ФОРМУЛА", textColor = Color3.fromHex("#35C9F2"), textFace = "Left" },
		{ name = "ApiPanel_2", group = "api", kind = "block", pos = Vector3.new(21.5, 5.2, 5), size = Vector3.new(0.3, 2.6, 3.6), color = Color3.fromHex("#0A1420"), material = Enum.Material.SmoothPlastic, shadow = true },
		{ name = "ApiButton_2_1", group = "api", kind = "ball", pos = Vector3.new(21.25, 4.4, 4), size = Vector3.new(0.36, 0.36, 0.36), color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon },
		{ name = "ApiButton_2_2", group = "api", kind = "ball", pos = Vector3.new(21.25, 4.4, 5), size = Vector3.new(0.36, 0.36, 0.36), color = Color3.fromHex("#7DE8FF"), material = Enum.Material.Neon },
		{ name = "ApiSlider_2", group = "api", kind = "block", pos = Vector3.new(21.5, 6.2, 5), size = Vector3.new(0.16, 0.22, 2.4), color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon },
		{ name = "ApiLabel_2", group = "api", kind = "block", pos = Vector3.new(21.5, 7.4, 5), size = Vector3.new(0.16, 0.9, 2.4), color = Color3.fromHex("#0A1420"), material = Enum.Material.SmoothPlastic, shadow = true, text = "СИМУЛЯЦИЯ", textColor = Color3.fromHex("#35C9F2"), textFace = "Left" },
		{ name = "PromBase", group = "floor", kind = "block", pos = Vector3.new(0, 1.33, -4.55), size = Vector3.new(7.2, 0.02, 23.1), color = Color3.fromHex("#14324A"), material = Enum.Material.Marble, allowDoor = true },
		{ name = "PromRail_L", group = "floor", kind = "block", pos = Vector3.new(-3.75, 1.365, -4.55), size = Vector3.new(0.5, 0.05, 23.1), color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromRail_R", group = "floor", kind = "block", pos = Vector3.new(3.75, 1.365, -4.55), size = Vector3.new(0.5, 0.05, 23.1), color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromInner_L", group = "floor", kind = "block", pos = Vector3.new(-2.45, 1.355, -4.55), size = Vector3.new(0.14, 0.03, 22.2), color = Color3.fromHex("#7DE8FF"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromInner_R", group = "floor", kind = "block", pos = Vector3.new(2.45, 1.355, -4.55), size = Vector3.new(0.14, 0.03, 22.2), color = Color3.fromHex("#7DE8FF"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromCapStart", group = "floor", kind = "block", pos = Vector3.new(0, 1.365, -15.875), size = Vector3.new(8, 0.05, 0.45), color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromCapEnd", group = "floor", kind = "block", pos = Vector3.new(0, 1.365, 6.775), size = Vector3.new(8, 0.05, 0.45), color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromDash_1", group = "floor", kind = "block", pos = Vector3.new(0, 1.36, -13.9), size = Vector3.new(0.3, 0.04, 2.2), color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromDash_2", group = "floor", kind = "block", pos = Vector3.new(0, 1.36, -9.225), size = Vector3.new(0.3, 0.04, 2.2), color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromDash_3", group = "floor", kind = "block", pos = Vector3.new(0, 1.36, -4.55), size = Vector3.new(0.3, 0.04, 2.2), color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromDash_4", group = "floor", kind = "block", pos = Vector3.new(0, 1.36, 0.125), size = Vector3.new(0.3, 0.04, 2.2), color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromDash_5", group = "floor", kind = "block", pos = Vector3.new(0, 1.36, 4.8), size = Vector3.new(0.3, 0.04, 2.2), color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "CableTrayW", group = "cable", kind = "block", pos = Vector3.new(-21.5, 13.6, 0), size = Vector3.new(0.5, 0.4, 30), color = Color3.fromHex("#161D2C"), material = Enum.Material.Metal, shadow = true },
		{ name = "CableTrayE", group = "cable", kind = "block", pos = Vector3.new(21.5, 13.6, 0), size = Vector3.new(0.5, 0.4, 30), color = Color3.fromHex("#161D2C"), material = Enum.Material.Metal, shadow = true },
		{ name = "CableTrayGlowW", group = "cable", kind = "block", pos = Vector3.new(-21.5, 13.35, 0), size = Vector3.new(0.3, 0.12, 29), color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon },
		{ name = "CableTrayGlowE", group = "cable", kind = "block", pos = Vector3.new(21.5, 13.35, 0), size = Vector3.new(0.3, 0.12, 29), color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon },
		{ name = "StationDesk_1", group = "station", kind = "block", pos = Vector3.new(-10.5, 3.6, -11.5), size = Vector3.new(2.6, 0.3, 2), color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, shadow = true },
		{ name = "StationScreen_1", group = "station", kind = "block", pos = Vector3.new(-10.5, 4.7, -11.5), size = Vector3.new(2.4, 1.7, 0.12), color = Color3.fromHex("#0A1420"), material = Enum.Material.SmoothPlastic, shadow = true, text = "УРОВЕНЬ 1", textColor = Color3.fromHex("#35C9F2"), textFace = "Front" },
		{ name = "StationBeam_1", group = "station", kind = "cyl", pos = Vector3.new(-10.5, 3.05, -11.5), size = Vector3.new(0.5, 0.5, 0.6), axis = "Y", color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, transparency = 0.75 },
		{ name = "StationDesk_2", group = "station", kind = "block", pos = Vector3.new(-10.5, 3.6, -5.75), size = Vector3.new(2.6, 0.3, 2), color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, shadow = true },
		{ name = "StationScreen_2", group = "station", kind = "block", pos = Vector3.new(-10.5, 4.7, -5.75), size = Vector3.new(2.4, 1.7, 0.12), color = Color3.fromHex("#0A1420"), material = Enum.Material.SmoothPlastic, shadow = true, text = "УРОВЕНЬ 2", textColor = Color3.fromHex("#35C9F2"), textFace = "Front" },
		{ name = "StationBeam_2", group = "station", kind = "cyl", pos = Vector3.new(-10.5, 3.05, -5.75), size = Vector3.new(0.5, 0.5, 0.6), axis = "Y", color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, transparency = 0.75 },
		{ name = "ResearchPendant_1_Rod", group = "pendant", kind = "cyl", pos = Vector3.new(-10.5, 13.62, -10.5), size = Vector3.new(0.18, 0.18, 3.4), axis = "Y", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true, mount = "ceiling" },
		{ name = "ResearchPendant_1_Shade", group = "pendant", kind = "cyl", pos = Vector3.new(-10.5, 11.52, -10.5), size = Vector3.new(3, 3, 0.8), axis = "Y", color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true, mount = "ceiling" },
		{ name = "ResearchPendant_1_Glow", group = "pendant", kind = "cyl", pos = Vector3.new(-10.5, 11, -10.5), size = Vector3.new(2.3, 2.3, 0.14), axis = "Y", color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, mount = "ceiling" },
		{ name = "ResearchPendant_2_Rod", group = "pendant", kind = "cyl", pos = Vector3.new(10.5, 13.62, -10.5), size = Vector3.new(0.18, 0.18, 3.4), axis = "Y", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true, mount = "ceiling" },
		{ name = "ResearchPendant_2_Shade", group = "pendant", kind = "cyl", pos = Vector3.new(10.5, 11.52, -10.5), size = Vector3.new(3, 3, 0.8), axis = "Y", color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true, mount = "ceiling" },
		{ name = "ResearchPendant_2_Glow", group = "pendant", kind = "cyl", pos = Vector3.new(10.5, 11, -10.5), size = Vector3.new(2.3, 2.3, 0.14), axis = "Y", color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, mount = "ceiling" },
		{ name = "ResearchPendant_3_Rod", group = "pendant", kind = "cyl", pos = Vector3.new(-10.5, 13.62, 3.5), size = Vector3.new(0.18, 0.18, 3.4), axis = "Y", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true, mount = "ceiling" },
		{ name = "ResearchPendant_3_Shade", group = "pendant", kind = "cyl", pos = Vector3.new(-10.5, 11.52, 3.5), size = Vector3.new(3, 3, 0.8), axis = "Y", color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true, mount = "ceiling" },
		{ name = "ResearchPendant_3_Glow", group = "pendant", kind = "cyl", pos = Vector3.new(-10.5, 11, 3.5), size = Vector3.new(2.3, 2.3, 0.14), axis = "Y", color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, mount = "ceiling" },
		{ name = "ResearchPendant_4_Rod", group = "pendant", kind = "cyl", pos = Vector3.new(10.5, 13.62, 3.5), size = Vector3.new(0.18, 0.18, 3.4), axis = "Y", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true, mount = "ceiling" },
		{ name = "ResearchPendant_4_Shade", group = "pendant", kind = "cyl", pos = Vector3.new(10.5, 11.52, 3.5), size = Vector3.new(3, 3, 0.8), axis = "Y", color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true, mount = "ceiling" },
		{ name = "ResearchPendant_4_Glow", group = "pendant", kind = "cyl", pos = Vector3.new(10.5, 11, 3.5), size = Vector3.new(2.3, 2.3, 0.14), axis = "Y", color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, mount = "ceiling" },
		{ name = "ResearchShelfPost_1", group = "shelf", kind = "beam", pos = Vector3.new(-21.75, 1.32, 4), to = Vector3.new(-21.75, 9, 4), size = Vector3.new(0.4, 0.4, 0), color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true },
		{ name = "ResearchShelfPost_2", group = "shelf", kind = "beam", pos = Vector3.new(-21.75, 1.32, 13), to = Vector3.new(-21.75, 9, 13), size = Vector3.new(0.4, 0.4, 0), color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true },
		{ name = "ResearchShelfBoard_1", group = "shelf", kind = "block", pos = Vector3.new(-21, 3.6, 8.5), size = Vector3.new(1.6, 0.16, 9), color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true },
		{ name = "ResearchShelfBoard_2", group = "shelf", kind = "block", pos = Vector3.new(-21, 5.6, 8.5), size = Vector3.new(1.6, 0.16, 9), color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true },
		{ name = "ResearchShelfJar_1", group = "shelf", kind = "cyl", pos = Vector3.new(-21, 4.15, 5.5), size = Vector3.new(0.5, 0.5, 1), axis = "Y", color = Color3.fromHex("#CFE9F5"), material = Enum.Material.Glass, transparency = 0.25 },
		{ name = "ResearchShelfJarCap_1", group = "shelf", kind = "cyl", pos = Vector3.new(-21, 4.72, 5.5), size = Vector3.new(0.34, 0.34, 0.14), axis = "Y", color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon },
		{ name = "ResearchShelfJar_2", group = "shelf", kind = "cyl", pos = Vector3.new(-21, 4.15, 8.5), size = Vector3.new(0.5, 0.5, 1), axis = "Y", color = Color3.fromHex("#CFE9F5"), material = Enum.Material.Glass, transparency = 0.25 },
		{ name = "ResearchShelfJarCap_2", group = "shelf", kind = "cyl", pos = Vector3.new(-21, 4.72, 8.5), size = Vector3.new(0.34, 0.34, 0.14), axis = "Y", color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon },
		{ name = "ResearchHoodBody", group = "hood", kind = "block", pos = Vector3.new(-21, 3.42, -10), size = Vector3.new(2, 4.2, 4), color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, collide = true, shadow = true },
		{ name = "ResearchHoodSash", group = "hood", kind = "block", pos = Vector3.new(-20, 4.22, -10), size = Vector3.new(0.14, 1.6, 3.4), color = Color3.fromHex("#CFE9F5"), material = Enum.Material.Glass, transparency = 0.35 },
		{ name = "ResearchHoodLamp", group = "hood", kind = "block", pos = Vector3.new(-20, 5.22, -10), size = Vector3.new(0.1, 0.12, 3.2), color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, motion = { kind = "blink", amp = 0.4, period = 2.2, phase = 0 } },
		{ name = "ResearchHoodDuct", group = "hood", kind = "cyl", pos = Vector3.new(-20.5, 10.41, -10), size = Vector3.new(1.2, 1.2, 9.82), axis = "Y", color = Color3.fromHex("#161D2C"), material = Enum.Material.Metal, shadow = true },
		{ name = "ResearchHoodFlask_1", group = "hood", kind = "cyl", pos = Vector3.new(-20.5, 1.87, -11), size = Vector3.new(0.6, 0.6, 1.1), axis = "Y", color = Color3.fromHex("#CFE9F5"), material = Enum.Material.Glass, transparency = 0.25 },
		{ name = "ResearchCentrifugeCabinet", group = "centrifuge", kind = "block", pos = Vector3.new(17.5, 2.22, -10), size = Vector3.new(2.6, 1.8, 2.6), color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, collide = true, shadow = true },
		{ name = "ResearchCentrifugeDrum", group = "centrifuge", kind = "cyl", pos = Vector3.new(17.5, 3.42, -10), size = Vector3.new(2.2, 2.2, 0.7), axis = "Y", color = Color3.fromHex("#8E99A8"), material = Enum.Material.Metal, shadow = true },
		{ name = "ResearchCentrifugeLid", group = "centrifuge", kind = "cyl", pos = Vector3.new(17.5, 3.94, -10), size = Vector3.new(2.4, 2.4, 0.3), axis = "Y", color = Color3.fromHex("#CFE9F5"), material = Enum.Material.Glass, transparency = 0.4 },
		{ name = "ResearchCentrifugePanel", group = "centrifuge", kind = "block", pos = Vector3.new(16.25, 2.52, -10), size = Vector3.new(0.14, 1.2, 2), color = Color3.fromHex("#0A1420"), material = Enum.Material.SmoothPlastic, shadow = true, text = "ЦЕНТРИФУГА\n1200 об/мин", textColor = Color3.fromHex("#35C9F2"), textFace = "Left" },
		{ name = "ResearchCentrifugeGlow", group = "centrifuge", kind = "block", pos = Vector3.new(16.25, 3.27, -10), size = Vector3.new(0.1, 0.12, 1.8), color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon },
		{ name = "ResearchCentrifugeTube_1", group = "centrifuge", kind = "cyl", pos = Vector3.new(18.25, 3.94, -9.5), size = Vector3.new(0.34, 0.34, 0.6), axis = "Y", color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, motion = { kind = "orbit", amp = 1, period = 2.6, phase = 0, pivot = Vector3.new(17.6, 3.94, -10), axis = Vector3.new(0, 1, 0) } },
		{ name = "ResearchCentrifugeTube_2", group = "centrifuge", kind = "cyl", pos = Vector3.new(16.75, 3.94, -9.75), size = Vector3.new(0.34, 0.34, 0.6), axis = "Y", color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, motion = { kind = "orbit", amp = 1, period = 2.6, phase = 0.3333, pivot = Vector3.new(17.6, 3.94, -10), axis = Vector3.new(0, 1, 0) } },
		{ name = "ResearchCentrifugeTube_3", group = "centrifuge", kind = "cyl", pos = Vector3.new(17.75, 3.94, -10.75), size = Vector3.new(0.34, 0.34, 0.6), axis = "Y", color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, motion = { kind = "orbit", amp = 1, period = 2.6, phase = 0.6667, pivot = Vector3.new(17.6, 3.94, -10), axis = Vector3.new(0, 1, 0) } },
		{ name = "ResearchArmBase", group = "arm", kind = "cyl", pos = Vector3.new(16.5, 1.92, 6), size = Vector3.new(2.2, 2.2, 1.2), axis = "Y", color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, collide = true, shadow = true },
		{ name = "ResearchArmColumn", group = "arm", kind = "cyl", pos = Vector3.new(16.5, 3.12, 6), size = Vector3.new(0.8, 0.8, 1.4), axis = "Y", color = Color3.fromHex("#8E99A8"), material = Enum.Material.Metal, shadow = true },
		{ name = "ResearchArmUpper", group = "arm", kind = "beam", pos = Vector3.new(16.5, 3.9, 6), to = Vector3.new(18, 5.8, 5), size = Vector3.new(0.55, 0.55, 0), color = Color3.fromHex("#8E99A8"), material = Enum.Material.Metal, shadow = true, motion = { kind = "sway", amp = 11, period = 4.6, phase = 0, pivot = Vector3.new(16.5, 1.92, 6), axis = Vector3.new(0, 0, 1) } },
		{ name = "ResearchArmFore", group = "arm", kind = "beam", pos = Vector3.new(18, 5.8, 5), to = Vector3.new(16.5, 6.9, 4), size = Vector3.new(0.45, 0.45, 0), color = Color3.fromHex("#8E99A8"), material = Enum.Material.Metal, shadow = true, motion = { kind = "sway", amp = 11, period = 4.6, phase = 0, pivot = Vector3.new(16.5, 1.92, 6), axis = Vector3.new(0, 0, 1) } },
		{ name = "ResearchArmGripper", group = "arm", kind = "block", pos = Vector3.new(16.5, 7, 3.75), size = Vector3.new(0.7, 0.7, 0.7), color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true, motion = { kind = "sway", amp = 11, period = 4.6, phase = 0, pivot = Vector3.new(16.5, 1.92, 6), axis = Vector3.new(0, 0, 1) } },
		{ name = "ResearchArmGlow", group = "arm", kind = "ball", pos = Vector3.new(16.5, 7, 3.75), size = Vector3.new(0.4, 0.4, 0.4), color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, pulse = 0.2, motion = { kind = "sway", amp = 11, period = 4.6, phase = 0, pivot = Vector3.new(16.5, 1.92, 6), axis = Vector3.new(0, 0, 1) } },
		{ name = "ResearchTableTop", group = "table", kind = "block", pos = Vector3.new(17, 2.62, 12), size = Vector3.new(3, 0.2, 4.4), color = Color3.fromHex("#D8E4EE"), material = Enum.Material.Marble, collide = true, shadow = true },
		{ name = "ResearchTableLeg_1", group = "table", kind = "block", pos = Vector3.new(17, 1.97, 10.25), size = Vector3.new(2.6, 1.3, 0.4), color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, shadow = true },
		{ name = "ResearchTableDevice", group = "table", kind = "block", pos = Vector3.new(17, 3.22, 12), size = Vector3.new(1.8, 1, 1.8), color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true },
		{ name = "ResearchTableScreen", group = "table", kind = "block", pos = Vector3.new(16, 3.62, 12), size = Vector3.new(0.14, 1.3, 1.6), color = Color3.fromHex("#0A1420"), material = Enum.Material.SmoothPlastic, shadow = true, text = "АНАЛИЗ\nСПЕКТР", textColor = Color3.fromHex("#35C9F2"), textFace = "Left" },
		{ name = "ResearchFormulaBoard", group = "formula", kind = "block", pos = Vector3.new(6.5, 7.4, 16), size = Vector3.new(7, 4.4, 0.24), color = Color3.fromHex("#E8F4FB"), material = Enum.Material.SmoothPlastic, shadow = true, text = "E = mc²\nΔG = ΔH − TΔS\n[H₂O] = 1", textColor = Color3.fromHex("#123A52"), textFace = "Front" },
		{ name = "ResearchIncubatorBody", group = "incubator", kind = "block", pos = Vector3.new(17, 3.22, 15.25), size = Vector3.new(3, 3.8, 1.6), color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, collide = true, shadow = true },
		{ name = "ResearchIncubatorGlass", group = "incubator", kind = "block", pos = Vector3.new(17, 3.22, 14.5), size = Vector3.new(2.6, 3.2, 0.12), color = Color3.fromHex("#CFE9F5"), material = Enum.Material.Glass, transparency = 0.35 },
		{ name = "ResearchIncubatorShelf", group = "incubator", kind = "block", pos = Vector3.new(17, 2.42, 15.25), size = Vector3.new(2.6, 0.12, 1.4), color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true },
		{ name = "ResearchIncubatorEgg_1", group = "incubator", kind = "ball", pos = Vector3.new(16.5, 2.92, 15), size = Vector3.new(1, 1, 1), color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, pulse = 0.15, motion = { kind = "blink", amp = 0.3, period = 1.6, phase = 0 } },
		{ name = "ResearchStoolSeat_1", group = "stool", kind = "cyl", pos = Vector3.new(-16, 2.32, -4), size = Vector3.new(1.2, 1.2, 0.2), axis = "Y", color = Color3.fromHex("#2E3A52"), material = Enum.Material.SmoothPlastic, shadow = true },
		{ name = "ResearchStoolLeg_1", group = "stool", kind = "cyl", pos = Vector3.new(-16, 1.82, -4), size = Vector3.new(0.26, 0.26, 1), axis = "Y", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true },
		{ name = "ResearchSamplePedestal_1", group = "sample", kind = "cyl", pos = Vector3.new(-6, 1.92, -13), size = Vector3.new(1.8, 1.8, 1.2), axis = "Y", color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, collide = true, shadow = true },
		{ name = "ResearchSampleJar_1", group = "sample", kind = "cyl", pos = Vector3.new(-6, 3.32, -13), size = Vector3.new(1.2, 1.2, 1.6), axis = "Y", color = Color3.fromHex("#CFE9F5"), material = Enum.Material.Glass, transparency = 0.3 },
		{ name = "ResearchSampleGlow_1", group = "sample", kind = "ball", pos = Vector3.new(-6, 3.32, -13), size = Vector3.new(0.8, 0.8, 0.8), color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, pulse = 0.18, motion = { kind = "blink", amp = 0.25, period = 2.4, phase = 0 } },
		{ name = "ResearchSamplePedestal_2", group = "sample", kind = "cyl", pos = Vector3.new(6, 1.92, -13), size = Vector3.new(1.8, 1.8, 1.2), axis = "Y", color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, collide = true, shadow = true },
		{ name = "ResearchSampleJar_2", group = "sample", kind = "cyl", pos = Vector3.new(6, 3.32, -13), size = Vector3.new(1.2, 1.2, 1.6), axis = "Y", color = Color3.fromHex("#CFE9F5"), material = Enum.Material.Glass, transparency = 0.3 },
		{ name = "ResearchSampleGlow_2", group = "sample", kind = "ball", pos = Vector3.new(6, 3.32, -13), size = Vector3.new(0.8, 0.8, 0.8), color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, pulse = 0.18, motion = { kind = "blink", amp = 0.25, period = 2.4, phase = 0.5 } },
		{ name = "ResearchPipe_Main", group = "pipes", kind = "beam", pos = Vector3.new(21.75, 9.5, -15.5), to = Vector3.new(21.75, 9.5, -7), size = Vector3.new(0.5, 0.5, 0), color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true },
		{ name = "ResearchPipe_Second", group = "pipes", kind = "beam", pos = Vector3.new(21.75, 8.2, -15.5), to = Vector3.new(21.75, 8.2, -7), size = Vector3.new(0.34, 0.34, 0), color = Color3.fromHex("#1C7FA8"), material = Enum.Material.SmoothPlastic, shadow = true },
		{ name = "ResearchPipe_Clamp_1", group = "pipes", kind = "block", pos = Vector3.new(21.75, 8.85, -14), size = Vector3.new(0.5, 2, 0.5), color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true },
		{ name = "ResearchPipe_Clamp_2", group = "pipes", kind = "block", pos = Vector3.new(21.75, 8.85, -11.25), size = Vector3.new(0.5, 2, 0.5), color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true },
		{ name = "ResearchPipe_Clamp_3", group = "pipes", kind = "block", pos = Vector3.new(21.75, 8.85, -8.5), size = Vector3.new(0.5, 2, 0.5), color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true },
		{ name = "ResearchSteamCentrifuge", group = "steam", kind = "ball", pos = Vector3.new(17.5, 4.62, -10), size = Vector3.new(0.9, 0.9, 0.9), color = Color3.fromHex("#DFF3FF"), material = Enum.Material.SmoothPlastic, transparency = 0.45, motion = { kind = "steam", amp = 2.4, period = 3.4, phase = 0, vec = Vector3.new(0, 1, 0) } },
		{ name = "ResearchSteamHood", group = "steam", kind = "ball", pos = Vector3.new(-21.5, 6.07, -10), size = Vector3.new(0.8, 0.8, 0.8), color = Color3.fromHex("#DFF3FF"), material = Enum.Material.SmoothPlastic, transparency = 0.45, motion = { kind = "steam", amp = 2, period = 4.2, phase = 0.5, vec = Vector3.new(0, 1, 0) } },
		},
	},

	Upgrade = {
		key = "Upgrade",
		offset = Vector3.new(0, 0, 50),
		size   = Vector3.new(44, 16, 34),
		rotY   = 0,
		label  = "БАШНЯ ДНК",
		signEn = "DNA UPGRADE LAB",
		silhouette = "flask",
		accent  = "#A855F7",
		accent2 = "#6B34B8",
		wall = "#1A1626",
		slots = {
			{ x = -10, z = -11.6 },
			{ x = -10, z = -5.8 },
			{ x = -10, z = 0 },
			{ x = -10, z = 5.8 },
			{ x = -10, z = 11.6 },
			{ x = 10, z = -11.6 },
			{ x = 10, z = -5.8 },
			{ x = 10, z = 0 },
			{ x = 10, z = 5.8 },
			{ x = 10, z = 11.6 },
		},
		aisle = { x0 = -5, x1 = 5, y0 = 1.32, y1 = 6.4, z0 = -16.12, z1 = 6.8 },
		props = {
		{ name = "UpgradeFlaskPlinth", group = "flask", kind = "cyl", pos = Vector3.new(0, 1.85, 11), size = Vector3.new(8, 8, 1), axis = "Y", color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, collide = true, shadow = true },
		{ name = "UpgradeFlaskPlinthRing", group = "flask", kind = "cyl", pos = Vector3.new(0, 2.45, 11), size = Vector3.new(7, 7, 0.2), axis = "Y", color = Color3.fromHex("#A855F7"), material = Enum.Material.Neon },
		{ name = "UpgradeFlaskBody", group = "flask", kind = "cyl", pos = Vector3.new(0, 5.15, 11), size = Vector3.new(7.4, 7.4, 5.6), axis = "Y", color = Color3.fromHex("#CFE9F5"), material = Enum.Material.Glass, transparency = 0.42 },
		{ name = "UpgradeFlaskDome", group = "flask", kind = "ball", pos = Vector3.new(0, 7.95, 11), size = Vector3.new(7.4, 7.4, 7.4), color = Color3.fromHex("#CFE9F5"), material = Enum.Material.Glass, transparency = 0.42 },
		{ name = "UpgradeFlaskOrb", group = "flask", kind = "ball", pos = Vector3.new(0, 11.25, 11), size = Vector3.new(1.9, 1.9, 1.9), color = Color3.fromHex("#A855F7"), material = Enum.Material.Neon, motion = { kind = "wave", amp = 0.45, period = 3.4, phase = 0.2, vec = Vector3.new(0, 1, 0) } },
		{ name = "UpgradeFlaskBand_1", group = "flask", kind = "cyl", pos = Vector3.new(3.5, 7.8, 12.5), size = Vector3.new(0.5, 0.5, 0.34), axis = "Y", color = Color3.fromHex("#8E99A8"), material = Enum.Material.Metal, shadow = true },
		{ name = "UpgradeFlaskBand_2", group = "flask", kind = "cyl", pos = Vector3.new(-0.25, 7.8, 14.75), size = Vector3.new(0.5, 0.5, 0.34), axis = "Y", color = Color3.fromHex("#8E99A8"), material = Enum.Material.Metal, shadow = true },
		{ name = "UpgradeFlaskBand_3", group = "flask", kind = "cyl", pos = Vector3.new(-3.75, 7.8, 12), size = Vector3.new(0.5, 0.5, 0.34), axis = "Y", color = Color3.fromHex("#8E99A8"), material = Enum.Material.Metal, shadow = true },
		{ name = "UpgradeFlaskBand_4", group = "flask", kind = "cyl", pos = Vector3.new(-2, 7.8, 7.75), size = Vector3.new(0.5, 0.5, 0.34), axis = "Y", color = Color3.fromHex("#8E99A8"), material = Enum.Material.Metal, shadow = true },
		{ name = "UpgradeFlaskBand_5", group = "flask", kind = "cyl", pos = Vector3.new(2.5, 7.8, 8), size = Vector3.new(0.5, 0.5, 0.34), axis = "Y", color = Color3.fromHex("#8E99A8"), material = Enum.Material.Metal, shadow = true },
		{ name = "UpgradeFlaskBandGlow_1", group = "flask", kind = "cyl", pos = Vector3.new(4, 7.58, 11), size = Vector3.new(0.3, 0.3, 0.12), axis = "Y", color = Color3.fromHex("#A855F7"), material = Enum.Material.Neon },
		{ name = "UpgradeFlaskBandGlow_2", group = "flask", kind = "cyl", pos = Vector3.new(1.25, 7.58, 14.75), size = Vector3.new(0.3, 0.3, 0.12), axis = "Y", color = Color3.fromHex("#A855F7"), material = Enum.Material.Neon },
		{ name = "UpgradeFlaskBandGlow_3", group = "flask", kind = "cyl", pos = Vector3.new(-3.25, 7.58, 13.25), size = Vector3.new(0.3, 0.3, 0.12), axis = "Y", color = Color3.fromHex("#A855F7"), material = Enum.Material.Neon },
		{ name = "UpgradeFlaskBandGlow_4", group = "flask", kind = "cyl", pos = Vector3.new(-3.25, 7.58, 8.75), size = Vector3.new(0.3, 0.3, 0.12), axis = "Y", color = Color3.fromHex("#A855F7"), material = Enum.Material.Neon },
		{ name = "UpgradeFlaskBandGlow_5", group = "flask", kind = "cyl", pos = Vector3.new(1.25, 7.58, 7.25), size = Vector3.new(0.3, 0.3, 0.12), axis = "Y", color = Color3.fromHex("#A855F7"), material = Enum.Material.Neon },
		{ name = "UpgradeFlaskTick_1", group = "flask", kind = "block", pos = Vector3.new(4, 3.825, 11), size = Vector3.new(0.55, 0.14, 0.55), color = Color3.fromHex("#E3CBFF"), material = Enum.Material.Neon },
		{ name = "UpgradeFlaskLiquid", group = "flask", kind = "cyl", pos = Vector3.new(0, 5.15, 11), size = Vector3.new(6.2, 6.2, 5.3), axis = "Y", color = Color3.fromHex("#A855F7"), material = Enum.Material.Neon, transparency = 0.15, dynamic = true, fill = "Y" },
		{ name = "UpgradeFlaskMeniscus", group = "flask", kind = "cyl", pos = Vector3.new(0, 5.15, 11), size = Vector3.new(6.6, 6.6, 0.16), axis = "Y", color = Color3.fromHex("#E3CBFF"), material = Enum.Material.Neon, dynamic = true },
		{ name = "BioScreen", group = "screen", kind = "block", pos = Vector3.new(12, 9.6, 15.75), size = Vector3.new(8.4, 4.4, 0.2), color = Color3.fromHex("#120A1F"), material = Enum.Material.SmoothPlastic, shadow = true, text = "ЭВОЛЮЦИЯ\nРЕДКОСТЬ\n0%", textColor = Color3.fromHex("#A855F7"), textFace = "Front" },
		{ name = "BioWallSign", group = "screen", kind = "block", pos = Vector3.new(-12, 12.6, 15.75), size = Vector3.new(15, 2.2, 0.2), color = Color3.fromHex("#120A1F"), material = Enum.Material.SmoothPlastic, shadow = true, text = "БИОЛАБОРАТОРИЯ", textColor = Color3.fromHex("#A855F7"), textFace = "Front" },
		{ name = "BoilerBody", group = "boiler", kind = "cyl", pos = Vector3.new(-18.5, 3.52, -8), size = Vector3.new(4, 4, 4.4), axis = "Y", color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, collide = true, shadow = true },
		{ name = "BoilerCap", group = "boiler", kind = "cyl", pos = Vector3.new(-18.5, 6, -8), size = Vector3.new(3.4, 3.4, 0.5), axis = "Y", color = Color3.fromHex("#8E99A8"), material = Enum.Material.Metal, shadow = true },
		{ name = "BoilerStack", group = "boiler", kind = "cyl", pos = Vector3.new(-18.5, 7.45, -8), size = Vector3.new(0.9, 0.9, 2.4), axis = "Y", color = Color3.fromHex("#161D2C"), material = Enum.Material.Metal, shadow = true },
		{ name = "BoilerGauge", group = "boiler", kind = "cyl", pos = Vector3.new(-16.5, 4.2, -8), size = Vector3.new(1.3, 1.3, 0.2), axis = "X", color = Color3.fromHex("#E3E8E9"), material = Enum.Material.Metal, shadow = true },
		{ name = "BoilerHose", group = "boiler", kind = "beam", pos = Vector3.new(-17.5, 2.4, -9.5), to = Vector3.new(-16.25, 4.6, -9.5), size = Vector3.new(0.3, 0.3, 0), color = Color3.fromHex("#6B34B8"), material = Enum.Material.SmoothPlastic },
		{ name = "BoilerVent", group = "boiler", kind = "cyl", pos = Vector3.new(-18.5, 1.52, -8), size = Vector3.new(4.6, 4.6, 0.4), axis = "Y", color = Color3.fromHex("#161D2C"), material = Enum.Material.Metal, shadow = true },
		{ name = "ConsoleBody", group = "console", kind = "block", pos = Vector3.new(18.5, 2.45, -2), size = Vector3.new(3, 2.2, 5), color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, collide = true, shadow = true },
		{ name = "ConsoleTop", group = "console", kind = "block", pos = Vector3.new(18.5, 3.6, -2), size = Vector3.new(3.2, 0.3, 5.2), color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true },
		{ name = "ConsoleScreen", group = "console", kind = "block", pos = Vector3.new(17, 4.9, -2), size = Vector3.new(0.16, 1.8, 3.4), color = Color3.fromHex("#120A1F"), material = Enum.Material.SmoothPlastic, shadow = true, text = "СКАНИРОВАНИЕ\nДНК  100%", textColor = Color3.fromHex("#A855F7"), textFace = "Left" },
		{ name = "ConsoleStrip", group = "console", kind = "block", pos = Vector3.new(17, 3.75, -2), size = Vector3.new(0.14, 0.2, 4.4), color = Color3.fromHex("#A855F7"), material = Enum.Material.Neon },
		{ name = "ConsoleButton_1", group = "console", kind = "ball", pos = Vector3.new(17, 3.9, -3.5), size = Vector3.new(0.34, 0.34, 0.34), color = Color3.fromHex("#A855F7"), material = Enum.Material.Neon, motion = { kind = "blink", amp = 0.3, period = 1.4, phase = 0 } },
		{ name = "PromBase", group = "floor", kind = "block", pos = Vector3.new(0, 1.33, -4.55), size = Vector3.new(7.2, 0.02, 23.1), color = Color3.fromHex("#241638"), material = Enum.Material.Marble, allowDoor = true },
		{ name = "PromRail_L", group = "floor", kind = "block", pos = Vector3.new(-3.75, 1.365, -4.55), size = Vector3.new(0.5, 0.05, 23.1), color = Color3.fromHex("#A855F7"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromRail_R", group = "floor", kind = "block", pos = Vector3.new(3.75, 1.365, -4.55), size = Vector3.new(0.5, 0.05, 23.1), color = Color3.fromHex("#A855F7"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromInner_L", group = "floor", kind = "block", pos = Vector3.new(-2.45, 1.355, -4.55), size = Vector3.new(0.14, 0.03, 22.2), color = Color3.fromHex("#5FF2D0"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromInner_R", group = "floor", kind = "block", pos = Vector3.new(2.45, 1.355, -4.55), size = Vector3.new(0.14, 0.03, 22.2), color = Color3.fromHex("#5FF2D0"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromCapStart", group = "floor", kind = "block", pos = Vector3.new(0, 1.365, -15.875), size = Vector3.new(8, 0.05, 0.45), color = Color3.fromHex("#A855F7"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromCapEnd", group = "floor", kind = "block", pos = Vector3.new(0, 1.365, 6.775), size = Vector3.new(8, 0.05, 0.45), color = Color3.fromHex("#A855F7"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromDash_1", group = "floor", kind = "block", pos = Vector3.new(0, 1.36, -13.9), size = Vector3.new(0.3, 0.04, 2.2), color = Color3.fromHex("#FF8AE2"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromDash_2", group = "floor", kind = "block", pos = Vector3.new(0, 1.36, -9.225), size = Vector3.new(0.3, 0.04, 2.2), color = Color3.fromHex("#FF8AE2"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromDash_3", group = "floor", kind = "block", pos = Vector3.new(0, 1.36, -4.55), size = Vector3.new(0.3, 0.04, 2.2), color = Color3.fromHex("#FF8AE2"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromDash_4", group = "floor", kind = "block", pos = Vector3.new(0, 1.36, 0.125), size = Vector3.new(0.3, 0.04, 2.2), color = Color3.fromHex("#FF8AE2"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromDash_5", group = "floor", kind = "block", pos = Vector3.new(0, 1.36, 4.8), size = Vector3.new(0.3, 0.04, 2.2), color = Color3.fromHex("#FF8AE2"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "CableTrayW", group = "cable", kind = "block", pos = Vector3.new(-20.5, 14.6, 0), size = Vector3.new(0.5, 0.4, 30), color = Color3.fromHex("#161D2C"), material = Enum.Material.Metal, shadow = true },
		{ name = "CableTrayE", group = "cable", kind = "block", pos = Vector3.new(20.5, 14.6, 0), size = Vector3.new(0.5, 0.4, 30), color = Color3.fromHex("#161D2C"), material = Enum.Material.Metal, shadow = true },
		{ name = "CableTrayGlowW", group = "cable", kind = "block", pos = Vector3.new(-20.5, 14.35, 0), size = Vector3.new(0.3, 0.12, 29), color = Color3.fromHex("#A855F7"), material = Enum.Material.Neon },
		{ name = "CableTrayGlowE", group = "cable", kind = "block", pos = Vector3.new(20.5, 14.35, 0), size = Vector3.new(0.3, 0.12, 29), color = Color3.fromHex("#A855F7"), material = Enum.Material.Neon },
		{ name = "UpgradePendant_1_Rod", group = "pendant", kind = "cyl", pos = Vector3.new(-10, 14.62, -10.5), size = Vector3.new(0.18, 0.18, 3.4), axis = "Y", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true, mount = "ceiling" },
		{ name = "UpgradePendant_1_Shade", group = "pendant", kind = "cyl", pos = Vector3.new(-10, 12.52, -10.5), size = Vector3.new(3, 3, 0.8), axis = "Y", color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true, mount = "ceiling" },
		{ name = "UpgradePendant_1_Glow", group = "pendant", kind = "cyl", pos = Vector3.new(-10, 12, -10.5), size = Vector3.new(2.3, 2.3, 0.14), axis = "Y", color = Color3.fromHex("#A855F7"), material = Enum.Material.Neon, mount = "ceiling" },
		{ name = "UpgradePendant_2_Rod", group = "pendant", kind = "cyl", pos = Vector3.new(10, 14.62, -10.5), size = Vector3.new(0.18, 0.18, 3.4), axis = "Y", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true, mount = "ceiling" },
		{ name = "UpgradePendant_2_Shade", group = "pendant", kind = "cyl", pos = Vector3.new(10, 12.52, -10.5), size = Vector3.new(3, 3, 0.8), axis = "Y", color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true, mount = "ceiling" },
		{ name = "UpgradePendant_2_Glow", group = "pendant", kind = "cyl", pos = Vector3.new(10, 12, -10.5), size = Vector3.new(2.3, 2.3, 0.14), axis = "Y", color = Color3.fromHex("#A855F7"), material = Enum.Material.Neon, mount = "ceiling" },
		{ name = "UpgradePendant_3_Rod", group = "pendant", kind = "cyl", pos = Vector3.new(-10, 14.62, 3.5), size = Vector3.new(0.18, 0.18, 3.4), axis = "Y", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true, mount = "ceiling" },
		{ name = "UpgradePendant_3_Shade", group = "pendant", kind = "cyl", pos = Vector3.new(-10, 12.52, 3.5), size = Vector3.new(3, 3, 0.8), axis = "Y", color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true, mount = "ceiling" },
		{ name = "UpgradePendant_3_Glow", group = "pendant", kind = "cyl", pos = Vector3.new(-10, 12, 3.5), size = Vector3.new(2.3, 2.3, 0.14), axis = "Y", color = Color3.fromHex("#A855F7"), material = Enum.Material.Neon, mount = "ceiling" },
		{ name = "UpgradePendant_4_Rod", group = "pendant", kind = "cyl", pos = Vector3.new(10, 14.62, 3.5), size = Vector3.new(0.18, 0.18, 3.4), axis = "Y", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true, mount = "ceiling" },
		{ name = "UpgradePendant_4_Shade", group = "pendant", kind = "cyl", pos = Vector3.new(10, 12.52, 3.5), size = Vector3.new(3, 3, 0.8), axis = "Y", color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true, mount = "ceiling" },
		{ name = "UpgradePendant_4_Glow", group = "pendant", kind = "cyl", pos = Vector3.new(10, 12, 3.5), size = Vector3.new(2.3, 2.3, 0.14), axis = "Y", color = Color3.fromHex("#A855F7"), material = Enum.Material.Neon, mount = "ceiling" },
		{ name = "UpgradeHelixA_1", group = "helix", kind = "ball", pos = Vector3.new(-11.5, 2.6, 15.5), size = Vector3.new(1, 1, 1), color = Color3.fromHex("#A855F7"), material = Enum.Material.Neon, motion = { kind = "sway", amp = 4, period = 6.8, phase = 0, pivot = Vector3.new(-16, 5.3, 15.6), axis = Vector3.new(0, 0, 1), blinkDuty = 0.4, blinkPeriod = 2, blinkPhase = 0 } },
		{ name = "UpgradeHelixB_1", group = "helix", kind = "ball", pos = Vector3.new(-20.5, 2.6, 15.5), size = Vector3.new(1, 1, 1), color = Color3.fromHex("#6B34B8"), material = Enum.Material.SmoothPlastic, shadow = true, motion = { kind = "sway", amp = 4, period = 6.8, phase = 0, pivot = Vector3.new(-16, 5.3, 15.6), axis = Vector3.new(0, 0, 1) } },
		{ name = "UpgradeHelixRung_1", group = "helix", kind = "beam", pos = Vector3.new(-11.5, 2.6, 15.5), to = Vector3.new(-20.5, 2.8, 15.5), size = Vector3.new(0.34, 0.34, 0), color = Color3.fromHex("#E3CBFF"), material = Enum.Material.SmoothPlastic, motion = { kind = "sway", amp = 4, period = 6.8, phase = 0, pivot = Vector3.new(-16, 5.3, 15.6), axis = Vector3.new(0, 0, 1) } },
		{ name = "UpgradeHelixA_2", group = "helix", kind = "ball", pos = Vector3.new(-13, 4.4, 15.5), size = Vector3.new(1, 1, 1), color = Color3.fromHex("#A855F7"), material = Enum.Material.Neon, motion = { kind = "sway", amp = 4, period = 6.8, phase = 0, pivot = Vector3.new(-16, 5.3, 15.6), axis = Vector3.new(0, 0, 1), blinkDuty = 0.4, blinkPeriod = 2, blinkPhase = 0.75 } },
		{ name = "UpgradeHelixB_2", group = "helix", kind = "ball", pos = Vector3.new(-19, 4.4, 15.5), size = Vector3.new(1, 1, 1), color = Color3.fromHex("#6B34B8"), material = Enum.Material.SmoothPlastic, shadow = true, motion = { kind = "sway", amp = 4, period = 6.8, phase = 0, pivot = Vector3.new(-16, 5.3, 15.6), axis = Vector3.new(0, 0, 1) } },
		{ name = "UpgradeHelixRung_2", group = "helix", kind = "beam", pos = Vector3.new(-13, 4.4, 15.5), to = Vector3.new(-19, 4.6, 15.5), size = Vector3.new(0.34, 0.34, 0), color = Color3.fromHex("#E3CBFF"), material = Enum.Material.SmoothPlastic, motion = { kind = "sway", amp = 4, period = 6.8, phase = 0, pivot = Vector3.new(-16, 5.3, 15.6), axis = Vector3.new(0, 0, 1) } },
		{ name = "UpgradeHelixA_3", group = "helix", kind = "ball", pos = Vector3.new(-16.25, 6.2, 15.5), size = Vector3.new(1, 1, 1), color = Color3.fromHex("#A855F7"), material = Enum.Material.Neon, motion = { kind = "sway", amp = 4, period = 6.8, phase = 0, pivot = Vector3.new(-16, 5.3, 15.6), axis = Vector3.new(0, 0, 1), blinkDuty = 0.4, blinkPeriod = 2, blinkPhase = 0.5 } },
		{ name = "UpgradeHelixB_3", group = "helix", kind = "ball", pos = Vector3.new(-15.75, 6.2, 15.5), size = Vector3.new(1, 1, 1), color = Color3.fromHex("#6B34B8"), material = Enum.Material.SmoothPlastic, shadow = true, motion = { kind = "sway", amp = 4, period = 6.8, phase = 0, pivot = Vector3.new(-16, 5.3, 15.6), axis = Vector3.new(0, 0, 1) } },
		{ name = "UpgradeHelixRung_3", group = "helix", kind = "beam", pos = Vector3.new(-16.25, 6.2, 15.5), to = Vector3.new(-15.75, 6.4, 15.5), size = Vector3.new(0.34, 0.34, 0), color = Color3.fromHex("#E3CBFF"), material = Enum.Material.SmoothPlastic, motion = { kind = "sway", amp = 4, period = 6.8, phase = 0, pivot = Vector3.new(-16, 5.3, 15.6), axis = Vector3.new(0, 0, 1) } },
		{ name = "UpgradeHelixA_4", group = "helix", kind = "ball", pos = Vector3.new(-19.25, 8, 15.5), size = Vector3.new(1, 1, 1), color = Color3.fromHex("#A855F7"), material = Enum.Material.Neon, motion = { kind = "sway", amp = 4, period = 6.8, phase = 0, pivot = Vector3.new(-16, 5.3, 15.6), axis = Vector3.new(0, 0, 1), blinkDuty = 0.4, blinkPeriod = 2, blinkPhase = 0.25 } },
		{ name = "UpgradeHelixB_4", group = "helix", kind = "ball", pos = Vector3.new(-12.75, 8, 15.5), size = Vector3.new(1, 1, 1), color = Color3.fromHex("#6B34B8"), material = Enum.Material.SmoothPlastic, shadow = true, motion = { kind = "sway", amp = 4, period = 6.8, phase = 0, pivot = Vector3.new(-16, 5.3, 15.6), axis = Vector3.new(0, 0, 1) } },
		{ name = "UpgradeSeparatorBody", group = "separator", kind = "cyl", pos = Vector3.new(-17, 3.22, 6), size = Vector3.new(4.2, 4.2, 3.8), axis = "Y", color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, collide = true, shadow = true },
		{ name = "UpgradeSeparatorRing", group = "separator", kind = "cyl", pos = Vector3.new(-17, 4.94, 6), size = Vector3.new(4.4, 4.4, 0.12), axis = "Y", color = Color3.fromHex("#A855F7"), material = Enum.Material.Neon, motion = { kind = "blink", amp = 0.45, period = 2, phase = 0 } },
		{ name = "UpgradeSeparatorCap", group = "separator", kind = "cyl", pos = Vector3.new(-17, 5.32, 6), size = Vector3.new(3.6, 3.6, 0.6), axis = "Y", color = Color3.fromHex("#8E99A8"), material = Enum.Material.Metal, shadow = true },
		{ name = "UpgradeSeparatorStack", group = "separator", kind = "cyl", pos = Vector3.new(-17, 8, 6), size = Vector3.new(1.2, 1.2, 5.8), axis = "Y", color = Color3.fromHex("#161D2C"), material = Enum.Material.Metal, shadow = true },
		{ name = "UpgradeSeparatorVent", group = "separator", kind = "cyl", pos = Vector3.new(-17, 11.4, 6), size = Vector3.new(2.2, 2.2, 1.2), axis = "Y", color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true },
		{ name = "UpgradeSeparatorPanel", group = "separator", kind = "block", pos = Vector3.new(-14.75, 2.82, 6), size = Vector3.new(0.14, 1.6, 2.6), color = Color3.fromHex("#120A1F"), material = Enum.Material.SmoothPlastic, shadow = true, text = "СЕПАРАЦИЯ\nДНК 87%", textColor = Color3.fromHex("#A855F7"), textFace = "Right" },
		{ name = "UpgradeArmBase", group = "arm", kind = "cyl", pos = Vector3.new(15.5, 1.92, 6), size = Vector3.new(2.2, 2.2, 1.2), axis = "Y", color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, collide = true, shadow = true },
		{ name = "UpgradeArmColumn", group = "arm", kind = "cyl", pos = Vector3.new(15.5, 3.12, 6), size = Vector3.new(0.8, 0.8, 1.4), axis = "Y", color = Color3.fromHex("#8E99A8"), material = Enum.Material.Metal, shadow = true },
		{ name = "UpgradeArmUpper", group = "arm", kind = "beam", pos = Vector3.new(15.5, 3.9, 6), to = Vector3.new(14, 5.8, 5), size = Vector3.new(0.55, 0.55, 0), color = Color3.fromHex("#8E99A8"), material = Enum.Material.Metal, shadow = true, motion = { kind = "sway", amp = 11, period = 4.6, phase = 0.5, pivot = Vector3.new(15.5, 1.92, 6), axis = Vector3.new(0, 0, 1) } },
		{ name = "UpgradeArmFore", group = "arm", kind = "beam", pos = Vector3.new(14, 5.8, 5), to = Vector3.new(15.25, 6.9, 4), size = Vector3.new(0.45, 0.45, 0), color = Color3.fromHex("#8E99A8"), material = Enum.Material.Metal, shadow = true, motion = { kind = "sway", amp = 11, period = 4.6, phase = 0.5, pivot = Vector3.new(15.5, 1.92, 6), axis = Vector3.new(0, 0, 1) } },
		{ name = "UpgradeArmGripper", group = "arm", kind = "block", pos = Vector3.new(15.5, 7, 3.75), size = Vector3.new(0.7, 0.7, 0.7), color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true, motion = { kind = "sway", amp = 11, period = 4.6, phase = 0.5, pivot = Vector3.new(15.5, 1.92, 6), axis = Vector3.new(0, 0, 1) } },
		{ name = "UpgradeArmGlow", group = "arm", kind = "ball", pos = Vector3.new(15.5, 7, 3.75), size = Vector3.new(0.4, 0.4, 0.4), color = Color3.fromHex("#A855F7"), material = Enum.Material.Neon, pulse = 0.2, motion = { kind = "sway", amp = 11, period = 4.6, phase = 0.5, pivot = Vector3.new(15.5, 1.92, 6), axis = Vector3.new(0, 0, 1) } },
		{ name = "UpgradeRackPost_1", group = "rack", kind = "beam", pos = Vector3.new(20.75, 1.32, 8), to = Vector3.new(20.75, 6, 8), size = Vector3.new(0.4, 0.4, 0), color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true },
		{ name = "UpgradeRackPost_2", group = "rack", kind = "beam", pos = Vector3.new(20.75, 1.32, 12), to = Vector3.new(20.75, 6, 12), size = Vector3.new(0.4, 0.4, 0), color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true },
		{ name = "UpgradeRackBoard_1", group = "rack", kind = "block", pos = Vector3.new(20, 3.4, 10), size = Vector3.new(1.6, 0.16, 4.4), color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true },
		{ name = "UpgradeRackTube_1", group = "rack", kind = "cyl", pos = Vector3.new(19.5, 3.9, 9), size = Vector3.new(0.5, 0.5, 1), axis = "Y", color = Color3.fromHex("#CFE9F5"), material = Enum.Material.Glass, transparency = 0.25 },
		{ name = "UpgradeRackTubeCap_1", group = "rack", kind = "cyl", pos = Vector3.new(19.5, 4.47, 9), size = Vector3.new(0.34, 0.34, 0.14), axis = "Y", color = Color3.fromHex("#A855F7"), material = Enum.Material.Neon },
		{ name = "UpgradeCryoBody", group = "cryo", kind = "block", pos = Vector3.new(-17, 3.32, 12), size = Vector3.new(3.4, 4, 1.6), color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, collide = true, shadow = true },
		{ name = "UpgradeCryoGlass", group = "cryo", kind = "block", pos = Vector3.new(-17, 3.32, 11.25), size = Vector3.new(3, 3.4, 0.12), color = Color3.fromHex("#CFE9F5"), material = Enum.Material.Glass, transparency = 0.35 },
		{ name = "UpgradeCryoCore", group = "cryo", kind = "cyl", pos = Vector3.new(-17, 2.92, 12), size = Vector3.new(1.6, 1.6, 2.6), axis = "Y", color = Color3.fromHex("#A855F7"), material = Enum.Material.Neon, pulse = 0.12 },
		{ name = "UpgradeCryoCap", group = "cryo", kind = "cyl", pos = Vector3.new(-17, 4.52, 12), size = Vector3.new(2, 2, 0.4), axis = "Y", color = Color3.fromHex("#8E99A8"), material = Enum.Material.Metal, shadow = true },
		{ name = "UpgradeDeskTop", group = "desk", kind = "block", pos = Vector3.new(17, 2.62, -8), size = Vector3.new(3, 0.2, 4), color = Color3.fromHex("#D8E4EE"), material = Enum.Material.Marble, collide = true, shadow = true },
		{ name = "UpgradeDeskLeg_1", group = "desk", kind = "block", pos = Vector3.new(17, 1.97, -9.75), size = Vector3.new(2.6, 1.3, 0.4), color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, shadow = true },
		{ name = "UpgradeDeskScreen", group = "desk", kind = "block", pos = Vector3.new(16, 3.62, -8), size = Vector3.new(0.14, 1.3, 1.8), color = Color3.fromHex("#120A1F"), material = Enum.Material.SmoothPlastic, shadow = true, text = "ГЕНОМ\n98%", textColor = Color3.fromHex("#A855F7"), textFace = "Left" },
		{ name = "UpgradeOperatorChair_Base", group = "chair", kind = "cyl", pos = Vector3.new(13.75, 1.4, -8), size = Vector3.new(1.4, 1.4, 0.16), axis = "Y", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true },
		{ name = "UpgradeOperatorChair_Post", group = "chair", kind = "cyl", pos = Vector3.new(13.75, 1.79, -8), size = Vector3.new(0.3, 0.3, 0.94), axis = "Y", color = Color3.fromHex("#8E99A8"), material = Enum.Material.Metal, shadow = true },
		{ name = "UpgradeOperatorChair_Seat", group = "chair", kind = "block", pos = Vector3.new(13.75, 2.37, -8), size = Vector3.new(1.4, 0.22, 1.4), color = Color3.fromHex("#20293C"), material = Enum.Material.SmoothPlastic, shadow = true },
		{ name = "UpgradeOperatorChair_Back", group = "chair", kind = "block", pos = Vector3.new(13.75, 3.07, -7.25), size = Vector3.new(1.4, 1.4, 0.2), color = Color3.fromHex("#6B34B8"), material = Enum.Material.SmoothPlastic, shadow = true },
		-- v6.3: вывеска поднята к потолку (y 13.0), чтобы из-под неё из входа
		-- читалась вращающаяся спираль ДНК над колбой (makeover).
		{ name = "UpgradeHangingSign", group = "sign", kind = "block", pos = Vector3.new(0, 13.0, 0), size = Vector3.new(7.4, 1.4, 0.3), color = Color3.fromHex("#120A1F"), material = Enum.Material.SmoothPlastic, shadow = true, text = "ЭВОЛЮЦИЯ", textColor = Color3.fromHex("#A855F7"), textFace = "Front", mount = "ceiling" },
		{ name = "UpgradeHangingRod_1", group = "sign", kind = "cyl", pos = Vector3.new(-2.75, 14.94, 0), size = Vector3.new(0.16, 0.16, 2.48), axis = "Y", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true, mount = "ceiling" },
		{ name = "UpgradeHangingRod_2", group = "sign", kind = "cyl", pos = Vector3.new(2.75, 14.94, 0), size = Vector3.new(0.16, 0.16, 2.48), axis = "Y", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true, mount = "ceiling" },
		{ name = "UpgradeCrate_1", group = "crates", kind = "block", pos = Vector3.new(-19.5, 2.02, -14), size = Vector3.new(2.4, 1.4, 2), color = Color3.fromHex("#20293C"), material = Enum.Material.Wood, collide = true, shadow = true },
		{ name = "UpgradeCrate_2", group = "crates", kind = "block", pos = Vector3.new(19.5, 2.02, -14), size = Vector3.new(2.4, 1.4, 2), color = Color3.fromHex("#20293C"), material = Enum.Material.Wood, collide = true, shadow = true },
		{ name = "UpgradePipe_Main", group = "pipes", kind = "beam", pos = Vector3.new(-20.75, 9, 10), to = Vector3.new(-20.75, 9, 15), size = Vector3.new(0.5, 0.5, 0), color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true },
		{ name = "UpgradePipe_Second", group = "pipes", kind = "beam", pos = Vector3.new(-20.75, 7.7, 10), to = Vector3.new(-20.75, 7.7, 15), size = Vector3.new(0.34, 0.34, 0), color = Color3.fromHex("#6B34B8"), material = Enum.Material.SmoothPlastic, shadow = true },
		{ name = "UpgradePipe_Clamp_1", group = "pipes", kind = "block", pos = Vector3.new(-20.75, 8.35, 10.75), size = Vector3.new(0.5, 2, 0.5), color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true },
		{ name = "UpgradePipe_Clamp_2", group = "pipes", kind = "block", pos = Vector3.new(-20.75, 8.35, 12.5), size = Vector3.new(0.5, 2, 0.5), color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true },
		{ name = "UpgradePipe_Clamp_3", group = "pipes", kind = "block", pos = Vector3.new(-20.75, 8.35, 14.25), size = Vector3.new(0.5, 2, 0.5), color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal, shadow = true },
		{ name = "UpgradeSteamBoiler", group = "steam", kind = "ball", pos = Vector3.new(-18.5, 9.2, -8), size = Vector3.new(0.95, 0.95, 0.95), color = Color3.fromHex("#EAD9FF"), material = Enum.Material.SmoothPlastic, transparency = 0.45, motion = { kind = "steam", amp = 2.6, period = 3.8, phase = 0, vec = Vector3.new(0, 1, 0) } },
		{ name = "UpgradeSteamCryo", group = "steam", kind = "ball", pos = Vector3.new(-17, 5.8, 12), size = Vector3.new(0.85, 0.85, 0.85), color = Color3.fromHex("#E4F4FF"), material = Enum.Material.SmoothPlastic, transparency = 0.42, motion = { kind = "steam", amp = 2.2, period = 4.6, phase = 0.4, vec = Vector3.new(0, 1, 0) } },
		{ name = "UpgradeSteamSeparator", group = "steam", kind = "ball", pos = Vector3.new(-17, 12.5, 6), size = Vector3.new(0.8, 0.8, 0.8), color = Color3.fromHex("#EAD9FF"), material = Enum.Material.SmoothPlastic, transparency = 0.45, motion = { kind = "steam", amp = 1.8, period = 3.2, phase = 0.7, vec = Vector3.new(0, 1, 0) } },
		},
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
}

-- ═══════════════════════════════════════════════════════════════
--  СЛОТЫ / ПОРОГИ / LOD / БЮДЖЕТЫ v6
-- ═══════════════════════════════════════════════════════════════
-- Слоты питомцев — плоские площадки в стиле Igra: тёмный диск с неоновым
-- кольцом-ободком (SurfaceGui, без лишних BasePart). Первые OpenCount мест
-- открыты сразу. Дальше видно ТОЛЬКО следующее место: полупрозрачная
-- «призрачная» плита с кристаллом-замком. Остальные места скрыты целиком,
-- пока их не купят (см. SlotService: цена OpenPrice, состояние живёт в
-- DataStore, а на карте его рисует сервер).
MapConfig.Slots = {
	Count = 10,
	OpenCount = 3,
	PadSize = Vector3.new(4.8, 0.4, 4.8),
	PadRadius = 2.4,
	CellHalf = 2.9,              -- полуразмер ячейки аудита (плита + запас)
	RingRadius = 2.35,
	LockCrystalSize = 0.8,
	LockCrystalHeight = 0.9,
	HoverHeight = 4,
	PulseDistance = 105,
	-- Цена открытия места по его номеру: места 1…OpenCount открыты сразу
	-- и стоят ноль, дальше цена растёт.
	OpenPrice = { 0, 0, 0, 2500, 5000, 10000, 25000, 50000, 100000, 250000 },
	BillboardMaxDistance = 70,

	-- Покупка места (SlotService).
	VisibleLocked = 1,           -- сколько закрытых мест видно: только следующее
	PromptText = "Открыть место",
	PromptHold = 0.35,           -- секунд удержания клавиши
	StoreName = "PetFactory_Slots_v1",
}

-- ═══════════════════════════════════════════════════════════════
--  ПИТОМЦЫ v6.2 «pet entities»
--  Вид, имя, редкость и уровень питомца; мощность считается на
--  сервере и НЕ хранится в сейве (античит). Рендер — клиентский:
--  сервер держит только данные и ростер в ReplicatedStorage.
-- ═══════════════════════════════════════════════════════════════
MapConfig.Pets = {
	Version = "v6.4-interior-elegance",
	RenderMode = "client",       -- "client" (модели строит MapClientFX)
	StoreName = "PetFactory_Pets_v1",

	BasePower = 1.0,             -- мощность Common-питомца 1 ур.
	LevelGain = 0.08,            -- +8 % мощности за уровень
	MaxLevel = 25,
	MaxEffectBonus = 3.0,        -- кеп множителя дохода/скорости от питомцев
	MaxDiscount = 0.5,           -- кеп скидки от Upgrade-питомцев
	NameMaxLen = 16,
	PartsPerPet = 5,             -- тело + 2 глаза + 2 ушка (клиентские детали)
	PetPartsBudgetPerPlot = 160, -- лимит деталей питомцев на участок при серверном рендере

	Rarities = {
		Common    = { weight = 60, mult = 1.00, color = Color3.fromRGB(230, 230, 230) },
		Uncommon  = { weight = 22, mult = 1.35, color = Color3.fromRGB(120, 220, 120) },
		Rare      = { weight = 12, mult = 1.80, color = Color3.fromRGB( 90, 160, 255) },
		Epic      = { weight =  5, mult = 2.60, color = Color3.fromRGB(190, 110, 255) },
		Legendary = { weight =  1, mult = 4.00, color = Color3.fromRGB(255, 190,  60) },
	},

	Shapes = { Pup = true, Cat = true, Pig = true, Owl = true, Frog = true, Blob = true, Dragon = true, Bot = true },

	-- Пул видов по цехам: каждый открытый слот при входе занимает
	-- случайный вид из своего пула (Hatch в PetService).
	Species = {
		Money = {
			{ id = "Coinpup",  ru = "Монетчик",   shape = "Pup",    body = Color3.fromRGB(255, 205,  70) },
			{ id = "Piggy",    ru = "Копилка",    shape = "Pig",    body = Color3.fromRGB(255, 170, 120) },
			{ id = "Cashcat",  ru = "Кэш-кот",    shape = "Cat",    body = Color3.fromRGB(255, 225, 140) },
		},
		Research = {
			{ id = "Owlby",      ru = "Совёнок",     shape = "Owl",   body = Color3.fromRGB(110, 170, 255) },
			{ id = "Frogessor",  ru = "Жаброфессор", shape = "Frog",  body = Color3.fromRGB(120, 220, 200) },
			{ id = "Beaker",     ru = "Колбик",      shape = "Blob",  body = Color3.fromRGB(150, 200, 255) },
		},
		Upgrade = {
			{ id = "Helix",     ru = "Спиралькин", shape = "Blob",   body = Color3.fromRGB(190, 130, 255) },
			{ id = "Drakonid",  ru = "Драконид",   shape = "Dragon", body = Color3.fromRGB(160, 100, 230) },
			{ id = "Gearbit",   ru = "Шестерёнок", shape = "Bot",    body = Color3.fromRGB(210, 160, 255) },
		},
	},

	-- Только пресеты: свободного текста нет → текст-фильтр не нужен.
	Names = {
		"Бублик", "Пиксель", "Кнопка", "Шейк", "Мурчелло", "Пончик", "Звёздочка", "Болтик",
		"Крош", "Фантик", "Лапусик", "Пружинка", "Снежок", "Огонёк", "Пузырь", "Тучка",
		"Лучик", "Кексик", "Смайл", "Няшка",
	},

	Effects = {
		Money    = { perPower = 0.10 }, -- +10 % дохода хранилища за ед. мощности
		Research = { perPower = 0.08 }, -- +8 % скорости исследований за ед. мощности
		Upgrade  = { perPower = 0.02 }, -- −2 % цены слотов за ед. мощности
	},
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
	MotionDistance       = 150,   -- дальше этой дистанции анимация цеха не считается
	UpdateInterval       = 0.2,
}

MapConfig.Budgets = {
	ServerParts      = 17750,  -- цель v6.4: 30 фабрик + арт-декор «renaissance + elegance»
					  -- v6.2.6 факт: 9847; v6.4: до 260 деталей арт-декора на цех
					  -- (3 цеха × 10 участков) = до +7890 → предел сметы 17647
	HardLimit        = 17800,  -- жёсткий предел с запасом для 3D-декора и эффектов
	PerPlot          = 1700,   -- v6.4: 883 база + 3 × (3 DecoKit + 260 Makeover)
	DecorPerPlotMax  = 6,
	MaxPointLights   = 240,    -- v6.3: MaxPerShop 8 × 3 цеха × 10 участков;
					  -- мягкий свет ламп (LampLight), BasePart-бюджеты не трогает
	MaxEmitters      = 8,
	MaxHighlights    = 2,
	YieldEveryNParts = 150,
	BuildSeconds     = 5,
}

MapConfig.Streaming = {
	TargetRadius = 380,
	MinRadius    = 96,
}

-- ═══════════════════════════════════════════════════════════════
--  ХРАНИЛИЩЕ БАНКА (желтая фабрика)
--  Крыло за задней стеной цеха: круглая дверь на вертикальной петле,
--  манометр и наполнение, которое растёт вместе с деньгами фабрики.
-- ═══════════════════════════════════════════════════════════════
MapConfig.Vault = {
	-- Доход: база фабрики + вклад каждого ОТКРЫТОГО места питомца.
	-- Закрытые места («призрачные» плиты под замком) дохода не дают,
	-- пока их не купят: деньги платят живые питомцы.
	BaseIncome     = 4,       -- монет в секунду у фабрики
	IncomePerSlot  = 15,      -- монет в секунду с каждого открытого места
	IncomeTick     = 0.25,    -- шаг накопления дохода, сек
	VaultShare     = 1.0,     -- доля дохода, уходящая в хранилище

	-- Пороги наполнения: ступени «уровня» хранилища.
	Thresholds = {
		0, 100, 500, 2000, 8000, 30000,
		100000, 300000, 1000000, 3000000, 10000000, 30000000, 100000000,
	},

	-- Дверь хранилища.
	-- Угол ЗНАКОВЫЙ (градусы вокруг вертикальной петли):
	--   + — створка уходит в аннекс (в системе координат цеха это +X),
	--   − — створка уходит в зал цеха (−X).
	-- Петля стоит на краю проёма со стороны −Z, аннекс вынесен за стену
	-- цеха (+X), поэтому створка уходит в аннекс: +105°. Отрицательный
	-- угол загнал бы створку сквозь стену в зал цеха — это проверяет
	-- PlotBuilder.validateInteriors и tools/igra_factories.py.
	DoorAngle    = 105,       -- градусов открытия (створка уходит в аннекс)
	DoorSpeed    = 110,       -- градусов в секунду
	DoorOpenText = "ОТКРЫТО",
	DoorShutText = "ЗАКРЫТО",
	LockedText   = "ЗАПЕРТО",

	-- Манометр: стрелка ходит по логарифму от 0 до Max.
	GaugeMax  = 100000000,
	GaugeSweep = 260,         -- градусов от нуля до максимума

	-- Пост охраны: рычаг запирает хранилище.
	Lockable = true,
}

-- ════════════════════════════════════════════════════════════════════════════
--  ИССЛЕДОВАТЕЛЬСКАЯ ЛАБОРАТОРИЯ
--  Питомцы копят очки знаний, а колба в зале наполняется снизу вверх:
--  0 % — сосуд пуст, 100 % — открыта очередная технология и счёт
--  начинается заново. Источник прогресса — ResearchService.
-- ════════════════════════════════════════════════════════════════════════════
MapConfig.Research = {
	BaseRate      = 0.8,      -- очков знаний в секунду у пустой лаборатории
	RatePerSlot   = 1.4,      -- очков знаний в секунду с каждого открытого места
	PointsPerTech = 120,      -- очков знаний на одну технологию (100 % колбы)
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
	SlotPadBottom = 1.32,
	SlotPadTop = 1.72,
	SlotLockBottom = 1.72,
	SlotLockTop = 2.62,
	Stacks = {
		{ name = "земля → хаб", levels = { "GroundTop", "HubCobbleTop", "HubFloorTop", "HubInlayTop", "HubMosaicTop", "HubMosaicAccentTop" } },
		{ name = "земля → участок", levels = { "GroundTop", "PlotFloorTop", "PlotBorderTop", "PlotPathTop", "PlotPlazaTrimTop", "PlotPlazaTop", "PlotPlazaInlayTop" } },
		{ name = "земля → кольцевая, внутренний грунт и разметка", levels = { "GroundTop", "RingRoadTop", "RingInteriorTop", "RingStripeTop" } },
		{ name = "земля → авеню и разметка", levels = { "GroundTop", "AvenueTop", "AvenueLineTop" } },
		{ name = "пол и площадка слота", levels = { "LabFloorTop", "SlotPadTop" } },
		{ name = "площадка слота и кристалл-замок", levels = { "SlotPadTop", "SlotLockTop" } },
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

-- ════════════════════════════════════════════════════════════════════════════
--  ПРОПЫ ИНТЕРЬЕРА: рамка детали и её AABB в локальных осях цеха
--  Формула ровно та же, что в PlotBuilder.propBox, поэтому validate()
--  и runtime-аудит считают одну и ту же геометрию.
-- ════════════════════════════════════════════════════════════════════════════

function MapConfig.propFrame(prop)
	if prop.kind == "beam" then
		return CFrame.lookAt((prop.pos + prop.to) / 2, prop.to)
	elseif prop.kind == "cyl" then
		local base = CFrame.new(prop.pos)
		if prop.axis == "Y" then
			return base * CFrame.Angles(0, 0, math.rad(90))
		elseif prop.axis == "Z" then
			return base * CFrame.Angles(0, math.rad(90), 0)
		end
		return base
	end
	return CFrame.new(prop.pos)
end

function MapConfig.propSize(prop)
	if prop.kind == "beam" then
		return Vector3.new(prop.size.X, prop.size.Y, (prop.to - prop.pos).Magnitude)
	elseif prop.kind == "cyl" then
		return Vector3.new(prop.size.Z, prop.size.X, prop.size.X)
	end
	return prop.size
end

function MapConfig.propBox(prop)
	local cf = MapConfig.propFrame(prop)
	local half = MapConfig.propSize(prop) / 2
	local right, up, look = cf.RightVector, cf.UpVector, cf.LookVector
	local ex = math.abs(right.X) * half.X + math.abs(up.X) * half.Y + math.abs(look.X) * half.Z
	local ey = math.abs(right.Y) * half.X + math.abs(up.Y) * half.Y + math.abs(look.Y) * half.Z
	local ez = math.abs(right.Z) * half.X + math.abs(up.Z) * half.Y + math.abs(look.Z) * half.Z
	local c = cf.Position
	return {
		x0 = c.X - ex, x1 = c.X + ex,
		y0 = c.Y - ey, y1 = c.Y + ey,
		z0 = c.Z - ez, z1 = c.Z + ez,
	}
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

	-- ── 3. слоты цехов и интерьерные пропы (3D AABB по фактическим размерам)
	local wallT = P.WallThickness
	local cellHalf = MapConfig.Slots.CellHalf
	local cellY0 = MapConfig.SurfaceLevels.SlotPadBottom
	local cellY1 = MapConfig.SurfaceLevels.SlotLockTop
	local function penBox3(a, b)
		local px = math.min(a.x1, b.x1) - math.max(a.x0, b.x0)
		local py = math.min(a.y1, b.y1) - math.max(a.y0, b.y0)
		local pz = math.min(a.z1, b.z1) - math.max(a.z0, b.z0)
		return math.min(px, py, pz)
	end
	local orderedLabKeys = {}
	for key in P.Labs do table.insert(orderedLabKeys, key) end
	table.sort(orderedLabKeys)
	for _, key in orderedLabKeys do
		local L = P.Labs[key]
		local hx, hz = L.size.X / 2, L.size.Z / 2
		local innerX, innerZ = hx - wallT, hz - wallT
		local clearX = innerX - MapConfig.SurfaceLevels.MinGap
		local clearZ = innerZ - MapConfig.SurfaceLevels.MinGap
		local ceilingY = L.size.Y + 0.65 - MapConfig.SurfaceLevels.MinGap

		-- Слотные ячейки: две колонки по пять мест, проход между ними свободен.
		local cells = {}
		for i, cell in L.slots do
			local c = {
				x0 = cell.x - cellHalf, x1 = cell.x + cellHalf,
				y0 = cellY0, y1 = cellY1,
				z0 = cell.z - cellHalf, z1 = cell.z + cellHalf,
			}
			c.name = string.format("%s: ячейка слота %d", key, i)
			table.insert(cells, c)
			chk(c.name .. " × левая стена", -innerX - c.x0)
			chk(c.name .. " × правая стена", c.x1 - innerX)
			chk(c.name .. " × передняя стена", -innerZ - c.z0)
			chk(c.name .. " × задняя стена", c.z1 - innerZ)
		end
		for i = 1, #cells do
			for j = i + 1, #cells do
				chk(cells[i].name .. " × " .. cells[j].name, penBox3(cells[i], cells[j]))
			end
		end

		-- Проход, который обязан остаться чистым (тонкая разметка допускается).
		local a = L.aisle
		local aisle = { x0 = a.x0, x1 = a.x1, y0 = a.y0, y1 = a.y1, z0 = a.z0, z1 = a.z1 }

		-- Пропы интерьера: каждая деталь проверяется по своему AABB.
		local boxes = {}
		for _, prop in L.props do
			local b = MapConfig.propBox(prop)
			table.insert(boxes, { prop = prop, box = b })
			local name = key .. ": " .. prop.name
			chk(name .. " × левая стена", -clearX - b.x0)
			chk(name .. " × правая стена", b.x1 - clearX)
			chk(name .. " × передняя стена", -clearZ - b.z0)
			chk(name .. " × задняя стена", b.z1 - clearZ)
			chk(name .. " ниже пола", MapConfig.SurfaceLevels.LabFloorTop - b.y0)
			chk(name .. " × потолок", b.y1 - ceilingY)
			if not prop.allowDoor then
				chk(name .. " × проход", penBox3(b, aisle))
			end
			for _, cell in cells do
				chk(name .. " × " .. cell.name, penBox3(b, cell))
			end
		end
		for i = 1, #boxes do
			for j = i + 1, #boxes do
				local pa, pb = boxes[i], boxes[j]
				if pa.prop.group ~= pb.prop.group then
					chk(key .. ": " .. pa.prop.name .. " × " .. pb.prop.name, penBox3(pa.box, pb.box))
				end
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

	-- ── 3b. Наружные детали цеха (колба-реактор башни ДНК перед фасадом).
	-- Они стоят снаружи здания, поэтому стены зала их не касаются, но они
	-- не должны залезать в проём, на ступени, на дорожку или в корпус.
	local function labToPlot(key: string, lx: number, lz: number): Vector2
		local L = P.Labs[key]
		local r = math.rad(L.rotY)
		local c, s = math.cos(r), math.sin(r)
		return Vector2.new(L.offset.X + lx * c + lz * s, L.offset.Z - lx * s + lz * c)
	end
	for _, key in ipairs(orderedLabKeys) do
		local L = P.Labs[key]
		if L.exterior then
			local hz = L.size.Z / 2
			-- Зона входа цеха: проём, наличники, порог, ступени, болларды.
			local entry = {
				x0 = -(P.DoorWidth / 2 + 5.5), x1 = P.DoorWidth / 2 + 5.5,
				y0 = 0, y1 = L.size.Y + 8,
				z0 = -(hz + stepOffset + stepDepth), z1 = -(hz - 0.1),
			}
			-- Корпус здания: наружная деталь не должна в него вклиниваться.
			local shell = {
				x0 = -L.size.X / 2, x1 = L.size.X / 2,
				y0 = 0, y1 = L.size.Y + 2,
				z0 = -hz, z1 = hz,
			}
			for _, prop in ipairs(L.exterior) do
				local b = MapConfig.propBox(prop)
				local name = string.format("%s: %s (наружная)", key, prop.name)
				chk(name .. " ниже земли участка", MapConfig.SurfaceLevels.PlotFloorTop - b.y0)
				chk(name .. " × корпус здания", penBox3(b, shell))
				chk(name .. " × зона входа", penBox3(b, entry))
				-- Дорожки заданы в координатах участка: переводим угол цеха.
				local corners = {
					labToPlot(key, b.x0, b.z0), labToPlot(key, b.x1, b.z0),
					labToPlot(key, b.x0, b.z1), labToPlot(key, b.x1, b.z1),
				}
				local px0, px1, pz0, pz1 = corners[1].X, corners[1].X, corners[1].Y, corners[1].Y
				for _, corner in ipairs(corners) do
					px0 = math.min(px0, corner.X)
					px1 = math.max(px1, corner.X)
					pz0 = math.min(pz0, corner.Y)
					pz1 = math.max(pz1, corner.Y)
				end
				local plotBox = { x0 = px0, x1 = px1, y0 = b.y0, y1 = b.y1, z0 = pz0, z1 = pz1 }
				for _, path in P.Paths do
					chk(name .. " × " .. path.name, penBox3(plotBox, {
						x0 = path.x0, x1 = path.x1, y0 = 0, y1 = L.size.Y + 8,
						z0 = path.z0, z1 = path.z1,
					}))
				end
				chk(name .. " за границей участка", math.max(
					math.abs(plotBox.x0) - (half - P.BorderWidth),
					math.abs(plotBox.x1) - (half - P.BorderWidth),
					math.abs(plotBox.z0) - (half - P.BorderWidth),
					math.abs(plotBox.z1) - (half - P.BorderWidth)))
			end
		end
	end
	-- ── 3c. Аннекс-хранилище банка: крыло-хранилище за корпусом цеха.
	-- Крыло стоит в координатах участка, поэтому проверяем его на отмостку
	-- участка, дорожки к фасадам и корпуса соседних цехов: вынести его
	-- за участок или зацепить дорожку нельзя.
	local vaultLab = P.Labs.Money
	local vaultSpec = vaultLab.vault
	if vaultSpec then
		local wallT = P.WallThickness
		local r = math.rad(vaultLab.rotY)
		local c, s = math.cos(r), math.sin(r)
		-- Габариты крыла в локальных осях цеха (x — вглубь, z — вдоль стены).
		local ax0 = vaultSpec.annexX0 - wallT
		local ax1 = vaultSpec.annexX1 + wallT / 2
		local az0 = vaultSpec.annexZ0 - wallT / 2
		local az1 = vaultSpec.annexZ1 + wallT / 2
		-- Углы крыла в координатах участка.
		local minX, maxX = math.huge, -math.huge
		local minZ, maxZ = math.huge, -math.huge
		for _, lx in ipairs({ ax0, ax1 }) do
			for _, lz in ipairs({ az0, az1 }) do
				local px = vaultLab.offset.X + lx * c + lz * s
				local pz = vaultLab.offset.Z - lx * s + lz * c
				minX = math.min(minX, px)
				maxX = math.max(maxX, px)
				minZ = math.min(minZ, pz)
				maxZ = math.max(maxZ, pz)
			end
		end
		-- Внутри отмостки участка.
		local limit = half - P.BorderWidth
		chk("аннекс хранилища: минус X за отмосткой", -limit - minX)
		chk("аннекс хранилища: плюс X за отмосткой", maxX - limit)
		chk("аннекс хранилища: минус Z за отмосткой", -limit - minZ)
		chk("аннекс хранилища: плюс Z за отмосткой", maxZ - limit)
		-- Крыло посажено по центру правой стены: проём — в середине стены,
		-- аннекс — симметричен относительно оси цеха.
		chk("аннекс хранилища: проём не в центре стены", math.abs(vaultSpec.doorZ))
		chk("аннекс хранилища: крыло не симметрично оси цеха",
			math.abs(vaultSpec.annexZ0 + vaultSpec.annexZ1))
		-- Дорожки к фасадам.
		for _, path in P.Paths do
			local ox = math.min(maxX, path.x1) - math.max(minX, path.x0)
			local oz = math.min(maxZ, path.z1) - math.max(minZ, path.z0)
			if ox > EPS and oz > EPS then
				chk("аннекс хранилища × " .. path.name, math.min(ox, oz))
			end
		end
		-- Корпуса соседних цехов (свой цех — родитель крыла, его пропускаем).
		for _, key in ipairs(orderedLabKeys) do
			if key ~= "Money" then
				local b = boxes[key]
				local ox = math.min(maxX, b[4]) - math.max(minX, b[1])
				local oz = math.min(maxZ, b[4]) - math.max(minZ, b[2])
				if ox > EPS and oz > EPS then
					chk("аннекс хранилища × " .. key, math.min(ox, oz))
				end
			end
		end
	end

	if math.abs(MapConfig.Slots.PadSize.Y - (MapConfig.SurfaceLevels.SlotPadTop - MapConfig.SurfaceLevels.SlotPadBottom)) > EPS
		or math.abs(MapConfig.Slots.LockCrystalHeight - (MapConfig.SurfaceLevels.SlotLockTop - MapConfig.SurfaceLevels.SlotLockBottom)) > EPS then
		table.insert(problems, "слот: размеры площадки/замка не совпадают с уровнями SurfaceLevels")
	end
	if MapConfig.Slots.CellHalf < MapConfig.Slots.PadRadius then
		table.insert(problems, "слот: CellHalf меньше радиуса площадки")
	end
	-- Цены открытия мест: длина по числу мест, первые OpenCount — бесплатно,
	-- дальше цена не убывает и строго положительна.
	if #MapConfig.Slots.OpenPrice ~= MapConfig.Slots.Count then
		table.insert(problems, string.format(
			"слот: цен %d, а мест %d", #MapConfig.Slots.OpenPrice, MapConfig.Slots.Count))
	end
	for i = 1, MapConfig.Slots.Count do
		local price = MapConfig.Slots.OpenPrice[i] or 0
		if i <= MapConfig.Slots.OpenCount then
			if price ~= 0 then
				table.insert(problems, string.format("слот: открытое место %d стоит %d", i, price))
			end
		else
			if price <= 0 then
				table.insert(problems, string.format("слот: закрытое место %d не имеет цены", i))
			end
			if i > 1 and price < (MapConfig.Slots.OpenPrice[i - 1] or 0) then
				table.insert(problems, string.format("слот: цена места %d ниже предыдущей", i))
			end
		end
	end
	if MapConfig.Slots.VisibleLocked < 1 then
		table.insert(problems, "слот: VisibleLocked должен быть не меньше 1 (иначе не видно, что покупать)")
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

	-- ── 8a1. аудит границ участка (v6.2.1): допуск — число ≥ 0
	pairs += 1
	if type(P.AuditEpsilon) ~= "number" or P.AuditEpsilon < 0 then
		table.insert(problems, "Plots.AuditEpsilon: должен быть числом ≥ 0")
	end

	-- ── 8a2. потолочный декор v6.2.3: статичен по дизайну ──
	pairs += 1
	local CD = MapConfig.CeilingDecor
	if type(CD) ~= "table" then
		table.insert(problems, "CeilingDecor: блок отсутствует")
	else
		pairs += 1
		if CD.Animate ~= false then
			table.insert(problems, "CeilingDecor.Animate должен быть false (потолочный декор статичен)")
		end
		pairs += 1
		if type(CD.CeilingMountEpsilon) ~= "number" or CD.CeilingMountEpsilon <= 0 or CD.CeilingMountEpsilon > 0.5 then
			table.insert(problems, "CeilingDecor.CeilingMountEpsilon: число в (0; 0.5]")
		end
	end

	-- ── 8d. v6.2.4: конвейер, рама хранилища, красота ──
	-- Все три блока — зеркала данных/строителей: сверяем диапазоны и
	-- согласованность с Labs.Money (штамп/лента/проём).
	local Cv = MapConfig.Conveyor
	pairs += 1
	if type(Cv) ~= "table" then
		table.insert(problems, "Conveyor: блок отсутствует (MapConfig.Conveyor)")
	else
		pairs += 1
		if type(Cv.Press) ~= "table" or not (Cv.Press.Period > (Cv.Press.DownFrac + Cv.Press.HoldFrac) * Cv.Press.Period) then
			table.insert(problems, "Conveyor.Press: нужна таблица с DownFrac + HoldFrac < 1")
		end
		pairs += 1
		if not (Cv.Press.Stroke > 0 and Cv.Press.Stroke <= 5) then
			table.insert(problems, "Conveyor.Press.Stroke: должен быть в (0..5] studs")
		end
		pairs += 1
		if not (Cv.Belt.Length > 0 and Cv.Belt.Speed > 0) then
			table.insert(problems, "Conveyor.Belt: Length и Speed должны быть > 0")
		end
		pairs += 1
		if not (Cv.Ingot.MaxOnBelt >= 1 and Cv.Ingot.MaxOnBelt <= 12) then
			table.insert(problems, "Conveyor.Ingot.MaxOnBelt: диапазон 1..12")
		end
		pairs += 1
		if Cv.MaxPartsPerShop * 3 > MapConfig.Budgets.PerPlot then
			table.insert(problems, "Conveyor: бюджет на цех × 3 цеха превышает Budgets.PerPlot")
		end
		-- зеркало данных: штамп PressHead и слиток PressIngot_1
		local press, ingot
		for _, pr in MapConfig.Plots.Labs.Money.props do
			if pr.name == "PressHead" then press = pr end
			if pr.name == "PressIngot_1" then ingot = pr end
		end
		pairs += 1
		if not (press and press.motion and math.abs(press.motion.period - Cv.Press.Period) < 1e-4) then
			table.insert(problems, "Conveyor.Press.Period не совпадает с MotionPeriod PressHead в данных")
		end
		pairs += 1
		if not (press and press.motion and math.abs(press.motion.amp - Cv.Press.Stroke) < 1e-4) then
			table.insert(problems, "Conveyor.Press.Stroke не совпадает с MotionAmp PressHead в данных")
		end
		pairs += 1
		if not (ingot and ingot.motion and math.abs(ingot.motion.period - 3 * Cv.Press.Period) < 1e-3) then
			table.insert(problems, "Conveyor: период ленты должен быть ровно 3 × периоду штампа (данные PressIngot_1)")
		end
		pairs += 1
		if not (ingot and ingot.motion and math.abs(ingot.motion.amp - Cv.Belt.Length) < 1e-3) then
			table.insert(problems, "Conveyor.Belt.Length не совпадает с MotionAmp travel в данных")
		end
		pairs += 1
		if not (math.abs(Cv.Belt.Speed * 3 * Cv.Press.Period - Cv.Belt.Length) < 0.01) then
			table.insert(problems, "Conveyor.Belt.Speed не равна Length / (3 × Period)")
		end
	end

	local VD = MapConfig.VaultDoor
	pairs += 1
	if type(VD) ~= "table" then
		table.insert(problems, "VaultDoor: блок отсутствует (MapConfig.VaultDoor)")
	else
		pairs += 1
		if not (VD.HoleR > 0 and VD.HoleY > 0) then
			table.insert(problems, "VaultDoor: HoleR и HoleY должны быть > 0")
		end
		pairs += 1
		if VD.Frame.Solid ~= true then
			table.insert(problems, "VaultDoor.Frame.Solid: рама должна быть цельной (Solid = true)")
		end
		pairs += 1
		if not (VD.Frame.Segments >= 8 and VD.Frame.Segments <= 16) then
			table.insert(problems, "VaultDoor.Frame.Segments: диапазон 8..16")
		end
		pairs += 1
		if not (VD.Frame.SeamOverlap > 0 and VD.Frame.SeamOverlap <= 0.5) then
			table.insert(problems, "VaultDoor.Frame.SeamOverlap: диапазон (0..0.5] studs")
		end
		pairs += 1
		if not (VD.Frame.GapEpsilon > 0 and VD.Frame.GapEpsilon <= 0.1) then
			table.insert(problems, "VaultDoor.Frame.GapEpsilon: диапазон (0..0.1] studs")
		end
		pairs += 1
		local vault = MapConfig.Plots.Labs.Money.vault
		if not (vault and math.abs(vault.holeR - VD.HoleR) < 1e-4
			and math.abs(vault.holeY - VD.HoleY) < 1e-4) then
			table.insert(problems, "VaultDoor: HoleR/HoleY не совпадают с Labs.Money.vault")
		end
	end

	local Bt = MapConfig.Beauty
	pairs += 1
	if type(Bt) ~= "table" then
		table.insert(problems, "Beauty: блок отсутствует (MapConfig.Beauty)")
	else
		pairs += 1
		if not (Bt.SnapStep > 0 and Bt.SnapStep <= 1) then
			table.insert(problems, "Beauty.SnapStep: диапазон (0..1] studs")
		end
		pairs += 1
		if not (Bt.Trim.Height > 0 and Bt.Trim.Height <= 2 and Bt.Trim.ColorShade > 0 and Bt.Trim.ColorShade < 1) then
			table.insert(problems, "Beauty.Trim: Height в (0..2], ColorShade в (0..1)")
		end
		pairs += 1
		if not (Bt.Trim.MaxPartsPerShop >= 1 and Bt.Trim.MaxPartsPerShop <= MapConfig.Budgets.DecorPerPlotMax) then
			table.insert(problems, "Beauty.Trim.MaxPartsPerShop: 1..Budgets.DecorPerPlotMax")
		end
		pairs += 1
		if not (Bt.Lights.MaxPerShop >= 0 and Bt.Lights.MaxPerShop <= 8 and Bt.Lights.Range > 0) then
			table.insert(problems, "Beauty.Lights: MaxPerShop 0..8, Range > 0")
		end
		pairs += 1
		if Bt.Lights.MaxPerShop * 3 * MapConfig.Plots.Count > MapConfig.Budgets.MaxPointLights then
			table.insert(problems, "Beauty.Lights: лимит MaxPerShop × цеха превышает Budgets.MaxPointLights")
		end
	end

	-- ── v6.2.5: наследие старого интерьера ──────────────────────────
	local Lc = MapConfig.LegacyCleanup
	pairs += 1
	if type(Lc) ~= "table" then
		table.insert(problems, "LegacyCleanup: блок отсутствует (MapConfig.LegacyCleanup)")
	else
		pairs += 1
		if Lc.Enabled ~= true then
			table.insert(problems, "LegacyCleanup.Enabled: должен быть true")
		end
		pairs += 1
		local patOk, _ = pcall(string.find, "", Lc.IngotNamePattern)
		if not patOk then
			table.insert(problems, "LegacyCleanup.IngotNamePattern: невалидный паттерн")
		end
		-- в данных пропов не должно остаться наследия: пург на сервере
		-- вычищает остатки старой постройки, но генератор не должен
		-- создавать BullionIngot_* с самого начала.
		pairs += 1
		local legacyLeft = 0
		for _, f in ipairs({ "Money", "Research", "Upgrade" }) do
			local L = MapConfig.Plots.Labs[f]
			for _, pr in L.props do
				if type(pr.name) == "string" and string.find(pr.name, Lc.IngotNamePattern) then
					legacyLeft += 1
				end
			end
		end
		if legacyLeft > 0 then
			table.insert(problems, ("LegacyCleanup: в данных осталось наследия ×%d (BullionIngot)"):format(legacyLeft))
		end
	end

	-- ── v6.2.5: палитра по цехам и декор-наборы ──────────────────────
	local IS = MapConfig.InteriorStyle
	pairs += 1
	if type(IS) ~= "table" then
		table.insert(problems, "InteriorStyle: блок отсутствует (MapConfig.InteriorStyle)")
	else
		pairs += 1
		if IS.Enabled ~= true then
			table.insert(problems, "InteriorStyle.Enabled: должен быть true")
		end
		for _, f in ipairs({ "Money", "Research", "Upgrade" }) do
			local st = IS[f]
			pairs += 1
			if type(st) ~= "table" then
				table.insert(problems, ("InteriorStyle.%s: нет набора цветов"):format(f))
			else
				for _, role in ipairs({ "Wall", "Floor", "Trim", "Accent", "Light" }) do
					pairs += 1
					if typeof(st[role]) ~= "Color3" then
						table.insert(problems, ("InteriorStyle.%s.%s: не Color3"):format(f, role))
					end
				end
			end
		end
		local Dk = IS.DecoKit
		pairs += 1
		if type(Dk) ~= "table" then
			table.insert(problems, "InteriorStyle.DecoKit: блок отсутствует")
		else
			pairs += 1
			if not (Dk.MaxPartsPerShop >= 1 and Dk.MaxPartsPerShop <= 3) then
				table.insert(problems, "InteriorStyle.DecoKit.MaxPartsPerShop: 1..3")
			end
			pairs += 1
			if type(Dk.BaseServerParts) ~= "number" or Dk.BaseServerParts < 0 then
				table.insert(problems, "InteriorStyle.DecoKit.BaseServerParts: должен быть ≥ 0")
			end
			pairs += 1
			-- декор-наборы: MaxPartsPerShop × 3 цеха × участков плюс база
			-- сметы до декора не должны пробить жёсткий предел.
			if Dk.MaxPartsPerShop * 3 * MapConfig.Plots.Count + (Dk.BaseServerParts or 0) > MapConfig.Budgets.HardLimit then
				table.insert(problems, "InteriorStyle.DecoKit: бюджет декор-наборов пробивает HardLimit")
			end
		end
		-- v6.3: арт-декор цехов
		local Mkk = IS.Makeover
		pairs += 1
		if type(Mkk) ~= "table" then
			table.insert(problems, "InteriorStyle.Makeover: блок отсутствует")
		else
			pairs += 1
			if Mkk.Enabled ~= true then
				table.insert(problems, "InteriorStyle.Makeover.Enabled: должен быть true")
			end
			pairs += 1
			if not (type(Mkk.MaxPartsPerShop) == "number" and Mkk.MaxPartsPerShop >= 1 and Mkk.MaxPartsPerShop <= 260) then
				table.insert(problems, "InteriorStyle.Makeover.MaxPartsPerShop: 1..260")
			end
			pairs += 1
			if type(Mkk.BaseServerParts) ~= "number" or Mkk.BaseServerParts < 0 then
				table.insert(problems, "InteriorStyle.Makeover.BaseServerParts: должен быть ≥ 0")
			end
			pairs += 1
			local mkParts = if type(Mkk.MaxPartsPerShop) == "number" then Mkk.MaxPartsPerShop else 0
			local dkParts = if type(Dk.MaxPartsPerShop) == "number" then Dk.MaxPartsPerShop else 0
			if (mkParts + dkParts) * 3 * MapConfig.Plots.Count + (Mkk.BaseServerParts or 0) > MapConfig.Budgets.HardLimit then
				table.insert(problems, "InteriorStyle.Makeover: бюджет арт-декора пробивает HardLimit")
			end
		end
	end
	-- Конец валидации v6.2.4 (конвейер, рама, красота).

	-- ── 8b. питомцы v6.2: конфигурация сущностей
	local PET = MapConfig.Pets
	local function petCheck(cond: boolean, msg: string)
		pairs += 1
		if not cond then table.insert(problems, msg) end
	end
	petCheck(type(PET) == "table", "Pets: блок отсутствует")
	if type(PET) == "table" then
		petCheck(type(PET.RenderMode) == "string"
			and (PET.RenderMode == "client" or PET.RenderMode == "server"),
			"Pets.RenderMode: должен быть client или server")
		petCheck(type(PET.BasePower) == "number" and PET.BasePower > 0, "Pets.BasePower должен быть > 0")
		petCheck(type(PET.LevelGain) == "number" and PET.LevelGain >= 0, "Pets.LevelGain должен быть ≥ 0")
		petCheck(type(PET.MaxLevel) == "number" and PET.MaxLevel >= 1, "Pets.MaxLevel должен быть ≥ 1")
		petCheck(type(PET.MaxEffectBonus) == "number" and PET.MaxEffectBonus >= 1, "Pets.MaxEffectBonus должен быть ≥ 1")
		petCheck(type(PET.MaxDiscount) == "number" and PET.MaxDiscount >= 0 and PET.MaxDiscount < 1,
			"Pets.MaxDiscount должен быть в [0, 1)")

		-- Редкости: веса редкостей в сумме дают 100, множитель ≥ 1.
		petCheck(type(PET.Rarities) == "table", "Pets.Rarities отсутствует")
		if type(PET.Rarities) == "table" then
			local weightSum, rarityCount = 0, 0
			for id, r in PET.Rarities do
				rarityCount += 1
				petCheck(type(r) == "table", "Pets.Rarities." .. tostring(id) .. ": не таблица")
				petCheck(type(r.weight) == "number" and r.weight > 0,
					"Pets.Rarities." .. tostring(id) .. ": weight должен быть > 0")
				petCheck(type(r.mult) == "number" and r.mult >= 1,
					"Pets.Rarities." .. tostring(id) .. ": mult должен быть ≥ 1")
				petCheck(typeof(r.color) == "Color3",
					"Pets.Rarities." .. tostring(id) .. ": color не Color3")
				weightSum += if type(r.weight) == "number" then r.weight else 0
			end
			petCheck(rarityCount >= 2, "Pets.Rarities: нужно минимум 2 редкости")
			petCheck(math.abs(weightSum - 100) < 0.001,
				string.format("Pets.Rarities: сумма весов = %.4f (нужно 100)", weightSum))
		end

		-- Цеха: у каждого ≥ 1 вида, id уникальны, форма из белого списка.
		petCheck(type(PET.Shapes) == "table", "Pets.Shapes отсутствует")
		petCheck(type(PET.Species) == "table", "Pets.Species отсутствует")
		petCheck(type(PET.Effects) == "table", "Pets.Effects отсутствует")
		if type(PET.Species) == "table" and type(PET.Shapes) == "table" then
			local seenIds = {}
			for _, factory in ipairs({ "Money", "Research", "Upgrade" }) do
				local pool = PET.Species[factory]
				petCheck(type(pool) == "table" and #pool >= 1,
					"Pets.Species." .. factory .. ": пустой пул видов")
				if type(pool) == "table" then
					for _, sp in ipairs(pool) do
						petCheck(type(sp) == "table" and type(sp.id) == "string" and sp.id ~= "",
							"Pets.Species." .. factory .. ": вид без id")
						local id = type(sp) == "table" and sp.id or "?"
						petCheck(not seenIds[id], "Pets.Species: дубликат id " .. tostring(id))
						seenIds[id] = true
						petCheck(type(sp.ru) == "string" and sp.ru ~= "",
							"Pets.Species." .. tostring(id) .. ": нет русского имени")
						petCheck(PET.Shapes[sp.shape] == true,
							"Pets.Species." .. tostring(id) .. ": неизвестная форма " .. tostring(sp.shape))
						petCheck(typeof(sp.body) == "Color3",
							"Pets.Species." .. tostring(id) .. ": body не Color3")
					end
				end
				local effect = type(PET.Effects) == "table" and PET.Effects[factory] or nil
				petCheck(type(effect) == "table" and type(effect.perPower) == "number" and effect.perPower >= 0,
					"Pets.Effects." .. factory .. ": нет perPower")
			end
		end

		-- Имена-пресеты: не меньше десяти, каждое влезает в NameMaxLen.
		petCheck(type(PET.Names) == "table" and #PET.Names >= 10, "Pets.Names: нужно ≥ 10 имён")
		if type(PET.Names) == "table" and type(PET.NameMaxLen) == "number" then
			for _, n in ipairs(PET.Names) do
				local chars = if type(n) == "string" and utf8 then utf8.len(n) else nil
				petCheck(chars ~= nil and chars >= 1 and chars <= PET.NameMaxLen,
					"Pets.Names: слишком длинное/битое имя: " .. tostring(n))
			end
		end

		-- Смета на питомцев: PartsPerPet × 30 мест участка ≤ бюджета участка
		-- (при клиентском рендере сервер этих деталей не строит вообще).
		if type(PET.PartsPerPet) == "number" and type(PET.PetPartsBudgetPerPlot) == "number" then
			petCheck(PET.PartsPerPet * 30 <= PET.PetPartsBudgetPerPlot,
				string.format("Pets: %d деталей/участок > бюджета %d",
					PET.PartsPerPet * 30, PET.PetPartsBudgetPerPlot))
		end
		if PET.RenderMode == "server" then
			warn(("[MapConfig] Pets: серверный рендер добавит до %d BasePart сверх карты — сверить с лимитом %d")
				:format((PET.PartsPerPet or 0) * 30 * MapConfig.Plots.Count, MapConfig.Budgets.HardLimit))
		end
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
