--!nonstrict
--[[
	MapBuilder v5.0 — примитивы, точные уровни настилов и скульптурные хелперы Pet Factory.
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
	  • slot()   — подиум питомца; avenue(); billboard(); prompt(); cloneTemplate();
	  • батчинг (yieldEvery) и статистика (report()).

	Принцип производительности: НИ ОДНОГО PointLight на цех, только Neon + тени.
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
		cf = cf * CFrame.Angles(0, math.rad(90), 0)        -- X → Z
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
function MapBuilder.slot(cf: CFrame, index: number, zoneColor: Color3, floorColor: Color3, config, parent: Instance): Model
	local m = MapBuilder.model(string.format("PetSlot_%02d", index), parent)
	local levels = config.SurfaceLevels
	local pedSize = config.Slots.PedestalSize
	local pedBottom = levels.SlotPedestalBottom

	MapBuilder.part({
		pos = cf * CFrame.new(0, pedBottom + pedSize.Y / 2, 0),
		size = pedSize,
		color = Color3.fromHex("#F2F3F7"), material = Enum.Material.SmoothPlastic,
		name = "Pedestal", collide = true, shadow = true, parent = m,
	})

	local ring = MapBuilder.discAtTop(
		(cf * CFrame.new(0, 0, 0)).Position,
		config.Slots.RingRadius * 2,
		levels.SlotRingTop - levels.SlotRingBottom,
		levels.SlotRingTop,
		zoneColor,
		Enum.Material.Neon,
		m,
		"SlotRing"
	)
	MapBuilder.tag(ring, "SlotGlow")

	local numberPlate = MapBuilder.discAtTop(
		(cf * CFrame.new(0, 0, 0)).Position,
		config.Slots.RingRadius * 2 - 1.0,
		levels.SlotPlateTop - levels.SlotPlateBottom,
		levels.SlotPlateTop,
		Color3.fromHex("#F2F3F7"),
		Enum.Material.SmoothPlastic,
		m,
		"NumberPlate"
	)
	local sg = Instance.new("SurfaceGui")
	sg.Face = Enum.NormalId.Top
	sg.CanvasSize = Vector2.new(256, 256)
	sg.LightInfluence = 0
	sg.Parent = numberPlate
	local tl = Instance.new("TextLabel")
	tl.Size = UDim2.fromScale(1, 1)
	tl.BackgroundTransparency = 1
	tl.Font = Enum.Font.FredokaOne
	tl.TextScaled = true
	tl.TextColor3 = floorColor:Lerp(Color3.new(0, 0, 0), 0.35)
	tl.Text = tostring(index)
	tl.Parent = sg

	-- Вместо «тарелки» без окружения каждый подиум становится прозрачной
	-- питомьей капсулой с отдельным световым ободом. Все три отметки касаются
	-- друг друга или разнесены на MinGap; капсула некollidable.
	local bayBottom = levels.SlotCapsuleBottom
	local bayTop = levels.SlotCapsuleTop
	local bay = MapBuilder.cyl({
		pos = cf * CFrame.new(0, (bayBottom + bayTop) / 2, 0),
		diameter = config.Slots.BayDiameter,
		height = config.Slots.BayHeight,
		axis = "Y",
		color = config.color("Glass"),
		material = Enum.Material.Glass,
		transparency = 0.78,
		name = "PetCellGlass",
		parent = m,
	})
	bay.CanCollide = false
	bay.CanQuery = false
	bay.CanTouch = false

	local halo = MapBuilder.discAtTop(
		(cf * CFrame.new(0, 0, 0)).Position,
		config.Slots.BayHaloDiameter,
		config.Slots.BayHaloThickness,
		levels.SlotHaloTop,
		zoneColor,
		Enum.Material.Neon,
		m,
		"PetCellHalo"
	)
	halo.CanCollide = false
	halo.CanQuery = false
	MapBuilder.tag(halo, "SlotGlow")

	MapBuilder.tag(m, "PetSlot")
	m:SetAttribute("SlotIndex", index)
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

function MapBuilder.report(target: number?, hardLimit: number?)
	local parts = 0
	local root = workspace:FindFirstChild("Map") or workspace
	for _, d in root:GetDescendants() do
		if d:IsA("BasePart") then parts += 1 end
	end
	local goal = target or 8400
	local limit = hardLimit or 8500
	local status = if parts > limit then "ПРЕВЫШЕН ЛИМИТ" elseif parts > goal then "выше цели" else "в бюджете"
	print(string.format("[MapBuilder] BasePart в Map: %d / цель %d / предел %d (%s)", parts, goal, limit, status))
	return parts
end

return MapBuilder
