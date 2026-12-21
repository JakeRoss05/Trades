--!strict
-- AmbienceController.client.luau
-- Layered city hustle-and-bustle soundscape for Trades.
-- Crossfades dynamically between busy urban streets (Downtown / High Street), quieter suburbs,
-- and breezy birdsong near Victoria Central Park, and ducks gently when the [M] map is open
-- or when seated inside the trade van cab.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapCatalog = require(Shared:WaitForChild("MapCatalog"))

local player = Players.LocalPlayer

--------------------------------------------------------------------------------
-- Ambience Audio Configuration (Official Roblox Creator Store ProSoundEffects)
-- Swap any ID below with your own Creator Store audio ID if desired.
--------------------------------------------------------------------------------
local SoundConfig = {
	CityAmbience = "rbxassetid://9112758136", -- Urban traffic & street bustle loop
	ParkAmbience = "rbxassetid://9112781510", -- Victoria Park wind & distant birds loop
}

local function makeAmbienceSound(name: string, soundId: string): Sound?
	local ok, snd = pcall(function()
		local s = Instance.new("Sound")
		s.Name = name
		s.SoundId = soundId
		s.Looped = true
		s.Volume = 0
		s.Parent = SoundService
		s:Play()
		return s
	end)
	return if ok then snd :: Sound else nil
end

local citySound = makeAmbienceSound("TradesCityAmbience", SoundConfig.CityAmbience)
local parkSound = makeAmbienceSound("TradesParkAmbience", SoundConfig.ParkAmbience)

local currentCityVol = 0
local currentParkVol = 0

RunService.Heartbeat:Connect(function(dt: number)
	local char = player.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local pos = if hrp then hrp.Position else Vector3.zero
	local seated = hum ~= nil and hum.SeatPart ~= nil
	local mapOpen = player:GetAttribute("MapOpen") == true

	local district = MapCatalog.GetDistrict(pos.X, pos.Z)
	local targetCity = 0.16
	local targetPark = 0.03

	if district == "Park" then
		targetCity = 0.07
		targetPark = 0.24
	elseif district == "Downtown" or district == "HighStreet" then
		targetCity = 0.25
		targetPark = 0.02
	elseif district == "Suburbs" then
		targetCity = 0.11
		targetPark = 0.12
	elseif district == "Industrial" or district == "Docklands" then
		targetCity = 0.19
		targetPark = 0.02
	elseif district == "Pinecrest" or district == "RedwoodValley" then
		targetCity = 0.06
		targetPark = 0.22
	elseif district == "Eastbrook" then
		targetCity = 0.12
		targetPark = 0.11
	end

	-- Gently muffle/duck when inside the van cab or viewing the [M] full map
	local duck = 1.0
	if seated then
		duck *= 0.55
	end
	if mapOpen then
		duck *= 0.45
	end

	local alpha = 1 - math.exp(-3.5 * math.min(dt, 0.1))
	currentCityVol += (targetCity * duck - currentCityVol) * alpha
	currentParkVol += (targetPark * duck - currentParkVol) * alpha

	if citySound then
		citySound.Volume = currentCityVol
	end
	if parkSound then
		parkSound.Volume = currentParkVol
	end
end)

print("[Trades] AmbienceController ready (district-aware city bustle & Victoria Park soundscape).")

do ------------------------------------------------------------------------------------
-- MOD-19: 60 FPS client-side procedural pedestrian limb animation
-- The server no longer writes limb Motor6D.C0 (joint C0 replication is not interpolated on
-- clients, which made limbs step like stop-motion). Each pedestrian model publishes:
--   PedState ("Walk" | "Idle" | "Chat" | "Panic" | "Sidestep" | "Ragdoll"), PedSpeed,
--   PedStride (0..1 stride amplitude blend), PedStrideRate (rad/s, velocity matched), Ragdolled.
-- This block integrates those locally every rendered frame and poses Motor6D.Transform, which is
-- purely local, so arms, legs and head move at the display frame rate. Body bob, forward lean,
-- torso twist and the startled hop are applied by the server to the anchored torso.
------------------------------------------------------------------------------------
local pedFolderClient = Workspace:WaitForChild("TradesPedestrians", 30)
if pedFolderClient then
	type Rig = {
		model: Model,
		torso: BasePart,
		neck: Motor6D,
		lShoulder: Motor6D,
		rShoulder: Motor6D,
		lHip: Motor6D,
		rHip: Motor6D,
		phase: number,
		chatPhase: number,
		idlePhase: number,
		stride: number,
		rate: number,
		panic: number,
		chat: number,
		speed: number,
		posed: boolean,
	}

	local rigs: { [Model]: Rig } = {}
	local ANIM_DIST = 320

	local function findMotor(model: Model, name: string): Motor6D?
		for _, d in ipairs(model:GetDescendants()) do
			if d:IsA("Motor6D") and d.Name == name then
				return d
			end
		end
		return nil
	end

	local function register(model: Instance)
		if not model:IsA("Model") or rigs[model] then
			return
		end
		local torso = model:FindFirstChild("Torso")
		if not (torso and torso:IsA("BasePart")) then
			return
		end
		local neck = findMotor(model, "Neck")
		local ls = findMotor(model, "LeftShoulder")
		local rs = findMotor(model, "RightShoulder")
		local lh = findMotor(model, "LeftHip")
		local rh = findMotor(model, "RightHip")
		if not (neck and ls and rs and lh and rh) then
			return
		end
		rigs[model] = {
			model = model,
			torso = torso,
			neck = neck,
			lShoulder = ls,
			rShoulder = rs,
			lHip = lh,
			rHip = rh,
			phase = 0, -- matches server stridePhase start (bob stays in sync with footsteps)
			chatPhase = math.random() * math.pi * 2,
			idlePhase = math.random() * math.pi * 2,
			stride = 0,
			rate = 1,
			panic = 0,
			chat = 0,
			speed = 0,
			posed = false,
		}
	end

	for _, m in ipairs(pedFolderClient:GetChildren()) do
		register(m)
	end
	pedFolderClient.ChildAdded:Connect(function(m)
		task.defer(register, m)
	end)
	pedFolderClient.ChildRemoved:Connect(function(m)
		if m:IsA("Model") then
			rigs[m] = nil
		end
	end)

	local function damp(current: number, target: number, k: number, dt: number): number
		return current + (target - current) * (1 - math.exp(-k * dt))
	end

	local function releaseRig(rig: Rig)
		if rig.posed then
			rig.neck.Transform = CFrame.identity
			rig.lShoulder.Transform = CFrame.identity
			rig.rShoulder.Transform = CFrame.identity
			rig.lHip.Transform = CFrame.identity
			rig.rHip.Transform = CFrame.identity
			rig.posed = false
		end
	end

	RunService:BindToRenderStep("TradesPedestrianAnimation", Enum.RenderPriority.Character.Value + 1, function(rawDt: number)
		local dt = math.min(rawDt, 0.1)
		local cam = Workspace.CurrentCamera
		local focus = if cam then cam.CFrame.Position else Vector3.zero

		for model, rig in pairs(rigs) do
			if not model.Parent then
				rigs[model] = nil
				continue
			end
			local state = model:GetAttribute("PedState")
			local ragdolled = model:GetAttribute("Ragdolled") == true or state == "Ragdoll" or not rig.lHip.Enabled

			-- Ragdoll: yield instantly so physics owns every limb
			if ragdolled then
				releaseRig(rig)
				continue
			end

			if (rig.torso.Position - focus).Magnitude > ANIM_DIST then
				releaseRig(rig)
				continue
			end

			local speedAttr = model:GetAttribute("PedSpeed")
			local strideAttr = model:GetAttribute("PedStride")
			local rateAttr = model:GetAttribute("PedStrideRate")
			local targetSpeed = if type(speedAttr) == "number" then speedAttr else 0
			local targetStride = if type(strideAttr) == "number" then strideAttr else 0
			local targetRate = if type(rateAttr) == "number" then rateAttr else 1
			local isPanic = state == "Panic" or state == "Sidestep"
			local isChat = state == "Chat"

			rig.speed = damp(rig.speed, targetSpeed, 10, dt)
			rig.stride = damp(rig.stride, targetStride, 8, dt)
			rig.rate = damp(rig.rate, targetRate, 6, dt)
			rig.panic = damp(rig.panic, if isPanic then 1 else 0, 7, dt)
			rig.chat = damp(rig.chat, if isChat then 1 else 0, 5, dt)

			-- velocity-matched stride: phase advances with the stride rate, amplitude follows speed
			if rig.stride > 0.001 then
				rig.phase = (rig.phase + dt * rig.rate * math.clamp(rig.stride, 0, 1.2)) % (math.pi * 2)
			end
			rig.chatPhase += dt * 3.2
			rig.idlePhase += dt * 1.6

			local speedBlend = math.clamp((rig.speed - 0.15) / 1.2, 0, 1)
			local amp = rig.stride * speedBlend
			local panic = rig.panic
			local s = math.sin(rig.phase)
			local c = math.cos(rig.phase)

			-- legs: opposing pendulum swing
			local legAmp = (0.55 + 0.43 * panic) * amp
			rig.lHip.Transform = CFrame.Angles(s * legAmp, 0, 0)
			rig.rHip.Transform = CFrame.Angles(-s * legAmp, 0, 0)

			-- arms: opposite to the same-side leg; panic swings wider and slightly outward
			local armAmp = (0.40 + 0.25 * panic) * amp
			local idleBreath = math.sin(rig.idlePhase) * 0.025 * (1 - speedBlend)
			local outSwing = 0.14 * panic
			local chatG = math.sin(rig.chatPhase) * 0.32 * rig.chat
			local chatR = (0.35 + chatG) * rig.chat
			local chatL = (0.15 - chatG * 0.5) * rig.chat
			rig.lShoulder.Transform = CFrame.Angles(-s * armAmp + idleBreath + chatL, 0, -outSwing + 0.08 * rig.chat)
			rig.rShoulder.Transform = CFrame.Angles(s * armAmp - idleBreath + chatR, 0, outSwing - 0.1 * rig.chat)

			-- head: subtle counter-bob, look-around while idle, nods while chatting
			local headShake = math.sin(rig.phase * 0.8) * 0.25 * panic * amp
			local idleLook = math.sin(rig.idlePhase * 0.45) * 0.18 * (1 - speedBlend) * (1 - rig.chat)
			local nod = math.sin(rig.chatPhase * 1.4) * 0.14 * rig.chat
			local nodYaw = math.sin(rig.chatPhase * 0.5) * 0.12 * rig.chat
			rig.neck.Transform = CFrame.Angles(math.abs(c) * 0.03 * amp - 0.08 * panic + nod, headShake + idleLook + nodYaw, 0)
			rig.posed = true
		end
	end)

	print("[Trades] Pedestrian 60 FPS client animation ready.")
end
end

do ------------------------------------------------------------------------------------
-- MOD-21: Foot-synced player footsteps
-- Replaces Roblox's default looping "Running" sound with Sound Guy's crisp single-step clips
-- (AudioManifest.Footsteps). Each step plays on the exact frame that foot plants:
--   * R15: LeftFoot / RightFoot.  R6: "Left Leg" / "Right Leg".
--   * A foot plants when its sole, measured relative to the HumanoidRootPart, reaches the bottom
--     of its swing (it was moving down, then stops or starts moving up).
--   * Each foot has its own short debounce so slopes, stairs and animation jitter never double-fire.
--   * Custom rigs with no separate foot/leg parts fall back to a distance-based stride counter.
--   * Landing from a jump plays one crisp landing step.
-- The surface under the player (tarmac / indoor / grass) picks which clip set is used.
-- MOD-25: while Sound Guy's clips still have SoundId = "" (not uploaded yet), every step plays
-- Roblox's built-in footstep sound rbxasset://sounds/action_footsteps_plastic.mp3 instead, which
-- ships inside Studio / the client, so footsteps are audible right now. Each surface reshapes it
-- (Tarmac crisp, Indoor tighter/lower, Grass softer) with small per-step pitch variation.
-- As soon as a custom rbxassetid:// is pasted into AudioManifest.Footsteps for a surface, that
-- surface automatically uses the custom clip. Roblox's default looping "Running" sound is muted
-- only while this footstep player is active, so there is never silence and never a double echo.
------------------------------------------------------------------------------------
local AudioManifest = require(Shared:WaitForChild("AudioManifest"))

type FootTrack = {
	part: BasePart, -- the foot (R15) or leg (R6) this step sound is played from
	soleOffset: number, -- half the part height, so we track the bottom of the foot
	prevHeight: number?, -- sole height relative to HumanoidRootPart last frame
	descending: boolean, -- true while the foot is swinging down toward the ground
	lowest: number, -- lowest sole height seen recently (bottom of the stride)
	highest: number, -- highest sole height seen recently (top of the swing)
	lastStepAt: number, -- os.clock() of this foot's last step (debounce)
}

type StepRig = {
	character: Model,
	humanoid: Humanoid,
	root: BasePart,
	left: FootTrack?,
	right: FootTrack?,
	wasAirborne: boolean,
	fallbackDistance: number, -- stride accumulator used only when there are no foot parts
	lastAnyStepAt: number, -- os.clock() of the last step played by either foot (MOD-25 safety cadence)
	nextFallbackLeft: boolean, -- alternates feet when the safety cadence has to play a step
}

-- Tuning (edit these to taste)
local MIN_WALK_SPEED = 1.2 -- studs/s; below this the player counts as standing still
local DEBOUNCE_SLOW = 0.28 -- seconds between steps of the SAME foot when walking slowly
local DEBOUNCE_FAST = 0.20 -- ...and when sprinting
local CONTACT_TOLERANCE = 0.35 -- studs above the lowest point that still counts as "planted"
local MIN_SWING_RANGE = 0.12 -- studs the foot must lift during a stride before a plant can fire
local FALLBACK_STRIDE = 2.6 -- studs travelled per step for rigs without foot parts
local STEP_ROLLOFF_MAX = 42 -- studs; footsteps fade out beyond this distance
local PITCH_MIN, PITCH_MAX = 0.94, 1.06

local INDOOR_MATERIALS: { [Enum.Material]: boolean } = {
	[Enum.Material.Wood] = true,
	[Enum.Material.WoodPlanks] = true,
	[Enum.Material.Marble] = true,
	[Enum.Material.Granite] = true,
	[Enum.Material.SmoothPlastic] = true,
	[Enum.Material.Fabric] = true,
	[Enum.Material.Plastic] = true,
}

local GRASS_MATERIALS: { [Enum.Material]: boolean } = {
	[Enum.Material.Grass] = true,
	[Enum.Material.LeafyGrass] = true,
	[Enum.Material.Ground] = true,
	[Enum.Material.Mud] = true,
	[Enum.Material.Sand] = true,
	[Enum.Material.Snow] = true,
}

local stepRig: StepRig? = nil
local lastClipIndex: { [string]: number } = {} -- last clip played per surface (avoids repeats)
local cachedHouseZone: BasePart? = nil

--------------------------------------------------------------------------------
-- Default Roblox walking sound: mute it and keep it muted
--------------------------------------------------------------------------------
-- MOD-25: our foot-synced player is always active now (custom clips when uploaded, otherwise the
-- built-in rbxasset:// footstep sound), so the default "Running" loop is always replaced by it.
-- Set FOOTSTEPS_ENABLED = false to hand walking sounds back to Roblox's default Running loop.
local FOOTSTEPS_ENABLED = true

local function muteDefaultRunning(inst: Instance)
	if not FOOTSTEPS_ENABLED then
		return
	end
	if inst:IsA("Sound") and inst.Name == "Running" then
		if inst.Volume ~= 0 then
			inst.Volume = 0
		end
		if inst.Playing then
			inst.Playing = false
		end
	end
end

local function watchDefaultRunning(root: BasePart)
	for _, child in ipairs(root:GetChildren()) do
		muteDefaultRunning(child)
	end
	-- The default character sound script adds/plays "Running" later; silence it whenever it changes.
	root.ChildAdded:Connect(function(child)
		muteDefaultRunning(child)
		if child:IsA("Sound") and child.Name == "Running" then
			child:GetPropertyChangedSignal("Playing"):Connect(function()
				muteDefaultRunning(child)
			end)
			child:GetPropertyChangedSignal("Volume"):Connect(function()
				muteDefaultRunning(child)
			end)
		end
	end)
	local existing = root:FindFirstChild("Running")
	if existing and existing:IsA("Sound") then
		existing:GetPropertyChangedSignal("Playing"):Connect(function()
			muteDefaultRunning(existing)
		end)
		existing:GetPropertyChangedSignal("Volume"):Connect(function()
			muteDefaultRunning(existing)
		end)
	end
end

--------------------------------------------------------------------------------
-- Rig setup (runs on every spawn)
--------------------------------------------------------------------------------
local function makeFootTrack(part: BasePart): FootTrack
	return {
		part = part,
		soleOffset = part.Size.Y * 0.5,
		prevHeight = nil,
		descending = false,
		lowest = math.huge,
		highest = -math.huge,
		lastStepAt = 0,
	}
end

local function findPart(character: Model, name: string): BasePart?
	local p = character:FindFirstChild(name)
	return if p and p:IsA("BasePart") then p else nil
end

local function setupCharacter(character: Model)
	local humanoid = character:WaitForChild("Humanoid", 10)
	local root = character:WaitForChild("HumanoidRootPart", 10)
	if not (humanoid and humanoid:IsA("Humanoid") and root and root:IsA("BasePart")) then
		return
	end
	watchDefaultRunning(root)

	-- Feet can replicate a moment after the root, so give them a short chance to arrive.
	local left = findPart(character, "LeftFoot") or findPart(character, "Left Leg")
	local right = findPart(character, "RightFoot") or findPart(character, "Right Leg")
	if not (left and right) then
		task.wait(1)
		if player.Character ~= character then
			return -- player respawned while waiting; the newer character owns the footsteps
		end
		left = findPart(character, "LeftFoot") or findPart(character, "Left Leg")
		right = findPart(character, "RightFoot") or findPart(character, "Right Leg")
	end

	stepRig = {
		character = character,
		humanoid = humanoid,
		root = root,
		left = if left then makeFootTrack(left) else nil,
		right = if right then makeFootTrack(right) else nil,
		wasAirborne = false,
		fallbackDistance = 0,
		lastAnyStepAt = 0,
		nextFallbackLeft = true,
	}
end

player.CharacterAdded:Connect(function(character)
	task.spawn(setupCharacter, character)
end)
if player.Character then
	task.spawn(setupCharacter, player.Character)
end

--------------------------------------------------------------------------------
-- Surface detection
--------------------------------------------------------------------------------
local function isInsideStarterHouse(pos: Vector3): boolean
	-- Same box test MusicController uses for its indoor music muffle.
	if not cachedHouseZone or not cachedHouseZone.Parent then
		local found = Workspace:FindFirstChild("StarterHouseZone", true)
		cachedHouseZone = if found and found:IsA("BasePart") then found else nil
	end
	local zone = cachedHouseZone
	if not zone then
		return false
	end
	local rel = zone.CFrame:PointToObjectSpace(pos)
	local half = zone.Size * 0.5
	return math.abs(rel.X) <= half.X and math.abs(rel.Y) <= half.Y and math.abs(rel.Z) <= half.Z
end

local function getSurface(rig: StepRig): string
	if player:GetAttribute("PlayerIndoors") == true or isInsideStarterHouse(rig.root.Position) then
		return "Indoor"
	end
	local material = rig.humanoid.FloorMaterial
	if GRASS_MATERIALS[material] then
		return "Grass"
	elseif INDOOR_MATERIALS[material] then
		return "Indoor"
	end
	return "Tarmac" -- Asphalt, Concrete, Pavement, Slate, Cobblestone, Brick, Metal, etc.
end

--------------------------------------------------------------------------------
-- Playback
--------------------------------------------------------------------------------
local function pickClip(surface: string): AudioManifest.AudioEntry?
	local list = AudioManifest.Footsteps[surface]
	if not list or #list == 0 then
		return nil
	end
	-- MOD-25: only consider clips that actually have an uploaded SoundId.
	local uploaded: { AudioManifest.AudioEntry } = {}
	for _, entry in ipairs(list) do
		if AudioManifest.HasSound(entry) then
			table.insert(uploaded, entry)
		end
	end
	if #uploaded == 0 then
		return nil -- nothing uploaded for this surface yet: caller uses the built-in sound
	end
	local index = math.random(1, #uploaded)
	if #uploaded > 1 and index == lastClipIndex[surface] then
		-- Shift to a different clip so the same step never plays twice in a row.
		index = (index % #uploaded) + 1
	end
	lastClipIndex[surface] = index
	return uploaded[index]
end

-- MOD-25: built-in fallback footstep (ships with Roblox Studio / client, no upload needed).
local BUILTIN_FOOTSTEP_ID = "rbxasset://sounds/action_footsteps_plastic.mp3"
-- Per-surface shaping of the built-in step: pitch, volume, and RollOff (lower = tighter).
local BUILTIN_SURFACE = {
	Tarmac = { pitch = 1.04, volume = 0.55 }, -- crisp
	Indoor = { pitch = 0.92, volume = 0.48 }, -- slightly tighter / lower
	Grass = { pitch = 0.84, volume = 0.34 }, -- softer / muffled
}
local BUILTIN_STEP_SECONDS = 0.16 -- the plastic clip is a short loop; cut each step to one footfall
local SAFETY_CADENCE = 0.9 -- seconds; if walking and no foot plant fired for this long, play a step

-- speedBlend: 0 = slow walk, 1 = sprint. volumeBoost lifts landing steps slightly.
-- Returns true if a step sound was actually started.
-- SETTINGS: Phone > Settings > Footsteps writes LocalPlayer "TradesSetting_Footsteps" (default true).
local function footstepsSettingOn(): boolean
	return player:GetAttribute("TradesSetting_Footsteps") ~= false
end

local function playStep(rig: StepRig, footPart: BasePart, speedBlend: number, volumeBoost: number): boolean
	if not footstepsSettingOn() then
		return false -- muted by the player; Roblox's default "Running" loop stays muted too (no fallback echo)
	end
	local surface = getSurface(rig)
	local entry = pickClip(surface)
	local played = false
	pcall(function()
		-- Reuse one lightweight 3D Sound per foot instead of creating a new one every step.
		local sound = footPart:FindFirstChild("TradesFootstep")
		if not (sound and sound:IsA("Sound")) then
			local s = Instance.new("Sound")
			s.Name = "TradesFootstep"
			s.Looped = false
			s.RollOffMode = Enum.RollOffMode.InverseTapered
			s.RollOffMinDistance = 5
			s.RollOffMaxDistance = STEP_ROLLOFF_MAX
			s.Parent = footPart
			sound = s
		end
		local step = sound :: Sound
		local jitter = PITCH_MIN + math.random() * (PITCH_MAX - PITCH_MIN)
		local builtin = entry == nil
		if entry then
			-- Uploaded custom clip from AudioManifest
			step.Looped = false
			step.SoundId = entry.SoundId
			step.PlaybackSpeed = jitter
			step.Volume = entry.Volume * (0.8 + 0.3 * speedBlend) * volumeBoost
		else
			-- Built-in fallback, shaped per surface
			local shape = BUILTIN_SURFACE[surface] or BUILTIN_SURFACE.Tarmac
			step.SoundId = BUILTIN_FOOTSTEP_ID
			step.Looped = true -- so Stop() can trim it to a single step
			step.PlaybackSpeed = shape.pitch * jitter
			step.Volume = shape.volume * (0.8 + 0.3 * speedBlend) * volumeBoost
		end
		step.TimePosition = 0
		step:Play()
		played = true
		if builtin then
			local token = os.clock()
			step:SetAttribute("StepToken", token)
			task.delay(BUILTIN_STEP_SECONDS / math.max(0.5, step.PlaybackSpeed), function()
				if step.Parent and step:GetAttribute("StepToken") == token then
					step:Stop()
				end
			end)
		end
	end)
	if played then
		rig.lastAnyStepAt = os.clock()
	end
	return played
end

-- Foot-plant detection
--------------------------------------------------------------------------------
local function resetFootTrack(track: FootTrack)
	track.prevHeight = nil
	track.descending = false
	track.lowest = math.huge
	track.highest = -math.huge
end

-- Returns true on the frame this foot plants.
local function updateFootTrack(track: FootTrack, root: BasePart, debounce: number, now: number): boolean
	if not track.part.Parent then
		return false
	end
	-- Sole height in the root's own space, so body bob and slopes don't confuse the reading.
	local sole = track.part.Position - track.part.CFrame.UpVector * track.soleOffset
	local height = root.CFrame:PointToObjectSpace(sole).Y
	local prev = track.prevHeight
	track.prevHeight = height
	track.lowest = math.min(track.lowest, height)
	track.highest = math.max(track.highest, height)
	if not prev then
		return false
	end

	local delta = height - prev
	if delta < -0.002 then
		track.descending = true
		return false
	end

	-- Was moving down and has now stopped or started rising: bottom of the swing = plant.
	if track.descending and delta >= -0.002 then
		track.descending = false
		local nearBottom = height <= track.lowest + CONTACT_TOLERANCE
		local swungEnough = (track.highest - track.lowest) >= MIN_SWING_RANGE
		if nearBottom and swungEnough and (now - track.lastStepAt) >= debounce then
			track.lastStepAt = now
			track.highest = height -- start measuring the next swing from here
			return true
		end
	end
	return false
end

RunService:BindToRenderStep("TradesFootsteps", Enum.RenderPriority.Character.Value + 2, function(rawDt: number)
	local rig = stepRig
	if not FOOTSTEPS_ENABLED or not rig or not rig.character.Parent or rig.humanoid.Health <= 0 then
		return
	end
	local dt = math.min(rawDt, 0.1)
	local now = os.clock()
	local humanoid = rig.humanoid

	-- Safety net: keep the default loop muted even if something re-enables it.
	local defaultRunning = rig.root:FindFirstChild("Running")
	if defaultRunning then
		muteDefaultRunning(defaultRunning)
	end

	local velocity = rig.root.AssemblyLinearVelocity
	local speed = Vector3.new(velocity.X, 0, velocity.Z).Magnitude
	local speedBlend = math.clamp((speed - 8) / 12, 0, 1)
	local debounce = DEBOUNCE_SLOW - (DEBOUNCE_SLOW - DEBOUNCE_FAST) * speedBlend

	local grounded = humanoid.FloorMaterial ~= Enum.Material.Air
	local seated = humanoid.SeatPart ~= nil

	-- Landing: airborne last frame, grounded now -> one crisp landing step on the lower foot.
	if rig.wasAirborne and grounded and not seated then
		local landPart: BasePart = rig.root
		if rig.left and rig.right then
			landPart = if rig.left.part.Position.Y <= rig.right.part.Position.Y then rig.left.part else rig.right.part
		end
		playStep(rig, landPart, speedBlend, 1.2)
		if rig.left then
			rig.left.lastStepAt = now
		end
		if rig.right then
			rig.right.lastStepAt = now
		end
	end
	rig.wasAirborne = not grounded

	local walking = grounded and not seated and speed > MIN_WALK_SPEED
	if not walking then
		-- Reset swing tracking so the first step after stopping/landing starts clean.
		if rig.left then
			resetFootTrack(rig.left)
		end
		if rig.right then
			resetFootTrack(rig.right)
		end
		rig.fallbackDistance = 0
		rig.lastAnyStepAt = now -- standing still / seated: no safety-cadence steps
		return
	end

	if rig.left and rig.right and rig.left.part.Parent and rig.right.part.Parent then
		if updateFootTrack(rig.left, rig.root, debounce, now) then
			playStep(rig, rig.left.part, speedBlend, 1)
		end
		if updateFootTrack(rig.right, rig.root, debounce, now) then
			playStep(rig, rig.right.part, speedBlend, 1)
		end
		-- MOD-25 safety cadence: guarantee an audible step even if a rig's foot swing never
		-- triggers plant detection (unusual avatar / animation), alternating left / right.
		if now - rig.lastAnyStepAt >= SAFETY_CADENCE then
			local foot = if rig.nextFallbackLeft then rig.left.part else rig.right.part
			rig.nextFallbackLeft = not rig.nextFallbackLeft
			playStep(rig, foot, speedBlend, 1)
		end
	else
		-- Fallback for custom avatars without separate feet/legs: one step per stride length.
		rig.fallbackDistance += speed * dt
		if rig.fallbackDistance >= FALLBACK_STRIDE then
			rig.fallbackDistance -= FALLBACK_STRIDE
			playStep(rig, rig.root, speedBlend, 1)
		end
	end
end)

print("[Trades] Foot-synced player footsteps ready (custom clips when uploaded, built-in footstep sound until then).")
end
