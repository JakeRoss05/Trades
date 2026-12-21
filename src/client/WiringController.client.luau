--!strict
-- WiringController.client.luau
-- Starter client controller for requesting jobs, previewing circuits locally, and submitting to the server.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CircuitSimulator = require(Shared:WaitForChild("CircuitSimulator"))

local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local GetAvailableJobs = Remotes:WaitForChild("GetAvailableJobs") :: RemoteFunction
local RequestJob = Remotes:WaitForChild("RequestJob") :: RemoteFunction
local SubmitWiring = Remotes:WaitForChild("SubmitWiring") :: RemoteFunction
local PurchaseProperty = Remotes:WaitForChild("PurchaseProperty") :: RemoteFunction
local JobUpdated = Remotes:WaitForChild("JobUpdated") :: RemoteEvent
local PropertyUpdated = Remotes:WaitForChild("PropertyUpdated") :: RemoteEvent

local WiringController = {}

JobUpdated.OnClientEvent:Connect(function(data: any)
	if data.event == "JobAccepted" then
		print(string.format("[Trades] Accepted job: %s (%s)", data.job.title, data.job.district))
	elseif data.event == "JobCompleted" then
		print(string.format("[Trades] Inspection PASSED! Earned £%d and +%d Rep.", data.payout, data.reputation))
	elseif data.event == "InspectionFailed" then
		warn("[Trades] Inspection FAILED. Diagnostics:")
		for _, issue in ipairs(data.inspection.issues) do
			warn(string.format("  - [%s] %s", issue.code, issue.message))
		end
	end
end)

PropertyUpdated.OnClientEvent:Connect(function(data: any)
	if data.event == "PropertyPurchased" then
		print(string.format("[Trades] Purchased %s! Business Tier is now %d.", data.property.name, data.businessTier))
	elseif data.event == "RetainerPaid" then
		print(string.format("[Trades] Maintenance retainers received: +£%d", data.amount))
	end
end)

function WiringController.FetchAvailableJobs()
	return GetAvailableJobs:InvokeServer()
end

function WiringController.AcceptJob(jobId: string)
	return RequestJob:InvokeServer(jobId)
end

function WiringController.SubmitBoard(breakerAmps: number, connections: { CircuitSimulator.WireConnection })
	return SubmitWiring:InvokeServer({
		breakerAmps = breakerAmps,
		connections = connections,
	})
end

function WiringController.BuyProperty(propertyId: string)
	return PurchaseProperty:InvokeServer(propertyId)
end

-- Quick Studio playtest helper: press [J] in Play Solo to run a complete Tier 1 kitchen socket job
-- from request -> clean BS 7671 wiring submission -> server inspection -> payout.
UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
	if gameProcessed then
		return
	end
	if input.KeyCode == Enum.KeyCode.J then
		print("[Trades] Running Tier 1 Kitchen Socket playtest...")
		local accepted = WiringController.AcceptJob("kitchen_socket")
		if not accepted.ok then
			warn("[Trades] Could not accept job:", accepted.reason)
			return
		end

		local cleanWiring: { CircuitSimulator.WireConnection } = {
			{ fromNode = "PANEL_L", toNode = "LOAD_L", colour = "Live" },
			{ fromNode = "PANEL_N", toNode = "LOAD_N", colour = "Neutral" },
			{ fromNode = "PANEL_E", toNode = "LOAD_E", colour = "Earth" },
		}

		local result = WiringController.SubmitBoard(32, cleanWiring)
		print("[Trades] Server response:", result.passed and "PASS" or "FAIL", "Load:", result.inspection.currentAmps, "A")
	end
end)

print("[Trades] WiringController ready. Press [J] in Roblox Studio Play Solo to test a Tier 1 wiring job.")
