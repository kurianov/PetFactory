--!nonstrict
--[[
	KioskService v8.26 «Киоск: яйца питомцев и скупка питомцев» (11-й скрипт)
	Путь: ServerScriptService/KioskService  (ModuleScript)
	Запуск из ServerMain (Script) ПОСЛЕ PetService.start и SlotService.start:
		local KioskService = require(ServerScriptService.KioskService)
		KioskService.start(Map)

	Что делает
	---------
	1) Палатка «ПОКУПКА ЯИЦ» (запад, Tent_Eggs): на четырёх яйцах-витринах
	   (EggBuy_01…04, модели строит ServerMain) — ProximityPrompt «Купить яйцо».
	   Нажатие: списание монет (VaultService.spendCoins) → питомец из яйца
	   (вид — любой из 8 покровителей с равным шансом, ступень — по odds яйца
	   из MapConfig.Thresholds.Eggs, уровень 1) селится в первое свободное
	   открытое место (PetService.FindFreeSlot → PlacePet). Нет свободного
	   места или не хватает монет — покупка не происходит, клиенту уходит
	   toast с причиной. Если PlacePet не удался — монеты возвращаются.
	2) Палатка «ПРОДАЖА ПИТОМЦЕВ» (восток, Tent_Pets): на кассе скупки
	   (PetSellPoint) — ProximityPrompt «Продать питомца». Сервер шлёт
	   владельцу KioskEvent("openSell") — клиент (MapClientFX) открывает
	   витрину своих питомцев с ценами; кнопка «Продать» шлёт
	   KioskEvent:FireServer("sell", factory, slot). Сервер проверяет, что
	   питомец принадлежит игроку (ростер PetService), снимает его
	   (PetService.RemovePet) и начисляет монеты (VaultService.addCoins).
	   Цена = Pets.Sale.CoinsPerPct × производительность питомца без бонуса
	   исследований (%, ступень и уровень уже внутри), не ниже MinPrice.
	3) Безопасность: все проверки и начисления — только на сервере; клиент
	   присылает лишь factory/slot; покупка яйца идёт ТОЛЬКО через
	   серверный ProximityPrompt; частота действий ограничена.

	Зависимости: PetService, VaultService, ReplicatedStorage/Shared/MapConfig.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local MapConfig = require(ReplicatedStorage.Shared.MapConfig)
local PetService = require(script.Parent.PetService)
local VaultService = require(script.Parent.VaultService)

local CFG = MapConfig.Pets
local EGGS = MapConfig.Thresholds.Eggs or {}
local S = MapConfig.Slots

local KioskService = {}

local rng = Random.new()
local remotesFolder: Folder? = nil
local kioskEvent: RemoteEvent? = nil
local started = false

local lastBuy: { [number]: number } = {}
local lastSell: { [number]: number } = {}
local stats = { eggsBought = 0, petsSold = 0, coinsSpent = 0, coinsPaid = 0 }

local BUY_COOLDOWN = 0.35   -- сек между покупками яиц одним игроком
local SELL_COOLDOWN = 0.25  -- сек между продажами одним игроком
local LAB_RU = { Money = "Банк", Research = "Лаборатория", Upgrade = "Башня ДНК" }
local FACTORIES = { "Money", "Research", "Upgrade" }

-- ═══════════════════════════════════════════════════════════════
--  ВСПОМОГАТЕЛЬНОЕ
-- ═══════════════════════════════════════════════════════════════

local function fmt(n: number): string
	local out = tostring(math.floor(tonumber(n) or 0))
	while true do
		local new = out:gsub("^(%d+)(%d%d%d)", "%1 %2")
		if new == out then break end
		out = new
	end
	return out
end

-- Уведомление клиенту (toast): { ok, kind = "egg"|"sell", text, rarity = "Epic"|nil }
local function notify(player: Player, ok: boolean, kind: string, text: string, rarity: string?)
	if kioskEvent and player and player.Parent then
		kioskEvent:FireClient(player, "toast", { ok = ok, kind = kind, text = text, rarity = rarity })
	end
end

-- ═══════════════════════════════════════════════════════════════
--  ЯЙЦА: ШАНСЫ И ЦЕНА
-- ═══════════════════════════════════════════════════════════════

-- Случайная ступень по весам яйца (порядок обхода — RarityOrder, чтобы
-- результат был воспроизводимым при одном и том же Random).
local function rollEggRarity(odds: any): string?
	if type(odds) ~= "table" then return nil end
	local total = 0
	for _, w in odds do
		if type(w) == "number" and w > 0 then total += w end
	end
	if total <= 0 then return nil end
	local x = rng:NextNumber() * total
	local lastId = nil
	local order = CFG.RarityOrder or {}
	for _, id in ipairs(order) do
		local w = odds[id]
		if type(w) == "number" and w > 0 then
			lastId = id
			x -= w
			if x <= 0 then return id end
		end
	end
	return lastId
end

-- Публичный API (тесты): ступень из яйца index по его odds.
function KioskService.RollEggRarity(index: number): string?
	local egg = EGGS[index]
	return rollEggRarity(type(egg) == "table" and egg.odds or nil)
end

-- Цена продажи питомца в монетах: CoinsPerPct × Pct (без бонуса исследований).
function KioskService.GetSellPrice(pet: any): number
	if type(pet) ~= "table" then return 0 end
	local sale = CFG.Sale or {}
	local pct = PetService.GetPetProductivity(pet, 0)
	local price = math.floor((sale.CoinsPerPct or 6) * pct + 0.5)
	return math.max(math.floor(sale.MinPrice or 0), price)
end

-- ═══════════════════════════════════════════════════════════════
--  ПОКУПКА ЯЙЦА
-- ═══════════════════════════════════════════════════════════════

-- Купить яйцо index (1..4) в палатке «ПОКУПКА ЯИЦ».
-- Возвращает (pet, nil) или (nil, reason). Все побочные эффекты — на сервере.
function KioskService.BuyEgg(player: Player, index: number): (any?, string?)
	if not player or not player.Parent then return nil, "no_player" end
	local egg = EGGS[index]
	if type(egg) ~= "table" then return nil, "bad_egg" end
	if not PetService.isInitialized(player) then
		notify(player, false, "egg", "Данные ещё загружаются — попробуйте через секунду.")
		return nil, "not_ready"
	end
	local now = os.clock()
	if lastBuy[player.UserId] and now - lastBuy[player.UserId] < BUY_COOLDOWN then
		return nil, "too_fast"
	end
	lastBuy[player.UserId] = now

	-- Сначала свободное место: без него монеты не списываем.
	local factory, slot = PetService.FindFreeSlot(player)
	if not factory or not slot then
		notify(player, false, "egg", "Нет свободного места! Откройте место в цехе (кристалл у слота).")
		return nil, "no_free_slot"
	end
	local price = math.floor(tonumber(egg.price) or 0)
	local coins = VaultService.getCoins(player)
	if coins < price then
		notify(player, false, "egg", string.format("Не хватает монет: нужно %s $, у вас %s $.", fmt(price), fmt(coins)))
		return nil, "not_enough_coins"
	end
	if not VaultService.spendCoins(player, price) then
		notify(player, false, "egg", "Не хватает монет!")
		return nil, "not_enough_coins"
	end

	local rarity = rollEggRarity(egg.odds) or "Common"
	local pool = CFG.Patrons or {}
	local patron = pool[rng:NextInteger(1, #pool)]
	local pet, why = PetService.PlacePet(player, factory, slot, { sp = patron.id, r = rarity, lvl = 1 })
	if not pet then
		VaultService.addCoins(player, price) -- возврат: питомец не создан
		notify(player, false, "egg", "Не удалось открыть яйцо — монеты возвращены.")
		return nil, why or "place_failed"
	end

	stats.eggsBought += 1
	stats.coinsSpent += price
	local title = PetService.GetPetTitle(pet)
	local pct = PetService.GetPetProductivity(pet, PetService.GetResearchBonus(player))
	local rar = CFG.Rarities[pet.r]
	notify(player, true, "egg", string.format("Яйцо «%s»: %s — «%s» · %d%%!\n%s, место %d",
		egg.name, pet.name, title, math.floor(pct + 0.5), LAB_RU[factory] or factory, slot), pet.r)
	print(string.format("[KioskService] %s купил яйцо «%s» за %s $ → %s «%s» [%s] (%s, место %d)",
		player.Name, egg.name, fmt(price), pet.name, title, pet.r, factory, slot))
	return pet, nil
end

-- ═══════════════════════════════════════════════════════════════
--  ПРОДАЖА ПИТОМЦА
-- ═══════════════════════════════════════════════════════════════

-- Продать питомца из слота factory/slot за монеты. Возвращает (ok, reason, price).
function KioskService.SellPet(player: Player, factory: any, slot: any): (boolean, string, number)
	if not player or not player.Parent then return false, "no_player", 0 end
	if not PetService.isInitialized(player) then
		notify(player, false, "sell", "Данные ещё загружаются — попробуйте через секунду.")
		return false, "not_ready", 0
	end
	if factory ~= "Money" and factory ~= "Research" and factory ~= "Upgrade" then return false, "bad_factory", 0 end
	if type(slot) ~= "number" or slot % 1 ~= 0 or slot < 1 or slot > S.Count then return false, "bad_slot", 0 end
	local now = os.clock()
	if lastSell[player.UserId] and now - lastSell[player.UserId] < SELL_COOLDOWN then
		return false, "too_fast", 0
	end
	lastSell[player.UserId] = now

	local pet = PetService.GetPet(player, factory, slot)
	if not pet then
		notify(player, false, "sell", "В этом месте уже нет питомца.")
		return false, "empty", 0
	end
	local price = KioskService.GetSellPrice(pet)
	local removed, why = PetService.RemovePet(player, factory, slot)
	if not removed then
		notify(player, false, "sell", "Не удалось продать питомца.")
		return false, why or "empty", 0
	end
	VaultService.addCoins(player, price)
	stats.petsSold += 1
	stats.coinsPaid += price
	local title = PetService.GetPetTitle(removed)
	notify(player, true, "sell", string.format("Продан %s «%s» → +%s $", title, tostring(removed.name), fmt(price)), removed.r)
	print(string.format("[KioskService] %s продал %s «%s» [%s] за %s $", player.Name,
		tostring(removed.name), title, tostring(removed.r), fmt(price)))
	return true, "ok", price
end

-- Витрина продажи для клиента/тестов: список питомцев игрока с ценами.
function KioskService.GetSellList(player: Player): { any }
	local out = {}
	for _, f in ipairs(FACTORIES) do
		for slot = 1, S.Count do
			local pet = PetService.GetPet(player, f, slot)
			if pet then
				table.insert(out, { factory = f, slot = slot, pet = pet, price = KioskService.GetSellPrice(pet) })
			end
		end
	end
	return out
end

-- ═══════════════════════════════════════════════════════════════
--  ПРОМПТЫ КИОСКА
-- ═══════════════════════════════════════════════════════════════

local function addPrompt(part: BasePart, name: string, actionText: string, objectText: string,
	hold: number, onTriggered: (Player) -> ())
	local old = part:FindFirstChild(name)
	if old then old:Destroy() end
	local pr = Instance.new("ProximityPrompt")
	pr.Name = name
	pr.ActionText = actionText
	pr.ObjectText = objectText
	pr.KeyboardKeyCode = Enum.KeyCode.E
	pr.HoldDuration = hold
	pr.MaxActivationDistance = 9
	pr.RequiresLineOfSight = false
	pr.Parent = part
	pr.Triggered:Connect(onTriggered)
	return pr
end

local function findTent(hub: Instance?, name: string): Instance?
	if not hub then return nil end
	local direct = hub:FindFirstChild(name)
	if direct then return direct end
	return hub:FindFirstChild(name, true)
end

-- ═══════════════════════════════════════════════════════════════
--  СОБЫТИЯ КЛИЕНТА (только продажа: factory/slot проверяет сервер)
-- ═══════════════════════════════════════════════════════════════

local function onKioskEvent(player: Player, action: any, a: any, b: any)
	if action == "sell" then
		KioskService.SellPet(player, a, b)
	end
end

function KioskService.start(mapFolder: Instance?)
	if started then return end
	started = true

	remotesFolder = ReplicatedStorage:FindFirstChild("PetFactoryRemotes")
	if not remotesFolder then
		remotesFolder = Instance.new("Folder")
		remotesFolder.Name = "PetFactoryRemotes"
		remotesFolder.Parent = ReplicatedStorage
	end
	local ev = remotesFolder:FindFirstChild("KioskEvent")
	if not ev then
		ev = Instance.new("RemoteEvent")
		ev.Name = "KioskEvent"
		ev.Parent = remotesFolder
	end
	kioskEvent = ev :: RemoteEvent
	kioskEvent.OnServerEvent:Connect(onKioskEvent)
	Players.PlayerRemoving:Connect(function(player: Player)
		lastBuy[player.UserId] = nil
		lastSell[player.UserId] = nil
	end)

	local hub = mapFolder and mapFolder:FindFirstChild("Hub") or nil
	local eggTent = findTent(hub, "Tent_Eggs")
	local petTent = findTent(hub, "Tent_Pets")

	-- 1) Яйца: промпт на каждом яйце-витрине EggBuy_01…04.
	local eggPrompts = 0
	if eggTent then
		for i, egg in ipairs(EGGS) do
			local part = eggTent:FindFirstChild(string.format("EggBuy_%02d", i), true)
			if part and part:IsA("BasePart") then
				part:SetAttribute("EggIndex", i)
				part:SetAttribute("EggId", egg.id)
				addPrompt(part, "BuyPrompt", "Купить яйцо",
					string.format("%s · %s $", egg.name, fmt(egg.price)), 0.35,
					function(player: Player)
						KioskService.BuyEgg(player, i)
					end)
				eggPrompts += 1
			end
		end
	end

	-- 2) Скупка: промпт на кассе PetSellPoint → клиенту владельца openSell.
	local sellPromptOk = false
	if petTent then
		local point = petTent:FindFirstChild("PetSellPoint", true)
		if point and point:IsA("BasePart") then
			addPrompt(point, "SellPrompt", "Продать питомца", "Скупка питомцев", 0.2,
				function(player: Player)
					if kioskEvent and player and player.Parent then
						kioskEvent:FireClient(player, "openSell", {})
					end
				end)
			sellPromptOk = true
		end
	end

	print(string.format("[KioskService] %s: яиц %d (промптов %d) · скупка питомцев %s · цена продажи %d монет за 1%% — OK",
		CFG.Version, #EGGS, eggPrompts, sellPromptOk and "подключена" or "НЕТ", (CFG.Sale and CFG.Sale.CoinsPerPct) or 6))
	if eggPrompts < #EGGS then
		warn(string.format("[KioskService] промптов яиц %d из %d — проверьте EggBuy_XX в Tent_Eggs", eggPrompts, #EGGS))
	end
end

function KioskService.isStarted(): boolean
	return started
end

function KioskService.GetStats(): any
	return { eggsBought = stats.eggsBought, petsSold = stats.petsSold, coinsSpent = stats.coinsSpent, coinsPaid = stats.coinsPaid }
end

function KioskService.GetEgg(index: number): any?
	return EGGS[index]
end

return KioskService
