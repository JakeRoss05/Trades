--!strict
-- MusicController.client.luau
-- 4-district location-based music player for TRADES (driven by AudioManifest.luau).
--  * Zero eerie placeholder music: decks stay cleanly silent until Sound Guy's uploaded
--    rbxassetid:// IDs are pasted into src/shared/AudioManifest.luau.
--  * Quadrants split at X = 0 and Z = 0 with a 30-stud hysteresis buffer so driving along
--    border roads never bounces tracks back and forth.
--  * Smooth 4.0 s crossfades between Looped = true district decks.
--  * Starter House indoor muffle: when inside StarterHouseZone, smoothly ducks TradesMusic
--    to 0.65 and applies an EqualizerSoundEffect (HighGain = -10, MidGain = -3).
--  * Ducks smoothly while the [M] full map is open and while the van engine is at high RPM.
--  * [K] toggles Music: On / Music: Muted with a small dark frosted iOS pill.

local Players = game:GetService("Players")
local SoundService = game:GetService("SoundService")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local AudioManifest = require(Shared:WaitForChild("AudioManifest"))

--------------------------------------------------------------------------------
-- Configuration
--------------------------------------------------------------------------------
local MASTER_VOLUME = 0.34
local INTRO_LEVEL = 0.35
local SWELL_SECONDS = 4.0
local DISTRICT_CROSSFADE_SECONDS = 4.0
local DISTRICT_CHECK_SECONDS = 0.45
local BORDER_HYSTERESIS_STUDS = 30 -- prevents border-road track bouncing around X=0 / Z=0
local MAP_DUCK = 0.45
local HIGH_RPM_DUCK = 0.55
local HIGH_RPM_START = 0.55
local INDOOR_VOLUME_DUCK = 0.65
local INDOOR_HIGH_GAIN = -10
local INDOOR_MID_GAIN = -3

--------------------------------------------------------------------------------
-- SoundGroup + Indoor EqualizerSoundEffect + 2 Crossfade Decks
--------------------------------------------------------------------------------
local musicGroup: SoundGroup? = nil
local indoorEq: EqualizerSoundEffect? = nil
pcall(function()
	local existing = SoundService:FindFirstChild("TradesMusic")
	if existing then
		existing:Destroy()
	end
	local g = Instance.new("SoundGroup")
	g.Name = "TradesMusic"
	g.Volume = 1
	g.Parent = SoundService
	musicGroup = g

	local eq = Instance.new("EqualizerSoundEffect")
	eq.Name = "IndoorMuffleEQ"
	eq.HighGain = 0
	eq.MidGain = 0
	eq.LowGain = 0
	eq.Enabled = true
	eq.Parent = g
	indoorEq = eq
end)

type Deck = {
	sound: Sound?,
	districtId: string?,
	volumeTrim: number,
	fade: number,
}

local function makeDeck(name: string): Deck
	local deck: Deck = { sound = nil, districtId = nil, volumeTrim = 1, fade = 0 }
	local ok, snd = pcall(function()
		local s = Instance.new("Sound")
		s.Name = name
		s.Looped = true
		s.Volume = 0
		if musicGroup then
			s.SoundGroup = musicGroup
		end
		s.Parent = SoundService
		return s
	end)
	if ok and snd then
		deck.sound = snd :: Sound
	end
	return deck
end

local deckA = makeDeck("TradesMusicA")
local deckB = makeDeck("TradesMusicB")
local activeDeck = deckA
local idleDeck = deckB

-- Optional indoor room tone loop (silent until AudioManifest.Ambience.IndoorRoom.SoundId is set)
local indoorAmbienceSound: Sound? = nil
if AudioManifest.HasSound(AudioManifest.Ambience.IndoorRoom) then
	pcall(function()
		local s = Instance.new("Sound")
		s.Name = "TradesIndoorRoomTone"
		s.SoundId = AudioManifest.Ambience.IndoorRoom.SoundId
		s.Looped = true
		s.Volume = 0
		s.Parent = SoundService
		s:Play()
		indoorAmbienceSound = s
	end)
end

--------------------------------------------------------------------------------
-- Mute pill toast
--------------------------------------------------------------------------------
local toastGui = Instance.new("ScreenGui")
toastGui.Name = "TradesMusicToastGui"
toastGui.ResetOnSpawn = false
toastGui.IgnoreGuiInset = true
toastGui.DisplayOrder = 50
toastGui.Parent = playerGui

local pill = Instance.new("TextLabel")
pill.Name = "MusicToast"
pill.AnchorPoint = Vector2.new(0.5, 0)
pill.Position = UDim2.new(0.5, 0, 0, 18)
pill.Size = UDim2.fromOffset(148, 32)
pill.BackgroundColor3 = Color3.fromRGB(16, 20, 28)
pill.BackgroundTransparency = 1
pill.BorderSizePixel = 0
pill.Font = Enum.Font.GothamBold
pill.TextSize = 13
pill.TextColor3 = Color3.fromRGB(245, 247, 250)
pill.TextTransparency = 1
pill.Text = ""
pill.Parent = toastGui
local pillCorner = Instance.new("UICorner")
pillCorner.CornerRadius = UDim.new(1, 0)
pillCorner.Parent = pill
local pillStroke = Instance.new("UIStroke")
pillStroke.Color = Color3.fromRGB(255, 255, 255)
pillStroke.Transparency = 1
pillStroke.Thickness = 1
pillStroke.Parent = pill

local toastToken = 0
local function showToast(text: string)
	toastToken += 1
	local token = toastToken
	pill.Text = text
	local info = TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	TweenService:Create(pill, info, { BackgroundTransparency = 0.18, TextTransparency = 0 }):Play()
	TweenService:Create(pillStroke, info, { Transparency = 0.82 }):Play()
	task.delay(1.8, function()
		if toastToken ~= token then
			return
		end
		local out = TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		TweenService:Create(pill, out, { BackgroundTransparency = 1, TextTransparency = 1 }):Play()
		TweenService:Create(pillStroke, out, { Transparency = 1 }):Play()
	end)
end

--------------------------------------------------------------------------------
-- Helpers: District Quadrant with 30-stud Hysteresis & StarterHouseZone Detection
--------------------------------------------------------------------------------
local currentDistrict: string? = nil
local cachedHouseZone: BasePart? = nil

local function getPlayerPos(): Vector3?
	local char = player.Character
	local hrp = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
	if hrp then
		return hrp.Position
	end
	local cam = Workspace.CurrentCamera
	return if cam then cam.CFrame.Position else nil
end

local function getDistrictWithHysteresis(pos: Vector3, prev: string?): string
	local isEast = pos.X >= 0
	local isSouth = pos.Z >= 0

	if prev then
		local prevEast = (prev == "NE" or prev == "SE")
		local prevSouth = (prev == "SE" or prev == "SW")
		-- Stay on previous side until player crosses at least BORDER_HYSTERESIS_STUDS past 0
		if math.abs(pos.X) < BORDER_HYSTERESIS_STUDS then
			isEast = prevEast
		end
		if math.abs(pos.Z) < BORDER_HYSTERESIS_STUDS then
			isSouth = prevSouth
		end
	end

	if isEast and not isSouth then
		return "NE"
	elseif not isEast and not isSouth then
		return "NW"
	elseif isEast and isSouth then
		return "SE"
	else
		return "SW"
	end
end

local function isPlayerIndoors(pos: Vector3?): boolean
	if not pos then
		return false
	end
	if not cachedHouseZone or not cachedHouseZone.Parent then
		local found = Workspace:FindFirstChild("StarterHouseZone", true)
		if found and found:IsA("BasePart") then
			cachedHouseZone = found
		end
	end
	local zone = cachedHouseZone
	if not zone then
		return false
	end
	local rel = zone.CFrame:PointToObjectSpace(pos)
	local half = zone.Size * 0.5
	return math.abs(rel.X) <= half.X and math.abs(rel.Y) <= half.Y and math.abs(rel.Z) <= half.Z
end

local function switchToDistrict(districtId: string)
	if districtId == currentDistrict then
		return
	end
	currentDistrict = districtId
	player:SetAttribute("MusicDistrict", districtId)

	local entry = AudioManifest.Districts[districtId]
	if not entry or not AudioManifest.HasSound(entry) then
		-- No uploaded asset ID yet: fade out any active deck cleanly (zero eerie fallback!)
		activeDeck.districtId = districtId
		return
	end

	local target = idleDeck
	local s = target.sound
	if not s then
		return
	end

	local ok = pcall(function()
		s:Stop()
		s.SoundId = entry.SoundId
		s.Looped = true
		s.Volume = 0
		s.TimePosition = 0
		s:Play()
	end)
	if ok then
		target.districtId = districtId
		target.volumeTrim = entry.Volume or 1.0
		target.fade = 0
		idleDeck = activeDeck
		activeDeck = target
	end
end

--------------------------------------------------------------------------------
-- State & Input ([K] mute toggle)
--------------------------------------------------------------------------------
local muted = false
local level = if player:GetAttribute("TradesIntroOpen") == true then INTRO_LEVEL else 1.0
local duck = 1.0
local muteLevel = 1.0
local indoorBlend = 0.0 -- 0 = outdoors, 1 = indoors
local districtClock = 0

UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
	if gameProcessed then
		return
	end
	if input.KeyCode == Enum.KeyCode.K then
		muted = not muted
		player:SetAttribute("MusicMuted", muted)
		showToast(if muted then "Music: Muted" else "Music: On")
	end
end)

--------------------------------------------------------------------------------
-- Main Update Loop
--------------------------------------------------------------------------------
RunService.Heartbeat:Connect(function(dt: number)
	dt = math.min(dt, 0.1)
	local pos = getPlayerPos()

	-- District check with 30-stud border hysteresis
	districtClock += dt
	if districtClock >= DISTRICT_CHECK_SECONDS then
		districtClock = 0
		if pos then
			local d = getDistrictWithHysteresis(pos, currentDistrict)
			if d ~= currentDistrict then
				switchToDistrict(d)
			end
		end
	end

	-- Intro level swell
	local introOpen = player:GetAttribute("TradesIntroOpen") == true
	local targetLevel = if introOpen then INTRO_LEVEL else 1.0
	local swellRate = dt / math.max(0.1, SWELL_SECONDS)
	if level < targetLevel then
		level = math.min(targetLevel, level + swellRate)
	else
		level = math.max(targetLevel, level - swellRate)
	end

	-- Map & high-RPM ducking
	local targetDuck = 1.0
	if player:GetAttribute("MapOpen") == true then
		targetDuck = math.min(targetDuck, MAP_DUCK)
	end
	local rpm = (player:GetAttribute("VanRpmNorm") :: number?) or 0
	if rpm > HIGH_RPM_START then
		local t = math.clamp((rpm - HIGH_RPM_START) / (1 - HIGH_RPM_START), 0, 1)
		targetDuck = math.min(targetDuck, 1 - t * (1 - HIGH_RPM_DUCK))
	end
	duck += (targetDuck - duck) * (1 - math.exp(-4.5 * dt))

	-- Starter House indoor muffle (volume duck to 0.65 + EqualizerSoundEffect HighGain=-10, MidGain=-3)
	local indoors = isPlayerIndoors(pos)
	player:SetAttribute("PlayerIndoors", indoors)
	local indoorTarget = if indoors then 1 else 0
	indoorBlend += (indoorTarget - indoorBlend) * (1 - math.exp(-4.0 * dt))

	if musicGroup then
		pcall(function()
			(musicGroup :: SoundGroup).Volume = 1 - indoorBlend * (1 - INDOOR_VOLUME_DUCK)
		end)
	end
	if indoorEq then
		pcall(function()
			local eq = indoorEq :: EqualizerSoundEffect
			eq.HighGain = INDOOR_HIGH_GAIN * indoorBlend
			eq.MidGain = INDOOR_MID_GAIN * indoorBlend
		end)
	end
	if indoorAmbienceSound then
		pcall(function()
			(indoorAmbienceSound :: Sound).Volume = AudioManifest.Ambience.IndoorRoom.Volume * indoorBlend * muteLevel
		end)
	end

	-- Mute smoothing
	local muteTarget = if muted then 0 else 1
	muteLevel += (muteTarget - muteLevel) * (1 - math.exp(-6 * dt))

	local currentOut = MASTER_VOLUME * level * duck * muteLevel

	-- 4.0 s smooth deck crossfade
	local rate = dt / math.max(0.1, DISTRICT_CROSSFADE_SECONDS)
	for _, deck in ipairs({ deckA, deckB }) do
		local ds = deck.sound
		if ds then
			local hasAudio = ds.SoundId ~= ""
			if deck == activeDeck and hasAudio then
				deck.fade = math.min(1, deck.fade + rate)
			else
				deck.fade = math.max(0, deck.fade - rate)
				if deck.fade <= 0 then
					pcall(function()
						if ds.IsPlaying then
							ds:Stop()
						end
					end)
				end
			end
			local f = deck.fade
			local smooth = f * f * (3 - 2 * f)
			pcall(function()
				ds.Volume = currentOut * deck.volumeTrim * smooth
			end)
		end
	end
end)

print("[Trades] MusicController ready (4-district AudioManifest, 30-stud hysteresis, Starter House indoor muffle, zero eerie fallback). [K] toggles music.")

return nil
