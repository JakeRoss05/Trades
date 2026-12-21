--!strict
-- PedestrianService.server.luau
-- Spawns 115 varied pedestrians (18 chatting pairs + 79 pavement walkers/joggers) with real
-- Roblox faces, hairstyles/glasses, smart player-proximity pooling & distance LOD across the
-- 4,000 x 4,000 world, expressive panicked freak-out sprinting when the player's van barrels
-- toward them (arms-up flailing sprint, startled hop, off-spline escape across grass/verges,
-- panicked speech pills, and bystander scatter when someone gets hit), plus 100% active
-- RAGE-style BallSocketConstraint ragdoll physics at all times!

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapCatalog = require(Shared:WaitForChild("MapCatalog"))

local PED_COUNT = 115
local CHAT_PAIRS = 18 -- 36 chatting NPCs + 79 walkers/joggers
local POOL_MAX_DIST = 760
local POOL_MIN_SPAWN = 180
local POOL_MAX_SPAWN = 520

local existing = Workspace:FindFirstChild("TradesPedestrians")
if existing then
	existing:Destroy()
end

local pedFolder = Instance.new("Folder")
pedFolder.Name = "TradesPedestrians"
pedFolder.Parent = Workspace

-- OOP per-object physics: CollisionGroups. Anchored walking pedestrians are infinite-mass to
-- anything they collide with, so the player van must NOT collide with them (players on foot still do).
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
local PED_WALK_PROPS = PhysicalProperties.new(0.9, 0.5, 0.2, 1, 1)
local PED_RAGDOLL_PROPS = PhysicalProperties.new(0.15, 0.35, 0.25, 1, 1)
local function applyEntityPhysics(partOrModel: Instance, collisionGroup: string?)
	local grp = collisionGroup or "Pedestrians"
	local ragdoll = grp == "RagdollPedestrians"
	local function apply(p: BasePart)
		p.CollisionGroup = grp
		p.CustomPhysicalProperties = if ragdoll then PED_RAGDOLL_PROPS else PED_WALK_PROPS
		p:SetAttribute("IsPedestrian", true)
		p:SetAttribute("EntityType", "Pedestrian")
		p:SetAttribute("MaterialClass", "Flesh")
		p:SetAttribute("SolidCollision", p.CanCollide)
		if ragdoll and p.Name ~= "Torso" then
			p.Massless = true -- ragdoll never stalls the van or snags on itself
		elseif string.sub(p.Name, 1, 4) ~= "Hair" then
			p.Massless = false
		end
	end
	if partOrModel:IsA("BasePart") then
		apply(partOrModel)
	end
	for _, d in ipairs(partOrModel:GetDescendants()) do
		if d:IsA("BasePart") then
			apply(d)
		end
	end
	partOrModel:SetAttribute("IsPedestrian", true)
	partOrModel:SetAttribute("EntityType", "Pedestrian")
end

--------------------------------------------------------------------------------
-- Deterministic PRNG & Visual Variety Palettes
--------------------------------------------------------------------------------

local rng = 88442211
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

local SKIN_TONES = {
	Color3.fromRGB(242, 206, 178),
	Color3.fromRGB(224, 180, 146),
	Color3.fromRGB(196, 148, 112),
	Color3.fromRGB(154, 108, 76),
	Color3.fromRGB(112, 74, 52),
	Color3.fromRGB(236, 194, 166),
}

local TOP_COLOURS = {
	Color3.fromRGB(48, 86, 138),
	Color3.fromRGB(172, 58, 54),
	Color3.fromRGB(56, 116, 84),
	Color3.fromRGB(218, 164, 52),
	Color3.fromRGB(84, 72, 118),
	Color3.fromRGB(212, 214, 218),
	Color3.fromRGB(52, 56, 64),
	Color3.fromRGB(192, 112, 58),
	Color3.fromRGB(64, 126, 142),
}

local TROUSER_COLOURS = {
	Color3.fromRGB(42, 54, 74),
	Color3.fromRGB(38, 40, 46),
	Color3.fromRGB(86, 76, 64),
	Color3.fromRGB(54, 62, 72),
}

local HAIR_COLOURS = {
	Color3.fromRGB(34, 28, 24),
	Color3.fromRGB(88, 58, 36),
	Color3.fromRGB(186, 146, 82),
	Color3.fromRGB(142, 58, 38),
	Color3.fromRGB(148, 152, 158),
}

--------------------------------------------------------------------------------
-- Pedestrian 3D Spatial Voice Murmur & Panic Vocal Config (no floating text bubbles!)
-- Swap any ID below with custom Sound Guy Sims-style chatter/murmur clips anytime.
--------------------------------------------------------------------------------
local PedestrianVoiceConfig = {
	-- >>> Sound Guy pedestrian voices: paste each uploaded rbxassetid:// into the matching slot. <<<
	-- Leave a slot as "" to keep the working fallback sound below.
	-- trades_ped_chat_01.ogg  (warm baritone statement)
	Chat01 = "",
	-- trades_ped_chat_02.ogg  (friendly tenor question)
	Chat02 = "",
	-- trades_ped_chat_03.ogg  (bright alto phrase)
	Chat03 = "",
	-- trades_ped_chat_04.ogg  (lively soprano reply)
	Chat04 = "",
	-- trades_ped_panic_01.ogg (sharp gasp + alarmed "hey!")
	Panic01 = "",
	-- trades_ped_panic_02.ogg (frantic two-syllable baritone shout)
	Panic02 = "",
	-- trades_ped_panic_03.ogg (quick high alto yelp)
	Panic03 = "",

	-- Fallback conversational murmurs (used while the slots above are empty)
	ChatMurmurs = {
		"rbxassetid://9114221580", -- Soft conversational voice murmur A
		"rbxassetid://9114221735", -- Soft conversational voice murmur B
		"rbxassetid://9113880138", -- Light crowd chatter snippet
	},
	-- Fallback startled / panic vocals
	PanicVocals = {
		"rbxassetid://9119713951", -- Startled vocal reaction A
		"rbxassetid://9114488653", -- Urgent shout / gasp reaction B
	},
	RollOffMinDistance = 6,
	RollOffMaxDistance = 42,
	ChatVolume = 0.24,
	PanicVolume = 0.52,
}

--------------------------------------------------------------------------------
-- Segment Adjacency & Town-Weighted Spawning
--------------------------------------------------------------------------------

local segments = MapCatalog.RoadSegments
local segmentsByNode: { [string]: { number } } = {}
local segMidpoints: { Vector3 } = {}
local townSegments: { number } = {}
local allSegmentIndices: { number } = {}

for i, seg in ipairs(segments) do
	table.insert(allSegmentIndices, i)
	if not segmentsByNode[seg.from] then
		segmentsByNode[seg.from] = {}
	end
	if not segmentsByNode[seg.to] then
		segmentsByNode[seg.to] = {}
	end
	table.insert(segmentsByNode[seg.from], i)
	table.insert(segmentsByNode[seg.to], i)

	local mid = (seg.startPos + seg.endPos) * 0.5
	segMidpoints[i] = mid
	if (math.abs(mid.X) < 520 and math.abs(mid.Z) < 520)
		or (math.abs(mid.X - 1600) < 260 and math.abs(mid.Z - 160) < 260)
	then
		table.insert(townSegments, i)
	end
end

--------------------------------------------------------------------------------
-- Pedestrian Rig with Real Face, Hair, Glasses, Speech Pill & Ragdoll Support
--------------------------------------------------------------------------------

type PedState = "Walk" | "Chat" | "Flee" | "Ragdoll"

type Ped = {
	model: Model,
	torso: BasePart,
	head: BasePart,
	leftArm: BasePart,
	rightArm: BasePart,
	leftLeg: BasePart,
	rightLeg: BasePart,
	motors: { Motor6D },
	neck: Motor6D,
	leftShoulder: Motor6D,
	rightShoulder: Motor6D,
	leftHip: Motor6D,
	rightHip: Motor6D,
	ragdollConstraints: { Instance },
	bloodEmitter: ParticleEmitter,
	impactSound: Sound,
	voiceMurmur: Sound,
	voicePanic: Sound,
	voicePitch: number,
	state: PedState,
	isChatNPC: boolean,
	homeCF: CFrame,
	segIndex: number,
	segDir: number,
	segT: number,
	pavementSide: number,
	walkSpeed: number,
	phase: number,
	pauseTimer: number,
	ragdollTimer: number,
	heavyHit: boolean,
	chatTimer: number,
	lodAccum: number,
	-- Panicked freak-out flee fields
	fleeDir: Vector3,
	fleeSpeed: number,
	fleeTimer: number,
	hopTimer: number,
	panicSpeechCooldown: number,
	poolCheckAccum: number,
	-- MOD-19 smooth motion fields
	faceYaw: number?,
	speedSmooth: number,
	pauseTotal: number,
	ySpeed: number,
	lastY: number,
	pubPos: Vector3?,
	stride: number,
	stridePhase: number,
	lean: number,
	strideRate: number,
	startleClock: number,
	pauseFrom: Vector3?,
	sidestep: boolean,
	snapAt: number,
	pauseTarget: Vector3?,
	pauseSeg: number,
	pauseDur: number,
}

local function makeLimb(parent: Instance, name: string, size: Vector3, colour: Color3, material: Enum.Material?): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.Color = colour
	p.Material = material or Enum.Material.SmoothPlastic
	p.Anchored = false
	p.CanCollide = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

local function makeMotor(name: string, p0: BasePart, p1: BasePart, c0: CFrame, c1: CFrame): Motor6D
	local m = Instance.new("Motor6D")
	m.Name = name
	m.Part0 = p0
	m.Part1 = p1
	m.C0 = c0
	m.C1 = c1
	m.Parent = p0
	return m
end

-- Rounded hair piece: Ball part welded to the head at a head-local offset.
local function hairBall(model: Model, head: BasePart, name: string, size: Vector3, offset: CFrame, colour: Color3, material: Enum.Material?): Part
	local p = makeLimb(model, name, size, colour, material or Enum.Material.SmoothPlastic)
	p.Shape = Enum.PartType.Ball
	p.Massless = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CFrame = head.CFrame * offset
	local w = Instance.new("WeldConstraint")
	w.Part0 = head
	w.Part1 = p
	w.Parent = p
	return p
end

local function buildPedHair(model: Model, head: BasePart, index: number, hairCol: Color3)
	local style = (index % 5) + 1
	model:SetAttribute("HairStyle", style)
	-- Head-local axes: +Y up, +Z toward the BACK of the head (face decal is on Front = -Z).
	if style == 1 then
		-- Rounded short crop: low dome over the crown + side/back wrap hugging the skull
		hairBall(model, head, "Hair", Vector3.new(1.46, 0.92, 1.38), CFrame.new(0, 0.42, 0.16), hairCol)
		hairBall(model, head, "HairBack", Vector3.new(1.36, 1.00, 0.70), CFrame.new(0, 0.12, 0.46), hairCol)
		hairBall(model, head, "HairSideL", Vector3.new(0.30, 0.78, 1.05), CFrame.new(-0.66, 0.14, 0.16), hairCol)
		hairBall(model, head, "HairSideR", Vector3.new(0.30, 0.78, 1.05), CFrame.new(0.66, 0.14, 0.16), hairCol)
	elseif style == 2 then
		-- Swept fringe sitting high on the forehead hairline + rounded back hair
		hairBall(model, head, "Hair", Vector3.new(1.44, 0.86, 1.34), CFrame.new(0, 0.45, 0.17), hairCol)
		hairBall(model, head, "HairFringe", Vector3.new(1.10, 0.36, 0.50), CFrame.new(-0.10, 0.62, -0.24) * CFrame.Angles(0, math.rad(-14), math.rad(8)), hairCol)
		hairBall(model, head, "HairBack", Vector3.new(1.34, 1.05, 0.66), CFrame.new(0, 0.08, 0.48), hairCol)
		hairBall(model, head, "HairSideL", Vector3.new(0.28, 0.72, 1.00), CFrame.new(-0.66, 0.16, 0.14), hairCol)
		hairBall(model, head, "HairSideR", Vector3.new(0.28, 0.72, 1.00), CFrame.new(0.66, 0.16, 0.14), hairCol)
	elseif style == 3 then
		-- Shoulder-length bob: crown + left/right/back strands falling beside the cheeks (behind face plane)
		hairBall(model, head, "Hair", Vector3.new(1.50, 0.98, 1.40), CFrame.new(0, 0.42, 0.17), hairCol)
		hairBall(model, head, "HairBack", Vector3.new(1.46, 1.70, 0.72), CFrame.new(0, -0.30, 0.50), hairCol)
		hairBall(model, head, "HairSideL", Vector3.new(0.36, 1.70, 1.05), CFrame.new(-0.70, -0.30, 0.18), hairCol)
		hairBall(model, head, "HairSideR", Vector3.new(0.36, 1.70, 1.05), CFrame.new(0.70, -0.30, 0.18), hairCol)
	elseif style == 4 then
		-- Bun / ponytail with rounded crown
		hairBall(model, head, "Hair", Vector3.new(1.44, 0.90, 1.36), CFrame.new(0, 0.43, 0.17), hairCol)
		hairBall(model, head, "HairBack", Vector3.new(1.32, 0.95, 0.64), CFrame.new(0, 0.12, 0.48), hairCol)
		hairBall(model, head, "HairSideL", Vector3.new(0.28, 0.70, 1.00), CFrame.new(-0.66, 0.16, 0.16), hairCol)
		hairBall(model, head, "HairSideR", Vector3.new(0.28, 0.70, 1.00), CFrame.new(0.66, 0.16, 0.16), hairCol)
		if index % 2 == 0 then
			hairBall(model, head, "HairBun", Vector3.new(0.66, 0.66, 0.66), CFrame.new(0, 0.62, 0.62), hairCol)
		else
			hairBall(model, head, "HairPonytail", Vector3.new(0.50, 1.30, 0.50), CFrame.new(0, -0.05, 0.82) * CFrame.Angles(math.rad(-12), 0, 0), hairCol)
		end
	else
		-- Neat knitted beanie / cap with a rounded brim band
		local beanieCols = {
			Color3.fromRGB(52, 78, 122),
			Color3.fromRGB(140, 44, 48),
			Color3.fromRGB(58, 96, 70),
			Color3.fromRGB(70, 70, 76),
			Color3.fromRGB(196, 150, 62),
		}
		local beanieCol = beanieCols[(index % #beanieCols) + 1]
		hairBall(model, head, "Hair", Vector3.new(1.52, 1.02, 1.40), CFrame.new(0, 0.44, 0.18), beanieCol, Enum.Material.Fabric)
		hairBall(model, head, "HairBrim", Vector3.new(1.56, 0.34, 1.42), CFrame.new(0, 0.36, 0.18), beanieCol:Lerp(Color3.new(0, 0, 0), 0.18), Enum.Material.Fabric)
		-- small tufts of real hair peeking out at the sides/back under the beanie
		hairBall(model, head, "HairSideL", Vector3.new(0.22, 0.42, 0.70), CFrame.new(-0.66, 0.08, 0.20), hairCol)
		hairBall(model, head, "HairSideR", Vector3.new(0.22, 0.42, 0.70), CFrame.new(0.66, 0.08, 0.20), hairCol)
	end
end

local function createPedRig(index: number, isChatNPC: boolean): Ped
	local model = Instance.new("Model")
	model.Name = "Ped_" .. tostring(index)
	model.Parent = pedFolder

	local skin = pick(SKIN_TONES)
	local topCol = pick(TOP_COLOURS)
	local legCol = pick(TROUSER_COLOURS)
	local hairCol = pick(HAIR_COLOURS)

	local torso = makeLimb(model, "Torso", Vector3.new(2.0, 2.0, 1.0), topCol)
	torso.Anchored = true
	model.PrimaryPart = torso
	torso.CanCollide = true -- solid body while walking (limbs stay non-snagging)

	local head = makeLimb(model, "Head", Vector3.new(1.2, 1.2, 1.2), skin)
	local headMesh = Instance.new("SpecialMesh")
	headMesh.MeshType = Enum.MeshType.Head
	headMesh.Scale = Vector3.new(1.25, 1.25, 1.25)
	headMesh.Parent = head
	head.CanCollide = true

	local face = Instance.new("Decal")
	face.Name = "Face"
	face.Face = Enum.NormalId.Front
	face.Texture = "rbxasset://textures/face.png"
	face.Parent = head

	-- MOD-17: sculpted, rounded NPC hair (5 styles) built from Ball parts that hug the crown,
	-- sides and back of the head. Every piece stays behind the front face plane and above the
	-- hairline at the front, so eyes / face are never clipped. No flat rectangular slabs.
	buildPedHair(model, head, index, hairCol)

	-- (Bulky rectangular glasses blocks removed so every head reads as a clean classic Roblox head.)

	local leftArm = makeLimb(model, "LeftArm", Vector3.new(0.85, 2.0, 0.85), topCol)
	local rightArm = makeLimb(model, "RightArm", Vector3.new(0.85, 2.0, 0.85), topCol)
	local leftLeg = makeLimb(model, "LeftLeg", Vector3.new(0.9, 2.0, 0.9), legCol)
	local rightLeg = makeLimb(model, "RightLeg", Vector3.new(0.9, 2.0, 0.9), legCol)

	local neck = makeMotor("Neck", torso, head, CFrame.new(0, 1.0, 0), CFrame.new(0, -0.6, 0))
	local leftShoulder = makeMotor("LeftShoulder", torso, leftArm, CFrame.new(-1.4, 0.8, 0), CFrame.new(0, 0.8, 0))
	local rightShoulder = makeMotor("RightShoulder", torso, rightArm, CFrame.new(1.4, 0.8, 0), CFrame.new(0, 0.8, 0))
	local leftHip = makeMotor("LeftHip", torso, leftLeg, CFrame.new(-0.5, -1.0, 0), CFrame.new(0, 1.0, 0))
	local rightHip = makeMotor("RightHip", torso, rightLeg, CFrame.new(0.5, -1.0, 0), CFrame.new(0, 1.0, 0))

	-- Minimal, Roblox-safe dark-crimson impact burst (short lifetime, NO gore)
	local blood = Instance.new("ParticleEmitter")
	blood.Name = "ImpactBurst"
	blood.Enabled = false
	blood.Color = ColorSequence.new(Color3.fromRGB(132, 18, 22))
	blood.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.24),
		NumberSequenceKeypoint.new(1, 0.08),
	})
	blood.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.2),
		NumberSequenceKeypoint.new(1, 1),
	})
	blood.Lifetime = NumberRange.new(0.22, 0.36)
	blood.Speed = NumberRange.new(6, 14)
	blood.SpreadAngle = Vector2.new(65, 65)
	blood.Acceleration = Vector3.new(0, -32, 0)
	blood.Parent = torso

	local impactSound = Instance.new("Sound")
	impactSound.Name = "ImpactThud"
	impactSound.SoundId = "rbxassetid://9116772975"
	impactSound.Volume = 0.55
	impactSound.PlaybackSpeed = 1.25
	impactSound.RollOffMaxDistance = 85
	impactSound.Parent = torso

	-- 3D spatial voice murmurs & panic vocal audio parented to Head (NO floating text bubbles!)
	local voicePitch = randRange(0.82, 1.25)

	local voiceMurmur = Instance.new("Sound")
	voiceMurmur.Name = "VoiceMurmur"
	voiceMurmur.SoundId = pick(PedestrianVoiceConfig.ChatMurmurs)
	voiceMurmur.Volume = PedestrianVoiceConfig.ChatVolume
	voiceMurmur.PlaybackSpeed = voicePitch
	voiceMurmur.RollOffMode = Enum.RollOffMode.InverseTapered
	voiceMurmur.RollOffMinDistance = PedestrianVoiceConfig.RollOffMinDistance
	voiceMurmur.RollOffMaxDistance = PedestrianVoiceConfig.RollOffMaxDistance
	voiceMurmur.Parent = head

	local voicePanic = Instance.new("Sound")
	voicePanic.Name = "VoicePanic"
	voicePanic.SoundId = pick(PedestrianVoiceConfig.PanicVocals)
	voicePanic.Volume = PedestrianVoiceConfig.PanicVolume
	voicePanic.PlaybackSpeed = math.clamp(voicePitch * 1.12, 0.9, 1.38)
	voicePanic.RollOffMode = Enum.RollOffMode.InverseTapered
	voicePanic.RollOffMinDistance = PedestrianVoiceConfig.RollOffMinDistance
	voicePanic.RollOffMaxDistance = PedestrianVoiceConfig.RollOffMaxDistance
	voicePanic.Parent = head

	local segIdx = if rand() < 0.72 and #townSegments > 0 then pick(townSegments) else pick(allSegmentIndices)
	local seg = segments[segIdx]
	local side = if rand() < 0.5 then -1 else 1
	local startT = randRange(0.15, 0.85)
	local pos = seg.startPos:Lerp(seg.endPos, startT)
	local rightVec = seg.tangent:Cross(Vector3.new(0, 1, 0))
	if rightVec.Magnitude > 1e-4 then
		rightVec = rightVec.Unit
	else
		rightVec = Vector3.new(1, 0, 0)
	end
	local spawnPos = pos + rightVec * (side * (seg.halfWidth + 4.5)) + Vector3.new(0, 3.1, 0)
	local cf = CFrame.lookAt(spawnPos, spawnPos + seg.tangent)
	torso.CFrame = cf

	applyEntityPhysics(model, "Pedestrians")

	-- MOD-19: the client (AmbienceController) animates limbs locally at 60 FPS from these attributes.
	model:SetAttribute("PedState", if isChatNPC then "Idle" else "Walk")
	model:SetAttribute("PedSpeed", 0)
	model:SetAttribute("PedPhaseOffset", randRange(0, math.pi * 2))
	model:SetAttribute("PedStride", 0)
	model:SetAttribute("PedStrideRate", 1)
	model:SetAttribute("Ragdolled", false)

	return {
		model = model,
		torso = torso,
		head = head,
		leftArm = leftArm,
		rightArm = rightArm,
		leftLeg = leftLeg,
		rightLeg = rightLeg,
		motors = { neck, leftShoulder, rightShoulder, leftHip, rightHip },
		neck = neck,
		leftShoulder = leftShoulder,
		rightShoulder = rightShoulder,
		leftHip = leftHip,
		rightHip = rightHip,
		ragdollConstraints = {},
		bloodEmitter = blood,
		impactSound = impactSound,
		voiceMurmur = voiceMurmur,
		voicePanic = voicePanic,
		voicePitch = voicePitch,
		state = if isChatNPC then "Chat" else "Walk",
		isChatNPC = isChatNPC,
		homeCF = cf,
		segIndex = segIdx,
		segDir = if rand() < 0.5 then 1 else -1,
		segT = startT,
		pavementSide = side,
		walkSpeed = randRange(6.5, 10.6),
		phase = randRange(0, math.pi * 2),
		pauseTimer = 0,
		ragdollTimer = 0,
		heavyHit = false,
		chatTimer = randRange(2, 10),
		lodAccum = 0,
		fleeDir = Vector3.new(1, 0, 0),
		fleeSpeed = 19,
		fleeTimer = 0,
		hopTimer = 0,
		panicSpeechCooldown = 0,
		poolCheckAccum = randRange(0, 1.0),
		faceYaw = nil,
		speedSmooth = 0,
		pauseTotal = 0,
		ySpeed = 0,
		lastY = spawnPos.Y,
		pubPos = nil,
		stride = 0,
		strideRate = 1,
		stridePhase = 0,
		lean = 0,
		startleClock = -100,
		sidestep = false,
		snapAt = 0,
		pauseTarget = nil,
		pauseSeg = segIdx,
		pauseDur = 0,
	}
end

--------------------------------------------------------------------------------
-- Panicked Freak-Out Sprint Helper & Bystander Scatter
--------------------------------------------------------------------------------

do
	local function filled(list: { string }, slots: { string }): { string }
		local out = {}
		for _, id in ipairs(slots) do
			if id ~= "" then
				table.insert(out, id)
			end
		end
		return if #out > 0 then out else list
	end
	local cfg = PedestrianVoiceConfig :: any
	cfg.ChatMurmurs = filled(cfg.ChatMurmurs, { cfg.Chat01, cfg.Chat02, cfg.Chat03, cfg.Chat04 })
	cfg.PanicVocals = filled(cfg.PanicVocals, { cfg.Panic01, cfg.Panic02, cfg.Panic03 })
end

local peds: { Ped } = {}

local function playChatMurmur(ped: Ped)
	pcall(function()
		ped.voiceMurmur.SoundId = pick(PedestrianVoiceConfig.ChatMurmurs)
		ped.voiceMurmur.PlaybackSpeed = math.clamp(ped.voicePitch + randRange(-0.06, 0.06), 0.78, 1.32)
		ped.voiceMurmur.Volume = PedestrianVoiceConfig.ChatVolume * randRange(0.85, 1.15)
		ped.voiceMurmur:Play()
	end)
end

local function playPanicVocal(ped: Ped)
	pcall(function()
		ped.voiceMurmur:Stop()
		ped.voicePanic.SoundId = pick(PedestrianVoiceConfig.PanicVocals)
		ped.voicePanic.PlaybackSpeed = math.clamp(ped.voicePitch * randRange(1.06, 1.2), 0.9, 1.4)
		ped.voicePanic.Volume = PedestrianVoiceConfig.PanicVolume
		ped.voicePanic:Play()
	end)
end

local function startPanicFlee(ped: Ped, threatPos: Vector3, threatVel: Vector3, allowSpeech: boolean)
	if ped.state == "Ragdoll" then
		return
	end
	local pedPos = ped.torso.Position
	local away = Vector3.new(pedPos.X - threatPos.X, 0, pedPos.Z - threatPos.Z)
	local awayDir = if away.Magnitude > 0.2 then away.Unit else Vector3.new(randRange(-1, 1), 0, randRange(-1, 1)).Unit

	-- Blend away + perpendicular escape vector so pedestrians sprint cleanly out of the van's path
	local flatVel = Vector3.new(threatVel.X, 0, threatVel.Z)
	local fleeVec = awayDir
	if flatVel.Magnitude > 4 then
		local vanDir = flatVel.Unit
		local perp = Vector3.new(-vanDir.Z, 0, vanDir.X)
		if perp:Dot(awayDir) < 0 then
			perp = -perp
		end
		fleeVec = (awayDir * 0.58 + perp * 0.42)
		if fleeVec.Magnitude > 1e-3 then
			fleeVec = fleeVec.Unit
		else
			fleeVec = awayDir
		end
	end

	local wasFleeing = (ped.state == "Flee")
	ped.startleClock = os.clock() -- MOD-19: clients play the startled hop locally
	ped.state = "Flee"
	ped.fleeDir = fleeVec
	ped.sidestep = false
	ped.fleeSpeed = randRange(14.0, 16.0)
	ped.fleeTimer = randRange(2.2, 3.2)
	if not wasFleeing then
		ped.hopTimer = 0.28 -- expressive startled hop on panic trigger!
	end

	if allowSpeech and ped.panicSpeechCooldown <= 0 then
		ped.panicSpeechCooldown = randRange(4.0, 7.0)
		playPanicVocal(ped)
	end
end

--------------------------------------------------------------------------------
-- RAGE-Style BallSocketConstraint Ragdoll Conversion & Recovery
--------------------------------------------------------------------------------

local function clearRagdollConstraints(ped: Ped)
	for _, inst in ipairs(ped.ragdollConstraints) do
		if inst.Parent then
			inst:Destroy()
		end
	end
	table.clear(ped.ragdollConstraints)
end

local function triggerRagdoll(ped: Ped, carVel: Vector3, carPos: Vector3)
	if ped.state == "Ragdoll" then
		return
	end
	local speed = carVel.Magnitude
	ped.state = "Ragdoll"
	ped.model:SetAttribute("Ragdolled", true)
	ped.model:SetAttribute("PedState", "Ragdoll")
	ped.heavyHit = speed >= 26
	ped.ragdollTimer = if ped.heavyHit then randRange(7.5, 10.5) else randRange(4.2, 6.2)

	playPanicVocal(ped)

	for _, m in ipairs(ped.motors) do
		m.Enabled = false
	end

	clearRagdollConstraints(ped)

	local function addJoint(p0: BasePart, p1: BasePart, c0: CFrame, c1: CFrame, upperAngle: number)
		local a0 = Instance.new("Attachment")
		a0.CFrame = c0
		a0.Parent = p0
		local a1 = Instance.new("Attachment")
		a1.CFrame = c1
		a1.Parent = p1

		local bs = Instance.new("BallSocketConstraint")
		bs.Attachment0 = a0
		bs.Attachment1 = a1
		bs.LimitsEnabled = true
		bs.UpperAngle = upperAngle
		bs.TwistLimitsEnabled = true
		bs.TwistLowerAngle = -35
		bs.TwistUpperAngle = 35
		bs.Parent = p0

		table.insert(ped.ragdollConstraints, a0)
		table.insert(ped.ragdollConstraints, a1)
		table.insert(ped.ragdollConstraints, bs)
	end

	addJoint(ped.torso, ped.head, CFrame.new(0, 1.0, 0), CFrame.new(0, -0.6, 0), 40)
	addJoint(ped.torso, ped.leftArm, CFrame.new(-1.4, 0.8, 0), CFrame.new(0, 0.8, 0), 70)
	addJoint(ped.torso, ped.rightArm, CFrame.new(1.4, 0.8, 0), CFrame.new(0, 0.8, 0), 70)
	addJoint(ped.torso, ped.leftLeg, CFrame.new(-0.5, -1.0, 0), CFrame.new(0, 1.0, 0), 60)
	addJoint(ped.torso, ped.rightLeg, CFrame.new(0.5, -1.0, 0), CFrame.new(0, 1.0, 0), 60)

	local parts = { ped.torso, ped.head, ped.leftArm, ped.rightArm, ped.leftLeg, ped.rightLeg }
	for _, p in ipairs(parts) do
		p.Anchored = false
		p.CanCollide = true
	end
	applyEntityPhysics(ped.model, "RagdollPedestrians")

	-- Realistic RAGE-style velocity-scaled impact impulse + bonnet-roll upward kick + tumble torque
	local hitPos = ped.torso.Position
	local dir = Vector3.new(hitPos.X - carPos.X, 0, hitPos.Z - carPos.Z)
	if dir.Magnitude > 1e-3 then
		dir = dir.Unit
	else
		local flat = Vector3.new(carVel.X, 0, carVel.Z)
		dir = if flat.Magnitude > 1e-3 then flat.Unit else Vector3.new(0, 0, -1)
	end

	-- Crisp launch: carried along with the van plus a speed-scaled upward kick, then a tumble spin
	local launchVel = carVel * 1.35 + Vector3.new(0, math.clamp(14 + speed * 0.35, 18, 38), 0)
	local spinAxis = Vector3.new(0, 1, 0):Cross(Vector3.new(carVel.X, 0, carVel.Z))
	spinAxis = if spinAxis.Magnitude > 1e-3 then spinAxis.Unit else Vector3.xAxis
	local spin = spinAxis * math.clamp(6 + speed * 0.2, 8, 18)
	for _, p in ipairs(parts) do
		p.AssemblyLinearVelocity = launchVel
		p.AssemblyAngularVelocity = spin + Vector3.new(randRange(-2, 2), randRange(-3, 3), randRange(-2, 2))
	end
	pcall(function()
		ped.torso:SetNetworkOwner(nil)
	end)

	pcall(function()
		ped.impactSound.PlaybackSpeed = randRange(0.92, 1.22)
		ped.impactSound:Play()
	end)

	-- Minimal, Roblox-safe impact visual on medium/hard collisions
	if speed >= 20 then
		ped.bloodEmitter:Emit(if speed >= 40 then 10 else 6)
	end

	-- Nearby bystanders within ~28 studs freak out and scatter away!
	for _, other in ipairs(peds) do
		if other ~= ped and other.state ~= "Ragdoll" and other.model.Parent then
			local d = (other.torso.Position - hitPos).Magnitude
			if d <= 28 then
				startPanicFlee(other, hitPos, carVel, true)
			end
		end
	end
end

local function resetMotors(ped: Ped)
	ped.neck.C0 = CFrame.new(0, 1.0, 0)
	ped.leftShoulder.C0 = CFrame.new(-1.4, 0.8, 0)
	ped.rightShoulder.C0 = CFrame.new(1.4, 0.8, 0)
	ped.leftHip.C0 = CFrame.new(-0.5, -1.0, 0)
	ped.rightHip.C0 = CFrame.new(0.5, -1.0, 0)
end

local function snapPedBackToRoad(ped: Ped)
	local curPos = ped.torso.Position
	local bestIdx = ped.segIndex
	local bestDistSq = math.huge
	for i, mid in ipairs(segMidpoints) do
		local dx = mid.X - curPos.X
		local dz = mid.Z - curPos.Z
		local dSq = dx * dx + dz * dz
		if dSq < bestDistSq then
			bestDistSq = dSq
			bestIdx = i
		end
	end
	ped.segIndex = bestIdx
	ped.segT = randRange(0.2, 0.8)
	ped.state = "Walk"
end

local function recoverFromRagdoll(ped: Ped)
	clearRagdollConstraints(ped)
	local parts = { ped.torso, ped.head, ped.leftArm, ped.rightArm, ped.leftLeg, ped.rightLeg }
	for _, p in ipairs(parts) do
		p.CanCollide = (p == ped.torso or p == ped.head)
		p.AssemblyLinearVelocity = Vector3.zero
		p.AssemblyAngularVelocity = Vector3.zero
	end
	ped.torso.Anchored = true
	applyEntityPhysics(ped.model, "Pedestrians")
	for _, m in ipairs(ped.motors) do
		m.Enabled = true
	end
	resetMotors(ped)
	ped.model:SetAttribute("Ragdolled", false)
	ped.faceYaw = nil
	ped.snapAt = os.clock()

	if ped.isChatNPC then
		ped.torso.CFrame = ped.homeCF
		ped.state = "Chat"
	else
		local seg = segments[ped.segIndex]
		local pos = seg.startPos:Lerp(seg.endPos, ped.segT)
		local rightVec = seg.tangent:Cross(Vector3.new(0, 1, 0))
		rightVec = if rightVec.Magnitude > 1e-4 then rightVec.Unit else Vector3.new(1, 0, 0)
		local spawnPos = pos + rightVec * (ped.pavementSide * (seg.halfWidth + 4.5)) + Vector3.new(0, 3.1, 0)
		ped.torso.CFrame = CFrame.lookAt(spawnPos, spawnPos + seg.tangent * ped.segDir)
		ped.state = "Walk"
	end
end

--------------------------------------------------------------------------------
-- Spawn 115 Pedestrians (18 Chatting Pairs + 79 Walkers/Joggers)
--------------------------------------------------------------------------------

for pairIdx = 1, CHAT_PAIRS do
	local segIdx = if #townSegments > 0 then townSegments[((pairIdx - 1) % #townSegments) + 1] else 1
	local seg = segments[segIdx]
	local t = randRange(0.20, 0.80)
	local side = if pairIdx % 2 == 0 then 1 else -1
	local rightVec = seg.tangent:Cross(Vector3.new(0, 1, 0))
	rightVec = if rightVec.Magnitude > 1e-4 then rightVec.Unit else Vector3.new(1, 0, 0)
	local base = seg.startPos:Lerp(seg.endPos, t) + rightVec * (side * (seg.halfWidth + 5.2)) + Vector3.new(0, 3.1, 0)
	local posA = base - seg.tangent * 2.1
	local posB = base + seg.tangent * 2.1

	local pedA = createPedRig(#peds + 1, true)
	pedA.homeCF = CFrame.lookAt(posA, posB)
	pedA.torso.CFrame = pedA.homeCF
	table.insert(peds, pedA)

	local pedB = createPedRig(#peds + 1, true)
	pedB.homeCF = CFrame.lookAt(posB, posA)
	pedB.torso.CFrame = pedB.homeCF
	pedB.chatTimer = pedA.chatTimer + 3.5
	table.insert(peds, pedB)
end

while #peds < PED_COUNT do
	table.insert(peds, createPedRig(#peds + 1, false))
end

--------------------------------------------------------------------------------
-- Helpers: Active Moving Vehicles & Proximity Pooling
--------------------------------------------------------------------------------

type MovingCar = {
	pos: Vector3,
	vel: Vector3,
	speed: number,
	isPlayerVan: boolean,
	cf: CFrame?,
}

local vanPrevPos: Vector3? = nil
local vanPrevClock = 0

local function findPlayerVan(): Model?
	local van = Workspace:FindFirstChild("ElectriciansTradeVan") or Workspace:FindFirstChild("TradesVan") or Workspace:FindFirstChild("ServiceVan")
	if van and van:IsA("Model") then
		return van
	end
	for _, child in ipairs(Workspace:GetChildren()) do
		if child:IsA("Model") and child:GetAttribute("IsPlayerVehicle") == true then
			return child
		end
	end
	return nil
end

local function gatherMovingVehicles(): ({ MovingCar }, MovingCar?)
	local out: { MovingCar } = {}
	local playerVan: MovingCar? = nil
	local van = findPlayerVan()
	local chassis: BasePart? = nil
	if van then
		chassis = van.PrimaryPart or van:FindFirstChild("Chassis") :: BasePart?
	end
	if van and chassis and chassis:IsA("BasePart") then
		local now = os.clock()
		local pos = chassis.Position
		local v = chassis.AssemblyLinearVelocity
		local moved = 0
		if vanPrevPos and now > vanPrevClock then
			moved = (pos - vanPrevPos).Magnitude / math.max(1 / 240, now - vanPrevClock)
		end
		vanPrevPos = pos
		vanPrevClock = now
		-- Network-owned client physics can lag server AssemblyLinearVelocity; use positional speed too
		local spd = math.max(v.Magnitude, moved)
		local vel = if v.Magnitude >= moved then v else chassis.CFrame.LookVector * spd
		local entry: MovingCar = { pos = pos, vel = vel, speed = spd, isPlayerVan = true, cf = chassis.CFrame }
		playerVan = entry
		if spd >= 8 then
			table.insert(out, entry)
		end
	end
	-- Polite AI traffic: cruising NPC cars never ragdoll or hurt pedestrians (they brake instead).
	return out, playerVan
end

-- Van body OBB hit test (bumper-to-bumper extents) against a pedestrian torso position
local function vanHitsPed(car: MovingCar, pedPos: Vector3): boolean
	local cf = car.cf
	if not cf then
		return false
	end
	local function inside(at: CFrame): boolean
		local lp = at:PointToObjectSpace(pedPos)
		return math.abs(lp.X) <= 5.5 and math.abs(lp.Z) <= 9.5 and math.abs(lp.Y) <= 6
	end
	-- Bumper sweep: current pose plus a short lookahead so fast vans register the hit immediately
	return inside(cf) or inside(cf + car.vel * 0.06)
end

local function pickNextSegment(nodeId: string, currentSegIdx: number): (number, number)
	local list = segmentsByNode[nodeId]
	if not list or #list == 0 then
		return currentSegIdx, 1
	end
	local candidates: { number } = {}
	for _, idx in ipairs(list) do
		if idx ~= currentSegIdx then
			table.insert(candidates, idx)
		end
	end
	local chosen = if #candidates > 0 then pick(candidates) else currentSegIdx
	local seg = segments[chosen]
	local dir = if seg.from == nodeId then 1 else -1
	return chosen, dir
end

local function pickPooledPedSegment(focusPos: Vector3): number
	local candidates: { number } = {}
	for i, mid in ipairs(segMidpoints) do
		local d = (mid - focusPos).Magnitude
		if d >= POOL_MIN_SPAWN and d <= POOL_MAX_SPAWN then
			table.insert(candidates, i)
		end
	end
	if #candidates > 0 then
		return pick(candidates)
	end
	return if #townSegments > 0 then pick(townSegments) else 1
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- MOD-19: Smooth 60 FPS pedestrian motion helpers
-- Root causes of the old "stop-motion" look:
--   * Distance LOD skipped whole server frames (minDist 175-380 -> 20 Hz, >380 -> 5 Hz), so
--     torso CFrames AND Motor6D.C0 limb poses arrived as coarse jumps.
--   * Limb poses were written to Motor6D.C0 on the SERVER; joint C0 replication is not
--     interpolated on clients, so every limb update showed up as a discrete step.
--   * Facing snapped instantly at every segment corner / direction flip; corner pauses froze
--     the ped mid-stride; panic/sidestep teleported chat NPCs back to homeCF.
-- Now: every active pedestrian is simulated every server frame, the torso is moved with
-- damped smooth yaw, and limb animation is driven client-side at RenderStepped from the
-- published PedState / PedSpeed / PedStride / PedPhaseOffset attributes.
--------------------------------------------------------------------------------

local SMOOTH_SIM_DIST = 460 -- within this range (any player / van) simulate every frame
local TWO_PI = math.pi * 2

local function wrapAngle(a: number): number
	return (a + math.pi) % TWO_PI - math.pi
end

local function yawOf(cf: CFrame): number
	local look = cf.LookVector
	return math.atan2(-look.X, -look.Z)
end

-- Smoothly rotate the pedestrian's facing toward dir (exponential damping), place torso at pos.
-- advance the shared stride phase exactly like the client does (rate * amplitude blend)
local function advanceStride(ped: Ped, dt: number)
	if ped.stride > 0.001 then
		ped.stridePhase = (ped.stridePhase + dt * ped.strideRate * math.clamp(ped.stride, 0, 1.2)) % TWO_PI
	end
end

local function placeSmooth(ped: Ped, pos: Vector3, dir: Vector3, dt: number, turnRate: number, hop: number?)
	local flat = Vector3.new(dir.X, 0, dir.Z)
	local cur = ped.faceYaw
	local targetYaw = if flat.Magnitude > 1e-3 then math.atan2(-flat.X, -flat.Z) else (cur or yawOf(ped.torso.CFrame))
	if cur == nil or os.clock() - ped.snapAt < 0.15 then
		cur = targetYaw -- fresh spawn / teleport / recovery: face correctly immediately
	elseif (ped.torso.Position - pos).Magnitude > 14 then
		cur = targetYaw
		ped.snapAt = os.clock()
	end
	local alpha = 1 - math.exp(-turnRate * dt)
	local newYaw = cur + wrapAngle(targetYaw - cur) * alpha
	ped.faceYaw = newYaw
	-- MOD-19 body motion (server-side so it replicates with the torso): vertical step bounce
	-- twice per stride, gentle forward lean when hurrying / panicking, slight torso yaw twist.
	local amp = ped.stride * math.clamp((ped.speedSmooth - 0.15) / 1.2, 0, 1)
	local panic = if ped.state == "Flee" then 1 else 0
	local c = math.cos(ped.stridePhase)
	local bobAmp = (0.10 + 0.08 * panic) * amp
	local bob = math.abs(c) * bobAmp - 0.5 * bobAmp
	local leanTarget = math.rad(10) * panic * amp + math.clamp((ped.speedSmooth - 9) / 6, 0, 1) * math.rad(4) * (1 - panic)
	ped.lean += (leanTarget - ped.lean) * (1 - math.exp(-6 * dt))
	local twist = math.rad(5) * math.sin(ped.stridePhase) * amp * (1 - 0.4 * panic)
	ped.torso.CFrame = CFrame.new(pos + Vector3.new(0, bob + (hop or 0), 0))
		* CFrame.Angles(0, newYaw, 0)
		* CFrame.Angles(0, twist, 0)
		* CFrame.Angles(-ped.lean, 0, 0)
end

local function pavementPoint(ped: Ped, segIdx: number, t: number): (Vector3, Vector3)
	local seg = segments[segIdx]
	local pos = seg.startPos:Lerp(seg.endPos, math.clamp(t, 0, 1))
	local rightVec = seg.tangent:Cross(Vector3.new(0, 1, 0))
	rightVec = if rightVec.Magnitude > 1e-4 then rightVec.Unit else Vector3.new(1, 0, 0)
	local forward = seg.tangent * ped.segDir
	local flatForward = Vector3.new(forward.X, 0, forward.Z)
	flatForward = if flatForward.Magnitude < 1e-3 then Vector3.new(0, 0, -1) else flatForward.Unit
	return pos + rightVec * (ped.pavementSide * (seg.halfWidth + 4.5)) + Vector3.new(0, 3.1, 0), flatForward
end

local function setAttrIfChanged(model: Model, name: string, value: any)
	if model:GetAttribute(name) ~= value then
		model:SetAttribute(name, value)
	end
end

local function publishAnim(ped: Ped, dt: number)
	local model = ped.model
	local state = ped.state
	local pos = ped.torso.Position
	local measured = 0
	local prev = ped.pubPos
	if prev and dt > 1e-4 then
		local dx, dz = pos.X - prev.X, pos.Z - prev.Z
		measured = math.sqrt(dx * dx + dz * dz) / dt
		if measured > 40 then
			measured = 0 -- teleport / pooling recycle, not real walking
		end
	end
	ped.pubPos = pos

	local target = 0
	local label = "Idle"
	local strideTarget = 0
	local strideRate = 1
	if state == "Walk" then
		if ped.pauseTimer > 0 then
			label = "Idle"
			target = math.min(measured, 3)
			strideTarget = math.clamp(measured / 6, 0, 0.35)
			strideRate = 6
		else
			label = "Walk"
			target = ped.walkSpeed
			strideTarget = 1
			strideRate = ped.walkSpeed * 0.95
		end
	elseif state == "Flee" then
		label = if ped.sidestep then "Sidestep" else "Panic"
		target = ped.fleeSpeed
		strideTarget = 1
		strideRate = ped.fleeSpeed * 1.15
	elseif state == "Chat" then
		label = "Chat"
	end

	-- Blend published speed so walk -> idle -> walk never snaps the client's stride amplitude
	local k = if target > ped.speedSmooth then 9 else 6
	ped.speedSmooth += (target - ped.speedSmooth) * (1 - math.exp(-k * dt))
	if math.abs(ped.speedSmooth - target) < 0.02 then
		ped.speedSmooth = target
	end
	ped.stride += (strideTarget - ped.stride) * (1 - math.exp(-7 * dt))
	if strideTarget > 0 then
		ped.strideRate += (strideRate - ped.strideRate) * (1 - math.exp(-6 * dt))
	end

	advanceStride(ped, dt)
	setAttrIfChanged(model, "PedState", label)
	setAttrIfChanged(model, "PedSpeed", math.floor(ped.speedSmooth * 20 + 0.5) / 20)
	setAttrIfChanged(model, "PedStride", math.floor(ped.stride * 50 + 0.5) / 50)
	setAttrIfChanged(model, "PedStrideRate", math.floor(ped.strideRate * 20 + 0.5) / 20)
	if state == "Flee" and os.clock() - ped.startleClock < 0.3 then
		setAttrIfChanged(model, "PedStartle", math.floor(ped.startleClock * 100) / 100)
	end
end

-- Main Simulation Loop (Distance-LOD + Proximity Pooling + Panicked Flee + RAGE Ragdoll)
--------------------------------------------------------------------------------

RunService.Heartbeat:Connect(function(rawDt: number)
	local dt = math.min(rawDt, 0.05)

	local playerPositions: { Vector3 } = {}
	for _, plr in ipairs(Players:GetPlayers()) do
		local char = plr.Character
		local hrp = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
		if hrp then
			table.insert(playerPositions, hrp.Position)
		end
	end

	local cars, playerVan = gatherMovingVehicles()
	local primaryFocus = if playerVan then playerVan.pos else playerPositions[1]

	for _, ped in ipairs(peds) do
		if not ped.model.Parent then
			continue
		end

		if ped.panicSpeechCooldown > 0 then
			ped.panicSpeechCooldown -= dt
		end

		if ped.state == "Ragdoll" then
			ped.ragdollTimer -= dt
			if ped.ragdollTimer <= 0 then
				recoverFromRagdoll(ped)
			end
			continue
		end

		local pedPos = ped.torso.Position
		local minDist = 9999
		for _, ppos in ipairs(playerPositions) do
			local d = (ppos - pedPos).Magnitude
			if d < minDist then
				minDist = d
			end
		end
		if playerVan then
			local vd = (playerVan.pos - pedPos).Magnitude
			if vd < minDist then
				minDist = vd
			end
		end

		-- Smart proximity pooling: recycle faraway walkers near wherever Jake is driving/exploring
		if not ped.isChatNPC and primaryFocus then
			ped.poolCheckAccum += dt
			if ped.poolCheckAccum >= 1.1 then
				ped.poolCheckAccum = 0
				if minDist > POOL_MAX_DIST then
					local newSeg = pickPooledPedSegment(primaryFocus)
					local seg = segments[newSeg]
					ped.segIndex = newSeg
					ped.segT = randRange(0.15, 0.85)
					ped.segDir = if rand() < 0.5 then 1 else -1
					ped.state = "Walk"
					local rightVec = seg.tangent:Cross(Vector3.new(0, 1, 0))
					rightVec = if rightVec.Magnitude > 1e-4 then rightVec.Unit else Vector3.new(1, 0, 0)
					local pos = seg.startPos:Lerp(seg.endPos, ped.segT)
					local spawnPos = pos + rightVec * (ped.pavementSide * (seg.halfWidth + 4.5)) + Vector3.new(0, 3.1, 0)
					ped.torso.CFrame = CFrame.lookAt(spawnPos, spawnPos + seg.tangent * ped.segDir)
					ped.faceYaw = nil
					ped.snapAt = os.clock()
					continue
				end
			end
		end

		-- Distance LOD to keep 115 NPCs silky smooth on RTX 2060
		-- MOD-19: no frame skipping for any pedestrian near a player (was 20 Hz at 175-380 studs,
		-- 5 Hz beyond, which made movement and limb poses visibly step). Only very distant peds
		-- are throttled, and only mildly.
		local stepInterval = if minDist < SMOOTH_SIM_DIST then 0 elseif minDist < 620 then 1 / 30 else 0.1
		ped.lodAccum += dt
		if ped.lodAccum < stepInterval then
			continue
		end
		local stepDt = ped.lodAccum
		ped.lodAccum = 0

		-- 1) Car-hit collision check runs FIRST (100% active during Walk, Chat, AND Flee!)
		local hit = false
		for _, car in ipairs(cars) do
			if car.speed >= 8 and vanHitsPed(car, pedPos) then
				triggerRagdoll(ped, car.vel, car.pos)
				hit = true
				break
			end
		end
		if hit then
			continue
		end

		-- 2) Smart heading-cone sidestep: ONLY react when vehicle is genuinely aimed at the pedestrian!
		-- Driving past normally in a parallel road lane leaves pedestrians walking calmly & realistically.
		if playerVan and playerVan.speed >= 12 then
			local toPed = pedPos - playerVan.pos
			if math.abs(toPed.Y) < 9 then
				local velFlat = Vector3.new(playerVan.vel.X, 0, playerVan.vel.Z)
				if velFlat.Magnitude > 1 then
					local velUnit = velFlat.Unit
					local toPedFlat = Vector3.new(toPed.X, 0, toPed.Z)
					local dist = toPedFlat.Magnitude
					if dist > 0.5 and dist < 42 then
						local fwdDist = toPedFlat:Dot(velUnit)
						local headingDot = (toPedFlat / dist):Dot(velUnit)
						local rightUnit = velUnit:Cross(Vector3.new(0, 1, 0))
						local latSigned = toPedFlat:Dot(rightUnit)
						local latOffset = math.abs(latSigned)
						-- Strictly inside the vehicle's projected path cone: brisk immediate sidestep away from the line
						if fwdDist > 0 and fwdDist < 42 and headingDot > 0.65 and latOffset < 8.5 then
							local dodgeSign = if latSigned >= 0 then 1 else -1
							local sideDir = (rightUnit * dodgeSign + velUnit * 0.18).Unit
							ped.state = "Flee"
							ped.sidestep = true
							ped.fleeDir = sideDir
							ped.fleeSpeed = randRange(16.5, 19.5) -- brisk, immediate sidestep off the van's line
							ped.fleeTimer = randRange(1.05, 1.45)
							ped.hopTimer = 0 -- calm realistic sidestep, no dramatic cartoon leap
							if dist < 20 and ped.panicSpeechCooldown <= 0 then
								ped.panicSpeechCooldown = randRange(4.5, 7.5)
								playPanicVocal(ped)
							end
						end
					end
				end
			end
		end

		-- 3) State behaviour
		if ped.state == "Flee" then
			ped.fleeTimer -= stepDt

			-- Free-running panicked sprint directly off-spline across pavements, grass & verges!
			local nextX = math.clamp(pedPos.X + ped.fleeDir.X * ped.fleeSpeed * stepDt, MapCatalog.Bounds.minX + 40, MapCatalog.Bounds.maxX - 40)
			local nextZ = math.clamp(pedPos.Z + ped.fleeDir.Z * ped.fleeSpeed * stepDt, MapCatalog.Bounds.minZ + 40, MapCatalog.Bounds.maxZ - 40)
			local groundY = MapCatalog.GetTerrainHeight(nextX, nextZ)
			local rDist, rHalfW, rY = MapCatalog.GetNearestRoadInfo(nextX, nextZ)
			if rDist < rHalfW + 10 then
				groundY = math.max(groundY, rY)
			end

			-- Startled hop arc on initial panic trigger
			local hopOffset = 0
			if ped.hopTimer > 0 then
				ped.hopTimer = math.max(0, ped.hopTimer - stepDt)
				local hopT = 1 - (ped.hopTimer / 0.28)
				hopOffset = math.sin(hopT * math.pi) * 2.2
			end

			local worldPos = Vector3.new(nextX, groundY + 3.1, nextZ)
			placeSmooth(ped, worldPos, ped.fleeDir, stepDt, 9, hopOffset)

			if ped.fleeTimer <= 0 then
				if ped.isChatNPC then
					-- MOD-19: walk back home smoothly instead of teleporting to homeCF
					local home = ped.homeCF.Position
					local toHome = Vector3.new(home.X - nextX, 0, home.Z - nextZ)
					if toHome.Magnitude > 1.2 then
						ped.fleeDir = toHome.Unit
						ped.fleeSpeed = 7.5
						ped.sidestep = false
						ped.fleeTimer = 0
					else
						resetMotors(ped)
						ped.torso.CFrame = ped.homeCF
						ped.faceYaw = yawOf(ped.homeCF)
						ped.state = "Chat"
					end
				else
					resetMotors(ped)
					snapPedBackToRoad(ped)
				end
			end
		elseif ped.state == "Chat" then
			-- MOD-19: chat nods / gestures are animated client-side at 60 FPS.
			ped.phase += stepDt * 3.2
			ped.chatTimer -= stepDt
			if ped.chatTimer <= 0 then
				ped.chatTimer = randRange(4.5, 11.0)
				if minDist < 44 then
					playChatMurmur(ped)
				end
			end
		elseif ped.state == "Walk" then
			if ped.pauseTimer > 0 then
				-- MOD-19: eased corner transition. Instead of freezing mid-stride, glide onto the
				-- new segment's pavement line while smoothly turning to face the new direction.
				ped.pauseTimer -= stepDt
				local target = ped.pauseTarget
				local from = ped.pauseFrom
				local _, fwd = pavementPoint(ped, ped.segIndex, ped.segT)
				if target and from then
					local prog = 1 - math.clamp(ped.pauseTimer / math.max(0.05, ped.pauseDur), 0, 1)
					local ease = prog * prog * (3 - 2 * prog)
					placeSmooth(ped, from:Lerp(target, ease), fwd, stepDt, 6)
					if ped.pauseTimer <= 0 then
						ped.pauseTarget = nil
						ped.pauseFrom = nil
					end
				else
					placeSmooth(ped, pedPos, fwd, stepDt, 6)
				end
			else
				local seg = segments[ped.segIndex]
				local stepT = (ped.walkSpeed * stepDt) / math.max(1, seg.length)
				ped.segT += stepT * ped.segDir

				local turned = false
				if ped.segT >= 1 then
					ped.segIndex, ped.segDir = pickNextSegment(seg.to, ped.segIndex)
					ped.segT = if ped.segDir == 1 then 0 else 1
					turned = true
				elseif ped.segT <= 0 then
					ped.segIndex, ped.segDir = pickNextSegment(seg.from, ped.segIndex)
					ped.segT = if ped.segDir == 1 then 0 else 1
					turned = true
				end

				local worldPos, flatForward = pavementPoint(ped, ped.segIndex, ped.segT)
				if turned then
					ped.pauseDur = math.max(0.35, randRange(0.2, 0.9))
					ped.pauseTimer = ped.pauseDur
					ped.pauseTarget = worldPos
					ped.pauseFrom = pedPos
					placeSmooth(ped, pedPos, flatForward, stepDt, 5)
				else
					placeSmooth(ped, worldPos, flatForward, stepDt, 8)
				end
				ped.phase += stepDt * ped.walkSpeed * 0.95
			end
		end

		publishAnim(ped, stepDt)
	end

	-- Pedestrian-to-pedestrian separation: CFrame-stepped walkers ignore CanCollide, so push any two
	-- non-ragdoll pedestrians closer than 2.8 studs (X, Z) smoothly apart.
	for i = 1, #peds do
		local a = peds[i]
		if a.state ~= "Ragdoll" then
			local pa = a.torso.Position
			for j = i + 1, #peds do
				local b = peds[j]
				if b.state ~= "Ragdoll" then
					local pb = b.torso.Position
					local dx, dz = pb.X - pa.X, pb.Z - pa.Z
					local d = math.sqrt(dx * dx + dz * dz)
					if d < 2.8 and math.abs(pb.Y - pa.Y) < 4 then
						local nx, nz
						if d > 1e-3 then
							nx, nz = dx / d, dz / d
						else
							nx, nz = 1, 0
						end
						local push = (2.8 - d) * 0.5
						a.torso.CFrame = a.torso.CFrame - Vector3.new(nx * push, 0, nz * push)
						b.torso.CFrame = b.torso.CFrame + Vector3.new(nx * push, 0, nz * push)
						pa = a.torso.Position
					end
				end
			end
		end
	end
end)

-- World-load gate: publish PedestriansReady and recompute WorldReady / TradesWorldReady
ReplicatedStorage:SetAttribute("PedestriansReady", true)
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

print(string.format("[Trades] PedestrianService ready: %d NPCs (%d chatting pairs + %d walkers) with panicked flee & RAGE ragdoll physics.", #peds, CHAT_PAIRS, #peds - CHAT_PAIRS * 2))
