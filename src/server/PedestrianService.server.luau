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
		if p:GetAttribute("PedCosmetic") == true then
			p.Massless = true -- welded hair / clothing details never add physics weight
		elseif ragdoll and p.Name ~= "Torso" then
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
	Color3.fromRGB(40, 58, 92), -- navy
	Color3.fromRGB(52, 54, 60), -- charcoal
	Color3.fromRGB(78, 86, 58), -- olive
	Color3.fromRGB(112, 44, 52), -- burgundy
	Color3.fromRGB(92, 116, 146), -- denim blue
	Color3.fromRGB(196, 186, 166), -- beige
	Color3.fromRGB(150, 152, 156), -- grey marl
	Color3.fromRGB(36, 36, 40), -- black
	Color3.fromRGB(70, 104, 96), -- muted teal
}

local TROUSER_COLOURS = {
	Color3.fromRGB(44, 58, 86), -- dark denim
	Color3.fromRGB(36, 38, 44), -- black jeans
	Color3.fromRGB(70, 72, 76), -- charcoal chinos
	Color3.fromRGB(122, 108, 86), -- khaki
	Color3.fromRGB(62, 66, 54), -- olive cargos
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
	-- MOD-25 ground snapping: cached downward raycast result + smoothed sole height
	groundHitY: number?, -- last raycast hit Y (actual top of pavement / collar / road / terrain)
	groundRayX: number,
	groundRayZ: number,
	groundRayAt: number,
	soleY: number?, -- smoothed world Y the soles are currently resting at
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

-- Cosmetic piece (hair, neck, sleeve, shoe, collar...) welded to a body part at a body-local offset.
-- Welded pieces follow their body part through walking animation AND ragdoll automatically.
local function cosmeticPiece(
	model: Model,
	bodyPart: BasePart,
	name: string,
	size: Vector3,
	offset: CFrame,
	colour: Color3,
	shape: string?, -- "Ellipsoid" (default) | "Block" | "Cylinder" (cylinder axis along local X)
	material: Enum.Material?
): Part
	local p = makeLimb(model, name, size, colour, material or Enum.Material.SmoothPlastic)
	p.Massless = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p:SetAttribute("PedCosmetic", true) -- kept massless by applyEntityPhysics
	local kind = shape or "Ellipsoid"
	if kind == "Ellipsoid" then
		-- NOTE: a Part with Shape = Ball is ALWAYS a sphere of its SMALLEST axis, so the old
		-- stretched "hair balls" collapsed into tiny spheres buried in the head. A SpecialMesh
		-- sphere is a true ellipsoid that fills the whole Size, so hair keeps its sculpted shape.
		local mesh = Instance.new("SpecialMesh")
		mesh.MeshType = Enum.MeshType.Sphere
		mesh.Parent = p
	elseif kind == "Cylinder" then
		p.Shape = Enum.PartType.Cylinder
	end
	p.CFrame = bodyPart.CFrame * offset
	local w = Instance.new("WeldConstraint")
	w.Part0 = bodyPart
	w.Part1 = p
	w.Parent = p
	return p
end

-- Head geometry used by every hair style (head-local: +Y up, -Z = face / front, +Z = back).
-- Head part is 1.2 x 1.2 x 1.2 with the classic Head mesh, so the rendered skull radius is ~0.6.

local BEANIE_COLOURS = {
	Color3.fromRGB(44, 62, 96), -- navy
	Color3.fromRGB(128, 42, 46), -- burgundy
	Color3.fromRGB(74, 84, 58), -- olive
	Color3.fromRGB(62, 64, 70), -- charcoal
	Color3.fromRGB(176, 160, 132), -- beige
}

-- 6 Jailbreak-style hair / headwear styles built from clean, solid Block/cap shells that sit
-- strictly OUTSIDE the 1.2x1.2x1.2 Head cylinder (radius 0.60, Y in [-0.60, +0.60]).
-- Why Blocks instead of thin ellipsoids? Ellipsoids curve inward near their edges, causing the
-- top rim and sides of the Roblox Head cylinder to poke through as patchy clipping blotches.
-- Every outer shell face here clears +-0.60 by >= 0.08 studs and stays above Y >= +0.33 at the
-- forehead (Z = -0.60), so eyes/face are 100% unobstructed and the skull never pokes through.
local CAP_COLOURS = {
	Color3.fromRGB(36, 48, 72), -- navy
	Color3.fromRGB(42, 44, 48), -- charcoal
	Color3.fromRGB(132, 38, 42), -- red
	Color3.fromRGB(58, 76, 54), -- olive
	Color3.fromRGB(184, 152, 62), -- ochre
}

local function buildPedHair(model: Model, head: BasePart, index: number, hairCol: Color3)
	local style = (index % 6) + 1
	model:SetAttribute("HairStyle", style)
	local function part(
		name: string,
		size: Vector3,
		offset: CFrame,
		colour: Color3?,
		shape: string?,
		material: Enum.Material?
	)
		return cosmeticPiece(model, head, name, size, offset, colour or hairCol, shape or "Block", material)
	end

	if style == 1 then
		-- Short crop: solid crown cap + layered top tuft + full back + sideburns (>= 0.08 stud clearance)
		part("Hair", Vector3.new(1.38, 0.34, 1.40), CFrame.new(0, 0.56, 0.02))
		part("HairTop", Vector3.new(1.36, 0.14, 1.36), CFrame.new(0, 0.74, 0.02))
		part("HairBack", Vector3.new(1.38, 0.88, 0.24), CFrame.new(0, 0.08, 0.60))
		part("HairSideL", Vector3.new(0.18, 0.68, 0.86), CFrame.new(-0.61, 0.16, 0.26))
		part("HairSideR", Vector3.new(0.18, 0.68, 0.86), CFrame.new(0.61, 0.16, 0.26))
	elseif style == 2 then
		-- Swept quiff / fringe: clean crown + bold sculpted quiff strictly above the forehead + back/sides
		part("Hair", Vector3.new(1.38, 0.34, 1.40), CFrame.new(0, 0.56, 0.02))
		part("HairFringe", Vector3.new(1.22, 0.26, 0.68), CFrame.new(0.04, 0.74, -0.34) * CFrame.Angles(math.rad(-10), math.rad(-6), math.rad(4)))
		part("HairBack", Vector3.new(1.38, 0.88, 0.24), CFrame.new(0, 0.08, 0.60))
		part("HairSideL", Vector3.new(0.18, 0.64, 0.84), CFrame.new(-0.61, 0.18, 0.27))
		part("HairSideR", Vector3.new(0.18, 0.64, 0.84), CFrame.new(0.61, 0.18, 0.27))
	elseif style == 3 then
		-- Shoulder-length bob: solid crown + full back curtain + cheek-framing side locks behind the face
		part("Hair", Vector3.new(1.40, 0.36, 1.42), CFrame.new(0, 0.57, 0.02))
		part("HairTop", Vector3.new(1.38, 0.14, 1.38), CFrame.new(0, 0.76, 0.02))
		part("HairBack", Vector3.new(1.40, 1.48, 0.26), CFrame.new(0, -0.20, 0.60))
		part("HairSideL", Vector3.new(0.20, 1.38, 0.76), CFrame.new(-0.62, -0.18, 0.32))
		part("HairSideR", Vector3.new(0.20, 1.38, 0.76), CFrame.new(0.62, -0.18, 0.32))
	elseif style == 4 then
		-- Neat pulled-back crown with a bun (even index) or ponytail (odd index) behind the skull
		part("Hair", Vector3.new(1.38, 0.34, 1.40), CFrame.new(0, 0.56, 0.02))
		part("HairBack", Vector3.new(1.38, 0.88, 0.24), CFrame.new(0, 0.08, 0.60))
		part("HairSideL", Vector3.new(0.18, 0.64, 0.84), CFrame.new(-0.61, 0.18, 0.27))
		part("HairSideR", Vector3.new(0.18, 0.64, 0.84), CFrame.new(0.61, 0.18, 0.27))
		if index % 2 == 0 then
			part("HairBun", Vector3.new(0.56, 0.56, 0.52), CFrame.new(0, 0.36, 0.86), hairCol, "Ellipsoid")
		else
			part("HairPonytail", Vector3.new(0.42, 1.15, 0.42), CFrame.new(0, -0.12, 0.84) * CFrame.Angles(math.rad(-14), 0, 0), hairCol, "Ellipsoid")
		end
	elseif style == 5 then
		-- UK baseball / trades cap: solid crown + raised front visor (Y_min >= 0.36) + seamless tucked back/sides
		local capCol = CAP_COLOURS[(index % #CAP_COLOURS) + 1]
		local peakCol = capCol:Lerp(Color3.new(0, 0, 0), 0.18)
		part("Hair", Vector3.new(1.38, 0.40, 1.40), CFrame.new(0, 0.55, 0.02), capCol, "Block", Enum.Material.Fabric)
		part("HairTop", Vector3.new(1.36, 0.14, 1.36), CFrame.new(0, 0.78, 0.02), capCol, "Block", Enum.Material.Fabric)
		part("HairPeak", Vector3.new(1.36, 0.08, 0.54), CFrame.new(0, 0.42, -0.84) * CFrame.Angles(math.rad(4), 0, 0), peakCol, "Block", Enum.Material.Fabric)
		part("HairBack", Vector3.new(1.38, 0.72, 0.24), CFrame.new(0, 0.02, 0.60))
		part("HairSideL", Vector3.new(0.18, 0.56, 0.76), CFrame.new(-0.61, 0.10, 0.28))
		part("HairSideR", Vector3.new(0.18, 0.56, 0.76), CFrame.new(0.61, 0.10, 0.28))
	else
		-- Fitted knitted beanie: ribbed cuff strictly above eyes (Y >= 0.34) + layered crown + seamless tucked hair
		local beanieCol = BEANIE_COLOURS[(index % #BEANIE_COLOURS) + 1]
		local cuffCol = beanieCol:Lerp(Color3.new(0, 0, 0), 0.22)
		part("HairBrim", Vector3.new(1.42, 0.22, 1.42), CFrame.new(0, 0.45, 0.02), cuffCol, "Block", Enum.Material.Fabric)
		part("Hair", Vector3.new(1.38, 0.34, 1.40), CFrame.new(0, 0.68, 0.02), beanieCol, "Block", Enum.Material.Fabric)
		part("HairTop", Vector3.new(1.12, 0.14, 1.12), CFrame.new(0, 0.88, 0.04), beanieCol, "Block", Enum.Material.Fabric)
		part("HairBack", Vector3.new(1.38, 0.70, 0.24), CFrame.new(0, 0.02, 0.60))
		part("HairSideL", Vector3.new(0.18, 0.54, 0.74), CFrame.new(-0.61, 0.10, 0.28))
		part("HairSideR", Vector3.new(0.18, 0.54, 0.74), CFrame.new(0.61, 0.10, 0.28))
	end
end

-- Clean Jailbreak-style outfit details: neck, sleeves + skin forearms/hands, shoes, collar,
-- belt, and an occasional backpack or hi-vis vest. All cosmetic and welded to the rig.
local SHOE_COLOURS = {
	Color3.fromRGB(236, 236, 232), -- white trainers
	Color3.fromRGB(34, 34, 38), -- black trainers
	Color3.fromRGB(70, 50, 38), -- brown boots
	Color3.fromRGB(52, 62, 84), -- navy trainers
}
local SOLE_COLOUR = Color3.fromRGB(228, 228, 224)
local HI_VIS = Color3.fromRGB(214, 226, 52)

local function buildPedOutfit(
	model: Model,
	torso: BasePart,
	head: BasePart,
	leftArm: BasePart,
	rightArm: BasePart,
	leftLeg: BasePart,
	rightLeg: BasePart,
	index: number,
	skin: Color3,
	topCol: Color3,
	legCol: Color3
)
	-- Neck (vertical cylinder) sitting in the join between torso top and head bottom
	cosmeticPiece(model, torso, "Neck", Vector3.new(0.50, 0.60, 0.60), CFrame.new(0, 1.02, 0) * CFrame.Angles(0, 0, math.rad(90)), skin, "Cylinder")

	-- Collar: thin band of a slightly darker shirt tone around the neckline
	cosmeticPiece(model, torso, "Collar", Vector3.new(0.86, 0.14, 0.72), CFrame.new(0, 0.96, -0.02), topCol:Lerp(Color3.new(0, 0, 0), 0.25), "Block")

	-- Belt at the waist
	cosmeticPiece(model, torso, "Belt", Vector3.new(2.04, 0.16, 1.04), CFrame.new(0, -0.92, 0), Color3.fromRGB(46, 34, 26), "Block")

	-- Arms: sleeve on the upper arm, skin-toned forearm + hand below it.
	-- Short sleeves on ~40% of pedestrians, long sleeves on the rest.
	local shortSleeve = (index % 5) < 2
	model:SetAttribute("ShortSleeves", shortSleeve)
	local sleeveLen = if shortSleeve then 0.62 else 1.25
	local function dressArm(arm: BasePart, side: string)
		-- arm local: top +1.0, bottom -1.0; sleeve starts at the shoulder top
		cosmeticPiece(model, arm, "Sleeve" .. side, Vector3.new(0.91, sleeveLen, 0.91), CFrame.new(0, 1.0 - sleeveLen / 2, 0), topCol, "Block")
		local foreLen = 2.0 - sleeveLen + 0.02
		cosmeticPiece(model, arm, "Forearm" .. side, Vector3.new(0.87, foreLen, 0.87), CFrame.new(0, -1.0 + foreLen / 2 - 0.01, 0), skin, "Block")
		cosmeticPiece(model, arm, "Hand" .. side, Vector3.new(0.80, 0.34, 0.80), CFrame.new(0, -0.86, 0), skin, "Ellipsoid")
	end
	dressArm(leftArm, "L")
	dressArm(rightArm, "R")

	-- Shoes: trainer / boot body + crisp sole at the bottom of each leg
	local shoeCol = SHOE_COLOURS[(index % #SHOE_COLOURS) + 1]
	local soleCol = if shoeCol == SOLE_COLOUR then Color3.fromRGB(60, 60, 64) else SOLE_COLOUR
	local function dressLeg(leg: BasePart, side: string)
		cosmeticPiece(model, leg, "Shoe" .. side, Vector3.new(0.96, 0.36, 1.14), CFrame.new(0, -0.82, -0.10), shoeCol, "Block")
		cosmeticPiece(model, leg, "Sole" .. side, Vector3.new(0.98, 0.10, 1.16), CFrame.new(0, -0.95, -0.10), soleCol, "Block")
	end
	dressLeg(leftLeg, "L")
	dressLeg(rightLeg, "R")

	-- Occasional extras: backpack (~1 in 4) or hi-vis trades vest (~1 in 7)
	if index % 4 == 1 then
		cosmeticPiece(model, torso, "Backpack", Vector3.new(1.40, 1.50, 0.56), CFrame.new(0, 0.05, 0.76), Color3.fromRGB(40, 44, 52):Lerp(topCol, 0.25), "Block")
	elseif index % 7 == 3 then
		cosmeticPiece(model, torso, "HiVisVest", Vector3.new(2.06, 1.30, 1.06), CFrame.new(0, 0.10, 0), HI_VIS, "Block")
		cosmeticPiece(model, torso, "HiVisStripe", Vector3.new(2.08, 0.14, 1.08), CFrame.new(0, 0.05, 0), Color3.fromRGB(210, 212, 214), "Block")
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
	headMesh.Scale = Vector3.new(1.0, 1.0, 1.0) -- classic head mesh renders ~1.2 studs: matches the player head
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

	buildPedOutfit(model, torso, head, leftArm, rightArm, leftLeg, rightLeg, index, skin, topCol, legCol)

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
		groundHitY = nil,
		groundRayX = math.huge,
		groundRayZ = math.huge,
		groundRayAt = -100,
		soleY = nil,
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

--------------------------------------------------------------------------------
-- MOD-25: Pedestrian ground snapping (fixes feet / lower legs sinking into pavements)
-- Root cause: every placement used a formula height, "road centreline Y + 3.1". The torso
-- centre sits exactly 3.0 studs above the soles (hip joint 1.0 below the torso centre, plus
-- the 2.0-stud leg hanging 1.0 below the hip), so the soles landed at roadY + 0.1. But the
-- town pavement slabs, kerbs and junction collars are 0.44 thick and sit ON the road deck,
-- so their TOP is ~0.28-0.31 above the road: the soles were ~0.2 studs INSIDE the paving.
-- Fleeing peds on grass used the terrain formula, which ignores the real sculpted Terrain,
-- plinths and props.
-- Fix: a throttled downward Workspace:Raycast finds the ACTUAL top surface under each
-- pedestrian, and the torso is placed at hit.Y + ROOT_TO_SOLE so the soles rest on top.
--------------------------------------------------------------------------------

-- Vertical gap from the torso (PrimaryPart) centre down to the bottom of the legs.
-- Measured from the rig itself so it stays correct if the leg size / hip joints ever change.
local function measureRootToSole(ped: Ped): number
	local hip = ped.leftHip
	local leg = ped.leftLeg
	-- Leg hangs straight down at rest: sole = torsoY + hip.C0.Y - hip.C1.Y - leg.Size.Y / 2
	return -(hip.C0.Y - hip.C1.Y - leg.Size.Y * 0.5)
end

local SOLE_CLEARANCE = 0.02 -- tiny lift so soles never z-fight / kiss into the surface
local GROUND_RAY_UP = 12 -- ray starts this far above the formula height
local GROUND_RAY_LEN = 28 -- ...and travels straight down this far
local GROUND_RAY_INTERVAL = 0.1 -- seconds between raycasts per pedestrian (throttle)
local GROUND_RAY_MOVE = 0.35 -- ...or re-cast early once the ped moved this far (X/Z)
local SOLE_RISE_RATE = 22 -- smoothing rate when stepping UP onto a kerb / collar
local SOLE_FALL_RATE = 12 -- smoothing rate when stepping DOWN
local FORMULA_ROOT_LIFT = 3.1 -- legacy placement offset used by every caller (surface + 3.1)

local groundRayParams = RaycastParams.new()
groundRayParams.FilterType = Enum.RaycastFilterType.Exclude
groundRayParams.IgnoreWater = true
groundRayParams.RespectCanCollide = true -- ignore purely visual, non-collidable parts

-- Refreshed once per server frame: ignore pedestrians, traffic, player vans and player characters.
local function refreshGroundRayFilter()
	local exclude: { Instance } = { pedFolder }
	for _, name in ipairs({ "TradesTraffic", "TradesPlayerVans", "TradesVan" }) do
		local f = Workspace:FindFirstChild(name)
		if f then
			table.insert(exclude, f)
		end
	end
	for _, child in ipairs(Workspace:GetChildren()) do
		if child:IsA("Model") and child:GetAttribute("IsTradesVehicle") == true then
			table.insert(exclude, child)
		end
	end
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr.Character then
			table.insert(exclude, plr.Character)
		end
	end
	groundRayParams.FilterDescendantsInstances = exclude
end

-- Returns the world Y the pedestrian's TORSO centre should have so its soles rest on the real ground.
-- approxRootY is the caller's formula height (surface estimate + 3.1).
local function groundSnappedRootY(ped: Ped, x: number, z: number, approxRootY: number, dt: number, snap: boolean): number
	local rootToSole = measureRootToSole(ped)
	local approxGroundY = approxRootY - FORMULA_ROOT_LIFT
	local now = os.clock()
	local moved = math.sqrt((x - ped.groundRayX) ^ 2 + (z - ped.groundRayZ) ^ 2)
	if snap or ped.groundRayAt < 0 or now - ped.groundRayAt >= GROUND_RAY_INTERVAL or moved >= GROUND_RAY_MOVE then
		local origin = Vector3.new(x, approxGroundY + GROUND_RAY_UP, z)
		local hit = Workspace:Raycast(origin, Vector3.new(0, -GROUND_RAY_LEN, 0), groundRayParams)
		-- Reject implausible hits (e.g. a roof / canopy far above the street) and keep the formula.
		if hit and math.abs(hit.Position.Y - approxGroundY) <= 6 then
			ped.groundHitY = hit.Position.Y
		else
			ped.groundHitY = nil -- no hit / implausible hit: fall back to the formula height
		end
		ped.groundRayX, ped.groundRayZ, ped.groundRayAt = x, z, now
	end

	-- Target sole height: real surface if the ray hit, otherwise the old formula estimate.
	local targetSole = if ped.groundHitY ~= nil then (ped.groundHitY :: number) else approxGroundY
	targetSole += SOLE_CLEARANCE

	local cur = ped.soleY
	if snap or cur == nil or math.abs(targetSole - cur) > 4 then
		cur = targetSole -- spawn / teleport / pooling recycle: place exactly
	else
		local rate = if targetSole > cur then SOLE_RISE_RATE else SOLE_FALL_RATE
		cur += (targetSole - cur) * (1 - math.exp(-rate * dt))
	end
	ped.soleY = cur
	return cur + rootToSole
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
	-- MOD-25: bob only rises from the contact height (was centred, dipping to -0.5 * bobAmp,
	-- which pushed the soles into the ground on every stride).
	local bob = math.abs(c) * bobAmp
	local leanTarget = math.rad(10) * panic * amp + math.clamp((ped.speedSmooth - 9) / 6, 0, 1) * math.rad(4) * (1 - panic)
	ped.lean += (leanTarget - ped.lean) * (1 - math.exp(-6 * dt))
	local twist = math.rad(5) * math.sin(ped.stridePhase) * amp * (1 - 0.4 * panic)
	-- MOD-25: snap the torso height to the real ground under (pos.X, pos.Z)
	local snapped = os.clock() - ped.snapAt < 0.15
	local rootY = groundSnappedRootY(ped, pos.X, pos.Z, pos.Y, dt, snapped)
	ped.lastY = rootY
	ped.torso.CFrame = CFrame.new(pos.X, rootY + bob + (hop or 0), pos.Z)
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
	refreshGroundRayFilter() -- MOD-25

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
			-- MOD-25: keep grounded on the real pavement (chat NPCs are never moved otherwise).
			placeSmooth(ped, ped.homeCF.Position, ped.homeCF.LookVector, stepDt, 6)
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

-- MOD-28 loading-screen milestone: initial pedestrians are spawned
Workspace:SetAttribute("TradesPedestriansReady", true)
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
