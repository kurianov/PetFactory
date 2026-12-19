--!nonstrict
--[[
	PlotBuilder v6.0 «storybook factory interiors»
	Путь: ReplicatedStorage/Shared/PlotBuilder (ModuleScript)
	Зависимости: MapConfig, MapBuilder

	В v6.0 три цеха получили насыщенные сюжетные интерьеры, капсульные слоты с тонким ободом и runtime AABB-аудит.
	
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

local WALL_T = MapConfig.Plots.WallThickness
local DOOR_W = MapConfig.Plots.DoorWidth
local DOOR_TOP = MapConfig.Plots.DoorTop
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
	local wallTop = H + 0.65
	local wallHeight = wallTop - FLOOR_TOP
	local roofTop = wallTop + 0.34
	local sideW = (X - 2 * WALL_T - DOOR_W) / 2

	-- Несущий подстилающий слой и крупная плиточная сетка 2×3.
	-- Подложка касается пола участка (Y=1.00), плитка касается подложки снизу
	-- и поднимает лицевую поверхность на 0.08 — швы остаются видимыми.
	local floorW = X - 2 * WALL_T - 0.16
	local floorD = Z - 2 * WALL_T - 0.16
	local substrateTop = FLOOR_TOP - LEVELS.MinGap
	local substrateBottom = LEVELS.PlotFloorTop
	local substrateH = substrateTop - substrateBottom
	part({
		pos = cf * CFrame.new(0, (substrateTop + substrateBottom) / 2, 0),
		size = Vector3.new(floorW, substrateH, floorD),
		color = darken(wallColor, 0.46),
		material = Enum.Material.Concrete,
		name = "FloorSubstrate",
		collide = true,
		shadow = true,
		parent = m,
	})
	local tileGap = 0.10
	local tileCols, tileRows = 2, 3
	local tileW = (floorW - tileGap * (tileCols - 1)) / tileCols
	local tileD = (floorD - tileGap * (tileRows - 1)) / tileRows
	local tilePalette
	if L.key == "Money" then
		tilePalette = { config.color("Stone"), Color3.fromHex("#E6D7BC"), Color3.fromHex("#D7C39D") }
	elseif L.key == "Research" then
		tilePalette = { Color3.fromHex("#EAF4F7"), Color3.fromHex("#CBE4EA"), Color3.fromHex("#D7E6EB") }
	else
		tilePalette = { Color3.fromHex("#625674"), Color3.fromHex("#75648D"), Color3.fromHex("#51455F") }
	end
	for r = 0, tileRows - 1 do
		for c = 0, tileCols - 1 do
			local x = -floorW / 2 + tileW / 2 + c * (tileW + tileGap)
			local z = -floorD / 2 + tileD / 2 + r * (tileD + tileGap)
			local colorIndex = (r + c) % #tilePalette + 1
			surfacePart(
				cf, x, z, Vector3.new(tileW, LEVELS.MinGap, tileD), FLOOR_TOP,
				tilePalette[colorIndex], Enum.Material.Marble, "FloorTile", m, true
			)
		end
	end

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

	local wallCenterY = FLOOR_TOP + wallHeight / 2
	-- Стыки стен сведены в торец: ни одного объёма в форме креста.
	wall(CFrame.new(0, wallCenterY, hz - WALL_T / 2), Vector3.new(X - 2 * WALL_T, wallHeight, WALL_T), "WallBack")
	for _, sx in { -1, 1 } do
		wall(
			CFrame.new(sx * (hx - WALL_T / 2), wallCenterY, 0),
			Vector3.new(WALL_T, wallHeight, Z - 2 * WALL_T),
			"WallSide"
		)
	end

	-- Фасад: боковые простенки и перемычка над открытым входом.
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

	-- Закрытый потолок у лаборатории и башни; у банка его роль выполняют
	-- сомкнутые двускатные скаты — второй плоский слой кровли не создаётся.
	if L.key ~= "Money" then
		part({
			pos = cf * CFrame.new(0, wallTop + 0.17, 0),
			size = Vector3.new(X + 0.4, 0.34, Z + 0.4),
			color = darken(wallColor, 0.24),
			material = Enum.Material.Metal,
			name = "RoofDeck",
			collide = true,
			shadow = true,
			parent = m,
		})
	end

	-- Тонкий наружный цоколь; его кромки вынесены за стену на отдельную плоскость.
	local bandY = FLOOR_TOP + 0.40
	local bandH = 0.56
	local bandC = darken(wallColor, 0.16)
	for _, sx in { -1, 1 } do
		part({
			pos = cf * CFrame.new(sx * (hx + 0.16), bandY, 0),
			size = Vector3.new(0.32, bandH, Z - 2.0),
			color = bandC, material = Enum.Material.SmoothPlastic,
			name = "BaseCourse", shadow = true, parent = m,
		})
	end
	for _, sz in { -1, 1 } do
		part({
			pos = cf * CFrame.new(0, bandY, sz * (hz + 0.16)),
			size = Vector3.new(X - 2.0, bandH, 0.32),
			color = bandC, material = Enum.Material.SmoothPlastic,
			name = "BaseCourse", shadow = true, parent = m,
		})
	end

	-- Внутренний плинтус: заканчивается до углов и не залезает на плитку.
	local skirtingY = FLOOR_TOP + 0.24
	local skirtingH = 0.48
	for _, sx in { -1, 1 } do
		part({
			pos = cf * CFrame.new(sx * (hx - WALL_T - 0.10), skirtingY, 0),
			size = Vector3.new(0.20, skirtingH, Z - 2 * WALL_T - 0.50),
			color = lighten(wallColor, 0.10), material = Enum.Material.SmoothPlastic,
			name = "InteriorSkirting", parent = m,
		})
	end
	part({
		pos = cf * CFrame.new(0, skirtingY, hz - WALL_T - 0.10),
		size = Vector3.new(X - 2 * WALL_T - 0.50, skirtingH, 0.20),
		color = lighten(wallColor, 0.10), material = Enum.Material.SmoothPlastic,
		name = "InteriorSkirting", parent = m,
	})

	-- Парные потолочные балки и тонкие Neon-панели вместо PointLight.
	for _, z in { -6.0, 6.0 } do
		part({
			pos = cf * CFrame.new(0, wallTop - 0.34, z),
			size = Vector3.new(X - 2 * WALL_T - 1.2, 0.28, 0.42),
			color = darken(accent, 0.26), material = Enum.Material.Metal,
			name = "CeilingBeam", shadow = true, parent = m,
		})
	end
	for _, x in { -12.0, 12.0 } do
		local panel = part({
			pos = cf * CFrame.new(x, wallTop - 0.16, 0),
			size = Vector3.new(5.0, 0.16, 1.8),
			color = lighten(accent, 0.28), material = Enum.Material.Neon,
			name = "CeilingGlowPanel", parent = m,
		})
		panel.CanCollide = false
	end

	-- Небольшие кронштейны на фасаде, ниже карниза.
	for i = -1, 1 do
		part({
			pos = cf * CFrame.new(i * 10, wallTop - 0.62, -(hz + 0.62)),
			size = Vector3.new(0.72, 0.52, 0.28),
			color = darken(accent, 0.18), material = Enum.Material.SmoothPlastic,
			name = "CorniceBracket", shadow = true, parent = m,
		})
	end

	-- Витрины: стекло и рамы разнесены по нормали, чтобы не пересекаться.
	for _, sx in { -1, 1 } do
		for _, sz in { -Z * 0.22, Z * 0.22 } do
			local wx = sx * (hx + 0.18)
			local wy = FLOOR_TOP + wallHeight * 0.52
			local glass = part({
				pos = cf * CFrame.new(wx, wy, sz),
				size = Vector3.new(0.18, 5.4, 6.6),
				color = lighten(accent, 0.5), material = Enum.Material.Glass,
				transparency = 0.32, name = "SideWindow", parent = m,
			})
			glass.CanCollide = false
			local mullion = part({
				pos = cf * CFrame.new(sx * (hx + 0.43), wy, sz),
				size = Vector3.new(0.16, 0.18, 6.7),
				color = accent, material = Enum.Material.Metal,
				name = "SideWindowMullion", parent = m,
			})
			mullion.CanCollide = false
		end
	end

	-- Две фасадные витрины, с рамами, вынесенными перед стеклом.
	for _, sx in { -1, 1 } do
		local wx = sx * (DOOR_W / 2 + sideW / 2)
		local wy = FLOOR_TOP + wallHeight * 0.38
		local wz = -(hz + 0.18)
		local winW = math.min(sideW - 5.0, if L.key == "Money" then 6.0 else 8.2)
		local glass = part({
			pos = cf * CFrame.new(wx, wy, wz),
			size = Vector3.new(winW, 5.5, 0.18),
			color = lighten(accent, 0.45), material = Enum.Material.Glass,
			transparency = 0.30, name = "FrontWindow", parent = m,
		})
		glass.CanCollide = false
		local frameZ = -(hz + 0.36)
		for _, dx in { -winW / 2 - 0.15, winW / 2 + 0.15 } do
			local jamb = part({
				pos = cf * CFrame.new(wx + dx, wy, frameZ), size = Vector3.new(0.30, 5.82, 0.18),
				color = accent, material = Enum.Material.Metal, name = "WindowJamb", shadow = true, parent = m,
			})
			jamb.CanCollide = false
		end
		for _, dy in { -2.86, 2.86 } do
			local sill = part({
				pos = cf * CFrame.new(wx, wy + dy, frameZ), size = Vector3.new(winW, 0.30, 0.18),
				color = accent, material = Enum.Material.Metal, name = "WindowSill", shadow = true, parent = m,
			})
			sill.CanCollide = false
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
	local frameColor = lighten(accent, 0.18)
	local frontFace = -(hz + 0.42)

	-- Узкий портал: стойки не заходят в чистый проём, а перемычка имеет отдельный уровень.
	for _, sx in { -1, 1 } do
		part({
			pos = cf * CFrame.new(sx * (DOOR_W / 2 + 0.35), (FLOOR_TOP + DOOR_TOP) / 2, frontFace),
			size = Vector3.new(0.50, DOOR_TOP - FLOOR_TOP, 0.28),
			color = frameColor, material = Enum.Material.SmoothPlastic,
			name = "DoorJamb", shadow = true, parent = m,
		})
	end
	part({
		pos = cf * CFrame.new(0, DOOR_TOP + 0.40, frontFace),
		size = Vector3.new(DOOR_W + 1.0, 0.32, 0.28),
		color = frameColor, material = Enum.Material.SmoothPlastic,
		name = "DoorLintelTrim", shadow = true, parent = m,
	})
	part({
		pos = cf * CFrame.new(0, FLOOR_TOP + 0.10, -(hz + 0.72)),
		size = Vector3.new(DOOR_W - 0.20, 0.20, 1.00),
		color = darken(accent, 0.22), material = Enum.Material.Metal,
		name = "Threshold", collide = true, shadow = true, parent = m,
	})

	-- Две ступени касаются друг друга по высоте; внешняя кромка точно совпадает с дорожкой.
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

	-- Неглубокий навес над дверью: отделён от фасада и от тонкой декоративной кромки.
	local canopyY = DOOR_TOP + 3.85
	local canopyZ = -(hz + 2.50)
	part({
		pos = cf * CFrame.new(0, canopyY, canopyZ),
		size = Vector3.new(DOOR_W + 10.0, 0.40, 5.00),
		color = darken(accent, 0.18), material = Enum.Material.Metal,
		name = "EntryCanopy", shadow = true, parent = m,
	})
	part({
		pos = cf * CFrame.new(0, canopyY + 0.36, canopyZ),
		size = Vector3.new(DOOR_W + 9.0, 0.16, 4.80),
		color = accent, material = Enum.Material.SmoothPlastic,
		name = "CanopyCoping", shadow = true, parent = m,
	})
	local doorNeon = part({
		pos = cf * CFrame.new(0, DOOR_TOP + 0.28, -(hz + 0.82)),
		size = Vector3.new(DOOR_W + 1.2, 0.12, 0.12),
		color = accent, material = Enum.Material.Neon,
		name = "DoorNeon", parent = m,
	})
	doorNeon.CanCollide = false

	-- Широкая вывеска банка и компактные знаки остальных цехов.
	local icon = if L.key == "Money" then "¤" elseif L.key == "Research" then "LAB" else "DNA"
	local signText = if L.key == "Money" then "БАНК   ·   №" .. string.format("%02d", plotIndex)
		else icon .. "   " .. L.label .. "   ·   №" .. string.format("%02d", plotIndex)
	local sign = part({
		pos = cf * CFrame.new(0, DOOR_TOP + 1.70, frontFace),
		size = Vector3.new(math.min(X * 0.42, 20), 2.10, 0.50),
		color = Color3.fromHex("#171B29"), material = Enum.Material.SmoothPlastic,
		name = "LabSign", shadow = true, parent = m,
	})
	doubleSidedText(sign, signText, lighten(accent, 0.35), "LabSignText")

	-- Фонари с Neon-рассеивателем (без PointLight) по сторонам входа.
	for _, sx in { -1, 1 } do
		MapBuilder.lamp(localPoint(cf, sx * 11.8, LEVELS.PlotFloorTop, -(hz + 1.35)), accent, m, 5.2)
	end

	-- Невысокие клумбы вынесены за пределы ступеней и дорожки.
	for _, sx in { -1, 1 } do
		local px = sx * (DOOR_W / 2 + 4.5)
		local pz = -(hz + 4.4)
		part({
			pos = cf * CFrame.new(px, 1.50, pz), size = Vector3.new(3.0, 1.0, 2.0),
			color = config.color("WoodDark"), material = Enum.Material.WoodPlanks,
			name = "Planter", collide = true, shadow = true, parent = m,
		})
		local leaves = ball({
			pos = cf * CFrame.new(px, 2.49, pz), size = Vector3.new(2.3, 0.78, 1.45),
			color = config.color("Foliage"), material = Enum.Material.SmoothPlastic,
			name = "PlanterLeaves", parent = m,
		})
		leaves.CanCollide = false
		local bloom = ball({
			pos = cf * CFrame.new(px, 3.13, pz), size = Vector3.new(1.25, 0.34, 0.92),
			color = lighten(accent, 0.28), material = Enum.Material.SmoothPlastic,
			name = "PlanterFlowers", parent = m,
		})
		bloom.CanCollide = false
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
	local angle = math.rad(16)
	local run = hx + 0.45
	local rise = run * math.tan(angle)
	local slopeLen = math.sqrt(run * run + rise * rise)
	local ridgeY = wallTop + rise
	local roofDepth = Z + 0.70

	-- Лёгкие металлические скаты поднимаются над стеной на зазор; плоской
	-- крышей под ними не пользуемся, поэтому внутри нет двойного слоя кровли.
	for _, sx in { -1, 1 } do
		local tilt = -16 * sx
		slope({
			pos = cf * CFrame.new(sx * run / 2, wallTop + rise / 2 + 0.16, 0),
			size = Vector3.new(slopeLen, 0.24, roofDepth),
			tilt = tilt, tiltAxis = "Z",
			color = roofColor, material = Enum.Material.Metal,
			name = "RoofSlope", shadow = true, parent = m,
		})
		local x = sx * run * 0.58
		local y = wallTop + (run - math.abs(x)) * math.tan(angle) + 0.42
		local seam = part({
			pos = cf * CFrame.new(x, y, 0) * CFrame.Angles(0, 0, math.rad(tilt)),
			size = Vector3.new(0.14, 0.08, Z + 0.40),
			color = lighten(roofColor, 0.16), material = Enum.Material.Metal,
			name = "RoofSeam", shadow = true, parent = m,
		})
		seam.CanCollide = false
	end
	part({
		pos = cf * CFrame.new(0, ridgeY + 0.34, 0),
		size = Vector3.new(1.30, 0.36, Z + 1.0),
		color = lighten(gold, 0.08), material = Enum.Material.Metal,
		name = "RoofRidge", shadow = true, parent = m,
	})

	-- Карнизные планки вынесены за края скатов; они не пересекают кровлю.
	for _, sx in { -1, 1 } do
		part({
			pos = cf * CFrame.new(sx * (run + 0.38), wallTop + 0.28, 0),
			size = Vector3.new(0.24, 0.20, Z + 0.45),
			color = darken(gold, 0.18), material = Enum.Material.Metal,
			name = "EaveTrim", shadow = true, parent = m,
		})
	end

	-- Два треугольных фронтона закрывают торцы двускатной крыши.
	for _, sz in { -1, 1 } do
		local z = sz * (hz + 0.60)
		for _, sx in { -1, 1 } do
			part({
				pos = cf * CFrame.new(sx * run / 2, wallTop + rise / 2, z) * CFrame.Angles(0, math.rad(if sx < 0 then 90 else -90), 0),
				size = Vector3.new(0.24, rise, run),
				shape = Enum.PartType.Wedge,
				color = darken(roofColor, 0.10), material = Enum.Material.SmoothPlastic,
				name = "GableInfill", shadow = true, parent = m,
			})
		end
		MapBuilder.beam(
			localPoint(cf, -run, wallTop + 0.16, z), localPoint(cf, 0, ridgeY + 0.16, z),
			0.22, 0.22,
			{ color = lighten(gold, 0.08), material = Enum.Material.Metal, name = "GableFascia", shadow = true, parent = m }
		)
		MapBuilder.beam(
			localPoint(cf, 0, ridgeY + 0.16, z), localPoint(cf, run, wallTop + 0.16, z),
			0.22, 0.22,
			{ color = lighten(gold, 0.08), material = Enum.Material.Metal, name = "GableFascia", shadow = true, parent = m }
		)
	end

	-- Монета на лёгком фонаре над коньком — фирменная эмблема банка.
	part({
		pos = cf * CFrame.new(0, ridgeY + 0.52, 0), size = Vector3.new(7.6, 0.28, 5.6),
		color = darken(gold, 0.22), material = Enum.Material.Metal,
		name = "CoinStandBase", shadow = true, parent = m,
	})
	part({
		pos = cf * CFrame.new(0, ridgeY + 1.72, 0), size = Vector3.new(6.2, 2.0, 4.4),
		color = darken(gold, 0.36), material = Enum.Material.SmoothPlastic,
		name = "CoinLantern", shadow = true, parent = m,
	})
	for _, sx in { -1, 1 } do
		part({
			pos = cf * CFrame.new(sx * 3.18, ridgeY + 1.72, 0), size = Vector3.new(0.12, 1.72, 4.0),
			color = gold, material = Enum.Material.Neon, name = "LanternEdge", parent = m,
		})
	end
	part({
		pos = cf * CFrame.new(0, ridgeY + 2.88, 0), size = Vector3.new(6.9, 0.16, 5.0),
		color = lighten(gold, 0.12), material = Enum.Material.Metal,
		name = "CoinStandCap", shadow = true, parent = m,
	})

	local coinModel = MapBuilder.model("CoinEmblem", m)
	local coinCenter = cf * CFrame.new(0, ridgeY + 6.4, 0)
	local coin = cyl({
		pos = coinCenter, diameter = 5.8, height = 0.45, axis = "Z",
		color = gold, material = Enum.Material.Metal, name = "Coin", shadow = true, parent = coinModel,
	})
	local coinFace = part({
		pos = coinCenter * CFrame.new(0, 0, -0.37), size = Vector3.new(4.6, 4.6, 0.12),
		color = Color3.fromHex("#6E4A13"), material = Enum.Material.SmoothPlastic,
		name = "CoinFace", parent = coinModel,
	})
	doubleSidedText(coinFace, "$", Color3.fromHex("#FFE38A"), "CoinText")
	coinModel.PrimaryPart = coin
	MapBuilder.tag(coinModel, "SpinModel")
	coinModel:SetAttribute("SpinSpeed", 0.45)
	coinModel:SetAttribute("SpinAxis", Vector3.new(0, 1, 0))
end

local function buildBankFacade(m: Model, cf: CFrame, L, config)
	local hz = L.size.Z / 2
	local facadeZ = -(hz + 1.45)
	local shaftBottom = config.SurfaceLevels.PlotFloorTop + 0.56
	local shaftTop = 11.88
	local shaftHeight = shaftTop - shaftBottom
	for _, x in { -20.2, -8.0, 8.0, 20.2 } do
		cyl({
			pos = cf * CFrame.new(x, config.SurfaceLevels.PlotFloorTop + 0.28, facadeZ),
			diameter = 2.0, height = 0.56,
			color = config.color("Stone"), material = Enum.Material.Marble,
			name = "BankColumnBase", shadow = true, parent = m,
		})
		cyl({
			pos = cf * CFrame.new(x, (shaftBottom + shaftTop) / 2, facadeZ),
			diameter = 1.25, height = shaftHeight,
			color = Color3.fromHex("#E5D8BE"), material = Enum.Material.Marble,
			name = "BankColumnShaft", shadow = true, parent = m,
		})
		part({
			pos = cf * CFrame.new(x, shaftTop + 0.275, facadeZ),
			size = Vector3.new(1.85, 0.55, 1.85),
			color = lighten(config.color("Money"), 0.08), material = Enum.Material.SmoothPlastic,
			name = "BankColumnCapital", shadow = true, parent = m,
		})
	end
	part({
		pos = cf * CFrame.new(0, 12.63, facadeZ),
		size = Vector3.new(42.0, 0.40, 0.60),
		color = darken(config.color("Money"), 0.16), material = Enum.Material.Marble,
		name = "BankEntablature", shadow = true, parent = m,
	})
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
local function interiorZones(config, L)
	local byName = {}
	for _, zone in config.Plots.InteriorZones[L.key] do
		byName[zone.name] = zone
	end
	return byName
end

local function zoneCenter(zone)
	return (zone.x0 + zone.x1) / 2, (zone.y0 + zone.y1) / 2, (zone.z0 + zone.z1) / 2
end

local function markInteriorGroup(item: BasePart, groupName: string): BasePart
	item:SetAttribute("InteriorAuditGroup", groupName)
	return item
end

local function buildBankInterior(m: Model, cf: CFrame, L, config)
	local zones = interiorZones(config, L)
	local rug = zones["ковровая дорожка"]
	local teller = zones["кассовый зал"]
	local queue = zones["ограждение очереди"]
	local vault = zones["круглое хранилище"]
	local goldRack = zones["левый золотой стеллаж"]
	local depositBoxes = zones["сейфовые ячейки"]
	local mint = zones["станок чеканки"]
	local smelter = zones["плавильная печь"]
	local rates = zones["табло курсов"]
	local portrait = zones["герб и портрет"]
	local clock = zones["часы банка"]
	local columnsL = zones["мраморные колонны слева"]
	local columnsR = zones["мраморные колонны справа"]
	local chandelier = zones["люстра банка"]
	local cofferL = zones["кессонный потолок слева"]
	local cofferR = zones["кессонный потолок справа"]

	-- Тёплая красная дорожка ведёт к кассам; это единственная вещь, которой
	-- намеренно разрешено пересекать нижнюю часть дверного коридора.
	local rugX, rugY, rugZ = zoneCenter(rug)
	local runner = part({
		pos = cf * CFrame.new(rugX, rugY, rugZ),
		size = Vector3.new(rug.x1 - rug.x0, rug.y1 - rug.y0, rug.z1 - rug.z0),
		color = Color3.fromHex("#76383B"), material = Enum.Material.Fabric,
		name = "BankRunner", parent = m,
	})
	runner.CanCollide = false

	-- Настоящее кассовое окно: длинная стойка, три стеклянных окошка,
	-- отдельные перегородки и решётки, а не условная одинокая тумба.
	local tx, _, tz = zoneCenter(teller)
	part({
		pos = cf * CFrame.new(tx, 1.90, tz - 0.05), size = Vector3.new(13.6, 1.16, 2.0),
		color = Color3.fromHex("#74533B"), material = Enum.Material.WoodPlanks,
		name = "TellerCounterBase", collide = true, shadow = true, parent = m,
	})
	part({
		pos = cf * CFrame.new(tx, 2.56, tz - 0.05), size = Vector3.new(14.0, 0.16, 2.25),
		color = Color3.fromHex("#D9CCB4"), material = Enum.Material.Marble,
		name = "TellerCounterTop", shadow = true, parent = m,
	})
	local tellerGroup = "bank-teller-window"
	for _, x in { -7.1, -2.35, 2.35, 7.1 } do
		markInteriorGroup(part({
			pos = cf * CFrame.new(x, 3.78, 0.32), size = Vector3.new(0.18, 2.24, 0.24),
			color = Color3.fromHex("#B69252"), material = Enum.Material.Metal,
			name = "TellerWindowPost", shadow = true, parent = m,
		}), tellerGroup)
	end
	markInteriorGroup(part({
		pos = cf * CFrame.new(0, 2.73, 0.32), size = Vector3.new(14.4, 0.14, 0.24),
		color = Color3.fromHex("#C2A45F"), material = Enum.Material.Metal,
		name = "TellerWindowSill", shadow = true, parent = m,
	}), tellerGroup)
	markInteriorGroup(part({
		pos = cf * CFrame.new(0, 4.98, 0.32), size = Vector3.new(14.4, 0.16, 0.24),
		color = Color3.fromHex("#C2A45F"), material = Enum.Material.Metal,
		name = "TellerWindowHeader", shadow = true, parent = m,
	}), tellerGroup)
	for i, x in { -4.7, 0, 4.7 } do
		local pane = part({
			pos = cf * CFrame.new(x, 3.58, 0.08), size = Vector3.new(4.08, 1.54, 0.08),
			color = Color3.fromHex("#D8F1E9"), material = Enum.Material.Glass,
			transparency = 0.38, name = "CashExchangeGlass", parent = m,
		})
		pane.CanCollide = false
		markInteriorGroup(pane, tellerGroup)
		for _, dx in { 0 } do
			markInteriorGroup(part({
				pos = cf * CFrame.new(x + dx, 3.58, 0.30), size = Vector3.new(0.08, 1.12, 0.08),
				color = Color3.fromHex("#B99553"), material = Enum.Material.Metal,
				name = "TellerSecurityBar", parent = m,
			}), tellerGroup)
		end
		local openingSign = part({
			pos = cf * CFrame.new(x, 4.58, 0.24), size = Vector3.new(2.2, 0.28, 0.10),
			color = Color3.fromHex("#21302D"), material = Enum.Material.SmoothPlastic,
			name = "TellerWindowLabel", parent = m,
		})
		addTextFace(openingSign, Enum.NormalId.Front, if i == 2 then "ОБМЕН" else "КАССА", Color3.fromHex("#F6D77C"), "TellerText")
	end
	for _, x in { -4.8, 0, 4.8 } do
		part({
			pos = cf * CFrame.new(x, 2.77, -1.0), size = Vector3.new(1.15, 0.10, 0.48),
			color = Color3.fromHex("#C5A258"), material = Enum.Material.Metal,
			name = "CashTray", shadow = true, parent = m,
		})
	end

	-- Латунные стойки и низкие барьеры формируют понятную очередь к окнам.
	local queueGroup = "bank-queue-rail"
	for i, x in { -7.0, -3.5, 0, 3.5, 7.0 } do
		markInteriorGroup(cyl({
			pos = cf * CFrame.new(x, 1.46, -5.16), diameter = 0.54, height = 0.14, axis = "Y",
			color = Color3.fromHex("#B69A62"), material = Enum.Material.Metal,
			name = "QueuePostFoot", parent = m,
		}), queueGroup)
		markInteriorGroup(cyl({
			pos = cf * CFrame.new(x, 2.13, -5.16), diameter = 0.28, height = 1.20, axis = "Y",
			color = Color3.fromHex("#8B7958"), material = Enum.Material.Metal,
			name = "QueuePost", shadow = true, parent = m,
		}), queueGroup)
	end
	for _, x in { -5.25, -1.75, 1.75, 5.25 } do
		markInteriorGroup(part({
			pos = cf * CFrame.new(x, 2.11, -4.82), size = Vector3.new(3.12, 0.10, 0.12),
			color = Color3.fromHex("#B69A62"), material = Enum.Material.Metal,
			name = "QueueRail", parent = m,
		}), queueGroup)
	end

	-- Круглая банковская дверь: обод, тяжёлый створчатый диск, двенадцать
	-- болтов и медленный вращающийся штурвал (SpinModel).
	local _, _, vaultZ = zoneCenter(vault)
	local vaultFaceZ = 15.56
	local vaultGroup = "bank-vault-door"
	markInteriorGroup(cyl({
		pos = cf * CFrame.new(0, 6.0, vaultFaceZ + 0.22), diameter = 6.60, height = 0.18, axis = "Z",
		color = Color3.fromHex("#59606A"), material = Enum.Material.Metal,
		name = "VaultOuterRing", shadow = true, parent = m,
	}), vaultGroup)
	markInteriorGroup(cyl({
		pos = cf * CFrame.new(0, 6.0, vaultFaceZ), diameter = 6.0, height = 0.46, axis = "Z",
		color = Color3.fromHex("#46515D"), material = Enum.Material.Metal,
		name = "VaultDoor", shadow = true, parent = m,
	}), vaultGroup)
	markInteriorGroup(cyl({
		pos = cf * CFrame.new(0, 6.0, vaultFaceZ - 0.30), diameter = 4.80, height = 0.12, axis = "Z",
		color = Color3.fromHex("#B99048"), material = Enum.Material.Metal,
		name = "VaultDoorFace", shadow = true, parent = m,
	}), vaultGroup)
	for i = 0, 5 do
		local a = math.rad(i * 60)
		markInteriorGroup(ball({
			pos = cf * CFrame.new(math.cos(a) * 2.70, 6 + math.sin(a) * 2.70, vaultFaceZ - 0.16),
			diameter = 0.17, color = Color3.fromHex("#E5CF8B"), material = Enum.Material.Metal,
			name = "VaultBolt", parent = m,
		}), vaultGroup)
	end
	for _, x in { -3.27, 3.27 } do
		markInteriorGroup(part({
			pos = cf * CFrame.new(x, 6.0, vaultFaceZ + 0.08), size = Vector3.new(0.22, 6.55, 0.54),
			color = Color3.fromHex("#7F6A43"), material = Enum.Material.Metal,
			name = "VaultDoorJamb", shadow = true, parent = m,
		}), vaultGroup)
	end
	for _, y in { 2.56, 9.44 } do
		markInteriorGroup(part({
			pos = cf * CFrame.new(0, y, vaultFaceZ + 0.08), size = Vector3.new(7.28, 0.22, 0.54),
			color = Color3.fromHex("#7F6A43"), material = Enum.Material.Metal,
			name = "VaultDoorHeader", shadow = true, parent = m,
		}), vaultGroup)
	end
	local wheel = MapBuilder.model("VaultWheelSpin", m)
	local wheelZ = vaultFaceZ - 0.48
	local wheelHub = markInteriorGroup(cyl({
		pos = cf * CFrame.new(0, 6.0, wheelZ), diameter = 0.62, height = 0.12, axis = "Z",
		color = Color3.fromHex("#F2D482"), material = Enum.Material.Metal,
		name = "VaultWheelHub", shadow = true, parent = wheel,
	}), vaultGroup)
	for angleDeg = 0, 270, 90 do
		local a = math.rad(angleDeg)
		markInteriorGroup(part({
			pos = cf * CFrame.new(math.cos(a) * 0.95, 6.0 + math.sin(a) * 0.95, wheelZ - 0.12)
				* CFrame.Angles(0, 0, a),
			size = Vector3.new(1.55, 0.12, 0.10),
			color = Color3.fromHex("#E7CE84"), material = Enum.Material.Metal,
			name = "VaultWheelSpoke", shadow = true, parent = wheel,
		}), vaultGroup)
	end
	wheel.PrimaryPart = wheelHub
	MapBuilder.tag(wheel, "SpinModel")
	wheel:SetAttribute("SpinSpeed", 0.22)
	wheel:SetAttribute("SpinAxis", Vector3.new(0, 0, 1))

	-- Открытая витрина слитков и монет, с латунными кронштейнами и двумя полками.
	local rackGroup = "bank-bullion-display"
	for _, y in { 2.80, 5.30 } do
		markInteriorGroup(part({
			pos = cf * CFrame.new(-19.8, y, 0), size = Vector3.new(1.80, 0.16, 8.0),
			color = Color3.fromHex("#6B523B"), material = Enum.Material.WoodPlanks,
			name = "GoldShelf", shadow = true, parent = m,
		}), rackGroup)
	end
	for _, z in { -3.75, 3.75 } do
		markInteriorGroup(part({
			pos = cf * CFrame.new(-19.8, 4.05, z), size = Vector3.new(0.20, 3.60, 0.20),
			color = Color3.fromHex("#8D7048"), material = Enum.Material.Metal,
			name = "GoldShelfSupport", shadow = true, parent = m,
		}), rackGroup)
	end
	for _, row in { { 3.12, -2.4 }, { 5.62, -2.4 } } do
		for _, z in { -1.8, 1.8 } do
			markInteriorGroup(part({
				pos = cf * CFrame.new(-20.10, row[1], z), size = Vector3.new(0.78, 0.44, 1.12),
				color = Color3.fromHex("#E5B834"), material = Enum.Material.Metal,
				name = "GoldIngot", shadow = true, parent = m,
			}), rackGroup)
		end
	end
	for stack = 0, 1 do
		cyl({
			pos = cf * CFrame.new(-19.28, 2.98 + stack * 0.12, 0), diameter = 0.58, height = 0.09, axis = "Y",
			color = Color3.fromHex("#F3CF59"), material = Enum.Material.Metal,
			name = "CoinStack", parent = m,
		})
	end
	local spinningCoin = cyl({
		pos = cf * CFrame.new(-19.15, 4.0, 3.05), diameter = 0.90, height = 0.12, axis = "Z",
		color = Color3.fromHex("#F5CF57"), material = Enum.Material.Metal,
		name = "DisplayCoinSpin", shadow = true, parent = m,
	})
	MapBuilder.tag(spinningCoin, "Spin")
	spinningCoin:SetAttribute("SpinSpeed", 0.5)
	spinningCoin:SetAttribute("SpinAxis", Vector3.new(0, 1, 0))

	-- Стена из девяти номерных ячеек для сдачи ключей/сейфовых коробок.
	for row = 0, 1 do
		for col = 0, 2 do
			local y = 2.20 + row * 1.52
			local z = -3.0 + col * 3.0
			local door = part({
				pos = cf * CFrame.new(19.55, y, z), size = Vector3.new(0.18, 1.02, 2.12),
				color = if (row + col) % 2 == 0 then Color3.fromHex("#858E9A") else Color3.fromHex("#A7ADB3"),
				material = Enum.Material.Metal, name = "DepositBoxDoor", shadow = true, parent = m,
			})
			addTextFace(door, Enum.NormalId.Right, string.format("%02d", row * 3 + col + 1), Color3.fromHex("#F4D785"), "DepositNumber")
			ball({
				pos = cf * CFrame.new(19.74, y, z + 0.66), diameter = 0.16,
				color = Color3.fromHex("#E8D39B"), material = Enum.Material.Metal,
				name = "DepositBoxKnob", parent = m,
			})
		end
	end

	-- Компактный чеканный пресс: стойки, штамп, подложка и отдельный вращающийся маховик.
	local mintGroup = "bank-minting-machine"
	markInteriorGroup(part({
		pos = cf * CFrame.new(11.4, 2.12, 0), size = Vector3.new(2.50, 1.46, 2.80),
		color = Color3.fromHex("#434A53"), material = Enum.Material.Metal,
		name = "MintPressBase", collide = true, shadow = true, parent = m,
	}), mintGroup)
	markInteriorGroup(part({
		pos = cf * CFrame.new(11.4, 1.39, 0), size = Vector3.new(2.72, 0.14, 3.02),
		color = Color3.fromHex("#78653F"), material = Enum.Material.Metal,
		name = "MintPressFoot", shadow = true, parent = m,
	}), mintGroup)
	markInteriorGroup(part({
		pos = cf * CFrame.new(11.4, 2.94, 0), size = Vector3.new(2.30, 0.16, 2.60),
		color = Color3.fromHex("#B9A36F"), material = Enum.Material.Metal,
		name = "MintDiePlate", shadow = true, parent = m,
	}), mintGroup)
	for _, x in { 10.58, 12.22 } do
		markInteriorGroup(part({
			pos = cf * CFrame.new(x, 3.82, 0.30), size = Vector3.new(0.18, 1.56, 0.22),
			color = Color3.fromHex("#7D8790"), material = Enum.Material.Metal,
			name = "MintPressGuide", shadow = true, parent = m,
		}), mintGroup)
	end
	markInteriorGroup(part({
		pos = cf * CFrame.new(11.4, 4.60, 0.30), size = Vector3.new(2.20, 0.28, 0.62),
		color = Color3.fromHex("#9A7735"), material = Enum.Material.Metal,
		name = "MintPressHead", shadow = true, parent = m,
	}), mintGroup)
	markInteriorGroup(cyl({
		pos = cf * CFrame.new(11.4, 4.00, 0.20), diameter = 0.60, height = 0.88, axis = "Y",
		color = Color3.fromHex("#E3C35F"), material = Enum.Material.Metal,
		name = "MintStamp", shadow = true, parent = m,
	}), mintGroup)
	local flywheel = cyl({
		pos = cf * CFrame.new(11.4, 3.65, -1.52), diameter = 0.92, height = 0.12, axis = "Z",
		color = Color3.fromHex("#C6A44B"), material = Enum.Material.Metal,
		name = "MintFlywheelSpin", shadow = true, parent = m,
	})
	markInteriorGroup(flywheel, mintGroup)
	MapBuilder.tag(flywheel, "Spin")
	flywheel:SetAttribute("SpinSpeed", 0.7)
	flywheel:SetAttribute("SpinAxis", Vector3.new(0, 0, 1))
	cyl({
		pos = cf * CFrame.new(11.4, 3.04, 0), diameter = 0.78, height = 0.10, axis = "Y",
		color = Color3.fromHex("#F1CD58"), material = Enum.Material.Metal,
		name = "FreshlyMintedCoin", parent = m,
	})

	-- Маленькая печь плавильщика: тёмный корпус, огненное окно, дымоход и тигель.
	local smeltGroup = "bank-smelter"
	markInteriorGroup(part({
		pos = cf * CFrame.new(-11.0, 3.15, 13.70), size = Vector3.new(3.20, 3.60, 3.00),
		color = Color3.fromHex("#4A4140"), material = Enum.Material.Slate,
		name = "SmelterBody", collide = true, shadow = true, parent = m,
	}), smeltGroup)
	markInteriorGroup(part({
		pos = cf * CFrame.new(-11.0, 1.50, 13.70), size = Vector3.new(3.42, 0.36, 3.22),
		color = Color3.fromHex("#62574E"), material = Enum.Material.Metal,
		name = "SmelterFoot", shadow = true, parent = m,
	}), smeltGroup)
	local furnaceGlow = part({
		pos = cf * CFrame.new(-11.0, 3.25, 12.04), size = Vector3.new(1.55, 1.55, 0.10),
		color = Color3.fromHex("#F28B32"), material = Enum.Material.Neon,
		name = "SmelterFireWindow", parent = m,
	})
	markInteriorGroup(furnaceGlow, smeltGroup)
	furnaceGlow.CanCollide = false
	local furnaceSign = part({
		pos = cf * CFrame.new(-11.0, 5.20, 12.10), size = Vector3.new(2.60, 0.48, 0.16),
		color = Color3.fromHex("#302627"), material = Enum.Material.SmoothPlastic,
		name = "SmelterWarningSign", parent = m,
	})
	markInteriorGroup(furnaceSign, smeltGroup)
	addTextFace(furnaceSign, Enum.NormalId.Front, "ЖАРКО!\nНЕ ЛИЗАТЬ", Color3.fromHex("#FFD28D"), "SmelterWarning")
	markInteriorGroup(cyl({
		pos = cf * CFrame.new(-11.0, 6.08, 13.70), diameter = 0.88, height = 2.10, axis = "Y",
		color = Color3.fromHex("#514B4C"), material = Enum.Material.Metal,
		name = "SmelterFlue", shadow = true, parent = m,
	}), smeltGroup)
	markInteriorGroup(cyl({
		pos = cf * CFrame.new(-8.55, 2.12, 13.65), diameter = 1.42, height = 1.40, axis = "Y",
		color = Color3.fromHex("#737B82"), material = Enum.Material.Metal,
		name = "GoldCrucible", shadow = true, parent = m,
	}), smeltGroup)
	markInteriorGroup(cyl({
		pos = cf * CFrame.new(-8.55, 2.88, 13.65), diameter = 1.06, height = 0.10, axis = "Y",
		color = Color3.fromHex("#E58B39"), material = Enum.Material.Neon,
		name = "MoltenGold", parent = m,
	}), smeltGroup)

	-- Курсы обмена, герб хранителей монет и часы висят на задней стене.
	local rx, ry, rz = zoneCenter(rates)
	local rateBoard = part({
		pos = cf * CFrame.new(rx, ry, rz - 0.12), size = Vector3.new(4.40, 4.40, 0.18),
		color = Color3.fromHex("#17232E"), material = Enum.Material.SmoothPlastic,
		name = "ExchangeRateBoard", shadow = true, parent = m,
	})
	addTextFace(rateBoard, Enum.NormalId.Front, "КУРС МОНЕТ\n1 GOLD = 10 PET\nКАССА ОТКРЫТА", Color3.fromHex("#F7DB82"), "ExchangeRateText")
	local px, py, pz = zoneCenter(portrait)
	local crestPanel = part({
		pos = cf * CFrame.new(px, py, pz - 0.12), size = Vector3.new(4.50, 4.30, 0.18),
		color = Color3.fromHex("#4B3522"), material = Enum.Material.WoodPlanks,
		name = "BankPortraitFrame", shadow = true, parent = m,
	})
	addTextFace(crestPanel, Enum.NormalId.Front, "ГИЛЬДИЯ ХРАНИТЕЛЕЙ\nЗОЛОТОЙ КОТ\nС 1907 ГОДА", Color3.fromHex("#FFE5A6"), "BankPortraitText")
	part({
		pos = cf * CFrame.new(px, py - 0.35, pz - 0.34), size = Vector3.new(1.05, 1.15, 0.12),
		color = Color3.fromHex("#D3A73C"), material = Enum.Material.Metal,
		name = "BankCrestRelief", shadow = true, parent = m,
	})
	local cx, cy, cz = zoneCenter(clock)
	local clockCase = part({
		pos = cf * CFrame.new(cx, cy, cz - 0.12), size = Vector3.new(3.50, 3.50, 0.18),
		color = Color3.fromHex("#6D5237"), material = Enum.Material.WoodPlanks,
		name = "BankClockCase", shadow = true, parent = m,
	})
	addTextFace(clockCase, Enum.NormalId.Front, "XII\n11   1\n10  2\n09  03\n8  6  4", Color3.fromHex("#F1D99A"), "BankClockDial")
	cyl({
		pos = cf * CFrame.new(cx, cy, cz - 0.38), diameter = 2.46, height = 0.10, axis = "Z",
		color = Color3.fromHex("#E5D6B7"), material = Enum.Material.SmoothPlastic,
		name = "BankClockFace", parent = m,
	})

	-- Внутренние мраморные колонны, четыре штуки с отдельными базами и капителями.
	for _, spec in { { -19.65, 7.55, columnsL }, { -19.65, 10.80, columnsL }, { 19.65, 7.55, columnsR }, { 19.65, 10.80, columnsR } } do
		local x, z = spec[1], spec[2]
		cyl({
			pos = cf * CFrame.new(x, 1.60, z), diameter = 1.34, height = 0.56, axis = "Y",
			color = Color3.fromHex("#D6C8AD"), material = Enum.Material.Marble,
			name = "InteriorColumnBase", shadow = true, parent = m,
		})
		cyl({
			pos = cf * CFrame.new(x, 6.54, z), diameter = 0.92, height = 9.32, axis = "Y",
			color = Color3.fromHex("#E7DDC8"), material = Enum.Material.Marble,
			name = "InteriorMarbleColumn", shadow = true, parent = m,
		})
		part({
			pos = cf * CFrame.new(x, 11.50, z), size = Vector3.new(1.38, 0.60, 1.38),
			color = Color3.fromHex("#D1B66D"), material = Enum.Material.SmoothPlastic,
			name = "InteriorColumnCapital", shadow = true, parent = m,
		})
	end

	-- Кессоны из утопленных панелей и двух уровней пересекающихся балок.
	for _, spec in { { -1, cofferL }, { 1, cofferR } } do
		local sign, zbox = spec[1], spec[2]
		local centerX = (zbox.x0 + zbox.x1) / 2
		local railXs = if sign < 0 then { -15.0, -9.0 } else { 9.0, 15.0 }
		for _, x in railXs do
			part({
				pos = cf * CFrame.new(x, 15.26, 0), size = Vector3.new(0.16, 0.14, 22.0),
				color = Color3.fromHex("#8A7049"), material = Enum.Material.WoodPlanks,
				name = "CofferBeamLong", shadow = true, parent = m,
			})
		end
		for _, z in { -8.0, 0, 8.0 } do
			part({
				pos = cf * CFrame.new(centerX, 15.72, z), size = Vector3.new(11.6, 0.14, 0.16),
				color = Color3.fromHex("#A78A58"), material = Enum.Material.WoodPlanks,
				name = "CofferBeamCross", shadow = true, parent = m,
			})
		end
		for _, x in if sign < 0 then { -13.0, -7.0 } else { 7.0, 13.0 } do
			for _, z in { -5.0, 5.0 } do
				part({
					pos = cf * CFrame.new(x, 14.84, z), size = Vector3.new(3.6, 0.10, 4.6),
					color = Color3.fromHex("#E4D5B7"), material = Enum.Material.SmoothPlastic,
					name = "CofferInsetPanel", parent = m,
				})
			end
		end
	end

	-- Латунная люстра с шестью тёплыми Neon-лампами, без PointLight.
	local chGroup = "bank-chandelier"
	markInteriorGroup(cyl({
		pos = cf * CFrame.new(0, 13.80, 0), diameter = 0.18, height = 0.70, axis = "Y",
		color = Color3.fromHex("#B49A61"), material = Enum.Material.Metal,
		name = "ChandelierChain", parent = m,
	}), chGroup)
	markInteriorGroup(cyl({
		pos = cf * CFrame.new(0, 13.35, 0), diameter = 3.20, height = 0.16, axis = "Y",
		color = Color3.fromHex("#C3A65D"), material = Enum.Material.Metal,
		name = "ChandelierRing", shadow = true, parent = m,
	}), chGroup)
	for i = 0, 3 do
		local a = math.rad(i * 90)
		local x, z = math.cos(a) * 1.25, math.sin(a) * 1.25
		markInteriorGroup(MapBuilder.beam(
			localPoint(cf, 0, 13.31, 0), localPoint(cf, x, 12.92, z), 0.10, 0.10,
			{ color = Color3.fromHex("#B99B5A"), material = Enum.Material.Metal, name = "ChandelierArm", parent = m }
		), chGroup)
		markInteriorGroup(ball({
			pos = cf * CFrame.new(x, 12.68, z), diameter = 0.42,
			color = Color3.fromHex("#E7B95C"), material = Enum.Material.Neon,
			name = "ChandelierBulb", parent = m,
		}), chGroup)
	end
end

local function buildResearchInterior(m: Model, cf: CFrame, L, config)
	local zones = interiorZones(config, L)
	local bench = zones["лабораторный стол и микроскоп"]
	local shelfL = zones["левая реактивная стойка и трубы"]
	local shelfR = zones["правая реактивная стойка и трубы"]
	local terminal = zones["терминал"]
	local formula = zones["доска формул"]
	local telescope = zones["телескоп у окна"]
	local dnaZone = zones["вращающаяся модель ДНК"]
	local fume = zones["вытяжной шкаф"]
	local lamps = zones["верхние лампы лаборатории"]
	local bx, _, bz = zoneCenter(bench)

	-- Длинный центральный стол с холодной металлической основой и светлой крышкой.
	part({
		pos = cf * CFrame.new(bx, 1.82, bz), size = Vector3.new(18.0, 1.00, 3.20),
		color = Color3.fromHex("#3C5663"), material = Enum.Material.Metal,
		name = "LabBenchBase", collide = true, shadow = true, parent = m,
	})
	part({
		pos = cf * CFrame.new(bx, 2.41, bz), size = Vector3.new(19.0, 0.18, 3.60),
		color = Color3.fromHex("#DDE9F2"), material = Enum.Material.Marble,
		name = "LabBenchTop", shadow = true, parent = m,
	})

	-- Микроскоп с основанием, стойкой, предметным столиком и наклонным окуляром.
	local mx, mz = -4.5, 0
	part({
		pos = cf * CFrame.new(mx, 2.65, mz), size = Vector3.new(2.20, 0.14, 1.80),
		color = config.color("Metal"), material = Enum.Material.Metal,
		name = "MicroscopeFoot", shadow = true, parent = m,
	})
	part({
		pos = cf * CFrame.new(mx, 3.47, mz), size = Vector3.new(0.18, 1.50, 0.18),
		color = config.color("MetalDark"), material = Enum.Material.Metal,
		name = "MicroscopeStand", shadow = true, parent = m,
	})
	part({
		pos = cf * CFrame.new(mx, 4.46, mz), size = Vector3.new(1.50, 0.12, 1.20),
		color = Color3.fromHex("#B9DCE5"), material = Enum.Material.Glass,
		name = "MicroscopeStage", parent = m,
	})
	part({
		pos = cf * CFrame.new(mx + 0.95, 5.08, mz) * CFrame.Angles(0, 0, math.rad(-16)),
		size = Vector3.new(0.30, 1.00, 0.30),
		color = config.color("Metal"), material = Enum.Material.Metal,
		name = "MicroscopeTube", shadow = true, parent = m,
	})

	-- Штатив с шестью пробирками и две колбы; все предметы опираются на столешницу.
	part({
		pos = cf * CFrame.new(2.8, 2.60, -0.10), size = Vector3.new(5.8, 0.16, 1.30),
		color = Color3.fromHex("#607C87"), material = Enum.Material.Metal,
		name = "TestTubeRack", shadow = true, parent = m,
	})
	for i, color in { Color3.fromHex("#55BFD9"), Color3.fromHex("#71D6A7"), Color3.fromHex("#D17BE5"), Color3.fromHex("#F0C44E"), Color3.fromHex("#70A7FF"), Color3.fromHex("#F08E79") } do
		cyl({
			pos = cf * CFrame.new(0.55 + (i - 1) * 0.90, 3.12, -0.10), diameter = 0.48, height = 0.88, axis = "Y",
			color = color, material = Enum.Material.Glass, transparency = 0.22,
			name = "ResearchTestTube", parent = m,
		})
	end
	local flaskGroup = "research-glassware"
	for i, spec in { { 6.2, -0.78, Color3.fromHex("#62D9CC") }, { 7.7, 0.72, Color3.fromHex("#D397FF") } } do
		local x, z, color = spec[1], spec[2], spec[3]
		markInteriorGroup(ball({
			pos = cf * CFrame.new(x, 3.02, z), size = Vector3.new(0.92, 0.82, 0.92),
			color = color, material = Enum.Material.Glass, transparency = 0.20,
			name = "RoundLabFlask", parent = m,
		}), flaskGroup)
		markInteriorGroup(cyl({
			pos = cf * CFrame.new(x, 3.58, z), diameter = 0.34, height = 0.36, axis = "Y",
			color = color, material = Enum.Material.Glass, transparency = 0.16,
			name = "FlaskNeck", parent = m,
		}), flaskGroup)
	end

	-- Две химические стойки с образцами, книгами и трубами по боковым стенам.
	for _, spec in { { -1, shelfL }, { 1, shelfR } } do
		local side, zone = spec[1], spec[2]
		local x = side * 19.6
		for _, y in { 3.0, 6.0 } do
			part({
				pos = cf * CFrame.new(x, y, 0), size = Vector3.new(1.40, 0.16, 8.0),
				color = Color3.fromHex("#91A7AF"), material = Enum.Material.Glass,
				transparency = 0.16, name = "ReagentShelf", parent = m,
			})
		end
		for _, z in { -3.5, 3.5 } do
			part({ pos = cf * CFrame.new(x, 2.12, z), size = Vector3.new(0.20, 1.60, 0.20), color = config.color("Metal"), material = Enum.Material.Metal, name = "ReagentShelfLeg", shadow = true, parent = m })
			part({ pos = cf * CFrame.new(x, 4.58, z), size = Vector3.new(0.20, 2.76, 0.20), color = config.color("Metal"), material = Enum.Material.Metal, name = "ReagentShelfLeg", shadow = true, parent = m })
		end
		for row, y in { 3.68, 6.68 } do
			for vial, z in { -2.7, 0, 2.7 } do
				cyl({
					pos = cf * CFrame.new(side * 19.6, y, z), diameter = 0.72, height = 1.20, axis = "Y",
					color = if (row + vial) % 2 == 0 then Color3.fromHex("#5AC9DC") else Color3.fromHex("#B77BE5"),
					material = Enum.Material.Glass, transparency = 0.20,
					name = "ReagentVial", parent = m,
				})
			end
		end
	end
	for _, side in { -1, 1 } do
		for _, z in { -4.4, 4.4 } do
			local pipe = cyl({
				pos = cf * CFrame.new(side * 20.8, 7.93, z), diameter = 0.30, height = 12.0, axis = "Y",
				color = config.color("Metal"), material = Enum.Material.Metal,
				name = "LabWallPipe", shadow = true, parent = m,
			})
			markInteriorGroup(pipe, "research-pipe-valve")
			for _, y in { 3.0, 7.0, 11.0 } do
				markInteriorGroup(cyl({
					pos = cf * CFrame.new(side * 20.8, y, z), diameter = 0.48, height = 0.14, axis = "Y",
					color = Color3.fromHex("#89939B"), material = Enum.Material.Metal,
					name = "LabPipeCoupler", parent = m,
				}), "research-pipe-valve")
			end
		end
	end
	for _, side in { -1, 1 } do
		local valve = cyl({
			pos = cf * CFrame.new(side * 20.10, 5.3, 0.0), diameter = 0.78, height = 0.16, axis = "X",
			color = Color3.fromHex("#C99A45"), material = Enum.Material.Metal,
			name = "ReagentPipeValve", shadow = true, parent = m,
		})
		markInteriorGroup(valve, "research-pipe-valve")
		markInteriorGroup(cyl({
			pos = cf * CFrame.new(side * 20.42, 5.3, 0.0), diameter = 0.14, height = 0.55, axis = "X",
			color = config.color("MetalDark"), material = Enum.Material.Metal,
			name = "ValveStem", parent = m,
		}), "research-pipe-valve")
	end

	-- Терминал с отдельным монитором, клавиатурой и маленькими статусными индикаторами.
	local tx, _, tz = zoneCenter(terminal)
	part({
		pos = cf * CFrame.new(tx, 2.03, 13.35), size = Vector3.new(8.0, 1.42, 2.0),
		color = Color3.fromHex("#263943"), material = Enum.Material.Metal,
		name = "LabTerminal", collide = true, shadow = true, parent = m,
	})
	local screen = part({
		pos = cf * CFrame.new(tx, 4.25, 14.98), size = Vector3.new(7.20, 2.60, 0.18),
		color = Color3.fromHex("#163C4D"), material = Enum.Material.SmoothPlastic,
		name = "LabTerminalScreen", shadow = true, parent = m,
	})
	addTextFace(screen, Enum.NormalId.Front, "PET LAB\nСИМУЛЯЦИЯ  98%\nОБРАЗЕЦ ГОТОВ", Color3.fromHex("#8AE8FF"), "TerminalText")
	part({
		pos = cf * CFrame.new(tx, 2.84, 13.35), size = Vector3.new(3.60, 0.12, 0.82),
		color = Color3.fromHex("#33505A"), material = Enum.Material.Metal,
		name = "LabKeypadBase", parent = m,
	})
	part({
		pos = cf * CFrame.new(tx, 2.94, 13.35), size = Vector3.new(3.20, 0.08, 0.70),
		color = Color3.fromHex("#399DB8"), material = Enum.Material.Neon,
		name = "LabKeypadGlow", parent = m,
	})
	for _, x in { -2.8, 2.8 } do
		ball({
			pos = cf * CFrame.new(x, 3.05, 13.0), diameter = 0.26,
			color = if x < 0 then Color3.fromHex("#57DDA1") else Color3.fromHex("#EFCF63"),
			material = Enum.Material.Neon, name = "TerminalStatusLight", parent = m,
		})
	end

	local fx, fy, fz = zoneCenter(formula)
	local board = part({
		pos = cf * CFrame.new(fx, fy, fz - 0.12), size = Vector3.new(11.50, 4.20, 0.18),
		color = Color3.fromHex("#183345"), material = Enum.Material.SmoothPlastic,
		name = "FormulaBoard", shadow = true, parent = m,
	})
	addTextFace(board, Enum.NormalId.Front, "E = PET²\nH₂O + N₃ → ✦\nНЕ ТРОГАТЬ: ОПЫТ!", Color3.fromHex("#A6F3FF"), "FormulaText")

	-- Закрытая вытяжка у задней стены: тумба, стеклянный колпак и вытяжная труба.
	local fumeGroup = "research-fume-hood"
	markInteriorGroup(part({
		pos = cf * CFrame.new(13.0, 2.00, 13.35), size = Vector3.new(4.90, 1.36, 2.70),
		color = Color3.fromHex("#526873"), material = Enum.Material.Metal,
		name = "FumeHoodBase", collide = true, shadow = true, parent = m,
	}), fumeGroup)
	markInteriorGroup(part({
		pos = cf * CFrame.new(13.0, 2.76, 13.35), size = Vector3.new(5.10, 0.16, 2.82),
		color = Color3.fromHex("#DDE9F2"), material = Enum.Material.Marble,
		name = "FumeHoodWorktop", shadow = true, parent = m,
	}), fumeGroup)
	for _, x in { 10.55, 15.45 } do
		local sideGlass = part({
			pos = cf * CFrame.new(x, 4.05, 13.35), size = Vector3.new(0.12, 2.40, 2.35),
			color = Color3.fromHex("#B9E4EA"), material = Enum.Material.Glass,
			transparency = 0.38, name = "FumeHoodSideGlass", parent = m,
		})
		sideGlass.CanCollide = false
		markInteriorGroup(sideGlass, fumeGroup)
	end
	local rearGlass = part({
		pos = cf * CFrame.new(13.0, 4.05, 14.52), size = Vector3.new(4.90, 2.40, 0.12),
		color = Color3.fromHex("#B9E4EA"), material = Enum.Material.Glass,
		transparency = 0.42, name = "FumeHoodRearGlass", parent = m,
	})
	rearGlass.CanCollide = false
	markInteriorGroup(rearGlass, fumeGroup)
	local topRail = markInteriorGroup(part({
		pos = cf * CFrame.new(13.0, 5.30, 13.35), size = Vector3.new(5.05, 0.16, 2.48),
		color = Color3.fromHex("#748791"), material = Enum.Material.Metal,
		name = "FumeHoodTopRail", parent = m,
	}), fumeGroup)
	markInteriorGroup(cyl({
		pos = cf * CFrame.new(13.0, 6.45, 14.45), diameter = 0.52, height = 2.10, axis = "Y",
		color = config.color("Metal"), material = Enum.Material.Metal,
		name = "FumeHoodExhaust", shadow = true, parent = m,
	}), fumeGroup)
	local warning = part({
		pos = cf * CFrame.new(13.0, 5.72, 12.03), size = Vector3.new(3.80, 0.56, 0.12),
		color = Color3.fromHex("#1D3339"), material = Enum.Material.SmoothPlastic,
		name = "FumeHoodWarning", parent = m,
	})
	markInteriorGroup(warning, fumeGroup)
	addTextFace(warning, Enum.NormalId.Front, "ВЫТЯЖКА: ВКЛЮЧЕНА · ОПЫТ НЕ ТРОГАТЬ", Color3.fromHex("#96EDF1"), "HoodWarningText")
	markInteriorGroup(cyl({
		pos = cf * CFrame.new(12.15, 3.35, 13.0), diameter = 0.54, height = 0.86, axis = "Y",
		color = Color3.fromHex("#73CFE0"), material = Enum.Material.Glass, transparency = 0.22,
		name = "FumeBeaker", parent = m,
	}), fumeGroup)

	-- Телескоп на собственной стойке у бокового окна и отдельный поисковик.
	local ox, _, oz = zoneCenter(telescope)
	local telescopeGroup = "research-telescope"
	markInteriorGroup(part({
		pos = cf * CFrame.new(ox, 3.48, oz), size = Vector3.new(0.32, 4.32, 0.32),
		color = config.color("MetalDark"), material = Enum.Material.Metal,
		name = "TelescopePedestal", shadow = true, parent = m,
	}), telescopeGroup)
	markInteriorGroup(cyl({
		pos = cf * CFrame.new(ox, 6.40, oz), diameter = 1.10, height = 5.80, axis = "X",
		color = Color3.fromHex("#BCC8CB"), material = Enum.Material.Metal,
		name = "InteriorTelescope", shadow = true, parent = m,
	}), telescopeGroup)
	markInteriorGroup(cyl({
		pos = cf * CFrame.new(ox + 1.65, 6.95, oz - 0.28), diameter = 0.34, height = 2.20, axis = "X",
		color = Color3.fromHex("#75D7E3"), material = Enum.Material.Glass, transparency = 0.12,
		name = "TelescopeFinder", parent = m,
	}), telescopeGroup)

	-- Объёмная двойная спираль ДНК вращается медленно вокруг вертикальной оси.
	local dna = MapBuilder.model("SpinningDNAHelix", m)
	local dnaGroup = "research-dna-helix"
	local strands = { Color3.fromHex("#55C9E8"), Color3.fromHex("#C17BE8") }
	local nodesByStrand, pivotPart = { {}, {} }, nil
	local dnaX, dnaY, dnaZ = 12.70, 2.45, 0
	for strand = 1, 2 do
		for step = 0, 8 do
			local a = step * math.rad(48) + (strand - 1) * math.pi
			local x = dnaX + math.cos(a) * 1.15
			local y = dnaY + step * 0.82
			local z = dnaZ + math.sin(a) * 1.10
			local node = ball({
				pos = cf * CFrame.new(x, y, z), diameter = 0.42,
				color = strands[strand], material = Enum.Material.Neon,
				name = "DNABead", parent = dna,
			})
			node.CanCollide = false
			markInteriorGroup(node, dnaGroup)
			if strand == 1 and step == 0 then pivotPart = node end
			table.insert(nodesByStrand[strand], localPoint(cf, x, y, z))
		end
	end
	for strand = 1, 2 do
		for i = 1, #nodesByStrand[strand] - 1 do
			markInteriorGroup(MapBuilder.beam(nodesByStrand[strand][i], nodesByStrand[strand][i + 1], 0.12, 0.12, {
				color = strands[strand], material = Enum.Material.Neon,
				name = "DNAStrandLink", parent = dna,
			}), dnaGroup)
		end
	end
	for step = 1, 9, 2 do
		markInteriorGroup(MapBuilder.beam(nodesByStrand[1][step], nodesByStrand[2][step], 0.10, 0.10, {
			color = Color3.fromHex("#DCEAF0"), material = Enum.Material.Metal,
			name = "DNARung", parent = dna,
		}), dnaGroup)
	end
	dna.PrimaryPart = pivotPart
	MapBuilder.tag(dna, "SpinModel")
	dna:SetAttribute("SpinSpeed", 0.16)
	dna:SetAttribute("SpinAxis", Vector3.new(0, 1, 0))

	-- Три подвесных светильника разной формы: мягкий Neon без световых источников.
	for i, spec in { { -8.0, -1.0, Color3.fromHex("#F0D37A") }, { 0.0, 1.0, Color3.fromHex("#8BD9E7") }, { 8.0, -1.0, Color3.fromHex("#BFA0E8") } } do
		local x, z, color = spec[1], spec[2], spec[3]
		local lampGroup = "research-pendant-" .. tostring(i)
		markInteriorGroup(part({
			pos = cf * CFrame.new(x, 15.30, z), size = Vector3.new(1.10, 0.14, 1.10),
			color = Color3.fromHex("#66737B"), material = Enum.Material.Metal,
			name = "LabCeilingMount", parent = m,
		}), lampGroup)
		markInteriorGroup(cyl({
			pos = cf * CFrame.new(x, 14.70, z), diameter = 0.12, height = 1.06, axis = "Y",
			color = config.color("Metal"), material = Enum.Material.Metal,
			name = "LabPendantStem", parent = m,
		}), lampGroup)
		markInteriorGroup(cyl({
			pos = cf * CFrame.new(x, 13.80, z), diameter = if i == 2 then 1.25 else 0.92, height = 0.30, axis = "Y",
			color = if i == 2 then Color3.fromHex("#85939B") else color,
			material = Enum.Material.Metal, name = "LabPendantShade", parent = m,
		}), lampGroup)
		markInteriorGroup(ball({
			pos = cf * CFrame.new(x, 13.25, z), diameter = 0.42,
			color = color:Lerp(Color3.fromHex("#6B7581"), 0.22), material = Enum.Material.Neon,
			name = "LabPendantGlow", parent = m,
		}), lampGroup)
	end
end

local function buildUpgradeInterior(m: Model, cf: CFrame, L, config)
	local zones = interiorZones(config, L)
	local reactor = zones["высокий реактор"]
	local galleryL = zones["левая галерея"]
	local galleryR = zones["правая галерея"]
	local stairZone = zones["лестница на второй уровень"]
	local controls = zones["пульт управления"]
	local upperGauges = zones["манометры и верхние клапаны"]
	local pipeBay = zones["левая трубная гребёнка"]
	local boiler = zones["котёл и шланги"]
	local steam = zones["пар над реактором"]

	-- Центральная реакторная колба выше человека: прозрачный корпус, заметный,
	-- но приглушённый раствор и три разнесённых металлических силовых кольца.
	local reactorGroup = "upgrade-reactor-vessel"
	markInteriorGroup(part({
		pos = cf * CFrame.new(0, 1.56, 0), size = Vector3.new(9.10, 0.48, 9.10),
		color = Color3.fromHex("#30273D"), material = Enum.Material.Slate,
		name = "ReactorPlinth", shadow = true, parent = m,
	}), reactorGroup)
	markInteriorGroup(cyl({
		pos = cf * CFrame.new(0, 1.90, 0), diameter = 8.75, height = 0.20, axis = "Y",
		color = Color3.fromHex("#8E99A5"), material = Enum.Material.Metal,
		name = "ReactorFootRing", shadow = true, parent = m,
	}), reactorGroup)
	local reactorGlass = cyl({
		pos = cf * CFrame.new(0, 7.12, 0), diameter = 8.40, height = 10.24, axis = "Y",
		color = Color3.fromHex("#D5EAF1"), material = Enum.Material.Glass,
		transparency = 0.56, name = "InteriorReactorGlass", parent = m,
	})
	reactorGlass.CanCollide = false
	markInteriorGroup(reactorGlass, reactorGroup)
	local liquid = cyl({
		pos = cf * CFrame.new(0, 6.10, 0), diameter = 6.82, height = 7.10, axis = "Y",
		color = Color3.fromHex("#9367C8"), material = Enum.Material.Neon,
		transparency = 0.42, name = "InteriorReactorLiquid", parent = m,
	})
	liquid.CanCollide = false
	liquid.CanQuery = false
	MapBuilder.tag(liquid, "Pulse")
	liquid:SetAttribute("PulseAmount", 0.055)
	markInteriorGroup(liquid, reactorGroup)
	for i, spec in { { -1.8, 4.4, -0.6, 0.38 }, { 1.45, 5.8, 0.9, 0.48 }, { -0.7, 7.3, 1.4, 0.32 }, { 1.9, 8.2, -0.8, 0.34 } } do
		local bubble = ball({
			pos = cf * CFrame.new(spec[1], spec[2], spec[3]), diameter = spec[4],
			color = Color3.fromHex("#D8B9FF"), material = Enum.Material.Glass,
			transparency = 0.18, name = "ReactorBubble", parent = m,
		})
		bubble.CanCollide = false
		markInteriorGroup(bubble, reactorGroup)
	end
	for _, y in { 3.50, 7.00, 10.50 } do
		for _, z in { -4.62, 4.62 } do
			markInteriorGroup(part({
				pos = cf * CFrame.new(0, y, z), size = Vector3.new(9.20, 0.16, 0.14),
				color = Color3.fromHex("#8996A4"), material = Enum.Material.Metal,
				name = "ReactorSupportBand", shadow = true, parent = m,
			}), reactorGroup)
		end
		for _, x in { -4.62, 4.62 } do
			markInteriorGroup(part({
				pos = cf * CFrame.new(x, y, 0), size = Vector3.new(0.14, 0.16, 9.06),
				color = Color3.fromHex("#8996A4"), material = Enum.Material.Metal,
				name = "ReactorSupportBand", shadow = true, parent = m,
			}), reactorGroup)
		end
	end
	for _, x in { -4.78, 4.78 } do
		local sensor = ball({
			pos = cf * CFrame.new(x, 6.25, 0), diameter = 0.34,
			color = Color3.fromHex("#A678D9"), material = Enum.Material.Neon,
			name = "ReactorSensor", parent = m,
		})
		sensor.CanCollide = false
		markInteriorGroup(sensor, reactorGroup)
	end
	markInteriorGroup(part({
		pos = cf * CFrame.new(0, 12.38, 0), size = Vector3.new(9.10, 0.20, 9.10),
		color = Color3.fromHex("#8C96A2"), material = Enum.Material.Metal,
		name = "ReactorTopCap", shadow = true, parent = m,
	}), reactorGroup)

	-- Восемь ступеней идут от свободного центра к правой галерее; две наклонные
	-- балясины стоят за краями проступей и не перерезают путь наверх.
	for step = 0, 7 do
		local z = -5.65 + step * 0.75
		local y = 1.42 + step * 1.12
		part({
			pos = cf * CFrame.new(6.35, y, z), size = Vector3.new(1.60, 0.20, 0.68),
			color = if step % 2 == 0 then Color3.fromHex("#746782") else Color3.fromHex("#8A7A99"),
			material = Enum.Material.Metal, name = "GalleryStairTread", collide = true, shadow = true, parent = m,
		})
	end
	for _, x in { 5.34, 7.36 } do
		MapBuilder.beam(
			localPoint(cf, x, 1.48, -6.00), localPoint(cf, x, 9.34, 0.15),
			0.14, 0.14,
			{ color = config.color("Metal"), material = Enum.Material.Metal, name = "GalleryStairHandrail", shadow = true, parent = m }
		)
	end

	-- Две галереи второго уровня с широкими настилами, опорными колоннами,
	-- внешними балясинами и верхними поручнями.
	for _, spec in { { -1, galleryL }, { 1, galleryR } } do
		local side, zone = spec[1], spec[2]
		local x = (zone.x0 + zone.x1) / 2
		local galleryGroup = "upgrade-gallery-rail-" .. tostring(side)
		part({
			pos = cf * CFrame.new(x, 9.66, 0), size = Vector3.new(4.20, 0.32, 10.0),
			color = Color3.fromHex("#59606E"), material = Enum.Material.Metal,
			name = "ReactorGalleryFloor", collide = true, shadow = true, parent = m,
		})
		local supportZone = if side < 0 then zones["опора левой галереи"] else zones["опора правой галереи"]
		local sx = (supportZone.x0 + supportZone.x1) / 2
		part({
			pos = cf * CFrame.new(sx, (1.32 + 9.50) / 2, 0), size = Vector3.new(0.28, 9.50 - 1.32, 0.28),
			color = Color3.fromHex("#454D58"), material = Enum.Material.Metal,
			name = "GallerySupport", shadow = true, parent = m,
		})
		local outerX = side * 11.08
		for _, z in { -4.55, 0, 4.55 } do
			markInteriorGroup(part({
				pos = cf * CFrame.new(outerX, 10.18, z), size = Vector3.new(0.14, 0.72, 0.14),
				color = config.color("Metal"), material = Enum.Material.Metal,
				name = "GalleryRailingPost", shadow = true, parent = m,
			}), galleryGroup)
		end
		markInteriorGroup(part({
			pos = cf * CFrame.new(outerX, 10.61, 0), size = Vector3.new(0.16, 0.14, 9.20),
			color = config.color("Metal"), material = Enum.Material.Metal,
			name = "GalleryHandrail", shadow = true, parent = m,
		}), galleryGroup)
		for _, z in { -4.92, 4.92 } do
			markInteriorGroup(part({
				pos = cf * CFrame.new(x, 10.61, z), size = Vector3.new(3.80, 0.14, 0.14),
				color = config.color("Metal"), material = Enum.Material.Metal,
				name = "GalleryEndRail", shadow = true, parent = m,
			}), galleryGroup)
		end
	end


	-- Левая трубная гребёнка с тремя клапанами, фланцами и манометром.
	local pipeGroup = "upgrade-process-pipes"
	for _, z in { -3.6, 0, 3.6 } do
		markInteriorGroup(cyl({
			pos = cf * CFrame.new(-19.4, 7.50, z), diameter = 0.42, height = 11.8, axis = "Y",
			color = Color3.fromHex("#8F9AA3"), material = Enum.Material.Metal,
			name = "UpgradeProcessPipe", shadow = true, parent = m,
		}), pipeGroup)
		for _, y in { 3.0, 7.5, 12.0 } do
			markInteriorGroup(cyl({
				pos = cf * CFrame.new(-19.4, y, z), diameter = 0.66, height = 0.14, axis = "Y",
				color = Color3.fromHex("#B7873D"), material = Enum.Material.Metal,
				name = "ProcessPipeFlange", parent = m,
			}), pipeGroup)
		end
	end
	for _, z in { -3.6, 0, 3.6 } do
		markInteriorGroup(cyl({
			pos = cf * CFrame.new(-18.85, 5.6, z), diameter = 0.72, height = 0.16, axis = "X",
			color = Color3.fromHex("#D9AB4A"), material = Enum.Material.Metal,
			name = "ProcessValveWheel", shadow = true, parent = m,
		}), pipeGroup)
		markInteriorGroup(cyl({
			pos = cf * CFrame.new(-19.10, 5.6, z), diameter = 0.14, height = 0.46, axis = "X",
			color = config.color("MetalDark"), material = Enum.Material.Metal,
			name = "ProcessValveStem", parent = m,
		}), pipeGroup)
	end
	local pipeGauge = cyl({
		pos = cf * CFrame.new(-18.35, 12.8, 4.45), diameter = 1.05, height = 0.14, axis = "Z",
		color = Color3.fromHex("#D9E5E8"), material = Enum.Material.Metal,
		name = "ProcessPressureGauge", parent = m,
	})
	markInteriorGroup(pipeGauge, pipeGroup)
	addTextFace(pipeGauge, Enum.NormalId.Front, "2.4\nBAR", Color3.fromHex("#3F6071"), "ProcessGaugeText")

	-- Отдельный котёл с манометром и двумя шлангами-перемычками.
	local boilerGroup = "upgrade-boiler-and-hoses"
	markInteriorGroup(part({
		pos = cf * CFrame.new(-14.2, 1.52, 13.85), size = Vector3.new(3.80, 0.36, 3.80),
		color = Color3.fromHex("#4F4656"), material = Enum.Material.Metal,
		name = "AuxBoilerFoot", shadow = true, parent = m,
	}), boilerGroup)
	markInteriorGroup(cyl({
		pos = cf * CFrame.new(-14.2, 4.55, 13.85), diameter = 3.35, height = 5.70, axis = "Y",
		color = Color3.fromHex("#665C70"), material = Enum.Material.Metal,
		name = "AuxBoilerBody", shadow = true, parent = m,
	}), boilerGroup)
	markInteriorGroup(cyl({
		pos = cf * CFrame.new(-14.2, 7.52, 13.85), diameter = 3.15, height = 0.24, axis = "Y",
		color = Color3.fromHex("#A29AA8"), material = Enum.Material.Metal,
		name = "AuxBoilerCap", shadow = true, parent = m,
	}), boilerGroup)
	markInteriorGroup(cyl({
		pos = cf * CFrame.new(-14.2, 8.48, 13.85), diameter = 0.74, height = 1.70, axis = "Y",
		color = Color3.fromHex("#87929B"), material = Enum.Material.Metal,
		name = "AuxBoilerStack", shadow = true, parent = m,
	}), boilerGroup)
	local boilerGauge = cyl({
		pos = cf * CFrame.new(-14.2, 6.25, 12.05), diameter = 1.0, height = 0.14, axis = "Z",
		color = Color3.fromHex("#E3E8E9"), material = Enum.Material.Metal,
		name = "BoilerManometer", parent = m,
	})
	markInteriorGroup(boilerGauge, boilerGroup)
	addTextFace(boilerGauge, Enum.NormalId.Front, "82°\nOK", Color3.fromHex("#607883"), "BoilerGaugeText")
	for _, x in { -15.55, -12.85 } do
		markInteriorGroup(MapBuilder.beam(
			localPoint(cf, x, 3.2, 12.5), localPoint(cf, x, 5.1, 12.15), 0.18, 0.18,
			{ color = Color3.fromHex("#65AFC1"), material = Enum.Material.SmoothPlastic, name = "BoilerHose", parent = m }
		), boilerGroup)
	end

	-- Верхняя панель датчиков и аварийные клапаны у правого борта.
	local gx, gy, gz = zoneCenter(upperGauges)
	local gaugePanel = part({
		pos = cf * CFrame.new(gx, 11.20, 5.05), size = Vector3.new(3.60, 3.20, 0.16),
		color = Color3.fromHex("#292435"), material = Enum.Material.Metal,
		name = "UpperGaugePanel", shadow = true, parent = m,
	})
	addTextFace(gaugePanel, Enum.NormalId.Front, "ДАВЛЕНИЕ\nТЕМПЕРАТУРА\nУРОВЕНЬ ДНК", Color3.fromHex("#D7C3F4"), "UpperGaugeLabels")
	for _, x in { gx - 0.85, gx + 0.85 } do
		local gauge = cyl({
			pos = cf * CFrame.new(x, 11.20, 4.76), diameter = 0.92, height = 0.12, axis = "Z",
			color = Color3.fromHex("#D7E0E3"), material = Enum.Material.Metal,
			name = "UpperPressureGauge", parent = m,
		})
		addTextFace(gauge, Enum.NormalId.Front, if x < gx then "2.4" else "82°", Color3.fromHex("#675583"), "UpperGaugeReadout")
	end
	for i, z in { -2.3, 0, 2.3 } do
		cyl({
			pos = cf * CFrame.new(18.0, 8.40, z), diameter = 0.78, height = 0.18, axis = "X",
			color = Color3.fromHex("#CA9A4A"), material = Enum.Material.Metal,
			name = "UpperSafetyValve", shadow = true, parent = m,
		})
	end

	-- Пульт оператора стоит справа от реактора; отдельные части экрана и клавиш.
	local cx, _, cz = zoneCenter(controls)
	part({
		pos = cf * CFrame.new(cx, 2.10, 0), size = Vector3.new(2.70, 1.56, 6.40),
		color = Color3.fromHex("#302643"), material = Enum.Material.Metal,
		name = "ReactorConsole", collide = true, shadow = true, parent = m,
	})
	part({
		pos = cf * CFrame.new(cx, 2.96, 0), size = Vector3.new(2.84, 0.16, 6.55),
		color = Color3.fromHex("#655A70"), material = Enum.Material.Metal,
		name = "ReactorConsoleTop", shadow = true, parent = m,
	})
	local controlScreen = part({
		pos = cf * CFrame.new(cx, 4.38, 3.34), size = Vector3.new(2.60, 2.50, 0.16),
		color = Color3.fromHex("#1E1531"), material = Enum.Material.SmoothPlastic,
		name = "ReactorScreen", shadow = true, parent = m,
	})
	addTextFace(controlScreen, Enum.NormalId.Front, "REACTOR\nСТАБИЛЕН\nDNA  100%", Color3.fromHex("#D4A6FF"), "ReactorScreenText")
	part({
		pos = cf * CFrame.new(cx, 3.10, -1.80), size = Vector3.new(2.20, 0.08, 1.55),
		color = Color3.fromHex("#8B58C4"), material = Enum.Material.Neon,
		name = "ReactorKeyStrip", parent = m,
	})
	for i, x in { cx - 0.80, cx, cx + 0.80 } do
		ball({
			pos = cf * CFrame.new(x, 3.26, -2.45), diameter = 0.22,
			color = if i == 2 then Color3.fromHex("#E5C55C") else Color3.fromHex("#61D6A5"),
			material = Enum.Material.Neon, name = "ReactorConsoleButton", parent = m,
		})
	end

	-- Пар поднимается тремя небольшими смещёнными клубами; никаких эмиттеров.
	local steamPoints = {
		{ -1.45, 13.52, 0.0, 1.00 },
		{ 0.00, 14.28, 0.0, 1.18 },
		{ 1.45, 15.00, 0.0, 0.82 },
	}
	for i, item in steamPoints do
		local puff = MapBuilder.puff(localPoint(cf, item[1], item[2], item[3]), item[4], Color3.fromHex("#C4A5E0"), m, i * 0.58)
		markInteriorGroup(puff, "upgrade-steam-cloud")
	end
end

local function buildInterior(m: Model, cf: CFrame, L, config)
	local previousCallback = MapBuilder.onPartCreated
	MapBuilder.onPartCreated = function(created)
		if previousCallback then previousCallback(created) end
		created:SetAttribute("InteriorPart", true)
		created:SetAttribute("InteriorAllowDoor", created.Name == "BankRunner")
	end
	local ok, err = pcall(function()
		if L.key == "Money" then
			buildBankInterior(m, cf, L, config)
		elseif L.key == "Research" then
			buildResearchInterior(m, cf, L, config)
		else
			buildUpgradeInterior(m, cf, L, config)
		end
	end)
	MapBuilder.onPartCreated = previousCallback
	if not ok then error(err) end
end

-- Проверка фактических BasePart, построенных интерьерными сборщиками:
-- OBB каждого предмета сводится к консервативной AABB в локальных осях цеха.
-- Проверка фактических интерьерных BasePart: 3D AABB, зоны, стены, пол,
-- дверь, потолок, слотные ячейки и попарная коллизия через sweep по X.
function PlotBuilder.validateInteriors(plotModels: { Model }, config): boolean
	local checks, problems, intentionalPairs = 0, {}, 0
	local EPS = 0.05
	local perLab = { Money = 0, Research = 0, Upgrade = 0 }
	local totalInteriorParts = 0

	local function chk(name: string, penetration: number)
		checks += 1
		if penetration > EPS then
			table.insert(problems, string.format("%s: пересечение %.2f студ.", name, penetration))
		end
	end
	local function overlap(a, b)
		local px = math.min(a.x1, b.x1) - math.max(a.x0, b.x0)
		local py = math.min(a.y1, b.y1) - math.max(a.y0, b.y0)
		local pz = math.min(a.z1, b.z1) - math.max(a.z0, b.z0)
		return math.min(px, py, pz)
	end
	local function partBox(factoryFrame: CFrame, item: BasePart)
		local itemFrame = factoryFrame:ToObjectSpace(item.CFrame)
		local half = item.Size / 2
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
				local normalCeiling = L.size.Y + 0.65 - config.SurfaceLevels.MinGap
				local sl = P.SlotLayout
				local cellHalf = math.max(config.Slots.BayDiameter, config.Slots.BayHaloDiameter) / 2
				local doorway = {
				x0 = -P.DoorWidth / 2, x1 = P.DoorWidth / 2,
				y0 = floorY, y1 = P.DoorTop,
				z0 = -halfZ + P.WallThickness, z1 = sl.origin.Z - cellHalf,
				}
				local cells = {}
				for r = 0, sl.rows - 1 do
					for c = 0, sl.perRow - 1 do
						local x = sl.origin.X + c * sl.stepX
						local z = sl.origin.Z + r * sl.stepZ
						table.insert(cells, {
							x0 = x - cellHalf, x1 = x + cellHalf,
							y0 = config.SurfaceLevels.SlotPedestalBottom, y1 = config.SurfaceLevels.SlotHaloTop,
							z0 = z - cellHalf, z1 = z + cellHalf,
						})
					end
				end

				local interiorParts = {}
				for _, item in factory:GetDescendants() do
					if item:IsA("PointLight") then
						table.insert(problems, string.format("Plot %02d/%s содержит запрещённый PointLight", plot:GetAttribute("PlotIndex") or 0, key))
					end
					if item:IsA("BasePart") and item:GetAttribute("InteriorPart") then
						local b = partBox(factoryFrame, item)
						table.insert(interiorParts, { item = item, box = b })
						local name = string.format("Plot %02d/%s/%s", plot:GetAttribute("PlotIndex") or 0, key, item.Name)
						chk(name .. " × левая стена", -innerX - b.x0)
						chk(name .. " × правая стена", b.x1 - innerX)
						chk(name .. " × передняя стена", -innerZ - b.z0)
						chk(name .. " × задняя стена", b.z1 - innerZ)
						chk(name .. " × пол", floorY - b.y0)

						local ceilingY = normalCeiling
					if key == "Money" then
						local maxAbsX = math.max(math.abs(b.x0), math.abs(b.x1))
						local roofRun = L.size.X / 2 + 0.45
						ceilingY = L.size.Y + 0.65 + (roofRun - maxAbsX) * math.tan(math.rad(16)) - 0.18
					end
					chk(name .. " × потолок", b.y1 - ceilingY)

						local inZone = false
					for _, zone in P.InteriorZones[key] do
						if b.x0 >= zone.x0 - EPS and b.x1 <= zone.x1 + EPS
							and b.y0 >= zone.y0 - EPS and b.y1 <= zone.y1 + EPS
							and b.z0 >= zone.z0 - EPS and b.z1 <= zone.z1 + EPS then
							inZone = true
							break
						end
					end
					if not inZone then
						table.insert(problems, name .. " выходит из описанных InteriorZones")
					end
					if not item:GetAttribute("InteriorAllowDoor") then
						chk(name .. " × проход двери", overlap(b, doorway))
					end
					for i, cell in cells do
						chk(name .. " × слот " .. i, overlap(b, cell))
					end
				end
				end

				-- Sweep-and-prune по локальной X: все AABB-кандидаты сохраняются,
				-- а заведомо разнесённые длинные зоны не дают квадратичный перебор.
				table.sort(interiorParts, function(a, b)
					if a.box.x0 == b.box.x0 then return a.box.x1 < b.box.x1 end
					return a.box.x0 < b.box.x0
				end)
				for i = 1, #interiorParts do
					local a = interiorParts[i]
					for j = i + 1, #interiorParts do
						local b = interiorParts[j]
						if b.box.x0 >= a.box.x1 - EPS then break end
						local groupA = a.item:GetAttribute("InteriorAuditGroup")
						local groupB = b.item:GetAttribute("InteriorAuditGroup")
						if groupA and groupA == groupB then
							intentionalPairs += 1
						else
						local nameA = string.format("Plot %02d/%s/%s", plot:GetAttribute("PlotIndex") or 0, key, a.item.Name)
						local nameB = string.format("Plot %02d/%s/%s", plot:GetAttribute("PlotIndex") or 0, key, b.item.Name)
						chk(nameA .. " × " .. nameB, overlap(a.box, b.box))
					end
					end
				end
				perLab[key] += #interiorParts
				totalInteriorParts += #interiorParts
			end
		end
	end

	if #problems == 0 then
		print(string.format(
			"[PlotBuilder] v6 interior audit: OK · %d проверок 3D AABB · parts M/R/U=%d/%d/%d (всего %d) · %d пар внутри помеченных составных узлов разрешены",
			checks, perLab.Money, perLab.Research, perLab.Upgrade, totalInteriorParts, intentionalPairs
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

	if L.silhouette == "stepped" then
		dressMoney(m, labFrame, L, config, wallTop, roofTop)
	elseif L.silhouette == "dome" then
		dressResearch(m, labFrame, L, config, accent, wallTop, roofTop)
	else
		dressUpgrade(m, labFrame, L, config, accent, wallTop, roofTop)
	end

	if L.key == "Money" then
		buildBankFacade(m, labFrame, L, config)
	end
	buildEntrance(m, labFrame, L, config, accent, plotIndex)
	buildInterior(m, labFrame, L, config)

	-- 10 raised pet capsules (2×5), все ячейки находятся внутри закрытого цеха.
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
