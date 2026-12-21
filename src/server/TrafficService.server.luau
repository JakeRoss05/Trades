--!strict
-- TrafficService.server.luau
-- Spawns 34 varied AI traffic vehicles driving along MapCatalog's 4,000 x 4,000 winding 3D roads
-- with smart player-proximity pooling, lane offsets, hill pitch, smooth junction turns,
-- reactive AI drivers (wrong-way & reckless-cutoff detection, horn blasts, rapid headlight
-- flashes, brake-light flare, emergency evasive swerves with tire screech & body roll,
-- emergency hard-braking, and high-speed panic loss-of-control spin-out crashes), plus full
-- 6-zone physics crash deconstruction via VehicleDamage.

local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapCatalog = require(Shared:WaitForChild("MapCatalog"))
local VehicleDamage = require(Shared:WaitForChild("VehicleDamage"))

local TRAFFIC_COUNT = 34
local POOL_MAX_DIST = 1150
local POOL_MIN_SPAWN = 350
local POOL_MAX_SPAWN = 850
local POOL_SAFE_BUBBLE = 140

local existing = Workspace:FindFirstChild("TradesTraffic")
if existing then
	existing:Destroy()
end

local trafficFolder = Instance.new("Folder")
trafficFolder.Name = "TradesTraffic"
trafficFolder.Parent = Workspace

--------------------------------------------------------------------------------
-- Deterministic PRNG & Vehicle Archetypes
--------------------------------------------------------------------------------

local rng = 42424242
local function rand(): number
	rng = (rng * 1664525 + 1013904223) % 4294967296
	return rng / 4294967296
end

local function randRange(a: number, b: number): number
	return a + (b - a) * rand()
end

local function pick<T>(list: { T }): T
	return list[math.floor(rand() * #list) + 1]
end

type Archetype = {
	kind: string,
	width: number,
	length: number,
	cabinH: number,
	cruiseSpeed: number,
}

local ARCHETYPES: { Archetype } = {
	{ kind = "Sedan", width = 6.2, length = 14.0, cabinH = 2.6, cruiseSpeed = 35 },
	{ kind = "Hatchback", width = 5.9, length = 12.2, cabinH = 2.7, cruiseSpeed = 33 },
	{ kind = "SUV", width = 6.6, length = 15.2, cabinH = 3.2, cruiseSpeed = 32 },
	{ kind = "Pickup", width = 6.6, length = 16.0, cabinH = 2.9, cruiseSpeed = 31 },
	{ kind = "Van", width = 6.8, length = 16.4, cabinH = 3.8, cruiseSpeed = 29 },
	{ kind = "WorkTruck", width = 7.2, length = 18.2, cabinH = 3.9, cruiseSpeed = 27 },
}

local CAR_COLOURS = {
	Color3.fromRGB(186, 48, 46),
	Color3.fromRGB(44, 86, 148),
	Color3.fromRGB(224, 228, 232),
	Color3.fromRGB(54, 58, 66),
	Color3.fromRGB(48, 118, 76),
	Color3.fromRGB(198, 144, 48),
	Color3.fromRGB(118, 126, 136),
	Color3.fromRGB(92, 62, 116),
	Color3.fromRGB(42, 126, 144),
	Color3.fromRGB(168, 92, 48),
}

local segments = MapCatalog.RoadSegments
local segmentsByNode: { [string]: { number } } = {}
local segMidpoints: { Vector3 } = {}
for i, seg in ipairs(segments) do
	if not segmentsByNode[seg.from] then
		segmentsByNode[seg.from] = {}
	end
	if not segmentsByNode[seg.to] then
		segmentsByNode[seg.to] = {}
	end
	table.insert(segmentsByNode[seg.from], i)
	table.insert(segmentsByNode[seg.to], i)
	segMidpoints[i] = (seg.startPos + seg.endPos) * 0.5
end

--------------------------------------------------------------------------------
-- AI Vehicle Construction & Damage Visuals
--------------------------------------------------------------------------------

type ReactionState = "Cruise" | "Swerve" | "HardBrake"

type TrafficCar = {
	model: Model,
	chassis: BasePart,
	archetype: Archetype,
	segIndex: number,
	segDir: number,
	segT: number,
	speed: number,
	targetSpeed: number,
	crashed: boolean,
	wreckTimer: number,
	damage: VehicleDamage.DamageState,
	frontBumper: BasePart?,
	rearBumper: BasePart?,
	bonnet: BasePart?,
	windshield: BasePart?,
	headlightL: BasePart?,
	headlightR: BasePart?,
	taillightL: BasePart?,
	taillightR: BasePart?,
	wheels: { [string]: BasePart },
	smokeEmitter: ParticleEmitter,
	steamEmitter: ParticleEmitter,
	tireSmokeEmitter: ParticleEmitter,
	hornSound: Sound,
	crashSound: Sound,
	screechSound: Sound,
	hornCooldown: number,
	hazardTimer: number,
	lastHitTime: number,
	-- Reactive driving fields
	reactionState: ReactionState,
	reactionTimer: number,
	reactionCooldown: number,
	swerveOffset: number,
	targetSwerveOffset: number,
	swerveRoll: number,
	flashTimer: number,
	poolCheckAccum: number,
	blockedTimer: number,
}

local function weldPart(chassis: BasePart, part: BasePart)
	local w = Instance.new("WeldConstraint")
	w.Part0 = chassis
	w.Part1 = part
	w.Parent = part
end

local function detachAsDebris(part: BasePart?, impulse: Vector3)
	if not part or not part.Parent then
		return
	end
	for _, c in ipairs(part:GetChildren()) do
		if c:IsA("WeldConstraint") or c:IsA("Weld") then
			c:Destroy()
		end
	end
	part.Anchored = false
	part.CanCollide = true
	part.Parent = Workspace
	part.AssemblyLinearVelocity = impulse + Vector3.new(randRange(-8, 8), randRange(6, 14), randRange(-8, 8))
	part.AssemblyAngularVelocity = Vector3.new(randRange(-8, 8), randRange(-8, 8), randRange(-8, 8))
	Debris:AddItem(part, 14)
end

local HEADLIGHT_NORMAL = Color3.fromRGB(255, 246, 214)
local HEADLIGHT_FLASH = Color3.fromRGB(255, 255, 255)
local HEADLIGHT_DIM = Color3.fromRGB(96, 92, 82)
local HEADLIGHT_BROKEN = Color3.fromRGB(30, 32, 36)

local function buildTrafficCar(index: number, forcedSegIdx: number?, forcedDir: number?): TrafficCar
	local arch = pick(ARCHETYPES)
	local colour = pick(CAR_COLOURS)
	local model = Instance.new("Model")
	model.Name = "AI_" .. arch.kind .. "_" .. tostring(index)
	model:SetAttribute("IsTrafficVehicle", true)

-- OOP per-object physics (Traffic)
local PhysicsService = game:GetService("PhysicsService")
for _, g in ipairs({ "Roads", "Buildings", "Trees", "Props", "PlayerVehicle", "Traffic", "Pedestrians", "RagdollPedestrians" }) do
	pcall(function()
		PhysicsService:RegisterCollisionGroup(g)
	end)
end
pcall(function()
	PhysicsService:CollisionGroupSetCollidable("PlayerVehicle", "Pedestrians", false)
	PhysicsService:CollisionGroupSetCollidable("PlayerVehicle", "RagdollPedestrians", false)
end)
local ENTITY_PROPS = PhysicalProperties.new(1.8, 0.6, 0.15, 1, 1)
local function applyEntityPhysics(partOrModel: Instance, collisionGroup: string?)
	local grp = collisionGroup or "Traffic"
	local function apply(p: BasePart)
		p.CollisionGroup = grp
		p.CustomPhysicalProperties = ENTITY_PROPS
		p:SetAttribute("EntityType", "Traffic")
		p:SetAttribute("MaterialClass", "Metal")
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
	partOrModel:SetAttribute("EntityType", "Traffic")
	partOrModel:SetAttribute("MaterialClass", "Metal")
	partOrModel:SetAttribute("SolidCollision", true)
end

	model.Parent = trafficFolder

	local w = arch.width
	local l = arch.length

	local chassis = Instance.new("Part")
	chassis.Name = "Chassis"
	chassis.Size = Vector3.new(w, 2.2, l)
	chassis.Color = colour
	chassis.Material = Enum.Material.SmoothPlastic
	chassis.Anchored = true
	chassis.CanCollide = true
	chassis.CustomPhysicalProperties = PhysicalProperties.new(3.2, 0.4, 0.1, 1, 1)
	chassis.TopSurface = Enum.SurfaceType.Smooth
	chassis.BottomSurface = Enum.SurfaceType.Smooth
	chassis.Parent = model
	model.PrimaryPart = chassis

	local function subPart(
		name: string,
		size: Vector3,
		offset: CFrame,
		col: Color3,
		mat: Enum.Material?,
		trans: number?
	): Part
		local p = Instance.new("Part")
		p.Name = name
		p.Size = size
		p.CFrame = chassis.CFrame * offset
		p.Color = col
		p.Material = mat or Enum.Material.SmoothPlastic
		p.Transparency = trans or 0
		p.Anchored = false
		p.CanCollide = false
		p.Massless = true
		p.TopSurface = Enum.SurfaceType.Smooth
		p.BottomSurface = Enum.SurfaceType.Smooth
		p.Parent = model
		weldPart(chassis, p)
		return p
	end

	-- Cabin & driver silhouette with face
	local cabinLen = if arch.kind == "Pickup" then l * 0.36 elseif arch.kind == "Van" or arch.kind == "WorkTruck" then l * 0.68 else l * 0.52
	local cabinZ = if arch.kind == "Van" then 0.9 elseif arch.kind == "WorkTruck" then -0.8 else 0.4
	subPart("Cabin", Vector3.new(w - 0.5, arch.cabinH, cabinLen), CFrame.new(0, 1.1 + arch.cabinH * 0.5, cabinZ), colour, Enum.Material.SmoothPlastic)

	-- Clean, flush, dark-tinted glass windows fitted accurately to every archetype's cabin (no protruding angles!)
	local cabinW = w - 0.5
	local glassCol = Color3.fromRGB(28, 36, 48)
	local glassY = 1.1 + arch.cabinH * 0.52
	local glassH = arch.cabinH * 0.66

	local windshield = subPart(
		"Windshield",
		Vector3.new(cabinW - 0.5, glassH, 0.12),
		CFrame.new(0, glassY, cabinZ - cabinLen * 0.5 - 0.04),
		glassCol,
		Enum.Material.Glass,
		0.25
	)
	subPart(
		"RearWindow",
		Vector3.new(cabinW - 0.6, glassH * 0.92, 0.12),
		CFrame.new(0, glassY, cabinZ + cabinLen * 0.5 + 0.04),
		glassCol,
		Enum.Material.Glass,
		0.25
	)
	subPart(
		"SideWindowL",
		Vector3.new(0.12, glassH * 0.90, math.max(1.8, cabinLen - 0.85)),
		CFrame.new(-(cabinW * 0.5 + 0.04), glassY, cabinZ),
		glassCol,
		Enum.Material.Glass,
		0.25
	)
	subPart(
		"SideWindowR",
		Vector3.new(0.12, glassH * 0.90, math.max(1.8, cabinLen - 0.85)),
		CFrame.new(cabinW * 0.5 + 0.04, glassY, cabinZ),
		glassCol,
		Enum.Material.Glass,
		0.25
	)

	local bonnet = subPart("Bonnet", Vector3.new(w - 0.3, 0.5, l * 0.26), CFrame.new(0, 1.15, -l * 0.34), colour, Enum.Material.SmoothPlastic)
	local frontBumper = subPart("FrontBumper", Vector3.new(w + 0.1, 1.0, 0.8), CFrame.new(0, -0.5, -l * 0.5 - 0.25), Color3.fromRGB(36, 38, 44), Enum.Material.Metal)
	local rearBumper = subPart("RearBumper", Vector3.new(w + 0.1, 1.0, 0.8), CFrame.new(0, -0.5, l * 0.5 + 0.25), Color3.fromRGB(36, 38, 44), Enum.Material.Metal)

	local headlightL = subPart("HeadlightL", Vector3.new(1.1, 0.65, 0.3), CFrame.new(-w * 0.34, 0.2, -l * 0.5 - 0.05), HEADLIGHT_NORMAL, Enum.Material.Neon)
	local headlightR = subPart("HeadlightR", Vector3.new(1.1, 0.65, 0.3), CFrame.new(w * 0.34, 0.2, -l * 0.5 - 0.05), HEADLIGHT_NORMAL, Enum.Material.Neon)
	local taillightL = subPart("TaillightL", Vector3.new(1.1, 0.65, 0.3), CFrame.new(-w * 0.34, 0.2, l * 0.5 + 0.05), Color3.fromRGB(186, 26, 26), Enum.Material.Neon)
	local taillightR = subPart("TaillightR", Vector3.new(1.1, 0.65, 0.3), CFrame.new(w * 0.34, 0.2, l * 0.5 + 0.05), Color3.fromRGB(186, 26, 26), Enum.Material.Neon)

	local wheels: { [string]: BasePart } = {}
	local wheelDefs = {
		{ id = "TireFL", x = -w * 0.48, z = -l * 0.32 },
		{ id = "TireFR", x = w * 0.48, z = -l * 0.32 },
		{ id = "TireRL", x = -w * 0.48, z = l * 0.32 },
		{ id = "TireRR", x = w * 0.48, z = l * 0.32 },
	}
	for _, wd in ipairs(wheelDefs) do
		local wh = Instance.new("Part")
		wh.Name = wd.id
		wh.Shape = Enum.PartType.Cylinder
		wh.Size = Vector3.new(1.1, 2.7, 2.7)
		wh.CFrame = chassis.CFrame * CFrame.new(wd.x, -1.0, wd.z)
		wh.Color = Color3.fromRGB(26, 28, 32)
		wh.Material = Enum.Material.Rubber
		wh.Anchored = false
		wh.CanCollide = false
		wh.Massless = true
		wh.Parent = model
		weldPart(chassis, wh)
		wheels[wd.id] = wh
	end

	-- Steam & smoke emitters on front engine
	local steam = Instance.new("ParticleEmitter")
	steam.Name = "RadiatorSteam"
	steam.Enabled = false
	steam.Color = ColorSequence.new(Color3.fromRGB(235, 240, 246))
	steam.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.8), NumberSequenceKeypoint.new(1, 3.2) })
	steam.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.45), NumberSequenceKeypoint.new(1, 1) })
	steam.Lifetime = NumberRange.new(0.8, 1.4)
	steam.Rate = 18
	steam.Speed = NumberRange.new(3, 7)
	steam.Parent = bonnet

	local smoke = Instance.new("ParticleEmitter")
	smoke.Name = "EngineSmoke"
	smoke.Enabled = false
	smoke.Color = ColorSequence.new(Color3.fromRGB(48, 50, 56))
	smoke.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.2), NumberSequenceKeypoint.new(1, 4.8) })
	smoke.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.3), NumberSequenceKeypoint.new(1, 1) })
	smoke.Lifetime = NumberRange.new(1.2, 2.0)
	smoke.Rate = 24
	smoke.Speed = NumberRange.new(4, 9)
	smoke.Parent = bonnet

	-- Brief white tire-smoke puff for emergency braking & evasive swerves
	local tireSmoke = Instance.new("ParticleEmitter")
	tireSmoke.Name = "TireSmoke"
	tireSmoke.Enabled = false
	tireSmoke.Color = ColorSequence.new(Color3.fromRGB(228, 232, 236))
	tireSmoke.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.9), NumberSequenceKeypoint.new(1, 3.4) })
	tireSmoke.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.42), NumberSequenceKeypoint.new(1, 1) })
	tireSmoke.Lifetime = NumberRange.new(0.4, 0.8)
	tireSmoke.Speed = NumberRange.new(2, 6)
	tireSmoke.SpreadAngle = Vector2.new(45, 45)
	tireSmoke.Parent = chassis

	local hornSound = Instance.new("Sound")
	hornSound.SoundId = "rbxassetid://9114221580"
	hornSound.Volume = 0.55
	hornSound.PlaybackSpeed = randRange(0.92, 1.12)
	hornSound.RollOffMaxDistance = 120
	hornSound.Parent = chassis

	local crashSound = Instance.new("Sound")
	crashSound.SoundId = "rbxassetid://9116772975"
	crashSound.Volume = 0.72
	crashSound.RollOffMaxDistance = 135
	crashSound.Parent = chassis

	local screechSound = Instance.new("Sound")
	screechSound.SoundId = "rbxassetid://9114221735"
	screechSound.Volume = 0.48
	screechSound.PlaybackSpeed = randRange(0.95, 1.15)
	screechSound.RollOffMaxDistance = 110
	screechSound.Parent = chassis

	local segIdx = forcedSegIdx or (((index - 1) * 11) % #segments + 1)
	local dir = forcedDir or (if index % 2 == 0 then 1 else -1)
	local damage = VehicleDamage.CreateFreshState()
	VehicleDamage.WriteAttributes(model, damage)
	applyEntityPhysics(model)

	return {
		model = model,
		chassis = chassis,
		archetype = arch,
		segIndex = segIdx,
		segDir = dir,
		segT = randRange(0.15, 0.85),
		speed = arch.cruiseSpeed * 0.7,
		targetSpeed = arch.cruiseSpeed,
		crashed = false,
		wreckTimer = 0,
		damage = damage,
		frontBumper = frontBumper,
		rearBumper = rearBumper,
		bonnet = bonnet,
		windshield = windshield,
		headlightL = headlightL,
		headlightR = headlightR,
		taillightL = taillightL,
		taillightR = taillightR,
		wheels = wheels,
		smokeEmitter = smoke,
		steamEmitter = steam,
		tireSmokeEmitter = tireSmoke,
		hornSound = hornSound,
		crashSound = crashSound,
		screechSound = screechSound,
		hornCooldown = 0,
		hazardTimer = 0,
		lastHitTime = 0,
		reactionState = "Cruise",
		reactionTimer = 0,
		reactionCooldown = 0,
		swerveOffset = 0,
		targetSwerveOffset = 0,
		swerveRoll = 0,
		flashTimer = 0,
		poolCheckAccum = randRange(0, 0.6),
		blockedTimer = 0,
	}
end

local function applyTrafficDamageVisuals(car: TrafficCar, hitVel: Vector3)
	local d = car.damage
	if d.FrontEngine < 45 and car.frontBumper and car.frontBumper.Parent == car.model then
		detachAsDebris(car.frontBumper, hitVel * 0.5)
		car.frontBumper = nil
	end
	if d.RearBody < 45 and car.rearBumper and car.rearBumper.Parent == car.model then
		detachAsDebris(car.rearBumper, hitVel * 0.5)
		car.rearBumper = nil
	end
	if d.FrontEngine < 65 then
		if car.headlightL then
			car.headlightL.Color = HEADLIGHT_BROKEN
			car.headlightL.Material = Enum.Material.Glass
		end
		if car.headlightR then
			car.headlightR.Color = HEADLIGHT_BROKEN
			car.headlightR.Material = Enum.Material.Glass
		end
	end
	if d.Glass < 60 and car.windshield then
		car.windshield.Color = Color3.fromRGB(64, 70, 76)
		car.windshield.Transparency = 0.12
	end
	if d.FrontEngine < 35 and car.bonnet and car.bonnet.Parent == car.model then
		detachAsDebris(car.bonnet, hitVel * 0.4 + Vector3.new(0, 8, 0))
		car.bonnet = nil
	end
	for _, tireId in ipairs({ "TireFL", "TireFR", "TireRL", "TireRR" }) do
		if (d :: any)[tireId] <= 0 then
			local wh = car.wheels[tireId]
			if wh and wh.Parent == car.model then
				detachAsDebris(wh, hitVel * 0.45)
				car.wheels[tireId] = nil :: any
			end
		end
	end
	car.steamEmitter.Enabled = d.FrontEngine < 60 and d.FrontEngine >= 30
	car.smokeEmitter.Enabled = d.FrontEngine < 30
	VehicleDamage.WriteAttributes(car.model, d)
end

local function computeLaneOffset(halfWidth: number): number
	return math.min(halfWidth * 0.50, 10.5)
end

local function computeCarRoadCF(segIdx: number, segDir: number, t: number, extraLateral: number, rollRad: number): CFrame
	local seg = segments[segIdx]
	local pos = seg.startPos:Lerp(seg.endPos, math.clamp(t, 0, 1))
	local forward = seg.tangent * segDir
	local rightVec = forward:Cross(Vector3.new(0, 1, 0))
	rightVec = if rightVec.Magnitude > 1e-4 then rightVec.Unit else Vector3.new(1, 0, 0)
	local laneOffset = computeLaneOffset(seg.halfWidth) + extraLateral
	local roadPos = pos + rightVec * laneOffset + Vector3.new(0, 2.35, 0)
	local baseCF = CFrame.lookAt(roadPos, roadPos + forward)
	if math.abs(rollRad) > 1e-4 then
		return baseCF * CFrame.Angles(0, 0, rollRad)
	end
	return baseCF
end

-- Exact road-spline-relative lane test so oncoming traffic in the opposite lane (even on curved
-- roads or wide carriageways) NEVER falsely brakes, yields, honks, or swerves for the player.
local function evaluatePlayerInCarLane(
	car: TrafficCar,
	vanPos: Vector3,
	vanVel: Vector3,
	vanHalfW: number
): (boolean, number, number)
	local seg = segments[car.segIndex]
	local segDir = car.segDir
	local segStart = if segDir == 1 then seg.startPos else seg.endPos
	local segEnd = if segDir == 1 then seg.endPos else seg.startPos
	local segVec = segEnd - segStart
	local segLen = math.max(1, segVec.Magnitude)
	local segFwd = segVec / segLen

	-- Project vanPos onto the AI car's current road segment
	local relStart = vanPos - segStart
	local projAlong = relStart:Dot(segFwd)
	local evalStart = segStart
	local evalFwd = segFwd
	local evalLen = segLen
	local evalHalfW = seg.halfWidth

	-- If the player is ahead of the current segment end, evaluate against the most-aligned
	-- continuing road segment at the upcoming node so curves stay 100% accurate.
	if projAlong > segLen then
		local endNode = if segDir == 1 then seg.to else seg.from
		local candidates = segmentsByNode[endNode]
		if candidates then
			local bestDot = 0.25
			for _, idx in ipairs(candidates) do
				if idx ~= car.segIndex then
					local nSeg = segments[idx]
					local nDir = if nSeg.from == endNode then 1 else -1
					local nFwd = nSeg.tangent * nDir
					local d = nFwd:Dot(segFwd)
					if d > bestDot then
						bestDot = d
						evalStart = if nDir == 1 then nSeg.startPos else nSeg.endPos
						evalFwd = nFwd
						evalLen = math.max(1, nSeg.length)
						evalHalfW = nSeg.halfWidth
						projAlong = (vanPos - evalStart):Dot(evalFwd)
					end
				end
			end
		end
	end

	local clampedAlong = math.clamp(projAlong, 0, evalLen)
	local roadCentreAtVan = evalStart + evalFwd * clampedAlong
	local segRight = evalFwd:Cross(Vector3.new(0, 1, 0))
	segRight = if segRight.Magnitude > 1e-4 then segRight.Unit else Vector3.new(1, 0, 0)

	-- Signed lateral offset from road centreline (+ = AI car's lane side, - = opposite lane)
	local vanRoadOffset = (vanPos - roadCentreAtVan):Dot(segRight)
	local aiLaneCentre = computeLaneOffset(evalHalfW) + car.swerveOffset
	local latFromAi = vanRoadOffset - aiLaneCentre

	local carHalfW = car.archetype.width * 0.5
	local combinedHalfW = carHalfW + vanHalfW

	-- True physical edge overlap between player van and AI car's current lane corridor
	local playerInnerEdge = vanRoadOffset + vanHalfW
	local aiInnerEdge = aiLaneCentre - carHalfW
	local physicalOverlap = playerInnerEdge > (aiInnerEdge + 0.35)

	-- Lateral velocity of the player moving TOWARD the AI car's lane (+segRight)
	local latVelIntoLane = vanVel:Dot(segRight)

	-- Strict opposite-lane immunity: if the player's centre is on the opposite side of the road
	-- (vanRoadOffset <= 0.1) and they are not physically overlapping our car's envelope or
	-- swerving hard across the centreline into our lane, ignore them completely.
	if vanRoadOffset <= 0.1 and not physicalOverlap and latVelIntoLane < 4.5 then
		return false, latFromAi, vanRoadOffset
	end

	-- Same-side or crossing check: only treat as in-lane if lateral separation is within the
	-- true physical collision corridor (with a tiny 0.25-stud safety margin).
	local inOwnLane = math.abs(latFromAi) < (combinedHalfW - 0.25)
	return inOwnLane, latFromAi, vanRoadOffset
end

local function chooseNextSegment(nodeId: string, currentIdx: number, prevDir: Vector3): (number, number)
	local list = segmentsByNode[nodeId]
	if not list or #list == 0 then
		return currentIdx, 1
	end
	local bestIdx = currentIdx
	local bestDir = 1
	local bestScore = -2
	for _, idx in ipairs(list) do
		if idx ~= currentIdx then
			local seg = segments[idx]
			local dir = if seg.from == nodeId then 1 else -1
			local dot = (seg.tangent * dir):Dot(prevDir)
			local score = dot + randRange(-0.35, 0.35)
			if score > bestScore then
				bestScore = score
				bestIdx = idx
				bestDir = dir
			end
		end
	end
	return bestIdx, bestDir
end

--------------------------------------------------------------------------------
-- Smart Player-Proximity Pooling (keeps roads lively anywhere in the 4,000x4,000 world)
--------------------------------------------------------------------------------

local trafficCars: { TrafficCar } = {}

local MIN_SPAWN_SPACING = 90 -- studs minimum separation between any two spawned/recycled AI cars

local function isPositionClearOfTraffic(pos: Vector3, ignoreIndex: number?, focusPos: Vector3?): boolean
	if focusPos and (focusPos - pos).Magnitude < MIN_SPAWN_SPACING then
		return false
	end
	for j, other in ipairs(trafficCars) do
		if j ~= ignoreIndex and other.model.Parent then
			if (other.chassis.Position - pos).Magnitude < MIN_SPAWN_SPACING then
				return false
			end
		end
	end
	return true
end

local function isSegmentOccupied(segIdx: number, ignoreIndex: number?): boolean
	for j, other in ipairs(trafficCars) do
		if j ~= ignoreIndex and other.model.Parent and other.segIndex == segIdx then
			return true
		end
	end
	return false
end

local function pickPooledSegmentNear(focusPos: Vector3, focusDir: Vector3, ignoreIndex: number?): (number, number)
	local candidates: { number } = {}
	local aheadCandidates: { number } = {}
	for i, mid in ipairs(segMidpoints) do
		local delta = mid - focusPos
		local d = delta.Magnitude
		if d >= POOL_MIN_SPAWN and d <= POOL_MAX_SPAWN then
			if d > POOL_SAFE_BUBBLE and not isSegmentOccupied(i, ignoreIndex) and isPositionClearOfTraffic(mid, ignoreIndex, focusPos) then
				table.insert(candidates, i)
				if focusDir.Magnitude > 0.1 and (delta / math.max(1, d)):Dot(focusDir) > 0.15 then
					table.insert(aheadCandidates, i)
				end
			end
		end
	end
	local chosen: number? = nil
	if #aheadCandidates > 0 and rand() < 0.65 then
		chosen = pick(aheadCandidates)
	elseif #candidates > 0 then
		chosen = pick(candidates)
	else
		for attempt = 1, 80 do
			local cand = math.floor(rand() * #segments) + 1
			if not isSegmentOccupied(cand, ignoreIndex) and isPositionClearOfTraffic(segMidpoints[cand], ignoreIndex, focusPos) then
				chosen = cand
				break
			end
		end
	end
	local finalIdx = chosen or ((math.floor(rand() * #segments)) % #segments + 1)
	local dir = if rand() < 0.5 then 1 else -1
	return finalIdx, dir
end

local function triggerPanicSpinout(car: TrafficCar, vanVel: Vector3, swerveSign: number, impactSpeed: number)
	car.crashed = true
	car.wreckTimer = 20
	car.reactionState = "Cruise"
	car.chassis.Anchored = false

	local curLook = car.chassis.CFrame.LookVector
	local curRight = car.chassis.CFrame.RightVector
	local spinDir = if swerveSign >= 0 then 1 else -1
	local localHit = Vector3.new(spinDir * car.archetype.width * 0.45, 0, -car.archetype.length * 0.45)

	VehicleDamage.ApplyImpact(car.damage, localHit, car.chassis.Size * 0.5, math.max(26, impactSpeed * 0.85))
	applyTrafficDamageVisuals(car, curLook * car.speed + curRight * (spinDir * 24))

	-- Realistic lateral loss-of-control spin toward the shoulder/guardrail
	car.chassis.AssemblyLinearVelocity = curLook * math.max(16, car.speed * 0.85)
		+ curRight * (spinDir * randRange(20, 32))
		+ Vector3.new(0, 3.5, 0)
	car.chassis.AssemblyAngularVelocity = Vector3.new(
		randRange(-1.4, 1.4),
		spinDir * randRange(5.5, 9.5),
		-spinDir * randRange(1.5, 3.2)
	)
	car.tireSmokeEmitter:Emit(14)
	pcall(function()
		car.screechSound:Play()
		car.crashSound:Play()
	end)
end

--------------------------------------------------------------------------------
-- Spawn 34 Traffic Vehicles (weighted near High Street / inner ring at boot)
--------------------------------------------------------------------------------

local playerSpawnPos = Vector3.new(9, MapCatalog.GetRoadSurfaceY(9, 44), 44)
local stride = math.max(1, math.floor(#segments / TRAFFIC_COUNT))
for i = 1, TRAFFIC_COUNT do
	local segIdx = ((i - 1) * stride) % #segments + 1
	-- Scan forward to guarantee a unique, unoccupied segment >= 90 studs from every other AI car & player spawn
	for offset = 0, #segments - 1 do
		local cand = ((segIdx - 1 + offset) % #segments) + 1
		if not isSegmentOccupied(cand, nil) and isPositionClearOfTraffic(segMidpoints[cand], nil, playerSpawnPos) then
			segIdx = cand
			break
		end
	end
	local dir = if i % 2 == 0 then 1 else -1
	local car = buildTrafficCar(i, segIdx, dir)
	car.model:PivotTo(computeCarRoadCF(car.segIndex, car.segDir, car.segT, 0, 0))
	table.insert(trafficCars, car)
end

--------------------------------------------------------------------------------
-- Main Traffic Cruise, Proximity Pooling, Reactive Driving & Crash Simulation
--------------------------------------------------------------------------------

RunService.Heartbeat:Connect(function(rawDt: number)
	local dt = math.min(rawDt, 0.05)
	local now = os.clock()

	local van = Workspace:FindFirstChild("ElectriciansTradeVan")
	local vanChassis = if van and van:IsA("Model") then van.PrimaryPart else nil
	local vanPos = if vanChassis then vanChassis.Position else nil
	local vanVel = if vanChassis then vanChassis.AssemblyLinearVelocity else Vector3.zero
	local vanSpeed = vanVel.Magnitude
	local vanDir = if vanSpeed > 4 then vanVel / vanSpeed else Vector3.zero

	-- Determine primary focus point for proximity pooling (player character or van)
	local focusPos = vanPos
	local focusDir = vanDir
	if not focusPos then
		for _, plr in ipairs(Players:GetPlayers()) do
			local hrp = plr.Character and plr.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
			if hrp then
				focusPos = hrp.Position
				focusDir = hrp.CFrame.LookVector
				break
			end
		end
	end

	for i, car in ipairs(trafficCars) do
		if not car.model.Parent then
			continue
		end

		if car.crashed then
			car.wreckTimer -= dt
			car.hazardTimer += dt
			-- Blink amber hazard lights on wrecked AI car
			local blink = math.floor(car.hazardTimer * 2.5) % 2 == 0
			local hazCol = if blink then Color3.fromRGB(255, 168, 28) else Color3.fromRGB(84, 34, 16)
			if car.taillightL then
				car.taillightL.Color = hazCol
			end
			if car.taillightR then
				car.taillightR.Color = hazCol
			end

			local farEnough = not focusPos or (car.chassis.Position - focusPos).Magnitude > 900
			if car.wreckTimer <= 0 or (farEnough and car.wreckTimer < 14) then
				car.model:Destroy()
				local newSeg, newDir = if focusPos
					then pickPooledSegmentNear(focusPos, focusDir, i)
					else (((i - 1) * 11) % #segments + 1), (if i % 2 == 0 then 1 else -1)
				local fresh = buildTrafficCar(i, newSeg, newDir)
				fresh.model:PivotTo(computeCarRoadCF(fresh.segIndex, fresh.segDir, fresh.segT, 0, 0))
				trafficCars[i] = fresh
			end
			continue
		end

		local curPos = car.chassis.Position
		local curLook = car.chassis.CFrame.LookVector
		local curRight = car.chassis.CFrame.RightVector

		-- Smart proximity pooling: recycle faraway cars cleanly ahead/around the player
		car.poolCheckAccum += dt
		if focusPos and car.poolCheckAccum >= 0.65 then
			car.poolCheckAccum = 0
			if (curPos - focusPos).Magnitude > POOL_MAX_DIST then
				local newSeg, newDir = pickPooledSegmentNear(focusPos, focusDir, i)
				car.segIndex = newSeg
				car.segDir = newDir
				car.segT = randRange(0.15, 0.85)
				car.swerveOffset = 0
				car.targetSwerveOffset = 0
				car.swerveRoll = 0
				car.reactionState = "Cruise"
				car.reactionTimer = 0
				car.flashTimer = 0
				car.speed = car.targetSpeed * 0.75
				car.model:PivotTo(computeCarRoadCF(car.segIndex, car.segDir, car.segT, 0, 0))
				continue
			end
		end

		-- Direct crash collision with player's Trade Van!
		if vanPos and vanChassis and (now - car.lastHitTime) > 0.35 then
			local delta = vanPos - curPos
			if math.abs(delta.Y) < 6 and delta.Magnitude < 12.8 then
				local relVel = vanVel - (curLook * car.speed)
				local impactSpeed = relVel.Magnitude
				if impactSpeed >= 14 then
					car.lastHitTime = now
					car.crashed = true
					car.wreckTimer = 22
					car.chassis.Anchored = false
					local localHit = car.chassis.CFrame:PointToObjectSpace(vanPos)
					VehicleDamage.ApplyImpact(car.damage, localHit, car.chassis.Size * 0.5, impactSpeed * 1.15)
					applyTrafficDamageVisuals(car, vanVel)
					car.chassis.AssemblyLinearVelocity = vanVel * 0.65 + Vector3.new(0, 4, 0)
					car.chassis.AssemblyAngularVelocity = Vector3.new(randRange(-2, 2), randRange(-4, 4), randRange(-2, 2))
					pcall(function()
						car.crashSound:Play()
					end)
					continue
				end
			end
		end

		-- Cooldowns
		if car.reactionCooldown > 0 then
			car.reactionCooldown -= dt
		end
		if car.hornCooldown > 0 then
			car.hornCooldown -= dt
		end

		-- Exact road-relative lane evaluation for this AI car vs player van
		local vanInOwnLane = false
		local vanLaneLat = 999
		if vanPos then
			vanInOwnLane, vanLaneLat = evaluatePlayerInCarLane(car, vanPos, vanVel, 3.2)
		end

		-- Reactive AI driving: evaluate player van threat within 240 studs
		if vanPos and car.reactionCooldown <= 0 then
			local toVan = vanPos - curPos
			local dist = toVan.Magnitude
			if dist < 240 and dist > 0.5 and math.abs(toVan.Y) < 12 then
				local fwdDist = toVan:Dot(curLook)
				local closingSpeed = (curLook * car.speed - vanVel):Dot(toVan / dist)
				local laneLat = vanLaneLat
				local inOwnLane = vanInOwnLane

				-- 1) Wrong-way / head-on oncoming player in AI car's lane
				local isWrongWay = fwdDist > 8
					and fwdDist < 155
					and inOwnLane
					and vanSpeed > 14
					and vanDir:Dot(curLook) < -0.45
					and closingSpeed > 22

				-- 2) Reckless cutoff / high-speed close pass across AI car's path
				local isRecklessCutoff = fwdDist > 4
					and fwdDist < 68
					and inOwnLane
					and vanSpeed > 24
					and closingSpeed > 18

				if isWrongWay or isRecklessCutoff then
					-- Always honk & flash headlights urgently!
					car.flashTimer = 1.15 -- 3-4 rapid headlight flashes
					if car.hornCooldown <= 0 then
						car.hornCooldown = randRange(2.2, 4.0)
						pcall(function()
							car.hornSound:Play()
						end)
					end

					-- Steer away from player toward the outer shoulder/verge (+right by default)
					local dodgeSign = if laneLat <= 1.5 then 1 else -1

					-- High-speed panic loss-of-control spin-out crash!
					local highSpeedPanic = (closingSpeed > 66 or vanSpeed > 52)
						and dist < 58
						and inOwnLane
					if highSpeedPanic and rand() < 0.42 then
						car.lastHitTime = now
						triggerPanicSpinout(car, vanVel, dodgeSign, closingSpeed)
						continue
					end

					-- Otherwise choose between emergency evasive swerve or hard brake
					if isWrongWay or closingSpeed > 36 or rand() < 0.72 then
						car.reactionState = "Swerve"
						car.reactionTimer = randRange(2.2, 3.0)
						car.reactionCooldown = 1.6
						car.targetSwerveOffset = dodgeSign * randRange(8.5, 13.0)
						car.tireSmokeEmitter:Emit(6)
						pcall(function()
							car.screechSound:Play()
						end)
					else
						car.reactionState = "HardBrake"
						car.reactionTimer = randRange(1.6, 2.4)
						car.reactionCooldown = 1.4
						car.tireSmokeEmitter:Emit(5)
					end
				end
			end
		end

		-- Update active reaction state & smooth lane recovery
		if car.reactionTimer > 0 then
			car.reactionTimer -= dt
			if car.reactionTimer <= 0 then
				car.reactionState = "Cruise"
				car.targetSwerveOffset = 0
			end
		end

		-- Smoothly lerp lateral swerve offset & body-roll lean
		local swerveLerp = math.min(1, dt * (if car.reactionState == "Swerve" then 7.5 else 2.6))
		local prevOffset = car.swerveOffset
		car.swerveOffset += (car.targetSwerveOffset - car.swerveOffset) * swerveLerp
		local latVel = (car.swerveOffset - prevOffset) / math.max(dt, 0.005)
		local targetRoll = math.clamp(-latVel * 0.011, -0.14, 0.14)
		car.swerveRoll += (targetRoll - car.swerveRoll) * math.min(1, dt * 8)

		-- Headlight rapid flash visual (3-4 quick flashes)
		if car.flashTimer > 0 then
			car.flashTimer = math.max(0, car.flashTimer - dt)
			local flashOn = math.floor(car.flashTimer * 7.5) % 2 == 0
			local hlCol = if car.flashTimer <= 0 then HEADLIGHT_NORMAL elseif flashOn then HEADLIGHT_FLASH else HEADLIGHT_DIM
			if car.headlightL and car.damage.FrontEngine >= 65 then
				car.headlightL.Color = hlCol
			end
			if car.headlightR and car.damage.FrontEngine >= 65 then
				car.headlightR.Color = hlCol
			end
		end

		-- Responsive yielding & braking (52-stud lookahead) using exact road-relative lane corridor
		-- so oncoming vehicles in the opposite lane NEVER trigger false braking or honking.
		local blocked = false
		local blockLatSigned = 0
		if vanPos and vanInOwnLane then
			local toVan = vanPos - curPos
			local alongDist = toVan:Dot(curLook)
			if alongDist > 0 and alongDist < 52 and math.abs(toVan.Y) < 8 then
				blocked = true
				blockLatSigned = vanLaneLat
				if alongDist < 26 and car.hornCooldown <= 0 then
					car.hornCooldown = randRange(3.0, 5.5)
					pcall(function()
						car.hornSound:Play()
					end)
				end
			end
		end

		if not blocked then
			for j, other in ipairs(trafficCars) do
				if j ~= i and other.model.Parent then
					local toOther = other.chassis.Position - curPos
					local alongDist = toOther:Dot(curLook)
					if alongDist > 0 and alongDist < 44 then
						local latSigned = toOther:Dot(curRight)
						local latDist = math.abs(latSigned)
						local forwardDot = other.chassis.CFrame.LookVector:Dot(curLook)
						if latDist < 6.2 and forwardDot > 0.55 then
							blocked = true
							blockLatSigned = latSigned
							break
						end
					end
				end
			end
		end

		-- Responsive braking for any pedestrian directly ahead in the lane (50-stud lookahead)
		local pedBlocked = false
		local pedFolder = Workspace:FindFirstChild("TradesPedestrians")
		if pedFolder then
			for _, pedModel in ipairs(pedFolder:GetChildren()) do
				if pedModel:IsA("Model") and pedModel.PrimaryPart then
					local toPed = pedModel.PrimaryPart.Position - curPos
					local alongDist = toPed:Dot(curLook)
					local latDist = math.abs(toPed:Dot(curRight))
					if alongDist > 0 and alongDist < 50 and latDist < 7.2 and math.abs(toPed.Y) < 8 then
						pedBlocked = true
						break
					end
				end
			end
		end

		-- Static obstacle awareness: brake for buildings, barriers, walls or props directly ahead
		if not pedBlocked then
			local op = RaycastParams.new()
			op.FilterType = Enum.RaycastFilterType.Exclude
			local ignore: { Instance } = { car.model }
			local city = Workspace:FindFirstChild("TradesCity")
			local roads = city and city:FindFirstChild("Roads")
			if roads then
				table.insert(ignore, roads)
			end
			if Workspace.Terrain then
				table.insert(ignore, Workspace.Terrain)
			end
			for _, n in ipairs({ "TradesTraffic", "TradesPedestrians", "TradesPlayerVans", "TradesVan" }) do
				local f = Workspace:FindFirstChild(n)
				if f then
					table.insert(ignore, f)
				end
			end
			-- Exclude all player Trade Vans (parented directly under Workspace as ElectriciansTradeVan[_<UserId>])
			for _, child in ipairs(Workspace:GetChildren()) do
				if child:IsA("Model") and child:GetAttribute("IsTradesVehicle") == true then
					table.insert(ignore, child)
				end
			end
			for _, pl in ipairs(Players:GetPlayers()) do
				if pl.Character then
					table.insert(ignore, pl.Character)
				end
			end
			op.FilterDescendantsInstances = ignore
			local origin = curPos + Vector3.new(0, 1.5, 0)
			local hit = Workspace:Raycast(origin, curLook * 30, op)
			if hit and hit.Instance and hit.Instance.CanCollide and math.abs(hit.Normal.Y) < 0.5 then
				pedBlocked = true
			end
		end

		-- Gentle realistic lateral yield/creep when blocked + 3-second anti-deadlock timeout
		if blocked then
			car.blockedTimer += dt
			if car.blockedTimer > 0.9 and car.reactionState == "Cruise" then
				car.targetSwerveOffset = if blockLatSigned <= 0 then 3.2 else -3.2
			end
			if car.blockedTimer >= 3.0 then
				blocked = false
				car.blockedTimer = 0
				car.targetSwerveOffset = 0
			end
		else
			car.blockedTimer = 0
			if car.reactionState == "Cruise" then
				car.targetSwerveOffset = 0
			end
		end

		local desiredSpeed = car.targetSpeed
		local decelRate = 98 -- crisp, responsive braking deceleration
		if car.reactionState == "HardBrake" then
			desiredSpeed = 0
			decelRate = 124
		elseif car.reactionState == "Swerve" then
			desiredSpeed = car.targetSpeed * 0.52
			decelRate = 54
		elseif blocked then
			desiredSpeed = 0
		end
		if pedBlocked then
			desiredSpeed = 0
			decelRate = math.max(decelRate, 40)
		end

		if car.speed < desiredSpeed then
			car.speed = math.min(desiredSpeed, car.speed + 18 * dt)
		else
			car.speed = math.max(desiredSpeed, car.speed - decelRate * dt)
		end

		-- Brake lights flare bright red when braking, swerving, or yielding
		local braking = blocked or car.reactionState == "HardBrake" or car.reactionState == "Swerve"
		local brakeCol = if braking then Color3.fromRGB(255, 34, 34) else Color3.fromRGB(164, 24, 24)
		if car.taillightL then
			car.taillightL.Color = brakeCol
		end
		if car.taillightR then
			car.taillightR.Color = brakeCol
		end

		-- Advance along road spline
		local seg = segments[car.segIndex]
		local stepT = (car.speed * dt) / math.max(1, seg.length)
		car.segT += stepT * car.segDir

		if car.segT >= 1 then
			car.segIndex, car.segDir = chooseNextSegment(seg.to, car.segIndex, seg.tangent * car.segDir)
			car.segT = if car.segDir == 1 then 0 else 1
		elseif car.segT <= 0 then
			car.segIndex, car.segDir = chooseNextSegment(seg.from, car.segIndex, seg.tangent * car.segDir)
			car.segT = if car.segDir == 1 then 0 else 1
		end

		local targetCF = computeCarRoadCF(car.segIndex, car.segDir, car.segT, car.swerveOffset, car.swerveRoll)
		local nextCF = car.chassis.CFrame:Lerp(targetCF, math.min(1, dt * 11))
		car.model:PivotTo(nextCF)
		car.chassis.AssemblyLinearVelocity = curLook * car.speed
	end
end)

-- World-load gate: publish TrafficReady and recompute WorldReady / TradesWorldReady
ReplicatedStorage:SetAttribute("TrafficReady", true)
do
	local ready = ReplicatedStorage:GetAttribute("CityReady") == true
		and ReplicatedStorage:GetAttribute("VanReady") == true
		and ReplicatedStorage:GetAttribute("TrafficReady") == true
		and ReplicatedStorage:GetAttribute("PedestriansReady") == true
	ReplicatedStorage:SetAttribute("WorldReady", ready)
	ReplicatedStorage:SetAttribute("TradesWorldReady", ready)
	if ready then
		ReplicatedStorage:SetAttribute("WorldLoadProgress", 100)
		ReplicatedStorage:SetAttribute("WorldLoadStage", "Ready")
	end
end

print(string.format("[Trades] TrafficService ready: %d reactive AI vehicles with proximity pooling on 4,000x4,000 road network.", #trafficCars))
