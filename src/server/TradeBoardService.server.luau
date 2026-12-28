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
	equippedTools: { string }, -- MOD-29: toolbelt (tools taken off the Starter House pegboard)
	heldToolId: string?, -- MOD-30: tool currently held in the right hand (in memory only, never saved)
	completedTasters: { [string]: boolean }, -- MOD-29: finished apprentice taster jobs
	beltInitialized: boolean, -- MOD-29: false until the belt has been filled once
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
	completedQualifying: { [string]: boolean }, -- MOD-31: finished Qualifying Sign-Off missions
	startupGrantClaimed: boolean, -- MOD-31: one-time +£1,500 Startup Grant already awarded
	beltMigrated: boolean, -- MOD-31: MOD-29 default-loan belt clear has already run once
	dataLoaded: boolean,
	dirty: boolean,
	lastSaveAt: number,
	lastLeaderboardPushAt: number,
}

local playerState: { [Player]: PlayerProgress } = {}

-- MOD-30: forward declaration; the handheld-tool helpers are defined further down (after the pegboard remotes).
local holsterHeldTool: (player: Player, st: PlayerProgress) -> ()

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
		equippedTools = {},
		heldToolId = nil,
		completedTasters = {},
		beltInitialized = false,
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
		completedQualifying = {},
		startupGrantClaimed = false,
		beltMigrated = false,
		dataLoaded = false,
		dirty = false,
		lastSaveAt = 0,
		lastLeaderboardPushAt = 0,
	}
	grantPegboardTools(st) -- MOD-29
	ensureBeltInitialized(st) -- MOD-29
	playerState[player] = st
	syncStatsAndAttributes(player, st)
	return st
end


--------------------------------------------------------------------------------
-- MOD-29: Toolbelt helpers (Starter House pegboard)
--------------------------------------------------------------------------------
-- The 4 free apprentice loan tools (one per discipline) are always owned.
local function grantPegboardTools(st: PlayerProgress)
	for _, t in ipairs(TradeJobsCatalog.PegboardTools) do
		st.ownedTools[t.id] = true
	end
end

-- Ordered list of every known tool id (shop tools first, then pegboard loan tools).
local function allToolIds(): { string }
	local ids: { string } = {}
	for _, t in ipairs(TradeJobsCatalog.Tools) do
		table.insert(ids, t.id)
	end
	for _, t in ipairs(TradeJobsCatalog.PegboardTools) do
		table.insert(ids, t.id)
	end
	return ids
end

-- Drops unknown / unowned / duplicate ids and trims to TOOLBELT_SLOTS.
local function sanitizeBelt(st: PlayerProgress)
	local clean: { string } = {}
	for _, id in ipairs(st.equippedTools) do
		if type(id) == "string" and st.ownedTools[id] and TradeJobsCatalog.IsKnownTool(id) and not table.find(clean, id) and #clean < TradeJobsCatalog.TOOLBELT_SLOTS then
			table.insert(clean, id)
		end
	end
	st.equippedTools = clean
end

-- True for the 4 free apprentice loan tools that hang on the pegboard.
local function isLoanTool(toolId: string): boolean
	return TradeJobsCatalog.GetPegboardTool(toolId) ~= nil
end

-- First time only (new player or save from before MOD-29): put owned Phone shop tools on
-- the belt so existing jobs keep working exactly as before.
-- MOD-30: the free loan tools are NOT auto-placed any more. They used to fill both slots on a
-- fresh account, so the starter tools bought on the Phone went to the pegboard and the first
-- Phone mission (Mrs. Patel) was blocked until the player swapped tools at the pegboard.
local function ensureBeltInitialized(st: PlayerProgress)
	if st.beltInitialized then
		sanitizeBelt(st)
		return
	end
	st.equippedTools = {}
	for _, t in ipairs(TradeJobsCatalog.Tools) do
		if st.ownedTools[t.id] and #st.equippedTools < TradeJobsCatalog.TOOLBELT_SLOTS then
			table.insert(st.equippedTools, t.id)
		end
	end
	st.beltInitialized = true
end

-- MOD-30 migration for saves written by MOD-29: that version auto-filled a fresh belt with the
-- first two loan tools (apprentice_tester, site_level). If a returning player's belt is still
-- exactly that untouched default, clear it so bought starter tools can go straight on the belt.
-- Any belt the player changed at the pegboard is left alone.
local function migrateDefaultLoanBelt(st: PlayerProgress)
	local belt = st.equippedTools
	if #belt == 2 and belt[1] == "apprentice_tester" and belt[2] == "site_level" then
		local kept: { string } = {}
		for _, t in ipairs(TradeJobsCatalog.Tools) do
			if st.ownedTools[t.id] and #kept < TradeJobsCatalog.TOOLBELT_SLOTS then
				table.insert(kept, t.id)
			end
		end
		st.equippedTools = kept
		st.dirty = true
	end
end

-- MOD-30: make room on a full belt for a newly bought Phone tool by moving one loan tool
-- back to the pegboard (loan tools are free and only needed for the pegboard tasters).
-- Returns true if a slot was freed.
local function freeSlotByStoringLoanTool(st: PlayerProgress): boolean
	for i = #st.equippedTools, 1, -1 do
		if isLoanTool(st.equippedTools[i]) then
			table.remove(st.equippedTools, i)
			return true
		end
	end
	return false
end

local function isOnBelt(st: PlayerProgress, toolId: string): boolean
	return table.find(st.equippedTools, toolId) ~= nil
end

-- MOD-31: how many of the 4 Qualifying Sign-Off missions this player has finished (0..4).
local function countQualifying(st: PlayerProgress): number
	local n = 0
	for _, job in ipairs(TradeJobsCatalog.Jobs) do
		if job.isQualifying == true and st.completedQualifying[job.id] == true then
			n += 1
		end
	end
	return n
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
		equippedTools = st.equippedTools, -- MOD-29
		heldToolId = st.heldToolId or "", -- MOD-30
		completedTasters = st.completedTasters, -- MOD-29
		completedQualifying = st.completedQualifying, -- MOD-31
		qualifyingCount = countQualifying(st), -- MOD-31: 0..4 for the Phone Career drawer
		startupGrantClaimed = st.startupGrantClaimed, -- MOD-31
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

-- MOD-31: award the one-time Startup Grant once all 4 Qualifying Sign-Offs are done.
-- Returns true only when this call newly awarded it.
local function tryAwardStartupGrant(player: Player, st: PlayerProgress): boolean
	if st.startupGrantClaimed or countQualifying(st) < TradeJobsCatalog.QUALIFYING_TOTAL then
		return false
	end
	st.startupGrantClaimed = true
	local cash = getCashValue(player)
	cash.Value += TradeJobsCatalog.STARTUP_GRANT_CASH
	local xpGain = TradeJobsCatalog.STARTUP_GRANT_XP
	st.xp += xpGain
	st.totalXp += xpGain
	while st.xp >= TradeJobsCatalog.XPForNextLevel(st.level) do
		st.xp -= TradeJobsCatalog.XPForNextLevel(st.level)
		st.level += 1
	end
	st.rank = TradeJobsCatalog.GetRankForLevel(st.level)
	st.dirty = true
	return true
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
		equippedTools = st.equippedTools, -- MOD-29
		beltInitialized = st.beltInitialized, -- MOD-29
		completedTasters = st.completedTasters, -- MOD-29
		completedJobs = st.completedJobs,
		jobsCompletedCount = st.jobsCompletedCount,
		branch = st.selectedBranch,
		completedTutorial = st.completedTutorial, -- TUTORIAL
		completedQualifying = st.completedQualifying, -- MOD-31
		startupGrantClaimed = st.startupGrantClaimed, -- MOD-31
		beltMigrated = st.beltMigrated, -- MOD-31
	}
	pcall(function()
		(playerDataStore :: DataStore):SetAsync("u_" .. tostring(player.UserId), data)
	end)
end

local function loadPlayerData(player: Player)
	local st = initPlayer(player)
	if not playerDataStore or player.UserId <= 0 then
		st.dataLoaded = true
		st.beltMigrated = true -- MOD-31: fresh profile, nothing to migrate
		return
	end
	local ok, saved = pcall(function()
		return (playerDataStore :: DataStore):GetAsync("u_" .. tostring(player.UserId))
	end)
	st.dataLoaded = true
	if not ok or type(saved) ~= "table" or player.Parent ~= Players then
		st.beltMigrated = true -- MOD-31: no usable save, nothing to migrate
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
	-- MOD-29: loan tools + toolbelt + taster progress
	grantPegboardTools(st)
	if type(saved.equippedTools) == "table" then
		st.equippedTools = saved.equippedTools
	end
	-- initPlayer already pre-filled the belt with loan tools, so rebuild it from the saved kit
	-- unless this save was written after MOD-29 (then keep the player's own belt choice).
	st.beltInitialized = saved.beltInitialized == true
	ensureBeltInitialized(st)
	-- MOD-31: the MOD-29 default-loan belt clear runs once only. After that, a player who
	-- deliberately equips apprentice_tester + site_level keeps that belt on later logins.
	if saved.beltMigrated ~= true then
		if saved.beltInitialized == true then
			migrateDefaultLoanBelt(st) -- MOD-30
		end
		st.beltMigrated = true
		st.dirty = true
	else
		st.beltMigrated = true
	end
	if type(saved.completedTasters) == "table" then
		for k, v in pairs(saved.completedTasters) do
			if type(k) == "string" and v == true and TradeJobsCatalog.GetTaster(k) then
				st.completedTasters[k] = true
			end
		end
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
	-- MOD-31: restore qualifying progress (missing on older saves = none completed)
	if type(saved.completedQualifying) == "table" then
		for k, v in pairs(saved.completedQualifying) do
			if type(k) == "string" and v == true and TradeJobsCatalog.IsQualifyingJob(k) then
				st.completedQualifying[k] = true
			end
		end
	end
	if type(saved.completedJobs) == "table" then
		for _, job in ipairs(TradeJobsCatalog.Jobs) do
			if job.isQualifying == true and saved.completedJobs[job.id] == true then
				st.completedQualifying[job.id] = true
			end
		end
	end
	if saved.startupGrantClaimed == true then
		st.startupGrantClaimed = true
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
-- MOD-29: a required tool counts only when it is owned AND on the toolbelt.
-- Returns ok, missing (not owned), stored (owned but left on the pegboard).
local function hasRequiredTools(st: PlayerProgress, job: TradeJobsCatalog.TradeJobDef): (boolean, { string }, { string })
	local missing: { string } = {}
	local stored: { string } = {}
	for _, tid in ipairs(job.requiredTools) do
		local td = TradeJobsCatalog.GetTool(tid)
		local name = if td then td.name else tid
		if not st.ownedTools[tid] then
			table.insert(missing, name)
		elseif not isOnBelt(st, tid) then
			table.insert(stored, name)
		end
	end
	return #missing == 0 and #stored == 0, missing, stored
end

-- MOD-29: toast text for a failed tool check.
local function toolCheckToast(missing: { string }, stored: { string }): string
	if #missing > 0 then
		return "Missing tools: " .. table.concat(missing, ", ") .. " — buy on Phone [P] Tools tab."
	end
	return "On the pegboard, not your toolbelt: " .. table.concat(stored, ", ") .. " — swap it in at the Starter House pegboard."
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
		-- LG-4 plinth grounding fix: groundY is the road deck (terrain + 1.2), so the old centre
		-- groundY + 1.6 left the plinth bottom (centre - 2.6) floating at terrain + 0.20.
		-- Centre groundY + 1.0 puts the bottom at groundY - 1.6 = terrain - 0.4, embedded in the ground.
		-- The ElectricalPanel box (groundY + 3.2) and its prompt stay at waist/chest height.
		plinth.CFrame = CFrame.new(x, groundY + 1.0, z)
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

			local okTools, missing, stored = hasRequiredTools(st, job)
			if not okTools then
				pushState(player, {
					toast = toolCheckToast(missing, stored),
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
	-- MOD-29: a newly bought tool goes straight onto the toolbelt if there is a free slot,
	-- otherwise it is stored on the Starter House pegboard.
	ensureBeltInitialized(st)
	local beltNote = " · stored on your pegboard"
	-- MOD-30: if the belt is full of loan tools, store one loan tool on the pegboard so the
	-- bought tool goes on the belt and the Phone missions are never blocked by loan tools.
	if #st.equippedTools >= TradeJobsCatalog.TOOLBELT_SLOTS then
		freeSlotByStoringLoanTool(st)
	end
	if #st.equippedTools < TradeJobsCatalog.TOOLBELT_SLOTS then
		table.insert(st.equippedTools, tool.id)
		beltNote = " · added to your toolbelt"
	end
	if st.heldToolId and not isOnBelt(st, st.heldToolId) then
		holsterHeldTool(player, st) -- MOD-30
	end
	st.dirty = true
	task.spawn(savePlayerData, player, false)
	pushState(player, {
		purchasedToolId = tool.id,
		toast = string.format("Purchased %s (-£%d)", tool.name, tool.price) .. beltNote,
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
	local okTools, missingTools, storedTools = hasRequiredTools(st, job)
	if not okTools then
		pushState(player, { toast = toolCheckToast(missingTools, storedTools), toastTone = "amber" })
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
	if job.isQualifying == true then
		st.completedQualifying[job.id] = true -- MOD-31
	end
	st.jobsCompletedCount += 1
	st.activeJobId = nil
	st.appliedJobs[job.id] = nil
	st.textDeliveredJobs[job.id] = nil
	st.textTokens[job.id] = (st.textTokens[job.id] or 0) + 1
	st.dirty = true

	-- MOD-31: award the grant before the save snapshot so cash, XP and the claimed flag persist together.
	local granted = tryAwardStartupGrant(player, st)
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
		toast = if granted then "Qualifying Sign-Off complete! +£1,500 Startup Grant awarded." else string.format("Job Complete! +£%d · +%d XP", job.payout, xpGain),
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
	-- MOD-31: founding a firm after all 4 Qualifying Sign-Offs also awards the grant, once only.
	local granted = tryAwardStartupGrant(player, st)
	syncStatsAndAttributes(player, st)
	task.spawn(savePlayerData, player, false)
	pushState(player, {
		toast = if granted then "Qualifying Sign-Off complete! +£1,500 Startup Grant awarded." else "Firm founded: " .. branch.name .. "!",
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
		-- MOD-30: a respawn starts with empty hands.
		local curHeld = playerState[player]
		if curHeld then
			holsterHeldTool(player, curHeld)
		end
		-- MOD-31: sitting down / entering a vehicle puts the held tool away.
		task.spawn(function()
			local hum = char:WaitForChild("Humanoid", 10)
			if hum and hum:IsA("Humanoid") then
				hum.Seated:Connect(function(active: boolean)
					if not active then
						return
					end
					local cur = playerState[player]
					if cur and cur.heldToolId then
						holsterHeldTool(player, cur)
					end
				end)
			end
		end)
		local head = char:WaitForChild("Head", 10)
		if head and player.Parent == Players then
			local cur = playerState[player]
			if cur then
				updateOverheadTag(player, cur)
			end
		end
	end)
	if player.Character then
		-- MOD-31: character already spawned before CharacterAdded was connected.
		local existing = player.Character
		task.spawn(function()
			local hum = existing:WaitForChild("Humanoid", 10)
			if hum and hum:IsA("Humanoid") and player.Character == existing then
				hum.Seated:Connect(function(active: boolean)
					if not active then
						return
					end
					local cur = playerState[player]
					if cur and cur.heldToolId then
						holsterHeldTool(player, cur)
					end
				end)
			end
		end)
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


-- MOD-29: Starter House Tool Pegboard, Toolbelt & 4-discipline Apprentice Tasters
--------------------------------------------------------------------------------
-- The pegboard hangs on the inside of the Starter House back wall (-X), above the
-- apprentice desk. Press [E] to open the pegboard panel (PegboardController client).
--   * Every owned tool is stored on the pegboard; the toolbelt carries up to
--     TradeJobsCatalog.TOOLBELT_SLOTS tools. Jobs only count required tools that are on the belt.
--   * 4 free apprentice loan tools (one per discipline) hang there from day one.
--   * 4 one-off apprentice taster jobs (Electrical, Civil, Mechanical & HVAC,
--     Plumbing & Utilities) are completed at the bench.
-- Remotes (ReplicatedStorage/Remotes):
--   PegboardState  (server -> client) { action = "Open" | "Update", equippedTools, completedTasters, ownedTools, toast?, toastTone? }
--   PegboardAction (client -> server) action: "Equip" | "Unequip" | "CompleteTaster" | "Refresh", id: string?
local PegboardStateEvent = ensureRemoteEvent(Remotes, "PegboardState")
local PegboardActionEvent = ensureRemoteEvent(Remotes, "PegboardAction")

--------------------------------------------------------------------------------
-- MOD-30: Physical handheld tools (keys 1 / 2 on the toolbelt HUD)
--------------------------------------------------------------------------------
-- The client HUD (ToolbeltController) fires Remotes/ToolbeltHold with a tool id that is
-- on the player's 2-slot toolbelt. The server checks it, then welds a small stylised
-- model of that tool into the character's right hand. Firing the same id again (or nil)
-- holsters it. Which tool is held is kept in memory only (st.heldToolId) and mirrored to
-- the Player attribute "TradesHeldTool" so every client script can read it.
--   ToolbeltHold (client -> server) toolId: string?  (nil / "" / the held id = holster)

local ToolbeltHoldEvent = ensureRemoteEvent(Remotes, "ToolbeltHold")

local HELD_MODEL_NAME = "TradesHeldTool"

-- Muted, premium colours shared by the handheld models.
local STEEL = Color3.fromRGB(176, 182, 190)
local DARK = Color3.fromRGB(34, 37, 43)
local RUBBER = Color3.fromRGB(52, 56, 64)
local YELLOW = Color3.fromRGB(232, 184, 52)
local RED = Color3.fromRGB(176, 52, 46)
local BLUE = Color3.fromRGB(46, 92, 160)
local SCREEN = Color3.fromRGB(150, 196, 170)

-- Creates one part of a handheld tool and welds it to the Handle at a local offset.
local function toolPart(model: Model, handle: BasePart, name: string, size: Vector3, offset: CFrame, col: Color3, mat: Enum.Material, shape: Enum.PartType?): BasePart
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.Color = col
	p.Material = mat
	if shape then
		p.Shape = shape
	end
	p.Anchored = false
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = false
	p.Massless = true
	p.CastShadow = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.CFrame = handle.CFrame * offset
	p.Parent = model
	if p ~= handle then
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = handle
		weld.Part1 = p
		weld.Parent = p
	end
	return p
end

-- Cylinder helper: Roblox cylinders lie along X, so rotate them to stand along Y (the tool's length).
local function upright(offset: CFrame): CFrame
	return offset * CFrame.Angles(0, 0, math.rad(90))
end

-- Builds a crisp, restrained multi-part model for any known tool id.
-- The Handle is the grip: it sits in the palm, and the tool extends up (+Y) from it.
local function buildHandheldToolModel(toolId: string): Model
	local model = Instance.new("Model")
	model.Name = HELD_MODEL_NAME
	model:SetAttribute("ToolId", toolId)

	local handle = Instance.new("Part")
	handle.Name = "Handle"
	handle.Size = Vector3.new(0.26, 0.7, 0.26)
	handle.Color = RUBBER
	handle.Material = Enum.Material.SmoothPlastic
	handle.Anchored = false
	handle.CanCollide = false
	handle.CanTouch = false
	handle.CanQuery = false
	handle.Massless = true
	handle.CastShadow = false
	handle.CFrame = CFrame.new()
	handle.Parent = model
	model.PrimaryPart = handle

	local function part(name: string, size: Vector3, offset: CFrame, col: Color3, mat: Enum.Material, shape: Enum.PartType?)
		return toolPart(model, handle, name, size, offset, col, mat, shape)
	end

	if toolId == "voltage_tester" or toolId == "apprentice_tester" then
		-- Two-pole tester: dark body with a small screen, probe tip, and a lead to the second probe.
		local body = if toolId == "voltage_tester" then YELLOW else BLUE
		handle.Color = DARK
		part("Body", Vector3.new(0.34, 0.9, 0.22), CFrame.new(0, 0.75, 0), body, Enum.Material.SmoothPlastic)
		part("Display", Vector3.new(0.2, 0.34, 0.04), CFrame.new(0, 0.82, -0.11), SCREEN, Enum.Material.Neon)
		part("Probe", Vector3.new(0.5, 0.06, 0.06), upright(CFrame.new(0, 1.45, 0)), STEEL, Enum.Material.Metal, Enum.PartType.Cylinder)
		part("SecondProbe", Vector3.new(0.36, 0.9, 0.2), CFrame.new(0.42, 0.55, 0), DARK, Enum.Material.SmoothPlastic)
		part("Lead", Vector3.new(0.36, 0.06, 0.06), CFrame.new(0.24, 0.2, 0), RED, Enum.Material.SmoothPlastic)
	elseif toolId == "insulated_screwdrivers" then
		-- VDE screwdriver: red/yellow insulated grip, steel shaft, flat tip.
		handle.Color = RED
		part("GripCap", Vector3.new(0.3, 0.16, 0.3), CFrame.new(0, -0.3, 0), YELLOW, Enum.Material.SmoothPlastic)
		part("Shaft", Vector3.new(0.95, 0.07, 0.07), upright(CFrame.new(0, 1.15, 0)), STEEL, Enum.Material.Metal, Enum.PartType.Cylinder)
		part("Tip", Vector3.new(0.12, 0.16, 0.03), CFrame.new(0, 1.68, 0), STEEL, Enum.Material.Metal)
	elseif toolId == "wire_stripper" then
		-- Stripper / crimper: two dipped handles opening into steel jaws.
		handle.Color = RED
		part("GripRight", Vector3.new(0.16, 0.8, 0.18), CFrame.new(0.14, 0.02, 0) * CFrame.Angles(0, 0, math.rad(-8)), BLUE, Enum.Material.SmoothPlastic)
		part("Pivot", Vector3.new(0.1, 0.22, 0.22), CFrame.new(0.07, 0.5, 0) * CFrame.Angles(0, math.rad(90), 0), STEEL, Enum.Material.Metal, Enum.PartType.Cylinder)
		part("JawLeft", Vector3.new(0.12, 0.55, 0.16), CFrame.new(0.0, 0.85, 0) * CFrame.Angles(0, 0, math.rad(6)), STEEL, Enum.Material.Metal)
		part("JawRight", Vector3.new(0.12, 0.55, 0.16), CFrame.new(0.16, 0.85, 0) * CFrame.Angles(0, 0, math.rad(-6)), STEEL, Enum.Material.Metal)
	elseif toolId == "digital_multimeter" then
		-- Multimeter: chunky dark case, pale LCD, rotary dial, held upright.
		handle.Size = Vector3.new(0.62, 1.05, 0.26)
		handle.Color = DARK
		part("CaseEdge", Vector3.new(0.7, 1.12, 0.18), CFrame.new(0, 0, 0.05), YELLOW, Enum.Material.SmoothPlastic)
		part("LCD", Vector3.new(0.46, 0.26, 0.03), CFrame.new(0, 0.3, -0.14), SCREEN, Enum.Material.Neon)
		part("Dial", Vector3.new(0.08, 0.26, 0.26), CFrame.new(0, -0.12, -0.15) * CFrame.Angles(0, math.rad(90), 0), RUBBER, Enum.Material.SmoothPlastic, Enum.PartType.Cylinder)
	elseif toolId == "site_level" then
		-- Box level: long yellow body with one green vial, plus a small tape measure at the grip.
		handle.Size = Vector3.new(0.22, 0.3, 0.22)
		part("LevelBody", Vector3.new(0.2, 2.2, 0.42), CFrame.new(0, 1.0, 0), YELLOW, Enum.Material.SmoothPlastic)
		part("Vial", Vector3.new(0.1, 0.3, 0.12), CFrame.new(0, 1.0, -0.2), SCREEN, Enum.Material.Glass)
		part("EndCapTop", Vector3.new(0.22, 0.08, 0.44), CFrame.new(0, 2.1, 0), DARK, Enum.Material.SmoothPlastic)
		part("Tape", Vector3.new(0.2, 0.42, 0.42), CFrame.new(0.28, -0.05, 0), DARK, Enum.Material.SmoothPlastic)
	elseif toolId == "manifold_gauge" then
		-- Manifold gauge set: blue bar with two round gauges (blue low side, red high side) and hose stubs.
		handle.Size = Vector3.new(0.24, 0.5, 0.24)
		part("Manifold", Vector3.new(1.1, 0.22, 0.26), CFrame.new(0, 0.45, 0), BLUE, Enum.Material.Metal)
		part("GaugeLow", Vector3.new(0.1, 0.56, 0.56), CFrame.new(-0.32, 0.86, 0) * CFrame.Angles(0, math.rad(90), 0), BLUE, Enum.Material.SmoothPlastic, Enum.PartType.Cylinder)
		part("GaugeHigh", Vector3.new(0.1, 0.56, 0.56), CFrame.new(0.32, 0.86, 0) * CFrame.Angles(0, math.rad(90), 0), RED, Enum.Material.SmoothPlastic, Enum.PartType.Cylinder)
		part("FaceLow", Vector3.new(0.03, 0.42, 0.42), CFrame.new(-0.32, 0.86, -0.06) * CFrame.Angles(0, math.rad(90), 0), Color3.fromRGB(236, 238, 240), Enum.Material.SmoothPlastic, Enum.PartType.Cylinder)
		part("FaceHigh", Vector3.new(0.03, 0.42, 0.42), CFrame.new(0.32, 0.86, -0.06) * CFrame.Angles(0, math.rad(90), 0), Color3.fromRGB(236, 238, 240), Enum.Material.SmoothPlastic, Enum.PartType.Cylinder)
		part("Hose", Vector3.new(0.5, 0.08, 0.08), upright(CFrame.new(0, 0.05, 0.1)), YELLOW, Enum.Material.SmoothPlastic, Enum.PartType.Cylinder)
	elseif toolId == "pipe_wrench" then
		-- Stillson pipe wrench: red handle, steel shank, fixed and hook jaws at the top.
		handle.Color = RED
		part("Shank", Vector3.new(0.16, 1.1, 0.22), CFrame.new(0, 0.85, 0), STEEL, Enum.Material.Metal)
		part("Adjuster", Vector3.new(0.24, 0.18, 0.26), CFrame.new(0, 1.05, 0), DARK, Enum.Material.Metal)
		part("FixedJaw", Vector3.new(0.5, 0.18, 0.22), CFrame.new(0.12, 1.45, 0), STEEL, Enum.Material.Metal)
		part("HookJaw", Vector3.new(0.18, 0.42, 0.22), CFrame.new(-0.16, 1.62, 0), STEEL, Enum.Material.Metal)
	else
		-- Clean generic fallback for any other / future tool id: steel shaft with a dark collar.
		part("Collar", Vector3.new(0.3, 0.1, 0.3), CFrame.new(0, 0.38, 0), STEEL, Enum.Material.Metal)
		part("Shaft", Vector3.new(0.8, 0.12, 0.12), upright(CFrame.new(0, 0.82, 0)), STEEL, Enum.Material.Metal, Enum.PartType.Cylinder)
		part("Head", Vector3.new(0.42, 0.2, 0.2), CFrame.new(0, 1.28, 0), DARK, Enum.Material.Metal)
	end
	return model
end

-- Removes the held-tool model from the character (if any).
local function destroyHeldToolModel(player: Player)
	local char = player.Character
	if not char then
		return
	end
	for _, child in ipairs(char:GetChildren()) do
		if child.Name == HELD_MODEL_NAME then
			child:Destroy()
		end
	end
end

-- Holster: drop the model, forget the held id, clear the attribute.
holsterHeldTool = function(player: Player, st: PlayerProgress)
	destroyHeldToolModel(player)
	st.heldToolId = nil
	player:SetAttribute("TradesHeldTool", "")
end

-- Welds the tool model into the right hand (R15 "RightHand", R6 "Right Arm").
-- Returns true if the model was attached.
local function attachHeldTool(player: Player, toolId: string): boolean
	local char = player.Character
	local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
	if not char or not hum or hum.Health <= 0 then
		return false
	end
	local isR15 = hum.RigType == Enum.HumanoidRigType.R15
	local hand = char:FindFirstChild(if isR15 then "RightHand" else "Right Arm")
	if not hand or not hand:IsA("BasePart") then
		return false
	end

	destroyHeldToolModel(player)
	local model = buildHandheldToolModel(toolId)
	local handle = model.PrimaryPart :: BasePart

	-- Grip: the palm point. R15 hands expose a RightGripAttachment; otherwise use the
	-- classic tool grip (bottom of the R6 arm / lower part of the R15 hand).
	local grip = hand:FindFirstChild("RightGripAttachment")
	local palm: CFrame
	if grip and grip:IsA("Attachment") then
		palm = grip.CFrame
	elseif isR15 then
		palm = CFrame.new(0, -hand.Size.Y / 2 + 0.1, 0)
	else
		palm = CFrame.new(0, -1, 0)
	end
	-- Turn the grip so the tool's +Y (its length) points forward out of the fist,
	-- tilted slightly up, like holding a screwdriver ready to work.
	local hold = palm * CFrame.Angles(math.rad(-80), 0, 0)

	local motor = Instance.new("Motor6D")
	motor.Name = "TradesToolGrip"
	motor.Part0 = hand
	motor.Part1 = handle
	motor.C0 = hold
	motor.C1 = CFrame.new()
	motor.Parent = handle

	model.Parent = char
	return true
end

local toolbeltHoldLast: { [Player]: number } = {}

ToolbeltHoldEvent.OnServerEvent:Connect(function(player: Player, toolId: unknown)
	local now = os.clock()
	if toolbeltHoldLast[player] and now - toolbeltHoldLast[player] < 0.12 then
		return
	end
	toolbeltHoldLast[player] = now

	local st = initPlayer(player)
	if toolId ~= nil and typeof(toolId) ~= "string" then
		return
	end

	-- Holster request: nil, empty string, or pressing the key of the tool already in hand.
	if toolId == nil or toolId == "" or toolId == st.heldToolId then
		holsterHeldTool(player, st)
		return
	end

	-- Only tools currently on the toolbelt can be held.
	if not isOnBelt(st, toolId) then
		return
	end
	if attachHeldTool(player, toolId) then
		st.heldToolId = toolId
		player:SetAttribute("TradesHeldTool", toolId)
	end
end)

-- MOD-28 loading-screen milestone: set only after EVERY remote exists, including the
-- MOD-29 pegboard remotes and the MOD-30 ToolbeltHold remote (clients WaitForChild them).
Workspace:SetAttribute("TradesRemotesReady", true)

local PEG_HOUSE_X, PEG_HOUSE_Z = -46, 54
local PEG_LOCAL_X = -12.62 -- inside face of the back wall is local x = -12.8
local PEG_LOCAL_Z = 5.5 -- centred above the apprentice desk (DeskTop local z 1.4 .. 9.6)
local PEG_CENTRE_ABOVE_FLOOR = 6.6
local PEG_USE_MAX_DISTANCE = 16
local pegboardAnchor: BasePart? = nil

local function pegPart(parent: Instance, name: string, size: Vector3, cf: CFrame, col: Color3, mat: Enum.Material, collide: boolean?): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = cf
	p.Color = col
	p.Material = mat
	p.Anchored = true
	p.CanCollide = collide == true
	p.CanTouch = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p:SetAttribute("EntityType", "Props")
	p.Parent = parent
	return p
end

local function findStarterFloorTop(): number
	local house = Workspace:FindFirstChild("StarterHouse", true)
	local floor = if house then house:FindFirstChild("InteriorFloor") else nil
	if floor and floor:IsA("BasePart") then
		return floor.Position.Y + floor.Size.Y * 0.5
	end
	local spawn = Workspace:FindFirstChildWhichIsA("SpawnLocation", true)
	if spawn then
		return spawn.Position.Y - 0.25
	end
	return 0.2
end

local sendPegboard: (player: Player, action: string, extra: { [string]: any }?) -> ()

local function buildPegboard()
	if Workspace:FindFirstChild("StarterToolPegboard") then
		return
	end
	local waited = 0
	while ReplicatedStorage:GetAttribute("CityReady") ~= true and waited < 120 do
		waited += task.wait(0.1)
	end
	local floorTop = findStarterFloorTop()
	-- Board faces +X (into the room). lookAt: LookVector (-Z) points to +X world, so the
	-- room-facing face is the Front face; local +X of baseCF runs along world -Z.
	local pos = Vector3.new(PEG_HOUSE_X + PEG_LOCAL_X, floorTop + PEG_CENTRE_ABOVE_FLOOR, PEG_HOUSE_Z + PEG_LOCAL_Z)
	local baseCF = CFrame.lookAt(pos, pos + Vector3.new(1, 0, 0))

	local model = Instance.new("Model")
	model.Name = "StarterToolPegboard"

	local BOARD_W, BOARD_H = 7.6, 4.4
	local board = pegPart(model, "Pegboard", Vector3.new(BOARD_W, BOARD_H, 0.22), baseCF, Color3.fromRGB(176, 142, 98), Enum.Material.Wood, true)
	-- Slim dark frame
	local frameCol = Color3.fromRGB(52, 56, 64)
	pegPart(model, "FrameTop", Vector3.new(BOARD_W + 0.3, 0.18, 0.3), baseCF * CFrame.new(0, BOARD_H * 0.5 + 0.06, -0.02), frameCol, Enum.Material.Metal)
	pegPart(model, "FrameBottom", Vector3.new(BOARD_W + 0.3, 0.18, 0.3), baseCF * CFrame.new(0, -BOARD_H * 0.5 - 0.06, -0.02), frameCol, Enum.Material.Metal)
	pegPart(model, "FrameLeft", Vector3.new(0.18, BOARD_H + 0.3, 0.3), baseCF * CFrame.new(-BOARD_W * 0.5 - 0.06, 0, -0.02), frameCol, Enum.Material.Metal)
	pegPart(model, "FrameRight", Vector3.new(0.18, BOARD_H + 0.3, 0.3), baseCF * CFrame.new(BOARD_W * 0.5 + 0.06, 0, -0.02), frameCol, Enum.Material.Metal)

	-- Peg hole grid (subtle dark dots on the room-facing face)
	for row = 0, 4 do
		for col = 0, 10 do
			local hx = -3.3 + col * 0.66
			local hy = -1.25 + row * 0.5
			if hy < 1.35 then
				pegPart(model, "PegHole", Vector3.new(0.1, 0.1, 0.03), baseCF * CFrame.new(hx, hy, -0.12), Color3.fromRGB(92, 70, 46), Enum.Material.SmoothPlastic)
			end
		end
	end

	-- Title plate
	local plate = pegPart(model, "TitlePlate", Vector3.new(4.6, 0.56, 0.04), baseCF * CFrame.new(0, 1.78, -0.13), Color3.fromRGB(28, 34, 46), Enum.Material.SmoothPlastic)
	local sg = Instance.new("SurfaceGui")
	sg.Name = "TitleGui"
	sg.Face = Enum.NormalId.Front
	sg.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	sg.PixelsPerStud = 50
	sg.Parent = plate
	local title = Instance.new("TextLabel")
	title.Size = UDim2.fromScale(1, 1)
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBold
	title.TextScaled = true
	title.TextColor3 = Color3.fromRGB(232, 236, 242)
	title.Text = "TOOL PEGBOARD · APPRENTICE BENCH"
	title.Parent = sg

	-- Hanging tool silhouettes, one per discipline (left to right: Electrical, Civil, HVAC, Plumbing)
	local toolCols = {
		Color3.fromRGB(245, 184, 46),
		Color3.fromRGB(76, 178, 240),
		Color3.fromRGB(168, 124, 240),
		Color3.fromRGB(64, 198, 132),
	}
	for i, col in ipairs(toolCols) do
		local tx = -2.7 + (i - 1) * 1.8
		-- hook
		pegPart(model, "Hook" .. i, Vector3.new(0.08, 0.08, 0.34), baseCF * CFrame.new(tx, 1.05, -0.26), Color3.fromRGB(150, 156, 166), Enum.Material.Metal)
		-- tool body
		pegPart(model, "ToolBody" .. i, Vector3.new(0.42, 1.5, 0.16), baseCF * CFrame.new(tx, 0.1, -0.22), Color3.fromRGB(38, 42, 50), Enum.Material.SmoothPlastic)
		-- discipline colour band
		pegPart(model, "ToolBand" .. i, Vector3.new(0.44, 0.22, 0.18), baseCF * CFrame.new(tx, 0.55, -0.22), col, Enum.Material.SmoothPlastic)
		-- handle tip
		pegPart(model, "ToolTip" .. i, Vector3.new(0.16, 0.6, 0.12), baseCF * CFrame.new(tx, -0.9, -0.22), Color3.fromRGB(170, 176, 186), Enum.Material.Metal)
	end

	-- Small shelf under the board (workshop bench rail)
	pegPart(model, "BenchShelf", Vector3.new(BOARD_W, 0.16, 0.9), baseCF * CFrame.new(0, -BOARD_H * 0.5 - 0.3, -0.45), Color3.fromRGB(118, 84, 54), Enum.Material.Wood, true)

	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "PegboardPrompt"
	prompt.ActionText = "Use Tool Pegboard"
	prompt.ObjectText = "Starter House Workshop"
	prompt.KeyboardKeyCode = Enum.KeyCode.E
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = 10
	prompt.RequiresLineOfSight = false
	prompt.Parent = board

	model.PrimaryPart = board
	model.Parent = Workspace
	pegboardAnchor = board

	prompt.Triggered:Connect(function(player: Player)
		local st = initPlayer(player)
		if not st.dataLoaded then
			return
		end
		sendPegboard(player, "Open", nil)
	end)
end

-- True when the player stands close enough to the pegboard to use it.
local function nearPegboard(player: Player): boolean
	local anchor = pegboardAnchor
	local char = player.Character
	local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
	if not anchor or not hrp or not hrp:IsA("BasePart") then
		return false
	end
	return (hrp.Position - anchor.Position).Magnitude <= PEG_USE_MAX_DISTANCE
end

sendPegboard = function(player: Player, action: string, extra: { [string]: any }?)
	local st = initPlayer(player)
	local payload: { [string]: any } = {
		action = action,
		equippedTools = st.equippedTools,
		completedTasters = st.completedTasters,
		ownedTools = st.ownedTools,
		beltSlots = TradeJobsCatalog.TOOLBELT_SLOTS,
		heldToolId = st.heldToolId or "", -- MOD-30
	}
	if extra then
		for k, v in pairs(extra) do
			payload[k] = v
		end
	end
	PegboardStateEvent:FireClient(player, payload)
end

local pegboardLastAction: { [Player]: number } = {}

PegboardActionEvent.OnServerEvent:Connect(function(player: Player, action: unknown, id: unknown)
	if typeof(action) ~= "string" then
		return
	end
	local now = os.clock()
	if pegboardLastAction[player] and now - pegboardLastAction[player] < 0.15 then
		return
	end
	pegboardLastAction[player] = now
	local st = initPlayer(player)
	if not st.dataLoaded then
		return
	end

	if action == "Refresh" then
		sendPegboard(player, "Update", nil)
		return
	end
	if not nearPegboard(player) then
		sendPegboard(player, "Update", { toast = "Stand at the Starter House pegboard to do that.", toastTone = "amber" })
		return
	end

	if action == "Equip" or action == "Unequip" then
		if typeof(id) ~= "string" or not TradeJobsCatalog.IsKnownTool(id) then
			return
		end
		local toolName = TradeJobsCatalog.GetAnyToolName(id)
		local slot = table.find(st.equippedTools, id)
		if action == "Unequip" then
			if slot then
				table.remove(st.equippedTools, slot)
				st.dirty = true
				if st.heldToolId == id then
					holsterHeldTool(player, st) -- MOD-30: can't keep holding a tool that left the belt
				end
				pushState(player, nil)
				sendPegboard(player, "Update", { toast = toolName .. " stored on the pegboard.", toastTone = "green" })
			else
				sendPegboard(player, "Update", nil)
			end
			return
		end
		-- Equip
		if not st.ownedTools[id] then
			sendPegboard(player, "Update", { toast = toolName .. " isn't in your kit yet — buy it on Phone [P] Tools.", toastTone = "amber" })
			return
		end
		if slot then
			sendPegboard(player, "Update", nil)
			return
		end
		if #st.equippedTools >= TradeJobsCatalog.TOOLBELT_SLOTS then
			sendPegboard(player, "Update", {
				toast = string.format("Toolbelt full (%d slots) — store a tool first.", TradeJobsCatalog.TOOLBELT_SLOTS),
				toastTone = "amber",
			})
			return
		end
		table.insert(st.equippedTools, id)
		st.dirty = true
		pushState(player, nil)
		sendPegboard(player, "Update", { toast = toolName .. " added to your toolbelt.", toastTone = "green" })
		return
	end

	if action == "CompleteTaster" then
		if typeof(id) ~= "string" then
			return
		end
		local taster = TradeJobsCatalog.GetTaster(id)
		if not taster then
			return
		end
		if st.completedTasters[taster.id] then
			sendPegboard(player, "Update", { toast = "Taster already completed.", toastTone = "green" })
			return
		end
		if not table.find(st.equippedTools, taster.toolId) then
			sendPegboard(player, "Update", {
				toast = "Put the " .. TradeJobsCatalog.GetAnyToolName(taster.toolId) .. " on your toolbelt first.",
				toastTone = "amber",
			})
			return
		end

		st.completedTasters[taster.id] = true
		getCashValue(player).Value += taster.payout
		st.xp += taster.xpReward
		st.totalXp += taster.xpReward
		local leveledUp = false
		while st.xp >= TradeJobsCatalog.XPForNextLevel(st.level) do
			st.xp -= TradeJobsCatalog.XPForNextLevel(st.level)
			st.level += 1
			leveledUp = true
		end
		st.rank = TradeJobsCatalog.GetRankForLevel(st.level)
		st.dirty = true
		syncStatsAndAttributes(player, st)
		task.spawn(savePlayerData, player, false)
		task.spawn(pushLeaderboardScores, player, st, leveledUp)

		local extra: { [string]: any } = {
			completedTasterId = taster.id,
			toast = string.format("Taster Complete! +£%d · +%d XP", taster.payout, taster.xpReward),
			toastTone = "green",
		}
		if leveledUp then
			extra.lastLevelUp = { level = st.level, rank = st.rank }
		end
		pushState(player, extra)
		sendPegboard(player, "Update", nil)
		return
	end
end)

Players.PlayerRemoving:Connect(function(player: Player)
	pegboardLastAction[player] = nil
	toolbeltHoldLast[player] = nil -- MOD-30
end)

task.spawn(buildPegboard)

print("[Trades] TradeBoardService ready (Uncapped XP/Ranks, DataStore, Global Leaderboard, Overhead Tags, Player Recovery).")
