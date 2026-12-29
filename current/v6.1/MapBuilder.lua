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
-- v8.18: следующее к покупке место — чуть менее прозрачное, чем в v8.17,
-- в цветах своей фабрики; переливание (смена оттенков/блики) делает MapClientFX.
local SLOT_NEXT_PAD_TRANSPARENCY = 0.68
local SLOT_NEXT_GHOST_TRANSPARENCY = 0.72
local SLOT_NEXT_CRYSTAL_TRANSPARENCY = 0.45
local SLOT_NEXT_GLOW_BASE = 0.68
local SLOT_NEXT_TEXT_TRANSPARENCY = 0.55
local SLOT_NEXT_TEXT_STROKE_TRANSPARENCY = 0.78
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

function MapBuilder.slot(cf: CFrame, index: number, zoneColor: Color3, floorColor: Color3, config, parent: Instance, labKey: string?, noLock: boolean?): Model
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
	if index > openCount and not noLock then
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
	local initialState = if noLock or index <= openCount then "open"
		elseif index == openCount + 1 and index <= (slot.PaidCount or slot.Count or 999) then "next"
		else "hidden"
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

-- ═══════════════════════════════════════════════════════════════
--  v8.29: ПРОРАБОТАННЫЕ МОДЕЛИ ЯИЦ — общий рецепт для сервера (витрина
--  киоска), клиентского яйца в руках и 3D-раскола скорлупы при открытии.
--  Координаты локальные: (0, 0, 0) — центр основания яйца, высота ~3.05.
--  add(shape, name, pos, size, color, material, opts):
--    shape  — "ball" | "cyl" (ось Y) | "block";
--    pos    — Vector3 (локально); size — Vector3 (для "cyl": X = высота,
--             Y/Z = диаметр; для "ball" — диаметры по осям);
--    opts   — { rot = CFrame, transparency = 0..1, crack = 1..4, shadow = bool }.
--  half = "full" — целое яйцо; "top" / "bottom" — половинки для раскола
--  (линия раскола y = 1.5, с зубчатыми кромками). Детали с opts.crack —
--  трещины: добавляются только при withCracks = true (клиентская анимация).
-- ═══════════════════════════════════════════════════════════════
function MapBuilder.EggRecipe(kind: string, half: string, add: (string, string, Vector3, Vector3, Color3, any, any?) -> (), withCracks: boolean?)
	-- kind: id яйца (Common/Rare/Premium/Legendary/Vip) или ступень (…/Epic/…/Mythical) — приводим к стилю
	local KIND_ALIAS = { Epic = "Premium", Mythical = "Vip" }
	kind = KIND_ALIAS[kind] or kind
	local plastic = Enum.Material.SmoothPlastic
	local neon = Enum.Material.Neon
	local metal = Enum.Material.Metal
	local glass = Enum.Material.Glass
	local SPLIT = 1.3
	-- цвета совпадают с MapConfig.Thresholds.Eggs (Common/Rare/Epic/Legendary/Mythical)
	local BASE_COLORS = {
		Common = Color3.fromHex("#EDE7D9"), Rare = Color3.fromHex("#3FA9F5"), Premium = Color3.fromHex("#B15CFF"),
		Legendary = Color3.fromHex("#FF8C42"), Vip = Color3.fromHex("#FFC93C"), Season1 = Color3.fromHex("#4A2BC2"),
	}
	local base = BASE_COLORS[kind] or BASE_COLORS.Common
	local white = Color3.fromRGB(255, 248, 236)
	local gold = Color3.fromHex("#FFD24A")
	local darkCrack = Color3.fromRGB(38, 26, 16)
	local function light(k: number): Color3 return base:Lerp(Color3.new(1, 1, 1), k) end
	-- v8.45: у каждого вида яйца свой градиент скорлупы (низ → середина → верх):
	-- «луговое» кремовое, «морское» синее, «звёздно-кристальное» фиолетово-розовое,
	-- «огненное» багрово-оранжево-золотое, «королевское» золотое, сезонное «звёздное» ночное.
	local SHELL_GRADIENT = {
		Common    = { Color3.fromHex("#E6D8BE"), Color3.fromHex("#F4EBDB"), Color3.fromHex("#FFFAF0") },
		Rare      = { Color3.fromHex("#1C6FD1"), Color3.fromHex("#35B8F2"), Color3.fromHex("#BDF0FF") },
		Premium   = { Color3.fromHex("#4B21A8"), Color3.fromHex("#8A3FE0"), Color3.fromHex("#F08BFF") },
		Legendary = { Color3.fromHex("#7E0F1F"), Color3.fromHex("#FF5A1F"), Color3.fromHex("#FFD84A") },
		Vip       = { Color3.fromHex("#B87A12"), Color3.fromHex("#FFC93C"), Color3.fromHex("#FFF3B0") },
		Season1   = { Color3.fromHex("#141A54"), Color3.fromHex("#4A2BC2"), Color3.fromHex("#B9A8FF") },
	}
	local grad = SHELL_GRADIENT[kind] or SHELL_GRADIENT.Common
	local function shellColor(t: number): Color3
		t = math.clamp(t, 0, 1)
		if t < 0.5 then return grad[1]:Lerp(grad[2], t * 2) end
		return grad[2]:Lerp(grad[3], (t - 0.5) * 2)
	end
	local function inHalf(y: number): boolean
		if half == "top" then return y >= SPLIT end
		if half == "bottom" then return y < SPLIT end
		return true
	end
	-- единая точка вывода детали: фильтр половинок и трещин
	local function P(shape: string, name: string, pos: Vector3, size: Vector3, color: Color3, material: any, opts: any?)
		opts = opts or {}
		if opts.crack and not withCracks then return end
		if not inHalf(pos.Y) then return end
		add(shape, name, pos, size, color, material, opts)
	end
	-- v8.45: форма яйца — как на референсе (классическое куриное яйцо): высота 2.60,
	-- ширина 1.98 (отношение 1.31), широкий округлый низ, макушка округлая и уже;
	-- максимум радиуса — на 36 % высоты (y ≈ 0.92): R(0.30) = 0.762, R(0.50) = 0.900,
	-- R(0.90) = 0.990, R(1.50) = 0.878, R(2.05) = 0.612, R(2.40) = 0.352.
	-- Радиус оболочки на высоте y: R(y) = R0·sin(u)·(1 + k·cos(u)), cos(u) = (yc − y)/ry.
	-- Скорлупа собирается из 14 перекрывающихся эллипсоидов-срезов (EggSlice),
	-- которые дают гладкий силуэт; те же срезы — у половинок при расколе.
	local EGG_YC, EGG_RY, EGG_R0, EGG_K = 1.3, 1.3, 0.939, 0.35
	local EGG_N = 14
	local function eggRAt(y: number): number
		local c = (EGG_YC - y) / EGG_RY
		if c <= -1 or c >= 1 then return 0 end
		return EGG_R0 * math.sqrt(1 - c * c) * (1 + EGG_K * c)
	end
	local eggSlices = {}
	for i = 1, EGG_N do
		local u = (i - 0.5) * math.pi / EGG_N
		local y = EGG_YC - EGG_RY * math.cos(u)
		local r = EGG_R0 * math.sin(u) * (1 + EGG_K * math.cos(u))
		local dy = EGG_RY * math.sin(u) * (math.pi / EGG_N)
		local h = dy * (0.45 * math.min(1, math.sin(u) * 3) + 1.6 * math.sin(u) * math.sin(u))
		eggSlices[i] = { y, r, h }
	end
	-- самая широкая доля называется EggBody (сервер переименует её в EggBuy_XX)
	local eggBodyIdx = 1
	for i, sl in ipairs(eggSlices) do
		if sl[2] > eggSlices[eggBodyIdx][2] then eggBodyIdx = i end
	end
	-- поверхность яйца: lat — широта (°) на прежней разметке узоров, lon — долгота
	-- от «лица» (0° — к покупателю, −Z), scale — доля радиуса
	local function surf(latDeg: number, lonDeg: number, scale: number?): Vector3
		local lat, lon = math.rad(latDeg), math.rad(lonDeg)
		local sc = scale or 1
		local y = 1.06 + 1.06 * math.sin(lat)
		local rr = eggRAt(y) * sc
		return Vector3.new(rr * math.sin(lon), y, -rr * math.cos(lon))
	end
	local function frontZ(x: number, y: number): number
		local rr = eggRAt(y)
		return -math.sqrt(math.max(0.02, rr * rr - x * x))
	end
	local function gem(latDeg: number, lonDeg: number, size: number, color: Color3, material: any, name: string, scale: number?)
		P("block", name, surf(latDeg, lonDeg, scale or 1.07), Vector3.new(size, size, 0.16), color, material,
			{ rot = CFrame.Angles(0, math.rad(-lonDeg), 0) * CFrame.Angles(0, 0, math.rad(45)) })
	end
	local function ring(name: string, y: number, radius: number, count: number, dia: number, color: Color3, material: any, opts: any?, phase: number?)
		for i = 0, count - 1 do
			local a = math.rad((phase or 0) + i * 360 / count)
			P("ball", name, Vector3.new(math.cos(a) * radius, y, math.sin(a) * radius), Vector3.new(dia, dia, dia), color, material, opts)
		end
	end
	-- трещина: сегменты-зигзаги на передней (side = −1) или задней (+1) грани
	local function crack(group: number, pts: { any }, side: number?)
		local s = side or -1
		for _, pt in ipairs(pts) do
			local x, y = pt[1], pt[2]
			local z = frontZ(x, y)
			local pz = if s < 0 then z - 0.035 else -z + 0.035
			P("block", "EggCrack", Vector3.new(x, y, pz), Vector3.new(pt[3] or 0.07, pt[4] or 0.26, 0.07), darkCrack, plastic,
				{ crack = group, rot = CFrame.Angles(0, 0, math.rad(pt[5] or 0)) })
		end
	end
	local function spark(latDeg: number, lonDeg: number, d: number, color: Color3)
		P("ball", "EggSpark", surf(latDeg, lonDeg, 1.12), Vector3.new(d, d, d), color, neon, {})
	end
	local function gloss(x: number, y: number, z: number, sx: number, sy: number, a: number)
		-- v8.41: блик всегда на передней поверхности оболочки (z считается по R(y))
		local rr = eggRAt(y)
		local zz = -math.sqrt(math.max(0.01, rr * rr - x * x)) - 0.01
		P("ball", "EggGloss", Vector3.new(x, y, zz), Vector3.new(sx, sy, 0.2), white, glass, { transparency = a })
	end

	-- 1) СКОРЛУПА v8.41: гладкий овал из 14 перекрывающихся срезов-эллипсоидов
	--    (EggSlice1…14; самый широкий — EggBody). Целое яйцо — все срезы;
	--    половинки — срезы своей половины + зубчатая кромка раскола.
	if half == "full" then
		for i, sl in ipairs(eggSlices) do
			local nm = if i == eggBodyIdx then "EggBody" else ("EggSlice" .. i)
			P("ball", nm, Vector3.new(0, sl[1], 0), Vector3.new(2 * sl[2], 2 * sl[3], 2 * sl[2]), shellColor((i - 1) / (EGG_N - 1)), plastic, { shadow = true })
		end
	else
		for i, sl in ipairs(eggSlices) do
			local y, r, h = sl[1], sl[2], sl[3]
			if (half == "top" and y >= SPLIT) or (half == "bottom" and y < SPLIT) then
				P("ball", "EggSlice" .. i, Vector3.new(0, y, 0), Vector3.new(2 * r, 2 * h, 2 * r), shellColor((i - 1) / (EGG_N - 1)), plastic, { shadow = true })
			end
		end
		local rSplit = eggRAt(SPLIT)
		local ty = if half == "top" then SPLIT + 0.05 else SPLIT - 0.07
		for i = 0, 6 do
			local a = math.rad(i * 360 / 7 + (if half == "top" then 0 else 24))
			P("ball", "EggTooth", Vector3.new(math.cos(a) * rSplit * 0.92, ty, math.sin(a) * rSplit * 0.92), Vector3.new(0.3, 0.3, 0.3), shellColor(0.5), plastic, {})
		end
		P("ball", "EggTooth", Vector3.new(0, ty, 0), Vector3.new(0.46, 0.32, 0.46), shellColor(0.5), plastic, {})
	end

	-- 2) УЗОР И УКРАШЕНИЯ СВОЕГО ТИПА
	if kind == "Common" then
		-- Обычное: 16 пастельных крапинок, кремовые бусины-пояски, блики, искры
		local cols = { Color3.fromHex("#FF9EC4"), Color3.fromHex("#9FE3C2"), Color3.fromHex("#9AD0FF"), Color3.fromHex("#FFE08A") }
		local spots = {
			{ -28, 0, 0.21 }, { -10, 30, 0.15 }, { -24, -32, 0.17 }, { 8, 6, 0.12 }, { 22, 36, 0.16 }, { 14, -42, 0.15 },
			{ 34, -8, 0.11 }, { 38, 66, 0.10 }, { -6, 88, 0.14 }, { 12, -86, 0.13 }, { -34, 132, 0.15 }, { 10, 176, 0.16 },
			{ 34, 110, 0.12 }, { -8, -136, 0.13 }, { 52, 28, 0.08 }, { 54, -30, 0.08 },
		}
		for i, s in ipairs(spots) do
			P("ball", "EggSpot", surf(s[1], s[2], 0.965), Vector3.new(s[3] * 2, s[3] * 1.9, s[3] * 1.5), cols[(i - 1) % 4 + 1], plastic, {})
		end
		ring("EggBead", 0.56, 0.94, 14, 0.17, white, plastic, nil, 8)
		ring("EggBead", 2.40, 0.36, 8, 0.11, white, plastic, {}, 20)
		ring("EggScallop", 2.50, 0.25, 6, 0.1, light(0.5), plastic, {}, 10)
		-- v8.45: росток на макушке («луговое» яйцо)
		P("ball", "EggSproutStem", Vector3.new(0, 2.56, 0), Vector3.new(0.09, 0.16, 0.09), Color3.fromHex("#3F9B4A"), plastic, {})
		P("ball", "EggSproutLeaf", Vector3.new(-0.17, 2.61, 0), Vector3.new(0.32, 0.11, 0.16), Color3.fromHex("#5BC462"), plastic, { rot = CFrame.Angles(0, 0, math.rad(28)) })
		P("ball", "EggSproutLeaf", Vector3.new(0.17, 2.61, 0), Vector3.new(0.32, 0.11, 0.16), Color3.fromHex("#48AE52"), plastic, { rot = CFrame.Angles(0, 0, math.rad(-28)) })
		gloss(-0.38, 2.08, -0.52, 0.34, 0.62, 0.45)
		gloss(-0.52, 1.64, -0.6, 0.16, 0.28, 0.5)
		for _, s in ipairs({ { -26, 30 }, { 28, -28 }, { 4, 112 }, { -30, -104 }, { 44, 70 } }) do spark(s[1], s[2], 0.13, white) end
	elseif kind == "Rare" then
		-- Редкое: серебристые пояса с жемчугом, волны-зигзаги (2 ряда спереди и
		-- сзади), пузырьки, самоцвет на макушке
		local wave = Color3.fromHex("#FFF3DC")
		local silver = Color3.fromHex("#D5DDEA")
		P("cyl", "EggBand", Vector3.new(0, 0.7, 0), Vector3.new(0.22, 2.12, 2.12), silver, metal, { shadow = true })
		P("cyl", "EggBand", Vector3.new(0, 1.75, 0), Vector3.new(0.16, 1.62, 1.62), silver, metal, { shadow = true })
		ring("EggBead", 0.7, 1.07, 16, 0.12, white, plastic, nil, 0)
		ring("EggBead", 1.75, 0.82, 12, 0.1, white, plastic, nil, 15)
		for _, side in ipairs({ -1, 1 }) do
			for row = 0, 1 do
				for i = 0, 8 do
					local x = -0.68 + i * 0.17
					local y = 1.16 + row * 0.32 + (if i % 2 == 0 then 0.09 else -0.09)
					local z = frontZ(x, y)
					P("block", "EggWave", Vector3.new(x, y, (if side < 0 then z - 0.03 else -z + 0.03)), Vector3.new(0.2, 0.3, 0.12), wave, plastic,
						{ rot = CFrame.Angles(0, 0, math.rad(if i % 2 == 0 then 32 else -32)) })
				end
			end
		end
		for _, b in ipairs({ { 28, 0, 0.16 }, { -22, 26, 0.13 }, { 34, -50, 0.12 }, { -18, -28, 0.11 }, { 10, 62, 0.12 }, { -10, -66, 0.1 }, { 44, 20, 0.09 }, { 50, -16, 0.08 } }) do
			P("ball", "EggBubble", surf(b[1], b[2], 0.97), Vector3.new(b[3] * 2, b[3] * 2, b[3] * 1.4), light(0.6), glass, { transparency = 0.15 })
		end
		P("ball", "EggTipGem", Vector3.new(0, 2.46, 0), Vector3.new(0.3, 0.26, 0.3), white, metal, {})
		gem(8, 180, 0.34, light(0.4), neon, "EggGem", 1.02)
		gloss(-0.38, 2.12, -0.5, 0.32, 0.6, 0.45)
		gloss(-0.52, 1.68, -0.58, 0.15, 0.26, 0.5)
		for _, s in ipairs({ { -30, 34 }, { 30, -30 }, { 6, 112 }, { -34, -106 } }) do spark(s[1], s[2], 0.13, light(0.55)) end
	elseif kind == "Premium" then
		-- Премиум: золотые пояса с жемчугом, филигрань из бусин, неоновые
		-- ромбы-кристаллы, бусины-корона на макушке
		local pink = Color3.fromHex("#FF7AE0")
		local cyan = Color3.fromHex("#7AF0FF")
		local lemon = Color3.fromHex("#FFF3A8")
		P("cyl", "EggBand", Vector3.new(0, 0.7, 0), Vector3.new(0.22, 2.14, 2.14), gold, metal, { shadow = true })
		P("cyl", "EggBand", Vector3.new(0, 1.75, 0), Vector3.new(0.18, 1.62, 1.62), gold, metal, { shadow = true })
		ring("EggBead", 0.7, 1.07, 18, 0.11, white, plastic, nil, 0)
		ring("EggBead", 1.75, 0.82, 12, 0.1, lemon, neon, nil, 15)
		for _, side in ipairs({ -1, 1 }) do
			for i = 0, 5 do
				local lat = -16 + i * 11
				local lon = side * (40 + math.sin(i * 1.1) * 14)
				P("ball", "EggFiligree", surf(lat, lon, 0.99), Vector3.new(0.11, 0.11, 0.11), gold, metal, {})
			end
		end
		gem(-16, 0, 0.62, pink, neon, "EggGem")
		gem(16, 44, 0.36, cyan, neon, "EggGem")
		gem(16, -44, 0.36, cyan, neon, "EggGem")
		gem(-30, 62, 0.3, lemon, neon, "EggGem")
		gem(-30, -62, 0.3, lemon, neon, "EggGem")
		gem(18, 150, 0.42, pink, neon, "EggGem")
		gem(-24, 180, 0.34, cyan, neon, "EggGem")
		gem(44, 30, 0.22, pink, neon, "EggGem")
		gem(44, -30, 0.22, cyan, neon, "EggGem")
		P("ball", "EggTipGem", Vector3.new(0, 2.44, 0), Vector3.new(0.3, 0.26, 0.3), gold, neon, {})
		ring("EggTipBead", 2.42, 0.33, 6, 0.12, pink, neon, nil, 30)
		-- v8.45: звёздная пыль («звёздно-кристальное» яйцо)
		for _, st in ipairs({ { 34, 18 }, { 30, 76 }, { 38, -68 }, { 44, 128 }, { 46, -128 }, { 52, 44 } }) do
			gem(st[1], st[2], 0.16, lemon, neon, "EggStar", 1.05)
		end
		gloss(-0.38, 2.14, -0.48, 0.3, 0.56, 0.5)
		for _, s in ipairs({ { -30, 36 }, { 30, -30 }, { 4, 112 }, { -36, -108 }, { 52, 60 }, { -48, 116 } }) do spark(s[1], s[2], 0.15, lemon) end
	elseif kind == "Legendary" then
		-- Легендарное: багровый и золотой пояса с бусинами, неоновая молния,
		-- рубины, пламенный гребень и плавники, искры
		local fire = Color3.fromHex("#FF5A2A")
		local lemon = Color3.fromHex("#FFE45C")
		local ruby = Color3.fromHex("#E8264F")
		P("cyl", "EggBand", Vector3.new(0, 0.7, 0), Vector3.new(0.22, 2.14, 2.14), ruby, metal, { shadow = true })
		P("cyl", "EggBand", Vector3.new(0, 1.75, 0), Vector3.new(0.18, 1.62, 1.62), ruby, metal, { shadow = true })
		ring("EggBead", 0.7, 1.07, 16, 0.12, lemon, neon, nil, 0)
		ring("EggBead", 1.75, 0.82, 12, 0.1, gold, metal, nil, 15)
		for _, bt in ipairs({ { -0.03, 1.72, 24, 0.34, 0.6 }, { 0.05, 1.38, -32, 0.34, 0.64 }, { -0.02, 1.04, 24, 0.32, 0.56 }, { 0.03, 0.74, -20, 0.26, 0.4 } }) do
			P("block", "EggBolt", Vector3.new(bt[1], bt[2], frontZ(bt[1], bt[2]) - 0.04), Vector3.new(bt[4], bt[5], 0.14), lemon, neon,
				{ rot = CFrame.Angles(0, 0, math.rad(bt[3])) })
		end
		gem(-24, 52, 0.36, ruby, neon, "EggRuby")
		gem(-24, -52, 0.36, ruby, neon, "EggRuby")
		gem(24, 42, 0.3, lemon, neon, "EggGem")
		gem(24, -42, 0.3, lemon, neon, "EggGem")
		gem(10, 180, 0.5, lemon, neon, "EggGem")
		gem(46, 0, 0.24, ruby, neon, "EggRuby")
		for _, sx in ipairs({ -1, 1 }) do
			P("block", "EggFin", Vector3.new(sx * 1.16, 1.5, 0.1), Vector3.new(0.66, 0.36, 0.5), fire, neon, { rot = CFrame.Angles(0, 0, math.rad(sx * 32)), transparency = 0.1 })
			P("block", "EggFin", Vector3.new(sx * 1.34, 1.0, 0.14), Vector3.new(0.5, 0.28, 0.42), lemon, neon, { rot = CFrame.Angles(0, 0, math.rad(sx * 40)), transparency = 0.2 })
		end
		P("ball", "EggFlame", Vector3.new(0, 2.52, 0), Vector3.new(0.46, 0.8, 0.46), fire, neon, {})
		P("ball", "EggFlame", Vector3.new(0.2, 2.38, 0), Vector3.new(0.28, 0.5, 0.28), lemon, neon, {})
		P("ball", "EggFlame", Vector3.new(-0.2, 2.34, 0), Vector3.new(0.26, 0.46, 0.26), fire, neon, {})
		gloss(-0.38, 2.14, -0.5, 0.3, 0.56, 0.5)
		for _, s in ipairs({ { -34, 30 }, { 34, -28 }, { 6, 112 }, { -36, -110 }, { 52, 64 }, { -54, 72 }, { 2, 150 }, { 40, 120 } }) do spark(s[1], s[2], 0.18, lemon) end
	elseif kind == "Vip" then
		-- VIP (Mythical): золотое яйцо, неоновая аура, пояса с жемчугом, рубины и
		-- ромбы, крылья, гало из бусин, корона с зубцами и рубином, каскад искр
		local fire = Color3.fromHex("#FF7AD9")
		local cyan = Color3.fromHex("#7AF0FF")
		local ruby = Color3.fromHex("#FF3B6B")
		local lemon = Color3.fromHex("#FFF0B0")
		if half == "full" then
			-- неоновая аура вокруг VIP-яйца (только целое яйцо; в анимации её заменяет вспышка)
			P("ball", "EggAura", Vector3.new(0, 1.32, 0), Vector3.new(3.05, 3.2, 3.05), Color3.fromHex("#FFE066"), neon, { transparency = 0.84 })
		end
		P("cyl", "EggBand", Vector3.new(0, 0.7, 0), Vector3.new(0.22, 2.14, 2.14), white, neon, {})
		P("cyl", "EggBand", Vector3.new(0, 1.75, 0), Vector3.new(0.18, 1.62, 1.62), white, neon, {})
		ring("EggBead", 0.7, 1.07, 18, 0.11, white, neon, nil, 0)
		ring("EggBead", 1.75, 0.82, 12, 0.1, cyan, neon, nil, 15)
		gem(-16, 0, 0.7, ruby, neon, "EggRuby")
		gem(16, 46, 0.4, white, neon, "EggGem")
		gem(16, -46, 0.4, white, neon, "EggGem")
		gem(-28, 64, 0.34, ruby, neon, "EggRuby")
		gem(-28, -64, 0.34, ruby, neon, "EggRuby")
		gem(20, 150, 0.5, cyan, neon, "EggGem")
		gem(-26, 180, 0.4, ruby, neon, "EggGem")
		gem(42, 26, 0.24, white, neon, "EggGem")
		gem(42, -26, 0.24, white, neon, "EggGem")
		for _, sx in ipairs({ -1, 1 }) do
			P("block", "EggWing", Vector3.new(sx * 1.32, 1.55, 0.12), Vector3.new(1.1, 0.5, 0.7), fire, neon, { rot = CFrame.Angles(0, 0, math.rad(sx * 26)), transparency = 0.12 })
			P("block", "EggWing", Vector3.new(sx * 1.55, 1.0, 0.16), Vector3.new(0.8, 0.4, 0.56), white, neon, { rot = CFrame.Angles(0, 0, math.rad(sx * 38)), transparency = 0.2 })
			P("block", "EggWing", Vector3.new(sx * 1.02, 1.90, 0.14), Vector3.new(0.66, 0.34, 0.5), cyan, neon, { rot = CFrame.Angles(0, 0, math.rad(sx * 12)), transparency = 0.25 })
		end
		-- гало из бусин вокруг макушки
		ring("EggHaloBead", 2.46, 0.36, 12, 0.13, lemon, neon, nil, 0)
		-- корона (под высоту яйца 2.6)
		P("cyl", "EggCrown", Vector3.new(0, 2.72, 0), Vector3.new(0.2, 0.92, 0.92), gold, metal, { shadow = true })
		for _, a in ipairs({ 0, 72, 144, 216, 288 }) do
			local ra = math.rad(a)
			P("ball", "EggCrownSpike", Vector3.new(math.sin(ra) * 0.36, 2.96, -math.cos(ra) * 0.36), Vector3.new(0.24, 0.24, 0.24), gold, neon, {})
		end
		P("ball", "EggCrownSpike", Vector3.new(0, 3.10, 0), Vector3.new(0.36, 0.36, 0.36), gold, neon, {})
		P("ball", "EggCrownGem", Vector3.new(0, 2.74, -0.46), Vector3.new(0.22, 0.22, 0.22), ruby, neon, {})
		gloss(-0.4, 2.16, -0.5, 0.3, 0.56, 0.5)
		for _, s in ipairs({ { -32, 34 }, { 32, -30 }, { 6, 112 }, { -34, -110 }, { 50, 62 }, { -52, 70 }, { -4, 150 }, { 48, 124 }, { -46, 96 }, { 20, 78 } }) do
			spark(s[1], s[2], 0.2, white)
		end
	elseif kind == "Season1" then
		-- v8.45: СЕЗОННОЕ «Звёздное яйцо» — ночное небо: градиент индиго→фиолет→лаванда,
		-- золотой месяц-серп, созвездие из звёзд-ромбов, искры и комета
		local goldC = Color3.fromHex("#FFD24A")
		local paleC = Color3.fromHex("#FFF3C4")
		local cyanC = Color3.fromHex("#8FE9FF")
		-- месяц-серп в верхней части переда (золотой диск + вырез цветом скорлупы)
		P("ball", "EggMoon", surf(34, 0, 1.035), Vector3.new(0.46, 0.52, 0.16), goldC, neon, {})
		P("ball", "EggMoonCut", surf(34, 0, 1.06) + Vector3.new(0.12, 0.03, 0), Vector3.new(0.36, 0.42, 0.14), Color3.fromHex("#8E7CE0"), neon, {})
		-- звёзды-ромбы (созвездие)
		for _, st in ipairs({ { 12, 44, 0.24 }, { 22, -36, 0.2 }, { -14, 30, 0.22 }, { -22, -44, 0.18 }, { 4, 96, 0.2 }, { 28, 150, 0.22 }, { -10, 180, 0.24 }, { -28, 100, 0.16 }, { 44, 60, 0.18 }, { 40, -110, 0.18 }, { -34, 160, 0.16 }, { 8, -96, 0.18 } }) do
			gem(st[1], st[2], st[3], if st[1] > 30 then cyanC else paleC, neon, "EggStar", 1.05)
		end
		-- мелкие искры-звёзды
		for _, s in ipairs({ { 0, 0 }, { 18, 68 }, { -20, 60 }, { 36, -140 }, { -6, -150 }, { 48, 10 }, { -40, -20 }, { 14, 120 }, { -26, 130 }, { 30, 20 }, { -12, -70 }, { 52, 90 }, { 6, 160 }, { -46, 70 } }) do
			spark(s[1], s[2], 0.12, paleC)
		end
		-- комета: ядро и хвост из трёх шариков
		P("ball", "EggCometHead", surf(-8, 46, 1.04), Vector3.new(0.26, 0.26, 0.14), goldC, neon, {})
		P("ball", "EggCometTail", surf(-13, 52, 1.035), Vector3.new(0.2, 0.2, 0.12), paleC, neon, {})
		P("ball", "EggCometTail", surf(-18, 58, 1.03), Vector3.new(0.15, 0.15, 0.1), paleC, neon, {})
		P("ball", "EggCometTail", surf(-23, 64, 1.025), Vector3.new(0.1, 0.1, 0.1), cyanC, neon, {})
		gloss(-0.38, 1.9, -0.5, 0.3, 0.56, 0.5)
		P("ball", "EggTipGem", Vector3.new(0, 2.46, 0), Vector3.new(0.28, 0.24, 0.28), paleC, neon, {})
	end

	-- 3) ТРЕЩИНЫ (4 группы, по очереди в анимации открытия): крест-накрест
	--    по передней и задней граням
	crack(1, { { -0.36, 1.86, 0.07, 0.24, 26 }, { -0.24, 1.68, 0.07, 0.22, -28 }, { -0.36, 1.5, 0.07, 0.2, 22 } })
	crack(2, { { 0.38, 2.2, 0.06, 0.2, 30 }, { 0.28, 2.02, 0.06, 0.2, -28 }, { 0.4, 1.84, 0.06, 0.18, 24 } })
	crack(3, { { 0.02, 1.34, 0.08, 0.24, 12 }, { -0.08, 1.12, 0.08, 0.24, -24 }, { 0.04, 0.9, 0.08, 0.2, 16 } })
	crack(4, { { -0.06, 2.34, 0.06, 0.18, -14 }, { 0.1, 2.18, 0.06, 0.18, 28 }, { 0.02, 2.52, 0.05, 0.16, -8 } })
	crack(2, { { 0.3, 1.8, 0.07, 0.22, -22 }, { 0.16, 1.98, 0.07, 0.2, 26 }, { 0.28, 2.16, 0.06, 0.18, -20 } }, 1)
	crack(3, { { -0.06, 1.2, 0.08, 0.24, -14 }, { 0.08, 1.02, 0.08, 0.22, 24 }, { -0.04, 0.84, 0.08, 0.18, -12 } }, 1)
end

return MapBuilder
