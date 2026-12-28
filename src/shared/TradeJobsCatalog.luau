--!strict
-- TradeJobsCatalog.luau
-- Apprentice starter tools, Dave's Engineering opening story jobs, repeatable radiant callouts,
-- and engineering business split-off branches for TRADES.

export type ToolDef = {
	id: string,
	name: string,
	price: number,
	description: string,
	icon: string,
}

export type RepairStep = {
	title: string,
	actionLabel: string,
	detail: string,
	sfxKey: string, -- key in AudioManifest.Electrical
}

export type TradeJobDef = {
	id: string,
	title: string,
	customer: string,
	address: string,
	district: string,
	payout: number,
	reputation: number,
	xpReward: number,
	requiredTools: { string },
	customerNote: string,
	position: Vector3,
	unlockAfter: string?, -- job id that must be completed first
	repeatable: boolean,
	isQualifying: boolean?, -- MOD-31: one of the 4 Qualifying Sign-Off missions
	discipline: string?, -- MOD-31: "electrical" | "civil" | "mechanical_hvac" | "plumbing_utilities"
	steps: { RepairStep },
}

export type BranchDef = {
	id: string,
	name: string,
	summary: string,
	accent: Color3,
}

local TradeJobsCatalog = {}

TradeJobsCatalog.STARTING_CASH = 650
TradeJobsCatalog.SPLIT_OFF_TARGET_JOBS = 4
TradeJobsCatalog.QUALIFYING_TOTAL = 4 -- MOD-31: 4 Qualifying Sign-Off missions
TradeJobsCatalog.STARTUP_GRANT_CASH = 1500 -- MOD-31: one-time Startup Grant cash reward
TradeJobsCatalog.STARTUP_GRANT_XP = 250 -- MOD-31: one-time Startup Grant XP reward

TradeJobsCatalog.DAVE_INTRO_MESSAGE = {
	id = "dave_intro",
	sender = "Dave (Dave's Engineering)",
	time = "08:02",
	body = "Morning! Welcome to Dave's Engineering. I've left the company starter van outside your flat and put your first apprentice callouts on TradeBoard. Grab your starter kit on the Tools tab with your £650 grant, knock out Mrs. Patel's tripped breaker down the street, and once you've got enough jobs under your belt you can branch out and start your own firm.",
}

TradeJobsCatalog.FOLLOWUP_MESSAGES = {
	patel_breaker = {
		id = "dave_after_patel",
		sender = "Dave (Dave's Engineering)",
		time = "09:15",
		body = "Tidy job at Mrs. Patel's! She rang the office saying the kettle's back on. I've unlocked the Oak Street Bakery faulty double socket for you (£240) — pick up a Wire Stripper and Digital Multimeter on the Tools tab first.",
	},
	oak_bakery_socket = {
		id = "dave_after_bakery",
		sender = "Dave (Dave's Engineering)",
		time = "10:40",
		body = "Cracking work at Oak Street Bakery! You're getting quick on the tools. I've opened up the live TradeBoard callouts across Harbour Office, Westbury Terrace, and Northgate — knock out two more jobs and you'll have the rep to split off and launch your own engineering firm.",
	},
	split_off_ready = {
		id = "dave_split_ready",
		sender = "Dave (Dave's Engineering)",
		time = "12:05",
		body = "You've done your time as an apprentice and earned a proper name round town. Open the Career strip on your phone whenever you're ready to pick your branch and register your own firm!",
	},
}

TradeJobsCatalog.Tools = {
	{
		id = "voltage_tester",
		name = "Voltage Tester",
		price = 120,
		description = "GS38 two-pole UK 230V voltage & dead-circuit prover.",
		icon = "⚡",
	},
	{
		id = "insulated_screwdrivers",
		name = "Insulated Screwdriver Set",
		price = 95,
		description = "VDE 1000V rated slotted & PZ2 terminal drivers.",
		icon = "🪛",
	},
	{
		id = "wire_stripper",
		name = "Wire Stripper & Crimper",
		price = 110,
		description = "Precision twin-and-earth sheath stripper and ferrule crimper.",
		icon = "✂",
	},
	{
		id = "digital_multimeter",
		name = "Digital Multimeter",
		price = 185,
		description = "True-RMS AC/DC voltage, continuity & ring-final tester.",
		icon = "📟",
	},
} :: { ToolDef }

TradeJobsCatalog.Branches = {
	{
		id = "electrical",
		name = "Electrical Engineering",
		summary = "Domestic rewires, commercial distribution & 11kV substations.",
		accent = Color3.fromRGB(245, 184, 46),
	},
	{
		id = "civil",
		name = "Civil Engineering",
		summary = "Road infrastructure, bridges, drainage & site earthworks.",
		accent = Color3.fromRGB(76, 178, 240),
	},
	{
		id = "mechanical_hvac",
		name = "Mechanical & HVAC",
		summary = "Heat pumps, commercial plant rooms & industrial ventilation.",
		accent = Color3.fromRGB(168, 124, 240),
	},
	{
		id = "plumbing_utilities",
		name = "Plumbing & Utilities",
		summary = "Mains water, boilers, gas-safe systems & municipal utilities.",
		accent = Color3.fromRGB(64, 198, 132),
	},
} :: { BranchDef }

TradeJobsCatalog.Jobs = {
	{
		id = "patel_breaker",
		title = "Mrs. Patel — Tripped Kitchen Breaker",
		customer = "Mrs. Patel",
		address = "14 High Street South",
		district = "High Street",
		payout = 140,
		reputation = 30,
		xpReward = 65,
		requiredTools = { "voltage_tester", "insulated_screwdrivers" },
		customerNote = "Kettle tripped the 32A kitchen MCB and it won't hold. Meter box is right by the front porch.",
		position = Vector3.new(83.4, 0, 87.6), -- LG-4: road-adjacent job site
		unlockAfter = nil,
		repeatable = false,
		steps = {
			{
				title = "1. Prove Dead / Test Circuit",
				actionLabel = "Test with Voltage Tester",
				detail = "Check incoming 230V mains and verify the tripped 32A kitchen radial.",
				sfxKey = "MultimeterBeep",
			},
			{
				title = "2. Tighten Loose Neutral Terminal",
				actionLabel = "Isolate & Tighten Busbar",
				detail = "Isolate main switch and re-torque the arcing kitchen neutral on the busbar.",
				sfxKey = "SparkShort",
			},
			{
				title = "3. Reset MCB & Load Test",
				actionLabel = "Reset 32A Breaker",
				detail = "Throw the 32A kitchen MCB back ON and verify stable 230V supply.",
				sfxKey = "BreakerSnap",
			},
		},
	},
	{
		id = "oak_bakery_socket",
		title = "Oak Street Bakery — Faulty Double Socket",
		customer = "Oak Street Bakery",
		address = "4 Market Avenue West",
		district = "High Street",
		payout = 240,
		reputation = 45,
		xpReward = 110,
		requiredTools = { "wire_stripper", "digital_multimeter" },
		customerNote = "Counter double socket crackled and lost power to the espresso grinder. External isolation panel by the side alley.",
		position = Vector3.new(65.3, 0, -44.5), -- LG-4: road-adjacent job site
		unlockAfter = "patel_breaker",
		repeatable = false,
		steps = {
			{
				title = "1. Safe Isolation & Continuity Check",
				actionLabel = "Verify 0V with Multimeter",
				detail = "Confirm safe isolation at the bakery sub-board and check ring continuity.",
				sfxKey = "MultimeterBeep",
			},
			{
				title = "2. Strip & Re-terminate Conductors",
				actionLabel = "Strip & Crimp Ring Final",
				detail = "Trim scorched copper, strip fresh 2.5mm² twin-and-earth, and dress earth sleeving.",
				sfxKey = "SparkShort",
			},
			{
				title = "3. Re-energise & Polarity Test",
				actionLabel = "Energise & Confirm 230V",
				detail = "Restore the ring final RCBO and confirm clean 230V L-N / L-E readings.",
				sfxKey = "BreakerSnap",
			},
		},
	},
	{
		id = "harbour_strip_light",
		title = "Harbour Office — Flickering Strip Light",
		customer = "Harbourmaster's Office",
		address = "22 Station Way",
		district = "Downtown",
		payout = 210,
		reputation = 35,
		xpReward = 95,
		requiredTools = { "voltage_tester", "insulated_screwdrivers" },
		customerNote = "Dispatch office fluorescent batten keeps strobing and tripping the 6A lighting circuit.",
		position = Vector3.new(230.5, 0, 86.5), -- LG-4: road-adjacent job site
		unlockAfter = "oak_bakery_socket",
		repeatable = true,
		steps = {
			{
				title = "1. Check 6A Lighting Radial",
				actionLabel = "Probe Lighting Feed",
				detail = "Verify switched live feed at the office distribution board.",
				sfxKey = "MultimeterBeep",
			},
			{
				title = "2. Bypass Failing Ballast",
				actionLabel = "Re-wire LED Driver",
				detail = "Isolate supply and terminate direct mains LED batten connections.",
				sfxKey = "SparkShort",
			},
			{
				title = "3. Restore Lighting Circuit",
				actionLabel = "Close 6A Lighting MCB",
				detail = "Switch the 6A breaker back on and verify flicker-free illumination.",
				sfxKey = "BreakerSnap",
			},
		},
	},
	{
		id = "westbury_earth",
		title = "Westbury Terrace — Loose Consumer Unit Earth",
		customer = "Mr. Jenkins",
		address = "8 Westbury Terrace",
		district = "Suburbs",
		payout = 260,
		reputation = 45,
		xpReward = 125,
		requiredTools = { "wire_stripper", "digital_multimeter" },
		customerNote = "RCD keeps nuisance-tripping whenever the washing machine spins. Earth clamp looks loose by the meter cabinet.",
		position = Vector3.new(-211.9, 0, 87.6), -- LG-4: road-adjacent job site
		unlockAfter = "oak_bakery_socket",
		repeatable = true,
		steps = {
			{
				title = "1. Measure Earth Fault Loop",
				actionLabel = "Run Continuity Test",
				detail = "Check main earthing terminal impedance with the digital multimeter.",
				sfxKey = "MultimeterBeep",
			},
			{
				title = "2. Re-crimp 16mm² Earth Lug",
				actionLabel = "Strip & Crimp Earth",
				detail = "Clean oxidised copper, crimp a fresh brass lug, and torque onto the MET.",
				sfxKey = "SparkShort",
			},
			{
				title = "3. Reset RCD & Test Trip",
				actionLabel = "Reset 30mA RCD",
				detail = "Re-energise the consumer unit and verify clean RCD test button operation.",
				sfxKey = "BreakerSnap",
			},
		},
	},
	{
		id = "northgate_heater",
		title = "Northgate Cafe — Tripping Water Heater",
		customer = "Northgate Corner Cafe",
		address = "31 High Street North",
		district = "High Street",
		payout = 280,
		reputation = 50,
		xpReward = 145,
		requiredTools = { "voltage_tester", "digital_multimeter" },
		customerNote = "Commercial under-sink water heater trips its 16A spur every morning rush.",
		position = Vector3.new(53.7, 0, -140), -- LG-4: road-adjacent job site
		unlockAfter = "oak_bakery_socket",
		repeatable = true,
		steps = {
			{
				title = "1. Isolate 16A Fused Spur",
				actionLabel = "Confirm Dead Supply",
				detail = "Lock off the 16A radial and prove dead with your voltage tester.",
				sfxKey = "MultimeterBeep",
			},
			{
				title = "2. Replace Thermostat Feed",
				actionLabel = "Test Resistance & Re-seat",
				detail = "Check element resistance (18Ω) and secure the heat-resistant flex.",
				sfxKey = "SparkShort",
			},
			{
				title = "3. Restore Cafe Hot Water",
				actionLabel = "Switch On 16A MCB",
				detail = "Throw the 16A breaker and verify steady current draw.",
				sfxKey = "BreakerSnap",
			},
		},
	},

	-- MOD-31: 4 Qualifying Sign-Off missions (one per UK trade discipline)
	{
		id = "qual_electrical",
		title = "Qualifying Sign-Off: Kemp's Coffee Roasters — Consumer Unit & EICR",
		customer = "Kemp's Coffee Roasters",
		address = "28 High Street Central",
		district = "HighStreet",
		payout = 360,
		reputation = 60,
		xpReward = 150,
		requiredTools = { "voltage_tester", "digital_multimeter" },
		customerNote = "Our espresso ring keeps tripping the old fuseboard before morning rush. We need a split-load RCBO upgrade and a clean EICR sign-off.",
		position = Vector3.new(-64.8, 0, 151.7), -- MOD-31 Layout Guy verified HighStreet site
		unlockAfter = "patel_breaker",
		repeatable = false,
		isQualifying = true,
		discipline = "electrical",
		steps = {
			{
				title = "1. Isolate Main Switch & Prove Dead",
				actionLabel = "GS38 Dead-Circuit Check",
				detail = "Lock off the rear storeroom isolator and prove 0V across L-N-E.",
				sfxKey = "MultimeterBeep",
			},
			{
				title = "2. Wire RCBO & Trace Espresso Ring",
				actionLabel = "Terminate & Check Insulation",
				detail = "Terminate Brown/Blue/CPC into the split-load RCBO and clear the earth-leakage fault.",
				sfxKey = "SparkShort",
			},
			{
				title = "3. Re-Energise & Issue Digital EICR",
				actionLabel = "Run RCD Trip Test",
				detail = "Verify polarity and 30mA trip time, then sign off the roastery EICR.",
				sfxKey = "BreakerSnap",
			},
		},
	},
	{
		id = "qual_civil",
		title = "Qualifying Sign-Off: Eastbrook Storm Culvert Re-Lay (1:80 Fall)",
		customer = "Eastbrook Council Clerk",
		address = "Trades Creek Footway, Eastbrook",
		district = "Eastbrook",
		payout = 330,
		reputation = 60,
		xpReward = 140,
		requiredTools = { "site_level", "insulated_screwdrivers" },
		customerNote = "Surface water is backing up along the Eastbrook culvert run. Set out safe kerbside barriers, re-bed the cradle to a 1:80 fall, and get Clerk of Works sign-off.",
		position = Vector3.new(1540.0, 0, 51.5), -- MOD-31 Layout Guy verified Eastbrook site
		unlockAfter = "patel_breaker",
		repeatable = false,
		isQualifying = true,
		discipline = "civil",
		steps = {
			{
				title = "1. Set Out Kerbside Barriers & Survey",
				actionLabel = "Measure Back-Fall Run",
				detail = "Secure the kerb lane and sight the subsided 15m storm-drain run with your site level.",
				sfxKey = "MultimeterBeep",
			},
			{
				title = "2. Re-Bed Culvert Cradle to 1:80",
				actionLabel = "Lock 1:80 Gradient",
				detail = "Pack the displaced pipe cradle and trim the fall until the level holds steady at 1:80.",
				sfxKey = "SparkShort",
			},
			{
				title = "3. Council Clerk of Works Sign-Off",
				actionLabel = "Confirm Flow & Clear Lane",
				detail = "Verify clean stormwater runoff, clear the barriers, and log the civil sign-off.",
				sfxKey = "BreakerSnap",
			},
		},
	},
	{
		id = "qual_hvac",
		title = "Qualifying Sign-Off: Harbourside Cold-Store Chiller Recovery",
		customer = "Harbourside Fish & Cold Store",
		address = "Docklands Terminal Pier",
		district = "Docklands",
		payout = 380,
		reputation = 65,
		xpReward = 160,
		requiredTools = { "manifold_gauge", "voltage_tester" },
		customerNote = "Our bay chiller tripped on high-head pressure and stock temperature is climbing. Isolate the condenser, balance the manifold pressures, and pull the bay back to +2 C.",
		position = Vector3.new(853.5, 0, 435.5), -- MOD-31 Layout Guy verified Docklands site
		unlockAfter = "patel_breaker",
		repeatable = false,
		isQualifying = true,
		discipline = "mechanical_hvac",
		steps = {
			{
				title = "1. Isolate 3-Phase Condenser & Inspect",
				actionLabel = "Prove Isolator Dead",
				detail = "Lock off the roof condenser isolator and inspect the iced evaporator coil.",
				sfxKey = "MultimeterBeep",
			},
			{
				title = "2. Read Manifold Pressures & Recharge",
				actionLabel = "Balance High/Low Ports",
				detail = "Connect manifold gauges, clear the expansion restriction, and trim charge to target bar.",
				sfxKey = "SparkShort",
			},
			{
				title = "3. Restart Plant & Verify +2 C Pull-Down",
				actionLabel = "Commission Cold-Store",
				detail = "Re-energise the chiller plant and confirm steady +2 C cold-store recovery.",
				sfxKey = "BreakerSnap",
			},
		},
	},
	{
		id = "qual_plumbing",
		title = "Qualifying Sign-Off: Westbury Terrace Stopcock & 3 Bar Test",
		customer = "Mr. Hughes",
		address = "14 Westbury Terrace",
		district = "Suburbs",
		payout = 340,
		reputation = 60,
		xpReward = 145,
		requiredTools = { "pipe_wrench", "site_level" },
		customerNote = "The unvented cylinder pressure-relief valve is weeping and the boundary stopcock is stiff. Shut off at the pavement pit, swap the valve, and hold a clean 3 bar pressure test.",
		position = Vector3.new(-461.8, 0, -334.2), -- MOD-31 Layout Guy verified Suburbs site
		unlockAfter = "patel_breaker",
		repeatable = false,
		isQualifying = true,
		discipline = "plumbing_utilities",
		steps = {
			{
				title = "1. Shut Off Boundary Stopcock & Drain",
				actionLabel = "Isolate Mains Supply",
				detail = "Close the external pavement stopcock and drain down the airing-cupboard cylinder.",
				sfxKey = "MultimeterBeep",
			},
			{
				title = "2. Replace Pressure-Relief Valve",
				actionLabel = "Fit & Torque Valve",
				detail = "Swap the weeping relief valve with your pipe wrench and check discharge pipe fall.",
				sfxKey = "SparkShort",
			},
			{
				title = "3. Hold 3.0 Bar Static Pressure Test",
				actionLabel = "Pass G3 Pressure Sign-Off",
				detail = "Re-pressurise the mains, verify zero drop at 3.0 bar, and hand over the G3 receipt.",
				sfxKey = "BreakerSnap",
			},
		},
	},
} :: { TradeJobDef }

-- Customer follow-up texts sent to the Phone ~1.2 s after the player applies for a job.
-- Each text reveals the customer's exact address so the player can then Track it on the [M] map.
TradeJobsCatalog.CUSTOMER_APPLY_TEXTS = {
	patel_breaker = "Hi! Thanks for picking up my job — I'm at 14 High Street South, right down from the corner. The kitchen breaker is by the front porch. Let me know when you're here!",
	oak_bakery_socket = "Hello! Thanks for taking the bakery job — we're at 4 Market Avenue West. The isolation panel is round the side alley. See you soon!",
	harbour_strip_light = "Hi there, Harbourmaster's Office here. Thanks for picking this up — we're at 22 Station Way, down by the harbour. The dispatch office is on the ground floor.",
	westbury_earth = "Hi! Thanks for picking up my job — I'm at 8 Westbury Terrace. The meter cabinet with the loose earth clamp is by the side gate. Let me know when you're here!",
	northgate_heater = "Hi! Thanks for taking this on — Northgate Corner Cafe, 31 High Street North. The water heater is under the back counter. Come by whenever you can!",
	qual_electrical = "Morning! Kemp's Coffee Roasters at 28 High Street Central. The consumer unit is in the rear storeroom — thanks for taking our qualifying EICR sign-off!",
	qual_civil = "Eastbrook Council Clerk of Works here — meet us at Trades Creek Footway in Eastbrook for the storm culvert 1:80 fall sign-off.",
	qual_hvac = "Harbourside Fish & Cold Store on Docklands Terminal Pier. Thanks for rushing over — the roof condenser isolator is by the loading bay.",
	qual_plumbing = "Hello, Mr. Hughes at 14 Westbury Terrace. The boundary stopcock pit is right by the front garden wall and the cylinder is in the upstairs airing cupboard.",
} :: { [string]: string }

function TradeJobsCatalog.GetCustomerApplyText(job: TradeJobDef): string
	local custom = TradeJobsCatalog.CUSTOMER_APPLY_TEXTS[job.id]
	if custom then
		return custom
	end
	return string.format("Hi! Thanks for picking up my job — I'm at %s, %s. Let me know when you're here!", job.address, job.district)
end

function TradeJobsCatalog.GetTool(toolId: string): ToolDef?
	for _, t in ipairs(TradeJobsCatalog.Tools) do
		if t.id == toolId then
			return t
		end
	end
	return nil
end

function TradeJobsCatalog.GetJob(jobId: string): TradeJobDef?
	for _, j in ipairs(TradeJobsCatalog.Jobs) do
		if j.id == jobId then
			return j
		end
	end
	return nil
end

function TradeJobsCatalog.IsQualifyingJob(jobId: string): boolean
	local j = TradeJobsCatalog.GetJob(jobId)
	return j ~= nil and j.isQualifying == true
end

function TradeJobsCatalog.GetBranch(branchId: string): BranchDef?
	for _, b in ipairs(TradeJobsCatalog.Branches) do
		if b.id == branchId then
			return b
		end
	end
	return nil
end


-- Escalating uncapped XP curve per level (L1->2: 100, L2->3: 254, L3->4: 440, ...)
function TradeJobsCatalog.XPForNextLevel(level: number): number
	local lv = math.max(1, math.floor(level))
	return math.floor(100 * (lv ^ 1.35))
end

-- UK trade rank title ladder mapped from uncapped player level
function TradeJobsCatalog.GetRankForLevel(level: number): string
	local lv = math.max(1, math.floor(level))
	if lv <= 3 then
		return "Apprentice"
	elseif lv <= 7 then
		return "Junior Tradesperson"
	elseif lv <= 12 then
		return "Qualified Tradesperson"
	elseif lv <= 19 then
		return "Senior Engineer"
	elseif lv <= 29 then
		return "Master Tradesperson"
	elseif lv <= 44 then
		return "Site Director"
	else
		return "Principal Contractor"
	end
end


--------------------------------------------------------------------------------
-- MOD-29: Starter House Tool Pegboard / Toolbelt + 4-discipline Apprentice Taster jobs
--------------------------------------------------------------------------------
-- The pegboard on the Starter House back wall stores every tool the player owns.
-- The toolbelt carries up to TOOLBELT_SLOTS tools; a job (or taster) only counts a
-- required tool when it is ON THE BELT, so the player swaps tools at the pegboard.
TradeJobsCatalog.TOOLBELT_SLOTS = 2

export type PegboardToolDef = {
	id: string,
	name: string,
	description: string,
	icon: string,
	discipline: string, -- branch id from TradeJobsCatalog.Branches
}

-- Free apprentice loan tools that hang on the pegboard from day one (never sold in the Phone shop).
TradeJobsCatalog.PegboardTools = {
	{
		id = "apprentice_tester",
		name = "Apprentice Continuity Tester",
		description = "Dave's loan tester for the Electrical taster: continuity & polarity checks.",
		icon = "⚡",
		discipline = "electrical",
	},
	{
		id = "site_level",
		name = "Site Level & Tape",
		description = "1.2 m box level and 8 m tape for checking falls, lines and levels.",
		icon = "📏",
		discipline = "civil",
	},
	{
		id = "manifold_gauge",
		name = "Manifold Gauge Set",
		description = "Two-valve manifold gauges for reading heat-pump and AC refrigerant pressures.",
		icon = "🎛",
		discipline = "mechanical_hvac",
	},
	{
		id = "pipe_wrench",
		name = "Pipe Wrench & PTFE",
		description = "14\" stillson wrench and PTFE tape for tightening threaded water fittings.",
		icon = "🔧",
		discipline = "plumbing_utilities",
	},
} :: { PegboardToolDef }

export type TasterJobDef = {
	id: string,
	discipline: string, -- branch id from TradeJobsCatalog.Branches
	title: string,
	summary: string,
	toolId: string, -- must be on the toolbelt to finish the taster
	payout: number,
	xpReward: number,
	steps: { string },
}

-- Short bench exercises at the Starter House pegboard, one per discipline. Completed once each.
-- They do NOT count toward jobsCompletedCount (the 4-job business split-off stays unchanged).
TradeJobsCatalog.TasterJobs = {
	{
		id = "taster_electrical",
		discipline = "electrical",
		title = "Electrical — Ring Final Continuity",
		summary = "Prove a practice ring final dead and confirm end-to-end continuity.",
		toolId = "apprentice_tester",
		payout = 40,
		xpReward = 25,
		steps = {
			"Isolate the practice board and prove dead.",
			"Check continuity on the ring final (L, N, E).",
			"Confirm polarity and re-energise.",
		},
	},
	{
		id = "taster_civil",
		discipline = "civil",
		title = "Civil — Drainage Fall Check",
		summary = "Set out a practice drainage run and check it falls at 1:80.",
		toolId = "site_level",
		payout = 40,
		xpReward = 25,
		steps = {
			"Measure the practice run with the tape.",
			"Set the level and read the fall.",
			"Confirm the 1:80 gradient and sign off.",
		},
	},
	{
		id = "taster_mechanical_hvac",
		discipline = "mechanical_hvac",
		title = "Mechanical & HVAC — Heat Pump Pressures",
		summary = "Read the suction and discharge pressures on a bench heat-pump rig.",
		toolId = "manifold_gauge",
		payout = 40,
		xpReward = 25,
		steps = {
			"Connect the manifold gauges to the rig.",
			"Read suction and discharge pressures.",
			"Compare against the spec sheet and sign off.",
		},
	},
	{
		id = "taster_plumbing_utilities",
		discipline = "plumbing_utilities",
		title = "Plumbing & Utilities — Stopcock Service",
		summary = "Isolate the bench supply, reseal a threaded fitting and pressure-test it.",
		toolId = "pipe_wrench",
		payout = 40,
		xpReward = 25,
		steps = {
			"Close the stopcock and drain down.",
			"Reseal the threaded fitting with PTFE.",
			"Open the supply and check for drips.",
		},
	},
} :: { TasterJobDef }

function TradeJobsCatalog.GetPegboardTool(toolId: string): PegboardToolDef?
	for _, t in ipairs(TradeJobsCatalog.PegboardTools) do
		if t.id == toolId then
			return t
		end
	end
	return nil
end

-- Display name for any tool id (Phone shop tools + pegboard loan tools).
function TradeJobsCatalog.GetAnyToolName(toolId: string): string
	local shop = TradeJobsCatalog.GetTool(toolId)
	if shop then
		return shop.name
	end
	local peg = TradeJobsCatalog.GetPegboardTool(toolId)
	return if peg then peg.name else toolId
end

-- True if toolId is a known tool of either kind.
function TradeJobsCatalog.IsKnownTool(toolId: string): boolean
	return TradeJobsCatalog.GetTool(toolId) ~= nil or TradeJobsCatalog.GetPegboardTool(toolId) ~= nil
end

function TradeJobsCatalog.GetTaster(tasterId: string): TasterJobDef?
	for _, t in ipairs(TradeJobsCatalog.TasterJobs) do
		if t.id == tasterId then
			return t
		end
	end
	return nil
end

return TradeJobsCatalog
