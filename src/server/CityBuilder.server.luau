--!strict
-- CityBuilder.server.luau
-- Builds Trades's organic 4,000 x 4,000 stud California / Pennsylvania-style world:
-- real Workspace.Terrain rolling hills & extended Trades Creek water, aggressive post-sculpt
-- terrain Air carving over every road, junction & drive-in bay, curved 3D sloped spline roads
-- with solid 11-stud stone embankment skirts, footprint-sampled concrete foundation plinths
-- under every building/structure so nothing ever floats or sinks on hills, guardrails, wooden
-- utility poles & overhead power lines, busy Downtown/High Street core, Oakwood hillside homes,
-- 132kV Northgate Substation, Docklands, Victoria Park, Pinecrest Ridge Scenic Overlook,
-- Redwood Valley timber barns & creek crossings, Eastbrook Crossroads Truck Stop & petrol
-- canopy, and 3 drive-in Auto & Collision Repair Bays.

local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapCatalog = require(Shared:WaitForChild("MapCatalog"))
local BrandConfig = require(Shared:WaitForChild("BrandConfig"))

local partCount = 0
local roadAirCarveCount = 0

--------------------------------------------------------------------------------
-- Lighting, Atmosphere & Streaming (RTX 2060 6GB friendly, Future lighting)
--------------------------------------------------------------------------------

-- Streaming OFF: the lighter Mediterranean town renders the whole 4,000 x 4,000 world at once,
-- so every district, road and hill is visible across the horizon with zero streaming pop-in.
pcall(function()
	(Workspace :: any).StreamingEnabled = false
end)

--------------------------------------------------------------------------------
-- World-load progress attributes (client loading cover waits for these)
--------------------------------------------------------------------------------

local function setLoad(progress: number, stage: string)
	ReplicatedStorage:SetAttribute("WorldLoadProgress", progress)
	ReplicatedStorage:SetAttribute("WorldLoadStage", stage)
end

local function refreshWorldReady()
	local ready = ReplicatedStorage:GetAttribute("CityReady") == true
		and ReplicatedStorage:GetAttribute("VanReady") == true
		and ReplicatedStorage:GetAttribute("TrafficReady") == true
		and ReplicatedStorage:GetAttribute("PedestriansReady") == true
	ReplicatedStorage:SetAttribute("WorldReady", ready)
	ReplicatedStorage:SetAttribute("TradesWorldReady", ready)
end

for _, attr in ipairs({ "CityReady", "VanReady", "TrafficReady", "PedestriansReady", "WorldReady", "TradesWorldReady" }) do
	if ReplicatedStorage:GetAttribute(attr) == nil then
		ReplicatedStorage:SetAttribute(attr, false)
	end
end
ReplicatedStorage:SetAttribute("WorldExpectedParts", 0)
-- MOD-28: initialise the loading-screen milestones to "not ready" (never overwrite a finished one)
for _, attr in ipairs({ "TradesCityReady", "TradesTrafficReady", "TradesPedestriansReady", "TradesTutorialReady", "TradesRemotesReady" }) do
	if Workspace:GetAttribute(attr) == nil then
		Workspace:SetAttribute(attr, false)
	end
end
if Workspace:GetAttribute("TradesCityPartCount") == nil then
	Workspace:SetAttribute("TradesCityPartCount", 0)
end
setLoad(2, "Sculpting Terrain")

-- Server scripts share one thread until they yield; run the build in its own thread so
-- VehicleService / TrafficService / PedestrianService start alongside it.
task.spawn(function()

pcall(function()
	Lighting.Technology = Enum.Technology.Future
end)
Lighting.ClockTime = 15.2 -- crisp golden-hour California / PA afternoon sun
Lighting.Brightness = 2.6
Lighting.Ambient = Color3.fromRGB(76, 84, 96)
Lighting.OutdoorAmbient = Color3.fromRGB(112, 122, 136)
Lighting.GlobalShadows = true
Lighting.EnvironmentDiffuseScale = 0.75
Lighting.EnvironmentSpecularScale = 0.85

if not Lighting:FindFirstChildOfClass("Atmosphere") then
	local atmo = Instance.new("Atmosphere")
	atmo.Density = 0.24
	atmo.Offset = 0.15
	atmo.Color = Color3.fromRGB(198, 214, 232)
	atmo.Decay = Color3.fromRGB(150, 168, 192)
	atmo.Glare = 0.25
	atmo.Haze = 1.4
	atmo.Parent = Lighting
end

if not Lighting:FindFirstChildOfClass("BloomEffect") then
	local bloom = Instance.new("BloomEffect")
	bloom.Intensity = 0.28
	bloom.Size = 20
	bloom.Threshold = 1.15
	bloom.Parent = Lighting
end

-- Keep Baseplate intact below terrain as a deep safety floor across the full 4,000 x 4,000 world
local baseplate = Workspace:FindFirstChild("Baseplate") :: BasePart?
if baseplate then
	baseplate.Size = Vector3.new(4800, 16, 4800)
	baseplate.CFrame = CFrame.new(0, -22, 0) -- top at -14: safely below creek bed (-3.2 min terrain)
	baseplate.Anchored = true
	baseplate.CanCollide = true
	baseplate.Transparency = 0
end

--------------------------------------------------------------------------------
-- Deterministic PRNG, Part Helper & Footprint Terrain Sampling
--------------------------------------------------------------------------------

local rngState = 20261220
local function rand(): number
	rngState = (rngState * 1664525 + 1013904223) % 4294967296
	return rngState / 4294967296
end

local function randRange(a: number, b: number): number
	return a + (b - a) * rand()
end

local function pick<T>(list: { T }): T
	return list[math.floor(rand() * #list) + 1]
end

local existing = Workspace:FindFirstChild("TradesCity")
if existing then
	existing:Destroy()
end

local city = Instance.new("Model")
city.Name = "TradesCity"
city.Parent = Workspace

local function makeFolder(name: string, parent: Instance?): Folder
	local f = Instance.new("Folder")
	f.Name = name
	f.Parent = parent or city
	return f
end

local roadsFolder = makeFolder("Roads")
local propsFolder = makeFolder("RoadsideProps")
local buildingsFolder = makeFolder("Buildings")
local treesFolder = makeFolder("Trees")
local repairFolder = makeFolder("RepairBays")
local landmarksFolder = makeFolder("Landmarks")

local function addPart(
	parent: Instance,
	name: string,
	size: Vector3,
	cf: CFrame,
	colour: Color3,
	material: Enum.Material?,
	canCollide: boolean?,
	transparency: number?
): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = cf
	p.Color = colour
	p.Material = material or Enum.Material.SmoothPlastic
	p.Anchored = true
	p.CanCollide = if canCollide == nil then true else canCollide
	p.Transparency = transparency or 0
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	partCount += 1
	return p
end

--- Samples GetTerrainHeight at centre, 4 corners, and 4 edge midpoints of a rotated footprint.
--- Returns (minY, maxY) so structures can seat cleanly above maxY and extend foundations below minY.
local function getFootprintHeights(cx: number, cz: number, sizeX: number, sizeZ: number, yawDeg: number): (number, number)
	local rad = math.rad(yawDeg)
	local cosY = math.cos(rad)
	local sinY = math.sin(rad)
	local hx = sizeX * 0.5
	local hz = sizeZ * 0.5

	local offsets = {
		{ 0, 0 },
		{ -hx, -hz },
		{ hx, -hz },
		{ -hx, hz },
		{ hx, hz },
		{ 0, -hz },
		{ 0, hz },
		{ -hx, 0 },
		{ hx, 0 },
	}

	local minY = math.huge
	local maxY = -math.huge
	for _, off in ipairs(offsets) do
		local lx = off[1]
		local lz = off[2]
		local wx = cx + lx * cosY + lz * sinY
		local wz = cz - lx * sinY + lz * cosY
		local h = MapCatalog.GetTerrainHeight(wx, wz)
		if h < minY then
			minY = h
		end
		if h > maxY then
			maxY = h
		end
	end
	return minY, maxY
end

--- Builds a solid CanCollide = true concrete/stone foundation plinth from floorY down to minY - 10.
local function addFoundationPlinth(
	parent: Instance,
	name: string,
	cx: number,
	cz: number,
	sizeX: number,
	sizeZ: number,
	yawDeg: number,
	floorY: number,
	minY: number,
	colour: Color3?,
	material: Enum.Material?
): Part
	-- Shrink plinths 0.2 studs horizontally on each side so no foundation lip ever juts out
	sizeX -= 0.4
	sizeZ -= 0.4
	local bottomY = minY - 10.0
	local plinthH = math.max(10.0, floorY - bottomY)
	local centerY = floorY - plinthH * 0.5
	local cf = CFrame.new(cx, centerY, cz) * CFrame.Angles(0, math.rad(yawDeg), 0)
	return addPart(
		parent,
		name,
		Vector3.new(sizeX, plinthH, sizeZ),
		cf,
		colour or Color3.fromRGB(116, 118, 122),
		material or Enum.Material.Concrete,
		true
	)
end

local terrain = Workspace.Terrain

local function carveTerrainAir(cf: CFrame, size: Vector3)
	if not terrain then
		return
	end
	pcall(function()
		terrain:FillBlock(cf, size, Enum.Material.Air)
	end)
end

--------------------------------------------------------------------------------
-- 1. Real Workspace.Terrain (4,000 x 4,000 Rolling CA/PA Hills + Creek Water + Graded Road Beds)
--------------------------------------------------------------------------------

if terrain then
	pcall(function()
		terrain:Clear()
	end)
	local sculptRows = 0

	local STEP = 56
	local HALF = 1960
	local BASE_FLOOR = -24

	for gx = -HALF, HALF, STEP do
		for gz = -HALF, HALF, STEP do
			local h = MapCatalog.GetTerrainHeight(gx, gz)
			local roadDist, roadHalfW, roadY = MapCatalog.GetNearestRoadInfo(gx, gz)

			-- Grade terrain below road surfaces so hillsides meet road embankments smoothly
			local topY = h
			local mat = Enum.Material.Grass
			if roadDist < roadHalfW + 24 then
				local blend = math.clamp((roadDist - roadHalfW) / 24, 0, 1)
				local roadBedY = roadY - 2.4
				topY = roadBedY * (1 - blend) + h * blend
				if roadDist < roadHalfW + 10 then
					mat = Enum.Material.Ground
				end
			else
				local district = MapCatalog.GetDistrict(gx, gz)
				if h > 26 then
					mat = if rand() < 0.35 then Enum.Material.Rock else Enum.Material.LeafyGrass
				elseif h < -0.5 then
					mat = Enum.Material.Sand
				elseif district == "Park" or district == "Pinecrest" or district == "RedwoodValley" then
					mat = if rand() < 0.65 then Enum.Material.LeafyGrass else Enum.Material.Grass
				elseif district == "Docklands" or district == "Industrial" then
					mat = Enum.Material.Concrete
				elseif rand() < 0.4 then
					mat = Enum.Material.LeafyGrass
				end
			end

			sculptRows += 1
			if sculptRows % 6 == 0 then
				setLoad(math.min(24, 2 + sculptRows * 0.3), "Sculpting Terrain")
				task.wait()
			end
			local height = math.max(4, topY - BASE_FLOOR)
			local centerY = BASE_FLOOR + height * 0.5
			pcall(function()
				terrain:FillBlock(CFrame.new(gx, centerY, gz), Vector3.new(STEP + 8, height, STEP + 8), mat)
			end)
		end
	end

	-- Fill extended scenic Trades Creek with real Roblox Terrain Water
	local creekPts = MapCatalog.CreekPoints
	for i = 1, #creekPts - 1 do
		local a = creekPts[i]
		local b = creekPts[i + 1]
		local mid = (a + b) * 0.5
		local len = (b - a).Magnitude + 12
		local cf = CFrame.lookAt(Vector3.new(mid.X, -2.0, mid.Z), Vector3.new(b.X, -2.0, b.Z))
		pcall(function()
			terrain:FillBlock(cf, Vector3.new(56, 4.5, len), Enum.Material.Water)
		end)
	end

	-- Victoria Park duck pond
	pcall(function()
		terrain:FillBlock(CFrame.new(-175, -0.4, -165), Vector3.new(64, 3.2, 46), Enum.Material.Water)
	end)

	-- 1b. Solid Ground roadbed directly beneath each road deck, sampled every 8 studs.
	-- Runs BEFORE the final Air carve. The Ground top is kept at roadTopY - 3.8 so the
	-- 4x4x4 marching-cubes voxels can never interpolate ground up into the road slab.
	for _, seg in ipairs(MapCatalog.RoadSegments) do
		local a = seg.startPos
		local b = seg.endPos
		local flat = Vector3.new(b.X - a.X, 0, b.Z - a.Z)
		local flatLen = math.max(1, flat.Magnitude)
		local dir = flat / flatLen
		local steps = math.max(1, math.ceil(flatLen / 8))
		local slice = flatLen / steps + 2
		for i = 0, steps do
			local p = a:Lerp(b, i / steps)
			local yawCF = CFrame.lookAt(Vector3.new(p.X, 0, p.Z), Vector3.new(p.X, 0, p.Z) + dir)
			pcall(function()
				-- centre roadTopY - 7.8, height 8 => top at roadTopY - 3.8
				terrain:FillBlock(yawCF + Vector3.new(0, p.Y - 7.8, 0), Vector3.new(seg.width + 6, 8, slice), Enum.Material.Ground)
			end)
		end
	end

	----------------------------------------------------------------------------
	-- 1b-ii. Site Air carves for the 3 drive-in repair bays and the Eastbrook fuel canopy.
	-- These used to run later during construction; they now run BEFORE the final road Air carve so
	-- that Pass A's final road Air carve is strictly the LAST terrain write.
	for _, bay in ipairs({
		{ 295, 361, 0 },
		{ -812, 25, 90 },
		{ 1560, 208, -90 },
	} :: { { number } }) do
		local bx, bz, byaw = bay[1], bay[2], bay[3]
		local _, bmaxY = getFootprintHeights(bx, bz, 48, 44, byaw)
		local bRoadDist, _, bRoadY = MapCatalog.GetNearestRoadInfo(bx, bz)
		local bFloorY = bmaxY + 0.6
		if bRoadDist < 58 and math.abs(bRoadY - bmaxY) < 3.5 then
			bFloorY = math.max(bRoadY, bmaxY + 0.4)
		end
		local bcf = CFrame.new(bx, bFloorY, bz) * CFrame.Angles(0, math.rad(byaw), 0)
		carveTerrainAir(bcf * CFrame.new(0, 11.75, 4), Vector3.new(48 + 16, 24.5, 44 + 22))
	end
	do
		local _, fmaxY = getFootprintHeights(1721, 218, 52, 46, 0)
		carveTerrainAir(CFrame.new(1721, fmaxY + 0.6, 218) * CFrame.new(0, 11.75, 0), Vector3.new(66, 24.5, 60))
	end

	setLoad(26, "Carving Road Corridors")
	task.wait()
	-- 1c. FINAL Terrain Air carve over ALL road segments & junction discs (all solid terrain
	-- writes happen above; nothing solid is filled after this pass).
	-- Air box: bottom roadTopY - 2.4, top roadTopY + 32 (height 34.4, centre +14.8);
	-- width roadWidth + 24 (pavements/shoulders + 4-stud voxel margin); length segLength + 10.
	----------------------------------------------------------------------------
	local AIR_H = 34.4
	local AIR_CY = 14.8
	for _, seg in ipairs(MapCatalog.RoadSegments) do
		local a = seg.startPos
		local b = seg.endPos
		local mid = (a + b) * 0.5
		local segLen = math.max(1, seg.length)
		local roadCF = CFrame.lookAt(mid, b)
		carveTerrainAir(roadCF * CFrame.new(0, AIR_CY, 0), Vector3.new(seg.width + 24, AIR_H, segLen + 10))
		roadAirCarveCount += 1
	end

	for _, nodeId in ipairs(MapCatalog.RoadNodeOrder) do
		local node = MapCatalog.RoadNodes[nodeId]
		if node.isJunction then
			local d = MapCatalog.GetJunctionDiscRadius(nodeId) * 2 + 24
			carveTerrainAir(CFrame.new(node.position + Vector3.new(0, AIR_CY, 0)), Vector3.new(d, AIR_H, d))
		end
	end
end

--------------------------------------------------------------------------------
-- 2. Curved 3D Sloped Roads, Solid Embankment Skirts, Pavements, Guardrails & Power Lines
--------------------------------------------------------------------------------

local ASPHALT_COLOUR = Color3.fromRGB(48, 51, 57)
local EMBANKMENT_COLOUR = Color3.fromRGB(98, 96, 90)
local PAVEMENT_COLOUR = Color3.fromRGB(168, 166, 160)
local YELLOW_LINE = Color3.fromRGB(228, 184, 58)
local WHITE_LINE = Color3.fromRGB(232, 234, 238)
local GUARDRAIL_METAL = Color3.fromRGB(164, 170, 176)
local BRIDGE_TIMBER = Color3.fromRGB(116, 84, 56)
local POLE_WOOD = Color3.fromRGB(98, 72, 48)

local prevPoleTopByRoad: { [string]: Vector3 } = {}

-- Warm Mediterranean paving palette
local PAVING_STONE = Color3.fromRGB(204, 192, 172)
local KERB_STONE = Color3.fromRGB(168, 160, 148)
local TRANSITION_STONE = Color3.fromRGB(122, 116, 106)
local GRAVEL_SHOULDER = Color3.fromRGB(154, 142, 122)

local function isTownPaving(mid: Vector3, roadType: string): boolean
	if roadType == "Highway" then
		return false
	end
	local d = MapCatalog.GetDistrict(mid.X, mid.Z)
	return d == "Downtown" or d == "HighStreet" or d == "Suburbs" or d == "Eastbrook" or d == "Park"
end

local skippedPropsOnRoad = 0

setLoad(34, "Building Roads")
task.wait()

for idx, seg in ipairs(MapCatalog.RoadSegments) do
	local a = seg.startPos
	local b = seg.endPos
	local mid = (a + b) * 0.5
	local segLen = math.max(1, seg.length)
	local roadCF = CFrame.lookAt(mid, b)
	-- Anti Z-fighting: alternate tiny Y offsets so overlapping adjacent paving segments never share a plane
	local microY = if idx % 2 == 0 then 0.008 else -0.008

	-- Sloped asphalt deck: top surface sits strictly at roadCF Y=0 (MapCatalog.GetRoadSurfaceY)
	addPart(
		roadsFolder,
		seg.id,
		Vector3.new(seg.width, 1.5, segLen + 5.4), -- end overlap end overlap: limits slope-change steps at non-junction joints
		roadCF * CFrame.new(0, -0.75, 0),
		ASPHALT_COLOUR,
		Enum.Material.Asphalt,
		true
	)

	-- Thick solid road bed / stone embankment skirt extending ~11.75 studs down so NO road edge ever floats
	addPart(
		roadsFolder,
		"Embankment_" .. seg.id,
		Vector3.new(seg.width + 6, 11.0, segLen + 5.8),
		roadCF * CFrame.new(0, -6.25, 0),
		EMBANKMENT_COLOUR,
		Enum.Material.Slate,
		true
	)

	-- Centre lane marking flush on top of asphalt deck (CanCollide = false, purely visual)
	if seg.roadType == "Highway" or seg.roadType == "Rural" then
		addPart(
			roadsFolder,
			"YellowLine",
			Vector3.new(0.85, 0.08, segLen * 0.88),
			roadCF * CFrame.new(0, 0.04, 0),
			YELLOW_LINE,
			Enum.Material.SmoothPlastic,
			false
		)
	else
		addPart(
			roadsFolder,
			"CenterDash",
			Vector3.new(0.55, 0.08, math.min(segLen * 0.52, 22)),
			roadCF * CFrame.new(0, 0.04, 0),
			WHITE_LINE,
			Enum.Material.SmoothPlastic,
			false
		)
	end

	if isTownPaving(mid, seg.roadType) then
		-- Warm sunlit Mediterranean travertine/sandstone paving on a deep buried plinth
		local sideOff = seg.halfWidth + 4.5
		for _, side in ipairs({ -1, 1 }) do
			addPart(roadsFolder, if side < 0 then "PavementPlinthL" else "PavementPlinthR",
				Vector3.new(9, 10.6, segLen + 4.2), roadCF * CFrame.new(side * sideOff, -5.42, 0),
				KERB_STONE, Enum.Material.Limestone, true)
			addPart(roadsFolder, if side < 0 then "PavementL" else "PavementR",
				Vector3.new(9, 0.44, segLen + 4.2), roadCF * CFrame.new(side * sideOff, 0.06 + microY, 0),
				PAVING_STONE, Enum.Material.Limestone, true)
			addPart(roadsFolder, if side < 0 then "KerbL" else "KerbR",
				Vector3.new(1.1, 0.36, segLen + 4.2), roadCF * CFrame.new(side * (seg.halfWidth + 0.15), 0.13 - microY, 0),
				KERB_STONE, Enum.Material.Sandstone, true)
			addPart(roadsFolder, if side < 0 then "EdgeStripL" else "EdgeStripR",
				Vector3.new(0.7, 0.05, segLen + 4.2), roadCF * CFrame.new(side * (seg.halfWidth - 0.45), 0.02, 0),
				TRANSITION_STONE, Enum.Material.Slate, false)
		end
		-- Streetlamps every other town segment on the outer paving; skipped if inside ANY road/junction
		if idx % 2 == 0 then
			local lampBase = (roadCF * CFrame.new(seg.halfWidth + 6.6, 0.30, 0)).Position
			if MapCatalog.IsClearOfRoads(lampBase.X, lampBase.Z, 1.5) then
				addPart(propsFolder, "LampPost", Vector3.new(0.55, 19.5, 0.55), CFrame.new(lampBase + Vector3.new(0, 6.25, 0)), Color3.fromRGB(58, 62, 68), Enum.Material.Metal, true)
				addPart(propsFolder, "LampHead", Vector3.new(2.2, 0.45, 0.9), CFrame.new(lampBase + Vector3.new(0, 15.8, 0)), Color3.fromRGB(255, 238, 198), Enum.Material.Neon, false)
			else
				skippedPropsOnRoad += 1
			end
		end
	else
		-- Guardrails on scenic mountain curves and creek bridge crossings (anchored firmly on deck)
		local creekZ = 560 + math.sin(mid.X * 0.0032) * 140 + math.cos(mid.X * 0.0017) * 70
		local isBridge = math.abs(mid.Z - creekZ) < 62
		if isBridge or mid.Y > 12.5 or mid.Y < 2.4 then
			local railOff = seg.halfWidth + 1.1
			local railCol = if isBridge then BRIDGE_TIMBER else GUARDRAIL_METAL
			local railMat = if isBridge then Enum.Material.Wood else Enum.Material.Metal
			local railH = if isBridge then 2.8 else 1.5
			for _, side in ipairs({ -1, 1 }) do
				addPart(
					propsFolder,
					if isBridge then "BridgeRail" else "Guardrail",
					Vector3.new(0.55, railH, segLen + 0.6),
					roadCF * CFrame.new(side * railOff, railH * 0.5 - 0.15, 0),
					railCol,
					railMat,
					true
				)
			end
		end

		-- Flush warm gravel / sandy-earth shoulders (top 0.05 below asphalt) instead of city pavements
		for _, side in ipairs({ -1, 1 }) do
			addPart(
				roadsFolder,
				if side < 0 then "GravelShoulderL" else "GravelShoulderR",
				Vector3.new(5.2, 0.5, segLen + 5.4),
				roadCF * CFrame.new(side * (seg.halfWidth + 2.3), -0.30, 0),
				GRAVEL_SHOULDER,
				Enum.Material.Pebble,
				true
			)
		end

		-- Wooden utility poles & overhead power lines along rural/highway roads (embedded 4 studs into terrain)
		if idx % 3 == 1 then
			local polePos = (roadCF * CFrame.new(seg.halfWidth + 7.0, 0, 0)).Position
			if not MapCatalog.IsClearOfRoads(polePos.X, polePos.Z, 4.0) then
				-- Try the other verge before giving up; never place a pole inside any road/junction
				local alt = (roadCF * CFrame.new(-(seg.halfWidth + 7.0), 0, 0)).Position
				if MapCatalog.IsClearOfRoads(alt.X, alt.Z, 4.0) then
					polePos = alt
				else
					skippedPropsOnRoad += 1
					prevPoleTopByRoad[seg.streetName] = nil
					continue
				end
			end
			local py = MapCatalog.GetTerrainHeight(polePos.X, polePos.Z)
			local poleCF = CFrame.new(polePos.X, py + 10.0, polePos.Z)
			addPart(propsFolder, "UtilityPole", Vector3.new(1.1, 28, 1.1), poleCF, POLE_WOOD, Enum.Material.Wood, true)
			addPart(propsFolder, "CrossArm", Vector3.new(6.8, 0.65, 0.65), poleCF * CFrame.new(0, 11.0, 0), POLE_WOOD, Enum.Material.Wood, true)

			local topPt = Vector3.new(polePos.X, py + 21.0, polePos.Z)
			local prevTop = prevPoleTopByRoad[seg.streetName]
			if prevTop and (topPt - prevTop).Magnitude < 420 then
				local wireMid = (prevTop + topPt) * 0.5
				local wireLen = (topPt - prevTop).Magnitude
				addPart(
					propsFolder,
					"OverheadLine",
					Vector3.new(0.18, 0.18, wireLen),
					CFrame.lookAt(wireMid, topPt),
					Color3.fromRGB(32, 34, 38),
					Enum.Material.Metal,
					false
				)
			end
			prevPoleTopByRoad[seg.streetName] = topPt
		end
	end
end

-- Smooth circular asphalt discs + deep embankment skirts at every road junction
for _, nodeId in ipairs(MapCatalog.RoadNodeOrder) do
	local node = MapCatalog.RoadNodes[nodeId]
	if node.isJunction then
		local disc = Instance.new("Part")
		disc.Name = "Junction_" .. nodeId
		disc.Shape = Enum.PartType.Cylinder
		local jRadius = MapCatalog.GetJunctionDiscRadius(nodeId)
		disc.Size = Vector3.new(1.5, jRadius * 2, jRadius * 2)
		-- Top sits 0.02 studs below the road top so tyres never catch a vertical lip
		-- Slope-matched junction disc: tilt to the average normal of adjoining road decks
		local jSum = Vector3.zero
		for _, js in ipairs(MapCatalog.RoadSegments) do
			if js.from == nodeId or js.to == nodeId then
				local jd = roadsFolder:FindFirstChild(js.id)
				if jd and jd:IsA("BasePart") then
					jSum += jd.CFrame.UpVector
				end
			end
		end
		local jNormal = if jSum.Magnitude > 1e-3 then jSum.Unit else Vector3.yAxis
		local jTangent = Vector3.xAxis - jNormal * jNormal.X
		if jTangent.Magnitude < 1e-3 then
			jTangent = Vector3.zAxis - jNormal * jNormal.Z
		end
		jTangent = jTangent.Unit
		disc.CFrame = CFrame.fromMatrix(node.position - jNormal * 0.77, jNormal, jTangent, jNormal:Cross(jTangent))
		disc.Color = ASPHALT_COLOUR
		disc.Material = Enum.Material.Asphalt
		disc.Anchored = true
		disc.CanCollide = true
		disc.Parent = roadsFolder
		partCount += 1

		local jSkirt = Instance.new("Part")
		jSkirt.Name = "JunctionEmbankment_" .. nodeId
		jSkirt.Shape = Enum.PartType.Cylinder
		jSkirt.Size = Vector3.new(11.0, jRadius * 2, jRadius * 2) -- matches the dynamic junction disc
		jSkirt.CFrame = CFrame.new(node.position + Vector3.new(0, -6.25, 0)) * CFrame.Angles(0, 0, math.rad(90))
		jSkirt.Color = EMBANKMENT_COLOUR
		jSkirt.Material = Enum.Material.Slate
		jSkirt.Anchored = true
		jSkirt.CanCollide = true
		jSkirt.Parent = roadsFolder
		partCount += 1
	end
end

--------------------------------------------------------------------------------
-- 2b. Pedestrian crossings: junction pavement collars + zebra crossings (town junctions & High Street)
--------------------------------------------------------------------------------
do
	local ZEBRA_WHITE = Color3.fromRGB(236, 238, 240)
	local TACTILE = Color3.fromRGB(196, 170, 120)
	local collarCount, zebraCount = 0, 0

	local function flatDir(v: Vector3): Vector3
		local f = Vector3.new(v.X, 0, v.Z)
		return if f.Magnitude > 1e-4 then f.Unit else Vector3.new(0, 0, -1)
	end

	-- Pavement-collar height: match the adjoining sloped road deck (nearest segment plane), not terrain.
	local function collarSurfaceY(px: number, pz: number): number
		local bestD, bestY = math.huge, MapCatalog.GetRoadSurfaceY(px, pz)
		for _, seg in ipairs(MapCatalog.RoadSegments) do
			local a, b = seg.startPos, seg.endPos
			local abx, abz = b.X - a.X, b.Z - a.Z
			local l2 = abx * abx + abz * abz
			local t = if l2 > 1e-6 then math.clamp(((px - a.X) * abx + (pz - a.Z) * abz) / l2, 0, 1) else 0
			local dx, dz = px - (a.X + abx * t), pz - (a.Z + abz * t)
			local d = math.sqrt(dx * dx + dz * dz)
			if d < bestD then
				bestD = d
				bestY = a.Y + (b.Y - a.Y) * t
			end
		end
		return bestY
	end

	-- Pavement collar: ring of paving slabs around the junction disc, only where no road arm passes.
	local function buildCollar(node: any, radius: number)
		local c = node.position
		local rMid = radius + 4.6
		local n = math.max(24, math.floor(2 * math.pi * rMid / 3.2))
		local arcLen = 2 * math.pi * rMid / n * 1.12
		for i = 0, n - 1 do
			local a = (i + 0.5) / n * math.pi * 2
			local dx, dz = math.cos(a), math.sin(a)
			local px, pz = c.X + dx * rMid, c.Z + dz * rMid
			local clear = true
			for _, rr in ipairs({ radius + 0.8, rMid, radius + 8.9 }) do
				for _, da in ipairs({ -0.5, 0, 0.5 }) do
					local aa = a + da / n * math.pi * 2
					if not MapCatalog.IsClearOfRoads(c.X + math.cos(aa) * rr, c.Z + math.sin(aa) * rr, 0.6) then
						clear = false
					end
				end
			end
			if clear then
				local tangent = Vector3.new(-dz, 0, dx)
				local radial = Vector3.new(dx, 0, dz)
				-- Height: match the nearest adjoining pavement / kerb / dropped-kerb top at each slab end,
				-- and tilt the slab along its tangent so it ramps between differing pavement levels.
				local function pavingTopAt(qx: number, qz: number): number?
					local bestD, bestY = math.huge, nil
					for _, q in ipairs(roadsFolder:GetChildren()) do
						if q:IsA("BasePart") then
							local qn = q.Name
							if string.sub(qn, 1, 8) == "Pavement" and string.sub(qn, 1, 14) ~= "PavementPlinth" or string.sub(qn, 1, 4) == "Kerb" or qn == "CrossingDroppedKerb" then
								local lp = q.CFrame:PointToObjectSpace(Vector3.new(qx, q.CFrame.Position.Y, qz))
								local ox = math.max(math.abs(lp.X) - q.Size.X * 0.5, 0)
								local oz = math.max(math.abs(lp.Z) - q.Size.Z * 0.5, 0)
								local dd = math.sqrt(ox * ox + oz * oz)
								if dd < bestD then
									bestD = dd
									local up = q.CFrame.UpVector
									local tc = q.CFrame.Position + up * (q.Size.Y * 0.5)
									bestY = if math.abs(up.Y) > 1e-3 then tc.Y - (up.X * (qx - tc.X) + up.Z * (qz - tc.Z)) / up.Y else tc.Y
								end
							end
						end
					end
					return if bestD < 12 then bestY else nil
				end
				local half = arcLen * 0.5
				local e0 = Vector3.new(px, 0, pz) - tangent * half
				local e1 = Vector3.new(px, 0, pz) + tangent * half
				local t0 = pavingTopAt(e0.X, e0.Z)
				local t1 = pavingTopAt(e1.X, e1.Z)
				local fallback = node.position.Y + 0.28
				local top0 = t0 or t1 or fallback
				local top1 = t1 or t0 or fallback
				local midTop = (top0 + top1) * 0.5
				local tz = tangent * arcLen + Vector3.new(0, top1 - top0, 0)
				tz = tz.Unit
				local up = radial:Cross(tz).Unit
				if up.Y < 0 then
					up = -up
				end
				local cf = CFrame.fromMatrix(Vector3.new(px, midTop - 0.22, pz), radial, up, -tz) 
				-- Keep the slab off the asphalt: push outward if its inner edge overlaps a road arm / disc.
				local push = 0
				for _, q in ipairs(roadsFolder:GetChildren()) do
					if q:IsA("BasePart") and (string.sub(q.Name, 1, 4) == "seg_" or string.sub(q.Name, 1, 9) == "Junction_") then
						if (q.CFrame.Position - cf.Position).Magnitude < 200 then
							local inner = cf.Position - radial * 4.5
							local lp = q.CFrame:PointToObjectSpace(Vector3.new(inner.X, q.CFrame.Position.Y, inner.Z))
							if math.abs(lp.X) < q.Size.X * 0.5 + 0.3 and math.abs(lp.Z) < q.Size.Z * 0.5 + 0.3 then
								push = math.max(push, 0.45)
							end
						end
					end
				end
				if push > 0 then
					cf = cf + radial * push
				end
				addPart(roadsFolder, "JunctionCollar", Vector3.new(9.0, 0.44, arcLen), cf, PAVING_STONE, Enum.Material.Limestone, true)
				collarCount += 1
			end
		end
	end

	-- Zebra crossing across a road: stripes run parallel to traffic, spaced across the carriageway;
	-- dropped-kerb pads on both sides link the pavements.
	local function buildZebra(center: Vector3, dir: Vector3, halfWidth: number)
		local d = flatDir(dir)
		local right = Vector3.new(-d.Z, 0, d.X)
		local y = center.Y
		local pitch = 3.2
		local span = halfWidth * 2 - 1.2
		local count = math.max(2, math.floor(span / pitch))
		local startOff = -(count - 1) * pitch * 0.5
		for i = 0, count - 1 do
			local off = startOff + i * pitch
			local p = Vector3.new(center.X, y + 0.04, center.Z) + right * off
			addPart(roadsFolder, "ZebraStripe", Vector3.new(1.6, 0.04, 7.0), CFrame.lookAt(p, p + d), ZEBRA_WHITE, Enum.Material.SmoothPlastic, false)
		end
		for _, side in ipairs({ -1, 1 }) do
			local p = Vector3.new(center.X, y + 0.15, center.Z) + right * (side * (halfWidth + 0.6))
			addPart(roadsFolder, "CrossingDroppedKerb", Vector3.new(1.3, 0.3, 7.4), CFrame.lookAt(p, p + d), TACTILE, Enum.Material.Concrete, true)
		end
		zebraCount += 1
	end

	local function isTownSeg(seg: any): boolean
		local mid = (seg.startPos + seg.endPos) * 0.5
		return isTownPaving(mid, seg.roadType)
	end

	local function segHeightAt(seg: any, x: number, z: number): number
		local a, b = seg.startPos, seg.endPos
		local abx, abz = b.X - a.X, b.Z - a.Z
		local l2 = abx * abx + abz * abz
		local t = if l2 > 1e-6 then math.clamp(((x - a.X) * abx + (z - a.Z) * abz) / l2, 0, 1) else 0
		return a.Y + (b.Y - a.Y) * t
	end

	-- Junction crossings + collars
	for _, nodeId in ipairs(MapCatalog.RoadNodeOrder) do
		local node = MapCatalog.RoadNodes[nodeId]
		if node.isJunction then
			local arms: { any } = {}
			local town = false
			for _, seg in ipairs(MapCatalog.RoadSegments) do
				if seg.from == nodeId or seg.to == nodeId then
					table.insert(arms, seg)
					if isTownSeg(seg) then
						town = true
					end
				end
			end
			if town then
				local radius = MapCatalog.GetJunctionDiscRadius(nodeId)
				buildCollar(node, radius)
				for _, seg in ipairs(arms) do
					local other = if seg.from == nodeId then seg.endPos else seg.startPos
					local out = flatDir(other - node.position)
					local dist = radius + 5.0
					local cx = node.position.X + out.X * dist
					local cz = node.position.Z + out.Z * dist
					buildZebra(Vector3.new(cx, segHeightAt(seg, cx, cz), cz), out, seg.halfWidth)
				end
			end
		end
	end

	-- Mid-block crossings on High Street: near the Starter House (intro shot 4) and north of Market Ave
	for _, target in ipairs({ Vector3.new(0, 0, 76), Vector3.new(0, 0, -70) }) do
		local best: any = nil
		local bestD = math.huge
		local bestT = 0
		for _, seg in ipairs(MapCatalog.RoadSegments) do
			if seg.streetName == "High Street" then
				local a, b = seg.startPos, seg.endPos
				local abx, abz = b.X - a.X, b.Z - a.Z
				local l2 = abx * abx + abz * abz
				local t = if l2 > 1e-6 then math.clamp(((target.X - a.X) * abx + (target.Z - a.Z) * abz) / l2, 0, 1) else 0
				local dx, dz = target.X - (a.X + abx * t), target.Z - (a.Z + abz * t)
				local dd = dx * dx + dz * dz
				if dd < bestD then
					bestD, best, bestT = dd, seg, t
				end
			end
		end
		if best then
			local a, b = best.startPos, best.endPos
			buildZebra(a:Lerp(b, bestT), b - a, best.halfWidth)
		end
	end

	print(string.format("[Trades] Crossings: %d zebra crossings, %d junction collar slabs.", zebraCount, collarCount))
end

setLoad(58, "Building Mediterranean Town")
task.wait()

--------------------------------------------------------------------------------
-- 3. Auto & Collision Repair Bays (3 Drive-In Mechanic Garages with Air Carving)
--------------------------------------------------------------------------------

local function buildRepairBay(name: string, x: number, z: number, yawDeg: number)
	local padW, padD = 48, 44
	local minY, maxY = getFootprintHeights(x, z, padW, padD, yawDeg)
	local roadDist, _, roadY = MapCatalog.GetNearestRoadInfo(x, z)
	local floorY = maxY + 0.6
	if roadDist < 58 and math.abs(roadY - maxY) < 3.5 then
		floorY = math.max(roadY, maxY + 0.4)
	end

	local cf = CFrame.new(x, floorY, z) * CFrame.Angles(0, math.rad(yawDeg), 0)
	local model = Instance.new("Model")
	model.Name = name
	model.Parent = repairFolder

	-- (Bay terrain Air carve now runs BEFORE Pass A's final road Air carve; see section 1c.)

	-- Solid concrete apron & deep foundation plinth down to minY - 10
	addFoundationPlinth(model, "Pad", x, z, padW, padD, yawDeg, floorY, minY, Color3.fromRGB(118, 122, 128), Enum.Material.Concrete)

	-- Yellow/black hazard bay floor border flush on pad
	addPart(model, "BayStripe", Vector3.new(22, 0.12, 24), cf * CFrame.new(0, 0.06, 0), Color3.fromRGB(238, 186, 44), Enum.Material.SmoothPlastic, false)
	addPart(model, "BayInner", Vector3.new(19, 0.14, 21), cf * CFrame.new(0, 0.07, 0), Color3.fromRGB(64, 68, 74), Enum.Material.Concrete, false)

	-- Open drive-in canopy pillars + roof + rear workshop wall (all CanCollide = true)
	for _, sx in ipairs({ -16, 16 }) do
		for _, sz in ipairs({ -12, 12 }) do
			addPart(model, "Pillar", Vector3.new(2, 16, 2), cf * CFrame.new(sx, 8.0, sz), Color3.fromRGB(54, 60, 70), Enum.Material.Metal, true)
		end
	end
	addPart(model, "CanopyRoof", Vector3.new(38, 2.2, 30), cf * CFrame.new(0, 17.0, 0), Color3.fromRGB(42, 48, 58), Enum.Material.Metal, true)
	addPart(model, "BackWall", Vector3.new(34, 16, 2), cf * CFrame.new(0, 8.0, -13), Color3.fromRGB(88, 94, 102), Enum.Material.Concrete, true)

	-- Glowing teal iOS-accent fascia sign
	local signPart = addPart(model, "SignFascia", Vector3.new(30, 3.6, 0.8), cf * CFrame.new(0, 17.0, 15.2), Color3.fromRGB(18, 24, 34), Enum.Material.SmoothPlastic, true)
	addPart(model, "NeonTrim", Vector3.new(30, 0.45, 0.9), cf * CFrame.new(0, 15.2, 15.25), Color3.fromRGB(56, 206, 206), Enum.Material.Neon, false)

	local sg = Instance.new("SurfaceGui")
	sg.Face = Enum.NormalId.Front
	sg.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	sg.PixelsPerStud = 28
	sg.Parent = signPart
	local lbl = Instance.new("TextLabel")
	lbl.Size = UDim2.fromScale(1, 1)
	lbl.BackgroundTransparency = 1
	lbl.Font = Enum.Font.GothamBold
	lbl.Text = BrandConfig.GameName .. " AUTO & COLLISION REPAIR  [H]"
	if BrandConfig.NormalizeAssetId(BrandConfig.LogoWhiteId) ~= "" then
		lbl.Size = UDim2.fromScale(0.74, 1)
		lbl.Position = UDim2.fromScale(0.26, 0)
		local logoGui = BrandConfig.ApplyLogoSurface(signPart, Enum.NormalId.Front, "white")
		local logoFrame = logoGui:FindFirstChild("BrandLogo") :: Frame?
		if logoFrame then
			logoFrame.AnchorPoint = Vector2.new(0, 0.5)
			logoFrame.Position = UDim2.fromScale(0.03, 0.5)
			logoFrame.Size = UDim2.fromScale(0.21, 0.7)
		end
	end
	lbl.TextColor3 = Color3.fromRGB(238, 248, 252)
	lbl.TextScaled = true
	lbl.Parent = sg
end

buildRepairBay("TradesAutoRepairMain", 295, 361, 0) -- shifted +6 Z off widened pavement
buildRepairBay("SycamoreCanyonAutoWorks", -812, 25, 90) -- shifted +13 X off widened road
buildRepairBay("EastbrookTruckStopAutoBay", 1560, 208, -90) -- shifted +13 Z off widened road

--------------------------------------------------------------------------------
-- 4. Warm Rural Mediterranean Town Centre, Villas, Civic HQ, Substation & Farms (Light & Fast)
--------------------------------------------------------------------------------

local STUCCO_PALETTE = {
	Color3.fromRGB(238, 228, 210), -- warm cream stucco
	Color3.fromRGB(232, 212, 184), -- sun-washed sand
	Color3.fromRGB(228, 198, 158), -- pale ochre
	Color3.fromRGB(226, 196, 178), -- soft terracotta-blush
	Color3.fromRGB(240, 236, 226), -- whitewashed limestone
}

local TERRACOTTA_ROOFS = {
	Color3.fromRGB(176, 86, 56), -- classic clay terracotta
	Color3.fromRGB(156, 74, 48), -- sun-baked tile
	Color3.fromRGB(186, 98, 64), -- warm sienna tile
}

local SHUTTER_PALETTE = {
	Color3.fromRGB(78, 56, 42), -- dark Mediterranean timber
	Color3.fromRGB(68, 92, 74), -- muted olive shutter
	Color3.fromRGB(62, 82, 102), -- coastal slate-blue shutter
}

local BARN_PALETTE = {
	Color3.fromRGB(188, 156, 124), -- warm stone/plaster barn
	Color3.fromRGB(152, 82, 58), -- rustic terracotta timber
	Color3.fromRGB(214, 196, 168), -- weathered limestone
}

local function clearOfRoadsAndBays(x: number, z: number, minClearance: number): boolean
	if not MapCatalog.IsClearOfRoads(x, z, minClearance) then
		return false
	end
	for _, bay in ipairs(MapCatalog.GetRepairBays()) do
		if math.abs(x - bay.position.X) < 46 and math.abs(z - bay.position.Z) < 46 then
			return false
		end
	end
	-- Keep Trades Creek channel open
	local creekZ = 560 + math.sin(x * 0.0032) * 140 + math.cos(x * 0.0017) * 70
	if math.abs(z - creekZ) < 44 then
		return false
	end
	return true
end

--- Helper to build a clean low-pitched terracotta gable roof (2 solid CanCollide = true WedgeParts)
local function addTerracottaRoof(parent: Instance, cf: CFrame, w: number, d: number, topY: number, pitchH: number, roofCol: Color3)
	local wL = Instance.new("WedgePart")
	wL.Name = "TerracottaRoofL"
	wL.Size = Vector3.new(d + 3.2, pitchH, w * 0.5 + 1.8)
	wL.CFrame = cf * CFrame.new(-w * 0.25 - 0.35, topY + pitchH * 0.5, 0) * CFrame.Angles(0, math.rad(90), 0)
	wL.Color = roofCol
	wL.Material = Enum.Material.Slate
	wL.Anchored = true
	wL.CanCollide = true
	wL.Parent = parent
	partCount += 1

	local wR = Instance.new("WedgePart")
	wR.Name = "TerracottaRoofR"
	wR.Size = Vector3.new(d + 3.2, pitchH, w * 0.5 + 1.8)
	wR.CFrame = cf * CFrame.new(w * 0.25 + 0.35, topY + pitchH * 0.5, 0) * CFrame.Angles(0, math.rad(-90), 0)
	wR.Color = roofCol
	wR.Material = Enum.Material.Slate
	wR.Anchored = true
	wR.CanCollide = true
	wR.Parent = parent
	partCount += 1
end

--- Handsome 3-storey Mediterranean Stone Civic Hall / Trades Engineering HQ Depot
local function buildTradesCivicHQ(x: number, z: number)
	local w, d, h = 48, 38, 32 -- 3 clean storeys (no heavy skyscraper!)
	local minY, maxY = getFootprintHeights(x, z, w + 8, d + 8, 0)
	local floorY = maxY + 0.6
	local cf = CFrame.new(x, floorY, z)
	local roofCol = TERRACOTTA_ROOFS[1]

	addFoundationPlinth(buildingsFolder, "TradesHQPlinth", x, z, w + 8, d + 8, 0, floorY, minY, Color3.fromRGB(168, 158, 142), Enum.Material.Limestone)
	-- Limestone ground-floor colonnade base + warm cream stucco upper storeys
	addPart(buildingsFolder, "TradesHQBase", Vector3.new(w + 2, 11, d + 2), cf * CFrame.new(0, 5.5, 0), Color3.fromRGB(208, 196, 176), Enum.Material.Limestone, true)
	addPart(buildingsFolder, "TradesHQBody", Vector3.new(w, h - 10, d), cf * CFrame.new(0, 11 + (h - 10) * 0.5, 0), Color3.fromRGB(238, 228, 208), Enum.Material.SmoothPlastic, true)
	addPart(buildingsFolder, "TradesHQCornice", Vector3.new(w + 2.4, 1.4, d + 2.4), cf * CFrame.new(0, h + 0.7, 0), Color3.fromRGB(196, 184, 164), Enum.Material.Concrete, true)
	addTerracottaRoof(buildingsFolder, cf, w, d, h + 1.4, 7.5, roofCol)

	-- Clean TRADES Engineering HQ entrance signage on front & back facades
	local entranceF = addPart(
		landmarksFolder,
		"TradesHQEntranceSign",
		Vector3.new(26, 4.4, 0.7),
		cf * CFrame.new(0, 13.0, d * 0.5 + 0.6),
		Color3.fromRGB(18, 22, 30),
		Enum.Material.SmoothPlastic,
		true
	)
	BrandConfig.ApplyLogoSurface(entranceF, Enum.NormalId.Back, "white", "ENGINEERING HQ")

	local entranceB = addPart(
		landmarksFolder,
		"TradesHQNorthSign",
		Vector3.new(26, 4.4, 0.7),
		cf * CFrame.new(0, 13.0, -(d * 0.5 + 0.6)),
		Color3.fromRGB(18, 22, 30),
		Enum.Material.SmoothPlastic,
		true
	)
	BrandConfig.ApplyLogoSurface(entranceB, Enum.NormalId.Front, "white", "ENGINEERING HQ")
end

--- 2-3 storey Mediterranean Townhouse / Village Shop (lightweight, warm stucco + terracotta roof)
local function buildMediterraneanTownhouse(x: number, z: number, w: number, d: number, storeys: number, yawDeg: number)
	local h = storeys * 10.5 -- 1-3 storeys (10.5 to 31.5 studs)
	local minY, maxY = getFootprintHeights(x, z, w + 4, d + 4, yawDeg)
	local floorY = maxY + 0.6
	local cf = CFrame.new(x, floorY, z) * CFrame.Angles(0, math.rad(yawDeg), 0)
	local wallCol = pick(STUCCO_PALETTE)
	local roofCol = pick(TERRACOTTA_ROOFS)
	local shutterCol = pick(SHUTTER_PALETTE)

	addFoundationPlinth(buildingsFolder, "TownhouseFoundation", x, z, w + 4, d + 4, yawDeg, floorY, minY, Color3.fromRGB(162, 154, 140), Enum.Material.Concrete)
	addPart(buildingsFolder, "TownhouseBody", Vector3.new(w, h, d), cf * CFrame.new(0, h * 0.5, 0), wallCol, Enum.Material.SmoothPlastic, true)
	addTerracottaRoof(buildingsFolder, cf, w, d, h, 4.8, roofCol)

	-- Simple warm timber balcony / awning & dark timber door (low part count!)
	addPart(buildingsFolder, "TimberAwning", Vector3.new(w * 0.72, 0.9, 3.6), cf * CFrame.new(0, 9.6, d * 0.5 + 1.6), shutterCol, Enum.Material.Wood, false)
	addPart(buildingsFolder, "ShopDoor", Vector3.new(4.4, 7.6, 0.5), cf * CFrame.new(0, 3.8, d * 0.5 + 0.15), Color3.fromRGB(88, 58, 40), Enum.Material.Wood, false)
end

-- Shared 2D (X/Z) oriented-footprint registry: every placed building / pad / landmark footprint is
-- recorded here so later placements (UK terrace rows, villas, barns) can never overlap an earlier one.
type FootprintBox = { x: number, z: number, ax: number, az: number, bx: number, bz: number, hx: number, hz: number }
local buildingFootprints: { FootprintBox } = {}

local function flatAxis(vx: number, vz: number): (number, number)
	local m = math.sqrt(vx * vx + vz * vz)
	if m < 1e-4 then
		return 1, 0
	end
	return vx / m, vz / m
end

local function footprintFromCF(cf: CFrame, sizeX: number, sizeZ: number): FootprintBox
	local ax, az = flatAxis(cf.RightVector.X, cf.RightVector.Z)
	local bx, bz = flatAxis(cf.LookVector.X, cf.LookVector.Z)
	return { x = cf.Position.X, z = cf.Position.Z, ax = ax, az = az, bx = bx, bz = bz, hx = sizeX * 0.5, hz = sizeZ * 0.5 }
end

local function footprintFromYaw(x: number, z: number, yawDeg: number, sizeX: number, sizeZ: number): FootprintBox
	return footprintFromCF(CFrame.new(x, 0, z) * CFrame.Angles(0, math.rad(yawDeg), 0), sizeX, sizeZ)
end

local function footprintsOverlap(a: FootprintBox, b: FootprintBox): boolean
	local dx, dz = b.x - a.x, b.z - a.z
	local axes = { { a.ax, a.az }, { a.bx, a.bz }, { b.ax, b.az }, { b.bx, b.bz } }
	for _, axis in ipairs(axes) do
		local ux, uz = axis[1], axis[2]
		local dist = math.abs(dx * ux + dz * uz)
		local ra = a.hx * math.abs(a.ax * ux + a.az * uz) + a.hz * math.abs(a.bx * ux + a.bz * uz)
		local rb = b.hx * math.abs(b.ax * ux + b.az * uz) + b.hz * math.abs(b.bx * ux + b.bz * uz)
		if dist >= ra + rb - 0.05 then
			return false
		end
	end
	return true
end

local function hitsRegisteredFootprint(box: FootprintBox): boolean
	local reach = math.sqrt(box.hx * box.hx + box.hz * box.hz)
	for _, f in ipairs(buildingFootprints) do
		local limit = reach + math.sqrt(f.hx * f.hx + f.hz * f.hz)
		local ddx, ddz = f.x - box.x, f.z - box.z
		if ddx * ddx + ddz * ddz < limit * limit and footprintsOverlap(box, f) then
			return true
		end
	end
	return false
end

local function registerFootprint(box: FootprintBox)
	table.insert(buildingFootprints, box)
end

local function registerExistingStructures()
	for _, folder in ipairs({ buildingsFolder, landmarksFolder, repairFolder }) do
		for _, d in ipairs(folder:GetDescendants()) do
			if d:IsA("BasePart") and d.Name ~= "StarterHouseZone" then
				-- Wedge roofs store their local X along depth; Size.X/Size.Z still bound the part in its own axes.
				registerFootprint(footprintFromCF(d.CFrame, d.Size.X, d.Size.Z))
			end
		end
	end
end

--- 1-2 storey Sunlit Mediterranean Hillside Villa (stucco walls, terracotta roof, timber shutters)
local function buildMediterraneanVilla(x: number, z: number, yawDeg: number)
	local w = randRange(24, 34)
	local d = randRange(20, 28)
	-- Never overlap a UK terrace row / earlier structure (full villa pad footprint + 8-stud margin)
	if hitsRegisteredFootprint(footprintFromYaw(x, z, yawDeg, w + 10 + 16, d + 12 + 16)) then
		return
	end
	registerFootprint(footprintFromYaw(x, z, yawDeg, w + 10, d + 12))
	local storeys = if rand() < 0.55 then 1 else 2
	local h = if storeys == 1 then randRange(11, 13.5) else randRange(19, 23)
	local minY, maxY = getFootprintHeights(x, z, w + 10, d + 12, yawDeg)
	local floorY = maxY + 0.6
	local cf = CFrame.new(x, floorY, z) * CFrame.Angles(0, math.rad(yawDeg), 0)
	local wallCol = pick(STUCCO_PALETTE)
	local roofCol = pick(TERRACOTTA_ROOFS)
	local shutterCol = pick(SHUTTER_PALETTE)

	addFoundationPlinth(buildingsFolder, "VillaPad", x, z, w + 10, d + 12, yawDeg, floorY, minY, Color3.fromRGB(168, 160, 146), Enum.Material.Concrete)
	addPart(buildingsFolder, "VillaBody", Vector3.new(w, h, d), cf * CFrame.new(0, h * 0.5, 0), wallCol, Enum.Material.SmoothPlastic, true)
	addTerracottaRoof(buildingsFolder, cf, w, d, h, 4.6, roofCol)
	addPart(buildingsFolder, "VillaDoor", Vector3.new(4.0, 7.4, 0.5), cf * CFrame.new(0, 3.7, d * 0.5 + 0.15), shutterCol, Enum.Material.Wood, false)
end

local function buildTimberBarn(x: number, z: number, yawDeg: number)
	local w = randRange(30, 40)
	local d = randRange(24, 34)
	if hitsRegisteredFootprint(footprintFromYaw(x, z, yawDeg, w + 10 + 16, d + 10 + 16)) then
		return
	end
	registerFootprint(footprintFromYaw(x, z, yawDeg, w + 10, d + 10))
	local h = randRange(14, 18)
	local minY, maxY = getFootprintHeights(x, z, w + 10, d + 10, yawDeg)
	local floorY = maxY + 0.6
	local cf = CFrame.new(x, floorY, z) * CFrame.Angles(0, math.rad(yawDeg), 0)
	local wallCol = pick(BARN_PALETTE)

	addFoundationPlinth(buildingsFolder, "BarnPad", x, z, w + 10, d + 10, yawDeg, floorY, minY, Color3.fromRGB(138, 130, 118), Enum.Material.Concrete)
	addPart(buildingsFolder, "BarnBody", Vector3.new(w, h, d), cf * CFrame.new(0, h * 0.5, 0), wallCol, Enum.Material.WoodPlanks, true)
	addPart(buildingsFolder, "BarnDoor", Vector3.new(10, 10.5, 0.6), cf * CFrame.new(0, 5.25, d * 0.5 + 0.2), Color3.fromRGB(92, 62, 42), Enum.Material.Wood, false)
	addTerracottaRoof(buildingsFolder, cf, w, d, h, 6.2, pick(TERRACOTTA_ROOFS))
end

--------------------------------------------------------------------------------
-- Starter House / Rented Flat (near High Street, interior SpawnLocation + StarterHouseZone)
--------------------------------------------------------------------------------
local STARTER_HOUSE_X = -46
local STARTER_HOUSE_Z = 54
local starterHouseFloorY = MapCatalog.GetRoadSurfaceY(-20, STARTER_HOUSE_Z) + 0.25

local function buildStarterHouse(x: number, z: number)
	local w = 28 -- X width (front wall faces +X toward High Street at x + 14 = -32)
	local d = 24 -- Z depth
	local h = 12.5
	local minY, maxY = getFootprintHeights(x, z, w + 8, d + 8, 0)
	local roadY = MapCatalog.GetRoadSurfaceY(-20, z)
	local floorY = math.max(maxY + 0.4, roadY + 0.25)
	starterHouseFloorY = floorY

	local houseModel = Instance.new("Model")
	houseModel.Name = "StarterHouse"
	houseModel.Parent = buildingsFolder

	local cf = CFrame.new(x, floorY, z)
	local brickCol = Color3.fromRGB(168, 96, 74)
	local plasterCol = Color3.fromRGB(238, 232, 218)
	local floorWood = Color3.fromRGB(132, 94, 62)
	local trimCol = Color3.fromRGB(242, 240, 234)
	local slateRoof = Color3.fromRGB(64, 70, 80)

	local function hPart(name: string, size: Vector3, localCF: CFrame, col: Color3, mat: Enum.Material, collide: boolean, matClass: string?, transp: number?): Part
		local p = addPart(houseModel, name, size, cf * localCF, col, mat, collide, transp)
		p:SetAttribute("EntityType", "Building")
		p:SetAttribute("MaterialClass", matClass or "Brick")
		p:SetAttribute("SolidCollision", collide)
		return p
	end

	-- Solid foundation plinth & hardwood interior floor
	addFoundationPlinth(houseModel, "StarterHousePad", x, z, w + 6, d + 6, 0, floorY, minY, Color3.fromRGB(154, 150, 144), Enum.Material.Concrete)
	hPart("InteriorFloor", Vector3.new(w - 1.2, 0.8, d - 1.2), CFrame.new(0, -0.2, 0), floorWood, Enum.Material.WoodPlanks, true, "Wood")
	-- Flat front paved driveway/walkway connecting front doorway (+X) smoothly to High Street pavement
	-- Apron runs from the front wall (x + 14) to 0.15 studs short of the outer edge of the widened
	-- High Street pavement, so it never overlaps the pavement (no Z-fighting). Top sits 0.1 above
	-- floorY; kept slightly below the pavement top.
	-- Fixed geometry: front wall face at x + 14 = -32; widened High Street PavementR outer edge is
	-- x = -26.96 beside the house. Apron spans x -32.5 .. -27.15 (0.19 gap to the pavement, no overlap).
	hPart("FrontApron", Vector3.new(5.35, 0.7, 12), CFrame.new(w * 0.5 + 2.175, -0.25, 0), Color3.fromRGB(172, 168, 160), Enum.Material.Concrete, true, "Concrete")

	-- Exterior walls (Back -X, North -Z, South +Z, Front +X with wide walk-through doorway)
	hPart("BackWall", Vector3.new(1.2, h, d), CFrame.new(-w * 0.5 + 0.6, h * 0.5, 0), brickCol, Enum.Material.Brick, true, "Brick")
	hPart("NorthWall", Vector3.new(w, h, 1.2), CFrame.new(0, h * 0.5, -d * 0.5 + 0.6), brickCol, Enum.Material.Brick, true, "Brick")
	hPart("SouthWall", Vector3.new(w, h, 1.2), CFrame.new(0, h * 0.5, d * 0.5 - 0.6), brickCol, Enum.Material.Brick, true, "Brick")
	-- Front wall split around a 6-stud wide, 8.8-stud tall walk-through doorway at Z = 0
	hPart("FrontWallLeft", Vector3.new(1.2, h, 9.0), CFrame.new(w * 0.5 - 0.6, h * 0.5, -7.5), brickCol, Enum.Material.Brick, true, "Brick")
	hPart("FrontWallRight", Vector3.new(1.2, h, 9.0), CFrame.new(w * 0.5 - 0.6, h * 0.5, 7.5), brickCol, Enum.Material.Brick, true, "Brick")
	hPart("FrontDoorHeader", Vector3.new(1.2, h - 8.8, 6.0), CFrame.new(w * 0.5 - 0.6, 8.8 + (h - 8.8) * 0.5, 0), brickCol, Enum.Material.Brick, true, "Brick")
	-- Crisp white UK door frame & open door leaf swung inward (non-colliding walk-through)
	hPart("DoorFrameTop", Vector3.new(1.4, 0.45, 6.4), CFrame.new(w * 0.5 - 0.6, 8.85, 0), trimCol, Enum.Material.Wood, false, "Wood")
	hPart("OpenDoorLeaf", Vector3.new(0.35, 8.4, 5.2), CFrame.new(w * 0.5 - 3.6, 4.2, -3.1) * CFrame.Angles(0, math.rad(72), 0), Color3.fromRGB(42, 68, 96), Enum.Material.Wood, false, "Wood")
	-- Front windows (subtle tinted glass)
	hPart("FrontWindowL", Vector3.new(0.3, 4.2, 4.8), CFrame.new(w * 0.5 + 0.05, 6.2, -7.5), Color3.fromRGB(160, 195, 220), Enum.Material.Glass, false, "Glass", 0.45)
	hPart("FrontWindowR", Vector3.new(0.3, 4.2, 4.8), CFrame.new(w * 0.5 + 0.05, 6.2, 7.5), Color3.fromRGB(160, 195, 220), Enum.Material.Glass, false, "Glass", 0.45)

	-- Ceiling + UK Pitched Slate Roof + Chimney
	local ceiling = hPart("Ceiling", Vector3.new(w - 0.4, 0.7, d - 0.4), CFrame.new(0, h, 0), plasterCol, Enum.Material.SmoothPlastic, true, "Concrete")
	addTerracottaRoof(houseModel, cf, w, d, h + 0.35, 5.2, slateRoof)
	hPart("Chimney", Vector3.new(2.8, 6.5, 2.8), CFrame.new(-6, h + 4.8, -6), brickCol, Enum.Material.Brick, true, "Brick")

	-- Warm interior lighting
	local lamp = Instance.new("PointLight")
	lamp.Name = "StarterHouseLight"
	lamp.Color = Color3.fromRGB(255, 228, 184)
	lamp.Brightness = 1.65
	lamp.Range = 36
	lamp.Shadows = false
	lamp.Parent = ceiling

	-- Furnished Interior: Bed (back-left corner)
	hPart("BedFrame", Vector3.new(7.4, 1.4, 5.2), CFrame.new(-8.5, 0.7, -7.5), Color3.fromRGB(98, 68, 46), Enum.Material.Wood, true, "Wood")
	hPart("BedMattress", Vector3.new(7.0, 1.0, 4.8), CFrame.new(-8.5, 1.85, -7.5), Color3.fromRGB(235, 238, 242), Enum.Material.Fabric, true, "Wood")
	hPart("BedDuvet", Vector3.new(4.8, 1.05, 4.85), CFrame.new(-7.4, 1.9, -7.5), Color3.fromRGB(64, 92, 124), Enum.Material.Fabric, false, "Wood")
	hPart("BedPillow", Vector3.new(1.5, 0.65, 3.6), CFrame.new(-11.0, 2.55, -7.5), Color3.fromRGB(248, 248, 250), Enum.Material.Fabric, false, "Wood")

	-- Desk / Apprentice Workbench (back-right) with Dave's Engineering Welcome Leaflet
	hPart("DeskTop", Vector3.new(4.2, 0.4, 8.2), CFrame.new(-10.2, 3.2, 5.5), Color3.fromRGB(118, 84, 54), Enum.Material.Wood, true, "Wood")
	hPart("DeskLegA", Vector3.new(3.8, 3.0, 0.4), CFrame.new(-10.2, 1.5, 1.7), Color3.fromRGB(48, 52, 58), Enum.Material.Metal, true, "Metal")
	hPart("DeskLegB", Vector3.new(3.8, 3.0, 0.4), CFrame.new(-10.2, 1.5, 9.3), Color3.fromRGB(48, 52, 58), Enum.Material.Metal, true, "Metal")
	local leaflet = hPart("StarterLeaflet", Vector3.new(1.8, 0.08, 2.4), CFrame.new(-9.8, 3.45, 5.5) * CFrame.Angles(0, math.rad(8), 0), Color3.fromRGB(246, 244, 236), Enum.Material.SmoothPlastic, false, "Wood")
	local lGui = Instance.new("SurfaceGui")
	lGui.Face = Enum.NormalId.Top
	lGui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	lGui.PixelsPerStud = 40
	lGui.Parent = leaflet
	local lTxt = Instance.new("TextLabel")
	lTxt.Size = UDim2.fromScale(1, 1)
	lTxt.BackgroundTransparency = 1
	lTxt.Font = Enum.Font.GothamBold
	lTxt.TextSize = 11
	lTxt.TextColor3 = Color3.fromRGB(24, 30, 42)
	lTxt.TextWrapped = true
	lTxt.Text = "DAVE'S ENGINEERING\nApprentice Pack\nPress [P] Phone"
	lTxt.Parent = lGui

	-- Kitchen Counter & Kettle (south wall)
	hPart("KitchenCounter", Vector3.new(9.5, 3.4, 3.2), CFrame.new(1.5, 1.7, 9.6), Color3.fromRGB(224, 224, 222), Enum.Material.SmoothPlastic, true, "Wood")
	hPart("KitchenWorktop", Vector3.new(9.7, 0.35, 3.4), CFrame.new(1.5, 3.55, 9.6), Color3.fromRGB(78, 82, 88), Enum.Material.Slate, true, "Concrete")
	hPart("KettleProp", Vector3.new(0.9, 1.2, 0.9), CFrame.new(3.6, 4.3, 9.6), Color3.fromRGB(210, 214, 220), Enum.Material.Metal, false, "Metal")

	-- Wall Consumer Unit Prop (north wall near doorway)
	hPart("WallConsumerUnit", Vector3.new(2.2, 1.6, 0.65), CFrame.new(6.0, 6.2, -10.8), Color3.fromRGB(234, 236, 240), Enum.Material.Metal, true, "Metal")
	hPart("BreakerStrip", Vector3.new(1.6, 0.45, 0.2), CFrame.new(6.0, 6.2, -10.45), Color3.fromRGB(40, 46, 56), Enum.Material.SmoothPlastic, false, "Metal")

	-- Invisible non-colliding StarterHouseZone for MusicController indoor muffle
	local zone = Instance.new("Part")
	zone.Name = "StarterHouseZone"
	zone.Size = Vector3.new(w - 1.2, h, d - 1.2)
	zone.CFrame = cf * CFrame.new(0, h * 0.5, 0)
	zone.Anchored = true
	zone.CanCollide = false
	zone.CanQuery = false
	zone.CanTouch = false
	zone.Transparency = 1
	zone.Parent = landmarksFolder
end

--------------------------------------------------------------------------------
-- Cohesive UK Terraced / Semi-Detached Residential Row Builder
--------------------------------------------------------------------------------
local UK_BRICK_PALETTE = {
	Color3.fromRGB(168, 96, 76),
	Color3.fromRGB(184, 114, 88),
	Color3.fromRGB(224, 214, 196), -- warm cream render
	Color3.fromRGB(198, 178, 148), -- Cotswold stone
	Color3.fromRGB(154, 88, 72),
}
local UK_ROOF_PALETTE = {
	Color3.fromRGB(66, 72, 82),   -- Welsh slate
	Color3.fromRGB(132, 74, 58),  -- clay tile
	Color3.fromRGB(82, 86, 94),   -- dark grey slate
}
local UK_DOOR_PALETTE = {
	Color3.fromRGB(36, 64, 92),
	Color3.fromRGB(128, 42, 42),
	Color3.fromRGB(42, 84, 60),
	Color3.fromRGB(46, 48, 54),
}

local function buildUKTerraceRow(startX: number, startZ: number, units: number, yawDeg: number)
	local unitW = 20
	local unitD = 18
	local wallCol = pick(UK_BRICK_PALETTE)
	local roofCol = pick(UK_ROOF_PALETTE)
	local rad = math.rad(yawDeg)
	local rightX, rightZ = math.cos(rad), -math.sin(rad)

	-- Full unit footprint incl. foundation pad, porch hood & front garden wall (local +Z = front)
	local function terraceUnitFootprint(ux: number, uz: number, margin: number): FootprintBox
		local frontExtent = math.max(unitD * 0.5 + 3, unitD * 0.5 + 4.4 + 0.45) -- pad front vs garden wall front
		local backExtent = unitD * 0.5 + 3
		local halfDepth = (frontExtent + backExtent) * 0.5
		local shift = (frontExtent - backExtent) * 0.5
		local cf = CFrame.new(ux, 0, uz) * CFrame.Angles(0, math.rad(yawDeg), 0) * CFrame.new(0, 0, shift)
		return footprintFromCF(cf, unitW + 3 + margin * 2, halfDepth * 2 + margin * 2)
	end

	-- Validate every unit in the row is strictly clear of roads, bays, Starter House & job panels
	for i = 0, units - 1 do
		local ux = startX + rightX * (i * (unitW + 0.4))
		local uz = startZ + rightZ * (i * (unitW + 0.4))
		if not clearOfRoadsAndBays(ux, uz, 26) then
			return
		end
		if (ux - STARTER_HOUSE_X) ^ 2 + (uz - STARTER_HOUSE_Z) ^ 2 < 65 ^ 2 then
			return
		end
		if (ux - 85) ^ 2 + (uz + 140) ^ 2 < 65 ^ 2 then
			return
		end
		if (ux - 28) ^ 2 + (uz - 88) ^ 2 < 26 ^ 2 or (ux + 82) ^ 2 + (uz + 28) ^ 2 < 26 ^ 2 then
			return
		end
	end
	-- Reject the whole row if ANY unit's full footprint (+8-stud margin) overlaps an existing
	-- building, villa, townhouse, landmark, repair bay, starter house, foundation or earlier terrace row.
	for i = 0, units - 1 do
		local ux = startX + rightX * (i * (unitW + 0.4))
		local uz = startZ + rightZ * (i * (unitW + 0.4))
		if hitsRegisteredFootprint(terraceUnitFootprint(ux, uz, 8)) then
			return
		end
	end

	for i = 0, units - 1 do
		local ux = startX + rightX * (i * (unitW + 0.4))
		local uz = startZ + rightZ * (i * (unitW + 0.4))
		local minY, maxY = getFootprintHeights(ux, uz, unitW + 4, unitD + 8, yawDeg)
		local floorY = maxY + 0.55
		local h = 19.5 -- classic 2-storey UK terrace
		local cf = CFrame.new(ux, floorY, uz) * CFrame.Angles(0, rad, 0)
		local doorCol = pick(UK_DOOR_PALETTE)

		addFoundationPlinth(buildingsFolder, "TerracePad", ux, uz, unitW + 3, unitD + 6, yawDeg, floorY, minY, Color3.fromRGB(156, 152, 144), Enum.Material.Concrete)
		addPart(buildingsFolder, "TerraceBody", Vector3.new(unitW, h, unitD), cf * CFrame.new(0, h * 0.5, 0), wallCol, Enum.Material.Brick, true)
		addTerracottaRoof(buildingsFolder, cf, unitW, unitD, h, 4.4, roofCol)
		-- Chimney stack
		addPart(buildingsFolder, "TerraceChimney", Vector3.new(2.4, 5.2, 2.4), cf * CFrame.new(unitW * 0.25, h + 3.6, -2.0), wallCol, Enum.Material.Brick, true)
		-- Front door + white frame + porch hood
		addPart(buildingsFolder, "TerraceDoor", Vector3.new(3.6, 7.2, 0.45), cf * CFrame.new(-4.2, 3.6, unitD * 0.5 + 0.15), doorCol, Enum.Material.Wood, false)
		addPart(buildingsFolder, "TerracePorch", Vector3.new(4.8, 0.55, 2.2), cf * CFrame.new(-4.2, 7.5, unitD * 0.5 + 1.0), Color3.fromRGB(238, 236, 230), Enum.Material.Wood, false)
		-- Framed ground & upper windows
		for _, wx in ipairs({ 3.8 }) do
			addPart(buildingsFolder, "WinG", Vector3.new(4.4, 4.0, 0.35), cf * CFrame.new(wx, 5.0, unitD * 0.5 + 0.12), Color3.fromRGB(155, 185, 210), Enum.Material.Glass, false, 0.35)
		end
		for _, wx in ipairs({ -4.2, 3.8 }) do
			addPart(buildingsFolder, "WinU", Vector3.new(4.0, 3.8, 0.35), cf * CFrame.new(wx, 13.8, unitD * 0.5 + 0.12), Color3.fromRGB(155, 185, 210), Enum.Material.Glass, false, 0.35)
		end
		-- Low front brick garden wall / hedge
		addPart(buildingsFolder, "GardenWall", Vector3.new(unitW * 0.62, 2.2, 0.85), cf * CFrame.new(3.2, 1.1, unitD * 0.5 + 4.4), Color3.fromRGB(142, 86, 68), Enum.Material.Brick, true)
		-- Grounded brick footing under the garden wall: the wall stands ~1.2 studs in front of the
		-- TerracePad, so on slopes it used to float. Footing runs from the wall top-of-pad level down to
		-- 3 studs below the lowest terrain under it, and reaches back under the pad edge (no gap).
		do
			local gwZ0 = unitD * 0.5 + 2.6 -- back edge tucks under the pad front (pad front = unitD/2 + 3)
			local gwZ1 = unitD * 0.5 + 4.4 + 0.425 + 0.3 -- front edge just past the wall face
			local gwDepth = gwZ1 - gwZ0
			local gwMidZ = (gwZ0 + gwZ1) * 0.5
			local gwMinT = math.huge
			for _, lx in ipairs({ 3.2 - unitW * 0.31, 3.2, 3.2 + unitW * 0.31 }) do
				for _, lz in ipairs({ gwZ0, gwMidZ, gwZ1 }) do
					local wp = (cf * CFrame.new(lx, 0, lz)).Position
					gwMinT = math.min(gwMinT, MapCatalog.GetTerrainHeight(wp.X, wp.Z))
				end
			end
			local gwBottom = gwMinT - 3.0
			local gwH = math.max(1.0, floorY - gwBottom)
			addPart(
				buildingsFolder,
				"GardenWallFooting",
				Vector3.new(unitW * 0.62 + 0.4, gwH, gwDepth),
				cf * CFrame.new(3.2, -gwH * 0.5, gwMidZ),
				Color3.fromRGB(128, 80, 64),
				Enum.Material.Brick,
				true
			)
		end
		-- Record this terrace unit so later rows / villas / barns cannot overlap it
		registerFootprint(terraceUnitFootprint(ux, uz, 0))
	end
end

buildStarterHouse(STARTER_HOUSE_X, STARTER_HOUSE_Z)

-- Place Trades Engineering HQ (3-storey Mediterranean Stone Civic Hall) in Town Centre
buildTradesCivicHQ(85, -140)

-- Populate lively 1-3 storey Mediterranean Townhouses & Village Shops across Town Core
for gx = -290, 440, 74 do
	for gz = -270, 270, 74 do
		local x = gx + randRange(-10, 10)
		local z = gz + randRange(-10, 10)
		local district = MapCatalog.GetDistrict(x, z)
		if district ~= "Park" and clearOfRoadsAndBays(x, z, 24) then
			local clearSpecial = (math.abs(x - 85) > 58 or math.abs(z + 140) > 58)
				and ((x - STARTER_HOUSE_X) ^ 2 + (z - STARTER_HOUSE_Z) ^ 2 > 56 ^ 2)
				and ((x - 28) ^ 2 + (z - 88) ^ 2 > 26 ^ 2)
				and ((x + 82) ^ 2 + (z + 28) ^ 2 > 26 ^ 2)
			if clearSpecial then
				local storeys = if district == "Downtown" then pick({ 2, 3 }) else pick({ 1, 2 })
				buildMediterraneanTownhouse(x, z, randRange(24, 34), randRange(20, 28), storeys, pick({ 0, 90, 180, 270 }))
			end
		end
	end
end

-- Snapshot every existing structure footprint before laying out residential terraces
registerExistingStructures()

-- Populate cohesive UK terraced residential streets in Suburbs & Eastbrook
for gx = -840, 80, 108 do
	for gz = -760, 760, 108 do
		local district = MapCatalog.GetDistrict(gx, gz)
		if district == "Suburbs" and rand() < 0.56 then
			local yaw = pick({ 0, 90, 180, 270 })
			local units = pick({ 2, 3, 3 })
			buildUKTerraceRow(gx, gz, units, yaw)
		end
	end
end

-- Populate Oakwood Hills & Foothill sunlit villas in remaining outer pockets
for gx = -1020, 120, 136 do
	for gz = -980, 940, 136 do
		local x = gx + randRange(-20, 20)
		local z = gz + randRange(-20, 20)
		local district = MapCatalog.GetDistrict(x, z)
		if district == "Suburbs" and clearOfRoadsAndBays(x, z, 30) and ((x - STARTER_HOUSE_X) ^ 2 + (z - STARTER_HOUSE_Z) ^ 2 > 75 ^ 2) and rand() < 0.38 then
			buildMediterraneanVilla(x, z, randRange(0, 360))
		end
	end
end

-- Populate Redwood Valley rural stone barns & hillside villas
for gx = -1820, -1080, 240 do
	for gz = -960, 1680, 260 do
		local x = gx + randRange(-40, 40)
		local z = gz + randRange(-40, 40)
		if clearOfRoadsAndBays(x, z, 34) and rand() < 0.52 then
			if rand() < 0.55 then
				buildTimberBarn(x, z, randRange(0, 360))
			else
				buildMediterraneanVilla(x, z, randRange(0, 360))
			end
		end
	end
end

-- Populate southern Redwood Creek Valley farmsteads
for gx = -1020, 360, 280 do
	local x = gx + randRange(-35, 35)
	local z = 1480 + randRange(-140, 160)
	if clearOfRoadsAndBays(x, z, 34) and rand() < 0.65 then
		buildTimberBarn(x, z, randRange(0, 360))
	end
end

-- Pinecrest Ridge Scenic Overlook Deck & Rural 11kV Pole Transformer Landmark
do
	local ox, oz = -1414, -1350 -- moved off Overlook Spur Rd (was -1440, -1320)
	local ominY, omaxY = getFootprintHeights(ox, oz, 42, 26, 35)
	local ofloorY = omaxY + 0.6
	local ocf = CFrame.new(ox, ofloorY, oz) * CFrame.Angles(0, math.rad(35), 0)
	addFoundationPlinth(landmarksFolder, "OverlookDeck", ox, oz, 42, 26, 35, ofloorY, ominY, Color3.fromRGB(118, 86, 56), Enum.Material.WoodPlanks)
	addPart(landmarksFolder, "OverlookRailF", Vector3.new(42, 3.2, 1.0), ocf * CFrame.new(0, 1.6, 12.5), Color3.fromRGB(96, 70, 46), Enum.Material.Wood, true)
	addPart(landmarksFolder, "OverlookRailL", Vector3.new(1.0, 3.2, 26), ocf * CFrame.new(-20.5, 1.6, 0), Color3.fromRGB(96, 70, 46), Enum.Material.Wood, true)
	addPart(landmarksFolder, "OverlookRailR", Vector3.new(1.0, 3.2, 26), ocf * CFrame.new(20.5, 1.6, 0), Color3.fromRGB(96, 70, 46), Enum.Material.Wood, true)

	-- Pinecrest 11kV Pole Transformer Job Site
	local tx, tz = -282, -1520 -- moved off Summit Pass Rd (was -260, -1520)
	local tminY, tmaxY = getFootprintHeights(tx, tz, 18, 16, 0)
	local tfloorY = tmaxY + 0.6
	local tcf = CFrame.new(tx, tfloorY, tz)
	addFoundationPlinth(landmarksFolder, "PinecrestTransformerPad", tx, tz, 18, 16, 0, tfloorY, tminY, Color3.fromRGB(122, 124, 128), Enum.Material.Concrete)
	addPart(landmarksFolder, "PinecrestPole", Vector3.new(1.4, 28, 1.4), tcf * CFrame.new(0, 12.0, 0), POLE_WOOD, Enum.Material.Wood, true)
	addPart(landmarksFolder, "PinecrestTransformerCan", Vector3.new(4.2, 5.2, 4.2), tcf * CFrame.new(2.2, 17.0, 0), Color3.fromRGB(82, 94, 104), Enum.Material.Metal, true)
end

-- Eastbrook Crossroads Settlement: Petrol Station Canopy (with Air Carving), Rural Storefronts & 3-Phase Booster Pump
do
	local fx, fz = 1721, 218 -- moved off Eastbrook Valley Hwy (was 1695, 220)
	local fminY, fmaxY = getFootprintHeights(fx, fz, 52, 46, 0)
	local ffloorY = fmaxY + 0.6
	local fcf = CFrame.new(fx, ffloorY, fz)
	-- (Fuel pad terrain Air carve now runs BEFORE Pass A's final road Air carve; see section 1c.)
	addFoundationPlinth(landmarksFolder, "EastbrookFuelPad", fx, fz, 52, 46, 0, ffloorY, fminY, Color3.fromRGB(116, 120, 126), Enum.Material.Concrete)
	for _, sx in ipairs({ -16, 16 }) do
		for _, sz in ipairs({ -12, 12 }) do
			addPart(landmarksFolder, "FuelPillar", Vector3.new(1.8, 16, 1.8), fcf * CFrame.new(sx, 8.0, sz), Color3.fromRGB(224, 228, 232), Enum.Material.Metal, true)
		end
	end
	addPart(landmarksFolder, "FuelCanopyRoof", Vector3.new(42, 2.4, 32), fcf * CFrame.new(0, 17.0, 0), Color3.fromRGB(204, 58, 62), Enum.Material.Metal, true)
	addPart(landmarksFolder, "FuelCanopyTrim", Vector3.new(42.4, 0.6, 32.4), fcf * CFrame.new(0, 15.9, 0), Color3.fromRGB(255, 232, 186), Enum.Material.Neon, false)
	for _, px in ipairs({ -8, 8 }) do
		addPart(landmarksFolder, "FuelPump", Vector3.new(3.2, 6.5, 2.4), fcf * CFrame.new(px, 3.25, 0), Color3.fromRGB(232, 236, 240), Enum.Material.SmoothPlastic, true)
	end

	-- Eastbrook Booster Pump Electrical Job Site
	local px, pz = 1540, 60
	local pminY, pmaxY = getFootprintHeights(px, pz, 26, 22, 0)
	local pfloorY = pmaxY + 0.6
	local pcf = CFrame.new(px, pfloorY, pz)
	addFoundationPlinth(landmarksFolder, "EastbrookPumpPad", px, pz, 26, 22, 0, pfloorY, pminY, Color3.fromRGB(122, 126, 130), Enum.Material.Concrete)
	addPart(landmarksFolder, "EastbrookPumpHouse", Vector3.new(16, 11, 14), pcf * CFrame.new(0, 5.5, 0), Color3.fromRGB(134, 142, 148), Enum.Material.Concrete, true)
	addPart(landmarksFolder, "EastbrookSwitchPanel", Vector3.new(4, 6, 1.4), pcf * CFrame.new(0, 3.7, 7.6), Color3.fromRGB(236, 176, 48), Enum.Material.Metal, true)

	-- Small Eastbrook Crossroads rural storefronts
	if clearOfRoadsAndBays(1515, 290, 20) then
		buildMediterraneanTownhouse(1515, 290, 30, 24, 2, 90)
	end
	if clearOfRoadsAndBays(1720, 80, 20) then
		buildMediterraneanTownhouse(1720, 80, 28, 24, 2, -90)
	end
end

-- Northgate 132kV Electrical Substation Landmark
do
	local sx, sz = 624, -637 -- moved out of the road wedge (was 590, -715)
	local sminY, smaxY = getFootprintHeights(sx, sz, 120, 95, 0)
	local sfloorY = smaxY + 0.6
	local cf = CFrame.new(sx, sfloorY, sz)
	addFoundationPlinth(landmarksFolder, "SubstationPad", sx, sz, 120, 95, 0, sfloorY, sminY, Color3.fromRGB(118, 122, 124), Enum.Material.Concrete)
	for i = -1, 1 do
		addPart(landmarksFolder, "Transformer132kV", Vector3.new(16, 14, 12), cf * CFrame.new(i * 32, 7.0, -12), Color3.fromRGB(82, 94, 104), Enum.Material.Metal, true)
		addPart(landmarksFolder, "Insulator", Vector3.new(2.2, 10, 2.2), cf * CFrame.new(i * 32, 19.0, -12), Color3.fromRGB(162, 174, 186), Enum.Material.SmoothPlastic, true)
	end
	addPart(landmarksFolder, "ControlHouse", Vector3.new(28, 14, 18), cf * CFrame.new(0, 7.0, 24), Color3.fromRGB(146, 150, 154), Enum.Material.Concrete, true)
end

-- Docklands Container Yard (each container sits on a leveled concrete plinth so none float on slopes)
local CONTAINER_COLOURS = {
	Color3.fromRGB(174, 52, 48),
	Color3.fromRGB(44, 92, 154),
	Color3.fromRGB(46, 128, 82),
	Color3.fromRGB(204, 134, 42),
}
for i = 1, 24 do
	local cx = randRange(500, 1020)
	local cz = randRange(420, 960)
	if clearOfRoadsAndBays(cx, cz, 26) then
		local yaw = pick({ 0, 90 })
		local cminY, cmaxY = getFootprintHeights(cx, cz, 12, 28, yaw)
		local cfloorY = cmaxY + 0.4
		addFoundationPlinth(landmarksFolder, "ContainerPad_" .. tostring(i), cx, cz, 12, 28, yaw, cfloorY, cminY, Color3.fromRGB(112, 116, 120), Enum.Material.Concrete)
		addPart(
			landmarksFolder,
			"Container_" .. tostring(i),
			Vector3.new(10, 10, 26),
			CFrame.new(cx, cfloorY + 5, cz) * CFrame.Angles(0, math.rad(yaw), 0),
			pick(CONTAINER_COLOURS),
			Enum.Material.Metal,
			true
		)
	end
end

--------------------------------------------------------------------------------
-- 5. British Trees: English Oak, Silver Birch, Scots Pine & Town Ornamental (4,000 x 4,000)
-- Jailbreak-style stylised trees: round tapered trunks (vertical cylinders) sunk >= 4 studs
-- below the LOWEST terrain under the trunk footprint, a root-flare collar at ground level,
-- and layered rounded ball canopies that always overlap the trunk top or the tier below.
--------------------------------------------------------------------------------

-- Natural British greens (deep woodland, mid oak, sunlit leaf, soft sage) - no neon / muddy tones
local OAK_GREENS = {
	Color3.fromRGB(52, 92, 44), -- deep woodland green
	Color3.fromRGB(66, 108, 52), -- mid oak green
	Color3.fromRGB(84, 124, 60), -- sunlit leaf green
}
local BIRCH_GREENS = {
	Color3.fromRGB(104, 138, 70), -- light birch leaf
	Color3.fromRGB(118, 148, 78), -- fresh spring green
	Color3.fromRGB(92, 128, 66),
}
local PINE_GREENS = {
	Color3.fromRGB(38, 74, 48), -- deep Scots pine
	Color3.fromRGB(46, 84, 52),
	Color3.fromRGB(56, 92, 58), -- soft pine
}
local TOWN_GREENS = {
	Color3.fromRGB(76, 116, 58),
	Color3.fromRGB(90, 128, 64), -- soft sage
	Color3.fromRGB(66, 106, 54),
}

local BARK = {
	oak = Color3.fromRGB(86, 62, 42),
	birch = Color3.fromRGB(226, 224, 216), -- pale silver bark
	pine = Color3.fromRGB(112, 70, 46), -- warm Scots pine bark
	town = Color3.fromRGB(98, 74, 52),
}
local TREE_MODEL_NAMES = { oak = "OakTree", birch = "BirchTree", pine = "PineTree", town = "TownTree" }

-- Vertical round trunk/collar: Roblox cylinders run along local X, so roll 90 degrees about Z.
local function addTrunkCylinder(
	parent: Instance,
	name: string,
	diameter: number,
	height: number,
	baseCF: CFrame,
	centreY: number,
	colour: Color3,
	material: Enum.Material,
	canCollide: boolean
): Part
	local p = addPart(
		parent,
		name,
		Vector3.new(height, diameter, diameter),
		baseCF * CFrame.new(0, centreY, 0) * CFrame.Angles(0, 0, math.rad(90)),
		colour,
		material,
		canCollide
	)
	p.Shape = Enum.PartType.Cylinder
	return p
end

-- Rounded foliage cluster with a clamped aspect ratio (never a stretched pancake or spike).
local function addCrown(
	parent: Instance,
	baseCF: CFrame,
	offset: Vector3,
	width: number,
	heightRatio: number,
	colour: Color3
): Part
	local h = width * math.clamp(heightRatio, 0.74, 1.0)
	local p = addPart(parent, "Crown", Vector3.new(width, h, width), baseCF * CFrame.new(offset), colour, Enum.Material.SmoothPlastic, false)
	p.Shape = Enum.PartType.Ball
	return p
end

local function tint(c: Color3, delta: number): Color3
	return Color3.new(math.clamp(c.R + delta * 0.6, 0, 1), math.clamp(c.G + delta, 0, 1), math.clamp(c.B + delta * 0.5, 0, 1))
end

local function addTree(x: number, z: number, kind: string, wasPine: boolean)
	local y = MapCatalog.GetTerrainHeight(x, z)
	local cf = CFrame.new(x, y, z) * CFrame.Angles(0, math.rad(randRange(0, 360)), 0)
	local barkCol = BARK[kind]
	local barkMat = if kind == "birch" then Enum.Material.SmoothPlastic else Enum.Material.Wood

	-- Archetype proportions
	local trunkH, baseD, crownW
	if kind == "pine" then
		trunkH, baseD, crownW = randRange(17, 25), randRange(1.9, 2.4), randRange(11, 14)
	elseif kind == "birch" then
		trunkH, baseD, crownW = randRange(15, 21), randRange(1.1, 1.4), randRange(8, 10.5)
	elseif kind == "town" then
		trunkH, baseD, crownW = randRange(8, 10.5), randRange(1.4, 1.7), randRange(8, 10)
	else
		trunkH, baseD, crownW = randRange(10, 14), randRange(2.4, 3.0), randRange(13, 17)
	end

	local treeModel = Instance.new("Model")
	treeModel.Name = TREE_MODEL_NAMES[kind]
	treeModel.Parent = treesFolder

	-- Slope-safe grounding: sink the trunk 4.5 studs below the LOWEST terrain within the flare footprint
	local flareD = baseD * (if kind == "birch" then 1.7 else 1.55)
	local lowY = y
	for i = 0, 7 do
		local a = i * math.pi * 0.25
		lowY = math.min(lowY, MapCatalog.GetTerrainHeight(x + math.cos(a) * flareD * 0.5, z + math.sin(a) * flareD * 0.5))
	end
	local bottomY = math.min(lowY - y, 0) - 4.5 -- local Y (cf sits at terrain height y)

	-- Main lower trunk (PrimaryPart "Trunk" kept for prop exclusion / collision rules)
	local lowerTop = trunkH * (if kind == "pine" then 0.5 else 0.62)
	local trunk = addTrunkCylinder(treeModel, "Trunk", baseD, lowerTop - bottomY, cf, (lowerTop + bottomY) * 0.5, barkCol, barkMat, true)
	treeModel.PrimaryPart = trunk

	-- Root flare collar straddling ground level (slightly wider, short)
	addTrunkCylinder(treeModel, "RootFlare", flareD, 2.2, cf, -0.3, barkCol, barkMat, false)

	-- Slimmer upper trunk rising into the canopy (overlaps the lower trunk by ~20% of trunkH)
	local upperTop = if kind == "pine" then trunkH * 0.95 else trunkH + crownW * 0.12
	local upperBot = lowerTop - trunkH * 0.18
	addTrunkCylinder(
		treeModel,
		"UpperTrunk",
		baseD * (if kind == "birch" then 0.72 else 0.66),
		upperTop - upperBot,
		cf,
		(upperTop + upperBot) * 0.5,
		barkCol,
		barkMat,
		true
	)

	if kind == "pine" then
		-- Scots pine: 4 rounded, overlapping tiers shrinking toward the top (conical silhouette,
		-- but every tier stays a rounded blob - no flat discs). Lowest tier starts around mid-trunk.
		local base = pick(PINE_GREENS)
		local tierY = trunkH * 0.56
		local prevHalf = 0
		for t = 1, 4 do
			local w = crownW * (1.0 - (t - 1) * 0.2) * randRange(0.96, 1.04)
			local hr = randRange(0.76, 0.86)
			local half = w * hr * 0.5
			if t > 1 then
				tierY += prevHalf + half * 0.45 -- overlap ~55% of the new tier height with the tier below
			end
			local ox = if t == 1 then 0 else randRange(-0.35, 0.35)
			local oz = if t == 1 then 0 else randRange(-0.35, 0.35)
			addCrown(treeModel, cf, Vector3.new(ox, tierY, oz), w, hr, tint(base, (t - 1) * 0.018 + randRange(-0.012, 0.012)))
			prevHalf = half
		end
	elseif kind == "birch" then
		-- Silver birch: tall, airy, narrow crown of 3 overlapping balls threaded on the upper trunk
		local base = pick(BIRCH_GREENS)
		addCrown(treeModel, cf, Vector3.new(0, trunkH * 0.80, 0), crownW * 0.95, 1.0, base)
		addCrown(treeModel, cf, Vector3.new(randRange(-0.6, 0.6), trunkH * 0.80 + crownW * 0.55, randRange(-0.6, 0.6)), crownW * 0.8, 1.0, tint(base, 0.03))
		addCrown(treeModel, cf, Vector3.new(randRange(-1.6, 1.6), trunkH * 0.72, randRange(-1.6, 1.6)), crownW * 0.68, 0.95, tint(base, -0.03))
	else
		-- English oak / town ornamental: broad domed crown = central mass resting on the trunk top
		-- plus 3 offset side/top clusters that overlap the central mass.
		local base = pick(if kind == "town" then TOWN_GREENS else OAK_GREENS)
		local coreY = trunkH + crownW * 0.22
		addCrown(treeModel, cf, Vector3.new(0, coreY, 0), crownW * 0.92, 0.86, base)
		local yaw0 = randRange(0, math.pi * 2)
		for c = 1, 3 do
			local a = yaw0 + (c - 1) * (math.pi * 2 / 3) + randRange(-0.3, 0.3)
			local d = crownW * randRange(0.26, 0.32)
			local oy = coreY + crownW * (if c == 3 then randRange(0.22, 0.30) else randRange(0.02, 0.12))
			addCrown(
				treeModel,
				cf,
				Vector3.new(math.cos(a) * d, oy, math.sin(a) * d),
				crownW * randRange(0.62, 0.72),
				randRange(0.84, 0.94),
				tint(base, if c == 3 then 0.035 else randRange(-0.03, 0.02))
			)
		end
	end

	-- Pad the shared RNG so each placed tree consumes exactly as many draws as the old builder
	-- (37 for old pines, 52 for old oaks): keeps the downstream tree placement sequence identical.
	local used = if kind == "pine" then 23 elseif kind == "birch" then 9 else 23
	for _ = used + 1, if wasPine then 37 else 52 do
		rand()
	end
end

-- Victoria Park trees, Oakwood groves, Pinecrest pines & Redwood Valley groves
for _ = 1, 320 do
	local x = randRange(-1900, 1900)
	local z = randRange(-1900, 1900)
	local distFromCore = math.sqrt(x * x + z * z)
	local district = MapCatalog.GetDistrict(x, z)
	if (district == "Park" or distFromCore > 380) and clearOfRoadsAndBays(x, z, 20) and MapCatalog.IsClearOfRoads(x, z, 8) then
		-- Keep Victoria Park pond and Eastbrook fuel pad clear
		if not (math.abs(x + 175) < 42 and math.abs(z + 165) < 34)
			and not (math.abs(x - 1695) < 34 and math.abs(z - 220) < 30)
		then
			-- Deterministic position hash (no RNG draws) picks the archetype, so the shared RNG stream
			-- and therefore every tree position stays exactly as before.
			local isPine = (district == "Pinecrest" or district == "RedwoodValley")
			local roll = (math.sin(x * 12.9898 + z * 78.233) * 43758.5453) % 1
			local kind
			if district == "Pinecrest" or district == "RedwoodValley" then
				kind = if roll < 0.78 then "pine" else "birch"
			elseif district == "Park" then
				kind = if roll < 0.45 then "town" else (if roll < 0.75 then "oak" else "birch")
			else
				kind = if roll < 0.58 then "oak" elseif roll < 0.88 then "birch" else "pine"
			end
			addTree(x, z, kind, isPine)
		end
	end
end

--------------------------------------------------------------------------------
-- 5b. Footprint exclusion: remove trees, lampposts, utility poles & guardrails that overlap
-- buildings, foundation pads, transformers or overlook rails (2D oriented-box test in X/Z).
do
	local function isBlocker(p: BasePart): boolean
		local n = p.Name
		return n == "VillaPad" or n == "BarnPad" or n == "SubstationPad" or n == "Pad" or n == "Transformer132kV" or n == "StarterHousePad" or n == "TerracePad"
			or string.sub(n, 1, 12) == "OverlookRail" or string.sub(n, -4) == "Body" or n == "VillaBody" or n == "BarnBody"
	end
	local blockers: { BasePart } = {}
	for _, d in ipairs(city:GetDescendants()) do
		if d:IsA("BasePart") and isBlocker(d) then
			table.insert(blockers, d)
		end
	end
	local function corners(p: BasePart, margin: number): { Vector3 }
		local cf, h = p.CFrame, p.Size * 0.5
		local out = {}
		for _, sx in ipairs({ -1, 1 }) do
			for _, sz in ipairs({ -1, 1 }) do
				table.insert(out, cf:PointToWorldSpace(Vector3.new(sx * (h.X + margin), 0, sz * (h.Z + margin))))
			end
		end
		return out
	end
	local function axesOf(p: BasePart): { Vector3 }
		local r, l = p.CFrame.RightVector, p.CFrame.LookVector
		return { Vector3.new(r.X, 0, r.Z), Vector3.new(l.X, 0, l.Z) }
	end
	local function overlapsXZ(a: BasePart, b: BasePart, margin: number): boolean
		local ca, cb = corners(a, margin), corners(b, 0)
		for _, list in ipairs({ axesOf(a), axesOf(b) }) do
			for _, ax in ipairs(list) do
				if ax.Magnitude > 1e-4 then
					local u = ax.Unit
					local amin, amax, bmin, bmax = math.huge, -math.huge, math.huge, -math.huge
					for _, c in ipairs(ca) do
						local d = c:Dot(u)
						amin, amax = math.min(amin, d), math.max(amax, d)
					end
					for _, c in ipairs(cb) do
						local d = c:Dot(u)
						bmin, bmax = math.min(bmin, d), math.max(bmax, d)
					end
					if amax < bmin or bmax < amin then
						return false
					end
				end
			end
		end
		return true
	end
	local function hitsBlocker(p: BasePart, margin: number): boolean
		for _, b in ipairs(blockers) do
			if (b.CFrame.Position - p.CFrame.Position).Magnitude < 160 and overlapsXZ(p, b, margin) then
				return true
			end
		end
		return false
	end
	local removedProps = 0
	for _, m in ipairs(treesFolder:GetChildren()) do
		if m:IsA("Model") and m.PrimaryPart and hitsBlocker(m.PrimaryPart, 1.5) then
			m:Destroy()
			removedProps += 1
		end
	end
	for _, folder in ipairs({ treesFolder, propsFolder }) do
		for _, p in ipairs(folder:GetChildren()) do
			if p.Parent ~= nil and p:IsA("BasePart") then
				local n = p.Name
				if n == "Trunk" and hitsBlocker(p, 1.0) then
					-- remove the matching crown too
					for _, c in ipairs(folder:GetChildren()) do
						if c:IsA("BasePart") and c.Name == "Crown" and (Vector3.new(c.CFrame.Position.X - p.CFrame.Position.X, 0, c.CFrame.Position.Z - p.CFrame.Position.Z)).Magnitude < 1 then
							c:Destroy()
						end
					end
					p:Destroy()
					removedProps += 1
				elseif (n == "LampPost" or n == "UtilityPole") and hitsBlocker(p, 0.5) then
					for _, c in ipairs(folder:GetChildren()) do
						if c:IsA("BasePart") and (c.Name == "LampHead" or c.Name == "CrossArm") and (Vector3.new(c.CFrame.Position.X - p.CFrame.Position.X, 0, c.CFrame.Position.Z - p.CFrame.Position.Z)).Magnitude < 4 then
							c:Destroy()
						end
					end
					p:Destroy()
					removedProps += 1
				elseif (n == "Guardrail" or n == "BridgeRail") and hitsBlocker(p, 0.3) then
					p:Destroy()
					removedProps += 1
				end
			end
		end
	end
	print(string.format("[Trades] Prop exclusion: removed %d trees/lamps/poles/guardrails overlapping buildings or pads.", removedProps))
end

--------------------------------------------------------------------------------
-- 5d. Roadside clearance: drop guardrails / bridge rails / utility poles whose footprint overlaps a
-- town pavement, kerb or pavement plinth (widened roads push rural rails into paving at transitions).
--------------------------------------------------------------------------------
do
	local paving: { BasePart } = {}
	local collars: { BasePart } = {}
	local pavingAndCollars: { BasePart } = {}
	for _, rp in ipairs(roadsFolder:GetChildren()) do
		if rp:IsA("BasePart") then
			local n = rp.Name
			if n == "JunctionCollar" then
				table.insert(collars, rp)
			end
			if n == "JunctionCollar" then
				table.insert(pavingAndCollars, rp)
			end
			if string.sub(n, 1, 8) == "Pavement" or string.sub(n, 1, 4) == "Kerb" then
				table.insert(paving, rp)
				table.insert(pavingAndCollars, rp)
			end
		end
	end
	local function flatCorners(p: BasePart): { Vector3 }
		local cf, h = p.CFrame, p.Size * 0.5
		local out = {}
		for _, sx in ipairs({ -1, 1 }) do
			for _, sz in ipairs({ -1, 1 }) do
				table.insert(out, cf.Position + cf.RightVector * (sx * h.X) + cf.LookVector * (sz * h.Z))
			end
		end
		return out
	end
	-- Lamp posts are meant to stand on pavements, so they are only tested against junction collars.
	local function hitsPaving(p: BasePart, targets: { BasePart }?): boolean
		local pc = flatCorners(p)
		for _, q in ipairs(targets or paving) do
			if (q.CFrame.Position - p.CFrame.Position).Magnitude < 400 then
				local qc = flatCorners(q)
				local sep = false
				for _, src in ipairs({ p, q }) do
					for _, ax in ipairs({ src.CFrame.RightVector, src.CFrame.LookVector }) do
						local u = Vector3.new(ax.X, 0, ax.Z)
						if u.Magnitude > 1e-4 then
							u = u.Unit
							local a0, a1, b0, b1 = math.huge, -math.huge, math.huge, -math.huge
							for _, c in ipairs(pc) do
								local d = c:Dot(u)
								a0, a1 = math.min(a0, d), math.max(a1, d)
							end
							for _, c in ipairs(qc) do
								local d = c:Dot(u)
								b0, b1 = math.min(b0, d), math.max(b1, d)
							end
							if a1 < b0 + 0.02 or b1 < a0 + 0.02 then
								sep = true
								break
							end
						end
					end
					if sep then
						break
					end
				end
				if not sep then
					return true
				end
			end
		end
		return false
	end
	local removedRoadside = 0
	for _, p in ipairs(propsFolder:GetChildren()) do
		if p.Parent ~= nil and p:IsA("BasePart") and (p.Name == "Guardrail" or p.Name == "BridgeRail" or p.Name == "UtilityPole" or p.Name == "LampPost") and hitsPaving(p, if p.Name == "LampPost" then collars else pavingAndCollars) then
			if p.Name == "UtilityPole" then
				for _, c in ipairs(propsFolder:GetChildren()) do
					if c.Parent ~= nil and c:IsA("BasePart") and c.Name == "CrossArm" and (Vector3.new(c.CFrame.Position.X - p.CFrame.Position.X, 0, c.CFrame.Position.Z - p.CFrame.Position.Z)).Magnitude < 1.5 then
						c:Destroy()
					end
				end
			end
			if p.Name == "LampPost" then
				for _, c in ipairs(propsFolder:GetChildren()) do
					if c.Parent ~= nil and c:IsA("BasePart") and c.Name == "LampHead" and (Vector3.new(c.CFrame.Position.X - p.CFrame.Position.X, 0, c.CFrame.Position.Z - p.CFrame.Position.Z)).Magnitude < 1.5 then
						c:Destroy()
					end
				end
			end
			p:Destroy()
			removedRoadside += 1
		end
	end
	print(string.format("[Trades] Roadside clearance: removed %d guardrails/poles overlapping pavements or kerbs.", removedRoadside))
end

--------------------------------------------------------------------------------
-- 5e. Junction edge trim (LG-3): road-edge parts belong to their own road segment and must stop
-- at the junction boundary. Kerbs, pavements, pavement plinths, edge strips, gravel shoulders,
-- centre / yellow lines, guardrails and bridge rails used to run past their segment's end node
-- (or, for centre lines, to within a few studs of it), so they poked deep into the junction disc
-- and crossed the intersecting arms' asphalt, kerbs and pavements.
-- Pass 1: shorten each part along its own segment axis so no point of it lies inside the junction
--   disc. The cut uses the part's innermost lateral edge: t = sqrt(R^2 - latInner^2), so side
--   pavements / shoulders keep reaching the junction collar ring beside the disc, while centre
--   lines stop at the disc edge.
-- Pass 2: at acute-angled junctions two arms stay close beyond the disc, so a side part can still
--   run into the neighbouring arm. Step the junction-side end outward until the kept part no longer
--   overlaps any unrelated arm's asphalt, kerb, pavement, shoulder, edge strip or rail.
-- Non-junction ends keep their original overlap with the next segment.
--------------------------------------------------------------------------------
do
	local EDGE_PARTS: { [string]: boolean } = {
		KerbL = true, KerbR = true, PavementL = true, PavementR = true,
		PavementPlinthL = true, PavementPlinthR = true, EdgeStripL = true, EdgeStripR = true,
		GravelShoulderL = true, GravelShoulderR = true, YellowLine = true, CenterDash = true,
		Guardrail = true, BridgeRail = true,
	}

	local function flat(v: Vector3): Vector3
		local f = Vector3.new(v.X, 0, v.Z)
		return if f.Magnitude > 1e-4 then f.Unit else Vector3.new(0, 0, -1)
	end

	-- Junction discs keyed by node id
	local discRadius: { [string]: number } = {}
	local junctionIds: { string } = {}
	for _, p in ipairs(roadsFolder:GetChildren()) do
		if p:IsA("BasePart") and string.sub(p.Name, 1, 9) == "Junction_" then
			local id = string.sub(p.Name, 10)
			discRadius[id] = p.Size.Y * 0.5
			table.insert(junctionIds, id)
		end
	end

	-- Segment decks + road-chain ids. Two arms meeting at a junction get different chains;
	-- consecutive segments of one road (shared non-junction node) share a chain.
	local decks: { [string]: BasePart } = {}
	local chainOf: { [string]: number } = {}
	local segById: { [string]: any } = {}
	local chainCount = 0
	for _, seg in ipairs(MapCatalog.RoadSegments) do
		local deck = roadsFolder:FindFirstChild(seg.id)
		if deck and deck:IsA("BasePart") then
			decks[seg.id] = deck
			segById[seg.id] = seg
		end
	end
	local function chainFrom(seg: any, nodeId: string, chain: number)
		-- walk away from nodeId along non-junction nodes
		local cur, fromNode = seg, nodeId
		while true do
			local nextNodeId = if cur.from == fromNode then cur.to else cur.from
			local node = MapCatalog.RoadNodes[nextNodeId]
			if not node or node.isJunction then
				break
			end
			local nextSeg = nil
			for _, s in ipairs(MapCatalog.RoadSegments) do
				if s ~= cur and (s.from == nextNodeId or s.to == nextNodeId) then
					nextSeg = s
					break
				end
			end
			if not nextSeg or chainOf[nextSeg.id] then
				break
			end
			chainOf[nextSeg.id] = chain
			cur, fromNode = nextSeg, nextNodeId
		end
	end
	for _, nodeId in ipairs(junctionIds) do
		for _, seg in ipairs(MapCatalog.RoadSegments) do
			if (seg.from == nodeId or seg.to == nodeId) and decks[seg.id] and not chainOf[seg.id] then
				chainCount += 1
				chainOf[seg.id] = chainCount
				chainFrom(seg, nodeId, chainCount)
			end
		end
	end

	-- Edge parts grouped by owner segment (same orientation, same cross-section centre before trimming)
	type EdgeRef = { part: BasePart, segId: string }
	local edges: { EdgeRef } = {}
	-- Spatial hash of deck centres (100-stud XZ cells): an edge part is centred on its owner deck's
	-- cross-section, so only decks in the 3x3 neighbouring cells can own it.
	local CELL = 100
	local deckGrid: { [string]: { string } } = {}
	for id, d in pairs(decks) do
		local k = tostring(math.floor(d.CFrame.Position.X / CELL)) .. ":" .. tostring(math.floor(d.CFrame.Position.Z / CELL))
		local bucket = deckGrid[k]
		if not bucket then
			bucket = {}
			deckGrid[k] = bucket
		end
		table.insert(bucket, id)
	end
	local function ownerSeg(p: BasePart): string?
		local best: string? = nil
		local bestLat = math.huge
		local pp = p.CFrame.Position
		local cx, cz = math.floor(pp.X / CELL), math.floor(pp.Z / CELL)
		for ix = cx - 1, cx + 1 do
			for iz = cz - 1, cz + 1 do
				local bucket = deckGrid[tostring(ix) .. ":" .. tostring(iz)]
				if bucket then
					for _, id in ipairs(bucket) do
						local d = decks[id]
						if math.abs(d.CFrame.LookVector:Dot(p.CFrame.LookVector)) > 0.999 then
							local off = pp - d.CFrame.Position
							if math.abs(off:Dot(d.CFrame.LookVector)) < 0.2 then
								local lat = math.abs(off:Dot(d.CFrame.RightVector))
								if lat < bestLat then
									bestLat, best = lat, id
								end
							end
						end
					end
				end
			end
		end
		return best
	end
	for _, folder in ipairs({ roadsFolder, propsFolder }) do
		for _, p in ipairs(folder:GetChildren()) do
			if p:IsA("BasePart") and EDGE_PARTS[p.Name] then
				local id = ownerSeg(p)
				if id then
					table.insert(edges, { part = p, segId = id })
				end
			end
		end
	end

	-- Junction-side end of an edge part: which end of its owner segment is a junction, and the
	-- outward direction (horizontal, from the node along the segment).
	type TrimState = { ref: EdgeRef, nodeId: string, node: Vector3, out: Vector3, sign: number }
	local states: { TrimState } = {}
	for _, ref in ipairs(edges) do
		local seg = segById[ref.segId]
		local deck = decks[ref.segId]
		local look = deck.CFrame.LookVector
		local nodeHalf = deck.Size.Z * 0.5 - 2.7
		if discRadius[seg.to] then
			-- junction at look end: outward = -look
			table.insert(states, { ref = ref, nodeId = seg.to, node = deck.CFrame.Position + look * nodeHalf, out = flat(-look), sign = -1 })
		elseif discRadius[seg.from] then
			table.insert(states, { ref = ref, nodeId = seg.from, node = deck.CFrame.Position - look * nodeHalf, out = flat(look), sign = 1 })
		end
	end

	-- Along-axis coordinate of a part's two ends, measured from the node along `out` (studs along the slope).
	local function endCoords(st: TrimState): (number, number)
		local p = st.ref.part
		local axis = flat(p.CFrame.LookVector) -- horizontal look
		local c = (p.CFrame.Position - st.node):Dot(st.out)
		local half = p.Size.Z * 0.5 * math.abs(p.CFrame.LookVector:Dot(axis)) -- ~half length (horizontal)
		return c - half, c + half
	end

	local trimmed, removed = 0, 0
	-- Move the junction-side end so that the kept part starts at horizontal distance `t` from the node.
	local function cutTo(st: TrimState, t: number): boolean
		local p = st.ref.part
		local lo, hi = endCoords(st)
		if lo >= t - 0.01 then
			return false
		end
		local newLen = hi - t
		if newLen < 0.5 then
			p:Destroy()
			removed += 1
			return true
		end
		local slopeScale = 1 / math.max(math.abs(flat(p.CFrame.LookVector):Dot(p.CFrame.LookVector)), 0.5)
		local shift = ((t + hi) * 0.5) - (lo + hi) * 0.5
		p.Size = Vector3.new(p.Size.X, p.Size.Y, newLen * slopeScale)
		p.CFrame = p.CFrame + st.out * (shift * slopeScale)
		trimmed += 1
		return true
	end

	-- Pass 1: disc clearance using the innermost lateral edge of the part.
	for _, st in ipairs(states) do
		local p = st.ref.part
		local deck = decks[st.ref.segId]
		local R = discRadius[st.nodeId]
		local lat = math.abs((p.CFrame.Position - deck.CFrame.Position):Dot(deck.CFrame.RightVector))
		local latInner = math.max(0, lat - p.Size.X * 0.5)
		local t = if latInner < R then math.sqrt(R * R - latInner * latInner) else 0
		cutTo(st, t + 0.05)
	end

	-- Pass 2: acute-junction clearance. At acute-angled junctions two arms stay close beyond the
	-- disc, so a side part can still run into the neighbouring arm. Only the OTHER ARMS OF THE SAME
	-- junction (their asphalt decks only) are obstacles, and only within a local
	-- zone around that junction. The junction-side end steps outward only while the part's own
	-- junction-side portion overlaps such an arm, so continuations of the same road and distant
	-- roads never cause trims. A part that would be left as a < 1 stud stub is removed.
	local function insideXZ(q: BasePart, x: number, z: number, margin: number): boolean
		local lp = q.CFrame:PointToObjectSpace(Vector3.new(x, q.CFrame.Position.Y, z))
		return math.abs(lp.X) < q.Size.X * 0.5 - margin and math.abs(lp.Z) < q.Size.Z * 0.5 - margin
	end

	-- Arms meeting each junction + edge parts per owner segment
	local armsOf: { [string]: { string } } = {}
	for _, nodeId in ipairs(junctionIds) do
		local list: { string } = {}
		for _, seg in ipairs(MapCatalog.RoadSegments) do
			if (seg.from == nodeId or seg.to == nodeId) and decks[seg.id] then
				table.insert(list, seg.id)
			end
		end
		armsOf[nodeId] = list
	end
	local edgesOfSeg: { [string]: { BasePart } } = {}
	for _, ref in ipairs(edges) do
		local list = edgesOfSeg[ref.segId]
		if not list then
			list = {}
			edgesOfSeg[ref.segId] = list
		end
		table.insert(list, ref.part)
	end
	local obstaclesOf: { [TrimState]: { BasePart } } = {}
	for _, st in ipairs(states) do
		local obs: { BasePart } = {}
		local isPlinth = st.ref.part.Parent ~= nil and string.find(st.ref.part.Name, "Plinth") ~= nil
		for _, armId in ipairs(armsOf[st.nodeId] or {}) do
			if armId ~= st.ref.segId then
				table.insert(obs, decks[armId])
				-- Only the neighbouring arm's asphalt deck is an obstacle: neighbouring kerbs / pavements /
				-- shoulders meeting at a corner is the intended join that links the junction collar.
			end
		end
		obstaclesOf[st] = obs
	end

	-- Single-pass scan: find the farthest (outward) conflicting sample of the part inside the junction
	-- zone, then cut the junction-side end straight to that coordinate + clearance.
	local ZONE_EXTRA = 40
	local CLEARANCE = 0.2
	local function farthestConflict(st: TrimState): number?
		local p = st.ref.part
		local zone = discRadius[st.nodeId] + ZONE_EXTRA
		local cf, size = p.CFrame, p.Size
		-- obstacles whose XZ bounding circle reaches the junction zone
		local obs: { BasePart } = {}
		for _, q in ipairs(obstaclesOf[st]) do
			if q.Parent then
				local dx, dz = q.CFrame.Position.X - st.node.X, q.CFrame.Position.Z - st.node.Z
				local qr = math.sqrt(q.Size.X * q.Size.X + q.Size.Z * q.Size.Z) * 0.5
				if math.sqrt(dx * dx + dz * dz) - qr <= zone then
					table.insert(obs, q)
				end
			end
		end
		if #obs == 0 then
			return nil
		end
		local zoneSq = zone * zone
		-- obstacle data cached as plain numbers: XZ axes, centre, half-extents (-0.05 margin), bounding circle
		local oX: { number }, oZ: { number } = {}, {}
		local oRX: { number }, oRZ: { number }, oLX: { number }, oLZ: { number } = {}, {}, {}, {}
		local oHX: { number }, oHZ: { number }, obsR2: { number } = {}, {}, {}
		for k, q in ipairs(obs) do
			local qp, rv, lv = q.CFrame.Position, q.CFrame.RightVector, q.CFrame.LookVector
			oX[k], oZ[k] = qp.X, qp.Z
			oRX[k], oRZ[k] = rv.X, rv.Z
			oLX[k], oLZ[k] = lv.X, lv.Z
			oHX[k] = q.Size.X * 0.5 - 0.05
			oHZ[k] = q.Size.Z * 0.5 - 0.05
			local qr = math.sqrt(q.Size.X * q.Size.X + q.Size.Z * q.Size.Z) * 0.5
			obsR2[k] = qr * qr
		end
		local nObs = #obs
		-- part basis in XZ (plain numbers)
		local pp, pr, pl = cf.Position, cf.RightVector, cf.LookVector
		local rxX, rxZ = pr.X, pr.Z
		local lzX, lzZ = pl.X, pl.Z
		local ox, oz = st.out.X, st.out.Z
		-- ~0.4-stud grid across the width and along the length (plus both edges/endpoints), as before
		local nx = math.max(1, math.ceil(size.X / 0.4))
		local nl = math.max(1, math.ceil(size.Z / 0.4))
		local worst: number? = nil
		for j = 0, nl do
			local lz = -size.Z * 0.5 + size.Z * j / nl
			local bx, bz = pp.X + lzX * lz, pp.Z + lzZ * lz
			for i = 0, nx do
				local lx = -size.X * 0.5 + size.X * i / nx
				local wx, wz = bx + rxX * lx, bz + rxZ * lx
				local dx, dz = wx - st.node.X, wz - st.node.Z
				if dx * dx + dz * dz <= zoneSq then
					for k = 1, nObs do
						local qx, qz = wx - oX[k], wz - oZ[k]
						if qx * qx + qz * qz <= obsR2[k] then
							local u = qx * oRX[k] + qz * oRZ[k]
							if u < oHX[k] and u > -oHX[k] then
								local v = qx * oLX[k] + qz * oLZ[k]
								if v < oHZ[k] and v > -oHZ[k] then
									local t = dx * ox + dz * oz
									if worst == nil or t > worst then
										worst = t
									end
									break
								end
							end
						end
					end
				end
			end
		end
		return worst
	end

	-- Obstacles are static asphalt decks, so at most TWO passes: the 2nd pass only re-checks the
	-- parts the 1st pass cut (the cut end can still touch the arm by the clearance amount) and stops
	-- early if nothing changed. If clearing the other arm would leave less than 1 stud of the part,
	-- the part is removed instead of leaving a stub on asphalt.
	local acuteCuts = 0
	local recut: { [TrimState]: boolean } = {}
	for pass = 1, 2 do
		local changed = false
	for _, st in ipairs(states) do
		local p = st.ref.part
		if p.Parent and (pass == 1 or recut[st]) then
			local worst = farthestConflict(st)
			if worst ~= nil then
				local lo, hi = endCoords(st)
				local target = worst + CLEARANCE
				if target >= hi - 1.0 then
					if target > lo + 0.01 then
						p:Destroy()
						removed += 1
						acuteCuts += 1
					end
				elseif target > lo + 0.01 and cutTo(st, target) then
					acuteCuts += 1
					recut[st] = true
					changed = true
				end
			end
		end
	end
		if not changed then
			break
		end
	end
	-- Pass 3: keep junction collars connected to the pavements. A pavement spans laterally from
	-- ~halfWidth to ~halfWidth + 9, so its outer band (beyond the disc radius) lies wholly outside
	-- the disc and may run on toward the junction to meet the collar ring. Where Pass 1/2 pulled a
	-- pavement back, re-add that outer band ("JunctionPavementLink") from the trimmed end to the
	-- pavement's original junction-side end, same height/slope as the pavement, unless it would
	-- enter another arm of the same junction.
	local links = 0
	for _, st in ipairs(states) do
		local p = st.ref.part
		if p.Parent and (p.Name == "PavementL" or p.Name == "PavementR") then
			local deck = decks[st.ref.segId]
			local R = discRadius[st.nodeId]
			local latSigned = (p.CFrame.Position - deck.CFrame.Position):Dot(deck.CFrame.RightVector)
			local side = if latSigned >= 0 then 1 else -1
			local latOuter = math.abs(latSigned) + p.Size.X * 0.5
			local bandInner = R + 0.05
			if latOuter > bandInner + 0.5 then
				local look = deck.CFrame.LookVector
				-- original pavement end: 2.1 past the node, on the junction side (-outward)
				local origEnd = st.node - st.out * (2.1 / math.max(Vector3.new(look.X, 0, look.Z).Magnitude, 0.5))
				local lo = endCoords(st)
				local curEnd = st.node + st.out * lo -- trimmed junction-side end (horizontal)
				local delta = curEnd - origEnd
				local len = Vector3.new(delta.X, 0, delta.Z).Magnitude / math.max(Vector3.new(look.X, 0, look.Z).Magnitude, 0.5)
				if len > 0.3 then
					local bandW = latOuter - bandInner
					local latShift = side * ((bandInner + latOuter) * 0.5 - math.abs(latSigned))
					-- centre: midway between original and trimmed end along the pavement axis, shifted outward
					-- midpoint of the link on the pavement centreline (between trimmed end and original end), shifted outward
				local endDelta = (origEnd - curEnd):Dot(look)
				local trimmedEndOnAxis = p.CFrame.Position - look * st.sign * (p.Size.Z * 0.5)
				local mid = trimmedEndOnAxis + look * (endDelta * 0.5) + deck.CFrame.RightVector * latShift
					local link = Instance.new("Part")
					link.Name = "JunctionPavementLink"
					link.Size = Vector3.new(bandW, p.Size.Y, len)
					link.CFrame = CFrame.fromMatrix(mid, p.CFrame.RightVector, p.CFrame.UpVector, -p.CFrame.LookVector)
					link.Color = p.Color
					link.Material = p.Material
					link.Anchored = true
					link.CanCollide = true
					-- Keep the link off other arms of this junction: if its junction-side end lies on another
					-- arm, pull that end back toward the trimmed pavement end (never below 0.3 studs long).
					local function linkBlocked(): boolean
						for _, armId in ipairs(armsOf[st.nodeId] or {}) do
							if armId ~= st.ref.segId then
								local q = decks[armId]
								for i = 0, 4 do
									for j = 0, 8 do
										local w = link.CFrame * Vector3.new((-0.5 + i / 4) * link.Size.X, 0, (-0.5 + j / 8) * link.Size.Z)
										if insideXZ(q, w.X, w.Z, 0.05) then
											return true
										end
									end
								end
							end
						end
						return false
					end
					-- junction-side direction along the link axis (toward the original end, i.e. the node)
					local toNode = origEnd - curEnd
					local jSign = if link.CFrame.LookVector:Dot(Vector3.new(toNode.X, 0, toNode.Z)) >= 0 then -1 else 1
					-- link local Z: LookVector = -Z, so local +Z is -LookVector
					local guard = 0
					while linkBlocked() and link.Size.Z > 0.8 and guard < 60 do
						link.Size = Vector3.new(link.Size.X, link.Size.Y, link.Size.Z - 0.5)
						link.CFrame = link.CFrame * CFrame.new(0, 0, -jSign * 0.25)
						guard += 1
					end
					if linkBlocked() or link.Size.Z < 0.3 then
						link:Destroy()
					else
						link.Parent = roadsFolder
						partCount += 1
						links += 1
					end
					end
				end
			end
		end
	print(string.format("[Trades] Junction edge trim: %d trims (%d acute-junction clearances), %d edge parts removed, %d collar pavement links added.", trimmed, acuteCuts, removed, links))
end

-- 5c. Non-junction road joints: no JointPad discs (flat or otherwise) -- adjacent sloped decks keep their
-- built-in sloped end overlap so joints share the node height with no pad lip.

-- 6. Position SpawnLocation cleanly on High Street pavement next to the Trade Van
--------------------------------------------------------------------------------

local spawnX, spawnZ = STARTER_HOUSE_X, STARTER_HOUSE_Z
local spawnY = starterHouseFloorY + 0.45
local spawnLoc = Workspace:FindFirstChildOfClass("SpawnLocation")
if not spawnLoc then
	spawnLoc = Instance.new("SpawnLocation")
	spawnLoc.Name = "SpawnLocation"
	spawnLoc.Parent = Workspace
end
if spawnLoc then
	spawnLoc.Size = Vector3.new(6, 0.5, 6)
	-- Inside Starter House facing +X toward the front doorway and Trade Van parked outside
	spawnLoc.CFrame = CFrame.lookAt(Vector3.new(spawnX, spawnY, spawnZ), Vector3.new(spawnX + 12, spawnY, spawnZ))
	spawnLoc.Anchored = true
	spawnLoc.CanCollide = false
	spawnLoc.Transparency = 1
	spawnLoc.Neutral = true
end

--------------------------------------------------------------------------------
-- OOP per-object physics: CollisionGroups + CustomPhysicalProperties + attributes
--------------------------------------------------------------------------------
local PhysicsService = game:GetService("PhysicsService")
local COLLISION_GROUPS = { "Roads", "Buildings", "Trees", "Props", "PlayerVehicle", "Traffic", "Pedestrians", "RagdollPedestrians" }
for _, g in ipairs(COLLISION_GROUPS) do
	pcall(function()
		PhysicsService:RegisterCollisionGroup(g)
	end)
end
-- Anchored walking pedestrians must never act as an infinite-mass wall for the van
pcall(function()
	PhysicsService:CollisionGroupSetCollidable("PlayerVehicle", "Pedestrians", false)
	PhysicsService:CollisionGroupSetCollidable("PlayerVehicle", "RagdollPedestrians", false)
end)

local ENTITY_PHYSICS = {
	Roads = { group = "Roads", material = "Asphalt", props = PhysicalProperties.new(2.4, 0.85, 0.1, 1, 1) },
	Buildings = { group = "Buildings", material = "Concrete", props = PhysicalProperties.new(2.4, 0.7, 0.1, 1, 1) },
	Trees = { group = "Trees", material = "Wood", props = PhysicalProperties.new(0.7, 0.6, 0.2, 1, 1) },
	Props = { group = "Props", material = "Metal", props = PhysicalProperties.new(3.0, 0.45, 0.2, 1, 1) },
}
local FOLDER_CLASS = {
	Roads = "Roads",
	Buildings = "Buildings",
	RepairBays = "Buildings",
	Landmarks = "Buildings",
	Trees = "Trees",
	RoadsideProps = "Props",
}

local function applyEntityPhysics(partOrModel: Instance, entityClass: string)
	local def = ENTITY_PHYSICS[entityClass]
	if not def then
		return
	end
	local function apply(p: BasePart)
		p.CollisionGroup = def.group
		p.CustomPhysicalProperties = def.props
		p:SetAttribute("EntityType", entityClass)
		p:SetAttribute("MaterialClass", def.material)
		p:SetAttribute("SolidCollision", p.CanCollide)
	end
	if partOrModel:IsA("BasePart") then
		apply(partOrModel)
	end
	for _, d in ipairs(partOrModel:GetDescendants()) do
		if d:IsA("BasePart") then
			apply(d)
		end
	end
	partOrModel:SetAttribute("EntityType", entityClass)
	partOrModel:SetAttribute("MaterialClass", def.material)
	partOrModel:SetAttribute("SolidCollision", true)
end

for _, folder in ipairs(city:GetChildren()) do
	local cls = FOLDER_CLASS[folder.Name]
	if cls then
		applyEntityPhysics(folder, cls)
		folder:SetAttribute("EntityType", cls .. "Folder")
	end
end

local builtParts = 0
for _, d in ipairs(city:GetDescendants()) do
	if d:IsA("BasePart") then
		builtParts += 1
	end
end
ReplicatedStorage:SetAttribute("WorldExpectedParts", builtParts)
ReplicatedStorage:SetAttribute("CityReady", true)

-- MOD-28 loading-screen milestones (Workspace attributes replicate to every client, including
-- players who join later, so a late joiner reads the finished state immediately).
local workspaceParts = 0
for _, d in ipairs(Workspace:GetDescendants()) do
	if d:IsA("BasePart") then
		workspaceParts += 1
	end
end
Workspace:SetAttribute("TradesCityPartCount", workspaceParts) -- set BEFORE the ready flag
Workspace:SetAttribute("TradesCityReady", true)
setLoad(80, "Spawning Traffic & Pedestrians")
refreshWorldReady()

print(string.format("[Trades] CityBuilder complete (4,000x4,000): %d anchored parts, %d curved road segments (%d terrain Air carves), solid embankments & foundation plinths.", partCount, #MapCatalog.RoadSegments, roadAirCarveCount))
end)
