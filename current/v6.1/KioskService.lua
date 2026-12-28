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
local lastTake: { [number]: number } = {}
local lastOpen: { [number]: number } = {}
local lastSell: { [number]: number } = {}
local lastUnplace: { [number]: number } = {}
local stats = { eggsBought = 0, eggsOpened = 0, petsPlaced = 0, petsUnplaced = 0, petsSold = 0, coinsSpent = 0, coinsPaid = 0 }

local BUY_COOLDOWN = 0.35   -- сек между покупками яиц одним игроком
local TAKE_COOLDOWN = 0.25  -- сек между «Взять»/«Убрать»
local OPEN_COOLDOWN = 0.5   -- сек между открытиями яиц одним игроком
local SELL_COOLDOWN = 0.25  -- сек между продажами одним игроком
local UNPLACE_COOLDOWN = 0.25 -- сек между снятием питомцев с мест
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

local function getEgg(index: any): any?
	if type(index) ~= "number" or index % 1 ~= 0 then return nil end
	local egg = EGGS[index]
	if type(egg) ~= "table" then return nil end
	return egg
end

local function findEggByRarity(rarity: any): any?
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
	notify(player, true, "egg", string.format("Куплено яйцо «%s» (%s)!\nОно в инвентаре: возьмите его и нажмите ЛКМ, чтобы открыть.", egg.name, egg.rarity), egg.rarity)
	print(string.format("[KioskService] %s купил яйцо «%s» [%s] за %s $ (в инвентаре: %d)",
		player.Name, egg.name, egg.rarity, fmt(price), have))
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
		notify(player, true, "place", string.format("В руках: %s «%s» [%s].\nПодойдите к свободному месту и нажмите E.", tostring(pet.name), PetService.GetPetTitle(pet), tostring(pet.r)), pet.r)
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
	local pct = PetService.GetPetProductivity(pet, PetService.GetResearchBonus(player))
	local wholePct = math.floor(pct + 0.5)
	if kioskEvent and player.Parent then
		kioskEvent:FireClient(player, "hatched", {
			rarity = pet.r, eggName = egg.name, eggId = egg.id,
			pet = { id = pet.id, name = pet.name, sp = pet.sp, r = pet.r, lvl = pet.lvl, title = title, pct = wholePct },
			bagCount = #PetService.GetBag(player),
		})
	end
	print(string.format("[KioskService] %s открыл яйцо «%s» → %s «%s» [%s] %d%% (в инвентарь, id %s)",
		player.Name, egg.name, pet.name, title, pet.r, wholePct, tostring(pet.id)))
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
	local title = PetService.GetPetTitle(pet)
	local pct = PetService.GetPetProductivity(pet, PetService.GetResearchBonus(player))
	notify(player, true, "place", string.format("%s «%s» [%s] %d%% занял место: %s, %d.\nДоход цеха: %s!",
		tostring(pet.name), title, tostring(pet.r), math.floor(pct + 0.5), LAB_RU[factory] or factory, slot, incomeRateText(player, factory)), pet.r)
	print(string.format("[KioskService] %s поставил из рук: %s «%s» [%s] → %s, место %d (%s)",
		player.Name, tostring(pet.name), title, tostring(pet.r), factory, slot, incomeRateText(player, factory)))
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
	notify(player, true, "place", string.format("%s «%s» [%s] снят с места (%s, %d) и %s",
		tostring(pet.name), title, tostring(pet.r), LAB_RU[factory] or factory, slot, tail), pet.r)
	print(string.format("[KioskService] %s снял с места: %s «%s» [%s] ← %s, место %d (в инвентарь, id %s)",
		player.Name, tostring(pet.name), title, tostring(pet.r), factory, slot, tostring(pet.id)))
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
								addPrompt(pad, "PlacePrompt", "Поставить питомца",
									string.format("%s · место %d", LAB_RU[labKey] or labKey, i), 0.15, 8, false,
									function(player: Player)
										KioskService.PlaceHeld(player, labKey, i)
									end)
								-- v8.30: обратное действие — снять питомца с места в инвентарь
								addPrompt(pad, "TakePrompt", "Снять питомца",
									string.format("%s · место %d", LAB_RU[labKey] or labKey, i), 0.15, 8, false,
									function(player: Player)
										KioskService.UnplacePet(player, labKey, i)
									end)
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
		lastTake[player.UserId] = nil
		lastOpen[player.UserId] = nil
		lastSell[player.UserId] = nil
		lastUnplace[player.UserId] = nil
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

	print(string.format("[KioskService] %s: яиц %d (витрин %d, меню у прилавка %s) · мест для установки %d (и столько же «Снять питомца») · скупка питомцев %s · цена продажи %s монет за 1%% — OK",
		CFG.Version, #EGGS, eggParts, menuPromptOk and "по E" or "НЕТ",
		placePrompts, sellPromptOk and "подключена" or "НЕТ", tostring((CFG.Sale and CFG.Sale.CoinsPerPct) or 6)))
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
		petsUnplaced = stats.petsUnplaced, petsSold = stats.petsSold, coinsSpent = stats.coinsSpent, coinsPaid = stats.coinsPaid }
end

function KioskService.GetEgg(index: number): any?
	return EGGS[index]
end

return KioskService
