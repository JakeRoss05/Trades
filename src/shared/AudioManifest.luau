--!strict
-- AudioManifest.luau
-- Central audio asset manifest for TRADES (synced with Sound Guy).
-- Paste each uploaded Roblox rbxassetid:// into its SoundId slot below.
-- Leave SoundId = "" for any clip not yet uploaded — all playback helpers stay cleanly silent
-- with zero fallback placeholders.

local SoundService = game:GetService("SoundService")

export type AudioEntry = {
	Name: string,
	File: string,
	SoundId: string,
	Volume: number,
	Looped: boolean?,
	Vibe: string?,
}

local AudioManifest = {}

--------------------------------------------------------------------------------
-- 4-District Soundtracks (quadrants split at X = 0 and Z = 0)
-- All 4 OGGs are exact sample-aligned wrap-around loops at -12.75 LUFS.
--------------------------------------------------------------------------------
AudioManifest.Districts = {
	NE = {
		Name = "Bustling Town",
		File = "trades_district_01.ogg",
		Vibe = "bright, energetic 100 BPM E major",
		SoundId = "",
		Volume = 1.0,
		Looped = true,
	},
	NW = {
		Name = "Oakwood Hills & Countryside",
		File = "trades_district_02.ogg",
		Vibe = "spacious 90 BPM G major/Lydian",
		SoundId = "",
		Volume = 1.0,
		Looped = true,
	},
	SE = {
		Name = "Industrial Work-Yard",
		File = "trades_district_03.ogg",
		Vibe = "dense, kinetic 104 BPM A Dorian",
		SoundId = "",
		Volume = 0.95,
		Looped = true,
	},
	SW = {
		Name = "Redwood Creek Boulevard",
		File = "trades_district_04.ogg",
		Vibe = "warm 94 BPM F major/D Dorian",
		SoundId = "",
		Volume = 1.0,
		Looped = true,
	},
} :: { [string]: AudioEntry }

--------------------------------------------------------------------------------
-- Pedestrian Voices (mono 3D spatial)
--------------------------------------------------------------------------------
AudioManifest.PedestrianVoices = {
	Chat = {
		{ Name = "PedChat01", File = "trades_ped_chat_01.ogg", SoundId = "", Volume = 0.45 },
		{ Name = "PedChat02", File = "trades_ped_chat_02.ogg", SoundId = "", Volume = 0.45 },
		{ Name = "PedChat03", File = "trades_ped_chat_03.ogg", SoundId = "", Volume = 0.45 },
		{ Name = "PedChat04", File = "trades_ped_chat_04.ogg", SoundId = "", Volume = 0.45 },
	} :: { AudioEntry },
	Panic = {
		{ Name = "PedPanic01", File = "trades_ped_panic_01.ogg", SoundId = "", Volume = 0.65 },
		{ Name = "PedPanic02", File = "trades_ped_panic_02.ogg", SoundId = "", Volume = 0.65 },
		{ Name = "PedPanic03", File = "trades_ped_panic_03.ogg", SoundId = "", Volume = 0.65 },
	} :: { AudioEntry },
}

--------------------------------------------------------------------------------
-- UI & Economy SFX (stereo 2D)
--------------------------------------------------------------------------------
AudioManifest.UI = {
	Click = { Name = "UI Click", File = "trades_ui_click.ogg", SoundId = "", Volume = 0.55 },
	MapOpen = { Name = "Map Open", File = "trades_ui_map_open.ogg", SoundId = "", Volume = 0.6 },
	JobComplete = { Name = "Job Complete", File = "trades_sfx_job_complete.ogg", SoundId = "", Volume = 0.72 },
	PhoneNotif = { Name = "Phone Notification", File = "trades_phone_notif.ogg", SoundId = "", Volume = 0.65 },
	Purchase = { Name = "Tool Shop Purchase", File = "trades_ui_purchase.ogg", SoundId = "", Volume = 0.68 },
	JobAccept = { Name = "Job Accept", File = "trades_job_accept.ogg", SoundId = "", Volume = 0.8 },
	FirmFounded = { Name = "Firm Founded", File = "trades_firm_founded.ogg", SoundId = "", Volume = 0.8 },
} :: { [string]: AudioEntry }

--------------------------------------------------------------------------------
-- Electrical Repair SFX (mono 3D or 2D modal cues)
--------------------------------------------------------------------------------
AudioManifest.Electrical = {
	BreakerSnap = { Name = "MCB Breaker Snap", File = "trades_elec_breaker_snap.ogg", SoundId = "", Volume = 0.75 },
	SparkShort = { Name = "230V Arc Spark", File = "trades_elec_spark_short.ogg", SoundId = "", Volume = 0.68 },
	Hum50Hz = { Name = "UK 50Hz Mains Hum", File = "trades_elec_hum_50hz.ogg", SoundId = "", Volume = 0.35, Looped = true },
	MultimeterBeep = { Name = "Multimeter Continuity Beep", File = "trades_elec_multimeter_beep.ogg", SoundId = "", Volume = 0.65 },
	StepPass = { Name = "Repair Step Pass", File = "trades_step_pass.ogg", SoundId = "", Volume = 0.8 },
} :: { [string]: AudioEntry }

--------------------------------------------------------------------------------
-- Ambience (stereo loops)
--------------------------------------------------------------------------------
AudioManifest.Ambience = {
	IndoorRoom = { Name = "Starter House Room Tone", File = "trades_amb_indoor_room.ogg", SoundId = "", Volume = 0.25, Looped = true },
} :: { [string]: AudioEntry }

--------------------------------------------------------------------------------
-- Player Footsteps (MOD-21): zero-latency single-step one-shots, mono 3D.
-- Played by AmbienceController's footstep block on the exact frame each foot plants.
-- Each surface has several variations; the footstep block picks a non-repeating random clip.
-- Source files live in /workspace/farad-audio/. SoundId stays "" until each clip is uploaded.
--------------------------------------------------------------------------------
AudioManifest.Footsteps = {
	-- Roads, pavements and other hard street surfaces (default surface)
	Tarmac = {
		{ Name = "Footstep Tarmac 01", File = "trades_footstep_tarmac_01.ogg", SoundId = "", Volume = 0.55 },
		{ Name = "Footstep Tarmac 02", File = "trades_footstep_tarmac_02.ogg", SoundId = "", Volume = 0.55 },
		{ Name = "Footstep Tarmac 03", File = "trades_footstep_tarmac_03.ogg", SoundId = "", Volume = 0.55 },
		{ Name = "Footstep Tarmac 04", File = "trades_footstep_tarmac_04.ogg", SoundId = "", Volume = 0.55 },
	} :: { AudioEntry },
	-- Wood, tile and other hard interior floors (also used inside StarterHouseZone)
	Indoor = {
		{ Name = "Footstep Indoor 01", File = "trades_footstep_indoor_01.ogg", SoundId = "", Volume = 0.5 },
		{ Name = "Footstep Indoor 02", File = "trades_footstep_indoor_02.ogg", SoundId = "", Volume = 0.5 },
		{ Name = "Footstep Indoor 03", File = "trades_footstep_indoor_03.ogg", SoundId = "", Volume = 0.5 },
	} :: { AudioEntry },
	-- Grass, soil and other soft natural ground
	Grass = {
		{ Name = "Footstep Grass 01", File = "trades_footstep_grass_01.ogg", SoundId = "", Volume = 0.45 },
		{ Name = "Footstep Grass 02", File = "trades_footstep_grass_02.ogg", SoundId = "", Volume = 0.45 },
		{ Name = "Footstep Grass 03", File = "trades_footstep_grass_03.ogg", SoundId = "", Volume = 0.45 },
	} :: { AudioEntry },
} :: { [string]: { AudioEntry } }

--------------------------------------------------------------------------------
-- Toolbelt & Pegboard Foley (MOD-30): short mono one-shots for holding / holstering a
-- toolbelt tool (keys 1 / 2) and swapping tools at the Starter House pegboard.
-- SoundId stays "" until each clip is uploaded; playback helpers stay silent until then.
--------------------------------------------------------------------------------
AudioManifest.Toolbelt = {
	Equip = { Name = "Toolbelt Equip", File = "trades_tool_equip.ogg", SoundId = "", Volume = 0.8 },
	Holster = { Name = "Toolbelt Holster", File = "trades_tool_holster.ogg", SoundId = "", Volume = 0.8 },
	PegboardSwap = { Name = "Pegboard Tool Swap", File = "trades_pegboard_swap.ogg", SoundId = "", Volume = 0.8 },
	SpannerClink = { Name = "Spanner Clink", File = "trades_spanner_clink.ogg", SoundId = "", Volume = 0.8 },
} :: { [string]: AudioEntry }

--------------------------------------------------------------------------------
-- Safe playback helpers (never error or play placeholder audio when SoundId == "")
--------------------------------------------------------------------------------
function AudioManifest.HasSound(entry: AudioEntry?): boolean
	if not entry then
		return false
	end
	return type(entry.SoundId) == "string" and entry.SoundId ~= ""
end

function AudioManifest.Play2D(entry: AudioEntry?, volumeMult: number?)
	if not entry or not AudioManifest.HasSound(entry) then
		return
	end
	pcall(function()
		local s = Instance.new("Sound")
		s.Name = "TradesSFX_" .. entry.Name
		s.SoundId = entry.SoundId
		s.Volume = entry.Volume * (volumeMult or 1)
		s.Looped = false
		s.Parent = SoundService
		s:Play()
		s.Ended:Connect(function()
			s:Destroy()
		end)
		task.delay(8, function()
			if s.Parent then
				s:Destroy()
			end
		end)
	end)
end

function AudioManifest.Play3D(entry: AudioEntry?, parent: Instance?, volumeMult: number?)
	if not entry or not parent or not AudioManifest.HasSound(entry) then
		return
	end
	pcall(function()
		local s = Instance.new("Sound")
		s.Name = "Trades3D_" .. entry.Name
		s.SoundId = entry.SoundId
		s.Volume = entry.Volume * (volumeMult or 1)
		s.Looped = entry.Looped == true
		s.RollOffMode = Enum.RollOffMode.InverseTapered
		s.RollOffMinDistance = 6
		s.RollOffMaxDistance = 55
		s.Parent = parent
		s:Play()
		if not s.Looped then
			s.Ended:Connect(function()
				s:Destroy()
			end)
			task.delay(8, function()
				if s.Parent then
					s:Destroy()
				end
			end)
		end
	end)
end

return AudioManifest
