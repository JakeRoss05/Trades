--!strict
-- VehicleController.client.luau
-- Client-owned GTA-style 4-wheel raycast suspension, steering, braking, handbrake drifting,
-- crash FX, physics door auto-slam, F-only exit (no jump-to-exit), and dark frosted iOS driving HUD.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapCatalog = require(Shared:WaitForChild("MapCatalog"))
local VehicleDamage = require(Shared:WaitForChild("VehicleDamage"))

local remotes = ReplicatedStorage:WaitForChild("Remotes")
local VehicleAction = remotes:WaitForChild("VehicleAction") :: RemoteEvent

--------------------------------------------------------------------------------
-- Driving tuning (matches VehicleService.server.luau wheel geometry)
--------------------------------------------------------------------------------

local WHEEL_RADIUS = 1.55
local SUSPENSION_REST = 2.55
local EQ_COMPRESSION = 0.55 -- equilibrium suspension compression at rest

local TOP_SPEED = 80 -- studs/s (~58 mph displayed)
local REVERSE_MAX = 26
local MAX_DRIVE_ACCEL = 58 -- peak pull-away acceleration (studs/s^2)
local FOOT_BRAKE_ACCEL = 92
local COAST_DECEL = 16
local HANDBRAKE_REAR_DECEL = 42

local STEER_LOW_SPEED = math.rad(34)
local STEER_HIGH_SPEED = math.rad(14)
local STEER_LERP_SPEED = 9

local FRONT_LATERAL_GRIP = 0.94
local REAR_LATERAL_GRIP = 0.96
local REAR_HANDBRAKE_GRIP = 0.20 -- lets rear kick out cleanly into counter-steerable GTA drifts
local LATERAL_GRIP_RATE = 30 -- planted anti-slip response (was 13): kills sideways sliding on roads & terrain slopes
local HILL_HOLD_MAX_SPEED = 4.5 -- studs/s
local HILL_HOLD_THROTTLE_DEADZONE = 0.05

local CRASH_DELTA_V = 18 -- sudden velocity drop (studs/s) to trigger sparks & camera shake
local STUDS_TO_MPH = 0.72

--------------------------------------------------------------------------------
-- Driving Audio Configuration (Official Roblox Creator Store ProSoundEffects)
-- Swap any ID below with your own Creator Store audio ID if desired.
--------------------------------------------------------------------------------
local SoundConfig = {
	EngineRumble = "rbxassetid://9112919555", -- Low-end looping engine idle / rumble
	EngineRev = "rbxassetid://9112919555", -- Higher-harmonic rev layer
	TireScreech = "rbxassetid://9120397552", -- Handbrake drift & hard cornering screech
	DoorSlam = "rbxassetid://9119630175", -- Driver's door latch / slam
	CrashImpact = "rbxassetid://9116772975", -- Collision metal thud
}

-- 5-speed automatic transmission upshift thresholds (studs/s)
local GEAR_MAX_SPEEDS = { 16, 30, 46, 63, 84 }

type WheelSpec = {
	name: string,
	offset: Vector3,
	isFront: boolean,
	isLeft: boolean,
	motor: Motor6D?,
	smoke: ParticleEmitter?,
}

local WHEEL_LAYOUT: { { name: string, offset: Vector3, isFront: boolean, isLeft: boolean } } = {
	{ name = "FL", offset = Vector3.new(-3.2, -0.2, -5.4), isFront = true, isLeft = true },
	{ name = "FR", offset = Vector3.new(3.2, -0.2, -5.4), isFront = true, isLeft = false },
	{ name = "RL", offset = Vector3.new(-3.2, -0.2, 5.4), isFront = false, isLeft = true },
	{ name = "RR", offset = Vector3.new(3.2, -0.2, 5.4), isFront = false, isLeft = false },
}

--------------------------------------------------------------------------------
-- State
--------------------------------------------------------------------------------

local activeVan: Model? = nil
local activeChassis: BasePart? = nil
local activeSeat: VehicleSeat? = nil
local activeDoor: BasePart? = nil
local activeDoorHinge: HingeConstraint? = nil
local activePassengerDoor: BasePart? = nil
local activePassengerDoorHinge: HingeConstraint? = nil
local passengerDoorOpenedLocalAt = 0
local prevPassengerDoorOpen = false
local activeWheels: { WheelSpec } = {}
local activeSparks: ParticleEmitter? = nil
local activeTailL: BasePart? = nil
local activeTailR: BasePart? = nil

local currentHumanoid: Humanoid? = nil
local steerAngle = 0
local wheelSpin = 0
local handbrakeHeld = false
local prevVel = Vector3.zero
local prevForwardSpeed = 0
local lastCrashAt = 0
local doorOpenedLocalAt = 0

-- Engine RPM & audio state
local currentGear = 1
local simulatedRpm = 0.14 -- normalized 0..1 (0.14 = idle ~850 RPM, 1.0 = redline ~6200 RPM)
local engineRumbleSound: Sound? = nil
local engineRevSound: Sound? = nil
local tireScreechSound: Sound? = nil
local doorSlamSound: Sound? = nil
local crashSound: Sound? = nil
local prevDoorOpen = false

local function makeSound(parent: Instance, name: string, soundId: string, looped: boolean, volume: number): Sound?
	local ok, s = pcall(function()
		local snd = Instance.new("Sound")
		snd.Name = name
		snd.SoundId = soundId
		snd.Looped = looped
		snd.Volume = volume
		snd.RollOffMinDistance = 12
		snd.RollOffMaxDistance = 140
		snd.Parent = parent
		return snd
	end)
	return if ok then s :: Sound else nil
end

local function destroyVehicleAudio()
	for _, s in ipairs({ engineRumbleSound, engineRevSound, tireScreechSound, doorSlamSound, crashSound }) do
		if s then
			pcall(function()
				s:Stop()
				s:Destroy()
			end)
		end
	end
	engineRumbleSound = nil
	engineRevSound = nil
	tireScreechSound = nil
	doorSlamSound = nil
	crashSound = nil
end

local function setupVehicleAudio(chassis: BasePart)
	destroyVehicleAudio()
	engineRumbleSound = makeSound(chassis, "TradesEngineRumble", SoundConfig.EngineRumble, true, 0.24)
	engineRevSound = makeSound(chassis, "TradesEngineRev", SoundConfig.EngineRev, true, 0.08)
	tireScreechSound = makeSound(chassis, "TradesTireScreech", SoundConfig.TireScreech, true, 0)
	doorSlamSound = makeSound(chassis, "TradesDoorSlam", SoundConfig.DoorSlam, false, 0.55)
	crashSound = makeSound(chassis, "TradesCrashImpact", SoundConfig.CrashImpact, false, 0.65)
	if engineRumbleSound then
		pcall(function()
			(engineRumbleSound :: Sound):Play()
		end)
	end
	if engineRevSound then
		pcall(function()
			(engineRevSound :: Sound):Play()
		end)
	end
	if tireScreechSound then
		pcall(function()
			(tireScreechSound :: Sound):Play()
		end)
	end
end

local HANDBRAKE_ACTION = "TradesHandbrakeNoJump"

--------------------------------------------------------------------------------
-- Minimalist dark frosted iOS Driving HUD (bottom-right)
--------------------------------------------------------------------------------

local gui = Instance.new("ScreenGui")
gui.Name = "TradesVehicleHud"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 10
gui.Parent = playerGui

local hud = Instance.new("Frame")
hud.Name = "DrivingPill"
hud.AnchorPoint = Vector2.new(1, 1)
hud.Position = UDim2.new(1, -16, 1, -16)
hud.Size = UDim2.fromOffset(224, 84)
hud.BackgroundColor3 = Color3.fromRGB(16, 18, 24)
hud.BackgroundTransparency = 0.32
hud.BorderSizePixel = 0
hud.Visible = false
hud.Parent = gui

local hudCorner = Instance.new("UICorner")
hudCorner.CornerRadius = UDim.new(0, 16)
hudCorner.Parent = hud

local hudStroke = Instance.new("UIStroke")
hudStroke.Color = Color3.fromRGB(255, 255, 255)
hudStroke.Transparency = 0.85
hudStroke.Thickness = 1
hudStroke.Parent = hud

-- Compact dark-frosted iOS Vehicle Status / Damage pill (above MPH HUD when damaged or at Repair Bay)
local damagePill = Instance.new("Frame")
damagePill.Name = "VehicleDamagePill"
damagePill.AnchorPoint = Vector2.new(1, 1)
damagePill.Position = UDim2.new(1, -16, 1, -108)
damagePill.Size = UDim2.fromOffset(224, 54)
damagePill.BackgroundColor3 = Color3.fromRGB(16, 18, 24)
damagePill.BackgroundTransparency = 0.30
damagePill.BorderSizePixel = 0
damagePill.Visible = false
damagePill.Parent = gui

local dmgCorner = Instance.new("UICorner")
dmgCorner.CornerRadius = UDim.new(0, 14)
dmgCorner.Parent = damagePill

local dmgStroke = Instance.new("UIStroke")
dmgStroke.Color = Color3.fromRGB(255, 255, 255)
dmgStroke.Transparency = 0.84
dmgStroke.Thickness = 1
dmgStroke.Parent = damagePill

local dmgTitle = Instance.new("TextLabel")
dmgTitle.Name = "Title"
dmgTitle.BackgroundTransparency = 1
dmgTitle.Position = UDim2.fromOffset(12, 7)
dmgTitle.Size = UDim2.new(1, -24, 0, 18)
dmgTitle.Font = Enum.Font.GothamBold
dmgTitle.TextSize = 11
dmgTitle.TextXAlignment = Enum.TextXAlignment.Left
dmgTitle.TextColor3 = Color3.fromRGB(244, 184, 58)
dmgTitle.Text = "ENGINE 100%  ·  £0"
dmgTitle.Parent = damagePill

local dmgSub = Instance.new("TextLabel")
dmgSub.Name = "Sub"
dmgSub.BackgroundTransparency = 1
dmgSub.Position = UDim2.fromOffset(12, 27)
dmgSub.Size = UDim2.new(1, -24, 0, 18)
dmgSub.Font = Enum.Font.GothamMedium
dmgSub.TextSize = 10
dmgSub.TextXAlignment = Enum.TextXAlignment.Left
dmgSub.TextColor3 = Color3.fromRGB(205, 212, 224)
dmgSub.TextTruncate = Enum.TextTruncate.AtEnd
dmgSub.Text = "[H] Repair at Trades Auto Bay"
dmgSub.Parent = damagePill


local speedLabel = Instance.new("TextLabel")
speedLabel.Name = "Speed"
speedLabel.Position = UDim2.fromOffset(16, 8)
speedLabel.Size = UDim2.fromOffset(78, 42)
speedLabel.BackgroundTransparency = 1
speedLabel.Font = Enum.Font.GothamBlack
speedLabel.TextSize = 36
speedLabel.TextColor3 = Color3.fromRGB(245, 247, 250)
speedLabel.TextXAlignment = Enum.TextXAlignment.Left
speedLabel.Text = "0"
speedLabel.Parent = hud

local mphUnit = Instance.new("TextLabel")
mphUnit.Name = "Unit"
mphUnit.Position = UDim2.fromOffset(92, 26)
mphUnit.Size = UDim2.fromOffset(36, 18)
mphUnit.BackgroundTransparency = 1
mphUnit.Font = Enum.Font.GothamBold
mphUnit.TextSize = 11
mphUnit.TextColor3 = Color3.fromRGB(180, 186, 198)
mphUnit.TextXAlignment = Enum.TextXAlignment.Left
mphUnit.Text = "MPH"
mphUnit.Parent = hud

local gearBadge = Instance.new("TextLabel")
gearBadge.Name = "Gear"
gearBadge.AnchorPoint = Vector2.new(1, 0)
gearBadge.Position = UDim2.new(1, -14, 0, 12)
gearBadge.Size = UDim2.fromOffset(30, 30)
gearBadge.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
gearBadge.BackgroundTransparency = 0.88
gearBadge.Font = Enum.Font.GothamBlack
gearBadge.TextSize = 15
gearBadge.TextColor3 = Color3.fromRGB(245, 247, 250)
gearBadge.Text = "P"
gearBadge.Parent = hud
local gearCorner = Instance.new("UICorner")
gearCorner.CornerRadius = UDim.new(0, 8)
gearCorner.Parent = gearBadge

local hbBadge = Instance.new("TextLabel")
hbBadge.Name = "Handbrake"
hbBadge.AnchorPoint = Vector2.new(1, 0)
hbBadge.Position = UDim2.new(1, -50, 0, 14)
hbBadge.Size = UDim2.fromOffset(32, 24)
hbBadge.BackgroundColor3 = Color3.fromRGB(245, 184, 46)
hbBadge.BackgroundTransparency = 0.12
hbBadge.Font = Enum.Font.GothamBlack
hbBadge.TextSize = 11
hbBadge.TextColor3 = Color3.fromRGB(18, 20, 26)
hbBadge.Text = "HB"
hbBadge.Visible = false
hbBadge.Parent = hud
local hbCorner = Instance.new("UICorner")
hbCorner.CornerRadius = UDim.new(0, 6)
hbCorner.Parent = hbBadge

local statusLine = Instance.new("TextLabel")
statusLine.Name = "Status"
statusLine.Position = UDim2.fromOffset(16, 56)
statusLine.Size = UDim2.new(1, -30, 0, 18)
statusLine.BackgroundTransparency = 1
statusLine.Font = Enum.Font.GothamMedium
statusLine.TextSize = 11
statusLine.TextColor3 = Color3.fromRGB(196, 202, 214)
statusLine.TextXAlignment = Enum.TextXAlignment.Left
statusLine.Text = "F Open Door · Space Handbrake"
statusLine.Parent = hud

--------------------------------------------------------------------------------
-- Seat enter / exit management (disables Jump-to-Exit completely!)
--------------------------------------------------------------------------------

local savedJumpPower: number? = nil
local savedJumpHeight: number? = nil
local hiddenTouchJumpBtn: GuiObject? = nil

local function setTouchJumpVisible(visible: boolean)
	if not visible then
		local touchGui = playerGui:FindFirstChild("TouchGui")
		local frame = touchGui and touchGui:FindFirstChild("TouchControlFrame")
		local jumpBtn = frame and frame:FindFirstChild("JumpButton")
		if jumpBtn and jumpBtn:IsA("GuiObject") then
			hiddenTouchJumpBtn = jumpBtn
			jumpBtn.Visible = false
		end
	elseif hiddenTouchJumpBtn then
		pcall(function()
			(hiddenTouchJumpBtn :: GuiObject).Visible = true
		end)
		hiddenTouchJumpBtn = nil
	end
end

--------------------------------------------------------------------------------
-- HUD-FIX: driving-state attributes + hide Driving HUD under modal / full-screen UI
--------------------------------------------------------------------------------
local drivingActive = false
local damagePillWanted = false

local MODAL_ATTRS = {
	"TradesIntroOpen",
	"MapOpen", "TradesMapOpen",
	"PhoneOpen", "TradesPhoneOpen",
	"RepairModalOpen", "TradesRepairModalOpen",
}

local function modalUiOpen(): boolean
	for _, attr in ipairs(MODAL_ATTRS) do
		if player:GetAttribute(attr) == true then
			return true
		end
	end
	return false
end

local function refreshDrivingHud()
	local show = drivingActive and not modalUiOpen()
	hud.Visible = show
	damagePill.Visible = show and damagePillWanted
	player:SetAttribute("TradesDriving", drivingActive)
	player:SetAttribute("TradesDamagePillVisible", damagePill.Visible)
end

for _, attr in ipairs(MODAL_ATTRS) do
	player:GetAttributeChangedSignal(attr):Connect(refreshDrivingHud)
end
player:SetAttribute("TradesDriving", false)
player:SetAttribute("TradesDamagePillVisible", false)

local function unbindDriving()
	ContextActionService:UnbindAction(HANDBRAKE_ACTION)
	handbrakeHeld = false
	if currentHumanoid then
		currentHumanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, true)
		if savedJumpPower ~= nil then
			currentHumanoid.JumpPower = savedJumpPower
		end
		if savedJumpHeight ~= nil then
			currentHumanoid.JumpHeight = savedJumpHeight
		end
	end
	savedJumpPower = nil
	savedJumpHeight = nil
	setTouchJumpVisible(true)
	destroyVehicleAudio()
	for _, w in ipairs(activeWheels) do
		if w.smoke then
			w.smoke.Enabled = false
		end
	end
	if activeTailL then
		activeTailL.Color = Color3.fromRGB(160, 24, 24)
	end
	if activeTailR then
		activeTailR.Color = Color3.fromRGB(160, 24, 24)
	end
	activeVan = nil
	activeChassis = nil
	activeSeat = nil
	activeDoor = nil
	activeDoorHinge = nil
	activePassengerDoor = nil
	activePassengerDoorHinge = nil
	activeSparks = nil
	activeTailL = nil
	activeTailR = nil
	table.clear(activeWheels)
	drivingActive = false
	damagePillWanted = false
	refreshDrivingHud()
	player:SetAttribute("EngineRpm", 0)
end

local function bindDriving(van: Model, seat: VehicleSeat, hum: Humanoid)
	unbindDriving()
	local chassis = van.PrimaryPart :: BasePart?
	if not chassis then
		return
	end

	activeVan = van
	activeChassis = chassis
	activeSeat = seat
	activeDoor = van:FindFirstChild("DriverDoor") :: BasePart?
	activeDoorHinge = chassis:FindFirstChild("DoorHinge") :: HingeConstraint?
	activePassengerDoor = van:FindFirstChild("PassengerDoor") :: BasePart?
	activePassengerDoorHinge = chassis:FindFirstChild("PassengerDoorHinge") :: HingeConstraint?
	passengerDoorOpenedLocalAt = os.clock()
	prevPassengerDoorOpen = van:GetAttribute("PassengerDoorOpen") == true
	activeTailL = van:FindFirstChild("TaillightL") :: BasePart?
	activeTailR = van:FindFirstChild("TaillightR") :: BasePart?
	local impAtt = chassis:FindFirstChild("ImpactAttachment")
	activeSparks = if impAtt then impAtt:FindFirstChild("ImpactSparks") :: ParticleEmitter? else nil

	table.clear(activeWheels)
	for _, layout in ipairs(WHEEL_LAYOUT) do
		local motor = chassis:FindFirstChild("Motor_" .. layout.name) :: Motor6D?
		local wheelPart = van:FindFirstChild("Wheel_" .. layout.name) :: BasePart?
		local smoke = if wheelPart then wheelPart:FindFirstChild("TireSmoke") :: ParticleEmitter? else nil
		table.insert(activeWheels, {
			name = layout.name,
			offset = layout.offset,
			isFront = layout.isFront,
			isLeft = layout.isLeft,
			motor = motor,
			smoke = smoke,
		})
	end

	steerAngle = 0
	prevVel = chassis.AssemblyLinearVelocity
	prevForwardSpeed = prevVel:Dot(chassis.CFrame.LookVector)
	doorOpenedLocalAt = os.clock()

	-- Completely disable Jump-to-Exit at the Humanoid level while seated in the van!
	savedJumpPower = hum.JumpPower
	savedJumpHeight = hum.JumpHeight
	hum.JumpPower = 0
	hum.JumpHeight = 0
	hum.Jump = false
	hum:SetStateEnabled(Enum.HumanoidStateType.Jumping, false)
	setTouchJumpVisible(false)

	-- Capture Space & ButtonA at priority 10000 for Handbrake, sinking ALL input states so ControlModule never sees Space!
	ContextActionService:BindActionAtPriority(HANDBRAKE_ACTION, function(_name: string, state: Enum.UserInputState)
		if player:GetAttribute("MapOpen") == true then
			handbrakeHeld = false
			return Enum.ContextActionResult.Pass
		end
		if state == Enum.UserInputState.Begin then
			handbrakeHeld = true
		elseif state == Enum.UserInputState.End or state == Enum.UserInputState.Cancel then
			handbrakeHeld = false
		end
		return Enum.ContextActionResult.Sink
	end, false, 10000, Enum.KeyCode.Space, Enum.KeyCode.ButtonA)

	currentGear = 1
	simulatedRpm = 0.14
	prevDoorOpen = van:GetAttribute("DoorOpen") == true
	setupVehicleAudio(chassis)
	drivingActive = true
	refreshDrivingHud()
end

local function watchCharacter(char: Model)
	unbindDriving()
	local hum = char:WaitForChild("Humanoid", 10) :: Humanoid?
	if not hum then
		return
	end
	currentHumanoid = hum

	local function onSeatChanged()
		local seat = hum.SeatPart
		if seat and seat:IsA("VehicleSeat") then
			local van = seat:FindFirstAncestorOfClass("Model")
			if van and van:GetAttribute("IsTradesVehicle") == true then
				bindDriving(van, seat, hum)
				return
			end
		end
		if activeVan ~= nil then
			unbindDriving()
		end
	end

	hum:GetPropertyChangedSignal("SeatPart"):Connect(onSeatChanged)
	onSeatChanged()
end

if player.Character then
	task.spawn(watchCharacter, player.Character)
end
player.CharacterAdded:Connect(watchCharacter)
player.CharacterRemoving:Connect(unbindDriving)

--------------------------------------------------------------------------------
-- Keybinds while seated: F (Open Door / Exit), G (Close Door), R (Flip)
--------------------------------------------------------------------------------

UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
	if processed then
		return
	end
	if player:GetAttribute("MapOpen") == true or UserInputService:GetFocusedTextBox() ~= nil then
		return
	end

	-- Allow [G] outside any player's Trade Van to close an open door (multiplayer-safe)
	if not activeVan then
		if input.KeyCode == Enum.KeyCode.G then
			local char = player.Character
			local hrp = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
			if hrp then
				local bestVan: Model? = nil
				local bestDist = 14
				for _, child in ipairs(Workspace:GetChildren()) do
					if child:IsA("Model") and child:GetAttribute("IsTradesVehicle") == true and child.PrimaryPart then
						if child:GetAttribute("DoorOpen") == true or child:GetAttribute("PassengerDoorOpen") == true then
							local d = (hrp.Position - child.PrimaryPart.Position).Magnitude
							if d <= bestDist then
								bestDist = d
								bestVan = child
							end
						end
					end
				end
				if bestVan then
					VehicleAction:FireServer(bestVan, "CloseDoor")
				end
			end
		end
		return
	end

	local van = activeVan :: Model
	if input.KeyCode == Enum.KeyCode.F then
		if van:GetAttribute("DoorOpen") == true then
			unbindDriving()
			VehicleAction:FireServer(van, "Exit")
		else
			doorOpenedLocalAt = os.clock()
			VehicleAction:FireServer(van, "OpenDoor")
		end
	elseif input.KeyCode == Enum.KeyCode.G then
		if van:GetAttribute("DoorOpen") == true or van:GetAttribute("PassengerDoorOpen") == true then
			VehicleAction:FireServer(van, "CloseDoor")
		end
	elseif input.KeyCode == Enum.KeyCode.H then
		VehicleAction:FireServer(van, "RepairVehicle")
	elseif input.KeyCode == Enum.KeyCode.R then
		VehicleAction:FireServer(van, "Flip")
	end
end)

-- RenderStepped continuous Jump suppression so Space/ButtonA can NEVER break SeatWeld
RunService.RenderStepped:Connect(function()
	if activeVan and currentHumanoid then
		currentHumanoid.Jump = false
		if currentHumanoid:GetState() == Enum.HumanoidStateType.Jumping then
			currentHumanoid:ChangeState(Enum.HumanoidStateType.Seated)
		end
	end
end)

-- Receive crisp outward door kick from server when player is the network owner
VehicleAction.OnClientEvent:Connect(function(vanModel: unknown, action: unknown)
	if vanModel == activeVan and action == "DoorKick" and activeDoor and activeChassis then
		doorOpenedLocalAt = os.clock()
		local kickAxis = -activeChassis.CFrame.UpVector
		activeDoor:ApplyAngularImpulse(kickAxis * (activeDoor.AssemblyMass * 14))
	elseif vanModel == activeVan and action == "PassengerDoorKick" and activePassengerDoor and activeChassis then
		passengerDoorOpenedLocalAt = os.clock()
		local kickAxis = activeChassis.CFrame.UpVector
		activePassengerDoor:ApplyAngularImpulse(kickAxis * (activePassengerDoor.AssemblyMass * 14))
	end
end)

--------------------------------------------------------------------------------
-- 4-Wheel Raycast Suspension, Tire Grip, Handbrake Drifting, Door Slam & Crash FX
--------------------------------------------------------------------------------

local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.IgnoreWater = true

RunService.Heartbeat:Connect(function(rawDt: number)
	-- Polling fallback so sitting in the van can NEVER be missed
	if not activeVan and currentHumanoid and currentHumanoid.SeatPart then
		local s = currentHumanoid.SeatPart
		if s:IsA("VehicleSeat") then
			local m = s:FindFirstAncestorOfClass("Model")
			if m and m:GetAttribute("IsTradesVehicle") == true then
				bindDriving(m, s, currentHumanoid)
			end
		end
	end

	local van = activeVan
	local chassis = activeChassis
	local seat = activeSeat
	if not van or not chassis or not seat or not van.Parent then
		return
	end

	-- Continuous Heartbeat Jump suppression
	if currentHumanoid then
		currentHumanoid.Jump = false
		if currentHumanoid:GetState() == Enum.HumanoidStateType.Jumping then
			currentHumanoid:ChangeState(Enum.HumanoidStateType.Seated)
		end
	end

	local dt = math.min(rawDt, 1 / 30)
	local mapOpen = player:GetAttribute("MapOpen") == true
	local typing = UserInputService:GetFocusedTextBox() ~= nil
	local controlsActive = (not mapOpen) and (not typing)

	local throttle = 0
	local steerInput = 0
	if controlsActive then
		if UserInputService:IsKeyDown(Enum.KeyCode.W) or UserInputService:IsKeyDown(Enum.KeyCode.Up) then
			throttle += 1
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.S) or UserInputService:IsKeyDown(Enum.KeyCode.Down) then
			throttle -= 1
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.A) or UserInputService:IsKeyDown(Enum.KeyCode.Left) then
			steerInput += 1 -- +1 turns left (+yaw around +Y)
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.D) or UserInputService:IsKeyDown(Enum.KeyCode.Right) then
			steerInput -= 1 -- -1 turns right (-yaw around +Y)
		end
	end

	local hb = controlsActive and handbrakeHeld
	local cf = chassis.CFrame
	local up = cf.UpVector
	local fwd = cf.LookVector
	local vel = chassis.AssemblyLinearVelocity
	local forwardSpeed = vel:Dot(fwd)
	local absSpeed = math.abs(forwardSpeed)

	-- Live 6-zone vehicle damage performance penalties (engine stall, tire pull/wobble, limp mode)
	local dmgState = VehicleDamage.ReadAttributes(van)
	local perf = VehicleDamage.GetPerformanceMultipliers(dmgState)
	if perf.engineDead then
		throttle = 0
	else
		throttle *= perf.accelMult
	end
	if perf.steerPull ~= 0 or perf.wobble > 0 then
		local wobbleTerm = if absSpeed > 6 then math.sin(os.clock() * 14) * perf.wobble else 0
		steerInput = math.clamp(steerInput - perf.steerPull - wobbleTerm, -1, 1)
	end

	-- Speed-sensitive front wheel steering angle (tight at low speed, calm at high speed)
	local speedT = math.clamp(absSpeed / TOP_SPEED, 0, 1)
	local maxSteer = STEER_LOW_SPEED + (STEER_HIGH_SPEED - STEER_LOW_SPEED) * speedT
	local targetSteer = steerInput * maxSteer
	steerAngle += (targetSteer - steerAngle) * (1 - math.exp(-STEER_LERP_SPEED * dt))

	-- Accumulate visual wheel spin
	wheelSpin += (forwardSpeed / WHEEL_RADIUS) * dt

	-- Suspension & tire physics
	local mass = chassis.AssemblyMass
	local gravity = Workspace.Gravity
	local k = (mass * gravity / 4) / EQ_COMPRESSION
	local cCrit = 2 * math.sqrt(k * (mass / 4))
	local c = 0.56 * cCrit
	local antiRollK = k * 0.22

	local filter: { Instance } = { van }
	if player.Character then
		table.insert(filter, player.Character)
	end
	rayParams.FilterDescendantsInstances = filter

	local compressions: { number } = { 0, 0, 0, 0 }
	local hitPositions: { Vector3? } = { nil, nil, nil, nil }
	local springForces: { number } = { 0, 0, 0, 0 }
	local groundedCount = 0
	local groundNormalSum = Vector3.zero

	-- Pass 1: raycast all 4 wheels & compute spring-damper forces
	for i, w in ipairs(activeWheels) do
		local worldOrigin = cf:PointToWorldSpace(w.offset)
		local hit = Workspace:Raycast(worldOrigin, -up * SUSPENSION_REST, rayParams)
		if hit then
			groundedCount += 1
			groundNormalSum += hit.Normal
			local comp = math.clamp(SUSPENSION_REST - hit.Distance, 0, SUSPENSION_REST - 0.5)
			compressions[i] = comp
			hitPositions[i] = hit.Position

			local pointVel = chassis:GetVelocityAtPosition(worldOrigin)
			local upVel = pointVel:Dot(up)
			local springF = math.max(0, comp * k - upVel * c)
			springForces[i] = springF

			if w.motor then
				local travelY = -(hit.Distance - WHEEL_RADIUS)
				local steerRot = if w.isFront then CFrame.Angles(0, steerAngle, 0) else CFrame.identity
				w.motor.C0 = CFrame.new(w.offset + Vector3.new(0, travelY, 0)) * steerRot * CFrame.Angles(-wheelSpin, 0, 0)
			end
		else
			if w.motor then
				local steerRot = if w.isFront then CFrame.Angles(0, steerAngle, 0) else CFrame.identity
				w.motor.C0 = CFrame.new(w.offset + Vector3.new(0, -(SUSPENSION_REST - WHEEL_RADIUS), 0)) * steerRot * CFrame.Angles(-wheelSpin, 0, 0)
			end
		end
	end

	-- Anti-roll bar across Front (1-2) and Rear (3-4) axles to keep body roll sporty & stable
	local frontRoll = (compressions[1] - compressions[2]) * antiRollK
	local rearRoll = (compressions[3] - compressions[4]) * antiRollK

	local footBraking = (throttle < 0 and forwardSpeed > 2) or (throttle > 0 and forwardSpeed < -2)
	local brakingLightsOn = footBraking or hb

	-- Pass 2: apply vertical suspension + lateral tire grip + longitudinal drive/brake impulses
	for i, w in ipairs(activeWheels) do
		local hitPos = hitPositions[i]
		if hitPos then
			local worldOrigin = cf:PointToWorldSpace(w.offset)
			local rollAdjust = 0
			if i == 1 then
				rollAdjust = frontRoll
			elseif i == 2 then
				rollAdjust = -frontRoll
			elseif i == 3 then
				rollAdjust = rearRoll
			elseif i == 4 then
				rollAdjust = -rearRoll
			end
			local totalUpF = math.max(0, springForces[i] + rollAdjust)
			chassis:ApplyImpulseAtPosition(up * (totalUpF * dt), worldOrigin)

			-- Wheel basis (front wheels rotated by steerAngle around chassis up)
			local wheelCF = if w.isFront then cf * CFrame.Angles(0, steerAngle, 0) else cf
			local wFwd = wheelCF.LookVector
			local wRight = wheelCF.RightVector

			-- Apply lateral & longitudinal tire forces near roll-centre height for authentic body roll & squat/dive
			local forcePos = hitPos + up * 0.65
			local pointVel = chassis:GetVelocityAtPosition(forcePos)
			local vLat = pointVel:Dot(wRight)
			local vLong = pointVel:Dot(wFwd)

			-- Lateral tire friction
			local latGrip = if w.isFront then FRONT_LATERAL_GRIP elseif hb then REAR_HANDBRAKE_GRIP else REAR_LATERAL_GRIP
			local latCancel = math.min(1, latGrip * LATERAL_GRIP_RATE * dt)
			local latImpulse = -vLat * (mass / 4) * latCancel
			chassis:ApplyImpulseAtPosition(wRight * latImpulse, forcePos)

			-- Longitudinal drive, progressive foot brake, reverse, handbrake & coasting
			local wheelAccel = 0
			if hb and not w.isFront then
				-- Handbrake locks rear drive & adds rear drag
				if math.abs(vLong) > 0.4 then
					wheelAccel = -math.sign(vLong) * HANDBRAKE_REAR_DECEL
				end
			elseif throttle > 0 then
				if forwardSpeed < -2 then
					wheelAccel = FOOT_BRAKE_ACCEL
				elseif forwardSpeed < TOP_SPEED * perf.speedMult then
					local effTop = math.max(12, TOP_SPEED * perf.speedMult)
					local ratio = math.clamp(forwardSpeed / effTop, 0, 1)
					local torqueCurve = 1 - (ratio ^ 1.55)
					-- Rear-biased AWD (60% rear, 40% front) for punchy GTA feel
					local bias = if w.isFront then 0.8 else 1.2
					wheelAccel = MAX_DRIVE_ACCEL * torqueCurve * bias
				end
			elseif throttle < 0 then
				if forwardSpeed > 2 then
					wheelAccel = -FOOT_BRAKE_ACCEL
				elseif forwardSpeed > -REVERSE_MAX then
					local ratio = math.clamp(-forwardSpeed / REVERSE_MAX, 0, 1)
					wheelAccel = -MAX_DRIVE_ACCEL * 0.62 * (1 - ratio)
				end
			else
				-- Natural engine braking & rolling resistance
				if math.abs(vLong) > 0.35 then
					wheelAccel = -math.sign(vLong) * COAST_DECEL
				else
					-- Stop micro-creep when parked
					chassis:ApplyImpulseAtPosition(wFwd * (-vLong * (mass / 4) * math.min(1, 10 * dt)), forcePos)
				end
			end

			if wheelAccel ~= 0 then
				local longImpulse = wheelAccel * (mass / 4) * dt
				chassis:ApplyImpulseAtPosition(wFwd * longImpulse, forcePos)
			end

			-- Rear tire smoke when handbrake drifting or sliding hard sideways
			if w.smoke then
				local sliding = (hb and absSpeed > 12) or (math.abs(vLat) > 14 and absSpeed > 16)
				w.smoke.Enabled = sliding
			end
		elseif w.smoke then
			w.smoke.Enabled = false
		end
	end

	-- Automatic Hill-Hold / Auto-Handbrake: grounded, no throttle, nearly stopped.
	-- Cancels the full tangential gravity component along the slope (lateral + longitudinal)
	-- and strongly damps any remaining creep so the van stays firmly planted on hills.
	-- Releases instantly as soon as W or S is pressed.
	local hillHold = groundedCount >= 2
		and math.abs(throttle) < HILL_HOLD_THROTTLE_DEADZONE
		and vel.Magnitude < HILL_HOLD_MAX_SPEED
	if hillHold then
		local n = if groundNormalSum.Magnitude > 0.001 then groundNormalSum.Unit else up
		if n.Y < 0 then
			n = -n
		end
		local gVec = Vector3.new(0, -gravity, 0)
		local gTangent = gVec - n * gVec:Dot(n) -- down-slope pull (includes sideways slope component)
		local vTangent = vel - n * vel:Dot(n)
		-- Counter slope gravity + cancel tangential creep within this step (never reverses it)
		local holdAccel = -gTangent - vTangent * math.min(1 / dt, 24)
		chassis:ApplyImpulse(holdAccel * mass * dt)
		local angVel = chassis.AssemblyAngularVelocity
		chassis.AssemblyAngularVelocity = angVel * math.max(0, 1 - 14 * dt)
	end
	van:SetAttribute("HillHoldActive", hillHold)

	-- Brake lights flare bright neon red when braking or handbraking
	local tailColour = if brakingLightsOn then Color3.fromRGB(255, 42, 42) else Color3.fromRGB(160, 24, 24)
	if activeTailL then
		activeTailL.Color = tailColour
	end
	if activeTailR then
		activeTailR.Color = tailColour
	end

	-- Identical physics door auto-slam & latch on BOTH driver (left) and passenger (right) doors!
	local forwardAccel = (forwardSpeed - prevForwardSpeed) / math.max(dt, 1 / 120)
	local yawRate = chassis.AssemblyAngularVelocity:Dot(up)
	local doorOpen = van:GetAttribute("DoorOpen") == true
	if doorOpen and activeDoor and activeDoorHinge then
		local closeDrive = math.max(0, forwardAccel * 0.35) + math.max(0, (forwardSpeed - 6) * 0.35) + math.max(0, -yawRate * 10)
		if closeDrive > 0.6 then
			activeDoor:ApplyAngularImpulse(up * (activeDoor.AssemblyMass * closeDrive * dt * 2.2))
		end
		if (os.clock() - doorOpenedLocalAt) >= 0.45 and activeDoorHinge.CurrentAngle <= 5 then
			activeDoorHinge.ActuatorType = Enum.ActuatorType.Servo
			activeDoorHinge.TargetAngle = 0
			VehicleAction:FireServer(van, "CloseDoor")
		end
	end
	local passDoorOpen = van:GetAttribute("PassengerDoorOpen") == true
	if passDoorOpen and activePassengerDoor and activePassengerDoorHinge then
		-- Mirror: accelerating forward, driving wind, or cornering left (+yawRate) swings the right door shut!
		local closePass = math.max(0, forwardAccel * 0.35) + math.max(0, (forwardSpeed - 6) * 0.35) + math.max(0, yawRate * 10)
		if closePass > 0.6 then
			activePassengerDoor:ApplyAngularImpulse(-up * (activePassengerDoor.AssemblyMass * closePass * dt * 2.2))
		end
		if (os.clock() - passengerDoorOpenedLocalAt) >= 0.45 and activePassengerDoorHinge.CurrentAngle <= 5 then
			activePassengerDoorHinge.ActuatorType = Enum.ActuatorType.Servo
			activePassengerDoorHinge.TargetAngle = 0
			VehicleAction:FireServer(van, "ClosePassengerDoor")
		end
	end
	if passDoorOpen ~= prevPassengerDoorOpen then
		prevPassengerDoorOpen = passDoorOpen
		if doorSlamSound then
			pcall(function()
				local ds = doorSlamSound :: Sound
				ds.Volume = if passDoorOpen then 0.28 else 0.62
				ds.PlaybackSpeed = if passDoorOpen then 1.35 else 0.95
				ds:Play()
			end)
		end
	end

	local function pedestrianNearVan(chassis: BasePart): boolean
	local folder = Workspace:FindFirstChild("TradesPedestrians")
	if not folder then
		return false
	end
	for _, m in ipairs(folder:GetChildren()) do
		local t = m:FindFirstChild("Torso")
		if t and t:IsA("BasePart") then
			local lp = chassis.CFrame:PointToObjectSpace(t.Position)
			if math.abs(lp.X) <= 7.5 and math.abs(lp.Z) <= 12.5 and math.abs(lp.Y) <= 7 then
				return true
			end
		end
	end
	return false
end

-- Crash impact detection: camera shake + sparks burst
	local deltaV = (vel - prevVel).Magnitude
	if deltaV > CRASH_DELTA_V and (os.clock() - lastCrashAt) > 0.25 then
		lastCrashAt = os.clock()
		local shake = math.clamp((deltaV - CRASH_DELTA_V) / 35, 0.25, 1.3)
		player:SetAttribute("CameraShake", shake)
		if activeSparks then
			activeSparks:Emit(math.floor(14 + shake * 16))
		end
		if crashSound then
			pcall(function()
				local cs = crashSound :: Sound
				cs.Volume = math.clamp(0.35 + shake * 0.45, 0.3, 0.95)
				cs.PlaybackSpeed = 0.88 + math.random() * 0.24
				cs:Play()
			end)
		end
		-- Send directional local-space impact to server for 6-zone damage & visual deconstruction
		local impactVec = prevVel - vel
		local localDir = chassis.CFrame:VectorToObjectSpace(impactVec)
		local localHit = Vector3.new(0, 0, -8.2)
		if localDir.Magnitude > 0.1 then
			local u = localDir.Unit
			localHit = Vector3.new(u.X * 3.6, u.Y * 1.5, u.Z * 8.4)
		end
		-- Pedestrian impacts never damage the van (server re-checks too)
		if not pedestrianNearVan(chassis) then
			VehicleAction:FireServer(van, "ReportImpact", localHit, deltaV)
		end
	end

	prevVel = vel
	prevForwardSpeed = forwardSpeed

	-- Door open/slam audio cue
	if doorOpen ~= prevDoorOpen then
		prevDoorOpen = doorOpen
		if doorSlamSound then
			pcall(function()
				local ds = doorSlamSound :: Sound
				ds.Volume = if doorOpen then 0.28 else 0.62
				ds.PlaybackSpeed = if doorOpen then 1.35 else 0.95
				ds:Play()
			end)
		end
	end

	-- 5-speed automatic transmission & RPM-scaled engine audio
	local targetGear = 1
	for g = 1, #GEAR_MAX_SPEEDS do
		if absSpeed <= GEAR_MAX_SPEEDS[g] then
			targetGear = g
			break
		end
		targetGear = g
	end
	-- Small hysteresis so gears don't hunt rapidly on hills/bumps
	if targetGear > currentGear then
		currentGear = targetGear
	elseif targetGear < currentGear and absSpeed < (GEAR_MAX_SPEEDS[targetGear] - 2.5) then
		currentGear = targetGear
	end

	local gearMin = if currentGear == 1 then 0 else GEAR_MAX_SPEEDS[currentGear - 1] * 0.72
	local gearMax = GEAR_MAX_SPEEDS[currentGear]
	local gearRatio = math.clamp((absSpeed - gearMin) / math.max(1, gearMax - gearMin), 0, 1)
	local revLoad = if throttle ~= 0 then 0.14 else 0
	local targetRpm = math.clamp(0.14 + gearRatio * 0.78 + revLoad, 0.12, 1.0)
	local rpmRate = if targetRpm > simulatedRpm then 7.5 else 4.8
	simulatedRpm += (targetRpm - simulatedRpm) * (1 - math.exp(-rpmRate * dt))
	-- Shared with MusicController so the score can duck under a hard-revving engine.
	player:SetAttribute("EngineRpm", simulatedRpm)

	local mapMuffle = (if mapOpen then 0.35 else 1.0) * (if perf.engineDead then 0.0 else 1.0)
	if engineRumbleSound then
		local s = engineRumbleSound :: Sound
		s.PlaybackSpeed = 0.72 + simulatedRpm * 0.95
		s.Volume = (0.18 + simulatedRpm * 0.28 + (if throttle ~= 0 then 0.08 else 0)) * mapMuffle
	end
	if engineRevSound then
		local s = engineRevSound :: Sound
		s.PlaybackSpeed = 1.25 + simulatedRpm * 1.45
		s.Volume = (0.04 + (simulatedRpm * simulatedRpm) * 0.24) * mapMuffle
	end

	-- Tire screech audio scaled by rear lateral slip / handbrake drift
	if tireScreechSound then
		local latSpeed = math.abs(vel:Dot(cf.RightVector))
		local slipIntensity = 0
		if groundedCount >= 2 and absSpeed > 10 then
			if hb then
				slipIntensity = math.clamp((absSpeed - 10) / 30, 0.2, 1.0)
			elseif latSpeed > 11 then
				slipIntensity = math.clamp((latSpeed - 11) / 22, 0, 0.9)
			end
		end
		local ts = tireScreechSound :: Sound
		local targetVol = slipIntensity * 0.42 * mapMuffle
		ts.Volume += (targetVol - ts.Volume) * (1 - math.exp(-10 * dt))
		ts.PlaybackSpeed = 0.88 + slipIntensity * 0.32
	end

	-- Update compact dark-frosted iOS Vehicle Status / Damage pill
	local repairCost = (van:GetAttribute("RepairCost") :: number?) or 0
	local atRepairBay = false
	for _, bay in ipairs(MapCatalog.GetRepairBays()) do
		if MapCatalog.FlatDistance(chassis.Position, bay.position) < 40 then
			atRepairBay = true
			break
		end
	end
	if repairCost > 0 or atRepairBay or perf.engineDead then
		damagePillWanted = true
		local blownList: { string } = {}
		if dmgState.TireFL <= 0 then table.insert(blownList, "FL") end
		if dmgState.TireFR <= 0 then table.insert(blownList, "FR") end
		if dmgState.TireRL <= 0 then table.insert(blownList, "RL") end
		if dmgState.TireRR <= 0 then table.insert(blownList, "RR") end
		if perf.engineDead then
			dmgTitle.TextColor3 = Color3.fromRGB(246, 86, 86)
			dmgTitle.Text = string.format("ENGINE DEAD  ·  £%d", repairCost)
			dmgSub.Text = "Press [H] for Roadside / Bay Repair"
		elseif #blownList > 0 then
			dmgTitle.TextColor3 = Color3.fromRGB(248, 152, 54)
			dmgTitle.Text = string.format("ENG %d%% · BLOWN %s · £%d", math.floor(dmgState.FrontEngine), table.concat(blownList, "/"), repairCost)
			dmgSub.Text = if atRepairBay then "In Repair Bay — Press [H] to Fix" else "[H] Repair or Drive to Repair Bay"
		elseif repairCost > 0 then
			dmgTitle.TextColor3 = Color3.fromRGB(244, 198, 72)
			dmgTitle.Text = string.format("ENGINE %d%%  ·  REPAIR £%d", math.floor(dmgState.FrontEngine), repairCost)
			dmgSub.Text = if atRepairBay then "In Repair Bay — Press [H] to Fix" else "[H] Repair or Visit Trades Auto Bay"
		else
			dmgTitle.TextColor3 = Color3.fromRGB(86, 224, 186)
			dmgTitle.Text = "TRADES AUTO REPAIR BAY"
			dmgSub.Text = "All systems 100% — no repairs needed"
		end
	else
		damagePillWanted = false
	end
	refreshDrivingHud()

	-- Update dark frosted iOS Driving HUD (live MPH + 5-speed gear D1-D5 / R / P)
	local mph = math.floor(absSpeed * STUDS_TO_MPH + 0.5)
	speedLabel.Text = tostring(mph)
	if absSpeed < 1.5 and throttle == 0 then
		gearBadge.Text = "P"
	elseif forwardSpeed < -1.2 then
		gearBadge.Text = "R"
	else
		gearBadge.Text = tostring(currentGear)
	end
	hbBadge.Visible = hb
	if doorOpen then
		statusLine.Text = "F Exit Van · G Close Door"
	else
		statusLine.Text = "F Open Door to Exit · Space HB"
	end
end)

print("[Trades] VehicleController ready. [W/A/S/D] drive · [Space] handbrake drift · [F] open door / exit · [R] flip.")
