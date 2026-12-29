--!nonstrict
--[[
	PlotBuilder v6.1 «фабрики Igra»
	Путь: ReplicatedStorage/Shared/PlotBuilder (ModuleScript)
	Зависимости: MapConfig, MapBuilder

	Что нового в v6.1:
	  • оболочка цехов переведена на стиль Igra: тёмная панельная обшивка
	    (Shell0…Shell4), вертикальные рёбра с неоновыми «жилами», горизонтальные
	    световые швы, потолочные планки со световыми полосами, 4 подвесных
	    дисковых светильника и 2 напольных световых кольца;
	  • широкий фасад с голубыми пилястрами и крупной английской вывеской;
	  • интерьеры собираются из декларативной таблицы
	    MapConfig.Plots.Labs[key].props — той же, которую считает
	    MapConfig.validate(); руками в коде не описана ни одна деталь;
	  • места питомцев — тёмные площадки-пады с неоновым кольцом:
	    первые OpenCount открыты, остальные закрыты полупрозрачной
	    «призрачной» плитой с кристаллом-замком;
	  • runtime-аудит проверяет AABB фактически построенных BasePart
	    (интерьер, слоты, стены, пол, потолок, проход, ячейки слотов).

	PointLight в цехах — только у потолочных ламп (v6.2.4, атрибут LampLight):
	это не BasePart, бюджет MaxParts не растёт; остальной свет — Neon и Pulse.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local MapConfig = require(ReplicatedStorage.Shared.MapConfig)
local MapBuilder = require(ReplicatedStorage.Shared.MapBuilder)

local PlotBuilder = {}

local part = MapBuilder.part
local cyl = MapBuilder.cyl
local ball = MapBuilder.ball
local slope = MapBuilder.slope
local LEVELS = MapConfig.SurfaceLevels

local WALL_T = MapConfig.Plots.WallThickness
local DOOR_W = MapConfig.Plots.DoorWidth
local DOOR_TOP = MapConfig.Plots.DoorTop
local FLOOR_TOP = LEVELS.LabFloorTop

-- Корпус аннекса-хранилища: по этим деталям считается, где крыло стоит
-- на участке — внутри отмостки и не на дорожке.
local VAULT_SITE_PARTS = {
	"VaultFloor", "VaultRoof", "VaultWallBack", "VaultWallFront", "VaultWallOuter",
}

local function darken(c: Color3, k: number): Color3
	return c:Lerp(Color3.new(0, 0, 0), k)
end

local function lighten(c: Color3, k: number): Color3
	return c:Lerp(Color3.new(1, 1, 1), k)
end

local function localPoint(cf: CFrame, x: number, y: number, z: number): Vector3
	return (cf * CFrame.new(x, y, z)).Position
end

local function surfacePart(cf: CFrame, x: number, z: number, size: Vector3, topY: number, color: Color3, material: Enum.Material, name: string, parent: Instance, collide: boolean?)
	return part({
		pos = cf * CFrame.new(x, topY - size.Y / 2, z),
		size = size,
		color = color,
		material = material,
		name = name,
		collide = collide == true,
		shadow = true,
		parent = parent,
	})
end

local function topDisc(cf: CFrame, x: number, z: number, diameter: number, thickness: number, topY: number, color: Color3, material: Enum.Material, name: string, parent: Instance)
	local center = localPoint(cf, x, topY - thickness / 2, z)
	local d = MapBuilder.disc(center, diameter, color, material, parent, thickness)
	d.Name = name
	return d
end

local function addTextFace(prt: BasePart, face: Enum.NormalId, text: string, color: Color3, name: string, font: Enum.Font?)
	local gui = Instance.new("SurfaceGui")
	gui.Name = name .. "Gui"
	gui.Face = face
	gui.CanvasSize = Vector2.new(768, 192)
	gui.LightInfluence = 0
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 32
	gui.Parent = prt

	local label = Instance.new("TextLabel")
	label.Name = name
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = font or Enum.Font.FredokaOne
	label.TextScaled = true
	label.TextWrapped = true
	label.TextColor3 = color
	label.TextStrokeColor3 = Color3.fromHex("#0A0D15")
	label.TextStrokeTransparency = 0.35
	label.Text = text
	label.Parent = gui
	return label, gui
end

local function doubleSidedText(prt: BasePart, text: string, color: Color3, name: string)
	addTextFace(prt, Enum.NormalId.Front, text, color, name .. "Front")
	addTextFace(prt, Enum.NormalId.Back, text, color, name .. "Back")
end

-- Тема цеха: тёмная оболочка + неон своей темы + приглушённый металл.
local function labTheme(L)
	return {
		wall = Color3.fromHex(L.wall or "#161D2C"),
		accent = Color3.fromHex(L.accent or "#FFC642"),
		accent2 = Color3.fromHex(L.accent2 or "#C08A1E"),
	}
end

-- ═══════════════════════════════════════════════════════════════
--  КОРПУС ЦЕХА (стиль Igra): тёмный пол, панельные стены, рёбра
--  с неоновыми жилами, потолочные планки и подвесные диски.
--  В local space дверь всегда на −Z.
-- ═══════════════════════════════════════════════════════════════
local function buildShell(m: Model, cf: CFrame, L, config)
	local X, H, Z = L.size.X, L.size.Y, L.size.Z
	local hx, hz = X / 2, Z / 2
	local theme = labTheme(L)
	local d0 = config.color("Shell0")
	local d1 = config.color("Shell1")
	local d2 = config.color("Shell2")
	local d3 = config.color("Shell3")
	local accent = theme.accent
	-- v6.2.5 InteriorStyle: палитра по цехам (стены, пол, свет).
	-- Если блока нет — как в v6.2.4 (тёмная оболочка всех цехов).
	local style = MapConfig.InteriorStyle and MapConfig.InteriorStyle[L.key]
	local wallC, floorC = theme.wall, d1
	local floorMat = Enum.Material.Metal
	if style then
		wallC = style.Wall
		floorC = style.Floor
		floorMat = style.FloorMat or Enum.Material.Metal
	end
	local wallTop = H + 0.65
	local wallHeight = wallTop - FLOOR_TOP
	local roofTop = wallTop + 0.34
	local sideW = (X - 2 * WALL_T - DOOR_W) / 2
	local cladH = 4.2

	-- Пол: тёмное основание + сплошная плита покрытия (v6.3.2, без стыков).
	local floorW = X - 2 * WALL_T - 0.16
	local floorD = Z - 2 * WALL_T - 0.16
	local substrateTop = FLOOR_TOP - LEVELS.MinGap
	local substrateBottom = LEVELS.PlotFloorTop
	part({
		pos = cf * CFrame.new(0, (substrateTop + substrateBottom) / 2, 0),
		size = Vector3.new(floorW, substrateTop - substrateBottom, floorD),
		color = d0,
		material = Enum.Material.Concrete,
		name = "FloorSubstrate",
		collide = true,
		shadow = true,
		parent = m,
	})
	-- v6.2.5: роль детали для стиля и аудита.
	m:FindFirstChild("FloorSubstrate"):SetAttribute("Role", "Floor")
	-- v6.3.2: пол — одна сплошная плита без стыков и швов. Раньше это были
	-- 2×2 панели с зазором 0.10, и на однотонном тёмном мраморе зазор читался
	-- линией-стыком поперёк зала.
	local floorPanel = surfacePart(
		cf, 0, 0, Vector3.new(floorW, LEVELS.MinGap, floorD), FLOOR_TOP,
		floorC, floorMat, "FloorPanel", m, true
	)
	-- v6.2.5: роль детали для стиля и аудита.
	floorPanel:SetAttribute("Role", "Floor")

	-- Стены: 4 неперекрывающиеся плоскости + перемычка над входом.
	local function wall(localPos: CFrame, size: Vector3, name: string)
		local w = part({
			pos = cf * localPos,
			size = size,
			color = wallC,
			material = Enum.Material.SmoothPlastic,
			name = name,
			collide = true,
			shadow = true,
			parent = m,
		})
		-- v6.2.5: роль детали для стиля и аудита.
		w:SetAttribute("Role", "Wall")
		return w
	end
	local wallCenterY = FLOOR_TOP + wallHeight / 2
	local vault = L.vault

	-- Задняя стена цеха — сплошная.
	wall(CFrame.new(0, wallCenterY, hz - WALL_T / 2), Vector3.new(X - 2 * WALL_T, wallHeight, WALL_T), "WallBack")

	-- Границы круглого проёма в правой стене (банк) — хранилище сбоку.
	local holeZ0, holeZ1, holeY0, holeY1 = 0, 0, 0, 0
	if vault then
		holeZ0 = vault.doorZ - vault.holeR
		holeZ1 = vault.doorZ + vault.holeR
		holeY0 = vault.holeY - vault.holeR
		holeY1 = vault.holeY + vault.holeR
	end

	for _, sx in { -1, 1 } do
		if vault and sx > 0 then
			-- Правая стена цеха с круглым проёмом в аннекс-хранилище.
			-- Вырез квадратный (2 × holeR), его закрывает золотое кольцо.
			local wallX = hx - WALL_T / 2
			local zFront = -(hz - WALL_T)
			local zBack = hz - WALL_T
			wall(
				CFrame.new(wallX, wallCenterY, (zFront + holeZ0) / 2),
				Vector3.new(WALL_T, wallHeight, holeZ0 - zFront), "WallSide"
			)
			wall(
				CFrame.new(wallX, wallCenterY, (holeZ1 + zBack) / 2),
				Vector3.new(WALL_T, wallHeight, zBack - holeZ1), "WallSide"
			)
			local topH = wallTop - holeY1
			if topH > 0.05 then
				wall(
					CFrame.new(wallX, holeY1 + topH / 2, vault.doorZ),
					Vector3.new(WALL_T, topH, holeZ1 - holeZ0), "WallSide"
				)
			end
			local sillH = holeY0 - FLOOR_TOP
			if sillH > 0.05 then
				wall(
					CFrame.new(wallX, FLOOR_TOP + sillH / 2, vault.doorZ),
					Vector3.new(WALL_T, sillH, holeZ1 - holeZ0), "VaultSill"
				)
			end
		else
			wall(CFrame.new(sx * (hx - WALL_T / 2), wallCenterY, 0), Vector3.new(WALL_T, wallHeight, Z - 2 * WALL_T), "WallSide")
		end
		wall(
			CFrame.new(sx * (DOOR_W / 2 + sideW / 2), wallCenterY, -(hz - WALL_T / 2)),
			Vector3.new(sideW, wallHeight, WALL_T),
			"WallFront"
		)
	end

	if vault then
		-- v8.19: рама проёма — ОДНА слитная деталь (CSG-кольцо): внешний цилиндр
		-- Ø(holeR+1.35)*2 минус внутренний Ø(holeR+0.02)*2; без швов, стыков и зубцов.
		local rimR = vault.holeR + 0.675
		local rimX = hx - WALL_T - 0.175
		local outerD = (vault.holeR + 1.35) * 2
		local innerD = (vault.holeR + 0.02) * 2
		local collar = nil
		local okCSG, errCSG = pcall(function()
			local gs = game:GetService("GeometryService")
			local function ringCyl(diameter: number, thickness: number): Part
				local p = Instance.new("Part")
				p.Anchored = true
				p.Shape = Enum.PartType.Cylinder
				p.Size = Vector3.new(thickness, diameter, diameter)
				-- v8.19: цвет/материал задаём ДО CSG — UnionOperation наследует
				-- внешний вид исходного цилиндра (потом только закрепляем).
				p.Material = Enum.Material.Metal
				p.Color = accent
				p.CFrame = cf * CFrame.new(rimX, vault.holeY, vault.doorZ)
				return p
			end
			local outer = ringCyl(outerD, 0.35)
			local inner = ringCyl(innerD, 0.9)
			local res = gs:SubtractAsync(outer, { inner })
			outer:Destroy()
			inner:Destroy()
			if type(res) == "table" and #res > 0 then
				collar = res[1]
				for i = 2, #res do res[i]:Destroy() end
			end
		end)
		if okCSG and collar and collar:IsA("BasePart") then
			collar.Name = "VaultCollar"
			collar.Anchored = true
			collar.CanCollide = false
			collar.Material = Enum.Material.Metal
			collar.Color = accent
			collar.Parent = m
		else
			warn("[PlotBuilder] VaultCollar CSG недоступен: " .. tostring(errCSG))
			-- Резерв (если CSG недоступен): кольцо из 11 сегментов, как раньше.
			for i = 0, 11 do
				local a = math.rad(i * 30)
				if math.abs(a - math.rad(270)) > 0.01 then
					local seg = part({
						pos = cf * CFrame.new(rimX, vault.holeY + math.sin(a) * rimR, vault.doorZ + math.cos(a) * rimR)
							* CFrame.Angles(math.rad(90) - a, 0, 0),
						size = Vector3.new(0.35, 1.35, 2.5),
						color = accent, material = Enum.Material.Metal,
						name = "VaultCollar", shadow = true, parent = m,
					})
					seg.CanCollide = false
					seg:SetAttribute("NoSnap", true)
				end
			end
		end

		-- ── АННЕКС-ХРАНИЛИЩЕ за правой стеной цеха ──────────────────
		local ax0, ax1 = vault.annexX0, vault.annexX1
		local az0, az1 = vault.annexZ0, vault.annexZ1
		local ceilY = vault.ceilY
		local depth = az1 - az0
		local midZ = (az0 + az1) / 2
		local floorX1 = ax1 + WALL_T / 2
		local floorZ0, floorZ1 = az0 - WALL_T / 2, az1 + WALL_T / 2
		-- пол аннекса: толстая плита, нижний край створки уходит в пол
		part({
			pos = cf * CFrame.new((ax0 + floorX1) / 2, (0.5 + FLOOR_TOP) / 2, midZ),
			size = Vector3.new(floorX1 - ax0, FLOOR_TOP - 0.5, floorZ1 - floorZ0),
			color = d0, material = Enum.Material.Metal,
			name = "VaultFloor", collide = true, shadow = true, parent = m,
		})
		-- потолок и крыша аннекса
		part({
			pos = cf * CFrame.new((ax0 + floorX1) / 2, ceilY + 0.2, midZ),
			size = Vector3.new(floorX1 - ax0 + 0.8, 0.4, floorZ1 - floorZ0 + 0.8),
			color = d2, material = Enum.Material.Metal,
			name = "VaultRoof", shadow = true, parent = m,
		})
		-- дальняя стена (за манометром) и передняя стена
		part({
			pos = cf * CFrame.new((ax0 + floorX1) / 2, (FLOOR_TOP + ceilY) / 2, az1 - WALL_T / 2),
			size = Vector3.new(floorX1 - ax0, ceilY - FLOOR_TOP, WALL_T),
			color = theme.wall, material = Enum.Material.SmoothPlastic,
			name = "VaultWallBack", collide = true, shadow = true, parent = m,
		})
		part({
			pos = cf * CFrame.new((ax0 + floorX1) / 2, (FLOOR_TOP + ceilY) / 2, az0 + WALL_T / 2),
			size = Vector3.new(floorX1 - ax0, ceilY - FLOOR_TOP, WALL_T),
			color = theme.wall, material = Enum.Material.SmoothPlastic,
			name = "VaultWallFront", collide = true, shadow = true, parent = m,
		})
		-- наружная стена аннекса
		part({
			pos = cf * CFrame.new(ax1 - WALL_T / 2, (FLOOR_TOP + ceilY) / 2, midZ),
			size = Vector3.new(WALL_T, ceilY - FLOOR_TOP, floorZ1 - floorZ0),
			color = theme.wall, material = Enum.Material.SmoothPlastic,
			name = "VaultWallOuter", collide = true, shadow = true, parent = m,
		})
		-- цоколь снаружи
		part({
			pos = cf * CFrame.new(ax1 + WALL_T / 2 + 0.16, FLOOR_TOP + 0.40, midZ),
			size = Vector3.new(0.32, 0.56, floorZ1 - floorZ0 + 0.8),
			color = d0, material = Enum.Material.SmoothPlastic,
			name = "BaseCourse", shadow = true, parent = m,
		})
		-- неоновая подсветка по периметру пола хранилища
		for _, sz in { -1, 1 } do
			local strip = part({
				pos = cf * CFrame.new((ax0 + ax1) / 2, FLOOR_TOP + 0.06, midZ + sz * (depth / 2 - 0.5)),
				size = Vector3.new(ax1 - ax0 - 1.6, 0.12, 0.16),
				color = accent, material = Enum.Material.Neon,
				name = "VaultFloorGlow", parent = m,
			})
			strip.CanCollide = false
		end
		-- золотая дорожка от проёма вглубь аннекса
		local path = part({
			pos = cf * CFrame.new(ax0 + 3.4, FLOOR_TOP + 0.04, vault.doorZ),
			size = Vector3.new(6.8, 0.08, 2.4),
			color = accent, material = Enum.Material.Neon,
			name = "VaultPathGlow", parent = m,
		})
		path.CanCollide = false
		-- Подсветка просторного зала: потолочные полосы и вертикальные
		-- неоновые жилы на дальней стенке — аннекс читается как зал,
		-- а не как тёмная коробка за стеной.
		-- v8.19: потолочный светильник хранилища — ОДНА CSG-деталь: три неоновые
		-- полосы, связанные тонкой перекладиной, + тёплый PointLight (9-я лампа
		-- цеха, Beauty.Lights = 9). Экономия 2 детали на участок.
		local ceilY0 = ceilY - 0.42
		local stripLen = depth - 2.4
		local sx1 = ax0 + (ax1 - ax0) / 4
		local sx2 = ax0 + (ax1 - ax0) / 2
		local sx3 = ax0 + (ax1 - ax0) * 3 / 4
		local function newCeilBar(x: number, y: number, sx: number, sy: number, sz: number): Part
			local sp = Instance.new("Part")
			sp.Anchored = true
			sp.TopSurface = Enum.SurfaceType.Smooth
			sp.BottomSurface = Enum.SurfaceType.Smooth
			sp.Size = Vector3.new(sx, sy, sz)
			sp.CFrame = cf * CFrame.new(x, y, midZ)
			sp.Color = accent
			sp.Material = Enum.Material.Neon
			sp.CanCollide = false
			sp.CastShadow = false
			return sp
		end
		local function attachVaultLight(host: BasePart)
			-- тёплый свет в хранилище, чтобы золото, сундук и тележки читались.
			local vaultLight = Instance.new("PointLight")
			vaultLight.Color = Color3.fromHex("#FFE3A8")
			vaultLight.Brightness = 1.45
			vaultLight.Range = 30
			vaultLight.Shadows = false
			vaultLight:SetAttribute("LampLight", true)
			vaultLight.Parent = host
		end
		local ceils = {
			newCeilBar(sx1, ceilY0, 0.34, 0.16, stripLen),
			newCeilBar(sx2, ceilY0, 0.34, 0.16, stripLen),
			newCeilBar(sx3, ceilY0, 0.34, 0.16, stripLen),
			newCeilBar(sx2, ceilY - 0.36, sx3 - sx1 + 0.34, 0.06, 0.14),
		}
		local ceilUnion = nil
		local okCeil, errCeil = pcall(function()
			local res = game:GetService("GeometryService"):UnionAsync(ceils[1], { ceils[2], ceils[3], ceils[4] })
			if type(res) == "table" and #res == 1 and res[1]:IsA("BasePart") then
				ceilUnion = res[1]
			elseif type(res) == "table" then
				for i = 1, #res do res[i]:Destroy() end
			end
		end)
		if okCeil and ceilUnion then
			for i = 2, #ceils do ceils[i]:Destroy() end
			ceilUnion.Name = "VaultCeilStrip"
			ceilUnion.Anchored = true
			ceilUnion.CanCollide = false
			ceilUnion.CanQuery = false
			ceilUnion.CanTouch = false
			ceilUnion.CastShadow = false
			ceilUnion.Material = Enum.Material.Neon
			ceilUnion.Color = accent
			ceilUnion.Parent = m
			attachVaultLight(ceilUnion)
		else
			for _, sp in ipairs(ceils) do sp.Parent = m end
			attachVaultLight(ceils[2])
			warn("[PlotBuilder] VaultCeilStrip: CSG не собрано (" .. tostring(errCeil) .. ") — 4 отдельные полосы")
		end
		for _, dz in { -0.30, 0.30 } do
			local vein = part({
				pos = cf * CFrame.new(ax1 - WALL_T - 0.06, (FLOOR_TOP + ceilY) / 2, midZ + dz * (depth - 3.0)),
				size = Vector3.new(0.12, ceilY - FLOOR_TOP - 1.2, 0.30),
				color = accent, material = Enum.Material.Neon,
				name = "VaultWallVein", parent = m,
			})
			vein.CanCollide = false
		end
		for _, dy in { 4.2, 8.4 } do
			local band = part({
				pos = cf * CFrame.new(ax1 - WALL_T - 0.06, FLOOR_TOP + dy, midZ),
				size = Vector3.new(0.12, 0.22, depth - 2.0),
				color = theme.accent2, material = Enum.Material.Neon,
				name = "VaultWallBand", parent = m,
			})
			band.CanCollide = false
		end
	end
	local lintelH = wallTop - DOOR_TOP
	wall(CFrame.new(0, DOOR_TOP + lintelH / 2, -(hz - WALL_T / 2)), Vector3.new(DOOR_W, lintelH, WALL_T), "WallLintel")

	-- Панельная обшивка по низу стен.
	for _, sx in { -1, 1 } do
		if vault and sx > 0 then
			-- обшивка правой стены идёт двумя полосами: до проёма и за ним
			local zA = -(hz - WALL_T) + 0.3
			local zB = holeZ0 - 0.4
			local zC = holeZ1 + 0.4
			local zD = hz - WALL_T - 0.3
			if zB - zA > 0.2 then
				part({
					pos = cf * CFrame.new(sx * (hx - WALL_T - 0.06), FLOOR_TOP + cladH / 2, (zA + zB) / 2),
					size = Vector3.new(0.12, cladH, zB - zA),
					color = d2, material = Enum.Material.Metal,
					name = "WallCladding", shadow = true, parent = m,
				})
			end
			if zD - zC > 0.2 then
				part({
					pos = cf * CFrame.new(sx * (hx - WALL_T - 0.06), FLOOR_TOP + cladH / 2, (zC + zD) / 2),
					size = Vector3.new(0.12, cladH, zD - zC),
					color = d2, material = Enum.Material.Metal,
					name = "WallCladding", shadow = true, parent = m,
				})
			end
		else
			part({
				pos = cf * CFrame.new(sx * (hx - WALL_T - 0.06), FLOOR_TOP + cladH / 2, 0),
				size = Vector3.new(0.12, cladH, Z - 2 * WALL_T - 0.6),
				color = d2, material = Enum.Material.Metal,
				name = "WallCladding", shadow = true, parent = m,
			})
		end
	end
	part({
		pos = cf * CFrame.new(0, FLOOR_TOP + cladH / 2, hz - WALL_T - 0.06),
		size = Vector3.new(X - 2 * WALL_T - 0.6, cladH, 0.12),
		color = d2, material = Enum.Material.Metal,
		name = "WallCladding", shadow = true, parent = m,
	})

	-- Вертикальные рёбра и неоновые «жилы» на них.
	for _, sx in { -1, 1 } do
		local ribZ = { -11.0, 11.0 }
		if vault and sx > 0 then
			-- у правой стены банка проём — рёбра разводим в стороны от него,
			-- иначе ребро встало бы прямо в круглый проём (проём в центре стены)
			ribZ = { -14.0, -7.0, 7.0, 14.0 }
		end
		for _, z in ribZ do
			part({
				pos = cf * CFrame.new(sx * (hx - WALL_T - 0.17), FLOOR_TOP + (wallHeight - 0.8) / 2, z),
				size = Vector3.new(0.34, wallHeight - 0.8, 0.70),
				color = d3, material = Enum.Material.Metal,
				name = "WallRib", shadow = true, parent = m,
			})
			local vein = part({
				pos = cf * CFrame.new(sx * (hx - WALL_T - 0.40), FLOOR_TOP + (wallHeight - 2.0) / 2, z),
				size = Vector3.new(0.10, wallHeight - 2.0, 0.24),
				color = accent, material = Enum.Material.Neon,
				name = "WallVein", parent = m,
			})
			vein.CanCollide = false
		end
	end

	-- Плинтус и карниз.
	local skirtY = FLOOR_TOP + 0.25
	for _, sx in { -1, 1 } do
		if vault and sx > 0 then
			-- плинтус справа разрывается: у проёма входа в хранилище нет
			for _, zr in { { -(hz - WALL_T) + 0.2, holeZ0 - 0.3 }, { holeZ1 + 0.3, hz - WALL_T - 0.2 } } do
				local len = zr[2] - zr[1]
				if len > 0.2 then
					part({
						pos = cf * CFrame.new(sx * (hx - WALL_T - 0.13), skirtY, (zr[1] + zr[2]) / 2),
						size = Vector3.new(0.26, 0.50, len),
						color = theme.accent2, material = Enum.Material.Metal,
						name = "WallBaseboard", shadow = true, parent = m,
					})
				end
			end
		else
			part({
				pos = cf * CFrame.new(sx * (hx - WALL_T - 0.13), skirtY, 0),
				size = Vector3.new(0.26, 0.50, Z - 2 * WALL_T - 0.4),
				color = theme.accent2, material = Enum.Material.Metal,
				name = "WallBaseboard", shadow = true, parent = m,
			})
		end
	end
	part({
		pos = cf * CFrame.new(0, skirtY, hz - WALL_T - 0.13),
		size = Vector3.new(X - 2 * WALL_T - 0.4, 0.50, 0.26),
		color = theme.accent2, material = Enum.Material.Metal,
		name = "WallBaseboard", shadow = true, parent = m,
	})
	local corniceY = wallTop - 0.40
	for _, sx in { -1, 1 } do
		part({
			pos = cf * CFrame.new(sx * (hx - WALL_T - 0.17), corniceY, 0),
			size = Vector3.new(0.34, 0.34, Z - 2 * WALL_T - 0.4),
			color = d3, material = Enum.Material.Metal,
			name = "WallCornice", shadow = true, parent = m,
		})
	end
	part({
		pos = cf * CFrame.new(0, corniceY, hz - WALL_T - 0.17),
		size = Vector3.new(X - 2 * WALL_T - 0.4, 0.34, 0.34),
		color = d3, material = Enum.Material.Metal,
		name = "WallCornice", shadow = true, parent = m,
	})

	-- Горизонтальные световые швы на панелях.
	for _, sx in { -1, 1 } do
		if vault and sx > 0 then
			-- Правую стену цеха прорезает круглый проём в хранилище:
			-- шов идёт двумя кусками и не пересекает проём.
			local seamX = sx * (hx - WALL_T - 0.05)
			local zFront = -(hz - WALL_T) + 0.5
			local zBack = hz - WALL_T - 0.5
			for _, span in ipairs({ { zFront, holeZ0 - 0.3 }, { holeZ1 + 0.3, zBack } }) do
				local len = span[2] - span[1]
				if len > 0.5 then
					local seam = part({
						pos = cf * CFrame.new(seamX, FLOOR_TOP + 6.4, (span[1] + span[2]) / 2),
						size = Vector3.new(0.08, 0.16, len),
						color = accent, material = Enum.Material.Neon,
						name = "WallLightSeam", parent = m,
					})
					seam.CanCollide = false
				end
			end
		else
			local seam = part({
				pos = cf * CFrame.new(sx * (hx - WALL_T - 0.05), FLOOR_TOP + 6.4, 0),
				size = Vector3.new(0.08, 0.16, Z - 2 * WALL_T - 1.0),
				color = accent, material = Enum.Material.Neon,
				name = "WallLightSeam", parent = m,
			})
			seam.CanCollide = false
		end
	end

	-- Потолок: поперечные планки и световые полосы между ними.
	for _, z in { -10.5, -3.5, 3.5, 10.5 } do
		part({
			pos = cf * CFrame.new(0, wallTop - 0.22, z),
			size = Vector3.new(X - 2 * WALL_T - 1.6, 0.22, 1.0),
			color = d2, material = Enum.Material.Metal,
			name = "CeilingSlat", shadow = true, parent = m,
		})
	end
	for _, z in { -7.0, 7.0 } do
		local strip = part({
			pos = cf * CFrame.new(0, wallTop - 0.42, z),
			size = Vector3.new(X - 2 * WALL_T - 2.0, 0.10, 0.28),
			color = accent, material = Enum.Material.Neon,
			name = "CeilingLightStrip", parent = m,
		})
		strip.CanCollide = false
	end

	-- 2 напольных световых кольца по краям прохода.
	for _, sx in { -1, 1 } do
		local ring = cyl({
			pos = cf * CFrame.new(sx * 5.6, FLOOR_TOP + 0.04, -13.0), diameter = 3.6, height = 0.08,
			color = accent, material = Enum.Material.Neon,
			name = "FloorLightRing", parent = m,
		})
		ring.CanCollide = false
	end

	-- Сплошная плита-крыша (у банка её роль играют скаты двускатной кровли).
	if L.key ~= "Money" then
		part({
			pos = cf * CFrame.new(0, wallTop + 0.17, 0),
			size = Vector3.new(X + 0.4, 0.34, Z + 0.4),
			color = d2, material = Enum.Material.Metal,
			name = "RoofDeck", collide = true, shadow = true, parent = m,
		})
	end

	-- Тонкий наружный цоколь.
	local bandY = FLOOR_TOP + 0.40
	local bandH = 0.56
	for _, sx in { -1, 1 } do
		part({
			pos = cf * CFrame.new(sx * (hx + 0.16), bandY, 0),
			size = Vector3.new(0.32, bandH, Z - 2.0),
			color = d0, material = Enum.Material.SmoothPlastic,
			name = "BaseCourse", shadow = true, parent = m,
		})
	end
	for _, sz in { -1, 1 } do
		part({
			pos = cf * CFrame.new(0, bandY, sz * (hz + 0.16)),
			size = Vector3.new(X - 2.0, bandH, 0.32),
			color = d0, material = Enum.Material.SmoothPlastic,
			name = "BaseCourse", shadow = true, parent = m,
		})
	end

	m:SetAttribute("LabKey", L.key)
	m:SetAttribute("WallTop", wallTop)
	m:SetAttribute("RoofTop", roofTop)
	return accent, d0, wallTop, roofTop
end

-- ═══════════════════════════════════════════════════════════════
--  ФАСАД И ВХОДНАЯ ГРУППА: широкий фасад с голубыми пилястрами,
--  крупная английская вывеска, портал, навес, ступени и болларды.
-- ═══════════════════════════════════════════════════════════════
local function buildEntrance(m: Model, cf: CFrame, L, config, accent: Color3, plotIndex: number)
	local X, Z = L.size.X, L.size.Z
	local hx, hz = X / 2, Z / 2
	local frontFace = -(hz + 0.42)
	-- v7.4: входная группа в цветах и материале концепции каждого цеха.
	local theme = ({
		Money = {
			frame = Color3.fromHex("#9A7434"), trim = Color3.fromHex("#E0B15A"),
			pilaster = Color3.fromHex("#E9DCC0"), pilasterCap = Color3.fromHex("#E0B15A"), pilasterDx = 11.0,
			signBg = Color3.fromHex("#2A1F14"), signText = accent, signW = math.min(X * 0.44, 22), signH = 2.60, signY = DOOR_TOP + 1.90,
			canopy = Color3.fromHex("#3B2C1E"), coping = Color3.fromHex("#E0B15A"), doorNeon = accent,
			threshold = Color3.fromHex("#C08A1E"),
			stepOuter = Color3.fromHex("#D9C7A0"), stepInner = Color3.fromHex("#F0E4CA"),
		},
		Research = {
			frame = Color3.fromHex("#5F82A2"), trim = Color3.fromHex("#8FB0CC"),
			pilaster = Color3.fromHex("#3E6288"), pilasterCap = Color3.fromHex("#35C9F2"), pilasterDx = 15.2,
			signBg = Color3.fromHex("#0B2238"), signText = accent, signW = math.min(X * 0.44, 22), signH = 2.60, signY = DOOR_TOP + 1.90,
			canopy = Color3.fromHex("#2C4866"), coping = Color3.fromHex("#35C9F2"), doorNeon = accent,
			threshold = Color3.fromHex("#3E6288"),
			stepOuter = Color3.fromHex("#8FA9BE"), stepInner = Color3.fromHex("#C9DBE8"),
		},
		Upgrade = {
			frame = Color3.fromHex("#3A2D5C"), trim = Color3.fromHex("#9B7BD4"),
			signBg = Color3.fromHex("#1A1230"), signText = Color3.fromHex("#D8B4FE"), signW = 14.4, signH = 1.65, signY = 15.95,
			canopy = nil, doorNeon = Color3.fromHex("#D8B4FE"),
			threshold = Color3.fromHex("#3A2D5C"),
			stepOuter = Color3.fromHex("#6F5F94"), stepInner = Color3.fromHex("#A795C9"),
		},
	})[L.key]

	-- Портал двери.
	for _, sx in { -1, 1 } do
		part({
			pos = cf * CFrame.new(sx * (DOOR_W / 2 + 0.35), (FLOOR_TOP + DOOR_TOP) / 2, frontFace),
			size = Vector3.new(0.50, DOOR_TOP - FLOOR_TOP, 0.28),
			color = theme.frame, material = Enum.Material.Metal,
			name = "DoorJamb", shadow = true, parent = m,
		})
	end
	part({
		pos = cf * CFrame.new(0, DOOR_TOP + 0.40, frontFace),
		size = Vector3.new(DOOR_W + 1.0, 0.32, 0.28),
		color = theme.trim, material = Enum.Material.Metal,
		name = "DoorLintelTrim", shadow = true, parent = m,
	})
	part({
		pos = cf * CFrame.new(0, FLOOR_TOP + 0.10, -(hz + 0.72)),
		size = Vector3.new(DOOR_W - 0.20, 0.20, 1.00),
		color = theme.threshold, material = Enum.Material.Metal,
		name = "Threshold", collide = true, shadow = true, parent = m,
	})

	-- Пилястры: у банка — мраморные с латунными капителями, у лаборатории —
	-- стальные рёбра обшивки; у башни ДНК их заменяют готические башни.
	if theme.pilaster then
		for _, sx in { -1, 1 } do
			local px = sx * (DOOR_W / 2 + theme.pilasterDx)
			part({
				pos = cf * CFrame.new(px, FLOOR_TOP + (DOOR_TOP - FLOOR_TOP) / 2 + 0.6, -(hz + 0.30)),
				size = Vector3.new(1.5, DOOR_TOP - FLOOR_TOP + 1.2, 0.55),
				color = theme.pilaster, material = Enum.Material.Marble,
				name = "FacadePilaster", shadow = true, parent = m,
			})
			part({
				pos = cf * CFrame.new(px, DOOR_TOP + 1.35, -(hz + 0.30)),
				size = Vector3.new(1.9, 0.45, 0.70),
				color = theme.pilasterCap, material = Enum.Material.Metal,
				name = "FacadePilasterCap", shadow = true, parent = m,
			})
		end
	end

	-- Крупная вывеска: английское имя цеха и русский номер.
	local signText = string.format("%s\n%s  ·  №%02d", L.signEn or "PET FACTORY", L.label, plotIndex)
	local sign = part({
		pos = cf * CFrame.new(0, theme.signY, frontFace),
		size = Vector3.new(theme.signW, theme.signH, 0.50),
		color = theme.signBg, material = Enum.Material.Metal,
		name = "LabSign", shadow = true, parent = m,
	})
	doubleSidedText(sign, signText, theme.signText, "LabSignText")

	-- Неоновая полоса над дверью.
	local doorNeon = part({
		pos = cf * CFrame.new(0, DOOR_TOP + 0.30, -(hz + 0.84)),
		size = Vector3.new(DOOR_W + 1.2, 0.14, 0.14),
		color = theme.doorNeon, material = Enum.Material.Neon,
		name = "DoorNeon", parent = m,
	})
	doorNeon.CanCollide = false

	-- Две ступени: внешняя кромка точно совпадает с дорожкой.
	local stepOuterOffset = config.Plots.EntryStepOuterOffset
	local stepOuterDepth = config.Plots.EntryStepOuterDepth
	surfacePart(
		cf, 0, -(hz + stepOuterOffset), Vector3.new(DOOR_W + 4.0, 0.16, stepOuterDepth),
		LEVELS.PlotPathTop, theme.stepOuter, Enum.Material.Cobblestone, "EntryStepOuter", m, true
	)
	surfacePart(
		cf, 0, -(hz + 1.36), Vector3.new(DOOR_W + 2.4, 0.16, 1.25),
		FLOOR_TOP, theme.stepInner, Enum.Material.Marble, "EntryStepInner", m, true
	)

	-- v7.3: ковровая дорожка в цвете цеха продолжает внутреннюю аллею
	-- по ступеням, порогу и проёму до уличного ковра (без неоновых «перил»):
	-- тёмный мрамор PromBase + тонкая неоновая окантовка.
	do
		local carpetTheme = ({
			Money    = { base = Color3.fromHex("#3B2C1E"), line = Color3.fromHex("#FFC642"), inner = Color3.fromHex("#FFE3A8") },
			Research = { base = Color3.fromHex("#14324A"), line = Color3.fromHex("#35C9F2"), inner = Color3.fromHex("#7DE8FF") },
			Upgrade  = { base = Color3.fromHex("#241638"), line = Color3.fromHex("#A855F7"), inner = Color3.fromHex("#D8B4FE") },
		})[L.key]
		local function carpetSlab(name: string, yCenter: number, size: Vector3, zCenter: number, collide: boolean, castShadow: boolean?)
			return part({
				pos = cf * CFrame.new(0, yCenter, zCenter),
				size = size, color = carpetTheme.base, material = Enum.Material.Marble,
				name = name, collide = collide, shadow = castShadow == true, parent = m,
			})
		end
		local function carpetPiping(yCenter: number, len: number, zCenter: number)
			for _, sx in { -1, 1 } do
				part({
					pos = cf * CFrame.new(sx * 3.49, yCenter, zCenter),
					size = Vector3.new(0.22, 0.03, len),
					color = carpetTheme.line, material = Enum.Material.Neon,
					name = "EntryCarpetPipe", collide = false, shadow = false, parent = m,
				})
			end
		end
		-- Внешняя ступень (верх 1.16 → ковёр 1.20), внутренняя (1.32 → 1.36),
		-- порог (1.52 → 1.56) и ровный настил в проёме (1.36, до пола цеха).
		-- Внешний ковёр — во всю глубину ступени, встык с уличным ковром.
		carpetSlab("EntryCarpetOuter", 1.17, Vector3.new(7.2, 0.06, stepOuterDepth), -(hz + stepOuterOffset), false)
		carpetPiping(1.21, stepOuterDepth - 0.14, -(hz + stepOuterOffset))
		carpetSlab("EntryCarpetInner", 1.33, Vector3.new(7.2, 0.06, 1.21), -(hz + 1.36), false)
		carpetPiping(1.36, 1.13, -(hz + 1.36))
		carpetSlab("EntryCarpetThreshold", 1.53, Vector3.new(7.2, 0.06, 0.96), -(hz + 0.72), false)
		carpetPiping(1.56, 0.88, -(hz + 0.72))
		local doorwayZ = -(hz - 0.35)
		carpetSlab("EntryDoorway", 1.26, Vector3.new(7.2, 0.20, 1.14), doorwayZ, true, true)
		carpetPiping(1.36, 1.06, doorwayZ)
	end

	-- Навес над дверью: у банка — ореховый с латунью, у лаборатории — стальной
	-- с голубым кантом; у башни ДНК его заменяет готический вимперг (dressOutside).
	if theme.canopy then
		local canopyY = DOOR_TOP + 3.85
		local canopyZ = -(hz + 2.50)
		part({
			pos = cf * CFrame.new(0, canopyY, canopyZ),
			size = Vector3.new(DOOR_W + 10.0, 0.40, 5.00),
			color = theme.canopy, material = Enum.Material.Metal,
			name = "EntryCanopy", shadow = true, parent = m,
		})
		part({
			pos = cf * CFrame.new(0, canopyY + 0.36, canopyZ),
			size = Vector3.new(DOOR_W + 9.0, 0.16, 4.80),
			color = theme.coping, material = Enum.Material.SmoothPlastic,
			name = "CanopyCoping", shadow = true, parent = m,
		})
	end
	-- v7.4: типовые болларды и фонари убраны — их роли исполняют
	-- концептуальные детали фасадов (колонны, пузырьковые фонари, башни).
end

-- ═══════════════════════════════════════════════════════════════
--  СИЛУЭТЫ: двускатная кровля банка, купол лаборатории,
--  башня-перегонка с неоновым кольцом.
-- ═══════════════════════════════════════════════════════════════
local function dressMoney(m: Model, cf: CFrame, L, config, accent: Color3, wallTop: number)
	local X, Z = L.size.X, L.size.Z
	local hx, hz = X / 2, Z / 2
	local walnut = Color3.fromHex("#3A2A1E")
	local walnutDark = Color3.fromHex("#2E2118")
	local brass = Color3.fromHex("#C08A1E")
	local brassHi = Color3.fromHex("#E8BD6A")
	local gold = Color3.fromHex("#FFC642")
	local cream = Color3.fromHex("#EFE2C6")
	local angle = math.rad(16)
	local run = hx + 0.45
	local rise = run * math.tan(angle)
	local slopeLen = math.sqrt(run * run + rise * rise)
	local ridgeY = wallTop + rise
	local roofDepth = Z + 0.70

	-- v7.4 «Золотая ротонда»: ореховая кровля с золотыми швами и куполом-ротондой.
	for _, sx in { -1, 1 } do
		local tilt = -16 * sx
		slope({
			pos = cf * CFrame.new(sx * run / 2, wallTop + rise / 2 + 0.16, 0),
			size = Vector3.new(slopeLen, 0.24, roofDepth),
			tilt = tilt, tiltAxis = "Z",
			color = walnut, material = Enum.Material.Metal,
			name = "RoofSlope", shadow = true, parent = m,
		})
		for _, off in { 0.28, 0.58, 0.85 } do
			local x = sx * run * off
			local y = wallTop + (run - math.abs(x)) * math.tan(angle) + 0.42
			local seam = part({
				pos = cf * CFrame.new(x, y, 0) * CFrame.Angles(0, 0, math.rad(tilt)),
				size = Vector3.new(0.16, 0.08, Z + 0.40),
				color = gold, material = Enum.Material.Neon,
				name = "RoofSeam", parent = m,
			})
			seam.CanCollide = false
		end
	end

	-- Карниз по верхнему краю длинных стен: скаты ложатся на него, и под
	-- кровлей не остаётся щели — зал банка закрыт целиком.
	for _, sx in { -1, 1 } do
		part({
			pos = cf * CFrame.new(sx * (hx - WALL_T / 2), wallTop + 0.10, 0),
			size = Vector3.new(WALL_T + 0.26, 0.30, Z - 0.4),
			color = brass, material = Enum.Material.Metal,
			name = "RoofEaveTrim", shadow = true, parent = m,
		})
	end

	part({
		pos = cf * CFrame.new(0, ridgeY + 0.34, 0),
		size = Vector3.new(1.30, 0.36, Z + 1.0),
		color = brassHi, material = Enum.Material.Metal,
		name = "RoofRidge", shadow = true, parent = m,
	})
	-- Золотая гребёнка-шпили на коньке по сторонам от ротонды.
	for _, cz2 in { -12.4, -6.4, 6.4, 12.4 } do
		part({
			pos = cf * CFrame.new(0, ridgeY + 1.0, cz2), size = Vector3.new(0.24, 0.96, 0.24),
			color = brassHi, material = Enum.Material.Metal,
			name = "RidgeCrest", shadow = true, parent = m,
		})
	end

	-- Торцы: два треугольных фронтона.
	for _, sz in { -1, 1 } do
		local z = sz * (hz + 0.60)
		for _, sx in { -1, 1 } do
			part({
				pos = cf * CFrame.new(sx * run / 2, wallTop + rise / 2, z) * CFrame.Angles(0, math.rad(if sx < 0 then 90 else -90), 0),
				size = Vector3.new(0.24, rise, run),
				shape = Enum.PartType.Wedge,
				color = walnutDark, material = Enum.Material.Metal,
				name = "GableInfill", shadow = true, parent = m,
			})
		end
		MapBuilder.beam(
			localPoint(cf, -run, wallTop + 0.16, z), localPoint(cf, 0, ridgeY + 0.16, z),
			0.22, 0.22,
			{ color = gold, material = Enum.Material.Neon, name = "GableFascia", parent = m }
		)
		MapBuilder.beam(
			localPoint(cf, 0, ridgeY + 0.16, z), localPoint(cf, run, wallTop + 0.16, z),
			0.22, 0.22,
			{ color = gold, material = Enum.Material.Neon, name = "GableFascia", parent = m }
		)
	end

	-- v8.10: купол-ротонда убрана; на коньке — «Золотой червонец» банка:
	-- мраморный пьедестал, огромная золотая монета с тёмным щитом «$» на обеих
	-- сторонах и неоновым золотым гало. Монета повёрнута на 30° — видна и с
	-- фасада, и сбоку; «$» рисуется SurfaceGui на щите (без новых BasePart).
	local pedestalBase = ridgeY + 0.52
	local pedestalH = 0.9
	local coinR = 2.45
	local coinY = pedestalBase + pedestalH + coinR - 0.28
	local coinTilt = CFrame.Angles(0, math.rad(30), 0)
	local coinGlow = Color3.fromHex("#FFE27A")
	cyl({
		pos = cf * CFrame.new(0, pedestalBase + pedestalH / 2, 0), diameter = 3.2, height = pedestalH,
		color = cream, material = Enum.Material.Marble,
		name = "BankCoinPedestal", shadow = true, parent = m,
	})
	local coinHalo = cyl({
		pos = cf * CFrame.new(0, coinY, 0) * coinTilt, axis = "Z",
		diameter = 5.9, height = 0.14,
		color = coinGlow, material = Enum.Material.Neon,
		name = "BankCoinHalo", parent = m,
	})
	coinHalo.CanCollide = false
	MapBuilder.tag(coinHalo, "Pulse")
	coinHalo:SetAttribute("PulseAmount", 0.10)
	cyl({
		pos = cf * CFrame.new(0, coinY, 0) * coinTilt, axis = "Z",
		diameter = 4.9, height = 0.5,
		color = gold, material = Enum.Material.Metal,
		name = "BankCoin", shadow = true, parent = m,
	})
	local coinFace = part({
		pos = cf * CFrame.new(0, coinY, 0) * coinTilt, size = Vector3.new(3.35, 3.35, 0.54),
		color = Color3.fromHex("#10141F"), material = Enum.Material.SmoothPlastic,
		name = "BankCoinFace", parent = m,
	})
	doubleSidedText(coinFace, "$", gold, "BankCoinText")
end

local function dressResearch(m: Model, cf: CFrame, L, config, accent: Color3, roofTop: number)
	local X, Z = L.size.X, L.size.Z
	local hx, hz = X / 2, Z / 2
	local steel = Color3.fromHex("#3E6288")
	local steelHi = Color3.fromHex("#8FB0CC")
	local cyan = Color3.fromHex("#35C9F2")
	local ice = Color3.fromHex("#CFE8FF")

	-- v7.4 «Голубая бездна»: купол-батисфера со стальными шпангоутами,
	-- маяком-глазом и пузырями, всплывающими у левого края.
	for _, sx in { -1, 1 } do
		part({
			pos = cf * CFrame.new(sx * (hx - 0.65), roofTop + 0.62, 0),
			size = Vector3.new(0.9, 1.24, Z - 1.3),
			color = steel, material = Enum.Material.Metal,
			name = "RoofParapet", shadow = true, parent = m,
		})
	end
	for _, sz in { -1, 1 } do
		part({
			pos = cf * CFrame.new(0, roofTop + 0.62, sz * (hz - 0.65)),
			size = Vector3.new(X - 1.3, 1.24, 0.9),
			color = steel, material = Enum.Material.Metal,
			name = "RoofParapet", shadow = true, parent = m,
		})
	end

	cyl({
		pos = cf * CFrame.new(0, roofTop + 0.48, 0), diameter = 19, height = 0.8,
		color = Color3.fromHex("#2C4866"), material = Enum.Material.Metal,
		name = "DomeBase", shadow = true, parent = m,
	})
	local dome = ball({
		pos = cf * CFrame.new(0, roofTop + 5.15, 0),
		size = Vector3.new(18, 10.2, 18),
		color = Color3.fromHex("#BFEFFF"), material = Enum.Material.Glass, transparency = 0.40,
		name = "Dome", shadow = true, parent = m,
	})
	dome.CanCollide = false
	local domeCore = ball({
		pos = cf * CFrame.new(0, roofTop + 3.3, 0), diameter = 4.2,
		color = cyan, material = Enum.Material.Neon,
		name = "DomeCore", parent = m,
	})
	domeCore.CanCollide = false
	MapBuilder.tag(domeCore, "Pulse")
	domeCore:SetAttribute("PulseAmount", 0.05)

	for i = 0, 3 do
		local a = math.rad(i * 90)
		MapBuilder.beam(
			localPoint(cf, math.cos(a) * 8.6, roofTop + 0.82, math.sin(a) * 8.6),
			localPoint(cf, math.cos(a) * 1.1, roofTop + 9.8, math.sin(a) * 1.1),
			0.22, 0.22,
			{ color = cyan, material = Enum.Material.Neon, name = "DomeRib", parent = m }
		)
		local a2 = math.rad(i * 90 + 45)
		MapBuilder.beam(
			localPoint(cf, math.cos(a2) * 8.6, roofTop + 0.82, math.sin(a2) * 8.6),
			localPoint(cf, math.cos(a2) * 1.1, roofTop + 9.8, math.sin(a2) * 1.1),
			0.24, 0.24,
			{ color = steelHi, material = Enum.Material.Metal, name = "DomeHullRib", parent = m }
		)
	end
	cyl({
		pos = cf * CFrame.new(0, roofTop + 9.9, 0), diameter = 2.8, height = 0.38,
		color = steel, material = Enum.Material.Metal,
		name = "DomeCrown", shadow = true, parent = m,
	})
	cyl({
		pos = cf * CFrame.new(0, roofTop + 10.75, 0), diameter = 0.26, height = 1.4,
		color = steelHi, material = Enum.Material.Metal,
		name = "DomeLanternMast", parent = m,
	})
	local lanternOrb = ball({
		pos = cf * CFrame.new(0, roofTop + 11.95, 0), diameter = 0.98,
		color = Color3.fromHex("#BDEFFF"), material = Enum.Material.Neon,
		name = "DomeLanternOrb", parent = m,
	})
	lanternOrb.CanCollide = false
	MapBuilder.tag(lanternOrb, "Pulse")
	lanternOrb:SetAttribute("PulseAmount", 0.12)

	-- Пузыри поднимаются зеркальными стаями с обеих сторон купола.
	local bubbleSpecs = {
		{ x = 9.9, y = 3.3, z = -8.3, d = 1.30, glow = 0.42 },
		{ x = 10.9, y = 5.0, z = -7.5, d = 0.86, glow = 0 },
		{ x = 9.2, y = 6.3, z = -9.0, d = 0.62, glow = 0.24 },
		{ x = 10.3, y = 7.5, z = -8.0, d = 0.44, glow = 0 },
	}
	for _, sx in { -1, 1 } do
		for _, b in bubbleSpecs do
			local bx, by = sx * b.x, roofTop + b.y
			local shell = ball({
				pos = cf * CFrame.new(bx, by, b.z), diameter = b.d,
				color = ice, material = Enum.Material.Glass, transparency = 0.55,
				name = "Bubble", parent = m,
			})
			shell.CanCollide = false
			if b.glow > 0 then
				local core = ball({
					pos = cf * CFrame.new(bx, by, b.z), diameter = b.glow * 2,
					color = cyan, material = Enum.Material.Neon,
					name = "BubbleGlow", parent = m,
				})
				core.CanCollide = false
			end
		end
	end
	-- Пара сонар-дисков на скатах крыши (зеркально по сторонам купола).
	for _, sx in { -1, 1 } do
		cyl({
			pos = cf * CFrame.new(sx * 16.3, roofTop + 0.25, -9.0), diameter = 1.6, height = 0.5,
			color = steel, material = Enum.Material.Metal,
			name = "SonarBase", shadow = true, parent = m,
		})
		cyl({
			pos = cf * CFrame.new(sx * 16.3, roofTop + 1.6, -9.0), diameter = 0.26, height = 2.2,
			color = steelHi, material = Enum.Material.Metal,
			name = "SonarMast", parent = m,
		})
		cyl({
			pos = cf * CFrame.new(sx * 16.0, roofTop + 2.62, -8.8) * CFrame.Angles(math.rad(-35), 0, math.rad(25 * sx)),
			diameter = 2.8, height = 0.22, color = Color3.fromHex("#BFEFFF"), material = Enum.Material.Metal,
			name = "SonarDish", shadow = true, parent = m,
		})
		local sonarOrb = ball({
			pos = cf * CFrame.new(sx * 15.67, roofTop + 3.33, -9.35), diameter = 0.42,
			color = cyan, material = Enum.Material.Neon,
			name = "SonarOrb", parent = m,
		})
		sonarOrb.CanCollide = false
		MapBuilder.tag(sonarOrb, "Pulse")
		sonarOrb:SetAttribute("PulseAmount", 0.12)
	end
end

local function dressUpgrade(m: Model, cf: CFrame, L, config, accent: Color3, roofTop: number)
	local X, Z = L.size.X, L.size.Z
	local hx, hz = X / 2, Z / 2
	local amethyst = Color3.fromHex("#241C3A")
	local stone = Color3.fromHex("#2E2448")
	local violet = Color3.fromHex("#6B34B8")
	local lavender = Color3.fromHex("#D8B4FE")

	-- v7.4 «Аметистовый собор»: средокрестие со шпилем-кристаллом,
	-- угловые пинакли и летящие контрфорсы.
	for _, sx in { -1, 1 } do
		part({
			pos = cf * CFrame.new(sx * (hx - 0.55), roofTop + 0.58, 0),
			size = Vector3.new(0.8, 1.16, Z - 1.1),
			color = stone, material = Enum.Material.Metal,
			name = "RoofParapet", shadow = true, parent = m,
		})
	end
	for _, sz in { -1, 1 } do
		part({
			pos = cf * CFrame.new(0, roofTop + 0.58, sz * (hz - 0.55)),
			size = Vector3.new(X - 1.1, 1.16, 0.8),
			color = stone, material = Enum.Material.Metal,
			name = "RoofParapet", shadow = true, parent = m,
		})
	end

	local baseY = roofTop
	cyl({
		pos = cf * CFrame.new(0, baseY + 0.80, 0), diameter = 6.4, height = 1.6,
		color = amethyst, material = Enum.Material.Marble,
		name = "SpireDrum", shadow = true, parent = m,
	})
	cyl({
		pos = cf * CFrame.new(0, baseY + 1.71, 0), diameter = 6.95, height = 0.22,
		color = violet, material = Enum.Material.Metal,
		name = "SpireCollar", shadow = true, parent = m,
	})
	local tiers = { { size = 5.0, h = 3.0 }, { size = 3.7, h = 3.0 }, { size = 2.5, h = 3.0 }, { size = 1.4, h = 3.0 } }
	local y = baseY + 1.82
	for i, t in tiers do
		part({
			pos = cf * CFrame.new(0, y + t.h / 2, 0) * CFrame.Angles(0, math.rad(45), 0),
			size = Vector3.new(t.size, t.h, t.size),
			color = if i % 2 == 0 then stone else amethyst,
			material = Enum.Material.Marble,
			name = "SpireTier", shadow = true, parent = m,
		})
		y += t.h
	end
	-- Светящиеся пояса между ярусами шпиля.
	for _, band in { { 5.18, 4.82 }, { 3.86, 7.82 }, { 2.64, 10.82 } } do
		part({
			pos = cf * CFrame.new(0, baseY + band[2], 0) * CFrame.Angles(0, math.rad(45), 0),
			size = Vector3.new(band[1], 0.24, band[1]),
			color = Color3.fromHex("#6B34B8"), material = Enum.Material.Neon,
			name = "SpireBand", parent = m,
		})
	end
	local crystal = ball({
		pos = cf * CFrame.new(0, y + 0.62, 0), diameter = 1.55,
		color = lavender, material = Enum.Material.Neon,
		name = "SpireCrystal", parent = m,
	})
	crystal.CanCollide = false
	MapBuilder.tag(crystal, "Pulse")
	crystal:SetAttribute("PulseAmount", 0.14)

	local corners = { { 1, 1 }, { 1, -1 }, { -1, 1 }, { -1, -1 } }
	for _, c in corners do
		local px, pz = c[1] * 19.6, c[2] * 14.0
		part({
			pos = cf * CFrame.new(px, baseY + 1.65, pz) * CFrame.Angles(0, math.rad(45), 0),
			size = Vector3.new(1.1, 3.3, 1.1),
			color = stone, material = Enum.Material.Metal,
			name = "RoofPinnacle", shadow = true, parent = m,
		})
		local pinOrb = ball({
			pos = cf * CFrame.new(px, baseY + 3.62, pz), diameter = 0.56,
			color = lavender, material = Enum.Material.Neon,
			name = "RoofPinnacleOrb", parent = m,
		})
		pinOrb.CanCollide = false
		MapBuilder.tag(pinOrb, "Pulse")
		pinOrb:SetAttribute("PulseAmount", 0.08)
		MapBuilder.beam(
			localPoint(cf, px, baseY + 2.9, pz),
			localPoint(cf, c[1] * 1.8, baseY + 4.05, c[2] * 1.8),
			0.34, 0.34,
			{ color = violet, material = Enum.Material.Metal, name = "FlyingButtress", parent = m }
		)
	end
end

-- ═══════════════════════════════════════════════════════════════
--  v7.4 НАРУЖНЫЙ ОБЛИК ЦЕХОВ: фасады и боковые стены в стиле
--  интерьерных концепций (портик-ротонда банка, иллюминаторы
--  «Голубой бездны», готический портал и башни «Аметистового собора»).
-- ═══════════════════════════════════════════════════════════════
local function dressOutside(m: Model, cf: CFrame, L, config, accent: Color3, wallTop: number, roofTop: number)
	local X, Z = L.size.X, L.size.Z
	local hx, hz = X / 2, Z / 2
	local frontFace = -(hz + 0.42)

	if L.key == "Money" then
		local cream = Color3.fromHex("#E9DCC0")
		local walnut = Color3.fromHex("#33261B")
		local brass = Color3.fromHex("#C08A1E")
		local brassHi = Color3.fromHex("#E8BD6A")
		local gold = Color3.fromHex("#FFC642")
		local warm = Color3.fromHex("#FFE3A8")

		-- Портик: две мраморные колонны с тёплыми лампами.
		for _, sx in { -1, 1 } do
			local cx, cz = sx * 9.4, -20.9
			part({
				pos = cf * CFrame.new(cx, 1.25, cz), size = Vector3.new(1.5, 0.5, 1.5),
				color = cream, material = Enum.Material.Marble,
				name = "PorticoBase", collide = true, shadow = true, parent = m,
			})
			cyl({
				pos = cf * CFrame.new(cx, 8.15, cz), diameter = 1.02, height = 13.3,
				color = cream, material = Enum.Material.Marble,
				name = "PorticoColumn", collide = true, shadow = true, parent = m,
			})
			part({
				pos = cf * CFrame.new(cx, 15.025, cz), size = Vector3.new(1.45, 0.45, 1.45),
				color = brassHi, material = Enum.Material.Metal,
				name = "PorticoCapital", shadow = true, parent = m,
			})
			cyl({
				pos = cf * CFrame.new(cx, 14.55, cz), diameter = 1.08, height = 0.22,
				color = brassHi, material = Enum.Material.Metal,
				name = "PorticoBand", parent = m,
			})
			local lamp = ball({
				pos = cf * CFrame.new(cx, 14.5, cz - 0.86), diameter = 0.52,
				color = warm, material = Enum.Material.Neon,
				name = "PorticoLamp", parent = m,
			})
			lamp.CanCollide = false
			MapBuilder.tag(lamp, "Pulse")
			lamp:SetAttribute("PulseAmount", 0.10)
		end

		-- Фронтон над портиком: латунный контур, тёмное дерево, медальон «$».
		local pz = -21.0
		local pBaseY, pRise, pHalf = 15.9, 2.7, 11.2
		for _, sx in { -1, 1 } do
			part({
				pos = cf * CFrame.new(sx * pHalf / 2, pBaseY + pRise / 2, pz) * CFrame.Angles(0, math.rad(if sx < 0 then 90 else -90), 0),
				size = Vector3.new(0.44, pRise, pHalf),
				shape = Enum.PartType.Wedge, color = walnut, material = Enum.Material.Metal,
				name = "PedimentFill", shadow = true, parent = m,
			})
			MapBuilder.beam(
				localPoint(cf, sx * pHalf, pBaseY, pz - 0.3), localPoint(cf, 0, pBaseY + pRise + 0.04, pz - 0.3),
				0.34, 0.34,
				{ color = brassHi, material = Enum.Material.Metal, name = "PedimentTrim", parent = m }
			)
		end
		MapBuilder.beam(
			localPoint(cf, -pHalf, pBaseY, pz - 0.3), localPoint(cf, pHalf, pBaseY, pz - 0.3),
			0.34, 0.34,
			{ color = brassHi, material = Enum.Material.Metal, name = "PedimentBase", parent = m }
		)
		cyl({
			pos = cf * CFrame.new(0, 17.2, pz - 0.30), diameter = 2.5, height = 0.2, axis = "Z",
			color = brassHi, material = Enum.Material.Metal,
			name = "PedimentCoin", shadow = true, parent = m,
		})
		local coinFace = part({
			pos = cf * CFrame.new(0, 17.2, pz - 0.43), size = Vector3.new(1.85, 1.85, 0.08),
			color = Color3.fromHex("#10141F"), material = Enum.Material.SmoothPlastic,
			name = "PedimentCoinFace", parent = m,
		})
		doubleSidedText(coinFace, "$", gold, "PedimentCoinText")
		-- Золотые акротерии на углах фронтона.
		for _, sx in { -1, 1 } do
			local fin = ball({
				pos = cf * CFrame.new(sx * (pHalf - 0.35), pBaseY + 0.46, pz - 0.3), diameter = 0.5,
				color = gold, material = Enum.Material.Neon, name = "PedimentFinial", parent = m,
			})
			fin.CanCollide = false
			MapBuilder.tag(fin, "Pulse")
			fin:SetAttribute("PulseAmount", 0.08)
		end

		-- Латунные канты вывески.
		for _, sy in { -1, 1 } do
			part({
				pos = cf * CFrame.new(0, DOOR_TOP + 1.90 + sy * 1.36, frontFace - 0.34),
				size = Vector3.new(math.min(X * 0.44, 22) + 0.5, 0.22, 0.26),
				color = brassHi, material = Enum.Material.Metal,
				name = "LabSignFrame", shadow = true, parent = m,
			})
		end

		-- Два золотых медальона «$» на фасаде по сторонам портика.
		for _, sx in { -1, 1 } do
			cyl({
				pos = cf * CFrame.new(sx * 13.4, 9.8, -17.14), diameter = 3.2, height = 0.28, axis = "Z",
				color = brassHi, material = Enum.Material.Metal,
				name = "BankWallCoin", shadow = true, parent = m,
			})
			local face = part({
				pos = cf * CFrame.new(sx * 13.4, 9.8, -17.31), size = Vector3.new(2.3, 2.3, 0.08),
				color = Color3.fromHex("#10141F"), material = Enum.Material.SmoothPlastic,
				name = "BankWallCoinFace", parent = m,
			})
			doubleSidedText(face, "$", gold, "BankWallCoinText")
		end

		-- Тёплые окна-витражи и латунные пилястры на левой и задней стенах.
		for _, wz in { -10.5, 0, 10.5 } do
			part({
				pos = cf * CFrame.new(-(hx + 0.16), 8.6, wz), size = Vector3.new(0.32, 6.4, 3.2),
				color = walnut, material = Enum.Material.Marble,
				name = "BankWindowFrame", shadow = true, parent = m,
			})
			part({
				pos = cf * CFrame.new(-(hx + 0.34), 8.6, wz), size = Vector3.new(0.10, 5.2, 2.2),
				color = warm, material = Enum.Material.Neon, transparency = 0.25,
				name = "BankWindowPane", parent = m,
			})
			part({
				pos = cf * CFrame.new(-(hx + 0.42), 8.6, wz), size = Vector3.new(0.10, 5.2, 0.16),
				color = brass, material = Enum.Material.Metal,
				name = "BankWindowMullion", shadow = true, parent = m,
			})
			part({
				pos = cf * CFrame.new(-(hx + 0.42), 8.6, wz), size = Vector3.new(0.10, 0.16, 2.2),
				color = brass, material = Enum.Material.Metal,
				name = "BankWindowMullion", shadow = true, parent = m,
			})
			part({
				pos = cf * CFrame.new(-(hx + 0.25), 11.98, wz), size = Vector3.new(0.5, 0.35, 3.8),
				color = brassHi, material = Enum.Material.Metal,
				name = "BankWindowHood", shadow = true, parent = m,
			})
			local wOrb = ball({
				pos = cf * CFrame.new(-(hx + 0.56), 12.4, wz), diameter = 0.42,
				color = gold, material = Enum.Material.Neon,
				name = "BankWindowOrb", parent = m,
			})
			wOrb.CanCollide = false
			MapBuilder.tag(wOrb, "Pulse")
			wOrb:SetAttribute("PulseAmount", 0.08)
		end
		for _, pz2 in { -13.6, -5.25, 5.25, 13.6 } do
			part({
				pos = cf * CFrame.new(-(hx + 0.22), 8.9, pz2), size = Vector3.new(0.4, 14.2, 0.7),
				color = brass, material = Enum.Material.Metal,
				name = "BankWallPilaster", shadow = true, parent = m,
			})
		end
		part({
			pos = cf * CFrame.new(-(hx + 0.22), 15.9, 0), size = Vector3.new(0.4, 0.36, 32.4),
			color = brassHi, material = Enum.Material.Metal,
			name = "BankCornice", shadow = true, parent = m,
		})
	elseif L.key == "Research" then
		local steel = Color3.fromHex("#8FB0CC")
		local hull = Color3.fromHex("#3E6288")
		local cyan = Color3.fromHex("#35C9F2")
		local ice = Color3.fromHex("#CFE8FF")
		local deep = Color3.fromHex("#0E4A78")

		-- Иллюминатор: стальной обод, светящаяся вода, стекло (и рыбка).
		local function porthole(plane: string, x: number, y: number, z: number, diameter: number, fish: boolean?)
			local axis = if plane == "-Z" or plane == "+Z" then "Z" else "X"
			local s = if plane == "-Z" or plane == "-X" then -1 else 1
			local inner = diameter - 1.0
			local function at(dx: number, out: number, yy: number?): CFrame
				local o = out * s
				if axis == "Z" then
					return cf * CFrame.new(x + dx, yy or y, z + o)
				end
				return cf * CFrame.new(x + o, yy or y, z + dx)
			end
			local rim = cyl({
				pos = at(0, 0.16), diameter = diameter, height = 0.32, axis = axis,
				color = steel, material = Enum.Material.Metal,
				name = "PortholeRim", shadow = true, parent = m,
			})
			rim.CanCollide = false
			local water = cyl({
				pos = at(0, 0.27), diameter = inner, height = 0.16, axis = axis,
				color = deep, material = Enum.Material.SmoothPlastic,
				name = "PortholeWater", parent = m,
			})
			water.CanCollide = false
			local glass = cyl({
				pos = at(0, 0.44), diameter = inner, height = 0.10, axis = axis,
				color = Color3.fromHex("#DFF4FF"), material = Enum.Material.Glass, transparency = 0.72,
				name = "PortholeGlass", parent = m,
			})
			glass.CanCollide = false
			if fish and plane == "-Z" then
				local body = part({
					pos = at(-0.5, 0.345, y + 0.35), size = Vector3.new(1.0, 0.40, 0.09),
					color = ice, material = Enum.Material.SmoothPlastic,
					name = "PortholeFish", parent = m,
				})
				body.CanCollide = false
				local tail = part({
					pos = at(0.12, 0.345, y + 0.35) * CFrame.Angles(0, 0, math.rad(35)),
					size = Vector3.new(0.42, 0.34, 0.08),
					color = ice, material = Enum.Material.SmoothPlastic,
					name = "PortholeFishTail", parent = m,
				})
				tail.CanCollide = false
				-- Вторая маленькая рыбка и светящийся пузырёк в аквариуме.
				local fish2C = Color3.fromHex("#9FE4FF")
				local body2 = part({
					pos = at(0.55, 0.345, y - 0.58), size = Vector3.new(0.62, 0.24, 0.08),
					color = fish2C, material = Enum.Material.SmoothPlastic,
					name = "PortholeFishSmall", parent = m,
				})
				body2.CanCollide = false
				local tail2 = part({
					pos = at(1.0, 0.345, y - 0.58) * CFrame.Angles(0, 0, math.rad(-30)),
					size = Vector3.new(0.26, 0.22, 0.07),
					color = fish2C, material = Enum.Material.SmoothPlastic,
					name = "PortholeFishSmallTail", parent = m,
				})
				tail2.CanCollide = false
				local dot = ball({
					pos = at(0.95, 0.375, y + 0.95), diameter = 0.22,
					color = Color3.fromHex("#7DE8FF"), material = Enum.Material.Neon,
					name = "PortholeBubble", parent = m,
				})
				dot.CanCollide = false
			end
		end

		-- Фасад: два иллюминатора-аквариума с рыбками, откосы навеса, сонар-буй.
		for _, sx in { -1, 1 } do
			porthole("-Z", sx * 13.5, 12.65, -hz, 5.2, true)
			MapBuilder.beam(
				localPoint(cf, sx * 10.6, 12.8, -hz - 0.12), localPoint(cf, sx * 10.6, 15.22, -hz - 4.2),
				0.28, 0.28,
				{ color = hull, material = Enum.Material.Metal, name = "CanopyStrut", parent = m }
			)
		end
		local buoyZ = -(hz + 3.6)
		cyl({
			pos = cf * CFrame.new(0, 15.99, buoyZ), diameter = 2.8, height = 0.2,
			color = hull, material = Enum.Material.Metal,
			name = "SonarBuoyBase", shadow = true, parent = m,
		})
		local buoyGlass = ball({
			pos = cf * CFrame.new(0, 17.15, buoyZ), diameter = 2.4,
			color = config.color("Glass"), material = Enum.Material.Glass, transparency = 0.55,
			name = "SonarBuoyGlass", parent = m,
		})
		buoyGlass.CanCollide = false
		local buoyCore = ball({
			pos = cf * CFrame.new(0, 17.15, buoyZ), diameter = 1.15,
			color = cyan, material = Enum.Material.Neon,
			name = "SonarBuoyCore", parent = m,
		})
		buoyCore.CanCollide = false
		MapBuilder.tag(buoyCore, "Pulse")
		buoyCore:SetAttribute("PulseAmount", 0.12)
		-- Пузырьки, всплывающие симметричной парой от сонар-буя.
		for _, sx in { -1, 1 } do
			for _, fb in { { 0.95, 18.85, 0.46 }, { 0.5, 20.0, 0.34 } } do
				local bb = ball({
					pos = cf * CFrame.new(sx * fb[1], fb[2], buoyZ + 0.25), diameter = fb[3],
					color = ice, material = Enum.Material.Glass, transparency = 0.45,
					name = "BuoyBubble", parent = m,
				})
				bb.CanCollide = false
			end
		end
		for _, sy in { -1, 1 } do
			part({
				pos = cf * CFrame.new(0, DOOR_TOP + 1.90 + sy * 1.36, frontFace - 0.34),
				size = Vector3.new(math.min(X * 0.44, 22) + 0.5, 0.22, 0.26),
				color = steel, material = Enum.Material.Metal,
				name = "LabSignFrame", shadow = true, parent = m,
			})
		end

		-- Пузырьковые фонари у входа (вместо типовых ламп).
		for _, sx in { -1, 1 } do
			local lx, lz = sx * 11.8, -(hz + 1.35)
			cyl({
				pos = cf * CFrame.new(lx, 2.85, lz), diameter = 0.3, height = 3.7,
				color = hull, material = Enum.Material.Metal,
				name = "BubbleLampPole", collide = true, shadow = true, parent = m,
			})
			local lg = ball({
				pos = cf * CFrame.new(lx, 4.95, lz), diameter = 1.36,
				color = config.color("Glass"), material = Enum.Material.Glass, transparency = 0.55,
				name = "BubbleLampGlass", parent = m,
			})
			lg.CanCollide = false
			local lc = ball({
				pos = cf * CFrame.new(lx, 4.95, lz), diameter = 0.54,
				color = cyan, material = Enum.Material.Neon,
				name = "BubbleLampCore", parent = m,
			})
			lc.CanCollide = false
			MapBuilder.tag(lc, "Pulse")
			lc:SetAttribute("PulseAmount", 0.14)
		end

		-- Боковые стены и корма: иллюминаторы и световые полосы обшивки.
		porthole("+X", hx, 9.2, -7.5, 4.4, false)
		porthole("+X", hx, 9.2, 7.5, 4.4, false)
		part({
			pos = cf * CFrame.new(hx + 0.07, 15.15, 0), size = Vector3.new(0.12, 0.18, 31.5),
			color = cyan, material = Enum.Material.Neon, name = "HullStrip", parent = m,
		})
		-- Кислородные баллоны у боковой стены (видна со стороны ворот).
		for _, tz in { -13.2, 13.2 } do
			cyl({
				pos = cf * CFrame.new(hx + 0.58, 2.6, tz), diameter = 1.05, height = 3.2,
				color = Color3.fromHex("#2C4866"), material = Enum.Material.Metal,
				name = "OxygenTank", collide = true, shadow = true, parent = m,
			})
			local cap = ball({
				pos = cf * CFrame.new(hx + 0.58, 4.32, tz), diameter = 1.02,
				color = Color3.fromHex("#7DE8FF"), material = Enum.Material.Neon,
				name = "OxygenTankCap", parent = m,
			})
			cap.CanCollide = false
			MapBuilder.tag(cap, "Pulse")
			cap:SetAttribute("PulseAmount", 0.08)
		end
		-- Магистраль охлаждения вдоль борта связывает кислородные баллоны.
		cyl({
			pos = cf * CFrame.new(hx + 0.34, 2.4, 0), diameter = 0.42, height = 26.0, axis = "Z",
			color = hull, material = Enum.Material.Metal,
			name = "HullPipe", shadow = true, parent = m,
		})
		local pipeGlow = part({
			pos = cf * CFrame.new(hx + 0.565, 2.4, 0), size = Vector3.new(0.08, 0.10, 25.2),
			color = cyan, material = Enum.Material.Neon,
			name = "HullPipeGlow", parent = m,
		})
		pipeGlow.CanCollide = false
		for _, bz in { -10.5, 10.5 } do
			part({
				pos = cf * CFrame.new(hx + 0.28, 2.4, bz), size = Vector3.new(0.52, 0.7, 0.5),
				color = steel, material = Enum.Material.Metal,
				name = "HullPipeBracket", shadow = true, parent = m,
			})
		end
		-- Два стальных пояса обшивки борта.
		for _, by in { 5.9, 14.0 } do
			part({
				pos = cf * CFrame.new(hx + 0.07, by, 0), size = Vector3.new(0.14, 0.28, 31.0),
				color = hull, material = Enum.Material.Metal,
				name = "HullBelt", shadow = true, parent = m,
			})
		end
	else
		-- Upgrade — «Аметистовый собор».
		local amethyst = Color3.fromHex("#241C3A")
		local dark = Color3.fromHex("#1E1832")
		local stone = Color3.fromHex("#2E2448")
		local violet = Color3.fromHex("#6B34B8")
		local neonViolet = Color3.fromHex("#A855F7")
		local lavender = Color3.fromHex("#D8B4FE")
		local light = Color3.fromHex("#E3C8FF")

		-- Стрельчатая арка портала с замковым кристаллом.
		for _, sx in { -1, 1 } do
			MapBuilder.beam(
				localPoint(cf, sx * 6.05, 11.92, -17.46), localPoint(cf, 0, 14.55, -17.46),
				0.34, 0.34,
				{ color = neonViolet, material = Enum.Material.Neon, name = "GothicArch", parent = m }
			)
		end
		local keystone = ball({
			pos = cf * CFrame.new(0, 14.62, -17.5), diameter = 0.78,
			color = light, material = Enum.Material.Neon,
			name = "GothicKeystone", parent = m,
		})
		keystone.CanCollide = false
		MapBuilder.tag(keystone, "Pulse")
		keystone:SetAttribute("PulseAmount", 0.12)

		-- Кристаллические пьедесталы, фланкирующие ступени.
		for _, sx in { -1, 1 } do
			part({
				pos = cf * CFrame.new(sx * 9.6, 1.65, -19.1), size = Vector3.new(1.0, 1.3, 1.0),
				color = dark, material = Enum.Material.Marble,
				name = "CrystalPlinth", collide = true, shadow = true, parent = m,
			})
			local gem = part({
				pos = cf * CFrame.new(sx * 9.6, 3.15, -19.1) * CFrame.Angles(0, math.rad(45), 0),
				size = Vector3.new(0.52, 1.9, 0.52),
				color = Color3.fromHex("#8B4BE0"), material = Enum.Material.Neon,
				name = "CrystalPlinthGem", parent = m,
			})
			gem.CanCollide = false
			MapBuilder.tag(gem, "Pulse")
			gem:SetAttribute("PulseAmount", 0.10)
		end

		-- Две башни-пинакля, фланкирующие портал.
		for _, sx in { -1, 1 } do
			local tx, tz = sx * 15.6, -18.0
			part({
				pos = cf * CFrame.new(tx, 1.65, tz), size = Vector3.new(3.1, 1.3, 3.1),
				color = dark, material = Enum.Material.Marble,
				name = "TowerBase", collide = true, shadow = true, parent = m,
			})
			part({
				pos = cf * CFrame.new(tx, 8.5, tz), size = Vector3.new(2.3, 12.4, 2.3),
				color = amethyst, material = Enum.Material.Marble,
				name = "TowerShaft", collide = true, shadow = true, parent = m,
			})
			part({
				pos = cf * CFrame.new(tx, 14.925, tz), size = Vector3.new(2.9, 0.45, 2.9),
				color = violet, material = Enum.Material.Metal,
				name = "TowerBelt", shadow = true, parent = m,
			})
			part({
				pos = cf * CFrame.new(tx, 16.15, tz), size = Vector3.new(1.7, 2.0, 1.7),
				color = dark, material = Enum.Material.Marble,
				name = "TowerLantern", shadow = true, parent = m,
			})
			local glow = part({
				pos = cf * CFrame.new(tx, 16.15, tz - 0.89), size = Vector3.new(0.5, 1.35, 0.1),
				color = neonViolet, material = Enum.Material.Neon,
				name = "TowerLanternGlow", parent = m,
			})
			glow.CanCollide = false
			MapBuilder.tag(glow, "Pulse")
			glow:SetAttribute("PulseAmount", 0.08)
			part({
				pos = cf * CFrame.new(tx, 19.45, tz) * CFrame.Angles(0, math.rad(45), 0), size = Vector3.new(1.2, 4.6, 1.2),
				color = stone, material = Enum.Material.Metal,
				name = "TowerSpire", shadow = true, parent = m,
			})
			local orb = ball({
				pos = cf * CFrame.new(tx, 22.08, tz), diameter = 0.82,
				color = lavender, material = Enum.Material.Neon,
				name = "TowerOrb", parent = m,
			})
			orb.CanCollide = false
			MapBuilder.tag(orb, "Pulse")
			orb:SetAttribute("PulseAmount", 0.12)
			-- Храмовая хоругвь на стволе башни.
			local banner = part({
				pos = cf * CFrame.new(tx, 8.5, tz - 1.16), size = Vector3.new(1.1, 4.2, 0.08),
				color = Color3.fromHex("#3A2468"), material = Enum.Material.SmoothPlastic,
				name = "TowerBanner", parent = m,
			})
			banner.CanCollide = false
			local bgui = Instance.new("SurfaceGui")
			bgui.Name = "TowerBannerGui"
			bgui.Face = Enum.NormalId.Front
			bgui.CanvasSize = Vector2.new(220, 840)
			bgui.LightInfluence = 0
			bgui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
			bgui.PixelsPerStud = 48
			bgui.Parent = banner
			local bframe = Instance.new("Frame")
			bframe.BackgroundTransparency = 1
			bframe.Size = UDim2.fromScale(1, 1)
			bframe.Parent = bgui
			local bstroke = Instance.new("UIStroke")
			bstroke.Color = lavender
			bstroke.Thickness = 2
			bstroke.Transparency = 0.25
			bstroke.Parent = bframe
			local blabel = Instance.new("TextLabel")
			blabel.BackgroundTransparency = 1
			blabel.Size = UDim2.fromScale(0.86, 0.9)
			blabel.Position = UDim2.fromScale(0.07, 0.05)
			blabel.Font = Enum.Font.FredokaOne
			blabel.TextScaled = true
			blabel.TextColor3 = lavender
			blabel.TextStrokeColor3 = Color3.fromHex("#140E28")
			blabel.TextStrokeTransparency = 0.4
			blabel.Text = "ДНК"
			blabel.Parent = bframe
			cyl({
				pos = cf * CFrame.new(tx, 10.72, tz - 1.16), diameter = 0.14, height = 1.36, axis = "X",
				color = violet, material = Enum.Material.Metal,
				name = "TowerBannerRod", shadow = true, parent = m,
			})
		end

		-- Вимперг над порталом с окном-розой (v8.10: треугольник — из мрамора).
		local gy = 17.0
		local gh, gp = 5.35, 10.6
		local marbleDeep = Color3.fromHex("#3B2C63")
		local marbleMid = Color3.fromHex("#8E6BC9")
		local marbleLight = Color3.fromHex("#C9A7F5")
		for _, sx in { -1, 1 } do
			part({
				pos = cf * CFrame.new(sx * gp / 2, gy + gh / 2, -17.34) * CFrame.Angles(0, math.rad(if sx < 0 then 90 else -90), 0),
				size = Vector3.new(0.42, gh, gp),
				shape = Enum.PartType.Wedge,
				color = marbleDeep, material = Enum.Material.Marble,
				name = "WimpergMarble", shadow = true, parent = m,
			})
			MapBuilder.beam(
				localPoint(cf, sx * gp, gy, -17.5), localPoint(cf, 0, gy + gh, -17.5),
				0.42, 0.42,
				{ color = marbleLight, material = Enum.Material.Marble, name = "WimpergTrim", parent = m }
			)
		end
		MapBuilder.beam(
			localPoint(cf, -gp, gy, -17.5), localPoint(cf, gp, gy, -17.5),
			0.38, 0.38,
			{ color = marbleMid, material = Enum.Material.Marble, name = "WimpergBase", parent = m }
		)
		local finial = part({
			pos = cf * CFrame.new(0, gy + gh + 0.65, -17.5), size = Vector3.new(0.24, 1.55, 0.24),
			color = light, material = Enum.Material.Neon,
			name = "WimpergFinial", parent = m,
		})
		finial.CanCollide = false
		MapBuilder.tag(finial, "Pulse")
		finial:SetAttribute("PulseAmount", 0.10)
		-- Самоцветные «крокеты» на скатах вимперга.
		for _, sx in { -1, 1 } do
			for _, cr in { { 0.35, 0.48, 0.08 }, { 0.70, 0.36, 0.06 } } do
				local t, dia, pulseAmt = cr[1], cr[2], cr[3]
				local crocket = ball({
					pos = cf * CFrame.new(sx * gp * (1 - t), gy + gh * t + 0.30, -17.5), diameter = dia,
					color = light, material = Enum.Material.Neon, name = "WimpergCrocket", parent = m,
				})
				crocket.CanCollide = false
				MapBuilder.tag(crocket, "Pulse")
				crocket:SetAttribute("PulseAmount", pulseAmt)
			end
		end

		-- Роза вимперга: тёмный диск, сияющее стекло, спицы и ядро.
		cyl({
			pos = cf * CFrame.new(0, 19.6, -17.56), diameter = 3.3, height = 0.22, axis = "Z",
			color = dark, material = Enum.Material.Marble,
			name = "WimpergRoseBack", shadow = true, parent = m,
		})
		local roseGlass = cyl({
			pos = cf * CFrame.new(0, 19.6, -17.69), diameter = 2.65, height = 0.10, axis = "Z",
			color = neonViolet, material = Enum.Material.Neon, transparency = 0.10,
			name = "WimpergRoseGlass", parent = m,
		})
		roseGlass.CanCollide = false
		for _, ang in { 0, 45, 90, 135 } do
			part({
				pos = cf * CFrame.new(0, 19.6, -17.75) * CFrame.Angles(0, 0, math.rad(ang)),
				size = Vector3.new(0.14, 2.55, 0.08),
				color = dark, material = Enum.Material.Metal,
				name = "WimpergRoseSpoke", parent = m,
			})
		end
		local roseCore = cyl({
			pos = cf * CFrame.new(0, 19.6, -17.80), diameter = 1.05, height = 0.10, axis = "Z",
			color = light, material = Enum.Material.Neon,
			name = "WimpergRoseCore", parent = m,
		})
		roseCore.CanCollide = false
		MapBuilder.tag(roseCore, "Pulse")
		roseCore:SetAttribute("PulseAmount", 0.12)

		-- Лавандовые канты вывески.
		for _, sy in { -1, 1 } do
			part({
				pos = cf * CFrame.new(0, 15.95 + sy * 0.925, frontFace - 0.34),
				size = Vector3.new(15.3, 0.2, 0.26),
				color = violet, material = Enum.Material.Metal,
				name = "LabSignFrame", shadow = true, parent = m,
			})
		end

		-- Боковые стены: контрфорсы, ланцетные окна, неоновая полоса.
		for _, sx in { -1, 1 } do
			for _, bz in { -11.6, 11.6 } do
				part({
					pos = cf * CFrame.new(sx * (hx + 0.22), 7.9, bz), size = Vector3.new(0.44, 13.2, 0.92),
					color = Color3.fromHex("#2D2447"), material = Enum.Material.Marble,
					name = "GothicButtress", shadow = true, parent = m,
				})
				local borb = ball({
					pos = cf * CFrame.new(sx * (hx + 0.24), 14.78, bz), diameter = 0.52,
					color = lavender, material = Enum.Material.Neon,
					name = "ButtressCrystal", parent = m,
				})
				borb.CanCollide = false
				MapBuilder.tag(borb, "Pulse")
				borb:SetAttribute("PulseAmount", 0.08)
				MapBuilder.beam(
					localPoint(cf, sx * (hx + 0.26), 14.35, bz),
					localPoint(cf, sx * (hx + 0.16), 16.2, bz * 0.62),
					0.26, 0.26,
					{ color = violet, material = Enum.Material.Metal, name = "FlyingStrut", parent = m }
				)
			end
			for _, lz in { -5.7, 5.7 } do
				part({
					pos = cf * CFrame.new(sx * (hx + 0.15), 7.6, lz), size = Vector3.new(0.3, 6.6, 1.9),
					color = Color3.fromHex("#1B1430"), material = Enum.Material.Marble,
					name = "GothicLancetFrame", shadow = true, parent = m,
				})
				local pane = part({
					pos = cf * CFrame.new(sx * (hx + 0.34), 7.6, lz), size = Vector3.new(0.1, 5.5, 1.05),
					color = violet, material = Enum.Material.Neon,
					name = "GothicLancet", parent = m,
				})
				pane.CanCollide = false
				-- Стрельчатое завершение ланцета.
				for _, sz in { -1, 1 } do
					MapBuilder.beam(
						localPoint(cf, sx * (hx + 0.36), 10.42, lz + sz * 0.55),
						localPoint(cf, sx * (hx + 0.36), 11.72, lz),
						0.16, 0.16,
						{ color = lavender, material = Enum.Material.Neon, name = "GothicLancetTip", parent = m }
					)
				end
			end
			part({
				pos = cf * CFrame.new(sx * (hx + 0.07), 15.15, 0), size = Vector3.new(0.1, 0.16, 31.5),
				color = neonViolet, material = Enum.Material.Neon, name = "GothicStrip", parent = m,
			})
		end

	end
end

-- ═══════════════════════════════════════════════════════════════
--  ИНТЕРЬЕР: детали берутся из декларативной таблицы
--  MapConfig.Plots.Labs[key].props. Геометрия детали считается
--  ровно так же, как в MapConfig.propBox, поэтому аудит таблицы
--  и аудит собранных BasePart дают один и тот же результат.
-- ═══════════════════════════════════════════════════════════════
-- Рамка и размер детали берутся из MapConfig.propFrame / MapConfig.propSize —
-- это ровно та же формула, что использует validate(), поэтому таблица
-- и фактически построенная геометрия всегда совпадают.
local csgCache = {}

-- v8.19: CSG-деталь (kind = "csg"): prop.parts — список тел (block/cyl/ball)
-- в смещениях o от центра AABB prop.pos (лабораторные оси цеха);
-- prop.core — стержень в центре AABB (mainPart для UnionAsync: от позиции
-- mainPart Roblox отсчитывает CFrame и Size объединения, поэтому центр
-- стержня обязан совпасть с центром AABB). Один UnionOperation = одна деталь
-- бюджета, сколько бы тел ни было внутри. Первая сборка (Plot_01) создаёт
-- объединение, остальные участки получают Clone() из кэша (без повторного CSG).
local function axisRotation(axis: string): CFrame
	if axis == "Y" then
		return CFrame.Angles(0, 0, math.rad(90))
	elseif axis == "Z" then
		return CFrame.Angles(0, math.rad(90), 0)
	end
	return CFrame.new()
end

local function makeCsgSolid(spec, cf: CFrame, color: Color3, material: Enum.Material): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Color = color
	p.Material = material
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	local kind = spec.kind or "block"
	local s = spec.s
	if kind == "ball" then
		p.Shape = Enum.PartType.Ball
		p.Size = s
		p.CFrame = cf
	elseif kind == "cyl" then
		p.Shape = Enum.PartType.Cylinder
		p.Size = Vector3.new(s.Z, s.X, s.X)
		local f = cf * axisRotation(spec.axis or "X")
		if spec.rot then
			f = f * CFrame.Angles(math.rad(spec.rot.X), math.rad(spec.rot.Y), math.rad(spec.rot.Z))
		end
		p.CFrame = f
	else
		p.Size = s
		local f = cf
		if spec.rot then
			f = f * CFrame.Angles(math.rad(spec.rot.X), math.rad(spec.rot.Y), math.rad(spec.rot.Z))
		end
		p.CFrame = f
	end
	return p
end

local function buildCsgPart(m: Model, cf: CFrame, prop): BasePart?
	local cached = csgCache[prop.name]
	if cached then
		local copy = cached.part:Clone()
		copy.Name = prop.name
		copy.Anchored = true
		copy.CFrame = cf * cached.rel
		copy.Color = prop.color
		copy.Material = prop.material
		copy.Transparency = 0
		copy.Reflectance = 0
		copy.CanCollide = prop.collide == true
		copy.CanQuery = prop.collide == true
		copy.CanTouch = prop.collide == true
		copy.CastShadow = prop.shadow == true
		copy.Parent = m
		if MapBuilder.onPartCreated then MapBuilder.onPartCreated(copy) end
		MapBuilder.tick()
		return copy
	end
	local center = cf * CFrame.new(prop.pos)
	local coreSpec = prop.core or { kind = "block", s = Vector3.new(0.2, 0.2, 0.2) }
	local mainPart = makeCsgSolid(coreSpec, center, prop.color, prop.material)
	local others = {}
	for _, spec in ipairs(prop.parts) do
		local f = cf * CFrame.new(prop.pos + spec.o)
		table.insert(others, makeCsgSolid(spec, f, prop.color, prop.material))
	end
	local ok, res = pcall(function()
		return game:GetService("GeometryService"):UnionAsync(mainPart, others)
	end)
	local union = nil
	if ok and type(res) == "table" then
		if #res == 1 and res[1] and res[1]:IsA("BasePart") then
			union = res[1]
		else
			for i = 1, #res do
				if res[i] and res[i].Destroy then res[i]:Destroy() end
			end
		end
	end
	if not union then
		-- Откат: одна цельная плита по габариту (аудит и бюджет не ломаются).
		if mainPart then mainPart:Destroy() end
		for _, o in ipairs(others) do o:Destroy() end
		warn(string.format("[PlotBuilder] CSG %s: объединение не собрано (%s) — резервная плита",
			tostring(prop.name), tostring(ok and "разрозненные тела" or res)))
		return part({
			pos = center,
			size = prop.size,
			color = prop.color,
			material = prop.material,
			collide = prop.collide == true,
			shadow = prop.shadow == true,
			name = prop.name,
			parent = m,
		})
	end
	union.Name = prop.name
	union.Anchored = true
	union.CanCollide = prop.collide == true
	union.CanQuery = prop.collide == true
	union.CanTouch = prop.collide == true
	union.CastShadow = prop.shadow == true
	union.Transparency = 0
	union.Reflectance = 0
	union.Parent = m
	if MapBuilder.onPartCreated then MapBuilder.onPartCreated(union) end
	MapBuilder.tick()
	csgCache[prop.name] = { part = union, rel = cf:ToObjectSpace(union.CFrame) }
	return union
end

local function buildPropPart(m: Model, cf: CFrame, prop): BasePart
	if prop.kind == "csg" and prop.parts and prop.core then
		local csg = buildCsgPart(m, cf, prop)
		if csg then return csg end
	end
	local size = prop.size
	local shape = Enum.PartType.Block
	local frame = cf * MapConfig.propFrame(prop)
	local partSize = MapConfig.propSize(prop)
	if prop.kind == "ball" then
		shape = Enum.PartType.Ball
	elseif prop.kind == "cyl" then
		shape = Enum.PartType.Cylinder
	end
	return part({
		pos = frame,
		size = partSize,
		shape = shape,
		color = prop.color,
		material = prop.material,
		transparency = prop.transparency or 0,
		collide = prop.collide == true,
		shadow = prop.shadow == true,
		name = prop.name,
		parent = m,
	})
end

--- Клиентская анимация детали интерьера.
---
--- Генератор (tools/igra_factories.py) описывает движение в ЛОКАЛЬНЫХ осях
--- цеха; здесь оно переводится в мировые оси через CFrame цеха и
--- раздаётся клиенту атрибутами. Сервер не двигает ничего сам — только
--- рассказывает, как деталь должна двигаться, поэтому анимация не стоит
--- серверу ни одного такта и не добавляет деталей в бюджет.
---
--- Направление: VectorToWorldSpace(v) − VectorToWorldSpace(0) — в реальном
--- Roblox VectorToWorldSpace поворачивает БЕЗ смещения кадра, вычитание нуля
--- делает формулу одинаковой и для офлайн-мока. Точки (pivot) обязаны идти
--- через PointToWorldSpace: v6.2.3 — раньше pivot терял позицию цеха, и в
--- игре деталь качалась вокруг точки у мирового начала координат (мок это
--- маскировал: его VectorToWorldSpace включал смещение, как PointToWorldSpace).
local function applyMotion(p: BasePart, cf: CFrame, prop)
	local mo = prop.motion
	if not mo then return end
	-- v6.2.3: потолочный декор (CeilingMount) статичен по дизайну —
	-- даже если запись вдруг получит motion, клиенту его не раздаём.
	if p:GetAttribute("CeilingMount") == true then return end
	local origin = cf:VectorToWorldSpace(Vector3.zero)
	local function world(v)
		return cf:VectorToWorldSpace(v) - origin
	end
	p:SetAttribute("MotionKind", mo.kind)
	p:SetAttribute("MotionAmp", mo.amp or 1)
	p:SetAttribute("MotionPeriod", mo.period or 4)
	p:SetAttribute("MotionPhase", mo.phase or 0)
	if mo.vec then
		p:SetAttribute("MotionVector", world(mo.vec))
	end
	if mo.axis then
		local a = world(mo.axis)
		if a.Magnitude > 0.0001 then
			p:SetAttribute("MotionAxis", a.Unit)
		end
	end
	if mo.pivot then
		-- pivot — точка в локальных координатах цеха (абсолютная, не смещение)
		p:SetAttribute("MotionPivot", cf:PointToWorldSpace(mo.pivot))
	end
	if mo.blinkDuty then
		p:SetAttribute("MotionBlinkDuty", mo.blinkDuty)
		p:SetAttribute("MotionBlinkPeriod", mo.blinkPeriod or mo.period or 2)
		p:SetAttribute("MotionBlinkPhase", mo.blinkPhase or 0)
	end
	MapBuilder.tag(p, "Motion")
end

-- Крыло-хранилище: детали из L.vaultProps, точки вращения двери и стрелки.
-- Детали с порогом reveal ждут своего часа: их раскрывает сервер по мере
-- накопления денег (MapConfig.Vault.Thresholds).
local function buildVault(m: Model, cf: CFrame, L, config)
	local V = L.vault
	if not V or not L.vaultProps then return nil end

	local vaultModel = MapBuilder.model("Vault", m)
	local previousCallback = MapBuilder.onPartCreated
	local currentGroup = ""
	MapBuilder.onPartCreated = function(created)
		if previousCallback then previousCallback(created) end
		created:SetAttribute("InteriorPart", true)
		created:SetAttribute("InteriorGroup", currentGroup)
		created:SetAttribute("VaultPart", true)
	end

	for _, prop in L.vaultProps do
		currentGroup = prop.group
		local created = buildPropPart(vaultModel, cf, prop)
		applyMotion(created, cf, prop)
		if prop.dynamic then
			created:SetAttribute("DynamicPart", true)
		end
		if prop.reveal then
			created:SetAttribute("RevealAt", prop.reveal)
			if prop.reveal > 0 then
				created.Transparency = 1
				created.CanCollide = false
				created.CanQuery = false
			end
		end
		if prop.text then
			addTextFace(created, Enum.NormalId[prop.textFace] or Enum.NormalId.Front, prop.text, prop.textColor, prop.name .. "Text")
		end
		if prop.pulse then
			MapBuilder.tag(created, "Pulse")
			created:SetAttribute("PulseAmount", prop.pulse)
		end
	end
	MapBuilder.onPartCreated = previousCallback

	-- Вертикальная петля створки двери (в аннексе, у края проёма).
	local hinge = Instance.new("CFrameValue")
	hinge.Name = "VaultHinge"
	hinge.Value = cf * CFrame.new(V.leafX, V.holeY, V.hingeZ)
	hinge.Parent = vaultModel

	-- Ось стрелки манометра (на дальней стене аннекса).
	local pivot = Instance.new("CFrameValue")
	pivot.Name = "VaultGaugePivot"
	pivot.Value = cf * CFrame.new(V.gaugeX, V.gaugeY, V.gaugeZ)
	pivot.Parent = vaultModel

	-- Ось рычага поста охраны (в зале цеха, у края проёма).
	local leverPivot = Instance.new("CFrameValue")
	leverPivot.Name = "VaultLeverPivot"
	leverPivot.Value = cf * CFrame.new(V.leverX, V.leverY, V.leverZ)
	leverPivot.Parent = vaultModel

	-- Промпты управления: пульт двери и рычаг поста охраны.
	local switch = m:FindFirstChild("VaultSwitchButton")
	if switch and switch:IsA("BasePart") then
		MapBuilder.prompt(switch, "Открыть дверь", "Хранилище")
		switch:SetAttribute("VaultPrompt", "door")
	end
	local lever = m:FindFirstChild("GuardLever")
	if lever and lever:IsA("BasePart") then
		MapBuilder.prompt(lever, "Запереть хранилище", "Пост охраны")
		lever:SetAttribute("VaultPrompt", "lock")
	end

	return vaultModel
end

-- Наружные детали цеха: колба-реактор башни ДНК перед фасадом.
-- Они строятся в той же системе координат, что и интерьер, но стоят
-- снаружи здания, поэтому аудит зала их не проверяет. Зато генератор
-- (tools/igra_factories.py) и MapConfig.validate() следят, чтобы они
-- не залезали в проём, на ступени и на дорожку к фасаду.
local function buildExterior(m: Model, cf: CFrame, L, config)
	if not L.exterior then return end
	for _, prop in L.exterior do
		local created = buildPropPart(m, cf, prop)
		applyMotion(created, cf, prop)
		if prop.text then
			addTextFace(created, Enum.NormalId[prop.textFace] or Enum.NormalId.Front, prop.text, prop.textColor, prop.name .. "Text")
		end
		if prop.pulse then
			MapBuilder.tag(created, "Pulse")
			created:SetAttribute("PulseAmount", prop.pulse)
		end
	end
end

local function buildInterior(m: Model, cf: CFrame, L, config)
	local currentGroup, currentAllowDoor = "", false
	local previousCallback = MapBuilder.onPartCreated
	MapBuilder.onPartCreated = function(created)
		if previousCallback then previousCallback(created) end
		created:SetAttribute("InteriorPart", true)
		created:SetAttribute("InteriorGroup", currentGroup)
		created:SetAttribute("InteriorAllowDoor", currentAllowDoor)
	end
		local ok, err = pcall(function()
		for _, prop in L.props do
			currentGroup = prop.group
			currentAllowDoor = prop.allowDoor == true
			local p = buildPropPart(m, cf, prop)
			if prop.mount == "ceiling" then
				-- v6.2.3: потолочный декор — статика + инвариант монтажа:
				-- верхняя грань зафиксирована в мировых координатах; аудит
				-- (секция 2) следит, что она не сдвинулась и анимации нет.
				p:SetAttribute("CeilingMount", true)
				p:SetAttribute("MountTopY", (p.CFrame * CFrame.new(0, p.Size.Y / 2, 0)).Y)
			end
			applyMotion(p, cf, prop)
			if prop.dynamic then
				-- деталь двигает сервер (рычаг замка): её AABB меняется
				p:SetAttribute("DynamicPart", true)
			end
			if prop.fill then
				-- Деталь, которую сервер наполняет: подсказываем оси и
				-- границы в локальных координатах цеха, чтобы сервер
				-- считал заполнение одинаково на всех участках.
				local size = MapConfig.propSize(prop)
				local base = prop.pos
				if prop.fill == "Y" then
					-- цилиндр вдоль Y: длина колбы лежит в Size.X
					p:SetAttribute("FillAxis", "Y")
					p:SetAttribute("FillBase", base.Y - size.X / 2)
					p:SetAttribute("FillLength", size.X)
				elseif prop.fill == "X" then
					-- полоса на стене: длина лежит в Size.X
					p:SetAttribute("FillAxis", "X")
					p:SetAttribute("FillBase", base.X - size.X / 2)
					p:SetAttribute("FillLength", size.X)
				elseif prop.fill == "S" then
					-- v8.40: шар-жидкость в круглой колбе (синяя лаборатория):
					-- диаметр растёт от нижней точки шара до полного диаметра колбы
					p:SetAttribute("FillAxis", "S")
					p:SetAttribute("FillBase", base.Y - size.Y / 2)
					p:SetAttribute("FillLength", size.Y)
				end
			end
			if prop.text then
				addTextFace(p, Enum.NormalId[prop.textFace] or Enum.NormalId.Front, prop.text, prop.textColor, prop.name .. "Text")
			end
			if prop.pulse then
				MapBuilder.tag(p, "Pulse")
				p:SetAttribute("PulseAmount", prop.pulse)
			end
			-- v6.2.4 Beauty: мягкий свет от потолочных ламп. PointLight —
			-- не BasePart, бюджет деталей не растёт (Budgets.MaxPointLights).
			-- v6.2.5: цвет света — из палитры цеха (InteriorStyle.Light).
			local Bcfg = config.Beauty
			if Bcfg and Bcfg.Lights.Enabled and prop.mount == "ceiling"
				and prop.name:sub(-5) == "_Glow" then
				local light = Instance.new("PointLight")
				local IS = MapConfig.InteriorStyle and MapConfig.InteriorStyle[L.key]
				light.Color = IS and IS.Light or prop.color
				light.Range = Bcfg.Lights.Range
				light.Brightness = Bcfg.Lights.Brightness
				light.Shadows = Bcfg.Lights.Shadows
				light:SetAttribute("LampLight", true)
				light.Parent = p
			end
		end

		-- v6.2.4 Beauty: плинтус вдоль стен (≤ Trim.MaxPartsPerShop).
		-- 5 деталей на цех: 2 боковые стены, задняя и две фронтальные
		-- вразрез с дверью/проходом. Внутренняя грань отступает на MinGap,
		-- чтобы секция 2 аудита («× стены») осталась чистой.
		local B = config.Beauty
		if B and B.Trim and B.Trim.Enabled then
			currentGroup = "trim"
			currentAllowDoor = false
			local wallT = config.Plots.WallThickness
			local gap0 = config.SurfaceLevels.MinGap
			local hx, hz = L.size.X / 2, L.size.Z / 2
			local innerX, innerZ = hx - wallT - gap0, hz - wallT - gap0
			local t, h = B.Trim.Thickness, B.Trim.Height
			local y = FLOOR_TOP + h / 2
			-- v6.2.5: плинтус в палитре цеха (Trim), не просто стены × 0.7.
			local IS = MapConfig.InteriorStyle and MapConfig.InteriorStyle[L.key]
			local wallC = IS and IS.Trim or darken(labTheme(L).wall, 1 - B.Trim.ColorShade)
			local n = 0
			local function trim(x: number, z: number, sx: number, sz: number)
				if n >= B.Trim.MaxPartsPerShop then return end
				n += 1
				local pr = part({
					pos = cf * CFrame.new(x, y, z),
					size = Vector3.new(sx, h, sz),
					color = wallC, material = Enum.Material.SmoothPlastic,
					name = string.format("Trim_%d", n),
					collide = false, shadow = false, parent = m,
				})
				-- v6.2.5: роль детали для стиля и аудита.
				pr:SetAttribute("Role", "Trim")
			end
			trim( innerX - t / 2, 0, t, innerZ * 2)
			trim(-innerX + t / 2, 0, t, innerZ * 2)
			trim(0, innerZ - t / 2, innerX * 2, t)
			-- передняя стена: вразрез с проходом (|x| ≤ 4.5) и дверью
			local gap = math.max(config.Plots.DoorWidth / 2 + 0.6, 4.6)
			local segW = innerX - gap
			trim(-(gap + segW / 2), -innerZ + t / 2, segW, t)
			trim( (gap + segW / 2), -innerZ + t / 2, segW, t)
		end
	end)
	MapBuilder.onPartCreated = previousCallback
	if not ok then error(err) end
end

-- ═══════════════════════════════════════════════════════════════
--  ДЕКОР-НАБОРЫ КРАСОТЫ v6.2.5 «interior-style」
--  Деталей строится ровно DecoKit.MaxPartsPerShop на цех: 2 настенные
--  полосы + 1 крупный акцент. Всё статично (Anchored), без Collide
--  (не мешает игроку), цвета — из MapConfig.InteriorStyle[key],
--  роли — Role="Accent".
-- ═══════════════════════════════════════════════════════════════
local function buildDeco(m: Model, cf: CFrame, L, config)
	local Dk = MapConfig.InteriorStyle and MapConfig.InteriorStyle.DecoKit
	local style = MapConfig.InteriorStyle and MapConfig.InteriorStyle[L.key]
	if not Dk or not Dk.Enabled or not style then return end
	-- v7.1: старые декор-наборы убраны во всех цехах — весь декор строит buildMakeover.
	if true then return end

	-- бюджет: уже собранного декора на цех достаточно — пропускаем.
	local built = 0
	for _, d in m:GetDescendants() do
		if d:IsA("BasePart") and d:GetAttribute("Category") == "Deco" then built += 1 end
	end
	if built >= Dk.MaxPartsPerShop then return end

	local wallT = config.Plots.WallThickness
	local gap0 = config.SurfaceLevels.MinGap
	local hx, hz = L.size.X / 2, L.size.Z / 2
	local innerX, innerZ = hx - wallT, hz - wallT
	local n = 0

	local previousCallback = MapBuilder.onPartCreated
	MapBuilder.onPartCreated = function(created)
		if previousCallback then previousCallback(created) end
		created:SetAttribute("InteriorPart", true)
		created:SetAttribute("InteriorGroup", "deco")
		created:SetAttribute("Category", "Deco")
	end

	local function deco(localCF: CFrame, size: Vector3, color: Color3, material: Enum.Material, name: string, collide: boolean?)
		if n >= Dk.MaxPartsPerShop then return end
		n += 1
		local pr = part({
			pos = cf * localCF,
			size = size,
			color = color,
			material = material,
			name = name,
			collide = collide == true,
			shadow = false,
			parent = m,
		})
		-- v6.2.5: роль детали для стиля и аудита.
		pr:SetAttribute("Role", "Accent")
		return pr
	end

	-- v6.2.6: resolveOverlap — разводим «лежачую» деталь (ковёр) вдоль
	-- оси с минимальным проникновением, чтобы она не пересекала стоячий
	-- пресс (прилавок). Ось с минимальным проникновением в first-прилёт
	-- может быть неприменима (Y — ковер лежит на полу, тянуть вниз
	-- нельзя, поднимать над препятствием нельзя): пробуем оси по
	-- возрастанию проникновения, по каждой — сначала «в сторону», потом
	-- «за препятствие», и берём первую, которая укладывается в границы.
	local function resolveOverlap(mover: BasePart, anchor: BasePart, minGap: number)
		local function boxOf(p: BasePart)
			local lcf = cf:ToObjectSpace(p.CFrame)
			local s = p.Size
			return {
				x0 = lcf.X - s.X / 2, x1 = lcf.X + s.X / 2,
				y0 = lcf.Y - s.Y / 2, y1 = lcf.Y + s.Y / 2,
				z0 = lcf.Z - s.Z / 2, z1 = lcf.Z + s.Z / 2,
			}
		end
		local mb, ab = boxOf(mover), boxOf(anchor)
		local pens = {}
		local penX = math.min(mb.x1, ab.x1) - math.max(mb.x0, ab.x0)
		local penY = math.min(mb.y1, ab.y1) - math.max(mb.y0, ab.y0)
		local penZ = math.min(mb.z1, ab.z1) - math.max(mb.z0, ab.z0)
		if penX > 0 then table.insert(pens, { pen = penX, axis = "X" }) end
		if penY > 0 then table.insert(pens, { pen = penY, axis = "Y" }) end
		if penZ > 0 then table.insert(pens, { pen = penZ, axis = "Z" }) end
		table.sort(pens, function(a, b) return a.pen < b.pen end)
		local boundX = hx - wallT - gap0
		local boundZ = hz - wallT - gap0
		local boundY0, boundY1 = FLOOR_TOP, L.size.Y + 0.6
		for _, e in pens do
			local axis = e.axis
			-- «в сторону»: минимальный сдвиг — проникновение + зазор.
			-- «за препятствие»: сдвиг от ближней границы детали до дальней
			-- границы препятствия плюс зазор (ковёр валит за прилавок).
			local dirs = {}
			if axis == "X" then
				local mx = (mb.x0 + mb.x1) / 2
				local ac = (ab.x0 + ab.x1) / 2
				local sign = (mx < ac) and -1 or 1
				table.insert(dirs, { sign = sign, shift = e.pen + minGap })
				-- «за препятствие»: ковёр проходит насквозь, до дальней
				-- стороны препятствия на эту сторону + зазор.
				table.insert(dirs, { sign = -sign, shift = (sign > 0 and mb.x1 - ab.x0 or ab.x1 - mb.x0) + minGap })
			elseif axis == "Z" then
				local mz = (mb.z0 + mb.z1) / 2
				local ac = (ab.z0 + ab.z1) / 2
				local sign = (mz < ac) and -1 or 1
				table.insert(dirs, { sign = sign, shift = e.pen + minGap })
				table.insert(dirs, { sign = -sign, shift = (sign > 0 and mb.z1 - ab.z0 or ab.z1 - mb.z0) + minGap })
			else
				-- Y: только «в сторону» (вниз). «За препятствие» = поднять
				-- ковер над прилавком — для напольного декора неприемлемо.
				table.insert(dirs, { sign = -1, shift = e.pen + minGap })
			end
			for _, d in dirs do
				local shift = d.shift
				local nb = {
					x0 = mb.x0 + (axis == "X" and d.sign * shift or 0),
					x1 = mb.x1 + (axis == "X" and d.sign * shift or 0),
					y0 = mb.y0 + (axis == "Y" and d.sign * shift or 0),
					y1 = mb.y1 + (axis == "Y" and d.sign * shift or 0),
					z0 = mb.z0 + (axis == "Z" and d.sign * shift or 0),
					z1 = mb.z1 + (axis == "Z" and d.sign * shift or 0),
				}
				-- EPS_BND: ковер лежит точно на полу (y0 == FLOOR_TOP);
				-- без допуска плавающая точка в CFrame-арифметике может
				-- дать 1.3199999 < 1.32 и отклонить валидный сдвиг по Z.
				if nb.x0 >= -boundX - 1e-6 and nb.x1 <= boundX + 1e-6
					and nb.y0 >= boundY0 - 1e-6 and nb.y1 <= boundY1 + 1e-6
					and nb.z0 >= -boundZ - 1e-6 and nb.z1 <= boundZ + 1e-6 then
					local lcf = cf:ToObjectSpace(mover.CFrame)
					local delta = Vector3.new(
						axis == "X" and d.sign * shift or 0,
						axis == "Y" and d.sign * shift or 0,
						axis == "Z" and d.sign * shift or 0)
					mover.CFrame = cf * (lcf * CFrame.new(delta))
					return
				end
			end
		end
	end

	-- Настенная полоса: прижата к внутренней границе стены (с запасом
	-- MinGap), висит на высоте 6 studs — выше встроенных пропов стены
	-- (hood, стойки, ДНК-спираль).
	local stripLen = 2 * (hz - wallT - 0.3)
	local stripY = 6.0
	local function wallStrip(sx: number, name: string, material: Enum.Material, lightEmit: number?)
		deco(
			CFrame.new(sx * (innerX - gap0 - 0.1), stripY, 0),
			Vector3.new(0.15, 0.3, stripLen),
			style.Trim, material, name, false
		)
	end

	if L.key == "Money" then
		-- Банк: латунь по стенам, ковёр перед кассой, золотая полоса над окном.
		wallStrip(-1, "DecoTrim_L", Enum.Material.Metal)
		wallStrip(1, "DecoTrim_R", Enum.Material.Metal)
		-- Ковровая дорожка между стойкой и входом (нет collision — не мешает).
		-- v6.2.6: resolveOverlap — ковер разводится вбок от прилавка
		-- ( Y-ось неприменима: ковер лежит на полу ).
		local decoRug = deco(
			CFrame.new(-19.5, FLOOR_TOP + 0.025, -15.0),
			Vector3.new(5, 0.05, 1.8),
			darken(style.Accent, 0.6), Enum.Material.Fabric, "DecoRug", false
		)
		local counterBody = m:FindFirstChild("CounterBody")
		if decoRug and counterBody then
			resolveOverlap(decoRug, counterBody, 0.05)
		end
		-- Золотая полоса над экраном кассового окна.
		deco(
			CFrame.new(-16.5, 4.05, -13.5),
			Vector3.new(0.14, 0.18, 2.6),
			style.Accent, Enum.Material.Metal, "DecoGoldStrip", false
		)
	elseif L.key == "Research" then
		-- Лаборатория: холодные стальные полосы, полка у стены,
		-- подсветка существующих экранов (0 новых деталей).
		wallStrip(-1, "DecoTrim_L", Enum.Material.SmoothPlastic)
		wallStrip(1, "DecoTrim_R", Enum.Material.SmoothPlastic)
		-- Настенная полка у левой стены (между существующих стеллажей).
		deco(
			CFrame.new(-21, 3.8, 15.1),
			Vector3.new(1.4, 0.16, 2.0),
			darken(style.Trim, 0.5), Enum.Material.Metal, "DecoShelf", false
		)
			-- Подсветка экранов: Neon-материал (v6.2.6: LightEmission на
			-- Part ломает сборку — свет теперь именно материалом).
			for _, d in m:GetDescendants() do
				if d:IsA("BasePart") and (d.Name == "ResearchScreen" or d.Name == "ResearchTableScreen") then
					d.Material = Enum.Material.Neon
					d:SetAttribute("ScreenGlow", true)
				end
			end
	else
		-- Башня ДНК: неоновые полосы по стенам + плинт-круг на полу.
		wallStrip(-1, "DecoTrim_L", Enum.Material.Neon)
		wallStrip(1, "DecoTrim_R", Enum.Material.Neon)
		-- Плинт-круг у башни (на полу, без collision, вне ячеек слотов).
		deco(
			CFrame.new(16, FLOOR_TOP + 0.04, -12),
			Vector3.new(3.6, 0.08, 4),
			style.Trim, Enum.Material.Neon, "DecoPad", false
		)
	end

	MapBuilder.onPartCreated = previousCallback
	if n > Dk.MaxPartsPerShop then
		warn(("[DecoKit] %s: декор превышает бюджет %d: %d"):format(L.key, Dk.MaxPartsPerShop, n))
	end
end

-- ═══════════════════════════════════════════════════════════════
--  АРТ-ДЕКОР ЦЕХОВ v6.3 «interior renaissance»
--  Авторские ансамбли: люстры, портик-колонны и бархатные канаты банка;
--  атом-голограммы, оранжерея и стеклянная посуда лаборатории; вращающаяся
--  спираль ДНК, кристаллы и биолюминесцентный сад башни.
--  Каждый ансамбль — план деталей. Перед постройкой его AABB (с ореолом
--  анимации) проверяется ситом против уже построенных пропов, границ зала,
--  прохода и ячеек слотов: ансамбль строится целиком либо пропускается,
--  поэтому runtime-аудит остаётся чистым.
-- ═══════════════════════════════════════════════════════════════
local function buildMakeover(m: Model, cf: CFrame, L, config)
	local Mk = MapConfig.InteriorStyle and MapConfig.InteriorStyle.Makeover
	if not Mk or not Mk.Enabled then return end
	local budget = Mk.MaxPartsPerShop or 0
	local built = 0
	for _, d in m:GetDescendants() do
		if d:IsA("BasePart") and d:GetAttribute("Category") == "Makeover" then built += 1 end
	end
	if built >= budget then return end

	local B = config.Beauty
	local wallT = config.Plots.WallThickness
	local gap0 = config.SurfaceLevels.MinGap
	local hx, hz = L.size.X / 2, L.size.Z / 2
	local innerX = hx - wallT - gap0
	local innerZ = hz - wallT - gap0
	local floorY = FLOOR_TOP
	local ceilY = L.size.Y + 0.65 - gap0
	local BOUND_EPS = 0.01
	local CLEAR = 0.06
	local accent = Color3.fromHex(L.accent or "#FFC642")

	-- ── AABB-сито ────────────────────────────────────────────────
	local function boxOf(localCF: CFrame, size: Vector3)
		local half = size / 2
		local right, up, look = localCF.RightVector, localCF.UpVector, localCF.LookVector
		local ex = math.abs(right.X) * half.X + math.abs(up.X) * half.Y + math.abs(look.X) * half.Z
		local ey = math.abs(right.Y) * half.X + math.abs(up.Y) * half.Y + math.abs(look.Y) * half.Z
		local ez = math.abs(right.Z) * half.X + math.abs(up.Z) * half.Y + math.abs(look.Z) * half.Z
		local c = localCF.Position
		return { x0 = c.X - ex, x1 = c.X + ex, y0 = c.Y - ey, y1 = c.Y + ey, z0 = c.Z - ez, z1 = c.Z + ez }
	end
	local function penetr(a, b)
		local px = math.min(a.x1, b.x1) - math.max(a.x0, b.x0)
		local py = math.min(a.y1, b.y1) - math.max(a.y0, b.y0)
		local pz = math.min(a.z1, b.z1) - math.max(a.z0, b.z0)
		return math.min(px, py, pz)
	end
	-- Ореол движения (консервативный супермножество проверок аудита).
	local function haloBox(localCF: CFrame, size: Vector3, mo)
		local b = boxOf(localCF, size)
		if not mo or mo.kind == "blink" then return b end
		if mo.kind == "wave" then
			local v = mo.vec or Vector3.new(0, 1, 0)
			local amp = mo.amp or 0
			return {
				x0 = b.x0 - math.abs(v.X) * amp, x1 = b.x1 + math.abs(v.X) * amp,
				y0 = b.y0 - math.abs(v.Y) * amp, y1 = b.y1 + math.abs(v.Y) * amp,
				z0 = b.z0 - math.abs(v.Z) * amp, z1 = b.z1 + math.abs(v.Z) * amp,
			}
		end
		if mo.kind == "spin" or mo.kind == "orbit" then
			local pv = mo.pivot or localCF.Position
			local r = 0
			for _, cx in ipairs({ b.x0, b.x1 }) do
				for _, cz in ipairs({ b.z0, b.z1 }) do
					local d = math.sqrt((cx - pv.X) ^ 2 + (cz - pv.Z) ^ 2)
					if d > r then r = d end
				end
			end
			return { x0 = pv.X - r, x1 = pv.X + r, y0 = b.y0, y1 = b.y1, z0 = pv.Z - r, z1 = pv.Z + r }
		end
		local pad = math.max(b.x1 - b.x0, b.z1 - b.z0)
		return { x0 = b.x0 - pad, x1 = b.x1 + pad, y0 = b.y0, y1 = b.y1, z0 = b.z0 - pad, z1 = b.z1 + pad }
	end

	-- Препятствия: все уже построенные детали интерьера и хранилища.
	-- Плинтус (группа trim) аудит разрешает перекрывать по дизайну.
	local obstacles = {}
	for _, d in ipairs(m:GetDescendants()) do
		if d:IsA("BasePart") and (d:GetAttribute("InteriorPart") == true or d:GetAttribute("VaultPart") == true) then
			local group = d:GetAttribute("InteriorGroup")
			if group ~= "trim" and d.Name:sub(1, 4) ~= "Trim" then
				table.insert(obstacles, boxOf(cf:ToObjectSpace(d.CFrame), d.Size))
			end
		end
	end
	-- Собственные уже построенные ансамбли (v6.4): обычно новый ансамбль
	-- их тоже обходит, но отделке (карниз, панели, ковры) разрешено
	-- намеренно ложиться поверх своих же деталей (selfOk).
	local ownBoxes = {}
	local cells = {}
	for _, cell in L.slots do
		table.insert(cells, {
			x0 = cell.x - config.Slots.CellHalf, x1 = cell.x + config.Slots.CellHalf,
			y0 = config.SurfaceLevels.SlotPadBottom, y1 = config.SurfaceLevels.SlotLockTop,
			z0 = cell.z - config.Slots.CellHalf, z1 = cell.z + config.Slots.CellHalf,
		})
	end
	local a = L.aisle
	local aisle = { x0 = a.x0, x1 = a.x1, y0 = a.y0, y1 = a.y1, z0 = a.z0, z1 = a.z1 }

	local lightCount = 0
	for _, d in m:GetDescendants() do
		if d:IsA("PointLight") and d:GetAttribute("LampLight") == true then lightCount += 1 end
	end
	local maxLights = (B and B.Lights and B.Lights.MaxPerShop) or 6

	-- Препятствие «задевает» деталь, если пересечение по X и Z глубже CLEAR
	-- и по высоте глубже 0.04 (касание/посадка на верх разрешены — аудит
	-- допускает нахлёст до 0.05).
	local function hits(b, ob)
		local px = math.min(b.x1, ob.x1) - math.max(b.x0, ob.x0)
		if px <= -CLEAR then return false end
		local pz = math.min(b.z1, ob.z1) - math.max(b.z0, ob.z0)
		if pz <= -CLEAR then return false end
		local py = math.min(b.y1, ob.y1) - math.max(b.y0, ob.y0)
		if py <= 0.04 then return false end
		return true
	end

	local allowDoorNow = false
	local previousCallback = MapBuilder.onPartCreated
	MapBuilder.onPartCreated = function(created)
		if previousCallback then previousCallback(created) end
		created:SetAttribute("InteriorPart", true)
		created:SetAttribute("InteriorGroup", "makeover")
		created:SetAttribute("InteriorAllowDoor", allowDoorNow)
		created:SetAttribute("Category", "Makeover")
		created:SetAttribute("Role", "Accent")
	end

	-- ── Сито и постройка плана ───────────────────────────────────
	local function commit(plan)
		if #plan < 1 or built + #plan > budget then return false end
		local boxes = {}
		for _, p in ipairs(plan) do
			local hb = p.box
			if hb.x0 < -innerX - BOUND_EPS or hb.x1 > innerX + BOUND_EPS then return false end
			if hb.z0 < -innerZ - BOUND_EPS or hb.z1 > innerZ + BOUND_EPS then return false end
			if hb.y0 < floorY - BOUND_EPS or hb.y1 > ceilY + BOUND_EPS then return false end
			if not p.allowDoor and penetr(hb, aisle) > -CLEAR then return false end
			for _, cell in ipairs(cells) do
				if penetr(hb, cell) > -CLEAR then return false end
			end
			for _, ob in ipairs(obstacles) do
				if hits(hb, ob) then return false end
			end
			if not p.selfOk then
				for _, ob in ipairs(ownBoxes) do
					if hits(hb, ob) then return false end
				end
			end
			boxes[#boxes + 1] = hb
		end
		for _, p in ipairs(plan) do
			allowDoorNow = p.allowDoor == true
			local pr = part({
				pos = cf * p.cf,
				size = p.size,
				shape = p.shape or Enum.PartType.Block,
				color = p.color,
				material = p.material,
				transparency = p.transparency or 0,
				collide = false,
				shadow = p.shadow == true,
				name = p.name,
				parent = m,
			})
			if p.motion then
				local mo = p.motion
				pr:SetAttribute("MotionKind", mo.kind)
				pr:SetAttribute("MotionAmp", mo.amp or 1)
				pr:SetAttribute("MotionPeriod", mo.period or 4)
				pr:SetAttribute("MotionPhase", mo.phase or 0)
				if mo.vec then pr:SetAttribute("MotionVector", cf:VectorToWorldSpace(mo.vec)) end
				if mo.axis then pr:SetAttribute("MotionAxis", cf:VectorToWorldSpace(mo.axis)) end
				if mo.pivot then pr:SetAttribute("MotionPivot", cf:PointToWorldSpace(mo.pivot)) end
				if mo.blinkDuty then
					pr:SetAttribute("MotionBlinkDuty", mo.blinkDuty)
					pr:SetAttribute("MotionBlinkPeriod", mo.blinkPeriod or mo.period or 2)
					pr:SetAttribute("MotionBlinkPhase", mo.blinkPhase or 0)
				end
				MapBuilder.tag(pr, "Motion")
			end
			if p.pulse then
				pr:SetAttribute("BaseTransparency", p.transparency or 0)
				MapBuilder.tag(pr, "Pulse")
				pr:SetAttribute("PulseAmount", p.pulse)
			end
			if p.light and lightCount < maxLights then
				local li = Instance.new("PointLight")
				li.Color = p.light.color
				li.Range = p.light.range or 14
				li.Brightness = p.light.brightness or 1
				li.Shadows = p.light.shadows == true
				li:SetAttribute("LampLight", true)
				li.Parent = pr
				lightCount += 1
			end
			if p.text then
				addTextFace(pr, p.textFace or Enum.NormalId.Front, p.text, p.textColor or p.color, p.name .. "Text")
			end
		end
		for _, b in ipairs(boxes) do ownBoxes[#ownBoxes + 1] = b end
		built += #plan
		return true
	end

	-- ── Конструкторы деталей плана ───────────────────────────────
	local function block(plan, pos, size, color, material, name, opts)
		opts = opts or {}
		local localCF = CFrame.new(pos)
		if opts.rot then localCF = localCF * opts.rot end
		local d = {
			cf = localCF, size = size, color = color, material = material, name = name,
			shape = Enum.PartType.Block,
			transparency = opts.transparency, shadow = opts.shadow,
			pulse = opts.pulse, light = opts.light, text = opts.text,
			textFace = opts.textFace, textColor = opts.textColor,
			allowDoor = opts.allowDoor, motion = opts.motion, selfOk = opts.selfOk,
		}
		d.box = haloBox(d.cf, d.size, opts.motion)
		plan[#plan + 1] = d
		return d
	end
	local function ballP(plan, pos, size, color, material, name, opts)
		opts = opts or {}
		local d = {
			cf = CFrame.new(pos), size = size, color = color, material = material, name = name,
			shape = Enum.PartType.Ball,
			transparency = opts.transparency, shadow = opts.shadow,
			pulse = opts.pulse, light = opts.light,
			allowDoor = opts.allowDoor, motion = opts.motion, selfOk = opts.selfOk,
		}
		if opts.rot then d.cf = d.cf * opts.rot end
		d.box = haloBox(d.cf, d.size, opts.motion)
		plan[#plan + 1] = d
		return d
	end
	local function cylP(plan, pos, diameter, height, axis, color, material, name, opts)
		opts = opts or {}
		local localCF = CFrame.new(pos)
		if axis == "Y" then localCF = localCF * CFrame.Angles(0, 0, math.rad(90))
		elseif axis == "Z" then localCF = localCF * CFrame.Angles(0, math.rad(90), 0)
		end
		if opts.rot then localCF = localCF * opts.rot end
		local d = {
			cf = localCF, size = Vector3.new(height, diameter, diameter), color = color, material = material,
			name = name, shape = Enum.PartType.Cylinder,
			transparency = opts.transparency, shadow = opts.shadow,
			pulse = opts.pulse, light = opts.light, text = opts.text,
			textFace = opts.textFace, textColor = opts.textColor,
			allowDoor = opts.allowDoor, motion = opts.motion, selfOk = opts.selfOk,
		}
		d.box = haloBox(d.cf, d.size, opts.motion)
		plan[#plan + 1] = d
		return d
	end
	local function beamP(plan, p0, p1, w, h, color, material, name, opts)
		opts = opts or {}
		local len = (p1 - p0).Magnitude
		if len < 1e-4 then return nil end
		local d = {
			cf = CFrame.lookAt((p0 + p1) / 2, p1), size = Vector3.new(w, h, len),
			color = color, material = material, name = name, shape = Enum.PartType.Block,
			transparency = opts.transparency, shadow = opts.shadow,
			pulse = opts.pulse, light = opts.light,
			allowDoor = opts.allowDoor, motion = opts.motion, selfOk = opts.selfOk,
		}
		d.box = haloBox(d.cf, d.size, opts.motion)
		plan[#plan + 1] = d
		return d
	end
	local function ringP(plan, center, r, n, thick, color, material, name, opts)
		for i = 0, n - 1 do
			local a0 = (i / n) * 2 * math.pi
			local a1 = ((i + 1) / n) * 2 * math.pi
			beamP(plan,
				Vector3.new(center.X + math.cos(a0) * r, center.Y, center.Z + math.sin(a0) * r),
				Vector3.new(center.X + math.cos(a1) * r, center.Y, center.Z + math.sin(a1) * r),
				thick, thick, color, material, name, opts)
		end
	end
	local function ring3P(plan, center, r, u, v, n, thick, color, material, name, opts)
		for i = 0, n - 1 do
			local a0 = (i / n) * 2 * math.pi
			local a1 = ((i + 1) / n) * 2 * math.pi
			beamP(plan,
				center + u * (math.cos(a0) * r) + v * (math.sin(a0) * r),
				center + u * (math.cos(a1) * r) + v * (math.sin(a1) * r),
				thick, thick, color, material, name, opts)
		end
	end

	-- ═══════════════════════════════════════════════════════════════
	--  v6.4 «ELEGANCE PASS»: архитектурная отделка и вторая волна
	--  декора — карнизы, потолочные балки, филёнки, порталы входа,
	--  ковровые дорожки, медальоны на полу, панно, кристаллические
	--  арки и сталактиты. Детали, намеренно наложенные поверх уже
	--  построенных ансамблей, помечены selfOk = true.
	-- ═══════════════════════════════════════════════════════════════
	local function portal(frameC, glowC, frameMat)
		local plan = {}
		local z = -(innerZ - 0.17)
		for _, sx in ipairs({ -1, 1 }) do
			block(plan, Vector3.new(sx * 6.45, 6.49, z), Vector3.new(0.7, 10.34, 0.3), frameC, frameMat, "MkPortalJamb", { shadow = true })
			block(plan, Vector3.new(sx * 6.11, 6.49, z + 0.18), Vector3.new(0.08, 9.8, 0.06), glowC, Enum.Material.Neon, "MkPortalGlow", { pulse = 0.08 })
		end
		block(plan, Vector3.new(0, 11.95, z), Vector3.new(13.6, 0.6, 0.3), frameC, frameMat, "MkPortalLintel", { shadow = true })
		return commit(plan)
	end

	local function crown(trimC, trimMat)
		local plan = {}
		local y = ceilY - 0.18
		for _, sx in ipairs({ -1, 1 }) do
			block(plan, Vector3.new(sx * (innerX - 0.11), y, 0), Vector3.new(0.22, 0.34, 2 * innerZ - 0.5), trimC, trimMat, "MkCrown", { selfOk = true, shadow = true })
		end
		for _, sz in ipairs({ -1, 1 }) do
			block(plan, Vector3.new(0, y, sz * (innerZ - 0.11)), Vector3.new(2 * innerX - 0.5, 0.34, 0.22), trimC, trimMat, "MkCrown", { selfOk = true, shadow = true })
		end
		return commit(plan)
	end

	-- ── БАНК: «Золотая ротонда» — ар-деко сокровищница ────────────
	if L.key == "Money" then
		local gold = accent
		local brass = Color3.fromHex("#C08A1E")
		local brassD = Color3.fromHex("#7E5A16")
		local warm = Color3.fromHex("#FFE3A8")
		local deep = Color3.fromHex("#2A1E12")

		crown(brass, Enum.Material.Metal)
		portal(brass, gold, Enum.Material.Metal)

		-- 1. Потолочная ротонда над ядром: два золотых кольца и спицы.
		do
			local plan = {}
			local cy = ceilY - 0.52
			ringP(plan, Vector3.new(0, cy, 7), 7.2, 20, 0.2, gold, Enum.Material.Neon, "MkRotundaRing", { pulse = 0.06 })
			ringP(plan, Vector3.new(0, cy, 7), 4.9, 14, 0.14, warm, Enum.Material.Neon, "MkRotundaRing", { pulse = 0.08 })
			for k = 0, 7 do
				local ang = (k / 8) * 2 * math.pi + math.pi / 8
				beamP(plan, Vector3.new(math.cos(ang) * 3.0, cy, 7 + math.sin(ang) * 3.0), Vector3.new(math.cos(ang) * 7.2, cy, 7 + math.sin(ang) * 7.2), 0.14, 0.14, brass, Enum.Material.Metal, "MkRotundaSpoke")
			end
			commit(plan)
		end

		-- 2. Большая люстра над входом: латунь, свечи и хрусталь.
		do
			local plan = {}
			local cx, cy, cz, r = 0, 11.9, -8.6, 2.5
			ringP(plan, Vector3.new(cx, cy, cz), r, 12, 0.2, brass, Enum.Material.Metal, "MkChandelierRing", { shadow = true })
			ringP(plan, Vector3.new(cx, cy - 0.62, cz), r * 0.55, 8, 0.13, brassD, Enum.Material.Metal, "MkChandelierInner")
			for k = 0, 3 do
				local ang = (k / 4) * 2 * math.pi + math.pi / 4
				beamP(plan, Vector3.new(cx, cy + 0.14, cz), Vector3.new(cx + math.cos(ang) * r, cy + 0.14, cz + math.sin(ang) * r), 0.11, 0.11, brass, Enum.Material.Metal, "MkChandelierSpoke")
			end
			local hub = ballP(plan, Vector3.new(cx, cy + 0.18, cz), Vector3.new(0.9, 0.62, 0.9), gold, Enum.Material.Metal, "MkChandelierHub", { shadow = true })
			hub.light = { color = warm, range = 21, brightness = 1.4 }
			for k = 0, 3 do
				local ang = (k / 4) * 2 * math.pi
				local px, pz = cx + math.cos(ang) * r, cz + math.sin(ang) * r
				cylP(plan, Vector3.new(px, cy + 0.34, pz), 0.16, 0.44, "Y", Color3.fromHex("#F0E2C0"), Enum.Material.SmoothPlastic, "MkChandelierCandle")
				ballP(plan, Vector3.new(px, cy + 0.7, pz), Vector3.new(0.38, 0.46, 0.38), warm, Enum.Material.Neon, "MkChandelierBulb", { pulse = 0.14 })
			end
			for k = 0, 3 do
				local ang = (k / 4) * 2 * math.pi + math.pi / 4
				local px, pz = cx + math.cos(ang) * r * 0.92, cz + math.sin(ang) * r * 0.92
				ballP(plan, Vector3.new(px, cy - 0.66, pz), Vector3.new(0.2, 0.66, 0.2), Color3.fromHex("#FFF6D8"), Enum.Material.Neon, "MkChandelierCrystal", { transparency = 0.2, pulse = 0.22 })
			end
			local roseY = ceilY - 0.08
			cylP(plan, Vector3.new(cx, (roseY - 0.07 + cy + 0.18) / 2, cz), 0.12, roseY - 0.07 - cy - 0.18, "Y", brassD, Enum.Material.Metal, "MkChandelierChain")
			cylP(plan, Vector3.new(cx, roseY, cz), 0.95, 0.14, "Y", brass, Enum.Material.Metal, "MkChandelierRose", { shadow = true })
			commit(plan)
		end

		-- 3. Гигантский золотой медальон «$» на задней стене.
		local function wallRing(plan, cx, cy, cz, r, n, thick, color, name, pulse)
			local chord = 2 * r * math.sin(math.pi / n) + 0.05
			for i = 0, n - 1 do
				local a = (i / n) * 2 * math.pi + math.pi / n
				block(plan, Vector3.new(cx + math.cos(a) * r, cy + math.sin(a) * r, cz), Vector3.new(chord, thick, 0.1), color, Enum.Material.Neon, name, { rot = CFrame.Angles(0, 0, a + math.pi / 2), pulse = pulse })
			end
		end
		do
			local plan = {}
			-- Медальон сдвинут влево от ядра (x −13.8), чтобы читался от входа.
			local cx, cy = -13.8, 12.9
			cylP(plan, Vector3.new(cx, cy, 16.02), 6.0, 0.12, "Z", Color3.fromHex("#1A1420"), Enum.Material.Slate, "MkCoinBackdrop", { shadow = true })
			cylP(plan, Vector3.new(cx, cy, 15.92), 5.2, 0.1, "Z", Color3.fromHex("#E0A92E"), Enum.Material.Metal, "MkCoinDisc", { shadow = true })
			wallRing(plan, cx, cy, 15.84, 2.45, 16, 0.16, warm, "MkCoinRing", 0.06)
			wallRing(plan, cx, cy, 15.84, 1.85, 12, 0.1, gold, "MkCoinRing", 0.08)
			local plate = block(plan, Vector3.new(cx, cy, 15.80), Vector3.new(2.5, 2.5, 0.08), deep, Enum.Material.SmoothPlastic, "MkCoinFace", { shadow = true })
			plate.text = "$"
			plate.textFace = Enum.NormalId.Front
			plate.textColor = gold
			plate.light = { color = Color3.fromHex("#FFE3A8"), range = 19, brightness = 1.3 }
			commit(plan)
		end
		-- 3б. Золотая вывеска-панно на правой половине задней стены.
		do
			local plan = {}
			block(plan, Vector3.new(13.8, 12.8, 15.95), Vector3.new(6.8, 3.5, 0.14), brass, Enum.Material.Metal, "MkBankBoardFrame", { shadow = true })
			local face = block(plan, Vector3.new(13.8, 12.8, 15.85), Vector3.new(6.4, 3.1, 0.08), deep, Enum.Material.SmoothPlastic, "MkBankBoardFace")
			face.text = "БАНК\nЗОЛОТО · ВЕКСЕЛЯ"
			face.textFace = Enum.NormalId.Front
			face.textColor = gold
			commit(plan)
		end

		-- 4. Четыре мраморные колонны с тёплыми шарами-лампами.
		local function column(x, z)
			local plan = {}
			cylP(plan, Vector3.new(x, floorY + 0.3, z), 1.6, 0.6, "Y", Color3.fromHex("#D9C7A3"), Enum.Material.Marble, "MkColumnBase", { shadow = true })
			cylP(plan, Vector3.new(x, floorY + 6.8, z), 0.96, 12.4, "Y", Color3.fromHex("#E7D8B8"), Enum.Material.Marble, "MkColumnShaft", { shadow = true })
			cylP(plan, Vector3.new(x, floorY + 2.6, z), 1.08, 0.18, "Y", gold, Enum.Material.Metal, "MkColumnBand")
			cylP(plan, Vector3.new(x, floorY + 10.8, z), 1.08, 0.18, "Y", gold, Enum.Material.Metal, "MkColumnBand")
			cylP(plan, Vector3.new(x, floorY + 12.9, z), 1.58, 0.6, "Y", brass, Enum.Material.Metal, "MkColumnCapital", { shadow = true })
			local orb = ballP(plan, Vector3.new(x, floorY + 13.72, z), Vector3.new(0.9, 0.9, 0.9), warm, Enum.Material.Neon, "MkColumnOrb", { pulse = 0.14 })
			orb.light = { color = Color3.fromHex("#FFE8B8"), range = 16, brightness = 1.05 }
			return commit(plan)
		end
		column(-15.2, -10.5)
		column(15.2, -10.5)
		column(-15.2, 3.0)
		column(15.2, 3.0)

		-- 5. Сокровищницы-пьедесталы с башнями из золотых монет.
		local function treasure(x, z, withLight)
			local plan = {}
			cylP(plan, Vector3.new(x, floorY + 0.45, z), 2.2, 0.9, "Y", Color3.fromHex("#3A2C1E"), Enum.Material.Marble, "MkTreasureBase", { shadow = true })
			cylP(plan, Vector3.new(x, floorY + 0.98, z), 2.4, 0.16, "Y", Color3.fromHex("#20293C"), Enum.Material.Marble, "MkTreasureTop", { shadow = true })
			cylP(plan, Vector3.new(x, floorY + 1.1, z), 2.5, 0.08, "Y", gold, Enum.Material.Neon, "MkTreasureRing", { pulse = 0.08 })
			cylP(plan, Vector3.new(x, floorY + 1.24, z), 1.6, 0.2, "Y", gold, Enum.Material.Metal, "MkCoinStack", { shadow = true })
			cylP(plan, Vector3.new(x + 0.08, floorY + 1.44, z - 0.05), 1.38, 0.2, "Y", Color3.fromHex("#E0A92E"), Enum.Material.Metal, "MkCoinStack", { shadow = true })
			cylP(plan, Vector3.new(x - 0.05, floorY + 1.64, z + 0.04), 1.14, 0.2, "Y", gold, Enum.Material.Metal, "MkCoinStack", { shadow = true })
			local gem = ballP(plan, Vector3.new(x, floorY + 2.0, z), Vector3.new(0.5, 0.56, 0.5), Color3.fromHex("#FFF1C4"), Enum.Material.Neon, "MkCoinSpark", { pulse = 0.22 })
			if withLight then gem.light = { color = Color3.fromHex("#FFDFA0"), range = 14, brightness = 1.0 } end
			return commit(plan)
		end
		treasure(-18.6, -11.6, true)
		treasure(18.6, -11.6, true)
		treasure(-18.6, 11.4, false)
		treasure(18.6, 11.4, false)

		-- 6. Латунно-золотые бра с тёплыми шарами на боковых стенах.
		local function sconce(sx, z)
			local plan = {}
			block(plan, Vector3.new(sx * (innerX - 0.05), 8.6, z), Vector3.new(0.1, 0.9, 0.42), brass, Enum.Material.Metal, "MkSconcePlate", { shadow = true })
			block(plan, Vector3.new(sx * (innerX - 0.26), 8.24, z), Vector3.new(0.44, 0.1, 0.1), gold, Enum.Material.Metal, "MkSconceArm")
			ballP(plan, Vector3.new(sx * (innerX - 0.56), 8.62, z), Vector3.new(0.62, 0.72, 0.62), warm, Enum.Material.Neon, "MkSconceGlobe", { pulse = 0.12 })
			return commit(plan)
		end
		sconce(-1, -8.0)
		sconce(-1, 12.0)
		sconce(1, -8.0)
		sconce(1, 12.0)

	-- ═══════════════════════════════════════════════════════════════
	--  v7.0 «DEEP BLUE» (Research): подводная станция «Голубая бездна».
	--  В цехе остались только центральная колба, экраны и аллея —
	--  остальной интерьер собран заново.
	-- ═══════════════════════════════════════════════════════════════
	elseif L.key == "Research" then
		local cyan = accent
		local ice = Color3.fromHex("#7DE8FF")
		local teal = Color3.fromHex("#4FD1A5")
		local violet = Color3.fromHex("#A97DF0")
		local deep = Color3.fromHex("#0C1E33")
		local steel = Color3.fromHex("#5FA8D8")

		crown(steel, Enum.Material.Metal)
		portal(steel, cyan, Enum.Material.Metal)

		-- 1. Потолочный окулюс — светящийся иллюминатор над залом.
		do
			local plan = {}
			cylP(plan, Vector3.new(0, 15.24, 0), 9.0, 0.08, "Y", Color3.fromHex("#0E3A5C"), Enum.Material.Glass, "MkOculusGlass", { transparency = 0.3, shadow = true })
			ringP(plan, Vector3.new(0, 15.18, 0), 4.5, 16, 0.18, cyan, Enum.Material.Neon, "MkOculusRing", { pulse = 0.06 })
			for k = 0, 7 do
				local ang = (k / 8) * 2 * math.pi + math.pi / 8
				beamP(plan, Vector3.new(math.cos(ang) * 0.7, 15.18, math.sin(ang) * 0.7), Vector3.new(math.cos(ang) * 4.5, 15.18, math.sin(ang) * 4.5), 0.12, 0.12, ice, Enum.Material.Neon, "MkOculusSpoke")
			end
			local hub = cylP(plan, Vector3.new(0, 15.14, 0), 1.3, 0.1, "Y", ice, Enum.Material.Neon, "MkOculusHub", { pulse = 0.12 })
			hub.light = { color = Color3.fromHex("#CFF4FF"), range = 19, brightness = 1.2 }
			commit(plan)
		end

		-- 2. Пузырьковая люстра над проходом: стеклянные сферы на нитях.
		do
			local plan = {}
			-- Кластер сдвинут к z −8.0: нити не пересекают потолочный окулюс.
			local specs = {
				{ x = 0.0, z = -8.0, y = 12.2, d = 1.7, core = true, light = true },
				{ x = -1.1, z = -7.8, y = 11.0, d = 1.05 },
				{ x = 1.15, z = -8.1, y = 10.4, d = 1.25, core = true },
				{ x = -0.5, z = -8.8, y = 9.7, d = 0.8 },
				{ x = 0.7, z = -7.45, y = 9.2, d = 0.65 },
				{ x = -1.25, z = -7.3, y = 12.6, d = 0.7, core = true },
				{ x = 1.3, z = -8.7, y = 12.8, d = 0.6 },
				{ x = -0.2, z = -7.2, y = 13.4, d = 0.9 },
				{ x = 0.4, z = -8.5, y = 13.8, d = 0.55 },
			}
			cylP(plan, Vector3.new(0, 15.46, -8.0), 3.4, 0.14, "Y", Color3.fromHex("#20425C"), Enum.Material.Metal, "MkBubbleCanopy", { shadow = true })
			for _, s in ipairs(specs) do
				local top = s.y + s.d / 2
				cylP(plan, Vector3.new(s.x, (15.4 + top) / 2, s.z), 0.05, 15.4 - top, "Y", Color3.fromHex("#3A6C8C"), Enum.Material.Metal, "MkBubbleThread")
				local orb = ballP(plan, Vector3.new(s.x, s.y, s.z), Vector3.new(s.d, s.d, s.d), Color3.fromHex("#9FE8FF"), Enum.Material.Glass, "MkBubble", { transparency = 0.42 })
				local target = orb
				if s.core then
					target = ballP(plan, Vector3.new(s.x, s.y, s.z), Vector3.new(s.d * 0.34, s.d * 0.34, s.d * 0.34), ice, Enum.Material.Neon, "MkBubbleCore", { pulse = 0.18 })
				end
				if s.light then
					target.light = { color = Color3.fromHex("#9FE8FF"), range = 21, brightness = 1.45 }
				end
			end
			commit(plan)
		end

		-- 3. Иллюминаторы-аквариумы: рама, вода, стекло и стайки рыбок.
		local function fishSide(plan, x, y, z, size, color, tilt)
			ballP(plan, Vector3.new(x, y, z), Vector3.new(0.12, size * 0.55, size), color, Enum.Material.SmoothPlastic, "MkFishBody", { rot = CFrame.Angles(math.rad(tilt), 0, 0) })
			block(plan, Vector3.new(x, y, z + size * 0.55), Vector3.new(0.1, size * 0.42, size * 0.5), color, Enum.Material.SmoothPlastic, "MkFishTail", { rot = CFrame.Angles(math.rad(tilt + 45), 0, 0) })
		end
		local function fishBack(plan, x, y, z, size, color, tilt)
			ballP(plan, Vector3.new(x, y, z), Vector3.new(size, size * 0.55, 0.12), color, Enum.Material.SmoothPlastic, "MkFishBody", { rot = CFrame.Angles(0, 0, math.rad(tilt)) })
			block(plan, Vector3.new(x + size * 0.55, y, z), Vector3.new(size * 0.5, size * 0.42, 0.1), color, Enum.Material.SmoothPlastic, "MkFishTail", { rot = CFrame.Angles(0, 0, math.rad(tilt + 45)) })
		end
		local function portholeSide(sx, z, y, r, glowC)
			local plan = {}
			local wx = sx * innerX
			cylP(plan, Vector3.new(wx - sx * 0.14, y, z), 2 * r + 0.62, 0.28, "X", Color3.fromHex("#284A66"), Enum.Material.Metal, "MkPortholeFrame", { shadow = true })
			cylP(plan, Vector3.new(wx - sx * 0.24, y, z), 2 * r - 0.1, 0.1, "X", Color3.fromHex("#0E4670"), Enum.Material.Neon, "MkPortholeWater", { transparency = 0.45 })
			cylP(plan, Vector3.new(wx - sx * 0.32, y, z), 2 * r, 0.1, "X", Color3.fromHex("#8FD8F2"), Enum.Material.Glass, "MkPortholeGlass", { transparency = 0.55 })
			local fx = wx - sx * 0.33
			fishSide(plan, fx, y + r * 0.25, z - r * 0.25, r * 0.62, glowC, 12)
			fishSide(plan, fx, y - r * 0.3, z + r * 0.35, r * 0.45, Color3.fromHex("#1E7FA8"), -14)
			fishSide(plan, fx, y - r * 0.04, z - r * 0.45, r * 0.32, Color3.fromHex("#58D6E8"), 6)
			return commit(plan)
		end
		local function portholeBack(x, y, r, glowC)
			local plan = {}
			local wz = innerZ
			cylP(plan, Vector3.new(x, y, wz - 0.14), 2 * r + 0.62, 0.28, "Z", Color3.fromHex("#284A66"), Enum.Material.Metal, "MkPortholeFrame", { shadow = true })
			cylP(plan, Vector3.new(x, y, wz - 0.24), 2 * r - 0.1, 0.1, "Z", Color3.fromHex("#0E4670"), Enum.Material.Neon, "MkPortholeWater", { transparency = 0.45 })
			cylP(plan, Vector3.new(x, y, wz - 0.32), 2 * r, 0.1, "Z", Color3.fromHex("#8FD8F2"), Enum.Material.Glass, "MkPortholeGlass", { transparency = 0.55 })
			local fz = wz - 0.33
			fishBack(plan, x + r * 0.2, y + r * 0.28, fz, r * 0.62, glowC, 12)
			fishBack(plan, x - r * 0.35, y - r * 0.25, fz, r * 0.45, Color3.fromHex("#1E7FA8"), -14)
			fishBack(plan, x + r * 0.45, y - r * 0.08, fz, r * 0.32, Color3.fromHex("#58D6E8"), 5)
			return commit(plan)
		end
		portholeSide(-1, -7.6, 8.6, 1.9, Color3.fromHex("#9FE8FF"))
		portholeSide(-1, 5.2, 8.6, 1.9, Color3.fromHex("#58D6E8"))
		portholeSide(1, -7.6, 8.6, 1.9, Color3.fromHex("#58D6E8"))
		portholeSide(1, 5.2, 8.6, 1.9, Color3.fromHex("#9FE8FF"))
		portholeBack(13.8, 8.8, 2.1, Color3.fromHex("#9FE8FF"))

		-- 4. Инкубаторы-биостеклянные колбы по углам.
		local function incubator(x, z, liquidC, specC, withLight)
			local plan = {}
			cylP(plan, Vector3.new(x, floorY + 0.45, z), 2.2, 0.9, "Y", Color3.fromHex("#1C3448"), Enum.Material.Metal, "MkIncubatorBase", { shadow = true })
			cylP(plan, Vector3.new(x, floorY + 3.15, z), 1.9, 4.4, "Y", Color3.fromHex("#BFE9F5"), Enum.Material.Glass, "MkIncubatorGlass", { transparency = 0.62 })
			local core = cylP(plan, Vector3.new(x, floorY + 2.75, z), 1.25, 3.5, "Y", liquidC, Enum.Material.Neon, "MkIncubatorLiquid", { transparency = 0.35, pulse = 0.08 })
			if withLight then core.light = { color = liquidC, range = 15, brightness = 1.1 } end
			cylP(plan, Vector3.new(x, floorY + 5.55, z), 2.2, 0.5, "Y", Color3.fromHex("#284A66"), Enum.Material.Metal, "MkIncubatorCap", { shadow = true })
			ballP(plan, Vector3.new(x, floorY + 3.6, z), Vector3.new(0.8, 0.8, 0.8), specC, Enum.Material.Neon, "MkSpecimen", { pulse = 0.2 })
			for k = 0, 1 do
				ballP(plan, Vector3.new(x + (if k == 0 then -0.35 else 0.3), floorY + 2.3 + k * 1.6, z + 0.15 * k), Vector3.new(0.2, 0.2, 0.2), Color3.fromHex("#DFF6FF"), Enum.Material.Neon, "MkBubble", {
					pulse = 0.3,
					motion = { kind = "wave", amp = 0.22, period = 2.4 + k * 0.7, phase = k * 0.4, vec = Vector3.new(0, 1, 0) },
				})
			end
			return commit(plan)
		end
		incubator(-18.9, -13.6, cyan, teal, true)
		incubator(18.9, -13.6, ice, cyan, false)
		incubator(-18.9, 13.2, teal, ice, false)
		incubator(18.9, 13.2, cyan, violet, true)

		-- 5. Голографические столы-проекторы в боковых нефах.
		local function holoTable(x, z, holoC)
			local plan = {}
			cylP(plan, Vector3.new(x, floorY + 0.5, z), 2.0, 1.0, "Y", Color3.fromHex("#1C3448"), Enum.Material.Metal, "MkHoloBase", { shadow = true })
			cylP(plan, Vector3.new(x, floorY + 1.12, z), 2.7, 0.24, "Y", Color3.fromHex("#284A66"), Enum.Material.Metal, "MkHoloTop", { shadow = true })
			cylP(plan, Vector3.new(x, floorY + 1.3, z), 2.3, 0.1, "Y", cyan, Enum.Material.Neon, "MkHoloEmitter", { pulse = 0.1 })
			local core = ballP(plan, Vector3.new(x, floorY + 3.15, z), Vector3.new(0.72, 0.72, 0.72), holoC, Enum.Material.Neon, "MkHoloCore", { pulse = 0.16 })
			core.light = { color = holoC, range = 14, brightness = 1.0 }
			ringP(plan, Vector3.new(x, floorY + 3.15, z), 1.15, 8, 0.09, ice, Enum.Material.Neon, "MkHoloRing", { pulse = 0.08 })
			local t = math.rad(28)
			ring3P(plan, Vector3.new(x, floorY + 3.15, z), 0.95, Vector3.new(math.cos(t), math.sin(t), 0), Vector3.new(0, 0, 1), 8, 0.07, cyan, Enum.Material.Neon, "MkHoloRing")
			ballP(plan, Vector3.new(x + 1.15, floorY + 3.15, z), Vector3.new(0.3, 0.3, 0.3), Color3.fromHex("#FFFFFF"), Enum.Material.Neon, "MkHoloSat", { pulse = 0.2 })
			return commit(plan)
		end
		holoTable(-15.8, -2.6, cyan)
		holoTable(15.8, -2.6, ice)

		-- 6. Заголовок над экраном и стальная рамка табло.
		do
			local plan = {}
			block(plan, Vector3.new(0, 14.1, 15.95), Vector3.new(20.0, 2.0, 0.14), steel, Enum.Material.Metal, "MkTitleFrame", { shadow = true })
			local face = block(plan, Vector3.new(0, 14.1, 15.86), Vector3.new(19.6, 1.6, 0.08), deep, Enum.Material.SmoothPlastic, "MkTitleFace")
			face.text = "ИССЛЕДОВАТЕЛЬСКАЯ ЛАБОРАТОРИЯ"
			face.textFace = Enum.NormalId.Front
			face.textColor = cyan
			commit(plan)
		end
		do
			local plan = {}
			block(plan, Vector3.new(-13.5, 10.2, 15.98), Vector3.new(10.6, 5.4, 0.12), steel, Enum.Material.Metal, "MkScreenBezel", { shadow = true })
			commit(plan)
		end

	-- ═══════════════════════════════════════════════════════════════
	--  v7.0 «AMETHYST CATHEDRAL» (Upgrade): неф, роза-витраж и кристаллы.
	-- ═══════════════════════════════════════════════════════════════
	else
		local purple = Color3.fromHex("#A855F7")
		local pink = Color3.fromHex("#FF8AE2")
		local teal = Color3.fromHex("#5FF2D0")
		local pale = Color3.fromHex("#E3CBFF")
		local crystalC = Color3.fromHex("#C77DFF")
		local deep = Color3.fromHex("#120A1F")
		local stone = Color3.fromHex("#2A2048")
		local obsidian = Color3.fromHex("#1B1430")

		crown(purple, Enum.Material.Metal)
		portal(purple, teal, Enum.Material.Metal)

		-- 1. Неф: три пары кристаллических колонн и стрельчатые арки.
		local pillarZ = { -10.4, -3.8, 2.8 }
		local pillarTopY = 13.62
		for _, z in ipairs(pillarZ) do
			for _, sx in ipairs({ -1, 1 }) do
				local plan = {}
				local px = sx * 5.8
				cylP(plan, Vector3.new(px, floorY + 0.3, z), 1.36, 0.6, "Y", stone, Enum.Material.Marble, "MkPillarBase", { shadow = true })
				cylP(plan, Vector3.new(px, floorY + 6.15, z), 0.86, 11.1, "Y", Color3.fromHex("#3A2C60"), Enum.Material.Marble, "MkPillarShaft", { shadow = true })
				cylP(plan, Vector3.new(px, floorY + 2.1, z), 0.98, 0.16, "Y", purple, Enum.Material.Neon, "MkPillarBand", { pulse = 0.08 })
				cylP(plan, Vector3.new(px, floorY + 9.8, z), 0.98, 0.16, "Y", pink, Enum.Material.Neon, "MkPillarBand", { pulse = 0.08 })
				cylP(plan, Vector3.new(px, pillarTopY - 0.35, z), 1.42, 0.7, "Y", stone, Enum.Material.Metal, "MkPillarCapital", { shadow = true })
				ballP(plan, Vector3.new(px, pillarTopY + 0.36, z), Vector3.new(0.58, 0.58, 0.58), crystalC, Enum.Material.Neon, "MkPillarGem", { pulse = 0.16 })
				commit(plan)
			end
			local plan = {}
			local a = Vector3.new(-5.8, pillarTopY, z)
			local b = Vector3.new(-2.9, 15.35, z)
			local c = Vector3.new(0, 16.04, z)
			local d = Vector3.new(2.9, 15.35, z)
			local e = Vector3.new(5.8, pillarTopY, z)
			local down = Vector3.new(0, -0.19, 0)
			local glowC = if z == -3.8 then teal else purple
			for _, s in ipairs({ { a, b }, { b, c }, { c, d }, { d, e } }) do
				beamP(plan, s[1], s[2], 0.32, 0.32, stone, Enum.Material.Slate, "MkArchBeam", { selfOk = true, shadow = true })
				beamP(plan, s[1] + down, s[2] + down, 0.1, 0.1, glowC, Enum.Material.Neon, "MkArchGlow", { selfOk = true, pulse = 0.08 })
			end
			commit(plan)
		end

		-- Светильник-лампада под центральной аркой (шестой источник света).
		do
			local plan = {}
			cylP(plan, Vector3.new(0, 15.28, -3.8), 0.07, 1.5, "Y", stone, Enum.Material.Metal, "MkLampadaChain", { selfOk = true })
			ballP(plan, Vector3.new(0, 14.2, -3.8), Vector3.new(1.0, 1.0, 1.0), crystalC, Enum.Material.Glass, "MkLampadaGlass", { transparency = 0.4, selfOk = true })
			local core = ballP(plan, Vector3.new(0, 14.2, -3.8), Vector3.new(0.38, 0.38, 0.38), pink, Enum.Material.Neon, "MkLampadaCore", { pulse = 0.2, selfOk = true })
			core.light = { color = Color3.fromHex("#FFB3F0"), range = 20, brightness = 1.3 }
			commit(plan)
		end

		-- 2. Роза-витраж на задней стене за колбой.
		local function wallRing(plan, cy, cz, r, n, thick, color, name, pulse)
			local chord = 2 * r * math.sin(math.pi / n) + 0.05
			for i = 0, n - 1 do
				local a = (i / n) * 2 * math.pi + math.pi / n
				block(plan, Vector3.new(math.cos(a) * r, cy + math.sin(a) * r, cz), Vector3.new(chord, thick, 0.1), color, Enum.Material.Neon, name, { rot = CFrame.Angles(0, 0, a + math.pi / 2), pulse = pulse })
			end
		end
		do
			local plan = {}
			-- Центр ниже и фон 5.5 — верх розы (16.05) не спорит с карнизом (16.22).
			local cy, cz = 13.3, 15.84
			cylP(plan, Vector3.new(0, cy, 16.0), 5.5, 0.12, "Z", Color3.fromHex("#1E1638"), Enum.Material.Slate, "MkRoseBackdrop", { shadow = true })
			cylP(plan, Vector3.new(0, cy, 15.92), 5.0, 0.08, "Z", Color3.fromHex("#6A3FD0"), Enum.Material.Glass, "MkRoseGlass", { transparency = 0.5 })
			wallRing(plan, cy, cz, 2.6, 12, 0.16, purple, "MkRoseRing", 0.06)
			wallRing(plan, cy, cz, 1.45, 8, 0.13, pink, "MkRoseRing", 0.08)
			for k = 0, 7 do
				local ang = (k / 8) * 2 * math.pi
				block(plan, Vector3.new(math.cos(ang) * 1.52, cy + math.sin(ang) * 1.52, cz), Vector3.new(2.05, 0.09, 0.08), pale, Enum.Material.Neon, "MkRoseSpoke", { rot = CFrame.Angles(0, 0, ang) })
				if k % 2 == 0 then
					ballP(plan, Vector3.new(math.cos(ang) * 2.05, cy + math.sin(ang) * 2.05, 15.80), Vector3.new(0.4, 0.4, 0.16), if k % 4 == 0 then teal else pink, Enum.Material.Neon, "MkRoseGem", { pulse = 0.22 })
				end
			end
			local hub = ballP(plan, Vector3.new(0, cy, 15.78), Vector3.new(0.9, 0.9, 0.3), pale, Enum.Material.Neon, "MkRoseHub", { pulse = 0.14 })
			hub.light = { color = Color3.fromHex("#C9A6FF"), range = 19, brightness = 1.35 }
			commit(plan)
		end

		-- 3. Две хрустальные люстры-короны в боковых нефах.
		local function chandelier(x, z, glowC, withLight)
			local plan = {}
			local cy = 11.9
			local roseY = ceilY - 0.08
			ringP(plan, Vector3.new(x, cy, z), 1.55, 8, 0.18, stone, Enum.Material.Metal, "MkChandelierRing", { shadow = true })
			ringP(plan, Vector3.new(x, cy - 0.2, z), 1.3, 8, 0.07, glowC, Enum.Material.Neon, "MkChandelierGlow", { pulse = 0.08 })
			for k = 0, 3 do
				local ang = (k / 4) * 2 * math.pi + math.pi / 4
				local bx, bz = x + math.cos(ang) * 1.55, z + math.sin(ang) * 1.55
				ballP(plan, Vector3.new(bx, cy + 0.38, bz), Vector3.new(0.44, 0.58, 0.44), pale, Enum.Material.Neon, "MkChandOrb", { pulse = 0.16 })
				ballP(plan, Vector3.new(bx, cy - 0.55, bz), Vector3.new(0.2, 0.6, 0.2), crystalC, Enum.Material.Neon, "MkChandDrop", { transparency = 0.2, pulse = 0.2 })
			end
			for k = 0, 3 do
				local ang = (k / 4) * 2 * math.pi
				beamP(plan, Vector3.new(x, cy + 0.16, z), Vector3.new(x + math.cos(ang) * 1.55, cy + 0.16, z + math.sin(ang) * 1.55), 0.1, 0.1, stone, Enum.Material.Metal, "MkChandSpoke")
			end
			local hub = ballP(plan, Vector3.new(x, cy + 0.2, z), Vector3.new(0.8, 0.6, 0.8), purple, Enum.Material.Metal, "MkChandHub")
			if withLight then hub.light = { color = glowC, range = 17, brightness = 1.25 } end
			cylP(plan, Vector3.new(x, (roseY - 0.07 + cy + 0.2) / 2, z), 0.12, roseY - 0.07 - cy - 0.2, "Y", stone, Enum.Material.Metal, "MkChandChain")
			cylP(plan, Vector3.new(x, roseY, z), 0.9, 0.14, "Y", stone, Enum.Material.Metal, "MkChandRose", { shadow = true })
			return commit(plan)
		end
		chandelier(-13.2, -5.0, pink, true)
		chandelier(13.2, -5.0, purple, true)

		-- 4. Кристаллические друзы в углах.
		local function cluster(x, z, colA, colB)
			local plan = {}
			ballP(plan, Vector3.new(x, floorY + 0.28, z), Vector3.new(1.9, 0.56, 1.9), obsidian, Enum.Material.Slate, "MkClusterBase", { shadow = true })
			local specs = {
				{ dx = 0, dz = 0, h = 2.9, w = 0.56, tilt = 6, yaw = 0, c = colA },
				{ dx = 0.48, dz = 0.16, h = 2.0, w = 0.42, tilt = -16, yaw = 35, c = colB },
				{ dx = -0.46, dz = 0.22, h = 1.5, w = 0.36, tilt = 18, yaw = -40, c = colA },
				{ dx = 0.08, dz = -0.48, h = 1.15, w = 0.3, tilt = -12, yaw = 100, c = colB },
			}
			for _, s in ipairs(specs) do
				local rot = CFrame.Angles(0, math.rad(s.yaw), 0) * CFrame.Angles(0, 0, math.rad(s.tilt))
				block(plan, Vector3.new(x + s.dx, floorY + 0.42 + s.h / 2, z + s.dz), Vector3.new(s.w, s.h, s.w), s.c, Enum.Material.Glass, "MkClusterCrystal", { transparency = 0.2, rot = rot, shadow = true })
			end
			ballP(plan, Vector3.new(x, floorY + 1.05, z), Vector3.new(0.6, 0.6, 0.6), pale, Enum.Material.Neon, "MkClusterCore", { pulse = 0.2 })
			return commit(plan)
		end
		cluster(-18.7, -12.8, crystalC, pink)
		cluster(18.7, -12.8, crystalC, pink)
		cluster(-18.7, 12.8, pink, crystalC)
		cluster(18.7, 12.8, crystalC, pink)

		-- 5. Кристаллические шпили, фланкирующие колбу.
		local function spire(x, z, colC, withLight)
			local plan = {}
			ballP(plan, Vector3.new(x, floorY + 0.28, z), Vector3.new(1.6, 0.56, 1.6), obsidian, Enum.Material.Slate, "MkSpireBase", { shadow = true })
			block(plan, Vector3.new(x, floorY + 3.6, z), Vector3.new(0.56, 6.2, 0.56), colC, Enum.Material.Glass, "MkSpireCrystal", { transparency = 0.24, shadow = true })
			cylP(plan, Vector3.new(x, floorY + 3.5, z), 0.24, 5.6, "Y", pale, Enum.Material.Neon, "MkSpireCore", { transparency = 0.3, pulse = 0.12 })
			cylP(plan, Vector3.new(x, floorY + 1.2, z), 0.86, 0.16, "Y", colC, Enum.Material.Neon, "MkSpireBand", { pulse = 0.1 })
			local tip = ballP(plan, Vector3.new(x, floorY + 7.1, z), Vector3.new(0.62, 0.62, 0.62), teal, Enum.Material.Neon, "MkSpireTip", { pulse = 0.22 })
			if withLight then tip.light = { color = colC, range = 15, brightness = 1.15 } end
			return commit(plan)
		end
		spire(-5.8, 11.3, crystalC, true)
		spire(5.8, 11.3, crystalC, true)

		-- 6. Ланцетные витражи на боковых стенах.
		do
			local plan = {}
			local wins = { { -1, -7.4, purple }, { -1, 6.2, teal }, { 1, -7.4, pink }, { 1, 6.2, purple } }
			for _, w in ipairs(wins) do
				local sx, z, col = w[1], w[2], w[3]
				block(plan, Vector3.new(sx * (innerX - 0.07), 9.6, z), Vector3.new(0.14, 4.6, 1.5), stone, Enum.Material.Metal, "MkLancetFrame", { shadow = true })
				block(plan, Vector3.new(sx * (innerX - 0.15), 9.6, z), Vector3.new(0.06, 4.0, 1.0), col, Enum.Material.Neon, "MkLancetGlass", { transparency = 0.35, pulse = 0.06 })
				block(plan, Vector3.new(sx * (innerX - 0.19), 9.6, z), Vector3.new(0.05, 3.6, 0.12), pale, Enum.Material.Neon, "MkLancetMullion")
			end
			commit(plan)
		end

		-- 7. Парящие свечи над аллеей.
		do
			local plan = {}
			local spots = {
				{ -2.9, -9.2, 9.6 }, { 2.7, -8.1, 10.4 }, { -1.6, -6.6, 11.2 }, { 2.2, -5.2, 9.1 },
				{ -2.3, -3.0, 10.0 }, { 1.5, -1.6, 11.0 }, { -1.0, 0.8, 9.4 }, { 1.9, 2.2, 10.6 },
			}
			for i, s in ipairs(spots) do
				local x, z, y = s[1], s[2], s[3]
				local mo = { kind = "wave", amp = 0.24, period = 3.2 + (i % 3) * 0.5, phase = i * 0.13, vec = Vector3.new(0, 1, 0) }
				cylP(plan, Vector3.new(x, y, z), 0.2, 0.72, "Y", Color3.fromHex("#F3E4FF"), Enum.Material.SmoothPlastic, "MkFloatCandle", { motion = mo, shadow = true })
				ballP(plan, Vector3.new(x, y + 0.5, z), Vector3.new(0.24, 0.34, 0.24), Color3.fromHex("#FFD9A8"), Enum.Material.Neon, "MkFloatFlame", { motion = mo, pulse = 0.22 })
			end
			commit(plan)
		end

		-- 8. Звёздное небо свода: два созвездия на потолке.
		do
			local plan = {}
			local starC = Color3.fromHex("#E3CBFF")
			local con1 = { Vector3.new(-14.0, 16.28, -8.6), Vector3.new(-11.5, 16.28, -9.4), Vector3.new(-9.2, 16.28, -8.3), Vector3.new(-11.0, 16.28, -6.1) }
			local con2 = { Vector3.new(13.5, 16.28, 4.8), Vector3.new(11.0, 16.28, 5.9), Vector3.new(8.8, 16.28, 8.4), Vector3.new(11.6, 16.28, 9.4) }
			for _, con in ipairs({ con1, con2 }) do
				for k = 1, #con do
					ballP(plan, con[k], Vector3.new(0.28, 0.28, 0.28), starC, Enum.Material.Neon, "MkStar", { pulse = 0.2 })
					if k < #con then
						beamP(plan, con[k], con[k + 1], 0.06, 0.06, Color3.fromHex("#8A6BD1"), Enum.Material.Neon, "MkConstellation", { transparency = 0.2 })
					end
				end
			end
			commit(plan)
		end
	end

	MapBuilder.onPartCreated = previousCallback
	if built > 0 then
		print(string.format("[PlotBuilder] v6.4 makeover %s: собрано деталей %d (бюджет %d)", L.key, built, budget))
	end
end


-- ═══════════════════════════════════════════════════════════════
--  RUNTIME-АУДИТ ИНТЕРЬЕРОВ
--  Проверяются фактически построенные BasePart: стены, пол, потолок,
--  проход, ячейки слотов, нахлёст деталей разных групп и то, что
--  детали из таблицы совпадают с тем, что реально построено.
-- ═══════════════════════════════════════════════════════════════
function PlotBuilder.validateInteriors(plotModels: { Model }, config): boolean
	local checks, problems, intentionalPairs = 0, {}, 0
	local plotBoundsChecks = 0  -- v6.2.1: проверки границ участка (секция 6)
	local EPS = 0.05
	local perLab = { Money = 0, Research = 0, Upgrade = 0 }
	local totalInteriorParts = 0

	local function chk(name: string, penetration: number)
		checks += 1
		if penetration > EPS then
			table.insert(problems, string.format("%s: пересечение %.2f студ.", name, penetration))
		end
	end
	-- Ореол анимации — приближение (выборки по времени плюс реальные
	-- мелкие заходы, например клуб пара в стену на 0.12 студ.): для него
	-- общий допуск аудита Plots.AuditEpsilon (0.2). Ловим вылеты в студы.
	local function chkEnv(name: string, penetration: number)
		checks += 1
		local eps = (config.Plots.AuditEpsilon or 0.2)
		if penetration > eps then
			table.insert(problems, string.format("%s: пересечение %.2f студ.", name, penetration))
		end
	end
	local function overlap(a, b)
		local px = math.min(a.x1, b.x1) - math.max(a.x0, b.x0)
		local py = math.min(a.y1, b.y1) - math.max(a.y0, b.y0)
		local pz = math.min(a.z1, b.z1) - math.max(a.z0, b.z0)
		return math.min(px, py, pz)
	end
	local function contains(outer, inner)
		return inner.x0 >= outer.x0 - EPS and inner.x1 <= outer.x1 + EPS
			and inner.y0 >= outer.y0 - EPS and inner.y1 <= outer.y1 + EPS
			and inner.z0 >= outer.z0 - EPS and inner.z1 <= outer.z1 + EPS
	end
	local function boxInFrame(frame: CFrame, cf: CFrame, size: Vector3)
		local itemFrame = frame:ToObjectSpace(cf)
		local half = size / 2
		local right, up, look = itemFrame.RightVector, itemFrame.UpVector, itemFrame.LookVector
		local ex = math.abs(right.X) * half.X + math.abs(up.X) * half.Y + math.abs(look.X) * half.Z
		local ey = math.abs(right.Y) * half.X + math.abs(up.Y) * half.Y + math.abs(look.Y) * half.Z
		local ez = math.abs(right.Z) * half.X + math.abs(up.Z) * half.Y + math.abs(look.Z) * half.Z
		local center = itemFrame.Position
		return {
			x0 = center.X - ex, x1 = center.X + ex,
			y0 = center.Y - ey, y1 = center.Y + ey,
			z0 = center.Z - ez, z1 = center.Z + ez,
		}
	end
	local function partBox(factoryFrame: CFrame, item: BasePart)
		return boxInFrame(factoryFrame, item.CFrame, item.Size)
	end

	-- v6.2.1: ореол клиентской анимации детали — AABB её положений
	-- (статическая коробка + движение) в системе координат frame.
	-- Семантика зеркалит исправленный MapClientFX.applyMotion:
	-- MotionVector — мировое смещение (CFrame + vec), pivot/axis —
	-- мировые точки/оси. Поворотные виды берутся с запасом по
	-- полудиагонали: ориентация детели во время движения меняется.
	local function motionBoxInFrame(d: BasePart, frame: CFrame)
		local rest = partBox(frame, d)
		local kind = d:GetAttribute("MotionKind")
		if not kind or kind == "blink" then return rest end
		local amp = d:GetAttribute("MotionAmp") or 1
		local phase = d:GetAttribute("MotionPhase") or 0
		local vec = d:GetAttribute("MotionVector")
		local axis = d:GetAttribute("MotionAxis") or Vector3.new(0, 1, 0)
		local pivot = d:GetAttribute("MotionPivot") or d.CFrame.Position

		if kind == "travel" or kind == "press" or kind == "wave" or kind == "steam" then
			-- Ориентация не меняется — точная коробка: статическая
			-- плюс интервал смещений вдоль vec по отрезку [lo, hi].
			local lo, hi
			if kind == "travel" then
				lo, hi = -amp * phase, amp * (1 - phase)
			elseif kind == "wave" then
				lo, hi = -amp, amp
			else
				lo, hi = 0, amp  -- press (кривая 0…1), steam (всплытие)
			end
			local dv = vec and frame:VectorToObjectSpace(vec) or Vector3.zero
			local function grow(v0: number, v1: number, comp: number): (number, number)
				local a, b = comp * lo, comp * hi
				return v0 + math.min(a, b), v1 + math.max(a, b)
			end
			local x0, x1 = grow(rest.x0, rest.x1, dv.X)
			local y0, y1 = grow(rest.y0, rest.y1, dv.Y)
			local z0, z1 = grow(rest.z0, rest.z1, dv.Z)
			if kind == "steam" then
				-- Пар растёт в Size до ×1.8: каждая полуось +0.4·size.
				local sx, sy, sz = d.Size.X * 0.4, d.Size.Y * 0.4, d.Size.Z * 0.4
				x0, x1 = x0 - sx, x1 + sx
				y0, y1 = y0 - sy, y1 + sy
				z0, z1 = z0 - sz, z1 + sz
			end
			return { x0 = x0, x1 = x1, y0 = y0, y1 = y1, z0 = z0, z1 = z1 }
		end

		-- Поворотные: центр детали описывает дугу (sway ±amp°) или полный
		-- оборот (spin/orbit) вокруг pivot на оси axis. Для каждой выборки
		-- строим ТОЧНЫЙ ориентированный AABB детали в этом кадре — так
		-- вращение вокруг своей оси (ролики) не даёт ложного вылета.
		local loA, hiA, N
		if kind == "sway" then
			loA, hiA, N = -math.rad(amp), math.rad(amp), 24
		else
			loA, hiA, N = 0, 2 * math.pi, 24
		end
		local mn = Vector3.new(math.huge, math.huge, math.huge)
		local mx = -mn
		local baseCF = d.CFrame
		for i = 0, N do
			local ang = loA + (hiA - loA) * i / N
			local worldCF = CFrame.new(pivot) * CFrame.fromAxisAngle(axis, ang)
				* CFrame.new(-pivot) * baseCF
			local b2 = boxInFrame(frame, worldCF, d.Size)
			mn = Vector3.new(math.min(mn.X, b2.x0), math.min(mn.Y, b2.y0), math.min(mn.Z, b2.z0))
			mx = Vector3.new(math.max(mx.X, b2.x1), math.max(mx.Y, b2.y1), math.max(mx.Z, b2.z1))
		end
		return { x0 = mn.X, x1 = mx.X, y0 = mn.Y, y1 = mx.Y, z0 = mn.Z, z1 = mx.Z }
	end

	-- Попадает ли AABB в кольцевой сектор, который описывает створка.
	-- Угол ЗНАКОВЫЙ: отсчитывается от оси +Z (от петли в сторону центра
	-- проёма) в сторону +X (внутрь аннекса) при положительном угле и в
	-- сторону −X (в зал цеха) при отрицательном.
	local function sweepHit(b, hx: number, hz: number, rIn: number, rOut: number, angMax: number): boolean
		local step = 0.25
		local x = b.x0
		while x <= b.x1 + 1e-6 do
			local z = b.z0
			while z <= b.z1 + 1e-6 do
				local dx = x - hx
				local dz = z - hz
				local r = math.sqrt(dx * dx + dz * dz)
				if r >= rIn - 0.15 and r <= rOut + 0.15 then
					if r < 1e-6 then return true end
					local ang = math.atan2(dx, dz)      -- atan2: угол в (−π, π]
					local slack = math.asin(math.min(1, 0.15 / r))
					local lo, hi
					if angMax >= 0 then
						lo, hi = 0, angMax + slack
					else
						lo, hi = angMax - slack, 0
					end
					if ang >= lo and ang <= hi then return true end
				end
				z += step
			end
			x += step
		end
		return false
	end

	-- AABB, который створка занимает за весь ход открывания: диск радиуса
	-- leafR и толщины leafT, висящий на петле. Возвращает габариты и
	-- минимальный X — по нему видно, куда уходит створка: в аннекс (+X)
	-- или в зал цеха (−X).
	local function doorSweepBox(v)
		local rMid = v.doorZ - v.hingeZ
		local halfT = v.leafT / 2
		local total = math.rad(v.openAngle)
		local steps = 180
		local function frameAt(theta)
			local sinT, cosT = math.sin(theta), math.cos(theta)
			local cx = v.leafX + rMid * sinT
			local cz = v.hingeZ + rMid * cosT
			local ex = v.leafR * math.abs(sinT) + halfT * math.abs(cosT)
			local ez = v.leafR * math.abs(cosT) + halfT * math.abs(sinT)
			return cx - ex, cx + ex, cz - ez, cz + ez
		end
		local x0, x1, z0, z1 = frameAt(0)
		for i = 1, steps do
			local bx0, bx1, bz0, bz1 = frameAt(total * (i / steps))
			x0 = math.min(x0, bx0)
			x1 = math.max(x1, bx1)
			z0 = math.min(z0, bz0)
			z1 = math.max(z1, bz1)
		end
		return { x0 = x0, x1 = x1, z0 = z0, z1 = z1 }
	end

	local P = config.Plots
	for _, plot in plotModels do
		for _, factory in plot:GetDescendants() do
			local key = factory:IsA("Model") and factory:GetAttribute("LabKey")
			local L = key and P.Labs[key]
			local frameReference = L and factory:FindFirstChild("InteriorReferenceFrame")
			if L and frameReference and frameReference:IsA("CFrameValue") then
				local factoryFrame = frameReference.Value
				local halfX, halfZ = L.size.X / 2, L.size.Z / 2
				local innerX = halfX - P.WallThickness - config.SurfaceLevels.MinGap
				local innerZ = halfZ - P.WallThickness - config.SurfaceLevels.MinGap
				local floorY = config.SurfaceLevels.LabFloorTop
				local ceilingY = L.size.Y + 0.65 - config.SurfaceLevels.MinGap

				-- Ячейки слотов: каждое место — своя ячейка с запасом.
				local cells = {}
				for i, cell in L.slots do
					table.insert(cells, {
						index = i,
						x0 = cell.x - config.Slots.CellHalf, x1 = cell.x + config.Slots.CellHalf,
						y0 = config.SurfaceLevels.SlotPadBottom, y1 = config.SurfaceLevels.SlotLockTop,
						z0 = cell.z - config.Slots.CellHalf, z1 = cell.z + config.Slots.CellHalf,
						reactor = cell.reactor == true, -- v8.40: место-реактор стоит у колбы (группа flask)
					})
				end

				-- Проход, который обязан остаться чистым.
				local a = L.aisle
				local aisle = { x0 = a.x0, x1 = a.x1, y0 = a.y0, y1 = a.y1, z0 = a.z0, z1 = a.z1 }

				-- 1. Совпадение таблицы и построенных деталей.
				local builtByName = {}
				for _, item in factory:GetDescendants() do
					if item:IsA("BasePart") and item:GetAttribute("InteriorPart") then
						builtByName[item.Name] = item
					end
				end
				for _, prop in L.props do
					local item = builtByName[prop.name]
					if not item then
						table.insert(problems, string.format("Plot %02d/%s: деталь %s не построена", plot:GetAttribute("PlotIndex") or 0, key, prop.name))
					elseif item:GetAttribute("DynamicPart") == true then
						-- Створка двери и стрелка манометра двигает сервер:
						-- их фактический AABB меняется, сверять нельзя.
						checks += 1
					else
						local declared = MapConfig.propBox(prop)
						local actual = partBox(factoryFrame, item)
						local diff = math.max(
							math.abs(declared.x0 - actual.x0), math.abs(declared.x1 - actual.x1),
							math.abs(declared.y0 - actual.y0), math.abs(declared.y1 - actual.y1),
							math.abs(declared.z0 - actual.z0), math.abs(declared.z1 - actual.z1)
						)
						checks += 1
						if diff > 0.01 then
							table.insert(problems, string.format("Plot %02d/%s/%s: AABB детали отличается от таблицы на %.3f", plot:GetAttribute("PlotIndex") or 0, key, prop.name, diff))
						end
					end
				end

				-- Детали крыла-хранилища сверяем по той же таблице.
				local V = L.vault
				if V and L.vaultProps then
					for _, prop in L.vaultProps do
						local item = builtByName[prop.name]
						if not item then
							table.insert(problems, string.format("Plot %02d/%s: деталь хранилища %s не построена", plot:GetAttribute("PlotIndex") or 0, key, prop.name))
						elseif item:GetAttribute("DynamicPart") ~= true then
							local declared = MapConfig.propBox(prop)
							local actual = partBox(factoryFrame, item)
							local diff = math.max(
								math.abs(declared.x0 - actual.x0), math.abs(declared.x1 - actual.x1),
								math.abs(declared.y0 - actual.y0), math.abs(declared.y1 - actual.y1),
								math.abs(declared.z0 - actual.z0), math.abs(declared.z1 - actual.z1)
							)
							checks += 1
							if diff > 0.01 then
								table.insert(problems, string.format("Plot %02d/%s/хранилище/%s: AABB детали отличается от таблицы на %.3f", plot:GetAttribute("PlotIndex") or 0, key, prop.name, diff))
							end
						else
							checks += 1
						end
					end
				end

				-- 2. Проверка фактических деталей.
				local interiorParts = {}
				for _, item in factory:GetDescendants() do
					if item:IsA("PointLight") and item:GetAttribute("LampLight") ~= true then
						-- v6.2.4: свет потолочных ламп (LampLight) разрешён —
						-- это PointLight, а не BasePart, бюджет деталей не растёт.
						table.insert(problems, string.format("Plot %02d/%s содержит запрещённый PointLight", plot:GetAttribute("PlotIndex") or 0, key))
					end
					if item:IsA("BasePart") and item:GetAttribute("InteriorPart") then
						local b = partBox(factoryFrame, item)
						table.insert(interiorParts, { item = item, box = b })
						local name = string.format("Plot %02d/%s/%s", plot:GetAttribute("PlotIndex") or 0, key, item.Name)
						if item:GetAttribute("VaultPart") == true and L.vault then
							-- Деталь аннекса-хранилища: свои границы вместо границ зала.
							-- Нижняя граница ниже пола: створка уходит в пол цеха.
							local v = L.vault
							local wallT = config.Plots.WallThickness
							chk(name .. " × проём хранилища", (v.annexX0 - 0.8) - b.x0)
							chk(name .. " × стенка хранилища справа", b.x1 - (v.annexX1 - wallT))
							chk(name .. " × передняя стена хранилища", (v.annexZ0 + wallT) - b.z0)
							chk(name .. " × дальняя стена хранилища", b.z1 - (v.annexZ1 - wallT))
							chk(name .. " × пол хранилища", 0.8 - b.y0)
							chk(name .. " × потолок хранилища", b.y1 - v.ceilY)
						else
							chk(name .. " × левая стена", -innerX - b.x0)
							chk(name .. " × правая стена", b.x1 - innerX)
							chk(name .. " × передняя стена", -innerZ - b.z0)
							chk(name .. " × задняя стена", b.z1 - innerZ)
							chk(name .. " × пол", floorY - b.y0)
							chk(name .. " × потолок", b.y1 - ceilingY)
						end
						-- v6.2.1: ореол клиентской анимации не должен пересекать
						-- стены/пол/потолок цеха (движение считает MapClientFX).
						local motionKind = item:GetAttribute("MotionKind")
						if motionKind and motionKind ~= "blink" then
							local mb = motionBoxInFrame(item, factoryFrame)
							local mname = name .. " × анимация [" .. motionKind .. "]"
							if item:GetAttribute("VaultPart") == true and L.vault then
								local v = L.vault
								local wallT = config.Plots.WallThickness
								chkEnv(mname .. " × проём хранилища", (v.annexX0 - 0.8) - mb.x0)
								chkEnv(mname .. " × стенка хранилища справа", mb.x1 - (v.annexX1 - wallT))
								chkEnv(mname .. " × передняя стена хранилища", (v.annexZ0 + wallT) - mb.z0)
								chkEnv(mname .. " × дальняя стена хранилища", mb.z1 - (v.annexZ1 - wallT))
								chkEnv(mname .. " × пол хранилища", 0.8 - mb.y0)
								chkEnv(mname .. " × потолок хранилища", mb.y1 - v.ceilY)
							else
								chkEnv(mname .. " × левая стена", -innerX - mb.x0)
								chkEnv(mname .. " × правая стена", mb.x1 - innerX)
								chkEnv(mname .. " × передняя стена", -innerZ - mb.z0)
								chkEnv(mname .. " × задняя стена", mb.z1 - innerZ)
								chkEnv(mname .. " × пол", floorY - mb.y0)
								chkEnv(mname .. " × потолок", mb.y1 - ceilingY)
							end
						end
						-- v6.2.3: потолочный декор — верхняя грань на заявленной высоте
						-- (MountTopY) и никакой анимации (MotionKind).
						if item:GetAttribute("CeilingMount") == true then
							local CD = config.CeilingDecor
							local expected = item:GetAttribute("MountTopY")
							checks += 1
							if type(expected) == "number" then
								local actual = (item.CFrame * CFrame.new(0, item.Size.Y / 2, 0)).Y
								local gap = math.abs(actual - expected)
								if gap > CD.CeilingMountEpsilon then
									table.insert(problems, string.format("%s: потолочный монтаж сдвинут на %.3f", name, gap))
								end
							end
							checks += 1
							if item:GetAttribute("MotionKind") ~= nil then
								table.insert(problems, name .. ": потолочный декор анимируется (MotionKind задан)")
							end
						end
						if not item:GetAttribute("InteriorAllowDoor") then
							chk(name .. " × проход", overlap(b, aisle))
						end
						for _, cell in cells do
							-- v8.40: ячейка-реактор намеренно охватывает основание колбы (группа flask).
							if not (cell.reactor and item:GetAttribute("InteriorGroup") == "flask") then
								chk(name .. " × ячейка слота " .. cell.index, overlap(b, cell))
							end
						end
					end
				end

				-- 3. Sweep-and-prune по локальной X: нахлёсты только между
				--    разными группами; внутри группы детали собраны специально.
				table.sort(interiorParts, function(p, q)
					if p.box.x0 == q.box.x0 then return p.box.x1 < q.box.x1 end
					return p.box.x0 < q.box.x0
				end)
				for i = 1, #interiorParts do
					local pa = interiorParts[i]
					for j = i + 1, #interiorParts do
						local pb = interiorParts[j]
						if pb.box.x0 >= pa.box.x1 - EPS then break end
						local groupA = pa.item:GetAttribute("InteriorGroup")
						local groupB = pb.item:GetAttribute("InteriorGroup")
						if groupA and groupA == groupB then
							intentionalPairs += 1
						elseif groupA == "trim" or groupB == "trim" then
							-- v6.2.4: плинтус — напольная отделка вплотную к стене;
							-- пропы у стены (сейф, стеллажи, трофеи, капот) прилегают
							-- к нему по дизайну. Границы самого плинтуса (стены, пол,
							-- проход) проверяет секция 2 — там он чист.
							intentionalPairs += 1
						else
							local nameA = string.format("Plot %02d/%s/%s", plot:GetAttribute("PlotIndex") or 0, key, pa.item.Name)
							local nameB = string.format("Plot %02d/%s/%s", plot:GetAttribute("PlotIndex") or 0, key, pb.item.Name)
							chk(nameA .. " × " .. nameB, overlap(pa.box, pb.box))
						end
					end
				end
				perLab[key] += #interiorParts
				totalInteriorParts += #interiorParts

				-- 4. Ход створки двери: кольцевой сектор, который она описывает.
				if L.vault then
					local v = L.vault
					local rMid = v.doorZ - v.hingeZ
					local leafY0 = v.holeY - v.leafR
					local leafY1 = v.holeY + v.leafR
					for _, entry in ipairs(interiorParts) do
						local item = entry.item
						local group = item:GetAttribute("InteriorGroup")
						-- «door» едет вместе со створкой, «frame» стоит на оси вращения.
						if group ~= "door" and group ~= "frame" then
							local b = entry.box
							if b.y1 > leafY0 and b.y0 < leafY1 then
								local hit = sweepHit(b, v.leafX, v.hingeZ, rMid - v.leafR, rMid + v.leafR,
									math.rad(v.openAngle))
								checks += 1
							if hit then
								table.insert(problems, string.format(
									"Plot %02d/%s/%s: попадает в ход створки двери",
									plot:GetAttribute("PlotIndex") or 0, key, item.Name))
							end
						end
					end
				end

				-- 4б. Весь ход створки помещается в аннекс: знак угла
				-- открывания решает, уйдёт створка в аннекс (+) или в зал цеха (−).
				if L.vault then
					local spec = L.vault
					local box = doorSweepBox(spec)
					local wallT = P.WallThickness
					checks += 1
					if box.x0 < spec.annexX0 - EPS then
						table.insert(problems, string.format(
							"Plot %02d/%s: ход створки заходит в зал цеха (x=%.2f < %.2f) — угол открывания должен быть положительным",
							plot:GetAttribute("PlotIndex") or 0, key, box.x0, spec.annexX0))
					end
					if box.x1 > spec.annexX1 - wallT / 2 + EPS then
						table.insert(problems, string.format(
							"Plot %02d/%s: ход створки выходит за дальнюю стенку аннекса (x=%.2f)",
							plot:GetAttribute("PlotIndex") or 0, key, box.x1))
					end
					if box.z0 < spec.annexZ0 + wallT / 2 - EPS then
						table.insert(problems, string.format(
							"Plot %02d/%s: ход створки заходит за переднюю стену аннекса (z=%.2f)",
							plot:GetAttribute("PlotIndex") or 0, key, box.z0))
					end
					if box.z1 > spec.annexZ1 - wallT / 2 + EPS then
						table.insert(problems, string.format(
							"Plot %02d/%s: ход створки заходит за дальнюю стену аннекса (z=%.2f)",
							plot:GetAttribute("PlotIndex") or 0, key, box.z1))
					end
					-- Нижний край круглой створки уходит в плиту пола аннекса,
					-- но не ниже её нижней грани.
					if spec.holeY - spec.leafR < 0.5 - EPS then
						table.insert(problems, string.format(
							"Plot %02d/%s: створка проваливается под пол аннекса (y=%.2f)",
							plot:GetAttribute("PlotIndex") or 0, key, spec.holeY - spec.leafR))
					end
				end

				-- 4в. Аннекс-хранилище стоит внутри участка и не задевает
				-- дорожки. Проверяем фактически построенное крыло: его
				-- габариты переносим в координаты участка.
				if L.vault then
					local plotIndex = plot:GetAttribute("PlotIndex") or 1
					local plotFrame = config.Plots.frame(plotIndex)
					local limit = P.Size.X / 2 - P.BorderWidth
					local siteMinX, siteMaxX = math.huge, -math.huge
					local siteMinZ, siteMaxZ = math.huge, -math.huge
					local found = false
					for _, partName in ipairs(VAULT_SITE_PARTS) do
						local item = factory:FindFirstChild(partName)
						if item and item:IsA("BasePart") then
							found = true
							local b = partBox(factoryFrame, item)
							for _, cz in ipairs({ b.z0, b.z1 }) do
								for _, cx in ipairs({ b.x0, b.x1 }) do
									local p = plotFrame:ToObjectSpace(factoryFrame * CFrame.new(cx, 0, cz)).Position
									siteMinX = math.min(siteMinX, p.X)
									siteMaxX = math.max(siteMaxX, p.X)
									siteMinZ = math.min(siteMinZ, p.Z)
									siteMaxZ = math.max(siteMaxZ, p.Z)
								end
							end
						end
					end
					local label = string.format("Plot %02d/%s", plotIndex, key)
					if not found then
						table.insert(problems, label .. ": крыло-хранилище не собрано")
					else
						-- Крыло посажено по центру стены: проём — в середине,
						-- аннекс — симметричен относительно оси цеха.
						chk(label .. ": проём хранилища не в центре стены",
							math.abs(L.vault.doorZ))
						chk(label .. ": крыло хранилища не симметрично оси цеха",
							math.abs(L.vault.annexZ0 + L.vault.annexZ1))
						if siteMinX < -limit or siteMaxX > limit or siteMinZ < -limit or siteMaxZ > limit then
							table.insert(problems, string.format(
								"%s: аннекс хранилища вышел за отмостку участка (x %.1f..%.1f, z %.1f..%.1f)",
								label, siteMinX, siteMaxX, siteMinZ, siteMaxZ))
						end
						for _, path in P.Paths do
							local ox = math.min(siteMaxX, path.x1) - math.max(siteMinX, path.x0)
							local oz = math.min(siteMaxZ, path.z1) - math.max(siteMinZ, path.z0)
							if ox > EPS and oz > EPS then
								table.insert(problems, string.format(
									"%s: аннекс хранилища задевает дорожку %s (%.2f)", label, path.name, math.min(ox, oz)))
							end
						end
					end
					checks += 1
				end
			end

				-- 4г. v8.19: обод хранилища — ОДНА слитная CSG-рамка (кольцо).
				if L.vault then
					local CD = config.VaultDoor
					local collar = {}
					for _, item in factory:GetDescendants() do
						if item:IsA("BasePart") and item.Name == "VaultCollar" then
							table.insert(collar, item)
						end
					end
					checks += 1
					if #collar ~= 1 or CD.Frame.Segments ~= 1 then
						table.insert(problems, string.format(
							"Plot %02d/%s: обод хранилища — %d деталей (нужна 1 слитная CSG-рама)",
							plot:GetAttribute("PlotIndex") or 0, key, #collar))
					end
					if #collar == 1 then
						local seg = collar[1]
						local v = L.vault
						local b = partBox(factoryFrame, seg)
						local cy = (b.y0 + b.y1) / 2
						local cz = (b.z0 + b.z1) / 2
						local outD = (v.holeR + 1.35) * 2
						local sizeY, sizeZ = b.y1 - b.y0, b.z1 - b.z0
						checks += 1
						if math.abs(cy - v.holeY) > 0.2 or math.abs(cz - v.doorZ) > 0.2
							or math.abs(sizeY - outD) > 0.25 or math.abs(sizeZ - outD) > 0.25 then
							table.insert(problems, string.format(
								"Plot %02d/%s: слитная рама обода не совпадает с проёмом (центр %.2f/%.2f, размер %.2f×%.2f, ждём Ø%.2f)",
								plot:GetAttribute("PlotIndex") or 0, key, cy, cz, sizeY, sizeZ, outD))
						end
						checks += 1
						if seg.Material ~= Enum.Material.Metal then
							table.insert(problems, string.format("Plot %02d/%s: слитная рама обода не металлическая", plot:GetAttribute("PlotIndex") or 0, key))
						end
					end
				end
				-- 4г2. v6.2.4: бюджеты красоты (плинтус и свет) на цех.
				do
					local B = config.Beauty
					local trimN, lightN = 0, 0
					for _, item in factory:GetDescendants() do
						if item:IsA("BasePart") and item.Name:sub(1, 4) == "Trim" then trimN += 1 end
						if item:IsA("PointLight") and item:GetAttribute("LampLight") == true then lightN += 1 end
					end
					checks += 2
					if trimN > B.Trim.MaxPartsPerShop then
						table.insert(problems, string.format("Plot %02d/%s: плинтуса %d деталей (лимит %d)",
							plot:GetAttribute("PlotIndex") or 0, key, trimN, B.Trim.MaxPartsPerShop))
					end
					if lightN > B.Lights.MaxPerShop then
						table.insert(problems, string.format("Plot %02d/%s: точек света %d (лимит %d)",
							plot:GetAttribute("PlotIndex") or 0, key, lightN, B.Lights.MaxPerShop))
					end

					-- v6.2.5 legacy_ingot: остатки наследия BullionIngot_* —
					-- пург уже прошёл до аудита (ServerMain), но если что-то
					-- осталось (забытое место в шаблоне), это нарушение.
					local Lc = config.LegacyCleanup
					local legacyN = 0
					for _, item in factory:GetDescendants() do
						if (item:IsA("BasePart") or item:IsA("Model"))
							and type(item.Name) == "string"
							and string.find(item.Name, Lc.IngotNamePattern) then
							legacyN += 1
						end
					end
					checks += 1
					if legacyN > 0 then
						table.insert(problems, string.format("Plot %02d/%s: осталось старых слитков (BullionIngot) ×%d",
							plot:GetAttribute("PlotIndex") or 0, key, legacyN))
					end

					-- v6.2.5 deco_budget: декор-набор не должен превышать
					-- DecoKit.MaxPartsPerShop на цех.
					local Dk = config.InteriorStyle and config.InteriorStyle.DecoKit
					if Dk and Dk.Enabled then
						local decoN = 0
						for _, item in factory:GetDescendants() do
							if item:IsA("BasePart") and item:GetAttribute("Category") == "Deco" then
								decoN += 1
							end
						end
						checks += 1
						if decoN > Dk.MaxPartsPerShop then
							table.insert(problems, string.format("Plot %02d/%s: декор-набор %d деталей (лимит %d)",
								plot:GetAttribute("PlotIndex") or 0, key, decoN, Dk.MaxPartsPerShop))
						end
					end

					-- v6.3 makeover_budget: арт-декор не должен превышать
					-- Makeover.MaxPartsPerShop на цех.
					local Mkk = config.InteriorStyle and config.InteriorStyle.Makeover
					if Mkk and Mkk.Enabled then
						local mkN = 0
						for _, item in factory:GetDescendants() do
							if item:IsA("BasePart") and item:GetAttribute("Category") == "Makeover" then
								mkN += 1
							end
						end
						checks += 1
						if mkN > Mkk.MaxPartsPerShop then
							table.insert(problems, string.format("Plot %02d/%s: арт-декор %d деталей (лимит %d)",
								plot:GetAttribute("PlotIndex") or 0, key, mkN, Mkk.MaxPartsPerShop))
						end
					end

					-- v6.2.5: в жёлтом цеху ровно один конвейер и один пресс —
					-- дубли означали бы старую постройку рядом с новой.
					-- v7.1: конвейер убран из нового интерьера банка; проверка
					-- включается, только если лента/штамп снова появятся.
					if key == "Money" and (factory:FindFirstChild("ConveyorBelt") ~= nil or factory:FindFirstChild("PressHead") ~= nil) then
						local beltN, pressN = 0, 0
						for _, item in factory:GetDescendants() do
							if item:IsA("BasePart") and item.Name == "ConveyorBelt" then beltN += 1 end
							if item:IsA("BasePart") and item.Name == "PressHead" then pressN += 1 end
						end
						checks += 2
						if beltN ~= 1 then
							table.insert(problems, string.format("Plot %02d/Money: лента ConveyorBelt ×%d (должна быть ровно одна)",
								plot:GetAttribute("PlotIndex") or 0, beltN))
						end
						if pressN ~= 1 then
							table.insert(problems, string.format("Plot %02d/Money: штамп PressHead ×%d (должен быть ровно один)",
								plot:GetAttribute("PlotIndex") or 0, pressN))
						end
					end
				end

				-- 5. Площадки слотов: каждая деталь должна лежать в своей ячейке.
				for _, cell in cells do
					local slotModel = factory:FindFirstChild("Slots") and factory.Slots:FindFirstChild(string.format("PetSlot_%02d", cell.index))
					if slotModel and slotModel:IsA("Model") then
						for _, item in slotModel:GetDescendants() do
							if item:IsA("BasePart") then
								local b = partBox(factoryFrame, item)
								checks += 1
								if not contains(cell, b) then
									table.insert(problems, string.format("Plot %02d/%s: деталь слота %s выходит за свою ячейку", plot:GetAttribute("PlotIndex") or 0, key, item.Name))
								end
							end
						end
					else
						table.insert(problems, string.format("Plot %02d/%s: не найдено место слота %d", plot:GetAttribute("PlotIndex") or 0, key, cell.index))
					end
				end
			end
		end

		-- 6. Границы участка (v6.2.1): каждая деталь участка — статически
		--    и с учётом ореола клиентской анимации — обязана оставаться
		--    в боксе участка P.Size×P.Size. Забор/ворота стоят на границе:
		--    колпак FenceCap (1.6×1.6) выровнен с постом впритык к кромке,
		--    чтобы заборы соседних баз (Gap 0) соприкасались без нахлёста.
		--    Допуск Plots.AuditEpsilon (0.2) страхует вылет данных и анимации.
		do
			local plotIndex = plot:GetAttribute("PlotIndex") or 1
			local plotFrame = config.Plots.frame(plotIndex)
			local halfPlot = P.Size.X / 2
			local boundEPS = P.AuditEpsilon or 0.2
			for _, item in plot:GetDescendants() do
				if item:IsA("BasePart") then
					local b = partBox(plotFrame, item)
					plotBoundsChecks += 1
					local overX = math.max(math.abs(b.x0), math.abs(b.x1)) - halfPlot
					local overZ = math.max(math.abs(b.z0), math.abs(b.z1)) - halfPlot
					if overX > boundEPS or overZ > boundEPS then
						table.insert(problems, string.format(
							"Plot %02d/%s: деталь вылетает за участок по %s (%.2f студ.)",
							plotIndex, item.Name, if overX > overZ then "X" else "Z",
							math.max(overX, overZ)))
					end
					if b.y0 < -5 or b.y1 > 150 then
						table.insert(problems, string.format(
							"Plot %02d/%s: деталь вне карты по высоте (y %.1f..%.1f)",
							plotIndex, item.Name, b.y0, b.y1))
					end
					local kind = item:GetAttribute("MotionKind")
					if kind and kind ~= "blink" then
						local mb = motionBoxInFrame(item, plotFrame)
						plotBoundsChecks += 1
						local mox = math.max(math.abs(mb.x0), math.abs(mb.x1)) - halfPlot
						local moz = math.max(math.abs(mb.z0), math.abs(mb.z1)) - halfPlot
						if mox > boundEPS or moz > boundEPS then
							table.insert(problems, string.format(
								"Plot %02d/%s: ореол анимации [%s] вылетает за участок (%.2f студ.)",
								plotIndex, item.Name, kind, math.max(mox, moz)))
						end
						if mb.y0 < -5 or mb.y1 > 150 then
							table.insert(problems, string.format(
								"Plot %02d/%s: ореол анимации [%s] вне карты по высоте (y %.1f..%.1f)",
								plotIndex, item.Name, kind, mb.y0, mb.y1))
						end
					end
				end
			end
		end
	end

	if #problems == 0 then
		print(string.format(
			"[PlotBuilder] v6 interior audit: OK · %d проверок 3D AABB (из них границы участков и ореолы анимации: %d) · parts M/R/U=%d/%d/%d (всего %d) · %d пар внутри помеченных групп разрешены",
			checks, plotBoundsChecks, perLab.Money, perLab.Research, perLab.Upgrade, totalInteriorParts, intentionalPairs
		))
		return true
	end
	warn(string.format("[PlotBuilder] v6 interior audit: %d проблем из %d проверок · interior BasePart M/R/U=%d/%d/%d (всего %d) · %d составных пар разрешены:", #problems, checks, perLab.Money, perLab.Research, perLab.Upgrade, totalInteriorParts, intentionalPairs))
	for _, problem in problems do warn("   • " .. problem) end
	return false
end

-- ═══════════════════════════════════════════════════════════════
--  СБОРКА ОДНОГО ЦЕХА
-- ═══════════════════════════════════════════════════════════════
function PlotBuilder.buildLab(labFrame: CFrame, L, config, plotIndex: number): Model
	local m = MapBuilder.model(L.key .. "Lab", nil, Enum.ModelStreamingMode.Nonatomic)
	local accent, floorColor, wallTop, roofTop = buildShell(m, labFrame, L, config)

	-- Силуэт выбирается по КЛЮЧУ цеха, а не по строке silhouette:
	-- иначе все три фабрики уезжают в общий запасной вариант и остаются
	-- без своей крыши. Банк — двускатная кровля, лаборатория — купол,
	-- башня ДНК — неоновая башня.
	if L.key == "Money" then
		dressMoney(m, labFrame, L, config, accent, wallTop)
	elseif L.key == "Research" then
		dressResearch(m, labFrame, L, config, accent, roofTop)
	else
		dressUpgrade(m, labFrame, L, config, accent, roofTop)
	end

	buildEntrance(m, labFrame, L, config, accent, plotIndex)
	dressOutside(m, labFrame, L, config, accent, wallTop, roofTop)
	buildInterior(m, labFrame, L, config)
	buildDeco(m, labFrame, L, config)
	buildVault(m, labFrame, L, config)
	buildExterior(m, labFrame, L, config)
	buildMakeover(m, labFrame, L, config)

	-- 10 мест питомцев: 3 открыты сразу, следующее — «призрачная» плита
	-- с кристаллом-замком (её можно купить), остальные скрыты целиком.
	-- Состоянием мест управляет сервер (SlotService).
	local slots = MapBuilder.model("Slots", m)
	for i, cell in L.slots do
		-- v8.42: место-реактор (cell.reactor) строится без «призрачной» плиты и кристалла-замка
		local slotModel = MapBuilder.slot(labFrame * CFrame.new(cell.x, 0, cell.z), i, accent, floorColor, config, slots, L.key, cell.reactor == true)
		if slotModel and cell.reactor then
			-- v8.40: место 1 Башни ДНК — РЕАКТОР: клиент рисует питомца внутри колбы
			slotModel:SetAttribute("ReactorSlot", true)
		end
	end

	local frameReference = Instance.new("CFrameValue")
	frameReference.Name = "InteriorReferenceFrame"
	frameReference.Value = labFrame
	frameReference.Parent = m
	m:SetAttribute("LabKey", L.key)
	m:SetAttribute("PlotIndex", plotIndex)
	m:SetAttribute("Number", plotIndex)
	return m
end

-- ═══════════════════════════════════════════════════════════════
--  ТОТЕМ ВЛАДЕЛЬЦА
-- ═══════════════════════════════════════════════════════════════
local function addAnimalMark(parent: Instance, cf: CFrame, accent: Color3)
	local head = ball({
		pos = cf * CFrame.new(-5.2, 0, 0), size = Vector3.new(2.6, 1.85, 0.38),
		color = accent, material = Enum.Material.SmoothPlastic, name = "AnimalHead", parent = parent,
	})
	head.CanCollide = false
	for _, sx in { -1, 1 } do
		local ear = ball({
			pos = cf * CFrame.new(-5.2 + sx * 0.78, 1.05, 0), size = Vector3.new(0.78, 1.05, 0.35),
			color = darken(accent, 0.05), material = Enum.Material.SmoothPlastic, name = "AnimalEar", parent = parent,
		})
		ear.CanCollide = false
		local eye = ball({
			pos = cf * CFrame.new(-5.2 + sx * 0.46, 0.18, -0.24), size = Vector3.new(0.22, 0.22, 0.12),
			color = Color3.fromHex("#141826"), material = Enum.Material.SmoothPlastic, name = "AnimalEye", parent = parent,
		})
		eye.CanCollide = false
	end
	local nose = ball({
		pos = cf * CFrame.new(-5.2, -0.28, -0.27), size = Vector3.new(0.38, 0.24, 0.12),
		color = Color3.fromHex("#FFF5E5"), material = Enum.Material.SmoothPlastic, name = "AnimalNose", parent = parent,
	})
	nose.CanCollide = false
end

-- ═══════════════════════════════════════════════════════════════
--  v8.8 ТЕМАТИЧЕСКИЕ БАЗЫ: баннер у пульта и забор с воротами в
--  стиле питомца, в честь которого назван участок (8 образов).
--  Все детали — процедурные, в локальных осях тотема/участка.
-- ═══════════════════════════════════════════════════════════════
local PLOT_THEME_BY_NAME = {
	["Котик"] = "cat", ["Собачка"] = "dog", ["Попугай"] = "parrot", ["Рыбка"] = "fish",
	["Панда"] = "panda", ["Лисёнок"] = "fox", ["Кролик"] = "rabbit", ["Лягушка"] = "frog",
}

local PLOT_THEME_STYLE = {
	cat = {
		primary = Color3.fromHex("#FF6B6B"), secondary = Color3.fromHex("#FFF1E6"), glow = Color3.fromHex("#FFB3C6"),
		dark = Color3.fromHex("#3A2430"), panel = Color3.fromHex("#1A1622"), fence = Color3.fromHex("#FF8585"),
		post = Color3.fromHex("#C94F5A"), arch = Color3.fromHex("#FFD1DC"), emblem = Color3.fromHex("#2A1620"),
		frame = Color3.fromHex("#D9A85A"), extra = Color3.fromHex("#FF8FA3"),
	},
	dog = {
		primary = Color3.fromHex("#FFA45C"), secondary = Color3.fromHex("#FFE3C2"), glow = Color3.fromHex("#FFD08A"),
		dark = Color3.fromHex("#4A2E1E"), panel = Color3.fromHex("#1D1A16"), fence = Color3.fromHex("#FFB574"),
		post = Color3.fromHex("#B86A38"), arch = Color3.fromHex("#FFE3C2"), emblem = Color3.fromHex("#291B12"),
		frame = Color3.fromHex("#D9A85A"), extra = Color3.fromHex("#FF8FA3"),
	},
	parrot = {
		primary = Color3.fromHex("#FFD93D"), secondary = Color3.fromHex("#2EC4B6"), glow = Color3.fromHex("#59E0D0"),
		dark = Color3.fromHex("#1F3B2E"), panel = Color3.fromHex("#12202A"), fence = Color3.fromHex("#FFE066"),
		post = Color3.fromHex("#2A8F86"), arch = Color3.fromHex("#2EC4B6"), emblem = Color3.fromHex("#132A22"),
		frame = Color3.fromHex("#E8B94C"), extra = Color3.fromHex("#FF595E"), extra2 = Color3.fromHex("#3A86FF"), extra3 = Color3.fromHex("#B15CFF"),
	},
	fish = {
		primary = Color3.fromHex("#4CC9F0"), secondary = Color3.fromHex("#D6F6FF"), glow = Color3.fromHex("#8BE9FF"),
		dark = Color3.fromHex("#0B3C5D"), panel = Color3.fromHex("#0C2030"), fence = Color3.fromHex("#63D2F2"),
		post = Color3.fromHex("#1C7FA8"), arch = Color3.fromHex("#7FE3D2"), emblem = Color3.fromHex("#08202E"),
		frame = Color3.fromHex("#8FD9EA"), extra = Color3.fromHex("#B8F2FF"),
	},
	panda = {
		primary = Color3.fromHex("#F2F4F7"), secondary = Color3.fromHex("#22262E"), glow = Color3.fromHex("#B8C2CE"),
		dark = Color3.fromHex("#191C22"), panel = Color3.fromHex("#111419"), fence = Color3.fromHex("#E9ECF2"),
		post = Color3.fromHex("#2A2F38"), arch = Color3.fromHex("#22262E"), emblem = Color3.fromHex("#12151B"),
		frame = Color3.fromHex("#D7DCE4"), extra = Color3.fromHex("#6BCB77"),
	},
	fox = {
		primary = Color3.fromHex("#FF8A3D"), secondary = Color3.fromHex("#FFF0D6"), glow = Color3.fromHex("#FFB067"),
		dark = Color3.fromHex("#4A2A18"), panel = Color3.fromHex("#1E1820"), fence = Color3.fromHex("#FF9D5C"),
		post = Color3.fromHex("#B5551E"), arch = Color3.fromHex("#FFF0D6"), emblem = Color3.fromHex("#27150D"),
		frame = Color3.fromHex("#D9A85A"), extra = Color3.fromHex("#6BBF59"),
	},
	rabbit = {
		primary = Color3.fromHex("#FFB3D9"), secondary = Color3.fromHex("#FFFFFF"), glow = Color3.fromHex("#FFD9EC"),
		dark = Color3.fromHex("#4A2A3A"), panel = Color3.fromHex("#1C1826"), fence = Color3.fromHex("#FFC4E1"),
		post = Color3.fromHex("#C46B99"), arch = Color3.fromHex("#FFFFFF"), emblem = Color3.fromHex("#2A1B26"),
		frame = Color3.fromHex("#E6C3D5"), extra = Color3.fromHex("#FF9F43"), extra2 = Color3.fromHex("#6BD968"),
	},
	frog = {
		primary = Color3.fromHex("#6BD968"), secondary = Color3.fromHex("#D8FFB0"), glow = Color3.fromHex("#8CF07A"),
		dark = Color3.fromHex("#1F4D2B"), panel = Color3.fromHex("#10211A"), fence = Color3.fromHex("#7ADB76"),
		post = Color3.fromHex("#2F8A4A"), arch = Color3.fromHex("#D8FFB0"), emblem = Color3.fromHex("#10281A"),
		frame = Color3.fromHex("#8FBF7A"), extra = Color3.fromHex("#4CC9F0"), extra2 = Color3.fromHex("#FF8FB1"),
	},
}

local function rotZ(deg: number): CFrame
	return CFrame.Angles(0, 0, math.rad(deg))
end

local function plotTheme(accent)
	local key = PLOT_THEME_BY_NAME[accent.name] or "cat"
	local s = PLOT_THEME_STYLE[key]
	return {
		key = key, primary = s.primary, secondary = s.secondary, glow = s.glow, dark = s.dark,
		panel = s.panel, fence = s.fence, post = s.post, arch = s.arch, emblem = s.emblem,
		frame = s.frame, extra = s.extra, extra2 = s.extra2, extra3 = s.extra3,
	}
end

local function themeKit(cf: CFrame, parent: Instance)
	local k = { cf = cf, parent = parent }
	function k.box(name, x, y, z, sx, sy, sz, color, material, opts)
		opts = opts or {}
		local c = cf * CFrame.new(x, y, z)
		if opts.rot then c = c * opts.rot end
		local p = part({
			pos = c, size = Vector3.new(sx, sy, sz), color = color,
			material = material or Enum.Material.SmoothPlastic, name = name,
			shadow = opts.shadow ~= false, transparency = opts.transparency or 0,
			collide = opts.collide == true, parent = parent,
		})
		if opts.pulse then
			MapBuilder.tag(p, "Pulse")
			p:SetAttribute("PulseAmount", opts.pulse)
		end
		return p
	end
	function k.ball(name, x, y, z, sx, sy, sz, color, material, opts)
		opts = opts or {}
		local c = cf * CFrame.new(x, y, z)
		if opts.rot then c = c * opts.rot end
		local p = ball({
			pos = c, size = Vector3.new(sx, sy, sz), color = color,
			material = material or Enum.Material.SmoothPlastic, name = name, parent = parent,
		})
		p.CanCollide = false
		p.CastShadow = opts.shadow ~= false
		p.Transparency = opts.transparency or 0
		return p
	end
	function k.cyl(name, x, y, z, diameter, height, color, material, opts)
		opts = opts or {}
		local c = cf * CFrame.new(x, y, z)
		if opts.rot then c = c * opts.rot end
		local p = cyl({
			pos = c, axis = opts.axis or "Y", diameter = diameter, height = height,
			color = color, material = material or Enum.Material.SmoothPlastic,
			name = name, parent = parent,
		})
		p.CanCollide = false
		p.CastShadow = opts.shadow ~= false
		p.Transparency = opts.transparency or 0
		return p
	end
	function k.orb(name, x, y, z, diameter, color, material, opts)
		return k.ball(name, x, y, z, diameter, diameter, diameter, color, material, opts)
	end
	function k.beam(name, x1, y1, z1, x2, y2, z2, w, h, color, material, opts)
		opts = opts or {}
		local p = MapBuilder.beam(cf * Vector3.new(x1, y1, z1), cf * Vector3.new(x2, y2, z2), w, h, {
			color = color, material = material or Enum.Material.SmoothPlastic,
			name = name, shadow = opts.shadow ~= false, parent = parent,
		})
		p.CanCollide = false
		return p
	end
	return k
end

-- Мелкие тематические иконки в GUI баннера (только Frames, без BasePart).
local function decorateBannerFace(gui: Instance, theme, accent)
	local key = theme.key
	local function dot(x, y, px, color, transparency, rot)
		local f = Instance.new("Frame")
		f.AnchorPoint = Vector2.new(0.5, 0.5)
		f.Position = UDim2.fromScale(x, y)
		f.Size = UDim2.new(0, px, 0, px)
		f.BackgroundColor3 = color
		f.BackgroundTransparency = transparency or 0
		f.BorderSizePixel = 0
		if rot then f.Rotation = rot end
		f.Parent = gui
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(1, 0)
		c.Parent = f
		return f
	end
	local function gem(x, y, px, color, transparency, rot)
		dot(x, y, px, color, transparency, rot or 45)
	end
	if key == "cat" or key == "dog" then
		local col = if key == "cat" then theme.glow else theme.primary
		for _, sx in { -1, 1 } do
			local bx = 0.5 + sx * 0.385
			dot(bx, 0.885, 12, col, 0.05)
			dot(bx - 0.014, 0.835, 6, col, 0.05)
			dot(bx, 0.82, 6, col, 0.05)
			dot(bx + 0.014, 0.835, 6, col, 0.05)
		end
	elseif key == "parrot" then
		local cols = { theme.extra, theme.primary, theme.secondary, theme.extra2 }
		for _, sx in { -1, 1 } do
			for i = 1, 2 do
				gem(0.5 + sx * (0.365 + i * 0.022), 0.87 - i * 0.032, 12, cols[((i + (if sx > 0 then 1 else 0)) % #cols) + 1], 0.05, 45 * sx)
			end
		end
	elseif key == "fish" then
		for _, sx in { -1, 1 } do
			for i, spec in { { 0.36, 0.875, 14 }, { 0.405, 0.80, 8 } } do
				local b = dot(0.5 + sx * spec[1], spec[2], spec[3], theme.secondary, 0.55)
				local st = Instance.new("UIStroke")
				st.Color = theme.glow
				st.Thickness = 2
				st.Transparency = 0.15
				st.Parent = b
			end
		end
	elseif key == "panda" then
		for _, sx in { -1, 1 } do
			dot(0.5 + sx * 0.39, 0.88, 16, theme.secondary, 0.05)
			dot(0.5 + sx * 0.37, 0.87, 6, theme.primary, 0)
			dot(0.5 + sx * 0.44, 0.80, 8, theme.extra, 0.05)
		end
	elseif key == "fox" then
		for _, sx in { -1, 1 } do
			gem(0.5 + sx * 0.39, 0.87, 15, if sx < 0 then theme.extra else theme.primary, 0.05, 45)
			dot(0.5 + sx * 0.425, 0.805, 7, theme.secondary, 0.05)
		end
	elseif key == "rabbit" then
		for _, sx in { -1, 1 } do
			local bx, by = 0.5 + sx * 0.39, 0.865
			dot(bx, by - 0.032, 9, theme.secondary, 0.02)
			dot(bx, by + 0.032, 9, theme.secondary, 0.02)
			dot(bx - 0.022, by, 9, theme.secondary, 0.02)
			dot(bx + 0.022, by, 9, theme.secondary, 0.02)
			dot(bx, by, 7, theme.extra, 0)
		end
	elseif key == "frog" then
		for _, sx in { -1, 1 } do
			dot(0.5 + sx * 0.39, 0.875, 18, theme.secondary, 0.05)
			dot(0.5 + sx * 0.415, 0.805, 8, theme.extra2, 0.05)
			local b = dot(0.5 + sx * 0.355, 0.81, 7, theme.extra, 0.45)
			local st = Instance.new("UIStroke")
			st.Color = theme.extra
			st.Thickness = 1.5
			st.Transparency = 0.2
			st.Parent = b
		end
	end
end

-- Текстовая часть баннера ворот: животное слева (на лицевой стороне),
-- поэтому на Front текст сдвинут вправо, а на Back — влево.
local function gateBannerText(prt: BasePart, text: string, color: Color3)
	local function face(normal: Enum.NormalId, xPos: number, labelName: string)
		local gui = Instance.new("SurfaceGui")
		gui.Name = labelName .. "Gui"
		gui.Face = normal
		gui.CanvasSize = Vector2.new(1024, 200)
		gui.LightInfluence = 0
		gui.Parent = prt
		local label = Instance.new("TextLabel")
		label.Name = labelName
		label.Position = UDim2.fromScale(xPos, 0.08)
		label.Size = UDim2.fromScale(0.755, 0.84)
		label.BackgroundTransparency = 1
		label.Font = Enum.Font.FredokaOne
		label.TextScaled = true
		label.TextWrapped = true
		label.TextColor3 = color
		label.TextStrokeColor3 = Color3.fromHex("#050912")
		label.TextStrokeTransparency = 0.22
		label.Text = text
		label.Parent = gui
	end
	face(Enum.NormalId.Front, 0.215, "EmblemText")
	face(Enum.NormalId.Back, 0.03, "EmblemText")
end

-- Тематические украшения баннера у пульта (в локальных осях тотема = plotFrame).
-- v8.9: по центру выглядывает мордочка питомца, по краям на перекладине лежат
-- шарообразные лапки (основная подушечка + три пальца-шарика).
local function buildBannerTheme(theme, plotFrame, m, accent, brass, brassHi)
	local k = themeKit(plotFrame, m)
	local key = theme.key
	local C, S, G, D = theme.primary, theme.secondary, theme.glow, theme.dark
	local R45 = CFrame.Angles(0, 0, math.rad(45))
	local function paws(padC, toeC)
		for _, sx in { -1, 1 } do
			local px = sx * 5.2
			k.orb("BannerPawPad", px, 14.18, -3.05, 1.05, padC)
			k.orb("BannerPawToe", px - 0.38, 14.56, -3.14, 0.46, toeC)
			k.orb("BannerPawToe", px, 14.7, -3.18, 0.5, toeC)
			k.orb("BannerPawToe", px + 0.38, 14.56, -3.14, 0.46, toeC)
		end
	end
	if key == "cat" then
		paws(C, C)
		for _, sx in { -1, 1 } do
			for _, sy in { -1, 1 } do
				k.beam("BannerCatWhisker", sx * 6.80, 11.25 + sy * 0.38, -3.05, sx * 9.35, 11.25 + sy * 0.74, -3.05, 0.085, 0.085, S, Enum.Material.Metal)
			end
		end
		k.cyl("BannerCatFace", 0, 14.78, -3.05, 1.9, 0.62, C, Enum.Material.SmoothPlastic, { axis = "Z" })
		for _, sx in { -1, 1 } do
			k.box("BannerCatEar", sx * 0.68, 15.36, -3.05, 0.68, 0.68, 0.7, C, nil, { rot = R45 })
			k.box("BannerCatEarIn", sx * 0.68, 15.36, -3.05, 0.34, 0.34, 0.76, G, Enum.Material.Neon, { rot = R45 })
			k.orb("BannerCatEye", sx * 0.46, 14.86, -3.4, 0.26, Color3.fromHex("#F6FFF9"), Enum.Material.Neon)
		end
		k.orb("BannerCatNose", 0, 14.6, -3.42, 0.24, G)
	elseif key == "dog" then
		paws(C, S)
		for _, sx in { -1, 1 } do
			k.orb("BannerDogEar", sx * 1.05, 14.72, -3.05, 1.05, Color3.fromHex("#C96A34"))
			k.orb("BannerDogEye", sx * 0.55, 14.82, -3.38, 0.26, Color3.fromHex("#1A1410"))
			k.cyl("BannerDogTag", sx * 5.9, 7.95, -3.06, 1.0, 0.7, brassHi, Enum.Material.Metal, { axis = "Z" })
		end
		k.cyl("BannerDogFace", 0, 14.68, -3.05, 1.95, 0.66, C, Enum.Material.SmoothPlastic, { axis = "Z" })
		k.orb("BannerDogMuzzle", 0, 14.3, -3.36, 0.85, S)
		k.orb("BannerDogNose", 0, 14.38, -3.72, 0.36, D)
		k.box("BannerDogTongue", 0, 13.98, -3.72, 0.32, 0.48, 0.16, theme.extra)
	elseif key == "parrot" then
		-- v8.9.3: попугай-какаду: высокий хохолок из 5 перьев, белые щёки с оранжевыми
		-- пятнами, крупные глаза и загнутый клюв (надклювье + крючок + подклювье) с восковицей.
		paws(C, theme.extra2)
		local beak = Color3.fromHex("#FF9F1C")
		local beakDark = Color3.fromHex("#C56A12")
		k.orb("BannerParrotHead", 0, 14.72, -3.05, 2.0, C)
		local crest = {
			{ -0.8, 1.10, theme.extra3 }, { -0.4, 1.38, theme.extra2 }, { 0, 1.55, theme.extra },
			{ 0.4, 1.38, theme.extra2 }, { 0.8, 1.10, theme.extra3 },
		}
		for _, f in crest do
			k.box("BannerParrotCrest", math.sin(f[1]) * 0.68, 15.62 + math.cos(f[1]) * 0.26 + (f[2] - 1.10) * 0.32, -3.05, 0.44, f[2], 0.44, f[3], nil, { rot = rotZ(-math.deg(f[1])) })
		end
		for _, sx in { -1, 1 } do
			k.orb("BannerParrotCheek", sx * 0.68, 14.52, -3.62, 0.8, Color3.fromHex("#FFF6E0"))
			k.orb("BannerParrotSpot", sx * 0.76, 14.4, -3.97, 0.36, Color3.fromHex("#FF7A3D"))
			k.orb("BannerParrotEye", sx * 0.48, 14.98, -3.80, 0.5, Color3.fromHex("#FFFDF2"), Enum.Material.Neon)
			k.orb("BannerParrotPupil", sx * 0.48, 14.98, -3.98, 0.26, Color3.fromHex("#1A1410"))
		end
		k.box("BannerParrotBeakTop", 0, 14.58, -3.98, 0.86, 0.62, 0.66, beak)
		k.box("BannerParrotBeakHook", 0, 14.16, -4.0, 0.62, 0.62, 0.58, beak, nil, { rot = R45 })
		k.box("BannerParrotBeakLow", 0, 13.86, -3.86, 0.48, 0.26, 0.44, beakDark)
		k.orb("BannerParrotCere", 0, 15.0, -3.95, 0.34, Color3.fromHex("#FFE8A3"))
	elseif key == "fish" then
		-- v8.9.3: у рыбки нет лапок — на баннере только сама рыбка с пузырями.
		k.orb("BannerFishBody", 0, 14.85, -3.05, 1.8, C)
		k.orb("BannerFishBody", 0.85, 14.85, -3.05, 1.3, C)
		k.orb("BannerFishBody", -0.75, 14.85, -3.05, 1.25, C)
		k.box("BannerFishTailU", -1.75, 15.22, -3.05, 0.85, 0.85, 0.6, S, nil, { rot = rotZ(30) })
		k.box("BannerFishTailD", -1.75, 14.48, -3.05, 0.85, 0.85, 0.6, S, nil, { rot = rotZ(-30) })
		k.box("BannerFishFin", 0.05, 15.8, -3.05, 0.76, 0.76, 0.6, G, Enum.Material.Neon, { rot = R45 })
		for _, sx in { -1, 1 } do
			k.orb("BannerFishEye", 0.8 + sx * 0.27, 15.12, -3.62, 0.34, Color3.fromHex("#F4FEFF"), Enum.Material.Neon)
			k.orb("BannerFishPupil", 0.8 + sx * 0.27, 15.12, -3.8, 0.17, Color3.fromHex("#0A1A24"))
		end
		k.box("BannerFishMouth", 0.95, 14.62, -3.67, 0.3, 0.14, 0.14, Color3.fromHex("#0A1A24"))
		for _, b in { { 1.95, 15.65, 0.5 }, { 2.45, 16.35, 0.36 } } do
			k.orb("BannerFishBubble", b[1], b[2], -3.05, b[3], theme.extra, Enum.Material.Glass, { transparency = 0.15 })
		end
	elseif key == "panda" then
		-- v8.9.2: у баннера пульта только морда и лапки — без парящих бамбуковых стеблей
		-- (бамбук остался у столбов и панелей ворот/забора в buildGateTheme).
		paws(S, S)
		k.cyl("BannerPandaFace", 0, 14.72, -3.05, 1.95, 0.66, C, Enum.Material.SmoothPlastic, { axis = "Z" })
		for _, sx in { -1, 1 } do
			k.orb("BannerPandaEar", sx * 0.72, 15.34, -3.05, 0.72, S)
			k.box("BannerPandaPatch", sx * 0.42, 14.7, -3.4, 0.38, 0.52, 0.2, S, nil, { rot = rotZ(-sx * 18) })
			k.orb("BannerPandaEye", sx * 0.42, 14.72, -3.56, 0.18, C, Enum.Material.Neon)
		end
		k.orb("BannerPandaNose", 0, 14.36, -3.45, 0.24, S)
	elseif key == "fox" then
		paws(C, S)
		for _, t in { { 7.55, 9.15, 1.3, C }, { 8.25, 10.1, 1.55, C }, { 8.65, 11.25, 1.5, C }, { 8.6, 12.4, 1.25, C }, { 8.3, 13.4, 0.95, S } } do
			k.orb("BannerFoxTail", t[1], t[2], -3.05, t[3], t[4])
		end
		k.cyl("BannerFoxFace", 0, 14.7, -3.05, 1.95, 0.66, C, Enum.Material.SmoothPlastic, { axis = "Z" })
		for _, sx in { -1, 1 } do
			k.box("BannerFoxEar", sx * 0.74, 15.38, -3.05, 1.2, 1.2, 0.72, C, nil, { rot = R45 })
			k.box("BannerFoxEarIn", sx * 0.74, 15.38, -3.05, 0.62, 0.62, 0.78, S, nil, { rot = R45 })
			k.orb("BannerFoxCheek", sx * 0.52, 14.26, -3.34, 0.72, S)
			k.orb("BannerFoxEye", sx * 0.52, 14.8, -3.36, 0.26, Color3.fromHex("#1A0F09"))
		end
		k.orb("BannerFoxNose", 0, 14.3, -3.6, 0.32, Color3.fromHex("#2B1710"))
	elseif key == "rabbit" then
		paws(C, S)
		for _, t in { { 7.85, 9.35, 1.15, S }, { 8.4, 10.2, 0.95, S }, { 7.72, 10.85, 0.8, S } } do
			k.orb("BannerRabbitTail", t[1], t[2], -3.05, t[3], t[4])
		end
		for _, sx in { -1, 1 } do
			k.box("BannerRabbitCarrot", sx * 6.0, 7.6, -3.05, 0.95, 0.95, 0.56, theme.extra, nil, { rot = R45 })
			k.orb("BannerRabbitCarrotTop", sx * 6.0, 8.42, -3.3, 0.55, theme.extra2)
		end
		k.cyl("BannerRabbitFace", 0, 14.85, -3.05, 1.95, 0.66, Color3.fromHex("#FFF4FA"), Enum.Material.SmoothPlastic, { axis = "Z" })
		for _, sx in { -1, 1 } do
			k.box("BannerRabbitEar", sx * 0.58, 16.25, -3.05, 0.72, 1.7, 0.52, C, nil, { rot = rotZ(sx * 6) })
			k.box("BannerRabbitEarIn", sx * 0.58, 16.25, -3.05, 0.38, 1.2, 0.58, S, nil, { rot = rotZ(sx * 6) })
			k.orb("BannerRabbitEye", sx * 0.56, 14.96, -3.36, 0.26, Color3.fromHex("#3A1E2E"))
			k.orb("BannerRabbitCheek", sx * 0.86, 14.64, -3.34, 0.36, Color3.fromHex("#FF9AC2"))
		end
		k.orb("BannerRabbitNose", 0, 14.68, -3.42, 0.3, Color3.fromHex("#FF7DAE"))
	elseif key == "frog" then
		paws(C, S)
		for _, sx in { -1, 1 } do
			k.cyl("BannerFrogPad", sx * 5.9, 7.85, -3.3, 2.0, 0.2, S, Enum.Material.SmoothPlastic, { axis = "Z" })
			k.orb("BannerFrogLotus", sx * 5.9, 8.05, -3.5, 0.55, theme.extra2)
		end
		k.cyl("BannerFrogFace", 0, 14.6, -3.05, 1.95, 0.66, C, Enum.Material.SmoothPlastic, { axis = "Z" })
		for _, sx in { -1, 1 } do
			k.orb("BannerFrogDome", sx * 0.6, 15.25, -3.05, 0.95, C)
			k.orb("BannerFrogEye", sx * 0.6, 15.3, -3.3, 0.66, S)
			k.orb("BannerFrogPupil", sx * 0.6, 15.32, -3.56, 0.32, Color3.fromHex("#102016"))
		end
		k.beam("BannerFrogSmile", -0.65, 14.35, -3.36, 0, 14.2, -3.4, 0.16, 0.16, D)
		k.beam("BannerFrogSmile", 0, 14.2, -3.4, 0.65, 14.35, -3.36, 0.16, 0.16, D)
		k.orb("BannerFrogNostril", -0.18, 14.62, -3.4, 0.14, D)
		k.orb("BannerFrogNostril", 0.18, 14.62, -3.4, 0.14, D)
	end
end

-- Тематические ворота и забор: животное-покровитель — НА баннере ворот
-- (слева от текста), рама баннера, тематические фризы, столбы и навершия.
local function buildGateTheme(theme, frame, model, accent)
	local k = themeKit(frame, model)
	local key = theme.key
	local C, S, G, D = theme.primary, theme.secondary, theme.glow, theme.dark
	local gateZ = -63.5
	local R45 = CFrame.Angles(0, 0, math.rad(45))
	-- Рама баннера ворот (сквозная, видна с обеих сторон).
	-- v8.24: рама прилегает к доске (GateEmblem 19.8×3.9×0.5, z −63.90…−63.40)
	-- без нахлёста: верх/низ — к её торцам (y 12.55 / 8.65), боковины — к бокам
	-- (x ±9.90); задняя грань рамы (z −63.23) вплотную к передней грани арки.
	local railC = theme.frame
	k.box("GateBannerRailTop", 0, 12.72, -63.65, 20.48, 0.34, 0.84, railC, Enum.Material.Metal)
	k.box("GateBannerRailBottom", 0, 8.48, -63.65, 20.48, 0.34, 0.84, railC, Enum.Material.Metal)
	for _, sx in { -1, 1 } do
		k.box("GateBannerRailSide", sx * 10.07, 10.6, -63.65, 0.34, 3.90, 0.84, railC, Enum.Material.Metal)
	end
	-- Животное на баннере: локальный набор в его зоне слева (физический +X).
	-- v8.24: барельеф целиком перед доской (задняя грань каждой детали не
	-- заходит за лицевую грань доски z = −63.90) и в габарите участка;
	-- parrot и rabbit слегка опущены, чтобы гребень/уши не задевали верхнюю
	-- планку рамы (y 12.55). back — макс. выступ деталей барельефа за центр.
	local RELIEF = {
		cat = { back = 0.45, dy = 0 }, dog = { back = 0.445, dy = 0 }, parrot = { back = 0.40, dy = -0.10 },
		fish = { back = 0.40, dy = 0 }, panda = { back = 0.425, dy = 0 }, fox = { back = 0.44, dy = 0 },
		rabbit = { back = 0.40, dy = -0.06 }, frog = { back = 0.425, dy = 0 },
	}
	local rel = RELIEF[key] or RELIEF.cat
	local ak = themeKit(frame * CFrame.new(7.75, 10.6 + rel.dy, -63.90 - rel.back), model)
	local function cornerBall(color)
		for _, sx in { -1, 1 } do
			for _, sz in { -1, 1 } do
				k.orb("FenceFinial", sx * 64.2, 5.72, sz * 64.2, 0.9, color)
			end
		end
	end
	if key == "cat" then
		ak.cyl("GateBannerCatHead", 0, 0, 0, 2.5, 0.8, C, Enum.Material.SmoothPlastic, { axis = "Z" })
		for _, sx in { -1, 1 } do
			ak.box("GateBannerCatEar", sx * 0.82, 0.95, 0, 0.98, 0.98, 0.84, C, nil, { rot = R45 })
			ak.box("GateBannerCatEarIn", sx * 0.82, 0.95, 0, 0.5, 0.5, 0.9, G, Enum.Material.Neon, { rot = R45 })
			ak.orb("GateBannerCatEye", sx * 0.55, 0.06, -0.38, 0.38, Color3.fromHex("#F4FFFB"), Enum.Material.Neon)
			-- v8.24: ромб стоит на колпаке столба (y 7.74), перед аркой (z −63.23)
			k.box("GateCatPostEar", sx * 11.33, 8.59, -63.63, 1.2, 1.2, 0.8, C, nil, { rot = R45 })
			local px = sx * 30.5
			-- v8.24: лапка — накладка 0.12 на лицевой грани панели (не внутри неё),
			-- подушечка и пальцы соприкасаются, но не пересекаются
			k.box("GatePawPad", px, 2.62, -65.06, 1.15, 0.9, 0.12, C)
			k.box("GatePawToe", px - 0.58, 3.28, -65.06, 0.46, 0.42, 0.12, C)
			k.box("GatePawToe", px, 3.29, -65.06, 0.48, 0.44, 0.12, C)
			k.box("GatePawToe", px + 0.58, 3.28, -65.06, 0.46, 0.42, 0.12, C)
		end
		ak.orb("GateBannerCatNose", 0, -0.28, -0.42, 0.3, G)
		cornerBall(C)
	elseif key == "dog" then
		ak.cyl("GateBannerDogHead", 0, 0, 0, 2.5, 0.8, C, Enum.Material.SmoothPlastic, { axis = "Z" })
		for _, sx in { -1, 1 } do
			ak.orb("GateBannerDogEar", sx * 1.22, 0.18, 0.0, 0.85, Color3.fromHex("#B86A38"))
			ak.orb("GateBannerDogEar", sx * 1.42, -0.5, 0.0, 0.75, Color3.fromHex("#B86A38"))
			ak.orb("GateBannerDogEye", sx * 0.6, 0.22, -0.4, 0.3, Color3.fromHex("#1A1410"))
			-- v8.24: шарик стоит на колпаке столба (7.74 + 0.475), перед аркой
			k.orb("GateDogPostOrb", sx * 11.33, 8.215, -63.705, 0.95, S)
			local px = sx * 30.5
			-- v8.24: косточка-накладка 0.12 на панели; стержень 1.08 впритык к
			-- четырём концам-шарикам (без нахлёста), концы касаются друг друга
			k.box("GateDogBone", px, 2.85, -65.06, 1.08, 0.34, 0.12, S)
			for _, dx in { -0.78, 0.78 } do
				for _, dy in { -0.22, 0.22 } do
					k.box("GateDogBoneEnd", px + dx, 2.85 + dy, -65.06, 0.48, 0.44, 0.12, S)
				end
			end
		end
		ak.orb("GateBannerDogMuzzle", 0, -0.35, -0.32, 0.9, S)
		ak.orb("GateBannerDogNose", 0, -0.28, -0.62, 0.4, D)
		ak.box("GateBannerDogTongue", 0, -0.95, -0.46, 0.34, 0.56, 0.18, theme.extra)
		cornerBall(S)
	elseif key == "parrot" then
		-- v8.9.3: попугай-какаду и на баннере ворот: хохолок из 5 перьев, белые щёки
		-- с оранжевыми пятнами, крупные глаза, загнутый клюв с восковицей.
		-- v8.24: голова — плоский диск (ось Z, как у остальных зверей) вместо шара,
		-- который пробивал доску насквозь; детали лица прижаты к лицевой грани
		-- диска и не выходят за габарит участка (z ≥ −65.20).
		local beak = Color3.fromHex("#FF9F1C")
		local beakDark = Color3.fromHex("#C56A12")
		ak.cyl("GateBannerParrotHead", 0, 0, 0, 2.2, 0.8, C, Enum.Material.SmoothPlastic, { axis = "Z" })
		local crest = {
			{ -0.8, 0.95, theme.extra3 }, { -0.4, 1.15, theme.extra2 }, { 0, 1.25, theme.extra },
			{ 0.4, 1.15, theme.extra2 }, { 0.8, 0.95, theme.extra3 },
		}
		for _, f in crest do
			ak.box("GateBannerParrotCrest", math.sin(f[1]) * 0.66, 1.08 + math.cos(f[1]) * 0.24 + (f[2] - 0.95) * 0.28, 0, 0.42, f[2], 0.42, f[3], nil, { rot = rotZ(-math.deg(f[1])) })
		end
		for _, sx in { -1, 1 } do
			ak.orb("GateBannerParrotCheek", sx * 0.68, -0.28, -0.50, 0.78, Color3.fromHex("#FFF6E0"))
			ak.orb("GateBannerParrotSpot", sx * 0.78, -0.4, -0.70, 0.36, Color3.fromHex("#FF7A3D"))
			ak.orb("GateBannerParrotEye", sx * 0.55, 0.25, -0.64, 0.5, Color3.fromHex("#FFFDF2"), Enum.Material.Neon)
			ak.orb("GateBannerParrotPupil", sx * 0.55, 0.25, -0.77, 0.24, Color3.fromHex("#1A1410"))
			-- v8.24: перья на колпаках столбов — стоят на колпаке (низ 7.74), перед
			-- аркой (z ≤ −63.23) и не пересекаются друг с другом (x 11.33 и 12.2)
			k.box("GateParrotPostFeather", sx * 11.33, 8.625, -63.455, 0.5, 1.7, 0.45, if sx < 0 then theme.extra else theme.extra2, nil, { rot = rotZ(sx * 18) })
			k.box("GateParrotPostFeather2", sx * 12.2, 8.382, -63.44, 0.42, 1.35, 0.42, S, nil, { rot = rotZ(sx * 42) })
			local px = sx * 30.5
			-- v8.24: два пера-накладки 0.12 на панели: параллельны и соприкасаются боками
			k.box("GateParrotPlaque", px, 2.9, -65.06, 0.62, 2.1, 0.12, if sx < 0 then theme.extra else theme.extra2, nil, { rot = rotZ(sx * 24) })
			k.box("GateParrotPlaque2", px + sx * 0.624, 2.9, -65.06, 0.52, 1.75, 0.12, if sx < 0 then S else theme.extra3, nil, { rot = rotZ(sx * 24) })
		end
		ak.box("GateBannerParrotBeakTop", 0, -0.18, -0.56, 0.86, 0.66, 0.66, beak)
		ak.box("GateBannerParrotBeakHook", 0, -0.6, -0.60, 0.62, 0.62, 0.58, beak, nil, { rot = R45 })
		ak.box("GateBannerParrotBeakLow", 0, -0.84, -0.62, 0.48, 0.28, 0.46, beakDark)
		ak.orb("GateBannerParrotCere", 0, 0.2, -0.72, 0.34, Color3.fromHex("#FFE8A3"))
		cornerBall(C)
	elseif key == "fish" then
		-- v8.24: тело — плоские диски (ось Z) вместо шаров: не пробивают доску насквозь
		ak.cyl("GateBannerFishBody", 0, 0, 0, 1.85, 0.8, C, Enum.Material.SmoothPlastic, { axis = "Z" })
		ak.cyl("GateBannerFishBody", 0.72, 0, 0, 1.3, 0.7, C, Enum.Material.SmoothPlastic, { axis = "Z" })
		ak.cyl("GateBannerFishBody", -0.6, 0, 0, 1.2, 0.7, C, Enum.Material.SmoothPlastic, { axis = "Z" })
		ak.box("GateBannerFishTailU", -1.32, 0.42, 0, 0.8, 0.8, 0.6, S, nil, { rot = rotZ(30) })
		ak.box("GateBannerFishTailD", -1.32, -0.42, 0, 0.8, 0.8, 0.6, S, nil, { rot = rotZ(-30) })
		ak.box("GateBannerFishFin", 0.05, 0.98, 0, 0.7, 0.7, 0.6, G, Enum.Material.Neon, { rot = R45 })
		for _, sx in { -1, 1 } do
			ak.orb("GateBannerFishEye", 0.72 + sx * 0.26, 0.26, -0.62, 0.34, Color3.fromHex("#F4FEFF"), Enum.Material.Neon)
			ak.orb("GateBannerFishPupil", 0.72 + sx * 0.26, 0.26, -0.78, 0.17, Color3.fromHex("#0A1A24"))
			-- v8.24: плавник на колпаке столба (низ 7.74), перед аркой (z ≤ −63.23)
			k.box("GateFishPostFin", sx * 11.33, 8.474, -63.54, 0.95, 1.2, 0.62, G, Enum.Material.Neon, { rot = rotZ(sx * 22) })
			local px = sx * 30.5
			for _, b in { { -0.2, 2.5, 0.95 }, { 0.62, 3.22, 0.62 }, { -0.1, 3.7, 0.42 } } do
				k.cyl("GateFishBubble", px + b[1], b[2], -65.06, b[3], 0.12, theme.extra, Enum.Material.Glass, { axis = "Z", transparency = 0.25 })
			end
		end
		cornerBall(G)
	elseif key == "panda" then
		ak.cyl("GateBannerPandaHead", 0, 0, 0, 2.5, 0.8, C, Enum.Material.SmoothPlastic, { axis = "Z" })
		for _, sx in { -1, 1 } do
			ak.orb("GateBannerPandaEar", sx * 0.86, 0.95, 0, 0.85, S)
			ak.box("GateBannerPandaPatch", sx * 0.55, 0.06, -0.4, 0.44, 0.62, 0.26, S, nil, { rot = rotZ(sx * 18) })
			ak.orb("GateBannerPandaEye", sx * 0.55, 0.08, -0.58, 0.18, C, Enum.Material.Neon)
			-- v8.24: бамбук стоит на колпаке столба (низ 7.74), перед аркой; листья
			-- касаются ствола (x = 12.11) и не пересекаются друг с другом
			k.cyl("GatePandaBamboo", sx * 11.9, 10.69, -64.2, 0.42, 5.9, theme.extra)
			k.box("GatePandaLeaf", sx * 12.66, 13.55, -64.2, 0.42, 1.25, 0.32, theme.extra, nil, { rot = rotZ(-sx * 38) })
			k.box("GatePandaLeaf", sx * 12.60, 12.35, -64.2, 0.38, 1.05, 0.3, theme.extra, nil, { rot = rotZ(sx * 42) })
			local px = sx * 30.5
			-- v8.24: плашка-накладка 0.12 на лицевой грани панели забора
			k.box("GatePandaPlaque", px, 2.9, -65.06, 1.75, 0.6, 0.12, theme.extra, nil, { rot = rotZ(sx * 28) })
		end
		ak.orb("GateBannerPandaNose", 0, -0.45, -0.42, 0.32, S)
		cornerBall(theme.extra)
	elseif key == "fox" then
		ak.cyl("GateBannerFoxHead", 0, 0, 0, 2.4, 0.8, C, Enum.Material.SmoothPlastic, { axis = "Z" })
		for _, sx in { -1, 1 } do
			ak.box("GateBannerFoxEar", sx * 0.74, 0.95, 0, 1.12, 1.12, 0.82, C, nil, { rot = R45 })
			ak.box("GateBannerFoxEarIn", sx * 0.74, 0.95, 0, 0.58, 0.58, 0.88, S, nil, { rot = R45 })
			ak.orb("GateBannerFoxCheek", sx * 0.52, -0.4, -0.3, 0.78, S)
			ak.orb("GateBannerFoxEye", sx * 0.52, 0.16, -0.38, 0.28, Color3.fromHex("#1A0F09"))
			-- v8.24: шарик стоит на колпаке столба (7.74 + 0.45), перед аркой
			k.orb("GateFoxPostOrb", sx * 11.33, 8.19, -63.68, 0.9, S)
			local px = sx * 30.5
			-- v8.24: лист-накладка 0.12 на панели + прожилка 0.06 на его лицевой
			-- грани (суммарный выступ 0.18 ≤ 0.2 допуска аудита границ участка)
			k.box("GateFoxLeaf", px, 2.9, -65.06, 1.05, 1.75, 0.12, if sx < 0 then theme.extra else C, nil, { rot = rotZ(sx * 34) })
			k.box("GateFoxLeafRib", px, 2.9, -65.15, 0.18, 1.6, 0.06, S, nil, { rot = rotZ(sx * 34) })
		end
		ak.orb("GateBannerFoxNose", 0, -0.3, -0.62, 0.36, Color3.fromHex("#2B1710"))
		for _, sx in { -1, 1 } do
			for _, sz in { -1, 1 } do
				-- v8.24: ромб-навершие: нижний угол на колпаке (верх колпака 5.27 = 5.942 − 0.95·√2/2)
				k.box("FenceFinial", sx * 64.2, 5.942, sz * 64.2, 0.95, 0.95, 0.8, C, nil, { rot = R45 })
			end
		end
	elseif key == "rabbit" then
		ak.cyl("GateBannerRabbitHead", 0, 0, 0, 2.4, 0.8, Color3.fromHex("#FFF4FA"), Enum.Material.SmoothPlastic, { axis = "Z" })
		for _, sx in { -1, 1 } do
			ak.box("GateBannerRabbitEar", sx * 0.55, 1.12, 0, 0.72, 1.65, 0.54, C, nil, { rot = rotZ(-sx * 8) })
			ak.box("GateBannerRabbitEarIn", sx * 0.55, 1.12, 0, 0.38, 1.15, 0.6, G, nil, { rot = rotZ(-sx * 8) })
			ak.orb("GateBannerRabbitEye", sx * 0.55, 0.14, -0.38, 0.28, Color3.fromHex("#3A1E2E"))
			ak.orb("GateBannerRabbitCheek", sx * 0.8, -0.32, -0.36, 0.36, Color3.fromHex("#FF9AC2"))
			-- v8.24: морковь стоит на колпаке столба (низ 7.74), перед аркой (z −63.26);
			-- вершок касается верхнего угла моркови (центр угла смещён на 0.382)
			k.box("GateRabbitCarrot", sx * 11.33, 8.376, -63.56, 1.05, 1.05, 0.6, theme.extra, nil, { rot = rotZ(sx * 14) })
			k.orb("GateRabbitCarrotTop", sx * 11.712, 9.302, -63.56, 0.58, theme.extra2)
			local px = sx * 30.5
			-- v8.24: мини-морковка-накладка 0.12 на лицевой грани панели забора
			k.box("GateRabbitMiniCarrot", px, 2.7, -65.06, 0.9, 0.9, 0.12, theme.extra, nil, { rot = rotZ(sx * 24 + 45) })
			k.box("GateRabbitMiniTop", px + sx * 0.28, 3.42, -65.06, 0.5, 0.38, 0.12, theme.extra2, nil, { rot = rotZ(sx * 24) })
		end
		ak.orb("GateBannerRabbitNose", 0, -0.28, -0.42, 0.3, Color3.fromHex("#FF7DAE"))
		cornerBall(C)
	elseif key == "frog" then
		ak.cyl("GateBannerFrogHead", 0, 0, 0, 2.4, 0.85, C, Enum.Material.SmoothPlastic, { axis = "Z" })
		ak.box("GateBannerFrogMouth", 0, -0.5, -0.42, 1.35, 0.16, 0.16, D)
		for _, sx in { -1, 1 } do
			ak.orb("GateBannerFrogLid", sx * 0.72, 0.92, 0, 0.8, C)
			ak.orb("GateBannerFrogEye", sx * 0.72, 0.95, -0.32, 0.58, S)
			ak.orb("GateBannerFrogPupil", sx * 0.72, 0.95, -0.56, 0.3, Color3.fromHex("#102016"))
			-- v8.24: кувшинка Ø1.5 стоит на колпаке столба (низ 7.74) и не заходит
			-- за его кромки (z −64.73…−63.23, x 10.58…12.08); цветок лежит на ней
			k.cyl("GateFrogLily", sx * 11.33, 7.86, -63.98, 1.5, 0.24, S)
			k.orb("GateFrogLotus", sx * 11.33, 8.28, -63.98, 0.6, theme.extra2)
			local px = sx * 30.5
			-- v8.24: плашка-диск 0.12 на лицевой грани панели, пузырёк 0.06 — на плашке
			k.cyl("GateFrogPadPlaque", px, 2.85, -65.06, 1.75, 0.12, theme.secondary, Enum.Material.SmoothPlastic, { axis = "Z" })
			k.cyl("GateFrogPadBubble", px + sx * 0.45, 3.35, -65.15, 0.5, 0.06, theme.extra, Enum.Material.Glass, { axis = "Z", transparency = 0.25 })
		end
		cornerBall(C)
	end
end

function PlotBuilder.totem(plotFrame: CFrame, index: number, config, parent: Instance): Model
	local m = MapBuilder.model("Totem", parent)
	local accent = config.Plots.accent(index)
	local theme = plotTheme(accent)
	local brass = Color3.fromHex("#D9A85A")
	local brassHi = Color3.fromHex("#F0C878")
	local deep = Color3.fromHex("#1A2233")
	local deepC = Color3.fromHex("#141C2C")
	local midC = Color3.fromHex("#243048")
	local pedestalC = Color3.fromHex("#1B2436")

	-- Сегментное кольцо-лента (неон, латунь, гало) из балок по окружности.
	local function ringBand(parent: Instance, name: string, cx: number, cz: number, radius: number, segs: number, width: number, height: number, centerY: number, color: Color3, material: Enum.Material, overlap: number?): { BasePart }
		local ov = overlap or 1.06
		local out = {}
		for i = 0, segs - 1 do
			local a0 = (i - ov / 2) * 2 * math.pi / segs
			local a1 = (i + ov / 2) * 2 * math.pi / segs
			local p0 = (plotFrame * CFrame.new(cx + math.cos(a0) * radius, centerY, cz + math.sin(a0) * radius)).Position
			local p1 = (plotFrame * CFrame.new(cx + math.cos(a1) * radius, centerY, cz + math.sin(a1) * radius)).Position
			local seg = MapBuilder.beam(p0, p1, width, height, { color = color, material = material, name = name, parent = parent })
			seg.CanCollide = false
			out[#out + 1] = seg
		end
		return out
	end

	-- v7.3 «Сияющий компас»: тёмный мраморный подиум вместо светлой брусчатки.
	topDisc(plotFrame, 0, 0, 17, 0.34, 1.52, deep, Enum.Material.Marble, "TotemBase", m)

	-- Неоновая лента-обруч (вместо сплошного диска): внутри — открытая сцена.
	do
		local segs = ringBand(m, "TotemRingSeg", 0, 0, 5.2, 16, 0.46, 0.06, 1.54, accent.color, Enum.Material.Neon)
		for _, s in segs do
			MapBuilder.tag(s, "Pulse")
			s:SetAttribute("PulseAmount", 0.12)
		end
	end

	-- Реки трёх цехов стекаются по сцене к пульту: слева (банк), справа
	-- (лаборатория) и с тыла (башня); колонна тотема стоит над их руслом.
	local function riverSeg(x0: number, z0: number, x1: number, z1: number, color: Color3, pulse: number?)
		local dx, dz = x1 - x0, z1 - z0
		local d = math.sqrt(dx * dx + dz * dz)
		if d < 0.01 then return end
		local ex, ez = dx / d * 0.1, dz / d * 0.1
		local p0 = (plotFrame * CFrame.new(x0 - ex, 1.55, z0 - ez)).Position
		local p1 = (plotFrame * CFrame.new(x1 + ex, 1.55, z1 + ez)).Position
		local seg = MapBuilder.beam(p0, p1, 0.26, 0.10, { color = color, material = Enum.Material.Neon, name = "StageRiver", parent = m })
		seg.CanCollide = false
		if pulse then
			MapBuilder.tag(seg, "Pulse")
			seg:SetAttribute("PulseAmount", pulse)
		end
	end
	riverSeg(0, 8.38, 0, 2.15, Color3.fromHex("#A855F7"), 0.06)
	local riverCurve = { { -8.45, 0 }, { -7.55, -2.45 }, { -6.05, -4.25 }, { -4.55, -5.15 }, { -3.25, -5.4 } }
	for i = 1, #riverCurve - 1 do
		riverSeg(riverCurve[i][1], riverCurve[i][2], riverCurve[i + 1][1], riverCurve[i + 1][2], Color3.fromHex("#FFC642"), 0.06)
		riverSeg(-riverCurve[i][1], riverCurve[i][2], -riverCurve[i + 1][1], riverCurve[i + 1][2], Color3.fromHex("#35C9F2"), 0.06)
	end

	part({
		pos = plotFrame * CFrame.new(0, 4.48, 0), size = Vector3.new(4.2, 5.6, 4.2),
		color = darken(accent.color, 0.16), material = Enum.Material.SmoothPlastic,
		name = "TotemPillar", collide = true, shadow = true, parent = m,
	})
	-- ═══════════════════════════════════════════════════════════
	--  v8.6 БАННЕР УЧАСТКА: двусторонняя латунная рама-шкатулка с
	--  тёмным табло, неоновыми линиями, самоцветом-короной и
	--  бриллиантами на углах; крепится к колонне тотема шеей и двумя
	--  подкосами. Табло («TotemBoard») — прямой потомок Totem: его
	--  обновляет PlotBuilder.setSign (OwnerName/PlotLabel/ProdLabel).
	-- ═══════════════════════════════════════════════════════════
	local frameC = darken(theme.post, 0.25)
	local boardC = Color3.fromHex("#0C1424")
	local panelC = theme.panel
	local canvas = Vector2.new(768, 300)

	-- Несущая шея (мостит колонну и нижнюю перекладину) и латунный воротник.
	part({
		pos = plotFrame * CFrame.new(0, 7.72, -1.45), size = Vector3.new(2.6, 1.25, 3.6),
		color = frameC, material = Enum.Material.Metal,
		name = "BannerNeck", shadow = true, parent = m,
	})
	part({
		pos = plotFrame * CFrame.new(0, 7.36, -0.35), size = Vector3.new(3.1, 0.28, 2.6),
		color = brass, material = Enum.Material.Metal,
		name = "BannerCollar", shadow = true, parent = m,
	})
	-- Два латунных подкоса от колонны к нижней перекладине рамы.
	for _, sx in { -1, 1 } do
		MapBuilder.beam(
			(plotFrame * Vector3.new(sx * 1.95, 6.95, -0.5)),
			(plotFrame * Vector3.new(sx * 4.55, 8.35, -2.85)),
			0.32, 0.32,
			{ color = brass, material = Enum.Material.Metal, name = "BannerStay", shadow = true, parent = m }
		)
	end

	-- Рама-шкатулка: 4 латунных бруса вокруг табло (сквозная, видна с обеих сторон).
	local frameY, railT, railD = 11.05, 0.42, 0.86
	local boardW, boardH = 12.8, 5.0
	part({
		pos = plotFrame * CFrame.new(0, 13.70, -3.05), size = Vector3.new(13.64, railT, railD),
		color = theme.frame, material = Enum.Material.Metal,
		name = "BannerRailTop", shadow = true, parent = m,
	})
	part({
		pos = plotFrame * CFrame.new(0, 8.40, -3.05), size = Vector3.new(13.64, railT, railD),
		color = theme.frame, material = Enum.Material.Metal,
		name = "BannerRailBottom", shadow = true, parent = m,
	})
	for _, sx in { -1, 1 } do
		part({
			pos = plotFrame * CFrame.new(sx * 6.61, frameY, -3.05), size = Vector3.new(railT, 4.88, railD),
			color = theme.frame, material = Enum.Material.Metal,
			name = "BannerRailSide", shadow = true, parent = m,
		})
	end
	-- v8.8: тематические украшения баннера (в стиле питомца-покровителя базы).
	buildBannerTheme(theme, plotFrame, m, accent, brass, brassHi)

	-- Тёмное табло (лицевая и тыльная стороны) с неоновыми линиями по краям.
	local board = part({
		pos = plotFrame * CFrame.new(0, frameY, -3.05), size = Vector3.new(boardW, boardH, 0.46),
		color = boardC, material = Enum.Material.SmoothPlastic,
		name = "TotemBoard", parent = m,
	})
	for _, sz in { -1, 1 } do
		local zEdge = -3.05 + sz * 0.27
		for _, gy in { 13.36, 8.74 } do
			local glow = part({
				pos = plotFrame * CFrame.new(0, gy, zEdge), size = Vector3.new(11.9, 0.08, 0.10),
				color = theme.glow, material = Enum.Material.Neon,
				name = "BannerGlow", parent = m,
			})
			glow.CanCollide = false
			MapBuilder.tag(glow, "Pulse")
			glow:SetAttribute("PulseAmount", 0.08)
		end
	end

	-- Двусторонняя лицевая часть: имя владельца, питомец/номер, выработка.
	local function bannerFace(face: Enum.NormalId, titleName: string)
		local gui = Instance.new("SurfaceGui")
		gui.Name = titleName .. "Gui"
		gui.Face = face
		gui.CanvasSize = canvas
		gui.LightInfluence = 0
		gui.Parent = board

		local panel = Instance.new("Frame")
		panel.Name = "BannerPanel"
		panel.Position = UDim2.fromScale(0.028, 0.05)
		panel.Size = UDim2.fromScale(0.944, 0.90)
		panel.BackgroundColor3 = panelC
		panel.BackgroundTransparency = 0.55
		panel.BorderSizePixel = 0
		panel.Parent = gui
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 16)
		corner.Parent = panel
		local stroke = Instance.new("UIStroke")
		stroke.Color = accent.color
		stroke.Thickness = 1.5
		stroke.Transparency = 0.45
		stroke.Parent = panel

		local title = Instance.new("TextLabel")
		title.Name = titleName
		title.Position = UDim2.fromScale(0.06, 0.085)
		title.Size = UDim2.fromScale(0.88, 0.34)
		title.BackgroundTransparency = 1
		title.Font = Enum.Font.FredokaOne
		title.TextScaled = true
		title.TextWrapped = true
		title.TextColor3 = Color3.new(1, 1, 1)
		title.TextStrokeColor3 = Color3.fromHex("#050912")
		title.TextStrokeTransparency = 0.25
		title.Text = "СВОБОДНЫЙ УЧАСТОК"
		title.Parent = gui

		local line = Instance.new("Frame")
		line.Name = "BannerRule"
		line.Position = UDim2.fromScale(0.16, 0.445)
		line.Size = UDim2.fromScale(0.68, 0.012)
		line.BackgroundColor3 = accent.color
		line.BackgroundTransparency = 0.1
		line.BorderSizePixel = 0
		line.Parent = gui
		for _, sx in { -1, 1 } do
			local dot = Instance.new("Frame")
			dot.Name = "BannerRuleGem"
			dot.AnchorPoint = Vector2.new(0.5, 0.5)
			dot.Position = UDim2.fromScale(0.5 + sx * 0.355, 0.451)
			dot.Size = UDim2.new(0, 12, 0, 12)
			dot.BackgroundColor3 = accent.color
			dot.BorderSizePixel = 0
			dot.Rotation = 45
			dot.Parent = gui
		end

		local sub = Instance.new("TextLabel")
		sub.Name = "PlotLabel"
		sub.Position = UDim2.fromScale(0.06, 0.485)
		sub.Size = UDim2.fromScale(0.88, 0.25)
		sub.BackgroundTransparency = 1
		sub.Font = Enum.Font.FredokaOne
		sub.TextScaled = true
		sub.TextColor3 = accent.color
		sub.TextStrokeColor3 = Color3.fromHex("#050912")
		sub.TextStrokeTransparency = 0.35
		sub.Text = string.format("%s · №%02d", accent.name, index)
		sub.Parent = gui

		local pill = Instance.new("Frame")
		pill.Name = "ProdPill"
		pill.Position = UDim2.fromScale(0.30, 0.775)
		pill.Size = UDim2.fromScale(0.40, 0.17)
		pill.BackgroundColor3 = panelC
		pill.BackgroundTransparency = 0.05
		pill.BorderSizePixel = 0
		pill.Parent = gui
		local pillCorner = Instance.new("UICorner")
		pillCorner.CornerRadius = UDim.new(0, 18)
		pillCorner.Parent = pill
		local pillStroke = Instance.new("UIStroke")
		pillStroke.Color = accent.color
		pillStroke.Thickness = 1.5
		pillStroke.Transparency = 0.15
		pillStroke.Parent = pill

		local prod = Instance.new("TextLabel")
		prod.Name = "ProdLabel"
		prod.Position = UDim2.fromScale(0.04, 0.04)
		prod.Size = UDim2.fromScale(0.92, 0.92)
		prod.BackgroundTransparency = 1
		prod.Font = Enum.Font.GothamBold
		prod.TextScaled = true
		prod.TextColor3 = Color3.fromHex("#E8ECF7")
		prod.Text = "0 / мин"
		prod.Parent = pill

		decorateBannerFace(gui, theme, accent)
	end
	bannerFace(Enum.NormalId.Front, "OwnerName")
	bannerFace(Enum.NormalId.Back, "OwnerNameBack")

	-- Луч-маяк только косметический и не блокирует камеру.
	local beacon = part({
		pos = plotFrame * CFrame.new(0, 28, 0), size = Vector3.new(0.8, 48, 0.8),
		color = accent.color, material = Enum.Material.Neon, transparency = 0.88,
		name = "PlotBeacon", parent = m,
	})
	beacon.CanCollide = false
	beacon.CanQuery = false

	-- ═══════════════════════════════════════════════════════════════
	--  v7.3: НОВЫЙ «ПУЛЬТ УЧАСТКА» — «Сердце участка»
	--  Двухъярусный подиум с неоновым гало, колонна с латунными
	--  обоймами, парящее ядро в трёх фабричных орбитах (SpinModel),
	--  четыре гнезда-приёмника рек и наклонный экран-консоль.
	-- ═══════════════════════════════════════════════════════════════
	local console = MapBuilder.model("PlotConsole", m)
	local CZ = -5.4
	local coreY = 4.38

	-- Ступени подиума (верх 1.62 → 1.74).
	local step1 = topDisc(plotFrame, 0, CZ, 7.0, 0.10, 1.62, deepC, Enum.Material.Marble, "ConsoleStep1", console)
	step1.CanCollide = true; step1.CanQuery = true; step1.CanTouch = true; step1.CastShadow = true
	local step2 = topDisc(plotFrame, 0, CZ, 5.6, 0.12, 1.74, midC, Enum.Material.SmoothPlastic, "ConsoleStep2", console)
	step2.CanCollide = true; step2.CanQuery = true; step2.CanTouch = true; step2.CastShadow = true

	-- Светящееся гало по первой ступени.
	do
		local halo = ringBand(console, "ConsoleHalo", 0, CZ, 3.22, 10, 0.16, 0.06, 1.63, accent.color, Enum.Material.Neon, 1.10)
		for _, s in halo do
			MapBuilder.tag(s, "Pulse")
			s:SetAttribute("PulseAmount", 0.10)
		end
	end

	-- Колонна с латунными обоймами.
	local ped = cyl({
		pos = plotFrame * CFrame.new(0, 2.45, CZ), diameter = 1.55, height = 1.42,
		color = pedestalC, material = Enum.Material.Metal,
		name = "ConsolePedestal", parent = console,
	})
	ped.CanCollide = true; ped.CanQuery = true; ped.CanTouch = true; ped.CastShadow = true
	topDisc(plotFrame, 0, CZ, 2.15, 0.14, 1.88, brass, Enum.Material.Metal, "ConsoleCollar", console)
	topDisc(plotFrame, 0, CZ, 2.55, 0.18, 3.34, brassHi, Enum.Material.Metal, "ConsoleCapital", console)

	-- Штырь и парящее ядро в стеклянной сфере.
	cyl({
		pos = plotFrame * CFrame.new(0, 3.52, CZ), diameter = 0.2, height = 0.36,
		color = brassHi, material = Enum.Material.Metal,
		name = "ConsoleStem", parent = console,
	})
	local glass = ball({
		pos = plotFrame * CFrame.new(0, coreY, CZ), diameter = 1.95,
		color = config.color("Glass"), material = Enum.Material.Glass, transparency = 0.68,
		name = "ConsoleCoreGlass", parent = console,
	})
	glass.CanCollide = false
	local core = ball({
		pos = plotFrame * CFrame.new(0, coreY, CZ), diameter = 1.12,
		color = accent.color, material = Enum.Material.Neon,
		name = "ConsoleCore", parent = console,
	})
	core.CanCollide = false
	MapBuilder.tag(core, "Pulse")
	core:SetAttribute("PulseAmount", 0.16)

	-- Три фабричные орбиты: кольца из неоновых сегментов вращаются на
	-- клиенте (тег SpinModel), наклонённые в разные стороны вокруг ядра.
	local function orbitRing(name: string, radius: number, tiltX: number, tiltZ: number, speed: number, color: Color3)
		local orbit = MapBuilder.model(name, console)
		local pivot = plotFrame * CFrame.new(0, coreY, CZ)
		local rot = CFrame.Angles(math.rad(tiltX), 0, math.rad(tiltZ))
		local function pointAt(ang: number): Vector3
			local localV = rot:VectorToWorldSpace(Vector3.new(math.cos(ang) * radius, 0, math.sin(ang) * radius))
			return (pivot * CFrame.new(localV)).Position
		end
		local n = 10
		for i = 0, n - 1 do
			local a0 = (i - 0.56) * 2 * math.pi / n
			local a1 = (i + 0.56) * 2 * math.pi / n
			local seg = MapBuilder.beam(pointAt(a0), pointAt(a1), 0.11, 0.11, {
				color = color, material = Enum.Material.Neon, name = name .. "Seg", parent = orbit,
			})
			seg.CanCollide = false
		end
		orbit.WorldPivot = pivot
		MapBuilder.tag(orbit, "SpinModel")
		orbit:SetAttribute("SpinSpeed", speed)
		orbit:SetAttribute("SpinAxis", Vector3.new(0, 1, 0))
		return orbit
	end
	orbitRing("ConsoleOrbitGold", 1.72, 28, 0, 0.55, Color3.fromHex("#FFC642"))
	orbitRing("ConsoleOrbitCyan", 1.84, -20, 28, -0.42, Color3.fromHex("#35C9F2"))
	orbitRing("ConsoleOrbitViolet", 1.94, 8, -52, 0.33, Color3.fromHex("#A855F7"))

	-- Четыре гнезда-приёмника рек (слева, справа, с тыла и со стороны ворот).
	do
		local docks = {
			{ x = 0, z = CZ - 3.15, color = accent.color },
			{ x = 3.15, z = CZ, color = Color3.fromHex("#35C9F2") },
			{ x = 0, z = -2.42, color = Color3.fromHex("#A855F7") },
			{ x = -3.15, z = CZ, color = Color3.fromHex("#FFC642") },
		}
		for _, d in docks do
			local orb = ball({
				pos = plotFrame * CFrame.new(d.x, 1.98, d.z), diameter = 0.46,
				color = d.color, material = Enum.Material.Neon, name = "ConsoleDockOrb", parent = console,
			})
			orb.CanCollide = false
			MapBuilder.tag(orb, "Pulse")
			orb:SetAttribute("PulseAmount", 0.14)
		end
	end

	-- Наклонный экран-консоль «ПУЛЬТ УЧАСТКА» — интерактивная часть (CollectAll).
	local foot = part({
		pos = plotFrame * CFrame.new(0, 2.02, -7.78), size = Vector3.new(1.2, 0.56, 0.62),
		color = Color3.fromHex("#202B40"), material = Enum.Material.Metal,
		name = "ConsoleFoot", collide = true, shadow = true, parent = console,
	})
	local neck = part({
		pos = plotFrame * CFrame.new(0, 2.48, -7.80), size = Vector3.new(0.44, 0.62, 0.34),
		color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal,
		name = "ConsoleNeck", collide = true, shadow = true, parent = console,
	})
	local tabletCF = plotFrame * CFrame.new(0, 2.82, -7.88) * CFrame.Angles(math.rad(42), 0, 0)
	part({
		pos = tabletCF * CFrame.new(0, 0, 0.11), size = Vector3.new(3.4, 1.9, 0.10),
		color = brassHi, material = Enum.Material.Metal,
		name = "ConsoleBezel", collide = false, shadow = true, parent = console,
	})
	local tablet = part({
		pos = tabletCF, size = Vector3.new(3.0, 1.5, 0.16),
		color = Color3.fromHex("#0A1220"), material = Enum.Material.SmoothPlastic,
		name = "ConsoleTablet", collide = true, shadow = true, parent = console,
	})
	local prompt = MapBuilder.prompt(tablet, "Собрать всё", "Пульт участка", Enum.KeyCode.R, 0.1)
	prompt.MaxActivationDistance = 11
	MapBuilder.tag(tablet, "CollectAll")

	-- Экран консоли: заголовок, разделитель и подпись в цвете участка.
	do
		local sg = Instance.new("SurfaceGui")
		sg.Name = "ConsoleGui"
		sg.Face = Enum.NormalId.Front
		sg.CanvasSize = Vector2.new(640, 320)
		sg.LightInfluence = 0
		sg.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
		sg.PixelsPerStud = 48
		sg.Parent = tablet

		local screen = Instance.new("Frame")
		screen.Name = "ConsoleScreen"
		screen.Size = UDim2.fromScale(0.94, 0.90)
		screen.Position = UDim2.fromScale(0.03, 0.05)
		screen.BackgroundColor3 = Color3.fromHex("#071120")
		screen.BackgroundTransparency = 0.08
		screen.BorderSizePixel = 0
		screen.Parent = sg
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0.08, 0)
		corner.Parent = screen
		local stroke = Instance.new("UIStroke")
		stroke.Color = accent.color
		stroke.Thickness = 3
		stroke.Transparency = 0.1
		stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		stroke.Parent = screen

		local title = Instance.new("TextLabel")
		title.Name = "ConsoleTitle"
		title.BackgroundTransparency = 1
		title.Size = UDim2.fromScale(0.88, 0.34)
		title.Position = UDim2.fromScale(0.06, 0.10)
		title.Font = Enum.Font.FredokaOne
		title.TextScaled = true
		title.TextColor3 = accent.color
		title.TextStrokeColor3 = Color3.fromHex("#0A0D15")
		title.TextStrokeTransparency = 0.35
		title.Text = "ПУЛЬТ УЧАСТКА"
		title.Parent = screen

		local divider = Instance.new("Frame")
		divider.Name = "ConsoleDivider"
		divider.Size = UDim2.fromScale(0.74, 0.022)
		divider.Position = UDim2.fromScale(0.13, 0.50)
		divider.BackgroundColor3 = accent.color
		divider.BackgroundTransparency = 0.25
		divider.BorderSizePixel = 0
		divider.Parent = screen

		local sub = Instance.new("TextLabel")
		sub.Name = "ConsoleSub"
		sub.BackgroundTransparency = 1
		sub.Size = UDim2.fromScale(0.88, 0.24)
		sub.Position = UDim2.fromScale(0.06, 0.58)
		sub.Font = Enum.Font.FredokaOne
		sub.TextScaled = true
		sub.TextColor3 = config.color("Hub")
		sub.TextStrokeColor3 = Color3.fromHex("#0A0D15")
		sub.TextStrokeTransparency = 0.35
		sub.Text = "СОБРАТЬ ВСЁ"
		sub.Parent = screen
	end

	m:SetAttribute("PlotIndex", index)
	return m
end

-- ═══════════════════════════════════════════════════════════════
--  ДЕКОР УЧАСТКА: процедурные деревья и кусты, без внешних шаблонов.
-- ═══════════════════════════════════════════════════════════════
local function buildTree(cf: CFrame, parent: Instance, scale: number, color: Color3)
	local model = MapBuilder.model("PlotTree", parent)
	cyl({
		pos = cf * CFrame.new(0, 2.2 * scale, 0), diameter = 1.1 * scale, height = 4.4 * scale,
		color = MapConfig.color("WoodDark"), material = Enum.Material.Wood,
		name = "Trunk", shadow = true, parent = model,
	})
	for layer = 1, 2 do
		local crown = ball({
			pos = cf * CFrame.new(0, (3.4 + layer * 2.4) * scale, 0),
			diameter = (7.5 - layer * 1.55) * scale,
			color = color:Lerp(MapConfig.color("FoliageAlt"), layer * 0.12),
			material = Enum.Material.SmoothPlastic,
			name = "Crown", shadow = true, parent = model,
		})
		crown.CanCollide = false
	end
	MapBuilder.tag(model, "Decor")
	return model
end

local function buildBush(cf: CFrame, parent: Instance, scale: number, color: Color3)
	local model = MapBuilder.model("PlotBush", parent)
	for i = -1, 1 do
		local bush = ball({
			pos = cf * CFrame.new(i * 1.55 * scale, 1.25 * scale + (math.abs(i) == 1 and 0 or 0.35), 0),
			diameter = (3.6 - math.abs(i) * 0.45) * scale,
			color = color:Lerp(MapConfig.color("FoliageAlt"), (i + 1) * 0.1),
			material = Enum.Material.SmoothPlastic, name = "BushCanopy", parent = model,
		})
		bush.CanCollide = false
	end
	MapBuilder.tag(model, "Decor")
	return model
end

-- ═══════════════════════════════════════════════════════════════
--  ПОЛНЫЙ УЧАСТОК (P.Size)
-- ═══════════════════════════════════════════════════════════════
function PlotBuilder.build(index: number, config): Model
	local P = config.Plots
	-- v8.23: базы стоят на одном уровне с площадкой двора: весь участок строится
	-- в прежней локальной системе высот и опускается на P.BaseDrop (0.40) —
	-- PlotFloorTop 1.00 становится 0.60, заподлицо с каменным основанием двора
	-- (RingRoadTop 0.60); цоколь PlotBorder идёт от −0.40 до 0.68 и выступает над
	-- двором бордюром 0.08, PathMain — 0.76, мраморный бегунок — 0.80.
	local frame = P.frame(index) * CFrame.new(0, -(P.BaseDrop or 0), 0)
	local accent = P.accent(index)
	local theme = plotTheme(accent)
	local model = MapBuilder.model(string.format("Plot_%02d", index), nil, Enum.ModelStreamingMode.Atomic)
	model:SetAttribute("PlotIndex", index)
	model:SetAttribute("Accent", accent.color)

	local half = P.Size.X / 2
	local ft = P.FenceThickness
	local gateHalf = P.GateWidth / 2
	local postW = 1.6
	local floorTop = config.SurfaceLevels.PlotFloorTop
	local borderTop = config.SurfaceLevels.PlotBorderTop
	local pathTop = config.SurfaceLevels.PlotPathTop
	local borderC = config.color("Border")
	local pathC = config.color("Path")

	-- 1. Спокойное однотонное покрытие вместо рябящей Grass-текстуры.
	-- v8.22: пол 124×124 — внутри отмостки-цоколя, чтобы трава PlotFloor
	-- не выглядывала торцом на стыке базы с площадкой двора.
	local bw = P.BorderWidth
	part({
		pos = frame * CFrame.new(0, floorTop / 2, 0),
		size = Vector3.new(P.Size.X - 2 * bw, floorTop, P.Size.Y - 2 * bw),
		color = config.color("GroundLight"), material = Enum.Material.SmoothPlastic,
		name = "PlotFloor", collide = true, shadow = true, parent = model,
	})

	-- 2. v8.19: отмостка — 4 плиты (перед/зад на всю ширину + боковые между ними):
	-- тот же крест из 8 плит, но без отдельных угловых вставок (−4 детали на участок).
	-- v8.22: плиты идут от земли (y=0) до PlotBorderTop — наружная грань участка
	-- со стороны двора каменная на всю высоту (0.60 → 1.08), травяного торца нет.
	local inset = half - bw / 2
	for _, sz in { -1, 1 } do
		surfacePart(frame, 0, sz * inset, Vector3.new(P.Size.X, borderTop, bw), borderTop, borderC, Enum.Material.Cobblestone, "PlotBorder", model)
	end
	for _, sx in { -1, 1 } do
		surfacePart(frame, sx * inset, 0, Vector3.new(bw, borderTop, P.Size.Y - 2 * bw), borderTop, borderC, Enum.Material.Cobblestone, "PlotBorder", model)
	end

	-- 3. Цельный вид забора: секции приходят в столбы, но не пересекают их.
	-- v8.24: забор и ворота стоят на каменном цоколе (PlotBorderTop 1.08) и не
	-- утоплены в него: низ панелей/столбов/колонн = borderTop, верх прежний.
	local fenceBottom = floorTop
	local fenceBase = borderTop
	local fenceH = P.FenceHeight
	local fenceTop = fenceBottom + fenceH            -- 4.40: прежний верх панелей
	local panelH = fenceTop - fenceBase              -- 3.32
	local fenceY = fenceBase + panelH / 2
	local fenceColor = theme.fence
	local function fence(x: number, z: number, size: Vector3, name: string?)
		return part({
			pos = frame * CFrame.new(x, fenceY, z), size = size,
			color = fenceColor, material = Enum.Material.SmoothPlastic,
			name = name or "FencePanel", collide = true, shadow = true, parent = model,
		})
	end

	fence(0, half - ft / 2, Vector3.new(P.Size.X - 2 * postW, panelH, ft))
	for _, sx in { -1, 1 } do
		fence(sx * (half - ft / 2), 0, Vector3.new(ft, panelH, P.Size.Y - 2 * postW))
	end
	local gatePostCenter = gateHalf + 1.25 + 0.08
	local leftEnd = -(gatePostCenter + 1.25)
	local leftStart = -half + postW
	local frontW = leftEnd - leftStart
	for _, sx in { -1, 1 } do
		local cx = sx < 0 and (leftStart + leftEnd) / 2 or -((leftStart + leftEnd) / 2)
		fence(cx, -(half - ft / 2), Vector3.new(frontW, panelH, ft))
	end

	-- Четыре угловые колонны и шапки вместо крестообразного нахлёста.
	-- v8.24: столб от цоколя (1.08) до низа колпака (4.97) — 3.89, колпак лежит
	-- на столбе вплотную (без зазора 0.02), шапки-финиалы — на колпаке (5.27).
	local postTop = fenceTop + 0.57                    -- 4.97
	local postH = postTop - fenceBase                  -- 3.89
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			local x, z = sx * (half - postW / 2), sz * (half - postW / 2)
			part({
				pos = frame * CFrame.new(x, fenceBase + postH / 2, z),
				size = Vector3.new(postW, postH, postW),
				color = theme.post, material = Enum.Material.SmoothPlastic,
				name = "FencePost", collide = true, shadow = true, parent = model,
			})
			-- v8.4: колпак 1.6×1.6 заподлицо с постом (было 1.9 — выступ 0.15):
			-- у соседних баз с Gap 0 колпаки соприкасаются, а не перекрываются.
			part({
				pos = frame * CFrame.new(x, fenceBottom + fenceH + 0.72, z),
				size = Vector3.new(1.6, 0.30, 1.6),
				color = theme.primary, material = Enum.Material.Metal,
				name = "FenceCap", shadow = true, parent = model,
			})
		end
	end

	-- 4. Ворота: симметричные колонны, ровная перемычка, двусторонняя вывеска.
	-- v8.24: колонны от цоколя (1.08) до колпака (7.40) — высота 6.32; арка лежит
	-- на колпаках (низ 7.74) и сдвинута за раму баннера (z −63.23…−62.03, в
	-- габарите колпака z −65…−62): рама баннера касается арки, но не пересекает её.
	local gateZ = -(half - 1.5)
	for _, sx in { -1, 1 } do
		local gx = sx * gatePostCenter
		part({
			pos = frame * CFrame.new(gx, fenceBase + 3.16, gateZ), size = Vector3.new(2.5, 6.32, 2.5),
			color = theme.post, material = Enum.Material.SmoothPlastic,
			name = "GatePost", collide = true, shadow = true, parent = model,
		})
		part({
			pos = frame * CFrame.new(gx, 7.57, gateZ), size = Vector3.new(3.0, 0.34, 3.0),
			color = theme.primary, material = Enum.Material.Metal,
			name = "GatePostCap", shadow = true, parent = model,
		})
	end
	part({
		pos = frame * CFrame.new(0, 8.24, gateZ + 0.87), size = Vector3.new(P.GateWidth + 5.0, 1.0, 1.2),
		color = theme.arch, material = Enum.Material.Metal,
		name = "GateArch", shadow = true, parent = model,
	})
	local emblem = part({
		pos = frame * CFrame.new(0, 10.6, gateZ - 0.15), size = Vector3.new(19.8, 3.9, 0.5),
		color = theme.emblem, material = Enum.Material.SmoothPlastic,
		name = "GateEmblem", shadow = true, parent = model,
	})
	local signText = string.format("УЧАСТОК №%02d · %s", index, accent.name:upper())
	gateBannerText(emblem, signText, accent.color)
	-- v8.8: ворота и забор в стиле питомца-покровителя участка.
	buildGateTheme(theme, frame, model, accent)

	-- Вспомогательная плита-инкрустация в локальных координатах участка:
	-- верх на topY, низ утоплен в основание (без парящих пластин).
	local function plotSlab(name: string, x: number, z: number, sx: number, sz: number, topY: number, thick: number, color: Color3, material: Enum.Material, opts: { [string]: any }?)
		opts = opts or {}
		local cf2 = frame * CFrame.new(x, topY - thick / 2, z)
		if opts.yaw then cf2 = cf2 * CFrame.Angles(0, opts.yaw, 0) end
		local p = part({
			pos = cf2, size = Vector3.new(sx, thick, sz),
			color = color, material = material, name = name,
			collide = opts.collide == true, shadow = opts.shadow == true, parent = model,
		})
		if opts.pulse then
			MapBuilder.tag(p, "Pulse")
			p:SetAttribute("PulseAmount", opts.pulse)
		end
		return p
	end

	local brass = Color3.fromHex("#D9A85A")
	local brassHi = Color3.fromHex("#F0C878")
	local cream = config.color("Hub")
	-- v8.13: форма дорожек едина (плита 14 + мрамор 7.2 + канты/жила/печати),
	-- а цвета — фабрик: банк (жёлтая) — золото/коричневый мрамор, лаборатория —
	-- синий/голубой, башня ДНК — фиолетовый; аллея от ворот — в акцентном цвете участка.
	-- v8.15: все линии посередине дорожек (канты, жила, луч и стрелка) — одного
	-- основного цвета фабрики/участка, без светлых оттенков.
	local PATH_BANK = { slab = Color3.fromHex("#C9B896"), base = Color3.fromHex("#3B2C1E"), rail = Color3.fromHex("#FFC642"), inner = Color3.fromHex("#FFC642") }
	local PATH_RESEARCH = { slab = Color3.fromHex("#A3BFD4"), base = Color3.fromHex("#14324A"), rail = Color3.fromHex("#35C9F2"), inner = Color3.fromHex("#35C9F2") }
	local PATH_UPGRADE = { slab = Color3.fromHex("#B7A9D6"), base = Color3.fromHex("#241638"), rail = Color3.fromHex("#A855F7"), inner = Color3.fromHex("#A855F7") }
	-- v8.23: аллея «пульт → выход» (PathMain и GateWalk после излома) — цвета
	-- забора участка (theme.fence; те же hex, что MapConfig.Plots.fenceColor):
	-- плита-дорожка под мрамором и её окантовка, неоновые канты, жила и печати.
	local PATH_GATE = {
		slab = theme.fence,
		base = Color3.fromHex("#161E2E"),
		rail = theme.fence,
		inner = theme.fence,
	}
	local PATH_GATE_MEDAL = lighten(theme.fence, 0.5) -- v8.23: светлая половина печати — в тон забора
	local pathSlabC = { PathMain = PATH_GATE.slab, PathSideL = PATH_BANK.slab, PathSideR = PATH_RESEARCH.slab, PathBack = PATH_UPGRADE.slab }

	-- 5. Дорожки с верхом 1.16; бордюры расположены рядом, не поверх полотна.
	-- v7.9: фабрики остаются на штатных местах из MapConfig (расстояние между
	-- фабриками не меняется — сдвиг v7.8 отменён), а дорожки по-прежнему
	-- строятся от фактической кромки ступеней и примыкают к безелю по всей ширине.
	local labFrames = {}
	for _, key in { "Money", "Research", "Upgrade" } do
		local L = P.Labs[key]
		labFrames[key] = frame * CFrame.new(L.offset) * CFrame.Angles(0, math.rad(L.rotY), 0)
	end
	-- Координата внешней кромки входной ступени фабрики в системе участка.
	local function factoryOuterStep(key: string): Vector3
		local L = P.Labs[key]
		local zEdge = -(L.size.Z / 2 + P.EntryStepOuterOffset + P.EntryStepOuterDepth / 2)
		return (frame:ToObjectSpace(labFrames[key] * CFrame.new(0, 0, zEdge))).Position
	end

	-- v7.6: каждая дорожка продолжается фартуком на 2.2 студа под безель
	-- площади (r<20; верх безеля 1.24 выше 1.16/1.08) — прямой торец больше
	-- не оставляет травяных клиньев между дорожкой и окружностью.
	local PATH_APRON = 2.2
	local function extendTowardPlaza(a0: number, a1: number): (number, number)
		if math.abs(a0) < math.abs(a1) then
			return a0 - (if a0 > 0 then PATH_APRON else -PATH_APRON), a1
		end
		return a0, a1 + (if a1 > 0 then -PATH_APRON else PATH_APRON)
	end
	local pathLabKey = { PathSideL = "Money", PathSideR = "Research", PathBack = "Upgrade" }
	for _, path in P.Paths do
		-- Продольная ось дорожки: боковые идут вдоль X, главная аллея и
		-- тыловая — вдоль Z (раньше ось угадывалась по длине сторон и
		-- боковые дорожки ошибочно удлинялись по ширине!).
		local alongX = (path.name == "PathSideL" or path.name == "PathSideR")
		if not alongX and path.name ~= "PathMain" and path.name ~= "PathBack" then
			alongX = math.abs(path.x1 - path.x0) >= math.abs(path.z1 - path.z0)
		end
		local bx0, bx1, bz0, bz1 = path.x0, path.x1, path.z0, path.z1
		-- Внешний торец — точно по кромке ступеней фабрики.
		local labKey = pathLabKey[path.name]
		if labKey then
			local p = factoryOuterStep(labKey)
			if alongX then
				if math.abs(bx0) > math.abs(bx1) then bx0 = p.X else bx1 = p.X end
			else
				if math.abs(bz0) > math.abs(bz1) then bz0 = p.Z else bz1 = p.Z end
			end
		end
		-- Фартук к площади — строго по продольной оси (ширина и центр не меняются).
		if alongX then
			bx0, bx1 = extendTowardPlaza(bx0, bx1)
		else
			bz0, bz1 = extendTowardPlaza(bz0, bz1)
		end
		local cx = (bx0 + bx1) / 2
		local cz = (bz0 + bz1) / 2
		if path.name ~= "PathMain" then
			-- v8.22: PathMain рисуется ниже наклонной плоскостью (внутри участка;
			-- снаружи, после выхода из базы, — простая серая дорожка двора GateWalk).
			surfacePart(frame, cx, cz, Vector3.new(bx1 - bx0, 0.16, bz1 - bz0), pathTop, pathSlabC[path.name] or pathC, Enum.Material.SmoothPlastic, path.name, model, true)
		end
	end

	-- 5а. v8.24: аллея внутри участка от ворот до площади — плоская плита
	-- (верх 1.16 в локальной системе участка = 0.76 в мире) цвета забора
	-- (theme.fence), тёмный мрамор 7.2, неоновые канты и жила того же цвета,
	-- печати в тон забора. Торец плиты — точно в линии ворот; снаружи (после
	-- выхода из базы) мрамора нет: там дорожка двора GateWalk (тоже цвета
	-- забора) с клином GateWalkKink, который примыкает к торцу заподлицо по
	-- всей ширине 14 и уходит по лучу к телепорт-паду (излом, как до v8.20).
	do
		-- v8.24: аллея внутри участка плоская (bank = 0): верх PathMain 1.16 в
		-- локальной системе = 0.76 в мире, ровно как у клина GateWalkKink —
		-- дорожки у ворот сходятся заподлицо по всей ширине 14.
		local bank = 0
		local nVec = Vector3.new(-bank, 1, 0).Unit
		local vX = Vector3.new(1, bank, 0).Unit
		local vZ = Vector3.new(0, 0, 1)
		local function bankPart(name: string, topCenter: Vector3, sx: number, sz: number, thick: number, color: Color3, material: Enum.Material, collide: boolean?, shadow: boolean?): Part
			return part({
				pos = frame * CFrame.fromMatrix(topCenter - nVec * (thick / 2), vX, nVec, vZ),
				size = Vector3.new(sx, thick, sz),
				color = color, material = material, name = name,
				collide = collide == true, shadow = shadow == true, parent = model,
			})
		end
		local pz = P.PlazaOffsetZ or 0
		local trimR = P.PlazaTrim or 20
		local z0, z1 = -half, pz - 19.05
		local len = z1 - z0
		local cz = (z0 + z1) / 2
		-- плита 14: от линии ворот (z = −half, торец точно в плоскости ворот —
		-- к нему вплотную примыкает клин GateWalkKink) до круга площади (край
		-- уходит под безель). Торец не выступает за участок: в плоскости ворот
		-- он стыкуется с клином, а не с цоколем.
		local slabEnd = pz - trimR + 2.0
		local slabZ0 = z0
		local slabLen = slabEnd - slabZ0
		bankPart("PathMain", Vector3.new(0, pathTop, (slabZ0 + slabEnd) / 2), 14, slabLen, 0.26, PATH_GATE.slab, Enum.Material.SmoothPlastic, true, true)
		bankPart("PathMainRunner", Vector3.new(0, 1.20, cz), 7.2, len, 0.10, PATH_GATE.base, Enum.Material.Marble)
		for _, sx in { -1, 1 } do
			local px = sx * 3.49
			local pipeEnd = pz - math.sqrt(trimR * trimR - px * px) + 0.05
			local pLen = pipeEnd - z0
			bankPart("PathMainPiping", Vector3.new(px, 1.225 + bank * px, z0 + pLen / 2), 0.22, pLen, 0.06, PATH_GATE.inner, Enum.Material.Neon)
		end
		local spine = bankPart("PathMainSpine", Vector3.new(0, 1.27, cz), 0.16, len, 0.08, PATH_GATE.rail, Enum.Material.Neon)
		MapBuilder.tag(spine, "Pulse")
		spine:SetAttribute("PulseAmount", 0.06)
		local vX45 = (vX + vZ).Unit
		local vZ45 = (vX - vZ).Unit
		for _, mz in { z0 + len * 0.223, z0 + len * 0.777 } do
			part({
				pos = frame * CFrame.fromMatrix(Vector3.new(0, pathTop + 0.13, mz) - nVec * 0.05, vX45, nVec, vZ45),
				size = Vector3.new(2.0, 0.10, 2.0),
				color = PATH_GATE.rail, material = Enum.Material.Metal, -- v8.23: цвет забора
				name = "PathMainMedalRim", shadow = false, parent = model,
			})
			part({
				pos = frame * CFrame.fromMatrix(Vector3.new(0, pathTop + 0.16, mz) - nVec * 0.05, vX45, nVec, vZ45),
				size = Vector3.new(1.5, 0.10, 1.5),
				color = PATH_GATE_MEDAL, material = Enum.Material.Marble, -- v8.23: светлый тон забора
				name = "PathMainMedal", shadow = false, parent = model,
			})
			topDisc(frame, 0, mz, 0.62, 0.06, pathTop + 0.19, PATH_GATE.rail, Enum.Material.Neon, "PathMainMedalDot", model)
		end
	end
	-- 5б. v7.3 «Ковры трёх цехов»: цветные дорожки от ступеней фабрик до
	-- безеля площади — продолжение внутренних аллей (те же мраморы и неон).
	-- v8.13: те же форма и материалы, а цвета — своих фабрик.
	local pathThemes = {
		PathSideL = PATH_BANK,
		PathSideR = PATH_RESEARCH,
		PathBack  = PATH_UPGRADE,
	}
	do
		local sideEndInner = 19.05
		local plazaZ = P.PlazaOffsetZ or 0
		local function buildCarpet(pathName: string, a0: number, a1: number, alongZ: boolean)
			local theme = pathThemes[pathName]
			if not theme then return end
			local function strip(partName: string, alongC: number, latC: number, alongLen: number, latW: number, topY: number, thick: number, color: Color3, material: Enum.Material, opts: { [string]: any }?)
				if alongZ then
					return plotSlab(partName, latC, alongC, latW, alongLen, topY, thick, color, material, opts)
				end
				return plotSlab(partName, alongC, plazaZ + latC, alongLen, latW, topY, thick, color, material, opts)
			end
			local mid = (a0 + a1) / 2
			local len = math.abs(a1 - a0)
			local dir = if a1 > a0 then 1 else -1
			strip("PathRunner", mid, 0, len, 7.2, 1.20, 0.10, theme.base, Enum.Material.Marble)
			for _, s in { -1, 1 } do
				strip("PathPiping", mid, s * 3.49, len, 0.22, 1.225, 0.06, theme.inner, Enum.Material.Neon)
			end
			strip("PathSpine", mid, 0, len, 0.16, 1.27, 0.08, theme.rail, Enum.Material.Neon, { pulse = 0.06 })
			-- Печать ровно по центру ковра (симметрично относительно ступеней и площади).
			local a = mid
			strip("PathMedalRim", a, 0, 2.0, 2.0, 1.29, 0.10, brassHi, Enum.Material.Metal, { yaw = math.rad(45) })
			strip("PathMedal", a, 0, 1.5, 1.5, 1.32, 0.10, cream, Enum.Material.Marble, { yaw = math.rad(45) })
			local mdx, mdz = 0, a
			if not alongZ then mdx, mdz = a, plazaZ end
			topDisc(frame, mdx, mdz, 0.62, 0.06, 1.35, theme.rail, Enum.Material.Neon, "PathMedalDot", model)
		end
		local function carpetOuter(key: string, alongZ: boolean): number
			local p = factoryOuterStep(key)
			return if alongZ then p.Z else p.X
		end
		buildCarpet("PathSideL", carpetOuter("Money", false), -sideEndInner, false)
		buildCarpet("PathSideR", carpetOuter("Research", false), sideEndInner, false)
		buildCarpet("PathBack", carpetOuter("Upgrade", true), plazaZ + sideEndInner, true)
	end

	-- 6. v7.3 «Сияющий компас»: тёмный безель r=20, слоновая кость r=16,
	-- полночный центральный диск r=10 и четыре луча-стрелки к фабрикам и воротам.
	-- v8.5: центр площади/пульта сдвинут к воротам на P.PlazaOffsetZ (-18).
	local PZ = P.PlazaOffsetZ or 0
	-- v8.14: внешняя окружность площади (безель r=20) — из мрамора, как дорожки.
	topDisc(frame, 0, PZ, P.PlazaTrim * 2, 0.24, config.SurfaceLevels.PlotPlazaTrimTop, Color3.fromHex("#232D40"), Enum.Material.Marble, "PlazaTrim", model)
	topDisc(frame, 0, PZ, P.PlazaRadius * 2, 0.16, config.SurfaceLevels.PlotPlazaTop, config.color("Hub"), Enum.Material.SmoothPlastic, "Plaza", model)
	topDisc(frame, 0, PZ, P.PlazaRadius * 1.25, 0.16, config.SurfaceLevels.PlotPlazaInlayTop, Color3.fromHex("#182133"), Enum.Material.Marble, "PlazaInlay", model)

	-- v8.13: лучи-стрелки компаса — в цветах дорожек своих фабрик (и акцента у ворот).
	local axes = {
		{ a = 0,            rail = PATH_RESEARCH.rail, inner = PATH_RESEARCH.inner, base = PATH_RESEARCH.base }, -- Research (+X)
		{ a = math.pi / 2,  rail = PATH_UPGRADE.rail,  inner = PATH_UPGRADE.inner,  base = PATH_UPGRADE.base },  -- Upgrade (+Z)
		{ a = math.pi,      rail = PATH_BANK.rail,     inner = PATH_BANK.inner,     base = PATH_BANK.base },     -- Money (−X)
		{ a = -math.pi / 2, rail = PATH_GATE.rail,     inner = PATH_GATE.inner,     base = Color3.fromHex("#1A2233") }, -- Gate (−Z)
	}

	-- 6а. Безель: 8 латунных рисок (через 45°); оси свободны для дорожек-рек,
	-- диагонали отмечены бирюзовыми розетками.
	do
		for k = 2, 30, 4 do
			local a = k * (2 * math.pi / 32)
			plotSlab("PlazaBezelTick", math.cos(a) * 19.2, PZ + math.sin(a) * 19.2, 1.05, 0.24, 1.28, 0.06, brass, Enum.Material.Metal, { yaw = -a })
		end
	end

	-- 6б. Луч-стрелка, светящаяся жила и печать на каждом из четырёх направлений.
	do
		local rc = 12.40
		for _, ax in axes do
			local ux, uz = math.cos(ax.a), math.sin(ax.a)
			-- Луч через безель: река цеха пересекает тёмное кольцо площади.
			local rayMid, rayLen = (20.35 + 15.60) / 2, 20.35 - 15.60
			plotSlab("PlazaBezelRay", ux * rayMid, PZ + uz * rayMid, rayLen, 0.34, 1.29, 0.10, ax.rail, Enum.Material.Neon, { yaw = -ax.a, pulse = 0.06 })
			-- Трёхслойная стрелка-ромб: латунь → тёмный мрамор → цветное ядро.
			plotSlab("PlazaArmRim", ux * rc, PZ + uz * rc, 5.02, 5.02, 1.44, 0.16, brass, Enum.Material.Metal, { yaw = math.rad(45) })
			plotSlab("PlazaArmBase", ux * rc, PZ + uz * rc, 4.58, 4.58, 1.46, 0.16, ax.base, Enum.Material.Marble, { yaw = math.rad(45) })
			plotSlab("PlazaArmCore", ux * rc, PZ + uz * rc, 3.06, 3.06, 1.48, 0.16, ax.rail, Enum.Material.SmoothPlastic, { yaw = math.rad(45) })
			local rs0, rs1 = 8.75, 15.60
			plotSlab("PlazaArmSpine", ux * ((rs0 + rs1) / 2), PZ + uz * ((rs0 + rs1) / 2), rs1 - rs0, 0.26, 1.54, 0.12, ax.inner, Enum.Material.Neon, { yaw = -ax.a, pulse = 0.06 })
			topDisc(frame, ux * rc, PZ + uz * rc, 1.9, 0.14, 1.51, brassHi, Enum.Material.Metal, "PlazaArmSealRim", model)
			topDisc(frame, ux * rc, PZ + uz * rc, 1.4, 0.14, 1.56, cream, Enum.Material.Marble, "PlazaArmSeal", model)
			topDisc(frame, ux * rc, PZ + uz * rc, 0.6, 0.12, 1.60, ax.rail, Enum.Material.Neon, "PlazaArmSealDot", model)
		end
	end

	-- 6в. Розетки на диагоналях — бирюзовые печати на слоновой кости.
	do
		for _, a in { math.rad(45), math.rad(135), math.rad(225), math.rad(315) } do
			local rx, rz = math.cos(a) * 12.6, PZ + math.sin(a) * 12.6
			topDisc(frame, rx, rz, 2.9, 0.14, 1.38, brass, Enum.Material.Metal, "PlazaRosetteRim", model)
			topDisc(frame, rx, rz, 2.3, 0.14, 1.42, Color3.fromHex("#1B2434"), Enum.Material.Marble, "PlazaRosetteMid", model)
			topDisc(frame, rx, rz, 1.4, 0.12, 1.46, config.color("HubMosaicAlt"), Enum.Material.SmoothPlastic, "PlazaRosetteCore", model)
		end
	end

	-- 6г. Четыре стража-обелиска на диагоналях: тёмный камень, латунь и
	-- парящая сфера в цвете владельца участка.
	do
		for _, sx in { -1, 1 } do
			for _, sz in { -1, 1 } do
				local px, pz = sx * 15.7, PZ + sz * 15.7
				local pm = MapBuilder.model("CompassPylon", model)
				part({
					pos = frame * CFrame.new(px, 2.91, pz), size = Vector3.new(0.62, 3.82, 0.62),
					color = Color3.fromHex("#2E3A52"), material = Enum.Material.Metal,
					name = "CompassPylonShaft", collide = true, shadow = true, parent = pm,
				})
				local orb = ball({
					pos = frame * CFrame.new(px, 5.02, pz), diameter = 0.54,
					color = accent.color, material = Enum.Material.Neon,
					name = "CompassPylonOrb", parent = pm,
				})
				orb.CanCollide = false
				MapBuilder.tag(orb, "Pulse")
				orb:SetAttribute("PulseAmount", 0.14)
			end
		end
	end

	-- 7. Три фабрики на одинаковом фундаментном модуле (штатные места MapConfig).
	for _, key in { "Money", "Research", "Upgrade" } do
		local L = P.Labs[key]
		local lab = PlotBuilder.buildLab(labFrames[key], L, config, index)
		lab.Parent = model
	end

	-- 8. Тотем, указатели, процедурные деревья и фонари.
	local totem = PlotBuilder.totem(frame * CFrame.new(0, 0, PZ), index, config, model)
	totem.Parent = model
	for i, dpos in P.Decor do
		local origin = frame * CFrame.new(dpos.X, LEVELS.PlotFloorTop, dpos.Y)
		if i % 2 == 0 then
			buildTree(origin, model, 0.85 + (i % 3) * 0.12, config.color("Foliage"))
		else
			buildBush(origin, model, 0.92 + (i % 2) * 0.12, config.color("Foliage"))
		end
	end
	for _, lpos in P.Lamps do
		MapBuilder.lamp((frame * CFrame.new(lpos.X, LEVELS.PlotFloorTop, lpos.Y)).Position, accent.color, model, 7.0)
	end

	-- 9. Невидимая точка возрождения: нижняя грань касается настила.
	local spawnPart = Instance.new("SpawnLocation")
	spawnPart.Name = "PlotSpawn"
	spawnPart.Anchored = true
	spawnPart.CanCollide = false
	spawnPart.CanTouch = false
	spawnPart.CanQuery = false
	spawnPart.Transparency = 1
	spawnPart.Size = Vector3.new(8, 1, 8)
	spawnPart.Neutral = false
	spawnPart.AllowTeamChangeOnTouch = false
	spawnPart.Enabled = true
	spawnPart.Duration = 0
	local spawnPos = P.SpawnPos
	local spawnCenterY = config.SurfaceLevels.PlotFloorTop + spawnPart.Size.Y / 2
	spawnPart.CFrame = frame * CFrame.new(spawnPos.X, spawnCenterY, spawnPos.Z)
	spawnPart.Parent = model

	MapBuilder.tag(model, "Plot")
	return model
end

function PlotBuilder.buildAll(config, parent: Instance): { Model }
	MapBuilder.reset(config.Budgets.YieldEveryNParts)
	local out = {}
	for i = 1, config.Plots.Count do
		local plot = PlotBuilder.build(i, config)
		plot.Parent = parent
		out[i] = plot
	end
	return out
end

-- Подпись владельца на двустороннем табло тотема.
function PlotBuilder.setSign(plot: Model, info: { name: string?, emblem: string?, online: boolean? })
	local totem = plot:FindFirstChild("Totem")
	local board = totem and totem:FindFirstChild("TotemBoard")
	if not board then return end
	for _, gui in board:GetChildren() do
		if gui:IsA("SurfaceGui") then
			local title = gui:FindFirstChild("OwnerName") or gui:FindFirstChild("OwnerNameBack")
			if title and title:IsA("TextLabel") then
				title.Text = info.name and info.name:upper() or "СВОБОДНЫЙ УЧАСТОК"
				title.TextColor3 = info.online and Color3.new(1, 1, 1) or Color3.fromHex("#8A90A8")
			end
			local sub = gui:FindFirstChild("PlotLabel")
			if sub and sub:IsA("TextLabel") and info.emblem then sub.Text = info.emblem end
		end
	end
end

return PlotBuilder
