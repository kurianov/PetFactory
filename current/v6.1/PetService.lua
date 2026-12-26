--!nonstrict
--[[
	PetService v6.2 «pet entities» — НАСТОЯЩИЕ СУЩНОСТИ ПИТОМЦЕВ.
	Путь: ServerScriptService/PetService  (ModuleScript, 10-й скрипт)
	Запуск из ServerMain (Script) — ДО SlotService.start:
		local PetService = require(ServerScriptService.PetService)
		PetService.start(Map)

	Что делает
	---------
	1) У каждого открытого слота цеха живёт питомец: вид (Species),
	   русское имя (пресет), редкость (Rarities), уровень → мощность.
	   Мощность НЕ хранится в сейве, всегда вычисляется из (sp, r, lvl):
	   power = BasePower × RarityMult × (1 + LevelGain × (lvl − 1)).
	2) Экономика цехов умножается на суммарную мощность своих питомцев:
	     Money    → множитель дохода хранилища   (кеп MaxEffectBonus);
	     Research → множитель скорости знаний    (кеп MaxEffectBonus);
	     Upgrade  → скидка на цены слотов        (кеп MaxDiscount).
	3) v6.2.1: питомцы НЕ выдаются бесплатно. Открытый слот — это
	   купленное место, слот заселяется только ПОКУПКОЙ через
	   PlacePet (API под будущую механику покупки: UI + списание
	   валюты откроем следующим шагом; в RemoteEvent пока НЕ
	   заведён — небезопасного пути не оставляем). На входе —
	   только подчистка «сирот» (питомцы вне открытых слотов).
	   Данные живут в СВОЁМ DataStore (MapConfig.Pets.StoreName,
	   ключ pets_<userId>): у SlotService и PlotService хранилища
	   свои, общей «таблицы сохранения» в проекте нет.
	   Загрузка → ValidateData (чинит/выбрасывает битое, как в
	   a5abcec для слотов) → ReconcileSlots (выброс сирот) → Publish.
	4) Ростер реплицируется клиенту строкой JSON в StringValue
	   «Roster_<userId>» (ReplicatedStorage/PetFactoryRemotes);
	   модели строит и анимирует MapClientFX — бюджет серверных
	   деталей не меняется (RenderMode = "client").

	Кто зовёт
	---------
	• SlotService.bindPlayer   → InitPlayer(player, openCounts)
	• SlotService.buySlot      → SetOpenCount(player, factory, openCount)
	                             (слот открывается ПУСТЫМ — без питомца)
	• будущая покупка питомца  → CanPlacePet → PlacePet (только сервер)
	• клиент (RemoteEvent)     → rerollName (только пресет, 1 раз/сек)

	Безопасность
	------------
	Сервер — единственный источник правды: множители считаются только
	здесь, клиенту и сейву не доверяются, все множители кепнуты.
	Свободного текста нет (только пресеты имён) → текст-фильтр не нужен.

	Зависимости: ReplicatedStorage/Shared/MapConfig (и только он —
	круговых require с SlotService/Vault/Research нет).
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")
local DataStoreService = game:GetService("DataStoreService")

local MapConfig = require(ReplicatedStorage.Shared.MapConfig)

local CFG = MapConfig.Pets
assert(CFG, "[PetService] MapConfig.Pets не найден — добавьте блок Pets (v6.2)")

local PetService = {}

local FACTORIES = { "Money", "Research", "Upgrade" }
local S = MapConfig.Slots
local rng = Random.new()

-- roster[userId] = { player = Player, pets = { [цех] = { [слот] = pet } } }
local roster: { [number]: any } = {}
local remotesFolder: Folder? = nil
local lastAction: { [number]: number } = {}

-- DataStore в НЕопубликованном месте (локальный Studio) бросает ошибку —
-- поэтому инициализация обёрнута в pcall (паттерн SlotService).
local STORE = nil
do
	local ok, store = pcall(function()
		return DataStoreService:GetDataStore(CFG.StoreName or "PetFactory_Pets_v1")
	end)
	if ok then
		STORE = store
	else
		warn("[PetService] DataStore недоступен (Studio без публикации) — питомцы не сохраняются.")
	end
end

-- ═══════════════════════════════════════════════════════════════
--  ВСПОМОГАТЕЛЬНОЕ
-- ═══════════════════════════════════════════════════════════════

local function isSpecies(factory: string, spId: any): boolean
	if type(spId) ~= "string" then return false end
	for _, sp in ipairs(CFG.Species[factory] or {}) do
		if sp.id == spId then return true end
	end
	return false
end

local function rollRarity(): string
	local total = 0
	for _, r in CFG.Rarities do total += r.weight end
	local x = rng:NextNumber() * total
	for id, r in CFG.Rarities do
		x -= r.weight
		if x <= 0 then return id end
	end
	return "Common"
end

-- Уникальное имя в пределах РОСТЕРА игрока (все три цеха).
local function uniqueName(pets: any): string
	local used = {}
	for _, f in ipairs(FACTORIES) do
		for _, p in pairs(pets[f] or {}) do
			if type(p.name) == "string" then used[p.name] = true end
		end
	end
	for _ = 1, 50 do
		local n = CFG.Names[rng:NextInteger(1, #CFG.Names)]
		if not used[n] then return n end
	end
	-- Все пресеты заняты (нестандартный сейв) — навешиваем номер.
	return CFG.Names[rng:NextInteger(1, #CFG.Names)] .. " " .. tostring(rng:NextInteger(2, 99))
end

-- ═══════════════════════════════════════════════════════════════
--  МОЩНОСТЬ И МНОЖИТЕЛИ (только сервер)
-- ═══════════════════════════════════════════════════════════════

function PetService.GetPetPower(pet: any): number
	if type(pet) ~= "table" then return 0 end
	local r = CFG.Rarities[pet.r] or CFG.Rarities.Common
	local lvl = math.clamp(math.floor(tonumber(pet.lvl) or 1), 1, CFG.MaxLevel)
	return CFG.BasePower * r.mult * (1 + CFG.LevelGain * (lvl - 1))
end

local function sumPower(pets: any, factory: string): number
	local s = 0
	for _, pet in pairs((pets and pets[factory]) or {}) do
		s += PetService.GetPetPower(pet)
	end
	return s
end

function PetService.GetIncomeMultiplier(player: Player?): number
	local st = player and roster[player.UserId]
	if not st then return 1 end
	return 1 + math.min(sumPower(st.pets, "Money") * CFG.Effects.Money.perPower,
		CFG.MaxEffectBonus - 1)
end

function PetService.GetResearchSpeedMultiplier(player: Player?): number
	local st = player and roster[player.UserId]
	if not st then return 1 end
	return 1 + math.min(sumPower(st.pets, "Research") * CFG.Effects.Research.perPower,
		CFG.MaxEffectBonus - 1)
end

function PetService.GetSlotPriceMultiplier(player: Player?): number
	local st = player and roster[player.UserId]
	if not st then return 1 end
	return 1 - math.min(sumPower(st.pets, "Upgrade") * CFG.Effects.Upgrade.perPower,
		CFG.MaxDiscount)
end

-- ═══════════════════════════════════════════════════════════════
--  СОХРАНЕНИЕ
-- ═══════════════════════════════════════════════════════════════

local function loadPets(player: Player): any
	local userId = player.UserId
	if not STORE then return {} end
	local ok, raw = pcall(function()
		return STORE:GetAsync("pets_" .. userId)
	end)
	if ok and type(raw) == "table" then
		return raw
	end
	if not ok then
		warn(string.format("[PetService] Не удалось прочитать питомцев игрока %s", player.Name))
	end
	return {}
end

-- UpdateAsync с заменой: питомцы переживают перезаход, слияние не нужно —
-- ростер всегда пишет целиком и только сервер владельца игрока.
local function savePets(userId: number)
	if not STORE then return end
	local pets = roster[userId] and roster[userId].pets
	if not pets then return end
	pcall(function()
		STORE:UpdateAsync("pets_" .. userId, function()
			return pets
		end)
	end)
end

-- ═══════════════════════════════════════════════════════════════
--  ВАЛИДАЦИЯ СЕЙВА (зеркало a5abcec для слотов)
-- ═══════════════════════════════════════════════════════════════

-- openCounts: { Money = n, Research = n, Upgrade = n } — из SlotService.
-- Чинит битые поля, выбрасывает питомцев вне открытых слотов и
-- неизвестных видов/редкостей. Возвращает (исправлено, выброшено).
-- Питомец существует ТОЛЬКО в открытом слоте (slot ≤ openCount).
-- Пустые открытые слоты — НОРМА (питомец ещё не куплен), не «чинить»:
-- отсутствие цеха/питомца у нового игрока не считается починкой.
function PetService.ValidateData(pets: any, openCounts: { [string]: number }): (number, number)
	local fixed, dropped = 0, 0
	if type(pets) ~= "table" then return 0, 0 end
	for _, f in ipairs(FACTORIES) do
		if type(pets[f]) ~= "table" then
			-- Отсутствие цеха — норма для нового игрока, не «починка».
			pets[f] = {}
		end
		local open = math.clamp(tonumber(openCounts[f]) or S.OpenCount, 0, S.Count)
		for slot, pet in pairs(pets[f]) do
			local slotOk = type(slot) == "number" and slot % 1 == 0
				and slot >= 1 and slot <= open
			local petOk = type(pet) == "table" and isSpecies(f, pet.sp)
				and type(pet.r) == "string" and CFG.Rarities[pet.r] ~= nil
			if not (slotOk and petOk) then
				pets[f][slot] = nil
				dropped += 1
			else
				if type(pet.lvl) ~= "number" or pet.lvl < 1 or pet.lvl > CFG.MaxLevel
					or pet.lvl % 1 ~= 0 then
					pet.lvl = 1
					fixed += 1
				end
				local chars = if type(pet.name) == "string" and utf8 then utf8.len(pet.name) else nil
				if chars == nil or chars < 1 or chars > CFG.NameMaxLen then
					pet.name = uniqueName(pets)
					fixed += 1
				end
				if type(pet.born) ~= "number" then
					pet.born = os.time()
					fixed += 1
				end
			end
		end
	end
	return fixed, dropped
end

-- ═══════════════════════════════════════════════════════════════
--  ПОДЧИСТКА СО СЛОТАМИ (автовылупления больше нет)
-- ═══════════════════════════════════════════════════════════════

local function hatch(pets: any, factory: string, slot: number)
	local pool = CFG.Species[factory]
	local sp = pool[rng:NextInteger(1, #pool)]
	local pet = {
		sp = sp.id,
		r = rollRarity(),
		lvl = 1,
		name = uniqueName(pets),
		born = os.time(),
	}
	pets[factory][slot] = pet
	return pet
end

-- v6.2.1: автовылупление ОТМЕНЕНО — питомцев ставит игрок покупкой.
-- ReconcileSlots НЕ вылупляет никого: только удаляет «сирот»,
-- оказавшихся вне открытых слотов (битый сейв / откат данных).
-- Возвращает число удалённых (без Publish — его делает вызывающая сторона).
function PetService.ReconcileSlots(player: Player, factory: string, openCount: number): number
	local st = roster[player.UserId]
	if not st then return 0 end
	openCount = math.clamp(math.floor(tonumber(openCount) or S.OpenCount), 0, S.Count)
	local pets = st.pets[factory]
	if type(pets) ~= "table" then
		pets = {}
		st.pets[factory] = pets
	end
	local pruned = 0
	for slot in pairs(pets) do
		if type(slot) ~= "number" or slot % 1 ~= 0 or slot < 1 or slot > openCount then
			pets[slot] = nil
			pruned += 1
		end
	end
	return pruned
end

-- SlotService сообщает об изменении числа открытых слотов (покупка
-- слота, выход владельца). Питомца НЕ добавляет — только обновляет
-- кэш openCounts и подчищает питомцев, оставшихся вне открытых слотов.
function PetService.SetOpenCount(player: Player, factory: string, openCount: number)
	local st = roster[player.UserId]
	if not st then return end
	openCount = math.clamp(math.floor(tonumber(openCount) or S.OpenCount), 0, S.Count)
	st.openCounts[factory] = openCount
	local pruned = PetService.ReconcileSlots(player, factory, openCount)
	if pruned > 0 then
		savePets(player.UserId)
		PetService.Publish(player)
		warn(("[PetService] %s: удалено %d питомцев вне открытых слотов (%s)")
			:format(player.Name, pruned, factory))
	end
end

-- ═══════════════════════════════════════════════════════════════
--  API ПОКУПКИ ПИТОМЦА (v6.2.1) — точка входа для следующего шага
-- ═══════════════════════════════════════════════════════════════
-- Механику покупки (UI панель цеха + списание валюты + RemoteEvent)
-- реализуем вместе в v6.3. Сейчас — контракт и проверки без побочных
-- эффектов. В RemoteEvent НЕ заведён: путь покупки откроем вместе с UI.

-- Проверки без побочных эффектов: сессия жива, цех/слот валидны,
-- слот открыт (по кэшу openCounts от SlotService), слот пуст.
function PetService.CanPlacePet(player: Player, factory: any, slot: any): (boolean, string)
	local st = player and roster[player.UserId]
	if not st then return false, "no_session" end
	if factory ~= "Money" and factory ~= "Research" and factory ~= "Upgrade" then
		return false, "bad_factory"
	end
	if type(slot) ~= "number" or slot % 1 ~= 0 or slot < 1 or slot > S.Count then
		return false, "bad_slot"
	end
	local open = (st.openCounts and st.openCounts[factory]) or 0
	if slot > open then return false, "slot_locked" end
	if st.pets[factory][slot] ~= nil then return false, "occupied" end
	return true, "ok"
end

-- Размещает (покупает) питомца в открытом слоте. Вызывать ТОЛЬКО
-- с сервера — в v6.3 это будет обработчик RemoteEvent после успешного
-- списания валюты. Возвращает питомца или nil, reason.
function PetService.PlacePet(player: Player, factory: string, slot: number)
	local ok, reason = PetService.CanPlacePet(player, factory, slot)
	if not ok then
		return nil, reason
	end
	local st = roster[player.UserId]
	local pet = hatch(st.pets, factory, slot)
	savePets(player.UserId)
	PetService.Publish(player)
	print(("[PetService] %s разместил питомца: %s [%s] в %s, слот %d")
		:format(player.Name, pet.name, pet.r, factory, slot))
	return pet
end

-- ═══════════════════════════════════════════════════════════════
--  РЕПЛИКАЦИЯ РОСТЕРА КЛИЕНТУ (JSON в StringValue)
-- ═══════════════════════════════════════════════════════════════

function PetService.Publish(player: Player)
	local st = roster[player.UserId]
	if not st or not remotesFolder then return end
	local sv = remotesFolder:FindFirstChild("Roster_" .. player.UserId)
	if not sv then
		sv = Instance.new("StringValue")
		sv.Name = "Roster_" .. player.UserId
		sv.Parent = remotesFolder
	end
	sv.Value = HttpService:JSONEncode(st.pets)
end

-- ═══════════════════════════════════════════════════════════════
--  ЖИЗНЕННЫЙ ЦИКЛ ИГРОКА
-- ═══════════════════════════════════════════════════════════════

-- Зовёт SlotService.bindPlayer ПОСЛЕ загрузки купленных мест:
-- openCounts — сколько мест реально открыто по сейву.
-- v6.2.1: НИКАКОГО автовылупления — пустые открытые слоты ждут
-- покупки питомца; здесь только валидация и подчистка сирот.
function PetService.InitPlayer(player: Player, openCounts: { [string]: number })
	local pets = loadPets(player)
	roster[player.UserId] = {
		player = player,
		pets = pets,
		openCounts = table.clone(openCounts),
	}
	local fixed, dropped = PetService.ValidateData(pets, openCounts)
	for _, f in ipairs(FACTORIES) do
		PetService.ReconcileSlots(player, f, openCounts[f] or S.OpenCount)
	end
	savePets(player.UserId)
	PetService.Publish(player)
	if fixed + dropped > 0 then
		warn(("[PetService] %s: сейв исправлен (%d), выброшено (%d)")
			:format(player.Name, fixed, dropped))
	end
end

function PetService.ReleasePlayer(player: Player)
	roster[player.UserId] = nil
	lastAction[player.UserId] = nil
	if remotesFolder then
		local sv = remotesFolder:FindFirstChild("Roster_" .. player.UserId)
		if sv then sv:Destroy() end -- клиент увидит удаление и уберёт модели
	end
end

function PetService.isInitialized(player: Player): boolean
	return roster[player.UserId] ~= nil
end

-- ═══════════════════════════════════════════════════════════════
--  ДЕЙСТВИЯ ИГРОКА (переименование — только пресет)
-- ═══════════════════════════════════════════════════════════════

local function onPetEvent(player: Player, action: any, factory: any, slot: any)
	if action ~= "rerollName" then return end
	local now = os.clock()
	if lastAction[player.UserId] and now - lastAction[player.UserId] < 1 then return end
	if factory ~= "Money" and factory ~= "Research" and factory ~= "Upgrade" then return end
	if type(slot) ~= "number" or slot % 1 ~= 0 or slot < 1 or slot > S.Count then return end
	local st = roster[player.UserId]
	if not st then return end
	local pet = st.pets[factory] and st.pets[factory][slot]
	if not pet then return end
	lastAction[player.UserId] = now
	pet.name = uniqueName(st.pets)
	savePets(player.UserId)
	PetService.Publish(player)
end

-- ═══════════════════════════════════════════════════════════════
--  СТАРТ
-- ═══════════════════════════════════════════════════════════════

function PetService.start(_mapFolder: Instance?)
	remotesFolder = ReplicatedStorage:FindFirstChild("PetFactoryRemotes")
	if not remotesFolder then
		remotesFolder = Instance.new("Folder")
		remotesFolder.Name = "PetFactoryRemotes"
		remotesFolder.Parent = ReplicatedStorage
	end
	local ev = remotesFolder:FindFirstChild("PetEvent")
	if not ev then
		ev = Instance.new("RemoteEvent")
		ev.Name = "PetEvent"
		ev.Parent = remotesFolder
	end
	(ev :: RemoteEvent).OnServerEvent:Connect(onPetEvent)

	-- Игроки, уже на сервере (Studio/hot reload): реальный init выполняет
	-- SlotService.bindPlayer — ему нужны открытые места из сейва.
	Players.PlayerRemoving:Connect(function(player)
		PetService.ReleasePlayer(player)
	end)

	local speciesCount = 0
	for _, f in ipairs(FACTORIES) do speciesCount += #CFG.Species[f] end
	local rarityCount = 0
	for _ in CFG.Rarities do rarityCount += 1 end
	print(("[PetService] %s: видов %d · редкостей %d · имён %d · рендер %s — OK")
		:format(CFG.Version, speciesCount, rarityCount, #CFG.Names, CFG.RenderMode))
end

-- ═══════════════════════════════════════════════════════════════
--  ПУБЛИЧНЫЙ API (тесты и отладка)
-- ═══════════════════════════════════════════════════════════════

-- Ростер игрока: { [цех] = { [слот] = pet } } или nil, если не инициализирован.
function PetService.GetPets(player: Player): any?
	local st = roster[player.UserId]
	return st and st.pets or nil
end

function PetService.GetPet(player: Player, factory: string, slot: number): any?
	local pets = PetService.GetPets(player)
	return pets and pets[factory] and pets[factory][slot] or nil
end

-- JSON-ростер, как его видит клиент (для проверок репликации).
function PetService.GetRosterJSON(player: Player): string?
	if not remotesFolder then return nil end
	local sv = remotesFolder:FindFirstChild("Roster_" .. player.UserId)
	return sv and sv.Value or nil
end

return PetService
