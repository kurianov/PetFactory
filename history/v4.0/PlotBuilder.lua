--!nonstrict
--[[
	PlotBuilder v4.0 «layered factories»
	Путь: ReplicatedStorage/Shared/PlotBuilder (ModuleScript)
	Зависимости: MapConfig, MapBuilder

	В v4.0 участок получил разведённые по высоте настилы, цельный забор без
	крестовых углов, животную эмблему и аккуратные входы. Все три цеха имеют
	сплошную крышу/потолок, фасадную пластику, входную группу и свой силуэт:
	монетный двор — точная двускатная крыша, монета на мачте, закреплённые шестерни;
	лаборатория — закрытая крыша, купол-обсерватория, антенна, тарелка и вентиляция;
	башня ДНК — стеклянная колба с жидкостью, каркасом, спиралями, лестницей и трубами.

	Ни одного PointLight в цехах. Материалы пола — SmoothPlastic/Concrete,
	без контрастной Grass-текстуры на больших плоскостях.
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

local WALL_T = 1.2
local DOOR_W = 14
local DOOR_TOP = 13.6
local FLOOR_TOP = LEVELS.LabFloorTop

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
	label.TextStrokeColor3 = Color3.fromHex("#141826")
	label.TextStrokeTransparency = 0.35
	label.Text = text
	label.Parent = gui
	return label, gui
end

local function doubleSidedText(prt: BasePart, text: string, color: Color3, name: string)
	addTextFace(prt, Enum.NormalId.Front, text, color, name .. "Front")
	addTextFace(prt, Enum.NormalId.Back, text, color, name .. "Back")
end

-- ═══════════════════════════════════════════════════════════════
--  КОРПУС ЦЕХА: пол, 4 неперекрывающиеся стены, цоколь, наличники,
--  пилястры, окна, карниз и сплошная плита-крыша/потолок.
--  В local space дверь всегда на −Z.
-- ═══════════════════════════════════════════════════════════════
local function buildShell(m: Model, cf: CFrame, L, config)
	local X, H, Z = L.size.X, L.size.Y, L.size.Z
	local hx, hz = X / 2, Z / 2
	local accent = config.color(L.colorKey)
	local wallColor = config.color(L.wallKey or "WallMoney")
	local floorColor = darken(accent, 0.62)
	local wallTop = H + 1.0
	local wallHeight = wallTop - FLOOR_TOP
	local roofTop = wallTop + 0.42
	local sideW = (X - 2 * WALL_T - DOOR_W) / 2

	-- Пол цеха: верх ровно FLOOR_TOP, от газона участка отделён на 0.32.
	part({
		pos = cf * CFrame.new(0, FLOOR_TOP - 0.16, 0),
		size = Vector3.new(X - 1.2, 0.32, Z - 1.2),
		color = floorColor,
		material = Enum.Material.DiamondPlate,
		name = "LabFloor",
		collide = true,
		shadow = true,
		parent = m,
	})

	local wallCenterY = FLOOR_TOP + wallHeight / 2
	local function wall(localPos: CFrame, size: Vector3, name: string)
		return part({
			pos = cf * localPos,
			size = size,
			color = wallColor,
			material = Enum.Material.SmoothPlastic,
			name = name,
			collide = true,
			shadow = true,
			parent = m,
		})
	end

	-- Задняя и боковые стены с торцами «встык», без объёма, сложенного в крест.
	wall(CFrame.new(0, wallCenterY, hz - WALL_T / 2), Vector3.new(X - 2 * WALL_T, wallHeight, WALL_T), "WallBack")
	for _, sx in { -1, 1 } do
		wall(
			CFrame.new(sx * (hx - WALL_T / 2), wallCenterY, 0),
			Vector3.new(WALL_T, wallHeight, Z - 2 * WALL_T),
			"WallSide"
		)
	end

	-- Фасад разделён на две боковые части и перемычку над дверью.
	for _, sx in { -1, 1 } do
		wall(
			CFrame.new(sx * (DOOR_W / 2 + sideW / 2), wallCenterY, -(hz - WALL_T / 2)),
			Vector3.new(sideW, wallHeight, WALL_T),
			"WallFront"
		)
	end
	local lintelH = wallTop - DOOR_TOP
	wall(
		CFrame.new(0, DOOR_TOP + lintelH / 2, -(hz - WALL_T / 2)),
		Vector3.new(DOOR_W, lintelH, WALL_T),
		"WallLintel"
	)

	-- Сплошная плита крыши: ни у лаборатории, ни у башни нет «дыры» внутрь.
	part({
		pos = cf * CFrame.new(0, wallTop + 0.21, 0),
		size = Vector3.new(X + 0.3, 0.42, Z + 0.3),
		color = darken(wallColor, 0.24),
		material = Enum.Material.Metal,
		name = "RoofDeck",
		collide = true,
		shadow = true,
		parent = m,
	})

	-- Цоколь идёт снаружи стены; его лицевая плоскость не совпадает со стеновой.
	local bandY = FLOOR_TOP + 0.44
	local bandH = 0.72
	local bandC = darken(wallColor, 0.16)
	for _, sx in { -1, 1 } do
		part({
			pos = cf * CFrame.new(sx * (hx + 0.18), bandY, 0),
			size = Vector3.new(0.36, bandH, Z - 2.0),
			color = bandC, material = Enum.Material.SmoothPlastic,
			name = "BaseCourse", shadow = true, parent = m,
		})
	end
	for _, sz in { -1, 1 } do
		part({
			pos = cf * CFrame.new(0, bandY, sz * (hz + 0.18)),
			size = Vector3.new(X - 2.0, bandH, 0.36),
			color = bandC, material = Enum.Material.SmoothPlastic,
			name = "BaseCourse", shadow = true, parent = m,
		})
	end

	-- Угловые пилястры с отдельной капителью и базой.
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			part({
				pos = cf * CFrame.new(sx * (hx + 0.22), FLOOR_TOP + wallHeight / 2, sz * (hz + 0.22)),
				size = Vector3.new(1.0, wallHeight, 1.0),
				color = darken(wallColor, 0.12), material = Enum.Material.SmoothPlastic,
				name = "Pilaster", shadow = true, parent = m,
			})
			part({
				pos = cf * CFrame.new(sx * (hx + 0.22), wallTop - 0.35, sz * (hz + 0.22)),
			size = Vector3.new(1.35, 0.36, 1.35),
			color = accent, material = Enum.Material.SmoothPlastic,
			name = "PilasterCapital", shadow = true, parent = m,
			})
		end
	end

	-- Верхний карниз и небольшие кронштейны.
	for _, sx in { -1, 1 } do
		part({
			pos = cf * CFrame.new(sx * (hx + 0.18), wallTop - 0.04, 0),
			size = Vector3.new(0.46, 0.54, Z + 0.8),
			color = accent, material = Enum.Material.SmoothPlastic,
			name = "Cornice", shadow = true, parent = m,
		})
	end
	for _, sz in { -1, 1 } do
		part({
			pos = cf * CFrame.new(0, wallTop - 0.04, sz * (hz + 0.18)),
			size = Vector3.new(X + 0.8, 0.54, 0.46),
			color = accent, material = Enum.Material.SmoothPlastic,
			name = "Cornice", shadow = true, parent = m,
		})
	end
	for i = -1, 1 do
		part({
			pos = cf * CFrame.new(i * 11, wallTop - 0.72, -(hz + 0.24)),
			size = Vector3.new(1.2, 0.8, 0.7),
			color = darken(accent, 0.18), material = Enum.Material.SmoothPlastic,
			name = "CorniceBracket", shadow = true, parent = m,
		})
	end

	-- Side windows: утопленное стекло и один металлический разделитель.
	for _, sx in { -1, 1 } do
		for _, sz in { -Z * 0.22, Z * 0.22 } do
			local wx = sx * (hx + 0.14)
			local wy = FLOOR_TOP + wallHeight * 0.52
			local glass = part({
				pos = cf * CFrame.new(wx, wy, sz),
				size = Vector3.new(0.18, 5.8, 7.2),
				color = lighten(accent, 0.5), material = Enum.Material.Glass,
				transparency = 0.32, name = "SideWindow", parent = m,
			})
			glass.CanCollide = false
			part({
				pos = cf * CFrame.new(sx * (hx + 0.29), wy, sz),
				size = Vector3.new(0.20, 0.18, 7.25),
				color = accent, material = Enum.Material.Metal,
				name = "SideWindowMullion", parent = m,
			})
		end
	end

	-- Витрины по обе стороны от двери: отдельное стекло и лаконичный наличник.
	for _, sx in { -1, 1 } do
		local wx = sx * (DOOR_W / 2 + sideW / 2)
		local wy = FLOOR_TOP + wallHeight * 0.38
		local wz = -(hz + 0.14)
		local winW = math.min(sideW - 4, 9.5)
		local glass = part({
			pos = cf * CFrame.new(wx, wy, wz),
			size = Vector3.new(winW, 5.8, 0.18),
			color = lighten(accent, 0.45), material = Enum.Material.Glass,
			transparency = 0.3, name = "FrontWindow", parent = m,
		})
		glass.CanCollide = false
		local frameZ = -(hz + 0.29)
		for _, dx in { -winW / 2 - 0.16, winW / 2 + 0.16 } do
			part({
				pos = cf * CFrame.new(wx + dx, wy, frameZ), size = Vector3.new(0.32, 6.15, 0.24),
				color = accent, material = Enum.Material.Metal, name = "WindowJamb", shadow = true, parent = m,
			})
		end
		for _, dy in { -3.05, 3.05 } do
			part({
				pos = cf * CFrame.new(wx, wy + dy, frameZ), size = Vector3.new(winW + 0.64, 0.32, 0.24),
				color = accent, material = Enum.Material.Metal, name = "WindowSill", shadow = true, parent = m,
			})
		end
	end


	m:SetAttribute("LabKey", L.key)
	m:SetAttribute("WallTop", wallTop)
	m:SetAttribute("RoofTop", roofTop)
	return accent, floorColor, wallTop, roofTop, wallColor
end

-- ═══════════════════════════════════════════════════════════════
--  ВХОДНАЯ ГРУППА: дверной портал, козырёк, две ступени, клумбы,
--  лавка, урна, болларды и безламповые неоновые акценты.
-- ═══════════════════════════════════════════════════════════════
local function buildEntrance(m: Model, cf: CFrame, L, config, accent: Color3, plotIndex: number)
	local X, Z = L.size.X, L.size.Z
	local hx, hz = X / 2, Z / 2
	local sideW = (X - 2 * WALL_T - DOOR_W) / 2
	local frontZ = -(hz + 0.42)
	local frameColor = lighten(accent, 0.18)

	-- стойки дверного портала и порог
	for _, sx in { -1, 1 } do
		part({
			pos = cf * CFrame.new(sx * (DOOR_W / 2 + 0.45), (FLOOR_TOP + DOOR_TOP) / 2, frontZ),
			size = Vector3.new(0.72, DOOR_TOP - FLOOR_TOP, 0.72),
			color = frameColor, material = Enum.Material.SmoothPlastic,
			name = "DoorJamb", shadow = true, parent = m,
		})
	end
	part({
		pos = cf * CFrame.new(0, DOOR_TOP + 0.18, frontZ),
		size = Vector3.new(DOOR_W + 1.6, 0.36, 0.72),
		color = frameColor, material = Enum.Material.SmoothPlastic,
		name = "DoorLintelTrim", shadow = true, parent = m,
	})
	part({
		pos = cf * CFrame.new(0, 1.42, -(hz + 0.72)),
		size = Vector3.new(DOOR_W + 2.2, 0.20, 1.35),
		color = darken(accent, 0.22), material = Enum.Material.Metal,
		name = "Threshold", collide = true, shadow = true, parent = m,
	})

	-- Две ступени касаются дорожки/пола: верхние плоскости 1.16 и 1.32.
	surfacePart(cf, 0, -(hz + 2.58), Vector3.new(DOOR_W + 4.0, 0.16, 1.35), LEVELS.PlotPathTop, config.color("Border"), Enum.Material.Cobblestone, "EntryStepOuter", m, true)
	surfacePart(cf, 0, -(hz + 1.36), Vector3.new(DOOR_W + 2.4, 0.16, 1.25), 1.32, config.color("Stone"), Enum.Material.Cobblestone, "EntryStepInner", m, true)

	-- Навес над входом, отдельные консоли и тёплая неоновая линия.
	local canopyY = DOOR_TOP + 3.85
	part({
		pos = cf * CFrame.new(0, canopyY, -(hz + 2.0)),
		size = Vector3.new(DOOR_W + 7.0, 0.76, 5.6),
		color = darken(accent, 0.18), material = Enum.Material.Metal,
		name = "EntryCanopy", shadow = true, parent = m,
	})
	part({
		pos = cf * CFrame.new(0, canopyY + 0.44, -(hz + 2.0)),
		size = Vector3.new(DOOR_W + 7.4, 0.12, 5.8),
		color = accent, material = Enum.Material.SmoothPlastic,
		name = "CanopyCoping", shadow = true, parent = m,
	})
	for _, sx in { -1, 1 } do
		MapBuilder.beam(
			localPoint(cf, sx * 9.2, DOOR_TOP + 0.9, -(hz + 0.1)),
			localPoint(cf, sx * 9.2, canopyY - 0.15, -(hz + 3.5)),
			0.55, 0.55,
			{ color = frameColor, material = Enum.Material.Metal, name = "CanopyBrace", shadow = true, parent = m }
		)
	end
	part({
		pos = cf * CFrame.new(0, DOOR_TOP + 0.54, -(hz + 0.54)),
		size = Vector3.new(DOOR_W + 2.4, 0.14, 0.18),
		color = accent, material = Enum.Material.Neon,
		name = "DoorNeon", parent = m,
	})

	-- Читаемая двусторонняя вывеска и эмблема типа цеха.
	local icon = if L.key == "Money" then "$" elseif L.key == "Research" then "LAB" else "DNA"
	local sign = part({
		pos = cf * CFrame.new(0, DOOR_TOP + 1.65, -(hz + 0.42)),
		size = Vector3.new(math.min(X * 0.62, 30), 2.5, 0.5),
		color = Color3.fromHex("#171B29"), material = Enum.Material.SmoothPlastic,
		name = "LabSign", shadow = true, parent = m,
	})
	doubleSidedText(sign, icon .. "   " .. L.label .. "   ·   №" .. string.format("%02d", plotIndex), lighten(accent, 0.35), "LabSignText")

	-- Неоновые колбы-окна лаборатории (крепятся поверх фасадного стекла).
	if L.key == "Research" then
		for i = 1, 3 do
			local sx = if i == 1 then -1 else 1
			local x = sx * (DOOR_W / 2 + sideW * (if i == 2 then 0.37 else 0.70))
			local y = FLOOR_TOP + 6.8
			local flaskColor = if i == 1 then accent elseif i == 2 then config.color("Rarity").Legendary else config.color("Rarity").Mythical
			local glass = cyl({
				pos = cf * CFrame.new(x, y, -(hz + 0.46)),
				diameter = 3.2, height = 0.34, axis = "Z",
				color = flaskColor, material = Enum.Material.Glass, transparency = 0.35,
				name = "FlaskWindow", parent = m,
			})
			glass.CanCollide = false
			local core = ball({
				pos = cf * CFrame.new(x, y, -(hz + 0.72)),
				size = Vector3.new(1.1, 1.1, 0.22),
				color = flaskColor, material = Enum.Material.Neon,
				name = "FlaskCore", parent = m,
			})
			MapBuilder.tag(core, "Pulse")
			core:SetAttribute("PulseAmount", 0.08)
		end
	end

	-- Фонари у двери. На них нет PointLight — только маленький пульсирующий Neon.
	for _, sx in { -1, 1 } do
		MapBuilder.lamp(localPoint(cf, sx * 11.8, LEVELS.PlotFloorTop, -(hz + 1.35)), accent, m, 5.2)
	end

	-- Парные клумбы по краям ступеней: ящик + компактная цветочная группа.
	for _, sx in { -1, 1 } do
		local px = sx * (DOOR_W / 2 + 5.8)
		local pz = -(hz + 2.45)
		part({
			pos = cf * CFrame.new(px, 1.55, pz), size = Vector3.new(4.0, 1.1, 2.5),
			color = config.color("WoodDark"), material = Enum.Material.WoodPlanks,
			name = "Planter", collide = true, shadow = true, parent = m,
		})
		local leaves = ball({
			pos = cf * CFrame.new(px, 2.42, pz), size = Vector3.new(3.1, 0.75, 1.8),
			color = config.color("Foliage"), material = Enum.Material.SmoothPlastic,
			name = "PlanterLeaves", parent = m,
		})
		leaves.CanCollide = false
		local bloom = ball({
			pos = cf * CFrame.new(px, 2.82, pz), size = Vector3.new(1.85, 0.68, 1.35),
			color = lighten(accent, 0.28), material = Enum.Material.SmoothPlastic,
			name = "PlanterFlowers", parent = m,
		})
		bloom.CanCollide = false
	end

	-- Два болларда не перекрывают дверной проход.
	for _, sx in { -1, 1 } do
		cyl({
			pos = cf * CFrame.new(sx * 8.4, 1.9, -(hz + 4.3)),
			diameter = 0.9, height = 1.8,
			color = config.color("MetalDark"), material = Enum.Material.Metal,
			name = "Bollard", shadow = true, parent = m,
		})
		ball({
			pos = cf * CFrame.new(sx * 8.4, 2.98, -(hz + 4.3)), diameter = 0.65,
			color = accent, material = Enum.Material.Neon, name = "BollardCap", parent = m,
		})
	end

	-- Общая лавка и урна участка стоят у входа в Монетный двор, не дублируются у каждого цеха.
	if L.key == "Money" then
		local benchX = -(DOOR_W / 2 + sideW * 0.68)
		local benchZ = -(hz + 6.0)
		part({
			pos = cf * CFrame.new(benchX, 1.75, benchZ), size = Vector3.new(6.2, 0.42, 1.5),
			color = config.color("Wood"), material = Enum.Material.WoodPlanks,
			name = "EntryBenchSeat", shadow = true, parent = m,
		})
		for _, dx in { -2.4, 2.4 } do
			part({
				pos = cf * CFrame.new(benchX + dx, 1.35, benchZ), size = Vector3.new(0.36, 0.9, 1.1),
				color = config.color("MetalDark"), material = Enum.Material.Metal,
				name = "EntryBenchLeg", shadow = true, parent = m,
			})
		end
		part({
			pos = cf * CFrame.new(benchX, 2.52, benchZ + 0.55), size = Vector3.new(6.2, 1.25, 0.32),
			color = config.color("Wood"), material = Enum.Material.WoodPlanks,
			name = "EntryBenchBack", shadow = true, parent = m,
		})
		cyl({
			pos = cf * CFrame.new(DOOR_W / 2 + sideW * 0.70, 1.9, -(hz + 5.6)),
			diameter = 1.25, height = 1.8,
			color = config.color("MetalDark"), material = Enum.Material.Metal,
			name = "EntryBin", shadow = true, parent = m,
		})
		cyl({
			pos = cf * CFrame.new(DOOR_W / 2 + sideW * 0.70, 2.86, -(hz + 5.6)),
			diameter = 1.35, height = 0.16,
			color = accent, material = Enum.Material.Metal,
			name = "EntryBinRim", parent = m,
		})
	end

end

-- ═══════════════════════════════════════════════════════════════
--  МОНЕТНЫЙ ДВОР: точная двускатная крыша, фронтоны, подиум и монета,
--  закреплённые на стене шестерни, труба с паром.
-- ═══════════════════════════════════════════════════════════════
local function dressMoney(m: Model, cf: CFrame, L, config, wallTop: number, roofTop: number)
	local X, Z = L.size.X, L.size.Z
	local hx, hz = X / 2, Z / 2
	local gold = config.color("Money")
	local roofColor = Color3.fromHex("#8F6A24")
	local angle = math.rad(24)
	local run = hx + 1.2
	local rise = run * math.tan(angle)
	local slopeLen = math.sqrt(run * run + rise * rise)
	local ridgeY = wallTop + rise

	-- Плоскости скатов: каждый начинается точно у конька и заканчивается у карниза.
	for _, sx in { -1, 1 } do
		local tilt = -24 * sx
		slope({
			pos = cf * CFrame.new(sx * run / 2, wallTop + rise / 2, 0),
			size = Vector3.new(slopeLen, 0.72, Z + 2.2),
			tilt = tilt,
			tiltAxis = "Z",
			color = roofColor,
			material = Enum.Material.Metal,
			name = "RoofSlope",
			shadow = true,
			parent = m,
		})
		-- Фальцевые полосы параллельны скату, стоят чуть выше металлочерепицы.
		for _, fraction in { 0.34, 0.67 } do
			local x = sx * run * fraction
			local y = wallTop + (run - math.abs(x)) * math.tan(angle) + 0.48
			local seam = part({
				pos = cf * CFrame.new(x, y, 0) * CFrame.Angles(0, 0, math.rad(tilt)),
				size = Vector3.new(0.18, 0.12, Z + 1.8),
				color = lighten(roofColor, 0.12), material = Enum.Material.Metal,
				name = "RoofSeam", shadow = true, parent = m,
			})
			seam.CanCollide = false
		end
	end

	-- Чёткий конёк и карнизные планки.
	part({
		pos = cf * CFrame.new(0, ridgeY + 0.34, 0),
		size = Vector3.new(2.4, 0.72, Z + 2.6),
		color = lighten(gold, 0.08), material = Enum.Material.Metal,
		name = "RoofRidge", shadow = true, parent = m,
	})
	for _, sx in { -1, 1 } do
		part({
			pos = cf * CFrame.new(sx * (run - 0.35), wallTop + 0.15, 0),
			size = Vector3.new(0.72, 0.65, Z + 2.4),
			color = darken(gold, 0.18), material = Enum.Material.Metal,
			name = "EaveTrim", shadow = true, parent = m,
		})
	end

	-- Фронтонные вставки из парных клиньев (передний и задний торцы).
	for _, sz in { -1, 1 } do
		local z = sz * (hz + 0.15)
		for _, sx in { -1, 1 } do
			local yaw = if sx < 0 then 90 else -90
			part({
				pos = cf * CFrame.new(sx * run / 2, wallTop + rise / 2, z) * CFrame.Angles(0, math.rad(yaw), 0),
				size = Vector3.new(0.55, rise, run),
				shape = Enum.PartType.Wedge,
				color = darken(roofColor, 0.12), material = Enum.Material.SmoothPlastic,
				name = "GableInfill", shadow = true, parent = m,
			})
		end
		MapBuilder.beam(
			localPoint(cf, -run, wallTop, z),
			localPoint(cf, 0, ridgeY, z),
			0.34, 0.34,
			{ color = lighten(gold, 0.05), material = Enum.Material.Metal, name = "GableFascia", shadow = true, parent = m }
		)
		MapBuilder.beam(
			localPoint(cf, 0, ridgeY, z),
			localPoint(cf, run, wallTop, z),
			0.34, 0.34,
			{ color = lighten(gold, 0.05), material = Enum.Material.Metal, name = "GableFascia", shadow = true, parent = m }
		)
	end

	-- Фонарь-подставка над коньком. Монета полностью поднята над кровлей.
	part({
		pos = cf * CFrame.new(0, ridgeY + 0.975, 0), size = Vector3.new(12, 0.55, 8),
		color = darken(gold, 0.22), material = Enum.Material.Metal,
		name = "CoinStandBase", shadow = true, parent = m,
	})
	part({
		pos = cf * CFrame.new(0, ridgeY + 3.25, 0), size = Vector3.new(8.8, 4.0, 6.4),
		color = darken(gold, 0.36), material = Enum.Material.SmoothPlastic,
		name = "CoinLantern", shadow = true, parent = m,
	})
	for _, sx in { -1, 1 } do
		part({
			pos = cf * CFrame.new(sx * 4.52, ridgeY + 3.2, 0), size = Vector3.new(0.18, 3.5, 5.5),
			color = gold, material = Enum.Material.Neon, name = "LanternEdge", parent = m,
		})
	end
	part({
		pos = cf * CFrame.new(0, ridgeY + 5.36, 0), size = Vector3.new(10.2, 0.28, 7.8),
		color = lighten(gold, 0.12), material = Enum.Material.Metal,
		name = "CoinStandCap", shadow = true, parent = m,
	})

	local coinModel = MapBuilder.model("CoinEmblem", m)
	local coinCenter = cf * CFrame.new(0, ridgeY + 9.5, 0)
	local coin = cyl({
		pos = coinCenter, diameter = 8.0, height = 0.9, axis = "Z",
		color = gold, material = Enum.Material.Metal, name = "Coin", shadow = true, parent = coinModel,
	})
	local coinFace = part({
		pos = coinCenter * CFrame.new(0, 0, -0.58), size = Vector3.new(5.8, 5.8, 0.14),
		color = Color3.fromHex("#6E4A13"), material = Enum.Material.SmoothPlastic,
		name = "CoinFace", parent = coinModel,
	})
	doubleSidedText(coinFace, "$", Color3.fromHex("#FFE38A"), "CoinText")
	coinModel.PrimaryPart = coin
	MapBuilder.tag(coinModel, "SpinModel")
	coinModel:SetAttribute("SpinSpeed", 0.55)
	coinModel:SetAttribute("SpinAxis", Vector3.new(0, 1, 0))

	-- Дымовая труба установлена на скате и проходит через него без бокового смещения.
	local chimneyX = -hx + 8
	local chimneyZ = hz - 8
	local roofAtChimney = wallTop + (run - math.abs(chimneyX)) * math.tan(angle)
	local chimneyBase = roofAtChimney + 0.27 -- верх фартука (roofAt + 0.27)
	cyl({
		pos = cf * CFrame.new(chimneyX, chimneyBase + 4.5, chimneyZ), diameter = 4.2, height = 9,
		color = config.color("MetalDark"), material = Enum.Material.Metal,
		name = "Chimney", shadow = true, parent = m,
	})
	cyl({
		pos = cf * CFrame.new(chimneyX, chimneyBase + 9.35, chimneyZ), diameter = 5.1, height = 0.7,
		color = config.color("Metal"), material = Enum.Material.Metal,
		name = "ChimneyCap", shadow = true, parent = m,
	})
	part({
		pos = cf * CFrame.new(chimneyX, roofAtChimney + 0.18, chimneyZ),
		size = Vector3.new(6.4, 0.18, 6.4),
		color = config.color("MetalDark"), material = Enum.Material.Metal,
		name = "ChimneyFlashing", shadow = true, parent = m,
	})
	for i, d in { 2.6, 3.6, 4.8 } do
		MapBuilder.puff(
			localPoint(cf, chimneyX, chimneyBase + 10.2 + i * 1.4, chimneyZ),
			d,
			Color3.fromHex("#E9E7E4"), m, i * 0.7
		)
	end

	-- Шестерёнки на боковых стенах. Короткая ось/кронштейн касается стены,
	-- диск и зубья собраны в одну модель и вращаются вокруг собственного центра.
	for gi, sx in { -1, 1 } do
		local gear = MapBuilder.model("WallGear", m)
		local gx = sx * (hx + 0.66)
		local gy = wallTop * 0.55
		local gz = if gi == 1 then -Z * 0.18 else Z * 0.18
		cyl({
			pos = cf * CFrame.new(sx * (hx + 0.17), gy, gz), diameter = 1.1, height = 0.56, axis = "X",
			color = config.color("MetalDark"), material = Enum.Material.Metal,
			name = "GearAxle", shadow = true, parent = gear,
		})
		local disc = cyl({
			pos = cf * CFrame.new(gx, gy, gz), diameter = 5.2, height = 0.78, axis = "X",
			color = config.color("Metal"), material = Enum.Material.Metal,
			name = "GearDisc", shadow = true, parent = gear,
		})
		for tooth = 0, 3 do
			local a = math.rad(tooth * 90)
			part({
				pos = cf * CFrame.new(gx, gy, gz) * CFrame.new(sx * 0.10, math.cos(a) * 3.0, math.sin(a) * 3.0) * CFrame.Angles(a, 0, 0),
				size = Vector3.new(0.78, 1.25, 1.25),
				color = darken(config.color("Metal"), 0.25), material = Enum.Material.Metal,
				name = "GearTooth", shadow = true, parent = gear,
			})
		end
		gear.PrimaryPart = disc
		MapBuilder.tag(gear, "SpinModel")
		gear:SetAttribute("SpinSpeed", if gi == 1 then 0.38 else -0.32)
		gear:SetAttribute("SpinAxis", Vector3.new(1, 0, 0))
	end
end

-- ═══════════════════════════════════════════════════════════════
--  ЛАБОРАТОРИЯ: сплошная крыша, купол-обсерватория, купольные рёбра,
--  антенна, направленная тарелка, телескоп и вентиляционные короба.
-- ═══════════════════════════════════════════════════════════════
local function dressResearch(m: Model, cf: CFrame, L, config, accent: Color3, wallTop: number, roofTop: number)
	local X, Z = L.size.X, L.size.Z
	local hx, hz = X / 2, Z / 2
	local metal = config.color("Metal")
	local glassColor = config.color("Glass")

	-- Низкий парапет — он подчёркивает закрытую плоскую крышу.
	for _, sx in { -1, 1 } do
		part({
			pos = cf * CFrame.new(sx * (hx - 0.65), roofTop + 0.62, 0),
			size = Vector3.new(0.9, 1.24, Z - 1.3),
			color = metal, material = Enum.Material.Metal, name = "RoofParapet", shadow = true, parent = m,
		})
	end
	for _, sz in { -1, 1 } do
		part({
			pos = cf * CFrame.new(0, roofTop + 0.62, sz * (hz - 0.65)),
			size = Vector3.new(X - 1.3, 1.24, 0.9),
			color = metal, material = Enum.Material.Metal, name = "RoofParapet", shadow = true, parent = m,
		})
	end

	-- Купольная обсерватория. Нижняя часть шара входит в основание,
	-- но сама крыша под ним остаётся сплошной.
	cyl({
		pos = cf * CFrame.new(0, roofTop + 0.48, 0), diameter = 19, height = 0.8,
		color = darken(metal, 0.12), material = Enum.Material.Metal,
		name = "DomeBase", shadow = true, parent = m,
	})
	local dome = ball({
		pos = cf * CFrame.new(0, roofTop + 5.15, 0),
		size = Vector3.new(18, 10.2, 18),
		color = glassColor, material = Enum.Material.Glass, transparency = 0.42,
		name = "Dome", shadow = true, parent = m,
	})
	dome.CanCollide = false
	ball({
		pos = cf * CFrame.new(0, roofTop + 3.3, 0), diameter = 4.2,
		color = accent, material = Enum.Material.Neon, name = "DomeCore", parent = m,
	})
	MapBuilder.tag(dome, "Pulse")
	dome:SetAttribute("PulseAmount", 0.035)

	-- Рёбра купола закреплены на металлической базе и сходятся к верхнему кольцу.
	for i = 0, 3 do
		local a = math.rad(i * 90)
		local start = localPoint(cf, math.cos(a) * 8.6, roofTop + 0.82, math.sin(a) * 8.6)
		local finish = localPoint(cf, math.cos(a) * 1.1, roofTop + 9.8, math.sin(a) * 1.1)
		MapBuilder.beam(start, finish, 0.22, 0.22, {
			color = lighten(metal, 0.18), material = Enum.Material.Metal,
			name = "DomeRib", shadow = true, parent = m,
		})
	end
	cyl({
		pos = cf * CFrame.new(0, roofTop + 9.9, 0), diameter = 2.8, height = 0.38,
		color = metal, material = Enum.Material.Metal, name = "DomeCrown", shadow = true, parent = m,
	})

	-- Мачта и маяк стоят на отдельном основании на задней половине крыши.
	local mastX, mastZ = -19, 11
	cyl({
		pos = cf * CFrame.new(mastX, roofTop + 0.25, mastZ), diameter = 3.0, height = 0.50,
		color = metal, material = Enum.Material.Metal, name = "AntennaFoot", shadow = true, parent = m,
	})
	cyl({
		pos = cf * CFrame.new(mastX, roofTop + 3.0, mastZ), diameter = 0.72, height = 5.0,
		color = metal, material = Enum.Material.Metal, name = "AntennaMast", shadow = true, parent = m,
	})
	local tip = ball({
		pos = cf * CFrame.new(mastX, roofTop + 5.85, mastZ), diameter = 1.65,
		color = accent, material = Enum.Material.Neon, name = "AntennaTip", parent = m,
	})
	MapBuilder.tag(tip, "Pulse")

	-- Спутниковая тарелка на мачте с реальной поддерживающей стрелой.
	local dishX, dishZ = 18, 11
	cyl({
		pos = cf * CFrame.new(dishX, roofTop + 1.6, dishZ), diameter = 0.7, height = 3.2,
		color = metal, material = Enum.Material.Metal, name = "DishMast", shadow = true, parent = m,
	})
	local dishCenter = cf * CFrame.new(dishX, roofTop + 3.45, dishZ - 0.35) * CFrame.Angles(math.rad(28), 0, 0)
	cyl({
		pos = dishCenter, diameter = 6.2, height = 0.62, axis = "Z",
		color = lighten(metal, 0.18), material = Enum.Material.Metal,
		name = "SatelliteDish", shadow = true, parent = m,
	})
	MapBuilder.beam(
		localPoint(cf, dishX, roofTop + 2.05, dishZ),
		localPoint(cf, dishX, roofTop + 3.2, dishZ - 0.35),
		0.48, 0.48,
		{ color = metal, material = Enum.Material.Metal, name = "DishArm", shadow = true, parent = m }
	)
	ball({
		pos = cf * CFrame.new(dishX, roofTop + 3.5, dishZ - 0.75), diameter = 0.9,
		color = accent, material = Enum.Material.Neon, name = "DishFeed", parent = m,
	})

	-- Два вентиляционных короба и вытяжки на свободных углах крыши.
	for _, sx in { -1, 1 } do
		local vx, vz = sx * 19, -11
		part({
			pos = cf * CFrame.new(vx, roofTop + 0.805, vz), size = Vector3.new(5.0, 1.45, 4.2),
			color = darken(metal, 0.18), material = Enum.Material.Metal,
			name = "VentBox", shadow = true, parent = m,
		})
		for bar = -1, 1 do
			part({
				pos = cf * CFrame.new(vx + bar * 1.1, roofTop + 1.8, vz - 2.15),
				size = Vector3.new(0.18, 0.65, 0.22),
				color = accent, material = Enum.Material.Neon, name = "VentGlow", parent = m,
			})
		end
	end

	-- Телескопическая труба лежит на опорах, не висит сбоку.
	local p1 = localPoint(cf, 11, roofTop + 1.65, 4)
	local p2 = localPoint(cf, 21, roofTop + 5.2, 6)
	local tubeCenter = (p1 + p2) / 2
	local tubeAxis = (p2 - p1).Unit
	cyl({
		pos = CFrame.lookAt(tubeCenter, tubeCenter + tubeAxis) * CFrame.Angles(0, math.rad(90), 0),
		diameter = 2.4, height = (p2 - p1).Magnitude, axis = "X",
		color = lighten(metal, 0.22), material = Enum.Material.Metal,
		name = "Telescope", shadow = true, parent = m,
	})
	for _, x in { 13, 18 } do
		cyl({
			pos = cf * CFrame.new(x, roofTop + 1.2, 4.5), diameter = 0.5, height = 2.2,
			color = metal, material = Enum.Material.Metal, name = "TelescopeMount", shadow = true, parent = m,
		})
	end
end

-- ═══════════════════════════════════════════════════════════════
--  БАШНЯ ДНК: скульптурная колба, жидкость, каркас, двойная спираль,
--  лестница, боковые трубы и пар. Нет одинаковых стопок цилиндров-катушек.
-- ═══════════════════════════════════════════════════════════════
local function dressUpgrade(m: Model, cf: CFrame, L, config, accent: Color3, wallTop: number, roofTop: number)
	local X, Z = L.size.X, L.size.Z
	local hx, hz = X / 2, Z / 2
	local metal = config.color("MetalDark")
	local brightMetal = config.color("Metal")

	-- Парапет и контрастные верхние кромки закрытой крыши.
	for _, sx in { -1, 1 } do
		part({
			pos = cf * CFrame.new(sx * (hx - 0.55), roofTop + 0.58, 0),
			size = Vector3.new(0.8, 1.16, Z - 1.1),
			color = metal, material = Enum.Material.Metal, name = "RoofParapet", shadow = true, parent = m,
		})
	end
	for _, sz in { -1, 1 } do
		part({
			pos = cf * CFrame.new(0, roofTop + 0.58, sz * (hz - 0.55)),
			size = Vector3.new(X - 1.1, 1.16, 0.8),
			color = metal, material = Enum.Material.Metal, name = "RoofParapet", shadow = true, parent = m,
		})
	end

	-- Опорный постамент и металлический нижний обруч.
	part({
		pos = cf * CFrame.new(0, roofTop + 0.24, 0), size = Vector3.new(17, 0.40, 17),
		color = darken(accent, 0.52), material = Enum.Material.Slate,
		name = "FlaskPlinth", shadow = true, parent = m,
	})
	cyl({
		pos = cf * CFrame.new(0, roofTop + 0.68, 0), diameter = 17.2, height = 0.48,
		color = brightMetal, material = Enum.Material.Metal,
		name = "FlaskFootRing", shadow = true, parent = m,
	})

	-- Стеклянное тело и отдельное мягкое светящееся содержимое.
	local glass = ball({
		pos = cf * CFrame.new(0, roofTop + 7.42, 0),
		size = Vector3.new(16.4, 13.0, 15.2),
		color = config.color("Glass"), material = Enum.Material.Glass,
		transparency = 0.47, name = "FlaskGlass", shadow = true, parent = m,
	})
	glass.CanCollide = false
	local liquid = ball({
		pos = cf * CFrame.new(0, roofTop + 6.35, 0),
		size = Vector3.new(11.7, 8.6, 10.7),
		color = accent, material = Enum.Material.Neon,
		transparency = 0.26, name = "FlaskLiquid", parent = m,
	})
	liquid.CanCollide = false
	MapBuilder.tag(liquid, "Pulse")
	liquid:SetAttribute("PulseAmount", 0.08)

	-- Сужающееся горлышко, манжеты и выходной колпачок.
	cyl({
		pos = cf * CFrame.new(0, roofTop + 16.1, 0), diameter = 6.1, height = 4.2,
		color = config.color("Glass"), material = Enum.Material.Glass, transparency = 0.34,
		name = "FlaskNeckGlass", shadow = true, parent = m,
	})
	cyl({
		pos = cf * CFrame.new(0, roofTop + 16.15, 0), diameter = 3.4, height = 3.7,
		color = lighten(accent, 0.16), material = Enum.Material.Neon, transparency = 0.2,
		name = "FlaskNeckLiquid", parent = m,
	})
	cyl({
		pos = cf * CFrame.new(0, roofTop + 18.35, 0), diameter = 7.6, height = 0.48,
		color = brightMetal, material = Enum.Material.Metal,
		name = "FlaskCollar", shadow = true, parent = m,
	})
	cyl({
		pos = cf * CFrame.new(0, roofTop + 19.08, 0), diameter = 5.4, height = 0.92,
		color = metal, material = Enum.Material.Metal,
		name = "FunnelNeck", shadow = true, parent = m,
	})
	cyl({
		pos = cf * CFrame.new(0, roofTop + 20.0, 0), diameter = 9.0, height = 0.72,
		color = brightMetal, material = Enum.Material.Metal,
		name = "FunnelRim", shadow = true, parent = m,
	})
	cyl({
		pos = cf * CFrame.new(0, roofTop + 20.65, 0), diameter = 6.0, height = 0.64,
		color = metal, material = Enum.Material.Metal,
		name = "FunnelLip", shadow = true, parent = m,
	})

	-- Три каркасных обруча: каждый выше предыдущего, неоновых широких дисков нет.
	for i, y in { roofTop + 1.08, roofTop + 6.45, roofTop + 12.0 } do
		cyl({
			pos = cf * CFrame.new(0, y, 0), diameter = 16.8, height = 0.42,
			color = brightMetal, material = Enum.Material.Metal,
			name = "FlaskFrameRing", shadow = true, parent = m,
		})
		cyl({
			pos = cf * CFrame.new(0, y + 0.26, 0), diameter = 17.1, height = 0.10,
			color = accent, material = Enum.Material.Neon,
			name = "FlaskRingAccent", parent = m,
		})
	end

	-- Четыре вертикальные стойки каркаса касаются обручей.
	for _, angleDeg in { 0, 90, 180, 270 } do
		local a = math.rad(angleDeg)
		cyl({
			pos = cf * CFrame.new(math.cos(a) * 8.15, roofTop + 6.55, math.sin(a) * 7.55),
			diameter = 0.42, height = 11.0,
			color = brightMetal, material = Enum.Material.Metal,
			name = "FlaskFrameRail", shadow = true, parent = m,
		})
	end

	-- Двойная ДНК-спираль: узлы лежат внутри прозрачной колбы и связаны перемычками.
	local strands = { accent, config.color("Research") }
	local nodesByStrand = { {}, {} }
	for strand = 1, 2 do
		for step = 0, 6 do
			local y = roofTop + 2.2 + step * 1.42
			local a = math.rad(step * 54 + (strand - 1) * 180)
			local x = math.cos(a) * 6.6
			local z = math.sin(a) * 6.1
			local node = ball({
				pos = cf * CFrame.new(x, y, z), diameter = 0.72,
				color = strands[strand], material = Enum.Material.Neon,
				name = "HelixNode", parent = m,
			})
			node.CanCollide = false
			table.insert(nodesByStrand[strand], localPoint(cf, x, y, z))
		end
	end
	for strand = 1, 2 do
		local nodes = nodesByStrand[strand]
		for i = 1, #nodes - 1 do
			MapBuilder.beam(nodes[i], nodes[i + 1], 0.16, 0.16, {
				color = strands[strand], material = Enum.Material.Neon,
				name = "HelixLink", parent = m,
			})
		end
	end
	for step = 1, 6, 2 do
		MapBuilder.beam(nodesByStrand[1][step], nodesByStrand[2][step], 0.12, 0.12, {
			color = lighten(brightMetal, 0.22), material = Enum.Material.Metal,
			name = "HelixRung", parent = m,
		})
	end

	-- Лестница пристыкована к восточному борту колбы.
	local ladderX = 8.75
	for _, sz in { -1, 1 } do
		cyl({
			pos = cf * CFrame.new(ladderX, roofTop + 7.2, sz * 1.45),
			diameter = 0.28, height = 12.6,
			color = brightMetal, material = Enum.Material.Metal,
			name = "LadderRail", shadow = true, parent = m,
		})
	end
	for rung = 0, 5 do
		part({
			pos = cf * CFrame.new(ladderX, roofTop + 1.8 + rung * 1.9, 0),
			size = Vector3.new(0.30, 0.30, 3.0),
			color = brightMetal, material = Enum.Material.Metal,
			name = "LadderRung", shadow = true, parent = m,
		})
	end
	for _, y in { roofTop + 3.2, roofTop + 9.2 } do
		for _, sz in { -1, 1 } do
			MapBuilder.beam(
				localPoint(cf, 7.7, y, sz * 1.3), localPoint(cf, ladderX, y, sz * 1.45),
				0.22, 0.22,
				{ color = brightMetal, material = Enum.Material.Metal, name = "LadderStandoff", parent = m }
			)
		end
	end

	-- Боковые технологические трубы: вертикаль + колено + стяжки к крыше.
	for _, sx in { -1, 1 } do
		local px = sx * (hx - 4)
		local pz = hz - 5
		cyl({
			pos = cf * CFrame.new(px, roofTop + 3.0, pz), diameter = 2.2, height = 6.0,
			color = metal, material = Enum.Material.Metal, name = "ProcessPipe", shadow = true, parent = m,
		})
		cyl({
			pos = cf * CFrame.new(px, roofTop + 6.0, pz), diameter = 2.2, height = 4.2, axis = "X",
			color = metal, material = Enum.Material.Metal, name = "PipeElbow", shadow = true, parent = m,
		})
		cyl({
			pos = cf * CFrame.new(px, roofTop + 6.0, pz), diameter = 2.9, height = 0.40,
			color = accent, material = Enum.Material.Neon, name = "PipeBand", parent = m,
		})
		MapBuilder.beam(
			localPoint(cf, px, roofTop + 2.5, pz - 2.6),
			localPoint(cf, px, roofTop + 2.5, pz + 2.6),
			0.32, 0.32,
			{ color = brightMetal, material = Enum.Material.Metal, name = "PipeBrace", parent = m }
		)
	end

	-- Выброс пара с верхнего горлышка.
	for i, d in { 2.8, 3.8, 4.8 } do
		MapBuilder.puff(
			localPoint(cf, 0, roofTop + 22 + i * 1.35, 0),
			d,
			lighten(accent, 0.62), m, i * 0.55
		)
	end
end

-- ═══════════════════════════════════════════════════════════════
--  УСТРОЙСТВО У ЗАДНЕЙ СТЕНЫ (сейф / терминал / чан)
-- ═══════════════════════════════════════════════════════════════
local function buildDevice(m: Model, cf: CFrame, L, config, accent: Color3)
	local Z = L.size.Z
	local dev = cf * CFrame.new(0, FLOOR_TOP, Z / 2 - 6)
	local body
	if L.device == "safe" then
		body = part({
			pos = dev * CFrame.new(0, 4, 0), size = Vector3.new(11, 8, 6),
			color = config.color("Money"), material = Enum.Material.Metal,
			name = "Safe", collide = true, shadow = true, parent = m,
		})
		part({
			pos = dev * CFrame.new(0, 4, -3.2), size = Vector3.new(7, 5.5, 0.4),
			color = darken(config.color("Money"), 0.55), material = Enum.Material.Metal,
			name = "SafeDoor", parent = m,
		})
		part({
			pos = dev * CFrame.new(0, 4, -3.5), size = Vector3.new(1, 2.4, 0.35),
			color = Color3.fromHex("#FFF0B8"), material = Enum.Material.Neon,
			name = "SafeHandle", parent = m,
		})
	elseif L.device == "terminal" then
		body = part({
			pos = dev * CFrame.new(0, 3.5, 0), size = Vector3.new(10, 7, 5),
			color = Color3.fromHex("#20343F"), material = Enum.Material.SmoothPlastic,
			name = "Terminal", collide = true, shadow = true, parent = m,
		})
		part({
			pos = dev * CFrame.new(0, 4.6, -2.6), size = Vector3.new(7.5, 3.4, 0.35),
			color = config.color("Research"), material = Enum.Material.Neon,
			name = "TerminalScreen", parent = m,
		})
		part({
			pos = dev * CFrame.new(0, 1.8, -2.55), size = Vector3.new(5, 0.7, 0.3),
			color = config.color("Research"), material = Enum.Material.Neon,
			name = "TerminalKeys", parent = m,
		})
	else
		body = part({
			pos = dev * CFrame.new(0, 1.5, 0), size = Vector3.new(12, 3, 9),
			color = darken(config.color("Upgrade"), 0.45), material = Enum.Material.Metal,
			name = "VatBase", collide = true, shadow = true, parent = m,
		})
		cyl({
			pos = dev * CFrame.new(0, 7, 0), diameter = 9, height = 9,
			color = config.color("Upgrade"), material = Enum.Material.Neon, transparency = 0.3,
			name = "VatLiquid", parent = m,
		})
		cyl({
			pos = dev * CFrame.new(0, 7, 0), diameter = 10.6, height = 9.6,
			color = config.color("Glass"), material = Enum.Material.Glass, transparency = 0.6,
			name = "VatGlass", parent = m,
		})
		cyl({
			pos = dev * CFrame.new(0, 12, 0), diameter = 11, height = 0.9,
			color = darken(config.color("Upgrade"), 0.3), material = Enum.Material.Metal,
			name = "VatCap", shadow = true, parent = m,
		})
	end
	MapBuilder.tag(body, "LabDevice")
end

-- ═══════════════════════════════════════════════════════════════
--  СБОРКА ОДНОГО ЦЕХА
-- ═══════════════════════════════════════════════════════════════
function PlotBuilder.buildLab(labFrame: CFrame, L, config, plotIndex: number): Model
	local m = MapBuilder.model(L.key .. "Lab", nil, Enum.ModelStreamingMode.Nonatomic)
	local accent, floorColor, wallTop, roofTop = buildShell(m, labFrame, L, config)

	if L.silhouette == "stepped" then
		dressMoney(m, labFrame, L, config, wallTop, roofTop)
	elseif L.silhouette == "dome" then
		dressResearch(m, labFrame, L, config, accent, wallTop, roofTop)
	else
		dressUpgrade(m, labFrame, L, config, accent, wallTop, roofTop)
	end

	buildEntrance(m, labFrame, L, config, accent, plotIndex)
	buildDevice(m, labFrame, L, config, accent)

	-- 10 raised pet slots (2×5), все площадки находятся внутри закрытого цеха.
	local sl = config.Plots.SlotLayout
	local slots = MapBuilder.model("Slots", m)
	local n = 0
	for r = 0, sl.rows - 1 do
		for c = 0, sl.perRow - 1 do
			n += 1
			local p = sl.origin + Vector3.new(c * sl.stepX, 0, r * sl.stepZ)
			MapBuilder.slot(labFrame * CFrame.new(p), n, accent, floorColor, config, slots)
		end
	end
	m:SetAttribute("LabKey", L.key)
	m:SetAttribute("PlotIndex", plotIndex)
	m:SetAttribute("Number", plotIndex)
	return m
end

-- ═══════════════════════════════════════════════════════════════
--  ТОТЕМ ВЛАДЕЛЬЦА
-- ═══════════════════════════════════════════════════════════════
local function addAnimalMark(parent: Instance, cf: CFrame, accent: Color3)
	-- Универсальный силуэт питомца: мягкая мордочка, ушки и контрастные глаза.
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
		color = Color3.fromHex("#141826"), material = Enum.Material.SmoothPlastic,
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
	sub.TextStrokeColor3 = Color3.fromHex("#10131D")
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
	for layer = 1, 3 do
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

	-- Задняя стенка, оставляя торцевые 1.6 под угловые колонны.
	fence(0, half - ft / 2, Vector3.new(P.Size.X - 2 * postW, fenceH, ft))
	-- Боковые стенки.
	for _, sx in { -1, 1 } do
		fence(sx * (half - ft / 2), 0, Vector3.new(ft, fenceH, P.Size.Y - 2 * postW))
	end
	-- Передние секции заканчиваются до столбов ворот и не закрывают проём.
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
		color = Color3.fromHex("#141826"), material = Enum.Material.SmoothPlastic,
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
