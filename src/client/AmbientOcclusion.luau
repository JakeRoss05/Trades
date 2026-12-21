--!strict
-- AmbientOcclusion.luau (client module)
-- Lightweight, zero-asset procedural contact AO for Trades.
--  * Static stepped warm-charcoal rim bands around the base of buildings, landmarks and repair bays,
--    laid on their foundation pads so blocky structures feel seated on the ground.
--  * Distance-pooled soft blob shadows under nearby trees / streetlamps / poles and vehicles.
-- All AO parts are anchored, non-colliding, non-queryable (never blocks suspension / camera rays),
-- non-touchable and never cast shadows.

local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("AtmosphereConfig"))
local MapCatalog = require(Shared:WaitForChild("MapCatalog"))

local AO = Config.AO

local AmbientOcclusion = {}

local rootFolder: Folder? = nil
local staticFolder: Folder? = nil
local poolFolder: Folder? = nil
local staticCount = 0
local lastStaticStrength = -1

local function getRoot(): Folder
	local f = rootFolder
	if f and f.Parent then
		return f
	end
	local existing = Workspace:FindFirstChild("TradesAtmosphereFX")
	local folder: Folder
	if existing and existing:IsA("Folder") then
		folder = existing
	else
		folder = Instance.new("Folder")
		folder.Name = "TradesAtmosphereFX"
		folder.Parent = Workspace
	end
	rootFolder = folder
	return folder
end

local function getSubFolder(name: string): Folder
	local root = getRoot()
	local existing = root:FindFirstChild(name)
	if existing and existing:IsA("Folder") then
		return existing
	end
	local f = Instance.new("Folder")
	f.Name = name
	f.Parent = root
	return f
end

local function makeAOPart(name: string, parent: Instance): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.SmoothPlastic
	p.Color = AO.Color
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

--------------------------------------------------------------------------------
-- Static base rims
--------------------------------------------------------------------------------

-- Building bodies -> their foundation pad (parts are flat siblings inside TradesCity folders)
local BODY_TO_BASE: { [string]: string } = {
	TradesHQBase = "TradesHQPlinth",
	TownhouseBody = "TownhouseFoundation",
	VillaBody = "VillaPad",
	BarnBody = "BarnPad",
}

local LANDMARK_BASES: { [string]: boolean } = {
	OverlookDeck = true,
	PinecrestTransformerPad = true,
	EastbrookFuelPad = true,
	EastbrookPumpPad = true,
	SubstationPad = true,
}

local function findNearestBase(bases: { BasePart }, pos: Vector3, maxDist: number): BasePart?
	local best: BasePart? = nil
	local bestD = maxDist
	for _, b in ipairs(bases) do
		local d = (Vector3.new(b.Position.X - pos.X, 0, b.Position.Z - pos.Z)).Magnitude
		if d < bestD then
			bestD = d
			best = b
		end
	end
	return best
end

local function collectByName(folder: Instance?, predicate: (string) -> boolean): { BasePart }
	local out: { BasePart } = {}
	if not folder then
		return out
	end
	for _, c in ipairs(folder:GetChildren()) do
		if c:IsA("BasePart") and predicate(c.Name) then
			table.insert(out, c)
		end
	end
	return out
end

--- Lay a stepped rim around a rectangular footprint, lying in the supporting surface's own plane.
-- surfaceCF: CFrame located on the supporting surface (top face centre), oriented like that surface,
-- so tilted / sloped pads carry the rim with them instead of downhill edges sinking.
-- centre: footprint centre (projected onto the surface plane), halfX/halfZ: footprint half extents.
local function buildRim(surfaceCF: CFrame, centre: Vector3, halfX: number, halfZ: number)
	local folder = staticFolder
	if not folder then
		return
	end
	local steps = math.max(1, AO.RimSteps)
	local up = surfaceCF.UpVector
	local right = surfaceCF.RightVector
	local look = surfaceCF.LookVector
	-- Project the footprint centre onto the surface plane, then lift slightly along the surface normal
	local planeCentre = centre - up * (centre - surfaceCF.Position):Dot(up)
	local origin = planeCentre + up * (AO.RimLift + AO.RimThickness * 0.5)
	local stepW = AO.RimWidth / steps

	for i = 1, steps do
		if staticCount + 4 > AO.MaxStaticRims then
			return
		end
		local alpha = if steps > 1 then (i - 1) / (steps - 1) else 0
		local transparency = AO.RimInnerTransparency + (AO.RimOuterTransparency - AO.RimInnerTransparency) * alpha
		local inner = (i - 1) * stepW
		local outer = i * stepW
		local mid = (inner + outer) * 0.5

		-- Front / back bands (along local X), extended to cover the corners of this step
		for _, s in ipairs({ -1, 1 }) do
			local pos = origin + look * (s * (halfZ + mid))
			local p = makeAOPart("AORim", folder)
			p.Size = Vector3.new((halfX + outer) * 2, AO.RimThickness, stepW)
			p.CFrame = CFrame.fromMatrix(pos, right, up)
			p.Transparency = 1 - (1 - transparency) * strength
			p:SetAttribute("AOBase", transparency)
			staticCount += 1
		end
		-- Left / right bands (along local Z), spanning only the footprint depth so corners aren't doubled
		for _, s in ipairs({ -1, 1 }) do
			local pos = origin + right * (s * (halfX + mid))
			local p = makeAOPart("AORim", folder)
			p.Size = Vector3.new(stepW, AO.RimThickness, halfZ * 2)
			p.CFrame = CFrame.fromMatrix(pos, right, up)
			p.Transparency = 1 - (1 - transparency) * strength
			p:SetAttribute("AOBase", transparency)
			staticCount += 1
		end
	end
end

local function topFaceCF(part: BasePart): CFrame
	return part.CFrame * CFrame.new(0, part.Size.Y * 0.5, 0)
end

local function bottomFaceCF(part: BasePart): CFrame
	return part.CFrame * CFrame.new(0, -part.Size.Y * 0.5, 0)
end

local function rimForBody(body: BasePart, bases: { BasePart })
	local base = findNearestBase(bases, body.Position, 3)
	local surfaceCF: CFrame
	if base then
		surfaceCF = topFaceCF(base)
	else
		surfaceCF = bottomFaceCF(body)
	end
	-- Body bottom should be at/near the surface; otherwise fall back to the body's own bottom face
	local bodyBottomCF = bottomFaceCF(body)
	if math.abs((bodyBottomCF.Position - surfaceCF.Position):Dot(surfaceCF.UpVector)) > 3 then
		surfaceCF = bodyBottomCF
	end
	buildRim(surfaceCF, body.Position, body.Size.X * 0.5, body.Size.Z * 0.5)
end

local function rimForPad(pad: BasePart)
	buildRim(topFaceCF(pad) + pad.CFrame.UpVector * 0.01, pad.Position, pad.Size.X * 0.5, pad.Size.Z * 0.5)
end

function AmbientOcclusion.BuildStatic()
	if staticFolder then
		staticFolder:ClearAllChildren()
	end
	staticFolder = getSubFolder("ContactAO")
	staticCount = 0
	lastStaticStrength = -1

	local city = Workspace:FindFirstChild("TradesCity")
	if not city then
		return 0
	end

	local buildings = city:FindFirstChild("Buildings")
	if buildings then
		local baseLists: { [string]: { BasePart } } = {}
		for _, baseName in pairs(BODY_TO_BASE) do
			baseLists[baseName] = collectByName(buildings, function(n)
				return n == baseName
			end)
		end
		for _, c in ipairs(buildings:GetChildren()) do
			if c:IsA("BasePart") then
				local baseName = BODY_TO_BASE[c.Name]
				if baseName then
					rimForBody(c, baseLists[baseName] or {})
				end
			end
		end
	end

	local landmarks = city:FindFirstChild("Landmarks")
	if landmarks then
		for _, c in ipairs(landmarks:GetChildren()) do
			if c:IsA("BasePart") and (LANDMARK_BASES[c.Name] or string.sub(c.Name, 1, 13) == "ContainerPad_") then
				rimForPad(c)
			end
		end
	end

	local bays = city:FindFirstChild("RepairBays")
	if bays then
		for _, bay in ipairs(bays:GetChildren()) do
			local pad = bay:FindFirstChild("Pad")
			if pad and pad:IsA("BasePart") then
				rimForPad(pad)
			end
		end
	end

	return staticCount
end

--------------------------------------------------------------------------------
-- Distance-pooled blob shadows (props + vehicles)
--------------------------------------------------------------------------------

type Blob = { outer: Part, inner: Part }

type Target = {
	key: Instance,
	pos: Vector3, -- ground contact centre
	radius: number,
	length: number?, -- vehicles: extent along facing
	look: Vector3?,
	dist: number,
}

local propPool: { Blob } = {}
local vehiclePool: { Blob } = {}
local propTargets: { { part: BasePart, radius: number, groundY: number } } = {}
local vehicleModels: { Model } = {}
local strength = 1 -- weather / time-of-day multiplier (overcast = softer contact AO)

local function makeBlob(name: string): Blob
	local folder = poolFolder :: Folder
	local outer = makeAOPart(name .. "Outer", folder)
	outer.Shape = Enum.PartType.Cylinder
	outer.Transparency = 1
	local inner = makeAOPart(name .. "Inner", folder)
	inner.Shape = Enum.PartType.Cylinder
	inner.Transparency = 1
	return { outer = outer, inner = inner }
end

local function placeBlob(blob: Blob, t: Target, baseTransparency: number)
	local s = math.clamp(strength, 0, 1)
	local outerT = 1 - (1 - math.min(0.9, baseTransparency + 0.1)) * s
	local innerT = 1 - (1 - baseTransparency) * s
	local y = t.pos.Y + 0.05
	-- Cylinder axis is local X: lay it flat (local X = world up). For vehicles, local Y follows facing.
	local pos = Vector3.new(t.pos.X, y, t.pos.Z)
	local rot: CFrame
	if t.look then
		local look = t.look :: Vector3
		rot = CFrame.fromMatrix(pos, Vector3.yAxis, look, Vector3.yAxis:Cross(look))
	else
		rot = CFrame.new(pos) * CFrame.Angles(0, 0, math.rad(90))
	end
	local len = t.length or t.radius * 2
	blob.outer.Size = Vector3.new(0.04, (if t.length then len * 1.12 else t.radius * 2.3), t.radius * 2.3)
	blob.outer.CFrame = rot
	blob.outer.Transparency = outerT
	blob.inner.Size = Vector3.new(0.06, (if t.length then len * 0.92 else t.radius * 1.45), t.radius * 1.45)
	blob.inner.CFrame = rot * CFrame.new(0.01, 0, 0)
	blob.inner.Transparency = innerT
end

local function hideBlob(blob: Blob)
	blob.outer.Transparency = 1
	blob.inner.Transparency = 1
end

--- Sets contact AO strength (0..1). Pooled blobs pick it up on their next refresh; static rims are
--- updated here, but only when the change is visible enough to matter (avoids churn).
function AmbientOcclusion.SetStrength(v: number)
	strength = math.clamp(v, 0, 1)
	if math.abs(strength - lastStaticStrength) < 0.015 or not staticFolder then
		return
	end
	lastStaticStrength = strength
	for _, c in ipairs(staticFolder:GetChildren()) do
		if c:IsA("BasePart") then
			local base = c:GetAttribute("AOBase")
			if typeof(base) == "number" then
				c.Transparency = 1 - (1 - base) * strength
			end
		end
	end
end

--- Cache prop candidates (trees, lamp posts, utility poles). Call once after WorldReady.
function AmbientOcclusion.IndexProps()
	table.clear(propTargets)
	local city = Workspace:FindFirstChild("TradesCity")
	if not city then
		return 0
	end
	local trees = city:FindFirstChild("Trees")
	if trees then
		for _, c in ipairs(trees:GetChildren()) do
			if c:IsA("BasePart") and c.Name == "Trunk" then
				local gy = MapCatalog.GetTerrainHeight(c.Position.X, c.Position.Z)
				table.insert(propTargets, { part = c, radius = math.max(2.2, c.Size.X * 1.25), groundY = gy })
			end
		end
	end
	local props = city:FindFirstChild("RoadsideProps")
	if props then
		for _, c in ipairs(props:GetChildren()) do
			if c:IsA("BasePart") and (c.Name == "LampPost" or c.Name == "UtilityPole") then
				local gy = c.Position.Y - c.Size.Y * 0.5
				table.insert(propTargets, { part = c, radius = if c.Name == "LampPost" then 1.5 else 1.8, groundY = gy + 0.25 })
			end
		end
	end
	return #propTargets
end

function AmbientOcclusion.InitPools()
	poolFolder = getSubFolder("PooledAO")
	for i = 1, AO.MaxPropShadows do
		propPool[i] = makeBlob("PropAO")
	end
	for i = 1, AO.MaxVehicleShadows do
		vehiclePool[i] = makeBlob("VehicleAO")
	end
end

local function refreshVehicles()
	table.clear(vehicleModels)
	local van = Workspace:FindFirstChild("ElectriciansTradeVan")
	if van and van:IsA("Model") then
		table.insert(vehicleModels, van)
	end
	local traffic = Workspace:FindFirstChild("TradesTraffic")
	if traffic then
		for _, m in ipairs(traffic:GetChildren()) do
			if m:IsA("Model") then
				table.insert(vehicleModels, m)
			end
		end
	end
end

local refreshCounter = 0

-- Single reusable RaycastParams (filters updated only when they change)
local sharedRayParams = RaycastParams.new()
sharedRayParams.FilterType = Enum.RaycastFilterType.Exclude
local currentFilterKey: Instance? = nil
local propFilterApplied = false

local function usePropFilter()
	if not propFilterApplied then
		sharedRayParams.FilterDescendantsInstances = { getRoot() }
		propFilterApplied = true
		currentFilterKey = nil
	end
end

local function useVehicleFilter(vehicle: Instance)
	if currentFilterKey ~= vehicle then
		sharedRayParams.FilterDescendantsInstances = { vehicle, getRoot() }
		currentFilterKey = vehicle
		propFilterApplied = false
	end
end

--- Refresh pooled shadows around a focus position (camera). Throttled by the caller.
function AmbientOcclusion.UpdatePool(focus: Vector3)
	if not poolFolder then
		return
	end
	refreshCounter += 1
	if refreshCounter % 10 == 1 then
		refreshVehicles()
	end

	local r2 = AO.PoolRadius * AO.PoolRadius

	-- Props
	local picked: { Target } = {}
	for _, pt in ipairs(propTargets) do
		local p = pt.part
		if p.Parent then
			local dx = p.Position.X - focus.X
			local dz = p.Position.Z - focus.Z
			local d2 = dx * dx + dz * dz
			if d2 < r2 then
				-- Seat the blob on whatever surface is actually under the prop (pavement, terrain, slope)
				local gy = pt.groundY
				usePropFilter()
				-- Offset beside the prop so the ray never starts inside its trunk / post
				local ox = p.Position.X + p.Size.X * 0.5 + 0.8
				local hit = Workspace:Raycast(Vector3.new(ox, pt.groundY + 6, p.Position.Z), Vector3.new(0, -14, 0), sharedRayParams)
				if hit and hit.Instance ~= p and math.abs(hit.Position.Y - pt.groundY) < 5 then
					gy = hit.Position.Y
				end
				table.insert(picked, {
					key = p,
					pos = Vector3.new(p.Position.X, gy, p.Position.Z),
					radius = pt.radius,
					dist = d2,
				})
			end
		end
	end
	table.sort(picked, function(a, b)
		return a.dist < b.dist
	end)
	for i, blob in ipairs(propPool) do
		local t = picked[i]
		if t then
			placeBlob(blob, t, 0.66)
		else
			hideBlob(blob)
		end
	end

	-- Vehicles
	local vpicked: { Target } = {}
	for _, m in ipairs(vehicleModels) do
		if m.Parent then
			local ok, cf, size = pcall(function()
				return m:GetBoundingBox()
			end)
			if ok and cf and size then
				local dx = cf.Position.X - focus.X
				local dz = cf.Position.Z - focus.Z
				local d2 = dx * dx + dz * dz
				if d2 < r2 then
					local look = Vector3.new(cf.LookVector.X, 0, cf.LookVector.Z)
					if look.Magnitude < 1e-3 then
						look = Vector3.zAxis
					end
					table.insert(vpicked, {
						key = m,
						pos = Vector3.new(cf.Position.X, cf.Position.Y - size.Y * 0.5, cf.Position.Z),
						radius = math.max(2, size.X * 0.5),
						length = math.max(4, size.Z),
						look = look.Unit,
						dist = d2,
					})
				end
			end
		end
	end
	table.sort(vpicked, function(a, b)
		return a.dist < b.dist
	end)
	for i, blob in ipairs(vehiclePool) do
		local t = vpicked[i]
		if t then
			-- Raycast down to find the surface under the vehicle (ignore the vehicle itself)
			useVehicleFilter(t.key)
			local hit = Workspace:Raycast(t.pos + Vector3.new(0, 3, 0), Vector3.new(0, -12, 0), sharedRayParams)
			if hit then
				t.pos = Vector3.new(t.pos.X, hit.Position.Y, t.pos.Z)
			end
			placeBlob(blob, t, 0.58)
		else
			hideBlob(blob)
		end
	end
end

return AmbientOcclusion
