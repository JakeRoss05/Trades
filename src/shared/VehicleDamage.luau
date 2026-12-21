--!strict
-- VehicleDamage.luau
-- Shared 6-zone directional vehicle damage, performance degradation, and itemised £ repair
-- bill calculator used by both the player's Trades Trade Van and AI traffic vehicles.

export type ZoneId =
	"FrontEngine"
	| "RearBody"
	| "LeftSide"
	| "RightSide"
	| "TireFL"
	| "TireFR"
	| "TireRL"
	| "TireRR"
	| "Glass"

export type DamageState = {
	FrontEngine: number,
	RearBody: number,
	LeftSide: number,
	RightSide: number,
	TireFL: number,
	TireFR: number,
	TireRL: number,
	TireRR: number,
	Glass: number,
}

export type RepairLineItem = {
	zone: string,
	label: string,
	cost: number,
}

export type RepairQuote = {
	totalCost: number,
	items: { RepairLineItem },
}

export type PerformanceMultipliers = {
	engineDead: boolean,
	speedMult: number,
	accelMult: number,
	steerPull: number, -- negative pulls left, positive pulls right
	wobble: number,
	blownTireCount: number,
	overallHealth: number,
}

local VehicleDamage = {}

VehicleDamage.ZONES = {
	"FrontEngine",
	"RearBody",
	"LeftSide",
	"RightSide",
	"TireFL",
	"TireFR",
	"TireRL",
	"TireRR",
	"Glass",
} :: { ZoneId }

function VehicleDamage.CreateFreshState(): DamageState
	return {
		FrontEngine = 100,
		RearBody = 100,
		LeftSide = 100,
		RightSide = 100,
		TireFL = 100,
		TireFR = 100,
		TireRL = 100,
		TireRR = 100,
		Glass = 100,
	}
end

--- Classifies a local-space impact point (relative to vehicle chassis CFrame, where -Z is front)
--- into a primary body zone and an optional tire zone if the impact occurred near a wheel well.
function VehicleDamage.ClassifyImpactZone(localPoint: Vector3, halfSize: Vector3): (ZoneId, ZoneId?)
	local hx = math.max(1, halfSize.X)
	local hz = math.max(1, halfSize.Z)
	local nx = localPoint.X / hx -- -1 left, +1 right
	local nz = localPoint.Z / hz -- -1 front, +1 rear

	local primary: ZoneId
	if nz <= -0.45 and math.abs(nx) <= 0.95 then
		primary = "FrontEngine"
	elseif nz >= 0.45 and math.abs(nx) <= 0.95 then
		primary = "RearBody"
	elseif nx < 0 then
		primary = "LeftSide"
	else
		primary = "RightSide"
	end

	-- Detect corner / wheel-well hits that can damage or blow out a tire
	local tire: ZoneId? = nil
	if math.abs(nx) >= 0.42 then
		if nz <= -0.18 then
			tire = if nx < 0 then "TireFL" else "TireFR"
		elseif nz >= 0.18 then
			tire = if nx < 0 then "TireRL" else "TireRR"
		end
	end

	return primary, tire
end

--- Calculates HP damage from an impact speed (studs/s). Below 13 studs/s causes negligible scuff.
function VehicleDamage.ComputeImpactDamage(speedStuds: number, zone: ZoneId): number
	if speedStuds < 13 then
		return 0
	end
	local excess = speedStuds - 13
	local base = math.clamp(excess * 1.15 + (excess * excess) * 0.018, 2, 78)
	if zone == "FrontEngine" then
		return math.floor(base * 1.05 + 0.5)
	elseif zone == "TireFL" or zone == "TireFR" or zone == "TireRL" or zone == "TireRR" then
		return math.floor(base * 1.25 + 0.5)
	elseif zone == "Glass" then
		return math.floor(base * 1.1 + 0.5)
	end
	return math.floor(base * 0.9 + 0.5)
end

--- Applies a directional impact to a DamageState in place and returns the zones & HP lost.
function VehicleDamage.ApplyImpact(
	state: DamageState,
	localPoint: Vector3,
	halfSize: Vector3,
	speedStuds: number
): { primary: ZoneId, primaryDmg: number, tire: ZoneId?, tireDmg: number, glassDmg: number }
	local primary, tire = VehicleDamage.ClassifyImpactZone(localPoint, halfSize)
	local primaryDmg = VehicleDamage.ComputeImpactDamage(speedStuds, primary)
	if primary == "FrontEngine" then
		-- Tougher engine: bumps under 35 studs/s only dent panels; heavier frontal hits do ~1/3 engine damage
		primaryDmg = if speedStuds < 35 then 0 else math.floor(primaryDmg / 3 + 0.5)
	end
	if primaryDmg > 0 then
		state[primary] = math.max(0, state[primary] - primaryDmg)
	end

	local tireDmg = 0
	if tire and speedStuds >= 18 then
		tireDmg = VehicleDamage.ComputeImpactDamage(speedStuds * 0.92, tire)
		state[tire] = math.max(0, state[tire] - tireDmg)
	end

	local glassDmg = 0
	if primary == "FrontEngine" and speedStuds >= 24 then
		glassDmg = VehicleDamage.ComputeImpactDamage(speedStuds * 0.85, "Glass")
		state.Glass = math.max(0, state.Glass - glassDmg)
	end

	return {
		primary = primary,
		primaryDmg = primaryDmg,
		tire = tire,
		tireDmg = tireDmg,
		glassDmg = glassDmg,
	}
end

--- Computes an itemised £ repair bill for all damaged zones.
function VehicleDamage.ComputeRepairQuote(state: DamageState): RepairQuote
	local items: { RepairLineItem } = {}
	local total = 0

	local function addItem(zone: string, label: string, hp: number, maxCost: number)
		local missing = math.clamp(100 - hp, 0, 100)
		if missing >= 2 then
			local cost = math.max(15, math.floor((missing / 100) * maxCost + 0.5))
			table.insert(items, { zone = zone, label = label, cost = cost })
			total += cost
		end
	end

	addItem("FrontEngine", if state.FrontEngine <= 0 then "Engine Rebuild & Front Bumper" else "Front Bumper & Radiator", state.FrontEngine, 380)
	addItem("RearBody", "Rear Doors & Bumper", state.RearBody, 165)
	addItem("LeftSide", "Left Panel & Wing Mirror", state.LeftSide, 145)
	addItem("RightSide", "Right Panel & Wing Mirror", state.RightSide, 145)
	addItem("Glass", "Windscreen & Headlights", state.Glass, 95)

	local tires: { { id: ZoneId, label: string } } = {
		{ id = "TireFL", label = "Front-Left Tyre" },
		{ id = "TireFR", label = "Front-Right Tyre" },
		{ id = "TireRL", label = "Rear-Left Tyre" },
		{ id = "TireRR", label = "Rear-Right Tyre" },
	}
	for _, t in ipairs(tires) do
		local hp = state[t.id]
		if hp <= 0 then
			table.insert(items, { zone = t.id, label = t.label .. " (Blown)", cost = 120 })
			total += 120
		elseif hp < 85 then
			local cost = math.max(20, math.floor(((100 - hp) / 100) * 95 + 0.5))
			table.insert(items, { zone = t.id, label = t.label .. " Alignment", cost = cost })
			total += cost
		end
	end

	return {
		totalCost = total,
		items = items,
	}
end

--- Translates current damage into driving performance penalties.
function VehicleDamage.GetPerformanceMultipliers(state: DamageState): PerformanceMultipliers
	local engineDead = state.FrontEngine <= 0
	local engineFactor = math.clamp(state.FrontEngine / 100, 0, 1)

	local blownCount = 0
	local steerPull = 0
	if state.TireFL <= 0 then
		blownCount += 1
		steerPull -= 0.24
	end
	if state.TireFR <= 0 then
		blownCount += 1
		steerPull += 0.24
	end
	if state.TireRL <= 0 then
		blownCount += 1
		steerPull -= 0.14
	end
	if state.TireRR <= 0 then
		blownCount += 1
		steerPull += 0.14
	end

	local tireSpeedMult = math.max(0.32, 1 - blownCount * 0.18)
	local speedMult = if engineDead then 0 else (0.55 + 0.45 * engineFactor) * tireSpeedMult
	local accelMult = if engineDead then 0 else (0.45 + 0.55 * engineFactor) * math.max(0.45, 1 - blownCount * 0.14)
	local wobble = blownCount * 0.08 + (if state.FrontEngine < 35 then 0.03 else 0)

	local overall = (
		state.FrontEngine * 2.2
		+ state.RearBody
		+ state.LeftSide
		+ state.RightSide
		+ state.Glass * 0.8
		+ (state.TireFL + state.TireFR + state.TireRL + state.TireRR) * 0.5
	) / 8.0

	return {
		engineDead = engineDead,
		speedMult = speedMult,
		accelMult = accelMult,
		steerPull = steerPull,
		wobble = wobble,
		blownTireCount = blownCount,
		overallHealth = math.clamp(overall, 0, 100),
	}
end

--- Writes all DamageState zones and computed RepairCost onto a Model's attributes.
function VehicleDamage.WriteAttributes(model: Instance, state: DamageState)
	model:SetAttribute("Damage_FrontEngine", state.FrontEngine)
	model:SetAttribute("Damage_RearBody", state.RearBody)
	model:SetAttribute("Damage_LeftSide", state.LeftSide)
	model:SetAttribute("Damage_RightSide", state.RightSide)
	model:SetAttribute("Damage_TireFL", state.TireFL)
	model:SetAttribute("Damage_TireFR", state.TireFR)
	model:SetAttribute("Damage_TireRL", state.TireRL)
	model:SetAttribute("Damage_TireRR", state.TireRR)
	model:SetAttribute("Damage_Glass", state.Glass)
	local quote = VehicleDamage.ComputeRepairQuote(state)
	model:SetAttribute("RepairCost", quote.totalCost)
	model:SetAttribute("EngineDead", state.FrontEngine <= 0)
end

--- Reads DamageState back from a Model's attributes.
function VehicleDamage.ReadAttributes(model: Instance): DamageState
	local function num(attr: string): number
		local v = model:GetAttribute(attr)
		return if typeof(v) == "number" then v else 100
	end
	return {
		FrontEngine = num("Damage_FrontEngine"),
		RearBody = num("Damage_RearBody"),
		LeftSide = num("Damage_LeftSide"),
		RightSide = num("Damage_RightSide"),
		TireFL = num("Damage_TireFL"),
		TireFR = num("Damage_TireFR"),
		TireRL = num("Damage_TireRL"),
		TireRR = num("Damage_TireRR"),
		Glass = num("Damage_Glass"),
	}
end

return VehicleDamage
