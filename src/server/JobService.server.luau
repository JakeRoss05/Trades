--!strict
-- JobService.server.luau
-- Server-authoritative job lifecycle, circuit inspection, and cash/reputation payouts.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CircuitSimulator = require(Shared:WaitForChild("CircuitSimulator"))
local JobCatalog = require(Shared:WaitForChild("JobCatalog"))

type ActiveJobState = {
	jobId: string,
	startedAt: number,
	attempts: number,
}

local activeJobs: { [number]: ActiveJobState } = {}

local function getOrCreateRemotes(): Folder
	local existing = ReplicatedStorage:FindFirstChild("Remotes")
	if existing and existing:IsA("Folder") then
		return existing
	end
	local folder = Instance.new("Folder")
	folder.Name = "Remotes"
	folder.Parent = ReplicatedStorage
	return folder
end

local function ensureRemote<T>(parent: Instance, className: string, name: string): T
	local found = parent:FindFirstChild(name)
	if found and found:IsA(className) then
		return found :: any
	end
	local inst = Instance.new(className)
	inst.Name = name
	inst.Parent = parent
	return inst :: any
end

local Remotes = getOrCreateRemotes()
local GetAvailableJobs = ensureRemote(Remotes, "RemoteFunction", "GetAvailableJobs") :: RemoteFunction
local RequestJob = ensureRemote(Remotes, "RemoteFunction", "RequestJob") :: RemoteFunction
local SubmitWiring = ensureRemote(Remotes, "RemoteFunction", "SubmitWiring") :: RemoteFunction
local JobUpdated = ensureRemote(Remotes, "RemoteEvent", "JobUpdated") :: RemoteEvent

local function ensurePlayerStats(player: Player)
	local leaderstats = player:FindFirstChild("leaderstats")
	if not leaderstats then
		leaderstats = Instance.new("Folder")
		leaderstats.Name = "leaderstats"
		leaderstats.Parent = player
	end

	local cash = leaderstats:FindFirstChild("Cash") :: IntValue?
	if not cash then
		cash = Instance.new("IntValue")
		cash.Name = "Cash"
		cash.Value = 650 -- Grounded starting cash: a modest float while renting the Oakwood starter flat
		player:SetAttribute("Cash", 650)
		player:SetAttribute("BankBalance", 0)
		player:SetAttribute("HasBusinessBank", false)
		cash.Parent = leaderstats
	end

	local rep = leaderstats:FindFirstChild("Reputation") :: IntValue?
	if not rep then
		rep = Instance.new("IntValue")
		rep.Name = "Reputation"
		rep.Value = 0
		rep.Parent = leaderstats
	end

	if player:GetAttribute("BusinessTier") == nil then
		player:SetAttribute("BusinessTier", 1)
	end
end

local function addPlayerRewards(player: Player, cashDelta: number, repDelta: number)
	local leaderstats = player:FindFirstChild("leaderstats")
	if not leaderstats then
		return
	end
	local cash = leaderstats:FindFirstChild("Cash") :: IntValue?
	local rep = leaderstats:FindFirstChild("Reputation") :: IntValue?
	if cash then
		cash.Value += cashDelta
		player:SetAttribute("Cash", cash.Value)
	end
	if rep then
		rep.Value += repDelta
	end
end

Players.PlayerAdded:Connect(function(player: Player)
	ensurePlayerStats(player)
end)

Players.PlayerRemoving:Connect(function(player: Player)
	activeJobs[player.UserId] = nil
end)

for _, player in ipairs(Players:GetPlayers()) do
	ensurePlayerStats(player)
end

GetAvailableJobs.OnServerInvoke = function(player: Player)
	local tier = (player:GetAttribute("BusinessTier") :: number?) or 1
	return JobCatalog.GetAvailableForTier(tier)
end

RequestJob.OnServerInvoke = function(player: Player, jobId: unknown)
	if typeof(jobId) ~= "string" then
		return { ok = false, reason = "Invalid job identifier." }
	end

	local job = JobCatalog.GetById(jobId)
	if not job then
		return { ok = false, reason = "Job not found in catalogue." }
	end

	local playerTier = (player:GetAttribute("BusinessTier") :: number?) or 1
	if playerTier < job.requiredTier then
		return {
			ok = false,
			reason = string.format("Requires Business Tier %d (you are Tier %d).", job.requiredTier, playerTier),
		}
	end

	activeJobs[player.UserId] = {
		jobId = job.id,
		startedAt = os.clock(),
		attempts = 0,
	}

	JobUpdated:FireClient(player, {
		event = "JobAccepted",
		job = job,
	})

	return { ok = true, job = job }
end

SubmitWiring.OnServerInvoke = function(player: Player, payload: unknown)
	local state = activeJobs[player.UserId]
	if not state then
		return { ok = false, reason = "You do not have an active job." }
	end

	if typeof(payload) ~= "table" then
		return { ok = false, reason = "Malformed wiring submission." }
	end

	local job = JobCatalog.GetById(state.jobId)
	if not job then
		activeJobs[player.UserId] = nil
		return { ok = false, reason = "Active job no longer exists." }
	end

	local rawBreaker = (payload :: any).breakerAmps
	local rawConnections = (payload :: any).connections

	if typeof(rawBreaker) ~= "number" or rawBreaker <= 0 then
		return { ok = false, reason = "Invalid breaker rating." }
	end
	if typeof(rawConnections) ~= "table" then
		return { ok = false, reason = "Connections list is required." }
	end

	-- Sanitise client-supplied wire connections before running solver
	local connections: { CircuitSimulator.WireConnection } = {}
	for _, entry in ipairs(rawConnections :: { any }) do
		if typeof(entry) == "table"
			and typeof(entry.fromNode) == "string"
			and typeof(entry.toNode) == "string"
			and (entry.colour == "Live" or entry.colour == "Neutral" or entry.colour == "Earth")
		then
			table.insert(connections, {
				fromNode = entry.fromNode,
				toNode = entry.toNode,
				colour = entry.colour,
			})
		end
	end

	state.attempts += 1

	local inspection = CircuitSimulator.Evaluate({
		voltage = job.voltage,
		breakerAmps = rawBreaker,
		connections = connections,
		loads = job.loads,
	})

	-- Enforce job-specific breaker ceiling so players cannot cheese every job with a 100 A MCB
	if rawBreaker > job.maxAllowedBreakerAmps then
		inspection.passed = false
		table.insert(inspection.issues, {
			code = "BREAKER_OVERSIZED",
			severity = "Error",
			message = string.format(
				"Breaker (%d A) exceeds maximum safe rating (%d A) for this installation's cable size.",
				rawBreaker,
				job.maxAllowedBreakerAmps
			),
		})
	end

	if not inspection.passed then
		JobUpdated:FireClient(player, {
			event = "InspectionFailed",
			jobId = job.id,
			inspection = inspection,
		})
		return {
			ok = true,
			passed = false,
			inspection = inspection,
			payout = 0,
			reputation = 0,
		}
	end

	-- Passed inspection: compute server-authoritative payout & reputation
	local elapsed = os.clock() - state.startedAt
	local speedBonus = if state.attempts == 1 and elapsed <= job.parTimeSeconds
		then math.round(job.basePayout * 0.15)
		else 0
	local totalPayout = job.basePayout + speedBonus
	local repEarned = job.baseReputation + (if speedBonus > 0 then 10 else 0)

	addPlayerRewards(player, totalPayout, repEarned)
	activeJobs[player.UserId] = nil

	JobUpdated:FireClient(player, {
		event = "JobCompleted",
		jobId = job.id,
		payout = totalPayout,
		reputation = repEarned,
		inspection = inspection,
	})

	return {
		ok = true,
		passed = true,
		inspection = inspection,
		payout = totalPayout,
		reputation = repEarned,
	}
end
