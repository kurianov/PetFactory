--!nonstrict
--[[
	VaultService v6.1 — ХРАНИЛИЩЕ БАНКА: наполнение, дверь и замок.
	Путь: ServerScriptService/VaultService  (ModuleScript)
	Запуск из ServerMain (Script):
		local VaultService = require(ServerScriptService.VaultService)
		VaultService.start(Map)

	Как это работает
	----------------
	1) На каждом участке ищется цех Money и его модель Vault — аннекс-сейф за
	   правой стеной цеха. Детали с порогом RevealAt лежат невидимыми, пока
	   баланс хранилища не перевалит за этот порог: так хранилище наполняется
	   ступенями. Скрытые детали не участвуют в физике.
2) v8.27: ПИТОМЦЫ — ЕДИНСТВЕННЫЙ ИСТОЧНИК ДОХОДА. Пассивного дохода
   (база фабрики, вклад открытых мест) больше нет: пустой Money-цех даёт
   0 монет в секунду. Каждый тик доход = сумма производительностей (%)
   питомцев Money-цеха владельца × MapConfig.Vault.CoinsPerPctPerSec
   (PetService.GetCoinsPerSec). Деньги идут и на счёт игрока
   (leaderstats.Coins), и в баланс хранилища — поэтому копится и то, что
   видно снаружи. Новый игрок начинает со стартовым капиталом
   MapConfig.Economy.StartCoins (500 $), чтобы купить первое яйцо.
3) Створка двери открывается и закрывается промптом «E» у пульта у проёма.
   Створка круглая, вращается вокруг вертикальной петли и уходит внутрь
   аннекса; в зале цеха она не ходит. Угол открывания ЗНАКОВЫЙ
   (MapConfig.Vault.DoorAngle): «+» — в аннекс (в системе координат цеха
   это +X), «−» — в зал цеха (−X). В v6.1 петля стоит на краю проёма со
   стороны −Z, а аннекс вынесен за стену (+X), поэтому угол положителен:
   при отрицательном створка ушла бы сквозь стену в зал цеха.
   Рычаг поста охраны запирает хранилище: пока заперто, дверь не откроется.
4) Стрелка манометра ходит по логарифму баланса, табло над проёмом
   показывает сумму, уровень наполнения и состояние замка.
5) Когда владелец выходит с сервера, участок освобождается, а хранилище
   обнуляется: деньги и наполнение уходят вместе с питомцами, дверь
   закрывается, замок снимается. Следующий владелец начинает с нуля.
6) Деньги из хранилища тратятся на места питомцев: SlotService.buySlot
   вызывает VaultService.spendCoins — проверка баланса и списание идут
   одной операцией, без уступки потока.

	Безопасность
	------------
	Сервис не слушает ни одного RemoteEvent: клиент не может прислать сумму,
	баланс или команду. Единственный вход — промпты ProximityPrompt, и каждый
	обработчик проверяет, что игрок владеет участком. Ручная выдача денег
	существует только как серверный API для отладочных команд в Studio.

	Зависимости: ReplicatedStorage/Shared/MapConfig,
	ServerScriptService/PlotService, /PetService (v6.2)
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local MapConfig = require(ReplicatedStorage.Shared.MapConfig)
local PlotService = require(ServerScriptService.PlotService)
local PetService = require(ServerScriptService.PetService)

local VaultService = {}

local V = MapConfig.Vault
local STEAL = V.Steal or {}
local STEP = 0.05                      -- шаг цикла обновления, сек
local UI_STEP = 0.25                   -- как часто обновляются манометр и табло
local vaults: { [number]: any } = {}    -- индекс участка → состояние хранилища
local playerState: { [number]: any } = {} -- userId → { coins, plotIndex }

-- ═══════════════════════════════════════════════════════════════
--  ВСПОМОГАТЕЛЬНОЕ
-- ═══════════════════════════════════════════════════════════════

local function formatCoins(amount: number): string
	if amount >= 1e9 then return string.format("%.2fB", amount / 1e9) end
	if amount >= 1e6 then return string.format("%.2fM", amount / 1e6) end
	if amount >= 1e3 then return string.format("%.1fK", amount / 1e3) end
	return tostring(math.floor(amount))
end

-- Сколько ступеней наполнения пройдено (пороги из MapConfig.Vault.Thresholds).
local function tierFor(balance: number): number
	local tier = 1
	for i, threshold in ipairs(V.Thresholds) do
		if balance >= threshold then tier = i end
	end
	return tier
end

-- Доля прохождения между текущей и следующей ступенью (0…1).
local function progressFor(balance: number): number
	local tier = tierFor(balance)
	local current = V.Thresholds[tier]
	local nextThreshold = V.Thresholds[tier + 1]
	if not nextThreshold then return 1 end
	if nextThreshold <= current then return 1 end
	return math.clamp((balance - current) / (nextThreshold - current), 0, 1)
end

-- Детали, которые сервер двигает вместе со створкой.
local function isDoorGroup(group: string?): boolean
	return group == "door"
end

local function findLab(plot: Instance, key: string): Instance?
	for _, child in ipairs(plot:GetDescendants()) do
		if child:IsA("Model") and child:GetAttribute("LabKey") == key then
			return child
		end
	end
	return nil
end

local function countOpenSlots(plot: Instance): number
	local open = 0
	for _, child in ipairs(plot:GetDescendants()) do
		if child:IsA("Model") and child:GetAttribute("SlotIndex") then
			if child:GetAttribute("SlotOpen") == true then open += 1 end
		end
	end
	return open
end

local function findPrompt(part: Instance?): any?
	if not part then return nil end
	return part:FindFirstChildOfClass("ProximityPrompt")
end

-- ═══════════════════════════════════════════════════════════════
--  СБОР СОСТОЯНИЯ ХРАНИЛИЩА
-- ═══════════════════════════════════════════════════════════════

local function collectVault(plot: Instance): any?
	local lab = findLab(plot, "Money")
	if not lab then return nil end
	local vaultModel = lab:FindFirstChild("Vault")
	if not vaultModel then return nil end

	local vault = {
		index = plot:GetAttribute("PlotIndex") or 0,
		plot = plot,
		lab = lab,
		model = vaultModel,
		balance = 0,
		tier = 0,
		openSlots = 0,
		income = 0,
		accrued = 0,
		locked = false,
		open = false,
		angle = 0,
		target = 0,
		contents = {},
		doorParts = {},
		doorOffsets = {},
		gaugeParts = {},
		gaugeOffsets = {},
		owner = nil,
	}

	-- Содержимое хранилища, детали створки и стрелки манометра.
	for _, item in ipairs(vaultModel:GetDescendants()) do
		if item:IsA("BasePart") then
			local group = item:GetAttribute("InteriorGroup")
			local revealAt = item:GetAttribute("RevealAt")
			if revealAt then
				table.insert(vault.contents, {
					part = item,
					revealAt = revealAt,
					collide = item.CanCollide,
				})
			end
			if isDoorGroup(group) then
				table.insert(vault.doorParts, item)
			elseif group == "gaugeNeedle" then
				table.insert(vault.gaugeParts, item)
			end
		end
	end

	-- Точки вращения: петля двери, ось стрелки манометра, ось рычага.
	local hinge = vaultModel:FindFirstChild("VaultHinge")
	if hinge and hinge:IsA("CFrameValue") then
		vault.hinge = hinge.Value
		for _, part in ipairs(vault.doorParts) do
			table.insert(vault.doorOffsets, vault.hinge:ToObjectSpace(part.CFrame))
		end
	end

	local pivot = vaultModel:FindFirstChild("VaultGaugePivot")
	if pivot and pivot:IsA("CFrameValue") then
		vault.gaugePivot = pivot.Value
		for _, part in ipairs(vault.gaugeParts) do
			table.insert(vault.gaugeOffsets, vault.gaugePivot:ToObjectSpace(part.CFrame))
		end
	end

	-- Рычаг поста охраны (в зале) и его ось.
	local lever = lab:FindFirstChild("GuardLever")
	local leverPivot = vaultModel:FindFirstChild("VaultLeverPivot")
	if lever and lever:IsA("BasePart") and leverPivot and leverPivot:IsA("CFrameValue") then
		vault.lever = lever
		vault.leverPivot = leverPivot.Value
		vault.leverOffset = vault.leverPivot:ToObjectSpace(lever.CFrame)
	end

	-- Лампа и табло состояния (в зале банка, над проёмом).
	vault.lamp = lab:FindFirstChild("VaultStatusLamp")
	local plate = lab:FindFirstChild("VaultStatusPlate")
	if plate and plate:IsA("BasePart") then
		local gui = plate:FindFirstChild("VaultStatusPlateTextGui")
		vault.board = gui and gui:FindFirstChild("VaultStatusPlateText") or nil
	end

	-- Промпты управления.
	vault.doorPrompt = findPrompt(lab:FindFirstChild("VaultSwitchButton"))
	vault.lockPrompt = findPrompt(lever)

	-- v8.33: промпт ограбления на створке двери. Enabled = false на сервере;
	-- клиент включает его локально для ЧУЖИХ игроков, когда по атрибутам
	-- VaultOpen = true, VaultLocked = false и в хранилище есть деньги.
	vault.stealPrompt = nil
	vault.stealReady = 0
	-- Хост промпта — НЕПОДВИЖНАЯ стойка петли у проёма (VaultHingePost):
	-- створка при открытии уезжает в аннекс, и промпт на ней оказался бы
	-- вне радиуса действия. Запасной вариант — створка/плита.
	local doorLeaf = vaultModel:FindFirstChild("VaultDoorLeaf") or vaultModel:FindFirstChild("VaultDoorFace")
	local stealHost = vaultModel:FindFirstChild("VaultHingePost") or doorLeaf
	if stealHost and stealHost:IsA("BasePart") then
		local oldSteal = stealHost:FindFirstChild("StealPrompt")
		if oldSteal then oldSteal:Destroy() end
		local sp = Instance.new("ProximityPrompt")
		sp.Name = "StealPrompt"
		sp.ActionText = "Украсть деньги"
		sp.ObjectText = "Хранилище"
		sp.KeyboardKeyCode = Enum.KeyCode.E
		sp.HoldDuration = 0.7
		sp.MaxActivationDistance = 11
		sp.RequiresLineOfSight = false
		sp.Enabled = false
		sp.Parent = stealHost
		vault.stealPrompt = sp
	end

	vault.openSlots = countOpenSlots(plot)
	vault.income = 0 -- v8.27: доход в секунду считается от питомцев (refreshVault)
	return vault
end

-- ═══════════════════════════════════════════════════════════════
--  ПРИМЕНЕНИЕ СОСТОЯНИЯ
-- ═══════════════════════════════════════════════════════════════

-- Раскрыть содержимое, до которого дорос баланс.
local function applyContents(vault)
	local tier = tierFor(vault.balance)
	if tier == vault.tier then return end
	vault.tier = tier
	for _, item in ipairs(vault.contents) do
		local visible = vault.balance >= item.revealAt
		local transparency = visible and 0 or 1
		if item.part.Transparency ~= transparency then
			item.part.Transparency = transparency
			item.part.CanCollide = visible and item.collide or false
			item.part.CanQuery = visible
		end
	end
end

-- Повернуть створку двери вокруг вертикальной петли.
-- Угол знаковый: «+» — створка уходит в аннекс (в системе координат цеха
-- это +X), «−» — в зал цеха (−X). Знак задаёт MapConfig.Vault.DoorAngle,
-- тот же контракт используют аудиты PlotBuilder и tools/igra_factories.py.
local function applyDoor(vault)
	if not vault.hinge then return end
	local rotation = CFrame.Angles(0, math.rad(vault.angle), 0)
	for i, part in ipairs(vault.doorParts) do
		part.CFrame = vault.hinge * rotation * vault.doorOffsets[i]
	end
end

-- Поставить стрелку манометра по логарифму баланса.
local function applyGauge(vault)
	if not vault.gaugePivot then return end
	local progress = 0
	if vault.balance > 0 then
		progress = math.log(vault.balance + 1) / math.log(V.GaugeMax + 1)
		progress = math.clamp(progress, 0, 1)
	end
	local angle = 135 + progress * V.GaugeSweep
	local rotation = CFrame.Angles(0, 0, math.rad(angle))
	for i, part in ipairs(vault.gaugeParts) do
		part.CFrame = vault.gaugePivot * rotation * vault.gaugeOffsets[i]
	end
end

-- Опустить или поднять рычаг замка.
local function applyLever(vault)
	if not vault.lever then return end
	local angle = vault.locked and -38 or 0
	vault.lever.CFrame = vault.leverPivot * CFrame.Angles(0, math.rad(angle), 0) * vault.leverOffset
end

-- Обновить лампу, табло и подписи промптов.
local function applyStatus(vault)
	if vault.lamp then
		if vault.locked then
			vault.lamp.Color = Color3.fromHex("#FF5A4E")
		elseif vault.open then
			vault.lamp.Color = Color3.fromHex("#5BE39B")
		else
			vault.lamp.Color = Color3.fromHex("#FFC642")
		end
	end
	if vault.board then
		local text
		if vault.locked then
			text = string.format("ХРАНИЛИЩЕ\nЗАПЕРТО · %s", formatCoins(vault.balance))
		else
			-- процент заполнения до следующей ступени: тот же ход, что у стрелки манометра
			local percent = math.floor(progressFor(vault.balance) * 100)
			text = string.format("ХРАНИЛИЩЕ\n%s · УР. %d · %d%%", formatCoins(vault.balance), vault.tier, percent)
		end
		vault.board.Text = text
	end
	if vault.doorPrompt then
		vault.doorPrompt.ActionText = vault.open and "Закрыть дверь" or "Открыть дверь"
	end
	if vault.lockPrompt then
		vault.lockPrompt.ActionText = vault.locked and "Отпереть хранилище" or "Запереть хранилище"
	end
	-- v8.33: атрибуты для клиента (ограбление): открыто / заперто / баланс.
	if vault.model then
		vault.model:SetAttribute("VaultOpen", vault.open == true)
		vault.model:SetAttribute("VaultLocked", vault.locked == true)
		vault.model:SetAttribute("VaultBalance", math.floor(vault.balance))
		vault.model:SetAttribute("VaultOwnerUserId", vault.owner and vault.owner.UserId or 0)
	end
end

-- ═══════════════════════════════════════════════════════════════
--  ИГРОКИ И ДОХОД
-- ═══════════════════════════════════════════════════════════════

local function ensureLeaderstats(player: Player)
	local stats = player:FindFirstChild("leaderstats")
	if not stats then
		stats = Instance.new("Folder")
		stats.Name = "leaderstats"
		stats.Parent = player
	end
	local coins = stats:FindFirstChild("Coins")
	if not coins then
		coins = Instance.new("IntValue")
		coins.Name = "Coins"
		coins.Value = 0
		coins.Parent = stats
	end
	return coins
end

-- v8.27: стартовый капитал (пассивного дохода нет — первое яйцо купить не на что).
local START_COINS = (MapConfig.Economy and MapConfig.Economy.StartCoins) or 0

local function stateFor(player: Player): any
	local state = playerState[player.UserId]
	if not state then
		state = { coins = START_COINS, plotIndex = nil, coinValue = nil }
		playerState[player.UserId] = state
	end
	return state
end

-- Владелец участка? Если PlotService недоступен (тест/автономный режим) —
-- ограничение не проверяется.
local function isOwner(player: Player, index: number): boolean
	if not PlotService.isOwner then return true end
	return PlotService.isOwner(player, index) == true
end

local function bindPlayer(player: Player)
	local state = stateFor(player)
	state.coinValue = ensureLeaderstats(player)
	state.coinValue.Value = math.floor(state.coins)
	local index = PlotService.getPlotIndex and PlotService.getPlotIndex(player) or nil
	state.plotIndex = index
	if index and vaults[index] then
		vaults[index].owner = player
	end
end

-- ═══════════════════════════════════════════════════════════════
--  ДЕЙСТВИЯ ИГРОКА
-- ═══════════════════════════════════════════════════════════════

local function toggleDoor(vault, player: Player)
	if not isOwner(player, vault.index) then return end
	if vault.locked then
		warn("[VaultService] Хранилище заперто — опустите рычаг поста охраны.")
		return
	end
	vault.open = not vault.open
	vault.target = vault.open and V.DoorAngle or 0
	applyStatus(vault)
end

local function toggleLock(vault, player: Player)
	if not isOwner(player, vault.index) then return end
	vault.locked = not vault.locked
	if vault.locked then
		vault.open = false
		vault.target = 0
	end
	applyLever(vault)
	applyStatus(vault)
end

local function connectPrompt(vault, prompt, action)
	if not prompt or not prompt.Triggered then return end
	prompt.Triggered:Connect(function(player)
		action(vault, player)
	end)
end

-- v8.33: уведомление игроку (тост клиента KioskEvent) — для ограбления.
local function notify(player: Player?, ok: boolean, text: string, rarity: string?)
	if not (player and player.Parent) then return end
	local remotes = ReplicatedStorage:FindFirstChild("PetFactoryRemotes")
	local ev = remotes and remotes:FindFirstChild("KioskEvent")
	if ev and ev:IsA("RemoteEvent") then
		ev:FireClient(player, "toast", { ok = ok, kind = "steal", text = text, rarity = rarity })
	end
end

-- v8.33: ОГРАБЛЕНИЕ ХРАНИЛИЩА (концепция: «из его хранилища можно украсть
-- деньги, игрок-владелец может закрыть его на время по кнопке рядом»).
-- Чужой игрок у открытого и незапертого хранилища забирает Steal.Percent
-- баланса (не больше MaxSteal) в свой кошелёк. Рычаг охраны (Lockable)
-- запирает дверь и мгновенно запрещает кражу. Повторно — через Cooldown.
local function trySteal(vault, player: Player)
	local S = STEAL
	if not S.Enabled then return end
	if isOwner(player, vault.index) then return end -- своё хранилище не грабят
	if vault.locked then
		notify(player, false, "Хранилище заперто — владелец включил охрану.")
		return
	end
	if not vault.open then
		notify(player, false, "Дверь хранилища закрыта — ограбление невозможно.")
		return
	end
	local now = os.clock()
	if vault.stealReady and now < vault.stealReady then
		notify(player, false, "Охрана уже подняла тревогу — попробуйте чуть позже.")
		return
	end
	if vault.balance < (S.MinBalance or 50) then
		notify(player, false, "В хранилище слишком мало денег для кражи.")
		return
	end
	local amount = math.floor(vault.balance * (S.Percent or 0.10))
	amount = math.min(amount, math.floor(S.MaxSteal or 25000))
	if amount < 1 then return end
	-- сначала списываем из хранилища жертвы, потом начисляем вору
	vault.balance = math.max(0, vault.balance - amount)
	vault.stealReady = now + (S.Cooldown or 20)
	VaultService.addCoins(player, amount)
	applyContents(vault)
	applyGauge(vault)
	applyStatus(vault)
	notify(player, true, string.format("Вы украли %s $ из хранилища! Успейте уйти, пока владелец не поднял тревогу.", formatCoins(amount)), "Legendary")
	if vault.owner and vault.owner.Parent then
		notify(vault.owner, false, string.format("Тревога! Из вашего хранилища украли %s $! Опустите рычаг охраны, чтобы запереть дверь.", formatCoins(amount)))
	end
	print(string.format("[VaultService] %s украл %s $ из хранилища участка %d (осталось %s $)", player.Name, formatCoins(amount), vault.index, formatCoins(vault.balance)))
end

-- ═══════════════════════════════════════════════════════════════
--  ВЫХОД ИГРОКА: освобождение участка и обнуление хранилища
-- ═══════════════════════════════════════════════════════════════

-- Деньги и наполнение хранилища принадлежат питомцам владельца: вместе с
-- ним они уходят с участка. Дверь закрывается, замок снимается.
local function resetVault(vault)
	vault.balance = 0
	vault.tier = 0
	vault.accrued = 0
	vault.open = false
	vault.target = 0
	vault.angle = 0
	vault.locked = false
	vault.owner = nil
	vault.stealReady = 0
	applyContents(vault)
	applyDoor(vault)
	applyLever(vault)
	applyGauge(vault)
	applyStatus(vault)
end

local function onPlayerRemoving(player: Player)
	local state = playerState[player.UserId]
	local index = state and state.plotIndex
	playerState[player.UserId] = nil
	if not index then return end
	local vault = vaults[index]
	if vault and vault.owner == player then
		resetVault(vault)
	end
end

-- ═══════════════════════════════════════════════════════════════
--  ЦИКЛ ОБНОВЛЕНИЯ
-- ═══════════════════════════════════════════════════════════════

-- v8.27: доход в секунду = Σ Pct(%) питомцев Money-цеха владельца ×
-- V.CoinsPerPctPerSec. Считается живой каждый тик (питомцы, ступени, уровни и
-- бонус исследований меняются на лету); пустой цех = 0 монет в секунду.
local function refreshVault(vault): number
	local openSlots = countOpenSlots(vault.plot)
	if openSlots ~= vault.openSlots then
		vault.openSlots = openSlots
	end
	vault.income = if vault.owner then PetService.GetCoinsPerSec(vault.owner) else 0
	return vault.openSlots
end

local function update(dt: number)
	-- Доход и наполнение.
	for _, vault in pairs(vaults) do
		refreshVault(vault)
		if vault.owner then
			-- Доход копится тиками по IncomeTick секунд: за шаг цикла просто
			-- копим время, а начисляем целыми тиками — суммы выходят ровными.
			vault.accrued += dt
			if vault.accrued >= V.IncomeTick then
				local ticks = math.floor(vault.accrued / V.IncomeTick)
				vault.accrued -= ticks * V.IncomeTick
				-- v8.27: только питомцы Money-цеха: монет/с = Σ Pct(%) × 0.5.
				local gain = ticks * V.IncomeTick * PetService.GetCoinsPerSec(vault.owner) * V.VaultShare
				if gain > 0 then
					vault.balance += gain
					local state = playerState[vault.owner.UserId]
					if state then
						state.coins += gain
						if state.coinValue then
							local whole = math.floor(state.coins)
							if state.coinValue.Value ~= whole then state.coinValue.Value = whole end
						end
					end
				end
			end
		end
		applyContents(vault)
	end

	-- Створка двери.
	for _, vault in pairs(vaults) do
		if vault.angle ~= vault.target then
			local step = V.DoorSpeed * dt
			if vault.angle < vault.target then
				vault.angle = math.min(vault.target, vault.angle + step)
			else
				vault.angle = math.max(vault.target, vault.angle - step)
			end
			applyDoor(vault)
		end
	end

	-- Манометр и табло обновляются не чаще четырёх раз в секунду.
	VaultService._uiTimer = (VaultService._uiTimer or 0) + dt
	if VaultService._uiTimer >= UI_STEP then
		VaultService._uiTimer = 0
		for _, vault in pairs(vaults) do
			applyGauge(vault)
			applyStatus(vault)
		end
	end
end

-- ═══════════════════════════════════════════════════════════════
--  ЗАПУСК
-- ═══════════════════════════════════════════════════════════════

function VaultService.start(mapFolder: Instance)
	local plotsFolder = mapFolder and mapFolder:FindFirstChild("Plots")
	if not plotsFolder then
		warn("[VaultService] Нет workspace.Map.Plots — хранилища не запущены.")
		return
	end

	local count = 0
	for _, plot in ipairs(plotsFolder:GetChildren()) do
		if plot:IsA("Model") then
			local vault = collectVault(plot)
			if vault then
				vaults[vault.index] = vault
				applyContents(vault)
				applyDoor(vault)
				applyLever(vault)
				applyGauge(vault)
				applyStatus(vault)
				connectPrompt(vault, vault.doorPrompt, toggleDoor)
				connectPrompt(vault, vault.lockPrompt, toggleLock)
				connectPrompt(vault, vault.stealPrompt, trySteal)
				count += 1
			end
		end
	end
	local stealCount = 0
	for _, vault in pairs(vaults) do if vault.stealPrompt then stealCount += 1 end end
	print(string.format("[VaultService] Хранилищ подключено: %d · ограбление: %s", count,
		STEAL.Enabled and string.format("%d%% баланса, от %d $, кулдаун %d с (промптов %d)", math.floor((STEAL.Percent or 0.1) * 100 + 0.5), STEAL.MinBalance or 50, STEAL.Cooldown or 20, stealCount) or "выключено"))

	-- Владелец участка назначается событием PlotService: участок могут
	-- занять и после старта сервиса.
	if PlotService.plotClaimed then
		PlotService.plotClaimed:Connect(function(index, player)
			local vault = vaults[index]
			if vault and player then
				vault.owner = player
				local state = playerState[player.UserId]
				if not state then
					state = stateFor(player)
				end
				state.plotIndex = index
			end
		end)
	end

	Players.PlayerAdded:Connect(bindPlayer)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in ipairs(Players:GetPlayers()) do
		bindPlayer(player)
	end

	-- Цикл: доход, наполнение, анимация створки. v8.27: dt — реальное время
	-- между шагами (os.clock), чтобы «монет в секунду» совпадали с секундой.
	task.spawn(function()
		local last = os.clock()
		while true do
			task.wait(STEP)
			local now = os.clock()
			local dt = math.clamp(now - last, 0, 0.5)
			last = now
			VaultService._step(dt)
		end
	end)
end

-- Один шаг симуляции (вынесено отдельно, чтобы тесты шли по времени).
function VaultService._step(dt: number)
	update(dt or STEP)
end

-- Публичный API для теста и будущих систем.
function VaultService.getVault(plotIndex: number): any?
	return vaults[plotIndex]
end

function VaultService.getBalance(plotIndex: number): number
	local vault = vaults[plotIndex]
	return vault and vault.balance or 0
end

function VaultService.getTier(plotIndex: number): number
	local vault = vaults[plotIndex]
	return vault and vault.tier or 0
end

-- Текущий доход хранилища (монет в секунду) и число открытых мест.
function VaultService.getIncome(plotIndex: number): number
	local vault = vaults[plotIndex]
	return vault and vault.income or 0
end

function VaultService.getOpenSlots(plotIndex: number): number
	local vault = vaults[plotIndex]
	return vault and vault.openSlots or 0
end

-- Состояние двери и замка (для интерфейса и тестов).
function VaultService.isOpen(plotIndex: number): boolean
	local vault = vaults[plotIndex]
	return vault ~= nil and vault.open == true
end

function VaultService.isLocked(plotIndex: number): boolean
	local vault = vaults[plotIndex]
	return vault ~= nil and vault.locked == true
end

function VaultService.getDoorAngle(plotIndex: number): number
	local vault = vaults[plotIndex]
	return vault and vault.angle or 0
end

-- Владелец участка, за которым закреплено хранилище.
function VaultService.getOwner(plotIndex: number): Player?
	local vault = vaults[plotIndex]
	return vault and vault.owner or nil
end

function VaultService.getCoins(player: Player): number
	local state = playerState[player.UserId]
	return state and state.coins or 0
end

-- Ручная выдача денег (для отладочных команд в Studio и для тестов).
function VaultService.addCoins(player: Player, amount: number)
	local state = stateFor(player)
	state.coins += amount
	if state.coinValue then state.coinValue.Value = math.floor(state.coins) end
	local index = state.plotIndex
	if index and vaults[index] then
		vaults[index].balance += amount
		applyContents(vaults[index])
		applyGauge(vaults[index])
		applyStatus(vaults[index])
	end
end

-- Списание денег на покупку (места питомца). Проверка баланса и списание
-- идут в одной функции и без уступки потока: одни и те же монеты нельзя
-- потратить дважды. Деньги уходят и из кошелька игрока, и из хранилища —
-- хранилище показывает, сколько денег в нём осталось.
function VaultService.spendCoins(player: Player, amount: number): boolean
	local state = playerState[player.UserId]
	if not state or amount <= 0 then return false end
	if state.coins < amount then return false end
	state.coins -= amount
	if state.coinValue then state.coinValue.Value = math.floor(state.coins) end
	local index = state.plotIndex
	if index and vaults[index] then
		vaults[index].balance = math.max(0, vaults[index].balance - amount)
		applyContents(vaults[index])
		applyGauge(vaults[index])
		applyStatus(vaults[index])
	end
	return true
end

-- v8.33: публичный вход ограбления (для тестов и будущих систем).
-- Все проверки — внутри: чужой игрок, дверь открыта, не заперто, баланс ≥ MinBalance, кулдаун.
function VaultService.trySteal(plotIndex: number, player: Player)
	local vault = vaults[plotIndex]
	if vault then trySteal(vault, player) end
end

-- Пересчитать вклад открытых мест: после покупки места доход меняется
-- сразу, а не на следующем тике цикла.
function VaultService.refreshOpenSlots(plotIndex: number): number
	local vault = vaults[plotIndex]
	if not vault then return 0 end
	return refreshVault(vault)
end

return VaultService
