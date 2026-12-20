--!nonstrict
--[[
	PlotService v6.1 — назначение личных участков (10 игроков ↔ 10 участков).
	Путь: ServerScriptService/PlotService  (ModuleScript)
	Запуск из ServerScriptService/ServerMain (Script):
		local PlotService = require(script.Parent.PlotService)
		PlotService.start(workspace.Map)

	В v6.1 обновлены интерьерные сборщики и визуальный бюджет; API владения и схема DataStore сохранены.

Что делает:
	  1) при заходе игрока выдаёт ему СВОБОДНЫЙ участок (по возможности — тот же, что в прошлый раз);
	  2) ставит игроку RespawnLocation = его участок → он всегда спавнится «у себя»;
	  3) подписывает тотем (имя владельца, эмблема, онлайн/офлайн);
	  4) связывает телепорт-пады хаба с участками;
	  5) освобождает участок при выходе и сохраняет выбор в DataStore.

	События (для остальных сервисов):
	  • PlotService.plotClaimed(index, player) — участок заняли;
	  • PlotService.plotReleased(index, player) — участок освободили.

	Зависимости: ReplicatedStorage/Shared/MapConfig и /PlotBuilder
]]

local Players = game:GetService("Players")
local DataStoreService = game:GetService("DataStoreService")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local MapConfig = require(ReplicatedStorage.Shared.MapConfig)
local PlotBuilder = require(ReplicatedStorage.Shared.PlotBuilder)

-- DataStore в НЕопубликованном месте (локальный Studio) бросает ошибку —
-- поэтому инициализация обёрнута в pcall: карта соберётся и без хранилища.
local STORE = nil
do
	local ok, store = pcall(function()
		return DataStoreService:GetDataStore("PetFactory_Plots_v1")
	end)
	if ok then
		STORE = store
	else
		warn("[PlotService] DataStore недоступен (Studio без публикации) — выбор участка не сохраняется.")
	end
end

local PlotService = {}

local plots: { [number]: Model } = {}
local ownerByIndex: { [number]: number } = {}   -- index -> userId
local indexByUser: { [number]: number } = {}    -- userId -> index

local plotClaimed = Instance.new("BindableEvent") -- PlotService.plotClaimed:Fire(index, player)
PlotService.plotClaimed = plotClaimed.Event
local plotReleased = Instance.new("BindableEvent") -- PlotService.plotReleased:Fire(index, player)
PlotService.plotReleased = plotReleased.Event

-- ───────────────────────────────────────────────────────────────
--  ИНИЦИАЛИЗАЦИЯ
-- ───────────────────────────────────────────────────────────────
function PlotService.init(mapFolder: Instance)
	local folder = mapFolder:FindFirstChild("Plots")
	if not folder then
		warn("[PlotService] Нет workspace.Map.Plots")
		return
	end
	for i = 1, MapConfig.Plots.Count do
		local plot = folder:FindFirstChild(string.format("Plot_%02d", i))
		if plot and plot:IsA("Model") then
			plots[i] = plot
		else
			warn("[PlotService] Не найден участок", i)
		end
	end
	print(string.format("[PlotService] Инициализировано участков: %d", #plots))
end

-- ───────────────────────────────────────────────────────────────
--  ХРАНИЛИЩЕ: закреплённый участок игрока
-- ───────────────────────────────────────────────────────────────
local function loadPreferredIndex(userId: number): number?
	if not STORE then return nil end
	local ok, value = pcall(function()
		return STORE:GetAsync("plot_" .. userId)
	end)
	if ok and typeof(value) == "number" then
		return value
	end
	return nil
end

local function savePreferredIndex(userId: number, index: number)
	if not STORE then return end
	pcall(function()
		STORE:SetAsync("plot_" .. userId, index)
	end)
end

-- ───────────────────────────────────────────────────────────────
--  ВЫБОР УЧАСТКА
-- ───────────────────────────────────────────────────────────────
local function firstFreeIndex(): number?
	for i = 1, MapConfig.Plots.Count do
		if plots[i] and ownerByIndex[i] == nil then
			return i
		end
	end
	return nil
end

local function pickIndex(userId: number): number?
	local preferred = loadPreferredIndex(userId)
	if preferred and plots[preferred] and ownerByIndex[preferred] == nil then
		return preferred
	end
	return firstFreeIndex()
end

-- ───────────────────────────────────────────────────────────────
--  ЗАНЯТИЕ / ОСВОБОЖДЕНИЕ
-- ───────────────────────────────────────────────────────────────
local function applyOwnerVisuals(index: number, player: Player?)
	local plot = plots[index]
	if not plot then return end
	local accent = MapConfig.Plots.accent(index)

	PlotBuilder.setSign(plot, {
		name = player and player.Name or nil,
		emblem = string.format("%s · №%d", accent.name, index),
		online = player ~= nil,
	})

	plot:SetAttribute("OwnerUserId", player and player.UserId or 0)
	plot:SetAttribute("OwnerName", player and player.Name or "")
	plot:SetAttribute("Online", player ~= nil)
	plot:SetAttribute("Accent", accent.color)

	-- маяк участка: горит только у занятого
	local beacon = plot:FindFirstChild("PlotBeacon", true)
	if beacon and beacon:IsA("BasePart") then
		beacon.Transparency = if player then 0.35 else 0.9
		beacon.Material = if player then Enum.Material.Neon else Enum.Material.SmoothPlastic
	end
end

local function claimPlot(player: Player): number?
	local index = pickIndex(player.UserId)
	if not index then
		warn("[PlotService] Нет свободных участков для", player.Name, "— сервер переполнен")
		return nil
	end

	ownerByIndex[index] = player.UserId
	indexByUser[player.UserId] = index

	local plot = plots[index]
	local spawnPart = plot:FindFirstChild("PlotSpawn", true)
	if spawnPart and spawnPart:IsA("SpawnLocation") then
		player.RespawnLocation = spawnPart
	end

	applyOwnerVisuals(index, player)
	savePreferredIndex(player.UserId, index)
	plotClaimed:Fire(index, player)

	print(string.format("[PlotService] %s → участок %d (%s)", player.Name, index, MapConfig.Plots.accent(index).name))
	return index
end

local function releasePlot(player: Player)
	local index = indexByUser[player.UserId]
	if not index then return end
	indexByUser[player.UserId] = nil
	if ownerByIndex[index] == player.UserId then
		ownerByIndex[index] = nil
	end
	applyOwnerVisuals(index, nil) -- оффлайн: подпись бледнеет, маяк гаснет
	-- Участок снова свободен: сервисы мест питомцев возвращают базовые
	-- открытые места и гасят промпты покупки.
	plotReleased:Fire(index, player)
end

-- ───────────────────────────────────────────────────────────────
--  СПАВН ИМЕННО НА СВОЁМ УЧАСТКЕ
-- ───────────────────────────────────────────────────────────────
local function spawnAtOwnPlot(player: Player, index: number)
	if not MapConfig.Server.SpawnAtOwnPlot then return end
	local character = player.Character or player.CharacterAdded:Wait()
	local hrp = character:WaitForChild("HumanoidRootPart", 5)
	if not hrp then return end

	local plot = plots[index]
	if not plot then return end
	local target = plot:FindFirstChild("PlotSpawn", true)
	if target and target:IsA("BasePart") then
		local desired = target.CFrame + Vector3.new(0, 4, 0)
		-- телепортируем только если игрок ещё не на участке (не мешаем тем, кто уже гуляет)
		if (hrp.Position - desired.Position).Magnitude > 80 then
			hrp.CFrame = desired
		end
	end
end

-- ───────────────────────────────────────────────────────────────
--  ТЕЛЕПОРТ-ПАДЫ (хаб ⇄ участки)
-- ───────────────────────────────────────────────────────────────
local function connectTeleportPrompts()
	for _, pad in CollectionService:GetTagged("TeleportPad") do
		local prompt = pad:FindFirstChildOfClass("ProximityPrompt")
		if prompt and not prompt:GetAttribute("Connected") then
			prompt:SetAttribute("Connected", true)
			prompt.Triggered:Connect(function(player)
				local index = pad:GetAttribute("PlotIndex")
				local plot = index and plots[index]
				if not plot then return end
				if not MapConfig.Server.AllowVisitors and ownerByIndex[index] ~= player.UserId then
					return -- чужой участок закрыт
				end
				local character = player.Character
				local hrp = character and character:FindFirstChild("HumanoidRootPart")
				local target = plot:FindFirstChild("PlotSpawn", true)
				if hrp and target then
					hrp.CFrame = target.CFrame + Vector3.new(0, 5, 0)
				end
			end)
		end
	end
end

-- ───────────────────────────────────────────────────────────────
--  ЖИЗНЕННЫЙ ЦИКЛ ИГРОКА
-- ───────────────────────────────────────────────────────────────
local function onPlayerAdded(player: Player)
	local index = claimPlot(player)
	if index then
		spawnAtOwnPlot(player, index)
		player.CharacterAdded:Connect(function()
			task.wait(0.2)
			spawnAtOwnPlot(player, index)
		end)
	end
end

-- ───────────────────────────────────────────────────────────────
--  ЗАПУСК (вызывается один раз из ServerMain)
-- ───────────────────────────────────────────────────────────────
function PlotService.start(mapFolder: Instance)
	PlotService.init(mapFolder)
	connectTeleportPrompts()

	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(releasePlot)
	CollectionService:GetInstanceAddedSignal("TeleportPad"):Connect(function()
		task.defer(connectTeleportPrompts)
	end)

	-- для игроков, уже находящихся на сервере (Studio / hot reload)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end
end

-- Публичный API для остальной игры
function PlotService.getPlotModel(player: Player): Model?
	local index = indexByUser[player.UserId]
	return index and plots[index] or nil
end

function PlotService.getPlotIndex(player: Player): number?
	return indexByUser[player.UserId]
end

function PlotService.getPlotByIndex(index: number): Model?
	return plots[index]
end

function PlotService.isOwner(player: Player, index: number): boolean
	return ownerByIndex[index] == player.UserId
end

return PlotService
