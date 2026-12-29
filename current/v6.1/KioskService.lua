--!nonstrict
--[[
	KioskService v8.28 «Киоск, инвентарь, руки и вылупление» (11-й скрипт)
	Путь: ServerScriptService/KioskService  (ModuleScript)
	Запуск из ServerMain (Script) ПОСЛЕ PetService.start и SlotService.start:
		local KioskService = require(ServerScriptService.KioskService)
		KioskService.start(Map)

	Что делает
	---------
	1) Палатка «ПОКУПКА ЯИЦ» (запад, Tent_Eggs). Клиент (MapClientFX) сам
	   открывает меню у прилавка (EggMenuPoint). «Купить» → KioskEvent
	   ("buyEgg", index): списание монет (VaultService.spendCoins), яйцо
	   ступени egg.rarity кладётся в инвентарь (PetService.AddEgg → pets.eggs).
	2) Инвентарь и руки (v8.28):
	     "takeEgg"  → KioskService.TakeEgg: яйцо из инвентаря в руки
	                  (PetService.TakeEggToHand → pets.held = {kind="egg"}).
	     "openEgg"  → KioskService.OpenEgg: ЛКМ в руках с яйцом — яйцо
	                  открывается: питомец РОВНО ступени яйца (вид 1/8, ур. 1)
	                  появляется в инвентаре (PetService.HatchHeldEgg → pets.bag),
	                  клиенту шлётся "hatched" (анимация трескания скорлупы).
	     "takePet"  → KioskService.TakePet: питомец из инвентаря в руки
	                  (PetService.TakePetToHand). В руках — один предмет:
	                  прежний возвращается в инвентарь.
	     "putBack"  → KioskService.PutBack: убрать предмет из рук.
"unplacePet" (factory, slot) → KioskService.UnplacePet: снять питомца с места
(в т.ч. из реактора ДНК) в инвентарь — кнопка «Забрать» в окне Башни ДНК.
	   Автоматической установки питомцев нет.
	3) Установка питомца из рук: на паде каждого места (SlotPad) в
	   KioskService.start создаётся ProximityPrompt «PlacePrompt» (по умолчанию
	   Enabled = false; клиент включает его локально, только когда в руках
	   питомец и место открыто и пусто). E → KioskService.PlaceHeld →
	   PetService.PlaceHeld: питомец переезжает из рук в слот и сразу начинает
	   приносить валюту своего цеха (Money — монеты, Research — знания,
	   Upgrade — ДНК). Без питомца в руках — подсказка-тост.
	4) Палатка «ПРОДАЖА ПИТОМЦЕВ» (восток, Tent_Pets): на кассе скупки
	   (PetSellPoint) — ProximityPrompt «Продать питомца» → "openSell" →
	   витрина KioskSellGui; «Продать» → "sell": PetService.RemovePet +
	   VaultService.addCoins; цена = Pets.Sale.CoinsPerPct × Pct (%) без бонуса
	   исследований, не ниже MinPrice.
	5) Безопасность: все проверки, списания, начисления и перемещения — только
	   на сервере; клиент присылает лишь индекс яйца, id питомца или factory/slot;
	   частота действий ограничена (buy 0.35 с, take 0.25 с, open 0.5 с, sell 0.25 с).

	Зависимости: PetService, VaultService, ReplicatedStorage/Shared/MapConfig.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local MarketplaceService = game:GetService("MarketplaceService")

local MapConfig = require(ReplicatedStorage.Shared.MapConfig)
local PetService = require(script.Parent.PetService)
local VaultService = require(script.Parent.VaultService)
local ResearchService = require(script.Parent.ResearchService)
local PlotService = require(script.Parent.PlotService)

local CFG = MapConfig.Pets
local EGGS = MapConfig.Thresholds.Eggs or {}
local S = MapConfig.Slots
local SEASON = MapConfig.Season or {} -- v8.34: сезонное яйцо (индекс #EGGS + 1)
local SEASON_KEY = "Season1"

local KioskService = {}

local rng = Random.new()
local remotesFolder: Folder? = nil
local kioskEvent: RemoteEvent? = nil
local started = false

local lastBuy: { [number]: number } = {}
local lastTake: { [number]: number } = {}
local lastOpen: { [number]: number } = {}
local lastSell: { [number]: number } = {}
local lastUnplace: { [number]: number } = {}
local lastEvolve: { [number]: number } = {}   -- v8.33: уровень/эволюция за ДНК
local lastBoost: { [number]: number } = {}    -- v8.33: покупки в магазине улучшений
local lastTradeAction: { [number]: number } = {}
local trades: { [string]: any } = {}          -- v8.33: сессии обмена питомцами
local invites: { [number]: any } = {}         -- v8.33: приглашения на обмен (targetUserId → { from, at })
local lastQuest: { [number]: number } = {}     -- v8.34: награды за задания
local lastCompanion: { [number]: number } = {} -- v8.34: выбор спутника
local lastSkin: { [number]: number } = {}      -- v8.34: смена скина цехов
local lastWeapon: { [number]: number } = {}    -- v8.36: покупка/выбор игрушечного оружия
local combat: { [number]: any } = {}           -- v8.36: бой — HP, нокаут, ловушки-кожуры
local companionFrac: { [number]: number } = {} -- v8.34: накопитель секунд до «пылинки»
local stats = { eggsBought = 0, eggsOpened = 0, petsPlaced = 0, petsUnplaced = 0, petsSold = 0, coinsSpent = 0, coinsPaid = 0,
	questsClaimed = 0, pixies = 0, companions = 0, weaponsBought = 0, hits = 0, kos = 0, traps = 0 }

local BUY_COOLDOWN = 0.35   -- сек между покупками яиц одним игроком
local TAKE_COOLDOWN = 0.25  -- сек между «Взять»/«Убрать»
local OPEN_COOLDOWN = 0.5   -- сек между открытиями яиц одним игроком
local SELL_COOLDOWN = 0.25  -- сек между продажами одним игроком
local UNPLACE_COOLDOWN = 0.25 -- сек между снятием питомцев с мест
local EVOLVE_COOLDOWN = 0.25 -- v8.33: сек между уровнем/эволюцией питомца
local BOOST_COOLDOWN = 0.30  -- v8.33: сек между покупками в магазине
local TRADE_RANGE = 45       -- v8.33: студов между игроками для обмена
local TRADE_NEARBY = 60      -- v8.33: кого показывать в списке «рядом» на бирже
local INVITE_TTL = 30        -- v8.33: секунд живёт приглашение на обмен
local QUEST_COOLDOWN = 0.30   -- v8.34: сек между получением наград заданий
local COMPANION_COOLDOWN = 0.25
local SKIN_COOLDOWN = 0.25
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

-- Уведомление клиенту (toast): { ok, kind = "egg"|"open"|"place"|"sell", text, rarity = "Epic"|nil }
local function notify(player: Player, ok: boolean, kind: string, text: string, rarity: string?)
	if kioskEvent and player and player.Parent then
		kioskEvent:FireClient(player, "toast", { ok = ok, kind = kind, text = text, rarity = rarity })
	end
end

-- v8.34: сезон активен? (true, дней до конца) — окно Start … Start + Days×86400 (UTC).
local function seasonWindow(): (boolean, number)
	local startT = tonumber(SEASON.Start) or 0
	local days = tonumber(SEASON.Days) or 0
	local now = os.time()
	if startT <= 0 or days <= 0 then return false, 0 end
	local ends = startT + days * 86400
	if now < startT or now >= ends then return false, 0 end
	return true, math.max(0, math.ceil((ends - now) / 86400))
end

-- Сезонное яйцо (индекс #EGGS + 1). v8.35: таблица есть всегда, пока в конфиге
-- задан сезон; active = сезон идёт (только тогда яйцо продаётся). Купленные яйца
-- (pets.eggs["Season1"]) можно взять и открыть и после окончания сезона.
local function seasonEgg(): any?
	local active, leftDays = seasonWindow()
	local ends = (tonumber(SEASON.Start) or 0) + (tonumber(SEASON.Days) or 0) * 86400
	return {
		id = SEASON_KEY, name = SEASON.EggName or "Сезонное яйцо", rarity = SEASON_KEY,
		price = tonumber(SEASON.Price) or 75000, color = SEASON.Color,
		desc = SEASON.EggDesc or "лимитированный питомец сезона",
		season = true, active = active, seasonNumber = math.floor(tonumber(SEASON.Number) or 1), leftDays = leftDays,
		monthDay = ends > 0 and os.date("!%d.%m", ends) or "",
	}
end

local function getEgg(index: any): any?
	if type(index) ~= "number" or index % 1 ~= 0 then return nil end
	if index >= 1 and index <= #EGGS then
		local egg = EGGS[index]
		if type(egg) ~= "table" then return nil end
		return egg
	end
	if index == #EGGS + 1 and (tonumber(SEASON.Number) or 0) > 0 then return seasonEgg() end
	return nil
end

local function findEggByRarity(rarity: any): any?
	if rarity == SEASON_KEY then
		return seasonEgg()
	end
	for _, egg in ipairs(EGGS) do
		if egg.rarity == rarity then return egg end
	end
	return nil
end

local function tooFast(tbl: { [number]: number }, player: Player, cd: number): boolean
	local now = os.clock()
	if tbl[player.UserId] and now - tbl[player.UserId] < cd then return true end
	tbl[player.UserId] = now
	return false
end

-- Прибавка к доходу в секунду от цеха (для тоста после установки питомца).
local function incomeRateText(player: Player, factory: string): string
	if factory == "Money" then
		return string.format("+%.1f монет/с", PetService.GetCoinsPerSec(player))
	elseif factory == "Research" then
		return string.format("+%.2f знаний/с", PetService.GetResearchPerSec(player))
	end
	return string.format("+%.2f ДНК/с", PetService.GetDnaPerSec(player))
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
--  ПОКУПКА ЯЙЦА (в инвентарь)
-- ═══════════════════════════════════════════════════════════════

-- Купить яйцо index (1..5) в меню киоска «ПОКУПКА ЯИЦ».
-- Монеты списываются, яйцо ступени egg.rarity кладётся в инвентарь.
-- Возвращает (egg, nil) или (nil, reason).
function KioskService.BuyEgg(player: Player, index: number): (any?, string?)
	if not player or not player.Parent then return nil, "no_player" end
	local egg = getEgg(index)
	if egg and egg.season and not egg.active then
		notify(player, false, "egg", string.format("Сезон %d уже завершён — сезонное яйцо больше не продаётся. Оставшиеся яйца можно открыть в инвентаре.", egg.seasonNumber or 1))
		return nil, "season_over"
	end
	if not egg then return nil, "bad_egg" end
	if not PetService.isInitialized(player) then
		notify(player, false, "egg", "Данные ещё загружаются — попробуйте через секунду.")
		return nil, "not_ready"
	end
	if tooFast(lastBuy, player, BUY_COOLDOWN) then return nil, "too_fast" end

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
	if egg.season then
		notify(player, true, "egg", string.format("Куплено «%s» (сезон %d, осталось %d дн.)!\nОно в инвентаре: возьмите его и нажмите ЛКМ, чтобы открыть.", egg.name, egg.seasonNumber or 1, egg.leftDays or 0), "Legendary")
		print(string.format("[KioskService] %s купил сезонное яйцо «%s» за %s $ (в инвентаре: %d)", player.Name, egg.name, fmt(price), have))
	else
		notify(player, true, "egg", string.format("Куплено яйцо «%s» (%s)!\nОно в инвентаре: возьмите его и нажмите ЛКМ, чтобы открыть.", egg.name, egg.rarity), egg.rarity)
		print(string.format("[KioskService] %s купил яйцо «%s» [%s] за %s $ (в инвентаре: %d)",
			player.Name, egg.name, egg.rarity, fmt(price), have))
	end
	return egg, nil
end

-- ═══════════════════════════════════════════════════════════════
--  ИНВЕНТАРЬ И РУКИ
-- ═══════════════════════════════════════════════════════════════

-- Взять яйцо index (1..5) из инвентаря в руки. Возвращает (ok, reason).
function KioskService.TakeEgg(player: Player, index: number): (boolean, string)
	if not player or not player.Parent then return false, "no_player" end
	local egg = getEgg(index)
	if not egg then return false, "bad_egg" end
	if not PetService.isInitialized(player) then
		notify(player, false, "egg", "Данные ещё загружаются — попробуйте через секунду.")
		return false, "not_ready"
	end
	if tooFast(lastTake, player, TAKE_COOLDOWN) then return false, "too_fast" end
	local ok, why = PetService.TakeEggToHand(player, egg.rarity)
	if not ok then
		if why == "no_egg" then
			notify(player, false, "egg", string.format("Яйца «%s» нет в инвентаре — сначала купите его.", egg.name))
		else
			notify(player, false, "egg", "Не удалось взять яйцо.")
		end
		return false, why or "no_egg"
	end
	notify(player, true, "egg", string.format("Яйцо «%s» в руках!\nНажмите ЛКМ, чтобы открыть его.", egg.name), egg.rarity)
	return true, "ok"
end

-- Взять питомца из инвентаря в руки (petId — id из bag). Возвращает (ok, reason).
function KioskService.TakePet(player: Player, petId: any): (boolean, string)
	if not player or not player.Parent then return false, "no_player" end
	if not PetService.isInitialized(player) then
		notify(player, false, "place", "Данные ещё загружаются — попробуйте через секунду.")
		return false, "not_ready"
	end
	if tooFast(lastTake, player, TAKE_COOLDOWN) then return false, "too_fast" end
	local ok, why = PetService.TakePetToHand(player, petId)
	if not ok then
		notify(player, false, "place", "Этого питомца уже нет в инвентаре.")
		return false, why or "no_pet"
	end
	local held = PetService.GetHeld(player)
	local pet = type(held) == "table" and held.pet or nil
	if pet then
		notify(player, true, "place", string.format("В руках: %s [%s].\nПодойдите к свободному месту и нажмите E.", PetService.GetPetTitle(pet), tostring(pet.r)), pet.r)
	end
	return true, "ok"
end

-- Убрать предмет из рук обратно в инвентарь.
function KioskService.PutBack(player: Player): (boolean, string)
	if not player or not player.Parent then return false, "no_player" end
	if not PetService.isInitialized(player) then return false, "not_ready" end
	if tooFast(lastTake, player, TAKE_COOLDOWN) then return false, "too_fast" end
	local ok, why = PetService.PutBackHeld(player)
	if not ok then return false, why or "empty_hands" end
	notify(player, true, "egg", "Предмет возвращён в инвентарь.")
	return true, "ok"
end

-- ═══════════════════════════════════════════════════════════════
--  ОТКРЫТИЕ ЯЙЦА (ЛКМ в руках): питомец той же ступени → в инвентарь
-- ═══════════════════════════════════════════════════════════════

-- Открыть яйцо, которое сейчас в руках. Яйцо расходуется, в инвентарь
-- (bag) попадает питомец РОВНО ступени яйца, вид — случайный из 8 (1/8),
-- уровень 1. Клиенту шлётся "hatched" (анимация трескания скорлупы).
-- Возвращает (pet, nil) или (nil, reason).
function KioskService.OpenEgg(player: Player): (any?, string?)
	if not player or not player.Parent then return nil, "no_player" end
	if not PetService.isInitialized(player) then
		notify(player, false, "open", "Данные ещё загружаются — попробуйте через секунду.")
		return nil, "not_ready"
	end
	if tooFast(lastOpen, player, OPEN_COOLDOWN) then return nil, "too_fast" end

	local held = PetService.GetHeld(player)
	if type(held) ~= "table" or held.kind ~= "egg" then
		notify(player, false, "open", "В руках нет яйца: возьмите его в инвентаре (клавиша I → «Взять»).")
		return nil, "no_egg"
	end
	local egg = findEggByRarity(held.rarity)
	if not egg then
		PetService.PutBackHeld(player)
		return nil, "bad_egg"
	end

	local pool = CFG.Patrons or {}
	local patron = pool[rng:NextInteger(1, #pool)]
	local pet, rarityOrWhy = PetService.HatchHeldEgg(player, patron.id)
	if not pet then
		notify(player, false, "open", "Не удалось открыть яйцо — попробуйте ещё раз.")
		return nil, tostring(rarityOrWhy)
	end
	-- HatchHeldEgg уже сменил held → nil, положил питомца в bag, сохранил и опубликовал ростер.
	stats.eggsOpened += 1
	local title = PetService.GetPetTitle(pet)
	-- v8.35: % в карточке вылупления — как в инвентаре (с бонусом исследований и бустами)
	local pct = PetService.GetPetProductivity(pet, PetService.GetResearchBonus(player), PetService.GetBoostMult(player))
	local wholePct = math.floor(pct + 0.5)
	if kioskEvent and player.Parent then
		kioskEvent:FireClient(player, "hatched", {
			-- v8.45: eggRarity — вид самого яйца (напр. Season1), чтобы анимация
			-- открытия рисовала ту же модель яйца, что была в руках
			rarity = pet.r, eggRarity = egg.rarity, eggName = egg.name, eggId = egg.id,
			pet = { id = pet.id, sp = pet.sp, r = pet.r, lvl = pet.lvl, title = title, pct = wholePct, season = pet.season },
			bagCount = #PetService.GetBag(player),
		})
	end
	PetService.AddQuestProgress(player, "hatch", 1) -- v8.34: задание «Открой яйца»
	print(string.format("[KioskService] %s открыл яйцо «%s» → %s [%s]%s %d%% (в инвентарь, id %s)",
		player.Name, egg.name, title, pet.r, if pet.season then (" сезон " .. tostring(pet.season)) else "", wholePct, tostring(pet.id)))
	return pet, nil
end

-- ═══════════════════════════════════════════════════════════════
--  УСТАНОВКА ПИТОМЦА ИЗ РУК НА МЕСТО (E)
-- ═══════════════════════════════════════════════════════════════

-- Поставить питомца из рук на открытое свободное место factory/slot.
-- Возвращает (pet, "ok") или (nil, reason).
function KioskService.PlaceHeld(player: Player, factory: any, slot: any): (any?, string)
	if not player or not player.Parent then return nil, "no_player" end
	if not PetService.isInitialized(player) then
		notify(player, false, "place", "Данные ещё загружаются — попробуйте через секунду.")
		return nil, "not_ready"
	end
	local pet, why = PetService.PlaceHeld(player, factory, slot)
	if not pet then
		local msg = ({
			hold_pet = "Возьмите питомца в инвентаре (клавиша I → «Взять»), затем нажмите E у свободного места.",
			slot_locked = "Это место ещё не открыто — сначала купите его.",
			occupied = "Это место уже занято другим питомцем.",
			bad_slot = "Неверное место.",
			bad_factory = "Неверный цех.",
		})[why] or "Не удалось поставить питомца."
		notify(player, false, "place", msg)
		return nil, why or "failed"
	end
	stats.petsPlaced += 1
	PetService.AddQuestProgress(player, "place", 1) -- v8.34: задание «Поставь питомцев на места»
	local title = PetService.GetPetTitle(pet)
	local pct = PetService.GetPetProductivity(pet, PetService.GetResearchBonus(player))
	local reactorSlot = (MapConfig.Slots and MapConfig.Slots.ReactorSlot) or 11
	if factory == "Upgrade" and slot == reactorSlot then
		-- v8.42: питомец в реакторе не приносит ДНК сам — его улучшают рабочие на местах
		notify(player, true, "place", string.format("%s [%s] %d%% — в реакторе ДНК!\nЕго улучшают рабочие на остальных местах Башни ДНК: %s.\nE у реактора — уровень / эволюция / забрать.", title, tostring(pet.r), math.floor(pct + 0.5), incomeRateText(player, factory)), pet.r)
	else
		notify(player, true, "place", string.format("%s [%s] %d%% занял место: %s, %d.\nДоход цеха: %s!",
			title, tostring(pet.r), math.floor(pct + 0.5), LAB_RU[factory] or factory, slot, incomeRateText(player, factory)), pet.r)
	end
	print(string.format("[KioskService] %s поставил из рук: %s [%s] → %s, место %d (%s)",
		player.Name, title, tostring(pet.r), factory, slot, incomeRateText(player, factory)))
	return pet, "ok"
end

-- ═══════════════════════════════════════════════════════════════
--  СНЯТИЕ ПИТОМЦА С МЕСТА (v8.30): E на промпте «Снять питомца» → в инвентарь
-- ═══════════════════════════════════════════════════════════════

-- Снять питомца с места factory/slot обратно в инвентарь (сумку). Место
-- освобождается; питомец остаётся со своим именем, ступенью и уровнем и
-- сразу появляется в инвентаре и в быстром меню (1…0). Возвращает (pet, "ok").
function KioskService.UnplacePet(player: Player, factory: any, slot: any): (any?, string)
	if not player or not player.Parent then return nil, "no_player" end
	if not PetService.isInitialized(player) then
		notify(player, false, "place", "Данные ещё загружаются — попробуйте через секунду.")
		return nil, "not_ready"
	end
	if tooFast(lastUnplace, player, UNPLACE_COOLDOWN) then return nil, "too_fast" end
	local pet, why = PetService.UnplacePet(player, factory, slot)
	if not pet then
		local msg = ({
			empty = "На этом месте нет питомца.",
			bad_slot = "Неверное место.",
			bad_factory = "Неверный цех.",
		})[why] or "Не удалось снять питомца."
		notify(player, false, "place", msg)
		return nil, why or "failed"
	end
	stats.petsUnplaced += 1
	local title = PetService.GetPetTitle(pet)
	local held = PetService.GetHeld(player)
	local tail = "возвращён в инвентарь (клавиша I или быстрый слот 1…0)."
	if type(held) == "table" and held.kind == "pet" then
		tail = "возвращён в инвентарь; в руках остался прежний питомец."
	end
	notify(player, true, "place", string.format("%s [%s] снят с места (%s, %d) и %s",
		title, tostring(pet.r), LAB_RU[factory] or factory, slot, tail), pet.r)
	print(string.format("[KioskService] %s снял с места: %s [%s] ← %s, место %d (в инвентарь, id %s)",
		player.Name, title, tostring(pet.r), factory, slot, tostring(pet.id)))
	return pet, "ok"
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
	if tooFast(lastSell, player, SELL_COOLDOWN) then return false, "too_fast", 0 end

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
	PetService.AddQuestProgress(player, "sell", 1) -- v8.34: задание «Продай питомцев»
	local title = PetService.GetPetTitle(removed)
	notify(player, true, "sell", string.format("Продан %s [%s] → +%s $", title, tostring(removed.r), fmt(price)), removed.r)
	print(string.format("[KioskService] %s продал %s [%s] за %s $", player.Name,
		title, tostring(removed.r), fmt(price)))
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
--  v8.33: ЛАБОРАТОРИЯ ЭВОЛЮЦИИ (Башня ДНК): уровень и эволюция за ДНК
-- ═══════════════════════════════════════════════════════════════

local function costLine(cost: number, dna: number): string
	if cost <= 0 then return "максимум" end
	if dna < cost then return string.format("нужно %s ДНК (есть %s)", fmt(cost), fmt(dna)) end
	return string.format("%s ДНК", fmt(cost))
end

-- Повысить уровень питомца на месте factory/slot за ДНК (+10% производительности).
function KioskService.UpgradePet(player: Player, factory: any, slot: any): (boolean, string)
	if not player or not player.Parent then return false, "no_player" end
	if not PetService.isInitialized(player) then
		notify(player, false, "bio", "Данные ещё загружаются — попробуйте через секунду.")
		return false, "not_ready"
	end
	if factory ~= "Upgrade" then
		notify(player, false, "bio", "Уровень повышается только в Башне ДНК (биолаборатории).")
		return false, "bad_factory"
	end
	-- v8.42: улучшается ТОЛЬКО питомец в реакторе (место 11)
	if slot ~= ((MapConfig.Slots and MapConfig.Slots.ReactorSlot) or 11) then
		notify(player, false, "bio", "Улучшать можно только питомца в реакторе ДНК.")
		return false, "not_reactor"
	end
	if tooFast(lastEvolve, player, EVOLVE_COOLDOWN) then return false, "too_fast" end
	local pet = PetService.GetPet(player, factory, slot)
	if type(pet) ~= "table" then
		notify(player, false, "bio", "В реакторе нет питомца.")
		return false, "empty"
	end
	local lvlBefore = math.floor(tonumber(pet.lvl) or 1)
	local cost = PetService.GetLevelUpCost(pet)
	local dna = PetService.GetDna(player)
	local ok, why = PetService.UpgradePet(player, factory, slot)
	if not ok then
		local msg = ({
			max_level = "У питомца уже максимальный уровень (" .. tostring(CFG.MaxLevel) .. ").",
			not_enough_dna = string.format("Не хватает ДНК: уровень %d → %d стоит %s ДНК, у вас %s.", lvlBefore, lvlBefore + 1, fmt(cost), fmt(dna)),
			empty = "На этом месте нет питомца.",
		})[why] or "Не удалось повысить уровень."
		notify(player, false, "bio", msg)
		return false, why or "failed"
	end
	local after = PetService.GetPet(player, factory, slot)
	local pct = PetService.GetPetProductivity(after, PetService.GetResearchBonus(player), PetService.GetBoostMult(player))
	notify(player, true, "bio", string.format("%s — уровень %d! +10%% к производительности, теперь %d%%.",
		PetService.GetPetTitle(after), after.lvl, math.floor(pct + 0.5)), after.r)
	return true, "ok"
end

-- Эволюция питомца на месте factory/slot: следующая ступень (+10%, новый вид и имя) за ДНК.
function KioskService.EvolvePet(player: Player, factory: any, slot: any): (boolean, string)
	if not player or not player.Parent then return false, "no_player" end
	if not PetService.isInitialized(player) then
		notify(player, false, "bio", "Данные ещё загружаются — попробуйте через секунду.")
		return false, "not_ready"
	end
	if factory ~= "Upgrade" then
		notify(player, false, "bio", "Эволюция проходит только в Башне ДНК (биолаборатории).")
		return false, "bad_factory"
	end
	-- v8.42: эволюция — только для питомца в реакторе (место 11)
	if slot ~= ((MapConfig.Slots and MapConfig.Slots.ReactorSlot) or 11) then
		notify(player, false, "bio", "Эволюционировать можно только питомца в реакторе ДНК.")
		return false, "not_reactor"
	end
	if tooFast(lastEvolve, player, EVOLVE_COOLDOWN) then return false, "too_fast" end
	local pet = PetService.GetPet(player, factory, slot)
	if type(pet) ~= "table" then
		notify(player, false, "bio", "В реакторе нет питомца.")
		return false, "empty"
	end
	local nxt = PetService.GetNextRarity(pet.r)
	if not nxt then
		notify(player, false, "bio", "Это уже высшая ступень — Mythical!")
		return false, "max_rarity"
	end
	local cost = PetService.GetEvolveCost(pet)
	local dna = PetService.GetDna(player)
	local ok, why = PetService.EvolvePet(player, factory, slot)
	if not ok then
		local msg = ({
			max_rarity = "Это уже высшая ступень — Mythical!",
			not_enough_dna = string.format("Не хватает ДНК: эволюция %s → %s стоит %s ДНК, у вас %s.", tostring(pet.r), tostring(nxt), fmt(cost), fmt(dna)),
			empty = "На этом месте нет питомца.",
		})[why] or "Не удалось эволюционировать питомца."
		notify(player, false, "bio", msg)
		return false, why or "failed"
	end
	local after = PetService.GetPet(player, factory, slot)
	PetService.AddQuestProgress(player, "evolve", 1) -- v8.34: задание «Эволюционируй питомца»
	local pct = PetService.GetPetProductivity(after, PetService.GetResearchBonus(player), PetService.GetBoostMult(player))
	notify(player, true, "bio", string.format("Эволюция! %s → [%s] %s · +10%%, теперь %d%%.",
		PetService.GetPetTitle(pet), tostring(after.r), PetService.GetPetTitle(after), math.floor(pct + 0.5)), after.r)
	return true, "ok"
end

-- ═══════════════════════════════════════════════════════════════
--  v8.33: МАГАЗИН УЛУЧШЕНИЙ (донат-модель концепции)
-- ═══════════════════════════════════════════════════════════════

local function fmtDuration(seconds: number): string
	local s = math.max(0, math.floor(seconds))
	local h = math.floor(s / 3600)
	local m = math.floor((s % 3600) / 60)
	local sec = s % 60
	if h > 0 then return string.format("%d ч %02d мин", h, m) end
	if m > 0 then return string.format("%d мин %02d с", m, sec) end
	return string.format("%d с", sec)
end

function KioskService.FindShopItem(id: any): any?
	local shop = MapConfig.Shop
	if type(shop) ~= "table" then return nil end
	for _, key in ipairs(shop.Order or {}) do
		local item = shop[key]
		if type(item) == "table" and item.id == id then return item end
	end
	return nil
end

-- Купить товар магазина id (ResearchBoost | DnaUpgrade | VipBoost | VipRocket).
function KioskService.BuyBoost(player: Player, id: any): (boolean, string)
	if not player or not player.Parent then return false, "no_player" end
	if not PetService.isInitialized(player) then
		notify(player, false, "shop", "Данные ещё загружаются — попробуйте через секунду.")
		return false, "not_ready"
	end
	if tooFast(lastBoost, player, BOOST_COOLDOWN) then return false, "too_fast" end
	local cfg = KioskService.FindShopItem(id)
	if not cfg then return false, "bad_item" end
	local coins = VaultService.getCoins(player)

	-- VIP-ракета «Комета» — Game Pass за Robux (не за монеты)
	if id == "VipRocket" then
		local passId = math.floor(tonumber(cfg.passId) or 0)
		if passId <= 0 then
			notify(player, false, "shop", "VIP-ракета «Комета» скоро появится в продаже (Game Pass за Robux). Следите за новостями!")
			return false, "not_configured"
		end
		local okCall, owns = pcall(function() return MarketplaceService:UserOwnsGamePassAsync(player.UserId, passId) end)
		if okCall and owns == true then
			if kioskEvent then kioskEvent:FireClient(player, "rocketState", { owned = true }) end
			notify(player, true, "shop", "VIP-ракета «Комета» уже ваша!", "Mythical")
			return false, "owned"
		end
		if kioskEvent then
			kioskEvent:FireClient(player, "promptPass", { passId = passId, robux = cfg.robux or 1200, name = cfg.name })
		end
		return false, "prompted"
	end

	local price = math.floor(tonumber(cfg.price) or 0)
	if coins < price then
		notify(player, false, "shop", string.format("Не хватает монет: «%s» стоит %s $, у вас %s $.", cfg.name, fmt(price), fmt(coins)))
		return false, "not_enough_coins"
	end

	-- ДНК-улучшение: +10% питомцу в руках навсегда (один раз на питомца)
	if id == "DnaUpgrade" then
		local held = PetService.GetHeld(player)
		if type(held) ~= "table" or held.kind ~= "pet" or type(held.pet) ~= "table" then
			notify(player, false, "shop", "Возьмите нужного питомца в руки (инвентарь I → «Взять»), затем купите ДНК-улучшение.")
			return false, "hold_pet"
		end
		if (tonumber(held.pet.bonus) or 0) >= (CFG.DnaUpgradeBonusPct or 10) then
			notify(player, false, "shop", "Этот питомец уже прошёл ДНК-улучшение (+10% уже есть).")
			return false, "already_upgraded"
		end
		if not VaultService.spendCoins(player, price) then
			notify(player, false, "shop", "Не хватает монет!")
			return false, "not_enough_coins"
		end
		local pet, why = PetService.ApplyDnaUpgrade(player)
		if not pet then
			VaultService.addCoins(player, price) -- возврат: не удалось улучшить
			notify(player, false, "shop", "Не удалось улучшить питомца — монеты возвращены.")
			return false, tostring(why)
		end
		stats.coinsSpent += price
		notify(player, true, "shop", string.format("ДНК-улучшение: %s получил +%d%% к производительности навсегда!",
			PetService.GetPetTitle(pet), CFG.DnaUpgradeBonusPct or 10), pet.r)
		print(string.format("[KioskService] %s купил ДНК-улучшение: %s [%s] за %s $", player.Name,
			PetService.GetPetTitle(pet), tostring(pet.r), fmt(price)))
		return true, "ok"
	end

	-- Бусты на время: ResearchBoost (+5%, 1 ч) и VipBoost (+20%, 24 ч)
	if id == "ResearchBoost" or id == "VipBoost" then
		local key = if id == "ResearchBoost" then "research" else "vip"
		if not VaultService.spendCoins(player, price) then
			notify(player, false, "shop", "Не хватает монет!")
			return false, "not_enough_coins"
		end
		local seconds = math.max(1, math.floor((tonumber(cfg.hours) or 1) * 3600))
		local untilT = PetService.AddBoost(player, key, seconds)
		stats.coinsSpent += price
		notify(player, true, "shop", string.format("%s активен: %s. Действует до %s (осталось %s). Множитель всех питомцев ×%.2f.",
			tostring(cfg.name), tostring(cfg.desc), os.date("%H:%M", untilT), fmtDuration(PetService.GetBoostLeft(player, key)),
			PetService.GetBoostMult(player)), "Epic")
		print(string.format("[KioskService] %s купил %s за %s $ (до %s)", player.Name, tostring(cfg.name), fmt(price), os.date("%H:%M:%S", untilT)))
		return true, "ok"
	end
	return false, "bad_item"
end

-- ═══════════════════════════════════════════════════════════════
--  v8.33: ЖУРНАЛ ИССЛЕДОВАНИЙ и РЕЙТИНГ ФАБРИК
-- ═══════════════════════════════════════════════════════════════

function KioskService.getResearchInfo(player: Player): any
	local index = PlotService.getPlotIndex and PlotService.getPlotIndex(player) or nil
	local info = index and ResearchService.getLabInfo and ResearchService.getLabInfo(index) or nil
	return {
		owned = index ~= nil,
		techs = (info and info.techs) or 0,
		progress = (info and info.progress) or 0,
		points = (info and info.points) or 0,
		bonus = PetService.GetResearchBonus(player),
		maxBonus = CFG.ResearchBonusMaxPct or 20,
		step = CFG.ResearchStepPct or 2,
		perTech = (MapConfig.Research and MapConfig.Research.PointsPerTech) or 120,
		rate = PetService.GetResearchPerSec(player),
		techNames = (MapConfig.Research and MapConfig.Research.TechNames) or {},
	}
end

-- Рейтинг фабрик: все игроки сервера с питомцами, по сумме % всех цехов.
function KioskService.getRatingInfo(player: Player): any
	local list = {}
	for _, pl in ipairs(Players:GetPlayers()) do
		if PetService.isInitialized(pl) then
			local total = PetService.GetTotalPct(pl)
			if total > 0 then
				table.insert(list, {
					name = pl.Name, pct = math.floor(total + 0.5),
					coins = PetService.GetCoinsPerSec(pl), me = (pl == player),
				})
			end
		end
	end
	table.sort(list, function(a, b)
		if a.pct ~= b.pct then return a.pct > b.pct end
		return a.name < b.name
	end)
	-- v8.34: мировой топ (OrderedDataStore; в Studio без публикации — nil + флаг)
	local rcfg = MapConfig.Rating or {}
	local showTop = math.floor(tonumber(rcfg.ShowTop) or 20)
	local globalEnabled = PetService.HasGlobalStore()
	local global = nil
	if globalEnabled then
		global = PetService.GetGlobalTop(math.max(showTop, 20))
	end
	return { list = list, me = player.Name, globalEnabled = globalEnabled, global = global, showTop = showTop }
end

-- ═══════════════════════════════════════════════════════════════
--  v8.33: ОБМЕН ПИТОМЦАМИ (трейдинг с друзьями рядом)
--  Сессия обмена: { key, a, b, offerA, offerB, readyA, readyB }. Оба
--  игрока выбирают по питомцу из сумки (bag), жмут «Готов» — PetService.
--  SwapBagPets меняет их атомарно. Клиент получает "tradeState".
-- ═══════════════════════════════════════════════════════════════

local function petBrief(pet: any): any
	if type(pet) ~= "table" then return nil end
	return {
		id = pet.id, name = pet.name, sp = pet.sp, r = pet.r, lvl = pet.lvl, bonus = pet.bonus, season = pet.season,
		title = PetService.GetPetTitle(pet),
		pct = math.floor(PetService.GetPetProductivity(pet, 0, 1) + 0.5),
	}
end

local function findBagPet(player: Player, petId: any): any?
	for _, p in ipairs(PetService.GetBag(player)) do
		if p.id == petId then return p end
	end
	return nil
end

local function tradeDist(a: Player?, b: Player?): number
	local ca = a and a.Character
	local cb = b and b.Character
	local ha = ca and ca:FindFirstChild("HumanoidRootPart")
	local hb = cb and cb:FindFirstChild("HumanoidRootPart")
	if ha and hb then return (ha.Position - hb.Position).Magnitude end
	return math.huge
end

local function tradeNearby(player: Player): { any }
	local out = {}
	for _, pl in ipairs(Players:GetPlayers()) do
		if pl ~= player and PetService.isInitialized(pl) then
			local d = tradeDist(player, pl)
			if d <= TRADE_NEARBY then
				table.insert(out, { id = pl.UserId, name = pl.Name, dist = math.floor(d + 0.5) })
			end
		end
	end
	table.sort(out, function(a, b)
		if a.dist ~= b.dist then return a.dist < b.dist end
		return a.id < b.id
	end)
	return out
end

local function pairKey(a: Player, b: Player): string
	local x, y = a.UserId, b.UserId
	if x > y then x, y = y, x end
	return tostring(x) .. ":" .. tostring(y)
end

local function tradeSend(player: Player?, state: string, extra: any?)
	if not (kioskEvent and player and player.Parent) then return end
	local payload = extra or {}
	payload.state = state
	kioskEvent:FireClient(player, "tradeState", payload)
end

local function tradeFind(player: Player): any?
	for _, session in pairs(trades) do
		if session.a == player or session.b == player then return session end
	end
	return nil
end

local function tradeSendState(session)
	local function forPlayer(me: Player, partner: Player, myId: any, theirId: any, myReady: boolean, theirReady: boolean)
		tradeSend(me, "session", {
			partnerId = partner.UserId, partner = partner.Name,
			myOffer = myId and petBrief(findBagPet(me, myId)) or nil,
			theirOffer = theirId and petBrief(findBagPet(partner, theirId)) or nil,
			myReady = myReady, theirReady = theirReady,
		})
	end
	forPlayer(session.a, session.b, session.offerA, session.offerB, session.readyA == true, session.readyB == true)
	forPlayer(session.b, session.a, session.offerB, session.offerA, session.readyB == true, session.readyA == true)
end

local function tradeClose(session, reason: string, textA: string, textB: string)
	if not session then return end
	trades[session.key] = nil
	tradeSend(session.a, "closed", { reason = reason, text = textA })
	tradeSend(session.b, "closed", { reason = reason, text = textB })
end

local function onTradeEvent(player: Player, sub: any, arg: any)
	if not player or not player.Parent or type(sub) ~= "string" then return end
	if not PetService.isInitialized(player) then return end
	local now = os.clock()
	if lastTradeAction[player.UserId] and now - lastTradeAction[player.UserId] < 0.15 then return end
	lastTradeAction[player.UserId] = now

	if sub == "open" then
		local session = tradeFind(player)
		if session then tradeSendState(session) return end
		local inv = invites[player.UserId]
		if inv and (now - inv.at > INVITE_TTL or not inv.from.Parent) then
			invites[player.UserId] = nil
			inv = nil
		end
		tradeSend(player, "list", {
			players = tradeNearby(player),
			invite = inv and { id = inv.from.UserId, name = inv.from.Name } or nil,
		})
	elseif sub == "request" then
		local target = Players:GetPlayerByUserId(tonumber(arg) or -1)
		if not target or target == player or not PetService.isInitialized(target) then return end
		if tradeFind(player) or tradeFind(target) then
			tradeSend(player, "closed", { reason = "busy", text = "Один из игроков уже участвует в обмене." })
			return
		end
		if tradeDist(player, target) > TRADE_RANGE then
			notify(player, false, "trade", string.format("Подойдите ближе к игроку (не дальше %d студов).", TRADE_RANGE))
			return
		end
		invites[target.UserId] = { from = player, at = now }
		tradeSend(player, "waiting", { targetId = target.UserId, target = target.Name })
		tradeSend(target, "invite", { fromId = player.UserId, from = player.Name })
	elseif sub == "accept" then
		local inv = invites[player.UserId]
		local from = inv and inv.from
		if not inv or now - inv.at > INVITE_TTL or not from or not from.Parent or from.UserId ~= tonumber(arg) then
			tradeSend(player, "closed", { reason = "expired", text = "Приглашение на обмен уже недействительно." })
			return
		end
		invites[player.UserId] = nil
		if tradeFind(from) or tradeFind(player) then
			tradeSend(player, "closed", { reason = "busy", text = "Один из игроков уже участвует в обмене." })
			return
		end
		if tradeDist(from, player) > TRADE_RANGE then
			tradeSend(player, "closed", { reason = "far", text = "Игрок отошёл слишком далеко — обмен не состоится." })
			tradeSend(from, "closed", { reason = "far", text = "Игрок отошёл слишком далеко — обмен не состоится." })
			return
		end
		local key = pairKey(from, player)
		local session = { key = key, a = from, b = player, offerA = nil, offerB = nil, readyA = false, readyB = false }
		trades[key] = session
		tradeSendState(session)
	elseif sub == "decline" then
		local inv = invites[player.UserId]
		if inv and inv.from.UserId == tonumber(arg) then
			invites[player.UserId] = nil
			local text = string.format("%s отклонил(а) обмен.", player.Name)
			notify(inv.from, false, "trade", text)
			tradeSend(inv.from, "closed", { reason = "declined", text = text })
			tradeSend(player, "closed", { reason = "declined", text = "Вы отклонили обмен." })
		end
	elseif sub == "offer" then
		local session = tradeFind(player)
		if not session then return end
		local isA = player == session.a
		local petId = tonumber(arg)
		if petId and not findBagPet(player, petId) then petId = nil end
		if isA then session.offerA = petId else session.offerB = petId end
		session.readyA = false
		session.readyB = false
		tradeSendState(session)
	elseif sub == "ready" then
		local session = tradeFind(player)
		if not session then return end
		local isA = player == session.a
		local myOffer = isA and session.offerA or session.offerB
		if not myOffer then
			notify(player, false, "trade", "Сначала выберите питомца из инвентаря для обмена.")
			return
		end
		if isA then session.readyA = not session.readyA else session.readyB = not session.readyB end
		if session.readyA and session.readyB then
			trades[session.key] = nil
			local petFromA, petFromB, why = PetService.SwapBagPets(session.a, session.offerA, session.b, session.offerB)
			if petFromA and petFromB then
				tradeSend(session.a, "done", { got = petBrief(petFromB), gave = petBrief(petFromA), text = "Обмен состоялся!" })
				tradeSend(session.b, "done", { got = petBrief(petFromA), gave = petBrief(petFromB), text = "Обмен состоялся!" })
				print(string.format("[KioskService] Обмен: %s «%s» ↔ %s «%s» (%s ↔ %s)", session.a.Name, tostring(petFromA.name),
					session.b.Name, tostring(petFromB.name), tostring(petFromA.r), tostring(petFromB.r)))
			else
				local text = "Обмен не состоялся: питомец не найден в инвентаре."
				tradeSend(session.a, "closed", { reason = tostring(why), text = text })
				tradeSend(session.b, "closed", { reason = tostring(why), text = text })
			end
		else
			tradeSendState(session)
		end
	elseif sub == "cancel" then
		local session = tradeFind(player)
		if session then
			tradeClose(session, "cancelled", "Вы отменили обмен.", string.format("%s отменил(а) обмен.", player.Name))
		end
		-- отмена ожидающего приглашения: уведомить приглашённого
		for uid, inv in pairs(invites) do
			if inv.from == player then
				invites[uid] = nil
				local target = Players:GetPlayerByUserId(uid)
				if target then tradeSend(target, "closed", { reason = "cancelled", text = string.format("%s отменил(а) приглашение.", player.Name) }) end
			end
		end
	end
end

-- Открыть окно концепции (промпты хаба и лабораторий) → клиенту openFeature.
local function openFeature(player: Player, kind: string)
	if not (player and player.Parent and kioskEvent) then return end
	local payload: any = { kind = kind }
	if kind == "research" then
		payload.info = KioskService.getResearchInfo(player)
	end
	kioskEvent:FireClient(player, "openFeature", payload)
end

-- ═══════════════════════════════════════════════════════════════
--  v8.36: ИГРУШЕЧНЫЕ ОРУЖИЯ И БОЙ (палатка «ИГРУШЕЧНОЕ ОРУЖИЕ», юг хаба)
--  Сервер — единственный судья: покупка/выбор оружия, удар (цель — ближайший
--  другой игрок в конусе взгляда в пределах range), кожура банана (ловушка на
--  земле), урон/отбрасывание/нокдаут (HP 0 → падение на KODuration и возврат
--  на площадь с полным HP, без потери монет и предметов), регенерация HP.
--  Клиент (LocalScript WeaponClient) только просит удар и рисует эффекты.
-- ═══════════════════════════════════════════════════════════════

local WEAPON_CFG = MapConfig.Weapons or {}
local MAX_HP = tonumber(WEAPON_CFG.MaxHP) or 100

local function weaponCfg(id: any): any?
	if type(id) ~= "string" then return nil end
	local d = WEAPON_CFG[id]
	if type(d) == "table" and d.id == id then return d end
	return nil
end

local function combatState(player: Player): any
	local st = combat[player.UserId]
	if not st then
		st = { hp = MAX_HP, lastHit = -100, koUntil = 0, protectUntil = 0, lastAttack = -100, traps = {}, lastHpSent = MAX_HP, lastHpAt = 0 }
		combat[player.UserId] = st
	end
	return st
end

local function broadcastFx(payload: any)
	if not kioskEvent then return end
	for _, pl in ipairs(Players:GetPlayers()) do
		if pl.Parent then kioskEvent:FireClient(pl, "weaponFx", payload) end
	end
end

local function playerRoot(player: Player?): BasePart?
	local ch = player and player.Character
	return ch and ch:FindFirstChild("HumanoidRootPart") or nil
end

-- Сообщить клиенту текущее HP (не чаще 0.3 с, кроме force).
local function sendHp(player: Player, st: any, force: boolean?)
	local now = os.clock()
	if not force and now - (st.lastHpAt or 0) < 0.3 then return end
	st.lastHpAt = now
	st.lastHpSent = st.hp
	if kioskEvent and player and player.Parent then
		kioskEvent:FireClient(player, "weaponHp", { hp = math.floor(st.hp + 0.5), max = MAX_HP })
	end
end

-- Нокаут: клиент роняет персонажа, через KODuration игрок возвращается на площадь.
local function knockOut(victim: Player, byName: string, weaponName: string)
	local st = combatState(victim)
	local now = os.clock()
	local koDur = tonumber(WEAPON_CFG.KODuration) or 2.5
	st.hp = 0
	st.koUntil = now + koDur
	st.protectUntil = st.koUntil + (tonumber(WEAPON_CFG.SpawnProtect) or 3)
	st.lastHpSent = 0
	if kioskEvent and victim.Parent then
		kioskEvent:FireClient(victim, "weaponKo", { by = byName, weapon = weaponName, duration = koDur })
	end
	task.delay(koDur, function()
		if not victim.Parent then return end
		local st2 = combat[victim.UserId]
		if st2 ~= st then return end
		st.hp = MAX_HP
		st.koUntil = 0
		st.lastHit = -100
		local ch = victim.Character
		if ch and ch.PrimaryPart then
			ch:PivotTo(CFrame.new(0, 4.2, 8)) -- площадь у медальона (южнее центра, к арене)
		end
		sendHp(victim, st, true)
		if kioskEvent and victim.Parent then
			kioskEvent:FireClient(victim, "weaponRespawn", { hp = MAX_HP, max = MAX_HP })
		end
	end)
	stats.kos += 1
end

-- Нанести удар: урон, отбрасывание (kb), при HP ≤ 0 — нокаут. false — цель под защитой/в нокауте.
local function applyHit(attacker: any, victim: Player, cfg: any, dir: Vector3, slip: boolean?): boolean
	local vs = combatState(victim)
	local now = os.clock()
	if now < (vs.koUntil or 0) then return false end
	if now < (vs.protectUntil or 0) then return false end
	local dmg = math.max(0, math.floor(tonumber(cfg.damage) or 0))
	vs.hp = math.max(0, (vs.hp or MAX_HP) - dmg)
	vs.lastHit = now
	local kbPower = tonumber(cfg.knockback) or 30
	local flat = Vector3.new(dir.X, 0, dir.Z)
	if flat.Magnitude < 0.01 then flat = Vector3.new(0, 0, 1) end
	flat = flat.Unit
	local kb = flat * kbPower + Vector3.new(0, kbPower * 0.42, 0)
	local ko = vs.hp <= 0
	local atkName = (attacker and attacker.Name) or "—"
	if kioskEvent and victim.Parent then
		kioskEvent:FireClient(victim, "weaponHit", {
			by = atkName, weapon = cfg.id, weaponName = cfg.name, damage = dmg,
			hp = math.floor(vs.hp + 0.5), max = MAX_HP, kb = kb, ko = ko, slip = slip == true,
		})
	end
	vs.lastHpSent = vs.hp
	vs.lastHpAt = now
	if ko then
		knockOut(victim, atkName, tostring(cfg.name))
	else
		task.delay(1.2, function()
			if victim.Parent and combat[victim.UserId] == vs then sendHp(victim, vs, true) end
		end)
	end
	return true
end

-- Кожура банана на земле (ловушка). Лишние ловушки владельца (свыше maxTraps) убираются.
function KioskService.SpawnPeel(owner: Player, cfg: any, pos: Vector3): any
	local st = combatState(owner)
	local maxTraps = math.max(1, math.floor(tonumber(cfg.maxTraps) or 3))
	local folder = workspace:FindFirstChild("ToyPeels")
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "ToyPeels"
		folder.Parent = workspace
	end
	local model = Instance.new("Model")
	model.Name = "ToyPeel"
	local function mk(name: string, shape: Enum.PartType, size: Vector3, color: Color3, rel: CFrame): Part
		local p = Instance.new("Part")
		p.Name = name
		p.Shape = shape
		p.Size = size
		p.Color = color
		p.Material = Enum.Material.SmoothPlastic
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.CastShadow = false
		p.TopSurface = Enum.SurfaceType.Smooth
		p.BottomSurface = Enum.SurfaceType.Smooth
		p.CFrame = CFrame.new(pos) * rel
		p.Parent = model
		return p
	end
	mk("Core", Enum.PartType.Ball, Vector3.new(1.2, 0.42, 1.2), Color3.fromHex("#FFE14A"), CFrame.new(0, 0.08, 0))
	for _, a in ipairs({ 0, 120, 240 }) do
		local r = math.rad(a)
		mk("Flap", Enum.PartType.Block, Vector3.new(0.5, 0.14, 1.05), Color3.fromHex("#FFD12E"),
			CFrame.new(math.cos(r) * 0.55, 0.2, math.sin(r) * 0.55) * CFrame.Angles(math.rad(-24), -r, 0))
	end
	mk("Stem", Enum.PartType.Cylinder, Vector3.new(0.45, 0.2, 0.2), Color3.fromHex("#8B5A2B"), CFrame.new(0, 0.36, 0) * CFrame.Angles(0, 0, math.rad(90)))
	model.Parent = folder
	local trap = {
		model = model, owner = owner, untilT = os.clock() + (tonumber(cfg.trapLife) or 25),
		x = pos.X, y = pos.Y, z = pos.Z, cfg = cfg, radius = tonumber(cfg.trapRadius) or 2.6,
	}
	table.insert(st.traps, trap)
	while #st.traps > maxTraps do
		local old = table.remove(st.traps, 1)
		if old and old.model then old.model:Destroy() end
	end
	return trap
end

-- Купить игрушечное оружие id (KioskEvent "buyWeapon").
function KioskService.BuyWeapon(player: Player, id: any): (boolean, string)
	if not player or not player.Parent then return false, "no_player" end
	if not PetService.isInitialized(player) then
		notify(player, false, "weapon", "Данные ещё загружаются — попробуйте через секунду.")
		return false, "not_ready"
	end
	if tooFast(lastWeapon, player, 0.3) then return false, "too_fast" end
	local cfg = weaponCfg(id)
	if not cfg then return false, "bad_weapon" end
	if PetService.GetWeapons(player)[id] == true then
		notify(player, false, "weapon", string.format("«%s» уже есть в вашей коллекции — наденьте его в прилавке.", tostring(cfg.name)))
		return false, "already"
	end
	local price = math.floor(tonumber(cfg.price) or 0)
	local coins = VaultService.getCoins(player)
	if coins < price then
		notify(player, false, "weapon", string.format("Не хватает монет: «%s» стоит %s $, у вас %s $.", tostring(cfg.name), fmt(price), fmt(coins)))
		return false, "not_enough_coins"
	end
	if not VaultService.spendCoins(player, price) then
		notify(player, false, "weapon", "Не хватает монет!")
		return false, "not_enough_coins"
	end
	local ok, why = PetService.OwnWeapon(player, id)
	if not ok then
		VaultService.addCoins(player, price) -- возврат: оружие не записалось
		notify(player, false, "weapon", "Не удалось купить оружие — монеты возвращены.")
		return false, tostring(why)
	end
	stats.coinsSpent += price
	stats.weaponsBought += 1
	-- если в руках пусто — сразу надеть купленное оружие
	if PetService.GetWeapon(player) == "" then PetService.SetWeapon(player, id) end
	notify(player, true, "weapon", string.format("Куплено: «%s»! %s Жмите ЛКМ с пустыми руками, чтобы ударить (или «Взять в руки» в прилавке).", tostring(cfg.name), tostring(cfg.desc)), "Epic")
	print(string.format("[KioskService] %s купил игрушечное оружие «%s» за %s $", player.Name, tostring(cfg.name), fmt(price)))
	return true, "ok"
end

-- Взять оружие в руки (id) или убрать (""/nil) — KioskEvent "equipWeapon".
function KioskService.EquipWeapon(player: Player, id: any): (boolean, string)
	if not player or not player.Parent then return false, "no_player" end
	if not PetService.isInitialized(player) then
		notify(player, false, "weapon", "Данные ещё загружаются — попробуйте через секунду.")
		return false, "not_ready"
	end
	if tooFast(lastWeapon, player, 0.25) then return false, "too_fast" end
	if id == nil or id == "" then
		PetService.SetWeapon(player, nil)
		notify(player, false, "weapon", "Оружие убрано.")
		return true, "ok"
	end
	local cfg = weaponCfg(id)
	if not cfg then return false, "bad_weapon" end
	local ok, why = PetService.SetWeapon(player, id)
	if not ok then
		notify(player, false, "weapon", "Сначала купите это оружие в прилавке.")
		return false, tostring(why)
	end
	notify(player, true, "weapon", string.format("В руках: «%s». ЛКМ с пустыми руками — %s.", tostring(cfg.name),
		if id == "Banana" then "бросок кожуры под ноги" else "удар"))
	return true, "ok"
end

-- Удар/бросок текущим оружием (KioskEvent "weaponAttack").
function KioskService.WeaponAttack(player: Player): (boolean, string)
	if not player or not player.Parent then return false, "no_player" end
	if not PetService.isInitialized(player) then return false, "not_ready" end
	local cfg = weaponCfg(PetService.GetWeapon(player))
	if not cfg then return false, "no_weapon" end
	local st = combatState(player)
	local now = os.clock()
	if now < (st.koUntil or 0) then return false, "ko" end
	if now - (st.lastAttack or -100) < (tonumber(cfg.cooldown) or 1) then return false, "cooldown" end
	local root = playerRoot(player)
	if not root then return false, "no_character" end
	st.lastAttack = now

	-- Кожура банана: бросаем ловушку на землю перед собой (луч вниз)
	if cfg.id == "Banana" then
		local look = root.CFrame.LookVector
		local flat = Vector3.new(look.X, 0, look.Z)
		if flat.Magnitude < 0.05 then flat = Vector3.new(0, 0, -1) end
		flat = flat.Unit
		local from = root.Position + flat * 4.5 + Vector3.new(0, 2.5, 0)
		local ray = workspace:Raycast(from, Vector3.new(0, -40, 0))
		local y = if ray then ray.Position.Y + 0.16 else root.Position.Y - 2.4
		local pos = Vector3.new(from.X, y, from.Z)
		KioskService.SpawnPeel(player, cfg, pos)
		broadcastFx({ kind = "throw", user = player.UserId, weapon = cfg.id, x = pos.X, y = pos.Y, z = pos.Z })
		return true, "ok"
	end

	-- Ближний бой: ближайший другой игрок в конусе взгляда в пределах range + 1.5
	local look = root.CFrame.LookVector
	local flatLook = Vector3.new(look.X, 0, look.Z)
	if flatLook.Magnitude < 0.05 then flatLook = Vector3.new(0, 0, -1) end
	flatLook = flatLook.Unit
	local reach = (tonumber(cfg.range) or 8) + 1.5
	local best, bestDist, bestDir = nil, math.huge, nil
	for _, pl in ipairs(Players:GetPlayers()) do
		if pl ~= player and PetService.isInitialized(pl) then
			local r2 = playerRoot(pl)
			if r2 then
				local d = r2.Position - root.Position
				local flatD = Vector3.new(d.X, 0, d.Z)
				local dist = flatD.Magnitude
				if dist <= reach and math.abs(d.Y) <= 7 and dist > 0.01 then
					local dirn = flatD / dist
					if flatLook:Dot(dirn) >= 0.15 then
						local vs = combatState(pl)
						if now >= (vs.koUntil or 0) and now >= (vs.protectUntil or 0) and dist < bestDist then
							best, bestDist, bestDir = pl, dist, dirn
						end
					end
				end
			end
		end
	end
	if best and bestDir then
		local hit = applyHit(player, best, cfg, bestDir, false)
		if hit then
			stats.hits += 1
			local p = playerRoot(best)
			broadcastFx({
				kind = "hit", user = player.UserId, target = best.UserId, weapon = cfg.id,
				x = p and p.Position.X or 0, y = p and p.Position.Y or 0, z = p and p.Position.Z or 0,
			})
			return true, "hit"
		end
	end
	broadcastFx({ kind = "swing", user = player.UserId, weapon = cfg.id })
	return true, "swing"
end

-- ═══════════════════════════════════════════════════════════════
--  v8.34: ЕЖЕДНЕВНЫЕ ЗАДАНИЯ, СПУТНИК, СКИНЫ ЦЕХОВ, VIP-РАКЕТА
-- ═══════════════════════════════════════════════════════════════

-- Забрать награду за выполненное дневное задание id (см. MapConfig.Quests).
function KioskService.ClaimQuest(player: Player, id: any): (boolean, string)
	if not player or not player.Parent then return false, "no_player" end
	if not PetService.isInitialized(player) then
		notify(player, false, "quest", "Данные ещё загружаются — попробуйте через секунду.")
		return false, "not_ready"
	end
	if tooFast(lastQuest, player, QUEST_COOLDOWN) then return false, "too_fast" end
	local ok, cfgOrWhy, streak = PetService.ClaimQuest(player, id)
	if not ok then
		local msg = ({
			not_done = "Задание ещё не выполнено.",
			already = "Награда за это задание уже получена — приходите завтра за новыми!",
			bad_quest = "Неизвестное задание.",
		})[tostring(cfgOrWhy)] or "Не удалось получить награду."
		notify(player, false, "quest", msg)
		return false, tostring(cfgOrWhy)
	end
	local cfg = cfgOrWhy
	local qcfg = MapConfig.Quests or {}
	local mult = 1 + math.min(qcfg.StreakBonusMax or 1, math.max(0, (streak or 1) - 1) * (qcfg.StreakBonusPerDay or 0.1))
	local coins = math.floor((tonumber(cfg.rewardCoins) or 0) * mult + 0.5)
	local dna = math.floor((tonumber(cfg.rewardDna) or 0) * mult + 0.5)
	if coins > 0 then VaultService.addCoins(player, coins) end
	if dna > 0 then PetService.AddDna(player, dna) end
	stats.questsClaimed += 1
	notify(player, true, "quest", string.format("Задание «%s» выполнено! Награда: +%s $ и +%d ДНК (стрик %d дн., бонус +%d%%).",
		tostring(cfg.name), fmt(coins), dna, streak or 1, math.floor((mult - 1) * 100 + 0.5)), "Epic")
	print(string.format("[KioskService] %s забрал награду задания «%s»: +%s $ и +%d ДНК (стрик %d)", player.Name, tostring(cfg.name), fmt(coins), dna, streak or 1))
	return true, "ok"
end

-- Спутник: petId из сумки (0/nil — снять). Питомец остаётся в инвентаре и летает рядом.
function KioskService.SetCompanion(player: Player, petId: any): (boolean, string)
	if not player or not player.Parent then return false, "no_player" end
	if not PetService.isInitialized(player) then
		notify(player, false, "companion", "Данные ещё загружаются — попробуйте через секунду.")
		return false, "not_ready"
	end
	if tooFast(lastCompanion, player, COMPANION_COOLDOWN) then return false, "too_fast" end
	local id = tonumber(petId) or 0
	if id == 0 then
		PetService.SetCompanion(player, nil)
		companionFrac[player.UserId] = 0
		notify(player, false, "companion", "Спутник возвращён в инвентарь.")
		return true, "ok"
	end
	local pet, why = PetService.SetCompanion(player, id)
	if not pet then
		notify(player, false, "companion", "Этот питомец не найден в инвентаре — снимите его с места (E) или откройте яйцо.")
		return false, tostring(why)
	end
	local comp = MapConfig.Companion or {}
	companionFrac[player.UserId] = 0
	notify(player, true, "companion", string.format("Спутник: %s [%s] теперь летает рядом и каждые %d с находит пылинку: +%d $ и +%d ДНК.",
		PetService.GetPetTitle(pet), tostring(pet.r), comp.Period or 8, comp.Coins or 12, comp.Dna or 1), pet.r)
	return true, "ok"
end

-- Скин цехов: id из MapConfig.Skins; открывается очками музея (открытые виды коллекции).
function KioskService.SetSkin(player: Player, id: any): (boolean, string)
	if not player or not player.Parent then return false, "no_player" end
	if not PetService.isInitialized(player) then
		notify(player, false, "skin", "Данные ещё загружаются — попробуйте через секунду.")
		return false, "not_ready"
	end
	if tooFast(lastSkin, player, SKIN_COOLDOWN) then return false, "too_fast" end
	local cfg = type(id) == "string" and type(MapConfig.Skins) == "table" and MapConfig.Skins[id] or nil
	if type(cfg) ~= "table" then return false, "bad_skin" end
	local ok, why = PetService.SetSkin(player, id)
	if not ok then
		local points = PetService.GetCollectionPoints(player)
		local need = math.floor(tonumber(cfg.points) or 0)
		notify(player, false, "skin", string.format("Скин «%s» откроется, когда в музее будет %d видов (сейчас %d).", tostring(cfg.name), need, points))
		return false, tostring(why)
	end
	notify(player, true, "skin", string.format("Скин цехов: «%s». Неоновые элементы ваших цехов перекрашены (видно только вам).", tostring(cfg.name)), "Epic")
	return true, "ok"
end

-- VIP-ракета: сообщить клиенту, владеет ли он Game Pass (для полёта по R).
function KioskService.SendRocketState(player: Player)
	if not (kioskEvent and player and player.Parent) then return end
	local item = KioskService.FindShopItem("VipRocket")
	local passId = item and math.floor(tonumber(item.passId) or 0) or 0
	local owned = false
	if passId > 0 then
		local okCall, res = pcall(function() return MarketplaceService:UserOwnsGamePassAsync(player.UserId, passId) end)
		owned = okCall and res == true
	end
	kioskEvent:FireClient(player, "rocketState", { owned = owned, passId = passId })
end

-- ═══════════════════════════════════════════════════════════════
--  ПРОМПТЫ: УСТАНОВКА ПИТОМЦА (PlacePrompt) И СКУПКА (SellPrompt)
-- ═══════════════════════════════════════════════════════════════

local function addPrompt(part: BasePart, name: string, actionText: string, objectText: string,
	hold: number, distance: number, enabled: boolean, onTriggered: (Player) -> ())
	local old = part:FindFirstChild(name)
	if old then old:Destroy() end
	local pr = Instance.new("ProximityPrompt")
	pr.Name = name
	pr.ActionText = actionText
	pr.ObjectText = objectText
	pr.KeyboardKeyCode = Enum.KeyCode.E
	pr.HoldDuration = hold
	pr.MaxActivationDistance = distance
	pr.RequiresLineOfSight = false
	pr.Enabled = enabled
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

-- Создать «PlacePrompt» на паде каждого места питомцев (PetSlot_XX/SlotPad).
-- Enabled = false: клиент включает промпт локально, когда в руках питомец,
-- а место открыто и пусто. Возвращает число созданных промптов.
local function createPlacePrompts(mapFolder: Instance?): number
	local plots = mapFolder and mapFolder:FindFirstChild("Plots")
	if not plots then return 0 end
	local count = 0
	for _, plot in ipairs(plots:GetChildren()) do
		if plot:IsA("Model") then
			for _, lab in ipairs(plot:GetChildren()) do
				if lab:IsA("Model") and lab:GetAttribute("LabKey") then
					local labKey = lab:GetAttribute("LabKey")
					local slots = lab:FindFirstChild("Slots")
					if slots and (labKey == "Money" or labKey == "Research" or labKey == "Upgrade") then
						for i = 1, S.Count do
							local slotModel = slots:FindFirstChild(string.format("PetSlot_%02d", i))
							local pad = slotModel and slotModel:FindFirstChild("SlotPad")
							if pad and pad:IsA("BasePart") then
								-- v8.40: место-реактор (PetSlot_01 Башни ДНК) — питомец ставится в реактор
								local isReactor = slotModel:GetAttribute("ReactorSlot") == true
								local objText = if isReactor then "Реактор ДНК" else string.format("%s · место %d", LAB_RU[labKey] or labKey, i)
								addPrompt(pad, "PlacePrompt", "Поставить питомца", objText, 0.15, 8, false,
									function(player: Player)
										KioskService.PlaceHeld(player, labKey, i)
									end)
								if isReactor then
									-- v8.40: у реактора нет отдельного «Снять»: E (без питомца в руках
									-- или когда место занято) открывает окно «Лаборатория эволюции» —
									-- улучшить, эволюционировать или забрать питомца из реактора.
									addPrompt(pad, "ReactorPrompt", "Реактор ДНК", "Улучшить питомца", 0.1, 10, false,
										function(player: Player)
											openFeature(player, "bio")
										end)
								else
									-- v8.30: обратное действие — снять питомца с места в инвентарь
									addPrompt(pad, "TakePrompt", "Снять питомца",
										string.format("%s · место %d", LAB_RU[labKey] or labKey, i), 0.15, 8, false,
										function(player: Player)
											KioskService.UnplacePet(player, labKey, i)
										end)
								end
								count += 1
							end
						end
					end
				end
			end
		end
	end
	return count
end

-- События клиента: buyEgg (индекс), takeEgg (индекс), openEgg (яйцо в руках),
-- takePet (id), putBack, sell (factory, slot). Всё остальное проверяет сервер.
local function onKioskEvent(player: Player, action: any, a: any, b: any)
	if action == "buyEgg" then
		KioskService.BuyEgg(player, a)
	elseif action == "takeEgg" then
		KioskService.TakeEgg(player, a)
	elseif action == "openEgg" then
		KioskService.OpenEgg(player)
	elseif action == "takePet" then
		KioskService.TakePet(player, a)
	elseif action == "putBack" then
		KioskService.PutBack(player)
	elseif action == "unplacePet" then    -- v8.40: «Забрать» из окна Башни ДНК (реактор и места)
		KioskService.UnplacePet(player, a, b)
	elseif action == "sell" then
		KioskService.SellPet(player, a, b)
	elseif action == "upgradePet" then -- v8.33: биолаборатория — уровень за ДНК
		KioskService.UpgradePet(player, a, b)
	elseif action == "evolvePet" then  -- v8.33: биолаборатория — эволюция за ДНК
		KioskService.EvolvePet(player, a, b)
	elseif action == "buyBoost" then   -- v8.33: магазин улучшений
		KioskService.BuyBoost(player, a)
	elseif action == "researchInfo" then
		if kioskEvent and player and player.Parent then
			kioskEvent:FireClient(player, "researchInfo", KioskService.getResearchInfo(player))
		end
	elseif action == "setCompanion" then   -- v8.34: питомец-спутник (id из инвентаря, 0 — снять)
		KioskService.SetCompanion(player, a)
	elseif action == "setSkin" then        -- v8.34: скин цехов за очки музея
		KioskService.SetSkin(player, a)
	elseif action == "checkPass" then      -- v8.34: перепроверить владение VIP-ракетой после покупки
		KioskService.SendRocketState(player)
	elseif action == "buyWeapon" then      -- v8.36: покупка игрушечного оружия
		KioskService.BuyWeapon(player, a)
	elseif action == "equipWeapon" then    -- v8.36: взять оружие в руки / убрать ("")
		KioskService.EquipWeapon(player, a)
	elseif action == "weaponAttack" then   -- v8.36: удар / бросок кожуры (ЛКМ с пустыми руками)
		KioskService.WeaponAttack(player)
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
		lastTake[player.UserId] = nil
		lastOpen[player.UserId] = nil
		lastSell[player.UserId] = nil
		lastUnplace[player.UserId] = nil
		lastEvolve[player.UserId] = nil
		lastBoost[player.UserId] = nil
		lastTradeAction[player.UserId] = nil
		lastQuest[player.UserId] = nil
		lastCompanion[player.UserId] = nil
		lastSkin[player.UserId] = nil
		companionFrac[player.UserId] = nil
		lastWeapon[player.UserId] = nil
		-- v8.36: бой — убрать ловушки игрока и его состояние HP
		local cs = combat[player.UserId]
		if cs then
			for _, trap in ipairs(cs.traps or {}) do
				if trap.model then trap.model:Destroy() end
			end
			combat[player.UserId] = nil
		end
		-- v8.33: игрок вышел — его обмены и приглашения закрываются
		invites[player.UserId] = nil
		for uid, inv in pairs(invites) do
			if inv.from == player then invites[uid] = nil end
		end
		for _, session in pairs(trades) do
			if session.a == player or session.b == player then
				local other = if session.a == player then session.b else session.a
				trades[session.key] = nil
				tradeSend(other, "closed", { reason = "left", text = "Игрок вышел — обмен отменён." })
			end
		end
	end)

	local hub = mapFolder and mapFolder:FindFirstChild("Hub") or nil
	local eggTent = findTent(hub, "Tent_Eggs")
	local petTent = findTent(hub, "Tent_Pets")

	-- 1) Яйца: помечаем витрины EggBuy_01…NN (EggIndex/EggId/EggRarity) — меню у
	-- прилавка клиент открывает сам по близости к EggMenuPoint.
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

	-- 1b) v8.31: меню покупки яиц открывается по E у прилавка — ProximityPrompt
	-- «Открыть меню» на невидимой точке EggMenuPoint (клиент получает openEggMenu).
	local menuPromptOk = false
	if menuPoint and menuPoint:IsA("BasePart") then
		addPrompt(menuPoint, "MenuPrompt", "Открыть меню", "Киоск яиц", 0.1, 9, true,
			function(player: Player)
				if kioskEvent and player and player.Parent then
					kioskEvent:FireClient(player, "openEggMenu", {})
				end
			end)
		menuPromptOk = true
	end

	-- 2) Установка питомца из рук: PlacePrompt на паде каждого места.
	local placePrompts = createPlacePrompts(mapFolder)

	-- 3) Скупка: промпт на кассе PetSellPoint → клиенту владельца openSell.
	local sellPromptOk = false
	if petTent then
		local point = petTent:FindFirstChild("PetSellPoint", true)
		if point and point:IsA("BasePart") then
			addPrompt(point, "SellPrompt", "Продать питомца", "Скупка питомцев", 0.2, 9, true,
				function(player: Player)
					if kioskEvent and player and player.Parent then
						kioskEvent:FireClient(player, "openSell", {})
					end
				end)
			sellPromptOk = true
		end
	end

	-- 4) v8.33: промпты концепции — лаборатории (журнал исследований, лаборатория
	-- эволюции) и четыре точки торговой площади хаба (магазин, музей, рейтинг, обмен).
	local function labPrompt(labKey: string, promptName: string, actionText: string, objectText: string, featureKind: string): number
		local plots = mapFolder and mapFolder:FindFirstChild("Plots")
		local n = 0
		for _, plot in ipairs(plots and plots:GetChildren() or {}) do
			if plot:IsA("Model") then
				for _, lab in ipairs(plot:GetChildren()) do
					if lab:IsA("Model") and lab:GetAttribute("LabKey") == labKey then
						local host = lab:FindFirstChild("EntryStepOuter") or lab:FindFirstChild("EntryDoorway")
						if host and host:IsA("BasePart") then
							addPrompt(host, promptName, actionText, objectText, 0.1, 9, true, function(player: Player)
								openFeature(player, featureKind)
							end)
							n += 1
						end
					end
				end
			end
		end
		return n
	end
	local researchPrompts = labPrompt("Research", "ResearchPrompt", "Журнал исследований", "Лаборатория знаний", "research")
	local bioPrompts = labPrompt("Upgrade", "BioPrompt", "Лаборатория эволюции", "Башня ДНК", "bio")

	-- v8.39: парящие точки-промпты на углах площади убраны вместе с функциями музея,
	-- рейтинга, обмена и заданий; старые HubPoint_* (если остались) удаляются.
	if hub then
		for _, nm in ipairs({ "HubPoint_Shop", "HubPoint_Museum", "HubPoint_Rating", "HubPoint_Trade", "HubPoint_Quests" }) do
			local old = hub:FindFirstChild(nm)
			if old then old:Destroy() end
		end
	end

	-- v8.36: палатки «УЛУЧШЕНИЯ» (север) и «ИГРУШЕЧНОЕ ОРУЖИЕ» (юг) — промпты по E
	local shopTentOk, weaponTentOk = false, false
	local upgTent = hub and hub:FindFirstChild("Tent_Upgrades")
	local upgPoint = upgTent and upgTent:FindFirstChild("ShopMenuPoint", true)
	if upgPoint and upgPoint:IsA("BasePart") then
		addPrompt(upgPoint, "ShopMenuPrompt", "Открыть магазин", "Улучшения", 0.1, 9, true, function(player: Player)
			openFeature(player, "shop")
		end)
		shopTentOk = true
	end
	local wpTent = hub and hub:FindFirstChild("Tent_Weapons")
	local wpPoint = wpTent and wpTent:FindFirstChild("WeaponMenuPoint", true)
	if wpPoint and wpPoint:IsA("BasePart") then
		addPrompt(wpPoint, "WeaponMenuPrompt", "Открыть прилавок", "Игрушечное оружие", 0.1, 9, true, function(player: Player)
			if kioskEvent and player and player.Parent then
				kioskEvent:FireClient(player, "openWeaponShop", {})
			end
		end)
		weaponTentOk = true
	end

	-- v8.36: ловушки-кожуры (кто наступил — скользит и падает) и регенерация HP вне боя
	task.spawn(function()
		local tick = 0.12
		local regenAcc = 0
		while true do
			task.wait(tick)
			local now = os.clock()
			-- ловушки
			for _, st in pairs(combat) do
				local i = 1
				while i <= #(st.traps or {}) do
					local trap = st.traps[i]
					local gone = false
					if not trap.model or not trap.model.Parent or now >= trap.untilT then
						if trap.model then trap.model:Destroy() end
						gone = true
					else
						for _, pl in ipairs(Players:GetPlayers()) do
							if pl ~= trap.owner and PetService.isInitialized(pl) then
								local r = playerRoot(pl)
								if r then
									local dx, dz = r.Position.X - trap.x, r.Position.Z - trap.z
									local hd = math.sqrt(dx * dx + dz * dz)
									if hd <= trap.radius and math.abs(r.Position.Y - trap.y) <= 4.5 then
										local vs = combatState(pl)
										if now >= (vs.koUntil or 0) and now >= (vs.protectUntil or 0) then
											local dir = if hd > 0.05 then Vector3.new(dx / hd, 0, dz / hd) else Vector3.new(0, 0, 1)
											local hitOwner: any = if trap.owner and trap.owner.Parent then trap.owner else { Name = "Кожура банана" }
											if applyHit(hitOwner, pl, trap.cfg, dir, true) then
												stats.traps += 1
												broadcastFx({ kind = "slip", user = trap.owner and trap.owner.UserId or 0, target = pl.UserId, weapon = "Banana", x = trap.x, y = trap.y, z = trap.z })
											end
											trap.model:Destroy()
											gone = true
											break
										end
									end
								end
							end
						end
					end
					if gone then table.remove(st.traps, i) else i += 1 end
				end
			end
			-- регенерация HP вне боя (каждые 0.5 с)
			regenAcc += tick
			if regenAcc >= 0.5 then
				local dt = regenAcc
				regenAcc = 0
				local delay = tonumber(WEAPON_CFG.RegenDelay) or 5
				local per = tonumber(WEAPON_CFG.RegenPerSec) or 12
				for _, pl in ipairs(Players:GetPlayers()) do
					local st = combat[pl.UserId]
					if st and st.hp > 0 and st.hp < MAX_HP and now - (st.lastHit or -100) >= delay then
						st.hp = math.min(MAX_HP, st.hp + per * dt)
						sendHp(pl, st, false)
					end
				end
			end
		end
	end)

	-- v8.33: сторож обменов — игрок вышел или отошёл дальше 70 студов → обмен отменяется
	task.spawn(function()
		while true do
			task.wait(1)
			local now = os.clock()
			for _, session in pairs(trades) do
				if not session.a.Parent or not session.b.Parent then
					tradeClose(session, "left", "Игрок вышел — обмен отменён.", "Игрок вышел — обмен отменён.")
				elseif tradeDist(session.a, session.b) > TRADE_RANGE + 25 then
					tradeClose(session, "far", "Игрок отошёл слишком далеко — обмен отменён.", "Вы отошли слишком далеко — обмен отменён.")
				end
			end
			for uid, inv in pairs(invites) do
				if now - inv.at > INVITE_TTL or not inv.from.Parent then invites[uid] = nil end
			end
		end
	end)

	-- v8.34: спутник — каждые Companion.Period секунд «пылинка»: +Coins $ и +Dna ДНК
	task.spawn(function()
		local comp = MapConfig.Companion or {}
		local period = math.max(1, tonumber(comp.Period) or 8)
		local tick = 0.5
		while true do
			task.wait(tick)
			for _, pl in ipairs(Players:GetPlayers()) do
				if PetService.isInitialized(pl) then
					local pet = PetService.GetCompanion(pl)
					if pet then
						local frac = (companionFrac[pl.UserId] or 0) + tick
						if frac >= period then
							frac -= period
							local coins = math.floor(tonumber(comp.Coins) or 12)
							local dna = math.floor(tonumber(comp.Dna) or 1)
							if coins > 0 then VaultService.addCoins(pl, coins) end
							if dna > 0 then PetService.AddDna(pl, dna) end
							companionFrac[pl.UserId] = frac
							stats.pixies += 1
							if kioskEvent and pl.Parent then
								kioskEvent:FireClient(pl, "companionPixie", { coins = coins, dna = dna, name = PetService.GetPetTitle(pet) })
							end
						else
							companionFrac[pl.UserId] = frac
						end
					elseif companionFrac[pl.UserId] and companionFrac[pl.UserId] ~= 0 then
						companionFrac[pl.UserId] = 0
					end
				end
			end
		end
	end)

	-- v8.34: VIP-ракета — при входе сообщаем клиенту, владеет ли он Game Pass (для полёта по R)
	local rocketItem = KioskService.FindShopItem("VipRocket")
	local rocketPassId = rocketItem and math.floor(tonumber(rocketItem.passId) or 0) or 0
	if rocketPassId > 0 then
		local function rocketHello(player: Player)
			task.spawn(function()
				task.wait(5)
				KioskService.SendRocketState(player)
			end)
		end
		Players.PlayerAdded:Connect(rocketHello)
		for _, pl in ipairs(Players:GetPlayers()) do rocketHello(pl) end
	end

	print(string.format("[KioskService] %s: яиц %d (витрин %d, меню у прилавка %s) · мест для установки %d (реактор ДНК — отдельное место 11) · скупка питомцев %s · цена продажи %s монет за 1%% — OK",
		CFG.Version, #EGGS, eggParts, menuPromptOk and "по E" or "НЕТ",
		placePrompts, sellPromptOk and "подключена" or "НЕТ", tostring((CFG.Sale and CFG.Sale.CoinsPerPct) or 6)))
	local sActive, sLeft = seasonWindow()
	print(string.format("[KioskService] v8.39: на площади только 4 палатки (яйца, питомцы, улучшения, оружие); парящих точек-промптов нет — OK"))
	print(string.format("[KioskService] концепция: журнал исследований %d · лаборатория эволюции %d · ограбление хранилища — VaultService · OK",
		researchPrompts, bioPrompts))
	print(string.format("[KioskService] фичи: сезон %d «%s» — %s · спутник %d $ + %d ДНК / %d с · VIP-ракета %s — OK",
		math.floor(tonumber(SEASON.Number) or 0), tostring(SEASON.Name or "—"),
		if sActive then string.format("активен, ещё %d дн., сезонное яйцо «%s» за %s $", sLeft, tostring(SEASON.EggName), fmt(tonumber(SEASON.Price) or 0)) else "не активен",
		(MapConfig.Companion and MapConfig.Companion.Coins) or 12, (MapConfig.Companion and MapConfig.Companion.Dna) or 1, (MapConfig.Companion and MapConfig.Companion.Period) or 8,
		if rocketPassId > 0 then ("Game Pass " .. tostring(rocketPassId)) else "Game Pass не настроен (passId = 0): полёт выключен"))
	if researchPrompts == 0 or bioPrompts == 0 then
		warn("[KioskService] не найдены EntryStepOuter у Research/Upgrade лабораторий — промпты журнала/эволюции не созданы")
	end
	print(string.format("[KioskService] v8.36: палатки — улучшения %s (север), игрушечное оружие %s (юг) · оружий %d (бита/рука/кожура/молоток) · бой: HP %d, нокаут %s с, реген +%d/с через %s с — OK",
		shopTentOk and "по E" or "НЕТ", weaponTentOk and "по E" or "НЕТ", #(WEAPON_CFG.Order or {}), MAX_HP,
		tostring(WEAPON_CFG.KODuration or 2.5), math.floor(tonumber(WEAPON_CFG.RegenPerSec) or 12), tostring(WEAPON_CFG.RegenDelay or 5)))
	if not shopTentOk then
		warn("[KioskService] не найден ShopMenuPoint в Tent_Upgrades — магазин улучшений не подключён")
	end
	if not weaponTentOk then
		warn("[KioskService] не найден WeaponMenuPoint в Tent_Weapons — прилавок игрушечного оружия не подключён")
	end
	if eggParts < #EGGS then
		warn(string.format("[KioskService] витрин яиц %d из %d — проверьте EggBuy_XX в Tent_Eggs", eggParts, #EGGS))
	end
	if placePrompts == 0 then
		warn("[KioskService] не найдено ни одного PlacePrompt — проверьте PetSlot_XX/SlotPad в Map.Plots")
	end
	if not menuPromptOk then
		warn("[KioskService] не найден EggMenuPoint в Tent_Eggs — меню киоска по E не подключено")
	end
end

function KioskService.isStarted(): boolean
	return started
end

function KioskService.GetStats(): any
	return { eggsBought = stats.eggsBought, eggsOpened = stats.eggsOpened, petsPlaced = stats.petsPlaced,
		petsUnplaced = stats.petsUnplaced, petsSold = stats.petsSold, coinsSpent = stats.coinsSpent, coinsPaid = stats.coinsPaid,
		questsClaimed = stats.questsClaimed, pixies = stats.pixies, companions = stats.companions,
		weaponsBought = stats.weaponsBought, hits = stats.hits, kos = stats.kos, traps = stats.traps }
end

function KioskService.GetEgg(index: number): any?
	return EGGS[index]
end

return KioskService
