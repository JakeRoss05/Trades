--!strict
-- TrafficService.server.luau
-- Spawns 34 varied AI traffic vehicles that follow simple, continuous loops around the
-- 4,000 x 4,000 road network, each in its own UK left-hand lane at a steady cruising speed.
-- Features: smart player-proximity pooling, smooth cornering, gentle straight-line spacing
-- behind other NPC cars / player vans / players in the same lane, a stationary pose freeze
-- (no side-to-side twitching while stopped), and crash deconstruction via VehicleDamage
-- when a player van hits an NPC car at speed.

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
	routeBias: number, -- per-car route personality (deterministic junction choices)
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
		routeBias = index * 0.731 + 0.17,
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

-- UK left-hand lane: NEGATIVE offset along the driver's right vector puts the car on the
-- left side of the road relative to its direction of travel. Magnitude unchanged (half of
-- half-width, capped at 10.5) so lane spacing on widened roads stays exactly as before.
local LANE_SIDE = -1

local function computeLaneOffset(halfWidth: number): number
	return LANE_SIDE * math.min(halfWidth * 0.50, 10.5)
end

-- Unit right vector of a travel direction (falls back safely for straight-up tangents).
local function rightOf(forward: Vector3): Vector3
	local r = forward:Cross(Vector3.new(0, 1, 0))
	return if r.Magnitude > 1e-4 then r.Unit else Vector3.new(1, 0, 0)
end

-- World position of the lane centre on a segment at parameter t (0 = startPos, 1 = endPos).
local function lanePoint(segIdx: number, segDir: number, t: number): Vector3
	local seg = segments[segIdx]
	local pos = seg.startPos:Lerp(seg.endPos, math.clamp(t, 0, 1))
	return pos + rightOf(seg.tangent * segDir) * computeLaneOffset(seg.halfWidth) + Vector3.new(0, 2.35, 0)
end

local function computeCarRoadCF(segIdx: number, segDir: number, t: number): CFrame
	local seg = segments[segIdx]
	local forward = seg.tangent * segDir
	local roadPos = lanePoint(segIdx, segDir, t)
	return CFrame.lookAt(roadPos, roadPos + forward)
end

-- Chooses the road a car takes after reaching `nodeId`. Deterministic (no random jitter):
-- prefers carrying straight on, with a small per-car bias so different cars fan out onto
-- different streets. Never picks the road it just came from unless that is a dead end,
-- in which case it turns around (U-turn) and drives back in the opposite lane.
local function chooseNextSegment(nodeId: string, currentIdx: number, prevDir: Vector3, bias: number): (number, number)
	local list = segmentsByNode[nodeId]
	local bestIdx: number? = nil
	local bestDir = 1
	local bestScore = -math.huge
	local optionIndex = 0
	if list then
		for _, idx in ipairs(list) do
			if idx ~= currentIdx then
				local seg = segments[idx]
				local dir = if seg.from == nodeId then 1 else -1
				local dot = (seg.tangent * dir):Dot(prevDir)
				-- Per-car, per-option bias in [-0.3, 0.3]; steady straights win unless the bias favours a turn.
				local wobble = math.sin(bias * 12.9898 + idx * 78.233 + optionIndex * 3.7) * 0.3
				optionIndex += 1
				local score = dot + wobble
				if score > bestScore then
					bestScore = score
					bestIdx = idx
					bestDir = dir
				end
			end
		end
	end
	if bestIdx then
		return bestIdx, bestDir
	end
	-- Dead end: reverse along the same road.
	local cur = segments[currentIdx]
	local reverseDir = if cur.to == nodeId then -1 else 1
	return currentIdx, reverseDir
end

-- Planned route for each car: the road it will take after its current one. Planned once so the
-- look-ahead used for smooth cornering always matches the road the car actually turns onto.
type Plan = { idx: number, dir: number }
local plannedNext: { [TrafficCar]: Plan } = {}

local function planNext(car: TrafficCar)
	local seg = segments[car.segIndex]
	local exitNode = if car.segDir == 1 then seg.to else seg.from
	local idx, dir = chooseNextSegment(exitNode, car.segIndex, seg.tangent * car.segDir, car.routeBias)
	plannedNext[car] = { idx = idx, dir = dir }
end

-- Walks `dist` studs forward along the car's route (current road, then its planned next road)
-- and returns the lane-centre point there. Used to aim the car smoothly through corners.
local function lanePointAhead(car: TrafficCar, dist: number): Vector3
	local segIdx, segDir, t = car.segIndex, car.segDir, car.segT
	for _ = 1, 4 do
		local seg = segments[segIdx]
		local len = math.max(1, seg.length)
		local remaining = if segDir == 1 then (1 - t) * len else t * len
		if dist <= remaining then
			local nt = t + (dist / len) * segDir
			return lanePoint(segIdx, segDir, nt)
		end
		dist -= remaining
		local plan = plannedNext[car]
		if segIdx == car.segIndex and plan then
			segIdx, segDir = plan.idx, plan.dir
		else
			-- Beyond the planned road: keep straight on using the straightest continuation.
			local s = segments[segIdx]
			local exitNode = if segDir == 1 then s.to else s.from
			segIdx, segDir = chooseNextSegment(exitNode, segIdx, s.tangent * segDir, car.routeBias)
		end
		t = if segDir == 1 then 0 else 1
	end
	return lanePoint(segIdx, segDir, t)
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
	car.model:PivotTo(computeCarRoadCF(car.segIndex, car.segDir, car.segT))
	table.insert(trafficCars, car)
	planNext(car) -- plan the first junction choice up front
end

--------------------------------------------------------------------------------
-- Main Traffic Cruise, Proximity Pooling, Reactive Driving & Crash Simulation
--------------------------------------------------------------------------------

--------------------------------------------------------------------------------
-- Main Loop: steady lane-following cruise, gentle same-lane spacing, crash handling
--------------------------------------------------------------------------------

-- Spacing tuning (studs, measured centre-to-centre along the car's heading)
local FOLLOW_RANGE = 46 -- start easing off when something is this close ahead
local STOP_GAP = 20 -- fully stop when the gap closes to this
local SAME_LANE_LAT = 6.0 -- max sideways offset to count as "in my lane"
local ACCEL_RATE = 14 -- studs/s^2 speeding up (gentle, natural pull-away)
local BRAKE_RATE = 34 -- studs/s^2 slowing down for traffic ahead
local STOPPED_SPEED = 0.5 -- below this the car is treated as stationary and its pose is frozen
local LOOK_AHEAD_STUDS = 9 -- how far ahead the car aims, which rounds off junction corners

-- Collects player vans (multiplayer: ElectriciansTradeVan / ElectriciansTradeVan_<UserId>) and
-- player characters once per frame so every NPC checks against the same snapshot.
type Obstacle = { pos: Vector3, halfW: number, look: Vector3? }
local function collectPlayerObstacles(): { Obstacle }
	local list: { Obstacle } = {}
	for _, child in ipairs(Workspace:GetChildren()) do
		if child:IsA("Model") and child:GetAttribute("IsTradesVehicle") == true then
			local part = child.PrimaryPart or child:FindFirstChild("Chassis")
			if part and part:IsA("BasePart") then
				table.insert(list, { pos = part.Position, halfW = math.max(2.5, part.Size.X * 0.5), look = part.CFrame.LookVector })
			end
		end
	end
	for _, plr in ipairs(Players:GetPlayers()) do
		local hrp = plr.Character and plr.Character:FindFirstChild("HumanoidRootPart")
		if hrp and hrp:IsA("BasePart") then
			table.insert(list, { pos = hrp.Position, halfW = 1.2, look = nil })
		end
	end
	return list
end

local PED_BRAKE_RANGE = 50
local PED_BRAKE_LAT = 7.2
local function collectPedestrianPositions(): { Vector3 }
	local list: { Vector3 } = {}
	local folder = Workspace:FindFirstChild("TradesPedestrians")
	if not folder then
		return list
	end
	for _, child in ipairs(folder:GetChildren()) do
		if child:IsA("Model") then
			local part = child.PrimaryPart or child:FindFirstChild("Torso")
			if part and part:IsA("BasePart") then
				table.insert(list, part.Position)
			end
		end
	end
	return list
end

RunService.Heartbeat:Connect(function(rawDt: number)
	local dt = math.min(rawDt, 0.05)
	local now = os.clock()

	-- Primary focus point for proximity pooling (first player's van or character)
	local focusPos: Vector3? = nil
	local focusDir = Vector3.zero
	local playerObstacles = collectPlayerObstacles()
	local pedPositions = collectPedestrianPositions()
	if #playerObstacles > 0 then
		focusPos = playerObstacles[1].pos
	end
	for _, plr in ipairs(Players:GetPlayers()) do
		local hrp = plr.Character and plr.Character:FindFirstChild("HumanoidRootPart")
		if hrp and hrp:IsA("BasePart") then
			if not focusPos then
				focusPos = hrp.Position
			end
			focusDir = hrp.CFrame.LookVector
			break
		end
	end

	for i, car in ipairs(trafficCars) do
		if not car.model.Parent then
			continue
		end

		-- Wrecked car: blink hazards, then respawn a fresh car elsewhere after a while
		if car.crashed then
			car.wreckTimer -= dt
			car.hazardTimer += dt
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
				plannedNext[car] = nil
				local newSeg, newDir = if focusPos
					then pickPooledSegmentNear(focusPos, focusDir, i)
					else (((i - 1) * 11) % #segments + 1), (if i % 2 == 0 then 1 else -1)
				local fresh = buildTrafficCar(i, newSeg, newDir)
				fresh.model:PivotTo(computeCarRoadCF(fresh.segIndex, fresh.segDir, fresh.segT))
				planNext(fresh)
				trafficCars[i] = fresh
			end
			continue
		end

		local curCF = car.chassis.CFrame
		local curPos = curCF.Position
		local curLook = curCF.LookVector
		local curRight = curCF.RightVector

		-- Smart proximity pooling: recycle faraway cars cleanly ahead/around the player
		car.poolCheckAccum += dt
		if focusPos and car.poolCheckAccum >= 0.65 then
			car.poolCheckAccum = 0
			if (curPos - focusPos).Magnitude > POOL_MAX_DIST then
				local newSeg, newDir = pickPooledSegmentNear(focusPos, focusDir, i)
				car.segIndex = newSeg
				car.segDir = newDir
				car.segT = randRange(0.15, 0.85)
				car.speed = car.targetSpeed * 0.75
							car.model:PivotTo(computeCarRoadCF(car.segIndex, car.segDir, car.segT))
				planNext(car)
				continue
			end
		end

		-- Direct crash collision with a player's Trade Van (unchanged behaviour)
		local crashedNow = false
		if (now - car.lastHitTime) > 0.35 then
			for _, child in ipairs(Workspace:GetChildren()) do
				if child:IsA("Model") and child:GetAttribute("IsTradesVehicle") == true then
					local vanPart = child.PrimaryPart or child:FindFirstChild("Chassis")
					if vanPart and vanPart:IsA("BasePart") then
						local vanVel = vanPart.AssemblyLinearVelocity
						local delta = vanPart.Position - curPos
						if math.abs(delta.Y) < 6 and delta.Magnitude < 12.8 then
							local impactSpeed = (vanVel - curLook * car.speed).Magnitude
							if impactSpeed >= 14 then
								car.lastHitTime = now
								car.crashed = true
								car.wreckTimer = 22
								car.chassis.Anchored = false
								local localHit = curCF:PointToObjectSpace(vanPart.Position)
								VehicleDamage.ApplyImpact(car.damage, localHit, car.chassis.Size * 0.5, impactSpeed * 1.15)
								applyTrafficDamageVisuals(car, vanVel)
								car.chassis.AssemblyLinearVelocity = vanVel * 0.65 + Vector3.new(0, 4, 0)
								car.chassis.AssemblyAngularVelocity = Vector3.new(randRange(-2, 2), randRange(-4, 4), randRange(-2, 2))
								pcall(function()
									car.crashSound:Play()
								end)
								crashedNow = true
								break
							end
						end
					end
				end
			end
		end
		if crashedNow then
			continue
		end

		------------------------------------------------------------------------------
		-- Gentle same-lane spacing: find the closest thing directly ahead IN OUR LANE.
		-- Only straight-line slowing; never any sideways offset.
		------------------------------------------------------------------------------
		local nearestGap = math.huge
		local blockedByNpc = false
		local halfLen = car.archetype.length * 0.5

		-- Other NPC cars: only those travelling the same way (dot > 0.5). A car facing us
		-- head-on is never treated as a blocker, so two cars can never freeze nose-to-nose.
		for j, other in ipairs(trafficCars) do
			if j ~= i and other.model.Parent and not other.crashed then
				local toOther = other.chassis.Position - curPos
				local along = toOther:Dot(curLook)
				if along > 0.5 and along < FOLLOW_RANGE and math.abs(toOther.Y) < 8 then
					local lat = math.abs(toOther:Dot(curRight))
					local sameWay = other.chassis.CFrame.LookVector:Dot(curLook) > 0.5
					if lat < SAME_LANE_LAT and sameWay and along < nearestGap then
						nearestGap = along
						blockedByNpc = true
					end
				end
			end
		end

		-- Player vans and players on foot directly ahead in our lane
		-- (ignore oncoming player vans safely travelling in the opposite lane on curves/junctions)
		for _, ob in ipairs(playerObstacles) do
			local toOb = ob.pos - curPos
			local along = toOb:Dot(curLook)
			if along > 0.5 and along < FOLLOW_RANGE and math.abs(toOb.Y) < 8 then
				local lat = math.abs(toOb:Dot(curRight))
				local oncomingOpposite = ob.look ~= nil and (ob.look:Dot(curLook) < -0.55) and (lat > (car.archetype.width * 0.5 + ob.halfW))
				if not oncomingOpposite and lat < (car.archetype.width * 0.5 + ob.halfW + 0.5) and along < nearestGap then
					nearestGap = along
					blockedByNpc = false
				end
			end
		end

		-- Pedestrians (TradesPedestrians) crossing or walking in our forward corridor:
		-- direct emergency straight-line stop (zero lateral swerve/jitter, never passes through peds)
		local pedInCorridor = false
		local minPedBumperGap = math.huge
		for _, pedPos in ipairs(pedPositions) do
			local toPed = pedPos - curPos
			local along = toPed:Dot(curLook)
			if along > 0 and along < PED_BRAKE_RANGE and math.abs(toPed.Y) < 6 then
				local lat = math.abs(toPed:Dot(curRight))
				if lat < PED_BRAKE_LAT then
					pedInCorridor = true
					local bumperGap = along - halfLen
					if bumperGap < minPedBumperGap then
						minPedBumperGap = bumperGap
					end
				end
			end
		end

		-- Target speed: immediate zero target for any pedestrian in corridor; otherwise gentle following
		local desiredSpeed = car.targetSpeed
		if pedInCorridor then
			desiredSpeed = 0
		elseif nearestGap < FOLLOW_RANGE then
			local gapFrac = math.clamp((nearestGap - STOP_GAP) / (FOLLOW_RANGE - STOP_GAP), 0, 1)
			desiredSpeed = car.targetSpeed * gapFrac
		end

		-- Deadlock guard: head-on cars are ignored above (same-way check), so two cars can never
		-- freeze facing each other. Nothing else can hold a car still except a vehicle or player
		-- genuinely sitting in its lane ahead, and it pulls away as soon as that clears.

		-- Smooth acceleration / braking (hard emergency brake + <4 stud bumper hard-stop for peds)
		if pedInCorridor and minPedBumperGap < 4 then
			car.speed = 0
		elseif car.speed < desiredSpeed then
			car.speed = math.min(desiredSpeed, car.speed + ACCEL_RATE * dt)
		else
			local activeBrakeRate = if pedInCorridor then 65 else BRAKE_RATE
			car.speed = math.max(desiredSpeed, car.speed - activeBrakeRate * dt)
		end
		if car.speed < 0.05 then
			car.speed = 0
		end

		-- Brake lights glow brighter while slowing for traffic ahead
		local brakeCol = if desiredSpeed < car.targetSpeed - 0.5 then Color3.fromRGB(255, 34, 34) else Color3.fromRGB(164, 24, 24)
		if car.taillightL then
			car.taillightL.Color = brakeCol
		end
		if car.taillightR then
			car.taillightR.Color = brakeCol
		end

		------------------------------------------------------------------------------
		-- Stationary freeze: when (nearly) stopped, keep the exact pose. No re-aiming,
		-- no lateral drift, no side-to-side twitching.
		------------------------------------------------------------------------------
		if car.speed < STOPPED_SPEED then
			car.chassis.AssemblyLinearVelocity = Vector3.zero
			continue
		end

		-- Advance along the road spline
		local seg = segments[car.segIndex]
		local stepT = (car.speed * dt) / math.max(1, seg.length)
		car.segT += stepT * car.segDir

		if car.segT >= 1 or car.segT <= 0 then
			-- Carry leftover distance onto the planned next road so speed stays perfectly even
			local overshoot = if car.segT >= 1 then (car.segT - 1) * seg.length else -car.segT * seg.length
			local plan = plannedNext[car]
			if not plan then
				planNext(car)
				plan = plannedNext[car]
			end
			car.segIndex, car.segDir = plan.idx, plan.dir
			local nextLen = math.max(1, segments[car.segIndex].length)
			car.segT = if car.segDir == 1 then overshoot / nextLen else 1 - overshoot / nextLen
			car.segT = math.clamp(car.segT, 0, 1)
			planNext(car)
		end

		-- Aim from the lane point at a point LOOK_AHEAD_STUDS ahead along the route, so the car
		-- glides through corners and junctions instead of snapping to each straight segment.
		local here = lanePoint(car.segIndex, car.segDir, car.segT)
		local ahead = lanePointAhead(car, LOOK_AHEAD_STUDS)
		local aim = ahead - here
		local targetCF: CFrame
		if aim.Magnitude > 0.05 then
			targetCF = CFrame.lookAt(here, here + aim)
		else
			targetCF = computeCarRoadCF(car.segIndex, car.segDir, car.segT)
		end

		-- Frame-rate independent smoothing toward the target pose
		local alpha = 1 - math.exp(-dt * 10)
		car.model:PivotTo(curCF:Lerp(targetCF, alpha))
		car.chassis.AssemblyLinearVelocity = curLook * car.speed
	end
end)

-- MOD-28 loading-screen milestone: initial traffic vehicles are spawned
Workspace:SetAttribute("TradesTrafficReady", true)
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
