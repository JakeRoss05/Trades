--!strict
-- CameraController.client.luau
-- GTA-style locked-mouse camera & on-foot sprinting for Trades.
--  * Mouse is locked to the centre of the screen; moving the mouse looks around (no right-click drag).
--  * [V] cycles four views: Third-Person Close -> Third-Person Medium -> Third-Person Far -> First-Person.
--  * [Left Shift] sprints on foot (16 -> 26 studs/s) with a smooth GTA-style FOV boost (70° -> 77°).
--  * Smoothly follows vehicles with speed look-ahead, crash impact shake, and true 1st-person cab view.
--  * Frees the cursor while the [M] map is open, the Roblox menu is open, a text box is focused,
--    or Left Alt is held, and while the Trades welcome window is open.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local ContextActionService = game:GetService("ContextActionService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

--------------------------------------------------------------------------------
-- Tuning
--------------------------------------------------------------------------------

type CameraMode = {
	name: string,
	distance: number,
	shoulder: number,
	height: number,
	firstPerson: boolean,
}

local MODES: { CameraMode } = {
	{ name = "Third-Person Close", distance = 6.5, shoulder = 1.35, height = 1.6, firstPerson = false },
	{ name = "Third-Person Medium", distance = 11.5, shoulder = 1.1, height = 2.0, firstPerson = false },
	{ name = "Third-Person Far", distance = 18, shoulder = 0.6, height = 2.4, firstPerson = false },
	{ name = "First-Person", distance = 0, shoulder = 0, height = 1.55, firstPerson = true },
}
local DEFAULT_MODE = 2

local SENSITIVITY = 0.0042 -- radians per pixel of mouse movement
local MIN_PITCH = math.rad(-70)
local MAX_PITCH = math.rad(75)
local MODE_LERP_SPEED = 9 -- higher = snappier transitions between views
local COLLISION_PULL_SPEED = 30 -- how quickly the camera pulls in when blocked
local COLLISION_PADDING = 0.35
local FIRST_PERSON_EYE_HEIGHT = 1.55
local TOAST_SECONDS = 1.8

-- On-foot sprint & FOV
local WALK_SPEED = 16
local SPRINT_SPEED = 26
local SPEED_LERP_RATE = 12
local BASE_FOV = 70
local SPRINT_FOV = 77
local DRIVE_MAX_FOV = 84 -- was 76; Rockstar-style speed FOV at top speed
local FOV_LERP_RATE = 8

--------------------------------------------------------------------------------
-- State
--------------------------------------------------------------------------------

local modeIndex = DEFAULT_MODE
local yaw = 0
local pitch = math.rad(-8)
local altHeld = false

-- MOD-26 mouse-look fallback state (see readLookDelta below).
local pendingMoveDelta = Vector2.zero -- summed InputChanged MouseMovement deltas since the last frame
local lastMouseLocation: Vector2? = nil -- previous GetMouseLocation() sample
local LOOK_SPIKE_PIXELS = 300 -- ignore single-frame jumps bigger than this (cursor re-centring / window refocus)

local currentDistance = MODES[DEFAULT_MODE].distance
local currentShoulder = MODES[DEFAULT_MODE].shoulder
local currentHeight = MODES[DEFAULT_MODE].height
local currentFov = BASE_FOV
local currentLookAhead = Vector3.zero

-- Rockstar / GTA V behind-the-wheel sense of speed (camera only; vehicle physics untouched)
local SOS_FOV_START = 15 -- studs/s where the speed FOV starts widening
local SOS_FOV_FULL = 80 -- studs/s (~top speed) where it reaches DRIVE_MAX_FOV
local SOS_SURGE_ACCEL = 12 -- studs/s^2 forward accel before the FOV surge kicks in
local SOS_SURGE_MIN = 2.5
local SOS_SURGE_MAX = 3.5
local SOS_LAG_3P_BACK = 1.4 -- studs the chase cam falls behind under hard throttle
local SOS_LAG_3P_FWD = 0.5 -- studs the chase cam catches up / dives under hard braking
local SOS_LAG_1P_BACK = 0.14
local SOS_LAG_1P_FWD = 0.08
local SOS_LAG_ACCEL_REF = 30 -- studs/s^2 that maps to full pull-back
local SOS_LAG_BRAKE_REF = 40 -- studs/s^2 that maps to full brake dive
local SOS_SPRING_FREQ = 5.2 -- rad/s; low = heavy, weighty chase-cam response
local SOS_SPRING_DAMP = 0.82 -- damping ratio (slightly under 1 = settles with a gentle catch-up)
local SOS_ROLL_3P = math.rad(2.3)
local SOS_ROLL_1P = math.rad(1.5)
local SOS_RUMBLE_START = 18
local SOS_RUMBLE_FULL = 85
local SOS_RUMBLE_MAX = 0.05 -- studs
local SOS_FOLLOW_DELAY = 1.1 -- seconds after the last mouse look before auto-follow resumes
local SOS_FOLLOW_RATE = 1.9

local sosPrevForward: number? = nil
local sosAccel = 0
local sosSurge = 0
local sosLag = 0
local sosLagVel = 0
local sosRoll = 0
local sosRumblePhase = 0
local sosLookIdle = 10
local sosExtraFov = 0

local function resetSenseOfSpeed()
	sosPrevForward = nil
	sosAccel = 0
	sosSurge = 0
	sosLag = 0
	sosLagVel = 0
	sosRoll = 0
	sosExtraFov = 0
end

local function senseOfSpeedSuppressed(): boolean
	for _, name in ipairs({ "UIOverlayOpen", "PhoneOpen", "TradesPhoneOpen", "RepairModalOpen", "TradesRepairModalOpen", "MapOpen", "TradesMapOpen", "TradesIntroOpen" }) do
		if player:GetAttribute(name) == true then
			return true
		end
	end
	return false
end
local collisionDistance: number? = nil

local shakeIntensity = 0
local shakeTime = 0
local fovPunchStart = 0
local fovPunchOffset = 0
local fovPunchElapsed = 1
local FOV_PUNCH_DURATION = 0.24

local character: Model? = nil
local hiddenForFirstPerson = false

--------------------------------------------------------------------------------
-- HUD toast
--------------------------------------------------------------------------------

local gui = Instance.new("ScreenGui")
gui.Name = "TradesCameraGui"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.Parent = playerGui

local toast = Instance.new("TextLabel")
toast.Name = "CameraToast"
toast.AnchorPoint = Vector2.new(0.5, 1)
toast.Position = UDim2.new(0.5, 0, 1, -28)
toast.Size = UDim2.fromOffset(260, 34)
toast.BackgroundColor3 = Color3.fromRGB(16, 18, 24)
toast.BackgroundTransparency = 1
toast.TextTransparency = 1
toast.Font = Enum.Font.GothamBold
toast.TextSize = 15
toast.TextColor3 = Color3.fromRGB(245, 247, 250)
toast.Text = ""
toast.Parent = gui
local toastCorner = Instance.new("UICorner")
toastCorner.CornerRadius = UDim.new(0, 10)
toastCorner.Parent = toast

local toastToken = 0
local function showToast(text: string)
	toastToken += 1
	local token = toastToken
	toast.Text = text
	toast.BackgroundTransparency = 0.28
	toast.TextTransparency = 0
	task.delay(TOAST_SECONDS, function()
		if token ~= toastToken then
			return
		end
		local fadeStart = os.clock()
		while os.clock() - fadeStart < 0.35 and token == toastToken do
			local a = (os.clock() - fadeStart) / 0.35
			toast.BackgroundTransparency = 0.28 + 0.72 * a
			toast.TextTransparency = a
			RunService.RenderStepped:Wait()
		end
		if token == toastToken then
			toast.BackgroundTransparency = 1
			toast.TextTransparency = 1
		end
	end)
end

--------------------------------------------------------------------------------
-- Character & vehicle helpers
--------------------------------------------------------------------------------

local function getSeatedVehicle(humanoid: Humanoid?): Model?
	local seat = humanoid and humanoid.SeatPart
	if seat and seat:IsA("VehicleSeat") then
		return seat:FindFirstAncestorOfClass("Model")
	end
	return nil
end

local function setCharacterHidden(hide: boolean)
	local char = character
	if not char then
		hiddenForFirstPerson = hide
		return
	end
	local value = if hide then 1 else 0
	for _, d in ipairs(char:GetDescendants()) do
		if d:IsA("BasePart") or d:IsA("Decal") then
			d.LocalTransparencyModifier = value
		end
	end
	hiddenForFirstPerson = hide
end

local function onCharacterAdded(char: Model)
	character = char
	local hrp = char:WaitForChild("HumanoidRootPart", 10) :: BasePart?
	local hum = char:WaitForChild("Humanoid", 10) :: Humanoid?
	if hum then
		hum.WalkSpeed = WALK_SPEED
	end
	if hrp then
		local look = hrp.CFrame.LookVector
		yaw = math.atan2(-look.X, -look.Z)
	end
	pitch = math.rad(-8)
	collisionDistance = nil
	currentLookAhead = Vector3.zero
	resetSenseOfSpeed()
	-- A fresh character is always visible; re-hide on the next frame if still in first-person.
	hiddenForFirstPerson = false
	if MODES[modeIndex].firstPerson then
		setCharacterHidden(true)
	end
end

if player.Character then
	task.spawn(onCharacterAdded, player.Character)
end
player.CharacterAdded:Connect(onCharacterAdded)
player.CharacterRemoving:Connect(function(char: Model)
	if character == char then
		character = nil
	end
end)

--------------------------------------------------------------------------------
-- Input
--------------------------------------------------------------------------------

local function cycleMode()
	modeIndex = modeIndex % #MODES + 1
	showToast("Camera: " .. MODES[modeIndex].name)
end

UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
	if input.KeyCode == Enum.KeyCode.LeftAlt then
		altHeld = true
		return
	end
	if processed then
		return
	end
	if input.KeyCode == Enum.KeyCode.V and UserInputService:GetFocusedTextBox() == nil then
		cycleMode()
	end
end)

UserInputService.InputEnded:Connect(function(input: InputObject)
	if input.KeyCode == Enum.KeyCode.LeftAlt then
		altHeld = false
	end
end)

-- MOD-26: record raw mouse movement. Used only as a fallback when GetMouseDelta() reports nothing.
UserInputService.InputChanged:Connect(function(input: InputObject)
	if input.UserInputType == Enum.UserInputType.MouseMovement then
		pendingMoveDelta += Vector2.new(input.Delta.X, input.Delta.Y)
	end
end)

-- MOD-26: robust mouse-look delta.
-- GetMouseDelta() (and InputChanged deltas) are only non-zero while the engine really has the mouse
-- locked. If anything stops the LockCenter request from taking effect (a Modal GuiButton anywhere in
-- PlayerGui, the default camera module, Studio focus quirks), both report (0, 0) and the camera
-- cannot look around at all. Fallback: the change in UserInputService:GetMouseLocation() between
-- frames, which still tracks the free cursor. While the mouse IS locked the cursor stays pinned, so
-- the location delta is ~0 and normal locked behaviour (including unlimited turning) is unchanged.
local function readLookDelta(): Vector2
	local delta = UserInputService:GetMouseDelta()
	local moveDelta = pendingMoveDelta
	pendingMoveDelta = Vector2.zero
	local location = UserInputService:GetMouseLocation()
	local previous = lastMouseLocation
	lastMouseLocation = location
	if delta.Magnitude > 0.001 then
		return delta
	end
	if moveDelta.Magnitude > 0.001 then
		return moveDelta
	end
	if previous then
		local locationDelta = location - previous
		if locationDelta.Magnitude > 0.001 and locationDelta.Magnitude < LOOK_SPIKE_PIXELS then
			return locationDelta
		end
	end
	return Vector2.zero
end

-- Swallow the mouse wheel so Roblox's zoom never fights the fixed GTA view distances.
ContextActionService:BindActionAtPriority("TradesBlockScrollZoom", function()
	-- Let the scroll wheel through while the full map is open so it can zoom the map.
	if player:GetAttribute("MapOpen") == true then
		return Enum.ContextActionResult.Pass
	end
	return Enum.ContextActionResult.Sink
end, false, Enum.ContextActionPriority.High.Value, Enum.UserInputType.MouseWheel)

--------------------------------------------------------------------------------
-- Cursor lock rules
--------------------------------------------------------------------------------

local function cursorShouldBeFree(): boolean
	if player:GetAttribute("MapOpen") == true then
		return true
	end
	-- PhoneController sets UIOverlayOpen while the [P] Phone or the Mini-Repair Modal is open,
	-- so the per-frame LockCenter below never fights the unlocked, clickable cursor.
	if player:GetAttribute("UIOverlayOpen") == true or player:GetAttribute("PhoneOpen") == true or player:GetAttribute("RepairModalOpen") == true then
		return true
	end
	-- Keep the cursor free while the Trades welcome window is open so Enter City can be clicked.
	if player:GetAttribute("TradesIntroOpen") == true then
		return true
	end
	if GuiService.MenuIsOpen then
		return true
	end
	if UserInputService:GetFocusedTextBox() ~= nil then
		return true
	end
	if altHeld then
		return true
	end
	return false
end

--------------------------------------------------------------------------------
-- Camera & sprint update
--------------------------------------------------------------------------------

local function expAlpha(speed: number, dt: number): number
	return 1 - math.exp(-speed * dt)
end

local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.IgnoreWater = true

local function consumeShake(dt: number): CFrame
	local incoming = player:GetAttribute("CameraShake")
	if typeof(incoming) == "number" and incoming > 0 then
		shakeIntensity = math.min(1.6, shakeIntensity + incoming)
		player:SetAttribute("CameraShake", 0)
	end
	if shakeIntensity <= 0.005 then
		shakeIntensity = 0
		return CFrame.identity
	end
	shakeTime += dt * 42
	local amp = shakeIntensity * shakeIntensity
	local ox = math.sin(shakeTime * 1.13) * 0.45 * amp
	local oy = math.cos(shakeTime * 1.71) * 0.35 * amp
	local roll = math.sin(shakeTime * 1.37) * math.rad(2.2) * amp
	shakeIntensity = math.max(0, shakeIntensity - dt * 3.6)
	return CFrame.new(ox, oy, 0) * CFrame.Angles(0, 0, roll)
end

local function updateCamera(dt: number)
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	-- The opening title screen (IntroController) owns the camera while its cinematic shots and
	-- the PLAY drop-in are running; it releases "TradesCinematicCamera" when handing back.
	if player:GetAttribute("TradesCinematicCamera") == true then
		-- MOD-26: discard mouse samples gathered during the intro cinematic.
		pendingMoveDelta = Vector2.zero
		lastMouseLocation = nil
		return
	end
	camera.CameraType = Enum.CameraType.Scriptable

	local free = cursorShouldBeFree()
	if free then
		UserInputService.MouseBehavior = Enum.MouseBehavior.Default
		UserInputService.MouseIconEnabled = true
		-- MOD-26: keep fallback samples fresh so closing an overlay never produces a look jump.
		pendingMoveDelta = Vector2.zero
		lastMouseLocation = UserInputService:GetMouseLocation()
	else
		UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
		UserInputService.MouseIconEnabled = false
		local delta = readLookDelta() -- MOD-26: GetMouseDelta with movement/location fallbacks
		if math.abs(delta.X) + math.abs(delta.Y) > 0.5 then
			sosLookIdle = 0
		else
			sosLookIdle += dt
		end
		yaw -= delta.X * SENSITIVITY
		pitch = math.clamp(pitch - delta.Y * SENSITIVITY, MIN_PITCH, MAX_PITCH)
	end

	local char = character
	if not char or not char.Parent then
		return
	end
	local hrp = char:FindFirstChild("HumanoidRootPart") :: BasePart?
	local humanoid = char:FindFirstChildOfClass("Humanoid")
	if not hrp or not humanoid or humanoid.Health <= 0 then
		return
	end

	local seated = humanoid.SeatPart ~= nil
	local vehicle = getSeatedVehicle(humanoid)

	-- On-foot Left Shift sprinting + smooth FOV boost
	local mapOpen = player:GetAttribute("MapOpen") == true
	local typing = UserInputService:GetFocusedTextBox() ~= nil
	local shiftDown = UserInputService:IsKeyDown(Enum.KeyCode.LeftShift)
	local wantsSprint = (not seated) and (not mapOpen) and (not typing) and (not GuiService.MenuIsOpen) and shiftDown
	local flatSpeed = Vector3.new(hrp.AssemblyLinearVelocity.X, 0, hrp.AssemblyLinearVelocity.Z).Magnitude
	local isMoving = humanoid.MoveDirection.Magnitude > 0.1 or flatSpeed > 2.5

	if not seated then
		local targetWalk = if wantsSprint then SPRINT_SPEED else WALK_SPEED
		humanoid.WalkSpeed += (targetWalk - humanoid.WalkSpeed) * expAlpha(SPEED_LERP_RATE, dt)
	end

	local targetFov = BASE_FOV
	if wantsSprint and isMoving then
		targetFov = SPRINT_FOV
	end

	-- Sense of speed (only while seated in a VehicleSeat and no phone/map/repair/intro overlay)
	local sosActive = vehicle ~= nil and vehicle.PrimaryPart ~= nil and not senseOfSpeedSuppressed()
	local sosChassis: BasePart? = if sosActive then vehicle.PrimaryPart :: BasePart else nil
	local sosForward = 0
	if sosChassis then
		local chassis = sosChassis :: BasePart
		local cf = chassis.CFrame
		sosForward = chassis.AssemblyLinearVelocity:Dot(cf.LookVector)
		local absF = math.abs(sosForward)

		-- Smoothed longitudinal acceleration (studs/s^2, + = speeding up forward)
		local prev = sosPrevForward
		if prev ~= nil and dt > 1e-4 then
			local raw = math.clamp((sosForward - prev) / dt, -120, 120)
			sosAccel += (raw - sosAccel) * expAlpha(9, dt)
		end
		sosPrevForward = sosForward

		-- Dynamic speed FOV
		local speedT = math.clamp((absF - SOS_FOV_START) / (SOS_FOV_FULL - SOS_FOV_START), 0, 1)
		speedT = speedT * speedT * (3 - 2 * speedT)
		targetFov = BASE_FOV + speedT * (DRIVE_MAX_FOV - BASE_FOV)

		-- Acceleration surge: punchy extra FOV on hard throttle, springs back on coast/brake
		local surgeTarget = 0
		if sosAccel > SOS_SURGE_ACCEL and sosForward > 2 then
			surgeTarget = SOS_SURGE_MIN + (SOS_SURGE_MAX - SOS_SURGE_MIN) * math.clamp((sosAccel - SOS_SURGE_ACCEL) / 18, 0, 1)
		end
		sosSurge += (surgeTarget - sosSurge) * expAlpha(if surgeTarget > sosSurge then 7 else 2.6, dt)

		-- Heavy spring-damped chase-cam lag: +lag = camera trails behind (pull-back), -lag = catches up / dives
		local lagBack = if MODES[modeIndex].firstPerson then SOS_LAG_1P_BACK else SOS_LAG_3P_BACK
		local lagFwd = if MODES[modeIndex].firstPerson then SOS_LAG_1P_FWD else SOS_LAG_3P_FWD
		local lagTarget = 0
		if sosForward >= -1 then
			if sosAccel > 0 then
				lagTarget = lagBack * math.clamp(sosAccel / SOS_LAG_ACCEL_REF, 0, 1)
			else
				lagTarget = -lagFwd * math.clamp(-sosAccel / SOS_LAG_BRAKE_REF, 0, 1)
			end
		end
		local sdt = math.min(dt, 1 / 20)
		local springA = (lagTarget - sosLag) * SOS_SPRING_FREQ * SOS_SPRING_FREQ - sosLagVel * 2 * SOS_SPRING_DAMP * SOS_SPRING_FREQ
		sosLagVel += springA * sdt
		sosLag += sosLagVel * sdt

		-- Cornering roll from lateral G (yaw rate x speed), smooth auto-follow behind the van
		local yawRate = chassis.AssemblyAngularVelocity:Dot(cf.UpVector)
		local latG = math.clamp(yawRate * sosForward / 45, -1, 1)
		if sosForward < 0 then
			latG = 0
		end
		local rollMax = if MODES[modeIndex].firstPerson then SOS_ROLL_1P else SOS_ROLL_3P
		-- Turning left (+yaw) leans the camera gently into the corner
		sosRoll += (latG * rollMax - sosRoll) * expAlpha(4.5, dt)

		if not free and sosLookIdle > SOS_FOLLOW_DELAY and absF > 4 and math.abs(cf.LookVector.Y) < 0.7 then
			local fwd = if sosForward < -3 then -cf.LookVector else cf.LookVector
			local wantYaw = math.atan2(-fwd.X, -fwd.Z)
			local diff = (wantYaw - yaw + math.pi) % (2 * math.pi) - math.pi
			local followStrength = math.clamp((sosLookIdle - SOS_FOLLOW_DELAY) / 0.6, 0, 1) * math.clamp(absF / 14, 0, 1)
			yaw += diff * expAlpha(SOS_FOLLOW_RATE * followStrength, dt)
		end
		sosExtraFov += (sosSurge - sosExtraFov) * expAlpha(10, dt)
	else
		-- On foot / overlay open: ease everything back to neutral
		sosPrevForward = nil
		sosAccel = 0
		sosSurge += (0 - sosSurge) * expAlpha(6, dt)
		sosLag += (0 - sosLag) * expAlpha(6, dt)
		sosLagVel = 0
		sosRoll += (0 - sosRoll) * expAlpha(6, dt)
		sosExtraFov += (0 - sosExtraFov) * expAlpha(6, dt)
	end
	local incomingPunch = player:GetAttribute("MapFovPunch")
	if typeof(incomingPunch) == "number" and incomingPunch ~= 0 then
		fovPunchStart = incomingPunch
		fovPunchElapsed = 0
		player:SetAttribute("MapFovPunch", 0)
	end
	if fovPunchElapsed < FOV_PUNCH_DURATION then
		fovPunchElapsed = math.min(FOV_PUNCH_DURATION, fovPunchElapsed + dt)
		local u = 1 - (fovPunchElapsed / FOV_PUNCH_DURATION)
		-- Quint Out ease back to 0°
		fovPunchOffset = fovPunchStart * (u * u * u * u * u)
	else
		fovPunchOffset = 0
	end

	currentFov += (targetFov - currentFov) * expAlpha(FOV_LERP_RATE, dt)
	camera.FieldOfView = currentFov + fovPunchOffset + sosExtraFov

	local mode = MODES[modeIndex]
	local alpha = expAlpha(MODE_LERP_SPEED, dt)
	currentDistance += (mode.distance - currentDistance) * alpha
	currentShoulder += (mode.shoulder - currentShoulder) * alpha
	currentHeight += (mode.height - currentHeight) * alpha

	local rotation = CFrame.fromEulerAnglesYXZ(pitch, yaw, 0)
	local shakeCF = consumeShake(dt)

	-- Speed FX in camera space: longitudinal lag (+Z = back), cornering roll, tarmac micro-rumble
	local sosFx = CFrame.identity
	if sosChassis then
		local absF = math.abs(sosForward)
		local rumbleT = math.clamp((absF - SOS_RUMBLE_START) / (SOS_RUMBLE_FULL - SOS_RUMBLE_START), 0, 1)
		local amp = SOS_RUMBLE_MAX * rumbleT * rumbleT
		if MODES[modeIndex].firstPerson then
			amp *= 0.7
		end
		sosRumblePhase += dt * (38 + 26 * rumbleT)
		local rx = (math.sin(sosRumblePhase * 1.07) * 0.6 + math.sin(sosRumblePhase * 1.83 + 1.3) * 0.4) * amp * 0.6
		local ry = (math.sin(sosRumblePhase * 1.31 + 0.7) * 0.6 + math.sin(sosRumblePhase * 2.11) * 0.4) * amp
		sosFx = CFrame.new(rx, ry, sosLag) * CFrame.Angles(0, 0, sosRoll)
	elseif math.abs(sosLag) > 0.001 or math.abs(sosRoll) > 0.0001 then
		sosFx = CFrame.new(0, 0, sosLag) * CFrame.Angles(0, 0, sosRoll)
	end

	if mode.firstPerson then
		-- Hide only the local character; keep the van interior, bonnet and swinging door visible!
		if not hiddenForFirstPerson then
			setCharacterHidden(true)
		else
			for _, d in ipairs(char:GetDescendants()) do
				if (d:IsA("BasePart") or d:IsA("Decal")) and d.LocalTransparencyModifier < 1 then
					d.LocalTransparencyModifier = 1
				end
			end
		end
		if not seated then
			humanoid.AutoRotate = false
			local pos = hrp.Position
			hrp.CFrame = CFrame.new(pos) * CFrame.Angles(0, yaw, 0)
		end

		local eye: Vector3
		if vehicle and humanoid.SeatPart then
			-- Driver's eye position inside the cab looking cleanly out through the windscreen.
			eye = humanoid.SeatPart.CFrame:PointToWorldSpace(Vector3.new(0, 2.35, -0.35))
		else
			local head = char:FindFirstChild("Head") :: BasePart?
			eye = if head then head.Position else hrp.Position + Vector3.new(0, FIRST_PERSON_EYE_HEIGHT, 0)
		end
		local forwardNudge = if vehicle then 0 else -0.4
		camera.CFrame = CFrame.new(eye) * rotation * CFrame.new(0, if vehicle then 0 else 0.1, forwardNudge) * sosFx * shakeCF
		collisionDistance = nil
		return
	end

	-- Third person
	if hiddenForFirstPerson then
		setCharacterHidden(false)
	end
	if not seated and not humanoid.AutoRotate then
		humanoid.AutoRotate = true
	end

	-- While driving, follow the vehicle with subtle speed look-ahead and extra distance so the whole van fits.
	local pivot = hrp.Position + Vector3.new(0, currentHeight, 0)
	local extraDistance = 0
	if vehicle and vehicle.PrimaryPart then
		local chassis = vehicle.PrimaryPart :: BasePart
		local vel = chassis.AssemblyLinearVelocity
		local velFlat = Vector3.new(vel.X, 0, vel.Z)
		local targetAhead = if velFlat.Magnitude > 1 then velFlat.Unit * math.min(4.0, velFlat.Magnitude * 0.055) else Vector3.zero
		currentLookAhead = currentLookAhead:Lerp(targetAhead, expAlpha(5, dt))
		pivot = chassis.Position + Vector3.new(0, currentHeight + 2.4, 0) + currentLookAhead
		extraDistance = 6.5
	else
		currentLookAhead = currentLookAhead:Lerp(Vector3.zero, expAlpha(8, dt))
	end

	local wanted = currentDistance + extraDistance
	local shoulder = if vehicle then currentShoulder * 0.35 else currentShoulder
	local offset = rotation * Vector3.new(shoulder, 0, wanted)
	local desired = pivot + offset

	-- Wall collision: pull the camera in if something blocks the line from the pivot.
	-- Never let the van's own bodywork pull the camera in.
	rayParams.FilterDescendantsInstances = if vehicle then { char, vehicle } else { char }
	local allowed = wanted
	local direction = desired - pivot
	if direction.Magnitude > 0.01 then
		local hit = Workspace:Raycast(pivot, direction, rayParams)
		if hit then
			local hitDistance = (hit.Position - pivot).Magnitude
			allowed = math.max(0.6, hitDistance - COLLISION_PADDING)
		end
	end

	local target = math.min(wanted, allowed)
	if collisionDistance == nil then
		collisionDistance = target
	end
	local cd = collisionDistance :: number
	if target < cd then
		cd += (target - cd) * expAlpha(COLLISION_PULL_SPEED, dt)
	else
		cd += (target - cd) * expAlpha(MODE_LERP_SPEED, dt)
	end
	collisionDistance = cd

	local scale = if wanted > 0.01 then cd / wanted else 1
	local finalPos = pivot + rotation * Vector3.new(shoulder * scale, 0, cd)
	camera.CFrame = CFrame.new(finalPos) * rotation * sosFx * shakeCF
end

RunService:BindToRenderStep("TradesGtaCamera", Enum.RenderPriority.Camera.Value + 1, updateCamera)

print("[Trades] GTA camera & sprint ready. [V] cycles views · [Left Shift] sprints · [Left Alt] frees cursor.")
