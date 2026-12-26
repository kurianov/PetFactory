--!nonstrict
--[[
	MapBuilder v6.1 «фабрики Igra» — примитивы, бюджетные слоты-пады и скульптурные хелперы Pet Factory.
	Путь: ReplicatedStorage/Shared/MapBuilder  (ModuleScript)

	Главное:
	  • part()   — базовая деталь (по умолчанию НЕ коллизия и НЕ тень — задавай явно);
	  • cyl()    — цилиндр по любой оси (Roblox-цилиндр лежит вдоль X — здесь это скрыто);
	  • ball()   — шар (купола, яйца, поплавки);
	  • slope()  — наклонная плоскость (крыши-скосы, навесы, пандусы);
	  • beam(a,b)— балка между двумя точками (арки, перекладины, трубы);
	  • lamp()   — фонарь: столб + неоновая сфера;
	  • puff()   — «пар»: полупрозрачный шар с тегом Pulse (дешевле ParticleEmitter);
	  • tagSpin() — вращение на клиенте (тег Spin + атрибуты) без серверного цикла;
	  • slot()   — тёмная площадка-пад, сегментный SurfaceGui-ободок, номер
                и (для закрытых мест) «призрачная» плита с кристаллом-замком;
	  • avenue(); billboard(); prompt(); cloneTemplate(); батчинг и отчёт по бюджету.

	Принцип производительности: ни одного PointLight в бюджете деталей;
	v6.2.4: мягкий свет ламп (LampLight) — вне BasePart-бюджета (MaxPointLights).
]]

local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")

local MapBuilder = {}
MapBuilder.count = 0
MapBuilder.yieldEvery = 150
MapBuilder.onPartCreated = nil

function MapBuilder.reset(yieldEvery: number?)
	MapBuilder.count = 0
	MapBuilder.yieldEvery = yieldEvery or 150
end

function MapBuilder.tick()
	MapBuilder.count += 1
	if MapBuilder.count % MapBuilder.yieldEvery == 0 then
		task.wait()
	end
end

-- ═══════════════════════════════════════════════════════════════
--  БАЗОВАЯ ДЕТАЛЬ
-- ═══════════════════════════════════════════════════════════════
function MapBuilder.part(props: { [string]: any }): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth

	local pos = props.pos
	if typeof(pos) == "CFrame" then
		p.CFrame = pos
	elseif typeof(pos) == "Vector3" then
		p.Position = pos
	end

	p.Size = props.size or Vector3.new(4, 4, 4)
	p.Color = props.color or Color3.new(1, 1, 1)
	p.Material = props.material or Enum.Material.SmoothPlastic
	p.Transparency = props.transparency or 0
	p.Reflectance = props.reflectance or 0
	p.Shape = props.shape or Enum.PartType.Block

	p.CanCollide = props.collide == true
	p.CastShadow = props.shadow == true
	p.CanQuery = if props.query == nil then (props.collide == true) else props.query
	p.CanTouch = if props.touch == nil then (props.collide == true) else props.touch
	p.Name = props.name or "Part"
	if props.parent then p.Parent = props.parent end

	if MapBuilder.onPartCreated then MapBuilder.onPartCreated(p) end
	MapBuilder.tick()
	return p
end

function MapBuilder.model(name: string, parent: Instance?, streaming: Enum.ModelStreamingMode?): Model
	local m = Instance.new("Model")
	m.Name = name
	if streaming then m.ModelStreamingMode = streaming end
	if parent then m.Parent = parent end
	return m
end

function MapBuilder.tag(inst: Instance, tagName: string)
	CollectionService:AddTag(inst, tagName)
end

-- вращение на клиенте: тег Spin + скорость/ось
function MapBuilder.tagSpin(inst: Instance, speed: number?, axis: Vector3?)
	MapBuilder.tag(inst, "Spin")
	inst:SetAttribute("SpinSpeed", speed or 1)
	inst:SetAttribute("SpinAxis", (axis or Vector3.new(0, 1, 0)).Unit)
end

-- ═══════════════════════════════════════════════════════════════
--  ФОРМЫ
-- ═══════════════════════════════════════════════════════════════
-- Цилиндр: props.pos (CFrame|Vector3 — центр), props.diameter, props.height,
--          props.axis = "Y" (по умолчанию) | "X" | "Z" | Vector3
function MapBuilder.cyl(props: { [string]: any }): Part
	local d, h = props.diameter or 2, props.height or 4
	local axis = props.axis or "Y"
	local base = props.pos
	local cf = if typeof(base) == "CFrame" then base else CFrame.new(base)
	if axis == "Y" then
		cf = cf * CFrame.Angles(0, 0, math.rad(90))        -- X → Y
	elseif axis == "X" then
		-- цилиндр Roblox уже лежит вдоль X
	elseif axis == "Z" then
		cf = cf * CFrame.Angles(0, math.rad(90), 0)        -- X → −Z (цилиндр симметричен)
	else
		-- произвольное направление: локальная X совмещается с axis
		local dir = axis.Unit
		cf = CFrame.lookAt(cf.Position, cf.Position + dir) * CFrame.Angles(0, math.rad(90), 0)
	end
	return MapBuilder.part({
		pos = cf,
		size = Vector3.new(h, d, d),
		shape = Enum.PartType.Cylinder,
		color = props.color, material = props.material, transparency = props.transparency,
		collide = props.collide, shadow = props.shadow, name = props.name,
		parent = props.parent, query = props.query, touch = props.touch,
		reflectance = props.reflectance,
	})
end

function MapBuilder.ball(props: { [string]: any }): Part
	local d = props.diameter or 4
	local size = props.size or Vector3.new(d, d, d)
	return MapBuilder.part({
		pos = props.pos,
		size = size,
		shape = Enum.PartType.Ball,
		color = props.color, material = props.material, transparency = props.transparency,
		collide = props.collide, shadow = props.shadow, name = props.name,
		parent = props.parent, reflectance = props.reflectance,
	})
end

-- Наклонная плоскость (крыша-скос). size = (ширина, толщина, длина), tilt в градусах.
function MapBuilder.slope(props: { [string]: any }): Part
	local tilt = props.tilt or 22
	local cf = if typeof(props.pos) == "CFrame" then props.pos else CFrame.new(props.pos)
	local axis = props.tiltAxis or "X"      -- вокруг X — скат «вперёд-назад», вокруг Z — «влево-вправо»
	if axis == "X" then
		cf = cf * CFrame.Angles(math.rad(tilt), 0, 0)
	else
		cf = cf * CFrame.Angles(0, 0, math.rad(tilt))
	end
	return MapBuilder.part({
		pos = cf,
		size = props.size or Vector3.new(4, 0.6, 4),
		color = props.color, material = props.material, transparency = props.transparency,
		collide = props.collide, shadow = props.shadow, name = props.name, parent = props.parent,
	})
end

-- Балка между точками a и b
function MapBuilder.beam(a: Vector3, b: Vector3, w: number, h: number, props: { [string]: any }?): Part
	props = props or {}
	local mid = (a + b) / 2
	local cf = CFrame.lookAt(mid, b)
	return MapBuilder.part({
		pos = cf,
		size = Vector3.new(w, h, (b - a).Magnitude),
		color = props.color, material = props.material, transparency = props.transparency,
		collide = props.collide, shadow = props.shadow, name = props.name or "Beam",
		parent = props.parent,
	})
end

-- Плоский диск (лежит горизонтально). Диаметр, толщина, материал.
function MapBuilder.disc(center: Vector3, diameter: number, color: Color3, material: Enum.Material, parent: Instance?, thickness: number?): Part
	return MapBuilder.part({
		pos = CFrame.new(center) * CFrame.Angles(0, 0, math.rad(90)),
		size = Vector3.new(thickness or 0.4, diameter, diameter),
		shape = Enum.PartType.Cylinder,
		color = color, material = material, name = "Disc", parent = parent,
	})
end

function MapBuilder.discAtTop(center: Vector3, diameter: number, thickness: number, topY: number, color: Color3, material: Enum.Material, parent: Instance?, name: string?): Part
	local p = MapBuilder.disc(Vector3.new(center.X, topY - thickness / 2, center.Z), diameter, color, material, parent, thickness)
	p.Name = name or "Disc"
	return p
end

function MapBuilder.ring(center: Vector3, diameter: number, color: Color3, innerColor: Color3, parent: Instance?): (Part, Part)
	-- Две концентрические поверхности не лежат в одной плоскости: верх внутренней
	-- чаши выше внешнего основания на 0.12 студа.
	local base = MapBuilder.disc(center, diameter, color, Enum.Material.Neon, parent, 0.12)
	base.Name = "SlotRing"
	local inner = MapBuilder.disc(center + Vector3.new(0, 0.12, 0), diameter - 1.2, innerColor, Enum.Material.SmoothPlastic, parent, 0.12)
	inner.Name = "SlotRingInner"
	return base, inner
end

-- Фонарь: столб + шапка + неоновая сфера
function MapBuilder.lamp(pos: Vector3, color: Color3, parent: Instance?, height: number?): Model
	-- pos — точка опоры НА поверхности, а не условный ноль мира.
	local m = MapBuilder.model("Lamp", parent)
	local h = height or 9
	MapBuilder.part({
		pos = pos + Vector3.new(0, h / 2, 0), size = Vector3.new(0.6, h, 0.6),
		color = Color3.fromHex("#3A3F4C"), material = Enum.Material.Metal,
		name = "LampPole", collide = true, shadow = true, parent = m,
	})
	MapBuilder.part({
		pos = pos + Vector3.new(0, h + 0.25, 0), size = Vector3.new(2.0, 0.35, 2.0),
		color = Color3.fromHex("#343A47"), material = Enum.Material.Metal, name = "LampCap", shadow = true, parent = m,
	})
	local globe = MapBuilder.ball({
		pos = pos + Vector3.new(0, h - 0.55, 0), diameter = 1.6,
		color = color, material = Enum.Material.Neon, name = "LampGlobe", parent = m,
	})
	MapBuilder.tag(globe, "Pulse")
	globe:SetAttribute("PulseAmount", 0.12)
	return m
end

-- «Пар»: полупрозрачный шар, пульсирует на клиенте (никаких эмиттеров — экономно)
function MapBuilder.puff(pos: Vector3, diameter: number, color: Color3, parent: Instance?, phase: number?): Part
	local p = MapBuilder.ball({
		pos = pos, diameter = diameter, color = color,
		material = Enum.Material.SmoothPlastic, transparency = 0.62,
		name = "Puff", parent = parent,
	})
	MapBuilder.tag(p, "Pulse")
	p:SetAttribute("PulsePhase", phase or 0)
	p:SetAttribute("PulseAmount", 0.35)
	return p
end

-- ═══════════════════════════════════════════════════════════════
--  СЛОТ ПИТОМЦА
-- ═══════════════════════════════════════════════════════════════
-- Состояния места (атрибут SlotState):
--   "open"   — открытое место: плита, кольцо, номер;
--   "next"   — следующее к покупке: плита + «призрачная» плита и кристалл-замок;
--   "hidden" — место скрыто целиком (видно только то, что уже куплено).
-- Переключает состояния сервер (SlotService); клиент только читает атрибуты.
local SLOT_PAD_BASE_TRANSPARENCY = 0
local SLOT_GHOST_TRANSPARENCY = 0.55
local SLOT_CRYSTAL_TRANSPARENCY = 0.25
-- v8.17: следующее к покупке место — ещё прозрачнее и в цветах своей фабрики:
-- пад окрашивается в цвет цеха (zoneColor), плита, кристалл, кольцо и номер — сильно полупрозрачные.
local SLOT_NEXT_PAD_TRANSPARENCY = 0.78
local SLOT_NEXT_GHOST_TRANSPARENCY = 0.82
local SLOT_NEXT_CRYSTAL_TRANSPARENCY = 0.55
local SLOT_NEXT_GLOW_BASE = 0.78
local SLOT_NEXT_TEXT_TRANSPARENCY = 0.65
local SLOT_NEXT_TEXT_STROKE_TRANSPARENCY = 0.85
local SLOT_GLOW_BASE_DEFAULT = 0.20

function MapBuilder.setSlotState(slot: Model, state: string)
	slot:SetAttribute("SlotState", state)
	slot:SetAttribute("SlotOpen", state == "open")
	local showPad = state ~= "hidden"
	local showLock = state == "next"
	local accent = slot:GetAttribute("SlotAccent")
	if typeof(accent) ~= "Color3" then accent = nil end
	for _, item in ipairs(slot:GetDescendants()) do
		if item:IsA("BasePart") then
			if item.Name == "SlotGhost" then
				item.Transparency = if showLock then SLOT_NEXT_GHOST_TRANSPARENCY else 1
				item.CanCollide = false
				item.CanQuery = showLock
			elseif item.Name == "SlotLockCrystal" then
				item.Transparency = if showLock then SLOT_NEXT_CRYSTAL_TRANSPARENCY else 1
				item.CanCollide = false
				item.CanQuery = showLock
			elseif item.Name == "SlotPad" then
				local baseColor = item:GetAttribute("SlotBaseColor")
				if typeof(baseColor) ~= "Color3" then baseColor = Color3.fromHex("#10141F") end
				-- v8.17: у следующего к покупке места пад — в цвете фабрики и сильнее прозрачный.
				item.Color = if showLock and accent then accent else baseColor
				item.Transparency = if showLock then SLOT_NEXT_PAD_TRANSPARENCY elseif showPad then SLOT_PAD_BASE_TRANSPARENCY else 1
				item.CanCollide = showPad
				item.CanQuery = showPad
			else
				item.Transparency = showPad and SLOT_PAD_BASE_TRANSPARENCY or 1
				item.CanCollide = showPad
				item.CanQuery = showPad
			end
		elseif item:IsA("SurfaceGui") then
			item.Enabled = showPad
		elseif item:IsA("Frame") and item.Name == "SlotGlowSegment" then
			-- v8.17: у следующего места кольцо ещё прозрачнее (пульс от BaseTransparency).
			local base = if showLock then SLOT_NEXT_GLOW_BASE else SLOT_GLOW_BASE_DEFAULT
			item:SetAttribute("BaseTransparency", base)
			item.BackgroundTransparency = base
		elseif item:IsA("TextLabel") then
			item.TextTransparency = if showLock then SLOT_NEXT_TEXT_TRANSPARENCY else 0
			item.TextStrokeTransparency = if showLock then SLOT_NEXT_TEXT_STROKE_TRANSPARENCY else 0.4
		end
	end
end

local function addSlotGlow(adornee: BasePart, name: string, radiusPx: number, segmentLengthPx: number, segmentWidthPx: number, color: Color3, phaseOffset: number)
	-- SurfaceGui сохраняет сегментный обод без 20 дополнительных BasePart
	-- на каждый слот. Face.Top — лицевая сторона тёмной площадки-пада.
	local gui = Instance.new("SurfaceGui")
	gui.Name = name
	gui.Adornee = adornee
	gui.Face = Enum.NormalId.Top
	gui.CanvasSize = Vector2.new(512, 512)
	gui.LightInfluence = 0
	gui.Parent = adornee

	local segments = 10
	for i = 0, segments - 1 do
		local angle = -math.pi / 2 + (2 * math.pi * i / segments)
		local segment = Instance.new("Frame")
		segment.Name = "SlotGlowSegment"
		segment.AnchorPoint = Vector2.new(0.5, 0.5)
		segment.Position = UDim2.fromOffset(256 + math.cos(angle) * radiusPx, 256 + math.sin(angle) * radiusPx)
		segment.Size = UDim2.fromOffset(segmentLengthPx, segmentWidthPx)
		segment.Rotation = math.deg(angle) + 90
		segment.BackgroundColor3 = color
		segment.BackgroundTransparency = 0.20
		segment.BorderSizePixel = 0
		segment.ZIndex = 2
		segment:SetAttribute("BaseTransparency", 0.20)
		segment:SetAttribute("PulseAmount", 0.11)
		segment:SetAttribute("PulsePhase", angle + phaseOffset)
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(1, 0)
		corner.Parent = segment
		segment.Parent = gui
	end
	MapBuilder.tag(gui, "SlotGlow")
	return gui
end

function MapBuilder.slot(cf: CFrame, index: number, zoneColor: Color3, floorColor: Color3, config, parent: Instance, labKey: string?): Model
	local m = MapBuilder.model(string.format("PetSlot_%02d", index), parent)
	local levels = config.SurfaceLevels
	local slot = config.Slots
	local padSize = slot.PadSize
	local padBottom = levels.SlotPadBottom
	local padTop = levels.SlotPadTop
	local openCount = slot.OpenCount or 0

	-- Тёмная прямоугольная площадка-пад с неоновым кольцом сверху —
	-- именно тот «тёмный прямоугольный пад с голубым кругом», что в Igra.
	local pad = MapBuilder.part({
		pos = cf * CFrame.new(0, (padBottom + padTop) / 2, 0),
		size = padSize,
		color = Color3.fromHex("#10141F"),
		material = Enum.Material.Metal,
		name = "SlotPad",
		collide = true,
		shadow = true,
		parent = m,
	})
	pad:SetAttribute("SlotBaseColor", pad.Color)

	-- Сегментное кольцо — SurfaceGui, ни одного лишнего BasePart.
	addSlotGlow(pad, "SlotGlowRing", 236, 116, 9, zoneColor, 0)

	-- Номер места: та же поверхность, что и кольцо.
	local numberGui = Instance.new("SurfaceGui")
	numberGui.Name = "SlotNumberGui"
	numberGui.Adornee = pad
	numberGui.Face = Enum.NormalId.Top
	numberGui.CanvasSize = Vector2.new(512, 512)
	numberGui.LightInfluence = 0
	numberGui.Parent = pad
	local label = Instance.new("TextLabel")
	label.Name = "SlotNumber"
	label.AnchorPoint = Vector2.new(0.5, 0.5)
	label.Position = UDim2.fromOffset(256, 256)
	label.Size = UDim2.fromOffset(150, 150)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.FredokaOne
	label.TextScaled = true
	label.TextColor3 = zoneColor
	label.TextStrokeColor3 = Color3.fromHex("#0A0D15")
	label.TextStrokeTransparency = 0.4
	label.ZIndex = 4
	label.Text = tostring(index)
	label.Parent = numberGui

	-- «Призрачная» плита и кристалл-замок строятся у ВСЕХ закрытых мест:
	-- видно только следующее к покупке, остальные скрыты (MapBuilder.setSlotState),
	-- зато при покупке не нужно ничего достраивать.
	if index > openCount then
		local ghostBottom = levels.SlotLockBottom
		local ghost = MapBuilder.part({
			pos = cf * CFrame.new(0, ghostBottom + 0.06, 0),
			size = Vector3.new(padSize.X - 0.4, 0.12, padSize.Z - 0.4),
			color = zoneColor,
			material = Enum.Material.Neon,
			transparency = SLOT_GHOST_TRANSPARENCY,
			name = "SlotGhost",
			parent = m,
		})
		ghost.CanCollide = false
		ghost.CanQuery = false

		local crystalSize = slot.LockCrystalSize
		local crystalHeight = slot.LockCrystalHeight
		local crystal = MapBuilder.part({
			pos = cf * CFrame.new(0, ghostBottom + 0.12 + crystalHeight / 2, 0) * CFrame.Angles(0, math.rad(45), 0),
			size = Vector3.new(crystalSize * 0.62, crystalHeight * 0.7, crystalSize * 0.62),
			color = zoneColor,
			material = Enum.Material.Neon,
			transparency = SLOT_CRYSTAL_TRANSPARENCY,
			name = "SlotLockCrystal",
			parent = m,
		})
		crystal.CanCollide = false
		MapBuilder.tag(crystal, "Pulse")
		crystal:SetAttribute("PulseAmount", 0.10)

		-- Промпт покупки места: сервер включает его только у следующего
		-- места и только владельцу участка (SlotService).
		local prompt = Instance.new("ProximityPrompt")
		prompt.Name = "SlotPrompt"
		prompt.ActionText = slot.PromptText or "Открыть место"
		prompt.ObjectText = string.format("Место %d", index)
		prompt.KeyboardKeyCode = Enum.KeyCode.E
		prompt.HoldDuration = slot.PromptHold or 0.35
		prompt.MaxActivationDistance = 10
		prompt.RequiresLineOfSight = false
		prompt.Enabled = false
		prompt.Parent = crystal
	end

	MapBuilder.tag(m, "PetSlot")
	m:SetAttribute("SlotAccent", zoneColor)
	m:SetAttribute("SlotIndex", index)
	m:SetAttribute("SlotLabKey", labKey or "")
	m:SetAttribute("SlotPrice", slot.OpenPrice[index] or 0)
	-- Начальное состояние: открытые места открыты, следующее — «призрачное»,
	-- остальные скрыты. Дальше состоянием управляет SlotService.
	local initialState = if index <= openCount then "open" elseif index == openCount + 1 then "next" else "hidden"
	MapBuilder.setSlotState(m, initialState)
	return m
end

-- ═══════════════════════════════════════════════════════════════
--  ДОРОГИ
-- ═══════════════════════════════════════════════════════════════
function MapBuilder.avenue(road: { [string]: any }, config, parent: Instance): Part
	local from, to = road.from, road.to
	local mid = (from + to) / 2
	local cf = CFrame.lookAt(mid, to)
	local length = (to - from).Magnitude
	local width = road.width or 18
	local topY = config.SurfaceLevels.AvenueTop
	local thickness = 0.76

	local p = MapBuilder.part({
		pos = cf * CFrame.new(0, topY - thickness / 2, 0),
		size = Vector3.new(width, thickness, length),
		color = config.color(road.colorKey or "Road"), material = Enum.Material.Concrete,
		name = "Avenue", collide = true, shadow = true, parent = parent,
	})
	-- Разметка отдельными тонкими полосами: верх на проверяемом уровне,
	-- нижняя грань отделена от дорожного полотна не менее чем на 0.08.
	local lineTop = config.SurfaceLevels.AvenueLineTop
	local lineThickness = 0.06
	for _, side in { -1, 1 } do
		MapBuilder.part({
			pos = cf * CFrame.new(side * (width / 2 - 0.65), lineTop - lineThickness / 2, 0),
			size = Vector3.new(0.34, lineThickness, math.max(1, length - 1.2)),
			color = config.color("RoadLine"), material = Enum.Material.SmoothPlastic,
			name = "AvenueLine", shadow = false, parent = parent,
		})
	end
	return p
end

-- ═══════════════════════════════════════════════════════════════
--  UI-ХЕЛПЕРЫ
-- ═══════════════════════════════════════════════════════════════
function MapBuilder.billboard(adornee: BasePart, text: string, textColor: Color3, maxDistance: number?, parent: Instance?): BillboardGui
	local bb = Instance.new("BillboardGui")
	bb.Adornee = adornee
	bb.Size = UDim2.fromOffset(210, 64)
	bb.StudsOffset = Vector3.new(0, 1.6, 0)
	bb.AlwaysOnTop = false
	bb.MaxDistance = maxDistance or 80
	bb.LightInfluence = 0
	bb.Parent = parent or adornee

	local tl = Instance.new("TextLabel")
	tl.Size = UDim2.fromScale(1, 1)
	tl.BackgroundTransparency = 0.25
	tl.BackgroundColor3 = Color3.fromHex("#141826")
	tl.TextColor3 = textColor
	tl.Font = Enum.Font.FredokaOne
	tl.TextScaled = true
	tl.TextWrapped = true
	tl.Text = text
	tl.Parent = bb
	return bb
end

function MapBuilder.prompt(parent: BasePart, actionText: string, objectText: string, keyCode: Enum.KeyCode?, holdTime: number?): ProximityPrompt
	local pr = Instance.new("ProximityPrompt")
	pr.ActionText = actionText
	pr.ObjectText = objectText
	pr.KeyboardKeyCode = keyCode or Enum.KeyCode.E
	pr.HoldDuration = holdTime or 0
	pr.MaxActivationDistance = 10
	pr.RequiresLineOfSight = false
	pr.Parent = parent
	return pr
end

-- ═══════════════════════════════════════════════════════════════
--  ДЕКОР ИЗ ServerStorage.Templates
-- ═══════════════════════════════════════════════════════════════
local warnedTemplates = false

local function templatesFolder(): Folder?
	local f = ServerStorage:FindFirstChild("Templates")
	return if f and f:IsA("Folder") then f else nil
end

function MapBuilder.cloneTemplate(name: string, cf: CFrame, parent: Instance, scale: number?): Model?
	local folder = templatesFolder()
	if not folder then
		if not warnedTemplates then
			warnedTemplates = true
			warn("[MapBuilder] ServerStorage.Templates не найден — декор пропущен (это не ошибка).")
		end
		return nil
	end
	local tpl = folder:FindFirstChild(name)
	if not tpl then return nil end
	local clone = tpl:Clone()
	if not clone:IsA("Model") then
		clone:Destroy()
		return nil
	end
	if scale and scale ~= 1 then clone:ScaleTo(math.clamp(scale, 0.4, 2.5)) end
	clone:PivotTo(cf)
	for _, d in clone:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CastShadow = true
		end
	end
	MapBuilder.tag(clone, "Decor")
	clone.Parent = parent
	return clone
end

-- ═══════════════════════════════════════════════════════════════
--  СЛУЖЕБНОЕ
-- ═══════════════════════════════════════════════════════════════
function MapBuilder.clearOld(generatedRootName: string)
	local old = workspace:FindFirstChild(generatedRootName)
	if old then old:Destroy() end
end

-- ═══════════════════════════════════════════════════════════════
--  НАСЛЕДИЕ СТАРОГО ИНТЕРЬЕРА v6.2.5
--  Старые крупные статичные слитки BullionIngot_* (наследие v5.0)
--  больше не строятся: конвейерные слитки — это PressIngot_* из данных.
--  Этот пург вычищает остатки старой постройки на карте до аудита.
-- ═══════════════════════════════════════════════════════════════
function MapBuilder.PurgeLegacyIngots(root: Instance): number
	local MapConfig = require(game:GetService("ReplicatedStorage").Shared.MapConfig)
	local L = MapConfig.LegacyCleanup
	if not L or not L.Enabled then return 0 end
	local n = 0
	for _, d in ipairs(root:GetDescendants()) do
		if (d:IsA("BasePart") or d:IsA("Model"))
			and type(d.Name) == "string"
			and string.find(d.Name, L.IngotNamePattern) then
			d:Destroy()
			n += 1
		end
	end
	if n > 0 then
		warn(("[Cleanup] удалено старых слитков: %d"):format(n))
	end
	return n
end

function MapBuilder.report(target: number?, hardLimit: number?, perPlotLimit: number?)
	local parts = 0
	local root = workspace:FindFirstChild("Map") or workspace
	for _, d in root:GetDescendants() do
		if d:IsA("BasePart") then parts += 1 end
	end

	local plotParts, maxPlotParts = 0, 0
	local plotsFolder = root:FindFirstChild("Plots")
	if plotsFolder then
		for _, plot in plotsFolder:GetChildren() do
			if plot:IsA("Model") then
				local count = 0
				for _, d in plot:GetDescendants() do
					if d:IsA("BasePart") then count += 1 end
				end
				plotParts += count
				maxPlotParts = math.max(maxPlotParts, count)
			end
		end
	end

	local goal = target or 9650
	local limit = hardLimit or 9900
	local perPlot = perPlotLimit or 900
	local plotCount = if plotsFolder then #plotsFolder:GetChildren() else 0
	local average = if plotCount > 0 then math.floor(plotParts / plotCount + 0.5) else 0
	local status = if parts > limit then "ПРЕВЫШЕН ЛИМИТ" elseif parts > goal then "выше цели" else "в бюджете"
	local plotStatus = if maxPlotParts > perPlot then "ПРЕВЫШЕН ЛИМИТ НА УЧАСТОК" else "в норме"
	print(string.format(
		"[MapBuilder] BasePart в Map: %d / цель %d / предел %d (%s) · участок: %d ср. / %d макс. / лимит %d (%s)",
		parts, goal, limit, status, average, maxPlotParts, perPlot, plotStatus
	))
	return parts, maxPlotParts
end

return MapBuilder
