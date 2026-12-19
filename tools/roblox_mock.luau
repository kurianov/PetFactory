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

Vector3MT.__add = function(a, b) return vec3(a.X + b.X, a.Y + b.Y, a.Z + b.Z) end
Vector3MT.__sub = function(a, b) return vec3(a.X - b.X, a.Y - b.Y, a.Z - b.Z) end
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
function CFrameMT.__tostring(a)
	return string.format("%s %s %s", tostring(rawget(a, "_p")), tostring(rawget(a, "_c1")), tostring(rawget(a, "_c2")))
end

function CFrameMT.new(x, y, z)
	if isVector3(x) then
		return cframe(x, vec3(1, 0, 0), vec3(0, 1, 0), vec3(0, 0, 1))
	end
	return cframe(vec3(x or 0, y or 0, z or 0), vec3(1, 0, 0), vec3(0, 1, 0), vec3(0, 0, 1))
end

-- Одноосевые повороты (знаки как в Roblox).
local function rotX(a)
	local c, s = math.cos(a), math.sin(a)
	return cframe(vec3(0, 0, 0), vec3(1, 0, 0), vec3(0, c, -s), vec3(0, s, c))
end
local function rotY(a)
	local c, s = math.cos(a), math.sin(a)
	return cframe(vec3(0, 0, 0), vec3(c, 0, s), vec3(0, 1, 0), vec3(-s, 0, c))
end
local function rotZ(a)
	local c, s = math.cos(a), math.sin(a)
	return cframe(vec3(0, 0, 0), vec3(c, -s, 0), vec3(s, c, 0), vec3(0, 0, 1))
end

-- Roblox: CFrame.Angles(rx, ry, rz) ≈ fromEulerAnglesXYZ.
-- В проекте Angles используется только по одной оси, поэтому порядок не влияет.
function CFrameMT.Angles(rx, ry, rz)
	return rotY(ry) * rotX(rx) * rotZ(rz)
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
local InstanceMT = {}

local ClassParents = {
	Part = "BasePart",
	SpawnLocation = "BasePart",
	BasePart = "Instance",
	Model = "Instance",
	Folder = "Instance",
	ModuleScript = "Instance",
	Script = "Instance",
	SurfaceGui = "GuiBase",
	BillboardGui = "GuiBase",
	Frame = "GuiBase",
	TextLabel = "GuiBase",
	UICorner = "GuiBase",
	ProximityPrompt = "GuiBase",
	CFrameValue = "Instance",
	Atmosphere = "Instance",
	BloomEffect = "Instance",
	ColorCorrectionEffect = "Instance",
	Lighting = "Instance",
	PointLight = "Instance",
}

local function newInstance(className)
	local inst = setmetatable({}, InstanceMT)
	rawset(inst, "_class", className)
	rawset(inst, "_children", {})
	rawset(inst, "_attributes", {})
	rawset(inst, "Name", className)
	return inst
end

InstanceMT.__index = function(self, key)
	if key == "ClassName" then return rawget(self, "_class") end
	local class = rawget(self, "_class")
	if class == "Part" or class == "SpawnLocation" then
		if key == "CFrame" then return rawget(self, "_cframe") end
		if key == "Position" then return rawget(self, "_cframe").Position end
	end
	local value = rawget(self, key)
	if value ~= nil then return value end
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
		local old = rawget(self, "Parent")
		if old and rawget(old, "_children") then
			for i, c in ipairs(rawget(old, "_children")) do
				if c == self then table.remove(rawget(old, "_children"), i) break end
			end
		end
		rawset(self, "Parent", value)
		if value and rawget(value, "_children") then
			table.insert(rawget(value, "_children"), self)
		end
		return
	end
	local class = rawget(self, "_class")
	if class == "Part" or class == "SpawnLocation" then
		if key == "CFrame" then
			rawset(self, "_cframe", value)
			return
		end
		if key == "Position" then
			local cf = rawget(self, "_cframe")
			rawset(self, "_cframe", cframe(value, cf._r, cf._u, cf._l))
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
	for _, c in ipairs(rawget(self, "_children")) do rawset(c, "Parent", nil) end
	local children = rawget(self, "_children")
	for i = #children, 1, -1 do table.remove(children, i) end
end

function InstanceMT.Destroy(self)
	local parent = rawget(self, "Parent")
	if parent then
		for i, c in ipairs(rawget(parent, "_children")) do
			if c == self then table.remove(rawget(parent, "_children"), i) break end
		end
		rawset(self, "Parent", nil)
	end
end

function InstanceMT.SetAttribute(self, key, value)
	rawget(self, "_attributes")[key] = value
end

function InstanceMT.GetAttribute(self, key)
	return rawget(self, "_attributes")[key]
end

function InstanceMT.GetFullName(self)
	local parent = rawget(self, "Parent")
	if parent then return parent:GetFullName() .. "." .. rawget(self, "Name") end
	return rawget(self, "Name")
end

function InstanceMT.WaitForChild(self, name) return self:FindFirstChild(name) end

function InstanceMT.Clone(self)
	return newInstance(rawget(self, "_class"))
end

function InstanceMT.PivotTo(self, cf) end
function InstanceMT.GetPivot(self)
	local class = rawget(self, "_class")
	if class == "Part" or class == "SpawnLocation" then return rawget(self, "_cframe") end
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
		end
		return inst
	end,
}

-- ════════════════════════════════════════════════════════════
--  СЕРВИСЫ
-- ════════════════════════════════════════════════════════════
local tags = {}
local tagInstances = {}

local CollectionService = {
	AddTag = function(inst, tag)
		tags[inst] = tags[inst] or {}
		tags[inst][tag] = true
		tagInstances[tag] = tagInstances[tag] or {}
		table.insert(tagInstances[tag], inst)
	end,
	RemoveTag = function(inst, tag)
		if tags[inst] then tags[inst][tag] = nil end
	end,
	HasTag = function(inst, tag)
		return tags[inst] ~= nil and tags[inst][tag] == true
	end,
	GetTagged = function(tag)
		local out = {}
		for _, inst in ipairs(tagInstances[tag] or {}) do table.insert(out, inst) end
		return out
	end,
	GetInstanceAddedSignal = function()
		return { Connect = function() return { Disconnect = function() end } end }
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

local services = {
	ReplicatedStorage = ReplicatedStorage,
	ServerStorage = ServerStorage,
	ServerScriptService = ServerScriptService,
	StarterPlayer = StarterPlayer,
	Lighting = Lighting,
	Workspace = Workspace,
	CollectionService = CollectionService,
	RunService = makeService("RunService"),
	DataStoreService = makeService("DataStoreService"),
	Players = makeService("Players"),
	HttpService = makeService("HttpService"),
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
	local state = math.floor(seed) % 2147483647
	if state <= 0 then state = 1 end
	local rand = {}
	function rand:NextNumber(a, b)
		state = (state * 48271) % 2147483647
		local u = state / 2147483647
		return a + u * (b - a)
	end
	function rand:NextInteger(a, b)
		return math.floor(self:NextNumber(a, b + 1))
	end
	return rand
end

local taskLib = {
	wait = function() end,
	defer = function(fn) fn() end,
	spawn = function(fn) fn() end,
	delay = function(_, fn) fn() end,
}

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
}
ENV.UDim2 = {
	fromScale = function(x, y) return { X = x, Y = y, _kind = "UDim2" } end,
	fromOffset = function(x, y) return { X = x, Y = y, _kind = "UDim2" } end,
}
ENV.UDim = { new = function(x, y) return { X = x, Y = y, _kind = "UDim" } end }
ENV.Instance = Instance
ENV.Random = { new = makeRandom }
ENV.task = taskLib
ENV.warn = function(...) print("[warn]", ...) end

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

function MOCK.setup(sources)
	local shared = Instance.new("Folder")
	rawset(shared, "Name", "Shared")
	shared.Parent = ReplicatedStorage
	shared.MapConfig = registerModule(shared, "MapConfig", sources.MapConfig)
	shared.MapBuilder = registerModule(shared, "MapBuilder", sources.MapBuilder)
	shared.PlotBuilder = registerModule(shared, "PlotBuilder", sources.PlotBuilder)

	local serverScriptService = ServerScriptService
	serverScriptService.PlotService = registerModule(serverScriptService, "PlotService", [[
local PlotService = {}
function PlotService.start(mapFolder: Instance) end
function PlotService.init(mapFolder: Instance) end
return PlotService
]])
	MOCK.sources = sources
	return MOCK
end

return MOCK
