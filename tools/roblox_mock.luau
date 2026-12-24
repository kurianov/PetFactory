--!nonstrict
-- Мини-эмулятор Roblox API для офлайн-проверки сборщиков карты Pet Factory.
-- Используется только как тестовый инструмент (tools/verify_map.luau), в игру не попадает.

-- ════════════════════════════════════════════════════════════
--  ВЕКТОРЫ
-- ════════════════════════════════════════════════════════════
local Vector3MT = {}

local function vec3(x, y, z)
	return setmetatable({ X = x or 0, Y = y or 0, Z = z or 0, _kind = "Vector3" }, Vector3MT)
end

Vector3MT.__index = function(self, key)
	local value = rawget(self, key)
	if value ~= nil then return value end
	-- В Roblox Magnitude и Unit — свойства, а не методы.
	if key == "Magnitude" then
		return math.sqrt(self.X * self.X + self.Y * self.Y + self.Z * self.Z)
	end
	if key == "Unit" then
		local m = self.Magnitude
		if m < 1e-9 then return vec3(0, 0, 0) end
		return vec3(self.X / m, self.Y / m, self.Z / m)
	end
	return Vector3MT[key]
end

-- Roblox-овский type(): у векторов тип "Vector3", а не "table"
local function isVector3(v)
	return type(v) == "table" and rawget(v, "_kind") == "Vector3"
end

local function isCFrame(v)
	return type(v) == "table" and rawget(v, "_kind") == "CFrame"
end

Vector3MT.__add = function(a, b)
	if isCFrame(b) then -- Vector3 + CFrame → CFrame
		local mt = getmetatable(b)
		return mt.__add(b, a)
	end
	return vec3(a.X + b.X, a.Y + b.Y, a.Z + b.Z)
end
Vector3MT.__sub = function(a, b)
	if isCFrame(b) then
		local mt = getmetatable(b)
		return mt.__sub(b, a)
	end
	return vec3(a.X - b.X, a.Y - b.Y, a.Z - b.Z)
end
Vector3MT.__mul = function(a, b)
	if type(a) == "number" then return vec3(a * b.X, a * b.Y, a * b.Z) end
	if type(b) == "number" then return vec3(a.X * b, a.Y * b, a.Z * b) end
	return vec3(a.X * b.X, a.Y * b.Y, a.Z * b.Z)
end
Vector3MT.__div = function(a, b)
	if type(b) == "number" then return vec3(a.X / b, a.Y / b, a.Z / b) end
	return vec3(a.X / b.X, a.Y / b.Y, a.Z / b.Z)
end

-- ВРЕМЕННО: диагностика
local _divLogged = false
local _divCount = 0
local __origDiv = Vector3MT.__div
Vector3MT.__div = function(a, b)
	return __origDiv(a, b)
end
Vector3MT.__unm = function(a) return vec3(-a.X, -a.Y, -a.Z) end
Vector3MT.__eq = function(a, b) return a.X == b.X and a.Y == b.Y and a.Z == b.Z end
Vector3MT.__tostring = function(a) return string.format("%g, %g, %g", a.X, a.Y, a.Z) end

function Vector3MT.Dot(self, other)
	return self.X * other.X + self.Y * other.Y + self.Z * other.Z
end
function Vector3MT.Cross(self, other)
	return vec3(
		self.Y * other.Z - self.Z * other.Y,
		self.Z * other.X - self.X * other.Z,
		self.X * other.Y - self.Y * other.X
	)
end

local function vdot(a, b) return a.X * b.X + a.Y * b.Y + a.Z * b.Z end
local function vcross(a, b)
	return vec3(a.Y * b.Z - a.Z * b.Y, a.Z * b.X - a.X * b.Z, a.X * b.Y - a.Y * b.X)
end

-- ════════════════════════════════════════════════════════════
--  CFRAME
-- ════════════════════════════════════════════════════════════
-- Конвенция Roblox: кадр = позиция + ортонормированный базис-столбцы
--     c1 = RightVector, c2 = UpVector, c3 = BackVector = −LookVector
--     world = p + v.x*c1 + v.y*c2 + v.z*c3
-- CFrame * CFrame: b «внутри» a (позиция b повёрнута и сдвинута базисом a).
local CFrameMT = {}
CFrameMT.__index = function(self, key)
	if key == "Position" then return rawget(self, "_p") end
	if key == "RightVector" then return rawget(self, "_c1") end
	if key == "UpVector" then return rawget(self, "_c2") end
	if key == "LookVector" then
		local c3 = rawget(self, "_c3")
		return vec3(-c3.X, -c3.Y, -c3.Z)
	end
	if key == "X" then return rawget(self, "_p").X end
	if key == "Y" then return rawget(self, "_p").Y end
	if key == "Z" then return rawget(self, "_p").Z end
	return CFrameMT[key]
end

local function cframe(p, c1, c2, c3)
	return setmetatable({ _p = p, _c1 = c1, _c2 = c2, _c3 = c3, _kind = "CFrame" }, CFrameMT)
end

local function vdot(a, b) return a.X * b.X + a.Y * b.Y + a.Z * b.Z end
local function vcross(a, b)
	return vec3(
		a.Y * b.Z - a.Z * b.Y,
		a.Z * b.X - a.X * b.Z,
		a.X * b.Y - a.Y * b.X
	)
end

-- Поворот вектора базисом кадра (без сдвига).
local function rotate(cf, v)
	local c1, c2, c3 = rawget(cf, "_c1"), rawget(cf, "_c2"), rawget(cf, "_c3")
	return vec3(
		v.X * c1.X + v.Y * c2.X + v.Z * c3.X,
		v.X * c1.Y + v.Y * c2.Y + v.Z * c3.Y,
		v.X * c1.Z + v.Y * c2.Z + v.Z * c3.Z
	)
end

-- Поворот + сдвиг (мировая точка).
local function toWorld(cf, v)
	local w = rotate(cf, v)
	local p = rawget(cf, "_p")
	return vec3(w.X + p.X, w.Y + p.Y, w.Z + p.Z)
end

function CFrameMT.__mul(a, b)
	if rawget(b, "_kind") == "Vector3" then
		return toWorld(a, b)
	end
	return cframe(
		toWorld(a, rawget(b, "_p")),
		rotate(a, rawget(b, "_c1")),
		rotate(a, rawget(b, "_c2")),
		rotate(a, rawget(b, "_c3"))
	)
end

function CFrameMT.__eq(a, b)
	return rawget(a, "_p") == rawget(b, "_p")
		and rawget(a, "_c1") == rawget(b, "_c1")
		and rawget(a, "_c2") == rawget(b, "_c2")
		and rawget(a, "_c3") == rawget(b, "_c3")
end

-- CFrame ± Vector3 — сдвиг кадра (Roblox); Vector3 ± CFrame — тоже кадр.
function CFrameMT.__add(a, b)
	if isVector3(b) then
		local p = rawget(a, "_p")
		return cframe(vec3(p.X + b.X, p.Y + b.Y, p.Z + b.Z),
			rawget(a, "_c1"), rawget(a, "_c2"), rawget(a, "_c3"))
	end
	return a
end

function CFrameMT.__sub(a, b)
	if isVector3(b) then
		local p = rawget(a, "_p")
		return cframe(vec3(p.X - b.X, p.Y - b.Y, p.Z - b.Z),
			rawget(a, "_c1"), rawget(a, "_c2"), rawget(a, "_c3"))
	end
	return a
end
function CFrameMT.__tostring(a)
	return string.format("%s %s %s", tostring(rawget(a, "_p")), tostring(rawget(a, "_c1")), tostring(rawget(a, "_c2")))
end

function CFrameMT.new(x, y, z)
	if isVector3(x) then
		return cframe(x, vec3(1, 0, 0), vec3(0, 1, 0), vec3(0, 0, 1))
	end
	return cframe(vec3(x or 0, y or 0, z or 0), vec3(1, 0, 0), vec3(0, 1, 0), vec3(0, 0, 1))
end

-- Одноосевые повороты. Знаки — как в Roblox: столбцы базиса кадра равны
-- столбцам матрицы поворота, поэтому
--   Angles(0, +90°, 0) переводит X в −Z,  Angles(0, 0, +90°) переводит X в +Y.
local function rotX(a)
	local c, s = math.cos(a), math.sin(a)
	return cframe(vec3(0, 0, 0), vec3(1, 0, 0), vec3(0, c, s), vec3(0, -s, c))
end
local function rotY(a)
	local c, s = math.cos(a), math.sin(a)
	return cframe(vec3(0, 0, 0), vec3(c, 0, -s), vec3(0, 1, 0), vec3(s, 0, c))
end
local function rotZ(a)
	local c, s = math.cos(a), math.sin(a)
	return cframe(vec3(0, 0, 0), vec3(c, s, 0), vec3(-s, c, 0), vec3(0, 0, 1))
end

-- Roblox: CFrame.Angles(rx, ry, rz) = fromEulerAnglesXYZ =
-- Angles(rx,0,0) * Angles(0,ry,0) * Angles(0,0,rz).
function CFrameMT.Angles(rx, ry, rz)
	return rotZ(rz) * rotY(ry) * rotX(rx)
end

-- Roblox: −Z (LookVector) смотрит на цель, Up ≈ мировой +Y.
function CFrameMT.lookAt(p, t)
	local look = t - p
	if look.Magnitude < 1e-9 then look = vec3(0, 0, -1) end
	look = look.Unit
	local c1 = vcross(look, vec3(0, 1, 0))
	if c1.Magnitude < 1e-6 then c1 = vcross(look, vec3(0, 0, 1)) end
	c1 = c1.Unit
	local c3 = vec3(-look.X, -look.Y, -look.Z)
	local c2 = vcross(c3, c1)
	return cframe(p, c1, c2, c3)
end

-- Кадр other в системе координат self.
function CFrameMT:ToObjectSpace(other)
	local s1, s2, s3 = rawget(self, "_c1"), rawget(self, "_c2"), rawget(self, "_c3")
	local function toLocal(v)
		return vec3(vdot(v, s1), vdot(v, s2), vdot(v, s3))
	end
	return cframe(
		toLocal(rawget(other, "_p") - rawget(self, "_p")),
		toLocal(rawget(other, "_c1")),
		toLocal(rawget(other, "_c2")),
		toLocal(rawget(other, "_c3"))
	)
end

function CFrameMT:Lerp(other, alpha)
	return self
end

-- Точка (или вектор) в мировых координатах кадра.
function CFrameMT:VectorToWorldSpace(v)
	-- Реальный Roblox: поворот БЕЗ смещения кадра (вектор — не точка).
	-- Раньше здесь был toWorld (точка) — это маскировало ошибку записи
	-- MotionPivot через VectorToWorldSpace (v6.2.3, см. PlotBuilder).
	return rotate(self, v)
end

-- Точка в мировых координатах: поворот + смещение кадра (как в Roblox).
function CFrameMT:PointToWorldSpace(p)
	return toWorld(self, p)
end

-- Точка (или вектор) в локальных координатах кадра.
function CFrameMT:VectorToObjectSpace(v)
	local s1, s2, s3 = rawget(self, "_c1"), rawget(self, "_c2"), rawget(self, "_c3")
	return vec3(vdot(v, s1), vdot(v, s2), vdot(v, s3))
end

-- Поворот вокруг произвольной оси (формула Родригеса). Правый базис,
-- как и у Angles: столбцы кадра = образы единичных осей.
function CFrameMT.fromAxisAngle(axis, angle)
	local a = axis.Unit
	local c, s = math.cos(angle), math.sin(angle)
	local function rot(v)
		local cr = vcross(a, v)
		local d = vdot(a, v)
		return vec3(
			v.X * c + cr.X * s + a.X * d * (1 - c),
			v.Y * c + cr.Y * s + a.Y * d * (1 - c),
			v.Z * c + cr.Z * s + a.Z * d * (1 - c)
		)
	end
	return cframe(vec3(0, 0, 0), rot(vec3(1, 0, 0)), rot(vec3(0, 1, 0)), rot(vec3(0, 0, 1)))
end

-- ════════════════════════════════════════════════════════════
--  COLOR3 / UDim2 / ENUM
-- ════════════════════════════════════════════════════════════
local Color3MT = {}
Color3MT.__index = Color3MT
Color3MT.__eq = function(a, b) return a.R == b.R and a.G == b.G and a.B == b.B end

local function color3(r, g, b)
	return setmetatable({ R = r, G = g, B = b, _kind = "Color3" }, Color3MT)
end
function Color3MT.fromRGB(r, g, b) return color3(r / 255, g / 255, b / 255) end
function Color3MT.fromHex(hex)
	hex = string.gsub(hex, "#", "")
	local n = tonumber(hex, 16)
	return color3(math.floor(n / 65536) % 256 / 255, math.floor(n / 256) % 256 / 255, n % 256 / 255)
end
function Color3MT.Lerp(self, other, t)
	return color3(self.R + (other.R - self.R) * t, self.G + (other.G - self.G) * t, self.B + (other.B - self.B) * t)
end

local function makeEnum(names)
	local e = {}
	for _, name in names do
		e[name] = { Name = name, Value = 0 }
	end
	return e
end

local Enum = {
	Material = makeEnum({
		"Plastic", "SmoothPlastic", "Neon", "Metal", "Wood", "WoodPlanks", "Slate",
		"Concrete", "Cobblestone", "Brick", "Glass", "Marble", "Granite", "Sand",
		"Fabric", "DiamondPlate", "Ice", "Snow", "Asphalt", "ForceField",
	}),
	PartType = makeEnum({ "Block", "Cylinder", "Ball", "Wedge" }),
	NormalId = makeEnum({ "Top", "Bottom", "Back", "Front", "Right", "Left" }),
	Font = makeEnum({ "FredokaOne", "Gotham", "Arial", "SourceSans" }),
	ModelStreamingMode = makeEnum({ "Atomic", "Nonatomic", "Persistent", "PersistentPerPlayer" }),
	SurfaceGuiSizingMode = makeEnum({ "PixelsPerStud", "FixedSize", "CanvasSize" }),
	KeyCode = makeEnum({ "E", "R", "F", "Q", "Space" }),
	SurfaceType = makeEnum({ "Smooth", "Inlet", "Outlet", "Hinge" }),
}

-- Локальные псевдонимы: внутри mock-файла CFrame/Vector3 тоже нужны.
local Vector3 = { new = vec3, zero = vec3(0, 0, 0), one = vec3(1, 1, 1) }
local CFrame = { new = CFrameMT.new, Angles = CFrameMT.Angles, lookAt = CFrameMT.lookAt }

-- ════════════════════════════════════════════════════════════
--  INSTANCES
-- ════════════════════════════════════════════════════════════
-- ════════════════════════════════════════════════════════════════════════
--  СИГНАЛЫ (RBloxScriptSignal): Connect / Once / Fire / Wait
-- ════════════════════════════════════════════════════════════════════════
-- Текущая «спящая» корутина (nil = главный поток CLI, который не умеет yield)
local activeCoroutineRef = nil

local function makeSignal()
	local handlers = {}
	local signal = {}

	function signal:Connect(fn)
		table.insert(handlers, fn)
		local conn = { Connected = true }
		function conn:Disconnect()
			self.Connected = false
			for i, h in ipairs(handlers) do
				if h == fn then table.remove(handlers, i) break end
			end
		end
		return conn
	end

	function signal:Once(fn)
		local wrapper
		wrapper = function(...)
			for i, h in ipairs(handlers) do
				if h == wrapper then table.remove(handlers, i) break end
			end
			fn(...)
		end
		return self:Connect(wrapper)
	end

	function signal:Fire(...)
		local snapshot = {}
		for i, h in ipairs(handlers) do snapshot[i] = h end
		-- обработчики в Roblox выполняются в отдельных потоках:
		-- сбрасываем активную корутину, чтобы task.wait() внутри них не уступал управление
		local prev = activeCoroutineRef
		activeCoroutineRef = nil
		for _, h in ipairs(snapshot) do
			h(...)
		end
		activeCoroutineRef = prev
	end

	function signal:Wait()
		return nil
	end

	return signal
end

-- Оповещение о добавлении потомка (как в Roblox: DescendantAdded).
local function notifyDescendantAdded(parent, child)
	local inst = parent
	while inst do
		local signals = rawget(inst, "_signals")
		if signals and signals["DescendantAdded"] then
			signals["DescendantAdded"]:Fire(child)
		end
		inst = rawget(inst, "_parent")
	end
end

local InstanceMT = {}

local ClassParents = {
	Part = "BasePart",
	SpawnLocation = "BasePart",
	BasePart = "Instance",
	Model = "Instance",
	Folder = "Instance",
	ModuleScript = "Instance",
	Script = "Instance",
	ClickDetector = "Instance",
	SurfaceGui = "GuiBase",
	BillboardGui = "GuiBase",
	Frame = "GuiBase",
	TextLabel = "GuiBase",
	UICorner = "GuiBase",
	ProximityPrompt = "GuiBase",
	CFrameValue = "Instance",
	IntValue = "Instance",
	NumberValue = "Instance",
	StringValue = "Instance",
	BoolValue = "Instance",
	BindableEvent = "Instance",
	RemoteEvent = "Instance",
	Player = "Instance",
	Atmosphere = "Instance",
	BloomEffect = "Instance",
	ColorCorrectionEffect = "Instance",
	Lighting = "Instance",
	PointLight = "Instance",
}

-- События, которые есть у конкретных классов.
-- RemoteEvent: OnServerEvent — сигнал сервера; FireServer — метод
-- (клиентский вызов), он подаёт в тот же сигнал, см. InstanceMT.FireServer.
local CLASS_EVENTS = {
	ProximityPrompt = { "Triggered" },
	BindableEvent = { "Event" },
	RemoteEvent = { "OnServerEvent" },
	ClickDetector = { "MouseClick" },
	Player = { "CharacterAdded", "AncestryChanged" },
}

local function newInstance(className)
	local inst = setmetatable({}, InstanceMT)
	rawset(inst, "_class", className)
	rawset(inst, "_children", {})
	rawset(inst, "_attributes", {})
	rawset(inst, "_signals", {})
	rawset(inst, "Name", className)
	for _, eventName in ipairs(CLASS_EVENTS[className] or {}) do
		inst._signals[eventName] = makeSignal()
	end
	return inst
end

InstanceMT.__index = function(self, key)
	if key == "ClassName" then return rawget(self, "_class") end
	local class = rawget(self, "_class")
	if class == "Part" or class == "SpawnLocation" or class == "Camera" then
		if key == "CFrame" then return rawget(self, "_cframe") end
		if key == "Position" then return rawget(self, "_cframe").Position end
	end
	-- Родитель лежит в отдельном поле: иначе повторное присваивание
	-- Parent не попадало бы в __newindex (в Lua он срабатывает только
	-- для новых ключей) и ребёнок оставался бы в списке детей родителя.
	if key == "Parent" then return rawget(self, "_parent") end
	local value = rawget(self, key)
	if value ~= nil then return value end
	-- сигналы событий
	local signals = rawget(self, "_signals")
	if signals and signals[key] then return signals[key] end
	-- методы экземпляра (IsA, GetChildren, SetAttribute, ...)
	local method = InstanceMT[key]
	if method ~= nil then return method end
	-- поиск дочернего экземпляра по имени (как Instance.Parent.Child в Roblox)
	for _, child in ipairs(rawget(self, "_children") or {}) do
		if rawget(child, "Name") == key then return child end
	end
	return nil
end

InstanceMT.__newindex = function(self, key, value)
	if key == "Parent" then
		local old = rawget(self, "_parent")
		if old and rawget(old, "_children") then
			for i, c in ipairs(rawget(old, "_children")) do
				if c == self then table.remove(rawget(old, "_children"), i) break end
			end
		end
		rawset(self, "_parent", value)
		if value and rawget(value, "_children") then
			table.insert(rawget(value, "_children"), self)
			-- сигнал DescendantAdded получают все предки (workspace, папки)
			local function notify(root, node)
				notifyDescendantAdded(root, node)
				for _, d in ipairs(rawget(node, "_children") or {}) do
					notify(root, d)
				end
			end
			notify(value, self)
		end
		return
	end
	local class = rawget(self, "_class")
	if class == "Part" or class == "SpawnLocation" or class == "Camera" then
		if key == "CFrame" then
			rawset(self, "_cframe", value)
			return
		end
		if key == "Position" then
			-- В Roblox смена Position сохраняет ориентацию кадра.
			local cf = rawget(self, "_cframe")
			rawset(self, "_cframe", cframe(value,
				rawget(cf, "_c1"), rawget(cf, "_c2"), rawget(cf, "_c3")))
			return
		end
	end
	rawset(self, key, value)
end

function InstanceMT.IsA(self, className)
	local class = rawget(self, "_class")
	while class do
		if class == className then return true end
		class = ClassParents[class]
	end
	return false
end

function InstanceMT.GetChildren(self)
	local out = {}
	for _, c in ipairs(rawget(self, "_children")) do table.insert(out, c) end
	return out
end

function InstanceMT.GetDescendants(self)
	local out = {}
	local function walk(inst)
		for _, c in ipairs(rawget(inst, "_children")) do
			table.insert(out, c)
			walk(c)
		end
	end
	walk(self)
	return out
end

function InstanceMT.FindFirstChild(self, name)
	for _, c in ipairs(rawget(self, "_children")) do
		if rawget(c, "Name") == name then return c end
	end
	return nil
end

function InstanceMT.FindFirstChildWhichIsA(self, className)
	for _, c in ipairs(rawget(self, "_children")) do
		if c:IsA(className) then return c end
	end
	return nil
end

function InstanceMT.FindFirstChildOfClass(self, className)
	for _, c in ipairs(rawget(self, "_children")) do
		if rawget(c, "_class") == className then return c end
	end
	return nil
end

function InstanceMT.ClearAllChildren(self)
	for _, c in ipairs(rawget(self, "_children")) do rawset(c, "_parent", nil) end
	local children = rawget(self, "_children")
	for i = #children, 1, -1 do table.remove(children, i) end
end

function InstanceMT.Destroy(self)
	local parent = rawget(self, "_parent")
	if parent then
		for i, c in ipairs(rawget(parent, "_children")) do
			if c == self then table.remove(rawget(parent, "_children"), i) break end
		end
		rawset(self, "_parent", nil)
	end
end

function InstanceMT.SetAttribute(self, key, value)
	rawget(self, "_attributes")[key] = value
end

-- BindableEvent:Fire — серверные события между сервисами (PlotService.plotClaimed).
function InstanceMT.Fire(self, ...)
	local signals = rawget(self, "_signals")
	local signal = signals and signals["Event"]
	if signal then signal:Fire(...) end
end

-- RemoteEvent:FireServer — клиент шлёт событие серверу (OnServerEvent).
-- В офлайн-проверках так имитируется вызов клиента.
function InstanceMT.FireServer(self, ...)
	local signals = rawget(self, "_signals")
	local signal = signals and signals["OnServerEvent"]
	if signal then signal:Fire(...) end
end

function InstanceMT.GetAttribute(self, key)
	return rawget(self, "_attributes")[key]
end

function InstanceMT.GetFullName(self)
	local parent = rawget(self, "_parent")
	if parent then return parent:GetFullName() .. "." .. rawget(self, "Name") end
	return rawget(self, "Name")
end

function InstanceMT.WaitForChild(self, name) return self:FindFirstChild(name) end

-- Сигнал смены свойства: клиент на него подписан (например, камера).
function InstanceMT.GetPropertyChangedSignal(self, propName)
	local signals = rawget(self, "_signals")
	local key = "Prop:" .. tostring(propName)
	signals[key] = signals[key] or makeSignal()
	return signals[key]
end

function InstanceMT.Clone(self)
	return newInstance(rawget(self, "_class"))
end

function InstanceMT.PivotTo(self, cf) end
-- Model:ScaleTo — pop-in питомцев; масштаб хранится, геометрия не считается.
function InstanceMT.ScaleTo(self, scale)
	rawset(self, "_scale", scale)
end
function InstanceMT.GetScale(self)
	return rawget(self, "_scale") or 1
end
function InstanceMT.GetPivot(self)
	local class = rawget(self, "_class")
	if class == "Part" or class == "SpawnLocation" or class == "Camera" then
		return rawget(self, "_cframe")
	end
	return CFrame.new()
end

local Instance = {
	new = function(className)
		local inst = newInstance(className)
		if className == "Part" or className == "SpawnLocation" then
			rawset(inst, "_cframe", CFrame.new())
			rawset(inst, "Size", Vector3.new(4, 1, 2))
			rawset(inst, "Color", color3(1, 1, 1))
			rawset(inst, "Material", Enum.Material.SmoothPlastic)
			rawset(inst, "Transparency", 0)
			rawset(inst, "Reflectance", 0)
			rawset(inst, "Shape", Enum.PartType.Block)
			rawset(inst, "Anchored", false)
			rawset(inst, "CanCollide", true)
			rawset(inst, "CastShadow", true)
			rawset(inst, "CanQuery", true)
			rawset(inst, "CanTouch", true)
			rawset(inst, "TopSurface", Enum.SurfaceType.Smooth)
			rawset(inst, "BottomSurface", Enum.SurfaceType.Smooth)
			rawset(inst, "LocalTransparencyModifier", 0)
		end
		return inst
	end,
}

-- ════════════════════════════════════════════════════════════
--  СЕРВИСЫ
-- ════════════════════════════════════════════════════════════
local tags = {}
local tagInstances = {}
local tagSignals = {}

-- Методы-методы: в Roblox их зовут через двоеточие (self уходит первым),
-- поэтому AddTag(self, inst, tag), а не AddTag(inst, tag).
local CollectionService = {
	AddTag = function(self, inst, tag)
		local first = tags[inst] == nil or tags[inst][tag] ~= true
		tags[inst] = tags[inst] or {}
		tags[inst][tag] = true
		tagInstances[tag] = tagInstances[tag] or {}
		table.insert(tagInstances[tag], inst)
		if first and tagSignals[tag] then tagSignals[tag]:Fire(inst) end
	end,
	RemoveTag = function(self, inst, tag)
		if tags[inst] then tags[inst][tag] = nil end
	end,
	HasTag = function(self, inst, tag)
		return tags[inst] ~= nil and tags[inst][tag] == true
	end,
	GetTagged = function(self, tag)
		local out = {}
		for _, inst in ipairs(tagInstances[tag] or {}) do table.insert(out, inst) end
		return out
	end,
	GetInstanceAddedSignal = function(self, tag)
		tagSignals[tag] = tagSignals[tag] or makeSignal()
		return tagSignals[tag]
	end,
}

local function makeService(name)
	local svc = newInstance("Folder")
	rawset(svc, "Name", name)
	return svc
end

local ReplicatedStorage = makeService("ReplicatedStorage")
local ServerStorage = makeService("ServerStorage")
local ServerScriptService = makeService("ServerScriptService")
local StarterPlayer = makeService("StarterPlayer")
local Lighting = newInstance("Lighting")
local Workspace = newInstance("Folder")
rawset(Workspace, "Name", "Workspace")

-- Игроки: сервис с событиями PlayerAdded / PlayerRemoving
local Players = newInstance("Players")
rawset(Players, "Name", "Players")
Players._signals.PlayerAdded = makeSignal()
Players._signals.PlayerRemoving = makeSignal()

function Players:GetPlayers()
	local out = {}
	for _, child in ipairs(rawget(self, "_children") or {}) do
		if rawget(child, "_class") == "Player" then table.insert(out, child) end
	end
	return out
end

function Players:GetPlayerByUserId(userId)
	for _, child in ipairs(rawget(self, "_children") or {}) do
		if rawget(child, "_class") == "Player" and rawget(child, "UserId") == userId then
			return child
		end
	end
	return nil
end

-- ════════════════════════════════════════════════════════════════
--  DATASTORE (в памяти): GetDataStore → GetAsync / SetAsync / UpdateAsync
--  Нужен, чтобы офлайн-проверка могла убедиться, что купленные места
--  питомцев действительно переживают перезаход игрока.
-- ════════════════════════════════════════════════════════════════
local storeData = {}

local DataStoreService = makeService("DataStoreService")
function DataStoreService:GetDataStore(storeName)
	local key = tostring(storeName)
	local store = storeData[key]
	if not store then
		store = { name = key, data = {} }
		function store:GetAsync(dataKey)
			return store.data[dataKey]
		end
		function store:SetAsync(dataKey, value)
			store.data[dataKey] = value
			return value
		end
		function store:UpdateAsync(dataKey, transform)
			local old = store.data[dataKey]
			local new = transform(old)
			store.data[dataKey] = new
			return new
		end
		storeData[key] = store
	end
	return store
end

-- RunService: клиентский Heartbeat (двигатель анимации интерьера).
local RunService = makeService("RunService")
RunService._signals.Heartbeat = makeSignal()
RunService._signals.RenderStepped = makeSignal()

-- Камера в workspace: клиент берёт её для отсечения дальних деталей.
local Camera = newInstance("Camera")
rawset(Camera, "Name", "CurrentCamera")
rawset(Camera, "_cframe", CFrame.new(0, 10, 0))
Camera.Parent = Workspace
rawset(Workspace, "CurrentCamera", Camera)
rawset(Workspace, "_signals", rawget(Workspace, "_signals"))
rawget(Workspace, "_signals")["DescendantAdded"] = makeSignal()

-- Игрок на клиенте: LocalPlayer не в списке Players, чтобы офлайн-проверки
-- не видели лишнего владельца участка.
local LocalPlayer = newInstance("Player")
rawset(LocalPlayer, "Name", "LocalPlayer")
rawset(LocalPlayer, "UserId", 0)
rawset(Players, "LocalPlayer", LocalPlayer)

-- Клавиатура есть, тач-screen нет — клиент считает устройство обычным.
local UserInputService = makeService("UserInputService")
rawset(UserInputService, "TouchEnabled", false)
rawset(UserInputService, "KeyboardEnabled", true)

-- Настройки пользователя: SavedQualityLevel — число (как в Roblox).
local UserGameSettings = makeService("UserGameSettings")
rawset(UserGameSettings, "SavedQualityLevel", 6)
local UserSettingsService = makeService("UserSettings")
function UserSettingsService:GetService(_name)
	return UserGameSettings
end

-- ══════════════════════════════════════════════════════════════
--  HttpService:JSONEncode / JSONDecode (минимальный JSON)
--  Нужен ростеру питомцев (PetService → StringValue → MapClientFX).
-- ══════════════════════════════════════════════════════════════
local function jsonEscape(s)
	s = string.gsub(s, "\\", "\\\\")
	s = string.gsub(s, "\"", "\\\"")
	s = string.gsub(s, "\n", "\\n")
	s = string.gsub(s, "\r", "\\r")
	s = string.gsub(s, "\t", "\\t")
	s = string.gsub(s, "[%z\1-\31]", function(c)
		return string.format("\\u%04x", string.byte(c))
	end)
	return s
end

local jsonEncodeValue

local function jsonIsArray(t)
	local count, maxIndex = 0, 0
	for k in pairs(t) do
		if type(k) ~= "number" or k < 1 or k % 1 ~= 0 then return false end
		count += 1
		if k > maxIndex then maxIndex = k end
	end
	return count == maxIndex -- пустая таблица тоже «массив» (0 == 0)
end

jsonEncodeValue = function(value)
	local t = type(value)
	if t == "nil" then
		return "null"
	elseif t == "boolean" then
		return value and "true" or "false"
	elseif t == "number" then
		if value ~= value or value == math.huge or value == -math.huge then return "null" end
		if value % 1 == 0 and math.abs(value) < 2 ^ 53 then
			return string.format("%d", value)
		end
		return string.format("%.14g", value)
	elseif t == "string" then
		return "\"" .. jsonEscape(value) .. "\""
	elseif t == "table" then
		if jsonIsArray(value) then
			local n = 0
			for k in pairs(value) do if k > n then n = k end end
			local parts = {}
			for i = 1, n do parts[i] = jsonEncodeValue(value[i]) end
			return "[" .. table.concat(parts, ",") .. "]"
		end
		local parts = {}
		for k, v in pairs(value) do
			local key = if type(k) == "string" then k else tostring(k)
			parts[#parts + 1] = "\"" .. jsonEscape(key) .. "\":" .. jsonEncodeValue(v)
		end
		return "{" .. table.concat(parts, ",") .. "}"
	end
	error("JSONEncode: неподдерживаемый тип " .. t, 0)
end

local function jsonDecode(str)
	if type(str) ~= "string" then error("JSONDecode: ожидается строка", 2) end
	local pos = 1
	local len = #str
	local parseValue

	local function skipWs()
		while pos <= len do
			local c = str:sub(pos, pos)
			if c == " " or c == "\t" or c == "\n" or c == "\r" then pos += 1 else break end
		end
	end

	local function fail(msg)
		error("JSONDecode: " .. msg .. " (позиция " .. pos .. ")", 0)
	end

	local function parseString()
		pos += 1 -- кавычка
		local buf = {}
		while pos <= len do
			local c = str:sub(pos, pos)
			if c == "\"" then
				pos += 1
				return table.concat(buf)
			elseif c == "\\" then
				pos += 1
				local esc = str:sub(pos, pos)
				if esc == "n" then buf[#buf + 1] = "\n"
				elseif esc == "r" then buf[#buf + 1] = "\r"
				elseif esc == "t" then buf[#buf + 1] = "\t"
				elseif esc == "b" then buf[#buf + 1] = "\b"
				elseif esc == "f" then buf[#buf + 1] = "\f"
				elseif esc == "u" then
					local cp = tonumber(str:sub(pos + 1, pos + 4), 16)
					if not cp then fail("битый \\u-эскейп") end
					pos += 4
					if cp < 0x80 then
						buf[#buf + 1] = string.char(cp)
					elseif cp < 0x800 then
						buf[#buf + 1] = string.char(
							bit32.bor(0xC0, bit32.rshift(cp, 6)),
							bit32.bor(0x80, bit32.band(cp, 0x3F)))
					else
						buf[#buf + 1] = string.char(
							bit32.bor(0xE0, bit32.rshift(cp, 12)),
							bit32.bor(0x80, bit32.band(bit32.rshift(cp, 6), 0x3F)),
							bit32.bor(0x80, bit32.band(cp, 0x3F)))
					end
				else
					buf[#buf + 1] = esc
				end
				pos += 1
			else
				buf[#buf + 1] = c
				pos += 1
			end
		end
		fail("незакрытая строка")
	end

	local function parseNumber()
		local s = str:match("^-?%d+%.?%d*[eE][%+%-]?%d+", pos)
			or str:match("^-?%d+%.?%d*", pos)
		if not s then fail("битое число") end
		pos += #s
		return tonumber(s)
	end

	parseValue = function()
		skipWs()
		local c = str:sub(pos, pos)
		if c == "\"" then return parseString() end
		if c == "{" then
			pos += 1
			local out = {}
			skipWs()
			if str:sub(pos, pos) == "}" then pos += 1 return out end
			while true do
				skipWs()
				if str:sub(pos, pos) ~= "\"" then fail("ожидался ключ") end
				local key = parseString()
				skipWs()
				if str:sub(pos, pos) ~= ":" then fail("ожидалось двоеточие") end
				pos += 1
				out[key] = parseValue()
				skipWs()
				local ch = str:sub(pos, pos)
				pos += 1
				if ch == "}" then return out end
				if ch ~= "," then fail("ожидалась запятая или }") end
			end
		end
		if c == "[" then
			pos += 1
			local out = {}
			skipWs()
			if str:sub(pos, pos) == "]" then pos += 1 return out end
			local i = 1
			while true do
				out[i] = parseValue()
				i += 1
				skipWs()
				local ch = str:sub(pos, pos)
				pos += 1
				if ch == "]" then return out end
				if ch ~= "," then fail("ожидалась запятая или ]") end
			end
		end
		if str:sub(pos, pos + 3) == "true" then pos += 4 return true end
		if str:sub(pos, pos + 4) == "false" then pos += 5 return false end
		if str:sub(pos, pos + 3) == "null" then pos += 4 return nil end
		if c == "-" or (c >= "0" and c <= "9") then return parseNumber() end
		fail("неизвестный символ " .. tostring(c))
	end

	local result = parseValue()
	skipWs()
	if pos <= len then fail("лишние символы в конце") end
	return result
end

local HttpService = makeService("HttpService")
-- Колонный вызов (HttpService:JSONEncode(v)) передаёт self первым аргументом.
function HttpService.JSONEncode(_self, value)
	return jsonEncodeValue(value)
end
function HttpService.JSONDecode(_self, text)
	return jsonDecode(text)
end

local services = {
	ReplicatedStorage = ReplicatedStorage,
	ServerStorage = ServerStorage,
	ServerScriptService = ServerScriptService,
	StarterPlayer = StarterPlayer,
	Lighting = Lighting,
	Workspace = Workspace,
	CollectionService = CollectionService,
	RunService = RunService,
	UserInputService = UserInputService,
	DataStoreService = DataStoreService,
	Players = Players,
	HttpService = HttpService,
}

local game = {
	GetService = function(_, name)
		local svc = services[name]
		if not svc then
			svc = makeService(name)
			services[name] = svc
		end
		return svc
	end,
}

local function makeRandom(seed)
	-- Без аргумента (Random.new()) — фиксированное зерно: офлайн-прогон
	-- воспроизводимый, редкости питомцев одинаковы от запуска к запуску.
	local state = math.floor(seed or 20261221) % 2147483647
	if state <= 0 then state = 1 end
	local rand = {}
	function rand:NextNumber(a, b)
		if a == nil then a, b = 0, 1 end -- NextNumber() → [0, 1), как в Roblox
		state = (state * 48271) % 2147483647
		local u = state / 2147483647
		return a + u * (b - a)
	end
	function rand:NextInteger(a, b)
		return math.floor(self:NextNumber(a, b + 1))
	end
	return rand
end

-- ════════════════════════════════════════════════════════════════════════
--  ЗАДАЧИ (task) НА КОРУТИНАХ
--  Главный поток CLI не умеет уступать управление, поэтому task.wait()
--  вне task.spawn() — мгновенный no-op (как раньше). Внутри task.spawn()
--  корутина реально засыпает, и MOCK.step() её будит.
-- ════════════════════════════════════════════════════════════════════════
local taskLib = {}
local suspendedCoroutines = {}
local delayedTasks = {}
local activeCoroutine = nil

local function resumeOne(co)
	local prev = activeCoroutineRef
	activeCoroutineRef = co
	local ok, err = coroutine.resume(co)
	activeCoroutineRef = prev
	if not ok then
		error("Ошибка в задаче: " .. tostring(err), 0)
	end
	if coroutine.status(co) == "suspended" then
		table.insert(suspendedCoroutines, co)
	end
end

function taskLib.wait(_t)
	if activeCoroutineRef == nil then return end
	coroutine.yield()
end

function taskLib.spawn(fn, ...)
	local co = coroutine.create(fn)
	resumeOne(co)
	return co
end

function taskLib.defer(fn, ...)
	return taskLib.spawn(fn, ...)
end

function taskLib.delay(_t, fn, ...)
	table.insert(delayedTasks, { fn = fn, args = table.pack(...) })
end

-- ════════════════════════════════════════════════════════════
--  ОКРУЖЕНИЕ (ЭМУЛЯЦИЯ ГЛОБАЛОВ ROBLOX)
-- ════════════════════════════════════════════════════════════
-- В Luau CLI таблица _G доступна только для чтения, поэтому окружение
-- собирается отдельно и навешивается на загруженные чанки через setfenv.
local sandbox = getfenv(1)

local ENV = setmetatable({}, { __index = sandbox })

function ENV.typeof(value)
	if type(value) == "table" then
		local kind = rawget(value, "_kind")
		if kind then return kind end
		return "table"
	end
	return type(value)
end

ENV.game = game
ENV.workspace = Workspace
ENV.Enum = Enum
ENV.Color3 = {
	new = color3,
	fromRGB = function(r, g, b) return color3(r / 255, g / 255, b / 255) end,
	fromHex = Color3MT.fromHex,
}
ENV.Vector3 = {
	new = vec3,
	zero = vec3(0, 0, 0),
	one = vec3(1, 1, 1),
}
ENV.Vector2 = {
	new = function(x, y) return { X = x, Y = y, _kind = "Vector2" } end,
	zero = { X = 0, Y = 0, _kind = "Vector2" },
	one = { X = 1, Y = 1, _kind = "Vector2" },
}
ENV.CFrame = {
	new = CFrameMT.new,
	Angles = CFrameMT.Angles,
	lookAt = CFrameMT.lookAt,
	fromAxisAngle = CFrameMT.fromAxisAngle,
}
ENV.UDim2 = {
	fromScale = function(x, y) return { X = x, Y = y, _kind = "UDim2" } end,
	fromOffset = function(x, y) return { X = x, Y = y, _kind = "UDim2" } end,
}
ENV.UDim = { new = function(x, y) return { X = x, Y = y, _kind = "UDim" } end }
ENV.Instance = Instance
ENV.Random = { new = makeRandom }
ENV.UserSettings = function() return UserSettingsService end
ENV.task = taskLib
ENV.warn = function(...) print("[warn]", ...) end

-- Roblox-совместимая математика: math.atan(y, x) в Roblox работает как atan2,
-- а в чистом Luau второй аргумент молча игнорируется. Сектор хода двери
-- считается именно через math.atan(dx, dz), поэтому подменяем atan.
local mathCompat = {}
for key, value in pairs(math) do mathCompat[key] = value end
mathCompat.atan = function(y, x)
	if x ~= nil then return math.atan2(y, x) end
	return math.atan(y)
end
ENV.math = mathCompat

-- ════════════════════════════════════════════════════════════
--  ЗАГРУЗЧИК МОДУЛЕЙ
-- ════════════════════════════════════════════════════════════
local moduleSources = {}
local moduleCache = {}

local function registerModule(parent, name, source)
	local mod = Instance.new("ModuleScript")
	rawset(mod, "Name", name)
	mod.Parent = parent
	moduleSources[mod] = source
	return mod
end

function ENV.require(instance)
	local source = moduleSources[instance]
	if not source then
		error("Модуль не зарегистрирован: " .. tostring(instance))
	end
	if moduleCache[instance] then return moduleCache[instance] end
	local chunk, err = loadstring(source, "@" .. tostring(instance.Name))
	if not chunk then error("Синтаксическая ошибка в " .. tostring(instance.Name) .. ": " .. tostring(err)) end
	setfenv(chunk, ENV)
	local result = chunk()
	moduleCache[instance] = result
	return result
end

-- ════════════════════════════════════════════════════════════
--  СБОРКА МАКЕТА
-- ════════════════════════════════════════════════════════════
local MOCK = {}
MOCK.ENV = ENV
ENV.MOCK = MOCK
MOCK.loadWithEnv = function(code, name)
	local chunk, err = loadstring(code, name)
	if not chunk then error("Синтаксическая ошибка: " .. tostring(err)) end
	setfenv(chunk, ENV)
	return chunk
end

-- Загрузка скрипта (например ServerMain) в окружении Roblox-эмулятора.
ENV.LoadScript = function(code, name)
	return MOCK.loadWithEnv(code, name)
end

-- Создать игрока (для офлайн-проверок экономики и владения участком)
function MOCK.addPlayer(userId, name)
	local pl = newInstance("Player")
	rawset(pl, "Name", name)
	rawset(pl, "UserId", userId)
	-- Персонаж с HumanoidRootPart: PlotService телепортирует игрока на его участок.
	local character = newInstance("Model")
	rawset(character, "Name", "Character")
	local hrp = Instance.new("Part")
	rawset(hrp, "Name", "HumanoidRootPart")
	hrp.Parent = character
	character.Parent = pl
	rawset(pl, "Character", character)
	pl.Parent = Players
	Players._signals.PlayerAdded:Fire(pl)
	return pl
end

-- Удалить игрока: событие PlayerRemoving + отписка от Players.
function MOCK.removePlayer(userId)
	local pl = Players:GetPlayerByUserId(userId)
	if not pl then return nil end
	Players._signals.PlayerRemoving:Fire(pl)
	pl.Parent = nil
	return pl
end

-- Продвинуть симуляцию: разбудить все засыпающие корутины N раз.
-- Заодно прокручивается клиентский Heartbeat — так проверяется анимация.
MOCK.HEARTBEAT_DT = 1 / 60
function MOCK.step(frames)
	frames = frames or 1
	for _ = 1, frames do
		local hb = rawget(RunService, "_signals").Heartbeat
		if hb then hb:Fire(MOCK.HEARTBEAT_DT) end
		local current = suspendedCoroutines
		suspendedCoroutines = {}
		for _, co in ipairs(current) do
			if coroutine.status(co) == "suspended" then resumeOne(co) end
		end
		local queue = delayedTasks
		delayedTasks = {}
		for _, item in ipairs(queue) do
			local co = coroutine.create(item.fn)
			table.insert(suspendedCoroutines, co)
			resumeOne(co)
		end
	end
end

function MOCK.setup(sources)
	local shared = Instance.new("Folder")
	rawset(shared, "Name", "Shared")
	shared.Parent = ReplicatedStorage
	shared.MapConfig = registerModule(shared, "MapConfig", sources.MapConfig)
	shared.MapBuilder = registerModule(shared, "MapBuilder", sources.MapBuilder)
	shared.PlotBuilder = registerModule(shared, "PlotBuilder", sources.PlotBuilder)

	local serverScriptService = ServerScriptService
	-- Настоящие сервисы подключаются, когда их исходники переданы (проверка
	-- сценариев PlotService/VaultService); иначе — заглушки.
	serverScriptService.PlotService = registerModule(serverScriptService, "PlotService",
		sources.PlotService or [[
local PlotService = {}
function PlotService.start(mapFolder: Instance) end
function PlotService.init(mapFolder: Instance) end
return PlotService
]])
	serverScriptService.VaultService = registerModule(serverScriptService, "VaultService",
		sources.VaultService or [[
local VaultService = {}
function VaultService.start(mapFolder: Instance) end
return VaultService
]])
	serverScriptService.ResearchService = registerModule(serverScriptService, "ResearchService",
		sources.ResearchService or [[
local ResearchService = {}
function ResearchService.start(mapFolder: Instance) end
return ResearchService
]])
	serverScriptService.SlotService = registerModule(serverScriptService, "SlotService",
		sources.SlotService or [[
local SlotService = {}
function SlotService.start(mapFolder: Instance) end
return SlotService
]])
	serverScriptService.PetService = registerModule(serverScriptService, "PetService",
		sources.PetService or [[
local PetService = {}
function PetService.start(mapFolder: Instance) end
function PetService.GetIncomeMultiplier(player) return 1 end
function PetService.GetResearchSpeedMultiplier(player) return 1 end
function PetService.GetSlotPriceMultiplier(player) return 1 end
return PetService
]])
	MOCK.sources = sources
	return MOCK
end

-- Содержимое хранилищ DataStore — для офлайн-проверок сохранения.
function MOCK.getStoreData(storeName)
	local store = storeData[tostring(storeName)]
	return store and store.data or nil
end

return MOCK
