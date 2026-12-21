--!strict
-- AtmosphereController.client.luau
-- Stylized-realistic Ambient Occlusion & World Atmosphere for Trades, with an always-on,
-- smooth 24-hour day/night cycle (spawn at bright 09:00 morning, 20 real minutes per cycle).
-- One unified pass combines the interpolated time-of-day keyframe with the blended weather
-- modifier, so weather crossfades never reset ClockTime or fight the day/night evaluation.
-- Never touches MinimapController's TradesMapCC / TradesMapBlur.

local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("AtmosphereConfig"))
local AmbientOcclusion = require(script.Parent:WaitForChild("AmbientOcclusion"))

type Keyframe = Config.Keyframe

--------------------------------------------------------------------------------
-- Wait for the world (with a generous timeout so we never hang forever)
--------------------------------------------------------------------------------

local function worldReady(): boolean
	return ReplicatedStorage:GetAttribute("WorldReady") == true or ReplicatedStorage:GetAttribute("TradesWorldReady") == true
end

local waited = 0
while not worldReady() and waited < 180 do
	waited += task.wait(0.25)
end

-- Always make sure TradesCity (and its key folders) exist before indexing, even if the
-- WorldReady timer expired or the attribute never flipped, so indexing never returns empty.
local function waitForChildRetry(parent: Instance, name: string): Instance
	local child = parent:FindFirstChild(name)
	while not child do
		child = parent:WaitForChild(name, 10)
	end
	return child :: Instance
end

local cityModel = waitForChildRetry(Workspace, "TradesCity")
for _, folderName in ipairs({ "Roads", "Buildings", "Landmarks", "RoadsideProps", "Trees", "RepairBays" }) do
	waitForChildRetry(cityModel, folderName)
end

if not worldReady() then
	local grace = 0
	while not worldReady() and grace < 60 do
		grace += task.wait(0.25)
	end
end
task.wait(0.5)

--------------------------------------------------------------------------------
-- Instances (reuse CityBuilder's Atmosphere / Bloom so effects never stack)
--------------------------------------------------------------------------------

local function ensure(className: string, name: string?, matchAny: boolean): Instance
	if name then
		local named = Lighting:FindFirstChild(name)
		if named and named.ClassName == className then
			return named
		end
	end
	if matchAny then
		local any = Lighting:FindFirstChildOfClass(className)
		if any then
			if name then
				any.Name = name
			end
			return any
		end
	end
	local inst = Instance.new(className)
	if name then
		inst.Name = name
	end
	inst.Parent = Lighting
	return inst
end

local atmosphere = ensure("Atmosphere", nil, true) :: Atmosphere
local bloom = ensure("BloomEffect", "TradesAtmosphereBloom", true) :: BloomEffect
local cc = ensure("ColorCorrectionEffect", "TradesAtmosphereCC", false) :: ColorCorrectionEffect
local sunRays = ensure("SunRaysEffect", "TradesAtmosphereSunRays", false) :: SunRaysEffect
local dof = ensure("DepthOfFieldEffect", "TradesAtmosphereDOF", false) :: DepthOfFieldEffect
local sky = ensure("Sky", "TradesAtmosphereSky", true) :: Sky

cc.Enabled = true
sunRays.Enabled = true
dof.Enabled = true
dof.NearIntensity = 0
dof.InFocusRadius = 220
dof.FocusDistance = 260
sky.CelestialBodiesShown = true
sky.SunAngularSize = 14
pcall(function()
	sky.StarCount = 2500
end)

local terrain = Workspace.Terrain
local clouds: Clouds
do
	local existing = terrain:FindFirstChildOfClass("Clouds")
	if existing then
		clouds = existing
	else
		clouds = Instance.new("Clouds")
		clouds.Parent = Workspace.Terrain
	end
	clouds.Enabled = true
end

pcall(function()
	Lighting.Technology = Enum.Technology.Future
end)
Lighting.GlobalShadows = true
Lighting.GeographicLatitude = Config.Lighting.GeographicLatitude

--------------------------------------------------------------------------------
-- Time-of-day keyframe sampling (cyclic, cosine eased)
--------------------------------------------------------------------------------

local KEYS_T = Config.TimeKeyframes
local NUM_KEYS = #KEYS_T

local function cosineEase(t: number): number
	return 0.5 - 0.5 * math.cos(math.pi * math.clamp(t, 0, 1))
end

-- Writes the interpolated keyframe for time 'clock' into 'out' (reused table, no churn)
local function sampleTime(clock: number, out: { [string]: any })
	local a: Keyframe = KEYS_T[NUM_KEYS]
	local b: Keyframe = KEYS_T[1]
	local aT = a.Time - 24
	local bT = b.Time
	for i = 1, NUM_KEYS - 1 do
		if clock >= KEYS_T[i].Time and clock < KEYS_T[i + 1].Time then
			a = KEYS_T[i]
			b = KEYS_T[i + 1]
			aT = a.Time
			bT = b.Time
			break
		end
	end
	if clock >= KEYS_T[NUM_KEYS].Time then
		a = KEYS_T[NUM_KEYS]
		b = KEYS_T[1]
		aT = a.Time
		bT = b.Time + 24
	end
	local span = math.max(1e-4, bT - aT)
	local t = cosineEase((clock - aT) / span)
	local ta: any = a
	local tb: any = b
	for k, va in pairs(ta) do
		if k ~= "Time" then
			local vb = tb[k]
			if typeof(va) == "Color3" then
				out[k] = (va :: Color3):Lerp(vb :: Color3, t)
			else
				out[k] = (va :: number) + ((vb :: number) - (va :: number)) * t
			end
		end
	end
end

--------------------------------------------------------------------------------
-- Weather modifiers (multipliers / blends applied on top of the time-of-day baseline)
--------------------------------------------------------------------------------

type WeatherMod = {
	BrightnessMul: number,
	ExposureAdd: number,
	AmbientMul: number,
	ShadowSoftnessAdd: number,
	SpecularMul: number,
	DiffuseAdd: number,
	DensityAdd: number,
	HazeAdd: number,
	GlareMul: number,
	AtmoMix: number, -- 0..1 blend of atmosphere colour/decay toward the weather colours
	AtmoColor: Color3,
	AtmoDecay: Color3,
	CloudCover: number,
	CloudBlend: number, -- 0..1 blend of cloud cover/density toward weather values
	CloudDensity: number,
	CloudTintMix: number,
	CloudTint: Color3,
	SaturationAdd: number,
	ContrastAdd: number,
	SunRaysMul: number,
	BloomMul: number,
	DofAdd: number,
	WindSpeed: number,
	Rain: number,
	Mist: number,
	Wetness: number,
	AOMul: number,
}

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

local WEATHER: { [string]: WeatherMod } = {
	ClearGoldenHour = {
		BrightnessMul = 1, ExposureAdd = 0, AmbientMul = 1, ShadowSoftnessAdd = 0, SpecularMul = 1, DiffuseAdd = 0,
		DensityAdd = 0, HazeAdd = 0, GlareMul = 1, AtmoMix = 0, AtmoColor = rgb(206, 213, 224), AtmoDecay = rgb(214, 188, 156),
		CloudCover = 0.42, CloudBlend = 0, CloudDensity = 0.55, CloudTintMix = 0, CloudTint = rgb(255, 250, 242),
		SaturationAdd = 0, ContrastAdd = 0, SunRaysMul = 1, BloomMul = 1, DofAdd = 0,
		WindSpeed = 4, Rain = 0, Mist = 0, Wetness = 0, AOMul = 1,
	},
	BreezyOvercast = {
		BrightnessMul = 0.8, ExposureAdd = 0.03, AmbientMul = 1.1, ShadowSoftnessAdd = 0.22, SpecularMul = 0.75, DiffuseAdd = 0.1,
		DensityAdd = 0.05, HazeAdd = 0.3, GlareMul = 0.2, AtmoMix = 0.6, AtmoColor = rgb(204, 208, 214), AtmoDecay = rgb(176, 180, 188),
		CloudCover = 0.78, CloudBlend = 1, CloudDensity = 0.62, CloudTintMix = 0.6, CloudTint = rgb(236, 236, 234),
		SaturationAdd = -0.05, ContrastAdd = -0.03, SunRaysMul = 0.2, BloomMul = 0.75, DofAdd = 0,
		WindSpeed = 16, Rain = 0, Mist = 0, Wetness = 0.1, AOMul = 0.7,
	},
	CoastalMist = {
		BrightnessMul = 0.85, ExposureAdd = 0.03, AmbientMul = 1.12, ShadowSoftnessAdd = 0.18, SpecularMul = 0.8, DiffuseAdd = 0.1,
		DensityAdd = 0.15, HazeAdd = 1.1, GlareMul = 0.6, AtmoMix = 0.7, AtmoColor = rgb(214, 216, 218), AtmoDecay = rgb(196, 194, 190),
		CloudCover = 0.6, CloudBlend = 0.8, CloudDensity = 0.5, CloudTintMix = 0.5, CloudTint = rgb(244, 242, 238),
		SaturationAdd = -0.06, ContrastAdd = -0.05, SunRaysMul = 0.6, BloomMul = 1, DofAdd = 0.03,
		WindSpeed = 5, Rain = 0, Mist = 1, Wetness = 0.15, AOMul = 0.7,
	},
	LightDrizzle = {
		BrightnessMul = 0.76, ExposureAdd = 0.02, AmbientMul = 1.06, ShadowSoftnessAdd = 0.24, SpecularMul = 1.05, DiffuseAdd = 0.08,
		DensityAdd = 0.09, HazeAdd = 0.5, GlareMul = 0.15, AtmoMix = 0.7, AtmoColor = rgb(196, 202, 210), AtmoDecay = rgb(164, 170, 180),
		CloudCover = 0.85, CloudBlend = 1, CloudDensity = 0.66, CloudTintMix = 0.7, CloudTint = rgb(222, 222, 222),
		SaturationAdd = -0.04, ContrastAdd = -0.02, SunRaysMul = 0, BloomMul = 0.85, DofAdd = 0,
		WindSpeed = 14, Rain = 0.4, Mist = 0.25, Wetness = 0.6, AOMul = 0.65,
	},
	HeavyRain = {
		BrightnessMul = 0.66, ExposureAdd = 0, AmbientMul = 1.0, ShadowSoftnessAdd = 0.32, SpecularMul = 1.15, DiffuseAdd = 0.06,
		DensityAdd = 0.17, HazeAdd = 1.0, GlareMul = 0, AtmoMix = 0.85, AtmoColor = rgb(176, 182, 190), AtmoDecay = rgb(140, 146, 156),
		CloudCover = 0.96, CloudBlend = 1, CloudDensity = 0.78, CloudTintMix = 0.85, CloudTint = rgb(188, 190, 194),
		SaturationAdd = -0.08, ContrastAdd = -0.01, SunRaysMul = 0, BloomMul = 0.9, DofAdd = 0.01,
		WindSpeed = 28, Rain = 1, Mist = 0.35, Wetness = 1, AOMul = 0.55,
	},
}

local MOD_COLORS = { AtmoColor = true, AtmoDecay = true, CloudTint = true }

local weatherFrom: WeatherMod = WEATHER[Config.DefaultPreset]
local weatherTo: WeatherMod = weatherFrom
local weatherBlend = 1 -- 0 = fully weatherFrom, 1 = fully weatherTo
local weatherBlendStart = 0
local weatherBlendDuration = 0
local currentPreset = Config.DefaultPreset
local blendedMod: { [string]: any } = {}

local function blendWeather(out: { [string]: any })
	local t = weatherBlend
	if weatherBlendDuration > 0 and t < 1 then
		local a = math.clamp((os.clock() - weatherBlendStart) / weatherBlendDuration, 0, 1)
		t = TweenService:GetValue(a, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)
		weatherBlend = t
	end
	local fa: any = weatherFrom
	local fb: any = weatherTo
	for k, va in pairs(fa) do
		local vb = fb[k]
		if MOD_COLORS[k] then
			out[k] = (va :: Color3):Lerp(vb :: Color3, t)
		else
			out[k] = (va :: number) + ((vb :: number) - (va :: number)) * t
		end
	end
end

--------------------------------------------------------------------------------
-- Cycle state
--------------------------------------------------------------------------------

local dayNightRunning = Config.DayNight.EnabledByDefault
local clock = Config.DayNight.StartClockTime
local hoursPerSecond = 24 / (Config.DayNight.DayLengthMinutes * 60)
local tod: { [string]: any } = {}

--------------------------------------------------------------------------------
-- Weather FX rigs (rain + mist), created once, camera-following
--------------------------------------------------------------------------------

local fxFolder = Instance.new("Folder")
fxFolder.Name = "TradesWeatherFX"
fxFolder.Parent = Workspace

local function fxPart(name: string, size: Vector3): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Transparency = 1
	p.Parent = fxFolder
	return p
end

local rainRig = fxPart("RainRig", Vector3.new(90, 1, 90))
local rain = Instance.new("ParticleEmitter")
rain.Name = "Rain"
rain.EmissionDirection = Enum.NormalId.Bottom
rain.Texture = "rbxasset://textures/particles/sparkles_main.dds"
rain.Color = ColorSequence.new(Color3.fromRGB(206, 214, 224))
rain.LightEmission = 0.25
rain.LightInfluence = 0.6
rain.Size = NumberSequence.new(0.22)
rain.Squash = NumberSequence.new(6)
rain.Transparency = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 0.45),
	NumberSequenceKeypoint.new(0.8, 0.55),
	NumberSequenceKeypoint.new(1, 1),
})
rain.Lifetime = NumberRange.new(0.55, 0.75)
rain.Speed = NumberRange.new(70, 90)
rain.Rate = 0
rain.SpreadAngle = Vector2.new(4, 4)
rain.Orientation = Enum.ParticleOrientation.FacingCameraWorldUp
rain.Enabled = false
rain.Parent = rainRig

local mistParts: { Part } = {}
for i = 1, 3 do
	local m = fxPart("MistSheet" .. i, Vector3.new(if i == 1 then 420 else 300, 0.2, if i == 1 then 420 else 300))
	m.Material = Enum.Material.SmoothPlastic
	m.Color = Color3.fromRGB(226, 226, 222)
	table.insert(mistParts, m)
end
local currentMist = 0

--------------------------------------------------------------------------------
-- Wet-road sheen (client-side only; originals cached and restored when dry)
--------------------------------------------------------------------------------

type RoadOriginal = { reflectance: number, color: Color3 }
local roadOriginals: { [BasePart]: RoadOriginal } = {}
local lastWetness = -1

local function indexRoads()
	table.clear(roadOriginals)
	local roads = cityModel:FindFirstChild("Roads")
	if not roads then
		return
	end
	for _, c in ipairs(roads:GetChildren()) do
		if c:IsA("BasePart") and c.Material == Enum.Material.Asphalt then
			roadOriginals[c] = { reflectance = c.Reflectance, color = c.Color }
		end
	end
end

local function applyWetness(w: number)
	if math.abs(w - lastWetness) < 0.015 then
		return
	end
	lastWetness = w
	for part, orig in pairs(roadOriginals) do
		if part.Parent then
			part.Reflectance = orig.reflectance + (0.22 - orig.reflectance) * w
			part.Color = orig.color:Lerp(orig.color:Lerp(Color3.new(0, 0, 0), 0.28), w)
		end
	end
end

--------------------------------------------------------------------------------
-- Streetlamp glow pool + Starter House interior light
--------------------------------------------------------------------------------

local lamps: { BasePart } = {}
local lampLights: { PointLight } = {}
local LAMP = Config.Lamps
local SCHED = Config.LampSchedule

local function indexLamps()
	table.clear(lamps)
	local props = cityModel:FindFirstChild("RoadsideProps")
	if not props then
		return
	end
	for _, c in ipairs(props:GetChildren()) do
		if c:IsA("BasePart") and c.Name == "LampHead" then
			table.insert(lamps, c)
		end
	end
end

local function initLampLights()
	local folder = Instance.new("Folder")
	folder.Name = "LampLightPool"
	folder.Parent = fxFolder
	for i = 1, LAMP.MaxLights do
		local l = Instance.new("PointLight")
		l.Name = "LampGlow" .. i
		l.Range = LAMP.Range
		l.Color = LAMP.Color
		l.Brightness = 0
		l.Shadows = false
		l.Enabled = false
		l.Parent = folder
		lampLights[i] = l
	end
end

local function lampFactor(t: number): number
	if t >= SCHED.OnEnd or t < SCHED.OffStart then
		return 1
	elseif t >= SCHED.OnStart then
		return cosineEase((t - SCHED.OnStart) / (SCHED.OnEnd - SCHED.OnStart))
	elseif t < SCHED.OffEnd then
		return 1 - cosineEase((t - SCHED.OffStart) / (SCHED.OffEnd - SCHED.OffStart))
	end
	return 0
end

local function updateLamps(focus: Vector3, glow: number)
	if glow <= 0.01 then
		for _, l in ipairs(lampLights) do
			if l.Enabled then
				l.Enabled = false
				l.Shadows = false
			end
		end
		return
	end
	local near: { { head: BasePart, d2: number } } = {}
	local r2 = LAMP.PoolRadius * LAMP.PoolRadius
	for _, h in ipairs(lamps) do
		if h.Parent then
			local dx = h.Position.X - focus.X
			local dz = h.Position.Z - focus.Z
			local d2 = dx * dx + dz * dz
			if d2 < r2 then
				table.insert(near, { head = h, d2 = d2 })
			end
		end
	end
	table.sort(near, function(x, y)
		return x.d2 < y.d2
	end)
	for i, l in ipairs(lampLights) do
		local n = near[i]
		if n then
			if l.Parent ~= n.head then
				l.Parent = n.head
			end
			l.Enabled = true
			l.Brightness = LAMP.Brightness * glow
			l.Shadows = i <= LAMP.ShadowBudget and glow > 0.6
		elseif l.Enabled then
			l.Enabled = false
			l.Shadows = false
		end
	end
end

local starterLight: PointLight? = nil
local function findStarterLight()
	if starterLight and starterLight.Parent then
		return
	end
	local found = cityModel:FindFirstChild("StarterHouseLight", true)
	if found and found:IsA("PointLight") then
		starterLight = found
	end
end

--------------------------------------------------------------------------------
-- Unified update pass: time-of-day keyframe x blended weather modifier
--------------------------------------------------------------------------------

local WIND_DIR = Vector3.new(0.8, 0, 0.35).Unit
local currentLampGlow = 0

local function applyCombined()
	sampleTime(clock, tod)
	blendWeather(blendedMod)
	local m = blendedMod
	local k = tod

	Lighting.ClockTime = clock
	Lighting.Brightness = k.Brightness * m.BrightnessMul
	Lighting.ExposureCompensation = k.Exposure + m.ExposureAdd
	local ambMul = m.AmbientMul
	Lighting.Ambient = Color3.new(
		math.min(1, k.Ambient.R * ambMul),
		math.min(1, k.Ambient.G * ambMul),
		math.min(1, k.Ambient.B * ambMul)
	)
	Lighting.OutdoorAmbient = Color3.new(
		math.min(1, k.OutdoorAmbient.R * ambMul),
		math.min(1, k.OutdoorAmbient.G * ambMul),
		math.min(1, k.OutdoorAmbient.B * ambMul)
	)
	Lighting.ColorShift_Top = k.ColorShiftTop
	Lighting.ColorShift_Bottom = k.ColorShiftBottom
	Lighting.EnvironmentDiffuseScale = math.clamp(k.DiffuseScale + m.DiffuseAdd, 0, 1)
	Lighting.EnvironmentSpecularScale = math.clamp(k.SpecularScale * m.SpecularMul, 0, 1)
	Lighting.ShadowSoftness = math.clamp(k.ShadowSoftness + m.ShadowSoftnessAdd, 0, 1)
	Lighting.GlobalShadows = true

	atmosphere.Density = math.clamp(k.AtmoDensity + m.DensityAdd, 0, 1)
	atmosphere.Offset = k.AtmoOffset
	atmosphere.Color = (k.AtmoColor :: Color3):Lerp(m.AtmoColor, m.AtmoMix)
	atmosphere.Decay = (k.AtmoDecay :: Color3):Lerp(m.AtmoDecay, m.AtmoMix)
	atmosphere.Glare = k.AtmoGlare * m.GlareMul
	atmosphere.Haze = math.max(0, k.AtmoHaze + m.HazeAdd)

	clouds.Cover = math.clamp(k.CloudCover + (m.CloudCover - k.CloudCover) * m.CloudBlend, 0, 1)
	clouds.Density = math.clamp(k.CloudDensity + (m.CloudDensity - k.CloudDensity) * m.CloudBlend, 0, 1)
	clouds.Color = (k.CloudColor :: Color3):Lerp(m.CloudTint, m.CloudTintMix)
	Workspace.GlobalWind = WIND_DIR * m.WindSpeed

	cc.Brightness = k.CCBrightness
	cc.Contrast = k.CCContrast + m.ContrastAdd
	cc.Saturation = k.CCSaturation + m.SaturationAdd
	cc.TintColor = k.CCTint

	bloom.Intensity = k.BloomIntensity * m.BloomMul
	bloom.Size = k.BloomSize
	bloom.Threshold = k.BloomThreshold

	sunRays.Intensity = k.SunRaysIntensity * m.SunRaysMul
	sunRays.Spread = k.SunRaysSpread

	dof.FarIntensity = math.clamp(k.DofFarIntensity + m.DofAdd, 0, 1)
	dof.NearIntensity = 0

	rain.Rate = 900 * m.Rain
	rain.Enabled = m.Rain > 0.01
	rain.Acceleration = WIND_DIR * m.WindSpeed * 1.6

	currentMist = m.Mist
	for i, part in ipairs(mistParts) do
		part.Transparency = 1 - m.Mist * (if i == 1 then 0.2 else 0.12)
	end

	applyWetness(m.Wetness)

	-- Contact AO: crisp in clear morning/afternoon/golden hour, softer at night & in overcast/rain
	AmbientOcclusion.SetStrength(k.AOStrength * m.AOMul)

	currentLampGlow = lampFactor(clock)
	findStarterLight()
	local sl = starterLight
	if sl then
		local SH = Config.StarterHouse
		sl.Brightness = SH.DayBrightness + (SH.NightBrightness - SH.DayBrightness) * currentLampGlow
	end
end

--------------------------------------------------------------------------------
-- Controls
--------------------------------------------------------------------------------

local function transitionTo(presetName: string, seconds: number?)
	if not WEATHER[presetName] then
		warn("[Trades] AtmosphereController: unknown weather preset '" .. tostring(presetName) .. "'")
		return
	end
	-- Start the new blend from the currently blended weather so rapid switches stay continuous
	local snapshot: any = {}
	blendWeather(blendedMod)
	for key, v in pairs(blendedMod) do
		snapshot[key] = v
	end
	weatherFrom = snapshot :: WeatherMod
	weatherTo = WEATHER[presetName]
	weatherBlend = 0
	weatherBlendStart = os.clock()
	weatherBlendDuration = seconds or Config.TransitionSeconds
	currentPreset = presetName
	Lighting:SetAttribute(Config.Attributes.Weather, presetName)
end

local function setDayNight(running: boolean)
	dayNightRunning = running
	Lighting:SetAttribute(Config.Attributes.DayNight, running)
end

local function setClock(t: number)
	clock = t % 24
	applyCombined()
end

--------------------------------------------------------------------------------
-- Init
--------------------------------------------------------------------------------

indexRoads()
indexLamps()
initLampLights()
local staticParts = AmbientOcclusion.BuildStatic()
local propCount = AmbientOcclusion.IndexProps()
AmbientOcclusion.InitPools()
findStarterLight()

Lighting:SetAttribute(Config.Attributes.DayNight, dayNightRunning)
Lighting:SetAttribute(Config.Attributes.Weather, currentPreset)
-- Ease in from CityBuilder's static lighting over 2.5 s
weatherFrom = WEATHER[Config.DefaultPreset]
weatherTo = weatherFrom
weatherBlend = 1
applyCombined()

Lighting:GetAttributeChangedSignal(Config.Attributes.Weather):Connect(function()
	local v = Lighting:GetAttribute(Config.Attributes.Weather)
	if typeof(v) == "string" and v ~= currentPreset and WEATHER[v] then
		transitionTo(v)
	end
end)
Lighting:GetAttributeChangedSignal(Config.Attributes.DayNight):Connect(function()
	local v = Lighting:GetAttribute(Config.Attributes.DayNight) == true
	if v ~= dayNightRunning then
		setDayNight(v)
	end
end)
Lighting:GetAttributeChangedSignal(Config.Attributes.ClockTime):Connect(function()
	local v = Lighting:GetAttribute(Config.Attributes.ClockTime)
	if typeof(v) == "number" then
		setClock(v)
	end
end)

local KEYS = Config.DebugKeys
if KEYS.Enabled then
	UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
		if processed or input.UserInputType ~= Enum.UserInputType.Keyboard then
			return
		end
		if KEYS.RequireShift and not (UserInputService:IsKeyDown(Enum.KeyCode.LeftShift) or UserInputService:IsKeyDown(Enum.KeyCode.RightShift)) then
			return
		end
		if input.KeyCode == KEYS.CycleWeather then
			local order = Config.PresetOrder
			local idx = table.find(order, currentPreset) or 1
			local nextName = order[(idx % #order) + 1]
			transitionTo(nextName)
			print("[Trades] Weather -> " .. nextName)
		elseif input.KeyCode == KEYS.ToggleDayNight then
			setDayNight(not dayNightRunning)
			print("[Trades] Day/night cycle " .. (if dayNightRunning then "resumed" else "paused"))
		end
	end)
end

--------------------------------------------------------------------------------
-- Loops
--------------------------------------------------------------------------------

local lampAccum = 0
local aoAccum = math.huge
local lightAccum = math.huge

RunService.Heartbeat:Connect(function(dt: number)
	local cam = Workspace.CurrentCamera
	if not cam then
		return
	end
	local camPos = cam.CFrame.Position

	rainRig.CFrame = CFrame.new(camPos + Vector3.new(0, 32, 0))
	if currentMist > 0.01 then
		local t = os.clock()
		for i, part in ipairs(mistParts) do
			local drift = math.sin(t * 0.05 + i * 2.1) * 30
			part.CFrame = CFrame.new(camPos.X + drift, camPos.Y - 6 + i * 3.5, camPos.Z - drift * 0.5)
		end
	end

	if dayNightRunning then
		clock = (clock + dt * hoursPerSecond) % 24
	end

	lightAccum += dt
	if lightAccum >= Config.DayNight.UpdateInterval then
		lightAccum = 0
		applyCombined()
	end

	lampAccum += dt
	if lampAccum >= 0.1 then
		lampAccum = 0
		updateLamps(camPos, currentLampGlow)
	end

	aoAccum += dt
	if aoAccum >= Config.AO.PoolInterval then
		aoAccum = 0
		AmbientOcclusion.UpdatePool(camPos)
	end
end)

--------------------------------------------------------------------------------
-- TradesMotionBlur: subtle cinematic blur on fast camera turns and high driving speed
--------------------------------------------------------------------------------

local Players = game:GetService("Players")
local localPlayer = Players.LocalPlayer
local MB = Config.MotionBlur

local motionBlur: BlurEffect
do
	local existing = Lighting:FindFirstChild("TradesMotionBlur")
	if existing and existing:IsA("BlurEffect") then
		motionBlur = existing
	else
		motionBlur = Instance.new("BlurEffect")
		motionBlur.Name = "TradesMotionBlur"
		motionBlur.Parent = Lighting
	end
	motionBlur.Size = 0
	motionBlur.Enabled = false
end

-- SETTINGS: Phone > Settings > Motion Blur writes LocalPlayer "TradesSetting_MotionBlur" (default true).
local function motionBlurSettingOn(): boolean
	return localPlayer:GetAttribute("TradesSetting_MotionBlur") ~= false
end

local function motionBlurEnabled(): boolean
	if not motionBlurSettingOn() then
		return false
	end
	local v = Lighting:GetAttribute(MB.Attribute)
	if typeof(v) == "boolean" then
		return v
	end
	return MB.EnabledByDefault
end

-- Verified overlay flags (src/client): PhoneController sets PhoneOpen / TradesPhoneOpen /
-- RepairModalOpen / TradesRepairModalOpen / UIOverlayOpen; MinimapController sets MapOpen /
-- TradesMapOpen and owns Lighting.TradesMapBlur; IntroController sets TradesIntroOpen /
-- TradesCinematicCamera.
local OVERLAY_ATTRS = {
	"PhoneOpen",
	"TradesPhoneOpen",
	"RepairModalOpen",
	"TradesRepairModalOpen",
	"UIOverlayOpen",
	"MapOpen",
	"TradesMapOpen",
	"TradesIntroOpen",
	"TradesCinematicCamera",
}

local function overlayOpen(): boolean
	for _, name in ipairs(OVERLAY_ATTRS) do
		if localPlayer:GetAttribute(name) == true then
			return true
		end
	end
	local mapBlur = Lighting:FindFirstChild("TradesMapBlur")
	if mapBlur and mapBlur:IsA("BlurEffect") and mapBlur.Enabled and mapBlur.Size > 0.5 then
		return true
	end
	return false
end

local function drivingSpeed(): number
	local char = localPlayer.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local seat = hum and hum.SeatPart
	if not seat or not seat:IsA("VehicleSeat") then
		return 0
	end
	local v = seat.AssemblyLinearVelocity
	return Vector3.new(v.X, 0, v.Z).Magnitude
end

local prevLook: Vector3? = nil
local prevCamPos: Vector3? = nil
local blurSize = 0

-- SETTINGS: when Motion Blur is switched Off, drop the blur to zero immediately.
localPlayer:GetAttributeChangedSignal("TradesSetting_MotionBlur"):Connect(function()
	if not motionBlurSettingOn() then
		blurSize = 0
		motionBlur.Size = 0
		motionBlur.Enabled = false
	end
end)

RunService:BindToRenderStep("TradesMotionBlur", Enum.RenderPriority.Camera.Value + 2, function(rawDt: number)
	local cam = Workspace.CurrentCamera
	if not cam then
		return
	end
	local dt = math.clamp(rawDt, 1 / 240, MB.MaxDt)
	local cf = cam.CFrame
	local look = cf.LookVector
	local pos = cf.Position

	local turnBlur = 0
	local pl = prevLook
	local pp = prevCamPos
	if pl and pp then
		local angle = math.acos(math.clamp(pl:Dot(look), -1, 1))
		local jump = (pos - pp).Magnitude
		if angle <= MB.CutAngleRad and jump <= MB.CutDistance then
			local angVel = angle / dt
			turnBlur = math.clamp((angVel - MB.TurnDeadzone) * MB.TurnGain, 0, MB.TurnMax)
		end
	end
	prevLook = look
	prevCamPos = pos

	local target = 0
	local overlay = overlayOpen()
	if motionBlurEnabled() and not overlay then
		local speed = drivingSpeed()
		local speedAlpha = math.clamp((speed - MB.SpeedDeadzone) / math.max(1, MB.SpeedFull - MB.SpeedDeadzone), 0, 1)
		local speedBlur = speedAlpha * speedAlpha * (3 - 2 * speedAlpha) * MB.SpeedMax
		target = math.min(MB.MaxSize, turnBlur + speedBlur)
	end

	local rate = if target > blurSize then MB.AttackRate else MB.DecayRate
	if overlay or not motionBlurEnabled() then
		rate = MB.OverlayDecayRate
	end
	blurSize += (target - blurSize) * (1 - math.exp(-rate * dt))

	if blurSize < MB.DisableThreshold and target <= 0 then
		-- Idle: park at zero and switch the effect off so no blur pass runs
		blurSize = 0
		if motionBlur.Enabled then
			motionBlur.Enabled = false
			motionBlur.Size = 0
		end
		return
	end
	motionBlur.Size = blurSize
	if not motionBlur.Enabled then
		motionBlur.Enabled = true
	end
end)

print(string.format(
	"[Trades] AtmosphereController ready (day/night %s, start %05.2f, %s, %d static AO rim parts, %d prop AO candidates, %d lamps).",
	if dayNightRunning then "on" else "paused",
	clock,
	currentPreset,
	staticParts,
	propCount,
	#lamps
))
