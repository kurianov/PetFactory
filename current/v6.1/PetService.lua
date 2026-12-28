--!nonstrict
--[[
	PetService v6.2 «pet entities» — НАСТОЯЩИЕ СУЩНОСТИ ПИТОМЦЕВ.
	Путь: ServerScriptService/PetService  (ModuleScript, 10-й скрипт)
	Запуск из ServerMain (Script) — ДО SlotService.start:
		local PetService = require(ServerScriptService.PetService)
		PetService.start(Map)

	Что делает
	---------
	1) v8.25 «8 питомцев-покровителей по концепции»: у каждого открытого слота
	   цеха живёт один из восьми универсальных питомцев (Patrons: Котик,
	   Собачка, Попугай, Рыбка, Панда, Лисёнок, Кролик, Лягушка), русское имя
	   (пресет), ступень эволюции (RarityOrder: Common → Rare → Epic →
	   Legendary → Mythical) и уровень. Производительность НЕ хранится в сейве
	   и считается сервером:
	     Pct = (basePct + 10 × stage + researchBonus) × (1 + 0.10 × (lvl − 1))
	     Power = Pct × 0.1  (10% = 1.0 — масштаб эффектов цехов).
	   Название питомца на ступени эволюции — evolve[stage + 1] (GetPetTitle).
	   Прокачка: +10% за уровень (до MaxLevel 25) за ДНК (UpgradePet), эволюция
	   на следующую ступень (+10% и новый вид) за ДНК (EvolvePet); исследования
	   (ResearchService) дают +2% за технологию всем питомцам игрока (≤ +20%).
	2) v8.27: питомцы — ЕДИНСТВЕННЫЙ источник дохода (пассивного дохода нет):
	     Money    → монеты/с = Σ Pct(%) × Vault.CoinsPerPctPerSec (0.5);
	     Research → знания/с = Σ Pct(%) × Research.PointsPerPctPerSec (0.25);
	     Upgrade  → ДНК/с    = Σ Pct(%) × Pets.DnaPerPctPerSec (0.1) + скидка на слоты.
	   Купленные яйца хранятся в сейве (pets.eggs[rarity] = количество): сначала
	   покупка в киоске (AddEgg), потом открытие (TakeEgg → PlacePet).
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
local savePets -- forward declaration: определяется ниже, после loadPets
local rollQuests -- v8.35: смена дневных заданий (определена ниже), нужна в Publish

-- v8.34: сезонное яйцо («Season1») — особый ключ в pets.eggs; его питомец
-- получает ступень Season.Rarity с шансом MythicalChance стать Mythical.
local SEASON = MapConfig.Season or {}
local SEASON_KEY = "Season1"
local function isEggKey(rarity: any): boolean
	return type(rarity) == "string" and (CFG.Rarities[rarity] ~= nil or rarity == SEASON_KEY)
end
local GLOBAL = nil -- v8.34: OrderedDataStore мирового рейтинга (nil в Studio без публикации)
do
	local rcfg = MapConfig.Rating
	if rcfg and rcfg.GlobalStore then
		local ok, store = pcall(function()
			return game:GetService("DataStoreService"):GetOrderedDataStore(rcfg.GlobalStore)
		end)
		if ok then GLOBAL = store end
	end
end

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

-- v8.25: питомец-покровитель по id (все 8 покровителей универсальны — любой
-- может жить в любой лаборатории).
local function findPatron(spId: any)
	if type(spId) ~= "string" then return nil end
	for _, sp in ipairs(CFG.Patrons or {}) do
		if sp.id == spId then return sp end
	end
	return nil
end

local function isSpecies(factory: string, spId: any): boolean
	return findPatron(spId) ~= nil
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

-- Уникальное имя в пределах РОСТЕРА игрока (все три цеха + инвентарь v8.28).
local function uniqueName(pets: any): string
	local used = {}
	for _, f in ipairs(FACTORIES) do
		for _, p in pairs(pets[f] or {}) do
			if type(p.name) == "string" then used[p.name] = true end
		end
	end
	for _, p in ipairs(pets.bag or {}) do
		if type(p) == "table" and type(p.name) == "string" then used[p.name] = true end
	end
	if type(pets.held) == "table" and type(pets.held.pet) == "table" and type(pets.held.pet.name) == "string" then
		used[pets.held.pet.name] = true
	end
	for _ = 1, 50 do
		local n = CFG.Names[rng:NextInteger(1, #CFG.Names)]
		if not used[n] then return n end
	end
	-- Все пресеты заняты (нестандартный сейв) — навешиваем номер.
	return CFG.Names[rng:NextInteger(1, #CFG.Names)] .. " " .. tostring(rng:NextInteger(2, 99))
end

-- ═══════════════════════════════════════════════════════════════
--  ПРОИЗВОДИТЕЛЬНОСТЬ, МОЩНОСТЬ И МНОЖИТЕЛИ (только сервер)
-- ═══════════════════════════════════════════════════════════════

local function rarityStage(pet: any): number
	local r = CFG.Rarities[type(pet) == "table" and pet.r or "Common"] or CFG.Rarities.Common
	local last = math.max(#(CFG.RarityOrder or { "Common" }), 1) - 1
	return math.clamp(math.floor(tonumber(r and r.stage) or 0), 0, last)
end

-- v8.25: производительность по концепции, % :
--   (база вида + 10% за каждую ступень редкости + бонус исследований) × (1 + 10% × (ур − 1))
function PetService.GetPetProductivity(pet: any, researchBonusPct: number?, boostMult: number?): number
	if type(pet) ~= "table" then return 0 end
	local patron = findPatron(pet.sp)
	if not patron then return 0 end
	local stage = rarityStage(pet)
	local lvl = math.clamp(math.floor(tonumber(pet.lvl) or 1), 1, CFG.MaxLevel)
	local bonus = math.clamp(tonumber(researchBonusPct) or 0, 0, CFG.ResearchBonusMaxPct or 0)
	-- v8.33: ДНК-улучшение магазина — постоянный +10% к базе этого питомца
	local dnaBonus = math.clamp(tonumber(pet.bonus) or 0, 0, CFG.DnaUpgradeBonusPct or 10)
	local basePct = (patron.basePct or 0) + (CFG.RarityBonusPct or 10) * stage + bonus + dnaBonus
	local mult = tonumber(boostMult) or 1
	return basePct * (1 + CFG.LevelGain * (lvl - 1)) * mult
end

-- Мощность для экономики цехов: 10% производительности = 1.0 (PowerPerPct 0.1).
function PetService.GetPetPower(pet: any, researchBonusPct: number?, boostMult: number?): number
	return CFG.BasePower * PetService.GetPetProductivity(pet, researchBonusPct, boostMult) * (CFG.PowerPerPct or 0.1)
end

-- Название питомца на его ступени эволюции (концепция: имя меняется при эволюции).
function PetService.GetPetTitle(pet: any): string
	local patron = type(pet) == "table" and findPatron(pet.sp) or nil
	if not patron then return "Питомец" end
	local evolveList = patron.evolve or { patron.ru or "Питомец" }
	local idx = math.clamp(rarityStage(pet) + 1, 1, #evolveList)
	return evolveList[idx] or patron.ru or "Питомец"
end

-- Следующая ступень эволюции (редкость) или nil на Mythical.
function PetService.GetNextRarity(rarity: any): string?
	local order = CFG.RarityOrder or {}
	local stage = rarityStage({ r = rarity })
	local nxt = order[stage + 2]
	if nxt and CFG.Rarities[nxt] then return nxt end
	return nil
end

-- v8.33: БУСТЫ МАГАЗИНА (донат-модель концепции). Сроки хранятся в сейве
-- питомцев: pets.boosts = { research = unix-время окончания, vip = unix }.
local BOOST_KEYS = { research = "ResearchBoost", vip = "VipBoost" }
local function boostCfg(name: any): any?
	if type(MapConfig.Shop) == "table" then return MapConfig.Shop[name] end
	return nil
end

-- Множитель бустов: 1 + 0.05 (активен буст исследования) + 0.20 (активен VIP Буст).
function PetService.GetBoostMult(player: Player?, now: number?): number
	local st = player and roster[player.UserId]
	if not st then return 1 end
	local t = now or os.time()
	local boosts = st.pets.boosts
	local mult = 1
	if type(boosts) == "table" then
		for key, cfgName in pairs(BOOST_KEYS) do
			local untilT = tonumber(boosts[key]) or 0
			if untilT > t then
				local cfg = boostCfg(cfgName)
				mult += (cfg and tonumber(cfg.mult)) or 0
			end
		end
	end
	return mult
end

-- Сроки бустов (unix-время окончания): { research = 0|unix, vip = 0|unix }.
function PetService.GetBoosts(player: Player?): any
	local st = player and roster[player.UserId]
	local out = { research = 0, vip = 0 }
	local boosts = st and st.pets and st.pets.boosts
	if type(boosts) == "table" then
		out.research = tonumber(boosts.research) or 0
		out.vip = tonumber(boosts.vip) or 0
	end
	return out
end

function PetService.GetBoostLeft(player: Player?, key: string): number
	local boosts = PetService.GetBoosts(player)
	return math.max(0, (tonumber(boosts[key]) or 0) - os.time())
end

-- Продлить буст key ("research"|"vip") на seconds секунд (складывается с остатком).
function PetService.AddBoost(player: Player?, key: string, seconds: number): number
	local st = player and roster[player.UserId]
	if not st or not BOOST_KEYS[key] then return 0 end
	if type(st.pets.boosts) ~= "table" then st.pets.boosts = { research = 0, vip = 0 } end
	local now = os.time()
	local base = math.max(now, tonumber(st.pets.boosts[key]) or 0)
	st.pets.boosts[key] = base + math.max(1, math.floor(seconds))
	savePets(player.UserId)
	PetService.Publish(player)
	return st.pets.boosts[key]
end

local function sumPower(st, factory: string): number
	local s = 0
	local bonus = (st and st.researchBonus) or 0
	local mult = PetService.GetBoostMult(st and st.player)
	for _, pet in pairs((st and st.pets and st.pets[factory]) or {}) do
		s += PetService.GetPetPower(pet, bonus, mult)
	end
	return s
end

-- v8.27: сумма производительностей (%) питомцев цеха с учётом бонуса исследований.
local function sumPct(st, factory: string): number
	local s = 0
	local bonus = (st and st.researchBonus) or 0
	local mult = PetService.GetBoostMult(st and st.player)
	for _, pet in pairs((st and st.pets and st.pets[factory]) or {}) do
		s += PetService.GetPetProductivity(pet, bonus, mult)
	end
	return s
end

-- v8.27: ПИТОМЦЫ — ЕДИНСТВЕННЫЙ ИСТОЧНИК ДОХОДА (пассивного базового дохода
-- и вклада открытых мест больше нет). Доход в секунду на каждой фабрике:
--   Money    → монеты/с = Σ Pct(%) питомцев банка × MapConfig.Vault.CoinsPerPctPerSec
--   Research → знания/с = Σ Pct(%) питомцев лабы  × MapConfig.Research.PointsPerPctPerSec
--   Upgrade  → ДНК/с    = Σ Pct(%) питомцев башни × Pets.DnaPerPctPerSec
-- Пустой цех = 0 в секунду; чем выше производительность (ступень, уровень,
-- бонус исследований), тем больше доход.
function PetService.GetPctSum(player: Player?, factory: string): number
	local st = player and roster[player.UserId]
	if not st then return 0 end
	return sumPct(st, factory)
end

-- v8.34: бонус полноты коллекции (музей) — множитель дохода 1 + bonus.
function PetService.GetCoinsPerSec(player: Player?): number
	return PetService.GetPctSum(player, "Money") * ((MapConfig.Vault and MapConfig.Vault.CoinsPerPctPerSec) or 0) * (1 + PetService.GetCollectionBonus(player))
end

function PetService.GetResearchPerSec(player: Player?): number
	return PetService.GetPctSum(player, "Research") * ((MapConfig.Research and MapConfig.Research.PointsPerPctPerSec) or 0) * (1 + PetService.GetCollectionBonus(player))
end

function PetService.GetDnaPerSec(player: Player?): number
	return PetService.GetPctSum(player, "Upgrade") * (CFG.DnaPerPctPerSec or 0) * (1 + PetService.GetCollectionBonus(player))
end

-- v8.33: суммарная производительность всех питомцев игрока (рейтинг фабрик).
function PetService.GetTotalPct(player: Player?): number
	local st = player and roster[player.UserId]
	if not st then return 0 end
	return sumPct(st, "Money") + sumPct(st, "Research") + sumPct(st, "Upgrade")
end

-- Устаревшие множители (v6.2–v8.26): в v8.27 доход считается напрямую от
-- суммы % (GetCoinsPerSec / GetResearchPerSec / GetDnaPerSec) и не используются.
function PetService.GetIncomeMultiplier(player: Player?): number
	local st = player and roster[player.UserId]
	if not st then return 1 end
	return 1 + math.min(sumPower(st, "Money") * CFG.Effects.Money.perPower,
		CFG.MaxEffectBonus - 1)
end

function PetService.GetResearchSpeedMultiplier(player: Player?): number
	local st = player and roster[player.UserId]
	if not st then return 1 end
	return 1 + math.min(sumPower(st, "Research") * CFG.Effects.Research.perPower,
		CFG.MaxEffectBonus - 1)
end

function PetService.GetSlotPriceMultiplier(player: Player?): number
	local st = player and roster[player.UserId]
	if not st then return 1 end
	return 1 - math.min(sumPower(st, "Upgrade") * CFG.Effects.Upgrade.perPower,
		CFG.MaxDiscount)
end

-- v8.25: бонус исследований ко всем питомцам игрока (0..ResearchBonusMaxPct).
-- Его выставляет ResearchService: +ResearchStepPct за каждую открытую технологию.
function PetService.GetResearchBonus(player: Player?): number
	local st = player and roster[player.UserId]
	return (st and st.researchBonus) or 0
end

function PetService.SetResearchBonus(player: Player?, pct: number)
	local st = player and roster[player.UserId]
	if not st then return end
	local bonus = math.clamp(tonumber(pct) or 0, 0, CFG.ResearchBonusMaxPct or 0)
	if st.researchBonus ~= bonus then
		st.researchBonus = bonus
		PetService.Publish(player)
	end
end

-- ═══════════════════════════════════════════════════════════════
--  ДНК-ПРОКАЧКА (биологическая лаборатория, концепция v8.25)
-- ═══════════════════════════════════════════════════════════════

-- v8.27: ДНК в leaderstats (видно в списке игроков как «DNA»).
local function ensureDnaValue(player: Player?, dna: number)
	if not player or not player.Parent then return end
	local stats = player:FindFirstChild("leaderstats")
	if not stats then
		stats = Instance.new("Folder")
		stats.Name = "leaderstats"
		stats.Parent = player
	end
	local v = stats:FindFirstChild("DNA")
	if not v then
		v = Instance.new("IntValue")
		v.Name = "DNA"
		v.Parent = stats
	end
	local whole = math.floor(tonumber(dna) or 0)
	if v.Value ~= whole then v.Value = whole end
end

function PetService.GetDna(player: Player?): number
	local st = player and roster[player.UserId]
	local dna = st and st.pets and tonumber(st.pets.dna)
	return (dna and dna > 0) and dna or 0
end

-- Начислить ДНК (в игре ДНК приносят питомцы башни Upgrade — DnaPerPctPerSec;
-- AddDna остаётся для наград/отладки; возвращает новый баланс).
function PetService.AddDna(player: Player?, amount: number): number
	local st = player and roster[player.UserId]
	if not st then return 0 end
	local add = math.max(0, tonumber(amount) or 0)
	st.pets.dna = PetService.GetDna(player) + add
	ensureDnaValue(player, st.pets.dna)
	savePets(player.UserId)
	return st.pets.dna
end

-- Стоимость следующего уровня (L → L+1) и следующей ступени эволюции в ДНК.
function PetService.GetLevelUpCost(pet: any): number
	local lvl = math.clamp(math.floor(tonumber(type(pet) == "table" and pet.lvl or 1) or 1), 1, CFG.MaxLevel)
	if lvl >= CFG.MaxLevel then return 0 end
	return math.floor((CFG.DnaLevelBase or 40) * ((CFG.DnaLevelGrowth or 1.35) ^ (lvl - 1)) + 0.5)
end

function PetService.GetEvolveCost(pet: any): number
	local stage = rarityStage(pet)
	local last = math.max(#(CFG.RarityOrder or { "Common" }), 1) - 1
	if stage >= last then return 0 end
	return math.floor((CFG.DnaEvolveBase or 250) * ((CFG.DnaEvolveGrowth or 2.2) ^ stage) + 0.5)
end

local function getPet(player: Player?, factory: any, slot: any)
	local st = player and roster[player.UserId]
	if not st then return nil, "no_session" end
	if factory ~= "Money" and factory ~= "Research" and factory ~= "Upgrade" then return nil, "bad_factory" end
	if type(slot) ~= "number" or slot % 1 ~= 0 or slot < 1 or slot > S.Count then return nil, "bad_slot" end
	return st.pets[factory] and st.pets[factory][slot] or nil, "empty"
end

-- Прокачка уровня за ДНК: +1 уровень (+10% производительности), до MaxLevel.
function PetService.UpgradePet(player: Player, factory: string, slot: number): (boolean, string)
	local pet, why = getPet(player, factory, slot)
	if not pet then return false, why end
	local lvl = math.clamp(math.floor(tonumber(pet.lvl) or 1), 1, CFG.MaxLevel)
	if lvl >= CFG.MaxLevel then return false, "max_level" end
	local cost = PetService.GetLevelUpCost(pet)
	if PetService.GetDna(player) < cost then return false, "not_enough_dna" end
	roster[player.UserId].pets.dna -= cost
	ensureDnaValue(player, roster[player.UserId].pets.dna)
	pet.lvl = lvl + 1
	savePets(player.UserId)
	PetService.Publish(player)
	return true, "ok"
end

-- Эволюция за ДНК: следующая ступень редкости (+10% и новый вид/название).
function PetService.EvolvePet(player: Player, factory: string, slot: number): (boolean, string)
	local pet, why = getPet(player, factory, slot)
	if not pet then return false, why end
	local nxt = PetService.GetNextRarity(pet.r)
	if not nxt then return false, "max_rarity" end
	local cost = PetService.GetEvolveCost(pet)
	if PetService.GetDna(player) < cost then return false, "not_enough_dna" end
	roster[player.UserId].pets.dna -= cost
	ensureDnaValue(player, roster[player.UserId].pets.dna)
	pet.r = nxt
	savePets(player.UserId)
	PetService.Publish(player)
	return true, "ok"
end

-- v8.33: «ДНК-улучшение» магазина (Shop.DnaUpgrade) — питомцу в руках
-- постоянный +10% к базе (один раз на питомца). Возвращает (pet, "ok") | (nil, reason).
function PetService.ApplyDnaUpgrade(player: Player?): (any?, string)
	local st = player and roster[player.UserId]
	if not st then return nil, "no_session" end
	local held = st.pets.held
	if type(held) ~= "table" or held.kind ~= "pet" or type(held.pet) ~= "table" then return nil, "hold_pet" end
	local maxBonus = CFG.DnaUpgradeBonusPct or 10
	if (tonumber(held.pet.bonus) or 0) >= maxBonus then return nil, "already_upgraded" end
	held.pet.bonus = maxBonus
	savePets(player.UserId)
	PetService.Publish(player)
	return held.pet, "ok"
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
function savePets(userId: number)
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
local LEGACY_RARITY = { Uncommon = "Rare" } -- v8.25: старая редкость → ступень концепции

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
			-- v8.25: старые редкости (Uncommon) переводим в ближайшую ступень концепции.
			if type(pet) == "table" and type(pet.r) == "string" and CFG.Rarities[pet.r] == nil then
				local legacy = LEGACY_RARITY[pet.r]
				if legacy and CFG.Rarities[legacy] then
					pet.r = legacy
					fixed += 1
				end
			end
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
				-- v8.33: бонус ДНК-улучшения (0..DnaUpgradeBonusPct) — только валидное число
				if pet.bonus ~= nil and (type(pet.bonus) ~= "number" or pet.bonus <= 0 or pet.bonus > (CFG.DnaUpgradeBonusPct or 10)) then
					pet.bonus = nil
					fixed += 1
				end
				-- v8.34: сезонный (лимитированный) питомец: season = номер сезона
				if pet.season ~= nil and (type(pet.season) ~= "number" or pet.season < 1 or pet.season % 1 ~= 0 or pet.season > 999) then
					pet.season = nil
					fixed += 1
				end
			end
		end
	end

	-- v8.33: сроки бустов магазина и коллекция музея (sp:rarity = true).
	if type(pets.boosts) ~= "table" then
		pets.boosts = { research = 0, vip = 0 } -- новый игрок: бустов нет — норма
	else
		for _, k in ipairs({ "research", "vip" }) do
			local v = tonumber(pets.boosts[k])
			if not v or v < 0 then
				pets.boosts[k] = 0
				fixed += 1
			end
		end
	end
	if type(pets.collection) ~= "table" then
		pets.collection = {}
	else
		for code in pairs(pets.collection) do
			local sp, r = string.match(tostring(code), "^([%a]+):([%a]+)$")
			if not (sp and r and CFG.Rarities[r] ~= nil and isSpecies("Money", sp)) then
				pets.collection[code] = nil
				fixed += 1
			end
		end
	end

	-- v8.34: коллекция сезонов (pets.seasonal[N][sp:rarity]), скин цеха, спутник, задания.
	if type(pets.seasonal) ~= "table" then
		pets.seasonal = {}
	else
		for sk, tbl in pairs(pets.seasonal) do
			if type(tbl) ~= "table" or not string.match(tostring(sk), "^%d+$") then
				pets.seasonal[sk] = nil
				fixed += 1
			else
				for code in pairs(tbl) do
					local sp, r = string.match(tostring(code), "^([%a]+):([%a]+)$")
					if not (sp and r and CFG.Rarities[r] ~= nil and isSpecies("Money", sp)) then
						tbl[code] = nil
						fixed += 1
					end
				end
			end
		end
	end
	if type(pets.skin) ~= "string" or pets.skin == "" then
		pets.skin = "classic"
	elseif type(MapConfig.Skins) ~= "table" or type(MapConfig.Skins[pets.skin]) ~= "table" then
		pets.skin = "classic"
		fixed += 1
	end
	if pets.companion ~= nil and type(pets.companion) ~= "number" then
		pets.companion = nil
		fixed += 1
	end
	-- v8.36: игрушечные оружия: pets.weapons = { Bat = true, ... }, pets.weapon = id|nil
	local W = MapConfig.Weapons
	if type(pets.weapons) ~= "table" then
		pets.weapons = {}
	else
		for id, v in pairs(pets.weapons) do
			local def = if type(id) == "string" and type(W) == "table" then W[id] else nil
			if type(def) ~= "table" or def.id ~= id or v ~= true then
				pets.weapons[id] = nil
				fixed += 1
			end
		end
	end
	if type(pets.weapon) ~= "string" or pets.weapon == "" or pets.weapons[pets.weapon] ~= true then
		if pets.weapon ~= nil then fixed += 1 end
		pets.weapon = nil
	end
	if type(pets.quests) ~= "table" then
		pets.quests = { day = "", streak = 0, best = 0, progress = {}, done = {}, claimed = {} }
	else
		local q = pets.quests
		if type(q.day) ~= "string" then q.day = "" end
		if type(q.streak) ~= "number" or q.streak < 0 or q.streak % 1 ~= 0 then q.streak = 0 end
		if type(q.best) ~= "number" or q.best < 0 or q.best % 1 ~= 0 then q.best = 0 end
		for _, k in ipairs({ "progress", "done", "claimed" }) do
			if type(q[k]) ~= "table" then q[k] = {} end
		end
	end

	-- v8.28: инвентарь — bag (список вылупленных, но не поставленных питомцев)
	-- и held (предмет в руках: { kind = "egg", rarity } | { kind = "pet", pet }).
	local function checkBagPet(p: any): boolean
		if type(p) ~= "table" then return false end
		if type(p.r) == "string" and CFG.Rarities[p.r] == nil then
			local legacy = LEGACY_RARITY[p.r]
			if legacy and CFG.Rarities[legacy] then p.r = legacy; fixed += 1 end
		end
		if not (isSpecies("Money", p.sp) and type(p.r) == "string" and CFG.Rarities[p.r] ~= nil) then return false end
		if type(p.lvl) ~= "number" or p.lvl < 1 or p.lvl > CFG.MaxLevel or p.lvl % 1 ~= 0 then
			p.lvl = 1
			fixed += 1
		end
		local chars = if type(p.name) == "string" and utf8 then utf8.len(p.name) else nil
		if chars == nil or chars < 1 or chars > CFG.NameMaxLen then
			p.name = uniqueName(pets)
			fixed += 1
		end
		if type(p.born) ~= "number" then
			p.born = os.time()
			fixed += 1
		end
		if p.bonus ~= nil and (type(p.bonus) ~= "number" or p.bonus <= 0 or p.bonus > (CFG.DnaUpgradeBonusPct or 10)) then
			p.bonus = nil
			fixed += 1
		end
		if p.season ~= nil and (type(p.season) ~= "number" or p.season < 1 or p.season % 1 ~= 0 or p.season > 999) then
			p.season = nil
			fixed += 1
		end
		if type(p.id) == "number" then
			if type(pets.collection) ~= "table" then pets.collection = {} end
			pets.collection[p.sp .. ":" .. p.r] = true
			if p.season then
				if type(pets.seasonal) ~= "table" then pets.seasonal = {} end
				local sk = tostring(p.season)
				if type(pets.seasonal[sk]) ~= "table" then pets.seasonal[sk] = {} end
				pets.seasonal[sk][p.sp .. ":" .. p.r] = true
			end
		end
		return true
	end
	if type(pets.bag) ~= "table" then
		pets.bag = {} -- новый игрок: сумка пуста — это норма, не «починка»
	end
	local bagOk, nextId, usedIds = {}, 1, {}
	for _, p in ipairs(pets.bag) do
		if checkBagPet(p) then
			if type(p.id) == "number" and p.id % 1 == 0 and p.id >= 1 and not usedIds[p.id] then
				usedIds[p.id] = true
			else
				p.id = nil
			end
			table.insert(bagOk, p)
		else
			dropped += 1
		end
	end
	for _, p in ipairs(bagOk) do
		if p.id == nil then
			while usedIds[nextId] do nextId += 1 end
			p.id = nextId
			usedIds[nextId] = true
			fixed += 1
		end
	end
	pets.bag = bagOk

	local held = pets.held
	if type(held) == "table" then
		if held.kind == "egg" then
			if not isEggKey(held.rarity) then
				pets.held = nil
				fixed += 1
			end
		elseif held.kind == "pet" then
			if checkBagPet(held.pet) then
				if type(held.pet.id) ~= "number" or usedIds[held.pet.id] then
					while usedIds[nextId] do nextId += 1 end
					held.pet.id = nextId
					usedIds[nextId] = true
					fixed += 1
				end
			else
				pets.held = nil
				fixed += 1
			end
		else
			pets.held = nil
			fixed += 1
		end
	elseif held ~= nil then
		pets.held = nil
		fixed += 1
	end
	-- v8.34: спутник — только питомец из сумки
	if pets.companion ~= nil then
		local okc = false
		for _, pp in ipairs(pets.bag) do
			if pp.id == pets.companion then okc = true break end
		end
		if not okc then pets.companion = nil end
	end
	return fixed, dropped
end

-- ═══════════════════════════════════════════════════════════════
--  ПОДЧИСТКА СО СЛОТАМИ (автовылупления больше нет)
-- ═══════════════════════════════════════════════════════════════

-- v8.25: opts (только сервер/тесты) — { sp = "Cat", r = "Rare", lvl = 5 }.
local function hatch(pets: any, factory: string, slot: number, opts: any?)
	opts = type(opts) == "table" and opts or {}
	local pool = CFG.Species[factory] or CFG.Patrons
	local sp = (opts.sp and findPatron(opts.sp)) or pool[rng:NextInteger(1, #pool)]
	local rar = (type(opts.r) == "string" and CFG.Rarities[opts.r]) and opts.r or rollRarity()
	local lvl = math.clamp(math.floor(tonumber(opts.lvl) or 1), 1, CFG.MaxLevel)
	local pet = {
		sp = sp.id,
		r = rar,
		lvl = lvl,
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

-- v8.26: первое свободное ОТКРЫТОЕ место для новорождённого питомца (яйцо из
-- киоска). Выбирается цех, где меньше всего питомцев; при равенстве порядок
-- FACTORIES: Money → Research → Upgrade. nil — свободных открытых мест нет.
function PetService.FindFreeSlot(player: Player): (string?, number?)
	local st = player and roster[player.UserId]
	if not st then return nil end
	local bestFactory, bestSlot, bestCount = nil, nil, math.huge
	for _, f in ipairs(FACTORIES) do
		local open = math.clamp((st.openCounts and st.openCounts[f]) or 0, 0, S.Count)
		local pets = st.pets[f] or {}
		local count, free = 0, nil
		for s = 1, open do
			if pets[s] ~= nil then
				count += 1
			elseif not free then
				free = s
			end
		end
		if free and count < bestCount then
			bestFactory, bestSlot, bestCount = f, free, count
		end
	end
	return bestFactory, bestSlot
end

-- Размещает (покупает) питомца в открытом слоте. Вызывать ТОЛЬКО
-- с сервера — в v6.3 это будет обработчик RemoteEvent после успешного
-- списания валюты. Возвращает питомца или nil, reason.
function PetService.PlacePet(player: Player, factory: string, slot: number, opts: any?)
	local ok, reason = PetService.CanPlacePet(player, factory, slot)
	if not ok then
		return nil, reason
	end
	local st = roster[player.UserId]
	local pet = hatch(st.pets, factory, slot, opts)
	savePets(player.UserId)
	PetService.Publish(player)
	print(("[PetService] %s разместил питомца: %s [%s] «%s» · %.0f%% в %s, слот %d")
		:format(player.Name, pet.name, pet.r, PetService.GetPetTitle(pet),
			PetService.GetPetProductivity(pet, st.researchBonus or 0), factory, slot))
	return pet
end

-- v8.26: убрать питомца из слота (скупка в палатке «ПРОДАЖА ПИТОМЦЕВ»).
-- Возвращает снятого питомца (или nil, reason); слот остаётся открытым и
-- пустым — в него можно купить следующее яйцо.
function PetService.RemovePet(player: Player, factory: string, slot: number): (any?, string)
	local pet, why = getPet(player, factory, slot)
	if not pet then return nil, why end
	roster[player.UserId].pets[factory][slot] = nil
	savePets(player.UserId)
	PetService.Publish(player)
	return pet, "ok"
end

-- ═══════════════════════════════════════════════════════════════
--  РЕПЛИКАЦИЯ РОСТЕРА КЛИЕНТУ (JSON в StringValue)
-- ═══════════════════════════════════════════════════════════════

-- v8.33: leaderstats.Power — рейтинг фабрики (суммарная производительность
-- всех питомцев игрока, %); виден в списке игроков Roblox.
local function ensurePowerValue(player: Player?, power: number)
	if not player or not player.Parent then return end
	local stats = player:FindFirstChild("leaderstats")
	if not stats then
		stats = Instance.new("Folder")
		stats.Name = "leaderstats"
		stats.Parent = player
	end
	local v = stats:FindFirstChild("Power")
	if not v then
		v = Instance.new("IntValue")
		v.Name = "Power"
		v.Parent = stats
	end
	local whole = math.floor(tonumber(power) or 0)
	if v.Value ~= whole then v.Value = whole end
end

function PetService.Publish(player: Player)
	local st = roster[player.UserId]
	if not st or not remotesFolder then return end
	local sv = remotesFolder:FindFirstChild("Roster_" .. player.UserId)
	if not sv then
		sv = Instance.new("StringValue")
		sv.Name = "Roster_" .. player.UserId
		sv.Parent = remotesFolder
	end
	-- v8.25: в JSON кроме цехов — ДНК и бонус исследований (для подписи % на клиенте).
	-- v8.27: ещё и купленные неоткрытые яйца (eggs[rarity] = количество).
	-- v8.28: инвентарь — bag (вылупленные питомцы) и held (предмет в руках).
	-- v8.33: сроки бустов магазина (boosts = unix), коллекция музея (collection)
	-- и рейтинг фабрики (power = суммарная производительность, %).
	-- v8.35: если наступил новый день (00:00 UTC) — задания сбрасываются сразу в ростере,
	-- не дожидаясь первого действия игрока
	if type(rollQuests) == "function" then
		local _, rolled = rollQuests(st)
		if rolled then st.questsDirty = true end
	end
	local totalPct = PetService.GetTotalPct(player)
	local payload = {
		Money = st.pets.Money, Research = st.pets.Research, Upgrade = st.pets.Upgrade,
		dna = PetService.GetDna(player), bonus = st.researchBonus or 0,
		eggs = st.pets.eggs or {},
		bag = st.pets.bag or {},
		held = st.pets.held,
		boosts = PetService.GetBoosts(player),
		collection = st.pets.collection or {},
		power = math.floor(totalPct + 0.5),
		-- v8.34: сезоны, спутник, задания, скин цеха, очки и бонус музея
		seasonal = st.pets.seasonal or {},
		companion = st.pets.companion,
		quests = st.pets.quests,
		skin = st.pets.skin or "classic",
		museumPoints = PetService.GetCollectionPoints(player),
		collectionBonus = PetService.GetCollectionBonus(player),
		-- v8.36: игрушечные оружия (купленные и надетое — видно всем клиентам)
		weapons = st.pets.weapons or {},
		weapon = st.pets.weapon or "",
	}
	sv.Value = HttpService:JSONEncode(payload)
	ensurePowerValue(player, totalPct)
	-- v8.34: мировой рейтинг (OrderedDataStore) — не чаще UpdateEvery секунд
	task.spawn(function() PetService.UpdateGlobalPower(player) end)
end

-- ═══════════════════════════════════════════════════════════════
--  v8.34: МУЗЕЙ (очки, бонус), СКИНЫ ЦЕХОВ, СПУТНИК, СЕЗОНЫ
-- ═══════════════════════════════════════════════════════════════

-- Очки музея = число открытых видов коллекции (pets.collection, 0…40).
function PetService.GetCollectionPoints(player: Player?): number
	local st = player and roster[player.UserId]
	local col = st and st.pets and st.pets.collection
	local n = 0
	if type(col) == "table" then
		for _, v in pairs(col) do if v then n += 1 end end
	end
	return n
end

-- Бонус полноты коллекции: +BonusPerStep за каждые CollectionStep очков (≤ BonusMax).
function PetService.GetCollectionBonus(player: Player?): number
	local cfg = MapConfig.Skins
	if type(cfg) ~= "table" then return 0 end
	local points = PetService.GetCollectionPoints(player)
	local steps = math.floor(points / math.max(1, math.floor(cfg.CollectionStep or 5)))
	return math.min(cfg.BonusMax or 0, steps * (cfg.BonusPerStep or 0))
end

function PetService.GetSeasonal(player: Player?): any
	local out = {}
	local st = player and roster[player.UserId]
	local sea = st and st.pets and st.pets.seasonal
	if type(sea) == "table" then
		for sk, tbl in pairs(sea) do
			if type(tbl) == "table" then
				out[sk] = {}
				for code, v in pairs(tbl) do if v then out[sk][code] = true end end
			end
		end
	end
	return out
end

-- Скин цеха: pets.skin (id из MapConfig.Skins). Возвращает (skin, points).
function PetService.GetSkin(player: Player?): (string, number)
	local st = player and roster[player.UserId]
	local skin = (st and st.pets and st.pets.skin) or "classic"
	return skin, PetService.GetCollectionPoints(player)
end

-- Выбрать скин: открыт, если очков музея ≥ Skins[id].points. (ok, reason)
function PetService.SetSkin(player: Player?, id: any): (boolean, string)
	local st = player and roster[player.UserId]
	if not st then return false, "no_session" end
	local cfg = type(id) == "string" and type(MapConfig.Skins) == "table" and MapConfig.Skins[id] or nil
	if type(cfg) ~= "table" then return false, "bad_skin" end
	local points = PetService.GetCollectionPoints(player)
	if points < (tonumber(cfg.points) or 0) then return false, "locked" end
	if st.pets.skin ~= id then
		st.pets.skin = id
		savePets(player.UserId)
		PetService.Publish(player)
	end
	return true, "ok"
end

-- Спутник: id питомца из сумки (или nil — снять). Питомец остаётся в сумке.
function PetService.GetCompanion(player: Player?): any?
	local st = player and roster[player.UserId]
	local id = st and st.pets and st.pets.companion
	if id == nil then return nil end
	for _, p in ipairs(PetService.GetBag(player)) do
		if p.id == id then return p end
	end
	return nil
end

function PetService.SetCompanion(player: Player?, petId: any): (any?, string)
	local st = player and roster[player.UserId]
	if not st then return nil, "no_session" end
	if petId == nil or petId == 0 then
		st.pets.companion = nil
		savePets(player.UserId)
		PetService.Publish(player)
		return true, "cleared"
	end
	if type(petId) ~= "number" then return nil, "bad_pet" end
	for _, p in ipairs(PetService.GetBag(player)) do
		if p.id == petId then
			st.pets.companion = petId
			savePets(player.UserId)
			PetService.Publish(player)
			return p, "ok"
		end
	end
	return nil, "no_pet"
end

-- ═══════════════════════════════════════════════════════════════
--  v8.36: ИГРУШЕЧНЫЕ ОРУЖИЯ (палатка «ИГРУШЕЧНОЕ ОРУЖИЕ», бой — KioskService)
-- ═══════════════════════════════════════════════════════════════

local function weaponDef(id: any): any?
	local W = MapConfig.Weapons
	if type(id) == "string" and type(W) == "table" then
		local d = W[id]
		if type(d) == "table" and d.id == id then return d end
	end
	return nil
end

function PetService.GetWeapons(player: Player?): any
	local out = {}
	local st = player and roster[player.UserId]
	for id, v in pairs((st and st.pets and st.pets.weapons) or {}) do
		if v then out[id] = true end
	end
	return out
end

function PetService.GetWeapon(player: Player?): string
	local st = player and roster[player.UserId]
	return (st and st.pets and st.pets.weapon) or ""
end

-- Выдать оружие id (покупка в палатке). (ok, reason): "already" — уже было.
function PetService.OwnWeapon(player: Player?, id: any): (boolean, string)
	local st = player and roster[player.UserId]
	if not st then return false, "no_session" end
	if not weaponDef(id) then return false, "bad_weapon" end
	if type(st.pets.weapons) ~= "table" then st.pets.weapons = {} end
	if st.pets.weapons[id] then return true, "already" end
	st.pets.weapons[id] = true
	savePets(player.UserId)
	PetService.Publish(player)
	return true, "ok"
end

-- Надеть оружие id (nil/"" — убрать). (ok, reason): "already", "not_owned", "bad_weapon".
function PetService.SetWeapon(player: Player?, id: any): (boolean, string)
	local st = player and roster[player.UserId]
	if not st then return false, "no_session" end
	if id == nil or id == "" then
		if st.pets.weapon == nil then return true, "already" end
		st.pets.weapon = nil
		savePets(player.UserId)
		PetService.Publish(player)
		return true, "ok"
	end
	if not weaponDef(id) then return false, "bad_weapon" end
	if not (type(st.pets.weapons) == "table" and st.pets.weapons[id] == true) then return false, "not_owned" end
	if st.pets.weapon == id then return true, "already" end
	st.pets.weapon = id
	savePets(player.UserId)
	PetService.Publish(player)
	return true, "ok"
end

-- ═══════════════════════════════════════════════════════════════
--  v8.34: ЕЖЕДНЕВНЫЕ ЗАДАНИЯ И СТРИК
-- ═══════════════════════════════════════════════════════════════

local function questDay(offsetDays: number?): string
	return os.date("!%Y-%m-%d", os.time() + (offsetDays or 0) * 86400)
end

local function findQuest(id: any): any?
	local qcfg = MapConfig.Quests
	for _, q in ipairs((qcfg and qcfg.List) or {}) do
		if q.id == id then return q end
	end
	return nil
end

-- Смена дня (00:00 UTC): сброс прогресса; стрик растёт, если вчера игрок
-- тоже был активен (day == вчера), иначе начинается с 1.
function rollQuests(st): (any, boolean)
	local pets = st.pets
	local q = pets.quests
	if type(q) ~= "table" then
		q = { day = "", streak = 0, best = 0, progress = {}, done = {}, claimed = {} }
		pets.quests = q
	end
	local today = questDay(0)
	if q.day ~= today then
		local yesterday = questDay(-1)
		if q.day == yesterday and (q.streak or 0) > 0 then
			q.streak = q.streak + 1
		else
			q.streak = 1
		end
		if q.streak > (q.best or 0) then q.best = q.streak end
		q.day = today
		q.progress = {}
		q.done = {}
		q.claimed = {}
		return q, true
	end
	return q, false
end

-- Состояние заданий (с учётом смены дня). Возвращает таблицу-копию для клиента/логики.
function PetService.GetQuests(player: Player?): any?
	local st = player and roster[player.UserId]
	if not st then return nil end
	local q = rollQuests(st)
	local function copy(t) local o = {} for k, v in pairs(t or {}) do o[k] = v end return o end
	return { day = q.day, streak = q.streak or 0, best = q.best or 0,
		progress = copy(q.progress), done = copy(q.done), claimed = copy(q.claimed) }
end

-- Засчитать событие id (hatch/place/sell/evolve) в дневное задание.
function PetService.AddQuestProgress(player: Player?, id: string, n: number?)
	local st = player and roster[player.UserId]
	if not st then return end
	local q = rollQuests(st)
	local cfg = findQuest(id)
	if not cfg or q.done[id] or q.claimed[id] then return end
	local cur = tonumber(q.progress[id]) or 0
	cur = cur + math.max(1, math.floor(tonumber(n) or 1))
	q.progress[id] = cur
	if cur >= (tonumber(cfg.target) or 1) then q.done[id] = true end
	st.questsDirty = true
	PetService.Publish(player)
end

-- Забрать награду за выполненное задание. Возвращает (ok, cfg|reason, streak).
function PetService.ClaimQuest(player: Player?, id: any): (boolean, any, number)
	local st = player and roster[player.UserId]
	if not st then return false, "no_session", 0 end
	local q = rollQuests(st)
	local cfg = findQuest(id)
	if not cfg then return false, "bad_quest", 0 end
	if not q.done[id] then return false, "not_done", q.streak or 0 end
	if q.claimed[id] then return false, "already", q.streak or 0 end
	q.claimed[id] = true
	savePets(player.UserId)
	PetService.Publish(player)
	return true, cfg, q.streak or 1
end

-- ═══════════════════════════════════════════════════════════════
--  v8.34: ГЛОБАЛЬНЫЙ РЕЙТИНГ (OrderedDataStore)
-- ═══════════════════════════════════════════════════════════════

local globalCache = { at = 0, list = nil }

function PetService.HasGlobalStore(): boolean
	return GLOBAL ~= nil
end

-- Записать Power игрока в мировой рейтинг (ключ "<userId>|<name>"). Троттлинг UpdateEvery с.
function PetService.UpdateGlobalPower(player: Player?, force: boolean?)
	if not GLOBAL or not player or not player.Parent then return end
	local st = roster[player.UserId]
	if not st then return end
	local now = os.clock()
	local every = (MapConfig.Rating and MapConfig.Rating.UpdateEvery) or 25
	if not force and st.lastGlobal and now - st.lastGlobal < every then return end
	st.lastGlobal = now
	local value = math.floor(PetService.GetTotalPct(player) + 0.5)
	local key = tostring(player.UserId) .. "|" .. player.Name
	pcall(function() GLOBAL:SetAsync(key, value) end)
end

-- Мировой топ: { { name, pct }, ... } или nil, если DataStore недоступен.
function PetService.GetGlobalTop(limit: number?, force: boolean?): { any }?
	if not GLOBAL then return nil end
	local now = os.clock()
	local rcfg = MapConfig.Rating or {}
	local ttl = rcfg.TopCacheSec or 10
	if not force and globalCache.list and now - globalCache.at < ttl then return globalCache.list end
	local lim = math.clamp(math.floor(tonumber(limit) or rcfg.GlobalTop or 50), 1, 100)
	local ok, pages = pcall(function() return GLOBAL:GetSortedAsync(false, lim) end)
	if not ok or not pages then return globalCache.list end
	local ok2, entries = pcall(function() return pages:GetCurrentPage() end)
	if not ok2 or type(entries) ~= "table" then return globalCache.list end
	local list = {}
	for _, e in ipairs(entries) do
		-- ключ "<userId>|<name>": в Lua-паттернах нет альтернации, экранируем '|'
		local name = string.match(tostring(e.key or ""), "^%-?%d+%|(.+)$")
		if name then
			table.insert(list, { name = name, pct = math.floor(tonumber(e.value) or 0) })
		end
	end
	globalCache.list = list
	globalCache.at = now
	return list
end

-- v8.33: коллекция музея (копия): { ["Cat:Common"] = true, ... }.
function PetService.GetCollection(player: Player?): any
	local out = {}
	local st = player and roster[player.UserId]
	local col = st and st.pets and st.pets.collection
	if type(col) == "table" then
		for code, v in pairs(col) do if v then out[code] = true end end
	end
	return out
end

-- ═══════════════════════════════════════════════════════════════
--  КУПЛЕННЫЕ ЯЙЦА (v8.27): «сначала купил — потом открыл»
--  Хранятся в сейве питомцев ключом "eggs": eggs[rarity] = количество
--  неоткрытых яиц этой ступени (Common/Rare/Epic/Legendary/Mythical).
-- ═══════════════════════════════════════════════════════════════

local function normalizeEggs(pets: any): number
	local fixed = 0
	if type(pets.eggs) ~= "table" then
		pets.eggs = {} -- новый игрок: запас яиц пуст — это норма, не «починка»
	end
	for r, n in pairs(pets.eggs) do
		if type(r) ~= "string" or not isEggKey(r) or type(n) ~= "number" or n < 0 or n % 1 ~= 0 then
			pets.eggs[r] = nil
			fixed += 1
		end
	end
	return fixed
end

-- Копия таблицы купленных яиц { [rarity] = count } (только ненулевые).
function PetService.GetEggs(player: Player?): any
	local out = {}
	local st = player and roster[player.UserId]
	local eggs = st and st.pets and st.pets.eggs
	if type(eggs) == "table" then
		for r, n in pairs(eggs) do
			if type(n) == "number" and n > 0 then out[r] = n end
		end
	end
	return out
end

function PetService.GetEggCount(player: Player?, rarity: string): number
	local eggs = PetService.GetEggs(player)
	return tonumber(eggs[rarity]) or 0
end

-- Положить купленное яйцо в запас игрока (KioskService.BuyEgg). Возвращает
-- новое количество яиц этой ступени (0 — игрок не инициализирован/ступень битая).
function PetService.AddEgg(player: Player?, rarity: string, count: number?): number
	local st = player and roster[player.UserId]
	if not st or not isEggKey(rarity) then return 0 end
	local add = math.max(1, math.floor(tonumber(count) or 1))
	st.pets.eggs[rarity] = (tonumber(st.pets.eggs[rarity]) or 0) + add
	savePets(player.UserId)
	PetService.Publish(player)
	return st.pets.eggs[rarity]
end

-- Взять одно яйцо ступени из запаса (v8.28: используется при возврате яйца
-- из рук в инвентарь). false — яйца нет.
function PetService.TakeEgg(player: Player?, rarity: string): boolean
	local st = player and roster[player.UserId]
	if not st or not isEggKey(rarity) then return false end
	local have = tonumber(st.pets.eggs[rarity]) or 0
	if have <= 0 then return false end
	st.pets.eggs[rarity] = have - 1
	savePets(player.UserId)
	PetService.Publish(player)
	return true
end

-- ═══════════════════════════════════════════════════════════════
--  ИНВЕНТАРЬ И РУКИ (v8.28): «купил яйцо → взял → ЛКМ открыл →
--  питомец в инвентаре → взял питомца → подошёл к свободному месту →
--  E → питомец на месте и приносит валюту».
--  В сейве питомцев: bag (массив питомцев) и held (предмет в руках).
-- ═══════════════════════════════════════════════════════════════

-- Копия сумки (вылупленные питомцы, ещё не поставленные на место).
function PetService.GetBag(player: Player?): { any }
	local out = {}
	local st = player and roster[player.UserId]
	local bag = st and st.pets and st.pets.bag
	if type(bag) == "table" then
		for _, p in ipairs(bag) do
			if type(p) == "table" then table.insert(out, p) end
		end
	end
	return out
end

-- Предмет в руках: { kind = "egg", rarity } | { kind = "pet", pet } | nil.
function PetService.GetHeld(player: Player?): any
	local st = player and roster[player.UserId]
	return st and st.pets and st.pets.held or nil
end

-- Вернуть предмет из рук в инвентарь (яйцо → запас, питомец → сумка).
local function releaseHeld(st)
	local held = st.pets.held
	if type(held) ~= "table" then return false end
	if held.kind == "egg" and isEggKey(held.rarity) then
		st.pets.eggs[held.rarity] = (tonumber(st.pets.eggs[held.rarity]) or 0) + 1
	elseif held.kind == "pet" and type(held.pet) == "table" then
		table.insert(st.pets.bag, held.pet)
	end
	st.pets.held = nil
	return true
end

-- Взять яйцо ступени из запаса в руки (если в руках было что-то другое — оно
-- возвращается в инвентарь). Возвращает (ok, reason).
function PetService.TakeEggToHand(player: Player?, rarity: string): (boolean, string)
	local st = player and roster[player.UserId]
	if not st then return false, "no_session" end
	if not isEggKey(rarity) then return false, "bad_rarity" end
	local have = tonumber(st.pets.eggs[rarity]) or 0
	if have <= 0 then return false, "no_egg" end
	releaseHeld(st)
	st.pets.eggs[rarity] = have - 1
	st.pets.held = { kind = "egg", rarity = rarity }
	savePets(player.UserId)
	PetService.Publish(player)
	return true, "ok"
end

-- Взять питомца из сумки в руки по его id. Возвращает (ok, reason).
function PetService.TakePetToHand(player: Player?, petId: any): (boolean, string)
	local st = player and roster[player.UserId]
	if not st then return false, "no_session" end
	local bag = st.pets.bag
	local idx = nil
	for i, p in ipairs(bag) do
		if type(p) == "table" and p.id == petId then idx = i break end
	end
	if not idx then return false, "no_pet" end
	releaseHeld(st)
	local pet = table.remove(bag, idx)
	st.pets.held = { kind = "pet", pet = pet }
	savePets(player.UserId)
	PetService.Publish(player)
	return true, "ok"
end

-- Убрать предмет из рук обратно в инвентарь.
function PetService.PutBackHeld(player: Player?): (boolean, string)
	local st = player and roster[player.UserId]
	if not st then return false, "no_session" end
	if not releaseHeld(st) then return false, "empty_hands" end
	savePets(player.UserId)
	PetService.Publish(player)
	return true, "ok"
end

-- Создать нового питомца в сумке (spId, ступень rarity, уровень) — так яйцо
-- превращается в питомца инвентаря. Возвращает pet или nil.
-- v8.30: наибольший id питомца у игрока (слоты всех цехов + сумка + руки) —
-- новые id не конфликтуют со снятыми с мест питомцами.
local function maxPetId(st): number
	local maxId = 0
	for _, f in ipairs(FACTORIES) do
		for _, p in pairs(st.pets[f] or {}) do
			local id = type(p) == "table" and tonumber(p.id)
			if id and id > maxId then maxId = id end
		end
	end
	for _, p in ipairs(st.pets.bag or {}) do
		local id = type(p) == "table" and tonumber(p.id)
		if id and id > maxId then maxId = id end
	end
	if type(st.pets.held) == "table" and type(st.pets.held.pet) == "table" then
		local id = tonumber(st.pets.held.pet.id)
		if id and id > maxId then maxId = id end
	end
	return maxId
end

local function addBagPet(st, player: Player, spId: string, rarity: string, lvl: number?, season: number?): any?
	local patron = findPatron(spId)
	if not patron or CFG.Rarities[rarity] == nil then return nil end
	local bag = st.pets.bag
	local pet = {
		id = maxPetId(st) + 1,
		sp = patron.id,
		r = rarity,
		lvl = math.clamp(math.floor(tonumber(lvl) or 1), 1, CFG.MaxLevel),
		name = uniqueName(st.pets),
		born = os.time(),
		season = season, -- v8.34: номер сезона для лимитированного питомца (nil — обычный)
	}
	table.insert(bag, pet)
	-- v8.33: коллекция музея — каждый вылупленный вид попадает в альбом
	if type(st.pets.collection) ~= "table" then st.pets.collection = {} end
	st.pets.collection[patron.id .. ":" .. rarity] = true
	-- v8.34: сезонная коллекция (★ в музее)
	if season then
		if type(st.pets.seasonal) ~= "table" then st.pets.seasonal = {} end
		local sk = tostring(season)
		if type(st.pets.seasonal[sk]) ~= "table" then st.pets.seasonal[sk] = {} end
		st.pets.seasonal[sk][patron.id .. ":" .. rarity] = true
	end
	return pet
end

-- Открыть яйцо, которое сейчас в руках: яйцо исчезает, в сумке появляется
-- питомец РОВНО его ступени (spId — случайный вид от KioskService).
-- Возвращает (pet, eggRarity) или (nil, reason); сохраняет и публикует ростер.
function PetService.HatchHeldEgg(player: Player?, spId: string): (any?, any)
	local st = player and roster[player.UserId]
	if not st then return nil, "no_session" end
	local held = st.pets.held
	if type(held) ~= "table" or held.kind ~= "egg" then return nil, "no_egg" end
	local rarity = held.rarity
	if not isEggKey(rarity) then
		st.pets.held = nil
		return nil, "bad_rarity"
	end
	-- v8.34: сезонное яйцо — ступень Season.Rarity, с шансом MythicalChance → Mythical
	local finalRarity = rarity
	local season = nil
	if rarity == SEASON_KEY then
		season = math.floor(tonumber(SEASON.Number) or 1)
		local base = SEASON.Rarity or "Legendary"
		if CFG.Rarities[base] == nil then base = "Legendary" end
		finalRarity = base
		local myth = tonumber(SEASON.MythicalChance) or 0
		if myth > 0 and rng:NextNumber() < myth and CFG.Rarities.Mythical ~= nil then
			finalRarity = "Mythical"
		end
	end
	local pet = addBagPet(st, player, spId, finalRarity, 1, season)
	if not pet then return nil, "bad_pet" end
	st.pets.held = nil
	savePets(player.UserId)
	PetService.Publish(player)
	return pet, rarity
end

-- Поставить питомца из рук на открытое свободное место factory/slot.
-- Возвращает (pet, "ok") или (nil, reason): hold_pet — в руках не питомец,
-- slot_locked — место не открыто, occupied — место занято.
function PetService.PlaceHeld(player: Player, factory: any, slot: any): (any?, string)
	local st = player and roster[player.UserId]
	if not st then return nil, "no_session" end
	local held = st.pets.held
	if type(held) ~= "table" or held.kind ~= "pet" or type(held.pet) ~= "table" then
		return nil, "hold_pet"
	end
	local ok, why = PetService.CanPlacePet(player, factory, slot)
	if not ok then return nil, why end
	local pet = held.pet
	st.pets[factory][slot] = pet
	st.pets.held = nil
	savePets(player.UserId)
	PetService.Publish(player)
	return pet, "ok"
end

-- v8.30: снять питомца с места обратно в инвентарь (сумку). Питомец
-- возвращается с тем же именем/ступенью/уровнем, место освобождается;
-- если в руках был другой питомец — он остаётся в руках.
-- Возвращает (pet, "ok") или (nil, reason): empty — на месте никого нет.
function PetService.UnplacePet(player: Player, factory: any, slot: any): (any?, string)
	local st = player and roster[player.UserId]
	if not st then return nil, "no_session" end
	if factory ~= "Money" and factory ~= "Research" and factory ~= "Upgrade" then return nil, "bad_factory" end
	if type(slot) ~= "number" or slot % 1 ~= 0 or slot < 1 or slot > S.Count then return nil, "bad_slot" end
	local pets = st.pets[factory]
	local pet = pets and pets[slot]
	if type(pet) ~= "table" then return nil, "empty" end
	pets[slot] = nil
	-- id должен быть уникален среди сумки и рук: у питомцев, поставленных
	-- через PlacePet/старые сейвы, id мог не быть или совпасть — выдаём новый
	local used = {}
	for _, p in ipairs(st.pets.bag or {}) do
		if type(p) == "table" and p.id ~= nil then used[p.id] = true end
	end
	if type(st.pets.held) == "table" and type(st.pets.held.pet) == "table" and st.pets.held.pet.id ~= nil then
		used[st.pets.held.pet.id] = true
	end
	if pet.id == nil or used[pet.id] then
		pet.id = maxPetId(st) + 1
	end
	table.insert(st.pets.bag, pet)
	savePets(player.UserId)
	PetService.Publish(player)
	return pet, "ok"
end

-- v8.33: ОБМЕН ПИТОМЦАМИ (трейдинг, концепция «обмен лучшими с друзьями»).
-- Оба питомца лежат в сумках (bag) игроков A и B. Сначала оба изымаются,
-- затем каждый переезжает к новому хозяину с новым id (без конфликтов);
-- коллекция музея нового владельца пополняется. Возвращает
-- (petОтA_для_B, petОтB_для_A, "ok") или (nil, nil, reason).
function PetService.SwapBagPets(playerA: Player?, idA: any, playerB: Player?, idB: any): (any?, any?, string)
	if not (playerA and playerB) or playerA == playerB then return nil, nil, "bad_players" end
	local stA, stB = roster[playerA.UserId], roster[playerB.UserId]
	if not (stA and stB) then return nil, nil, "no_session" end
	local idxA, idxB = nil, nil
	for i, p in ipairs(stA.pets.bag or {}) do
		if type(p) == "table" and p.id == idA then idxA = i break end
	end
	for i, p in ipairs(stB.pets.bag or {}) do
		if type(p) == "table" and p.id == idB then idxB = i break end
	end
	if not idxA or not idxB then return nil, nil, "pet_missing" end
	local petFromA = table.remove(stA.pets.bag, idxA)
	local petFromB = table.remove(stB.pets.bag, idxB)
	petFromA.id = maxPetId(stB) + 1
	petFromB.id = maxPetId(stA) + 1
	table.insert(stB.pets.bag, petFromA)
	table.insert(stA.pets.bag, petFromB)
	if type(stB.pets.collection) ~= "table" then stB.pets.collection = {} end
	if type(stA.pets.collection) ~= "table" then stA.pets.collection = {} end
	stB.pets.collection[petFromA.sp .. ":" .. petFromA.r] = true
	stA.pets.collection[petFromB.sp .. ":" .. petFromB.r] = true
	savePets(playerA.UserId)
	savePets(playerB.UserId)
	PetService.Publish(playerA)
	PetService.Publish(playerB)
	return petFromA, petFromB, "ok"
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
	if type(pets.dna) ~= "number" or pets.dna < 0 then
		pets.dna = 0
	end
	local eggsFixed = normalizeEggs(pets) -- v8.27: запас купленных яиц
	roster[player.UserId] = {
		player = player,
		pets = pets,
		openCounts = table.clone(openCounts),
		researchBonus = 0,
		dnaFrac = 0,     -- v8.27: дробная часть ДНК, копится тиками
		dnaDirty = false, -- v8.27: есть несохранённый доход ДНК
	}
	local fixed, dropped = PetService.ValidateData(pets, openCounts)
	fixed += eggsFixed
	for _, f in ipairs(FACTORIES) do
		PetService.ReconcileSlots(player, f, openCounts[f] or S.OpenCount)
	end
	ensureDnaValue(player, pets.dna)
	savePets(player.UserId)
	PetService.Publish(player)
	if fixed + dropped > 0 then
		warn(("[PetService] %s: сейв исправлен (%d), выброшено (%d)")
			:format(player.Name, fixed, dropped))
	end
end

function PetService.ReleasePlayer(player: Player)
	local st = roster[player.UserId]
	if st then
		pcall(function() PetService.UpdateGlobalPower(player, true) end)
	end
	if st and (st.dnaDirty or st.questsDirty) then savePets(player.UserId) end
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

	-- v8.27: ДНК-доход башни (цех Upgrade). Питомцы башни приносят
	-- DnaPerPctPerSec ДНК в секунду за каждый 1% производительности; пустая
	-- башня — 0. Целая ДНК сразу видна в leaderstats.DNA, дробная копится в
	-- st.dnaFrac; в DataStore пишется не чаще раза в 10 секунд (и при выходе).
	task.spawn(function()
		local DT = 0.25
		local saveTimer = 0
		while true do
			task.wait(DT)
			for userId, st in pairs(roster) do
				local player = st.player
				if player and player.Parent then
					local rate = PetService.GetDnaPerSec(player)
					if rate > 0 then
						st.dnaFrac = (st.dnaFrac or 0) + rate * DT
						local whole = math.floor(st.dnaFrac)
						if whole > 0 then
							st.dnaFrac -= whole
							st.pets.dna = PetService.GetDna(player) + whole
							st.dnaDirty = true
							ensureDnaValue(player, st.pets.dna)
						end
					end
				end
			end
			saveTimer += DT
			if saveTimer >= 10 then
				saveTimer = 0
				for userId, st in pairs(roster) do
					if (st.dnaDirty or st.questsDirty) and st.player and st.player.Parent then
						st.dnaDirty = false
						st.questsDirty = false
						savePets(userId)
					end
				end
			end
		end
	end)

	local speciesCount = #(CFG.Patrons or {})
	local rarityCount = 0
	for _ in CFG.Rarities do rarityCount += 1 end
	print(("[PetService] %s: питомцев-покровителей %d · ступеней %d · имён %d · рендер %s — OK")
		:format(CFG.Version, speciesCount, rarityCount, #CFG.Names, CFG.RenderMode))
	local seasonNo = tonumber(SEASON.Number) or 0
	print(string.format("[PetService] фичи: сезон %d «%s» (до %s) · заданий %d · спутник %d $ + %d ДНК / %d с · скинов %d · мировой рейтинг %s — OK",
		seasonNo, tostring(SEASON.Name or "—"), os.date("!%d.%m.%Y", (tonumber(SEASON.Start) or 0) + (tonumber(SEASON.Days) or 0) * 86400),
		#((MapConfig.Quests and MapConfig.Quests.List) or {}), (MapConfig.Companion and MapConfig.Companion.Coins) or 0,
		(MapConfig.Companion and MapConfig.Companion.Dna) or 0, (MapConfig.Companion and MapConfig.Companion.Period) or 0,
		#((MapConfig.Skins and MapConfig.Skins.Order) or {}), if GLOBAL then "подключён" else "локальный (Studio)"))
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
