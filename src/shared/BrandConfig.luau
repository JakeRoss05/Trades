--!strict
-- BrandConfig.luau
-- Single source of truth for TRADES branding across the whole game (opening title screen,
-- full [M] map header, Trade Van livery, Engineering HQ & Auto Repair Bay signage).
--
-- HOW TO ADD THE REAL LOGO (Jake):
--   1. Upload the white-on-transparent TRADES logo PNG to Roblox (Studio: Asset Manager -> Import).
--   2. Copy its asset id and paste it into BrandConfig.LogoWhiteId as "rbxassetid://123456789".
--   3. Do the same with the black-on-transparent logo for BrandConfig.LogoBlackId.
--   While an id is "" every surface shows ONLY clean, minimal bold TRADES typography
--   (GothamBlack wordmark), so the game stays cleanly branded before any upload.
--
-- HOW TO USE THE KEY ART:
--   Upload /workspace/trades-branding/slide-*.png and paste each id into OpeningSlides[n].ImageId.
--   Slides with an ImageId play a slow Ken Burns zoom/pan crossfade over the artwork; slides with
--   ImageId == "" glide a live cinematic 3D camera across the real world instead.

local BrandConfig = {}

BrandConfig.GameName = "TRADES"
BrandConfig.Tagline = "BUILD · WIRE · DRIVE · GROW"
BrandConfig.IntroLine = "Start with a van and a toolkit. Wire the city, build your business, own the block."

-- Paste Roblox asset ids here ("rbxassetid://...")
BrandConfig.LogoWhiteId = "" -- white logo on transparent: dark frosted opening screen + full map header
BrandConfig.LogoBlackId = "" -- black logo on transparent: white Trade Van side panels + rear doors

export type OpeningSlide = {
	ImageId: string,
	Title: string,
	Subtitle: string,
	CameraFrom: Vector3,
	CameraLookAt: Vector3,
	-- Optional end pose for the slow glide (defaults to a gentle push toward CameraLookAt)
	CameraTo: Vector3?,
	CameraLookAtTo: Vector3?,
	FieldOfView: number?,
}

-- Terrain heights used below (MapCatalog.GetTerrainHeight):
--   Oakwood Ridge Overlook (-840, -760) = 44.0 · Northgate Substation (590, -715) = 38.1
--   Downtown HQ (85, -140) = 1.5 · High Street / Trade Van (9, 44) = 1.7
BrandConfig.OpeningSlides = {
	{
		ImageId = "", -- trades-branding/slide-1-electrician-van.png
		Title = "OAKWOOD HILLS",
		Subtitle = "GOLDEN HOUR",
		CameraFrom = Vector3.new(-905, 80, -845),
		CameraLookAt = Vector3.new(-120, 14, -140),
		CameraTo = Vector3.new(-872, 73, -806),
		CameraLookAtTo = Vector3.new(-90, 12, -110),
		FieldOfView = 58,
	},
	{
		ImageId = "", -- trades-branding/slide-2-substation-twilight.png
		Title = "NORTHGATE 132KV SUBSTATION",
		Subtitle = "HIGH VOLTAGE",
		CameraFrom = Vector3.new(512, 66, -612),
		CameraLookAt = Vector3.new(596, 50, -722),
		CameraTo = Vector3.new(540, 61, -636),
		CameraLookAtTo = Vector3.new(592, 49, -720),
		FieldOfView = 55,
	},
	{
		ImageId = "", -- trades-branding/slide-3-workshop-city.png
		Title = "DOWNTOWN & HIGH STREET",
		Subtitle = "LIVE TRAFFIC",
		CameraFrom = Vector3.new(-58, 40, 128),
		CameraLookAt = Vector3.new(40, 30, -120),
		CameraTo = Vector3.new(-34, 33, 92),
		CameraLookAtTo = Vector3.new(46, 26, -120),
		FieldOfView = 62,
	},
	{
		ImageId = "",
		Title = "HIGH STREET",
		Subtitle = "YOUR TRADES VAN",
		CameraFrom = Vector3.new(-21, 11.5, 76),
		CameraLookAt = Vector3.new(9, 6.2, 45),
		CameraTo = Vector3.new(-11, 9.6, 68),
		CameraLookAtTo = Vector3.new(9, 6.0, 44),
		FieldOfView = 50,
	},
} :: { OpeningSlide }

BrandConfig.Colours = {
	White = Color3.fromRGB(245, 247, 250),
	Ink = Color3.fromRGB(16, 18, 22),
	Amber = Color3.fromRGB(255, 196, 64),
}

--- Normalises "", "123", "rbxassetid://123" or "http://www.roblox.com/asset/?id=123" into a usable content id.
function BrandConfig.NormalizeAssetId(id: string?): string
	if id == nil then
		return ""
	end
	local trimmed = string.gsub(id, "^%s*(.-)%s*$", "%1")
	if trimmed == "" then
		return ""
	end
	if string.match(trimmed, "^%d+$") then
		return "rbxassetid://" .. trimmed
	end
	return trimmed
end

--------------------------------------------------------------------------------
-- Logo lockup builder (works in ScreenGuis and SurfaceGuis)
--------------------------------------------------------------------------------

export type LogoOptions = {
	variant: ("white" | "black")?, -- which uploaded logo / fallback colour to use
	showTagline: boolean?,
	name: string?,
}

--- Builds the TRADES logo lockup inside "parent".
--- Returns the container (a Frame sized by the caller). Uses Jake's uploaded logo image
--- (ScaleType.Fit) when the matching BrandConfig id is set; otherwise renders ONLY clean,
--- minimal bold TRADES typography (GothamBlack, tracked letter spacing) — no drawn shapes.
function BrandConfig.BuildLogo(parent: Instance, options: LogoOptions?): Frame
	local opts: LogoOptions = options or {}
	local variant = opts.variant or "white"
	local colour = if variant == "black" then BrandConfig.Colours.Ink else BrandConfig.Colours.White
	local imageId = BrandConfig.NormalizeAssetId(if variant == "black" then BrandConfig.LogoBlackId else BrandConfig.LogoWhiteId)

	local container = Instance.new("Frame")
	container.Name = opts.name or "TradesLogo"
	container.BackgroundTransparency = 1
	container.Parent = parent

	if imageId ~= "" then
		local img = Instance.new("ImageLabel")
		img.Name = "LogoImage"
		img.BackgroundTransparency = 1
		img.Image = imageId
		img.ScaleType = Enum.ScaleType.Fit
		img.Size = if opts.showTagline then UDim2.fromScale(1, 0.74) else UDim2.fromScale(1, 1)
		img.Parent = container
	else
		local word = Instance.new("TextLabel")
		word.Name = "Wordmark"
		word.BackgroundTransparency = 1
		word.Size = if opts.showTagline then UDim2.fromScale(1, 0.76) else UDim2.fromScale(1, 1)
		word.Font = Enum.Font.GothamBlack
		word.Text = BrandConfig.GameName
		word.TextColor3 = colour
		word.TextScaled = true
		word.TextXAlignment = Enum.TextXAlignment.Center
		word.TextYAlignment = Enum.TextYAlignment.Center
		word.Parent = container
		-- Crisp letter spacing (kept proportional as the label scales)
		local tracking = Instance.new("UITextSizeConstraint")
		tracking.Parent = word
		local kern = Instance.new("UIPadding")
		kern.PaddingLeft = UDim.new(0.02, 0)
		kern.PaddingRight = UDim.new(0.02, 0)
		kern.Parent = word
		word:SetAttribute("LetterSpacing", 0.08)
	end

	if opts.showTagline then
		local tag = Instance.new("TextLabel")
		tag.Name = "Tagline"
		tag.BackgroundTransparency = 1
		tag.AnchorPoint = Vector2.new(0, 1)
		tag.Position = UDim2.fromScale(0, 1)
		tag.Size = UDim2.fromScale(1, 0.2)
		tag.Font = Enum.Font.GothamBold
		tag.Text = BrandConfig.Tagline
		tag.TextColor3 = colour
		tag.TextTransparency = 0.18
		tag.TextScaled = true
		tag.TextXAlignment = Enum.TextXAlignment.Center
		tag.Parent = container
	end

	return container
end

--- Adds a branded SurfaceGui to one face of a part.
--- variant "white" = white logo for dark signage, "black" = black logo for white panels.
--- subtitle (optional) is a small caption line under the logo.
function BrandConfig.ApplyLogoSurface(
	part: BasePart,
	face: Enum.NormalId,
	variant: "white" | "black",
	subtitle: string?
): SurfaceGui
	local sg = Instance.new("SurfaceGui")
	sg.Name = "TradesBrand"
	sg.Face = face
	sg.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	sg.PixelsPerStud = 40
	sg.LightInfluence = 0.35
	sg.Parent = part

	-- Face dimensions in studs
	local faceW: number
	local faceH: number
	if face == Enum.NormalId.Left or face == Enum.NormalId.Right then
		faceW, faceH = part.Size.Z, part.Size.Y
	elseif face == Enum.NormalId.Top or face == Enum.NormalId.Bottom then
		faceW, faceH = part.Size.X, part.Size.Z
	else
		faceW, faceH = part.Size.X, part.Size.Y
	end
	local pps = 40
	local maxW = faceW * pps * 0.88
	local maxH = faceH * pps * (if subtitle then 0.6 else 0.82)
	local h = math.min(maxH, maxW / 3.6)
	local w = h * 3.6

	local logo = BrandConfig.BuildLogo(sg, { variant = variant, name = "BrandLogo" })
	logo.AnchorPoint = Vector2.new(0.5, 0.5)
	logo.Position = if subtitle then UDim2.fromScale(0.5, 0.4) else UDim2.fromScale(0.5, 0.5)
	logo.Size = UDim2.fromOffset(w, h)

	if subtitle then
		local sub = Instance.new("TextLabel")
		sub.Name = "Subtitle"
		sub.BackgroundTransparency = 1
		sub.AnchorPoint = Vector2.new(0.5, 1)
		sub.Position = UDim2.fromScale(0.5, 0.94)
		sub.Size = UDim2.fromScale(0.9, 0.24)
		sub.Font = Enum.Font.GothamBold
		sub.Text = subtitle
		sub.TextScaled = true
		sub.TextColor3 = if variant == "black" then BrandConfig.Colours.Ink else Color3.fromRGB(255, 206, 92)
		sub.Parent = sg
	end
	return sg
end

-- >>> Sound Guy UI & economy SFX: paste each uploaded rbxassetid:// below ("" = not yet uploaded). <<<
BrandConfig.UiSfx = {
	UiClick = "", -- trades_ui_click.ogg (soft woody-glass tap)
	MapOpen = "", -- trades_ui_map_open.ogg (filtered whoosh + crystalline fifth)
	JobComplete = "", -- trades_sfx_job_complete.ogg (glass/marimba bell triad + coin clink)
}

return BrandConfig
