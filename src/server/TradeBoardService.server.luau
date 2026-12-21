--!strict
-- TradeBoardService.server.luau
-- Server-authoritative Apprentice economy, Uncapped XP & Trade Rank leveling,
-- DataStore persistence, Live Global Leaderboard, Overhead Level/Rank Tags,
-- Player Unstuck recovery, Tool Shop, Playable Electrician Jobs,
-- 3D on-site Electrical Panels / pulsing beacons, and Career Business Split-Off.

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local PhysicsService = game:GetService("PhysicsService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapCatalog = require(Shared:WaitForChild("MapCatalog"))
local TradeJobsCatalog = require(Shared:WaitForChild("TradeJobsCatalog"))
local AudioManifest = require(Shared:WaitForChild("AudioManifest"))

--------------------------------------------------------------------------------
-- DataStore Setup (Studio-safe pcall fallback)
--------------------------------------------------------------------------------
local playerDataStore: DataStore? = nil
local globalLevelStore: OrderedDataStore? = nil
local globalCashStore: OrderedDataStore? = nil

do
	local ok1, ds1 = pcall(function()
		return DataStoreService:GetDataStore("TradesPlayerData_v1")
	end)
	if ok1 then
		playerDataStore = ds1
	end
	local ok2, ds2 = pcall(function()
		return DataStoreService:GetOrderedDataStore("TradesGlobalLevel_v1")
	end)
	if ok2 then
		globalLevelStore = ds2
	end
	local ok3, ds3 = pcall(function()
		return DataStoreService:GetOrderedDataStore("TradesGlobalCash_v1")
	end)
	if ok3 then
		globalCashStore = ds3
	end
end

--------------------------------------------------------------------------------
-- Remotes
--------------------------------------------------------------------------------
local function getOrCreateFolder(parent: Instance, name: string): Folder
	local f = parent:FindFirstChild(name)
	if f and f:IsA("Folder") then
		return f
	end
	local created = Instance.new("Folder")
	created.Name = name
	created.Parent = parent
	return created
end

local function ensureRemoteEvent(parent: Instance, name: string): RemoteEvent
	local ex = parent:FindFirstChild(name)
	if ex and ex:IsA("RemoteEvent") then
		return ex
	end
	local ev = Instance.new("RemoteEvent")
	ev.Name = name
	ev.Parent = parent
	return ev
end

local function ensureRemoteFunction(parent: Instance, name: string): RemoteFunction
	local ex = parent:FindFirstChild(name)
	if ex and ex:IsA("RemoteFunction") then
		return ex
	end
	local rf = Instance.new("RemoteFunction")
	rf.Name = name
	rf.Parent = parent
	return rf
end

local Remotes = getOrCreateFolder(ReplicatedStorage, "Remotes")
local BuyToolEvent = ensureRemoteEvent(Remotes, "BuyTool")
local AcceptJobEvent = ensureRemoteEvent(Remotes, "AcceptJob")
local CompleteJobEvent = ensureRemoteEvent(Remotes, "CompleteJob")
local SelectBranchEvent = ensureRemoteEvent(Remotes, "SelectBranch")
local SyncPlayerStateEvent = ensureRemoteEvent(Remotes, "SyncPlayerState")
local RecoverPlayerEvent = ensureRemoteEvent(Remotes, "RecoverPlayer")

local TradeBoardRemotes = getOrCreateFolder(ReplicatedStorage, "TradeBoardRemotes")
local GetGlobalLeaderboardFn = ensureRemoteFunction(TradeBoardRemotes, "GetGlobalLeaderboard")

--------------------------------------------------------------------------------
-- Player State & Leaderstats
--------------------------------------------------------------------------------
type MessageItem = {
	id: string,
	sender: string,
	time: string,
	body: string,
	unread: boolean,
	jobId: string?, -- set on customer location texts so the Phone can offer "See & Mark on Map"
}

type PlayerProgress = {
	ownedTools: { [string]: boolean },
	completedJobs: { [string]: boolean },
	jobsCompletedCount: number,
	activeJobId: string?,
	appliedJobs: { [string]: boolean },
	textDeliveredJobs: { [string]: boolean },
	textTokens: { [string]: number },
	lastCompleteAt: number?,
	lastRecoverAt: number?,
	selectedBranch: string?,
	xp: number,
	totalXp: number,
	level: number,
	rank: string,
	messages: { MessageItem },
	introSent: boolean,
	completedTutorial: boolean, -- TUTORIAL: first-login Circuit Board tutorial finished (saved in TradesPlayerData_v1)
	dataLoaded: boolean,
	dirty: boolean,
	lastSaveAt: number,
	lastLeaderboardPushAt: number,
}

local playerState: { [Player]: PlayerProgress } = {}

local function ensureLeaderstats(player: Player): Folder
	local ls = player:FindFirstChild("leaderstats")
	if ls and ls:IsA("Folder") then
		return ls
	end
	local created = Instance.new("Folder")
	created.Name = "leaderstats"
	created.Parent = player
	return created
end

local function getCashValue(player: Player): IntValue
	local ls = ensureLeaderstats(player)
	local cash = ls:FindFirstChild("Cash") :: IntValue?
	if not cash then
		cash = Instance.new("IntValue")
		cash.Name = "Cash"
		cash.Value = TradeJobsCatalog.STARTING_CASH
		cash.Parent = ls
	end
	return cash
end

local function getLevelValue(player: Player): IntValue
	local ls = ensureLeaderstats(player)
	local lv = ls:FindFirstChild("Level") :: IntValue?
	if not lv then
		lv = Instance.new("IntValue")
		lv.Name = "Level"
		lv.Value = 1
		lv.Parent = ls
	end
	return lv
end

local function getRankValue(player: Player): StringValue
	local ls = ensureLeaderstats(player)
	local rk = ls:FindFirstChild("Rank") :: StringValue?
	if not rk then
		rk = Instance.new("StringValue")
		rk.Name = "Rank"
		rk.Value = TradeJobsCatalog.GetRankForLevel(1)
		rk.Parent = ls
	end
	return rk
end

local function getRepValue(player: Player): IntValue
	local ls = ensureLeaderstats(player)
	local rep = ls:FindFirstChild("Reputation") :: IntValue?
	if not rep then
		rep = Instance.new("IntValue")
		rep.Name = "Reputation"
		rep.Value = 0
		rep.Parent = ls
	end
	return rep
end

--------------------------------------------------------------------------------
-- Visible Overhead Player Level & Rank Tag (dark frosted-glass BillboardGui)
--------------------------------------------------------------------------------
local function updateOverheadTag(player: Player, st: PlayerProgress)
	local char = player.Character
	if not char then
		return
	end
	local head = char:FindFirstChild("Head")
	if not head or not head:IsA("BasePart") then
		return
	end

	local tag = head:FindFirstChild("TradesOverheadTag") :: BillboardGui?
	if not tag then
		tag = Instance.new("BillboardGui")
		tag.Name = "TradesOverheadTag"
		tag.Adornee = head
		tag.Size = UDim2.fromOffset(184, 44)
		tag.StudsOffset = Vector3.new(0, 2.6, 0)
		tag.MaxDistance = 75
		tag.AlwaysOnTop = false
		tag.LightInfluence = 0
		tag.ResetOnSpawn = false
		tag.PlayerToHideFrom = player
		tag.Parent = head

		local pill = Instance.new("Frame")
		pill.Name = "Pill"
		pill.Size = UDim2.fromScale(1, 1)
		pill.BackgroundColor3 = Color3.fromRGB(14, 18, 26)
		pill.BackgroundTransparency = 0.18
		pill.BorderSizePixel = 0
		pill.Parent = tag

		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 10)
		corner.Parent = pill

		local stroke = Instance.new("UIStroke")
		stroke.Color = Color3.fromRGB(255, 255, 255)
		stroke.Transparency = 0.78
		stroke.Thickness = 1
		stroke.Parent = pill

		local nameLbl = Instance.new("TextLabel")
		nameLbl.Name = "NameLabel"
		nameLbl.BackgroundTransparency = 1
		nameLbl.Position = UDim2.fromOffset(8, 4)
		nameLbl.Size = UDim2.new(1, -16, 0, 18)
		nameLbl.Font = Enum.Font.GothamBold
		nameLbl.TextSize = 13
		nameLbl.TextColor3 = Color3.fromRGB(244, 247, 252)
		nameLbl.TextTruncate = Enum.TextTruncate.AtEnd
		nameLbl.Text = player.DisplayName
		nameLbl.Parent = pill

		local rankLbl = Instance.new("TextLabel")
		rankLbl.Name = "RankLabel"
		rankLbl.BackgroundTransparency = 1
		rankLbl.Position = UDim2.fromOffset(8, 22)
		rankLbl.Size = UDim2.new(1, -16, 0, 16)
		rankLbl.Font = Enum.Font.GothamBold
		rankLbl.TextSize = 11
		rankLbl.TextColor3 = Color3.fromRGB(245, 184, 46)
		rankLbl.TextTruncate = Enum.TextTruncate.AtEnd
		rankLbl.Parent = pill
	end

	local pill = tag:FindFirstChild("Pill")
	if pill then
		local nameLbl = pill:FindFirstChild("NameLabel") :: TextLabel?
		if nameLbl then
			nameLbl.Text = player.DisplayName
		end
		local rankLbl = pill:FindFirstChild("RankLabel") :: TextLabel?
		if rankLbl then
			rankLbl.Text = string.format("Lv. %d · %s", st.level, st.rank)
		end
	end
end

local function syncStatsAndAttributes(player: Player, st: PlayerProgress)
	local cash = getCashValue(player)
	local lv = getLevelValue(player)
	local rk = getRankValue(player)
	getRepValue(player)

	lv.Value = st.level
	rk.Value = st.rank

	player:SetAttribute("Cash", cash.Value)
	player:SetAttribute("TradesLevel", st.level)
	player:SetAttribute("TradesXP", st.xp)
	player:SetAttribute("TradesXPToNext", TradeJobsCatalog.XPForNextLevel(st.level))
	player:SetAttribute("TradesTotalXP", st.totalXp)
	player:SetAttribute("TradesRank", st.rank)
	if st.selectedBranch then
		player:SetAttribute("SelectedBranch", st.selectedBranch)
	end

	updateOverheadTag(player, st)
end

local function initPlayer(player: Player): PlayerProgress
	local existing = playerState[player]
	if existing then
		return existing
	end
	local st: PlayerProgress = {
		ownedTools = {},
		completedJobs = {},
		jobsCompletedCount = 0,
		activeJobId = nil,
		appliedJobs = {},
		textDeliveredJobs = {},
		textTokens = {},
		selectedBranch = nil,
		xp = 0,
		totalXp = 0,
		level = 1,
		rank = TradeJobsCatalog.GetRankForLevel(1),
		messages = {
			{
				id = TradeJobsCatalog.DAVE_INTRO_MESSAGE.id,
				sender = TradeJobsCatalog.DAVE_INTRO_MESSAGE.sender,
				time = TradeJobsCatalog.DAVE_INTRO_MESSAGE.time,
				body = TradeJobsCatalog.DAVE_INTRO_MESSAGE.body,
				unread = true,
			},
		},
		introSent = false,
		completedTutorial = false,
		dataLoaded = false,
		dirty = false,
		lastSaveAt = 0,
		lastLeaderboardPushAt = 0,
	}
	playerState[player] = st
	syncStatsAndAttributes(player, st)
	return st
end

local function buildSyncPayload(player: Player, extra: { [string]: any }?): { [string]: any }
	local st = initPlayer(player)
	local cashVal = getCashValue(player)
	local repVal = getRepValue(player)
	local payload: { [string]: any } = {
		cash = cashVal.Value,
		reputation = repVal.Value,
		level = st.level,
		xp = st.xp,
		xpToNext = TradeJobsCatalog.XPForNextLevel(st.level),
		totalXp = st.totalXp,
		rank = st.rank,
		ownedTools = st.ownedTools,
		completedJobs = st.completedJobs,
		jobsCompletedCount = st.jobsCompletedCount,
		activeJobId = st.activeJobId,
		appliedJobs = st.appliedJobs,
		textDeliveredJobs = st.textDeliveredJobs,
		selectedBranch = st.selectedBranch,
		messages = st.messages,
	}
	if extra then
		for k, v in pairs(extra) do
			payload[k] = v
		end
	end
	return payload
end

local function pushState(player: Player, extra: { [string]: any }?)
	SyncPlayerStateEvent:FireClient(player, buildSyncPayload(player, extra))
end

--------------------------------------------------------------------------------
-- DataStore Save / Load & OrderedDataStore Global Leaderboard
--------------------------------------------------------------------------------
local usernameCache: { [number]: string } = {}

local function resolveUserName(userId: number): string
	local live = Players:GetPlayerByUserId(userId)
	if live then
		usernameCache[userId] = live.DisplayName
		return live.DisplayName
	end
	local cached = usernameCache[userId]
	if cached then
		return cached
	end
	local ok, name = pcall(function()
		return Players:GetNameFromUserIdAsync(userId)
	end)
	if ok and type(name) == "string" and name ~= "" then
		usernameCache[userId] = name
		return name
	end
	return "Player #" .. tostring(userId)
end

local function pushLeaderboardScores(player: Player, st: PlayerProgress, force: boolean?)
	if player.UserId <= 0 then
		return
	end
	local now = os.clock()
	if not force and (now - st.lastLeaderboardPushAt) < 20 then
		return
	end
	st.lastLeaderboardPushAt = now
	local key = tostring(player.UserId)
	local cashVal = getCashValue(player).Value
	local levelVal = math.max(1, math.floor(st.level))

	if globalLevelStore then
		pcall(function()
			(globalLevelStore :: OrderedDataStore):SetAsync(key, levelVal)
		end)
	end
	if globalCashStore then
		pcall(function()
			(globalCashStore :: OrderedDataStore):SetAsync(key, math.max(0, math.floor(cashVal)))
		end)
	end
end

local function savePlayerData(player: Player, force: boolean?)
	local st = playerState[player]
	if not st or not playerDataStore or player.UserId <= 0 then
		return
	end
	if not force then
		if not st.dirty then
			return
		end
		if (os.clock() - st.lastSaveAt) < 15 then
			return
		end
	end
	st.lastSaveAt = os.clock()
	st.dirty = false

	local cashVal = getCashValue(player).Value
	local repVal = getRepValue(player).Value
	local data = {
		cash = cashVal,
		reputation = repVal,
		xp = st.xp,
		totalXp = st.totalXp,
		level = st.level,
		ownedTools = st.ownedTools,
		completedJobs = st.completedJobs,
		jobsCompletedCount = st.jobsCompletedCount,
		branch = st.selectedBranch,
		completedTutorial = st.completedTutorial, -- TUTORIAL
	}
	pcall(function()
		(playerDataStore :: DataStore):SetAsync("u_" .. tostring(player.UserId), data)
	end)
end

local function loadPlayerData(player: Player)
	local st = initPlayer(player)
	if not playerDataStore or player.UserId <= 0 then
		st.dataLoaded = true
		return
	end
	local ok, saved = pcall(function()
		return (playerDataStore :: DataStore):GetAsync("u_" .. tostring(player.UserId))
	end)
	st.dataLoaded = true
	if not ok or type(saved) ~= "table" or player.Parent ~= Players then
		return
	end

	local cashVal = getCashValue(player)
	local repVal = getRepValue(player)
	if type(saved.cash) == "number" then
		cashVal.Value = math.max(0, math.floor(saved.cash))
	end
	if type(saved.reputation) == "number" then
		repVal.Value = math.max(0, math.floor(saved.reputation))
	end
	if type(saved.level) == "number" then
		st.level = math.max(1, math.floor(saved.level))
	end
	if type(saved.xp) == "number" then
		st.xp = math.max(0, math.floor(saved.xp))
	end
	if type(saved.totalXp) == "number" then
		st.totalXp = math.max(0, math.floor(saved.totalXp))
	end
	st.rank = TradeJobsCatalog.GetRankForLevel(st.level)
	if type(saved.ownedTools) == "table" then
		st.ownedTools = saved.ownedTools
	end
	if type(saved.completedJobs) == "table" then
		st.completedJobs = saved.completedJobs
	end
	if type(saved.jobsCompletedCount) == "number" then
		st.jobsCompletedCount = math.max(0, math.floor(saved.jobsCompletedCount))
	end
	if type(saved.branch) == "string" then
		st.selectedBranch = saved.branch
	end
	-- TUTORIAL: restore the first-login tutorial flag (missing on older saves = not completed)
	if saved.completedTutorial == true then
		st.completedTutorial = true
	end

	syncStatsAndAttributes(player, st)
	pushState(player, nil)
end

--------------------------------------------------------------------------------
-- TUTORIAL: server-only API used by TutorialService.server.luau
-- ServerStorage/TradesTutorialAPI (BindableFunction) actions:
--   "IsLoaded"  -> boolean (this player's saved profile has finished loading)
--   "Get"       -> boolean (completedTutorial)
--   "Complete"  -> (newlyCompleted: boolean, cash: number, xp: number)
--                  Marks the tutorial complete, awards the £75 / 50 XP starter bonus once,
--                  and force-saves the profile. Calling it again never re-awards.
--------------------------------------------------------------------------------
local ServerStorage = game:GetService("ServerStorage")
local TUTORIAL_BONUS_CASH = 75
local TUTORIAL_BONUS_XP = 50

local tutorialApi = ServerStorage:FindFirstChild("TradesTutorialAPI")
if not tutorialApi then
	local bf = Instance.new("BindableFunction")
	bf.Name = "TradesTutorialAPI"
	bf.Parent = ServerStorage
	tutorialApi = bf
end

;(tutorialApi :: BindableFunction).OnInvoke = function(action: string, player: Player): ...any
	if typeof(player) ~= "Instance" or not player:IsA("Player") then
		return false
	end
	local st = initPlayer(player)
	if action == "IsLoaded" then
		return st.dataLoaded
	elseif action == "Get" then
		return st.completedTutorial
	elseif action == "Complete" then
		if st.completedTutorial then
			return false, 0, 0
		end
		st.completedTutorial = true

		-- Starter bonus: cash goes to leaderstats (saved by savePlayerData), XP uses the same
		-- uncapped level-up loop as job payouts.
		getCashValue(player).Value += TUTORIAL_BONUS_CASH
		st.xp += TUTORIAL_BONUS_XP
		st.totalXp += TUTORIAL_BONUS_XP
		while st.xp >= TradeJobsCatalog.XPForNextLevel(st.level) do
			st.xp -= TradeJobsCatalog.XPForNextLevel(st.level)
			st.level += 1
		end
		st.rank = TradeJobsCatalog.GetRankForLevel(st.level)
		syncStatsAndAttributes(player, st)
		pushState(player)

		st.dirty = true
		task.spawn(savePlayerData, player, true)
		return true, TUTORIAL_BONUS_CASH, TUTORIAL_BONUS_XP
	end
	return false
end

-- Periodic dirty-player autosave (every 90 s)
task.spawn(function()
	while true do
		task.wait(90)
		for _, p in ipairs(Players:GetPlayers()) do
			local st = playerState[p]
			if st and st.dirty then
				savePlayerData(p, false)
			end
		end
	end
end)

game:BindToClose(function()
	for _, p in ipairs(Players:GetPlayers()) do
		local st = playerState[p]
		if st then
			savePlayerData(p, true)
			pushLeaderboardScores(p, st, true)
		end
	end
end)

-- Cached Global Leaderboard (refreshed every 60 s; graceful lobby fallback in Studio)
type LeaderboardEntry = {
	userId: number,
	name: string,
	level: number,
	rank: string,
	cash: number,
}

local cachedLeaderboard = {
	mode = "lobby",
	byLevel = {} :: { LeaderboardEntry },
	byCash = {} :: { LeaderboardEntry },
}

local function buildLobbyLeaderboard(): { mode: string, byLevel: { LeaderboardEntry }, byCash: { LeaderboardEntry } }
	local entries: { LeaderboardEntry } = {}
	for _, p in ipairs(Players:GetPlayers()) do
		local st = initPlayer(p)
		table.insert(entries, {
			userId = p.UserId,
			name = p.DisplayName,
			level = st.level,
			rank = st.rank,
			cash = getCashValue(p).Value,
		})
	end

	local byLevel = table.clone(entries)
	table.sort(byLevel, function(a, b)
		if a.level ~= b.level then
			return a.level > b.level
		end
		return a.cash > b.cash
	end)

	local byCash = table.clone(entries)
	table.sort(byCash, function(a, b)
		if a.cash ~= b.cash then
			return a.cash > b.cash
		end
		return a.level > b.level
	end)

	return {
		mode = "lobby",
		byLevel = byLevel,
		byCash = byCash,
	}
end

local function refreshGlobalLeaderboard()
	if not globalLevelStore or not globalCashStore then
		cachedLeaderboard = buildLobbyLeaderboard()
		return
	end

	local okL, pagesL = pcall(function()
		return (globalLevelStore :: OrderedDataStore):GetSortedAsync(false, 15)
	end)
	local okC, pagesC = pcall(function()
		return (globalCashStore :: OrderedDataStore):GetSortedAsync(false, 15)
	end)

	if not okL or not pagesL then
		cachedLeaderboard = buildLobbyLeaderboard()
		return
	end

	local cashByUid: { [number]: number } = {}
	local levelByUid: { [number]: number } = {}
	local byCash: { LeaderboardEntry } = {}
	local byLevel: { LeaderboardEntry } = {}

	if okC and pagesC then
		local okPageC, listC = pcall(function()
			return pagesC:GetCurrentPage()
		end)
		if okPageC and type(listC) == "table" then
			for _, item in ipairs(listC) do
				local uid = tonumber(item.key) or 0
				local cval = tonumber(item.value) or 0
				if uid > 0 then
					cashByUid[uid] = cval
				end
			end
		end
	end

	local okPageL, listL = pcall(function()
		return pagesL:GetCurrentPage()
	end)
	if not okPageL or type(listL) ~= "table" or #listL == 0 then
		cachedLeaderboard = buildLobbyLeaderboard()
		return
	end

	for _, item in ipairs(listL) do
		local uid = tonumber(item.key) or 0
		local lval = math.max(1, tonumber(item.value) or 1)
		if uid > 0 then
			levelByUid[uid] = lval
			local live = Players:GetPlayerByUserId(uid)
			local liveSt = if live then playerState[live] else nil
			local finalLevel = if liveSt then math.max(lval, liveSt.level) else lval
			local finalCash = if live then getCashValue(live).Value else (cashByUid[uid] or 0)
			table.insert(byLevel, {
				userId = uid,
				name = resolveUserName(uid),
				level = finalLevel,
				rank = TradeJobsCatalog.GetRankForLevel(finalLevel),
				cash = finalCash,
			})
		end
	end

	if okC and pagesC then
		local okPageC, listC = pcall(function()
			return pagesC:GetCurrentPage()
		end)
		if okPageC and type(listC) == "table" then
			for _, item in ipairs(listC) do
				local uid = tonumber(item.key) or 0
				local cval = math.max(0, tonumber(item.value) or 0)
				if uid > 0 then
					local live = Players:GetPlayerByUserId(uid)
					local liveSt = if live then playerState[live] else nil
					local finalLevel = if liveSt then liveSt.level else (levelByUid[uid] or 1)
					local finalCash = if live then math.max(cval, getCashValue(live).Value) else cval
					table.insert(byCash, {
						userId = uid,
						name = resolveUserName(uid),
						level = finalLevel,
						rank = TradeJobsCatalog.GetRankForLevel(finalLevel),
						cash = finalCash,
					})
				end
			end
		end
	end

	if #byCash == 0 then
		byCash = table.clone(byLevel)
		table.sort(byCash, function(a, b)
			return a.cash > b.cash
		end)
	end

	cachedLeaderboard = {
		mode = "global",
		byLevel = byLevel,
		byCash = byCash,
	}
end

task.spawn(function()
	task.wait(2.5)
	while true do
		refreshGlobalLeaderboard()
		task.wait(60)
	end
end)

GetGlobalLeaderboardFn.OnServerInvoke = function(_player: Player)
	if cachedLeaderboard.mode == "lobby" or #cachedLeaderboard.byLevel == 0 then
		return buildLobbyLeaderboard()
	end
	return cachedLeaderboard
end

--------------------------------------------------------------------------------
-- Job Helpers
--------------------------------------------------------------------------------
local function hasRequiredTools(st: PlayerProgress, job: TradeJobsCatalog.TradeJobDef): (boolean, { string })
	local missing: { string } = {}
	for _, tid in ipairs(job.requiredTools) do
		if not st.ownedTools[tid] then
			local td = TradeJobsCatalog.GetTool(tid)
			table.insert(missing, if td then td.name else tid)
		end
	end
	return #missing == 0, missing
end

local function isJobUnlocked(st: PlayerProgress, job: TradeJobsCatalog.TradeJobDef): boolean
	if job.unlockAfter == nil then
		return true
	end
	return st.completedJobs[job.unlockAfter] == true
end

--------------------------------------------------------------------------------
-- 3D On-Site Electrical Panels & Pulsing Amber Beacons
--------------------------------------------------------------------------------
local panelsFolder: Folder? = nil

local function buildJobPanels()
	local waited = 0
	while ReplicatedStorage:GetAttribute("CityReady") ~= true and waited < 120 do
		waited += task.wait(0.1)
	end

	local existing = Workspace:FindFirstChild("TradesJobPanels")
	if existing then
		existing:Destroy()
	end
	local folder = Instance.new("Folder")
	folder.Name = "TradesJobPanels"
	folder.Parent = Workspace
	panelsFolder = folder

	pcall(function()
		PhysicsService:RegisterCollisionGroup("Props")
	end)

	for _, job in ipairs(TradeJobsCatalog.Jobs) do
		local x, z = job.position.X, job.position.Z
		local groundY = math.max(MapCatalog.GetTerrainHeight(x, z), MapCatalog.GetRoadSurfaceY(x, z))
		job.position = Vector3.new(x, groundY + 1.5, z)

		local model = Instance.new("Model")
		model.Name = "JobPanel_" .. job.id
		model:SetAttribute("JobId", job.id)
		model:SetAttribute("EntityType", "Props")
		model:SetAttribute("MaterialClass", "Metal")
		model:SetAttribute("SolidCollision", true)
		model.Parent = folder

		local plinth = Instance.new("Part")
		plinth.Name = "Plinth"
		plinth.Size = Vector3.new(4.2, 5.2, 2.2)
		plinth.CFrame = CFrame.new(x, groundY + 1.6, z)
		plinth.Color = Color3.fromRGB(168, 128, 102)
		plinth.Material = Enum.Material.Brick
		plinth.Anchored = true
		plinth.CanCollide = true
		pcall(function()
			plinth.CollisionGroup = "Props"
		end)
		plinth.Parent = model

		local box = Instance.new("Part")
		box.Name = "ElectricalPanel"
		box.Size = Vector3.new(2.8, 3.2, 1.0)
		box.CFrame = CFrame.new(x, groundY + 3.2, z - 1.15)
		box.Color = Color3.fromRGB(218, 224, 232)
		box.Material = Enum.Material.Metal
		box.Anchored = true
		box.CanCollide = true
		pcall(function()
			box.CollisionGroup = "Props"
		end)
		box.Parent = model
		model.PrimaryPart = box

		local led = Instance.new("Part")
		led.Name = "StatusLED"
		led.Size = Vector3.new(1.8, 0.35, 0.16)
		led.CFrame = box.CFrame * CFrame.new(0, 1.05, -0.52)
		led.Color = Color3.fromRGB(245, 184, 46)
		led.Material = Enum.Material.Neon
		led.Anchored = true
		led.CanCollide = false
		led.Parent = model

		local ring = Instance.new("Part")
		ring.Name = "BeaconRing"
		ring.Shape = Enum.PartType.Cylinder
		ring.Size = Vector3.new(0.22, 9.5, 9.5)
		ring.CFrame = CFrame.new(x, groundY + 0.16, z - 1.2) * CFrame.Angles(0, 0, math.rad(90))
		ring.Color = Color3.fromRGB(245, 184, 46)
		ring.Material = Enum.Material.Neon
		ring.Transparency = 0.58
		ring.Anchored = true
		ring.CanCollide = false
		ring.Parent = model

		local beam = Instance.new("Part")
		beam.Name = "BeaconBeam"
		beam.Shape = Enum.PartType.Cylinder
		beam.Size = Vector3.new(38, 1.4, 1.4)
		beam.CFrame = CFrame.new(x, groundY + 19, z - 1.2) * CFrame.Angles(0, 0, math.rad(90))
		beam.Color = Color3.fromRGB(245, 184, 46)
		beam.Material = Enum.Material.Neon
		beam.Transparency = 0.86
		beam.Anchored = true
		beam.CanCollide = false
		beam.Parent = model

		if AudioManifest.HasSound(AudioManifest.Electrical.Hum50Hz) then
			AudioManifest.Play3D(AudioManifest.Electrical.Hum50Hz, box, 0.7)
		end

		local prompt = Instance.new("ProximityPrompt")
		prompt.Name = "RepairPrompt"
		prompt.ActionText = "Inspect & Repair"
		prompt.ObjectText = job.title
		prompt.KeyboardKeyCode = Enum.KeyCode.E
		prompt.HoldDuration = 0
		prompt.MaxActivationDistance = 12
		prompt.RequiresLineOfSight = false
		prompt.Parent = box

		prompt.Triggered:Connect(function(player: Player)
			local st = initPlayer(player)
			if not isJobUnlocked(st, job) then
				pushState(player, {
					toast = "Complete Mrs. Patel's callout first to unlock this job.",
					toastTone = "amber",
				})
				return
			end
			if not job.repeatable and st.completedJobs[job.id] then
				pushState(player, {
					toast = "Already repaired — check TradeBoard [P] for your next callout.",
					toastTone = "green",
				})
				return
			end

			local okTools, missing = hasRequiredTools(st, job)
			if not okTools then
				pushState(player, {
					toast = "Missing tools: " .. table.concat(missing, ", ") .. " — buy on Phone [P] Tools tab.",
					toastTone = "amber",
				})
				return
			end

			if st.activeJobId ~= job.id then
				pushState(player, {
					toast = "Accept '" .. job.title .. "' on TradeBoard [P] first, then inspect & repair.",
					toastTone = "amber",
				})
				return
			end
			pushState(player, {
				openRepairJobId = job.id,
			})
		end)
	end
	print(string.format("[Trades] TradeBoardService spawned %d on-site Electrical Panels.", #TradeJobsCatalog.Jobs))
end

task.spawn(buildJobPanels)

--------------------------------------------------------------------------------
-- Remote Handlers (Server-Authoritative)
--------------------------------------------------------------------------------
BuyToolEvent.OnServerEvent:Connect(function(player: Player, toolId: unknown)
	if typeof(toolId) ~= "string" then
		return
	end
	local tool = TradeJobsCatalog.GetTool(toolId)
	if not tool then
		return
	end
	local st = initPlayer(player)
	if st.ownedTools[tool.id] then
		pushState(player, { toast = tool.name .. " is already in your kit.", toastTone = "amber" })
		return
	end
	local cash = getCashValue(player)
	if cash.Value < tool.price then
		pushState(player, {
			toast = string.format("Not enough cash for %s (£%d).", tool.name, tool.price),
			toastTone = "amber",
		})
		return
	end
	cash.Value -= tool.price
	player:SetAttribute("Cash", cash.Value)
	st.ownedTools[tool.id] = true
	st.dirty = true
	task.spawn(savePlayerData, player, false)
	pushState(player, {
		purchasedToolId = tool.id,
		toast = string.format("Purchased %s (-£%d)", tool.name, tool.price),
		toastTone = "green",
	})
end)

AcceptJobEvent.OnServerEvent:Connect(function(player: Player, jobId: unknown)
	if typeof(jobId) ~= "string" then
		return
	end
	local job = TradeJobsCatalog.GetJob(jobId)
	if not job then
		return
	end
	local st = initPlayer(player)
	if not isJobUnlocked(st, job) then
		pushState(player, { toast = "Finish the previous callout to unlock this job.", toastTone = "amber" })
		return
	end
	if not job.repeatable and st.completedJobs[job.id] then
		pushState(player, { toast = "Job already completed.", toastTone = "green" })
		return
	end
	if st.activeJobId == job.id and st.appliedJobs[job.id] then
		pushState(player, nil)
		return
	end

	local previous = st.activeJobId
	if previous and previous ~= job.id then
		st.textTokens[previous] = (st.textTokens[previous] or 0) + 1
		st.appliedJobs[previous] = nil
		st.textDeliveredJobs[previous] = nil
	end

	st.activeJobId = job.id
	st.appliedJobs[job.id] = true
	st.textDeliveredJobs[job.id] = nil
	local token = (st.textTokens[job.id] or 0) + 1
	st.textTokens[job.id] = token

	pushState(player, {
		appliedJobId = job.id,
		toast = string.format("Applied: %s — %s will text you the location shortly.", job.title, job.customer),
		toastTone = "green",
	})

	task.delay(1.2, function()
		if player.Parent ~= Players then
			return
		end
		local cur = playerState[player]
		if not cur or cur.textTokens[job.id] ~= token or cur.activeJobId ~= job.id or not cur.appliedJobs[job.id] then
			return
		end
		local m: MessageItem = {
			id = "customer_text_" .. job.id .. "_" .. tostring(math.floor(os.clock() * 1000)),
			sender = job.customer,
			time = "Now",
			body = TradeJobsCatalog.GetCustomerApplyText(job),
			unread = true,
			jobId = job.id,
		}
		table.insert(cur.messages, 1, m)
		cur.textDeliveredJobs[job.id] = true
		pushState(player, {
			newMessage = m,
			customerTextJobId = job.id,
		})
	end)
end)

CompleteJobEvent.OnServerEvent:Connect(function(player: Player, jobId: unknown)
	if typeof(jobId) ~= "string" then
		return
	end
	local job = TradeJobsCatalog.GetJob(jobId)
	if not job then
		return
	end
	local st = initPlayer(player)
	local nowClock = os.clock()
	if st.lastCompleteAt and nowClock - st.lastCompleteAt < 1.5 then
		return
	end
	if st.activeJobId ~= job.id then
		pushState(player, { toast = "Accept this job on TradeBoard [P] before completing it.", toastTone = "amber" })
		return
	end
	if not isJobUnlocked(st, job) then
		return
	end
	if not job.repeatable and st.completedJobs[job.id] then
		return
	end
	local okTools = hasRequiredTools(st, job)
	if not okTools then
		return
	end
	local char = player.Character
	local hrp = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
	if not char or not hrp or not hrp:IsA("BasePart") then
		return
	end
	if (hrp.Position - job.position).Magnitude > 28 then
		pushState(player, { toast = "Stand by the customer's electrical panel to complete the repair.", toastTone = "amber" })
		return
	end

	st.lastCompleteAt = nowClock

	-- Award cash + reputation + uncapped XP (with multi-level-up loop)
	local cash = getCashValue(player)
	cash.Value += job.payout
	local rep = getRepValue(player)
	rep.Value += job.reputation

	local xpGain = job.xpReward or 80
	st.xp += xpGain
	st.totalXp += xpGain
	local leveledUp = false
	while st.xp >= TradeJobsCatalog.XPForNextLevel(st.level) do
		st.xp -= TradeJobsCatalog.XPForNextLevel(st.level)
		st.level += 1
		leveledUp = true
	end
	st.rank = TradeJobsCatalog.GetRankForLevel(st.level)

	st.completedJobs[job.id] = true
	st.jobsCompletedCount += 1
	st.activeJobId = nil
	st.appliedJobs[job.id] = nil
	st.textDeliveredJobs[job.id] = nil
	st.textTokens[job.id] = (st.textTokens[job.id] or 0) + 1
	st.dirty = true

	syncStatsAndAttributes(player, st)
	task.spawn(savePlayerData, player, false)
	task.spawn(pushLeaderboardScores, player, st, leveledUp)

	local newMessage: MessageItem? = nil
	local followup = (TradeJobsCatalog.FOLLOWUP_MESSAGES :: { [string]: any })[job.id]
	if followup then
		local already = false
		for _, m in ipairs(st.messages) do
			if m.id == followup.id then
				already = true
				break
			end
		end
		if not already then
			newMessage = {
				id = followup.id,
				sender = followup.sender,
				time = followup.time,
				body = followup.body,
				unread = true,
			}
			table.insert(st.messages, 1, newMessage :: MessageItem)
		end
	end

	if st.jobsCompletedCount == TradeJobsCatalog.SPLIT_OFF_TARGET_JOBS and not st.selectedBranch then
		local sr = TradeJobsCatalog.FOLLOWUP_MESSAGES.split_off_ready
		local already = false
		for _, m in ipairs(st.messages) do
			if m.id == sr.id then
				already = true
				break
			end
		end
		if not already then
			local m: MessageItem = {
				id = sr.id,
				sender = sr.sender,
				time = sr.time,
				body = sr.body,
				unread = true,
			}
			table.insert(st.messages, 1, m)
			newMessage = m
		end
	end

	local extra: { [string]: any } = {
		completedJobId = job.id,
		clearWaypoint = true,
		payoutAwarded = job.payout,
		xpAwarded = xpGain,
		newMessage = newMessage,
		toast = string.format("Job Complete! +£%d · +%d XP", job.payout, xpGain),
		toastTone = "green",
	}
	if leveledUp then
		extra.lastLevelUp = {
			level = st.level,
			rank = st.rank,
		}
	end
	pushState(player, extra)
end)

SelectBranchEvent.OnServerEvent:Connect(function(player: Player, branchId: unknown)
	if typeof(branchId) ~= "string" then
		return
	end
	local branch = TradeJobsCatalog.GetBranch(branchId)
	if not branch then
		return
	end
	local st = initPlayer(player)
	if st.jobsCompletedCount < TradeJobsCatalog.SPLIT_OFF_TARGET_JOBS then
		pushState(player, {
			toast = string.format("Complete %d apprentice jobs to launch your own firm.", TradeJobsCatalog.SPLIT_OFF_TARGET_JOBS),
			toastTone = "amber",
		})
		return
	end
	st.selectedBranch = branch.id
	st.dirty = true
	syncStatsAndAttributes(player, st)
	task.spawn(savePlayerData, player, false)
	pushState(player, {
		toast = "Firm founded: " .. branch.name .. "!",
		toastTone = "green",
	})
end)

SyncPlayerStateEvent.OnServerEvent:Connect(function(player: Player, action: unknown)
	local st = initPlayer(player)
	if action == "MarkMessagesRead" then
		for _, m in ipairs(st.messages) do
			m.unread = false
		end
	end
	pushState(player, nil)
end)

--------------------------------------------------------------------------------
-- Player Unstuck Recovery (RecoverPlayer)
--------------------------------------------------------------------------------
RecoverPlayerEvent.OnServerEvent:Connect(function(player: Player)
	local st = initPlayer(player)
	local now = os.clock()
	if st.lastRecoverAt and (now - st.lastRecoverAt) < 3.0 then
		return
	end
	st.lastRecoverAt = now

	local char = player.Character
	local hrp = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
	local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
	if not char or not hrp or not hrp:IsA("BasePart") or not hum then
		return
	end

	-- Unseat cleanly if stuck in a seat
	if hum.SeatPart then
		hum.Sit = false
		task.wait(0.05)
	end

	local pos = hrp.Position
	local targetX, targetZ = -32, 54 -- Starter House front doorway fallback
	if pos.X == pos.X and pos.Z == pos.Z and pos.Magnitude < 1800 then
		local snap = MapCatalog.SnapToRoad(pos)
		if snap and snap.point then
			-- Offset slightly toward the road edge / pavement (6 studs from centreline)
			local toPlayer = Vector3.new(pos.X - snap.point.X, 0, pos.Z - snap.point.Z)
			local sideOffset = if toPlayer.Magnitude > 0.5 then toPlayer.Unit * 6 else Vector3.new(6, 0, 0)
			targetX = snap.point.X + sideOffset.X
			targetZ = snap.point.Z + sideOffset.Z
		end
	end

	local safeY = math.max(MapCatalog.GetRoadSurfaceY(targetX, targetZ), MapCatalog.GetTerrainHeight(targetX, targetZ)) + 3.5
	hrp.AssemblyLinearVelocity = Vector3.zero
	hrp.AssemblyAngularVelocity = Vector3.zero
	char:PivotTo(CFrame.new(targetX, safeY, targetZ))

	pushState(player, {
		toast = "Recovered to safe ground.",
		toastTone = "green",
	})
end)

--------------------------------------------------------------------------------
-- Player Lifecycle
--------------------------------------------------------------------------------
local function hookPlayer(player: Player)
	local st = initPlayer(player)
	player.CharacterAdded:Connect(function(char: Model)
		local head = char:WaitForChild("Head", 10)
		if head and player.Parent == Players then
			local cur = playerState[player]
			if cur then
				updateOverheadTag(player, cur)
			end
		end
	end)
	if player.Character then
		task.spawn(function()
			local head = (player.Character :: Model):WaitForChild("Head", 5)
			if head and player.Parent == Players then
				updateOverheadTag(player, st)
			end
		end)
	end
	task.spawn(loadPlayerData, player)
	task.delay(1.0, function()
		if player.Parent == Players then
			pushState(player, nil)
		end
	end)
end

Players.PlayerAdded:Connect(hookPlayer)

Players.PlayerRemoving:Connect(function(player: Player)
	local st = playerState[player]
	if st then
		savePlayerData(player, true)
		pushLeaderboardScores(player, st, true)
	end
	playerState[player] = nil
end)

for _, p in ipairs(Players:GetPlayers()) do
	hookPlayer(p)
end

-- MOD-28 loading-screen milestone: remotes + handlers are set up
Workspace:SetAttribute("TradesRemotesReady", true)

print("[Trades] TradeBoardService ready (Uncapped XP/Ranks, DataStore, Global Leaderboard, Overhead Tags, Player Recovery).")
