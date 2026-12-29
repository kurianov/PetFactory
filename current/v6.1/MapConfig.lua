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

MapConfig.Version = "8.43-chicken-egg-and-reactor-fix"
MapConfig.Seed = 20261219

-- ═══════════════════════════════════════════════════════════════
--  МИР
-- ═══════════════════════════════════════════════════════════════
MapConfig.World = {
	Center      = Vector3.new(0, 0, 0),
	GroundSize  = 520,    -- v8.10: ровно квадрат баз 520×520 — за его пределами ничего нет
	PlayRadius  = 250,    -- внутренний радиус игровой зоны (запас до невидимых стен)
	FenceRadius = 260,    -- невидимые стены по внешнему краю заборов баз (±260)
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
--  ХАБ «ДВЕ ПАЛАТКИ»  (r = 104, v8.20)
--  Центральная зона по концепции: покупка яиц и продажа питомцев.
--  Площадь — вложенные круги: брусчатка 90–104 · крем 70–90 ·
--  бирюзовое кольцо 63–70 · крем 46–63 · песок 0–46 (медальон и палатки).
--  v8.9.1: палатки стоят на диаметре круга r = 29, коллинеарном прямой
--  стыка заборов «Кролика» (уч. 7, розовый) и «Лягушки» (уч. 8, зелёный):
--  их общая граница — прямая z = 0 (западная сторона двора), проходящая
--  через центр; диаметр 180° ↔ 0°: запад — «ПОКУПКА ЯИЦ», восток —
--  «ПРОДАЖА ПИТОМЦЕВ», лицом к медальону. Ось север–юг (90°/270°, арка
--  и проход к центру) свободна.
-- ═══════════════════════════════════════════════════════════════
MapConfig.Hub = {
	Radius              = 104,    -- v8.20: кольцо брусчатки 90–104 вмещает перекрёстки аллей у углов круга
	PavedRadius         = 90,     -- внутренний круг плитки, 90–104 — брусчатка
	TealRingRadius      = 70,     -- бирюзовое кольцо на HubInlayTop
	CreamRingRadius     = 63,     -- светлый круг на HubMosaicTop
	PlazaRadius         = 46,     -- песочная площадь под палатками
	MedallionRadius     = 14,     -- бирюзовый круг медальона
	MedallionCoreRadius = 9,      -- кремовое ядро медальона

	TeleportRadius      = 84,     -- v8.8: пады в кругу хаба (на кольце плитки), на лучах к воротам своих участков
	TeleportDiameter    = 11,

	LampCount           = 4,      -- фонари площади на диагоналях
	LampRadius          = 56,
	LampStartAngle      = 45,     -- 45°, 135°, 225°, 315°
	LampFootprintRadius = 1.3,    -- круг для SAT-проверки фонаря

	-- v8.9.1: диаметр палаток задан стыком заборов двух смежных участков —
	-- 7 «Кролик» (розовый забор #FFB3D9) и 8 «Лягушка» (зелёный забор #6BD968):
	-- их общая граница — прямая z = 0, проходящая через центр хаба.
	TentJunctionPlots = { 7, 8 },

	-- v8.36: ЧЕТЫРЕ палатки. Яйца (запад) и питомцы (восток) — на диаметре стыка
	-- заборов «Кролика» и «Лягушки»; улучшения (север) и игрушечное оружие (юг) —
	-- на перпендикулярном диаметре, напротив друг друга.
	Tents = {
		{ key = "Eggs", title = "ПОКУПКА ЯИЦ",      tagline = "ОБЫЧНОЕ · РЕДКОЕ · ПРЕМИУМ · ЛЕГЕНДАРНОЕ · VIP", angle = 180, radius = 29, color = "#F2B436", accent = "#FFE9A8" },
		{ key = "Pets", title = "ПРОДАЖА ПИТОМЦЕВ", tagline = "ПРОДАЙ ПИТОМЦА · ПОЛУЧИ МОНЕТЫ",  angle = 0,   radius = 29, color = "#FF6FA5", accent = "#FFD9E8" },
		{ key = "Upgrades", title = "УЛУЧШЕНИЯ", tagline = "БУСТЫ · ДНК-УЛУЧШЕНИЕ · VIP-РАКЕТА", angle = 270, radius = 29, color = "#2FC4B2", accent = "#C9FFF3" },
		{ key = "Weapons", title = "ИГРУШЕЧНОЕ ОРУЖИЕ", tagline = "БИТА · РУКА · КОЖУРА БАНАНА · МОЛОТОК", angle = 90, radius = 29, color = "#FF7A45", accent = "#FFE0B8" },
	},
	TentWidth           = 24,     -- ширина палатки (X)
	TentDepth           = 14,     -- глубина палатки (Z)
	TentHalfX           = 14.5,   -- полугабарит для SAT-проверки (крыша, плинтус, бочка/ящик)
	TentHalfZ           = 8.8,    -- с учётом приступки с фронта
	Lantern             = { color = "#FFC98A", brightness = 0.6, range = 12 },

}
-- v8.10: квадратная кольцевая, общественные здания, угловые скверы, лес и холмы
-- удалены — за пределами двора (260×260) и восьми баз (квадрат 520×520) ничего нет.
-- ═══════════════════════════════════════════════════════════════
--  ОСИ ДВОРА  (только для проверки палаток; осевых дорожек в v8.3 нет)
-- ═══════════════════════════════════════════════════════════════
MapConfig.Avenues = {
	angles      = { 0, 90, 180, 270 },
	innerRadius = 104,    -- = Hub.Radius (v8.20)
	outerRadius = 260,    -- = BlockHalf
	width       = 12,     -- v8.22: ширина дорожек двора GateWalk снова 12 (как до v8.20); оси — только для проверки палаток
}
-- ═══════════════════════════════════════════════════════════════
--  УЧАСТОК 130×130 (v8.4) — компактные корпуса и фабрики Igra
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

-- ── РАМА ДВЕРИ ХРАНИЛИЩА v8.19 «vault-frame-csg» ──
-- Проём круглый (Labs.Money.vault.holeR), поэтому рама — цельное золотое
-- кольцо: один UnionOperation (GeometryService:SubtractAsync: внешний
-- цилиндр Ø(holeR+1.35)*2 минус внутренний Ø(holeR+0.02)*2, толщина 0.35).
-- Ни сегментов, ни швов, ни зубцов; 1 деталь вместо 11 (−10 деталей/участок).
MapConfig.VaultDoor = {
	HoleR = 3.8,  -- радиус проёма, studs (зеркало Labs.Money.vault.holeR)
	HoleY = 5.12, -- центр проёма по Y (зеркало vault.holeY)
	Frame = {
		Solid = true,       -- v8.19: ОДНА слитная CSG-рама (кольцо, без сегментов и швов)
		Segments = 1,       -- одно цельное кольцо (UnionOperation: цилиндр минус цилиндр)
		SeamOverlap = 0,    -- швов нет
		GapEpsilon = 0.02,  -- допуск, studs (≤0.1)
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
		MaxPerShop = 9,      -- v8.19: 4 лампы + до 4 цветных акцентов + 1 тёплый свет хранилища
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
	Count          = 8,
	StartAngle     = -90,
	Size           = Vector2.new(130, 130),
	Gap            = 0,       -- 0: участки впритык — заборы соседних баз соприкасаются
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
	PlazaOffsetZ   = -18,     -- v8.5: площадь, пульт и цеха сдвинуты к воротам (центр площади z = -18)
	BorderWidth    = 3,       -- отмостка по периметру
	BaseDrop       = 0.40,    -- v8.23: базы опущены на уровень площадки двора: PlotFloorTop 1.00 − BaseDrop = 0.60 = RingRoadTop
	AuditEpsilon   = 0.2,     -- допуск аудита границ участка, studs
	RingRadius     = nil,     -- считается ниже (= 367.7)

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
		offset = Vector3.new(-43, 0, -18),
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
		{ name = "GuardPedestal", group = "guard", kind = "block", pos = Vector3.new(21, 1.82, 5.5), size = Vector3.new(1.4, 1, 1.4), color = Color3.fromHex("#20293C"), material = Enum.Material.Metal, collide = true, shadow = true },
		{ name = "GuardPost", group = "guard", kind = "cyl", pos = Vector3.new(21, 4.05, 5.5), size = Vector3.new(0.5, 0.5, 3.4), axis = "Y", color = Color3.fromHex("#4A5261"), material = Enum.Material.Metal, shadow = true },
		{ name = "GuardLamp", group = "guard", kind = "ball", pos = Vector3.new(21, 6.3, 5.5), size = Vector3.new(0.7, 0.7, 0.7), color = Color3.fromHex("#5BE39B"), material = Enum.Material.Neon, pulse = 0.2, motion = { kind = "blink", amp = 0.45, period = 2.6, phase = 0 } },
		{ name = "GuardLever", group = "guard", kind = "block", pos = Vector3.new(20.9, 5, 4.4), size = Vector3.new(0.35, 0.35, 1.4), color = Color3.fromHex("#FFC642"), material = Enum.Material.Metal, shadow = true, dynamic = true },
		{ name = "GuardPlate", group = "guard", kind = "block", pos = Vector3.new(20.5, 4.6, 5.5), size = Vector3.new(0.16, 0.6, 1.6), color = Color3.fromHex("#10141F"), material = Enum.Material.SmoothPlastic, shadow = true, text = "ПОСТ ОХРАНЫ", textColor = Color3.fromHex("#FFC642"), textFace = "Left" },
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
		{ name = "PromCoreRing", group = "floor", kind = "cyl", pos = Vector3.new(0, 1.36, 7), size = Vector3.new(5.2, 5.2, 0.04), axis = "Y", color = Color3.fromHex("#FFC642"), material = Enum.Material.Neon, allowDoor = true },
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
		-- v8.19: наполненность хранилища (52 слитные CSG-детали) — см. VAULT_FILL_V819 ниже.
		},
	},

	Research = {
		key = "Research",
		offset = Vector3.new(43, 0, -18),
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
		{ name = "ResearchFlaskGlass", group = "flask", kind = "ball", pos = Vector3.new(0, 4.7, 11), size = Vector3.new(6.4, 6.4, 6.4), color = Color3.fromHex("#CFE9F5"), material = Enum.Material.Glass, transparency = 0.72 },
		-- v8.40: колба знаний наполняется в СВОЕЙ (синей) лаборатории Research —
		-- шар-жидкость растёт от нижней точки стеклянной колбы, мениск едет по верху.
		-- transparency = 0: полупрозрачный Neon внутри Glass-колбы Roblox не рисует; 0 — видно всегда.
		{ name = "ResearchFlaskLiquid", group = "flask", kind = "ball", pos = Vector3.new(0, 4.7, 11), size = Vector3.new(5.6, 5.6, 5.6), color = Color3.fromHex("#6FE4FF"), material = Enum.Material.Neon, transparency = 0, dynamic = true, fill = "S" },
		{ name = "ResearchFlaskMeniscus", group = "flask", kind = "cyl", pos = Vector3.new(0, 4.7, 11), size = Vector3.new(5.0, 5.0, 0.12), axis = "Y", color = Color3.fromHex("#E8FBFF"), material = Enum.Material.Neon, transparency = 0, dynamic = true },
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
		{ name = "PromBase", group = "floor", kind = "block", pos = Vector3.new(0, 1.33, -4.55), size = Vector3.new(7.2, 0.02, 23.1), color = Color3.fromHex("#14324A"), material = Enum.Material.Marble, allowDoor = true },
		{ name = "PromRail_L", group = "floor", kind = "block", pos = Vector3.new(-3.75, 1.365, -4.55), size = Vector3.new(0.5, 0.05, 23.1), color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromRail_R", group = "floor", kind = "block", pos = Vector3.new(3.75, 1.365, -4.55), size = Vector3.new(0.5, 0.05, 23.1), color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromInner_L", group = "floor", kind = "block", pos = Vector3.new(-2.45, 1.355, -4.55), size = Vector3.new(0.14, 0.03, 22.2), color = Color3.fromHex("#7DE8FF"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromInner_R", group = "floor", kind = "block", pos = Vector3.new(2.45, 1.355, -4.55), size = Vector3.new(0.14, 0.03, 22.2), color = Color3.fromHex("#7DE8FF"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromCapStart", group = "floor", kind = "block", pos = Vector3.new(0, 1.365, -15.875), size = Vector3.new(8, 0.05, 0.45), color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromDash_1", group = "floor", kind = "block", pos = Vector3.new(0, 1.36, -13.9), size = Vector3.new(0.3, 0.04, 2.2), color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromDash_2", group = "floor", kind = "block", pos = Vector3.new(0, 1.36, -9.225), size = Vector3.new(0.3, 0.04, 2.2), color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromDash_3", group = "floor", kind = "block", pos = Vector3.new(0, 1.36, -4.55), size = Vector3.new(0.3, 0.04, 2.2), color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromDash_4", group = "floor", kind = "block", pos = Vector3.new(0, 1.36, 0.125), size = Vector3.new(0.3, 0.04, 2.2), color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromDash_5", group = "floor", kind = "block", pos = Vector3.new(0, 1.36, 4.8), size = Vector3.new(0.3, 0.04, 2.2), color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromWing_L_1", group = "floor", kind = "block", pos = Vector3.new(-2.6245, 1.33, 7.1), size = Vector3.new(2.751, 0.02, 0.2), color = Color3.fromHex("#14324A"), material = Enum.Material.Marble, allowDoor = true },
		{ name = "PromWing_R_1", group = "floor", kind = "block", pos = Vector3.new(2.6245, 1.33, 7.1), size = Vector3.new(2.751, 0.02, 0.2), color = Color3.fromHex("#14324A"), material = Enum.Material.Marble, allowDoor = true },
		{ name = "PromWing_L_2", group = "floor", kind = "block", pos = Vector3.new(-2.9215, 1.33, 7.325), size = Vector3.new(2.157, 0.02, 0.25), color = Color3.fromHex("#14324A"), material = Enum.Material.Marble, allowDoor = true },
		{ name = "PromWing_R_2", group = "floor", kind = "block", pos = Vector3.new(2.9215, 1.33, 7.325), size = Vector3.new(2.157, 0.02, 0.25), color = Color3.fromHex("#14324A"), material = Enum.Material.Marble, allowDoor = true },
		{ name = "PromWing_L_3", group = "floor", kind = "block", pos = Vector3.new(-3.166, 1.33, 7.6), size = Vector3.new(1.668, 0.02, 0.3), color = Color3.fromHex("#14324A"), material = Enum.Material.Marble, allowDoor = true },
		{ name = "PromWing_R_3", group = "floor", kind = "block", pos = Vector3.new(3.166, 1.33, 7.6), size = Vector3.new(1.668, 0.02, 0.3), color = Color3.fromHex("#14324A"), material = Enum.Material.Marble, allowDoor = true },
		{ name = "PromWing_L_4", group = "floor", kind = "block", pos = Vector3.new(-3.3775, 1.33, 7.925), size = Vector3.new(1.245, 0.02, 0.35), color = Color3.fromHex("#14324A"), material = Enum.Material.Marble, allowDoor = true },
		{ name = "PromWing_R_4", group = "floor", kind = "block", pos = Vector3.new(3.3775, 1.33, 7.925), size = Vector3.new(1.245, 0.02, 0.35), color = Color3.fromHex("#14324A"), material = Enum.Material.Marble, allowDoor = true },
		{ name = "PromWing_L_5", group = "floor", kind = "block", pos = Vector3.new(-3.561, 1.33, 8.3), size = Vector3.new(0.878, 0.02, 0.4), color = Color3.fromHex("#14324A"), material = Enum.Material.Marble, allowDoor = true },
		{ name = "PromWing_R_5", group = "floor", kind = "block", pos = Vector3.new(3.561, 1.33, 8.3), size = Vector3.new(0.878, 0.02, 0.4), color = Color3.fromHex("#14324A"), material = Enum.Material.Marble, allowDoor = true },
		{ name = "PromWing_L_6", group = "floor", kind = "block", pos = Vector3.new(-3.732, 1.33, 8.75), size = Vector3.new(0.536, 0.02, 0.5), color = Color3.fromHex("#14324A"), material = Enum.Material.Marble, allowDoor = true },
		{ name = "PromWing_R_6", group = "floor", kind = "block", pos = Vector3.new(3.732, 1.33, 8.75), size = Vector3.new(0.536, 0.02, 0.5), color = Color3.fromHex("#14324A"), material = Enum.Material.Marble, allowDoor = true },
		{ name = "PromWing_L_7", group = "floor", kind = "block", pos = Vector3.new(-3.874, 1.33, 9.3), size = Vector3.new(0.252, 0.02, 0.6), color = Color3.fromHex("#14324A"), material = Enum.Material.Marble, allowDoor = true },
		{ name = "PromWing_R_7", group = "floor", kind = "block", pos = Vector3.new(3.874, 1.33, 9.3), size = Vector3.new(0.252, 0.02, 0.6), color = Color3.fromHex("#14324A"), material = Enum.Material.Marble, allowDoor = true },
		{ name = "PromHugRing", group = "floor", kind = "cyl", pos = Vector3.new(0, 1.36, 11), size = Vector3.new(9, 9, 0.02), axis = "Y", color = Color3.fromHex("#35C9F2"), material = Enum.Material.Neon, allowDoor = true },
		},
	},

	Upgrade = {
		key = "Upgrade",
		offset = Vector3.new(0, 0, 25),
		size   = Vector3.new(44, 16, 34),
		rotY   = 0,
		label  = "БАШНЯ ДНК",
		signEn = "DNA UPGRADE LAB",
		silhouette = "flask",
		accent  = "#A855F7",
		accent2 = "#6B34B8",
		wall = "#1A1626",
		-- v8.42: возвращены ВСЕ 10 прежних мест (место 1 снова на (-10, -11.6)),
		-- а РЕАКТОР ДНК стал 11-м, всегда открытым местом в центре у колбы.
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
			{ x = 0, z = 11, reactor = true },   -- место 11 — РЕАКТОР ДНК (всегда открыто)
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
		-- v8.40: жидкость реактора — индикатор ДНК питомца в реакторе (заполняет клиент
		-- по ростерам: 0 % — нет питомца, 100 % — хватает ДНК на следующий уровень).
		{ name = "UpgradeFlaskLiquid", group = "flask", kind = "cyl", pos = Vector3.new(0, 5.15, 11), size = Vector3.new(6.2, 6.2, 5.3), axis = "Y", color = Color3.fromHex("#A855F7"), material = Enum.Material.Neon, transparency = 0.42, dynamic = true, fill = "Y" },
		{ name = "UpgradeFlaskMeniscus", group = "flask", kind = "cyl", pos = Vector3.new(0, 5.15, 11), size = Vector3.new(6.6, 6.6, 0.16), axis = "Y", color = Color3.fromHex("#E3CBFF"), material = Enum.Material.Neon, dynamic = true },
		{ name = "PromBase", group = "floor", kind = "block", pos = Vector3.new(0, 1.33, -4.55), size = Vector3.new(7.2, 0.02, 23.1), color = Color3.fromHex("#241638"), material = Enum.Material.Marble, allowDoor = true },
		{ name = "PromRail_L", group = "floor", kind = "block", pos = Vector3.new(-3.75, 1.365, -4.55), size = Vector3.new(0.5, 0.05, 23.1), color = Color3.fromHex("#A855F7"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromRail_R", group = "floor", kind = "block", pos = Vector3.new(3.75, 1.365, -4.55), size = Vector3.new(0.5, 0.05, 23.1), color = Color3.fromHex("#A855F7"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromInner_L", group = "floor", kind = "block", pos = Vector3.new(-2.45, 1.355, -4.55), size = Vector3.new(0.14, 0.03, 22.2), color = Color3.fromHex("#5FF2D0"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromInner_R", group = "floor", kind = "block", pos = Vector3.new(2.45, 1.355, -4.55), size = Vector3.new(0.14, 0.03, 22.2), color = Color3.fromHex("#5FF2D0"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromCapStart", group = "floor", kind = "block", pos = Vector3.new(0, 1.365, -15.875), size = Vector3.new(8, 0.05, 0.45), color = Color3.fromHex("#A855F7"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromDash_1", group = "floor", kind = "block", pos = Vector3.new(0, 1.36, -13.9), size = Vector3.new(0.3, 0.04, 2.2), color = Color3.fromHex("#FF8AE2"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromDash_2", group = "floor", kind = "block", pos = Vector3.new(0, 1.36, -9.225), size = Vector3.new(0.3, 0.04, 2.2), color = Color3.fromHex("#FF8AE2"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromDash_3", group = "floor", kind = "block", pos = Vector3.new(0, 1.36, -4.55), size = Vector3.new(0.3, 0.04, 2.2), color = Color3.fromHex("#FF8AE2"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromDash_4", group = "floor", kind = "block", pos = Vector3.new(0, 1.36, 0.125), size = Vector3.new(0.3, 0.04, 2.2), color = Color3.fromHex("#FF8AE2"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromDash_5", group = "floor", kind = "block", pos = Vector3.new(0, 1.36, 4.8), size = Vector3.new(0.3, 0.04, 2.2), color = Color3.fromHex("#FF8AE2"), material = Enum.Material.Neon, allowDoor = true },
		{ name = "PromWing_L_1", group = "floor", kind = "block", pos = Vector3.new(-2.6245, 1.33, 7.1), size = Vector3.new(2.751, 0.02, 0.2), color = Color3.fromHex("#241638"), material = Enum.Material.Marble, allowDoor = true },
		{ name = "PromWing_R_1", group = "floor", kind = "block", pos = Vector3.new(2.6245, 1.33, 7.1), size = Vector3.new(2.751, 0.02, 0.2), color = Color3.fromHex("#241638"), material = Enum.Material.Marble, allowDoor = true },
		{ name = "PromWing_L_2", group = "floor", kind = "block", pos = Vector3.new(-2.9215, 1.33, 7.325), size = Vector3.new(2.157, 0.02, 0.25), color = Color3.fromHex("#241638"), material = Enum.Material.Marble, allowDoor = true },
		{ name = "PromWing_R_2", group = "floor", kind = "block", pos = Vector3.new(2.9215, 1.33, 7.325), size = Vector3.new(2.157, 0.02, 0.25), color = Color3.fromHex("#241638"), material = Enum.Material.Marble, allowDoor = true },
		{ name = "PromWing_L_3", group = "floor", kind = "block", pos = Vector3.new(-3.166, 1.33, 7.6), size = Vector3.new(1.668, 0.02, 0.3), color = Color3.fromHex("#241638"), material = Enum.Material.Marble, allowDoor = true },
		{ name = "PromWing_R_3", group = "floor", kind = "block", pos = Vector3.new(3.166, 1.33, 7.6), size = Vector3.new(1.668, 0.02, 0.3), color = Color3.fromHex("#241638"), material = Enum.Material.Marble, allowDoor = true },
		{ name = "PromWing_L_4", group = "floor", kind = "block", pos = Vector3.new(-3.3775, 1.33, 7.925), size = Vector3.new(1.245, 0.02, 0.35), color = Color3.fromHex("#241638"), material = Enum.Material.Marble, allowDoor = true },
		{ name = "PromWing_R_4", group = "floor", kind = "block", pos = Vector3.new(3.3775, 1.33, 7.925), size = Vector3.new(1.245, 0.02, 0.35), color = Color3.fromHex("#241638"), material = Enum.Material.Marble, allowDoor = true },
		{ name = "PromWing_L_5", group = "floor", kind = "block", pos = Vector3.new(-3.561, 1.33, 8.3), size = Vector3.new(0.878, 0.02, 0.4), color = Color3.fromHex("#241638"), material = Enum.Material.Marble, allowDoor = true },
		{ name = "PromWing_R_5", group = "floor", kind = "block", pos = Vector3.new(3.561, 1.33, 8.3), size = Vector3.new(0.878, 0.02, 0.4), color = Color3.fromHex("#241638"), material = Enum.Material.Marble, allowDoor = true },
		{ name = "PromHugRing", group = "floor", kind = "cyl", pos = Vector3.new(0, 1.36, 11), size = Vector3.new(9, 9, 0.02), axis = "Y", color = Color3.fromHex("#A855F7"), material = Enum.Material.Neon, allowDoor = true },
		-- v6.3: вывеска поднята к потолку (y 13.0), чтобы из-под неё из входа
		-- читалась вращающаяся спираль ДНК над колбой (makeover).
		},
	},
	},
	-- Дорожки подходят к ступеням, не заходя под них и под корпус.
	-- Границы x/z рассчитаны по наружной кромке внешней ступени.
	-- v8.12–8.13: все дорожки базы — шириной 14, цвета — фабрик (v8.13: плита и мрамор в тон цеха).
	Paths = {
		{ name = "PathMain",  x0 = -7,      z0 = -65,    x1 = 7,       z1 = -38 },
		{ name = "PathSideL", x0 = -22.745, z0 = -25,    x1 = -20,     z1 = -11 },
		{ name = "PathSideR", x0 = 20,      z0 = -25,    x1 = 22.745,  z1 = -11 },
		{ name = "PathBack",  x0 = -7,      z0 = 2,      x1 = 7,       z1 = 4.745 },
	},

	Decor   = { Vector2.new(-54, -54), Vector2.new(54, -54), Vector2.new(-54, 54), Vector2.new(54, 54) },
	Lamps   = { Vector2.new(-18, -58), Vector2.new(18, -58) },
	SpawnPos = Vector3.new(0, 1.5, -57), -- нижняя грань ровно на PlotFloorTop
	TotemSize = Vector2.new(8, 8),
}

-- ═══════════════════════════════════════════════════════════════
--  НАПОЛНЕННОСТЬ ХРАНИЛИЩА v8.19 «vault treasury»
--  VAULT_FILL_V819 — 52 слитные CSG-детали (UnionOperation): в каждой
--  десятки монет, слитков и самоцветов. Декодер ниже превращает компактную
--  запись в обычные пропы vaultProps (kind = "csg", parts/core) и дописывает
--  их в Labs.Money.vaultProps. Наполнение растёт по всем 13 ступеням
--  хранилища: от 100 монет до 100 млн (см. MapConfig.Vault.Thresholds).
-- ═══════════════════════════════════════════════════════════════
local VAULT_FILL_V819 = {
-- v8.19: НАПОЛНЕННОСТЬ ХРАНИЛИЩА — компактная запись CSG-деталей (UnionOperation):
-- name; g — InteriorGroup; r — порог RevealAt; p/s — центр и габарит AABB;
-- c/m — цвет и материал; core — стержень-центр объединения;
-- q — тела: B=блок (cx,cy,cz,sx,sy,sz[,rx,ry,rz]), Y/X/Z=цилиндр (cx,cy,cz,d,len),
-- S=шар (cx,cy,cz,d). Координаты — в локальных осях цеха Money (лабораторные).
	{ name="VaultDais", g="fillDais", r=0, p={38.5,1.65,0}, s={7,0.66,5.6}, c="#8A5A1E", m="Metal", col=1, sh=1, core="Y0.3,0.6", q="B38.5,1.49,0,7,0.34,5.6;B38.5,1.82,0,6.2,0.32,4.8" },
	{ name="VaultDaisTrim", g="fillDais", r=0, p={38.5,1.69,0}, s={7.14,0.22,5.76}, c="#FFC642", m="Metal", sh=1, core="Y0.3,0.2", q="B42,1.69,0,0.14,0.22,5.72;B35,1.69,0,0.14,0.22,5.72;B38.5,1.69,2.81,6.94,0.22,0.14;B38.5,1.69,-2.81,6.94,0.22,0.14;B40.3,1.63,0,3.4,0.08,0.12;B36.7,1.63,0,3.4,0.08,0.12;B38.5,1.63,1.45,0.12,0.08,2.8;B38.5,1.63,-1.45,0.12,0.08,2.8" },
	{ name="VaultStarterCoins", g="fillStart", r=0, p={34.365,1.522,1.675}, s={1.03,0.405,0.77}, c="#F2B63C", m="Metal", sh=1, core="Y0.24,0.3", q="Y34.63,1.38,1.72,0.5,0.12;Y34.2,1.38,1.68,0.46,0.12;Y34.57,1.47,1.74,0.4,0.1;Y34.07,1.38,1.56,0.44,0.12;Y34.25,1.47,1.64,0.38,0.1;Y34.69,1.38,1.48,0.38,0.12;B34.45,1.58,1.9,0.8,0.18,0.32,0,0,8" },
	{ name="VaultCoinHeapA", g="fillCoinA", r=100, p={36.615,2.25,-1.2}, s={1.99,0.54,2.1}, c="#F2B63C", m="Metal", sh=1, core="Y0.24,0.42", q="Y36.05,2.04,-1.85,0.66,0.12;Y36.75,2.04,-1.9,0.7,0.12;Y37.3,2.04,-1.55,0.62,0.12;Y35.95,2.04,-1.2,0.66,0.12;Y36.6,2.04,-1.25,0.72,0.12;Y37.2,2.04,-0.95,0.64,0.12;Y36.15,2.04,-0.62,0.66,0.12;Y36.8,2.04,-0.55,0.68,0.12;Y37.25,2.04,-0.45,0.6,0.12;Y36.2,2.14,-1.6,0.58,0.12;Y36.85,2.14,-1.65,0.62,0.12;Y36.45,2.14,-1.05,0.64,0.12;Y37.05,2.14,-1.1,0.58,0.12;Y36,2.14,-0.95,0.52,0.12;Y36.85,2.14,-0.52,0.56,0.12;Y36.5,2.26,-1.45,0.58,0.12;Y36.95,2.26,-1.3,0.52,0.12;Y36.55,2.26,-0.98,0.56,0.12;Y36.6,2.37,-1.25,0.5,0.12;Y36.9,2.37,-1.05,0.44,0.12;Y36.72,2.47,-1.18,0.42,0.1" },
	{ name="VaultBarStackA", g="fillBarsA", r=500, p={36.615,2.403,1.29}, s={2.03,0.826,1.68}, c="#FFD257", m="Metal", sh=1, core="Y0.3,0.6", q="B36.6,2.1,0.71,2,0.22,0.52;B36.6,2.1,1.29,2,0.22,0.52;B36.6,2.1,1.87,2,0.22,0.52;B36.66,2.3,1,1.94,0.22,0.52;B36.66,2.3,1.58,1.94,0.22,0.52;B36.6,2.5,1.29,1.8,0.22,0.52;B36.95,2.52,1,1.3,0.2,0.42,0,0,-18" },
	{ name="VaultCoinHeapB", g="fillCoinB", r=2000, p={38.825,2.402,-1.235}, s={1.75,0.844,2.05}, c="#E3A52E", m="Metal", sh=1, core="Y0.24,0.62", q="Y38.35,2.04,-1.9,0.62,0.12;Y38.95,2.04,-1.95,0.62,0.12;Y39.4,2.04,-1.62,0.6,0.12;Y38.25,2.04,-1.3,0.6,0.12;Y38.85,2.04,-1.36,0.66,0.12;Y39.36,2.04,-1.02,0.56,0.12;Y38.35,2.04,-0.72,0.6,0.12;Y38.95,2.04,-0.74,0.62,0.12;Y39.38,2.04,-0.5,0.58,0.12;Y38.4,2.15,-1.65,0.6,0.12;Y38.98,2.15,-1.7,0.58,0.12;Y39.33,2.15,-1.3,0.56,0.12;Y38.42,2.15,-1.08,0.64,0.12;Y38.98,2.15,-1.1,0.6,0.12;Y39.32,2.15,-0.68,0.54,0.12;Y38.52,2.27,-1.48,0.58,0.12;Y39.05,2.27,-1.42,0.52,0.12;Y38.65,2.27,-1.04,0.58,0.12;Y39.08,2.27,-0.96,0.5,0.12;Y38.7,2.39,-1.35,0.52,0.12;Y39.03,2.39,-1.15,0.46,0.12;Y38.74,2.39,-1.02,0.46,0.12;Y38.82,2.51,-1.24,0.48,0.12;B38.62,2.66,-1.36,0.82,0.16,0.34,0,0,12;B39,2.64,-1.2,0.72,0.14,0.3,0,0,-10" },
	{ name="VaultBarTower", g="fillBarsB", r=8000, p={38.8,2.631,1.19}, s={1.8,1.282,1.8}, c="#F2B63C", m="Metal", sh=1, core="Y0.3,0.62", q="B38.8,2.1,0.5,1.8,0.22,0.42;B38.8,2.1,0.96,1.8,0.22,0.42;B38.8,2.1,1.42,1.8,0.22,0.42;B38.8,2.1,1.88,1.8,0.22,0.42;B38.8,2.3,0.73,1.74,0.22,0.42;B38.8,2.3,1.19,1.74,0.22,0.42;B38.8,2.3,1.65,1.74,0.22,0.42;B38.8,2.5,0.96,1.62,0.22,0.42;B38.8,2.5,1.42,1.62,0.22,0.42;B38.8,2.7,1.19,1.4,0.22,0.42;B38.8,2.9,1.19,1.1,0.22,0.42;B38.85,3.12,1.22,0.9,0.18,0.34,0,0,8" },
	{ name="VaultCoinHeapC", g="fillCoinC", r=30000, p={40.695,2.331,-1.22}, s={1.39,0.702,1.92}, c="#F2B63C", m="Metal", sh=1, core="Y0.22,0.5", q="Y40.35,2.04,-1.85,0.58,0.12;Y40.85,2.04,-1.9,0.56,0.12;Y41.12,2.04,-1.45,0.54,0.12;Y40.3,2.04,-1.3,0.6,0.12;Y40.82,2.04,-1.35,0.62,0.12;Y41.12,2.04,-0.92,0.5,0.12;Y40.4,2.04,-0.75,0.58,0.12;Y40.9,2.04,-0.8,0.56,0.12;Y40.5,2.04,-0.54,0.56,0.12;Y40.5,2.15,-1.6,0.56,0.12;Y40.98,2.15,-1.58,0.54,0.12;Y40.62,2.15,-1,0.58,0.12;Y41.05,2.15,-0.88,0.48,0.12;Y40.38,2.15,-1.02,0.5,0.12;Y40.68,2.27,-1.38,0.54,0.12;Y40.95,2.27,-1.15,0.46,0.12;Y40.5,2.27,-0.95,0.48,0.12;Y40.75,2.39,-1.28,0.46,0.12;Y40.72,2.39,-1.02,0.42,0.12;B40.8,2.54,-1.15,0.7,0.14,0.3,0,0,-12" },
	{ name="VaultGemTeal", g="fillGemTeal", r=500, p={40.625,2.24,0.465}, s={1.11,0.52,0.71}, c="#3FE0CF", m="Neon", core="Y0.18,0.3", q="S40.35,2.24,0.42,0.52;S40.72,2.2,0.55,0.44;S40.98,2.18,0.35,0.4;S40.55,2.22,0.32,0.42;S40.25,2.16,0.64,0.36" },
	{ name="VaultGemRose", g="fillGemRose", r=8000, p={40.59,2.2,1.325}, s={1.06,0.44,0.59}, c="#FF5FA2", m="Neon", core="Y0.16,0.3", q="S40.28,2.2,1.3,0.44;S40.62,2.17,1.22,0.38;S40.92,2.18,1.38,0.4;S40.55,2.14,1.46,0.32" },
	{ name="VaultGemAzure", g="fillGemAzure", r=100000000, p={40.76,2.28,2.02}, s={1.16,0.6,0.76}, c="#5C8CFF", m="Neon", core="Y0.2,0.4", q="S40.75,2.28,2,0.6;S40.38,2.18,1.88,0.4;S41.05,2.16,1.82,0.36;S40.85,2.14,2.24,0.32;S40.5,2.13,2.12,0.3;S41.2,2.12,2,0.28" },
	{ name="VaultChestWood", g="fillChest", r=2000, p={30.71,2.484,4.1}, s={3.02,2.328,1.86}, c="#7A4B28", m="WoodPlanks", col=1, sh=1, core="B0.9,0.05,0.9", q="B30.5,1.92,4.1,2.6,1.2,1.8;B31.94,2.86,4.1,0.24,1.56,1.86,0,0,-12;B31.8,2.84,4.1,0.1,1.28,1.5,0,0,-12;B32.02,2.88,3.5,0.1,1.3,0.22,0,0,-12;B32.02,2.88,4.7,0.1,1.3,0.22,0,0,-12" },
	{ name="VaultChestGold", g="fillChest", r=2000, p={30.49,2.145,4.1}, s={2.92,1.61,1.86}, c="#FFC642", m="Metal", sh=1, core="B0.5,0.05,0.5", q="B29.17,1.94,3.55,0.1,1.2,0.22;B29.17,1.94,4.65,0.1,1.2,0.22;B29.17,2.4,4.1,0.1,0.2,1.86;B29.1,2.16,4.1,0.14,0.46,0.5;B31.86,2.5,4.1,0.16,0.14,1.76;B31.86,2.72,3.45,0.18,0.46,0.22;B31.86,2.72,4.75,0.18,0.46,0.22;B30.46,2.15,4.1,2.81,0.08,0.16;B31.86,2.3,4.1,0.1,0.4,0.12" },
	{ name="VaultChestCoins", g="fillChest", r=2000, p={30.555,2.836,4.235}, s={1.69,0.652,1.53}, c="#F2B63C", m="Metal", sh=1, core="Y0.2,0.36", q="Y30,2.57,3.85,0.58,0.12;Y30.55,2.57,3.75,0.56,0.12;Y31.1,2.57,3.9,0.54,0.12;Y30.3,2.57,4.35,0.6,0.12;Y30.9,2.57,4.4,0.58,0.12;Y30,2.57,4.62,0.52,0.12;Y31.15,2.57,4.7,0.5,0.12;Y30.56,2.57,4.72,0.56,0.12;Y30.48,2.57,4.03,0.54,0.12;Y30.22,2.68,3.98,0.5,0.12;Y30.72,2.68,3.95,0.52,0.12;Y30.52,2.68,4.42,0.54,0.12;Y30.98,2.68,4.18,0.46,0.12;Y30.18,2.68,4.44,0.46,0.12;Y30.62,2.68,4.78,0.44,0.12;Y30.38,2.79,4.16,0.5,0.12;Y30.84,2.79,4.14,0.44,0.12;Y30.52,2.79,4.58,0.44,0.12;Y30.6,2.9,4.32,0.44,0.12;B30.32,2.98,4.1,0.78,0.18,0.32,0,0,14;B30.86,2.97,4,0.7,0.16,0.28,0,0,-10" },
	{ name="VaultChestSpill", g="fillChest", r=2000, p={28.88,1.512,4.96}, s={1.44,0.384,1.36}, c="#F2B63C", m="Metal", sh=1, core="Y0.18,0.3", q="Y29,1.38,4.85,0.56,0.12;Y28.55,1.38,5.05,0.5,0.12;Y28.4,1.38,4.55,0.48,0.12;Y28.85,1.38,5.38,0.52,0.12;Y29.35,1.38,5.12,0.5,0.12;Y28.95,1.38,4.5,0.44,0.12;Y28.95,1.47,5,0.44,0.1;Y28.6,1.47,4.72,0.4,0.1;B28.86,1.55,5.12,0.72,0.16,0.3,0,0,-12" },
	{ name="VaultChestTeal", g="fillChest", r=8000, p={30.19,3.04,4.165}, s={0.78,0.46,0.63}, c="#3FE0CF", m="Neon", core="B0.1,0.1,0.1", q="S30.15,3.06,4.2,0.42;S30.42,3,4.32,0.32;S29.95,2.96,4,0.3" },
	{ name="VaultChestRuby", g="fillChest", r=30000, p={30.82,3.065,4.355}, s={0.54,0.43,0.59}, c="#FF5FA2", m="Neon", core="B0.08,0.08,0.08", q="S30.75,3.08,4.45,0.4;S30.95,2.99,4.2,0.28" },
	{ name="VaultCartTub_1", g="fillCart1", r=8000, p={34.08,2.423,-5.75}, s={3.58,1.225,1.96}, c="#2B3954", m="Metal", col=1, sh=1, core="Y0.24,0.98", q="B34.5,1.88,-5.75,2.7,0.14,1.9;B34.5,2.42,-4.85,2.7,1.05,0.12;B34.5,2.42,-6.65,2.7,1.05,0.12;B35.79,2.42,-5.75,0.12,1.05,1.9;B33.21,2.42,-5.75,0.12,1.05,1.9;B35.77,2.45,-4.87,0.2,1.15,0.2;B33.23,2.45,-4.87,0.2,1.15,0.2;B35.77,2.45,-6.63,0.2,1.15,0.2;B33.23,2.45,-6.63,0.2,1.15,0.2;B34.5,2.99,-4.85,2.74,0.09,0.16;B34.5,2.99,-6.65,2.74,0.09,0.16;B35.79,2.99,-5.75,0.16,0.09,1.9;B32.78,2.92,-5.13,0.95,0.1,0.1;B32.78,2.92,-6.37,0.95,0.1,0.1;B32.35,2.92,-5.75,0.12,0.12,1.36" },
	{ name="VaultCartWheels_1", g="fillCart1", r=8000, p={34.5,1.66,-5.75}, s={2.56,0.66,2.2}, c="#4A5261", m="Metal", sh=1, core="B0.5,0.07,0.07", q="Z33.55,1.66,-4.73,0.66,0.16;Z33.55,1.66,-6.77,0.66,0.16;B33.55,1.66,-5.75,0.12,0.12,2.04;Z35.45,1.66,-4.73,0.66,0.16;Z35.45,1.66,-6.77,0.66,0.16;B35.45,1.66,-5.75,0.12,0.12,2.04;B34.5,1.66,-5.75,2.06,0.1,0.1" },
	{ name="VaultCartLoad_1", g="fillCart1", r=8000, p={34.535,2.46,-5.78}, s={2.27,0.94,1.36}, c="#FFD257", m="Metal", sh=1, core="Y0.24,0.8", q="Y33.7,2.06,-6.1,0.6,0.14;Y34.25,2.06,-6.15,0.62,0.14;Y34.85,2.06,-6.05,0.6,0.14;Y35.35,2.06,-6.1,0.58,0.14;Y33.75,2.06,-5.45,0.56,0.14;Y34.35,2.06,-5.4,0.6,0.14;Y34.95,2.06,-5.45,0.6,0.14;Y35.4,2.06,-5.5,0.54,0.14;Y33.9,2.18,-5.95,0.56,0.14;Y34.45,2.18,-6,0.58,0.14;Y35,2.18,-5.93,0.56,0.14;Y35.36,2.18,-5.7,0.5,0.14;Y33.95,2.18,-5.5,0.52,0.14;Y34.55,2.18,-5.45,0.56,0.14;Y34.08,2.3,-5.85,0.56,0.14;Y34.65,2.3,-5.8,0.56,0.14;Y35.12,2.3,-5.7,0.48,0.14;Y34.25,2.3,-5.47,0.48,0.14;Y34.8,2.3,-5.45,0.5,0.14;Y34.38,2.42,-5.7,0.52,0.14;Y34.9,2.42,-5.63,0.48,0.14;Y34.05,2.42,-5.55,0.44,0.14;Y34.45,2.54,-5.63,0.46,0.14;Y34.82,2.54,-5.73,0.4,0.14;B34.15,2.72,-5.85,0.95,0.2,0.44,0,0,13;B34.85,2.64,-5.63,0.9,0.18,0.36,0,0,-11;Y34.08,2.86,-5.75,0.5,0.14" },
	{ name="VaultCartTub_2", g="fillCart2", r=30000, p={34.08,2.423,5.75}, s={3.58,1.225,1.96}, c="#2B3954", m="Metal", col=1, sh=1, core="Y0.24,0.98", q="B34.5,1.88,5.75,2.7,0.14,1.9;B34.5,2.42,6.65,2.7,1.05,0.12;B34.5,2.42,4.85,2.7,1.05,0.12;B35.79,2.42,5.75,0.12,1.05,1.9;B33.21,2.42,5.75,0.12,1.05,1.9;B35.77,2.45,6.63,0.2,1.15,0.2;B33.23,2.45,6.63,0.2,1.15,0.2;B35.77,2.45,4.87,0.2,1.15,0.2;B33.23,2.45,4.87,0.2,1.15,0.2;B34.5,2.99,6.65,2.74,0.09,0.16;B34.5,2.99,4.85,2.74,0.09,0.16;B35.79,2.99,5.75,0.16,0.09,1.9;B32.78,2.92,6.37,0.95,0.1,0.1;B32.78,2.92,5.13,0.95,0.1,0.1;B32.35,2.92,5.75,0.12,0.12,1.36" },
	{ name="VaultCartWheels_2", g="fillCart2", r=30000, p={34.5,1.66,5.75}, s={2.56,0.66,2.2}, c="#4A5261", m="Metal", sh=1, core="B0.5,0.07,0.07", q="Z33.55,1.66,6.77,0.66,0.16;Z33.55,1.66,4.73,0.66,0.16;B33.55,1.66,5.75,0.12,0.12,2.04;Z35.45,1.66,6.77,0.66,0.16;Z35.45,1.66,4.73,0.66,0.16;B35.45,1.66,5.75,0.12,0.12,2.04;B34.5,1.66,5.75,2.06,0.1,0.1" },
	{ name="VaultCartLoad_2", g="fillCart2", r=30000, p={34.535,2.46,5.72}, s={2.27,0.94,1.36}, c="#FFD257", m="Metal", sh=1, core="Y0.24,0.8", q="Y33.7,2.06,5.4,0.6,0.14;Y34.25,2.06,5.35,0.62,0.14;Y34.85,2.06,5.45,0.6,0.14;Y35.35,2.06,5.4,0.58,0.14;Y33.75,2.06,6.05,0.56,0.14;Y34.35,2.06,6.1,0.6,0.14;Y34.95,2.06,6.05,0.6,0.14;Y35.4,2.06,6,0.54,0.14;Y33.9,2.18,5.55,0.56,0.14;Y34.45,2.18,5.5,0.58,0.14;Y35,2.18,5.57,0.56,0.14;Y35.36,2.18,5.8,0.5,0.14;Y33.95,2.18,6,0.52,0.14;Y34.55,2.18,6.05,0.56,0.14;Y34.08,2.3,5.65,0.56,0.14;Y34.65,2.3,5.7,0.56,0.14;Y35.12,2.3,5.8,0.48,0.14;Y34.25,2.3,6.03,0.48,0.14;Y34.8,2.3,6.05,0.5,0.14;Y34.38,2.42,5.8,0.52,0.14;Y34.9,2.42,5.87,0.48,0.14;Y34.05,2.42,5.95,0.44,0.14;Y34.45,2.54,5.87,0.46,0.14;Y34.82,2.54,5.77,0.4,0.14;B34.15,2.72,5.65,0.95,0.2,0.44,0,0,13;B34.85,2.64,5.87,0.9,0.18,0.36,0,0,-11;Y34.08,2.86,5.75,0.5,0.14" },
	{ name="VaultCartTub_3", g="fillCart3", r=100000, p={43.93,2.423,0.1}, s={3.58,1.225,1.96}, c="#2B3954", m="Metal", col=1, sh=1, core="Y0.24,0.98", q="B44.35,1.88,0.1,2.7,0.14,1.9;B44.35,2.42,1,2.7,1.05,0.12;B44.35,2.42,-0.8,2.7,1.05,0.12;B45.64,2.42,0.1,0.12,1.05,1.9;B43.06,2.42,0.1,0.12,1.05,1.9;B45.62,2.45,0.98,0.2,1.15,0.2;B43.08,2.45,0.98,0.2,1.15,0.2;B45.62,2.45,-0.78,0.2,1.15,0.2;B43.08,2.45,-0.78,0.2,1.15,0.2;B44.35,2.99,1,2.74,0.09,0.16;B44.35,2.99,-0.8,2.74,0.09,0.16;B45.64,2.99,0.1,0.16,0.09,1.9;B42.63,2.92,0.72,0.95,0.1,0.1;B42.63,2.92,-0.52,0.95,0.1,0.1;B42.2,2.92,0.1,0.12,0.12,1.36" },
	{ name="VaultCartWheels_3", g="fillCart3", r=100000, p={44.35,1.66,0.1}, s={2.56,0.66,2.2}, c="#4A5261", m="Metal", sh=1, core="B0.5,0.07,0.07", q="Z43.4,1.66,1.12,0.66,0.16;Z43.4,1.66,-0.92,0.66,0.16;B43.4,1.66,0.1,0.12,0.12,2.04;Z45.3,1.66,1.12,0.66,0.16;Z45.3,1.66,-0.92,0.66,0.16;B45.3,1.66,0.1,0.12,0.12,2.04;B44.35,1.66,0.1,2.06,0.1,0.1" },
	{ name="VaultCartLoad_3", g="fillCart3", r=100000, p={44.385,2.46,0.07}, s={2.27,0.94,1.36}, c="#FFD257", m="Metal", sh=1, core="Y0.24,0.8", q="Y43.55,2.06,-0.25,0.6,0.14;Y44.1,2.06,-0.3,0.62,0.14;Y44.7,2.06,-0.2,0.6,0.14;Y45.2,2.06,-0.25,0.58,0.14;Y43.6,2.06,0.4,0.56,0.14;Y44.2,2.06,0.45,0.6,0.14;Y44.8,2.06,0.4,0.6,0.14;Y45.25,2.06,0.35,0.54,0.14;Y43.75,2.18,-0.1,0.56,0.14;Y44.3,2.18,-0.15,0.58,0.14;Y44.85,2.18,-0.08,0.56,0.14;Y45.21,2.18,0.15,0.5,0.14;Y43.8,2.18,0.35,0.52,0.14;Y44.4,2.18,0.4,0.56,0.14;Y43.93,2.3,0,0.56,0.14;Y44.5,2.3,0.05,0.56,0.14;Y44.97,2.3,0.15,0.48,0.14;Y44.1,2.3,0.38,0.48,0.14;Y44.65,2.3,0.4,0.5,0.14;Y44.23,2.42,0.15,0.52,0.14;Y44.75,2.42,0.22,0.48,0.14;Y43.9,2.42,0.3,0.44,0.14;Y44.3,2.54,0.22,0.46,0.14;Y44.67,2.54,0.12,0.4,0.14;B44,2.72,0,0.95,0.2,0.44,0,0,13;B44.7,2.64,0.22,0.9,0.18,0.36,0,0,-11;Y43.93,2.86,0.1,0.5,0.14" },
	{ name="VaultBag_1", g="fillBag1", r=8000, p={43.1,2.235,-6.1}, s={1.5,1.83,1.5}, c="#7C6644", m="Fabric", sh=1, core="Y0.24,1.55", q="S43.1,2.07,-6.1,1.5;Y43.1,2.84,-6.1,0.62,0.34;Y43.1,2.84,-6.1,0.78,0.12;Y43.1,3.04,-6.1,0.94,0.22" },
	{ name="VaultBag_2", g="fillBag2", r=30000, p={43.1,2.235,-4.15}, s={1.5,1.83,1.5}, c="#7C6644", m="Fabric", sh=1, core="Y0.24,1.55", q="S43.1,2.07,-4.15,1.5;Y43.1,2.84,-4.15,0.62,0.34;Y43.1,2.84,-4.15,0.78,0.12;Y43.1,3.04,-4.15,0.94,0.22" },
	{ name="VaultBag_3", g="fillBag3", r=100000, p={37,2.235,6.3}, s={1.5,1.83,1.5}, c="#7C6644", m="Fabric", sh=1, core="Y0.24,1.55", q="S37,2.07,6.3,1.5;Y37,2.84,6.3,0.62,0.34;Y37,2.84,6.3,0.78,0.12;Y37,3.04,6.3,0.94,0.22" },
	{ name="VaultBag_4", g="fillBag4", r=300000, p={38.95,2.235,6.3}, s={1.5,1.83,1.5}, c="#7C6644", m="Fabric", sh=1, core="Y0.24,1.55", q="S38.95,2.07,6.3,1.5;Y38.95,2.84,6.3,0.62,0.34;Y38.95,2.84,6.3,0.78,0.12;Y38.95,3.04,6.3,0.94,0.22" },
	{ name="VaultBag_5", g="fillBag5", r=1000000, p={40.9,2.235,6.35}, s={1.5,1.83,1.5}, c="#7C6644", m="Fabric", sh=1, core="Y0.24,1.55", q="S40.9,2.07,6.35,1.5;Y40.9,2.84,6.35,0.62,0.34;Y40.9,2.84,6.35,0.78,0.12;Y40.9,3.04,6.35,0.94,0.22" },
	{ name="VaultBag_6", g="fillBag6", r=3000000, p={45.2,2.235,-2.5}, s={1.5,1.83,1.5}, c="#7C6644", m="Fabric", sh=1, core="Y0.24,1.55", q="S45.2,2.07,-2.5,1.5;Y45.2,2.84,-2.5,0.62,0.34;Y45.2,2.84,-2.5,0.78,0.12;Y45.2,3.04,-2.5,0.94,0.22" },
	{ name="VaultPack_1", g="fillPack1", r=100, p={36.225,1.56,-3.55}, s={1.85,0.46,1.16}, c="#3E8E68", m="SmoothPlastic", sh=1, core="B0.5,0.06,0.5", q="B36.2,1.39,-3.55,1.8,0.11,1.1;B36.2,1.49,-3.55,1.8,0.11,1.1;B36.2,1.59,-3.55,1.8,0.11,1.1;B36.2,1.69,-3.55,1.8,0.11,1.1;B36.25,1.74,-3.55,1.8,0.09,1.1;B36.2,1.56,-3.55,0.44,0.46,1.16" },
	{ name="VaultPack_2", g="fillPack2", r=2000, p={37.625,1.56,3.55}, s={1.85,0.46,1.16}, c="#3E8E68", m="SmoothPlastic", sh=1, core="B0.5,0.06,0.5", q="B37.6,1.39,3.55,1.8,0.11,1.1;B37.6,1.49,3.55,1.8,0.11,1.1;B37.6,1.59,3.55,1.8,0.11,1.1;B37.6,1.69,3.55,1.8,0.11,1.1;B37.65,1.74,3.55,1.8,0.09,1.1;B37.6,1.56,3.55,0.44,0.46,1.16" },
	{ name="VaultPack_3", g="fillPack3", r=100000, p={44.625,1.56,3.3}, s={1.85,0.46,1.16}, c="#3E8E68", m="SmoothPlastic", sh=1, core="B0.5,0.06,0.5", q="B44.6,1.39,3.3,1.8,0.11,1.1;B44.6,1.49,3.3,1.8,0.11,1.1;B44.6,1.59,3.3,1.8,0.11,1.1;B44.6,1.69,3.3,1.8,0.11,1.1;B44.65,1.74,3.3,1.8,0.09,1.1;B44.6,1.56,3.3,0.44,0.46,1.16" },
	{ name="VaultPack_4", g="fillPack4", r=8000, p={33.325,1.56,-3.3}, s={1.85,0.46,1.16}, c="#3E8E68", m="SmoothPlastic", sh=1, core="B0.5,0.06,0.5", q="B33.3,1.39,-3.3,1.8,0.11,1.1;B33.3,1.49,-3.3,1.8,0.11,1.1;B33.3,1.59,-3.3,1.8,0.11,1.1;B33.3,1.69,-3.3,1.8,0.11,1.1;B33.35,1.74,-3.3,1.8,0.09,1.1;B33.3,1.56,-3.3,0.44,0.46,1.16" },
	{ name="VaultPack_5", g="fillPack5", r=30000, p={31.425,1.56,2.35}, s={1.85,0.46,1.16}, c="#3E8E68", m="SmoothPlastic", sh=1, core="B0.5,0.06,0.5", q="B31.4,1.39,2.35,1.8,0.11,1.1;B31.4,1.49,2.35,1.8,0.11,1.1;B31.4,1.59,2.35,1.8,0.11,1.1;B31.4,1.69,2.35,1.8,0.11,1.1;B31.45,1.74,2.35,1.8,0.09,1.1;B31.4,1.56,2.35,0.44,0.46,1.16" },
	{ name="VaultPack_6", g="fillPack6", r=300000, p={43.075,1.56,-2.3}, s={1.85,0.46,1.16}, c="#3E8E68", m="SmoothPlastic", sh=1, core="B0.5,0.06,0.5", q="B43.05,1.39,-2.3,1.8,0.11,1.1;B43.05,1.49,-2.3,1.8,0.11,1.1;B43.05,1.59,-2.3,1.8,0.11,1.1;B43.05,1.69,-2.3,1.8,0.11,1.1;B43.1,1.74,-2.3,1.8,0.09,1.1;B43.05,1.56,-2.3,0.44,0.46,1.16" },
	{ name="VaultPallet_1_Wood", g="fillPallet1", r=300000, p={33.69,1.485,-1}, s={1.92,0.33,2.9}, c="#6B4A2B", m="WoodPlanks", sh=1, core="Y0.2,0.24", q="B33.69,1.42,-2.2,1.9,0.2,0.16;B33.69,1.42,-1,1.9,0.2,0.16;B33.69,1.42,0.2,1.9,0.2,0.16;B32.89,1.58,-1,0.32,0.14,2.9;B33.29,1.58,-1,0.32,0.14,2.9;B33.69,1.58,-1,0.32,0.14,2.9;B34.09,1.58,-1,0.32,0.14,2.9;B34.49,1.58,-1,0.32,0.14,2.9" },
	{ name="VaultPallet_1_Cargo", g="fillPallet1", r=300000, p={33.69,2.04,-0.96}, s={1.8,0.81,2.58}, c="#FFD257", m="Metal", sh=1, core="Y0.24,0.62", q="B33.07,1.74,-1,0.56,0.21,2.5;B33.69,1.74,-1,0.56,0.21,2.5;B34.31,1.74,-1,0.56,0.21,2.5;B33.07,1.94,-0.92,0.56,0.21,2.5;B33.69,1.94,-0.92,0.56,0.21,2.5;B34.31,1.94,-0.92,0.56,0.21,2.5;B33.38,2.14,-1.06,0.56,0.21,2.3;B34,2.14,-1.06,0.56,0.21,2.3;B33.69,2.34,-0.95,0.56,0.21,2" },
	{ name="VaultPallet_1_Straps", g="fillPallet1", r=300000, p={33.69,2.045,-1}, s={1.88,0.95,1.26}, c="#FFC642", m="Metal", sh=1, core="B0.16,0.86,0.16", q="B33.69,2.03,-1.55,1.88,0.92,0.16;B33.69,2.03,-0.45,1.88,0.92,0.16;B33.69,2.46,-1,0.5,0.12,1.26" },
	{ name="VaultPallet_2_Wood", g="fillPallet2", r=1000000, p={38.9,1.485,-5}, s={2.9,0.33,1.92}, c="#6B4A2B", m="WoodPlanks", sh=1, core="Y0.2,0.24", q="B37.7,1.42,-5,0.16,0.2,1.9;B38.9,1.42,-5,0.16,0.2,1.9;B40.1,1.42,-5,0.16,0.2,1.9;B38.9,1.58,-5.8,2.9,0.14,0.32;B38.9,1.58,-5.4,2.9,0.14,0.32;B38.9,1.58,-5,2.9,0.14,0.32;B38.9,1.58,-4.6,2.9,0.14,0.32;B38.9,1.58,-4.2,2.9,0.14,0.32" },
	{ name="VaultPallet_2_Cargo", g="fillPallet2", r=1000000, p={38.94,2.04,-5}, s={2.58,0.81,1.8}, c="#FFD257", m="Metal", sh=1, core="Y0.24,0.62", q="B38.9,1.74,-5.62,2.5,0.21,0.56;B38.9,1.74,-5,2.5,0.21,0.56;B38.9,1.74,-4.38,2.5,0.21,0.56;B38.98,1.94,-5.62,2.5,0.21,0.56;B38.98,1.94,-5,2.5,0.21,0.56;B38.98,1.94,-4.38,2.5,0.21,0.56;B38.84,2.14,-5.31,2.3,0.21,0.56;B38.84,2.14,-4.69,2.3,0.21,0.56;B38.95,2.34,-5,2,0.21,0.56" },
	{ name="VaultPallet_2_Straps", g="fillPallet2", r=1000000, p={38.9,2.045,-5}, s={1.26,0.95,1.88}, c="#FFC642", m="Metal", sh=1, core="B0.16,0.86,0.16", q="B38.35,2.03,-5,0.16,0.92,1.88;B39.45,2.03,-5,0.16,0.92,1.88;B38.9,2.46,-5,1.26,0.12,0.5" },
	{ name="VaultPallet_3_Wood", g="fillPallet3", r=3000000, p={44.65,1.485,5.15}, s={2.9,0.33,1.92}, c="#6B4A2B", m="WoodPlanks", sh=1, core="Y0.2,0.24", q="B43.45,1.42,5.15,0.16,0.2,1.9;B44.65,1.42,5.15,0.16,0.2,1.9;B45.85,1.42,5.15,0.16,0.2,1.9;B44.65,1.58,4.35,2.9,0.14,0.32;B44.65,1.58,4.75,2.9,0.14,0.32;B44.65,1.58,5.15,2.9,0.14,0.32;B44.65,1.58,5.55,2.9,0.14,0.32;B44.65,1.58,5.95,2.9,0.14,0.32" },
	{ name="VaultPallet_3_Cargo", g="fillPallet3", r=3000000, p={44.69,2.04,5.15}, s={2.58,0.81,1.8}, c="#FFD257", m="Metal", sh=1, core="Y0.24,0.62", q="B44.65,1.74,4.53,2.5,0.21,0.56;B44.65,1.74,5.15,2.5,0.21,0.56;B44.65,1.74,5.77,2.5,0.21,0.56;B44.73,1.94,4.53,2.5,0.21,0.56;B44.73,1.94,5.15,2.5,0.21,0.56;B44.73,1.94,5.77,2.5,0.21,0.56;B44.59,2.14,4.84,2.3,0.21,0.56;B44.59,2.14,5.46,2.3,0.21,0.56;B44.7,2.34,5.15,2,0.21,0.56" },
	{ name="VaultPallet_3_Straps", g="fillPallet3", r=3000000, p={44.65,2.045,5.15}, s={1.26,0.95,1.88}, c="#FFC642", m="Metal", sh=1, core="B0.16,0.86,0.16", q="B44.1,2.03,5.15,0.16,0.92,1.88;B45.2,2.03,5.15,0.16,0.92,1.88;B44.65,2.46,5.15,1.26,0.12,0.5" },
	{ name="VaultPallet_4_Wood", g="fillPallet4", r=10000000, p={40.2,1.485,3.95}, s={2.9,0.33,1.92}, c="#6B4A2B", m="WoodPlanks", sh=1, core="Y0.2,0.24", q="B39,1.42,3.95,0.16,0.2,1.9;B40.2,1.42,3.95,0.16,0.2,1.9;B41.4,1.42,3.95,0.16,0.2,1.9;B40.2,1.58,3.15,2.9,0.14,0.32;B40.2,1.58,3.55,2.9,0.14,0.32;B40.2,1.58,3.95,2.9,0.14,0.32;B40.2,1.58,4.35,2.9,0.14,0.32;B40.2,1.58,4.75,2.9,0.14,0.32" },
	{ name="VaultPallet_4_Cargo", g="fillPallet4", r=10000000, p={40.24,2.04,3.95}, s={2.58,0.81,1.8}, c="#FFD257", m="Metal", sh=1, core="Y0.24,0.62", q="B40.2,1.74,3.33,2.5,0.21,0.56;B40.2,1.74,3.95,2.5,0.21,0.56;B40.2,1.74,4.57,2.5,0.21,0.56;B40.28,1.94,3.33,2.5,0.21,0.56;B40.28,1.94,3.95,2.5,0.21,0.56;B40.28,1.94,4.57,2.5,0.21,0.56;B40.14,2.14,3.64,2.3,0.21,0.56;B40.14,2.14,4.26,2.3,0.21,0.56;B40.25,2.34,3.95,2,0.21,0.56" },
	{ name="VaultPallet_4_Straps", g="fillPallet4", r=10000000, p={40.2,2.045,3.95}, s={1.26,0.95,1.88}, c="#FFC642", m="Metal", sh=1, core="B0.16,0.86,0.16", q="B39.65,2.03,3.95,0.16,0.92,1.88;B40.75,2.03,3.95,0.16,0.92,1.88;B40.2,2.46,3.95,1.26,0.12,0.5" },
	{ name="VaultSafeDeposit", g="fillSafe", r=300000, p={45.91,5.95,-0.75}, s={0.18,3.1,6.7}, c="#34465F", m="Metal", sh=1, core="B0.06,0.5,0.5", q="B45.95,5.95,-0.75,0.1,3.1,6.7;B45.88,4.95,-3.5,0.12,0.78,1.02;B45.88,4.95,-2.4,0.12,0.78,1.02;B45.88,4.95,-1.3,0.12,0.78,1.02;B45.88,4.95,-0.2,0.12,0.78,1.02;B45.88,4.95,0.9,0.12,0.78,1.02;B45.88,4.95,2,0.12,0.78,1.02;B45.88,5.95,-3.5,0.12,0.78,1.02;B45.88,5.95,-2.4,0.12,0.78,1.02;B45.88,5.95,-1.3,0.12,0.78,1.02;B45.88,5.95,-0.2,0.12,0.78,1.02;B45.88,5.95,0.9,0.12,0.78,1.02;B45.88,5.95,2,0.12,0.78,1.02;B45.88,6.95,-3.5,0.12,0.78,1.02;B45.88,6.95,-2.4,0.12,0.78,1.02;B45.88,6.95,-1.3,0.12,0.78,1.02;B45.88,6.95,-0.2,0.12,0.78,1.02;B45.88,6.95,0.9,0.12,0.78,1.02;B45.88,6.95,2,0.12,0.78,1.02" },
	{ name="VaultSafeGrille", g="fillSafe", r=30000000, p={45.79,5.95,-0.75}, s={0.08,2.98,6.62}, c="#FFC642", m="Metal", sh=1, core="B0.06,0.5,0.08", q="B45.79,5.45,-0.75,0.08,0.1,6.62;B45.79,6.45,-0.75,0.08,0.1,6.62;B45.79,5.95,-2.95,0.08,2.98,0.1;B45.79,5.95,-1.85,0.08,2.98,0.1;B45.79,5.95,-0.75,0.08,2.98,0.1;B45.79,5.95,0.35,0.08,2.98,0.1;B45.79,5.95,1.45,0.08,2.98,0.1" },
}

do
	local function fillVec3(t)
		return Vector3.new(t[1], t[2], t[3])
	end
	local function fillNums(text: string)
		local list = {}
		for word in string.gmatch(text, "[^,]+") do
			table.insert(list, tonumber(word))
		end
		return list
	end
	local vaultProps = MapConfig.Plots.Labs.Money.vaultProps
	for _, e in ipairs(VAULT_FILL_V819) do
		local pos = fillVec3(e.p)
		local prop = {
			name = e.name,
			group = e.g,
			kind = "csg",
			reveal = e.r,
			pos = pos,
			size = fillVec3(e.s),
			color = Color3.fromHex(e.c),
			material = Enum.Material[e.m],
			collide = e.col == 1,
			shadow = e.sh == 1,
			core = {},
			parts = {},
		}
		local ck = string.sub(e.core, 1, 1)
		local cn = fillNums(string.sub(e.core, 2))
		if ck == "B" then
			prop.core = { kind = "block", s = Vector3.new(cn[1], cn[2], cn[3]) }
		else
			prop.core = { kind = "cyl", axis = ck, s = Vector3.new(cn[1], cn[1], cn[2]) }
		end
		for item in string.gmatch(e.q, "[^;]+") do
			local k = string.sub(item, 1, 1)
			local n = fillNums(string.sub(item, 2))
			local o = Vector3.new(n[1] - pos.X, n[2] - pos.Y, n[3] - pos.Z)
			if k == "B" then
				local sp = { kind = "block", o = o, s = Vector3.new(n[4], n[5], n[6]) }
				if n[7] or n[8] or n[9] then
					sp.rot = Vector3.new(n[7] or 0, n[8] or 0, n[9] or 0)
				end
				table.insert(prop.parts, sp)
			elseif k == "S" then
				table.insert(prop.parts, { kind = "ball", o = o, s = Vector3.new(n[4], n[4], n[4]) })
			else
				table.insert(prop.parts, { kind = "cyl", axis = k, o = o, s = Vector3.new(n[4], n[4], n[5]) })
			end
		end
		table.insert(vaultProps, prop)
	end
end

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
	Count = 11,                  -- v8.42: 10 обычных мест + место-реактор (11) в цехе Upgrade
	OpenCount = 3,
	PaidCount = 10,              -- v8.42: покупаются только места 1…10 (OpenPrice)
	ReactorSlot = 11,            -- v8.42: РЕАКТОР ДНК в цехе Upgrade — всегда открыт и бесплатен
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
--  ПИТОМЦЫ v8.25: 8 универсальных покровителей, 5 ступеней эволюции (+10% и новое имя/вид за ступень),
--  уровень +10% за ур. (до 25), исследования +2% за технологию (≤ +20%); см. v8.33–v8.36.
-- ═══════════════════════════════════════════════════════════════
MapConfig.Pets = {
	Version = "v8.43-chicken-egg-and-reactor-fix",
	RenderMode = "client",       -- "client" (модели строит MapClientFX)
	StoreName = "PetFactory_Pets_v1",

	BasePower = 1.0,             -- мощность питомца с 10% производительности, 1 ур.
	PowerPerPct = 0.1,           -- 1% производительности = 0.1 мощности (Power = Pct × PowerPerPct)
	LevelGain = 0.10,            -- v8.25: +10% производительности за каждый уровень (концепция)
	MaxLevel = 25,
	RarityBonusPct = 10,         -- v8.25: каждая новая ступень редкости = +10% производительности
	ResearchBonusMaxPct = 20,    -- v8.25: исследования — максимум +20% ко всем питомцам
	ResearchStepPct = 2,         -- v8.25: за одно открытие технологии +2% (в концепции +1..5%)
	VipMult = 1.5,               -- v8.25: пример концепции ×1.5 (в v8.33 заменён аддитивными бустами магазина: +5% / +20%)
	DnaUpgradeBonusPct = 10,     -- v8.33: «ДНК-улучшение» магазина — +10% к базе одного питомца навсегда (1 раз)
	MaxEffectBonus = 3.0,        -- кеп множителя дохода/скорости от питомцев
	MaxDiscount = 0.5,           -- кеп скидки от Upgrade-питомцев
	-- v8.26: скупка питомцев в палатке «ПРОДАЖА ПИТОМЦЕВ» (KioskService).
	-- Цена продажи = CoinsPerPct × производительность питомца БЕЗ бонуса
	-- исследований (%, ступень и уровень уже внутри), не ниже MinPrice.
	-- 6 монет за 1%: Котёнок Common 1 ур. = 60 $ (яйцо стоит 100 $) —
	-- перепродажа яиц не выгоднее покупки, скупка лишь возвращает часть монет.
	Sale = { CoinsPerPct = 6, MinPrice = 10 },
	NameMaxLen = 16,
	PartsPerPet = 18,            -- v8.25: тело + глаза + детали вида (уши/клюв/хвост/плавники) + аура/корона/крылья ступени
	PetPartsBudgetPerPlot = 560, -- лимит деталей питомцев на участок при серверном рендере

	-- Ступени эволюции (редкости) по концепции: Common → Rare → Epic → Legendary →
	-- Mythical. stage — номер ступени (0..4): +10% производительности за ступень;
	-- weight — вес выпадения из яйца (в сумме 100); mult — оставлен для совместимости
	-- (множитель редкости заменён аддитивным бонусом ступени).
	RarityOrder = { "Common", "Rare", "Epic", "Legendary", "Mythical" },
	Rarities = {
		Common    = { stage = 0, weight = 50, mult = 1.00, color = Color3.fromRGB(230, 230, 230) },
		Rare      = { stage = 1, weight = 28, mult = 1.00, color = Color3.fromRGB( 90, 160, 255) },
		Epic      = { stage = 2, weight = 15, mult = 1.00, color = Color3.fromRGB(190, 110, 255) },
		Legendary = { stage = 3, weight =  6, mult = 1.00, color = Color3.fromRGB(255, 190,  60) },
		Mythical  = { stage = 4, weight =  1, mult = 1.00, color = Color3.fromRGB(255,  90, 200) },
	},

	-- ДНК-прокачка (биологическая лаборатория): стоимость уровня L → L+1 и
	-- эволюции ступени s → s+1 (ДНК копится на игроке, ключ "dna" в сейве питомцев).
	DnaLevelBase = 40,           -- стоимость 1 → 2 уровня
	DnaLevelGrowth = 1.35,       -- рост стоимости каждого следующего уровня
	DnaEvolveBase = 250,         -- стоимость Common → Rare
	DnaEvolveGrowth = 2.2,       -- рост стоимости каждой следующей ступени
	-- v8.27: питомцы — единственный источник дохода. Башня ДНК (цех Upgrade)
	-- приносит ДНК в секунду = сумма производительностей (%) её питомцев × это число.
	DnaPerPctPerSec = 0.1,

	Shapes = {
		Cat = true, Dog = true, Parrot = true, Fish = true,
		Panda = true, Fox = true, Rabbit = true, Frog = true,
	},

	-- Восемь питомцев-покровителей (порядок = номера участков 1..8):
	-- id, участок, русское имя вида, форма для клиентского рендера, цвет тела
	-- (акцент своей базы), базовая производительность % и цепочка названий
	-- эволюции по ступеням RarityOrder = Common, Rare, Epic, Legendary, Mythical.
	Patrons = {
		{ id = "Cat", plot = 1, ru = "Котик", shape = "Cat", body = Color3.fromHex("#FF6B6B"), basePct = 10,
		  evolve = { "Котёнок", "Милый котёнок", "Магическая сфинксовая кошка", "Древний магический сфинкс", "Мифическая демоническая кошка" } },
		{ id = "Dog", plot = 2, ru = "Собачка", shape = "Dog", body = Color3.fromHex("#FFA45C"), basePct = 12,
		  evolve = { "Щенок", "Пушистый щенок", "Боевой пиратский пёс", "Механическая собака", "Мифическая кибер-собака" } },
		{ id = "Parrot", plot = 3, ru = "Попугай", shape = "Parrot", body = Color3.fromHex("#FFD93D"), basePct = 8,
		  evolve = { "Попугай", "Зелёный попугай", "Тропический парусник", "Неоновый эльфийский птичий бог", "Мифическая райская птица" } },
		{ id = "Fish", plot = 4, ru = "Рыбка", shape = "Fish", body = Color3.fromHex("#4CC9F0"), basePct = 6,
		  evolve = { "Рыбка", "Дворовая рыбка", "Океанический дракончик", "Неоновый магический океанский дракон", "Мифическая кибер-рыбка" } },
		{ id = "Panda", plot = 5, ru = "Панда", shape = "Panda", body = Color3.fromHex("#E9ECF2"), basePct = 11,
		  evolve = { "Пандочка", "Пушистая пандочка", "Бамбуковый мастер-панда", "Лунный император-панда", "Мифическая звёздная панда" } },
		{ id = "Fox", plot = 6, ru = "Лисёнок", shape = "Fox", body = Color3.fromHex("#FF8A3D"), basePct = 9,
		  evolve = { "Лисёнок", "Рыжий лисёнок", "Огненный хитрый лис", "Девятихвостый кицунэ", "Мифический солнечный кицунэ" } },
		{ id = "Rabbit", plot = 7, ru = "Кролик", shape = "Rabbit", body = Color3.fromHex("#FFB3D9"), basePct = 7,
		  evolve = { "Кролик", "Пушистый кролик", "Лунный зайчик", "Космический лунный кролик", "Мифический звёздный кролик" } },
		{ id = "Frog", plot = 8, ru = "Лягушка", shape = "Frog", body = Color3.fromHex("#6BD968"), basePct = 5,
		  evolve = { "Лягушонок", "Зелёный лягушонок", "Болотный принц-жаба", "Король квакш", "Мифический золотой жабий дракон" } },
	},

	-- Только пресеты: свободного текста нет → текст-фильтр не нужен.
	Names = {
		"Бублик", "Пиксель", "Кнопка", "Шейк", "Мурчелло", "Пончик", "Звёздочка", "Болтик",
		"Крош", "Фантик", "Лапусик", "Пружинка", "Снежок", "Огонёк", "Пузырь", "Тучка",
		"Лучик", "Кексик", "Смайл", "Няшка",
	},

	-- Эффекты лабораторий (все питомцы универсальны — любой работает в любом цехе):
	Effects = {
		Money    = { perPower = 0.10 }, -- +10 % дохода хранилища за ед. мощности (10% производительности)
		Research = { perPower = 0.08 }, -- +8 % скорости исследований за ед. мощности
		Upgrade  = { perPower = 0.02 }, -- −2 % цены слотов за ед. мощности
	},
}

-- v8.25: все питомцы универсальны — пул каждого цеха состоит из всех восьми
-- покровителей (любой питомец может жить в любой лаборатории).
MapConfig.Pets.Species = {
	Money = MapConfig.Pets.Patrons,
	Research = MapConfig.Pets.Patrons,
	Upgrade = MapConfig.Pets.Patrons,
}

-- v8.27: стартовый капитал нового игрока. Пассивного дохода больше нет,
-- поэтому без стартовых монет нельзя было бы купить первое яйцо (100 $).
-- 500 $ = два Обычных яйца (или одно Редкое — на выбор игрока).
MapConfig.Economy = {
	StartCoins = 500,
}


-- ═══════════════════════════════════════════════════════════════
--  МАГАЗИН УЛУЧШЕНИЙ v8.33 (цены в монетах $; палатка «УЛУЧШЕНИЯ» с v8.36): бусты, ДНК-улучшение, VIP-ракета.
-- ═══════════════════════════════════════════════════════════════
MapConfig.Shop = {
	Order = { "ResearchBoost", "DnaUpgrade", "VipBoost", "VipRocket" },
	ResearchBoost = { id = "ResearchBoost", name = "Буст исследования", price = 1000, hours = 1, mult = 0.05,
		desc = "+5% ко всем питомцам на 1 час" },
	DnaUpgrade    = { id = "DnaUpgrade", name = "ДНК-улучшение", price = 2500, bonusPct = 10,
		desc = "+10% производительности питомца в руках навсегда" },
	VipBoost      = { id = "VipBoost", name = "VIP Буст", price = 100000, hours = 24, mult = 0.20,
		desc = "+20% ко всем питомцам на 24 часа" },
	VipRocket     = { id = "VipRocket", name = "VIP-ракета «Комета»", robux = 1200, passId = 0, flySpeed = 55,
		desc = "Космическая ракета-ранец с пламенем (Game Pass за Robux)" },
}

-- v8.34 СЕЗОНЫ: сезонное яйцо (киоск) → питомец Rarity с шансом Mythical; флаг season = звёздный вид, ★ в музее, pets.seasonal[N].
MapConfig.Season = {
	Number = 1, Name = "Звёздная кузница",
	Start = 1798416000, Days = 90, -- 2026-12-28 00:00 UTC + 90 дней
	EggName = "Звёздное яйцо", EggDesc = "лимитированный питомец сезона, шанс Mythical 25%",
	Price = 75000, Rarity = "Legendary", MythicalChance = 0.25,
	Color = Color3.fromHex("#FFD24A"), StarColor = Color3.fromHex("#FFE98A"),
}
-- v8.36 ИГРУШЕЧНЫЕ ОРУЖИЯ (палатка «ИГРУШЕЧНОЕ ОРУЖИЕ», юг хаба; бой по ЛКМ с пустыми руками)
MapConfig.Weapons = {
	Order = { "Bat", "Hand", "Banana", "Hammer" },
	MaxHP = 100, RegenDelay = 5, RegenPerSec = 12, KODuration = 2.5, SpawnProtect = 3,
	Bat    = { id = "Bat",    name = "Надувная бита",   price = 500,  damage = 12, knockback = 38, cooldown = 1.1, range = 8, color = Color3.fromHex("#FF6B6B"), desc = "Звонкая игрушечная бита: 12 урона, сильно отбрасывает" },
	Hand   = { id = "Hand",   name = "Огромная рука",   price = 750,  damage = 7,  knockback = 60, cooldown = 0.9, range = 7, color = Color3.fromHex("#FFB347"), desc = "Поролоновая ладонь: 7 урона, отправляет в далёкий полёт" },
	Banana = { id = "Banana", name = "Кожура банана",   price = 400,  damage = 5,  knockback = 30, cooldown = 2.5, range = 6, trapRadius = 2.6, trapLife = 25, maxTraps = 3, color = Color3.fromHex("#FFD93D"), desc = "Бросьте под ноги: кто наступит — поскользнётся" },
	Hammer = { id = "Hammer", name = "Пищалка-молоток", price = 1000, damage = 9,  knockback = 26, cooldown = 0.8, range = 7, color = Color3.fromHex("#7FE3C4"), desc = "Пищащий молоток: 9 урона, быстрый замах" },
}

-- v8.34 ЗАДАНИЯ: сброс в 00:00 UTC; стрик = дни подряд с активностью; награда ×(1 + 0.10×(стрик−1)), ≤ ×2.
MapConfig.Quests = {
	StreakBonusPerDay = 0.10, StreakBonusMax = 1.0,
	List = {
		{ id = "hatch",  name = "Открой яйца", target = 3, rewardCoins = 150, rewardDna = 20 },
		{ id = "place",  name = "Поставь питомцев на места", target = 2, rewardCoins = 120, rewardDna = 15 },
		{ id = "sell",   name = "Продай питомцев", target = 2, rewardCoins = 200, rewardDna = 25 },
		{ id = "evolve", name = "Эволюционируй питомца", target = 1, rewardCoins = 300, rewardDna = 40 },
	},
}
-- v8.34 СПУТНИК: питомец из bag летает рядом; каждые Period с — «пылинка»: +Coins $ и +Dna ДНК.
MapConfig.Companion = { Period = 8, Coins = 12, Dna = 1 }
-- v8.34 СКИНЫ ЦЕХОВ: очки музея = |collection|; скин открывается с points; бонус к доходу +1% за 5 очков (≤ 8%).
MapConfig.Skins = {
	Order = { "classic", "gold", "amethyst", "aurora", "star" },
	BonusPerStep = 0.01, CollectionStep = 5, BonusMax = 0.08,
	classic  = { id = "classic",  name = "Классика",         points = 0,  color = Color3.fromHex("#FFC642"), accent = Color3.fromHex("#FFE3A8") },
	gold     = { id = "gold",     name = "Золотой цех",      points = 3,  color = Color3.fromHex("#FFD24A"), accent = Color3.fromHex("#FFF2B8") },
	amethyst = { id = "amethyst", name = "Аметистовый цех",  points = 8,  color = Color3.fromHex("#B15CFF"), accent = Color3.fromHex("#E2CCFF") },
	aurora   = { id = "aurora",   name = "Северное сияние",  points = 15, color = Color3.fromHex("#4CF0D0"), accent = Color3.fromHex("#FF8FD8") },
	star     = { id = "star",     name = "Звёздная кузница", points = 25, color = Color3.fromHex("#FFE98A"), accent = Color3.fromHex("#FFFFFF") },
}
-- v8.34 ГЛОБАЛЬНЫЙ РЕЙТИНГ: OrderedDataStore, ключ "<userId>|<name>" → Power; кэш топа TopCacheSec.
MapConfig.Rating = { GlobalStore = "PetFactory_GlobalPower_v1", GlobalTop = 50, ShowTop = 20, UpdateEvery = 25, TopCacheSec = 10 }

-- v8.29: быстрое меню (hotbar) — 10 слотов на клавишах 1…9, 0: яйца и
-- питомцы из инвентаря. Нажатие клавиши/клик берёт предмет в руки
-- («Взять»), повторное — убирает обратно; ёмкость слотов = Hotbar.Slots.
MapConfig.Hotbar = {
	Slots = 10,
}

MapConfig.Thresholds = {
	Trophies = {
		{ key = "BRONZE", amount = 1000,      color = Color3.fromHex("#CD7F32"), height = 1 },
		{ key = "SILVER", amount = 100000,    color = Color3.fromHex("#C8D0DA"), height = 2 },
		{ key = "GOLD",   amount = 10000000,  color = Color3.fromHex("#FFC93C"), height = 3 },
	},
	-- v8.27: пять яиц — по одному на каждую ступень эволюции. Яйцо rarity
	-- даёт питомца РОВНО этой ступени (случайный вид из 8 покровителей,
	-- шанс 1/8, уровень 1): Обычное → Common, Редкое → Rare, Премиум → Epic,
	-- Легендарное → Legendary, VIP → Mythical. Цена в монетах растёт по ступеням.
	Eggs = {
		{ id = "Common",    name = "Обычное",     rarity = "Common",    price = 100,    color = Color3.fromHex("#EDE7D9"),
		  desc = "Питомец ступени Common" },
		{ id = "Rare",      name = "Редкое",      rarity = "Rare",      price = 1000,   color = Color3.fromHex("#3FA9F5"),
		  desc = "Питомец ступени Rare" },
		{ id = "Premium",   name = "Премиум",     rarity = "Epic",      price = 10000,  color = Color3.fromHex("#B15CFF"),
		  desc = "Питомец ступени Epic" },
		{ id = "Legendary", name = "Легендарное", rarity = "Legendary", price = 50000,  color = Color3.fromHex("#FF8C42"),
		  desc = "Питомец ступени Legendary" },
		{ id = "Vip",       name = "VIP",         rarity = "Mythical",  price = 200000, color = Color3.fromHex("#FFC93C"),
		  desc = "Питомец ступени Mythical" },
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
	MaxPointLights   = 248,    -- v6.3: MaxPerShop 8 × 3 цеха × 10 участков = 240;
					  -- v7.3: + 8 огней площади (4 фонаря + 4 фонарика палаток, LampLight);
					  -- мягкий свет ламп не BasePart — смету деталей не трогает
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
	-- v8.27: ПИТОМЦЫ — ЕДИНСТВЕННЫЙ ИСТОЧНИК ДОХОДА. Пассивного дохода
	-- (база фабрики, вклад открытых мест) больше нет: пустой цех Money даёт
	-- 0 монет в секунду. Доход в секунду = сумма производительностей (%)
	-- питомцев, стоящих в Money-цехе, × CoinsPerPctPerSec:
	--   Котёнок Common 1 ур. 10% → 5 монет/с · Собачка 12% → 6 · Эпический 30% → 15.
	CoinsPerPctPerSec = 0.5,  -- монет в секунду за 1% производительности питомца Money-цеха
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

	-- v8.33: ОГРАБЛЕНИЕ ХРАНИЛИЩА (концепция: «из его хранилища можно украсть
	-- деньги, игрок-владелец может закрыть его на время по кнопке рядом»).
	-- Чужой игрок у ОТКРЫТОГО и НЕЗАПЕРТОГО хранилища забирает Percent
	-- баланса (не больше MaxSteal), но не чаще раза в Cooldown секунд.
	-- Рычаг охраны запирает дверь и мгновенно запрещает кражу.
	Steal = { Enabled = true, Percent = 0.10, MinBalance = 50, MaxSteal = 25000, Cooldown = 20 },
}

-- ════════════════════════════════════════════════════════════════════════════
--  ИССЛЕДОВАТЕЛЬСКАЯ ЛАБОРАТОРИЯ
--  Питомцы копят очки знаний, а колба в зале наполняется снизу вверх:
--  0 % — сосуд пуст, 100 % — открыта очередная технология и счёт
--  начинается заново. Источник прогресса — ResearchService.
-- ════════════════════════════════════════════════════════════════════════════
MapConfig.Research = {
	-- v8.27: знания тоже приносят ТОЛЬКО питомцы Research-цеха:
	-- очков знаний в секунду = сумма их производительностей (%) × PointsPerPctPerSec.
	-- Пустая лаборатория даёт 0. v8.40: темп снижен в ~19 раз — один обычный
	-- питомец 10% даёт 0.1333 очка/с и наполняет колбу (120 очков) за 15 минут
	-- (Собачка 12% — ~12.5 мин, Попугай 8% — ~19 мин; больше питомцев — быстрее).
	PointsPerPctPerSec = 0.01333, -- очков знаний в секунду за 1% производительности питомца Research-цеха
	PointsPerTech = 120,      -- очков знаний на одну технологию (100 % колбы)
	-- v8.33: журнал исследований — имена технологий по порядку открытия
	-- (каждое открытие = ResearchStepPct = +2% ко всем питомцам, максимум +20%).
	TechNames = {
		"Умные кормушки", "Тёплый инкубатор", "Шпаргалка по ДНК", "Автопоилка", "Мягкие лежанки",
		"Генератор ласки", "Квантовый мяч", "Хрустальная скорлупа", "Звёздный корм", "Секрет фабрики",
	},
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
	HubMedallionTop = 1.16,
	HubMedallionCoreTop = 1.24,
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
		{ name = "земля → хаб", levels = { "GroundTop", "HubCobbleTop", "HubFloorTop", "HubInlayTop", "HubMosaicTop", "HubMosaicAccentTop", "HubMedallionTop", "HubMedallionCoreTop" } },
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

-- v8.4 «ЗАБОРЫ ВПРИТЫК»: 8 участков 130×130 стоят вплотную (Gap = 0)
-- квадратом вокруг двора 260×260; на каждой стороне два участка
-- соприкасаются заборами, входы всех восьми смотрят в центр.
-- v8.5 «ПУЛЬТ БЛИЖЕ К ВЫХОДУ»: площадь, пульт и три цеха сдвинуты
-- на 18 студов к воротам (PlazaOffsetZ = -18); заборы и ворота на месте.
do
	local P = MapConfig.Plots
	P.WalkWidth = 12                                 -- v8.22: ширина дорожек двора GateWalk снова 12, как до v8.20 (не зависит от Gap)
	P.RowOffset = (P.Size.X + P.Gap) / 2             -- 65: смещение центров пары от оси стороны
	P.CourtHalf = P.Size.X + P.Gap / 2               -- 130: полусторона двора (130 + 0 + 130 = 260)
	P.BlockHalf = P.CourtHalf + P.Size.X             -- 260: внешняя кромка квадрата баз
	local row = P.RowOffset
	local far = P.CourtHalf + P.Size.X / 2           -- 195: центр участка от оси
	P.Layout = {
		{ x = -row, z = -far, rotY = 180 },  -- 1: север-запад, вход в двор (+Z)
		{ x =  row, z = -far, rotY = 180 },  -- 2: север-восток, вход в двор (+Z)
		{ x =  far, z = -row, rotY = 90 },   -- 3: восток-север, вход в двор (−X)
		{ x =  far, z =  row, rotY = 90 },   -- 4: восток-юг, вход в двор (−X)
		{ x =  row, z =  far, rotY = 0 },    -- 5: юг-восток, вход в двор (−Z)
		{ x = -row, z =  far, rotY = 0 },    -- 6: юг-запад, вход в двор (−Z)
		{ x = -far, z =  row, rotY = 270 },  -- 7: запад-юг, вход в двор (+X)
		{ x = -far, z = -row, rotY = 270 },  -- 8: запад-север, вход в двор (+X)
	}
end

function MapConfig.Plots.computeRingRadius(): number
	return math.sqrt(2) * MapConfig.Plots.BlockHalf
end
MapConfig.Plots.RingRadius = MapConfig.Plots.computeRingRadius()   -- ≈ 367.7 (радиус внешнего угла квадрата баз)

function MapConfig.Plots.angle(index: number): number
	local P = MapConfig.Plots
	return math.rad(P.StartAngle + 360 / P.Count * (index - 1))
end

function MapConfig.Plots.frame(index: number): CFrame
	local P = MapConfig.Plots
	local item = P.Layout[(index - 1) % P.Count + 1]
	return CFrame.new(item.x, 0, item.z) * CFrame.Angles(0, math.rad(item.rotY), 0)
end

function MapConfig.Plots.accent(index: number)
	local P = MapConfig.Plots
	return P.Accents[(index - 1) % #P.Accents + 1]
end

function MapConfig.Plots.padPosition(index: number): Vector3
	-- v8.7: пад участка стоит в конце дорожки GateWalk, на луче к его воротам.
	local half = MapConfig.Plots.Size.X / 2
	local gate = MapConfig.Plots.localToWorld(index, 0, -half)
	local dist = math.sqrt(gate.X * gate.X + gate.Z * gate.Z)
	local r = MapConfig.Hub.TeleportRadius
	return Vector3.new(gate.X / dist * r, 0, gate.Z / dist * r)
end

-- v8.20: поперечный наклон аллеи «круг хаба → ворота → PathMain» (тангенс угла).
-- Плоскость поднимается от HubCobbleTop на окружности хаба к PlotPathTop у ворот;
-- градиент направлен по нормали круга в устье, поэтому у круга аллея сходится с
-- брусчаткой заподлицо, а в плоскости ворот её верх = 1.16 + bank * x — ровно та же
-- наклонная плоскость продолжается внутри участка аллеей PathMain (без стыка).
-- v8.24: не используется — PathMain плоский (верх 0.76 в мире), а дорожка двора
-- GateWalk в ServerMain сама стыкуется с ним клином GateWalkKink (функция
-- оставлена для справки и обратной совместимости).
function MapConfig.Plots.avenueBank(index: number): number
	local P = MapConfig.Plots
	local half = P.Size.X / 2
	local hubR = MapConfig.Hub.Radius
	local h = P.frame(index):PointToObjectSpace(Vector3.new(0, 0, 0))
	local dxh = -h.X
	local dzGate = -half - h.Z
	local chord = math.sqrt(hubR * hubR - dxh * dxh)
	local tMouth = dzGate - chord
	local nz = chord / hubR
	local rise = MapConfig.SurfaceLevels.PlotPathTop - MapConfig.SurfaceLevels.HubCobbleTop
	return rise * (dxh / hubR) / (nz * tMouth)
end

-- v8.23: цвет забора участка (те же hex, что PLOT_THEME_STYLE[...].fence в
-- PlotBuilder): им красятся дорожка «пульт → выход» под мрамором (PathMain и
-- GateWalk после излома), её окантовка/канты, жила и печати по центру.
local PLOT_FENCE_HEX = {
	["Котик"] = "#FF8585", ["Собачка"] = "#FFB574", ["Попугай"] = "#FFE066", ["Рыбка"] = "#63D2F2",
	["Панда"] = "#E9ECF2", ["Лисёнок"] = "#FF9D5C", ["Кролик"] = "#FFC4E1", ["Лягушка"] = "#7ADB76",
}
function MapConfig.Plots.fenceColor(index: number): Color3
	local name = MapConfig.Plots.accent(index).name
	return Color3.fromHex(PLOT_FENCE_HEX[name] or "#B4BBC6")
end

-- Плита-дорожка аллеи = цвет забора своей базы; одна функция для GateWalk
-- (ServerMain) и PathMain (PlotBuilder).
function MapConfig.Plots.avenueSlabColor(index: number): Color3
	return MapConfig.Plots.fenceColor(index)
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
		local w = MapConfig.Plots.localToWorld(idx, 0, P.PlazaOffsetZ or 0)
		chk(string.format("%s × площадь", key), penCircleOBB(w.X, w.Z, P.PlazaTrim, plotOBB2(idx, table.unpack(boxes[key]))))
	end
	-- дорожки
	for _, path in P.Paths do
		local po = plotOBB2(idx, path.x0, path.z0, path.x1, path.z1)
		for _, key in keys do
			chk(string.format("%s × %s", path.name, key), penOBB(po, plotOBB2(idx, table.unpack(boxes[key]))))
		end
		local w = MapConfig.Plots.localToWorld(idx, 0, P.PlazaOffsetZ or 0)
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
		local w0 = MapConfig.Plots.localToWorld(idx, 0, P.PlazaOffsetZ or 0)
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
				reactor = cell.reactor == true, -- v8.40: место-реактор стоит вплотную к колбе (группа flask)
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
				-- v8.40: ячейка-реактор намеренно охватывает основание колбы (группа flask).
				if not (cell.reactor and prop.group == "flask") then
					chk(name .. " × " .. cell.name, penBox3(b, cell))
				end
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
	-- v8.42: ценники есть только у платных мест 1…PaidCount (место-реактор 11 — бесплатно)
	local paidCount = MapConfig.Slots.PaidCount or MapConfig.Slots.Count
	if #MapConfig.Slots.OpenPrice ~= paidCount then
		table.insert(problems, string.format(
			"слот: цен %d, а платных мест %d", #MapConfig.Slots.OpenPrice, paidCount))
	end
	if (MapConfig.Slots.ReactorSlot or 0) == 0 or MapConfig.Slots.ReactorSlot <= paidCount then
		table.insert(problems, "слот: ReactorSlot должен быть номером бесплатного места-реактора (11)")
	end
	for i = 1, paidCount do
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

	-- ── 4. планировка v8.4: 2 компактные базы на каждой стороне квадрата, лицом в центр
	local step = P.Size.X + P.Gap                    -- 130: шаг пары на стороне
	local rowOff = step / 2                          -- 65
	local courtHalf = P.Size.X + P.Gap / 2           -- 130
	local farOff = courtHalf + half                  -- 195
	local blockHalf = courtHalf + P.Size.X           -- 260
	pairs += 1
	if P.Count ~= 8 then
		table.insert(problems, string.format("квадрат 2×2×2: участков %d, нужно 8 (по 2 на сторону)", P.Count))
	end
	pairs += 1
	if #P.Layout ~= P.Count then
		table.insert(problems, string.format("квадрат 2×2×2: в Layout %d записей вместо %d", #P.Layout, P.Count))
	end
	pairs += 1
	if type(P.WalkWidth) ~= "number" or P.WalkWidth < 4 or P.WalkWidth >= P.Size.X / 2
		or math.abs(P.RowOffset - rowOff) > EPS
		or math.abs(P.CourtHalf - courtHalf) > EPS
		or math.abs(P.BlockHalf - blockHalf) > EPS then
		table.insert(problems, string.format("квадрат 2×2×2: поля геометрии (WalkWidth=%.1f RowOffset=%.1f CourtHalf=%.1f BlockHalf=%.1f) не сходятся с Size/Gap",
			P.WalkWidth, P.RowOffset, P.CourtHalf, P.BlockHalf))
	end
	pairs += 1
	if type(P.PlazaOffsetZ) ~= "number" or math.abs(P.PlazaOffsetZ) + P.PlazaTrim >= half - P.BorderWidth then
		table.insert(problems, "площадь участка: PlazaOffsetZ выводит площадь за отмостку")
	end
	-- v8.23: базы стоят на одном уровне с площадкой двора: пол участка
	-- (PlotFloorTop в локальной системе участка) минус BaseDrop = RingRoadTop.
	pairs += 1
	if type(P.BaseDrop) ~= "number" or P.BaseDrop < 0 or P.BaseDrop >= 1
		or math.abs((MapConfig.SurfaceLevels.PlotFloorTop - P.BaseDrop) - MapConfig.SurfaceLevels.RingRoadTop) > EPS then
		table.insert(problems, string.format("участок: BaseDrop=%s не совпадает с PlotFloorTop − RingRoadTop (%.2f)",
			tostring(P.BaseDrop), MapConfig.SurfaceLevels.PlotFloorTop - MapConfig.SurfaceLevels.RingRoadTop))
	end
	-- Ровно 8 слотов: на каждой стороне два места (±RowOffset), все входом в центр.
	local expected = {
		{ name = "север",  axis = "z", line = -farOff, rotY = 180 },  -- сторона z = −195, вход +Z
		{ name = "восток", axis = "x", line =  farOff, rotY = 90 },   -- сторона x = +195, вход −X
		{ name = "юг",     axis = "z", line =  farOff, rotY = 0 },    -- сторона z = +195, вход −Z
		{ name = "запад",  axis = "x", line = -farOff, rotY = 270 },  -- сторона x = −195, вход +X
	}
	local function sameSlot(item, side, off)
		local ex, ez
		if side.axis == "z" then ex, ez = off, side.line else ex, ez = side.line, off end
		local rot = (item.rotY % 360 + 360) % 360
		return math.abs(item.x - ex) <= EPS and math.abs(item.z - ez) <= EPS and math.abs(rot - side.rotY) <= 0.01
	end
	local seenSlot, slotsOk = {}, true
	for i = 1, math.min(#P.Layout, P.Count) do
		local item = P.Layout[i]
		local found = false
		for sideIndex, side in expected do
			for _, off in { -rowOff, rowOff } do
				local key = sideIndex .. ":" .. tostring(off)
				if sameSlot(item, side, off) then
					if seenSlot[key] then slotsOk = false end
					seenSlot[key] = true
					found = true
				end
			end
		end
		if not found then
			slotsOk = false
			table.insert(problems, string.format("участок %d (Layout): (%.1f, %.1f), rotY %s — не слот «2 на сторону лицом в центр»",
				i, item.x, item.z, tostring(item.rotY)))
		end
	end
	for sideIndex = 1, #expected do
		for _, off in { -rowOff, rowOff } do
			if not seenSlot[sideIndex .. ":" .. tostring(off)] then slotsOk = false end
		end
	end
	pairs += 1
	if not slotsOk then
		table.insert(problems, "квадрат 2×2×2: Layout должен занимать 8 слотов — по 2 на каждой стороне, все входом в центр")
	end
	-- Каждый участок смотрит в центр: его ворота (локальный −Z) лежат на кромке двора
	-- (±CourtHalf по дальней оси) со смещением ±RowOffset, а нормаль входа направлена к центру.
	for i = 1, P.Count do
		local cf = MapConfig.Plots.frame(i)
		local gate = cf * Vector3.new(0, 0, -half)
		local front = cf:VectorToWorldSpace(Vector3.new(0, 0, -1))
		local gx, gz = math.abs(gate.X), math.abs(gate.Z)
		local onCourtEdge = math.abs(math.max(gx, gz) - courtHalf) <= EPS
			and math.abs(math.min(gx, gz) - rowOff) <= EPS
		local towardCenter = -(gate.X * front.X + gate.Z * front.Z) > EPS
		pairs += 1
		if not onCourtEdge or not towardCenter then
			table.insert(problems, string.format("участок %d: вход (%.1f, %.1f) не лежит на кромке двора или не смотрит в центр",
				i, gate.X, gate.Z))
		end
	end
	-- v8.10: за пределами двора и баз ничего нет — проверяем только помещение хаба во двор
	if MapConfig.Hub.Radius >= courtHalf - EPS then
		table.insert(problems, string.format("двор: хаб r=%.1f не помещается в двор (полусторона %.1f)", MapConfig.Hub.Radius, courtHalf))
	end

	-- ── 7. хаб v7.3: медальон, фонари и пады (v8.8 — в кругу хаба) — круги; две палатки — OBB
	local H = MapConfig.Hub
	local hubItems = { { "медальон", 0, 0, H.MedallionRadius } }
	for i = 1, P.Count do
		local pos = MapConfig.Plots.padPosition(i)
		table.insert(hubItems, { "пад" .. i, pos.X, pos.Z, H.TeleportDiameter / 2 + 0.5 })
	end
	for i = 0, H.LampCount - 1 do
		local a = math.rad(H.LampStartAngle + 360 / H.LampCount * i)
		table.insert(hubItems, { "фонарь" .. (i + 1), math.cos(a) * H.LampRadius, math.sin(a) * H.LampRadius, H.LampFootprintRadius })
	end
	for i = 1, #hubItems do
		for j = i + 1, #hubItems do
			local a, b = hubItems[i], hubItems[j]
			chk(string.format("хаб: %s × %s", a[1], b[1]), penCircleCircle(a[2], a[3], a[4], b[2], b[3], b[4]))
		end
		local it = hubItems[i]
		chk("хаб: " .. it[1] .. " × край", (math.sqrt(it[2] ^ 2 + it[3] ^ 2) + it[4]) - H.Radius)
	end
	-- v8.8: телепорт-пады — в кругу хаба (на кольце плитки) и на лучах к воротам своих участков
	local padR = H.TeleportDiameter / 2 + 0.5
	pairs += 1
	if type(H.TeleportRadius) ~= "number" then
		table.insert(problems, "телепорты: TeleportRadius должен быть числом")
	end
	if type(H.TeleportRadius) == "number" then
		if H.TeleportRadius - padR < H.TealRingRadius - EPS then
			table.insert(problems, string.format("телепорты: пады заходят на бирюзовое кольцо хаба (r=%.1f < %.1f)", H.TeleportRadius - padR, H.TealRingRadius))
		end
		if H.TeleportRadius + padR > H.PavedRadius + EPS then
			table.insert(problems, string.format("телепорты: пады выходят за кольцо плитки хаба (r=%.1f > %.1f)", H.TeleportRadius + padR, H.PavedRadius))
		end
	end
	for i = 1, P.Count do
		local gate = MapConfig.Plots.localToWorld(i, 0, -half)
		local gateDist = math.sqrt(gate.X * gate.X + gate.Z * gate.Z)
		local dx, dz = gate.X / gateDist, gate.Z / gateDist
		local pos = MapConfig.Plots.padPosition(i)
		pairs += 1
		if math.abs(pos.X - dx * H.TeleportRadius) > EPS or math.abs(pos.Z - dz * H.TeleportRadius) > EPS then
			table.insert(problems, string.format("телепорт %d: пад не на луче к воротам участка", i))
		end
		pairs += 1
		if H.TeleportRadius + padR > gateDist - EPS then
			table.insert(problems, string.format("телепорт %d: пад не помещается перед воротами участка", i))
		end
	end
	-- v8.36: ЧЕТЫРЕ ПАЛАТКИ. «Яйца» (запад) и «питомцы» (восток) — на диаметре,
	-- коллинеарном прямой стыка заборов «Кролика» и «Лягушки» (TentJunctionPlots);
	-- «улучшения» (север) и «игрушечное оружие» (юг) — на перпендикулярном
	-- диаметре, напротив друг друга и перпендикулярно старым двум.
	local JP = H.TentJunctionPlots
	local junctionDirX, junctionDirZ = nil, nil
	pairs += 1
	if type(JP) ~= "table" or #JP ~= 2 then
		table.insert(problems, "палатки: Hub.TentJunctionPlots должен содержать 2 номера участков («Кролик» и «Лягушка»)")
	else
		local j1 = P.Layout[(JP[1] - 1) % P.Count + 1]
		local j2 = P.Layout[(JP[2] - 1) % P.Count + 1]
		local jdx, jdz = j2.x - j1.x, j2.z - j1.z
		local side = P.Size.X + P.Gap
		local adjacent = (math.abs(jdx) < EPS and math.abs(math.abs(jdz) - side) < EPS)
			or (math.abs(jdz) < EPS and math.abs(math.abs(jdx) - side) < EPS)
		pairs += 1
		if not adjacent then
			table.insert(problems, string.format("палатки: участки %d и %d не соседи по стороне квадрата — у их заборов нет общей прямой", JP[1], JP[2]))
		else
			local jlen = math.sqrt(jdx * jdx + jdz * jdz)
			junctionDirX, junctionDirZ = jdz / jlen, -jdx / jlen
			local mx, mz = (j1.x + j2.x) / 2, (j1.z + j2.z) / 2
			pairs += 1
			if math.abs(mx * junctionDirZ - mz * junctionDirX) > EPS then
				table.insert(problems, string.format("палатки: прямая стыка заборов участков %d и %d не проходит через центр хаба", JP[1], JP[2]))
			end
			local accA = P.Accents[(JP[1] - 1) % #P.Accents + 1]
			local accB = P.Accents[(JP[2] - 1) % #P.Accents + 1]
			pairs += 1
			if not ((accA.name == "Кролик" and accB.name == "Лягушка") or (accA.name == "Лягушка" and accB.name == "Кролик")) then
				table.insert(problems, string.format("палатки: стык участков %d и %d — это «%s» и «%s», а не «Кролик» и «Лягушка»", JP[1], JP[2], accA.name, accB.name))
			end
		end
	end
	pairs += 1
	if #H.Tents ~= 4 then
		table.insert(problems, string.format("хаб: палаток в конфиге %d, нужно ровно 4 (яйца, питомцы, улучшения, оружие)", #H.Tents))
	end
	local tentOBBs = {}
	local tentCenters = {}
	local junctionTents, sideTents = {}, {}
	for i, t in H.Tents do
		local a = math.rad(t.angle)
		local cx, cz = math.cos(a) * t.radius, math.sin(a) * t.radius
		-- локальный X палатки — касательная (sin a, −cos a), локальный Z — радиус наружу (cos a, sin a)
		local ob = makeOBB(cx, cz, H.TentHalfX, H.TentHalfZ, math.sin(a), -math.cos(a))
		tentOBBs[i] = ob
		tentCenters[i] = { x = cx, z = cz }
		if junctionDirX ~= nil and math.abs(cx * junctionDirZ - cz * junctionDirX) <= EPS then
			table.insert(junctionTents, i)
		else
			table.insert(sideTents, i)
		end
		local maxR = math.sqrt((t.radius + H.TentHalfZ) ^ 2 + H.TentHalfX ^ 2)
		chk(string.format("хаб: палатка %d × песочная площадь", i), maxR - H.PlazaRadius)
		for _, other in hubItems do
			chk(string.format("хаб: палатка %d × %s", i, other[1]), penCircleOBB(other[2], other[3], other[4], ob))
		end
		-- оси двора, не занятые этой палаткой, свободны: проекция OBB на нормаль к оси
		-- меньше расстояния до оси; ось занята, если центр палатки лежит на её луче
		for _, axis in MapConfig.Avenues.angles do
			local aa = math.rad(axis)
			local ax, az = math.cos(aa), math.sin(aa)
			local collinear = math.abs(cx * az - cz * ax) <= EPS
			if not collinear then
				local nx, nz = -az, ax
				local reach = ob.hx * math.abs(ob.ux * nx + ob.uz * nz) + ob.hz * math.abs(ob.vx * nx + ob.vz * nz)
				local centerDist = math.abs(ob.cx * nx + ob.cz * nz)
				chk(string.format("хаб: палатка %d × ось двора %d°", i, axis), reach - centerDist)
			end
		end
	end
	local function checkTentPair(a, b, label)
		if not (a and b) then
			table.insert(problems, "хаб: " .. label .. " — нет пары палаток")
			return
		end
		local ta, tb = H.Tents[a], H.Tents[b]
		pairs += 1
		if math.abs(tentCenters[a].x + tentCenters[b].x) > EPS or math.abs(tentCenters[a].z + tentCenters[b].z) > EPS
			or math.abs(ta.radius - tb.radius) > EPS then
			table.insert(problems, "хаб: " .. label .. " — палатки не напротив друг друга (центры не образуют диаметр одного круга)")
		end
		pairs += 1
		if math.abs(math.abs(ta.angle - tb.angle) - 180) > 0.01 then
			table.insert(problems, "хаб: " .. label .. " — угол между палатками не 180°")
		end
	end
	checkTentPair(junctionTents[1], junctionTents[2], "палатки на стыке заборов")
	checkTentPair(sideTents[1], sideTents[2], "боковые палатки (улучшения/оружие)")
	pairs += 1
	if #junctionTents ~= 2 or #sideTents ~= 2 then
		table.insert(problems, string.format("хаб: палаток на стыке %d (нужно 2) и боковых %d (нужно 2)", #junctionTents, #sideTents))
	else
		local a1, a2 = H.Tents[junctionTents[1]], H.Tents[sideTents[1]]
		local d = math.abs(math.cos(math.rad(a1.angle)) * math.cos(math.rad(a2.angle)) + math.sin(math.rad(a1.angle)) * math.sin(math.rad(a2.angle)))
		pairs += 1
		if d > 0.01 then
			table.insert(problems, "хаб: боковые палатки не перпендикулярны старым (оси не под 90°)")
		end
	end
	for i = 1, #tentOBBs do
		for j = i + 1, #tentOBBs do
			chk(string.format("хаб: палатка %d × палатка %d", i, j), penOBB(tentOBBs[i], tentOBBs[j]))
		end
	end

	-- v8.37: арка, клумбы и дорожки двора удалены — проверки арки не нужны.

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
	if MapConfig.World.GroundSize / 2 + EPS < MapConfig.World.FenceRadius then
		table.insert(problems, "земля: поле не покрывает невидимые границы (GroundSize/2 < FenceRadius)")
	end
	if MapConfig.World.GroundSize / 2 + EPS < blockHalf then
		table.insert(problems, string.format("земля: поле %.1f меньше квадрата баз %.1f", MapConfig.World.GroundSize, blockHalf * 2))
	end
	if MapConfig.World.PlayRadius >= MapConfig.World.FenceRadius then
		table.insert(problems, "мир: PlayRadius должен быть меньше FenceRadius")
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
		-- v7.1: конвейер убран из нового интерьера банка — сверяем зеркало,
		-- только если штамп/слиток снова появятся в данных.
		if press or ingot then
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
		if VD.Frame.Segments ~= 1 then
			table.insert(problems, "VaultDoor.Frame.Segments: слитная рама — ровно 1 (CSG-кольцо)")
		end
		pairs += 1
		if not (VD.Frame.SeamOverlap >= 0 and VD.Frame.SeamOverlap <= 0.5) then
			table.insert(problems, "VaultDoor.Frame.SeamOverlap: диапазон [0..0.5] studs")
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
		if not (Bt.Lights.MaxPerShop >= 0 and Bt.Lights.MaxPerShop <= 9 and Bt.Lights.Range > 0) then
			table.insert(problems, "Beauty.Lights: MaxPerShop 0..9, Range > 0")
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

	-- ── 8b. питомцы v8.25: 8 покровителей по концепции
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
		petCheck(type(PET.PowerPerPct) == "number" and PET.PowerPerPct > 0, "Pets.PowerPerPct должен быть > 0")
		petCheck(PET.LevelGain == 0.10, "Pets.LevelGain: по концепции +10% за уровень (0.10)")
		petCheck(type(PET.MaxLevel) == "number" and PET.MaxLevel >= 1, "Pets.MaxLevel должен быть ≥ 1")
		petCheck(PET.RarityBonusPct == 10, "Pets.RarityBonusPct: по концепции +10% за ступень редкости")
		petCheck(type(PET.ResearchBonusMaxPct) == "number" and PET.ResearchBonusMaxPct > 0,
			"Pets.ResearchBonusMaxPct должен быть > 0")
		petCheck(type(PET.ResearchStepPct) == "number" and PET.ResearchStepPct > 0,
			"Pets.ResearchStepPct должен быть > 0")
		petCheck(type(PET.MaxEffectBonus) == "number" and PET.MaxEffectBonus >= 1, "Pets.MaxEffectBonus должен быть ≥ 1")
		petCheck(type(PET.MaxDiscount) == "number" and PET.MaxDiscount >= 0 and PET.MaxDiscount < 1,
			"Pets.MaxDiscount должен быть в [0, 1)")
		petCheck(type(PET.DnaLevelBase) == "number" and PET.DnaLevelBase > 0
			and type(PET.DnaLevelGrowth) == "number" and PET.DnaLevelGrowth >= 1,
			"Pets.DnaLevelBase/DnaLevelGrowth: стоимость уровня > 0, рост ≥ 1")
		petCheck(type(PET.DnaEvolveBase) == "number" and PET.DnaEvolveBase > 0
			and type(PET.DnaEvolveGrowth) == "number" and PET.DnaEvolveGrowth >= 1,
			"Pets.DnaEvolveBase/DnaEvolveGrowth: стоимость эволюции > 0, рост ≥ 1")

		-- Редкости = ступени эволюции: веса в сумме 100, mult ≥ 1, stage по порядку.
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
				petCheck(type(r.stage) == "number" and r.stage >= 0 and r.stage % 1 == 0,
					"Pets.Rarities." .. tostring(id) .. ": stage должен быть целым ≥ 0")
				petCheck(typeof(r.color) == "Color3",
					"Pets.Rarities." .. tostring(id) .. ": color не Color3")
				weightSum += if type(r.weight) == "number" then r.weight else 0
			end
			petCheck(rarityCount >= 2, "Pets.Rarities: нужно минимум 2 редкости")
			petCheck(math.abs(weightSum - 100) < 0.001,
				string.format("Pets.Rarities: сумма весов = %.4f (нужно 100)", weightSum))
		end

		-- Ступени эволюции по концепции: Common → Rare → Epic → Legendary → Mythical.
		local order = PET.RarityOrder
		local orderOk = type(order) == "table" and #order == 5
		if orderOk then
			local expectedOrder = { "Common", "Rare", "Epic", "Legendary", "Mythical" }
			for i, id in ipairs(expectedOrder) do
				if order[i] ~= id then orderOk = false end
				local r = type(PET.Rarities) == "table" and PET.Rarities[id] or nil
				if type(r) ~= "table" or r.stage ~= i - 1 then orderOk = false end
			end
		end
		petCheck(orderOk, "Pets.RarityOrder: ступени должны идти Common → Rare → Epic → Legendary → Mythical (stage 0..4)")

		-- Восемь питомцев-покровителей (в честь баз), универсальных для всех цехов.
		petCheck(type(PET.Shapes) == "table", "Pets.Shapes отсутствует")
		petCheck(type(PET.Patrons) == "table" and #PET.Patrons == 8,
			"Pets.Patrons: должно быть ровно 8 питомцев-покровителей")
		petCheck(type(PET.Effects) == "table", "Pets.Effects отсутствует")
		if type(PET.Patrons) == "table" and type(PET.Rarities) == "table" then
			local seenPatron, seenPlot = {}, {}
			local conceptPct = { Cat = 10, Dog = 12, Parrot = 8, Fish = 6 } -- базовые % из концепции
			local stages = type(order) == "table" and #order or 5
			for _, sp in ipairs(PET.Patrons) do
				local sid = tostring(type(sp) == "table" and sp.id or "?")
				petCheck(type(sp) == "table" and type(sp.id) == "string" and sp.id ~= "" and not seenPatron[sp.id],
					"Pets.Patrons: вид без id или дубликат id " .. sid)
				if type(sp) == "table" then
					seenPatron[sp.id] = true
					petCheck(type(sp.plot) == "number" and sp.plot >= 1 and sp.plot <= MapConfig.Plots.Count
						and sp.plot % 1 == 0 and not seenPlot[sp.plot],
						"Pets.Patrons." .. sid .. ": участок 1.." .. MapConfig.Plots.Count .. " без повторов")
					seenPlot[sp.plot] = true
					petCheck(type(sp.ru) == "string" and sp.ru ~= "", "Pets.Patrons." .. sid .. ": нет русского имени")
					petCheck(type(PET.Shapes) == "table" and PET.Shapes[sp.shape] == true,
						"Pets.Patrons." .. sid .. ": неизвестная форма " .. tostring(sp.shape))
					petCheck(typeof(sp.body) == "Color3", "Pets.Patrons." .. sid .. ": body не Color3")
					petCheck(type(sp.basePct) == "number" and sp.basePct > 0,
						"Pets.Patrons." .. sid .. ": basePct должен быть > 0")
					if conceptPct[sp.id] then
						petCheck(sp.basePct == conceptPct[sp.id],
							string.format("Pets.Patrons.%s: basePct=%s, по концепции %d%%", sid, tostring(sp.basePct), conceptPct[sp.id]))
					end
					petCheck(type(sp.evolve) == "table" and #sp.evolve == stages,
						"Pets.Patrons." .. sid .. ": в цепочке эволюции должно быть " .. tostring(stages) .. " названий")
					if type(sp.evolve) == "table" then
						for k, nm in ipairs(sp.evolve) do
							petCheck(type(nm) == "string" and nm ~= "",
								"Pets.Patrons." .. sid .. ": пустое название ступени " .. k)
						end
					end
				end
			end
			-- Универсальность: пул каждого цеха — те же восемь покровителей.
			if type(PET.Species) == "table" then
				for _, factory in ipairs({ "Money", "Research", "Upgrade" }) do
					petCheck(PET.Species[factory] == PET.Patrons,
						"Pets.Species." .. factory .. ": пул должен совпадать с Pets.Patrons (универсальные питомцы)")
					local effect = type(PET.Effects) == "table" and PET.Effects[factory] or nil
					petCheck(type(effect) == "table" and type(effect.perPower) == "number" and effect.perPower >= 0,
						"Pets.Effects." .. factory .. ": нет perPower")
				end
			else
				petCheck(false, "Pets.Species отсутствует")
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

		-- ── 8c. рынок и доход v8.27: яйца-редкости, скупка, доход только от питомцев
		petCheck(type(PET.Sale) == "table" and type(PET.Sale.CoinsPerPct) == "number"
			and PET.Sale.CoinsPerPct > 0 and type(PET.Sale.MinPrice) == "number" and PET.Sale.MinPrice >= 0,
			"Pets.Sale: нужны CoinsPerPct > 0 и MinPrice ≥ 0")
		local eco = MapConfig.Economy
		petCheck(type(eco) == "table" and type(eco.StartCoins) == "number" and eco.StartCoins > 0,
			"Economy.StartCoins: стартовый капитал должен быть > 0 (пассивного дохода нет)")
		local vaultCfg = MapConfig.Vault
		petCheck(type(vaultCfg) == "table" and type(vaultCfg.CoinsPerPctPerSec) == "number" and vaultCfg.CoinsPerPctPerSec > 0,
			"Vault.CoinsPerPctPerSec: доход банка = % питомцев × число (> 0)")
		petCheck(type(vaultCfg) == "table" and vaultCfg.BaseIncome == nil and vaultCfg.IncomePerSlot == nil,
			"Vault: пассивного дохода быть не должно (BaseIncome/IncomePerSlot удалены в v8.27)")
		local researchCfg = MapConfig.Research
		petCheck(type(researchCfg) == "table" and type(researchCfg.PointsPerPctPerSec) == "number" and researchCfg.PointsPerPctPerSec > 0,
			"Research.PointsPerPctPerSec: знания лаборатории = % питомцев × число (> 0)")
		petCheck(type(researchCfg) == "table" and researchCfg.BaseRate == nil and researchCfg.RatePerSlot == nil,
			"Research: пассивных знаний быть не должно (BaseRate/RatePerSlot удалены в v8.27)")
		petCheck(type(PET.DnaPerPctPerSec) == "number" and PET.DnaPerPctPerSec > 0,
			"Pets.DnaPerPctPerSec: ДНК башни = % питомцев × число (> 0)")
		petCheck(type(MapConfig.Hotbar) == "table" and MapConfig.Hotbar.Slots == 10,
			"Hotbar.Slots: быстрое меню — ровно 10 слотов (клавиши 1…9, 0)")
		local eggs = type(MapConfig.Thresholds) == "table" and MapConfig.Thresholds.Eggs or nil
		local eggCount = type(PET.RarityOrder) == "table" and #PET.RarityOrder or 5
		petCheck(type(eggs) == "table" and #eggs == eggCount,
			"Thresholds.Eggs: нужно по одному яйцу на каждую ступень (" .. tostring(eggCount) .. ")")
		if type(eggs) == "table" and type(PET.Rarities) == "table" and type(PET.RarityOrder) == "table" then
			local eggIds, seenRarity, prevPrice, prevStage = {}, {}, 0, -1
			local eggsOk = true
			for i, egg in ipairs(eggs) do
				local eid = tostring(type(egg) == "table" and egg.id or "?")
				petCheck(type(egg) == "table" and type(egg.id) == "string" and egg.id ~= "" and not eggIds[egg.id],
					"Thresholds.Eggs[" .. i .. "]: нет id или дубликат")
				if type(egg) == "table" then
					eggIds[egg.id] = true
					petCheck(type(egg.name) == "string" and egg.name ~= "", "Thresholds.Eggs." .. eid .. ": нет названия")
					petCheck(typeof(egg.color) == "Color3", "Thresholds.Eggs." .. eid .. ": color не Color3")
					petCheck(type(egg.price) == "number" and egg.price > prevPrice,
						"Thresholds.Eggs." .. eid .. ": цена должна расти от яйца к яйцу")
					prevPrice = if type(egg.price) == "number" then egg.price else prevPrice
					petCheck(type(egg.desc) == "string" and egg.desc ~= "", "Thresholds.Eggs." .. eid .. ": нет описания")
					local r = type(egg.rarity) == "string" and PET.Rarities[egg.rarity] or nil
					petCheck(r ~= nil and PET.RarityOrder[i] == egg.rarity and not seenRarity[egg.rarity],
						"Thresholds.Eggs." .. eid .. ": rarity должен идти по ступеням RarityOrder без повторов")
					if r == nil or PET.RarityOrder[i] ~= egg.rarity or seenRarity[egg.rarity] then
						eggsOk = false
					else
						seenRarity[egg.rarity] = true
						local st = tonumber(r.stage) or -1
						if st <= prevStage then eggsOk = false end
						prevStage = st
					end
				end
			end
			petCheck(eggsOk and eggs[1] and eggs[1].rarity == "Common" and eggs[#eggs] and eggs[#eggs].rarity == "Mythical",
				"Thresholds.Eggs: первое яйцо — Common, последнее — Mythical, все ступени покрыты")
			petCheck(type(eco) == "table" and type(eco.StartCoins) == "number" and eggs[1] and type(eggs[1].price) == "number"
				and eco.StartCoins >= eggs[1].price,
				"Economy.StartCoins: должно хватать на первое (Обычное) яйцо")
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
-- ═════════════════════════════════════════════════════════════
function MapConfig.hubItemPosition(radius: number, angleDeg: number): Vector3
	local a = math.rad(angleDeg)
	return Vector3.new(math.cos(a) * radius, 0, math.sin(a) * radius)
end

return MapConfig
