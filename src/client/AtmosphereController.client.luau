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

-- Weather modifiers live in AtmosphereConfig.WeatherMods so all tuning is in one place.
type WeatherMod = Config.WeatherMod

local WEATHER: { [string]: WeatherMod } = Config.WeatherMods

local MOD_COLORS = { AtmoColor = true, AtmoDecay = true, CloudTint = true, AmbientTint = true }

local weatherFrom: WeatherMod = WEATHER[Config.DefaultPreset]
local weatherTo: WeatherMod = weatherFrom
local weatherProgress = 1 -- LINEAR progress 0..1 of the current weather crossfade
local weatherBlendStart = 0
local weatherBlendDuration = 0
local basePreset = Config.DefaultPreset
local activeOverride: string? = nil
local currentPreset = Config.DefaultPreset
local blendedMod: { [string]: any } = {}

-- Crossfades weatherFrom -> weatherTo. The linear progress is eased with a cosine
-- (smoothstep-like) curve so every value starts and ends gently, with no snap.
-- Rain, mist, wet roads, clouds and wind all read from this one blended table,
-- so they always move together.
local function blendWeather(out: { [string]: any })
	if weatherBlendDuration > 0 and weatherProgress < 1 then
		weatherProgress = math.clamp((os.clock() - weatherBlendStart) / weatherBlendDuration, 0, 1)
	end
	local t = cosineEase(weatherProgress)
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
local RAINFX = Config.RainFX
local rainTransparency = -1 -- last applied streak transparency (avoid rebuilding the sequence)
rain.Transparency = NumberSequence.new({
	NumberSequenceKeypoint.new(0, RAINFX.DrizzleTransparency),
	NumberSequenceKeypoint.new(0.8, RAINFX.DrizzleTransparency + 0.1),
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
local WET = Config.WetRoads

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
	-- Always land exactly on fully dry / target so a finished crossfade never leaves a residue
	if math.abs(w - lastWetness) < WET.UpdateEpsilon and not (w <= 0 and lastWetness ~= 0) then
		return
	end
	lastWetness = w
	for part, orig in pairs(roadOriginals) do
		if part.Parent then
			part.Reflectance = orig.reflectance + (WET.MaxReflectance - orig.reflectance) * w
			part.Color = orig.color:Lerp(orig.color:Lerp(Color3.new(0, 0, 0), WET.Darken), w)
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

-- Pooled lights stick to the lamp they are lighting (no swapping a live light onto another
-- pole). A lamp that drops out of the nearest-MaxLights set fades out in place, then its
-- light is freed for a new lamp, which fades in from zero. Distance fade toward the pool
-- edge means lamps at the boundary are already dark, so nothing pops as you drive past.
local lampHead: { BasePart? } = {} -- lamp currently owned by each pooled light
local lampLevel: { number } = {} -- smoothed 0..1 fade level of each pooled light
local lampNear: { { head: BasePart, d2: number } } = {} -- reused scratch list
local lampWanted: { [BasePart]: number } = {} -- wanted lamp -> squared distance

local function smoothstepFade(dist: number, edge: number): number
	local start = edge * LAMP.FadeStart
	local t = math.clamp((dist - start) / math.max(1e-3, edge - start), 0, 1)
	return 1 - t * t * (3 - 2 * t)
end

local function updateLamps(focus: Vector3, glow: number, dt: number)
	local count = LAMP.MaxLights
	if glow <= 0.01 then
		for i, l in ipairs(lampLights) do
			if l.Enabled then
				l.Enabled = false
				l.Shadows = false
			end
			lampHead[i] = nil
			lampLevel[i] = 0
		end
		return
	end

	-- Gather lamps inside the pool radius
	table.clear(lampNear)
	local r2 = LAMP.PoolRadius * LAMP.PoolRadius
	for _, h in ipairs(lamps) do
		if h.Parent then
			local dx = h.Position.X - focus.X
			local dz = h.Position.Z - focus.Z
			local d2 = dx * dx + dz * dz
			if d2 < r2 then
				table.insert(lampNear, { head = h, d2 = d2 })
			end
		end
	end
	table.sort(lampNear, function(x, y)
		return x.d2 < y.d2
	end)

	-- Pool edge: the radius, or (if more lamps are near than pool slots) midway between the
	-- last included and first excluded lamp, so the outermost lit lamps are faded out.
	local edge = LAMP.PoolRadius
	if #lampNear > count then
		local dIn = math.sqrt(lampNear[count].d2)
		local dOut = math.sqrt(lampNear[count + 1].d2)
		edge = math.min(edge, (dIn + dOut) * 0.5)
	end

	table.clear(lampWanted)
	local wantCount = math.min(#lampNear, count)
	for i = 1, wantCount do
		lampWanted[lampNear[i].head] = lampNear[i].d2
	end

	local smooth = 1 - math.exp(-LAMP.FadeRate * dt)

	-- Fade owned lights; release lights whose lamp is no longer wanted once faded out
	for i, l in ipairs(lampLights) do
		local head = lampHead[i]
		if head then
			local d2 = lampWanted[head]
			local target = 0
			if d2 ~= nil and head.Parent then
				target = smoothstepFade(math.sqrt(d2), edge)
			end
			local level = lampLevel[i] or 0
			level += (target - level) * smooth
			if target == 0 and level <= 0.02 then
				level = 0
				lampHead[i] = nil
				l.Enabled = false
				l.Shadows = false
			end
			lampLevel[i] = level
		end
	end

	-- Give free lights to wanted lamps that have none yet (they fade in from zero)
	for i = 1, wantCount do
		local head = lampNear[i].head
		local owned = false
		for sIdx = 1, count do
			if lampHead[sIdx] == head then
				owned = true
				break
			end
		end
		if not owned then
			for sIdx = 1, count do
				if lampHead[sIdx] == nil then
					lampHead[sIdx] = head
					lampLevel[sIdx] = 0
					lampLights[sIdx].Parent = head
					break
				end
			end
		end
	end

	-- Shadow budget: only the ShadowBudget nearest lit lamps may cast shadows
	local shadowCut = math.huge
	if glow > 0.6 and LAMP.ShadowBudget > 0 and #lampNear >= LAMP.ShadowBudget then
		shadowCut = lampNear[math.min(LAMP.ShadowBudget, #lampNear)].d2
	elseif glow > 0.6 and LAMP.ShadowBudget > 0 then
		shadowCut = math.huge
	end

	local shadowCasters = 0
	for i, l in ipairs(lampLights) do
		local head = lampHead[i]
		local level = lampLevel[i] or 0
		if head and level > 0.005 then
			if l.Parent ~= head then
				l.Parent = head
			end
			l.Color = LAMP.Color
			l.Range = LAMP.Range
			l.Brightness = LAMP.Brightness * glow * level
			l.Enabled = true
			local d2 = lampWanted[head]
			-- Hard cap: never more than ShadowBudget (<= 2) shadow-casting lamps
			local wantsShadow = d2 ~= nil and d2 <= shadowCut and glow > 0.6 and level > 0.5
			if wantsShadow and shadowCasters < LAMP.ShadowBudget then
				shadowCasters += 1
				l.Shadows = true
			else
				l.Shadows = false
			end
		elseif l.Enabled and (not head or level <= 0.005) then
			if not head then
				l.Enabled = false
				l.Shadows = false
			else
				l.Brightness = 0
			end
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
	local amb = Color3.new(
		math.min(1, k.Ambient.R * ambMul),
		math.min(1, k.Ambient.G * ambMul),
		math.min(1, k.Ambient.B * ambMul)
	)
	local outAmb = Color3.new(
		math.min(1, k.OutdoorAmbient.R * ambMul),
		math.min(1, k.OutdoorAmbient.G * ambMul),
		math.min(1, k.OutdoorAmbient.B * ambMul)
	)
	-- Overcast / rain: nudge the fill toward cool silver (mix is blended, so it crossfades too)
	local tintMix = m.AmbientTintMix
	if tintMix > 0 then
		amb = amb:Lerp(m.AmbientTint, tintMix)
		outAmb = outAmb:Lerp(m.AmbientTint, tintMix)
	end
	Lighting.Ambient = amb
	Lighting.OutdoorAmbient = outAmb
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

	rain.Rate = RAINFX.MaxRate * m.Rain
	-- Keep the emitter enabled so existing drops finish their lifetime instead of vanishing
	if not rain.Enabled then
		rain.Enabled = true
	end
	rain.Acceleration = WIND_DIR * m.WindSpeed * 1.6
	-- Streaks get slightly more opaque as rain builds (drizzle crisp, heavy rain denser)
	if m.Rain > 0.005 then
		local tr = RAINFX.DrizzleTransparency + (RAINFX.HeavyTransparency - RAINFX.DrizzleTransparency) * math.clamp(m.Rain, 0, 1)
		if math.abs(tr - rainTransparency) > 0.01 then
			rainTransparency = tr
			rain.Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, tr),
				NumberSequenceKeypoint.new(0.8, math.min(1, tr + 0.1)),
				NumberSequenceKeypoint.new(1, 1),
			})
		end
	end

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
	weatherProgress = 0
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

-- Nil-safe reader for server-driven weather overrides on Workspace (e.g. Met Warning storms).
-- Returns a valid preset name, or nil when unset / "" / unknown so normal weather resumes.
local function readWeatherOverride(): string?
	local attrName = Config.Attributes.WeatherOverride
	if typeof(attrName) ~= "string" or attrName == "" then
		return nil
	end
	local raw = workspace:GetAttribute(attrName)
	if typeof(raw) ~= "string" or raw == "" then
		return nil
	end
	if WEATHER[raw] then
		return raw
	end
	return nil
end

local function syncWeatherOverride()
	local overrideName = readWeatherOverride()
	if overrideName == activeOverride then
		return
	end
	activeOverride = overrideName
	local targetPreset = overrideName or basePreset
	if targetPreset ~= currentPreset and WEATHER[targetPreset] then
		transitionTo(targetPreset)
	end
end

-- Respect any active server override immediately on join, while keeping basePreset for restore
activeOverride = readWeatherOverride()
currentPreset = activeOverride or basePreset

Lighting:SetAttribute(Config.Attributes.DayNight, dayNightRunning)
Lighting:SetAttribute(Config.Attributes.Weather, currentPreset)
weatherFrom = WEATHER[currentPreset]
weatherTo = weatherFrom
weatherProgress = 1
applyCombined()

workspace:GetAttributeChangedSignal(Config.Attributes.WeatherOverride):Connect(syncWeatherOverride)

Lighting:GetAttributeChangedSignal(Config.Attributes.Weather):Connect(function()
	local v = Lighting:GetAttribute(Config.Attributes.Weather)
	if typeof(v) == "string" and WEATHER[v] then
		if activeOverride == nil then
			basePreset = v
			if v ~= currentPreset then
				transitionTo(v)
			end
		elseif v ~= activeOverride then
			-- Server override is active; remember desired base preset for when override clears
			basePreset = v
			Lighting:SetAttribute(Config.Attributes.Weather, currentPreset)
		end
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
			local idx = table.find(order, basePreset) or 1
			local nextName = order[(idx % #order) + 1]
			basePreset = nextName
			if activeOverride == nil then
				transitionTo(nextName)
				print("[Trades] Weather -> " .. nextName)
			else
				print("[Trades] Base weather queued -> " .. nextName .. " (override active: " .. activeOverride .. ")")
			end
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
		local lampDt = math.min(lampAccum, 0.5)
		lampAccum = 0
		updateLamps(camPos, currentLampGlow, lampDt)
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
