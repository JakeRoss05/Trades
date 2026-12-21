--!strict
-- MapCatalog.luau
-- Single source of truth for Trades's 4,000 x 4,000 stud organic California / Pennsylvania-style
-- world: smooth rolling terrain heightfield, curved Catmull-Rom spline road network with outer
-- scenic mountain/valley highway loop, extended Trades Creek, 9 districts, 27 POIs (including
-- 3 Auto Repair Bays), and 3D-aware A* GPS routing.

export type PoiCategory =
	"Job"
	| "BuyableProperty"
	| "OwnedProperty"
	| "Wholesaler"
	| "FuelEV"
	| "Depot"
	| "Repair"

export type DistrictId =
	"Park"
	| "Downtown"
	| "HighStreet"
	| "Suburbs"
	| "Industrial"
	| "Docklands"
	| "Pinecrest"
	| "RedwoodValley"
	| "Eastbrook"

export type PointOfInterest = {
	id: string,
	name: string,
	category: PoiCategory,
	position: Vector3,
	icon: string,
	colour: Color3,
	district: string,
	detail: string,
	refId: string?,
}

export type RoadType = "Arterial" | "Street" | "Highway" | "Rural"

export type RoadNode = {
	id: string,
	name: string,
	position: Vector3,
	neighbours: { string },
	isJunction: boolean,
}

export type RoadEdge = {
	from: string,
	to: string,
	width: number,
	halfWidth: number,
	roadType: RoadType,
	streetName: string,
	lanes: number,
}

export type RoadSegment = {
	id: string,
	from: string,
	to: string,
	startPos: Vector3,
	endPos: Vector3,
	width: number,
	halfWidth: number,
	lanes: number,
	roadType: RoadType,
	streetName: string,
	length: number,
	tangent: Vector3,
}

export type RoadPath = {
	points: { Vector3 },
	nodeIds: { string },
	lengthStuds: number,
	lengthMetres: number,
}

export type CategoryMeta = {
	category: PoiCategory,
	label: string,
	icon: string,
	colour: Color3,
}

export type RoadSnap = {
	point: Vector3,
	nodeA: string,
	nodeB: string,
	distance: number,
}

local STUDS_TO_METRES = 0.28

local MapCatalog = {}

MapCatalog.STUDS_TO_METRES = STUDS_TO_METRES
MapCatalog.ARRIVAL_RADIUS_STUDS = 28
MapCatalog.POI_SNAP_RADIUS_STUDS = 44

MapCatalog.Bounds = {
	minX = -2000,
	maxX = 2000,
	minZ = -2000,
	maxZ = 2000,
}

MapCatalog.Categories = {
	{ category = "Job", label = "Active Call-outs", icon = "⚡", colour = Color3.fromRGB(245, 184, 46) },
	{ category = "BuyableProperty", label = "Buyable Properties", icon = "£", colour = Color3.fromRGB(64, 196, 120) },
	{ category = "OwnedProperty", label = "Owned Properties", icon = "⌂", colour = Color3.fromRGB(70, 140, 240) },
	{ category = "Wholesaler", label = "Electrical Wholesalers", icon = "W", colour = Color3.fromRGB(236, 122, 48) },
	{ category = "FuelEV", label = "Fuel / EV Charging", icon = "⛽", colour = Color3.fromRGB(214, 74, 84) },
	{ category = "Depot", label = "Van / Garage", icon = "V", colour = Color3.fromRGB(160, 120, 230) },
	{ category = "Repair", label = "Auto Repair Bay", icon = "🔧", colour = Color3.fromRGB(56, 206, 206) },
} :: { CategoryMeta }

MapCatalog.PavementWidth = 9
MapCatalog.JUNCTION_DISC_RADIUS = 21 -- flush junction asphalt disc radius (studs)
-- Layout pass LG-1: every corridor carriageway widened by ROAD_WIDEN_STUDS (+6) so two lanes
-- give the Trade Van and AI traffic comfortable passing room. Pavements, kerbs, lamps, poles,
-- rails, shoulders, Air carves and setbacks all derive from seg.width / seg.halfWidth.
MapCatalog.ROAD_WIDEN_STUDS = 6
MapCatalog.JUNCTION_DISC_MARGIN = 4 -- junction disc radius = widest adjoining half-width + margin

-- Victoria Central Park occupies the scenic central-northwest valley basin.
MapCatalog.ParkBounds = {
	minX = -340,
	maxX = -20,
	minZ = -320,
	maxZ = -20,
}

-- Legacy compatibility helpers
MapCatalog.Grid = { -1600, -1120, -640, -320, 0, 320, 640, 1120, 1600 }
MapCatalog.NorthSouthStreets = {
	"Redwood Valley Hwy",
	"Pacific Ridge Hwy",
	"Oakwood Lane",
	"Alder Crest Rd",
	"High Street",
	"Station Way",
	"Foundry Road",
	"Harbour Bend",
	"Eastbrook Country Hwy",
}
MapCatalog.EastWestStreets = {
	"Pinecrest Ridge Hwy",
	"Northgate Ridge",
	"Brampton Hill",
	"Parkside Blvd",
	"Market Avenue",
	"Creekside Drive",
	"Dockside Way",
	"Quayside Loop",
	"Redwood Creek Hwy",
}

function MapCatalog.IsArterial(coord: number): boolean
	return math.abs(coord) <= 340
end

function MapCatalog.RoadHalfWidth(coord: number): number
	return if MapCatalog.IsArterial(coord) then 16 else 13
end

--------------------------------------------------------------------------------
-- Deterministic smooth California / Pennsylvania terrain heightfield (4,000 x 4,000)
-- Broad Gaussian ridges keep road grades smooth (<= 8 degrees) across all hills.
--------------------------------------------------------------------------------

local function gaussianHill(x: number, z: number, cx: number, cz: number, radius: number, height: number): number
	local dx = x - cx
	local dz = z - cz
	local r2 = radius * radius
	return height * math.exp(-(dx * dx + dz * dz) / (2 * r2))
end

local function smoothstep(edge0: number, edge1: number, x: number): number
	local t = math.clamp((x - edge0) / (edge1 - edge0), 0, 1)
	return t * t * (3 - 2 * t)
end

--- Smooth deterministic terrain elevation in studs (range ~ -3.2 at creek to ~ 46 on Pinecrest Ridge).
function MapCatalog.GetTerrainHeight(x: number, z: number): number
	-- Broad central town basin stays mostly gentle (0..4 studs) for clean city streets & plazas
	local distFromCore = math.sqrt((x - 40) * (x - 40) + (z - 20) * (z - 20))
	local coreFlatten = smoothstep(240, 640, distFromCore)

	-- Inner rolling California / Pennsylvania hills (preserved from core map)
	local h = 0
	-- Northwest Oakwood Hills (wooded foothills)
	h += gaussianHill(x, z, -780, -720, 360, 32)
	h += gaussianHill(x, z, -960, -180, 320, 24)
	-- Northgate Ridge (substation overlook & pine ridge)
	h += gaussianHill(x, z, 80, -880, 360, 26)
	h += gaussianHill(x, z, 720, -780, 340, 26)
	-- Southwest rural meadows & coastal bluff
	h += gaussianHill(x, z, -820, 680, 360, 22)
	-- Eastern industrial rise
	h += gaussianHill(x, z, 940, -120, 320, 17)

	-- Outer 4,000 x 4,000 scenic California / Pennsylvania outskirts ridges & valleys
	-- Pinecrest Ridge & Scenic Overlook (broad sweeping mountain S-curves to the north/northwest)
	h += gaussianHill(x, z, -1420, -1460, 480, 38)
	h += gaussianHill(x, z, -300, -1620, 540, 34)
	h += gaussianHill(x, z, 680, -1540, 460, 32)
	-- Redwood Valley foothills (western sweeping wooded rises)
	h += gaussianHill(x, z, -1620, -540, 440, 30)
	h += gaussianHill(x, z, -1660, 340, 460, 28)
	h += gaussianHill(x, z, -1340, 1440, 460, 24)
	-- Eastbrook Hills (eastern rolling country rises)
	h += gaussianHill(x, z, 1520, -1080, 460, 28)
	h += gaussianHill(x, z, 1680, -240, 440, 22)
	h += gaussianHill(x, z, 1580, 880, 440, 20)
	-- Southern coastal bluff near Redwood Creek Crossing
	h += gaussianHill(x, z, -240, 1660, 460, 20)
	h += gaussianHill(x, z, 1020, 1620, 440, 16)

	-- Subtle low-frequency Pennsylvania rolling undulations
	local roll = (math.sin(x * 0.0034 + 0.5) * math.cos(z * 0.0032 - 0.3) * 6.5)
		+ (math.sin((x + z) * 0.0021) * 3.5)

	local elevated = (h + math.max(0, roll)) * coreFlatten + (roll * 0.16) * (1 - coreFlatten)

	-- Gentle Eastbrook Crossroads flat settlement pad around (1590, 160)
	local ebDist = math.sqrt((x - 1590) * (x - 1590) + (z - 160) * (z - 160))
	local ebFlatten = 1 - smoothstep(140, 340, ebDist)
	elevated = elevated * (1 - 0.65 * ebFlatten) + 8.0 * (0.65 * ebFlatten)

	-- Extended southern Trades Creek valley dip across the full 4,000 stud width
	local creekZ = 560 + math.sin(x * 0.0032) * 140 + math.cos(x * 0.0017) * 70
	local creekDist = math.abs(z - creekZ)
	local creekCarve = (1 - smoothstep(24, 145, creekDist)) * 5.4

	-- Southeastern harbour basin stays low and flat near water level
	local dockLow = smoothstep(520, 920, z) * smoothstep(180, 680, x) * (1 - smoothstep(1180, 1520, x))
	elevated = elevated * (1 - 0.68 * dockLow)

	local finalY = math.clamp(elevated - creekCarve + 1.0, -3.2, 46.0)
	return finalY
end

--- Raised road deck elevation above base terrain so marching-cubes terrain voxels never clip asphalt.
MapCatalog.ROAD_ELEVATION_OFFSET = 1.2

--- Exact road asphalt top surface Y at any world (x, z) coordinate.
function MapCatalog.GetRoadSurfaceY(x: number, z: number): number
	return MapCatalog.GetTerrainHeight(x, z) + MapCatalog.ROAD_ELEVATION_OFFSET
end

--- Scenic Trades Creek polyline across the full 4,000 stud southern valley (Terrain water + 2D minimap).
local creekPoints: { Vector3 } = {}
for x = -1960, 1960, 70 do
	local cz = 560 + math.sin(x * 0.0032) * 140 + math.cos(x * 0.0017) * 70
	table.insert(creekPoints, Vector3.new(x, -1.5, cz))
end
MapCatalog.CreekPoints = creekPoints

--- Returns the district archetype for any world (x, z) point.
function MapCatalog.GetDistrict(x: number, z: number): DistrictId
	if x >= -340 and x <= -20 and z >= -320 and z <= -20 then
		return "Park"
	end
	if x > -20 and x <= 480 and z >= -300 and z <= 280 then
		return "Downtown"
	end
	-- Outer 4,000 x 4,000 rural California / Pennsylvania districts
	if z < -1080 then
		return "Pinecrest"
	end
	if x > 1120 and z >= -1080 and z <= 1180 then
		return "Eastbrook"
	end
	if x < -1080 or (z > 1060 and x < 360) then
		return "RedwoodValley"
	end
	-- Inner districts
	if x > 140 and z < -300 then
		return "Industrial"
	end
	if z > 600 or (x > 560 and z >= 180) then
		return "Docklands"
	end
	if x <= 140 and (z < -300 or x < -340) then
		return "Suburbs"
	end
	return "HighStreet"
end

--------------------------------------------------------------------------------
-- Organic California / Pennsylvania Road Graph (Town Core + Inner Ring + 4k Outer Scenic Loop)
--------------------------------------------------------------------------------

type JunctionDef = {
	id: string,
	name: string,
	x: number,
	z: number,
}

local JUNCTIONS: { JunctionDef } = {
	-- Lively Town / City Core
	{ id = "j_core_nw", name = "Parkside & Alder", x = -340, z = -300 },
	{ id = "j_core_n", name = "High St & Parkside", x = 0, z = -290 },
	{ id = "j_core_ne", name = "Downtown Plaza North", x = 330, z = -280 },
	{ id = "j_core_w", name = "Alder & Market", x = -330, z = 20 },
	{ id = "j_core_c", name = "High St & Market Ave", x = 0, z = 0 },
	{ id = "j_core_e", name = "Station Way & Market", x = 340, z = 15 },
	{ id = "j_core_sw", name = "West Market & Mill", x = -310, z = 310 },
	{ id = "j_core_s", name = "High St & Creekside", x = 15, z = 300 },
	{ id = "j_core_se", name = "Repair District Junction", x = 350, z = 310 },

	-- Inner Organic Ring (Oakwood Hills, Northgate Substation, Docklands, Foothills)
	{ id = "j_nw_ridge", name = "Oakwood Ridge Overlook", x = -840, z = -760 },
	{ id = "j_n_pass", name = "Pinecrest Pass", x = -180, z = -860 },
	{ id = "j_ne_sub", name = "Northgate Substation Rd", x = 560, z = -800 },
	{ id = "j_e_ind", name = "Foundry Curve", x = 860, z = -260 },
	{ id = "j_e_harbour", name = "Harbour Bend", x = 880, z = 360 },
	{ id = "j_se_dock", name = "Docklands Terminal", x = 620, z = 880 },
	{ id = "j_s_bridge", name = "Trades Creek Bridge", x = 40, z = 840 },
	{ id = "j_sw_meadow", name = "Meadowbrook Fork", x = -760, z = 780 },
	{ id = "j_w_foothill", name = "Pacific Foothill Bend", x = -880, z = -40 },

	-- Outer 4,000 x 4,000 Scenic Highway & Country Loop (Pinecrest, Eastbrook, Redwood Valley)
	{ id = "j_out_nw", name = "Pinecrest West Overlook", x = -1520, z = -1380 },
	{ id = "j_out_n", name = "Pinecrest Ridge Summit", x = -240, z = -1620 },
	{ id = "j_out_ne", name = "Northgate Valley Pass", x = 1120, z = -1480 },
	{ id = "j_out_ene", name = "Eastbrook North Fork", x = 1660, z = -680 },
	{ id = "j_out_e", name = "Eastbrook Crossroads", x = 1640, z = 140 },
	{ id = "j_out_ese", name = "Eastbrook South Rd", x = 1560, z = 960 },
	{ id = "j_out_se", name = "Harbour Coastal Loop", x = 1040, z = 1620 },
	{ id = "j_out_s", name = "Redwood Creek Crossing", x = -120, z = 1620 },
	{ id = "j_out_sw", name = "Redwood Valley Junction", x = -1380, z = 1420 },
	{ id = "j_out_w", name = "Sycamore Ridge Hwy", x = -1660, z = 260 },
	{ id = "j_out_wnw", name = "Redwood Foothills Turn", x = -1640, z = -620 },
}

type CorridorDef = {
	from: string,
	to: string,
	streetName: string,
	roadType: RoadType,
	width: number,
	lanes: number,
	vias: { { number } }, -- intermediate {x, z} waypoints creating organic curves
	samplesPerSpan: number,
}

local CORRIDORS: { CorridorDef } = {
	-- Town Core Arterials & Streets
	{ from = "j_core_nw", to = "j_core_n", streetName = "Parkside Blvd", roadType = "Arterial", width = 30, lanes = 2, vias = { { -170, -305 } }, samplesPerSpan = 3 },
	{ from = "j_core_n", to = "j_core_ne", streetName = "Parkside Blvd", roadType = "Arterial", width = 32, lanes = 2, vias = { { 165, -285 } }, samplesPerSpan = 3 },
	{ from = "j_core_w", to = "j_core_c", streetName = "Market Avenue", roadType = "Arterial", width = 32, lanes = 2, vias = { { -165, 10 } }, samplesPerSpan = 3 },
	{ from = "j_core_c", to = "j_core_e", streetName = "Market Avenue", roadType = "Arterial", width = 34, lanes = 2, vias = { { 170, 5 } }, samplesPerSpan = 3 },
	{ from = "j_core_sw", to = "j_core_s", streetName = "Creekside Drive", roadType = "Street", width = 28, lanes = 2, vias = { { -145, 315 } }, samplesPerSpan = 3 },
	{ from = "j_core_s", to = "j_core_se", streetName = "Creekside Drive", roadType = "Arterial", width = 30, lanes = 2, vias = { { 185, 305 } }, samplesPerSpan = 3 },

	{ from = "j_core_nw", to = "j_core_w", streetName = "Alder Crest Rd", roadType = "Street", width = 28, lanes = 2, vias = { { -345, -140 } }, samplesPerSpan = 3 },
	{ from = "j_core_w", to = "j_core_sw", streetName = "Alder Crest Rd", roadType = "Street", width = 28, lanes = 2, vias = { { -325, 165 } }, samplesPerSpan = 3 },
	{ from = "j_core_n", to = "j_core_c", streetName = "High Street", roadType = "Arterial", width = 34, lanes = 2, vias = { { 0, -145 } }, samplesPerSpan = 3 },
	{ from = "j_core_c", to = "j_core_s", streetName = "High Street", roadType = "Arterial", width = 34, lanes = 2, vias = { { 8, 150 } }, samplesPerSpan = 3 },
	{ from = "j_core_ne", to = "j_core_e", streetName = "Station Way", roadType = "Arterial", width = 32, lanes = 2, vias = { { 340, -135 } }, samplesPerSpan = 3 },
	{ from = "j_core_e", to = "j_core_se", streetName = "Station Way", roadType = "Arterial", width = 32, lanes = 2, vias = { { 350, 160 } }, samplesPerSpan = 3 },

	-- Inner Winding Ring Highway
	{ from = "j_nw_ridge", to = "j_n_pass", streetName = "Oakwood Ridge Hwy", roadType = "Highway", width = 28, lanes = 2, vias = { { -620, -900 }, { -400, -800 } }, samplesPerSpan = 4 },
	{ from = "j_n_pass", to = "j_ne_sub", streetName = "Northgate Ridge Hwy", roadType = "Highway", width = 28, lanes = 2, vias = { { 80, -940 }, { 330, -830 } }, samplesPerSpan = 4 },
	{ from = "j_ne_sub", to = "j_e_ind", streetName = "Substation Switchback", roadType = "Highway", width = 28, lanes = 2, vias = { { 780, -640 }, { 920, -450 } }, samplesPerSpan = 4 },
	{ from = "j_e_ind", to = "j_e_harbour", streetName = "Foundry Parkway", roadType = "Highway", width = 30, lanes = 2, vias = { { 950, 40 }, { 840, 210 } }, samplesPerSpan = 4 },
	{ from = "j_e_harbour", to = "j_se_dock", streetName = "Harbour Bend Hwy", roadType = "Highway", width = 30, lanes = 2, vias = { { 920, 620 }, { 790, 810 } }, samplesPerSpan = 4 },
	{ from = "j_se_dock", to = "j_s_bridge", streetName = "Quayside Coastal Rd", roadType = "Highway", width = 28, lanes = 2, vias = { { 410, 930 }, { 220, 820 } }, samplesPerSpan = 4 },
	{ from = "j_s_bridge", to = "j_sw_meadow", streetName = "Meadowbrook Valley Rd", roadType = "Rural", width = 26, lanes = 2, vias = { { -240, 900 }, { -520, 770 } }, samplesPerSpan = 4 },
	{ from = "j_sw_meadow", to = "j_w_foothill", streetName = "Pacific Foothill Hwy", roadType = "Highway", width = 28, lanes = 2, vias = { { -930, 520 }, { -830, 240 } }, samplesPerSpan = 4 },
	{ from = "j_w_foothill", to = "j_nw_ridge", streetName = "Sycamore Canyon Rd", roadType = "Rural", width = 26, lanes = 2, vias = { { -960, -340 }, { -790, -560 } }, samplesPerSpan = 4 },

	-- Inner Radial Connectors (Town Core <-> Inner Ring)
	{ from = "j_core_nw", to = "j_nw_ridge", streetName = "Oakwood Hill Rd", roadType = "Rural", width = 26, lanes = 2, vias = { { -540, -440 }, { -660, -630 } }, samplesPerSpan = 4 },
	{ from = "j_core_n", to = "j_n_pass", streetName = "Pinecrest Drive", roadType = "Arterial", width = 28, lanes = 2, vias = { { -40, -520 }, { -140, -690 } }, samplesPerSpan = 4 },
	{ from = "j_core_ne", to = "j_ne_sub", streetName = "Substation Access Rd", roadType = "Arterial", width = 28, lanes = 2, vias = { { 410, -500 }, { 520, -640 } }, samplesPerSpan = 4 },
	{ from = "j_core_e", to = "j_e_ind", streetName = "Eastgate Industrial Way", roadType = "Arterial", width = 30, lanes = 2, vias = { { 580, -70 }, { 730, -180 } }, samplesPerSpan = 4 },
	{ from = "j_core_se", to = "j_e_harbour", streetName = "Dockside Arterial", roadType = "Arterial", width = 30, lanes = 2, vias = { { 590, 380 }, { 740, 330 } }, samplesPerSpan = 4 },
	{ from = "j_core_se", to = "j_se_dock", streetName = "Harbour Link Rd", roadType = "Arterial", width = 28, lanes = 2, vias = { { 440, 560 }, { 550, 720 } }, samplesPerSpan = 4 },
	{ from = "j_core_s", to = "j_s_bridge", streetName = "South High St Bridge", roadType = "Arterial", width = 30, lanes = 2, vias = { { 60, 540 }, { 10, 690 } }, samplesPerSpan = 4 },
	{ from = "j_core_sw", to = "j_sw_meadow", streetName = "Willow Creek Lane", roadType = "Rural", width = 26, lanes = 2, vias = { { -490, 510 }, { -610, 670 } }, samplesPerSpan = 4 },
	{ from = "j_core_w", to = "j_w_foothill", streetName = "Westway Canyon Rd", roadType = "Arterial", width = 28, lanes = 2, vias = { { -560, 70 }, { -720, -20 } }, samplesPerSpan = 4 },

	-- Outer 4,000 x 4,000 Scenic Mountain / Valley Highway Loop
	{ from = "j_out_nw", to = "j_out_n", streetName = "Pinecrest Scenic Hwy", roadType = "Highway", width = 30, lanes = 2, vias = { { -1140, -1620 }, { -720, -1480 } }, samplesPerSpan = 3 },
	{ from = "j_out_n", to = "j_out_ne", streetName = "Pinecrest Ridge Hwy", roadType = "Highway", width = 30, lanes = 2, vias = { { 240, -1720 }, { 690, -1520 } }, samplesPerSpan = 3 },
	{ from = "j_out_ne", to = "j_out_ene", streetName = "Northgate Country Hwy", roadType = "Highway", width = 30, lanes = 2, vias = { { 1440, -1240 }, { 1640, -980 } }, samplesPerSpan = 3 },
	{ from = "j_out_ene", to = "j_out_e", streetName = "Eastbrook Country Hwy", roadType = "Highway", width = 30, lanes = 2, vias = { { 1740, -360 }, { 1620, -90 } }, samplesPerSpan = 3 },
	{ from = "j_out_e", to = "j_out_ese", streetName = "Eastbrook Valley Hwy", roadType = "Highway", width = 30, lanes = 2, vias = { { 1710, 480 }, { 1560, 720 } }, samplesPerSpan = 3 },
	{ from = "j_out_ese", to = "j_out_se", streetName = "Eastbrook Coastal Rd", roadType = "Highway", width = 28, lanes = 2, vias = { { 1460, 1320 }, { 1260, 1540 } }, samplesPerSpan = 3 },
	{ from = "j_out_se", to = "j_out_s", streetName = "Harbour South Pkwy", roadType = "Highway", width = 28, lanes = 2, vias = { { 660, 1740 }, { 260, 1560 } }, samplesPerSpan = 3 },
	{ from = "j_out_s", to = "j_out_sw", streetName = "Redwood Creek Hwy", roadType = "Rural", width = 28, lanes = 2, vias = { { -560, 1720 }, { -980, 1500 } }, samplesPerSpan = 3 },
	{ from = "j_out_sw", to = "j_out_w", streetName = "Redwood Valley Hwy", roadType = "Highway", width = 28, lanes = 2, vias = { { -1620, 1080 }, { -1560, 680 } }, samplesPerSpan = 3 },
	{ from = "j_out_w", to = "j_out_wnw", streetName = "Sycamore Ridge Hwy", roadType = "Highway", width = 28, lanes = 2, vias = { { -1740, -80 }, { -1580, -360 } }, samplesPerSpan = 3 },
	{ from = "j_out_wnw", to = "j_out_nw", streetName = "Pinecrest Switchback", roadType = "Highway", width = 28, lanes = 2, vias = { { -1720, -960 }, { -1560, -1180 } }, samplesPerSpan = 3 },

	-- Outer Radial Connectors (Inner Ring <-> Outer 4k Scenic Loop)
	{ from = "j_nw_ridge", to = "j_out_nw", streetName = "Overlook Spur Rd", roadType = "Rural", width = 26, lanes = 2, vias = { { -1140, -1040 } }, samplesPerSpan = 3 },
	{ from = "j_n_pass", to = "j_out_n", streetName = "Summit Pass Rd", roadType = "Highway", width = 28, lanes = 2, vias = { { -260, -1240 } }, samplesPerSpan = 3 },
	{ from = "j_ne_sub", to = "j_out_ne", streetName = "Northgate Feeder Hwy", roadType = "Highway", width = 28, lanes = 2, vias = { { 840, -1140 } }, samplesPerSpan = 3 },
	{ from = "j_e_ind", to = "j_out_ene", streetName = "Foundry East Spur", roadType = "Rural", width = 26, lanes = 2, vias = { { 1260, -480 } }, samplesPerSpan = 3 },
	{ from = "j_e_harbour", to = "j_out_e", streetName = "Eastbrook Connector", roadType = "Highway", width = 30, lanes = 2, vias = { { 1260, 220 } }, samplesPerSpan = 3 },
	{ from = "j_se_dock", to = "j_out_se", streetName = "Harbour South Link", roadType = "Highway", width = 28, lanes = 2, vias = { { 840, 1260 } }, samplesPerSpan = 3 },
	{ from = "j_s_bridge", to = "j_out_s", streetName = "Redwood Bridge Rd", roadType = "Rural", width = 28, lanes = 2, vias = { { -40, 1220 } }, samplesPerSpan = 3 },
	{ from = "j_sw_meadow", to = "j_out_sw", streetName = "Meadowbrook Creek Rd", roadType = "Rural", width = 26, lanes = 2, vias = { { -1060, 1100 } }, samplesPerSpan = 3 },
	{ from = "j_w_foothill", to = "j_out_w", streetName = "West Ridge Rd", roadType = "Rural", width = 26, lanes = 2, vias = { { -1260, 120 } }, samplesPerSpan = 3 },
}

-- Apply the global road widening to every corridor (widths above are the original design widths).
for _, c in ipairs(CORRIDORS) do
	c.width += MapCatalog.ROAD_WIDEN_STUDS
end

local function catmullRom2D(p0: Vector2, p1: Vector2, p2: Vector2, p3: Vector2, t: number): Vector2
	local t2 = t * t
	local t3 = t2 * t
	return 0.5 * (
		(2 * p1)
		+ (-p0 + p2) * t
		+ (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2
		+ (-p0 + 3 * p1 - 3 * p2 + p3) * t3
	)
end

local roadNodes: { [string]: RoadNode } = {}
local roadNodeOrder: { string } = {}
local roadEdges: { RoadEdge } = {}
local roadSegments: { RoadSegment } = {}

type SegBounds = {
	minX: number,
	maxX: number,
	minZ: number,
	maxZ: number,
}
local segBounds: { SegBounds } = {}

local junctionById: { [string]: JunctionDef } = {}
for _, j in ipairs(JUNCTIONS) do
	junctionById[j.id] = j
	local y = MapCatalog.GetRoadSurfaceY(j.x, j.z)
	roadNodes[j.id] = {
		id = j.id,
		name = j.name,
		position = Vector3.new(j.x, y, j.z),
		neighbours = {},
		isJunction = true,
	}
	table.insert(roadNodeOrder, j.id)
end

local splineNodeCounter = 0
local segmentCounter = 0

local function linkSegment(
	fromId: string,
	toId: string,
	width: number,
	lanes: number,
	roadType: RoadType,
	streetName: string
)
	local a = roadNodes[fromId]
	local b = roadNodes[toId]
	table.insert(a.neighbours, toId)
	table.insert(b.neighbours, fromId)
	table.insert(roadEdges, {
		from = fromId,
		to = toId,
		width = width,
		halfWidth = width * 0.5,
		roadType = roadType,
		streetName = streetName,
		lanes = lanes,
	})
	segmentCounter += 1
	local delta = b.position - a.position
	local len = delta.Magnitude
	local tangent = if len > 1e-4 then delta / len else Vector3.new(0, 0, -1)
	table.insert(roadSegments, {
		id = "seg_" .. tostring(segmentCounter),
		from = fromId,
		to = toId,
		startPos = a.position,
		endPos = b.position,
		width = width,
		halfWidth = width * 0.5,
		lanes = lanes,
		roadType = roadType,
		streetName = streetName,
		length = len,
		tangent = tangent,
	})
	table.insert(segBounds, {
		minX = math.min(a.position.X, b.position.X),
		maxX = math.max(a.position.X, b.position.X),
		minZ = math.min(a.position.Z, b.position.Z),
		maxZ = math.max(a.position.Z, b.position.Z),
	})
end

for _, c in ipairs(CORRIDORS) do
	local ja = junctionById[c.from]
	local jb = junctionById[c.to]
	local ctrl: { Vector2 } = { Vector2.new(ja.x, ja.z) }
	for _, v in ipairs(c.vias) do
		table.insert(ctrl, Vector2.new(v[1], v[2]))
	end
	table.insert(ctrl, Vector2.new(jb.x, jb.z))

	local prevId = c.from
	local spans = #ctrl - 1
	local samples = math.max(2, c.samplesPerSpan)

	for span = 1, spans do
		local p0 = ctrl[math.max(1, span - 1)]
		local p1 = ctrl[span]
		local p2 = ctrl[span + 1]
		local p3 = ctrl[math.min(#ctrl, span + 2)]

		for step = 1, samples do
			local isFinal = (span == spans and step == samples)
			if isFinal then
				linkSegment(prevId, c.to, c.width, c.lanes, c.roadType, c.streetName)
			else
				local t = step / samples
				local pt = catmullRom2D(p0, p1, p2, p3, t)
				splineNodeCounter += 1
				local id = "sp_" .. tostring(splineNodeCounter)
				local y = MapCatalog.GetRoadSurfaceY(pt.X, pt.Y)
				roadNodes[id] = {
					id = id,
					name = c.streetName,
					position = Vector3.new(pt.X, y, pt.Y),
					neighbours = {},
					isJunction = false,
				}
				table.insert(roadNodeOrder, id)
				linkSegment(prevId, id, c.width, c.lanes, c.roadType, c.streetName)
				prevId = id
			end
		end
	end
end

MapCatalog.RoadNodes = roadNodes
MapCatalog.RoadNodeOrder = roadNodeOrder
MapCatalog.RoadEdges = roadEdges
MapCatalog.RoadSegments = roadSegments

-- Dynamic per-junction asphalt disc radius: widest adjoining road half-width + margin,
-- never smaller than the legacy JUNCTION_DISC_RADIUS (backwards compatible floor).
local junctionDiscRadius: { [string]: number } = {}
for _, nodeId in ipairs(roadNodeOrder) do
	local node = roadNodes[nodeId]
	if node.isJunction then
		local maxHalf = 0
		for _, seg in ipairs(roadSegments) do
			if seg.from == nodeId or seg.to == nodeId then
				maxHalf = math.max(maxHalf, seg.halfWidth)
			end
		end
		junctionDiscRadius[nodeId] = math.max(MapCatalog.JUNCTION_DISC_RADIUS, maxHalf + MapCatalog.JUNCTION_DISC_MARGIN)
	end
end
MapCatalog.JunctionDiscRadius = junctionDiscRadius

--- Per-junction disc radius (falls back to the legacy constant for unknown ids).
function MapCatalog.GetJunctionDiscRadius(nodeId: string): number
	return junctionDiscRadius[nodeId] or MapCatalog.JUNCTION_DISC_RADIUS
end

--------------------------------------------------------------------------------
-- Fast spatial query: distance from any (x, z) to nearest road centreline
--------------------------------------------------------------------------------

local function distPointToSeg2DSq(px: number, pz: number, ax: number, az: number, bx: number, bz: number): (number, number)
	local abx = bx - ax
	local abz = bz - az
	local lenSq = abx * abx + abz * abz
	local t = 0
	if lenSq > 1e-6 then
		t = math.clamp(((px - ax) * abx + (pz - az) * abz) / lenSq, 0, 1)
	end
	local cx = ax + abx * t
	local cz = az + abz * t
	local dx = px - cx
	local dz = pz - cz
	return dx * dx + dz * dz, t
end

--- Returns (distanceToCentreline, roadHalfWidth, roadSurfaceY) for the closest road segment.
function MapCatalog.GetNearestRoadInfo(x: number, z: number): (number, number, number)
	local bestDistSq = math.huge
	local bestDist = math.huge
	local bestHalfW = 14
	local bestY = MapCatalog.GetRoadSurfaceY(x, z)
	for i, seg in ipairs(roadSegments) do
		local b = segBounds[i]
		if x < b.minX - bestDist or x > b.maxX + bestDist or z < b.minZ - bestDist or z > b.maxZ + bestDist then
			continue
		end
		local dSq, t = distPointToSeg2DSq(x, z, seg.startPos.X, seg.startPos.Z, seg.endPos.X, seg.endPos.Z)
		if dSq < bestDistSq then
			bestDistSq = dSq
			bestDist = math.sqrt(dSq)
			bestHalfW = seg.halfWidth
			bestY = seg.startPos.Y + (seg.endPos.Y - seg.startPos.Y) * t
		end
	end
	return bestDist, bestHalfW, bestY
end

--- Bulletproof prop clearance: true only if (x, z) is at least `extraMargin` studs outside the
--- asphalt edge of EVERY road segment AND every junction disc across the whole 4,000 x 4,000 map.
function MapCatalog.IsClearOfRoads(x: number, z: number, extraMargin: number?): boolean
	local margin = extraMargin or 0
	for i, seg in ipairs(roadSegments) do
		local b = segBounds[i]
		local reach = seg.halfWidth + margin + 3
		if x >= b.minX - reach and x <= b.maxX + reach and z >= b.minZ - reach and z <= b.maxZ + reach then
			local dSq = distPointToSeg2DSq(x, z, seg.startPos.X, seg.startPos.Z, seg.endPos.X, seg.endPos.Z)
			local limit = seg.halfWidth + margin
			if dSq < limit * limit then
				return false
			end
		end
	end
	for _, nodeId in ipairs(roadNodeOrder) do
		local node = roadNodes[nodeId]
		if node.isJunction then
			local dx = x - node.position.X
			local dz = z - node.position.Z
			local limit = (junctionDiscRadius[nodeId] or MapCatalog.JUNCTION_DISC_RADIUS) + margin
			if dx * dx + dz * dz < limit * limit then
				return false
			end
		end
	end
	return true
end

--- 4 music quadrants across the 4,000 x 4,000 world (split at X = 0 and Z = 0).
export type MusicQuadrantId = "NW" | "NE" | "SW" | "SE"
function MapCatalog.GetMusicQuadrant(x: number, z: number): MusicQuadrantId
	if z < 0 then
		return if x < 0 then "NW" else "NE"
	else
		return if x < 0 then "SW" else "SE"
	end
end

--------------------------------------------------------------------------------
-- Points of interest (27 landmarks across all 9 districts + 3 Auto Repair Bays)
--------------------------------------------------------------------------------

local CATEGORY_COLOUR: { [string]: Color3 } = {}
local CATEGORY_ICON: { [string]: string } = {}
for _, meta in ipairs(MapCatalog.Categories) do
	CATEGORY_COLOUR[meta.category] = meta.colour
	CATEGORY_ICON[meta.category] = meta.icon
end

local function poi(
	id: string,
	name: string,
	category: PoiCategory,
	x: number,
	z: number,
	district: string,
	detail: string,
	refId: string?
): PointOfInterest
	local y = MapCatalog.GetTerrainHeight(x, z)
	return {
		id = id,
		name = name,
		category = category,
		position = Vector3.new(x, y, z),
		icon = CATEGORY_ICON[category],
		colour = CATEGORY_COLOUR[category],
		district = district,
		detail = detail,
		refId = refId,
	}
end

local POIS: { PointOfInterest } = {
	-- Active Call-out Jobs
	poi("job_cafe_lighting", "Corner Cafe — Dimmer Fault", "Job", 145, 78, "High Street", "Tier 1 · £180 · Replace faulty dimmer & test lighting ring", "cafe_lighting"),
	poi("job_flat_socket_ring", "Oakwood Terraces — Dead Socket", "Job", -560, -490, "Oakwood Hills", "Tier 1 · £260 · Open-circuit ring final fault in flat 4B", "flat_socket_ring"),
	poi("job_office_rcd_trip", "Trades Plaza — Nuisance RCD Trip", "Job", 190, -170, "Downtown", "Tier 2 · £480 · Trace earth leakage on floor 3 distribution board", "office_rcd_trip"),
	poi("job_bakery_oven_circuit", "Market Bakery — 3-Phase Oven", "Job", -155, 165, "High Street", "Tier 2 · £640 · Install 32A radial isolator for commercial oven", "bakery_oven_circuit"),
	poi("job_pinecrest_transformer", "Pinecrest Overlook — Pole Transformer", "Job", -282, -1520, "Pinecrest Ridge", "Tier 2 · £720 · Replace storm-damaged 11kV rural pole transformer", "pinecrest_transformer"),
	poi("job_warehouse_motor", "Dockside Depot — Hoist Motor", "Job", 760, 480, "Docklands", "Tier 3 · £1,150 · Wire star-delta starter & emergency stop", "warehouse_motor"),
	poi("job_eastbrook_pump", "Eastbrook Crossroads — Booster Pump", "Job", 1540, 60, "Eastbrook Crossroads", "Tier 3 · £1,280 · Rewire 3-phase rural water booster panel", "eastbrook_pump"),
	poi("job_substation_feeder", "Northgate 132kV — Feeder Relay", "Job", 624, -637, "Northgate Industrial", "Tier 4 · £2,400 · High-voltage protection relay calibration", "substation_feeder"),

	-- Buyable Properties
	poi("prop_lockup", "Alder Lock-Up Garage", "BuyableProperty", -210, 225, "High Street", "£4,500 · Starter workshop, tool bench & van bay", "starter_lockup"),
	poi("prop_townhouse", "14 Oakwood Hill House", "BuyableProperty", -790, -680, "Oakwood Hills", "£18,000 · Hillside home with double garage & hangout room", "oakwood_house"),
	poi("prop_unit", "Unit 7 Foundry Park", "BuyableProperty", 780, -210, "Northgate Industrial", "£45,000 · Commercial workshop, 3-bay garage & test rig", "foundry_unit"),
	poi("prop_penthouse", "Trades Tower Penthouse", "BuyableProperty", 215, -110, "Downtown", "£125,000 · Executive sky lounge & rooftop helipad access", "downtown_penthouse"),

	-- Owned Properties
	poi("prop_home", "Starter Flat — High Street", "OwnedProperty", -75, 110, "High Street", "Owned · Your home base above the parade", "starter_flat"),

	-- Electrical Wholesalers
	poi("shop_volt_supply", "Trades Wholesale Electrical", "Wholesaler", 265, 175, "Downtown", "Cable reels, MCBs, RCBOs, consumer units & test meters"),
	poi("shop_industrial_gear", "Northgate Switchgear Co.", "Wholesaler", 495, -560, "Northgate Industrial", "3-phase gear, armoured SWA cable & industrial isolators"),
	poi("shop_harbour_trade", "Harbour Trade Counter", "Wholesaler", 685, 760, "Docklands", "Bulk conduit, floodlights & heavy marine fittings"),

	-- Fuel & EV Charging
	poi("fuel_high_st", "Parkside Rapid EV & Fuel", "FuelEV", -165, -250, "Victoria Park", "Fast DC chargers & forecourt diesel"),
	poi("fuel_oakwood", "Pinecrest Canyon Fuel", "FuelEV", -150, -780, "Oakwood Hills", "Hilltop service station & tyre air"),
	poi("fuel_docklands", "Quayside Fleet Fuel", "FuelEV", 295, 860, "Docklands", "24h commercial van fuel & rapid charging"),
	poi("fuel_eastbrook", "Eastbrook Truck Stop Fuel & EV", "FuelEV", 1721, 218, "Eastbrook Crossroads", "24h rural truck stop forecourt, diesel & rapid EV bays"),

	-- Van Depots / Scenic Landmarks
	poi("depot_hq", "Trades Engineering HQ", "Depot", 85, -140, "Downtown", "Main trade van depot, dispatch desk & helipad tower"),
	poi("depot_park", "Victoria Central Park", "Depot", -175, -165, "Victoria Park", "Scenic park paths, duck pond & walking trails"),
	poi("depot_pinecrest_overlook", "Pinecrest Scenic Overlook", "Depot", -1414, -1350, "Pinecrest Ridge", "Elevated mountain turnout overlooking the valley"),
	poi("depot_redwood_crossing", "Redwood Creek Timber Bridge", "Depot", -140, 1540, "Redwood Valley", "Scenic rural creek crossing & timber barns"),

	-- Auto Repair & Collision Bays (3 across the 4,000 x 4,000 world)
	poi("repair_trades_auto", "Trades Auto & Collision Repair", "Repair", 295, 361, "Repair District", "Full engine rebuilds, body panels, glass & tyre fitting · Press [H] inside bay"),
	poi("repair_canyon_garage", "Sycamore Canyon Auto Works", "Repair", -812, 25, "Pacific Foothills", "Rural mechanic bay & roadside breakdown recovery"),
	poi("repair_eastbrook_garage", "Eastbrook Truck Stop & Auto Bay", "Repair", 1560, 208, "Eastbrook Crossroads", "Rural truck stop & 3rd Auto & Collision Bay · Press [H] inside bay"),
}

local poiById: { [string]: PointOfInterest } = {}
for _, p in ipairs(POIS) do
	poiById[p.id] = p
end

function MapCatalog.GetAllPOIs(): { PointOfInterest }
	return POIS
end

function MapCatalog.GetPOI(id: string): PointOfInterest?
	return poiById[id]
end

function MapCatalog.GetPOIsByCategory(category: PoiCategory): { PointOfInterest }
	local out: { PointOfInterest } = {}
	for _, p in ipairs(POIS) do
		if p.category == category then
			table.insert(out, p)
		end
	end
	return out
end

function MapCatalog.GetRepairBays(): { PointOfInterest }
	return MapCatalog.GetPOIsByCategory("Repair")
end

function MapCatalog.FlatDistance(a: Vector3, b: Vector3): number
	local dx = a.X - b.X
	local dz = a.Z - b.Z
	return math.sqrt(dx * dx + dz * dz)
end

function MapCatalog.StudsToMetres(studs: number): number
	return studs * STUDS_TO_METRES
end

function MapCatalog.FindNearestPOI(position: Vector3, maxDistance: number, allowed: { [string]: boolean }?): PointOfInterest?
	local best: PointOfInterest? = nil
	local bestDist = maxDistance
	for _, p in ipairs(POIS) do
		if allowed == nil or allowed[p.category] then
			local d = MapCatalog.FlatDistance(position, p.position)
			if d <= bestDist then
				bestDist = d
				best = p
			end
		end
	end
	return best
end

function MapCatalog.SnapToRoad(position: Vector3): RoadSnap
	local bestDistSq = math.huge
	local bestDist = math.huge
	local bestPoint = position
	local bestA = roadNodeOrder[1]
	local bestB = roadNodeOrder[1]

	for i, seg in ipairs(roadSegments) do
		local b = segBounds[i]
		if position.X < b.minX - bestDist or position.X > b.maxX + bestDist or position.Z < b.minZ - bestDist or position.Z > b.maxZ + bestDist then
			continue
		end
		local dSq, t = distPointToSeg2DSq(
			position.X,
			position.Z,
			seg.startPos.X,
			seg.startPos.Z,
			seg.endPos.X,
			seg.endPos.Z
		)
		if dSq < bestDistSq then
			bestDistSq = dSq
			bestDist = math.sqrt(dSq)
			bestPoint = seg.startPos:Lerp(seg.endPos, t)
			bestA = seg.from
			bestB = seg.to
		end
	end

	return {
		point = bestPoint,
		nodeA = bestA,
		nodeB = bestB,
		distance = bestDist,
	}
end

function MapCatalog.NearestRoadNode(position: Vector3): string
	local bestId = roadNodeOrder[1]
	local bestDist = math.huge
	for _, id in ipairs(roadNodeOrder) do
		local d = MapCatalog.FlatDistance(position, roadNodes[id].position)
		if d < bestDist then
			bestDist = d
			bestId = id
		end
	end
	return bestId
end

--------------------------------------------------------------------------------
-- A* shortest path over the curved spline road network
--------------------------------------------------------------------------------

function MapCatalog.FindNodePath(startId: string, goalId: string): { string }
	if startId == goalId then
		return { startId }
	end
	local goalPos = roadNodes[goalId].position
	local open: { string } = { startId }
	local inOpen: { [string]: boolean } = { [startId] = true }
	local closed: { [string]: boolean } = {}
	local cameFrom: { [string]: string } = {}
	local gScore: { [string]: number } = { [startId] = 0 }
	local fScore: { [string]: number } = {
		[startId] = MapCatalog.FlatDistance(roadNodes[startId].position, goalPos),
	}

	while #open > 0 do
		local bestIdx = 1
		local bestF = fScore[open[1]] or math.huge
		for i = 2, #open do
			local f = fScore[open[i]] or math.huge
			if f < bestF then
				bestF = f
				bestIdx = i
			end
		end

		local current = open[bestIdx]
		if current == goalId then
			local path: { string } = { current }
			while cameFrom[current] do
				current = cameFrom[current]
				table.insert(path, 1, current)
			end
			return path
		end

		table.remove(open, bestIdx)
		inOpen[current] = nil
		closed[current] = true

		local currentPos = roadNodes[current].position
		local currentG = gScore[current] or math.huge
		for _, neighbour in ipairs(roadNodes[current].neighbours) do
			if not closed[neighbour] then
				local stepCost = MapCatalog.FlatDistance(currentPos, roadNodes[neighbour].position)
				local tentative = currentG + stepCost
				if tentative < (gScore[neighbour] or math.huge) then
					cameFrom[neighbour] = current
					gScore[neighbour] = tentative
					fScore[neighbour] = tentative + MapCatalog.FlatDistance(roadNodes[neighbour].position, goalPos)
					if not inOpen[neighbour] then
						table.insert(open, neighbour)
						inOpen[neighbour] = true
					end
				end
			end
		end
	end

	return {}
end

local function pathLength(points: { Vector3 }): number
	local total = 0
	for i = 1, #points - 1 do
		total += MapCatalog.FlatDistance(points[i], points[i + 1])
	end
	return total
end

function MapCatalog.FindRoadPath(startPos: Vector3, targetPos: Vector3): RoadPath
	local startSnap = MapCatalog.SnapToRoad(startPos)
	local goalSnap = MapCatalog.SnapToRoad(targetPos)

	local bestPoints: { Vector3 }? = nil
	local bestNodes: { string } = {}
	local bestLength = math.huge

	-- Same road segment shortcut
	if
		(startSnap.nodeA == goalSnap.nodeA and startSnap.nodeB == goalSnap.nodeB)
		or (startSnap.nodeA == goalSnap.nodeB and startSnap.nodeB == goalSnap.nodeA)
	then
		local pts = {
			Vector3.new(startPos.X, startSnap.point.Y, startPos.Z),
			startSnap.point,
			goalSnap.point,
			Vector3.new(targetPos.X, goalSnap.point.Y, targetPos.Z),
		}
		bestPoints = pts
		bestLength = pathLength(pts)
	end

	for _, fromNode in ipairs({ startSnap.nodeA, startSnap.nodeB }) do
		for _, toNode in ipairs({ goalSnap.nodeA, goalSnap.nodeB }) do
			local nodePath = MapCatalog.FindNodePath(fromNode, toNode)
			if #nodePath > 0 then
				local points: { Vector3 } = {
					Vector3.new(startPos.X, startSnap.point.Y, startPos.Z),
					startSnap.point,
				}
				for _, id in ipairs(nodePath) do
					table.insert(points, roadNodes[id].position)
				end
				table.insert(points, goalSnap.point)
				table.insert(points, Vector3.new(targetPos.X, goalSnap.point.Y, targetPos.Z))
				local length = pathLength(points)
				if length < bestLength then
					bestLength = length
					bestPoints = points
					bestNodes = nodePath
				end
			end
		end
	end

	local points = bestPoints or { startPos, targetPos }
	local cleaned: { Vector3 } = {}
	for _, p in ipairs(points) do
		local last = cleaned[#cleaned]
		if last == nil or MapCatalog.FlatDistance(last, p) > 0.5 then
			table.insert(cleaned, p)
		end
	end
	if #cleaned == 1 then
		table.insert(cleaned, cleaned[1])
	end

	local lengthStuds = pathLength(cleaned)
	return {
		points = cleaned,
		nodeIds = bestNodes,
		lengthStuds = lengthStuds,
		lengthMetres = lengthStuds * STUDS_TO_METRES,
	}
end

function MapCatalog.FormatDistance(metres: number): string
	if metres >= 1000 then
		return string.format("%.1f km", metres / 1000)
	end
	return string.format("%d m", math.floor(metres + 0.5))
end

function MapCatalog.EstimateDriveSeconds(metres: number, speedMetresPerSecond: number?): number
	local speed = speedMetresPerSecond or 13.4
	return metres / speed
end

function MapCatalog.FormatDuration(seconds: number): string
	local s = math.floor(seconds + 0.5)
	if s >= 60 then
		return string.format("%d min %02d s", math.floor(s / 60), s % 60)
	end
	return string.format("%d s", s)
end

return MapCatalog
