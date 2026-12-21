--!strict
-- AtmosphereConfig.luau
-- Shared tuning for the Trades stylized-realistic Ambient Occlusion & World Atmosphere pass.
-- Look target: warm, sunny, bright natural Mediterranean / California light that is never blown out,
-- soft sun-accurate shadows, warm-neutral (never cold blue-black) shadow fill, soft warm-charcoal
-- procedural contact AO, and painterly coastal aerial perspective that keeps Roblox's crisp blocky
-- silhouettes and lively colours.

export type State = {
	ClockTime: number,
	Brightness: number,
	Exposure: number,
	Ambient: Color3,
	OutdoorAmbient: Color3,
	ColorShiftTop: Color3,
	ColorShiftBottom: Color3,
	DiffuseScale: number,
	SpecularScale: number,
	ShadowSoftness: number,

	AtmoDensity: number,
	AtmoOffset: number,
	AtmoColor: Color3,
	AtmoDecay: Color3,
	AtmoGlare: number,
	AtmoHaze: number,

	CloudCover: number,
	CloudDensity: number,
	CloudColor: Color3,
	WindSpeed: number,

	CCBrightness: number,
	CCContrast: number,
	CCSaturation: number,
	CCTint: Color3,

	BloomIntensity: number,
	BloomSize: number,
	BloomThreshold: number,

	SunRaysIntensity: number,
	SunRaysSpread: number,

	DofFarIntensity: number,

	Rain: number, -- 0..1 rain particle intensity
	Mist: number, -- 0..1 coastal mist sheet opacity
	Wetness: number, -- 0..1 wet-road sheen
}

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

local AtmosphereConfig = {}

AtmosphereConfig.DefaultPreset = "ClearGoldenHour"

AtmosphereConfig.PresetOrder = { "ClearGoldenHour", "BreezyOvercast", "CoastalMist", "LightDrizzle", "HeavyRain" }

AtmosphereConfig.TransitionSeconds = 5

-- Static lighting values shared by every preset (sun arc / shadow tech)
AtmosphereConfig.Lighting = {
	GeographicLatitude = 36, -- Mediterranean / California sun angle
	ShadowSoftness = 0.37, -- soft shadows (Jake: 0.34-0.40), still cast strictly from the sun
}

AtmosphereConfig.Presets = {
	ClearGoldenHour = {
		ClockTime = 15.5,
		Brightness = 2.8,
		Exposure = 0.05,
		Ambient = rgb(104, 97, 90),
		OutdoorAmbient = rgb(140, 131, 121),
		ColorShiftTop = rgb(255, 241, 218),
		ColorShiftBottom = rgb(74, 64, 56),
		DiffuseScale = 0.72,
		SpecularScale = 0.78,
		ShadowSoftness = 0.37,

		AtmoDensity = 0.27,
		AtmoOffset = 0.18,
		AtmoColor = rgb(206, 213, 224),
		AtmoDecay = rgb(214, 188, 156),
		AtmoGlare = 0.35,
		AtmoHaze = 1.5,

		CloudCover = 0.42,
		CloudDensity = 0.55,
		CloudColor = rgb(255, 250, 242),
		WindSpeed = 4,

		CCBrightness = 0.0,
		CCContrast = 0.08,
		CCSaturation = 0.08,
		CCTint = rgb(255, 250, 242),

		BloomIntensity = 0.22,
		BloomSize = 22,
		BloomThreshold = 2.1,

		SunRaysIntensity = 0.045,
		SunRaysSpread = 0.85,

		DofFarIntensity = 0.07,

		Rain = 0,
		Mist = 0,
		Wetness = 0,
	} :: State,

	BreezyOvercast = {
		ClockTime = 14.6,
		Brightness = 2.2,
		Exposure = 0.08,
		Ambient = rgb(118, 114, 108),
		OutdoorAmbient = rgb(150, 146, 140),
		ColorShiftTop = rgb(250, 244, 234),
		ColorShiftBottom = rgb(80, 76, 72),
		DiffuseScale = 0.85,
		SpecularScale = 0.6,
		ShadowSoftness = 0.6,

		AtmoDensity = 0.32,
		AtmoOffset = 0.2,
		AtmoColor = rgb(204, 208, 214),
		AtmoDecay = rgb(176, 180, 188),
		AtmoGlare = 0.05,
		AtmoHaze = 1.8,

		CloudCover = 0.78,
		CloudDensity = 0.62,
		CloudColor = rgb(236, 236, 234),
		WindSpeed = 16,

		CCBrightness = 0.0,
		CCContrast = 0.04,
		CCSaturation = 0.02,
		CCTint = rgb(252, 250, 246),

		BloomIntensity = 0.14,
		BloomSize = 20,
		BloomThreshold = 2.2,

		SunRaysIntensity = 0.01,
		SunRaysSpread = 0.9,

		DofFarIntensity = 0.06,

		Rain = 0,
		Mist = 0,
		Wetness = 0.1,
	} :: State,

	CoastalMist = {
		ClockTime = 9.2,
		Brightness = 2.3,
		Exposure = 0.08,
		Ambient = rgb(120, 116, 110),
		OutdoorAmbient = rgb(156, 152, 146),
		ColorShiftTop = rgb(255, 246, 232),
		ColorShiftBottom = rgb(86, 82, 78),
		DiffuseScale = 0.85,
		SpecularScale = 0.62,
		ShadowSoftness = 0.55,

		AtmoDensity = 0.42,
		AtmoOffset = 0.1,
		AtmoColor = rgb(214, 216, 218),
		AtmoDecay = rgb(196, 194, 190),
		AtmoGlare = 0.2,
		AtmoHaze = 2.6,

		CloudCover = 0.6,
		CloudDensity = 0.5,
		CloudColor = rgb(244, 242, 238),
		WindSpeed = 5,

		CCBrightness = 0.01,
		CCContrast = 0.02,
		CCSaturation = 0.0,
		CCTint = rgb(255, 252, 246),

		BloomIntensity = 0.2,
		BloomSize = 26,
		BloomThreshold = 2.0,

		SunRaysIntensity = 0.03,
		SunRaysSpread = 0.9,

		DofFarIntensity = 0.1,

		Rain = 0,
		Mist = 1,
		Wetness = 0.15,
	} :: State,

	LightDrizzle = {
		ClockTime = 15.0,
		Brightness = 2.1,
		Exposure = 0.06,
		Ambient = rgb(112, 109, 104),
		OutdoorAmbient = rgb(142, 139, 134),
		ColorShiftTop = rgb(246, 242, 236),
		ColorShiftBottom = rgb(76, 73, 70),
		DiffuseScale = 0.82,
		SpecularScale = 0.85,
		ShadowSoftness = 0.62,

		AtmoDensity = 0.36,
		AtmoOffset = 0.16,
		AtmoColor = rgb(196, 202, 210),
		AtmoDecay = rgb(164, 170, 180),
		AtmoGlare = 0.04,
		AtmoHaze = 2.0,

		CloudCover = 0.85,
		CloudDensity = 0.66,
		CloudColor = rgb(222, 222, 222),
		WindSpeed = 14,

		CCBrightness = 0.0,
		CCContrast = 0.05,
		CCSaturation = 0.03,
		CCTint = rgb(248, 249, 250),

		BloomIntensity = 0.16,
		BloomSize = 20,
		BloomThreshold = 2.1,

		SunRaysIntensity = 0.0,
		SunRaysSpread = 0.8,

		DofFarIntensity = 0.06,

		Rain = 0.4,
		Mist = 0.25,
		Wetness = 0.6,
	} :: State,

	HeavyRain = {
		ClockTime = 15.3,
		Brightness = 1.8,
		Exposure = 0.04,
		Ambient = rgb(100, 98, 95),
		OutdoorAmbient = rgb(126, 124, 121),
		ColorShiftTop = rgb(238, 238, 238),
		ColorShiftBottom = rgb(68, 66, 64),
		DiffuseScale = 0.8,
		SpecularScale = 0.95,
		ShadowSoftness = 0.7,

		AtmoDensity = 0.44,
		AtmoOffset = 0.12,
		AtmoColor = rgb(176, 182, 190),
		AtmoDecay = rgb(140, 146, 156),
		AtmoGlare = 0.0,
		AtmoHaze = 2.5,

		CloudCover = 0.96,
		CloudDensity = 0.78,
		CloudColor = rgb(188, 190, 194),
		WindSpeed = 28,

		CCBrightness = -0.01,
		CCContrast = 0.07,
		CCSaturation = -0.02,
		CCTint = rgb(244, 246, 248),

		BloomIntensity = 0.18,
		BloomSize = 22,
		BloomThreshold = 2.0,

		SunRaysIntensity = 0.0,
		SunRaysSpread = 0.8,

		DofFarIntensity = 0.08,

		Rain = 1,
		Mist = 0.35,
		Wetness = 1,
	} :: State,
} :: { [string]: State }

-- Always-on day/night cycle (enabled by default; 20 real minutes per full 24h cycle)
AtmosphereConfig.DayNight = {
	EnabledByDefault = true,
	DayLengthMinutes = 20, -- 1200 real seconds per full 24h cycle
	StartClockTime = 9.0, -- players always spawn into bright morning
	UpdateInterval = 1 / 30, -- unified lighting pass rate (smooth, low overhead)
	NightCloudColor = rgb(58, 62, 78),
}

-- Cyclic 24h time-of-day keyframes (clear-sky baseline). Interpolated with cosine easing and
-- wrapped across 0h/24h. Weather presets then modulate this baseline.
export type Keyframe = {
	Time: number,
	Brightness: number,
	Exposure: number,
	Ambient: Color3,
	OutdoorAmbient: Color3,
	ColorShiftTop: Color3,
	ColorShiftBottom: Color3,
	DiffuseScale: number,
	SpecularScale: number,
	ShadowSoftness: number,
	AtmoDensity: number,
	AtmoOffset: number,
	AtmoColor: Color3,
	AtmoDecay: Color3,
	AtmoGlare: number,
	AtmoHaze: number,
	CloudCover: number,
	CloudDensity: number,
	CloudColor: Color3,
	CCBrightness: number,
	CCContrast: number,
	CCSaturation: number,
	CCTint: Color3,
	BloomIntensity: number,
	BloomSize: number,
	BloomThreshold: number,
	SunRaysIntensity: number,
	SunRaysSpread: number,
	DofFarIntensity: number,
	AOStrength: number, -- contact AO crispness for this time of day
}

local function kf(t: number, v: { [string]: any }): Keyframe
	v.Time = t
	return v :: any
end

AtmosphereConfig.TimeKeyframes = {
	-- Deep night: cool moonlit slate-blue fill, readable, never pitch-black
	kf(0.0, {
		Brightness = 1.1, Exposure = 0.32,
		Ambient = rgb(80, 90, 112), OutdoorAmbient = rgb(104, 116, 142),
		ColorShiftTop = rgb(196, 210, 240), ColorShiftBottom = rgb(52, 58, 76),
		DiffuseScale = 0.7, SpecularScale = 0.6, ShadowSoftness = 0.5,
		AtmoDensity = 0.3, AtmoOffset = 0.15, AtmoColor = rgb(120, 132, 160), AtmoDecay = rgb(70, 80, 108),
		AtmoGlare = 0.0, AtmoHaze = 1.6,
		CloudCover = 0.4, CloudDensity = 0.45, CloudColor = rgb(70, 76, 96),
		CCBrightness = 0.0, CCContrast = 0.06, CCSaturation = 0.02, CCTint = rgb(226, 234, 250),
		BloomIntensity = 0.34, BloomSize = 24, BloomThreshold = 1.7,
		SunRaysIntensity = 0.0, SunRaysSpread = 0.8, DofFarIntensity = 0.06,
		AOStrength = 0.45,
	}),
	kf(5.0, {
		Brightness = 1.15, Exposure = 0.3,
		Ambient = rgb(82, 92, 114), OutdoorAmbient = rgb(108, 118, 144),
		ColorShiftTop = rgb(204, 210, 236), ColorShiftBottom = rgb(54, 58, 76),
		DiffuseScale = 0.7, SpecularScale = 0.6, ShadowSoftness = 0.5,
		AtmoDensity = 0.32, AtmoOffset = 0.14, AtmoColor = rgb(132, 140, 166), AtmoDecay = rgb(92, 92, 118),
		AtmoGlare = 0.05, AtmoHaze = 1.8,
		CloudCover = 0.4, CloudDensity = 0.45, CloudColor = rgb(84, 86, 106),
		CCBrightness = 0.0, CCContrast = 0.06, CCSaturation = 0.03, CCTint = rgb(232, 234, 248),
		BloomIntensity = 0.32, BloomSize = 24, BloomThreshold = 1.75,
		SunRaysIntensity = 0.0, SunRaysSpread = 0.8, DofFarIntensity = 0.07,
		AOStrength = 0.5,
	}),
	-- Crisp dawn (05:30-07:30): soft rose-peach horizon, gentle morning haze
	kf(6.25, {
		Brightness = 1.9, Exposure = 0.12,
		Ambient = rgb(104, 98, 104), OutdoorAmbient = rgb(142, 132, 136),
		ColorShiftTop = rgb(255, 214, 196), ColorShiftBottom = rgb(78, 66, 74),
		DiffuseScale = 0.72, SpecularScale = 0.7, ShadowSoftness = 0.45,
		AtmoDensity = 0.34, AtmoOffset = 0.1, AtmoColor = rgb(214, 196, 200), AtmoDecay = rgb(236, 176, 160),
		AtmoGlare = 0.45, AtmoHaze = 2.2,
		CloudCover = 0.42, CloudDensity = 0.5, CloudColor = rgb(250, 222, 214),
		CCBrightness = 0.0, CCContrast = 0.06, CCSaturation = 0.06, CCTint = rgb(255, 242, 236),
		BloomIntensity = 0.26, BloomSize = 24, BloomThreshold = 1.95,
		SunRaysIntensity = 0.05, SunRaysSpread = 0.9, DofFarIntensity = 0.08,
		AOStrength = 0.75,
	}),
	-- Bright morning (07:30-11:00), 09:00 spawn: fresh, clear, warm-natural daylight
	kf(9.0, {
		Brightness = 2.75, Exposure = 0.05,
		Ambient = rgb(106, 102, 98), OutdoorAmbient = rgb(146, 140, 132),
		ColorShiftTop = rgb(255, 246, 230), ColorShiftBottom = rgb(76, 70, 64),
		DiffuseScale = 0.74, SpecularScale = 0.76, ShadowSoftness = 0.36,
		AtmoDensity = 0.26, AtmoOffset = 0.18, AtmoColor = rgb(206, 216, 228), AtmoDecay = rgb(196, 196, 190),
		AtmoGlare = 0.2, AtmoHaze = 1.4,
		CloudCover = 0.4, CloudDensity = 0.52, CloudColor = rgb(255, 252, 248),
		CCBrightness = 0.0, CCContrast = 0.08, CCSaturation = 0.08, CCTint = rgb(255, 252, 246),
		BloomIntensity = 0.2, BloomSize = 22, BloomThreshold = 2.1,
		SunRaysIntensity = 0.035, SunRaysSpread = 0.85, DofFarIntensity = 0.06,
		AOStrength = 1.0,
	}),
	-- Warm midday / afternoon (11:00-16:00)
	kf(13.0, {
		Brightness = 2.85, Exposure = 0.03,
		Ambient = rgb(108, 104, 98), OutdoorAmbient = rgb(148, 142, 132),
		ColorShiftTop = rgb(255, 248, 236), ColorShiftBottom = rgb(76, 70, 64),
		DiffuseScale = 0.74, SpecularScale = 0.78, ShadowSoftness = 0.35,
		AtmoDensity = 0.25, AtmoOffset = 0.2, AtmoColor = rgb(204, 216, 230), AtmoDecay = rgb(188, 196, 204),
		AtmoGlare = 0.15, AtmoHaze = 1.3,
		CloudCover = 0.4, CloudDensity = 0.52, CloudColor = rgb(255, 253, 250),
		CCBrightness = 0.0, CCContrast = 0.08, CCSaturation = 0.08, CCTint = rgb(255, 253, 248),
		BloomIntensity = 0.2, BloomSize = 22, BloomThreshold = 2.15,
		SunRaysIntensity = 0.03, SunRaysSpread = 0.85, DofFarIntensity = 0.06,
		AOStrength = 1.0,
	}),
	kf(16.0, {
		Brightness = 2.8, Exposure = 0.05,
		Ambient = rgb(106, 100, 94), OutdoorAmbient = rgb(144, 136, 126),
		ColorShiftTop = rgb(255, 240, 214), ColorShiftBottom = rgb(76, 68, 60),
		DiffuseScale = 0.72, SpecularScale = 0.78, ShadowSoftness = 0.37,
		AtmoDensity = 0.27, AtmoOffset = 0.18, AtmoColor = rgb(208, 212, 222), AtmoDecay = rgb(214, 190, 158),
		AtmoGlare = 0.32, AtmoHaze = 1.5,
		CloudCover = 0.42, CloudDensity = 0.55, CloudColor = rgb(255, 248, 238),
		CCBrightness = 0.0, CCContrast = 0.08, CCSaturation = 0.08, CCTint = rgb(255, 249, 240),
		BloomIntensity = 0.22, BloomSize = 22, BloomThreshold = 2.1,
		SunRaysIntensity = 0.045, SunRaysSpread = 0.85, DofFarIntensity = 0.07,
		AOStrength = 1.0,
	}),
	-- Golden-hour sunset (16:00-18:45): rich amber-gold sun, warm horizon glare
	kf(17.6, {
		Brightness = 2.55, Exposure = 0.06,
		Ambient = rgb(108, 96, 86), OutdoorAmbient = rgb(146, 128, 110),
		ColorShiftTop = rgb(255, 214, 160), ColorShiftBottom = rgb(82, 64, 52),
		DiffuseScale = 0.7, SpecularScale = 0.8, ShadowSoftness = 0.38,
		AtmoDensity = 0.3, AtmoOffset = 0.12, AtmoColor = rgb(222, 200, 184), AtmoDecay = rgb(240, 170, 110),
		AtmoGlare = 0.6, AtmoHaze = 1.8,
		CloudCover = 0.44, CloudDensity = 0.56, CloudColor = rgb(255, 222, 186),
		CCBrightness = 0.0, CCContrast = 0.09, CCSaturation = 0.1, CCTint = rgb(255, 240, 220),
		BloomIntensity = 0.26, BloomSize = 24, BloomThreshold = 2.0,
		SunRaysIntensity = 0.08, SunRaysSpread = 0.9, DofFarIntensity = 0.07,
		AOStrength = 0.95,
	}),
	-- Dusk / twilight (18:45-20:30): warm-to-indigo transition
	kf(19.3, {
		Brightness = 1.7, Exposure = 0.16,
		Ambient = rgb(92, 90, 106), OutdoorAmbient = rgb(122, 116, 132),
		ColorShiftTop = rgb(246, 196, 176), ColorShiftBottom = rgb(64, 58, 72),
		DiffuseScale = 0.7, SpecularScale = 0.68, ShadowSoftness = 0.45,
		AtmoDensity = 0.33, AtmoOffset = 0.1, AtmoColor = rgb(176, 166, 186), AtmoDecay = rgb(214, 146, 132),
		AtmoGlare = 0.35, AtmoHaze = 2.0,
		CloudCover = 0.42, CloudDensity = 0.52, CloudColor = rgb(214, 176, 176),
		CCBrightness = 0.0, CCContrast = 0.07, CCSaturation = 0.06, CCTint = rgb(246, 232, 236),
		BloomIntensity = 0.3, BloomSize = 24, BloomThreshold = 1.85,
		SunRaysIntensity = 0.03, SunRaysSpread = 0.9, DofFarIntensity = 0.07,
		AOStrength = 0.65,
	}),
	kf(20.5, {
		Brightness = 1.15, Exposure = 0.3,
		Ambient = rgb(80, 90, 112), OutdoorAmbient = rgb(104, 116, 142),
		ColorShiftTop = rgb(198, 210, 240), ColorShiftBottom = rgb(52, 58, 76),
		DiffuseScale = 0.7, SpecularScale = 0.6, ShadowSoftness = 0.5,
		AtmoDensity = 0.3, AtmoOffset = 0.15, AtmoColor = rgb(122, 132, 160), AtmoDecay = rgb(74, 82, 110),
		AtmoGlare = 0.02, AtmoHaze = 1.6,
		CloudCover = 0.4, CloudDensity = 0.45, CloudColor = rgb(72, 78, 98),
		CCBrightness = 0.0, CCContrast = 0.06, CCSaturation = 0.02, CCTint = rgb(226, 234, 250),
		BloomIntensity = 0.34, BloomSize = 24, BloomThreshold = 1.7,
		SunRaysIntensity = 0.0, SunRaysSpread = 0.8, DofFarIntensity = 0.06,
		AOStrength = 0.45,
	}),
} :: { Keyframe }

-- Streetlamp ramp (hours): on 18:15 -> 19:30, off 05:45 -> 07:00
AtmosphereConfig.LampSchedule = {
	OnStart = 18.25,
	OnEnd = 19.5,
	OffStart = 5.75,
	OffEnd = 7.0,
}

-- Starter House interior light: pops warmly at dusk/night, gentle by day
AtmosphereConfig.StarterHouse = {
	DayBrightness = 0.7,
	NightBrightness = 2.3,
}

-- Procedural contact ambient occlusion
AtmosphereConfig.AO = {
	Color = rgb(46, 38, 32), -- soft warm charcoal
	-- Static building / landmark base rims
	RimWidth = 3.2, -- studs the rim extends outward from the base
	RimSteps = 3, -- stepped bands per side (inner darkest -> outer faintest)
	RimInnerTransparency = 0.62,
	RimOuterTransparency = 0.93,
	RimLift = 0.035, -- above the supporting surface, avoids z-fighting
	RimThickness = 0.04,
	MaxStaticRims = 3600, -- safety cap on parts (~12 thin bands per building)
	-- Pooled prop / vehicle contact shadows
	PoolRadius = 150, -- studs around the camera
	PoolInterval = 0.3, -- seconds between pool refreshes
	MaxPropShadows = 40,
	MaxVehicleShadows = 14,
}

-- Distance-pooled dusk/night streetlamp glow
AtmosphereConfig.Lamps = {
	PoolRadius = 220,
	MaxLights = 18,
	ShadowBudget = 2, -- nearest lamps allowed to cast shadows at night
	Range = 30,
	Brightness = 1.6,
	Color = rgb(255, 214, 160),
}

-- Non-conflicting debug keys (existing binds: Space, Enter, Esc, M, N, Backspace, K, F, G, H, R, V, J, Alt, Shift, WASD)
AtmosphereConfig.DebugKeys = {
	Enabled = true,
	RequireShift = true, -- hold Shift + key
	CycleWeather = Enum.KeyCode.O, -- Shift+O cycles the 5 presets (Shift+P = Studio Freecam; K = music, J = wiring test)
	ToggleDayNight = Enum.KeyCode.L, -- Shift+L pauses/resumes the day/night cycle
}

-- Attributes others can set (on Lighting) to drive the system without touching UI:
--   Lighting:SetAttribute("TradesWeather", "HeavyRain")
--   Lighting:SetAttribute("TradesDayNight", true)
--   Lighting:SetAttribute("TradesClockTime", 17.6) -- jump to a time of day (0-24)
AtmosphereConfig.Attributes = {
	Weather = "TradesWeather",
	DayNight = "TradesDayNight",
	ClockTime = "TradesClockTime",
}

-- Subtle cinematic motion blur (camera turns + fast driving), suppressed while any UI overlay is open
AtmosphereConfig.MotionBlur = {
	EnabledByDefault = true,
	Attribute = "TradesMotionBlur", -- optional boolean on Lighting (nil = EnabledByDefault)

	-- Camera turn component
	TurnDeadzone = 0.35, -- rad/s below which turning adds no blur
	TurnGain = 3.2, -- BlurEffect.Size per rad/s above the deadzone
	TurnMax = 6.0, -- max turn contribution
	CutAngleRad = 1.0, -- single-frame angular delta above this = camera cut, skip turn impulse
	CutDistance = 25, -- studs; single-frame camera jump above this = teleport/cut

	-- Driving speed component
	SpeedDeadzone = 32, -- studs/s; walking / slow cruising = no speed blur
	SpeedFull = 100, -- studs/s at which speed blur reaches its max
	SpeedMax = 3.0, -- max speed contribution

	MaxSize = 8.0, -- combined cap
	AttackRate = 14, -- exponential smoothing rate when blur increases (snappy)
	DecayRate = 7, -- smoothing rate when blur decreases (smooth release)
	OverlayDecayRate = 18, -- quick release when a UI overlay opens
	DisableThreshold = 0.06, -- below this Size = 0 and Enabled = false (no GPU pass)
	MaxDt = 0.1,
}

return AtmosphereConfig
