--!nonstrict
--[[
	KioskService v8.27 «Киоск: меню яиц, вылупление и скупка питомцев» (11-й скрипт)
	Путь: ServerScriptService/KioskService  (ModuleScript)
	Запуск из ServerMain (Script) ПОСЛЕ PetService.start и SlotService.start:
		local KioskService = require(ServerScriptService.KioskService)
		KioskService.start(Map)

	Что делает
	---------
	1) Палатка «ПОКУПКА ЯИЦ» (запад, Tent_Eggs): когда игрок подходит к
	   прилавку, клиент (MapClientFX) сам открывает меню киоска (точка
	   EggMenuPoint). В меню — пять яиц по ступеням (Обычное → Common,
	   Редкое → Rare, Премиум → Epic, Легендарное → Legendary, VIP → Mythical)
	   с ценами из MapConfig.Thresholds.Eggs. Кнопка «Купить» шлёт
	   KioskEvent:FireServer("buyEgg", index): сервер проверяет игрока и
	   монеты, списывает цену (VaultService.spendCoins) и кладёт яйцо в запас
	   игрока (PetService.AddEgg → pets.eggs[rarity], сохраняется и
	   публикуется в JSON-ростере). Меню показывает купленные яйца —
	   кнопка «Открыть» шлёт "openEgg", index.
	2) Открытие яйца (KioskService.OpenEgg): яйцо ступени egg.rarity даёт
	   питомца РОВНО этой ступени, вид — случайный из 8 покровителей (1/8),
	   уровень 1 (PetService.PlacePet c r = egg.rarity). Нужны яйцо в запасе
	   и свободное открытое место (FindFreeSlot: цех, где меньше питомцев);
	   если места нет — яйцо остаётся в запасе, клиенту уходит toast. При
	   успехе клиенту шлётся KioskEvent("hatched", payload) — меню показывает
	   анимацию «яйцо трескается → вылупился питомец», а сам питомец
	   появляется на паде слота (клиентский рендер PetService.Publish).
	3) Палатка «ПРОДАЖА ПИТОМЦЕВ» (восток, Tent_Pets): на кассе скупки
	   (PetSellPoint) — ProximityPrompt «Продать питомца» → сервер шлёт
	   KioskEvent("openSell") → клиент открывает витрину; кнопка «Продать»
	   шлёт KioskEvent:FireServer("sell", factory, slot). Сервер проверяет
	   ростера, снимает питомца (PetService.RemovePet) и начисляет монеты
	   (VaultService.addCoins). Цена = Pets.Sale.CoinsPerPct × Pct (%) без
	   бонуса исследований, не ниже MinPrice.
	4) Безопасность: все проверки, списания и начисления — только на сервере;
	   клиент присылает лишь индекс яйца или factory/slot; частота действий
	   ограничена (buy 0.35 с, open 0.5 с, sell 0.25 с).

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
local lastOpen: { [number]: number } = {}
local lastSell: { [number]: number } = {}
local stats = { eggsBought = 0, eggsOpened = 0, petsSold = 0, coinsSpent = 0, coinsPaid = 0 }

local BUY_COOLDOWN = 0.35   -- сек между покупками яиц одним игроком
local OPEN_COOLDOWN = 0.5   -- сек между открытиями яиц одним игроком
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

-- Уведомление клиенту (toast): { ok, kind = "egg"|"open"|"sell", text, rarity = "Epic"|nil }
local function notify(player: Player, ok: boolean, kind: string, text: string, rarity: string?)
	if kioskEvent and player and player.Parent then
		kioskEvent:FireClient(player, "toast", { ok = ok, kind = kind, text = text, rarity = rarity })
	end
end

local function getEgg(index: any): any?
	if type(index) ~= "number" or index % 1 ~= 0 then return nil end
	local egg = EGGS[index]
	if type(egg) ~= "table" then return nil end
	return egg
end

-- ═══════════════════════════════════════════════════════════════
--  ЦЕНА ПРОДАЖИ ПИТОМЦА
-- ═══════════════════════════════════════════════════════════════

-- Цена продажи питомца в монетах: CoinsPerPct × Pct (без бонуса исследований).
function KioskService.GetSellPrice(pet: any): number
	if type(pet) ~= "table" then return 0 end
	local sale = CFG.Sale or {}
	local pct = PetService.GetPetProductivity(pet, 0)
	local price = math.floor((sale.CoinsPerPct or 6) * pct + 0.5)
	return math.max(math.floor(sale.MinPrice or 0), price)
end

-- ═══════════════════════════════════════════════════════════════
--  ПОКУПКА ЯЙЦА (в запас, без вылупления)
-- ═══════════════════════════════════════════════════════════════

-- Купить яйцо index (1..5) в меню киоска «ПОКУПКА ЯИЦ».
-- Монеты списываются, яйцо ступени egg.rarity кладётся в запас игрока
-- (открывается отдельно — KioskService.OpenEgg). Возвращает (egg, nil) или (nil, reason).
function KioskService.BuyEgg(player: Player, index: number): (any?, string?)
	if not player or not player.Parent then return nil, "no_player" end
	local egg = getEgg(index)
	if not egg then return nil, "bad_egg" end
	if not PetService.isInitialized(player) then
		notify(player, false, "egg", "Данные ещё загружаются — попробуйте через секунду.")
		return nil, "not_ready"
	end
	local now = os.clock()
	if lastBuy[player.UserId] and now - lastBuy[player.UserId] < BUY_COOLDOWN then
		return nil, "too_fast"
	end
	lastBuy[player.UserId] = now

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
	local have = PetService.AddEgg(player, egg.rarity, 1)
	if have <= 0 then
		VaultService.addCoins(player, price) -- возврат: яйцо не записалось
		notify(player, false, "egg", "Не удалось купить яйцо — монеты возвращены.")
		return nil, "add_failed"
	end

	stats.eggsBought += 1
	stats.coinsSpent += price
	notify(player, true, "egg", string.format("Куплено яйцо «%s» (%s)!\nОткройте его в разделе «Ваши яйца» — там вылупится питомец.", egg.name, egg.rarity), egg.rarity)
	print(string.format("[KioskService] %s купил яйцо «%s» [%s] за %s $ (в запасе: %d)",
		player.Name, egg.name, egg.rarity, fmt(price), have))
	return egg, nil
end

-- ═══════════════════════════════════════════════════════════════
--  ОТКРЫТИЕ ЯЙЦА (вылупление питомца той же редкости)
-- ═══════════════════════════════════════════════════════════════

-- Открыть купленное яйцо index (1..5): яйцо ступени egg.rarity даёт питомца
-- РОВНО этой ступени (вид — случайный из 8 покровителей, 1/8, уровень 1).
-- Возвращает (pet, nil) или (nil, reason). Клиенту шлётся "hatched".
function KioskService.OpenEgg(player: Player, index: number): (any?, string?)
	if not player or not player.Parent then return nil, "no_player" end
	local egg = getEgg(index)
	if not egg then return nil, "bad_egg" end
	if not PetService.isInitialized(player) then
		notify(player, false, "open", "Данные ещё загружаются — попробуйте через секунду.")
		return nil, "not_ready"
	end
	local now = os.clock()
	if lastOpen[player.UserId] and now - lastOpen[player.UserId] < OPEN_COOLDOWN then
		return nil, "too_fast"
	end
	lastOpen[player.UserId] = now

	if PetService.GetEggCount(player, egg.rarity) <= 0 then
		notify(player, false, "open", string.format("Яйца «%s» нет в запасе — сначала купите его.", egg.name))
		return nil, "no_egg"
	end
	-- Сначала свободное место: без него яйцо не тратим.
	local factory, slot = PetService.FindFreeSlot(player)
	if not factory or not slot then
		notify(player, false, "open", "Нет свободного места! Откройте место в цехе (кристалл у слота), яйцо осталось в запасе.")
		return nil, "no_free_slot"
	end
	if not PetService.TakeEgg(player, egg.rarity) then
		notify(player, false, "open", "Яйцо не найдено в запасе.")
		return nil, "no_egg"
	end

	local rarity = egg.rarity
	local pool = CFG.Patrons or {}
	local patron = pool[rng:NextInteger(1, #pool)]
	local pet, why = PetService.PlacePet(player, factory, slot, { sp = patron.id, r = rarity, lvl = 1 })
	if not pet then
		PetService.AddEgg(player, rarity, 1) -- возврат яйца: питомец не создан
		notify(player, false, "open", "Не удалось открыть яйцо — оно возвращено в запас.")
		return nil, why or "place_failed"
	end

	stats.eggsOpened += 1
	local title = PetService.GetPetTitle(pet)
	local pct = PetService.GetPetProductivity(pet, PetService.GetResearchBonus(player))
	local wholePct = math.floor(pct + 0.5)
	if kioskEvent and player.Parent then
		kioskEvent:FireClient(player, "hatched", {
			rarity = rarity, eggName = egg.name, eggId = egg.id,
			pet = { name = pet.name, sp = pet.sp, r = pet.r, lvl = pet.lvl, title = title, pct = wholePct },
			factory = factory, slot = slot, factoryRu = LAB_RU[factory] or factory,
		})
	end
	print(string.format("[KioskService] %s открыл яйцо «%s» → %s «%s» [%s] %d%% (%s, место %d)",
		player.Name, egg.name, pet.name, title, rarity, wholePct, factory, slot))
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
--  ПРОМПТ СКУПКИ И СОБЫТИЯ КЛИЕНТА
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

-- События клиента: buyEgg (индекс яйца), openEgg (индекс яйца), sell (factory, slot).
-- Всё остальное проверяет сервер; покупка яйца идёт только отсюда (меню у прилавка).
local function onKioskEvent(player: Player, action: any, a: any, b: any)
	if action == "buyEgg" then
		KioskService.BuyEgg(player, a)
	elseif action == "openEgg" then
		KioskService.OpenEgg(player, a)
	elseif action == "sell" then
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
		lastOpen[player.UserId] = nil
		lastSell[player.UserId] = nil
	end)

	local hub = mapFolder and mapFolder:FindFirstChild("Hub") or nil
	local eggTent = findTent(hub, "Tent_Eggs")
	local petTent = findTent(hub, "Tent_Pets")

	-- 1) Яйца: помечаем витрины EggBuy_01…NN (EggIndex/EggId) — меню у прилавка
	-- клиент открывает сам по близости к EggMenuPoint, промпты на яйцах не нужны.
	local eggParts = 0
	if eggTent then
		for i, egg in ipairs(EGGS) do
			local part = eggTent:FindFirstChild(string.format("EggBuy_%02d", i), true)
			if part and part:IsA("BasePart") then
				part:SetAttribute("EggIndex", i)
				part:SetAttribute("EggId", egg.id)
				part:SetAttribute("EggRarity", egg.rarity)
				eggParts += 1
			end
		end
	end
	local menuPoint = eggTent and eggTent:FindFirstChild("EggMenuPoint", true) or nil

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

	print(string.format("[KioskService] %s: яиц %d (витрин %d, меню у прилавка %s) · скупка питомцев %s · цена продажи %s монет за 1%% — OK",
		CFG.Version, #EGGS, eggParts, menuPoint and "подключено" or "НЕТ",
		sellPromptOk and "подключена" or "НЕТ", tostring((CFG.Sale and CFG.Sale.CoinsPerPct) or 6)))
	if eggParts < #EGGS then
		warn(string.format("[KioskService] витрин яиц %d из %d — проверьте EggBuy_XX в Tent_Eggs", eggParts, #EGGS))
	end
end

function KioskService.isStarted(): boolean
	return started
end

function KioskService.GetStats(): any
	return { eggsBought = stats.eggsBought, eggsOpened = stats.eggsOpened, petsSold = stats.petsSold,
		coinsSpent = stats.coinsSpent, coinsPaid = stats.coinsPaid }
end

function KioskService.GetEgg(index: number): any?
	return EGGS[index]
end

return KioskService
