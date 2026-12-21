--!strict
-- JobCatalog.luau
-- Starter electrical and engineering contracts across Tiers 1–4.

local CircuitSimulator = require(script.Parent.CircuitSimulator)

export type JobDefinition = {
	id: string,
	title: string,
	district: string,
	requiredTier: number,
	description: string,
	voltage: number,
	recommendedBreakerAmps: number,
	maxAllowedBreakerAmps: number,
	basePayout: number,
	baseReputation: number,
	parTimeSeconds: number,
	loads: { CircuitSimulator.LoadSpec },
}

local JobCatalog = {}

local JOBS: { JobDefinition } = {
	{
		id = "kitchen_socket",
		title = "Faulty Kitchen Double Socket",
		district = "Oakwood Terrace",
		requiredTier = 1,
		description = "A terraced house kitchen socket has lost power. Re-terminate Live, Neutral, and Earth on the 32 A ring final and verify under kettle load.",
		voltage = 230,
		recommendedBreakerAmps = 32,
		maxAllowedBreakerAmps = 32,
		basePayout = 110,
		baseReputation = 25,
		parTimeSeconds = 180,
		loads = {
			{ id = "kettle", name = "Kitchen Kettle (3 kW)", watts = 3000, requiresEarth = true },
		},
	},
	{
		id = "consumer_unit_upgrade",
		title = "Consumer Unit RCBO Upgrade",
		district = "Brampton Crescent",
		requiredTier = 2,
		description = "Upgrade an ageing kitchen fuse box to a modern RCBO consumer unit capable of handling both the fan oven and kettle safely.",
		voltage = 230,
		recommendedBreakerAmps = 40,
		maxAllowedBreakerAmps = 40,
		basePayout = 340,
		baseReputation = 65,
		parTimeSeconds = 240,
		loads = {
			{ id = "kettle", name = "Kitchen Kettle (3 kW)", watts = 3000, requiresEarth = true },
			{ id = "oven", name = "Electric Fan Oven", watts = 3600, requiresEarth = true },
		},
	},
	{
		id = "shopfront_lighting",
		title = "High-Street Shopfront Lighting & Display",
		district = "Market High Street",
		requiredTier = 3,
		description = "Wire a commercial retail lighting and display radial supplying LED downlights, fascia signage, and a chilled display cabinet.",
		voltage = 230,
		recommendedBreakerAmps = 16,
		maxAllowedBreakerAmps = 20,
		basePayout = 980,
		baseReputation = 120,
		parTimeSeconds = 300,
		loads = {
			{ id = "led_lights", name = "LED Downlights (12x15 W)", watts = 180, requiresEarth = true },
			{ id = "shop_sign", name = "Illuminated Shop Fascia", watts = 650, requiresEarth = true },
			{ id = "fridge", name = "Commercial Display Fridge", watts = 900, requiresEarth = true },
		},
	},
	{
		id = "backup_generator_ats",
		title = "Backup Generator Transfer Switch",
		district = "Docklands Industrial Estate",
		requiredTier = 4,
		description = "Commission a 50 A automatic transfer switch and interlocked essential-load bus for a commercial engineering workshop.",
		voltage = 230,
		recommendedBreakerAmps = 50,
		maxAllowedBreakerAmps = 63,
		basePayout = 1850,
		baseReputation = 240,
		parTimeSeconds = 360,
		loads = {
			{ id = "compressor", name = "Workshop Air Compressor", watts = 2200, requiresEarth = true },
			{ id = "gen_bus", name = "Essential Backup Bus", watts = 4500, requiresEarth = true },
		},
	},
}

local JOBS_BY_ID: { [string]: JobDefinition } = {}
for _, job in ipairs(JOBS) do
	JOBS_BY_ID[job.id] = job
end

function JobCatalog.GetAll(): { JobDefinition }
	return JOBS
end

function JobCatalog.GetById(jobId: string): JobDefinition?
	return JOBS_BY_ID[jobId]
end

function JobCatalog.GetAvailableForTier(businessTier: number): { JobDefinition }
	local available: { JobDefinition } = {}
	for _, job in ipairs(JOBS) do
		if job.requiredTier <= businessTier then
			table.insert(available, job)
		end
	end
	return available
end

return JobCatalog
