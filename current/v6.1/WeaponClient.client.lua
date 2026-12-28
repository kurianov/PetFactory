--!nonstrict
--[[
	WeaponClient v8.36 — ИГРУШЕЧНЫЕ ОРУЖИЯ И БОЙ (клиент).
	Путь: StarterPlayer/StarterPlayerScripts/WeaponClient (LocalScript).
	Что делает:
	  1) рисует игрушечное оружие в руках у ВСЕХ игроков (по полю "weapon" в их
	     ростере Roster_<userId>): бита, огромная рука, кожура банана, пищалка-молоток;
	     анимация замаха по событиям "weaponFx" (swing/hit/throw/slip);
	  2) ЛКМ (или F) с пустыми руками и надетым оружием → KioskEvent("weaponAttack");
	     сервер сам выбирает цель, проверяет дальность/кулдаун и наносит урон;
	  3) окно «ОРУЖЕЙНЫЙ ПРИЛАВОК» (KioskEvent "openWeaponShop"): покупка
	     ("buyWeapon") и выбор оружия ("equipWeapon"); данные — из своего ростера
	     (weapons, weapon) и leaderstats.Coins;
	  4) полоса HP, сообщения об ударах, отбрасывание (BodyVelocity), кожура
	     (подскальзывание с вращением), нокаут (PlatformStand + возврат на площадь
	     по "weaponRespawn" от сервера).
	Сервер (KioskService, раздел v8.36) — единственный судья урона и покупок.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local HttpService = game:GetService("HttpService")

local player = Players.LocalPlayer
local MapConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("MapConfig"))
local W = MapConfig.Weapons or {}
local remotes = ReplicatedStorage:WaitForChild("PetFactoryRemotes", 30)
local kioskEvent = remotes and remotes:WaitForChild("KioskEvent", 30)
if not kioskEvent then return end

local DARK = Color3.fromHex("#141826")
local PANEL = Color3.fromHex("#1B2236")
local ROW = Color3.fromHex("#232C48")
local GOLD = Color3.fromHex("#FFD36E")
local CREAM = Color3.fromHex("#FFF3D6")
local MUTED = Color3.fromHex("#AAB6D3")
local GREEN = Color3.fromHex("#6FE0A8")
local GREY = Color3.fromHex("#55607A")
local RED = Color3.fromHex("#FF6B6B")

local function fmt(n: number): string
	local out = tostring(math.floor(tonumber(n) or 0))
	while true do
		local new = out:gsub("^(%d+)(%d%d%d)", "%1 %2")
		if new == out then break end
		out = new
	end
	return out
end

local function decode(json: any): any
	if type(json) ~= "string" or json == "" then return nil end
	local ok, tbl = pcall(function() return HttpService:JSONDecode(json) end)
	if ok and type(tbl) == "table" then return tbl end
	return nil
end

local function rosterOf(uid: number): any
	local sv = remotes:FindFirstChild("Roster_" .. tostring(uid))
	return decode(sv and sv.Value)
end

local function ownRoster(): any
	return rosterOf(player.UserId) or {}
end

local function getCoins(): number
	local ls = player:FindFirstChild("leaderstats")
	local cv = ls and ls:FindFirstChild("Coins")
	return (cv and tonumber(cv.Value)) or 0
end

-- ═══════════════════════════════════════════════════════════════
--  МОДЕЛИ ОРУЖИЯ (в руках; у всех игроков)
-- ═══════════════════════════════════════════════════════════════
local function wdef(id: any): any?
	if type(id) ~= "string" then return nil end
	local d = W[id]
	if type(d) == "table" and d.id == id then return d end
	return nil
end

-- Модель в локальных координатах: рукоять в начале координат, «рабочая часть» — вверх (+Y).
local function buildWeapon(id: string): Model?
	local d = wdef(id)
	if not d then return nil end
	local m = Instance.new("Model")
	m.Name = "ToyWeapon_" .. id
	local function add(name: string, shape: Enum.PartType, size: Vector3, color: Color3, material: Enum.Material, rel: CFrame): Part
		local p = Instance.new("Part")
		p.Name = name
		p.Shape = shape
		p.Size = size
		p.Color = color
		p.Material = material
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.CastShadow = false
		p.TopSurface = Enum.SurfaceType.Smooth
		p.BottomSurface = Enum.SurfaceType.Smooth
		p.CFrame = rel
		p.Parent = m
		return p
	end
	local plastic = Enum.Material.SmoothPlastic
	local neon = Enum.Material.Neon
	local white = Color3.fromHex("#FFF6E6")
	if id == "Bat" then
		local c = d.color
		add("Grip", Enum.PartType.Cylinder, Vector3.new(0.9, 0.22, 0.22), Color3.fromHex("#8B5A2B"), plastic, CFrame.new(0, 0.35, 0) * CFrame.Angles(0, 0, math.rad(90)))
		add("Pommel", Enum.PartType.Ball, Vector3.new(0.36, 0.36, 0.36), Color3.fromHex("#FFD24A"), plastic, CFrame.new(0, -0.15, 0))
		add("Barrel", Enum.PartType.Cylinder, Vector3.new(1.5, 0.52, 0.52), c, plastic, CFrame.new(0, 1.55, 0) * CFrame.Angles(0, 0, math.rad(90)))
		add("Tip", Enum.PartType.Ball, Vector3.new(0.56, 0.56, 0.56), c, plastic, CFrame.new(0, 2.3, 0))
		add("Band", Enum.PartType.Cylinder, Vector3.new(0.16, 0.56, 0.56), white, plastic, CFrame.new(0, 1.05, 0) * CFrame.Angles(0, 0, math.rad(90)))
	elseif id == "Hand" then
		local c = d.color
		add("Palm", Enum.PartType.Ball, Vector3.new(1.05, 1.15, 0.62), c, plastic, CFrame.new(0, 0.75, 0))
		for j = 0, 3 do
			local fx = -0.42 + j * 0.28
			add("Finger", Enum.PartType.Cylinder, Vector3.new(0.72 + (if j == 1 or j == 2 then 0.14 else 0), 0.28, 0.28), c, plastic,
				CFrame.new(fx, 1.55 + (if j == 1 or j == 2 then 0.12 else 0), 0) * CFrame.Angles(0, 0, math.rad(90)))
		end
		add("Thumb", Enum.PartType.Cylinder, Vector3.new(0.62, 0.27, 0.27), c, plastic, CFrame.new(-0.62, 0.72, 0) * CFrame.Angles(0, 0, math.rad(125)))
		add("Stripe", Enum.PartType.Block, Vector3.new(0.62, 0.15, 0.1), white, plastic, CFrame.new(0, 0.8, -0.3))
	elseif id == "Banana" then
		local c = d.color
		add("Core", Enum.PartType.Ball, Vector3.new(0.8, 0.38, 0.8), c, plastic, CFrame.new(0, 0.42, 0))
		for _, a in ipairs({ 0, 120, 240 }) do
			local r = math.rad(a)
			add("Flap", Enum.PartType.Block, Vector3.new(0.34, 0.1, 0.66), Color3.fromHex("#FFD12E"), plastic,
				CFrame.new(math.cos(r) * 0.34, 0.6, math.sin(r) * 0.34) * CFrame.Angles(math.rad(-30), -r, 0))
		end
		add("Stem", Enum.PartType.Cylinder, Vector3.new(0.42, 0.16, 0.16), Color3.fromHex("#8B5A2B"), plastic, CFrame.new(0, 0.8, 0) * CFrame.Angles(0, 0, math.rad(90)))
	elseif id == "Hammer" then
		local c = d.color
		add("Grip", Enum.PartType.Cylinder, Vector3.new(1.1, 0.2, 0.2), Color3.fromHex("#FFD24A"), plastic, CFrame.new(0, 0.45, 0) * CFrame.Angles(0, 0, math.rad(90)))
		add("Head", Enum.PartType.Block, Vector3.new(1.15, 0.62, 0.62), c, plastic, CFrame.new(0, 1.15, 0))
		add("FaceL", Enum.PartType.Ball, Vector3.new(0.42, 0.42, 0.42), white, plastic, CFrame.new(-0.6, 1.15, 0))
		add("FaceR", Enum.PartType.Ball, Vector3.new(0.42, 0.42, 0.42), white, plastic, CFrame.new(0.6, 1.15, 0))
		add("Squeaker", Enum.PartType.Ball, Vector3.new(0.3, 0.3, 0.3), Color3.fromHex("#FF6FA5"), neon, CFrame.new(0, 1.55, 0))
	else
		m:Destroy()
		return nil
	end
	m.WorldPivot = CFrame.new()
	return m
end

-- Как держать оружие в руке (относительно HumanoidRootPart: справа, чуть впереди)
local HOLD = {
	Bat = CFrame.new(1.15, 0.35, -0.15) * CFrame.Angles(math.rad(-62), math.rad(-8), math.rad(-14)),
	Hand = CFrame.new(1.2, 0.25, -0.35) * CFrame.Angles(math.rad(-70), math.rad(-90), 0),
	Banana = CFrame.new(1.05, 0.25, -0.3) * CFrame.Angles(math.rad(-20), 0, 0),
	Hammer = CFrame.new(1.12, 0.35, -0.2) * CFrame.Angles(math.rad(-64), math.rad(6), math.rad(-10)),
}

local models = {} -- [userId] = { model = Model, weapon = string, swingAt = 0, swingDur = 0.3, dir = 1, char = Model? }
local lastScan = 0

local function syncWeaponModels(force: boolean?)
	local now = os.clock()
	if not force and now - lastScan < 0.25 then return end
	lastScan = now
	for _, pl in ipairs(Players:GetPlayers()) do
		local ch = pl.Character
		local r = rosterOf(pl.UserId)
		local wid = r and type(r.weapon) == "string" and r.weapon ~= "" and wdef(r.weapon) and r.weapon or nil
		local ent = models[pl.UserId]
		if not ch or not ch:FindFirstChild("HumanoidRootPart") then
			if ent then
				if ent.model then ent.model:Destroy() end
				models[pl.UserId] = nil
			end
		elseif wid then
			if not ent or ent.weapon ~= wid or ent.char ~= ch or not ent.model or not ent.model.Parent then
				if ent and ent.model then ent.model:Destroy() end
				local m = buildWeapon(wid)
				if m then
					m.Parent = ch -- модель уедет вместе с персонажем (смерть/респавн)
					ent = ent or { swingAt = 0, dir = 1, swingDur = 0.3 }
					ent.model = m
					ent.weapon = wid
					ent.char = ch
					models[pl.UserId] = ent
				end
			end
		elseif ent then
			if ent.model then ent.model:Destroy() end
			models[pl.UserId] = nil
		end
	end
end

-- ═══════════════════════════════════════════════════════════════
--  ВСПЫШКИ УДАРОВ (клиентские неоновые звёзды, живут 0.45 с)
-- ═══════════════════════════════════════════════════════════════
local bursts = {}
local function spawnBurst(pos: Vector3, color: Color3, n: number?)
	local count = n or 6
	for i = 1, count do
		local p = Instance.new("Part")
		p.Name = "ToyHitFx"
		p.Shape = Enum.PartType.Ball
		p.Size = Vector3.new(0.34, 0.34, 0.34)
		p.Color = color
		p.Material = Enum.Material.Neon
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.CastShadow = false
		p.CFrame = CFrame.new(pos)
		p.Parent = workspace
		local a = (i - 1) / count * math.pi * 2
		local vel = Vector3.new(math.cos(a) * 10, 7 + (i % 3) * 3, math.sin(a) * 10)
		table.insert(bursts, { part = p, vel = vel, born = os.clock() })
	end
end

local function stepBursts()
	local now = os.clock()
	local i = 1
	while i <= #bursts do
		local b = bursts[i]
		local age = now - b.born
		if age >= 0.45 or not b.part.Parent then
			if b.part then b.part:Destroy() end
			table.remove(bursts, i)
		else
			b.vel = Vector3.new(b.vel.X, b.vel.Y - 28 * 0.016, b.vel.Z)
			b.part.CFrame = b.part.CFrame + b.vel * 0.016
			b.part.Transparency = math.clamp(age / 0.45, 0, 1)
			i += 1
		end
	end
end

-- ═══════════════════════════════════════════════════════════════
--  ИНТЕРФЕЙС: HP, сообщения, окно прилавка
-- ═══════════════════════════════════════════════════════════════
local pg = player:WaitForChild("PlayerGui")
local combatGui = Instance.new("ScreenGui")
combatGui.Name = "ToyCombatGui"
combatGui.ResetOnSpawn = false
combatGui.IgnoreGuiInset = true
combatGui.DisplayOrder = 59
combatGui.Parent = pg

local hpPanel = Instance.new("Frame")
hpPanel.Name = "HpPanel"
hpPanel.AnchorPoint = Vector2.new(1, 0)
hpPanel.Position = UDim2.new(1, -16, 0, 16)
hpPanel.Size = UDim2.fromOffset(250, 54)
hpPanel.BackgroundColor3 = DARK
hpPanel.BackgroundTransparency = 0.15
hpPanel.BorderSizePixel = 0
hpPanel.Visible = false
hpPanel.Parent = combatGui
local hpCorner = Instance.new("UICorner")
hpCorner.CornerRadius = UDim.new(0, 10)
hpCorner.Parent = hpPanel
local hpLabel = Instance.new("TextLabel")
hpLabel.Name = "HpText"
hpLabel.BackgroundTransparency = 1
hpLabel.Position = UDim2.new(0, 12, 0, 5)
hpLabel.Size = UDim2.new(1, -24, 0, 22)
hpLabel.Font = Enum.Font.GothamBold
hpLabel.TextScaled = true
hpLabel.TextXAlignment = Enum.TextXAlignment.Left
hpLabel.TextColor3 = CREAM
hpLabel.Text = "Здоровье 100 / 100"
hpLabel.Parent = hpPanel
local hpBack = Instance.new("Frame")
hpBack.Name = "HpBack"
hpBack.Position = UDim2.new(0, 12, 0, 32)
hpBack.Size = UDim2.new(1, -24, 0, 14)
hpBack.BackgroundColor3 = Color3.fromHex("#0E1220")
hpBack.BorderSizePixel = 0
hpBack.Parent = hpPanel
local hpBackCorner = Instance.new("UICorner")
hpBackCorner.CornerRadius = UDim.new(0, 7)
hpBackCorner.Parent = hpBack
local hpFill = Instance.new("Frame")
hpFill.Name = "HpFill"
hpFill.Size = UDim2.new(1, 0, 1, 0)
hpFill.BackgroundColor3 = GREEN
hpFill.BorderSizePixel = 0
hpFill.Parent = hpBack
local hpFillCorner = Instance.new("UICorner")
hpFillCorner.CornerRadius = UDim.new(0, 7)
hpFillCorner.Parent = hpFill

local hitMsg = Instance.new("TextLabel")
hitMsg.Name = "HitMsg"
hitMsg.AnchorPoint = Vector2.new(0.5, 0)
hitMsg.Position = UDim2.new(0.5, 0, 0, 150)
hitMsg.Size = UDim2.fromOffset(760, 40)
hitMsg.BackgroundColor3 = DARK
hitMsg.BackgroundTransparency = 0.15
hitMsg.BorderSizePixel = 0
hitMsg.Font = Enum.Font.GothamBold
hitMsg.TextScaled = true
hitMsg.TextColor3 = Color3.fromHex("#FFD36E")
hitMsg.Text = ""
hitMsg.Visible = false
hitMsg.Parent = combatGui
local hitMsgCorner = Instance.new("UICorner")
hitMsgCorner.CornerRadius = UDim.new(0, 10)
hitMsgCorner.Parent = hitMsg

local koLabel = Instance.new("TextLabel")
koLabel.Name = "KoLabel"
koLabel.AnchorPoint = Vector2.new(0.5, 0.5)
koLabel.Position = UDim2.new(0.5, 0, 0.36, 0)
koLabel.Size = UDim2.fromOffset(560, 70)
koLabel.BackgroundColor3 = Color3.fromHex("#5A1622")
koLabel.BackgroundTransparency = 0.15
koLabel.BorderSizePixel = 0
koLabel.Font = Enum.Font.FredokaOne
koLabel.TextScaled = true
koLabel.TextColor3 = Color3.fromHex("#FFE1E1")
koLabel.Text = "НОКАУТ!"
koLabel.Visible = false
koLabel.Parent = combatGui
local koCorner = Instance.new("UICorner")
koCorner.CornerRadius = UDim.new(0, 14)
koCorner.Parent = koLabel

local flash = Instance.new("Frame")
flash.Name = "HitFlash"
flash.Size = UDim2.fromScale(1, 1)
flash.BackgroundColor3 = RED
flash.BackgroundTransparency = 1
flash.BorderSizePixel = 0
flash.Active = false
flash.Parent = combatGui

local myHp = tonumber(W.MaxHP) or 100
local myMaxHp = tonumber(W.MaxHP) or 100
local koUntil = 0 -- клиентское состояние нокаута (сек os.clock)
local hitMsgUntil = 0
local flashUntil = 0

local function refreshHpUi()
	local wid = tostring(ownRoster().weapon or "")
	hpPanel.Visible = wid ~= "" or myHp < myMaxHp or os.clock() < koUntil
	local frac = math.clamp(myHp / math.max(1, myMaxHp), 0, 1)
	hpFill.Size = UDim2.new(frac, 0, 1, 0)
	hpFill.BackgroundColor3 = if frac > 0.5 then GREEN elseif frac > 0.25 then GOLD else RED
	hpLabel.Text = if os.clock() < koUntil then "НОКАУТ — возвращение на площадь…" else string.format("Здоровье %d / %d", math.floor(myHp + 0.5), myMaxHp)
end

-- ── окно «ОРУЖЕЙНЫЙ ПРИЛАВОК» ──
local weaponGui = Instance.new("ScreenGui")
weaponGui.Name = "ToyWeaponShopGui"
weaponGui.ResetOnSpawn = false
weaponGui.IgnoreGuiInset = true
weaponGui.DisplayOrder = 58
weaponGui.Enabled = false
weaponGui.Parent = pg

local wPanel = Instance.new("Frame")
wPanel.Name = "Panel"
wPanel.AnchorPoint = Vector2.new(0.5, 0.5)
wPanel.Position = UDim2.new(0.5, 0, 0.52, 0)
wPanel.Size = UDim2.fromOffset(720, 620)
wPanel.BackgroundColor3 = PANEL
wPanel.BackgroundTransparency = 0.03
wPanel.BorderSizePixel = 0
wPanel.Parent = weaponGui
local wPanelCorner = Instance.new("UICorner")
wPanelCorner.CornerRadius = UDim.new(0, 18)
wPanelCorner.Parent = wPanel
local wStroke = Instance.new("UIStroke")
wStroke.Color = Color3.fromHex("#FF9A5C")
wStroke.Thickness = 2.5
wStroke.Transparency = 0.15
wStroke.Parent = wPanel

local function wLabel(name: string, pos: UDim2, size: UDim2, font: Enum.Font, color: Color3, align: Enum.TextXAlignment?): TextLabel
	local t = Instance.new("TextLabel")
	t.Name = name
	t.BackgroundTransparency = 1
	t.Position = pos
	t.Size = size
	t.Font = font
	t.TextScaled = true
	t.TextWrapped = true
	t.TextXAlignment = align or Enum.TextXAlignment.Left
	t.TextColor3 = color
	t.Text = ""
	t.Parent = wPanel
	return t
end

local wTitle = wLabel("Title", UDim2.new(0, 24, 0, 12), UDim2.new(1, -110, 0, 38), Enum.Font.FredokaOne, Color3.fromHex("#FFB07A"))
wTitle.Text = "ОРУЖЕЙНЫЙ ПРИЛАВОК"
local wClose = Instance.new("TextButton")
wClose.Name = "Close"
wClose.AnchorPoint = Vector2.new(1, 0)
wClose.Position = UDim2.new(1, -14, 0, 12)
wClose.Size = UDim2.fromOffset(42, 42)
wClose.BackgroundColor3 = Color3.fromHex("#FF9A5C")
wClose.BorderSizePixel = 0
wClose.Font = Enum.Font.GothamBold
wClose.TextScaled = true
wClose.TextColor3 = DARK
wClose.Text = "X"
wClose.Parent = wPanel
local wCloseCorner = Instance.new("UICorner")
wCloseCorner.CornerRadius = UDim.new(0, 10)
wCloseCorner.Parent = wClose
wClose.Activated:Connect(function() weaponGui.Enabled = false end)

local wCoins = wLabel("Coins", UDim2.new(0, 24, 0, 52), UDim2.new(1, -48, 0, 26), Enum.Font.GothamBold, GOLD)
local wHint = wLabel("Hint", UDim2.new(0, 24, 0, 80), UDim2.new(1, -48, 0, 22), Enum.Font.Gotham, MUTED)
wHint.Text = "Купите игрушечное оружие · надетое видно всем · ЛКМ (или F) с пустыми руками — удар · HP восстанавливается вне боя"

local wScroll = Instance.new("ScrollingFrame")
wScroll.Name = "List"
wScroll.Position = UDim2.new(0, 18, 0, 108)
wScroll.Size = UDim2.new(1, -36, 1, -122)
wScroll.BackgroundTransparency = 1
wScroll.BorderSizePixel = 0
wScroll.ScrollBarThickness = 6
wScroll.ScrollBarImageColor3 = Color3.fromHex("#FF9A5C")
wScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
wScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
wScroll.Parent = wPanel
local wLayout = Instance.new("UIListLayout")
wLayout.Padding = UDim.new(0, 6)
wLayout.SortOrder = Enum.SortOrder.LayoutOrder
wLayout.Parent = wScroll

local wSig = ""
local function newBtn(parent: Instance, name: string, pos: UDim2, size: UDim2, anchor: Vector2, bg: Color3, fg: Color3, text: string): TextButton
	local b = Instance.new("TextButton")
	b.Name = name
	b.AnchorPoint = anchor
	b.Position = pos
	b.Size = size
	b.BackgroundColor3 = bg
	b.BorderSizePixel = 0
	b.Font = Enum.Font.GothamBold
	b.TextScaled = true
	b.TextColor3 = fg
	b.Text = text
	b.Parent = parent
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, 10)
	c.Parent = b
	return b
end

local SHOP_ICON = { Bat = "БИТА", Hand = "РУКА", Banana = "БАНАН", Hammer = "МОЛОТОК" }
local function refreshShop(force: boolean?)
	if not weaponGui.Enabled then return end
	local r = ownRoster()
	local coins = getCoins()
	local owned = type(r.weapons) == "table" and r.weapons or {}
	local equipped = tostring(r.weapon or "")
	local sigParts = { tostring(coins), equipped }
	for _, id in ipairs(W.Order or {}) do table.insert(sigParts, if owned[id] then "1" else "0") end
	local sig = table.concat(sigParts, "|")
	if not force and sig == wSig then return end
	wSig = sig
	wCoins.Text = string.format("Монеты: %s $", fmt(coins))
	for _, ch in ipairs(wScroll:GetChildren()) do
		if ch:IsA("GuiObject") then ch:Destroy() end
	end
	for i, id in ipairs(W.Order or {}) do
		local d = wdef(id)
		if d then
			local have = owned[id] == true
			local inHands = equipped == id
			local price = math.floor(tonumber(d.price) or 0)
			local row = Instance.new("Frame")
			row.Name = "Weapon_" .. id
			row.Size = UDim2.new(1, -8, 0, 104)
			row.LayoutOrder = i
			row.BackgroundColor3 = if inHands then Color3.fromHex("#3A3350") else ROW
			row.BackgroundTransparency = 0.1
			row.BorderSizePixel = 0
			row.Parent = wScroll
			local rc = Instance.new("UICorner")
			rc.CornerRadius = UDim.new(0, 12)
			rc.Parent = row
			local stripe = Instance.new("Frame")
			stripe.Name = "Stripe"
			stripe.Position = UDim2.new(0, 5, 0, 6)
			stripe.Size = UDim2.new(0, 6, 1, -12)
			stripe.BackgroundColor3 = d.color or GOLD
			stripe.BorderSizePixel = 0
			stripe.Parent = row
			local sc = Instance.new("UICorner")
			sc.CornerRadius = UDim.new(0, 3)
			sc.Parent = stripe
			-- иконка: цветной квадрат с названием оружия
			local icon = Instance.new("Frame")
			icon.Name = "Icon"
			icon.Position = UDim2.new(0, 18, 0, 14)
			icon.Size = UDim2.fromOffset(76, 76)
			icon.BackgroundColor3 = (d.color or GOLD):Lerp(DARK, 0.35)
			icon.BorderSizePixel = 0
			icon.Parent = row
			local ic = Instance.new("UICorner")
			ic.CornerRadius = UDim.new(0, 12)
			ic.Parent = icon
			local il = Instance.new("TextLabel")
			il.BackgroundTransparency = 1
			il.Size = UDim2.fromScale(1, 1)
			il.Font = Enum.Font.FredokaOne
			il.TextScaled = true
			il.TextColor3 = Color3.fromHex("#FFFFFF")
			il.Text = SHOP_ICON[id] or id
			il.Parent = icon
			local nm = Instance.new("TextLabel")
			nm.BackgroundTransparency = 1
			nm.Position = UDim2.new(0, 108, 0, 6)
			nm.Size = UDim2.new(1, -330, 0, 28)
			nm.Font = Enum.Font.FredokaOne
			nm.TextScaled = true
			nm.TextXAlignment = Enum.TextXAlignment.Left
			nm.TextColor3 = d.color or CREAM
			nm.Text = string.format("%s%s", tostring(d.name), if inHands then " · в руках ✓" elseif have then " · куплено" else "")
			nm.Parent = row
			local ds = Instance.new("TextLabel")
			ds.BackgroundTransparency = 1
			ds.Position = UDim2.new(0, 108, 0, 36)
			ds.Size = UDim2.new(1, -330, 0, 24)
			ds.Font = Enum.Font.Gotham
			ds.TextScaled = true
			ds.TextWrapped = true
			ds.TextXAlignment = Enum.TextXAlignment.Left
			ds.TextColor3 = MUTED
			ds.Text = tostring(d.desc or "")
			ds.Parent = row
			local st = Instance.new("TextLabel")
			st.BackgroundTransparency = 1
			st.Position = UDim2.new(0, 108, 0, 64)
			st.Size = UDim2.new(1, -330, 0, 26)
			st.Font = Enum.Font.GothamBold
			st.TextScaled = true
			st.TextXAlignment = Enum.TextXAlignment.Left
			st.TextColor3 = CREAM
			st.Text = if id == "Banana" then string.format("Подножка %d · перезарядка %.1f с · ловушек до %d", math.floor(tonumber(d.damage) or 0), tonumber(d.cooldown) or 2.5, math.floor(tonumber(d.maxTraps) or 3))
				else string.format("Урон %d · отбрасывание %d · перезарядка %.1f с · дальность %d", math.floor(tonumber(d.damage) or 0), math.floor(tonumber(d.knockback) or 0), tonumber(d.cooldown) or 1, math.floor(tonumber(d.range) or 8))
			st.Parent = row
			local btn
			if not have then
				local can = coins >= price
				btn = newBtn(row, "Buy", UDim2.new(1, -12, 0.5, 0), UDim2.fromOffset(200, 50), Vector2.new(1, 0.5), if can then GOLD else GREY, if can then DARK else CREAM,
					string.format("Купить\n%s $", fmt(price)))
				btn.Activated:Connect(function() kioskEvent:FireServer("buyWeapon", id) end)
			elseif inHands then
				btn = newBtn(row, "Unequip", UDim2.new(1, -12, 0.5, 0), UDim2.fromOffset(200, 50), Vector2.new(1, 0.5), GREY, CREAM, "Убрать из рук")
				btn.Activated:Connect(function() kioskEvent:FireServer("equipWeapon", "") end)
			else
				btn = newBtn(row, "Equip", UDim2.new(1, -12, 0.5, 0), UDim2.fromOffset(200, 50), Vector2.new(1, 0.5), GREEN, DARK, "Взять в руки")
				btn.Activated:Connect(function() kioskEvent:FireServer("equipWeapon", id) end)
			end
		end
	end
end

-- ═══════════════════════════════════════════════════════════════
--  ЭФФЕКТЫ: отбрасывание, подскальзывание, нокаут
-- ═══════════════════════════════════════════════════════════════
local function myRoot(): BasePart?
	local ch = player.Character
	return ch and ch:FindFirstChild("HumanoidRootPart") or nil
end

local function showMsg(text: string, color: Color3?, duration: number?)
	hitMsg.Text = text
	hitMsg.TextColor3 = color or Color3.fromHex("#FFD36E")
	hitMsg.Visible = true
	hitMsgUntil = os.clock() + (duration or 1.8)
end

local function applyKnockback(kb: Vector3, spin: boolean?)
	local root = myRoot()
	if not (root and kb) then return end
	local bv = Instance.new("BodyVelocity")
	bv.Name = "ToyKnockback"
	bv.MaxForce = Vector3.new(1e6, 1e6, 1e6)
	bv.P = 5000
	bv.Velocity = kb
	bv.Parent = root
	task.delay(0.22, function()
		if bv then bv:Destroy() end
	end)
	if spin then
		local bav = Instance.new("BodyAngularVelocity")
		bav.Name = "ToySlipSpin"
		bav.MaxTorque = Vector3.new(1e5, 1e5, 1e5)
		bav.AngularVelocity = Vector3.new(9, 4, 11)
		bav.P = 3000
		bav.Parent = root
		task.delay(0.55, function()
			if bav then bav:Destroy() end
		end)
	end
end

local function startLocalKo(duration: number)
	koUntil = os.clock() + duration
	local ch = player.Character
	local hum = ch and ch:FindFirstChildOfClass("Humanoid")
	if hum then hum.PlatformStand = true end
	koLabel.Visible = true
end

-- ═══════════════════════════════════════════════════════════════
--  СОБЫТИЯ СЕРВЕРА
-- ═══════════════════════════════════════════════════════════════
kioskEvent.OnClientEvent:Connect(function(kind, payload)
	if kind == "openWeaponShop" then
		weaponGui.Enabled = true
		refreshShop(true)
	elseif kind == "weaponHp" and type(payload) == "table" then
		myHp = tonumber(payload.hp) or myHp
		myMaxHp = tonumber(payload.max) or myMaxHp
		refreshHpUi()
	elseif kind == "weaponHit" and type(payload) == "table" then
		-- удар по мне: отбрасывание, вспышка, сообщение, обновление HP
		myHp = tonumber(payload.hp) or 0
		myMaxHp = tonumber(payload.max) or myMaxHp
		local dmg = math.floor(tonumber(payload.damage) or 0)
		if payload.slip then
			showMsg(string.format("Вы поскользнулись на кожуре банана! −%d", dmg), Color3.fromHex("#FFE14A"), 1.8)
		else
			showMsg(string.format("Вас ударил(а) %s: «%s» −%d", tostring(payload.by or "?"), tostring(payload.weaponName or "оружие"), dmg), Color3.fromHex("#FFB07A"), 1.8)
		end
		flashUntil = os.clock() + 0.25
		applyKnockback(payload.kb, payload.slip == true)
		if payload.ko then startLocalKo(tonumber(W.KODuration) or 2.5) end
		refreshHpUi()
	elseif kind == "weaponKo" and type(payload) == "table" then
		koLabel.Text = string.format("НОКАУТ! Вас выбил(а) %s («%s»)", tostring(payload.by or "?"), tostring(payload.weapon or "оружие"))
	elseif kind == "weaponRespawn" and type(payload) == "table" then
		myHp = tonumber(payload.hp) or myMaxHp
		myMaxHp = tonumber(payload.max) or myMaxHp
		koUntil = 0
		koLabel.Visible = false
		koLabel.Text = "НОКАУТ!"
		local ch = player.Character
		local hum = ch and ch:FindFirstChildOfClass("Humanoid")
		if hum then
			hum.PlatformStand = false
			pcall(function() hum:ChangeState(Enum.HumanoidStateType.GettingUp) end)
		end
		refreshHpUi()
	elseif kind == "weaponFx" and type(payload) == "table" then
		local kindFx = tostring(payload.kind or "")
		local uid = tonumber(payload.user) or 0
		local ent = models[uid]
		if (kindFx == "swing" or kindFx == "hit") and ent then
			ent.swingAt = os.clock()
			ent.dir = if ent.dir == 1 then -1 else 1
			ent.swingDur = if ent.weapon == "Hammer" then 0.24 elseif ent.weapon == "Hand" then 0.3 else 0.34
		end
		if kindFx == "hit" or kindFx == "slip" or kindFx == "throw" then
			local pos = Vector3.new(tonumber(payload.x) or 0, tonumber(payload.y) or 0, tonumber(payload.z) or 0)
			local d = wdef(payload.weapon)
			spawnBurst(pos, (d and d.color) or GOLD, if kindFx == "hit" then 7 elseif kindFx == "slip" then 5 else 3)
		end
		if kindFx == "hit" or kindFx == "throw" then
			-- полоска HP у атакующего могла измениться только у цели; у себя обновим при необходимости
			if uid == player.UserId then refreshShop(false) end
		end
	end
end)

-- ═══════════════════════════════════════════════════════════════
--  ВВОД: ЛКМ / F — удар или бросок кожуры
-- ═══════════════════════════════════════════════════════════════
-- Курсор над кнопкой/панелью любого окна (кроме нашей полосы HP) — клик не считается ударом
local function mouseOverUi(): boolean
	local loc = UserInputService:GetMouseLocation()
	local ok, objs = pcall(function() return pg:GetGuiObjectsAtPosition(loc.X, loc.Y) end)
	if not ok or type(objs) ~= "table" then return false end
	for _, o in ipairs(objs) do
		if not o:IsDescendantOf(combatGui) then
			if o:IsA("TextButton") or o:IsA("ImageButton") then return true end
			if o:IsA("Frame") and o.Name == "Panel" then return true end
		end
	end
	return false
end

local function tryAttack()
	if weaponGui.Enabled then return end
	if UserInputService:GetFocusedTextBox() ~= nil then return end
	if mouseOverUi() then return end
	local r = ownRoster()
	local wid = tostring(r.weapon or "")
	if wid == "" or not wdef(wid) then return end
	if r.held ~= nil then
		showMsg("Руки заняты: сначала уберите предмет из рук (инвентарь I → «Убрать» или слот 1…0)", Color3.fromHex("#AAB6D3"), 1.6)
		return
	end
	if os.clock() < koUntil then return end
	kioskEvent:FireServer("weaponAttack")
	-- локальная анимация замаха (сервер дополнительно пришлёт weaponFx)
	local ent = models[player.UserId]
	if ent and wid ~= "Banana" then
		ent.swingAt = os.clock()
		ent.dir = if ent.dir == 1 then -1 else 1
		ent.swingDur = if wid == "Hammer" then 0.24 elseif wid == "Hand" then 0.3 else 0.34
	end
end

UserInputService.InputBegan:Connect(function(input, gp)
	if gp then return end
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.KeyCode == Enum.KeyCode.F then
		tryAttack()
	end
end)

-- ═══════════════════════════════════════════════════════════════
--  ОБЩИЙ ЦИКЛ
-- ═══════════════════════════════════════════════════════════════
local lastHud = 0
local prevKo = false
RunService.Heartbeat:Connect(function()
	local now = os.clock()
	-- позиции оружия в руках и анимация замаха
	for uid, ent in pairs(models) do
		if ent.model and ent.char then
			local root = ent.char:FindFirstChild("HumanoidRootPart")
			local hum = ent.char:FindFirstChildOfClass("Humanoid")
			if root and root:IsA("BasePart") and hum and hum.Health > 0 then
				local hold = HOLD[ent.weapon]
				if hold then
					local swing = CFrame.new()
					local t = (now - ent.swingAt) / (ent.swingDur or 0.3)
					if t >= 0 and t <= 1 then
						local s = math.sin(t * math.pi)
						if ent.weapon == "Hand" then
							swing = CFrame.new(0, 0, -0.5 * s) * CFrame.Angles(0, math.rad(-75 * s) * ent.dir, 0)
						elseif ent.weapon == "Banana" then
							swing = CFrame.new(0, 0.25 * s, -0.45 * s) * CFrame.Angles(math.rad(-30 * s), 0, 0)
						else
							swing = CFrame.Angles(math.rad(-105 * s) * ent.dir, 0, math.rad(10 * s))
						end
					end
					local bob = CFrame.new(0, math.sin(now * 2.3 + uid) * 0.03, 0)
					ent.model:PivotTo(root.CFrame * hold * bob * swing)
				end
				if ent.model.Parent ~= ent.char then ent.model.Parent = ent.char end
			end
		end
	end
	stepBursts()
	-- нокаут: держим PlatformStand и таймер
	if now < koUntil then
		local ch = player.Character
		local hum = ch and ch:FindFirstChildOfClass("Humanoid")
		if hum and not hum.PlatformStand then hum.PlatformStand = true end
	end
	-- вспышка урона
	local fa = if now < flashUntil then 0.72 else 1
	if flash.BackgroundTransparency ~= fa then flash.BackgroundTransparency = fa end
	-- сообщение об ударе
	if hitMsg.Visible and now >= hitMsgUntil then hitMsg.Visible = false end
	-- HUD примерно 5 раз в секунду
	if now - lastHud >= 0.2 then
		lastHud = now
		syncWeaponModels()
		refreshHpUi()
		refreshShop(false)
		if koUntil > 0 and now >= koUntil + 0.1 then
			-- страховка: если сервер не прислал weaponRespawn, снимаем блокировку сами
			koUntil = 0
			koLabel.Visible = false
			local ch = player.Character
			local hum = ch and ch:FindFirstChildOfClass("Humanoid")
			if hum then hum.PlatformStand = false end
			refreshHpUi()
		end
	end
end)

syncWeaponModels(true)
