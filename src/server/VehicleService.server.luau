--!strict
-- VehicleService.server.luau
-- Spawns and manages drivable vehicles in Trades (starting with the Electrician's Trade Van).
-- Features:
--  * Heavy, low-centre-of-mass chassis built for 4-wheel raycast suspension (client-owned when driven,
--    server-suspended with parking brake when unoccupied so the van sits at ride height on the asphalt).
--  * Real physics-hinged driver's door (HingeConstraint + NoCollisionConstraints): latched closed via
--    Servo when shut, switched to free physics (ActuatorType = None) when open so driving away or
--    cornering swings it shut and latches it automatically.
--  * Two-step F-only enter/exit via ProximityPrompt (Open Door -> Get In, leaving the door open;
--    no touch-to-sit and no jump-to-exit).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Debris = game:GetService("Debris")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapCatalog = require(Shared:WaitForChild("MapCatalog"))
local VehicleDamage = require(Shared:WaitForChild("VehicleDamage"))
local BrandConfig = require(Shared:WaitForChild("BrandConfig"))

--------------------------------------------------------------------------------
-- Remotes
--------------------------------------------------------------------------------

local function getOrCreateRemotes(): Folder
	local existing = ReplicatedStorage:FindFirstChild("Remotes")
	if existing and existing:IsA("Folder") then
		return existing
	end
	local folder = Instance.new("Folder")
	folder.Name = "Remotes"
	folder.Parent = ReplicatedStorage
	return folder
end

local remotes = getOrCreateRemotes()
local vehicleAction = remotes:FindFirstChild("VehicleAction") :: RemoteEvent?
if not vehicleAction then
	local re = Instance.new("RemoteEvent")
	re.Name = "VehicleAction"
	re.Parent = remotes
	vehicleAction = re
end
local VehicleAction = vehicleAction :: RemoteEvent
local recoverVanEv = remotes:FindFirstChild("RecoverVan") :: RemoteEvent?
if not recoverVanEv then
	local re = Instance.new("RemoteEvent")
	re.Name = "RecoverVan"
	re.Parent = remotes
	recoverVanEv = re
end
local RecoverVan = recoverVanEv :: RemoteEvent

--------------------------------------------------------------------------------
-- Van constants (shared dimensions match VehicleController.client.luau)
--------------------------------------------------------------------------------

local ROAD_TOP = 0.2
local VAN_SPAWN = CFrame.new(-12.8, MapCatalog.GetRoadSurfaceY(-12.8, 54) + 0.6, 54) -- parked cleanly right outside Starter House front door on High Street

local WHEEL_RADIUS = 1.55
local SUSPENSION_REST = 2.55 -- ray length from wheel mount to road
local WHEEL_MOUNTS: { { name: string, offset: Vector3 } } = {
	{ name = "FL", offset = Vector3.new(-3.2, -0.2, -5.4) },
	{ name = "FR", offset = Vector3.new(3.2, -0.2, -5.4) },
	{ name = "RL", offset = Vector3.new(-3.2, -0.2, 5.4) },
	{ name = "RR", offset = Vector3.new(3.2, -0.2, 5.4) },
}

type ManagedVan = {
	model: Model,
	chassis: BasePart,
	seat: VehicleSeat,
	door: BasePart,
	doorHinge: HingeConstraint,
	doorPrompt: ProximityPrompt,
	passengerDoor: BasePart,
	passengerDoorHinge: HingeConstraint,
	passengerDoorPrompt: ProximityPrompt,
	pushPrompt: ProximityPrompt,
	ownerUserId: number,
	wheels: { { motor: Motor6D, offset: Vector3 } },
	driver: Player?,
	entering: boolean,
	doorOpen: boolean,
	doorOpenedAt: number,
	passengerDoorOpen: boolean,
	passengerDoorOpenedAt: number,
	damage: VehicleDamage.DamageState,
	detachedFlags: { [string]: boolean },
	steamEmitter: ParticleEmitter?,
	smokeEmitter: ParticleEmitter?,
	hazardTimer: number,
}

local vansByModel: { [Model]: ManagedVan } = {}
local vanList: { ManagedVan } = {}
local intentionalExit: { [Player]: boolean } = {}
local playerVans: { [number]: ManagedVan } = {}
local lastRecoverVanAt: { [Player]: number } = {}

--------------------------------------------------------------------------------
-- Door latch helpers
--------------------------------------------------------------------------------

local function updatePromptText(v: ManagedVan)
	if v.seat.Occupant ~= nil or v.driver ~= nil or v.entering then
		v.doorPrompt.Enabled = false
		v.passengerDoorPrompt.Enabled = false
		v.pushPrompt.Enabled = false
	else
		v.doorPrompt.Enabled = true
		v.doorPrompt.ActionText = if v.doorOpen then "Get In  ([G] Close Door)" else "Open Driver Door"
		v.passengerDoorPrompt.Enabled = true
		v.passengerDoorPrompt.ActionText = if v.passengerDoorOpen then "Climb In  ([G] Close Door)" else "Open Passenger Door"
		v.pushPrompt.Enabled = true
	end
end

local function latchDoor(v: ManagedVan)
	v.doorOpen = false
	v.model:SetAttribute("DoorOpen", false)
	v.doorHinge.ActuatorType = Enum.ActuatorType.Servo
	v.doorHinge.TargetAngle = 0
	v.doorHinge.ServoMaxTorque = 60000
	v.doorHinge.AngularSpeed = 10
	updatePromptText(v)
end

local function unlatchDoor(v: ManagedVan)
	if v.doorOpen then
		return
	end
	v.doorOpen = true
	v.doorOpenedAt = os.clock()
	v.model:SetAttribute("DoorOpen", true)
	v.model:SetAttribute("DoorOpenedAt", v.doorOpenedAt)
	v.doorHinge.ActuatorType = Enum.ActuatorType.None
	updatePromptText(v)

	if v.driver then
		VehicleAction:FireClient(v.driver, v.model, "DoorKick")
	else
		local kickAxis = -v.chassis.CFrame.UpVector
		v.door:ApplyAngularImpulse(kickAxis * (v.door.AssemblyMass * 14))
	end
end

local function latchPassengerDoor(v: ManagedVan)
	v.passengerDoorOpen = false
	v.model:SetAttribute("PassengerDoorOpen", false)
	v.passengerDoorHinge.ActuatorType = Enum.ActuatorType.Servo
	v.passengerDoorHinge.TargetAngle = 0
	v.passengerDoorHinge.ServoMaxTorque = 60000
	v.passengerDoorHinge.AngularSpeed = 10
	updatePromptText(v)
end

local function unlatchPassengerDoor(v: ManagedVan)
	if v.passengerDoorOpen then
		return
	end
	v.passengerDoorOpen = true
	v.passengerDoorOpenedAt = os.clock()
	v.model:SetAttribute("PassengerDoorOpen", true)
	v.model:SetAttribute("PassengerDoorOpenedAt", v.passengerDoorOpenedAt)
	v.passengerDoorHinge.ActuatorType = Enum.ActuatorType.None
	updatePromptText(v)

	if v.driver then
		VehicleAction:FireClient(v.driver, v.model, "PassengerDoorKick")
	else
		local kickAxis = v.chassis.CFrame.UpVector
		v.passengerDoor:ApplyAngularImpulse(kickAxis * (v.passengerDoor.AssemblyMass * 14))
	end
end

--------------------------------------------------------------------------------
-- Build Electrician's Trade Van
--------------------------------------------------------------------------------


local function spawnDebrisClone(src: BasePart, impulse: Vector3)
	local clone = src:Clone()
	for _, c in ipairs(clone:GetChildren()) do
		if c:IsA("WeldConstraint") or c:IsA("Weld") or c:IsA("Motor6D") or c:IsA("SpotLight") then
			c:Destroy()
		end
	end
	clone.Name = src.Name .. "_Debris"
	clone.Anchored = false
	clone.CanCollide = true
	clone.Transparency = 0
	clone.Parent = Workspace
	clone.AssemblyLinearVelocity = impulse + Vector3.new((math.random() - 0.5) * 14, 7 + math.random() * 8, (math.random() - 0.5) * 14)
	clone.AssemblyAngularVelocity = Vector3.new((math.random() - 0.5) * 10, (math.random() - 0.5) * 10, (math.random() - 0.5) * 10)
	Debris:AddItem(clone, 14)
end

-- True if any pedestrian (walking or ragdolled) is inside/near the van body
local function pedestrianNearVan(chassis: BasePart): boolean
	local folder = Workspace:FindFirstChild("TradesPedestrians")
	if not folder then
		return false
	end
	local cf = chassis.CFrame
	for _, m in ipairs(folder:GetChildren()) do
		local t = m:FindFirstChild("Torso")
		if t and t:IsA("BasePart") then
			local lp = cf:PointToObjectSpace(t.Position)
			if math.abs(lp.X) <= 7.5 and math.abs(lp.Z) <= 12.5 and math.abs(lp.Y) <= 7 then
				return true
			end
		end
	end
	return false
end

-- Roblox-friendly progressive crumple: re-weld struck-zone panels with an inward crush offset,
-- compressed depth and a slight tilt; heavy hits pop the bonnet up/crooked and darken dented panels.
local CRUMPLE_ZONES: { [string]: { string } } = {
	FrontEngine = { "FrontBumper", "BumperFront", "Grille", "Bonnet", "Headlight" },
	RearBody = { "RearBumper", "BumperRear", "RearLowerBody" },
	LeftSide = { "SkirtLeftRear", "PassengerLowerDoor", "SidePanel" },
	RightSide = { "SkirtRight", "SidePanel" },
}
local function applyVanCrumple(v: ManagedVan, localPoint: Vector3, speed: number)
	if speed < 13 then
		return
	end
	local zone = VehicleDamage.ClassifyImpactZone(localPoint, Vector3.new(3.6, 2.0, 8.5))
	local names = CRUMPLE_ZONES[zone]
	if not names then
		return
	end
	local chassis = v.chassis
	local severity = math.clamp((speed - 13) / 50, 0.08, 1)
	for _, nm in ipairs(names) do
		for _, p in ipairs(v.model:GetChildren()) do
			if p:IsA("BasePart") and p.Name == nm then
				local base = p:GetAttribute("CrumpleBase") :: CFrame?
				local baseSize = p:GetAttribute("CrumpleBaseSize") :: Vector3?
				if base and baseSize then
					local prev = (p:GetAttribute("Crumple") :: number?) or 0
					local crumple = math.min(1, prev + severity * 0.34)
					p:SetAttribute("Crumple", crumple)
					local inward = if zone == "FrontEngine" then Vector3.new(0, 0, 1) elseif zone == "RearBody" then Vector3.new(0, 0, -1) elseif zone == "LeftSide" then Vector3.new(1, 0, 0) else Vector3.new(-1, 0, 0)
					local offset = inward * (0.9 * crumple)
					local tilt = CFrame.Angles(math.rad(6 * crumple) * (if nm == "Bonnet" then -1.6 else 1), math.rad(4 * crumple) * (if localPoint.X < 0 then 1 else -1), math.rad(3 * crumple))
					if nm == "Bonnet" then
						offset += Vector3.new(0, 0.35 * crumple, 0)
					end
					local size = baseSize
					if zone == "FrontEngine" or zone == "RearBody" then
						size = Vector3.new(baseSize.X, baseSize.Y, math.max(0.2, baseSize.Z * (1 - 0.22 * crumple)))
					else
						size = Vector3.new(math.max(0.2, baseSize.X * (1 - 0.22 * crumple)), baseSize.Y, baseSize.Z)
					end
					for _, w in ipairs(chassis:GetChildren()) do
						if w:IsA("WeldConstraint") and w.Part1 == p then
							w:Destroy()
						end
					end
					p.Size = size
					p.CFrame = chassis.CFrame * base * CFrame.new(offset) * tilt
					local nw = Instance.new("WeldConstraint")
					nw.Part0 = chassis
					nw.Part1 = p
					nw.Parent = chassis
					if crumple > 0.55 then
						p.Color = p.Color:Lerp(Color3.fromRGB(38, 38, 40), 0.35)
					end
				end
			end
		end
	end
end

local function resetVanCrumple(v: ManagedVan)
	local chassis = v.chassis
	for _, p in ipairs(v.model:GetChildren()) do
		if p:IsA("BasePart") and p:GetAttribute("CrumpleBase") ~= nil then
			for _, w in ipairs(chassis:GetChildren()) do
				if w:IsA("WeldConstraint") and w.Part1 == p then
					w:Destroy()
				end
			end
			p.Size = p:GetAttribute("CrumpleBaseSize") :: Vector3
			p.CFrame = chassis.CFrame * (p:GetAttribute("CrumpleBase") :: CFrame)
			local nw = Instance.new("WeldConstraint")
			nw.Part0 = chassis
			nw.Part1 = p
			nw.Parent = chassis
			p:SetAttribute("Crumple", 0)
		end
	end
end

local function applyVanDamageVisuals(v: ManagedVan, impulse: Vector3)
	local d = v.damage
	local model = v.model

	local function maybeDetach(partName: string, flagKey: string, shouldDetach: boolean)
		local p = model:FindFirstChild(partName) :: BasePart?
		if not p then
			return
		end
		if shouldDetach and not v.detachedFlags[flagKey] then
			v.detachedFlags[flagKey] = true
			spawnDebrisClone(p, impulse)
			p.Transparency = 1
			p.CanCollide = false
		elseif not shouldDetach and v.detachedFlags[flagKey] then
			v.detachedFlags[flagKey] = false
			p.Transparency = 0
		end
	end

	maybeDetach("FrontBumper", "FrontBumper", d.FrontEngine < 38)
	maybeDetach("RearBumper", "RearBumper", d.RearBody < 40)
	maybeDetach("WingMirrorL", "WingMirrorL", d.LeftSide < 52)
	maybeDetach("WingMirrorR", "WingMirrorR", d.RightSide < 52)

	-- Headlights & Windshield glass damage
	for _, child in ipairs(model:GetChildren()) do
		if child:IsA("BasePart") and child.Name == "Headlight" then
			local broken = d.FrontEngine < 55 or d.Glass < 55
			child.Color = if broken then Color3.fromRGB(34, 36, 40) else Color3.fromRGB(255, 250, 225)
			child.Material = if broken then Enum.Material.Glass else Enum.Material.Neon
			local spot = child:FindFirstChildOfClass("SpotLight")
			if spot then
				spot.Enabled = not broken
			end
		elseif child:IsA("BasePart") and child.Name == "Windshield" then
			if d.Glass < 60 then
				child.Color = Color3.fromRGB(58, 64, 72)
				child.Transparency = 0.14
			else
				child.Color = Color3.fromRGB(140, 175, 200)
				child.Transparency = 0.45
			end
		end
	end

	-- Blown tires: hide rubber tire, drop rolling wheel debris, enable hub sparks!
	local tireMap = {
		{ zone = "TireFL", wheel = "WheelFL" },
		{ zone = "TireFR", wheel = "WheelFR" },
		{ zone = "TireRL", wheel = "WheelRL" },
		{ zone = "TireRR", wheel = "WheelRR" },
	}
	for _, tm in ipairs(tireMap) do
		local blown = (d :: any)[tm.zone] <= 0
		local wh = model:FindFirstChild(tm.wheel) :: BasePart?
		if wh then
			if blown and not v.detachedFlags[tm.zone] then
				v.detachedFlags[tm.zone] = true
				spawnDebrisClone(wh, impulse * 0.6)
				wh.Transparency = 0.85
			elseif not blown and v.detachedFlags[tm.zone] then
				v.detachedFlags[tm.zone] = false
				wh.Transparency = 0
			end
			local sparks = wh:FindFirstChild("RimSparks") :: ParticleEmitter?
			if sparks then
				sparks.Enabled = blown
			end
		end
	end

	-- Radiator steam (<60%) & thick dark engine smoke (<30%)
	if v.steamEmitter then
		v.steamEmitter.Enabled = d.FrontEngine < 60 and d.FrontEngine >= 30
	end
	if v.smokeEmitter then
		v.smokeEmitter.Enabled = d.FrontEngine < 30
	end

	VehicleDamage.WriteAttributes(model, d)
end

local function spawnTradeVan(spawnCF: CFrame, ownerUserId: number?, customName: string?): ManagedVan
	local van = Instance.new("Model")
	van.Name = customName or "ElectriciansTradeVan"
	van:SetAttribute("IsTradesVehicle", true)
	van:SetAttribute("IsPlayerVehicle", true)
	van:SetAttribute("OwnerUserId", ownerUserId or 0)
	van:SetAttribute("DoorOpen", false)
	van:SetAttribute("DoorOpenedAt", 0)
	van:SetAttribute("DriverUserId", 0)

	local bodyColour = Color3.fromRGB(238, 239, 241)
	local slate = Color3.fromRGB(64, 70, 80)
	local darkTrim = Color3.fromRGB(36, 40, 48)
	local amberStripe = Color3.fromRGB(245, 184, 46)
	local glassColour = Color3.fromRGB(38, 52, 66)

	-- Heavy, low-centre-of-mass chassis: hovers on 4 raycast springs at ~2.2 studs above ROAD_TOP.
	local chassis = Instance.new("Part")
	chassis.Name = "Chassis"
	chassis.Size = Vector3.new(6.8, 1.0, 16.8)
	chassis.CFrame = spawnCF * CFrame.new(0, 2.2, 0)
	chassis.Transparency = 1
	chassis.Anchored = true -- parked at spawn; released when a driver gets in
	chassis.CanCollide = true
	chassis.CustomPhysicalProperties = PhysicalProperties.new(5.0, 0.35, 0.05, 1, 1)
	chassis.TopSurface = Enum.SurfaceType.Smooth
	chassis.BottomSurface = Enum.SurfaceType.Smooth
	chassis.Parent = van
	van.PrimaryPart = chassis

	local chassisPartsToWeld: { BasePart } = {}
	local collidableBodyParts: { BasePart } = { chassis }

	local function vanPart(
		name: string,
		size: Vector3,
		offset: CFrame,
		colour: Color3,
		material: Enum.Material?,
		collide: boolean?,
		transparency: number?
	): BasePart
		local p = Instance.new("Part")
		p.Name = name
		p.Size = size
		p.CFrame = spawnCF * offset
		p.Color = colour
		p.Material = material or Enum.Material.SmoothPlastic
		p.Anchored = false
		p.CanCollide = if collide == nil then false else collide
		p.Massless = true
		p.Transparency = transparency or 0
		p.TopSurface = Enum.SurfaceType.Smooth
		p.BottomSurface = Enum.SurfaceType.Smooth
		p.Parent = van
		table.insert(chassisPartsToWeld, p)
		if p.CanCollide then
			table.insert(collidableBodyParts, p)
		end
		return p
	end

	-- Underbody / floor (slightly raised so kerbs don't snag)
	vanPart("CabFloor", Vector3.new(7.0, 0.5, 17.0), CFrame.new(0, 2.55, 0), darkTrim, Enum.Material.Metal, false)
	-- Rear lower body & cargo box (collidable for realistic crashes)
	vanPart("RearLowerBody", Vector3.new(7.2, 2.4, 11.6), CFrame.new(0, 3.85, 2.8), bodyColour, Enum.Material.SmoothPlastic, true)
	vanPart("CargoBox", Vector3.new(7.2, 4.6, 11.6), CFrame.new(0, 7.35, 2.8), bodyColour, Enum.Material.SmoothPlastic, true)
	-- Front engine bay / bonnet & cab roof
	local bonnetPart = vanPart("Bonnet", Vector3.new(7.2, 2.8, 2.6), CFrame.new(0, 4.3, -7.3), bodyColour, Enum.Material.SmoothPlastic, true)
	vanPart("FrontBumper", Vector3.new(7.4, 1.15, 0.9), CFrame.new(0, 2.55, -8.8), darkTrim, Enum.Material.Metal, false)
	vanPart("RearBumper", Vector3.new(7.4, 1.15, 0.9), CFrame.new(0, 2.55, 8.8), darkTrim, Enum.Material.Metal, false)

	local engineSteam = Instance.new("ParticleEmitter")
	engineSteam.Name = "EngineSteam"
	engineSteam.Enabled = false
	engineSteam.Color = ColorSequence.new(Color3.fromRGB(235, 240, 246))
	engineSteam.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.9), NumberSequenceKeypoint.new(1, 3.6) })
	engineSteam.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.45), NumberSequenceKeypoint.new(1, 1) })
	engineSteam.Lifetime = NumberRange.new(0.8, 1.4)
	engineSteam.Rate = 20
	engineSteam.Speed = NumberRange.new(3, 7)
	engineSteam.Parent = bonnetPart

	local engineSmoke = Instance.new("ParticleEmitter")
	engineSmoke.Name = "EngineSmoke"
	engineSmoke.Enabled = false
	engineSmoke.Color = ColorSequence.new(Color3.fromRGB(42, 44, 50))
	engineSmoke.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.3), NumberSequenceKeypoint.new(1, 5.2) })
	engineSmoke.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.25), NumberSequenceKeypoint.new(1, 1) })
	engineSmoke.Lifetime = NumberRange.new(1.2, 2.1)
	engineSmoke.Rate = 26
	engineSmoke.Speed = NumberRange.new(4, 9)
	engineSmoke.Parent = bonnetPart
	vanPart("CabRoof", Vector3.new(7.2, 0.45, 5.8), CFrame.new(0, 9.45, -5.7), bodyColour, Enum.Material.SmoothPlastic, false)
	-- Cab bulkhead separating cab from cargo bay
	vanPart("CabBulkhead", Vector3.new(6.8, 6.2, 0.35), CFrame.new(0, 6.1, -2.95), darkTrim, Enum.Material.SmoothPlastic, false)
	-- Dashboard & steering wheel (visible in 1st-person!)
	vanPart("Dashboard", Vector3.new(6.6, 1.3, 1.5), CFrame.new(0, 5.0, -7.25), darkTrim, Enum.Material.SmoothPlastic, false)
	local steeringCol = vanPart("SteeringColumn", Vector3.new(0.35, 0.35, 1.4), CFrame.new(-1.6, 5.6, -6.5) * CFrame.Angles(math.rad(-22), 0, 0), slate, Enum.Material.Metal, false)
	local steeringWheel = Instance.new("Part")
	steeringWheel.Name = "SteeringWheel"
	steeringWheel.Shape = Enum.PartType.Cylinder
	steeringWheel.Size = Vector3.new(0.22, 1.45, 1.45)
	steeringWheel.CFrame = steeringCol.CFrame * CFrame.new(0, 0, 0.65) * CFrame.Angles(0, math.rad(90), 0)
	steeringWheel.Color = Color3.fromRGB(28, 30, 34)
	steeringWheel.Material = Enum.Material.Rubber
	steeringWheel.Anchored = false
	steeringWheel.CanCollide = false
	steeringWheel.Massless = true
	steeringWheel.Parent = van
	table.insert(chassisPartsToWeld, steeringWheel)

	-- Passenger side (+X) sill below doorway (openable physics-hinged PassengerDoor mounted below!)
	vanPart("PassengerSill", Vector3.new(0.4, 0.5, 4.8), CFrame.new(3.45, 2.75, -5.4), slate, Enum.Material.Metal, false)

	-- Front A-pillars (left A-pillar is where the driver's door hinges!)
	vanPart("CabPillarLeft", Vector3.new(0.38, 3.5, 0.42), CFrame.new(-3.45, 7.6, -7.85), bodyColour, Enum.Material.SmoothPlastic, false)
	vanPart("CabPillarRight", Vector3.new(0.38, 3.5, 0.42), CFrame.new(3.45, 7.6, -7.85), bodyColour, Enum.Material.SmoothPlastic, false)
	-- Driver's side sill below the doorway (so doorway from Y=2.95..9.2 is cleanly open)
	vanPart("DriverSill", Vector3.new(0.4, 0.5, 4.8), CFrame.new(-3.45, 2.75, -5.4), slate, Enum.Material.Metal, false)

	-- Clear-enough tinted windscreen so 1st-person driving looks crisp
	vanPart("Windscreen", Vector3.new(6.6, 3.3, 0.18), CFrame.new(0, 7.55, -8.15) * CFrame.Angles(math.rad(-14), 0, 0), glassColour, Enum.Material.Glass, false, 0.72)

	-- Amber safety stripe & slate skirts (skipping driver's door section on -X because the door carries its own stripe!)
	vanPart("SafetyStripeRight", Vector3.new(0.08, 0.7, 17.1), CFrame.new(3.64, 4.65, 0), amberStripe, Enum.Material.SmoothPlastic, false)
	vanPart("SafetyStripeLeftRear", Vector3.new(0.08, 0.7, 11.65), CFrame.new(-3.64, 4.65, 2.8), amberStripe, Enum.Material.SmoothPlastic, false)
	vanPart("SafetyStripeLeftFront", Vector3.new(0.08, 0.7, 1.0), CFrame.new(-3.64, 4.65, -8.1), amberStripe, Enum.Material.SmoothPlastic, false)
	vanPart("RearStripe", Vector3.new(7.25, 0.7, 0.08), CFrame.new(0, 4.65, 8.64), amberStripe, Enum.Material.SmoothPlastic, false)

	vanPart("SkirtRight", Vector3.new(0.1, 0.6, 17.1), CFrame.new(3.64, 2.75, 0), slate, Enum.Material.SmoothPlastic, false)
	vanPart("SkirtLeftRear", Vector3.new(0.1, 0.6, 11.65), CFrame.new(-3.64, 2.75, 2.8), slate, Enum.Material.SmoothPlastic, false)
	vanPart("BumperFront", Vector3.new(7.4, 1.0, 0.7), CFrame.new(0, 3.0, -8.75), slate, Enum.Material.SmoothPlastic, true)
	vanPart("BumperRear", Vector3.new(7.4, 1.0, 0.7), CFrame.new(0, 3.0, 8.75), slate, Enum.Material.SmoothPlastic, true)
	vanPart("Grille", Vector3.new(4.0, 1.2, 0.15), CFrame.new(0, 4.4, -8.62), darkTrim, Enum.Material.Metal, false)

	-- Roof rack with a ladder
	for _, sz in ipairs({ -1, 1 }) do
		vanPart("RoofRackBar", Vector3.new(6.6, 0.3, 0.3), CFrame.new(0, 10.05, 2.8 + sz * 4.6), slate, Enum.Material.Metal, false)
	end
	for _, sx in ipairs({ -1, 1 }) do
		vanPart("RoofRackRail", Vector3.new(0.3, 0.3, 10.4), CFrame.new(sx * 2.6, 10.05, 2.8), slate, Enum.Material.Metal, false)
		vanPart("LadderRail", Vector3.new(0.25, 0.25, 9.6), CFrame.new(sx * 0.9, 10.4, 2.8), Color3.fromRGB(196, 200, 206), Enum.Material.Metal, false)
	end
	for i = 0, 6 do
		vanPart("LadderRung", Vector3.new(1.8, 0.18, 0.18), CFrame.new(0, 10.4, -1.4 + i * 1.4), Color3.fromRGB(196, 200, 206), Enum.Material.Metal, false)
	end

	-- Headlights & brake taillights
	for _, sx in ipairs({ -1, 1 }) do
		local head = vanPart("Headlight", Vector3.new(1.6, 0.85, 0.2), CFrame.new(sx * 2.5, 4.6, -8.65), Color3.fromRGB(255, 250, 225), Enum.Material.Neon, false)
		local spot = Instance.new("SpotLight")
		spot.Face = Enum.NormalId.Front
		spot.Range = 50
		spot.Brightness = 2.2
		spot.Angle = 72
		spot.Parent = head

		local tailName = if sx == -1 then "TaillightL" else "TaillightR"
		vanPart(tailName, Vector3.new(0.7, 1.9, 0.22), CFrame.new(sx * 3.1, 5.8, 8.65), Color3.fromRGB(160, 24, 24), Enum.Material.Neon, false)
	end

	-- TRADES side panels: black logo image (BrandConfig.LogoBlackId) when uploaded,
	-- otherwise the bold geometric TRADES typographic livery.
	local useBlackLogo = BrandConfig.NormalizeAssetId(BrandConfig.LogoBlackId) ~= ""
	for _, sx in ipairs({ -1, 1 }) do
		local panel = vanPart("SidePanel", Vector3.new(0.08, 3.0, 8.6), CFrame.new(sx * 3.64, 7.2, 2.8), bodyColour, Enum.Material.SmoothPlastic, false)
		local sideFace = if sx == 1 then Enum.NormalId.Right else Enum.NormalId.Left
		if useBlackLogo then
			BrandConfig.ApplyLogoSurface(panel, sideFace, "black", "⚡  ELECTRICAL  ⚡")
			continue
		end
		local gui = Instance.new("SurfaceGui")
		gui.Name = "Livery"
		gui.Face = sideFace
		gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
		gui.PixelsPerStud = 40
		gui.LightInfluence = 0.4
		gui.Parent = panel
		local title = Instance.new("TextLabel")
		title.Size = UDim2.new(1, 0, 0.6, 0)
		title.Position = UDim2.fromScale(0, 0.06)
		title.BackgroundTransparency = 1
		title.Font = Enum.Font.GothamBlack
		title.TextScaled = true
		title.TextColor3 = darkTrim
		title.Text = "TRADES"
		title.Parent = gui
		local sub = Instance.new("TextLabel")
		sub.Size = UDim2.new(1, 0, 0.26, 0)
		sub.Position = UDim2.fromScale(0, 0.66)
		sub.BackgroundTransparency = 1
		sub.Font = Enum.Font.GothamBold
		sub.TextScaled = true
		sub.TextColor3 = Color3.fromRGB(214, 150, 24)
		sub.Text = "⚡ ELECTRICAL ⚡"
		sub.Parent = gui
	end

	-- Rear cargo doors badge (faces +Z / Back)
	do
		local rear = vanPart("RearBadgePanel", Vector3.new(4.6, 2.0, 0.06), CFrame.new(0, 7.15, 8.64), bodyColour, Enum.Material.SmoothPlastic, false)
		BrandConfig.ApplyLogoSurface(rear, Enum.NormalId.Back, "black", "ELECTRICAL")
	end

	-- Driver's seat (VehicleSeat) facing -Z. Disabled when unoccupied so touch-to-sit never fires!
	local seat = Instance.new("VehicleSeat")
	seat.Name = "DriveSeat"
	seat.Size = Vector3.new(2.2, 0.6, 2.2)
	seat.CFrame = spawnCF * CFrame.new(-1.6, 4.3, -5.2)
	seat.Color = slate
	seat.Anchored = false
	seat.CanCollide = false
	seat.Massless = true
	seat.Disabled = true
	seat.HeadsUpDisplay = false
	seat.MaxSpeed = 80
	seat.Torque = 0 -- physics handled by raycast suspension + tire controller
	seat.TurnSpeed = 0
	seat.Parent = van
	table.insert(chassisPartsToWeld, seat)
	vanPart("PassengerSeat", Vector3.new(2.2, 0.6, 2.2), CFrame.new(1.6, 4.3, -5.2), slate, Enum.Material.SmoothPlastic, false)

	-- Impact sparks emitter on the chassis
	local sparkAtt = Instance.new("Attachment")
	sparkAtt.Name = "ImpactAttachment"
	sparkAtt.Position = Vector3.new(0, 1.5, -7.5)
	sparkAtt.Parent = chassis
	local sparks = Instance.new("ParticleEmitter")
	sparks.Name = "ImpactSparks"
	sparks.Enabled = false
	sparks.Color = ColorSequence.new(Color3.fromRGB(255, 220, 120), Color3.fromRGB(255, 110, 30))
	sparks.LightEmission = 1
	sparks.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.25), NumberSequenceKeypoint.new(1, 0) })
	sparks.Lifetime = NumberRange.new(0.2, 0.45)
	sparks.Speed = NumberRange.new(18, 36)
	sparks.SpreadAngle = Vector2.new(80, 80)
	sparks.Acceleration = Vector3.new(0, -50, 0)
	sparks.Parent = sparkAtt

	-- Weld all rigid body parts to the chassis
	for _, p in ipairs(chassisPartsToWeld) do
		local w = Instance.new("WeldConstraint")
		w.Part0 = chassis
		w.Part1 = p
		w.Parent = chassis
	end
	for _, p in ipairs(chassisPartsToWeld) do
		p:SetAttribute("CrumpleBase", chassis.CFrame:ToObjectSpace(p.CFrame))
		p:SetAttribute("CrumpleBaseSize", p.Size)
	end

	----------------------------------------------------------------------------
	-- 4 Visual Wheels attached via Motor6Ds (animated for travel, steer & spin)
	----------------------------------------------------------------------------
	local wheels: { { motor: Motor6D, offset: Vector3 } } = {}
	for _, spec in ipairs(WHEEL_MOUNTS) do
		local wheel = Instance.new("Part")
		wheel.Name = "Wheel_" .. spec.name
		wheel.Shape = Enum.PartType.Cylinder
		wheel.Size = Vector3.new(1.15, WHEEL_RADIUS * 2, WHEEL_RADIUS * 2)
		wheel.CFrame = chassis.CFrame * CFrame.new(spec.offset + Vector3.new(0, -0.8, 0))
		wheel.Color = Color3.fromRGB(24, 25, 28)
		wheel.Material = Enum.Material.Rubber
		wheel.Anchored = false
		wheel.CanCollide = false
		wheel.Massless = true
		wheel.TopSurface = Enum.SurfaceType.Smooth
		wheel.BottomSurface = Enum.SurfaceType.Smooth
		local rimSparks = Instance.new("ParticleEmitter")
		rimSparks.Name = "RimSparks"
		rimSparks.Enabled = false
		rimSparks.Color = ColorSequence.new(Color3.fromRGB(255, 206, 94), Color3.fromRGB(255, 118, 36))
		rimSparks.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.25), NumberSequenceKeypoint.new(1, 0.05) })
		rimSparks.Lifetime = NumberRange.new(0.18, 0.35)
		rimSparks.Rate = 28
		rimSparks.Speed = NumberRange.new(6, 16)
		rimSparks.SpreadAngle = Vector2.new(45, 45)
		rimSparks.Parent = wheel
		wheel.Parent = van

		-- Rim + spoke bar so wheel rotation is clearly visible
		local rim = Instance.new("Part")
		rim.Name = "Rim"
		rim.Shape = Enum.PartType.Cylinder
		rim.Size = Vector3.new(1.2, WHEEL_RADIUS * 1.1, WHEEL_RADIUS * 1.1)
		rim.CFrame = wheel.CFrame
		rim.Color = Color3.fromRGB(168, 174, 182)
		rim.Material = Enum.Material.Metal
		rim.Anchored = false
		rim.CanCollide = false
		rim.Massless = true
		rim.Parent = wheel
		local rimWeld = Instance.new("WeldConstraint")
		rimWeld.Part0 = wheel
		rimWeld.Part1 = rim
		rimWeld.Parent = wheel

		local spoke = Instance.new("Part")
		spoke.Name = "Spoke"
		spoke.Size = Vector3.new(1.24, 0.28, WHEEL_RADIUS * 1.05)
		spoke.CFrame = wheel.CFrame
		spoke.Color = darkTrim
		spoke.Material = Enum.Material.Metal
		spoke.Anchored = false
		spoke.CanCollide = false
		spoke.Massless = true
		spoke.Parent = wheel
		local spokeWeld = Instance.new("WeldConstraint")
		spokeWeld.Part0 = wheel
		spokeWeld.Part1 = spoke
		spokeWeld.Parent = wheel

		-- Rear tire smoke emitter for handbrake drifting
		if spec.name == "RL" or spec.name == "RR" then
			local smoke = Instance.new("ParticleEmitter")
			smoke.Name = "TireSmoke"
			smoke.Enabled = false
			smoke.Color = ColorSequence.new(Color3.fromRGB(175, 178, 184), Color3.fromRGB(110, 114, 120))
			smoke.Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.45),
				NumberSequenceKeypoint.new(0.6, 0.72),
				NumberSequenceKeypoint.new(1, 1),
			})
			smoke.Size = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.9),
				NumberSequenceKeypoint.new(1, 3.8),
			})
			smoke.Lifetime = NumberRange.new(0.45, 0.85)
			smoke.Rate = 38
			smoke.Speed = NumberRange.new(2, 6)
			smoke.SpreadAngle = Vector2.new(35, 35)
			smoke.RotSpeed = NumberRange.new(-60, 60)
			smoke.Parent = wheel
		end

		local motor = Instance.new("Motor6D")
		motor.Name = "Motor_" .. spec.name
		motor.Part0 = chassis
		motor.Part1 = wheel
		motor.C0 = CFrame.new(spec.offset + Vector3.new(0, -(SUSPENSION_REST - WHEEL_RADIUS), 0))
		motor.C1 = CFrame.identity
		motor.Parent = chassis
		table.insert(wheels, { motor = motor, offset = spec.offset })
	end

	----------------------------------------------------------------------------
	-- Real Physics-Hinged Driver's Door (left side, -X, matching DriveSeat)
	----------------------------------------------------------------------------
	local door = Instance.new("Part")
	door.Name = "DriverDoor"
	door.Size = Vector3.new(0.32, 3.1, 4.6)
	door.CFrame = spawnCF * CFrame.new(-3.55, 4.65, -5.55)
	door.Color = bodyColour
	door.Material = Enum.Material.SmoothPlastic
	door.Anchored = false
	door.CanCollide = true
	-- Low mass so the swinging door never throws the van off balance
	door.CustomPhysicalProperties = PhysicalProperties.new(0.25, 0.3, 0.05, 1, 1)
	door.TopSurface = Enum.SurfaceType.Smooth
	door.BottomSurface = Enum.SurfaceType.Smooth
	door.Parent = van

	local function doorDetail(name: string, size: Vector3, localCF: CFrame, colour: Color3, material: Enum.Material?, transparency: number?): BasePart
		local p = Instance.new("Part")
		p.Name = name
		p.Size = size
		p.CFrame = door.CFrame * localCF
		p.Color = colour
		p.Material = material or Enum.Material.SmoothPlastic
		p.Anchored = false
		p.CanCollide = false
		p.Massless = true
		p.Transparency = transparency or 0
		p.TopSurface = Enum.SurfaceType.Smooth
		p.BottomSurface = Enum.SurfaceType.Smooth
		p.Parent = door
		local w = Instance.new("WeldConstraint")
		w.Part0 = door
		w.Part1 = p
		w.Parent = door
		return p
	end

	-- Door amber stripe, handle, window frame, tinted glass & wing mirror
	doorDetail("DoorStripe", Vector3.new(0.08, 0.7, 4.55), CFrame.new(-0.18, 0.0, 0), amberStripe, Enum.Material.SmoothPlastic, 0)
	doorDetail("DoorHandle", Vector3.new(0.22, 0.28, 0.85), CFrame.new(-0.22, 0.65, 1.45), darkTrim, Enum.Material.Metal, 0)
	doorDetail("DoorWindowTop", Vector3.new(0.28, 0.28, 4.55), CFrame.new(0, 4.35, 0), bodyColour, Enum.Material.SmoothPlastic, 0)
	doorDetail("DoorWindowRear", Vector3.new(0.28, 2.8, 0.28), CFrame.new(0, 2.9, 2.15), bodyColour, Enum.Material.SmoothPlastic, 0)
	doorDetail("DoorWindowFront", Vector3.new(0.28, 2.8, 0.28), CFrame.new(0, 2.9, -2.15), bodyColour, Enum.Material.SmoothPlastic, 0)
	doorDetail("DoorGlass", Vector3.new(0.14, 2.55, 4.05), CFrame.new(0, 2.9, 0), glassColour, Enum.Material.Glass, 0.68)
	doorDetail("DriverMirror", Vector3.new(0.45, 0.85, 1.0), CFrame.new(-0.42, 2.05, -1.85), slate, Enum.Material.SmoothPlastic, 0)

	-- NoCollisionConstraints so the door never clips or fights the van's body
	for _, bodyPart in ipairs(collidableBodyParts) do
		local nc = Instance.new("NoCollisionConstraint")
		nc.Part0 = door
		nc.Part1 = bodyPart
		nc.Parent = door
	end

	-- HingeConstraint at the front A-pillar edge of the door.
	-- Rotating Attachment local X axis to point down (-Y) means positive angle (+0°..+72°)
	-- swings the rear of the door (+Z from hinge) outward to the left (-X).
	local hingeAttChassis = Instance.new("Attachment")
	hingeAttChassis.Name = "DoorHingeChassis"
	hingeAttChassis.CFrame = CFrame.new(-3.55, 2.45, -7.85) * CFrame.Angles(0, 0, math.rad(-90))
	hingeAttChassis.Parent = chassis

	local hingeAttDoor = Instance.new("Attachment")
	hingeAttDoor.Name = "DoorHingeDoor"
	hingeAttDoor.CFrame = CFrame.new(0, 0, -2.3) * CFrame.Angles(0, 0, math.rad(-90))
	hingeAttDoor.Parent = door

	local doorHinge = Instance.new("HingeConstraint")
	doorHinge.Name = "DoorHinge"
	doorHinge.Attachment0 = hingeAttChassis
	doorHinge.Attachment1 = hingeAttDoor
	doorHinge.LimitsEnabled = true
	doorHinge.LowerAngle = 0
	doorHinge.UpperAngle = 72
	doorHinge.Restitution = 0.05
	doorHinge.ActuatorType = Enum.ActuatorType.Servo
	doorHinge.TargetAngle = 0
	doorHinge.ServoMaxTorque = 60000
	doorHinge.AngularSpeed = 10
	doorHinge.Parent = chassis

	-- Two-step F ProximityPrompt mounted on the driver's door
	local doorPrompt = Instance.new("ProximityPrompt")
	doorPrompt.Name = "DoorPrompt"
	doorPrompt.ActionText = "Open Door"
	doorPrompt.ObjectText = "Electrician's Trade Van"
	doorPrompt.KeyboardKeyCode = Enum.KeyCode.F
	doorPrompt.HoldDuration = 0
	doorPrompt.MaxActivationDistance = 10
	doorPrompt.RequiresLineOfSight = false
	doorPrompt.Parent = door

	----------------------------------------------------------------------------
	-- Real Physics-Hinged Passenger's Door (right side, +X, identical mirror of DriverDoor)
	----------------------------------------------------------------------------
	local passengerDoor = Instance.new("Part")
	passengerDoor.Name = "PassengerDoor"
	passengerDoor.Size = Vector3.new(0.32, 3.1, 4.6)
	passengerDoor.CFrame = spawnCF * CFrame.new(3.55, 4.65, -5.55)
	passengerDoor.Color = bodyColour
	passengerDoor.Material = Enum.Material.SmoothPlastic
	passengerDoor.Anchored = false
	passengerDoor.CanCollide = true
	passengerDoor.CustomPhysicalProperties = PhysicalProperties.new(0.25, 0.3, 0.05, 1, 1)
	passengerDoor.TopSurface = Enum.SurfaceType.Smooth
	passengerDoor.BottomSurface = Enum.SurfaceType.Smooth
	passengerDoor.Parent = van

	local function passDoorDetail(name: string, size: Vector3, localCF: CFrame, colour: Color3, material: Enum.Material?, transparency: number?): BasePart
		local p = Instance.new("Part")
		p.Name = name
		p.Size = size
		p.CFrame = passengerDoor.CFrame * localCF
		p.Color = colour
		p.Material = material or Enum.Material.SmoothPlastic
		p.Anchored = false
		p.CanCollide = false
		p.Massless = true
		p.Transparency = transparency or 0
		p.TopSurface = Enum.SurfaceType.Smooth
		p.BottomSurface = Enum.SurfaceType.Smooth
		p.Parent = passengerDoor
		local w = Instance.new("WeldConstraint")
		w.Part0 = passengerDoor
		w.Part1 = p
		w.Parent = passengerDoor
		return p
	end

	passDoorDetail("DoorStripe", Vector3.new(0.08, 0.7, 4.55), CFrame.new(0.18, 0.0, 0), amberStripe, Enum.Material.SmoothPlastic, 0)
	passDoorDetail("DoorHandle", Vector3.new(0.22, 0.28, 0.85), CFrame.new(0.22, 0.65, 1.45), darkTrim, Enum.Material.Metal, 0)
	passDoorDetail("DoorWindowTop", Vector3.new(0.28, 0.28, 4.55), CFrame.new(0, 4.35, 0), bodyColour, Enum.Material.SmoothPlastic, 0)
	passDoorDetail("DoorWindowRear", Vector3.new(0.28, 2.8, 0.28), CFrame.new(0, 2.9, 2.15), bodyColour, Enum.Material.SmoothPlastic, 0)
	passDoorDetail("DoorWindowFront", Vector3.new(0.28, 2.8, 0.28), CFrame.new(0, 2.9, -2.15), bodyColour, Enum.Material.SmoothPlastic, 0)
	passDoorDetail("DoorGlass", Vector3.new(0.14, 2.55, 4.05), CFrame.new(0, 2.9, 0), glassColour, Enum.Material.Glass, 0.68)
	passDoorDetail("PassengerMirror", Vector3.new(0.45, 0.85, 1.0), CFrame.new(0.42, 2.05, -1.85), slate, Enum.Material.SmoothPlastic, 0)

	for _, bodyPart in ipairs(collidableBodyParts) do
		local nc = Instance.new("NoCollisionConstraint")
		nc.Part0 = passengerDoor
		nc.Part1 = bodyPart
		nc.Parent = passengerDoor
	end

	-- Mirror HingeConstraint at front right A-pillar: local X points +Y so +0..+72° swings outward to +X
	local passHingeChassis = Instance.new("Attachment")
	passHingeChassis.Name = "PassengerDoorHingeChassis"
	passHingeChassis.CFrame = CFrame.new(3.55, 2.45, -7.85) * CFrame.Angles(0, 0, math.rad(90))
	passHingeChassis.Parent = chassis

	local passHingeDoor = Instance.new("Attachment")
	passHingeDoor.Name = "PassengerDoorHingeDoor"
	passHingeDoor.CFrame = CFrame.new(0, 0, -2.3) * CFrame.Angles(0, 0, math.rad(90))
	passHingeDoor.Parent = passengerDoor

	local passengerDoorHinge = Instance.new("HingeConstraint")
	passengerDoorHinge.Name = "PassengerDoorHinge"
	passengerDoorHinge.Attachment0 = passHingeChassis
	passengerDoorHinge.Attachment1 = passHingeDoor
	passengerDoorHinge.LimitsEnabled = true
	passengerDoorHinge.LowerAngle = 0
	passengerDoorHinge.UpperAngle = 72
	passengerDoorHinge.Restitution = 0.05
	passengerDoorHinge.ActuatorType = Enum.ActuatorType.Servo
	passengerDoorHinge.TargetAngle = 0
	passengerDoorHinge.ServoMaxTorque = 60000
	passengerDoorHinge.AngularSpeed = 10
	passengerDoorHinge.Parent = chassis

	local passengerDoorPrompt = Instance.new("ProximityPrompt")
	passengerDoorPrompt.Name = "PassengerDoorPrompt"
	passengerDoorPrompt.ActionText = "Open Passenger Door"
	passengerDoorPrompt.ObjectText = "Electrician's Trade Van"
	passengerDoorPrompt.KeyboardKeyCode = Enum.KeyCode.F
	passengerDoorPrompt.HoldDuration = 0
	passengerDoorPrompt.MaxActivationDistance = 10
	passengerDoorPrompt.RequiresLineOfSight = false
	passengerDoorPrompt.Parent = passengerDoor


-- OOP per-object physics (PlayerVehicle)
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
local ENTITY_PROPS = PhysicalProperties.new(2.2, 0.6, 0.15, 1, 1)
local function applyEntityPhysics(partOrModel: Instance, collisionGroup: string?)
	local grp = collisionGroup or "PlayerVehicle"
	local function apply(p: BasePart)
		p.CollisionGroup = grp
		p.CustomPhysicalProperties = ENTITY_PROPS
		p:SetAttribute("EntityType", "PlayerVehicle")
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
	partOrModel:SetAttribute("EntityType", "PlayerVehicle")
	partOrModel:SetAttribute("MaterialClass", "Metal")
	partOrModel:SetAttribute("SolidCollision", true)
end

	van.Parent = Workspace
	applyEntityPhysics(van)

	-- On-foot Push Van ProximityPrompt mounted at rear bumper so stuck/wedged vans can be shoved free
	local pushAtt = Instance.new("Attachment")
	pushAtt.Name = "PushPromptAttachment"
	pushAtt.Position = Vector3.new(0, 1.2, 8.6)
	pushAtt.Parent = chassis

	local pushPrompt = Instance.new("ProximityPrompt")
	pushPrompt.Name = "PushVanPrompt"
	pushPrompt.ActionText = "Push Van"
	pushPrompt.ObjectText = "Electrician's Trade Van"
	pushPrompt.KeyboardKeyCode = Enum.KeyCode.E
	pushPrompt.HoldDuration = 0.25
	pushPrompt.MaxActivationDistance = 12
	pushPrompt.RequiresLineOfSight = false
	pushPrompt.Parent = pushAtt

	local managed: ManagedVan = {
		model = van,
		chassis = chassis,
		seat = seat,
		door = door,
		doorHinge = doorHinge,
		doorPrompt = doorPrompt,
		passengerDoor = passengerDoor,
		passengerDoorHinge = passengerDoorHinge,
		passengerDoorPrompt = passengerDoorPrompt,
		pushPrompt = pushPrompt,
		ownerUserId = ownerUserId or 0,
		wheels = wheels,
		driver = nil,
		entering = false,
		doorOpen = false,
		doorOpenedAt = 0,
		passengerDoorOpen = false,
		passengerDoorOpenedAt = 0,
		damage = VehicleDamage.CreateFreshState(),
		detachedFlags = {},
		steamEmitter = engineSteam,
		smokeEmitter = engineSmoke,
		hazardTimer = 0,
	}
	VehicleDamage.WriteAttributes(van, managed.damage)
	vansByModel[van] = managed
	table.insert(vanList, managed)

	-- On-foot Push Van handler: shoves an unoccupied/stuck van firmly away from the player with a gentle lift
	pushPrompt.Triggered:Connect(function(player: Player)
		if seat.Occupant ~= nil or managed.driver ~= nil or managed.entering then
			return
		end
		local char = player.Character
		local hrp = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
		local pushDir = -chassis.CFrame.LookVector
		if hrp and hrp:IsA("BasePart") then
			local delta = chassis.Position - hrp.Position
			local flat = Vector3.new(delta.X, 0, delta.Z)
			if flat.Magnitude > 0.2 then
				pushDir = flat.Unit
			end
		end
		chassis.Anchored = false
		pcall(function()
			chassis:SetNetworkOwner(nil)
		end)
		-- If overturned or heavily tilted, upright slightly as part of the shove
		if chassis.CFrame.UpVector.Y < 0.55 then
			local look = chassis.CFrame.LookVector
			local flatLook = Vector3.new(look.X, 0, look.Z)
			if flatLook.Magnitude < 0.05 then
				flatLook = Vector3.new(0, 0, -1)
			end
			local p = chassis.Position + Vector3.new(0, 2.0, 0)
			chassis.CFrame = CFrame.lookAt(p, p + flatLook.Unit)
			chassis.AssemblyAngularVelocity = Vector3.zero
		end
		local impulse = (pushDir * 24 + Vector3.new(0, 14, 0)) * chassis.AssemblyMass
		chassis:ApplyImpulse(impulse)
		task.delay(1.6, function()
			if managed.model.Parent and managed.driver == nil and managed.seat.Occupant == nil then
				if chassis.AssemblyLinearVelocity.Magnitude < 3 then
					parkVan(managed)
				end
			end
		end)
	end)

	-- Prompt handler: F when closed -> Open Door ONLY; F when open -> Get In (leaving door open!)
	doorPrompt.Triggered:Connect(function(player: Player)
		if seat.Occupant ~= nil or managed.driver ~= nil then
			return
		end
		if not managed.doorOpen then
			unlatchDoor(managed)
			return
		end
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if not humanoid or humanoid.Health <= 0 then
			return
		end
		intentionalExit[player] = false
		managed.driver = player
		van:SetAttribute("DriverUserId", player.UserId)
		chassis.Anchored = false -- parked vans are anchored; release for driving
		seat.Disabled = false
		seat:Sit(humanoid)
		pcall(function()
			chassis:SetNetworkOwner(player)
		end)
		updatePromptText(managed)
	end)

	-- Passenger-side [F] prompt: open passenger door, then climb in & slide across the cab (~0.65s) into DriveSeat!
	passengerDoorPrompt.Triggered:Connect(function(player: Player)
		if seat.Occupant ~= nil or managed.driver ~= nil or managed.entering then
			return
		end
		if not managed.passengerDoorOpen then
			unlatchPassengerDoor(managed)
			return
		end
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local hrp = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if not humanoid or not hrp or humanoid.Health <= 0 then
			return
		end

		managed.entering = true
		intentionalExit[player] = false
		updatePromptText(managed)

		-- Procedural ~0.65s climb-over-the-seat animation across cab from passenger side (+X) to driver's seat (-X)
		local origAnchored = hrp.Anchored
		hrp.Anchored = true
		humanoid.PlatformStand = true
		local startLocal = Vector3.new(1.85, 2.55, -5.2)
		local midLocal = Vector3.new(0.0, 3.05, -5.1)
		local endLocal = Vector3.new(-1.6, 2.45, -5.2)
		local climbDur = 0.65
		local elapsed = 0
		while elapsed < climbDur and character.Parent and humanoid.Health > 0 and chassis.Parent do
			local stepDt = RunService.Heartbeat:Wait()
			elapsed += stepDt
			local t = math.clamp(elapsed / climbDur, 0, 1)
			local s = t * t * (3 - 2 * t)
			-- Quadratic Bezier arc over the centre console with realistic lean/tilt
			local a = startLocal:Lerp(midLocal, s)
			local b = midLocal:Lerp(endLocal, s)
			local localPos = a:Lerp(b, s)
			local lean = math.sin(s * math.pi)
			local tiltCF = CFrame.Angles(math.rad(-10 * lean), math.rad(14 * (1 - s)), math.rad(18 * lean))
			hrp.CFrame = chassis.CFrame * CFrame.new(localPos) * tiltCF
		end

		humanoid.PlatformStand = false
		hrp.Anchored = origAnchored
		managed.entering = false

		if not character.Parent or humanoid.Health <= 0 or seat.Occupant ~= nil then
			updatePromptText(managed)
			return
		end

		managed.driver = player
		van:SetAttribute("DriverUserId", player.UserId)
		chassis.Anchored = false
		seat.Disabled = false
		seat:Sit(humanoid)
		pcall(function()
			chassis:SetNetworkOwner(player)
		end)
		updatePromptText(managed)
	end)

	-- Unbreakable Server-Side Seat Guard: prevents Space/jump or engine quirks from EVER ejecting the driver!
	seat:GetPropertyChangedSignal("Occupant"):Connect(function()
		if seat.Occupant == nil then
			local prevDriver = managed.driver
			if prevDriver and intentionalExit[prevDriver] ~= true and prevDriver.Parent == Players then
				local char = prevDriver.Character
				local hum = char and char:FindFirstChildOfClass("Humanoid")
				if hum and hum.Health > 0 then
					task.defer(function()
						if managed.driver == prevDriver and intentionalExit[prevDriver] ~= true and hum.Health > 0 and seat.Occupant == nil then
							seat.Disabled = false
							hum.Jump = false
							seat:Sit(hum)
							pcall(function()
								chassis:SetNetworkOwner(prevDriver)
							end)
						end
					end)
					return
				end
			end
			managed.driver = nil
			van:SetAttribute("DriverUserId", 0)
			parkVan(managed)
			seat.Disabled = true
			pcall(function()
				chassis:SetNetworkOwner(nil)
			end)
			updatePromptText(managed)
		end
	end)

	return managed
end

--------------------------------------------------------------------------------
-- Parked-van lock: while nobody drives, the chassis stays anchored at ride height so it can
-- never fall through the road, sink into terrain, or be shoved away.
--------------------------------------------------------------------------------

local function parkVan(v: ManagedVan)
	local chassis = v.chassis
	if not chassis.Parent then
		return
	end
	chassis.AssemblyLinearVelocity = Vector3.zero
	chassis.AssemblyAngularVelocity = Vector3.zero
	chassis.Anchored = true
end

--------------------------------------------------------------------------------
-- Remote actions from seated driver (F open door / F exit / G close door / R flip / auto-latch)
--------------------------------------------------------------------------------

VehicleAction.OnServerEvent:Connect(function(player: Player, vanModel: unknown, action: unknown, arg1: unknown, arg2: unknown)
	if typeof(vanModel) ~= "Instance" or not vanModel:IsA("Model") or typeof(action) ~= "string" then
		return
	end
	local v = vansByModel[vanModel]
	if not v then
		return
	end
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local hrp = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?

	if action == "OpenDoor" then
		if v.driver == player then
			unlatchDoor(v)
		end
	elseif action == "CloseDoor" then
		if v.driver == player or v.driver == nil then
			latchDoor(v)
			if v.passengerDoorOpen then
				latchPassengerDoor(v)
			end
		end
	elseif action == "ClosePassengerDoor" then
		if v.driver == player or v.driver == nil then
			latchPassengerDoor(v)
		end
	elseif action == "Exit" then
		-- Strictly allow exit ONLY when the driver's door is open!
		if v.driver == player and v.doorOpen and humanoid then
			intentionalExit[player] = true
			v.driver = nil
			v.model:SetAttribute("DriverUserId", 0)
			parkVan(v)
			v.seat.Disabled = true
			local seatWeld = v.seat:FindFirstChild("SeatWeld")
			if seatWeld then
				seatWeld:Destroy()
			end
			humanoid.Sit = false
			pcall(function()
				v.chassis:SetNetworkOwner(nil)
			end)
			if hrp then
				-- Place player neatly 6 studs outside the open driver's door, clear of the van.
				local exitPos = v.chassis.CFrame:PointToWorldSpace(Vector3.new(-6.0, 2.2, -5.2))
				local lookAt = v.chassis.CFrame:PointToWorldSpace(Vector3.new(0, 2.2, -5.2))
				hrp.CFrame = CFrame.lookAt(exitPos, lookAt)
				hrp.AssemblyLinearVelocity = v.chassis.AssemblyLinearVelocity * 0.4
			end
			updatePromptText(v)
		end
	elseif action == "Flip" then
		if v.driver == player then
			local now = os.clock()
			if lastRecoverVanAt[player] and (now - lastRecoverVanAt[player]) < 2.0 then
				return
			end
			lastRecoverVanAt[player] = now
			local pos = v.chassis.Position
			local snap = MapCatalog.SnapToRoad(pos)
			local tx, tz = pos.X, pos.Z
			if snap and snap.point then
				tx, tz = snap.point.X, snap.point.Z
			end
			local look = v.chassis.CFrame.LookVector
			local flatLook = Vector3.new(look.X, 0, look.Z)
			if flatLook.Magnitude < 0.05 then
				flatLook = Vector3.new(0, 0, -1)
			else
				flatLook = flatLook.Unit
			end
			-- Avoid stacking on another player's van
			for _ = 1, 6 do
				local blocked = false
				for _, other in ipairs(vanList) do
					if other ~= v and other.model.Parent then
						local d = Vector3.new(other.chassis.Position.X - tx, 0, other.chassis.Position.Z - tz).Magnitude
						if d < 13 then
							blocked = true
							break
						end
					end
				end
				if not blocked then
					break
				end
				tx += flatLook.X * 15
				tz += flatLook.Z * 15
			end
			local roadY = math.max(MapCatalog.GetRoadSurfaceY(tx, tz), MapCatalog.GetTerrainHeight(tx, tz))
			local targetPos = Vector3.new(tx, roadY + 2.5, tz)
			v.chassis.AssemblyLinearVelocity = Vector3.zero
			v.chassis.AssemblyAngularVelocity = Vector3.zero
			v.model:PivotTo(CFrame.lookAt(targetPos, targetPos + flatLook))
		end
	elseif action == "ReportImpact" then
		if v.driver == player and typeof(arg1) == "Vector3" and typeof(arg2) == "number" then
			local speed = math.clamp(arg2, 0, 120)
			if speed >= 13 then
				if pedestrianNearVan(v.chassis) then
					return -- hitting a pedestrian never damages the van
				end
				VehicleDamage.ApplyImpact(v.damage, arg1, Vector3.new(3.6, 2.0, 8.5), speed)
				applyVanDamageVisuals(v, v.chassis.AssemblyLinearVelocity)
				applyVanCrumple(v, arg1, speed)
			end
		end
	elseif action == "RepairVehicle" then
		if v.driver == player or v.driver == nil then
			local quote = VehicleDamage.ComputeRepairQuote(v.damage)
			local leaderstats = player:FindFirstChild("leaderstats")
			local cash = if leaderstats then leaderstats:FindFirstChild("Cash") :: IntValue? else nil
			if quote.totalCost > 0 and (not cash or cash.Value < quote.totalCost) then
				-- Not enough cash: leave the damage as-is and tell the client
				player:SetAttribute("RepairShortfall", quote.totalCost - (if cash then cash.Value else 0))
				player:SetAttribute("RepairNotice", string.format("Not enough cash: repair costs £%d", quote.totalCost))
				player:SetAttribute("RepairNoticeAt", os.clock())
				return
			end
			if cash and quote.totalCost > 0 then
				cash.Value -= quote.totalCost
				player:SetAttribute("Cash", cash.Value)
			end
			player:SetAttribute("RepairShortfall", 0)
			player:SetAttribute("RepairNotice", string.format("Van repaired · £%d", quote.totalCost))
			player:SetAttribute("RepairNoticeAt", os.clock())
			v.damage = VehicleDamage.CreateFreshState()
			applyVanDamageVisuals(v, Vector3.zero)
			resetVanCrumple(v)
			print(string.format("[Trades] Trade Van repaired (bill: £%d) — all zones, tyres & panels restored.", quote.totalCost))
		end
	end
end)

RecoverVan.OnServerEvent:Connect(function(player: Player)
	local now = os.clock()
	if lastRecoverVanAt[player] and (now - lastRecoverVanAt[player]) < 3.0 then
		return
	end
	lastRecoverVanAt[player] = now

	-- Prefer the van the player is currently driving; otherwise recover their personal owned van
	local targetVan: ManagedVan? = nil
	for _, v in ipairs(vanList) do
		if v.driver == player and v.model.Parent then
			targetVan = v
			break
		end
	end
	if not targetVan then
		local owned = playerVans[player.UserId]
		if owned and owned.model.Parent then
			targetVan = owned
		end
	end
	if not targetVan then
		return
	end

	local v = targetVan
	local pos = v.chassis.Position
	local snap = MapCatalog.SnapToRoad(pos)
	local tx, tz = pos.X, pos.Z
	if snap and snap.point then
		tx, tz = snap.point.X, snap.point.Z
	end
	local look = v.chassis.CFrame.LookVector
	local flatLook = Vector3.new(look.X, 0, look.Z)
	if flatLook.Magnitude < 0.05 then
		flatLook = Vector3.new(0, 0, -1)
	else
		flatLook = flatLook.Unit
	end
	for _ = 1, 6 do
		local blocked = false
		for _, other in ipairs(vanList) do
			if other ~= v and other.model.Parent then
				local d = Vector3.new(other.chassis.Position.X - tx, 0, other.chassis.Position.Z - tz).Magnitude
				if d < 13 then
					blocked = true
					break
				end
			end
		end
		if not blocked then
			break
		end
		tx += flatLook.X * 15
		tz += flatLook.Z * 15
	end
	local roadY = math.max(MapCatalog.GetRoadSurfaceY(tx, tz), MapCatalog.GetTerrainHeight(tx, tz))
	local targetPos = Vector3.new(tx, roadY + 2.5, tz)
	v.chassis.AssemblyLinearVelocity = Vector3.zero
	v.chassis.AssemblyAngularVelocity = Vector3.zero
	v.model:PivotTo(CFrame.lookAt(targetPos, targetPos + flatLook))
	if v.driver == nil and v.seat.Occupant == nil then
		parkVan(v)
	end
	player:SetAttribute("RepairNotice", "Van recovered cleanly to nearest road.")
	player:SetAttribute("RepairNoticeAt", os.clock())
end)

Players.PlayerRemoving:Connect(function(player: Player)
	intentionalExit[player] = nil
	lastRecoverVanAt[player] = nil
	for _, v in ipairs(vanList) do
		if v.driver == player then
			v.driver = nil
			v.model:SetAttribute("DriverUserId", 0)
			parkVan(v)
			v.seat.Disabled = true
			pcall(function()
				v.chassis:SetNetworkOwner(nil)
			end)
			updatePromptText(v)
		end
	end
	local owned = playerVans[player.UserId]
	if owned then
		playerVans[player.UserId] = nil
		vansByModel[owned.model] = nil
		for i = #vanList, 1, -1 do
			if vanList[i] == owned then
				table.remove(vanList, i)
				break
			end
		end
		if owned.model.Parent then
			owned.model:Destroy()
		end
	end
end)

--------------------------------------------------------------------------------
-- Unoccupied server-side raycast suspension, parking brake & door auto-latch
--------------------------------------------------------------------------------

local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.IgnoreWater = true

RunService.Heartbeat:Connect(function(rawDt: number)
	local dt = math.min(rawDt, 1 / 30)
	local gravity = Workspace.Gravity

	for _, v in ipairs(vanList) do
		if not v.model.Parent then
			continue
		end
		-- Anti-void fail-safe: snap the van back onto the road if it ever ends up well below it
		local cpos = v.chassis.Position
		local roadY = MapCatalog.GetRoadSurfaceY(cpos.X, cpos.Z)
		if cpos.Y < roadY - 4 then
			v.model:PivotTo(CFrame.new(cpos.X, roadY + 0.6, cpos.Z) * (v.chassis.CFrame - v.chassis.CFrame.Position))
			if v.driver == nil then
				parkVan(v)
			end
		end

		-- When unoccupied, server owns physics: hold the van cleanly at ride height on its 4 springs
		-- with gentle parking brake damping, and auto-latch the door if it swings shut.
		if v.driver == nil and v.seat.Occupant == nil then
			local chassis = v.chassis
			local mass = chassis.AssemblyMass
			local k = (mass * gravity / 4) / 0.55
			local c = 0.65 * 2 * math.sqrt(k * (mass / 4))

			rayParams.FilterDescendantsInstances = { v.model }
			local up = chassis.CFrame.UpVector
			local grounded = 0

			for _, w in ipairs(v.wheels) do
				local worldOrigin = chassis.CFrame:PointToWorldSpace(w.offset)
				local hit = Workspace:Raycast(worldOrigin, -up * SUSPENSION_REST, rayParams)
				if hit then
					grounded += 1
					local compression = math.clamp(SUSPENSION_REST - hit.Distance, 0, SUSPENSION_REST - 0.5)
					local pointVel = chassis:GetVelocityAtPosition(worldOrigin)
					local upVel = pointVel:Dot(up)
					local springForce = math.max(0, compression * k - upVel * c)
					chassis:ApplyImpulseAtPosition(up * (springForce * dt), worldOrigin)

					-- Parking brake damping along the road plane
					local horizVel = Vector3.new(pointVel.X, 0, pointVel.Z)
					local dampImpulse = -horizVel * (mass / 4) * math.min(1, 6 * dt)
					chassis:ApplyImpulseAtPosition(dampImpulse, worldOrigin)

					local travelY = -(hit.Distance - WHEEL_RADIUS)
					w.motor.C0 = CFrame.new(w.offset + Vector3.new(0, travelY, 0))
				else
					w.motor.C0 = CFrame.new(w.offset + Vector3.new(0, -(SUSPENSION_REST - WHEEL_RADIUS), 0))
				end
			end

			if v.doorOpen and (os.clock() - v.doorOpenedAt) >= 0.45 then
				if v.doorHinge.CurrentAngle <= 5 then
					latchDoor(v)
				end
			end
			if v.passengerDoorOpen and (os.clock() - v.passengerDoorOpenedAt) >= 0.45 then
				if v.passengerDoorHinge.CurrentAngle <= 5 then
					latchPassengerDoor(v)
				end
			end

			-- Blink amber hazard lights if engine is dead, otherwise dim taillights
			local tl = v.model:FindFirstChild("TaillightL") :: BasePart?
			local tr = v.model:FindFirstChild("TaillightR") :: BasePart?
			if tl then
				tl.Color = Color3.fromRGB(160, 24, 24)
			end
			if tr then
				tr.Color = Color3.fromRGB(160, 24, 24)
			end
		end
	end
end)

-- Never spawn before the city/roads exist: otherwise the unanchored van falls to the baseplate
-- under the road (still at the same X/Z, so the map blip looks right while the van is underground).
local waitedForCity = 0
while ReplicatedStorage:GetAttribute("CityReady") ~= true and waitedForCity < 120 do
	waitedForCity += task.wait(0.1)
end
local PARKING_BAYS: { { x: number, z: number } } = {
	{ x = -12.8, z = 54 },
	{ x = -12.8, z = 72 },
	{ x = -12.8, z = 36 },
	{ x = -12.8, z = 90 },
	{ x = -12.8, z = 18 },
	{ x = -12.8, z = 108 },
	{ x = -12.8, z = 0 },
	{ x = -12.8, z = 126 },
	{ x = -12.8, z = -18 },
	{ x = -12.8, z = 144 },
}

local function computeRoadYAt(x: number, z: number): number
	local roadY = MapCatalog.GetRoadSurfaceY(x, z)
	local rp = RaycastParams.new()
	rp.FilterType = Enum.RaycastFilterType.Exclude
	local ignore: { Instance } = {}
	for _, n in ipairs({ "TradesPedestrians", "TradesTraffic" }) do
		local f = Workspace:FindFirstChild(n)
		if f then
			table.insert(ignore, f)
		end
	end
	for _, v in ipairs(vanList) do
		table.insert(ignore, v.model)
	end
	rp.FilterDescendantsInstances = ignore
	local okRay, hit = pcall(function()
		return Workspace:Raycast(Vector3.new(x, 60, z), Vector3.new(0, -200, 0), rp)
	end)
	if okRay and hit and math.abs(hit.Position.Y - roadY) <= 1.5 then
		roadY = hit.Position.Y
	end
	return roadY
end

local function findFreeParkingBay(): (number, number, number)
	for _, bay in ipairs(PARKING_BAYS) do
		local clear = true
		for _, v in ipairs(vanList) do
			if v.model.Parent then
				local d = Vector3.new(v.chassis.Position.X - bay.x, 0, v.chassis.Position.Z - bay.z).Magnitude
				if d < 13.5 then
					clear = false
					break
				end
			end
		end
		if clear then
			return bay.x, bay.z, computeRoadYAt(bay.x, bay.z)
		end
	end
	local fallbackZ = 162 + (#vanList * 18)
	return -12.8, fallbackZ, computeRoadYAt(-12.8, fallbackZ)
end

local function spawnVanForPlayer(player: Player)
	local existing = playerVans[player.UserId]
	if existing and existing.model.Parent then
		return
	end
	local bx, bz, roadY = findFreeParkingBay()
	local vanSpawnCF = CFrame.new(bx, roadY + 0.6, bz) * (VAN_SPAWN - VAN_SPAWN.Position)
	local vanName = if Workspace:FindFirstChild("ElectriciansTradeVan") == nil
		then "ElectriciansTradeVan"
		else ("ElectriciansTradeVan_" .. tostring(player.UserId))
	local managed = spawnTradeVan(vanSpawnCF, player.UserId, vanName)
	managed.chassis.Anchored = true
	managed.model:SetAttribute("SpawnRoadY", roadY)
	playerVans[player.UserId] = managed
end

Players.PlayerAdded:Connect(spawnVanForPlayer)
for _, p in ipairs(Players:GetPlayers()) do
	spawnVanForPlayer(p)
end

-- World-load gate: publish VanReady and recompute WorldReady / TradesWorldReady
ReplicatedStorage:SetAttribute("VanReady", true)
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

print("[Trades] VehicleService ready (Multiplayer per-player Trade Vans, Push Van [E], Road Recovery [R]/RecoverVan).")
