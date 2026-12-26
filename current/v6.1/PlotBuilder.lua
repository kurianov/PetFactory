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
		-- Золотое обрамление круглого проёма: 15 сегментов кольца.
		-- Нижний сегмент пропущен — там порог пола, а сам круглый
		-- вырез в стене идёт до пола цеха.
		local rimR = vault.holeR + 0.675
		local rimX = hx - WALL_T - 0.175
		-- v6.2.4 «vault-frame»: рама проёма — ОДНА слитная деталь.
		-- Длина сегмента 2.5 = дуга 30° (rimR×π/6 ≈ 2.34) + перекрытие:
		-- соседние сегменты садятся встык без шва и свариваются
		-- (WeldConstraint) — обод держится как единое целое.
		local collarSegs = {}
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
					-- v6.2.6: NoSnap — сегменты слитной рамы проёма хранилища.
					-- Studio snap ломал стыки (50 швов); маркер тегнего их
					-- из снап-результата, weld-сварка без него не получится.
					seg:SetAttribute("NoSnap", true)
					table.insert(collarSegs, { seg = seg, a = a })
			end
		end
		-- Сварка соседей по дуге; разрыв у порога (≈60°) не свариваем.
		for k = 1, #collarSegs - 1 do
			if collarSegs[k + 1].a - collarSegs[k].a < math.rad(45) then
				local weld = Instance.new("WeldConstraint")
				weld.Part0 = collarSegs[k].seg
				weld.Part1 = collarSegs[k + 1].seg
				weld.Parent = collarSegs[k].seg
			end
		end
		if #collarSegs >= 2 then
			local first, last = collarSegs[1], collarSegs[#collarSegs]
			if first.a + math.rad(360) - last.a < math.rad(45) then
				local weld = Instance.new("WeldConstraint")
				weld.Part0 = last.seg
				weld.Part1 = first.seg
				weld.Parent = last.seg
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
		for i = 1, 3 do
			local strip = part({
				pos = cf * CFrame.new(ax0 + (ax1 - ax0) * i / 4, ceilY - 0.42, midZ),
				size = Vector3.new(0.34, 0.16, depth - 2.4),
				color = accent, material = Enum.Material.Neon,
				name = "VaultCeilStrip", parent = m,
			})
			strip.CanCollide = false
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
	local frameColor = config.color("Shell4")
	local pilasterColor = config.color("Pilaster")
	local frontFace = -(hz + 0.42)

	-- Портал двери.
	for _, sx in { -1, 1 } do
		part({
			pos = cf * CFrame.new(sx * (DOOR_W / 2 + 0.35), (FLOOR_TOP + DOOR_TOP) / 2, frontFace),
			size = Vector3.new(0.50, DOOR_TOP - FLOOR_TOP, 0.28),
			color = frameColor, material = Enum.Material.Metal,
			name = "DoorJamb", shadow = true, parent = m,
		})
	end
	part({
		pos = cf * CFrame.new(0, DOOR_TOP + 0.40, frontFace),
		size = Vector3.new(DOOR_W + 1.0, 0.32, 0.28),
		color = frameColor, material = Enum.Material.Metal,
		name = "DoorLintelTrim", shadow = true, parent = m,
	})
	part({
		pos = cf * CFrame.new(0, FLOOR_TOP + 0.10, -(hz + 0.72)),
		size = Vector3.new(DOOR_W - 0.20, 0.20, 1.00),
		color = config.color("Shell3"), material = Enum.Material.Metal,
		name = "Threshold", collide = true, shadow = true, parent = m,
	})

	-- Пилястры: широкий фасад расчленён на четыре вертикальных поля.
	for _, sx in { -1, 1 } do
		for _, dx in { 11.0 } do
			local px = sx * (DOOR_W / 2 + dx)
			part({
				pos = cf * CFrame.new(px, FLOOR_TOP + (DOOR_TOP - FLOOR_TOP) / 2 + 0.6, -(hz + 0.30)),
				size = Vector3.new(1.5, DOOR_TOP - FLOOR_TOP + 1.2, 0.55),
				color = pilasterColor, material = Enum.Material.Marble,
				name = "FacadePilaster", shadow = true, parent = m,
			})
			part({
				pos = cf * CFrame.new(px, DOOR_TOP + 1.35, -(hz + 0.30)),
				size = Vector3.new(1.9, 0.45, 0.70),
				color = accent, material = Enum.Material.Metal,
				name = "FacadePilasterCap", shadow = true, parent = m,
			})
		end
	end

	-- Крупная вывеска: английское имя цеха и русский номер.
	local signText = string.format("%s\n%s  ·  №%02d", L.signEn or "PET FACTORY", L.label, plotIndex)
	local sign = part({
		pos = cf * CFrame.new(0, DOOR_TOP + 1.90, frontFace),
		size = Vector3.new(math.min(X * 0.44, 22), 2.60, 0.50),
		color = Color3.fromHex("#0E131E"), material = Enum.Material.Metal,
		name = "LabSign", shadow = true, parent = m,
	})
	doubleSidedText(sign, signText, accent, "LabSignText")

	-- Неоновая полоса над дверью.
	local doorNeon = part({
		pos = cf * CFrame.new(0, DOOR_TOP + 0.30, -(hz + 0.84)),
		size = Vector3.new(DOOR_W + 1.2, 0.14, 0.14),
		color = accent, material = Enum.Material.Neon,
		name = "DoorNeon", parent = m,
	})
	doorNeon.CanCollide = false

	-- Две ступени: внешняя кромка точно совпадает с дорожкой.
	local stepOuterOffset = config.Plots.EntryStepOuterOffset
	local stepOuterDepth = config.Plots.EntryStepOuterDepth
	surfacePart(
		cf, 0, -(hz + stepOuterOffset), Vector3.new(DOOR_W + 4.0, 0.16, stepOuterDepth),
		LEVELS.PlotPathTop, config.color("Border"), Enum.Material.Cobblestone, "EntryStepOuter", m, true
	)
	surfacePart(
		cf, 0, -(hz + 1.36), Vector3.new(DOOR_W + 2.4, 0.16, 1.25),
		FLOOR_TOP, config.color("Stone"), Enum.Material.Cobblestone, "EntryStepInner", m, true
	)

	-- Навес над дверью.
	local canopyY = DOOR_TOP + 3.85
	local canopyZ = -(hz + 2.50)
	part({
		pos = cf * CFrame.new(0, canopyY, canopyZ),
		size = Vector3.new(DOOR_W + 10.0, 0.40, 5.00),
		color = config.color("Shell3"), material = Enum.Material.Metal,
		name = "EntryCanopy", shadow = true, parent = m,
	})
	part({
		pos = cf * CFrame.new(0, canopyY + 0.36, canopyZ),
		size = Vector3.new(DOOR_W + 9.0, 0.16, 4.80),
		color = accent, material = Enum.Material.SmoothPlastic,
		name = "CanopyCoping", shadow = true, parent = m,
	})

	-- Фонари по сторонам входа (Neon-рассеиватель, без PointLight).
	for _, sx in { -1, 1 } do
		MapBuilder.lamp(localPoint(cf, sx * 11.8, LEVELS.PlotFloorTop, -(hz + 1.35)), accent, m, 5.2)
	end

	-- Технические болларды вместо клумб.
	for _, sx in { -1, 1 } do
		local px = sx * (DOOR_W / 2 + 4.5)
		local pz = -(hz + 4.4)
		part({
			pos = cf * CFrame.new(px, LEVELS.PlotFloorTop + 0.55, pz),
			size = Vector3.new(0.5, 1.1, 0.5),
			color = config.color("Shell3"), material = Enum.Material.Metal,
			name = "Bollard", collide = true, shadow = true, parent = m,
		})
		local cap = part({
			pos = cf * CFrame.new(px, LEVELS.PlotFloorTop + 1.18, pz),
			size = Vector3.new(0.42, 0.16, 0.42),
			color = accent, material = Enum.Material.Neon,
			name = "BollardCap", parent = m,
		})
		cap.CanCollide = false
	end
end

-- ═══════════════════════════════════════════════════════════════
--  СИЛУЭТЫ: двускатная кровля банка, купол лаборатории,
--  башня-перегонка с неоновым кольцом.
-- ═══════════════════════════════════════════════════════════════
local function dressMoney(m: Model, cf: CFrame, L, config, accent: Color3, wallTop: number)
	local X, Z = L.size.X, L.size.Z
	local hx, hz = X / 2, Z / 2
	local d2 = config.color("Shell2")
	local d3 = config.color("Shell3")
	local angle = math.rad(16)
	local run = hx + 0.45
	local rise = run * math.tan(angle)
	local slopeLen = math.sqrt(run * run + rise * rise)
	local ridgeY = wallTop + rise
	local roofDepth = Z + 0.70

	for _, sx in { -1, 1 } do
		local tilt = -16 * sx
		slope({
			pos = cf * CFrame.new(sx * run / 2, wallTop + rise / 2 + 0.16, 0),
			size = Vector3.new(slopeLen, 0.24, roofDepth),
			tilt = tilt, tiltAxis = "Z",
			color = d2, material = Enum.Material.Metal,
			name = "RoofSlope", shadow = true, parent = m,
		})
		local x = sx * run * 0.58
		local y = wallTop + (run - math.abs(x)) * math.tan(angle) + 0.42
		local seam = part({
			pos = cf * CFrame.new(x, y, 0) * CFrame.Angles(0, 0, math.rad(tilt)),
			size = Vector3.new(0.16, 0.08, Z + 0.40),
			color = accent, material = Enum.Material.Neon,
			name = "RoofSeam", parent = m,
		})
		seam.CanCollide = false
	end

	-- Карниз по верхнему краю длинных стен: скаты ложатся на него, и под
	-- кровлей не остаётся щели — зал банка закрыт целиком.
	for _, sx in { -1, 1 } do
		part({
			pos = cf * CFrame.new(sx * (hx - WALL_T / 2), wallTop + 0.10, 0),
			size = Vector3.new(WALL_T + 0.26, 0.30, Z - 0.4),
			color = d3, material = Enum.Material.Metal,
			name = "RoofEaveTrim", shadow = true, parent = m,
		})
	end

	part({
		pos = cf * CFrame.new(0, ridgeY + 0.34, 0),
		size = Vector3.new(1.30, 0.36, Z + 1.0),
		color = d3, material = Enum.Material.Metal,
		name = "RoofRidge", shadow = true, parent = m,
	})

	-- Торцы: два треугольных фронтона.
	for _, sz in { -1, 1 } do
		local z = sz * (hz + 0.60)
		for _, sx in { -1, 1 } do
			part({
				pos = cf * CFrame.new(sx * run / 2, wallTop + rise / 2, z) * CFrame.Angles(0, math.rad(if sx < 0 then 90 else -90), 0),
				size = Vector3.new(0.24, rise, run),
				shape = Enum.PartType.Wedge,
				color = d2, material = Enum.Material.Metal,
				name = "GableInfill", shadow = true, parent = m,
			})
		end
		MapBuilder.beam(
			localPoint(cf, -run, wallTop + 0.16, z), localPoint(cf, 0, ridgeY + 0.16, z),
			0.22, 0.22,
			{ color = accent, material = Enum.Material.Neon, name = "GableFascia", parent = m }
		)
		MapBuilder.beam(
			localPoint(cf, 0, ridgeY + 0.16, z), localPoint(cf, run, wallTop + 0.16, z),
			0.22, 0.22,
			{ color = accent, material = Enum.Material.Neon, name = "GableFascia", parent = m }
		)
	end

	-- Эмблема-монетa над коньком.
	part({
		pos = cf * CFrame.new(0, ridgeY + 1.10, 0),
		size = Vector3.new(0.55, 1.50, 0.55),
		color = d3, material = Enum.Material.Metal,
		name = "CoinStand", shadow = true, parent = m,
	})
	cyl({
		pos = cf * CFrame.new(0, ridgeY + 2.60, 0), diameter = 6.0, height = 0.35, axis = "Z",
		color = d3, material = Enum.Material.Metal,
		name = "CoinEmblem", shadow = true, parent = m,
	})
	local face = part({
		pos = cf * CFrame.new(0, ridgeY + 2.60, -0.26),
		size = Vector3.new(4.6, 4.6, 0.12),
		color = Color3.fromHex("#10141F"), material = Enum.Material.SmoothPlastic,
		name = "CoinEmblemFace", parent = m,
	})
	doubleSidedText(face, "$", accent, "CoinEmblemText")
end

local function dressResearch(m: Model, cf: CFrame, L, config, accent: Color3, roofTop: number)
	local X, Z = L.size.X, L.size.Z
	local hx, hz = X / 2, Z / 2
	local d2 = config.color("Shell2")
	local d3 = config.color("Shell3")

	for _, sx in { -1, 1 } do
		part({
			pos = cf * CFrame.new(sx * (hx - 0.65), roofTop + 0.62, 0),
			size = Vector3.new(0.9, 1.24, Z - 1.3),
			color = d3, material = Enum.Material.Metal,
			name = "RoofParapet", shadow = true, parent = m,
		})
	end
	for _, sz in { -1, 1 } do
		part({
			pos = cf * CFrame.new(0, roofTop + 0.62, sz * (hz - 0.65)),
			size = Vector3.new(X - 1.3, 1.24, 0.9),
			color = d3, material = Enum.Material.Metal,
			name = "RoofParapet", shadow = true, parent = m,
		})
	end

	cyl({
		pos = cf * CFrame.new(0, roofTop + 0.48, 0), diameter = 19, height = 0.8,
		color = d2, material = Enum.Material.Metal,
		name = "DomeBase", shadow = true, parent = m,
	})
	local dome = ball({
		pos = cf * CFrame.new(0, roofTop + 5.15, 0),
		size = Vector3.new(18, 10.2, 18),
		color = config.color("Glass"), material = Enum.Material.Glass, transparency = 0.42,
		name = "Dome", shadow = true, parent = m,
	})
	dome.CanCollide = false
	local domeCore = ball({
		pos = cf * CFrame.new(0, roofTop + 3.3, 0), diameter = 4.2,
		color = accent, material = Enum.Material.Neon,
		name = "DomeCore", parent = m,
	})
	MapBuilder.tag(domeCore, "Pulse")
	domeCore:SetAttribute("PulseAmount", 0.05)

	for i = 0, 3 do
		local a = math.rad(i * 90)
		MapBuilder.beam(
			localPoint(cf, math.cos(a) * 8.6, roofTop + 0.82, math.sin(a) * 8.6),
			localPoint(cf, math.cos(a) * 1.1, roofTop + 9.8, math.sin(a) * 1.1),
			0.22, 0.22,
			{ color = accent, material = Enum.Material.Neon, name = "DomeRib", parent = m }
		)
	end
	cyl({
		pos = cf * CFrame.new(0, roofTop + 9.9, 0), diameter = 2.8, height = 0.38,
		color = d3, material = Enum.Material.Metal,
		name = "DomeCrown", shadow = true, parent = m,
	})
end

local function dressUpgrade(m: Model, cf: CFrame, L, config, accent: Color3, roofTop: number)
	local X, Z = L.size.X, L.size.Z
	local hx, hz = X / 2, Z / 2
	local d3 = config.color("Shell3")

	for _, sx in { -1, 1 } do
		part({
			pos = cf * CFrame.new(sx * (hx - 0.55), roofTop + 0.58, 0),
			size = Vector3.new(0.8, 1.16, Z - 1.1),
			color = d3, material = Enum.Material.Metal,
			name = "RoofParapet", shadow = true, parent = m,
		})
	end
	for _, sz in { -1, 1 } do
		part({
			pos = cf * CFrame.new(0, roofTop + 0.58, sz * (hz - 0.55)),
			size = Vector3.new(X - 1.1, 1.16, 0.8),
			color = d3, material = Enum.Material.Metal,
			name = "RoofParapet", shadow = true, parent = m,
		})
	end

	-- Неоновое кольцо-эмблема «молекулы» и шпиль с маяком.
	cyl({
		pos = cf * CFrame.new(0, roofTop + 1.40, 0), diameter = 10.2, height = 0.18,
		color = d3, material = Enum.Material.Metal,
		name = "TowerEmblemBase", shadow = true, parent = m,
	})
	local ring = cyl({
		pos = cf * CFrame.new(0, roofTop + 1.40, 0), diameter = 9.0, height = 0.24,
		color = accent, material = Enum.Material.Neon,
		name = "TowerEmblemRing", parent = m,
	})
	ring.CanCollide = false
	cyl({
		pos = cf * CFrame.new(0, roofTop + 3.20, 0), diameter = 0.42, height = 3.4,
		color = d3, material = Enum.Material.Metal,
		name = "TowerMast", shadow = true, parent = m,
	})
	local tip = ball({
		pos = cf * CFrame.new(0, roofTop + 5.10, 0), diameter = 1.3,
		color = accent, material = Enum.Material.Neon,
		name = "TowerBeacon", parent = m,
	})
	MapBuilder.tag(tip, "Pulse")
	tip:SetAttribute("PulseAmount", 0.12)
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
local function buildPropPart(m: Model, cf: CFrame, prop): BasePart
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
	--  БАНК (Money): золотая сокровищница ар-деко
	-- ═══════════════════════════════════════════════════════════════
	if L.key == "Money" then
		local gold = accent
		local brass = Color3.fromHex("#C08A1E")
		local brassD = Color3.fromHex("#7E5A16")
		local cream = Color3.fromHex("#F0E2C0")
		local emerald = Color3.fromHex("#1F6B50")
		local emeraldD = Color3.fromHex("#11382B")
		local burgundy = Color3.fromHex("#7C2038")
		local warm = Color3.fromHex("#FFE3A8")
		local walnut = Color3.fromHex("#5A3F2A")
		local roseTop = ceilY - 0.08

		local function chandelier(cx, cy, cz, r, segs, rich: boolean, lightOn: boolean)
			local plan = {}
			ringP(plan, Vector3.new(cx, cy, cz), r, segs, 0.2, brass, Enum.Material.Metal, "MkChandelierRing", { shadow = true })
			if rich then
				ringP(plan, Vector3.new(cx, cy - 0.62, cz), r * 0.55, 6, 0.13, brassD, Enum.Material.Metal, "MkChandelierInner")
			end
			for k = 0, 3 do
				local ang = (k / 4) * 2 * math.pi + math.pi / 4
				beamP(plan,
					Vector3.new(cx, cy + 0.14, cz),
					Vector3.new(cx + math.cos(ang) * r, cy + 0.14, cz + math.sin(ang) * r),
					0.11, 0.11, brass, Enum.Material.Metal, "MkChandelierSpoke")
			end
			local hub = ballP(plan, Vector3.new(cx, cy + 0.18, cz), Vector3.new(0.9, 0.62, 0.9), gold, Enum.Material.Metal, "MkChandelierHub", { shadow = true })
			if lightOn then
				hub.light = { color = warm, range = 17, brightness = 1.15 }
			end
			for k = 0, 3 do
				local ang = (k / 4) * 2 * math.pi
				local px, pz = cx + math.cos(ang) * r, cz + math.sin(ang) * r
				cylP(plan, Vector3.new(px, cy + 0.34, pz), 0.16, 0.44, "Y", cream, Enum.Material.SmoothPlastic, "MkChandelierCandle")
				ballP(plan, Vector3.new(px, cy + 0.7, pz), Vector3.new(0.38, 0.46, 0.38), warm, Enum.Material.Neon, "MkChandelierBulb", { pulse = 0.14 })
			end
			if rich then
				for k = 0, 3 do
					local ang = (k / 4) * 2 * math.pi + math.pi / 4
					local px, pz = cx + math.cos(ang) * r * 0.92, cz + math.sin(ang) * r * 0.92
					ballP(plan, Vector3.new(px, cy - 0.66, pz), Vector3.new(0.2, 0.66, 0.2), Color3.fromHex("#FFF6D8"), Enum.Material.Neon, "MkChandelierCrystal", { transparency = 0.2, pulse = 0.22 })
				end
			end
			local rodBottom = cy + 0.18
			cylP(plan, Vector3.new(cx, (roseTop + rodBottom) / 2, cz), 0.12, roseTop - rodBottom, "Y", brassD, Enum.Material.Metal, "MkChandelierChain")
			cylP(plan, Vector3.new(cx, roseTop - 0.06, cz), 0.95, 0.14, "Y", brass, Enum.Material.Metal, "MkChandelierRose", { shadow = true })
			return commit(plan)
		end
		chandelier(0, 11.95, -5.6, 2.35, 12, true, true)
		chandelier(0, 12.75, 12.0, 1.9, 8, false, true)

		local function column(x, z, baseC, shaftC, capC)
			local plan = {}
			cylP(plan, Vector3.new(x, floorY + 0.28, z), 1.1, 0.56, "Y", baseC, Enum.Material.Marble, "MkColumnBase", { shadow = true })
			local shaftBottom = floorY + 0.56
			local shaftTop = ceilY - 0.5
			cylP(plan, Vector3.new(x, (shaftBottom + shaftTop) / 2, z), 0.8, shaftTop - shaftBottom, "Y", shaftC, Enum.Material.Marble, "MkColumnShaft", { shadow = true })
			cylP(plan, Vector3.new(x, floorY + 1.08, z), 0.9, 0.22, "Y", gold, Enum.Material.Metal, "MkColumnBand")
			cylP(plan, Vector3.new(x, ceilY - 0.27, z), 1.25, 0.5, "Y", capC, Enum.Material.Metal, "MkColumnCapital", { shadow = true })
			return commit(plan)
		end
		column(-20.75, -15.0, brass, cream, brass)
		column(-20.75, 15.0, brass, cream, brass)
		column(20.75, 15.0, brass, cream, brass)

		-- Пилястры: ствол вынесен вперёд старых настенных полос (v6.2.5).
		local function pilaster(sx, z, shaftC, capC, trimC)
			local plan = {}
			local xShaft = sx * (innerX - 0.41)
			local bottom, top = floorY + 0.42, ceilY - 0.52
			-- Ствол обходит кабельный лоток (y 14.6..15.0) двумя частями.
			block(plan, Vector3.new(xShaft, (bottom + 14.5) / 2, z), Vector3.new(0.18, 14.5 - bottom, 0.92), shaftC, Enum.Material.WoodPlanks, "MkPilaster", { shadow = true })
			block(plan, Vector3.new(xShaft, (15.1 + top) / 2, z), Vector3.new(0.18, top - 15.1, 0.92), shaftC, Enum.Material.WoodPlanks, "MkPilaster", { shadow = true })
			local xb = sx * (innerX - 0.13)
			block(plan, Vector3.new(xb, floorY + 0.21, z), Vector3.new(0.26, 0.42, 1.16), capC, Enum.Material.Marble, "MkPilasterBase")
			block(plan, Vector3.new(sx * (innerX - 0.14), top + 0.21, z), Vector3.new(0.28, 0.42, 1.2), capC, Enum.Material.Metal, "MkPilasterCap")
			block(plan, Vector3.new(sx * (innerX - 0.53), (2.94 + 14.5) / 2, z), Vector3.new(0.06, 14.5 - 2.94, 0.16), trimC, Enum.Material.Metal, "MkPilasterTrim")
			return commit(plan)
		end
		for _, z in ipairs({ -13.0, -6.4, 8.4 }) do
			pilaster(-1, z, walnut, brass, gold)
		end
		for _, z in ipairs({ -12.3, -6.4, 7.9 }) do
			pilaster(1, z, walnut, brass, gold)
		end

		-- Очередь к кассе: латунные столбики с бархатными канатами.
		do
			local plan = {}
			local px = 5.95
			local pz = { -10.6, -5.6, -0.6 }
			for _, z in ipairs(pz) do
				cylP(plan, Vector3.new(px, floorY + 0.07, z), 1.0, 0.14, "Y", brassD, Enum.Material.Metal, "MkStanchionBase", { shadow = true })
				cylP(plan, Vector3.new(px, floorY + 1.12, z), 0.15, 2.1, "Y", brass, Enum.Material.Metal, "MkStanchionPost")
				ballP(plan, Vector3.new(px, floorY + 2.12, z), Vector3.new(0.3, 0.3, 0.3), gold, Enum.Material.Metal, "MkStanchionCollar")
				ballP(plan, Vector3.new(px, floorY + 2.36, z), Vector3.new(0.46, 0.46, 0.46), gold, Enum.Material.Metal, "MkStanchionTop", { shadow = true })
			end
			local ropeY = floorY + 2.3
			for i = 1, #pz - 1 do
				local z1, z2 = pz[i], pz[i + 1]
				local mid = (z1 + z2) / 2
				beamP(plan, Vector3.new(px, ropeY, z1 + 0.18), Vector3.new(px, ropeY - 0.38, mid), 0.11, 0.11, burgundy, Enum.Material.Fabric, "MkVelvetRope")
				beamP(plan, Vector3.new(px, ropeY - 0.38, mid), Vector3.new(px, ropeY, z2 - 0.18), 0.11, 0.11, burgundy, Enum.Material.Fabric, "MkVelvetRope")
			end
			commit(plan)
		end

		-- Брачные бра-светильники на стенах (тёплые шары в латуни).
		local function sconce(sx, z, withLight: boolean)
			local plan = {}
			block(plan, Vector3.new(sx * (innerX - 0.05), 8.6, z), Vector3.new(0.1, 0.9, 0.42), brassD, Enum.Material.Metal, "MkSconcePlate", { shadow = true })
			block(plan, Vector3.new(sx * (innerX - 0.26), 8.24, z), Vector3.new(0.44, 0.1, 0.1), brass, Enum.Material.Metal, "MkSconceArm")
			ballP(plan, Vector3.new(sx * (innerX - 0.56), 8.62, z), Vector3.new(0.62, 0.72, 0.62), warm, Enum.Material.Neon, "MkSconceGlobe", { pulse = 0.12, light = withLight and { color = warm, range = 13, brightness = 0.9 } or nil })
			return commit(plan)
		end
		sconce(-1, -9.6, false)
		sconce(-1, 0.0, false)
		sconce(-1, 9.6, false)
		sconce(1, -9.6, false)
		sconce(1, 5.6, false)

		-- Бархатные знамёна с золотым подбоем на верхней части задней стены.
		local function banner(x, y, z, clothC, fringeC, emblemC)
			local plan = {}
			local w, h = 2.5, 2.5
			cylP(plan, Vector3.new(x, y + h / 2 + 0.1, z), 0.16, w + 0.5, "X", brass, Enum.Material.Metal, "MkBannerRod", { shadow = true })
			block(plan, Vector3.new(x, y, z - 0.08), Vector3.new(w, h, 0.08), clothC, Enum.Material.Fabric, "MkBannerCloth", { shadow = true })
			block(plan, Vector3.new(x, y - h / 2 - 0.08, z - 0.08), Vector3.new(w, 0.2, 0.1), fringeC, Enum.Material.Metal, "MkBannerFringe")
			ballP(plan, Vector3.new(x, y + 0.15, z - 0.16), Vector3.new(0.62, 0.62, 0.2), emblemC, Enum.Material.Metal, "MkBannerEmblem")
			return commit(plan)
		end
		banner(-2.0, 14.15, 15.95, emerald, gold, gold)
		banner(5.6, 14.15, 15.95, burgundy, gold, gold)

		-- Банкирские лампы с зелёными абажурами на кассе.
		local function bankerLamp(x, z, withLight: boolean)
			local plan = {}
			local baseY = 3.56
			cylP(plan, Vector3.new(x, baseY + 0.05, z), 0.52, 0.1, "Y", gold, Enum.Material.Metal, "MkBankerLampBase")
			cylP(plan, Vector3.new(x, baseY + 0.36, z), 0.09, 0.56, "Y", brass, Enum.Material.Metal, "MkBankerLampStem")
			ballP(plan, Vector3.new(x, baseY + 0.72, z), Vector3.new(0.78, 0.4, 0.46), Color3.fromHex("#2E9E6B"), Enum.Material.Glass, "MkBankerLampShade", { transparency = 0.2, shadow = true })
			local glow = ballP(plan, Vector3.new(x, baseY + 0.55, z), Vector3.new(0.62, 0.12, 0.34), warm, Enum.Material.Neon, "MkBankerLampGlow", { pulse = 0.08 })
			if withLight then glow.light = { color = Color3.fromHex("#FFE9B8"), range = 9, brightness = 0.9 } end
			return commit(plan)
		end
		bankerLamp(16.9, -2.85, true)
		bankerLamp(17.55, 2.85, true)

		-- Золотая медаль-эмблема «$» на полу у входа.
		do
			local plan = {}
			local cx, cz = 0, -14.9
			cylP(plan, Vector3.new(cx, floorY + 0.03, cz), 1.8, 0.06, "Y", emeraldD, Enum.Material.Marble, "MkBankMedallion", { allowDoor = true })
			ringP(plan, Vector3.new(cx, floorY + 0.062, cz), 0.86, 8, 0.07, gold, Enum.Material.Neon, "MkBankMedallionRing", { allowDoor = true })
			local face = cylP(plan, Vector3.new(cx, floorY + 0.062, cz), 1.62, 0.064, "Y", Color3.fromHex("#10141F"), Enum.Material.Metal, "MkBankMedallionFace", { allowDoor = true })
			face.text = "$"
			face.textFace = Enum.NormalId.Top
			face.textColor = gold
			commit(plan)
		end

		-- Подвесные кашпо с зеленью у входа в хранилище.
		local function hangingPlant(x, y, z, leafC)
			local plan = {}
			cylP(plan, Vector3.new(x, (roseTop + y + 0.3) / 2, z), 0.07, roseTop - y - 0.3, "Y", brassD, Enum.Material.Metal, "MkHangingRod")
			cylP(plan, Vector3.new(x, y, z), 1.05, 0.5, "Y", brass, Enum.Material.Metal, "MkHangingPot", { shadow = true })
			ballP(plan, Vector3.new(x, y + 0.42, z), Vector3.new(1.5, 0.95, 1.5), leafC, Enum.Material.Grass, "MkHangingLeaves")
			ballP(plan, Vector3.new(x + 0.55, y - 0.25, z + 0.2), Vector3.new(0.55, 0.95, 0.55), Color3.fromHex("#2F7D45"), Enum.Material.Grass, "MkHangingVine")
			ballP(plan, Vector3.new(x - 0.5, y - 0.45, z - 0.15), Vector3.new(0.5, 1.1, 0.5), Color3.fromHex("#3B8F52"), Enum.Material.Grass, "MkHangingVine")
			return commit(plan)
		end
		hangingPlant(-17.2, 13.05, -13.4, Color3.fromHex("#3E8A46"))
		hangingPlant(17.2, 13.05, -13.4, Color3.fromHex("#3E8A46"))

		-- Ореховые филёнки с латунным поясом по бокам зала.
		do
			local plan = {}
			for _, sx in ipairs({ -1, 1 }) do
				for _, span in ipairs({ { -15.4, -4.4 }, { 4.4, 15.4 } }) do
					local z0, z1 = span[1], span[2]
					block(plan, Vector3.new(sx * (innerX - 0.05), 3.57, (z0 + z1) / 2), Vector3.new(0.1, 3.46, z1 - z0), walnut, Enum.Material.WoodPlanks, "MkWainscot", { shadow = true })
					block(plan, Vector3.new(sx * (innerX - 0.08), 5.4, (z0 + z1) / 2), Vector3.new(0.16, 0.16, z1 - z0), brass, Enum.Material.Metal, "MkWainscotRail")
				end
			end
			commit(plan)
		end

	-- ═══════════════════════════════════════════════════════════════
	--  ЛАБОРАТОРИЯ (Research): атом-голограммы и оранжерея
	-- ═══════════════════════════════════════════════════════════════
	elseif L.key == "Research" then
		local cyan = accent
		local ice = Color3.fromHex("#7DE8FF")
		local white = Color3.fromHex("#E8F4FB")
		local teal = Color3.fromHex("#4FD1A5")
		local violet = Color3.fromHex("#A97DF0")
		local deep = Color3.fromHex("#0C1826")
		local steel = Color3.fromHex("#8E99A8")

		-- Атом-голограмма над колбой: ядро и две наклонные орбиты.
		do
			local plan = {}
			local c = Vector3.new(0, 12.75, 11)
			local mo = { kind = "spin", amp = 0.45, period = 4, phase = 0, pivot = c, axis = Vector3.new(0, 1, 0) }
			ballP(plan, c, Vector3.new(1.15, 1.15, 1.15), ice, Enum.Material.Neon, "MkAtomNucleus", {
				motion = mo, pulse = 0.16,
				light = { color = Color3.fromHex("#8FE6FF"), range = 16, brightness = 1.1 },
			})
			local t1, t2 = math.rad(28), math.rad(32)
			local uA, vA = Vector3.new(1, 0, 0), Vector3.new(0, math.sin(t1), math.cos(t1))
			local uB, vB = Vector3.new(math.cos(t2), math.sin(t2), 0), Vector3.new(0, 0, 1)
			ring3P(plan, c, 2.5, uA, vA, 10, 0.13, cyan, Enum.Material.Neon, "MkAtomOrbit", { motion = mo })
			ring3P(plan, c, 2.5, uB, vB, 10, 0.13, ice, Enum.Material.Neon, "MkAtomOrbit", { motion = mo })
			ballP(plan, c + uA * (math.cos(0.9) * 2.5) + vA * (math.sin(0.9) * 2.5), Vector3.new(0.42, 0.42, 0.42), Color3.fromHex("#FFFFFF"), Enum.Material.Neon, "MkAtomElectron", { motion = mo })
			ballP(plan, c + uB * (math.cos(3.9) * 2.5) + vB * (math.sin(3.9) * 2.5), Vector3.new(0.42, 0.42, 0.42), violet, Enum.Material.Neon, "MkAtomElectron", { motion = mo })
			local topY = 15.22
			cylP(plan, Vector3.new(c.X, (topY + c.Y + 0.5) / 2, c.Z), 0.12, topY - c.Y - 0.5, "Y", steel, Enum.Material.Metal, "MkAtomRod", { motion = mo })
			cylP(plan, Vector3.new(c.X, topY + 0.03, c.Z), 0.8, 0.1, "Y", Color3.fromHex("#2E3A52"), Enum.Material.Metal, "MkAtomRose")
			commit(plan)
		end

		-- Гироскоп-молекула над проходом.
		do
			local plan = {}
			local c = Vector3.new(0, 11.6, -6.2)
			local mo = { kind = "spin", amp = 0.5, period = 4, phase = 0, pivot = c, axis = Vector3.new(0, 1, 0) }
			ballP(plan, c, Vector3.new(0.85, 0.85, 0.85), cyan, Enum.Material.Neon, "MkGyroCore", {
				motion = mo, pulse = 0.14,
				light = { color = Color3.fromHex("#6FD8FF"), range = 14, brightness = 1.0 },
			})
			ring3P(plan, c, 1.8, Vector3.new(1, 0, 0), Vector3.new(0, 0, 1), 8, 0.12, ice, Enum.Material.Neon, "MkGyroRing", { motion = mo })
			ring3P(plan, c, 2.15, Vector3.new(1, 0, 0), Vector3.new(0, 1, 0), 8, 0.12, violet, Enum.Material.Neon, "MkGyroRing", { motion = mo })
			ballP(plan, c + Vector3.new(math.cos(0.8) * 2.15, math.sin(0.8) * 2.15, 0), Vector3.new(0.34, 0.34, 0.34), Color3.fromHex("#FFFFFF"), Enum.Material.Neon, "MkGyroSatellite", { motion = mo })
			ballP(plan, c + Vector3.new(math.cos(2.4) * 1.8, 0, math.sin(2.4) * 1.8), Vector3.new(0.3, 0.3, 0.3), teal, Enum.Material.Neon, "MkGyroSatellite", { motion = mo })
			local topY = 15.22
			cylP(plan, Vector3.new(c.X, (topY + c.Y + 0.42) / 2, c.Z), 0.1, topY - c.Y - 0.42, "Y", steel, Enum.Material.Metal, "MkGyroRod", { motion = mo })
			cylP(plan, Vector3.new(c.X, topY + 0.03, c.Z), 0.75, 0.1, "Y", Color3.fromHex("#2E3A52"), Enum.Material.Metal, "MkGyroRose")
			commit(plan)
		end

		-- Световое кольцо-гало на потолке над проходом.
		do
			local plan = {}
			cylP(plan, Vector3.new(0, 15.1, 0), 8.8, 0.07, "Y", cyan, Enum.Material.Neon, "MkCeilHalo")
			cylP(plan, Vector3.new(0, 15.075, 0), 7.7, 0.09, "Y", deep, Enum.Material.SmoothPlastic, "MkCeilHaloInner")
			cylP(plan, Vector3.new(0, 15.05, 0), 1.5, 0.08, "Y", ice, Enum.Material.Neon, "MkCeilHaloCore", { pulse = 0.1 })
			commit(plan)
		end

		-- Вьющиеся растения у стен.
		local function vine(x, z, top, bottom, leafC)
			local plan = {}
			local n = 5
			for i = 0, n - 1 do
				local t = i / (n - 1)
				local y = top + (bottom - top) * t
				local zz = z + math.sin(i * 1.7) * 0.22
				local d = 0.52 - 0.04 * i
				local leaf = ballP(plan, Vector3.new(x, y, zz), Vector3.new(d * 0.8, d, d),
					if i % 2 == 0 then leafC else Color3.fromHex("#2F8F6A"), Enum.Material.Grass, "MkVineLeaf")
				if i == n - 1 then
					leaf.pulse = 0.16
					leaf.material = Enum.Material.Neon
					leaf.color = Color3.fromHex("#5FF2D0")
				end
			end
			cylP(plan, Vector3.new(x, (top + 0.26 + ceilY - 0.05) / 2, z), 0.07, ceilY - 0.05 - (top + 0.2), "Y", Color3.fromHex("#4A5261"), Enum.Material.Metal, "MkVineRod")
			return commit(plan)
		end
		vine(-20.9, 4.5, 13.7, 10.3, Color3.fromHex("#3E9A63"))
		vine(-20.9, 12.9, 13.7, 10.3, Color3.fromHex("#3E9A63"))
		vine(20.9, -12.6, 13.7, 10.3, Color3.fromHex("#3E9A63"))
		vine(20.9, 12.8, 13.7, 10.3, Color3.fromHex("#3E9A63"))

		-- Уголки биолюминесцентных грибов в кадках.
		local function planting(x, z, potC, rimC, capC, cap2, cap3, withLight: boolean)
			local plan = {}
			cylP(plan, Vector3.new(x, floorY + 0.6, z), 1.5, 1.2, "Y", potC, Enum.Material.Metal, "MkPlanterPot", { shadow = true })
			cylP(plan, Vector3.new(x, floorY + 1.24, z), 1.66, 0.16, "Y", rimC, Enum.Material.Metal, "MkPlanterRim")
			ballP(plan, Vector3.new(x, floorY + 1.28, z), Vector3.new(1.35, 0.3, 1.35), Color3.fromHex("#151B26"), Enum.Material.SmoothPlastic, "MkPlanterSoil")
			local yBase = floorY + 1.4
			local specs = {
				{ dx = 0.0, dz = 0.0, h = 1.05, d = 1.15, c = capC, light = withLight },
				{ dx = 0.55, dz = 0.35, h = 0.7, d = 0.8, c = cap2 },
				{ dx = -0.5, dz = 0.25, h = 0.5, d = 0.62, c = cap3 },
			}
			for _, s in ipairs(specs) do
				cylP(plan, Vector3.new(x + s.dx, yBase + s.h / 2, z + s.dz), 0.2, s.h, "Y", white, Enum.Material.SmoothPlastic, "MkMushroomStem", { shadow = true })
				local cap = ballP(plan, Vector3.new(x + s.dx, yBase + s.h + 0.02, z + s.dz), Vector3.new(s.d, s.d * 0.42, s.d), s.c, Enum.Material.Neon, "MkMushroomCap", { transparency = 0.12, pulse = 0.15 })
				if s.light then cap.light = { color = s.c, range = 12, brightness = 0.85 } end
			end
			return commit(plan)
		end
		planting(-20.5, -15.0, Color3.fromHex("#1C2433"), Color3.fromHex("#5FA8D8"), teal, Color3.fromHex("#7DE8FF"), violet, true)
		planting(20.5, -15.0, Color3.fromHex("#1C2433"), Color3.fromHex("#5FA8D8"), cyan, violet, teal, false)

		-- Колбы с реактивами на лабораторном столе.
		local function flask(x, yBase, z, liquidC)
			local plan = {}
			ballP(plan, Vector3.new(x, yBase + 0.48, z), Vector3.new(0.95, 0.95, 0.95), Color3.fromHex("#CFE9F5"), Enum.Material.Glass, "MkFlaskBody", { transparency = 0.38 })
			ballP(plan, Vector3.new(x, yBase + 0.36, z), Vector3.new(0.66, 0.48, 0.66), liquidC, Enum.Material.Neon, "MkFlaskLiquid", { transparency = 0.15, pulse = 0.1 })
			cylP(plan, Vector3.new(x, yBase + 1.06, z), 0.3, 0.5, "Y", Color3.fromHex("#CFE9F5"), Enum.Material.Glass, "MkFlaskNeck", { transparency = 0.35 })
			cylP(plan, Vector3.new(x, yBase + 1.34, z), 0.42, 0.12, "Y", steel, Enum.Material.Metal, "MkFlaskStopper")
			return commit(plan)
		end
		flask(-19.3, 2.65, -5.55, Color3.fromHex("#FFB347"))
		flask(-18.3, 2.65, -1.7, teal)

		-- Светящиеся научные стенды-панно на боковых стенах.
		local function wallBoard(sx, z, y, w, h, text, frameC, textColor)
			local plan = {}
			if sx > 0 then
				block(plan, Vector3.new(innerX - 0.08, y, z), Vector3.new(0.12, h + 0.3, w + 0.3), frameC, Enum.Material.Metal, "MkBoardFrame", { shadow = true })
				local face = block(plan, Vector3.new(innerX - 0.16, y, z), Vector3.new(0.06, h, w), deep, Enum.Material.SmoothPlastic, "MkBoardFace")
				face.text = text
				face.textFace = Enum.NormalId.Left
				face.textColor = textColor
			else
				block(plan, Vector3.new(-(innerX - 0.08), y, z), Vector3.new(0.12, h + 0.3, w + 0.3), frameC, Enum.Material.Metal, "MkBoardFrame", { shadow = true })
				local face = block(plan, Vector3.new(-(innerX - 0.16), y, z), Vector3.new(0.06, h, w), deep, Enum.Material.SmoothPlastic, "MkBoardFace")
				face.text = text
				face.textFace = Enum.NormalId.Right
				face.textColor = textColor
			end
			return commit(plan)
		end
		wallBoard(-1, -2.0, 11.3, 5.4, 2.2, "НАУКА · ЗНАНИЯ · ОТКРЫТИЯ", Color3.fromHex("#5FA8D8"), cyan)
		wallBoard(1, -1.5, 11.4, 4.8, 2.2, "DNA · РНК · БЕЛОК", Color3.fromHex("#5FA8D8"), ice)

		-- Неоновые магистрали-дорожки на полу (вдоль прохода).
		do
			local plan = {}
			for _, sx in ipairs({ -1, 1 }) do
				block(plan, Vector3.new(sx * 4.72, floorY + 0.035, -5.1), Vector3.new(0.14, 0.05, 19.8), teal, Enum.Material.Neon, "MkCircuitLine", { allowDoor = true, transparency = 0.1 })
				for _, z in ipairs({ -12.5, -8.0, -3.5, 1.0 }) do
					block(plan, Vector3.new(sx * 4.72, floorY + 0.036, z), Vector3.new(0.42, 0.055, 0.42), ice, Enum.Material.Neon, "MkCircuitNode", { allowDoor = true, rot = CFrame.Angles(0, math.rad(45), 0) })
				end
			end
			commit(plan)
		end

	-- ═══════════════════════════════════════════════════════════════
	--  БАШНЯ ДНК (Upgrade): биолюминесцентный сад эволюции
	-- ═══════════════════════════════════════════════════════════════
	else
		local violet = accent
		local purple = Color3.fromHex("#A855F7")
		local pink = Color3.fromHex("#FF6AD5")
		local teal = Color3.fromHex("#5FF2D0")
		local pale = Color3.fromHex("#E3CBFF")
		local crystalC = Color3.fromHex("#C77DFF")
		local deep = Color3.fromHex("#120A1F")
		local obsidian = Color3.fromHex("#1B1430")

		-- Вращающаяся двойная спираль ДНК над колбой.
		do
			local plan = {}
			local baseZ = 11.5
			local y0, y1 = 13.1, 15.8
			local r = 1.55
			local pv = Vector3.new(0, (y0 + y1) / 2, baseZ)
			local mo = { kind = "spin", amp = 0.55, period = 4, phase = 0, pivot = pv, axis = Vector3.new(0, 1, 0) }
			local n = 8
			for i = 0, n - 1 do
				local t = i / (n - 1)
				local y = y0 + (y1 - y0) * t
				local ang = i * 0.88
				local pa = Vector3.new(math.cos(ang) * r, y, baseZ + math.sin(ang) * r)
				local pb = Vector3.new(-math.cos(ang) * r, y, baseZ - math.sin(ang) * r)
				ballP(plan, pa, Vector3.new(0.64, 0.64, 0.64), purple, Enum.Material.Neon, "MkDnaNodeA", { motion = mo, pulse = if i % 2 == 0 then 0.12 else nil })
				ballP(plan, pb, Vector3.new(0.64, 0.64, 0.64), teal, Enum.Material.Neon, "MkDnaNodeB", { motion = mo, pulse = if i % 2 == 1 then 0.12 else nil })
				beamP(plan, pa, pb, 0.16, 0.16, pale, Enum.Material.SmoothPlastic, "MkDnaRung", { motion = mo })
			end
			local axis = cylP(plan, Vector3.new(0, (y0 + y1) / 2, baseZ), 0.14, y1 - y0 + 0.5, "Y", pale, Enum.Material.Neon, "MkDnaAxis", { motion = mo, transparency = 0.25 })
			axis.light = { color = Color3.fromHex("#E3CBFF"), range = 16, brightness = 1.05 }
			cylP(plan, Vector3.new(0, ceilY - 0.07, baseZ), 0.85, 0.12, "Y", Color3.fromHex("#2E3A52"), Enum.Material.Metal, "MkDnaRose")
			commit(plan)
		end

		-- Биолюминесцентные кадки с грибами и парящими спорами у входа.
		local function bioPlanter(x, z, capMainC, sporeC, withLight: boolean)
			local plan = {}
			cylP(plan, Vector3.new(x, floorY + 0.62, z), 1.2, 1.24, "Y", obsidian, Enum.Material.Metal, "MkBioPot", { shadow = true })
			cylP(plan, Vector3.new(x, floorY + 1.28, z), 1.34, 0.14, "Y", purple, Enum.Material.Neon, "MkBioPotRim", { transparency = 0.15, pulse = 0.1 })
			local top = floorY + 1.34
			local specs = {
				{ dx = 0.0, dz = 0.0, h = 1.15, d = 1.05, c = capMainC, light = withLight },
				{ dx = 0.28, dz = 0.16, h = 0.72, d = 0.72, c = purple },
				{ dx = -0.26, dz = 0.12, h = 0.5, d = 0.58, c = teal },
			}
			for _, s in ipairs(specs) do
				cylP(plan, Vector3.new(x + s.dx, top + s.h / 2, z + s.dz), 0.17, s.h, "Y", Color3.fromHex("#EAD9FF"), Enum.Material.SmoothPlastic, "MkBioStem")
				local cap = ballP(plan, Vector3.new(x + s.dx, top + s.h + 0.02, z + s.dz), Vector3.new(s.d, s.d * 0.44, s.d), s.c, Enum.Material.Neon, "MkBioCap", { transparency = 0.1, pulse = 0.15 })
				if s.light then cap.light = { color = s.c, range = 13, brightness = 0.9 } end
			end
			for k = 0, 1 do
				ballP(plan, Vector3.new(x + (if k == 0 then -0.45 else 0.4), top + 1.75 + k * 0.45, z + 0.1 * k), Vector3.new(0.2, 0.2, 0.2), sporeC, Enum.Material.Neon, "MkBioSpore", {
					pulse = 0.3,
					motion = { kind = "wave", amp = 0.22, period = 2.8 + k * 0.6, phase = k * 0.35, vec = Vector3.new(0, 1, 0) },
				})
			end
			return commit(plan)
		end
		-- v6.4: кадки вынесены за портал входа (x ±7.7), чтобы не спорить с ним.
		bioPlanter(-7.7, -15.3, pink, Color3.fromHex("#FFB3F0"), true)
		bioPlanter(7.7, -15.3, teal, Color3.fromHex("#A9FFEF"), true)

		-- Кристаллические друзы.
		local function crystalCluster(x, z, crystalCol, withLight: boolean)
			local plan = {}
			ballP(plan, Vector3.new(x, floorY + 0.25, z), Vector3.new(1.5, 0.5, 1.5), obsidian, Enum.Material.Slate, "MkCrystalBase", { shadow = true })
			local specs = {
				{ dx = 0, dz = 0, h = 2.5, w = 0.5, tilt = 6, yaw = 0 },
				{ dx = 0.42, dz = 0.12, h = 1.7, w = 0.38, tilt = -16, yaw = 35 },
				{ dx = -0.4, dz = 0.2, h = 1.25, w = 0.32, tilt = 18, yaw = -40 },
				{ dx = 0.1, dz = -0.4, h = 1.0, w = 0.28, tilt = -12, yaw = 100 },
			}
			for _, s in ipairs(specs) do
				local rot = CFrame.Angles(0, math.rad(s.yaw), 0) * CFrame.Angles(0, 0, math.rad(s.tilt))
				block(plan, Vector3.new(x + s.dx, floorY + 0.35 + s.h / 2, z + s.dz), Vector3.new(s.w, s.h, s.w), crystalCol, Enum.Material.Glass, "MkCrystal", { transparency = 0.22, rot = rot, shadow = true })
			end
			local core = ballP(plan, Vector3.new(x, floorY + 0.95, z), Vector3.new(0.55, 0.55, 0.55), pale, Enum.Material.Neon, "MkCrystalCore", { pulse = 0.2 })
			if withLight then core.light = { color = crystalCol, range = 13, brightness = 0.95 } end
			return commit(plan)
		end
		crystalCluster(-20.0, 1.9, crystalC, true)
		crystalCluster(20.0, 3.4, Color3.fromHex("#FF8AE2"), false)
		crystalCluster(19.8, 14.4, teal, false)
		crystalCluster(-14.6, -15.15, crystalC, false)

		-- Медузы-фонарики под потолком.
		local function jelly(x, z, bottomY, color)
			local plan = {}
			local topY = 16.28
			cylP(plan, Vector3.new(x, (topY + bottomY) / 2, z), 0.06, topY - bottomY, "Y", Color3.fromHex("#4A5261"), Enum.Material.Metal, "MkJellyRod")
			local mo = { kind = "wave", amp = 0.16, period = 3.8, phase = (math.abs(x) * 0.07 + math.abs(z) * 0.03) % 1, vec = Vector3.new(0, 1, 0) }
			ballP(plan, Vector3.new(x, bottomY, z), Vector3.new(1.15, 0.8, 1.15), color, Enum.Material.Glass, "MkJellyBell", { transparency = 0.4, motion = mo })
			ballP(plan, Vector3.new(x, bottomY - 0.02, z), Vector3.new(0.46, 0.46, 0.46), Color3.fromHex("#FFE3FF"), Enum.Material.Neon, "MkJellyCore", { pulse = 0.22, motion = mo })
			beamP(plan, Vector3.new(x - 0.32, bottomY - 0.22, z), Vector3.new(x - 0.42, bottomY - 1.1, z + 0.1), 0.07, 0.07, color, Enum.Material.Neon, "MkJellyTentacle", { transparency = 0.3, motion = mo })
			beamP(plan, Vector3.new(x + 0.32, bottomY - 0.22, z), Vector3.new(x + 0.42, bottomY - 1.0, z - 0.1), 0.07, 0.07, color, Enum.Material.Neon, "MkJellyTentacle", { transparency = 0.3, motion = mo })
			beamP(plan, Vector3.new(x, bottomY - 0.28, z), Vector3.new(x, bottomY - 1.22, z), 0.07, 0.07, color, Enum.Material.Neon, "MkJellyTentacle", { transparency = 0.3, motion = mo })
			return commit(plan)
		end
		jelly(-15.5, -14.3, 12.4, crystalC)
		jelly(15.5, -14.3, 12.4, Color3.fromHex("#FF8AE2"))
		jelly(-15.0, 14.3, 12.8, Color3.fromHex("#FF8AE2"))
		jelly(15.0, 14.3, 12.8, crystalC)

		-- Неоновые жилы на боковых стенах.
		-- Линия у стены; старую настенную полосу (y 5.85..6.15) обходит
		-- двумя отрезками, чтобы не спорить с декор-набором v6.2.5.
		local function wallLine(sx, z, y0, y1, color)
			local plan = {}
			local x = sx * (innerX - 0.06)
			if y0 < 6.2 and y1 > 5.8 then
				if 5.72 - y0 > 0.6 then
					block(plan, Vector3.new(x, (y0 + 5.72) / 2, z), Vector3.new(0.1, 5.72 - y0, 0.18), color, Enum.Material.Neon, "MkBioWallLine", { pulse = 0.1 })
				end
				block(plan, Vector3.new(x, (6.28 + y1) / 2, z), Vector3.new(0.1, y1 - 6.28, 0.18), color, Enum.Material.Neon, "MkBioWallLine", { pulse = 0.1 })
			else
				block(plan, Vector3.new(x, (y0 + y1) / 2, z), Vector3.new(0.1, y1 - y0, 0.18), color, Enum.Material.Neon, "MkBioWallLine", { pulse = 0.1 })
			end
			return commit(plan)
		end
		wallLine(-1, -14.6, 4.2, 13.8, teal)
		wallLine(-1, -3.9, 5.0, 13.4, purple)
		wallLine(-1, 1.6, 5.0, 13.4, teal)
		wallLine(-1, 8.6, 9.4, 14.0, purple)
		wallLine(1, -14.6, 4.2, 13.8, purple)
		wallLine(1, -3.9, 5.0, 13.4, teal)
		wallLine(1, 1.6, 5.0, 13.4, purple)
		wallLine(1, 8.6, 7.2, 14.0, teal)

		-- Аметистовое гало на потолке.
		do
			local plan = {}
			cylP(plan, Vector3.new(0, 16.08, -6.5), 9.6, 0.07, "Y", purple, Enum.Material.Neon, "MkCeilHalo")
			cylP(plan, Vector3.new(0, 16.055, -6.5), 8.5, 0.09, "Y", deep, Enum.Material.SmoothPlastic, "MkCeilHaloInner")
			cylP(plan, Vector3.new(0, 16.03, -6.5), 1.2, 0.08, "Y", pale, Enum.Material.Neon, "MkCeilHaloCore", { pulse = 0.1 })
			commit(plan)
		end

		-- Светящиеся линии-дорожки на полу.
		do
			local plan = {}
			for _, sx in ipairs({ -1, 1 }) do
				block(plan, Vector3.new(sx * 4.68, floorY + 0.035, -5.0), Vector3.new(0.13, 0.05, 20.0), teal, Enum.Material.Neon, "MkBioFloorLine", { allowDoor = true, transparency = 0.1 })
				for _, z in ipairs({ -12.5, -7.5, -2.5, 2.5 }) do
					block(plan, Vector3.new(sx * 4.68, floorY + 0.036, z), Vector3.new(0.36, 0.055, 0.36), Color3.fromHex("#FF8AE2"), Enum.Material.Neon, "MkBioFloorNode", { allowDoor = true, rot = CFrame.Angles(0, math.rad(45), 0) })
				end
			end
			commit(plan)
		end

		-- Девиз над экраном биолаборатории (правый верх задней стены).
		do
			local plan = {}
			block(plan, Vector3.new(12.2, 14.2, 16.0), Vector3.new(8.0, 2.3, 0.14), purple, Enum.Material.Metal, "MkQuoteFrame", { shadow = true })
			local face = block(plan, Vector3.new(12.2, 14.2, 15.91), Vector3.new(7.6, 1.9, 0.08), deep, Enum.Material.SmoothPlastic, "MkQuoteFace")
			face.text = "ЭВОЛЮЦИЯ НЕ ЖДЁТ"
			face.textFace = Enum.NormalId.Front
			face.textColor = pale
			commit(plan)
		end
	end

	-- ═══════════════════════════════════════════════════════════════
	--  v6.4 «ELEGANCE PASS»: архитектурная отделка и вторая волна
	--  декора — карнизы, потолочные балки, филёнки, порталы входа,
	--  ковровые дорожки, медальоны на полу, панно, кристаллические
	--  арки и сталактиты. Детали, намеренно наложенные поверх уже
	--  построенных ансамблей, помечены selfOk = true.
	-- ═══════════════════════════════════════════════════════════════
	local function runner(x, z0, z1, width, baseC, borderC)
		local plan = {}
		local mid = (z0 + z1) / 2
		local len = z1 - z0
		block(plan, Vector3.new(x, floorY + 0.015, mid), Vector3.new(width, 0.03, len), baseC, Enum.Material.Fabric, "MkRunner", { selfOk = true, shadow = true })
		for _, sx in ipairs({ -1, 1 }) do
			block(plan, Vector3.new(x + sx * (width / 2 - 0.11), floorY + 0.02, mid), Vector3.new(0.14, 0.04, len - 0.3), borderC, Enum.Material.Metal, "MkRunnerBorder", { selfOk = true })
		end
		for _, sz in ipairs({ -1, 1 }) do
			block(plan, Vector3.new(x, floorY + 0.02, mid + sz * (len / 2 - 0.38)), Vector3.new(width - 0.34, 0.04, 0.18), borderC, Enum.Material.Metal, "MkRunnerEnd", { selfOk = true })
		end
		return commit(plan)
	end

	local function floorMedallion(z, baseC, baseMat, ringC, faceC, glyph, glyphC)
		local plan = {}
		cylP(plan, Vector3.new(0, floorY + 0.03, z), 1.9, 0.06, "Y", baseC, baseMat, "MkFloorMedallion", { allowDoor = true })
		ringP(plan, Vector3.new(0, floorY + 0.062, z), 0.86, 8, 0.07, ringC, Enum.Material.Neon, "MkFloorMedallionRing", { allowDoor = true })
		local face = cylP(plan, Vector3.new(0, floorY + 0.062, z), 1.62, 0.064, "Y", faceC, Enum.Material.Metal, "MkFloorMedallionFace", { allowDoor = true })
		face.text = glyph
		face.textFace = Enum.NormalId.Top
		face.textColor = glyphC
		return commit(plan)
	end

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

	-- ── БАНК: тёмный орех, латунь, бархат и золото ───────────────
	if L.key == "Money" then
		local gold = accent
		local brass = Color3.fromHex("#C08A1E")
		local brassD = Color3.fromHex("#7E5A16")
		local warm = Color3.fromHex("#FFE3A8")
		local walnut = Color3.fromHex("#5A3F2A")
		local deep = Color3.fromHex("#10141F")
		local burgD = Color3.fromHex("#4E1424")

		-- Потолочные балки из тёмного ореха (кессоны над залом).
		do
			local plan = {}
			local y = ceilY - 0.28
			for _, x in ipairs({ -14.5, -7.2, 7.2, 14.5 }) do
				block(plan, Vector3.new(x, y, 0), Vector3.new(0.34, 0.34, 2 * innerZ - 0.5), walnut, Enum.Material.WoodPlanks, "MkCeilBeam", { shadow = true })
			end
			-- Поперечины — между пилястрами и подальше от подвесов.
			for _, z in ipairs({ -9.6, 6.2 }) do
				block(plan, Vector3.new(0, y + 0.02, z), Vector3.new(2 * innerX - 0.5, 0.3, 0.3), walnut, Enum.Material.WoodPlanks, "MkCeilBeam", { shadow = true })
			end
			commit(plan)
		end
		crown(brass, Enum.Material.Metal)

		-- Бархатные ковровые дорожки в боковых проходах (под столбиками очереди).
		runner(5.95, -10.9, 1.2, 1.7, burgD, gold)
		runner(-5.95, -10.9, 1.2, 1.7, burgD, gold)

		-- Панно на задней стене в латунных рамах.
		do
			local plan = {}
			local function backArt(cx, cy, w, h, text)
				block(plan, Vector3.new(cx, cy, 15.93), Vector3.new(w + 0.36, h + 0.36, 0.14), brass, Enum.Material.Metal, "MkArtFrame", { shadow = true })
				local face = block(plan, Vector3.new(cx, cy, 15.83), Vector3.new(w, h, 0.08), deep, Enum.Material.SmoothPlastic, "MkArtFace")
				face.text = text
				face.textFace = Enum.NormalId.Front
				face.textColor = gold
			end
			backArt(-14.5, 14.0, 5.2, 2.3, "ЗОЛОТО · ВАЛЮТА · КАПИТАЛ")
			backArt(19.3, 14.0, 3.8, 2.3, "ДОВЕРИЕ\nи ВЫГОДА")
			commit(plan)
		end
		-- Боковые панно: слева «ЗОЛОТОЙ СТАНДАРТ», справа «БАНКЪ · 1897».
		do
			local plan = {}
			block(plan, Vector3.new(-(innerX - 0.07), 13.6, -3.2), Vector3.new(0.14, 2.76, 5.0), brass, Enum.Material.Metal, "MkArtFrame", { shadow = true })
			local lf = block(plan, Vector3.new(-(innerX - 0.14), 13.6, -3.2), Vector3.new(0.08, 2.4, 4.6), deep, Enum.Material.SmoothPlastic, "MkArtFace")
			lf.text = "ЗОЛОТОЙ СТАНДАРТ"
			lf.textFace = Enum.NormalId.Right
			lf.textColor = gold
			block(plan, Vector3.new(innerX - 0.07, 13.6, -3.2), Vector3.new(0.14, 2.76, 5.0), brass, Enum.Material.Metal, "MkArtFrame", { shadow = true })
			local rf = block(plan, Vector3.new(innerX - 0.14, 13.6, -3.2), Vector3.new(0.08, 2.4, 4.6), deep, Enum.Material.SmoothPlastic, "MkArtFace")
			rf.text = "БАНКЪ · 1897"
			rf.textFace = Enum.NormalId.Left
			rf.textColor = gold
			commit(plan)
		end

		-- Латунные канделябры с тёплыми огнями у входа.
		local function candelabra(x, z)
			local plan = {}
			cylP(plan, Vector3.new(x, floorY + 0.09, z), 0.8, 0.18, "Y", brassD, Enum.Material.Metal, "MkCandelabraBase", { shadow = true })
			cylP(plan, Vector3.new(x, floorY + 1.16, z), 0.14, 2.14, "Y", brass, Enum.Material.Metal, "MkCandelabraStem", { shadow = true })
			for _, sx in ipairs({ -1, 1 }) do
				beamP(plan, Vector3.new(x, floorY + 1.95, z), Vector3.new(x + sx * 0.56, floorY + 2.35, z), 0.09, 0.09, brass, Enum.Material.Metal, "MkCandelabraArm")
				cylP(plan, Vector3.new(x + sx * 0.56, floorY + 2.46, z), 0.16, 0.2, "Y", brassD, Enum.Material.Metal, "MkCandelabraCup")
				ballP(plan, Vector3.new(x + sx * 0.56, floorY + 2.72, z), Vector3.new(0.3, 0.4, 0.3), warm, Enum.Material.Neon, "MkCandelabraFlame", { pulse = 0.2 })
			end
			cylP(plan, Vector3.new(x, floorY + 2.36, z), 0.16, 0.2, "Y", brassD, Enum.Material.Metal, "MkCandelabraCup")
			ballP(plan, Vector3.new(x, floorY + 2.62, z), Vector3.new(0.32, 0.44, 0.32), warm, Enum.Material.Neon, "MkCandelabraFlame", { pulse = 0.24 })
			return commit(plan)
		end
		candelabra(12.4, -15.3)
		candelabra(-12.4, -15.3)

	-- ── ЛАБОРАТОРИЯ: светлый пластик, стекло и био-неон ──────────
	elseif L.key == "Research" then
		local cyan = accent
		local ice = Color3.fromHex("#7DE8FF")
		local teal = Color3.fromHex("#4FD1A5")
		local violet = Color3.fromHex("#A97DF0")
		local deep = Color3.fromHex("#0C1826")
		local steel = Color3.fromHex("#5FA8D8")
		local panelC = Color3.fromHex("#DCE9F2")

		crown(steel, Enum.Material.Metal)
		portal(steel, cyan, Enum.Material.Metal)

		-- Светлые филёнки по низу стен + стальные пояса. Слева филёнка
		-- обходит вытяжной шкаф (z −12..−8) и стойки стеллажа.
		do
			local plan = {}
			for _, span in ipairs({ { -1, -15.4, -12.6 }, { -1, -7.4, -4.4 }, { -1, 4.4, 15.4 }, { 1, -15.4, -4.4 }, { 1, 4.4, 15.4 } }) do
				local sx, z0, z1 = span[1], span[2], span[3]
				block(plan, Vector3.new(sx * (innerX - 0.05), 3.57, (z0 + z1) / 2), Vector3.new(0.1, 3.46, z1 - z0), panelC, Enum.Material.Marble, "MkWainscot", { shadow = true })
			end
			commit(plan)
			for _, span in ipairs({ { 1, -15.4, -4.4 }, { 1, 4.4, 15.4 }, { -1, -15.4, -12.6 }, { -1, -7.4, -4.4 } }) do
				local sx, z0, z1 = span[1], span[2], span[3]
				local p2 = {}
				block(p2, Vector3.new(sx * (innerX - 0.08), 5.4, (z0 + z1) / 2), Vector3.new(0.16, 0.16, z1 - z0), steel, Enum.Material.Metal, "MkWainscotRail", { selfOk = true })
				commit(p2)
			end
		end

		-- Светлые балки-кессоны под потолком.
		do
			local plan = {}
			local y = ceilY - 0.32
			-- Продольные балки короче — не задевают вывеску на задней стене.
			for _, x in ipairs({ -7.4, 7.4 }) do
				block(plan, Vector3.new(x, y, 0), Vector3.new(0.32, 0.3, 2 * innerZ - 2.2), Color3.fromHex("#9FB8CC"), Enum.Material.Metal, "MkCeilBeam", { shadow = true })
			end
			for _, z in ipairs({ -6.9, 6.2 }) do
				block(plan, Vector3.new(0, y, z), Vector3.new(2 * innerX - 0.6, 0.3, 0.3), Color3.fromHex("#9FB8CC"), Enum.Material.Metal, "MkCeilBeam", { shadow = true })
			end
			commit(plan)
		end

		-- Неоновые дорожки-«стекловолокно» в боковых проходах.
		runner(6.1, -9.5, 4.5, 1.7, Color3.fromHex("#173A4F"), cyan)
		runner(-6.1, -9.5, 4.5, 1.7, Color3.fromHex("#173A4F"), cyan)

		-- Медальон «H₂O» на полу у входа.
		floorMedallion(-14.95, Color3.fromHex("#123A52"), Enum.Material.Marble, cyan, Color3.fromHex("#0A1420"), "H₂O", ice)

		-- Плазменные глобусы-светильники у входа.
		local function plasmaGlobe(x, z, coreC, satC)
			local plan = {}
			cylP(plan, Vector3.new(x, floorY + 0.25, z), 1.3, 0.5, "Y", Color3.fromHex("#1C2A3E"), Enum.Material.Metal, "MkPlasmaBase", { shadow = true })
			cylP(plan, Vector3.new(x, floorY + 0.95, z), 0.3, 0.9, "Y", steel, Enum.Material.Metal, "MkPlasmaStem", { shadow = true })
			ballP(plan, Vector3.new(x, floorY + 2.23, z), Vector3.new(1.5, 1.5, 1.5), Color3.fromHex("#CFE9F5"), Enum.Material.Glass, "MkPlasmaOrb", { transparency = 0.55 })
			ballP(plan, Vector3.new(x, floorY + 2.23, z), Vector3.new(0.55, 0.55, 0.55), coreC, Enum.Material.Neon, "MkPlasmaCore", { pulse = 0.22 })
			ballP(plan, Vector3.new(x + 0.34, floorY + 2.5, z - 0.16), Vector3.new(0.24, 0.24, 0.24), satC, Enum.Material.Neon, "MkPlasmaSpark", { pulse = 0.35 })
			return commit(plan)
		end
		plasmaGlobe(-14.8, -14.8, cyan, violet)
		plasmaGlobe(14.8, -14.8, ice, teal)

		-- Панно с формулами на задней стене справа.
		do
			local plan = {}
			block(plan, Vector3.new(16.2, 12.9, 15.93), Vector3.new(7.76, 2.96, 0.14), steel, Enum.Material.Metal, "MkArtFrame", { shadow = true })
			local face = block(plan, Vector3.new(16.2, 12.9, 15.83), Vector3.new(7.4, 2.6, 0.08), deep, Enum.Material.SmoothPlastic, "MkArtFace")
			face.text = "H₂O · CO₂ · O₂ · pH 7.4"
			face.textFace = Enum.NormalId.Front
			face.textColor = ice
			commit(plan)
		end

		-- Стеновые бра с ледяными шарами.
		local function sconce(sx, z, glowC)
			local plan = {}
			block(plan, Vector3.new(sx * (innerX - 0.05), 8.6, z), Vector3.new(0.1, 0.9, 0.42), steel, Enum.Material.Metal, "MkSconcePlate", { shadow = true })
			block(plan, Vector3.new(sx * (innerX - 0.26), 8.24, z), Vector3.new(0.44, 0.1, 0.1), Color3.fromHex("#2E4C66"), Enum.Material.Metal, "MkSconceArm")
			ballP(plan, Vector3.new(sx * (innerX - 0.56), 8.62, z), Vector3.new(0.62, 0.72, 0.62), glowC, Enum.Material.Neon, "MkSconceGlobe", { pulse = 0.12 })
			return commit(plan)
		end
		sconce(-1, -12.5, ice)
		sconce(-1, 5.5, ice)
		sconce(1, 5.5, cyan)
		sconce(1, 12.8, cyan)

	-- ── БАШНЯ ДНК: кристаллический готический сад ────────────────
	else
		local purple = Color3.fromHex("#A855F7")
		local pink = Color3.fromHex("#FF8AE2")
		local teal = Color3.fromHex("#5FF2D0")
		local pale = Color3.fromHex("#E3CBFF")
		local crystalC = Color3.fromHex("#C77DFF")
		local deep = Color3.fromHex("#120A1F")
		local obsidian = Color3.fromHex("#1B1430")

		crown(purple, Enum.Material.Metal)
		portal(purple, teal, Enum.Material.Metal)

		-- Тёмные филёнки с неоновым поясом (нижние жилы стен прячутся в толще).
		do
			local plan = {}
			-- Слева задний пролёт короче (до 14.4): не задевает качающийся шарик спирали.
			for _, span in ipairs({ { -1, -15.4, -4.4 }, { -1, 4.4, 14.4 }, { 1, -15.4, -4.4 }, { 1, 4.4, 15.4 } }) do
				local sx, z0, z1 = span[1], span[2], span[3]
				block(plan, Vector3.new(sx * (innerX - 0.05), 3.57, (z0 + z1) / 2), Vector3.new(0.1, 3.46, z1 - z0), Color3.fromHex("#2E2350"), Enum.Material.Marble, "MkWainscot", { selfOk = true, shadow = true })
			end
			commit(plan)
			for _, span in ipairs({ { 1, -15.4, -4.4 }, { -1, -15.4, -4.4 }, { -1, 4.4, 15.4 } }) do
				local sx, z0, z1 = span[1], span[2], span[3]
				local p2 = {}
				block(p2, Vector3.new(sx * (innerX - 0.08), 5.4, (z0 + z1) / 2), Vector3.new(0.16, 0.16, z1 - z0), purple, Enum.Material.Metal, "MkWainscotRail", { selfOk = true })
				commit(p2)
			end
		end

		-- Кристаллические арки-стрельчатые своды поперёк зала.
		local function arch(z, glowC)
			local plan = {}
			-- Пяты арок — на x ±20.0, впереди кабельных лотков (x ±20.25..20.75).
			local a = Vector3.new(-(innerX - 1.12), 12.4, z)
			local b = Vector3.new(-9.8, 14.9, z)
			local c = Vector3.new(0, 15.95, z)
			local d = Vector3.new(9.8, 14.9, z)
			local e = Vector3.new(innerX - 1.12, 12.4, z)
			local down = Vector3.new(0, -0.19, 0)
			for _, s in ipairs({ { a, b }, { b, c }, { c, d }, { d, e } }) do
				beamP(plan, s[1], s[2], 0.3, 0.3, Color3.fromHex("#2A2048"), Enum.Material.Slate, "MkArchBeam", { selfOk = true, shadow = true })
				beamP(plan, s[1] + down, s[2] + down, 0.1, 0.1, glowC, Enum.Material.Neon, "MkArchGlow", { selfOk = true, pulse = 0.08 })
			end
			return commit(plan)
		end
		arch(-6.8, teal)
		arch(-13.0, pink)

		-- Светящиеся сталактиты под потолком.
		local function stalactite(x, z, color)
			local plan = {}
			ballP(plan, Vector3.new(x, ceilY - 0.34, z), Vector3.new(1.5, 0.6, 1.5), obsidian, Enum.Material.Slate, "MkStalactiteBase", { shadow = true })
			local specs = {
				{ dx = 0, dz = 0, len = 1.45, w = 0.36, tilt = 4, yaw = 0 },
				{ dx = 0.38, dz = 0.16, len = 1.0, w = 0.28, tilt = -14, yaw = 30 },
				{ dx = -0.34, dz = 0.1, len = 0.8, w = 0.24, tilt = 13, yaw = -35 },
			}
			for _, s in ipairs(specs) do
				local rot = CFrame.Angles(0, math.rad(s.yaw), 0) * CFrame.Angles(0, 0, math.rad(s.tilt))
				block(plan, Vector3.new(x + s.dx, ceilY - 0.5 - s.len / 2, z + s.dz), Vector3.new(s.w, s.len, s.w), color, Enum.Material.Glass, "MkStalactite", { transparency = 0.2, rot = rot, shadow = true })
			end
			ballP(plan, Vector3.new(x, ceilY - 1.98, z), Vector3.new(0.26, 0.26, 0.26), pale, Enum.Material.Neon, "MkStalactiteTip", { pulse = 0.16 })
			return commit(plan)
		end
		stalactite(-17.2, -3.0, crystalC)
		stalactite(17.2, -3.4, pink)
		stalactite(-17.4, 4.6, crystalC)
		stalactite(17.0, 4.8, pink)

		-- Кристаллы, растущие из боковых стен.
		local function wallCrystal(sx, z, y, color)
			local plan = {}
			block(plan, Vector3.new(sx * (innerX - 0.55), y, z), Vector3.new(0.42, 1.75, 0.42), color, Enum.Material.Glass, "MkWallCrystal", { transparency = 0.22, rot = CFrame.Angles(0, 0, math.rad(sx * 22)), shadow = true })
			block(plan, Vector3.new(sx * (innerX - 0.5), y - 0.35, z + 0.52), Vector3.new(0.3, 1.15, 0.3), color, Enum.Material.Glass, "MkWallCrystal", { transparency = 0.22, rot = CFrame.Angles(0, 0, math.rad(sx * 32)), shadow = true })
			ballP(plan, Vector3.new(sx * (innerX - 0.36), y + 0.1, z - 0.12), Vector3.new(0.34, 0.34, 0.34), pale, Enum.Material.Neon, "MkWallCrystalCore", { pulse = 0.2 })
			return commit(plan)
		end
		wallCrystal(-1, -11.2, 9.8, crystalC)
		wallCrystal(-1, 4.8, 9.8, crystalC)
		wallCrystal(1, -9.5, 9.8, pink)
		wallCrystal(1, 4.8, 9.8, crystalC)

		-- Неоновые дорожки в боковых проходах.
		runner(6.0, -9.8, 4.5, 1.7, Color3.fromHex("#2A1C44"), teal)
		runner(-6.0, -9.8, 4.5, 1.7, Color3.fromHex("#2A1C44"), teal)

		-- Медальон «DNA» на полу у входа.
		floorMedallion(-14.95, obsidian, Enum.Material.Marble, pink, deep, "DNA", pale)

		-- Кристаллические обелиски, фланкирующие колбу.
		local function obelisk(x, z, crystalCol)
			local plan = {}
			ballP(plan, Vector3.new(x, floorY + 0.25, z), Vector3.new(1.3, 0.5, 1.3), obsidian, Enum.Material.Slate, "MkObeliskBase", { shadow = true })
			block(plan, Vector3.new(x, floorY + 2.15, z), Vector3.new(0.46, 3.3, 0.46), crystalCol, Enum.Material.Glass, "MkObelisk", { transparency = 0.25, shadow = true })
			cylP(plan, Vector3.new(x, floorY + 2.1, z), 0.2, 3.0, "Y", pale, Enum.Material.Neon, "MkObeliskCore", { transparency = 0.3, pulse = 0.12 })
			ballP(plan, Vector3.new(x, floorY + 3.95, z), Vector3.new(0.42, 0.42, 0.42), teal, Enum.Material.Neon, "MkObeliskTip", { pulse = 0.22 })
			return commit(plan)
		end
		obelisk(-5.8, 12.4, crystalC)
		obelisk(5.8, 12.4, crystalC)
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
							chk(name .. " × ячейка слота " .. cell.index, overlap(b, cell))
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

				-- 4г. v6.2.4: обод хранилища слитный + бюджеты красоты.
				if L.vault then
					local CD = config.VaultDoor
					local collar = {}
					for _, item in factory:GetDescendants() do
						if item:IsA("BasePart") and item.Name == "VaultCollar" then
							table.insert(collar, item)
						end
					end
					checks += 1
					if #collar ~= CD.Frame.Segments then
						table.insert(problems, string.format(
							"Plot %02d/%s: обод хранилища — %d сегментов (нужно %d)",
							plot:GetAttribute("PlotIndex") or 0, key, #collar, CD.Frame.Segments))
					end
					if #collar == CD.Frame.Segments then
						-- однородность: единый цвет и материал
						local uniform = true
						for _, seg in collar do
							if seg.Color ~= collar[1].Color or seg.Material ~= collar[1].Material then
								uniform = false
							end
						end
						checks += 1
						if not uniform then
							table.insert(problems, string.format("Plot %02d/%s: сегменты обода разного цвета/материала", plot:GetAttribute("PlotIndex") or 0, key))
						end
						-- стыки встык: соседи по дуге пересекаются (шва нет)
						local v = L.vault
						local withAngle = {}
						for _, seg in collar do
							local b = partBox(factoryFrame, seg)
							local ang = math.atan2((b.y0 + b.y1) / 2 - v.holeY, (b.z0 + b.z1) / 2 - v.doorZ)
							if ang < 0 then ang = ang + 2 * math.pi end
							table.insert(withAngle, { ang = ang, box = b })
						end
						table.sort(withAngle, function(a, b) return a.ang < b.ang end)
						for i = 1, #withAngle do
							local nxt = withAngle[i % #withAngle + 1]
							local gapAng = nxt.ang - withAngle[i].ang
							if gapAng < 0 then gapAng = gapAng + 2 * math.pi end
							if gapAng < math.rad(45) then -- разрыв у порога (≈60°) не стык
								checks += 1
								local a, b = withAngle[i].box, nxt.box
								if math.min(a.x1, b.x1) - math.max(a.x0, b.x0) <= 0
									or math.min(a.y1, b.y1) - math.max(a.y0, b.y0) <= 0
									or math.min(a.z1, b.z1) - math.max(a.z0, b.z0) <= 0 then
									table.insert(problems, string.format(
										"Plot %02d/%s: шов обода между сегментами %.0f° и %.0f°",
										plot:GetAttribute("PlotIndex") or 0, key,
										math.deg(withAngle[i].ang), math.deg(nxt.ang)))
								end
							end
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
					if key == "Money" then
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
		--    в боксе участка 158×158. Забор/ворота стоят на границе:
		--    допуск Plots.AuditEpsilon (0.2 — колпак FenceCap выступает
		--    на 0.15 по дизайну). Ловит и вылет данных, и вылет движения.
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
		MapBuilder.slot(labFrame * CFrame.new(cell.x, 0, cell.z), i, accent, floorColor, config, slots, L.key)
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

function PlotBuilder.totem(plotFrame: CFrame, index: number, config, parent: Instance): Model
	local m = MapBuilder.model("Totem", parent)
	local accent = config.Plots.accent(index)

	topDisc(plotFrame, 0, 0, 17, 0.34, 1.52, config.color("Stone"), Enum.Material.Cobblestone, "TotemBase", m)
	local ring = topDisc(plotFrame, 0, 0, 12, 0.16, 1.68, accent.color, Enum.Material.Neon, "TotemRing", m)
	ring.CanCollide = false
	MapBuilder.tag(ring, "Pulse")
	ring:SetAttribute("PulseAmount", 0.12)

	part({
		pos = plotFrame * CFrame.new(0, 4.48, 0), size = Vector3.new(4.2, 5.6, 4.2),
		color = darken(accent.color, 0.16), material = Enum.Material.SmoothPlastic,
		name = "TotemPillar", collide = true, shadow = true, parent = m,
	})
	part({
		pos = plotFrame * CFrame.new(0, 8.4, -1.8), size = Vector3.new(17.2, 1.0, 4.8),
		color = darken(accent.color, 0.28), material = Enum.Material.Metal,
		name = "TotemShoulder", shadow = true, parent = m,
	})
	part({
		pos = plotFrame * CFrame.new(0, 10.9, -2.8), size = Vector3.new(16.5, 8.0, 0.62),
		color = darken(accent.color, 0.28), material = Enum.Material.SmoothPlastic,
		name = "TotemFrame", shadow = true, parent = m,
	})
	local board = part({
		pos = plotFrame * CFrame.new(0, 10.9, -3.18), size = Vector3.new(15.6, 7.15, 0.28),
		color = Color3.fromHex("#0E131E"), material = Enum.Material.SmoothPlastic,
		name = "TotemBoard", parent = m,
	})
	local title, gui = addTextFace(board, Enum.NormalId.Front, "СВОБОДНЫЙ УЧАСТОК", Color3.new(1, 1, 1), "OwnerName")
	title.Position = UDim2.fromScale(0.18, 0.06)
	title.Size = UDim2.fromScale(0.80, 0.35)
	local backTitle = addTextFace(board, Enum.NormalId.Back, "СВОБОДНЫЙ УЧАСТОК", Color3.new(1, 1, 1), "OwnerNameBack")
	backTitle.Position = UDim2.fromScale(0.02, 0.06)
	backTitle.Size = UDim2.fromScale(0.96, 0.35)

	local sub = Instance.new("TextLabel")
	sub.Name = "PlotLabel"
	sub.Size = UDim2.fromScale(0.82, 0.25)
	sub.Position = UDim2.fromScale(0.16, 0.45)
	sub.BackgroundTransparency = 1
	sub.Font = Enum.Font.FredokaOne
	sub.TextScaled = true
	sub.TextColor3 = accent.color
	sub.TextStrokeColor3 = Color3.fromHex("#0A0D15")
	sub.TextStrokeTransparency = 0.35
	sub.Text = string.format("%s · №%02d", accent.name, index)
	sub.Parent = gui

	local prod = Instance.new("TextLabel")
	prod.Name = "ProdLabel"
	prod.Size = UDim2.fromScale(0.82, 0.2)
	prod.Position = UDim2.fromScale(0.16, 0.73)
	prod.BackgroundTransparency = 1
	prod.Font = Enum.Font.FredokaOne
	prod.TextScaled = true
	prod.TextColor3 = Color3.fromHex("#CFD4E8")
	prod.Text = "0 / мин"
	prod.Parent = gui
	addAnimalMark(m, plotFrame * CFrame.new(0, 10.9, -3.38), accent.color)

	-- Луч-маяк только косметический и не блокирует камеру.
	local beacon = part({
		pos = plotFrame * CFrame.new(0, 28, 0), size = Vector3.new(0.8, 48, 0.8),
		color = accent.color, material = Enum.Material.Neon, transparency = 0.88,
		name = "PlotBeacon", parent = m,
	})
	beacon.CanCollide = false
	beacon.CanQuery = false

	local pad = part({
		pos = plotFrame * CFrame.new(0, 1.66, -5.4), size = Vector3.new(5.5, 0.28, 5.5),
		color = accent.color, material = Enum.Material.Neon, name = "CollectPad", parent = m,
	})
	local prompt = MapBuilder.prompt(pad, "Собрать всё", "Пульт участка", Enum.KeyCode.R, 0.1)
	prompt.MaxActivationDistance = 11
	MapBuilder.tag(pad, "CollectAll")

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
--  ПОЛНЫЙ УЧАСТОК 158×158
-- ═══════════════════════════════════════════════════════════════
function PlotBuilder.build(index: number, config): Model
	local P = config.Plots
	local frame = P.frame(index)
	local accent = P.accent(index)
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
	part({
		pos = frame * CFrame.new(0, floorTop / 2, 0),
		size = Vector3.new(P.Size.X, floorTop, P.Size.Y),
		color = config.color("GroundLight"), material = Enum.Material.SmoothPlastic,
		name = "PlotFloor", collide = true, shadow = true, parent = model,
	})

	-- 2. Отмостка собрана из 8 стыкуемых плит; углы не перекрывают друг друга.
	local bw = P.BorderWidth
	local inset = half - bw / 2
	for _, sz in { -1, 1 } do
		surfacePart(frame, 0, sz * inset, Vector3.new(P.Size.X - 2 * bw, 0.16, bw), borderTop, borderC, Enum.Material.Cobblestone, "PlotBorder", model)
	end
	for _, sx in { -1, 1 } do
		surfacePart(frame, sx * inset, 0, Vector3.new(bw, 0.16, P.Size.Y - 2 * bw), borderTop, borderC, Enum.Material.Cobblestone, "PlotBorder", model)
	end
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			surfacePart(frame, sx * (half - bw / 2), sz * (half - bw / 2), Vector3.new(bw, 0.16, bw), borderTop, borderC, Enum.Material.Cobblestone, "PlotBorderCorner", model)
		end
	end

	-- 3. Цельный вид забора: секции приходят в столбы, но не пересекают их.
	local fenceBottom = floorTop
	local fenceH = P.FenceHeight
	local fenceY = fenceBottom + fenceH / 2
	local fenceColor = darken(accent.color, 0.08)
	local function fence(x: number, z: number, size: Vector3, name: string?)
		return part({
			pos = frame * CFrame.new(x, fenceY, z), size = size,
			color = fenceColor, material = Enum.Material.SmoothPlastic,
			name = name or "FencePanel", collide = true, shadow = true, parent = model,
		})
	end

	fence(0, half - ft / 2, Vector3.new(P.Size.X - 2 * postW, fenceH, ft))
	for _, sx in { -1, 1 } do
		fence(sx * (half - ft / 2), 0, Vector3.new(ft, fenceH, P.Size.Y - 2 * postW))
	end
	local gatePostCenter = gateHalf + 1.25 + 0.08
	local leftEnd = -(gatePostCenter + 1.25)
	local leftStart = -half + postW
	local frontW = leftEnd - leftStart
	for _, sx in { -1, 1 } do
		local cx = sx < 0 and (leftStart + leftEnd) / 2 or -((leftStart + leftEnd) / 2)
		fence(cx, -(half - ft / 2), Vector3.new(frontW, fenceH, ft))
	end

	-- Четыре угловые колонны и шапки вместо крестообразного нахлёста.
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			local x, z = sx * (half - postW / 2), sz * (half - postW / 2)
			part({
				pos = frame * CFrame.new(x, fenceBottom + (fenceH + 0.55) / 2, z),
				size = Vector3.new(postW, fenceH + 0.55, postW),
				color = darken(accent.color, 0.22), material = Enum.Material.SmoothPlastic,
				name = "FencePost", collide = true, shadow = true, parent = model,
			})
			part({
				pos = frame * CFrame.new(x, fenceBottom + fenceH + 0.72, z),
				size = Vector3.new(1.9, 0.30, 1.9),
				color = accent.color, material = Enum.Material.Metal,
				name = "FenceCap", shadow = true, parent = model,
			})
		end
	end

	-- 4. Ворота: симметричные колонны, ровная перемычка, двусторонняя вывеска.
	local gateZ = -(half - 1.5)
	for _, sx in { -1, 1 } do
		local gx = sx * gatePostCenter
		part({
			pos = frame * CFrame.new(gx, 4.20, gateZ), size = Vector3.new(2.5, 6.4, 2.5),
			color = darken(accent.color, 0.24), material = Enum.Material.SmoothPlastic,
			name = "GatePost", collide = true, shadow = true, parent = model,
		})
		part({
			pos = frame * CFrame.new(gx, 7.57, gateZ), size = Vector3.new(3.0, 0.34, 3.0),
			color = accent.color, material = Enum.Material.Metal,
			name = "GatePostCap", shadow = true, parent = model,
		})
	end
	part({
		pos = frame * CFrame.new(0, 8.0, gateZ), size = Vector3.new(P.GateWidth + 5.0, 1.0, 1.2),
		color = accent.color, material = Enum.Material.Metal,
		name = "GateArch", shadow = true, parent = model,
	})
	local emblem = part({
		pos = frame * CFrame.new(0, 10.15, gateZ - 0.15), size = Vector3.new(18.0, 3.0, 0.62),
		color = Color3.fromHex("#0E131E"), material = Enum.Material.SmoothPlastic,
		name = "GateEmblem", shadow = true, parent = model,
	})
	local signText = string.format("УЧАСТОК №%02d · %s", index, accent.name:upper())
	doubleSidedText(emblem, signText, accent.color, "EmblemText")
	addAnimalMark(model, frame * CFrame.new(0, 10.15, gateZ - 0.48), accent.color)

	-- 5. Дорожки с верхом 1.16; бордюры расположены рядом, не поверх полотна.
	for _, path in P.Paths do
		local cx = (path.x0 + path.x1) / 2
		local cz = (path.z0 + path.z1) / 2
		local dx = math.abs(path.x1 - path.x0)
		local dz = math.abs(path.z1 - path.z0)
		surfacePart(frame, cx, cz, Vector3.new(dx, 0.16, dz), pathTop, pathC, Enum.Material.SmoothPlastic, path.name, model, true)
		if path.name == "PathMain" then
			local alongX = dx >= dz
			if alongX then
				for _, sz in { -1, 1 } do
					surfacePart(frame, cx, cz + sz * (dz / 2 + 0.22), Vector3.new(dx, 0.12, 0.32), borderTop, borderC, Enum.Material.Cobblestone, "PathEdge", model)
				end
			else
				for _, sx in { -1, 1 } do
					surfacePart(frame, cx + sx * (dx / 2 + 0.22), cz, Vector3.new(0.32, 0.12, dz), borderTop, borderC, Enum.Material.Cobblestone, "PathEdge", model)
				end
			end
		end
	end

	-- 6. Площадь: уровни 1.24 → 1.32 → 1.40 (по 0.08 студа между верхами).
	topDisc(frame, 0, 0, P.PlazaTrim * 2, 0.24, config.SurfaceLevels.PlotPlazaTrimTop, pathC, Enum.Material.Concrete, "PlazaTrim", model)
	topDisc(frame, 0, 0, P.PlazaRadius * 2, 0.16, config.SurfaceLevels.PlotPlazaTop, config.color("Hub"), Enum.Material.SmoothPlastic, "Plaza", model)
	topDisc(frame, 0, 0, P.PlazaRadius * 1.25, 0.16, config.SurfaceLevels.PlotPlazaInlayTop, config.color("HubMosaic"), Enum.Material.Cobblestone, "PlazaInlay", model)
	for i = 0, 3 do
		local a = math.rad(i * 90)
		local x, z = math.cos(a) * 8.4, math.sin(a) * 8.4
		local tile = surfacePart(frame, x, z, Vector3.new(3.0, 0.10, 0.8), 1.48, if i % 2 == 0 then accent.color else config.color("HubMosaicAlt"), Enum.Material.SmoothPlastic, "PlazaMosaicRay", model)
		tile.CanCollide = false
		tile.CFrame = frame * CFrame.new(x, 1.43, z) * CFrame.Angles(0, -a, 0)
	end

	-- 7. Три фабрики на одинаковом фундаментном модуле.
	for _, key in { "Money", "Research", "Upgrade" } do
		local L = P.Labs[key]
		local labFrame = frame * CFrame.new(L.offset) * CFrame.Angles(0, math.rad(L.rotY), 0)
		local lab = PlotBuilder.buildLab(labFrame, L, config, index)
		lab.Parent = model
	end

	-- 8. Тотем, указатели, процедурные деревья и фонари.
	local totem = PlotBuilder.totem(frame, index, config, model)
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
