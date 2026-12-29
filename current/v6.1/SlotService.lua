--!nonstrict
--[[
	SlotService v6.1 — ПОКУПКА МЕСТ ПИТОМЦЕВ: состояние, оплата, сохранение.
	Путь: ServerScriptService/SlotService  (ModuleScript)
	Запуск из ServerMain (Script):
		local SlotService = require(ServerScriptService.SlotService)
		SlotService.start(Map)

	Что делает
	---------
	1) Держит ЕДИНСТВЕННЫЙ серверный источник правды о купленных местах:
	   owned[userId][цех] = множество номеров мест. Состояние переживает
	   перезаход — оно лежит в DataStore (MapConfig.Slots.StoreName).
	2) Рисует состояние на карте: у каждого места атрибут SlotState
	   ("open" / "next" / "hidden"). Видно только следующее к покупке
	   место; после покупки оно становится обычным, а «призрачным»
	   (плита + кристалл-замок) становится следующее.
	3) Покупка идёт через ProximityPrompt на кристалле-замке: сервер
	   проверяет, что игрок владеет участком, что место — следующее, и
	   что хватает монет. Проверка баланса и списание — в одной функции
	   (VaultService.spendCoins) без уступки потока: одни и те же монеты
	   нельзя потратить дважды.
	4) После покупки обновляются доход хранилища (VaultService) и
	   скорость знаний (ResearchService) — оба считают вклад ОТКРЫТЫХ
	   мест, поэтому купленное место сразу начинает приносить деньги.
	5) v6.2 «pet entities»: цена места умножается на скидку
	   Upgrade-питомцев (PetService.GetSlotPriceMultiplier). Купленное
	   место открывается ПУСТЫМ (v6.2.1): питомца в нём ставит игрок
	   покупкой — SlotService лишь сообщает PetService.SetOpenCount.
	   При входе игрока вызывается PetService.InitPlayer с открытыми
	   местами (без автовылупления — только валидация и подчистка).
	   сейва (SlotService.getOpenCounts).

	Безопасность
	------------
	Сервис не слушает ни одного RemoteEvent: клиент не может прислать
	цену, номер места или сумму. Единственный вход — ProximityPrompt,
	и каждый обработчик проверяет, что игрок владеет участком.

	Зависимости: ReplicatedStorage/Shared/MapConfig и /MapBuilder,
	ServerScriptService/PlotService, /VaultService, /ResearchService,
	/PetService (v6.2)
]]

local Players = game:GetService("Players")
local DataStoreService = game:GetService("DataStoreService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local MapConfig = require(ReplicatedStorage.Shared.MapConfig)
local MapBuilder = require(ReplicatedStorage.Shared.MapBuilder)
local PlotService = require(ServerScriptService.PlotService)
local VaultService = require(ServerScriptService.VaultService)
local ResearchService = require(ServerScriptService.ResearchService)
local PetService = require(ServerScriptService.PetService)

local SlotService = {}

local S = MapConfig.Slots
-- v8.42: покупаются только места 1…PaidCount (10); место ReactorSlot (11) — бесплатный
-- реактор в цехе Upgrade, оно всегда открыто и в счётчике openCount не участвует.
local MAX_PAID = S.PaidCount or S.Count
local REACTOR_SLOT = S.ReactorSlot or -1
local LAB_KEYS = { "Money", "Research", "Upgrade" }
local LAB_KEY_SET = {}
for _, labKey in ipairs(LAB_KEYS) do
	LAB_KEY_SET[labKey] = true
end

-- Единый источник правды: userId → цех → множество номеров купленных мест.
local owned: { [number]: { [string]: { [number]: boolean } } } = {}
-- Состояние участков: индекс → { plot, labs = { [цех] = { slots, openCount } } }.
local plots: { [number]: any } = {}
-- Место → контекст (участок, цех, номер): нужен обработчику промпта.
local slotContext: { [Instance]: any } = {}

-- DataStore в НЕопубликованном месте (локальный Studio) бросает ошибку —
-- поэтому инициализация обёрнута в pcall: карта соберётся и без хранилища.
local STORE = nil
do
	local ok, store = pcall(function()
		return DataStoreService:GetDataStore(S.StoreName or "PetFactory_Slots_v1")
	end)
	if ok then
		STORE = store
	else
		warn("[SlotService] DataStore недоступен (Studio без публикации) — купленные места не сохраняются.")
	end
end

-- ═══════════════════════════════════════════════════════════════
--  ВСПОМОГАТЕЛЬНОЕ
-- ═══════════════════════════════════════════════════════════════

local function formatNumber(amount: number): string
	if amount >= 1e9 then return string.format("%.2fB", amount / 1e9) end
	if amount >= 1e6 then return string.format("%.2fM", amount / 1e6) end
	if amount >= 1e3 then return string.format("%.1fK", amount / 1e3) end
	return tostring(math.floor(amount))
end

-- Список это таблица с целочисленными ключами 1…n (без дырок).
-- Свой разбор вместо table.isarray: так код одинаково работает и в
-- Roblox, и в офлайн-эмуляторе Luau.
local function isArray(list: { [any]: any }): boolean
	local count = 0
	for key in pairs(list) do
		if type(key) ~= "number" or key < 1 or key % 1 ~= 0 then return false end
		count += 1
	end
	for i = 1, count do
		if list[i] == nil then return false end
	end
	return count > 0
end

-- Приводит сохранённое значение к виду { [цех] = { [номер] = true } }.
-- Принимает и словарь {"4": true}, и список {4, 5} — формат DataStore
-- зависит от того, как таблицу записали. Покупки всегда идут по порядку,
-- поэтому после первого пропуска все последующие номера отбрасываются:
-- повреждённые данные не должны открывать скрытые места задним числом.
local function normalize(raw: any): { [string]: { [number]: boolean } }
	local out = {}
	if type(raw) ~= "table" then return out end
	for labKey, list in pairs(raw) do
		if LAB_KEY_SET[labKey] and type(list) == "table" then
			local set = {}
			local function addIndex(value: any)
				local index = tonumber(value)
				if index and index % 1 == 0 and index > S.OpenCount and index <= MAX_PAID then
					set[index] = true
				end
			end
			if isArray(list) then
				for _, value in ipairs(list) do addIndex(value) end
			else
				for key, value in pairs(list) do
					if value then addIndex(key) end
				end
			end

			local normalized = {}
			for index = S.OpenCount + 1, MAX_PAID do
				if not set[index] then break end
				normalized[index] = true
			end
			if next(normalized) ~= nil then out[labKey] = normalized end
		end
	end
	return out
end

-- Сколько мест действительно открыто с учётом непрерывности покупок.
-- Защищает и от старых данных, уже находящихся в памяти сервиса.
local function ownedOpenCount(set: { [number]: boolean }?): number
	local count = S.OpenCount
	if not set then return count end
	for index = S.OpenCount + 1, MAX_PAID do
		if not set[index] then break end
		count = index
	end
	return count
end

-- Форма для записи в DataStore: строковые ключи, чтобы набор мест
-- всегда оставался объектом, а не списком с дырками.
local function storagePayload(sets: { [string]: { [number]: boolean } }): { [string]: { [string]: boolean } }
	local out = {}
	for labKey, set in pairs(sets) do
		local dst = {}
		for index in pairs(set) do
			dst[tostring(index)] = true
		end
		out[labKey] = dst
	end
	return out
end

-- ═══════════════════════════════════════════════════════════════
--  СОХРАНЕНИЕ
-- ═══════════════════════════════════════════════════════════════

local function loadOwned(player: Player)
	local userId = player.UserId
	if not STORE then
		owned[userId] = owned[userId] or {}
		return owned[userId]
	end
	local ok, raw = pcall(function()
		return STORE:GetAsync("slots_" .. userId)
	end)
	if ok then
		owned[userId] = normalize(raw)
	else
		owned[userId] = owned[userId] or {}
		warn(string.format("[SlotService] Не удалось прочитать места игрока %s", player.Name))
	end
	return owned[userId]
end

-- UpdateAsync со слиянием: два сервера не затирают друг другу покупки.
local function saveOwned(userId: number)
	if not STORE then return end
	local payload = storagePayload(owned[userId] or {})
	pcall(function()
		STORE:UpdateAsync("slots_" .. userId, function(old)
			local merged = storagePayload(normalize(old))
			for labKey, set in pairs(payload) do
				local dst = merged[labKey] or {}
				for key in pairs(set) do
					dst[key] = true
				end
				merged[labKey] = dst
			end
			-- Слияние с другим сервером тоже проходим через ту же нормализацию,
			-- чтобы старая «дырка» не вернулась в DataStore.
			return storagePayload(normalize(merged))
		end)
	end)
end

-- ═══════════════════════════════════════════════════════════════
--  СОСТОЯНИЕ МЕСТ НА КАРТЕ
-- ═══════════════════════════════════════════════════════════════

-- Нарисовать состояние цеха: открытые места обычные, следующее —
-- «призрачное» (плита + кристалл-замок, его можно купить), дальше скрыто.
-- Промпт покупки горит только у следующего места И только пока у
-- участка есть владелец: гостю показывать кнопку «купить» незачем.
local function applyLabState(lab, ownerActive: boolean)
	-- v8.42: в цехе Upgrade место-реактор (ReactorSlot = 11) всегда открыто
	local reactorIndex = if lab.key == "Upgrade" then REACTOR_SLOT else -1
	for i, slot in ipairs(lab.slots) do
		local index = i
		local state
		if index == reactorIndex or index <= lab.openCount then
			state = "open"
		elseif index == lab.openCount + 1 and index <= MAX_PAID then
			state = "next"
		else
			state = "hidden"
		end
		MapBuilder.setSlotState(slot, state)
		local ctx = slotContext[slot]
		if ctx and ctx.prompt then
			ctx.prompt.Enabled = state == "next" and ownerActive
			if state == "next" then
				local price = S.OpenPrice[index] or 0
				ctx.prompt.ObjectText = string.format("Место %d · %s монет", index, formatNumber(price))
			end
		end
	end
end

-- Атрибут участка — это и есть синхронизация с клиентом: он реплицируется
-- сам, клиент по нему понимает, сколько мест открыто.
local function syncPlotAttribute(state)
	local parts = {}
	local total = 0
	for _, labKey in ipairs(LAB_KEYS) do
		local lab = state.labs[labKey]
		if lab then
			table.insert(parts, string.format("%s=%d", labKey, lab.openCount))
			total += lab.openCount
		end
	end
	state.plot:SetAttribute("SlotsOpen", table.concat(parts, " "))
	state.plot:SetAttribute("SlotsTotal", total)
end

-- Перевести участок на состояние владельца: открыть купленные места.
local function applyOwnerSlots(index: number, player: Player)
	local state = plots[index]
	if not state then return end
	local sets = owned[player.UserId] or {}
	for labKey, lab in pairs(state.labs) do
		local set = sets[labKey] or {}
		lab.openCount = ownedOpenCount(set)
		applyLabState(lab, true)
	end
	syncPlotAttribute(state)
end

-- Участок без владельца: только базовые открытые места.
local function resetPlot(index: number)
	local state = plots[index]
	if not state then return end
	for _, lab in pairs(state.labs) do
		lab.openCount = S.OpenCount
		applyLabState(lab, false)
	end
	syncPlotAttribute(state)
end

-- ═══════════════════════════════════════════════════════════════
--  СБОР УЧАСТКА
-- ═══════════════════════════════════════════════════════════════

local function collectPlot(plot: Instance)
	local index = plot:GetAttribute("PlotIndex") or 0
	local state = { index = index, plot = plot, labs = {} }
	for _, child in ipairs(plot:GetChildren()) do
		if child:IsA("Model") then
			local labKey = child:GetAttribute("LabKey")
			local slotsFolder = child:FindFirstChild("Slots")
			if labKey and slotsFolder then
				local lab = { key = labKey, lab = child, slots = {}, openCount = S.OpenCount }
				for i = 1, S.Count do
					local slot = slotsFolder:FindFirstChild(string.format("PetSlot_%02d", i))
					if slot and slot:IsA("Model") then
						table.insert(lab.slots, slot)
						local crystal = slot:FindFirstChild("SlotLockCrystal")
						local prompt = crystal and crystal:FindFirstChildOfClass("ProximityPrompt") or nil
						slotContext[slot] = {
							index = index, labKey = labKey, slotIndex = i, prompt = prompt,
						}
						if prompt then
							prompt.Triggered:Connect(function(player)
								SlotService.buySlot(player, labKey, i)
							end)
						end
					end
				end
				state.labs[labKey] = lab
			end
		end
	end
	return state
end

-- ═══════════════════════════════════════════════════════════════
--  ПОКУПКА
-- ═══════════════════════════════════════════════════════════════

-- Купить место питомца. Возвращает true/false и причину отказа.
function SlotService.buySlot(player: Player, labKey: string, index: number): (boolean, string?)
	local plotIndex = PlotService.getPlotIndex and PlotService.getPlotIndex(player)
	if not plotIndex then
		return false, "Сначала займите участок"
	end
	if not PlotService.isOwner(player, plotIndex) then
		return false, "Это не ваш участок"
	end
	local state = plots[plotIndex]
	local lab = state and state.labs[labKey]
	if not lab then
		return false, "Цех не найден"
	end
	if index ~= lab.openCount + 1 or index > MAX_PAID then
		return false, "Открыть можно только следующее место"
	end
	local price = S.OpenPrice[index] or 0
	if price <= 0 then
		return false, "Место не продаётся"
	end
	-- Скидка от Upgrade-питомцев (v6.2): множитель считает сервер
	-- (PetService), кеп скидки лежит в MapConfig.Pets.MaxDiscount.
	price = math.max(1, math.floor(price * PetService.GetSlotPriceMultiplier(player) + 0.5))
	-- Проверка баланса и списание — одной операцией (VaultService.spendCoins):
	-- уступки потока между ними нет, поэтому монеты не тратятся дважды.
	if not VaultService.spendCoins(player, price) then
		return false, "Не хватает монет"
	end

	lab.openCount = index
	local sets = owned[player.UserId]
	if not sets then
		sets = {}
		owned[player.UserId] = sets
	end
	local set = sets[labKey]
	if not set then
		set = {}
		sets[labKey] = set
	end
	set[index] = true
	saveOwned(player.UserId)

	applyLabState(lab, true)
	syncPlotAttribute(state)
	-- Открытое место сразу начинает приносить деньги и знания.
	VaultService.refreshOpenSlots(plotIndex)
	ResearchService.refreshOpenSlots(plotIndex)
	-- v6.2.1: место открывается ПУСТЫМ — питомец появится только после
	-- покупки (PetService.PlacePet, API под механику v6.3). Здесь лишь
	-- обновляем кэш открытых мест и подчищаем питомцев-сирот.
	PetService.SetOpenCount(player, labKey, index)
	return true, nil
end

-- ═══════════════════════════════════════════════════════════════
--  ИГРОКИ
-- ═══════════════════════════════════════════════════════════════

local function bindPlayer(player: Player)
	task.spawn(function()
		loadOwned(player)
		local index = PlotService.getPlotIndex and PlotService.getPlotIndex(player)
		if index then
			applyOwnerSlots(index, player)
		end
		-- v6.2.1: инициализация сущностей питомцев по открытым местам сейва.
		-- InitPlayer чинит битые данные и выбрасывает питомцев-сирот;
		-- НОВЫХ питомцев не выдаёт — пустые слоты ждут покупки.
		PetService.InitPlayer(player, SlotService.getOpenCounts(player))
	end)
end

-- ═══════════════════════════════════════════════════════════════
--  ЗАПУСК
-- ═══════════════════════════════════════════════════════════════

function SlotService.start(mapFolder: Instance)
	local plotsFolder = mapFolder and mapFolder:FindFirstChild("Plots")
	if not plotsFolder then
		warn("[SlotService] Нет workspace.Map.Plots — места питомцев не запущены.")
		return
	end

	local count = 0
	for _, plot in ipairs(plotsFolder:GetChildren()) do
		if plot:IsA("Model") then
			local state = collectPlot(plot)
			plots[state.index] = state
			resetPlot(state.index)
			count += 1
		end
	end
	print(string.format("[SlotService] Участков с местами питомцев: %d", count))

	-- Владелец участка назначается событием PlotService: участок могут
	-- занять и после старта сервиса.
	if PlotService.plotClaimed then
		PlotService.plotClaimed:Connect(function(index, player)
			if not player then return end
			applyOwnerSlots(index, player)
		end)
	end
	-- Участок освободили — возвращаем базовые места и гасим промпты.
	if PlotService.plotReleased then
		PlotService.plotReleased:Connect(function(index)
			resetPlot(index)
		end)
	end

	Players.PlayerAdded:Connect(bindPlayer)
	Players.PlayerRemoving:Connect(function(player)
		owned[player.UserId] = nil
	end)
	for _, player in ipairs(Players:GetPlayers()) do
		bindPlayer(player)
	end
end

-- ═══════════════════════════════════════════════════════════════
--  ПУБЛИЧНЫЙ API
-- ═══════════════════════════════════════════════════════════════

-- Сколько мест открыто в цехе участка.
function SlotService.getOpenSlots(plotIndex: number, labKey: string): number
	local state = plots[plotIndex]
	local lab = state and state.labs[labKey]
	return lab and lab.openCount or S.OpenCount
end

-- Все открытые места участка (сумма по цехам).
function SlotService.getTotalOpenSlots(plotIndex: number): number
	local state = plots[plotIndex]
	if not state then return 0 end
	local total = 0
	for _, lab in pairs(state.labs) do
		total += lab.openCount
	end
	return total
end

-- Цена открытия места по его номеру.
function SlotService.getPrice(index: number): number
	return S.OpenPrice[index] or 0
end

-- Купленные места игрока: { [цех] = { номера } }.
function SlotService.getOwned(player: Player): { [string]: { [number]: boolean } }
	return owned[player.UserId] or {}
end

-- Сколько мест открыто у игрока по цехам (для PetService.InitPlayer):
-- база OpenCount плюс непрерывный префикс купленных мест.
function SlotService.getOpenCounts(player: Player): { [string]: number }
	local out = {}
	local sets = owned[player.UserId] or {}
	for _, labKey in ipairs(LAB_KEYS) do
		out[labKey] = ownedOpenCount(sets[labKey])
	end
	return out
end

-- Состояние участка (для тестов и отладки).
function SlotService.getState(plotIndex: number): any?
	return plots[plotIndex]
end

return SlotService
