--!strict
-- CircuitSimulator.luau
-- Deterministic electrical circuit validator & load solver for Trades.
-- Shared between client (for live preview/multimeter) and server (authoritative inspection).
-- Follows UK BS 7671 colour conventions: Live (Brown), Neutral (Blue), Earth/CPC (Green & Yellow).

export type WireColour = "Live" | "Neutral" | "Earth"

export type WireConnection = {
	fromNode: string,
	toNode: string,
	colour: WireColour,
}

export type LoadSpec = {
	id: string,
	name: string,
	watts: number,
	requiresEarth: boolean?,
}

export type CircuitSubmission = {
	voltage: number?,
	breakerAmps: number,
	connections: { WireConnection },
	loads: { LoadSpec },
}

export type DiagnosticIssue = {
	code: string,
	severity: "Error" | "Warning",
	message: string,
}

export type ContinuityReport = {
	live: boolean,
	neutral: boolean,
	earth: boolean,
}

export type InspectionResult = {
	passed: boolean,
	energised: boolean,
	breakerTripped: boolean,
	hasShortCircuit: boolean,
	totalWatts: number,
	currentAmps: number,
	utilisationPct: number,
	continuity: ContinuityReport,
	issues: { DiagnosticIssue },
}

local DEFAULT_VOLTAGE = 230 -- UK standard nominal mains voltage (230 V AC, 50 Hz)

local TERMINAL_PANEL_L = "PANEL_L"
local TERMINAL_PANEL_N = "PANEL_N"
local TERMINAL_PANEL_E = "PANEL_E"
local TERMINAL_LOAD_L = "LOAD_L"
local TERMINAL_LOAD_N = "LOAD_N"
local TERMINAL_LOAD_E = "LOAD_E"

local CircuitSimulator = {}

type AdjacencyMap = { [string]: { string } }

local function addEdge(adj: AdjacencyMap, a: string, b: string)
	if not adj[a] then
		adj[a] = {}
	end
	if not adj[b] then
		adj[b] = {}
	end
	table.insert(adj[a], b)
	table.insert(adj[b], a)
end

local function hasPath(adj: AdjacencyMap, startNode: string, targetNode: string): boolean
	if startNode == targetNode then
		return true
	end
	if not adj[startNode] then
		return false
	end

	local visited: { [string]: boolean } = { [startNode] = true }
	local queue: { string } = { startNode }
	local head = 1

	while head <= #queue do
		local current = queue[head]
		head += 1
		local neighbours = adj[current]
		if neighbours then
			for _, nextNode in ipairs(neighbours) do
				if nextNode == targetNode then
					return true
				end
				if not visited[nextNode] then
					visited[nextNode] = true
					table.insert(queue, nextNode)
				end
			end
		end
	end

	return false
end

--- Evaluates a submitted circuit layout and returns a structured inspection report.
function CircuitSimulator.Evaluate(submission: CircuitSubmission): InspectionResult
	local voltage = submission.voltage or DEFAULT_VOLTAGE
	local breakerAmps = submission.breakerAmps
	local issues: { DiagnosticIssue } = {}

	-- Build full electrical adjacency graph (all wires regardless of insulation colour)
	-- plus colour-segregated graphs to catch wrong cable colour usage.
	local allAdj: AdjacencyMap = {}
	local byColour: { [WireColour]: AdjacencyMap } = {
		Live = {},
		Neutral = {},
		Earth = {},
	}

	for _, wire in ipairs(submission.connections) do
		if wire.fromNode ~= "" and wire.toNode ~= "" then
			addEdge(allAdj, wire.fromNode, wire.toNode)
			local colourMap = byColour[wire.colour]
			if colourMap then
				addEdge(colourMap, wire.fromNode, wire.toNode)
			end
		end
	end

	-- 1. Dead short detection: direct conductive path between supply terminals
	local liveToNeutralShort = hasPath(allAdj, TERMINAL_PANEL_L, TERMINAL_PANEL_N)
	local liveToEarthShort = hasPath(allAdj, TERMINAL_PANEL_L, TERMINAL_PANEL_E)
	local hasShortCircuit = liveToNeutralShort or liveToEarthShort

	if liveToNeutralShort then
		table.insert(issues, {
			code = "SHORT_LN",
			severity = "Error",
			message = "Dead short detected between Live (L) and Neutral (N) supply terminals.",
		})
	end
	if liveToEarthShort then
		table.insert(issues, {
			code = "SHORT_LE",
			severity = "Error",
			message = "Earth fault detected: Live (L) is shorted directly to Earth (CPC).",
		})
	end

	-- 2. Reversed polarity detection
	local reversedLiveToN = hasPath(allAdj, TERMINAL_PANEL_L, TERMINAL_LOAD_N)
	local reversedNeutralToL = hasPath(allAdj, TERMINAL_PANEL_N, TERMINAL_LOAD_L)
	if (reversedLiveToN or reversedNeutralToL) and not hasShortCircuit then
		table.insert(issues, {
			code = "REVERSED_POLARITY",
			severity = "Error",
			message = "Reversed polarity: Live and Neutral conductors are crossed at the load.",
		})
	end

	-- 3. Continuity checks on Live, Neutral, and Earth
	local liveOk = hasPath(allAdj, TERMINAL_PANEL_L, TERMINAL_LOAD_L)
	local neutralOk = hasPath(allAdj, TERMINAL_PANEL_N, TERMINAL_LOAD_N)
	local earthOk = hasPath(allAdj, TERMINAL_PANEL_E, TERMINAL_LOAD_E)

	if not liveOk then
		table.insert(issues, {
			code = "OPEN_LIVE",
			severity = "Error",
			message = "Open circuit on Live (Brown): no continuity from MCB to load L terminal.",
		})
	end
	if not neutralOk then
		table.insert(issues, {
			code = "OPEN_NEUTRAL",
			severity = "Error",
			message = "Open circuit on Neutral (Blue): return path to consumer unit neutral bar is incomplete.",
		})
	end

	local earthRequired = false
	local totalWatts = 0
	for _, loadSpec in ipairs(submission.loads) do
		totalWatts += math.max(0, loadSpec.watts)
		if loadSpec.requiresEarth ~= false then
			earthRequired = true
		end
	end

	if earthRequired and not earthOk then
		table.insert(issues, {
			code = "OPEN_EARTH",
			severity = "Error",
			message = "Missing Earth (CPC) continuity: exposed metalwork is unbonded.",
		})
	end

	-- 4. Colour-coding compliance check (BS 7671)
	if liveOk and not hasPath(byColour.Live, TERMINAL_PANEL_L, TERMINAL_LOAD_L) then
		table.insert(issues, {
			code = "COLOUR_LIVE",
			severity = "Warning",
			message = "Live path uses a non-Brown conductor; re-sleeve or replace with Brown Live cable.",
		})
	end
	if neutralOk and not hasPath(byColour.Neutral, TERMINAL_PANEL_N, TERMINAL_LOAD_N) then
		table.insert(issues, {
			code = "COLOUR_NEUTRAL",
			severity = "Warning",
			message = "Neutral path uses a non-Blue conductor; replace with Blue Neutral cable.",
		})
	end
	if earthOk and not hasPath(byColour.Earth, TERMINAL_PANEL_E, TERMINAL_LOAD_E) then
		table.insert(issues, {
			code = "COLOUR_EARTH",
			severity = "Warning",
			message = "Earth path uses a non-Green/Yellow conductor; replace with sleeved CPC.",
		})
	end

	-- 5. Load & breaker amperage calculation
	local circuitComplete = liveOk and neutralOk and not hasShortCircuit
	local currentAmps = if circuitComplete and voltage > 0 then totalWatts / voltage else 0
	local utilisationPct = if breakerAmps > 0 then (currentAmps / breakerAmps) * 100 else 0
	local overloaded = currentAmps > breakerAmps

	if overloaded then
		table.insert(issues, {
			code = "OVERLOAD_TRIP",
			severity = "Error",
			message = string.format(
				"Overload trip: total load %.1f A (%d W) exceeds %d A MCB rating.",
				currentAmps,
				totalWatts,
				breakerAmps
			),
		})
	elseif utilisationPct > 85 and circuitComplete then
		table.insert(issues, {
			code = "HIGH_UTILISATION",
			severity = "Warning",
			message = string.format(
				"Breaker running at %.0f%% capacity; consider uprating MCB or splitting loads.",
				utilisationPct
			),
		})
	end

	local breakerTripped = hasShortCircuit or overloaded
	local energised = circuitComplete and not breakerTripped

	local hasError = false
	for _, issue in ipairs(issues) do
		if issue.severity == "Error" then
			hasError = true
			break
		end
	end

	return {
		passed = (not hasError) and energised,
		energised = energised,
		breakerTripped = breakerTripped,
		hasShortCircuit = hasShortCircuit,
		totalWatts = totalWatts,
		currentAmps = math.floor(currentAmps * 10 + 0.5) / 10,
		utilisationPct = math.floor(utilisationPct + 0.5),
		continuity = {
			live = liveOk,
			neutral = neutralOk,
			earth = earthOk,
		},
		issues = issues,
	}
end

return CircuitSimulator
