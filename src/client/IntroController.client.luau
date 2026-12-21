--!strict
-- IntroController.client.luau
-- TRADES opening title screen: a clean, immersive, GTA-inspired cinematic opening in the game's
-- dark frosted Apple iOS glass aesthetic.
--  * Background: full-bleed live cinematic 3D camera gliding across BrandConfig.OpeningSlides
--    (Oakwood Hills -> Northgate 132kV Substation -> Downtown & High Street -> your TRADES van),
--    with a slow dip-crossfade between shots every ~6 s. Any slide whose ImageId is set instead
--    shows that key art with a slow Ken Burns zoom & pan crossfade.
--  * Foreground: floating TRADES logo lockup (top-left), scene caption pill + progress dots
--    (bottom-left) and a dark frosted glass Play panel (bottom-right) with PLAY and a compact
--    Controls drawer.
--  * PLAY (button, [Enter] or [Space]): fades the title overlay and glides the camera down from an
--    elevated aerial shot to right behind the player's character over ~1.1 s (quintic ease-out),
--    then hands the camera back to CameraController and releases "TradesIntroOpen".
--  * Sets LocalPlayer attribute "TradesIntroOpen" = true while the opening is active (same attribute
--    CameraController, MinimapController and MusicController already use), so the mouse stays
--    unlocked and [M] is disabled until the drop-in finishes.
--  * Owns the camera through LocalPlayer attribute "TradesCinematicCamera" = true; CameraController
--    skips writing the camera while that is set.

local Players = game:GetService("Players")
local Lighting = game:GetService("Lighting")
local TweenService = game:GetService("TweenService")
local ContextActionService = game:GetService("ContextActionService")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local ContentProvider = game:GetService("ContentProvider")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local BrandConfig = require(Shared:WaitForChild("BrandConfig"))

-- Signal immediately so other client scripts see the intro as open from their first frame.
player:SetAttribute("TradesIntroOpen", true)
player:SetAttribute("TradesIntroSeen", false)
player:SetAttribute("TradesCinematicCamera", true)

--------------------------------------------------------------------------------
-- Palette (dark frosted iOS glass, matches MinimapController)
--------------------------------------------------------------------------------

local GLASS_COLOUR = Color3.fromRGB(18, 22, 30)
local GLASS_TRANSPARENCY = 0.22
local TEXT_COLOUR = Color3.fromRGB(245, 247, 250)
local MUTED_TEXT = Color3.fromRGB(184, 192, 206)
local ACCENT = Color3.fromRGB(255, 196, 64)
local HAIRLINE = 0.82

local SHOT_SECONDS = 6.4
local TRANSITION_SECONDS = 1.3
local DROP_SECONDS = 1.1
local INTRO_ACTION = "TradesIntroDismiss"
local RENDER_NAME = "TradesIntroCinematicCamera"

local slides = BrandConfig.OpeningSlides

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------

local function corner(parent: Instance, radius: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = if radius >= 999 then UDim.new(1, 0) else UDim.new(0, radius)
	c.Parent = parent
	return c
end

local function hairline(parent: Instance, transparency: number?)
	local s = Instance.new("UIStroke")
	s.Color = Color3.fromRGB(255, 255, 255)
	s.Transparency = transparency or HAIRLINE
	s.Thickness = 1
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
	return s
end

local function label(parent: Instance, text: string, size: number, font: Enum.Font, colour: Color3): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Font = font
	l.TextSize = size
	l.TextColor3 = colour
	l.Text = text
	l.Parent = parent
	return l
end

local function glassPanel(parent: Instance, name: string): Frame
	local f = Instance.new("Frame")
	f.Name = name
	f.BackgroundColor3 = GLASS_COLOUR
	f.BackgroundTransparency = GLASS_TRANSPARENCY
	f.BorderSizePixel = 0
	f.Parent = parent
	corner(f, 22)
	hairline(f)
	local g = Instance.new("UIGradient")
	g.Rotation = 90
	g.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(1, 0.18),
	})
	g.Parent = f
	return f
end

local function smooth(t: number): number
	t = math.clamp(t, 0, 1)
	return t * t * (3 - 2 * t)
end

local function quintOut(t: number): number
	t = math.clamp(t, 0, 1)
	local u = 1 - t
	return 1 - u * u * u * u * u
end

--------------------------------------------------------------------------------
-- GUI root
--------------------------------------------------------------------------------

local gui = Instance.new("ScreenGui")
gui.Name = "TradesIntroGui"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 100
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.Parent = playerGui

-- Full-screen input catcher (keeps clicks from reaching the world / HUD behind the title screen)
local catcher = Instance.new("TextButton")
catcher.Name = "InputCatcher"
catcher.Text = ""
catcher.AutoButtonColor = false
catcher.Active = true
catcher.Size = UDim2.fromScale(1, 1)
catcher.BackgroundTransparency = 1
catcher.BorderSizePixel = 0
catcher.ZIndex = 1
catcher.Parent = gui

-- Key-art layer (two stacked images for crossfades)
local artLayer = Instance.new("Frame")
artLayer.Name = "KeyArt"
artLayer.Size = UDim2.fromScale(1, 1)
artLayer.BackgroundTransparency = 1
artLayer.ClipsDescendants = true
artLayer.ZIndex = 2
artLayer.Parent = gui

local function makeArt(): ImageLabel
	local img = Instance.new("ImageLabel")
	img.BackgroundTransparency = 1
	img.AnchorPoint = Vector2.new(0.5, 0.5)
	img.Position = UDim2.fromScale(0.5, 0.5)
	img.Size = UDim2.fromScale(1, 1)
	img.ScaleType = Enum.ScaleType.Crop
	img.ImageTransparency = 1
	img.ZIndex = 2
	img.Parent = artLayer
	local scale = Instance.new("UIScale")
	scale.Parent = img
	return img
end
local artA = makeArt()
local artB = makeArt()
artA.Name = "ArtA"
artB.Name = "ArtB"

-- Cinematic grade: subtle vignette (edge darkening) + bottom gradient for legible foreground UI
local function edgeGradient(name: string, anchor: Vector2, pos: UDim2, size: UDim2, rotation: number, strength: number)
	local f = Instance.new("Frame")
	f.Name = name
	f.AnchorPoint = anchor
	f.Position = pos
	f.Size = size
	f.BackgroundColor3 = Color3.fromRGB(4, 6, 10)
	f.BackgroundTransparency = 1 - strength
	f.BorderSizePixel = 0
	f.ZIndex = 3
	f.Parent = gui
	local g = Instance.new("UIGradient")
	g.Rotation = rotation
	g.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(1, 1),
	})
	g.Parent = f
end
edgeGradient("VignetteTop", Vector2.new(0, 0), UDim2.fromScale(0, 0), UDim2.fromScale(1, 0.28), 90, 0.42)
edgeGradient("VignetteBottom", Vector2.new(0, 1), UDim2.fromScale(0, 1), UDim2.fromScale(1, 0.46), -90, 0.72)
edgeGradient("VignetteLeft", Vector2.new(0, 0), UDim2.fromScale(0, 0), UDim2.fromScale(0.22, 1), 0, 0.34)
edgeGradient("VignetteRight", Vector2.new(1, 0), UDim2.fromScale(1, 0), UDim2.fromScale(0.22, 1), 180, 0.34)

-- Dip-to-dark layer used for gentle crossfades between live camera shots
local dip = Instance.new("Frame")
dip.Name = "ShotDip"
dip.Size = UDim2.fromScale(1, 1)
dip.BackgroundColor3 = Color3.fromRGB(5, 7, 11)
dip.BackgroundTransparency = 1
dip.BorderSizePixel = 0
dip.ZIndex = 4
dip.Parent = gui

-- Foreground container (faded out as one unit on PLAY)
local fg = Instance.new("CanvasGroup")
fg.Name = "Foreground"
fg.Size = UDim2.fromScale(1, 1)
fg.BackgroundTransparency = 1
fg.GroupTransparency = 1
fg.ZIndex = 5
fg.Parent = gui

-- Fade-from-black on first load
local bootFade = Instance.new("Frame")
bootFade.Name = "BootFade"
bootFade.Size = UDim2.fromScale(1, 1)
bootFade.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
bootFade.BackgroundTransparency = 0
bootFade.BorderSizePixel = 0
bootFade.ZIndex = 20
bootFade.Parent = gui

--------------------------------------------------------------------------------
-- Foreground: logo lockup (top-left)
--------------------------------------------------------------------------------

local logoHolder = Instance.new("Frame")
logoHolder.Name = "LogoLockup"
logoHolder.Position = UDim2.new(0, 48, 0, 40)
logoHolder.Size = UDim2.fromOffset(372, 104)
logoHolder.BackgroundTransparency = 1
logoHolder.ZIndex = 6
logoHolder.Parent = fg

local logo = BrandConfig.BuildLogo(logoHolder, { variant = "white", showTagline = true, name = "TradesLogo" })
logo.Size = UDim2.fromScale(1, 1)
logo.ZIndex = 6
for _, d in ipairs(logo:GetDescendants()) do
	if d:IsA("GuiObject") then
		d.ZIndex = 6
	end
end

local logoScale = Instance.new("UIScale")
logoScale.Parent = logoHolder

--------------------------------------------------------------------------------
-- Foreground: caption pill + progress dots (bottom-left)
--------------------------------------------------------------------------------

local captionWrap = Instance.new("Frame")
captionWrap.Name = "Caption"
captionWrap.AnchorPoint = Vector2.new(0, 1)
captionWrap.Position = UDim2.new(0, 48, 1, -44)
captionWrap.Size = UDim2.fromOffset(420, 58)
captionWrap.BackgroundTransparency = 1
captionWrap.ZIndex = 6
captionWrap.Visible = false -- Keep main menu clean; place/location readouts belong in gameplay only
captionWrap.Parent = fg

local captionPill = Instance.new("CanvasGroup")
captionPill.Name = "CaptionPill"
captionPill.AutomaticSize = Enum.AutomaticSize.X
captionPill.Size = UDim2.fromOffset(0, 34)
captionPill.BackgroundColor3 = GLASS_COLOUR
captionPill.BackgroundTransparency = 0.3
captionPill.BorderSizePixel = 0
captionPill.ZIndex = 6
captionPill.Parent = captionWrap
corner(captionPill, 999)
hairline(captionPill, 0.86)
local capPad = Instance.new("UIPadding")
capPad.PaddingLeft = UDim.new(0, 14)
capPad.PaddingRight = UDim.new(0, 16)
capPad.Parent = captionPill
local capLayout = Instance.new("UIListLayout")
capLayout.FillDirection = Enum.FillDirection.Horizontal
capLayout.VerticalAlignment = Enum.VerticalAlignment.Center
capLayout.Padding = UDim.new(0, 9)
capLayout.SortOrder = Enum.SortOrder.LayoutOrder
capLayout.Parent = captionPill

local capDot = Instance.new("Frame")
capDot.Name = "AccentDot"
capDot.Size = UDim2.fromOffset(7, 7)
capDot.BackgroundColor3 = ACCENT
capDot.BorderSizePixel = 0
capDot.LayoutOrder = 1
capDot.ZIndex = 6
capDot.Parent = captionPill
corner(capDot, 999)

local captionText = label(captionPill, "", 12, Enum.Font.GothamBold, TEXT_COLOUR)
captionText.Name = "CaptionText"
captionText.AutomaticSize = Enum.AutomaticSize.X
captionText.Size = UDim2.new(0, 0, 1, 0)
captionText.LayoutOrder = 2
captionText.ZIndex = 6

local dotsRow = Instance.new("Frame")
dotsRow.Name = "ProgressDots"
dotsRow.Position = UDim2.fromOffset(4, 44)
dotsRow.Size = UDim2.fromOffset(200, 6)
dotsRow.BackgroundTransparency = 1
dotsRow.ZIndex = 6
dotsRow.Parent = captionWrap
local dotsLayout = Instance.new("UIListLayout")
dotsLayout.FillDirection = Enum.FillDirection.Horizontal
dotsLayout.VerticalAlignment = Enum.VerticalAlignment.Center
dotsLayout.Padding = UDim.new(0, 6)
dotsLayout.SortOrder = Enum.SortOrder.LayoutOrder
dotsLayout.Parent = dotsRow

local progressDots: { Frame } = {}
for i = 1, #slides do
	local d = Instance.new("Frame")
	d.Name = "Dot" .. i
	d.Size = UDim2.fromOffset(6, 6)
	d.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	d.BackgroundTransparency = 0.62
	d.BorderSizePixel = 0
	d.LayoutOrder = i
	d.ZIndex = 6
	d.Parent = dotsRow
	corner(d, 999)
	progressDots[i] = d
end

--------------------------------------------------------------------------------
-- Foreground: Play panel (bottom-right)
--------------------------------------------------------------------------------

local PANEL_W = 392
local playPanel = glassPanel(fg, "PlayPanel")
playPanel.AnchorPoint = Vector2.new(1, 1)
playPanel.Position = UDim2.new(1, -44, 1, -40)
playPanel.Size = UDim2.fromOffset(PANEL_W, 0)
playPanel.AutomaticSize = Enum.AutomaticSize.Y
playPanel.ZIndex = 6
local panelScale = Instance.new("UIScale")
panelScale.Parent = playPanel

local panelPad = Instance.new("UIPadding")
panelPad.PaddingTop = UDim.new(0, 20)
panelPad.PaddingBottom = UDim.new(0, 18)
panelPad.PaddingLeft = UDim.new(0, 20)
panelPad.PaddingRight = UDim.new(0, 20)
panelPad.Parent = playPanel

local panelLayout = Instance.new("UIListLayout")
panelLayout.FillDirection = Enum.FillDirection.Vertical
panelLayout.SortOrder = Enum.SortOrder.LayoutOrder
panelLayout.Padding = UDim.new(0, 14)
panelLayout.Parent = playPanel

local eyebrow = label(playPanel, "WELCOME TO  " .. BrandConfig.GameName, 11, Enum.Font.GothamBold, ACCENT)
eyebrow.Name = "Eyebrow"
eyebrow.Size = UDim2.new(1, 0, 0, 14)
eyebrow.TextXAlignment = Enum.TextXAlignment.Left
eyebrow.LayoutOrder = 1
eyebrow.ZIndex = 7

local introLine = label(playPanel, BrandConfig.IntroLine, 15, Enum.Font.GothamMedium, Color3.fromRGB(226, 231, 239))
introLine.Name = "IntroLine"
introLine.Size = UDim2.new(1, 0, 0, 44)
introLine.TextWrapped = true
introLine.TextXAlignment = Enum.TextXAlignment.Left
introLine.TextYAlignment = Enum.TextYAlignment.Top
introLine.LineHeight = 1.2
introLine.LayoutOrder = 2
introLine.ZIndex = 7

-- Controls drawer (collapsed by default so the art breathes)
local KEYBINDS: { { string } } = {
	{ "WASD", "Move / Drive" },
	{ "F", "Van Door / Enter" },
	{ "M", "City Map" },
	{ "Space", "Map Waypoint" },
	{ "V", "Camera View" },
	{ "Shift", "Sprint" },
	{ "H", "Repair at Bay" },
	{ "K", "Toggle Music" },
}
local ROW_H = 30
local drawer = Instance.new("Frame")
drawer.Name = "ControlsDrawer"
drawer.Size = UDim2.new(1, 0, 0, 0)
drawer.BackgroundColor3 = Color3.fromRGB(30, 35, 46)
drawer.BackgroundTransparency = 0.42
drawer.BorderSizePixel = 0
drawer.ClipsDescendants = true
drawer.LayoutOrder = 3
drawer.ZIndex = 7
drawer.Parent = playPanel
corner(drawer, 14)

local drawerGrid = Instance.new("Frame")
drawerGrid.Name = "Grid"
drawerGrid.BackgroundTransparency = 1
drawerGrid.Position = UDim2.fromOffset(12, 10)
drawerGrid.Size = UDim2.new(1, -24, 0, math.ceil(#KEYBINDS / 2) * ROW_H)
drawerGrid.ZIndex = 7
drawerGrid.Parent = drawer
local grid = Instance.new("UIGridLayout")
grid.CellSize = UDim2.new(0.5, -6, 0, ROW_H - 4)
grid.CellPadding = UDim2.fromOffset(12, 4)
grid.FillDirectionMaxCells = 2
grid.SortOrder = Enum.SortOrder.LayoutOrder
grid.Parent = drawerGrid

for i, bind in ipairs(KEYBINDS) do
	local cell = Instance.new("Frame")
	cell.Name = "Bind" .. i
	cell.BackgroundTransparency = 1
	cell.LayoutOrder = i
	cell.ZIndex = 7
	cell.Parent = drawerGrid

	local keyW = if #bind[1] > 1 then 48 else 28
	local key = label(cell, bind[1], 11, Enum.Font.GothamBold, TEXT_COLOUR)
	key.AnchorPoint = Vector2.new(0, 0.5)
	key.Position = UDim2.new(0, 0, 0.5, 0)
	key.Size = UDim2.fromOffset(keyW, 22)
	key.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	key.BackgroundTransparency = 0.9
	key.ZIndex = 8
	corner(key, 7)
	hairline(key, 0.84)

	local desc = label(cell, bind[2], 13, Enum.Font.GothamMedium, Color3.fromRGB(222, 227, 236))
	desc.AnchorPoint = Vector2.new(0, 0.5)
	desc.Position = UDim2.new(0, keyW + 8, 0.5, 0)
	desc.Size = UDim2.new(1, -(keyW + 8), 1, 0)
	desc.TextXAlignment = Enum.TextXAlignment.Left
	desc.ZIndex = 8
end

-- Button row: PLAY + Controls
local buttonRow = Instance.new("Frame")
buttonRow.Name = "Buttons"
buttonRow.Size = UDim2.new(1, 0, 0, 52)
buttonRow.BackgroundTransparency = 1
buttonRow.LayoutOrder = 4
buttonRow.ZIndex = 7
buttonRow.Parent = playPanel

local playButton = Instance.new("TextButton")
playButton.Name = "Play"
playButton.Size = UDim2.new(1, -124, 1, 0)
playButton.BackgroundColor3 = Color3.fromRGB(248, 249, 251)
playButton.BackgroundTransparency = 0.02
playButton.AutoButtonColor = false
playButton.Font = Enum.Font.GothamBlack
playButton.TextSize = 18
playButton.TextColor3 = Color3.fromRGB(14, 17, 24)
playButton.Text = "PLAY"
playButton.ZIndex = 8
playButton.Parent = buttonRow
corner(playButton, 999)

local playScale = Instance.new("UIScale")
playScale.Parent = playButton

local controlsButton = Instance.new("TextButton")
controlsButton.Name = "Controls"
controlsButton.AnchorPoint = Vector2.new(1, 0)
controlsButton.Position = UDim2.fromScale(1, 0)
controlsButton.Size = UDim2.new(0, 112, 1, 0)
controlsButton.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
controlsButton.BackgroundTransparency = 0.9
controlsButton.AutoButtonColor = false
controlsButton.Font = Enum.Font.GothamBold
controlsButton.TextSize = 14
controlsButton.TextColor3 = TEXT_COLOUR
controlsButton.Text = "Controls"
controlsButton.ZIndex = 8
controlsButton.Parent = buttonRow
corner(controlsButton, 999)
hairline(controlsButton, 0.8)

local isTouch = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
local hint = label(playPanel, if isTouch then "Tap PLAY to enter the city" else "Press Enter or Space to play", 12, Enum.Font.GothamMedium, MUTED_TEXT)
hint.Name = "Hint"
hint.Size = UDim2.new(1, 0, 0, 14)
hint.TextXAlignment = Enum.TextXAlignment.Left
hint.LayoutOrder = 5
hint.ZIndex = 7

local HOVER = TweenInfo.new(0.16, Enum.EasingStyle.Quart, Enum.EasingDirection.Out)
playButton.MouseEnter:Connect(function()
	TweenService:Create(playScale, HOVER, { Scale = 1.025 }):Play()
	TweenService:Create(playButton, HOVER, { BackgroundColor3 = Color3.fromRGB(255, 255, 255) }):Play()
end)
playButton.MouseLeave:Connect(function()
	TweenService:Create(playScale, HOVER, { Scale = 1 }):Play()
	TweenService:Create(playButton, HOVER, { BackgroundColor3 = Color3.fromRGB(248, 249, 251) }):Play()
end)
controlsButton.MouseEnter:Connect(function()
	TweenService:Create(controlsButton, HOVER, { BackgroundTransparency = 0.8 }):Play()
end)
controlsButton.MouseLeave:Connect(function()
	TweenService:Create(controlsButton, HOVER, { BackgroundTransparency = 0.9 }):Play()
end)

local controlsOpen = false
local DRAWER_H = math.ceil(#KEYBINDS / 2) * ROW_H + 18
controlsButton.Activated:Connect(function()
	controlsOpen = not controlsOpen
	controlsButton.Text = if controlsOpen then "Hide" else "Controls"
	TweenService:Create(drawer, TweenInfo.new(0.38, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), {
		Size = UDim2.new(1, 0, 0, if controlsOpen then DRAWER_H else 0),
	}):Play()
end)

--------------------------------------------------------------------------------
-- Responsive scaling for small screens
--------------------------------------------------------------------------------

local function fitUi()
	local cam = Workspace.CurrentCamera
	if not cam then
		return
	end
	local vp = cam.ViewportSize
	local s = math.clamp(math.min(vp.X / 1280, vp.Y / 720), 0.55, 1.15)
	logoScale.Scale = s
	panelScale.Scale = s
	local margin = math.floor(48 * s)
	logoHolder.Position = UDim2.new(0, margin, 0, math.floor(40 * s))
	captionWrap.Position = UDim2.new(0, margin, 1, -math.floor(44 * s))
	playPanel.Position = UDim2.new(1, -math.floor(44 * s), 1, -math.floor(40 * s))
	-- Very narrow screens: tuck the caption above the play panel
	if vp.X < 760 then
		captionWrap.Position = UDim2.new(0, margin, 1, -math.floor(40 * s) - math.floor(250 * s))
	end
end
fitUi()
if Workspace.CurrentCamera then
	Workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(fitUi)
end
Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
	fitUi()
	if Workspace.CurrentCamera then
		Workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(fitUi)
	end
end)

--------------------------------------------------------------------------------
-- Shot playback
--------------------------------------------------------------------------------

type ShotState = {
	index: number,
	startClock: number,
}

local current: ShotState = { index = 1, startClock = os.clock() }
local nextIndex = 2
local transitioning = false
local transitionStart = 0
local transitionSwitched = false
local artFront = artA
local artBack = artB
local playing = true
local dropping = false

local preloaded: { [string]: boolean } = {}
task.spawn(function()
	local ids = {}
	for _, s in ipairs(slides) do
		local id = BrandConfig.NormalizeAssetId(s.ImageId)
		if id ~= "" then
			table.insert(ids, id)
		end
	end
	local logoId = BrandConfig.NormalizeAssetId(BrandConfig.LogoWhiteId)
	if logoId ~= "" then
		table.insert(ids, logoId)
	end
	if #ids > 0 then
		pcall(function()
			ContentProvider:PreloadAsync(ids)
		end)
		for _, id in ipairs(ids) do
			preloaded[id] = true
		end
	end
end)

local function slideImage(i: number): string
	return BrandConfig.NormalizeAssetId(slides[i].ImageId)
end

local function captionFor(i: number): string
	local s = slides[i]
	if s.Subtitle ~= "" then
		return string.upper(s.Title) .. "   ·   " .. string.upper(s.Subtitle)
	end
	return string.upper(s.Title)
end

local function setCaption(i: number, animate: boolean)
	for k, d in ipairs(progressDots) do
		TweenService:Create(d, TweenInfo.new(0.35), {
			BackgroundTransparency = if k == i then 0.05 else 0.62,
			Size = if k == i then UDim2.fromOffset(18, 6) else UDim2.fromOffset(6, 6),
		}):Play()
	end
	if animate then
		local out = TweenService:Create(captionPill, TweenInfo.new(0.3), { GroupTransparency = 1 })
		out:Play()
		out.Completed:Connect(function()
			captionText.Text = captionFor(i)
			TweenService:Create(captionPill, TweenInfo.new(0.45), { GroupTransparency = 0 }):Play()
		end)
	else
		captionText.Text = captionFor(i)
	end
end

-- Ken Burns motion for artwork: slow zoom in + gentle diagonal pan, direction alternating per slide.
local function applyKenBurns(img: ImageLabel, i: number, t: number)
	local e = math.clamp(t, 0, 1.4)
	local zoom = 1.04 + 0.1 * e
	local dir = if i % 2 == 0 then -1 else 1
	local px = dir * (0.018 - 0.036 * e)
	local py = -dir * (0.012 - 0.024 * e)
	local scale = img:FindFirstChildOfClass("UIScale")
	if scale then
		scale.Scale = zoom
	end
	img.Position = UDim2.fromScale(0.5 + px, 0.5 + py)
end

local function showArtInstant(i: number)
	local id = slideImage(i)
	if id ~= "" then
		artFront.Image = id
		artFront.ImageTransparency = 0
	else
		artFront.ImageTransparency = 1
	end
	artBack.ImageTransparency = 1
end

local function shotCamera(i: number, t: number): (CFrame, number)
	local s = slides[i]
	local from = s.CameraFrom
	local look = s.CameraLookAt
	local to = s.CameraTo or from:Lerp(look, 0.12)
	local lookTo = s.CameraLookAtTo or look
	local e = math.clamp(t, 0, 1.35) -- allow a little overrun during the dip
	local pos = from:Lerp(to, e)
	local target = look:Lerp(lookTo, e)
	-- barely-there handheld drift keeps the shot alive
	local clock = os.clock()
	pos += Vector3.new(math.sin(clock * 0.31) * 0.35, math.sin(clock * 0.23 + 1.3) * 0.22, math.cos(clock * 0.27) * 0.35)
	return CFrame.lookAt(pos, target), s.FieldOfView or 60
end

-- Gameplay camera pose estimate (Third-Person Medium behind the character, matching CameraController defaults)
local function gameplayCameraPose(): (CFrame, number)
	local char = player.Character
	local hrp = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
	local focus: Vector3
	-- CameraController starts with yaw = 0, i.e. looking toward world -Z from behind (+Z).
	if hrp then
		focus = hrp.Position
	else
		local spawn = Workspace:FindFirstChildOfClass("SpawnLocation")
		focus = if spawn then spawn.Position + Vector3.new(0, 3, 0) else Vector3.new(-20, 5, 42)
	end
	local pitch = math.rad(-8)
	local rotation = CFrame.fromEulerAnglesYXZ(pitch, 0, 0)
	local pivot = focus + Vector3.new(0, 2.0, 0)
	local pos = pivot + rotation * Vector3.new(1.1, 0, 11.5)
	return CFrame.new(pos) * rotation, 70
end

local dropStart = 0
local dropFromCF = CFrame.identity
local dropFromFov = 60
local lastCF = CFrame.identity
local lastFov = 60
local finished = false

local function finishIntro()
	if finished then
		return
	end
	finished = true
	RunService:UnbindFromRenderStep(RENDER_NAME)
	player:SetAttribute("TradesCinematicCamera", false)
	player:SetAttribute("TradesIntroOpen", false)
	player:SetAttribute("TradesIntroSeen", true)
	task.delay(0.9, function()
		if gui.Parent then
			gui:Destroy()
		end
	end)
end

RunService:BindToRenderStep(RENDER_NAME, Enum.RenderPriority.Camera.Value + 5, function()
	local camera = Workspace.CurrentCamera
	if not camera or finished then
		return
	end
	camera.CameraType = Enum.CameraType.Scriptable
	local now = os.clock()

	if dropping then
		local t = (now - dropStart) / DROP_SECONDS
		local e = quintOut(t)
		local targetCF, targetFov = gameplayCameraPose()
		local cf = dropFromCF:Lerp(targetCF, e)
		camera.CFrame = cf
		camera.FieldOfView = dropFromFov + (targetFov - dropFromFov) * e
		if t >= 1 then
			camera.CFrame = targetCF
			finishIntro()
		end
		return
	end

	if not playing then
		camera.CFrame = lastCF
		camera.FieldOfView = lastFov
		return
	end

	local elapsed = now - current.startClock
	local i = current.index
	local t = elapsed / SHOT_SECONDS

	-- Begin transition near the end of the shot
	if not transitioning and elapsed >= SHOT_SECONDS and #slides > 1 then
		transitioning = true
		transitionStart = now
		transitionSwitched = false
		nextIndex = (i % #slides) + 1
	end

	local cf, fov = shotCamera(i, t)
	local artId = slideImage(i)

	if transitioning then
		local tt = (now - transitionStart) / TRANSITION_SECONDS
		local fromArt = artId ~= ""
		local toArt = slideImage(nextIndex) ~= ""

		if tt >= 0.5 and not transitionSwitched then
			transitionSwitched = true
			current.index = nextIndex
			current.startClock = now
			setCaption(nextIndex, true)
			if toArt then
				artBack.Image = slideImage(nextIndex)
			end
		end

		if fromArt or toArt then
			-- Artwork crossfade (image <-> image, or image <-> live world)
			local k = smooth(tt)
			if not transitionSwitched then
				if fromArt then
					artFront.ImageTransparency = 0
				end
			else
				if fromArt and toArt then
					artFront.ImageTransparency = k
					artBack.ImageTransparency = 1 - k
				elseif fromArt then
					artFront.ImageTransparency = k
				elseif toArt then
					artBack.ImageTransparency = 1 - k
				end
			end
			if tt >= 1 then
				if toArt then
					artFront, artBack = artBack, artFront
				end
				artBack.ImageTransparency = 1
				if not toArt then
					artFront.ImageTransparency = 1
				end
			end
		else
			-- Live camera -> live camera: gentle dip through darkness, switch at the darkest point
			local dipAmount = if tt < 0.5 then smooth(tt / 0.5) else 1 - smooth((tt - 0.5) / 0.5)
			dip.BackgroundTransparency = 1 - dipAmount * 0.92
		end

		if transitionSwitched then
			cf, fov = shotCamera(current.index, (now - current.startClock) / SHOT_SECONDS)
			i = current.index
			t = (now - current.startClock) / SHOT_SECONDS
		end

		if tt >= 1 then
			transitioning = false
			dip.BackgroundTransparency = 1
		end
	end

	-- Artwork Ken Burns
	local curId = slideImage(i)
	if curId ~= "" then
		if artFront.Image ~= curId and not transitioning then
			artFront.Image = curId
			artFront.ImageTransparency = 0
		end
		applyKenBurns(artFront, i, t)
	end
	if transitioning and transitionSwitched then
		local nid = slideImage(current.index)
		if nid ~= "" then
			applyKenBurns(artBack, current.index, (now - current.startClock) / SHOT_SECONDS)
		end
	end

	camera.CFrame = cf
	camera.FieldOfView = fov
	lastCF = cf
	lastFov = fov
end)

-- Only relevant when streaming is on; with StreamingEnabled = false the whole world is loaded.
if workspace.StreamingEnabled then
	task.spawn(function()
		for _, s in ipairs(slides) do
			if BrandConfig.NormalizeAssetId(s.ImageId) == "" then
				pcall(function()
					player:RequestStreamAroundAsync(s.CameraLookAt, 4)
				end)
			end
		end
	end)
end

--------------------------------------------------------------------------------
-- Full-screen opaque loading cover + real world-load verification
--------------------------------------------------------------------------------

local coverGui = Instance.new("ScreenGui")
coverGui.Name = "TradesLoadingCover"
coverGui.ResetOnSpawn = false
coverGui.IgnoreGuiInset = true
coverGui.DisplayOrder = 1000
coverGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
coverGui.Parent = playerGui

local cover = Instance.new("Frame")
cover.Name = "Cover"
cover.Size = UDim2.fromScale(1, 1)
cover.BackgroundColor3 = Color3.fromRGB(9, 11, 16)
cover.BackgroundTransparency = 0
cover.BorderSizePixel = 0
cover.Active = true
cover.ZIndex = 1000
cover.Parent = coverGui
local coverGrad = Instance.new("UIGradient")
coverGrad.Rotation = 90
coverGrad.Color = ColorSequence.new(Color3.fromRGB(16, 19, 27), Color3.fromRGB(7, 8, 12))
coverGrad.Parent = cover

local coverLogo = BrandConfig.BuildLogo(cover, { variant = "white", name = "LoadingLogo" })
coverLogo.AnchorPoint = Vector2.new(0.5, 0.5)
coverLogo.Position = UDim2.fromScale(0.5, 0.46)
coverLogo.Size = UDim2.fromOffset(300, 84)
coverLogo.ZIndex = 1001
for _, d in ipairs(coverLogo:GetDescendants()) do
	if d:IsA("GuiObject") then
		d.ZIndex = 1001
	end
end

local barTrack = Instance.new("Frame")
barTrack.Name = "ProgressTrack"
barTrack.AnchorPoint = Vector2.new(0.5, 0.5)
barTrack.Position = UDim2.fromScale(0.5, 0.58)
barTrack.Size = UDim2.fromOffset(280, 4)
barTrack.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
barTrack.BackgroundTransparency = 0.86
barTrack.BorderSizePixel = 0
barTrack.ZIndex = 1001
barTrack.Parent = cover
corner(barTrack, 999)

local barFill = Instance.new("Frame")
barFill.Name = "ProgressFill"
barFill.Size = UDim2.fromScale(0.02, 1)
barFill.BackgroundColor3 = Color3.fromRGB(245, 247, 250)
barFill.BorderSizePixel = 0
barFill.ZIndex = 1002
barFill.Parent = barTrack
corner(barFill, 999)

local stageLabel = label(cover, "SCULPTING TERRAIN  ·  0%", 12, Enum.Font.GothamBold, Color3.fromRGB(184, 192, 206))
stageLabel.Name = "StageLabel"
stageLabel.AnchorPoint = Vector2.new(0.5, 0)
stageLabel.Position = UDim2.new(0.5, 0, 0.58, 14)
stageLabel.Size = UDim2.fromOffset(420, 16)
stageLabel.ZIndex = 1001

local worldLoaded = false
playButton.Text = "LOADING..."
playButton.Active = false
playButton.BackgroundTransparency = 0.45
playButton.TextTransparency = 0.35

-- Small secondary line under the stage label: exact counts for the current check (diagnostics)
local detailLabel = label(cover, "", 11, Enum.Font.GothamMedium, Color3.fromRGB(132, 141, 158))
detailLabel.Name = "DetailLabel"
detailLabel.AnchorPoint = Vector2.new(0.5, 0)
detailLabel.Position = UDim2.new(0.5, 0, 0.58, 34)
detailLabel.Size = UDim2.fromOffset(520, 14)
detailLabel.ZIndex = 1001

--------------------------------------------------------------------------------
-- MOD-28: rigorous loading verification
--   Stage 1  Core engine & character : game:IsLoaded(), Character + HumanoidRootPart, Remotes folder
--   Stage 2  Server world build      : 5 Workspace readiness milestones + replicated part count
--                                      >= 95% of Workspace.TradesCityPartCount (and settled)
--   Stage 3  Real asset inventory    : deduplicated asset ids -> ContentProvider:PreloadAsync with
--                                      per-asset status counting, then RequestQueueSize settle
-- Every stage has a bounded fail-safe so a broken asset or stalled service can never lock PLAY forever.
-- Progress is driven only by real measurements (never a timer).
--------------------------------------------------------------------------------

local SoundService = game:GetService("SoundService")
local StarterGui = game:GetService("StarterGui")

local STAGE1_TIMEOUT = 20 -- s
local STAGE2_TIMEOUT = 45 -- s
local PRELOAD_TIMEOUT = 14 -- s (asset fetch fail-safe)
local QUEUE_TIMEOUT = 4 -- s (RequestQueueSize settle fail-safe)
local PART_RATIO_REQUIRED = 0.95
local PART_SETTLE_SECONDS = 0.6

local MILESTONES = {
	{ attr = "TradesCityReady", label = "town" },
	{ attr = "TradesTrafficReady", label = "traffic" },
	{ attr = "TradesPedestriansReady", label = "pedestrians" },
	{ attr = "TradesTutorialReady", label = "tutorial" },
	{ attr = "TradesRemotesReady", label = "remotes" },
}

local shownProgress = 0
local function setProgress(fraction: number, status: string, detail: string?)
	-- Never let the bar move backwards; never show 100% before verification finishes.
	shownProgress = math.max(shownProgress, math.clamp(fraction, 0, 1))
	barFill.Size = UDim2.fromScale(math.max(shownProgress, 0.02), 1)
	stageLabel.Text = string.format("%s  ·  %d%%", string.upper(status), math.floor(shownProgress * 100 + 0.5))
	detailLabel.Text = detail or ""
end

local function comma(n: number): string
	local s = tostring(math.floor(n))
	local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	return (out:gsub("^,", ""))
end

local function countWorkspaceParts(): number
	local n = 0
	for _, d in ipairs(Workspace:GetDescendants()) do
		if d:IsA("BasePart") then
			n += 1
		end
	end
	return n
end

-- Normalises an asset id; returns nil for empty / placeholder values.
local function cleanAssetId(value: any): string?
	if type(value) ~= "string" then
		return nil
	end
	local trimmed = string.match(value, "^%s*(.-)%s*$") or ""
	if trimmed == "" or trimmed == "rbxassetid://0" or trimmed == "0" then
		return nil
	end
	if string.match(trimmed, "^%d+$") then
		return "rbxassetid://" .. trimmed
	end
	return trimmed
end

-- Collects every real asset id used by the game, deduplicated so the count is exact.
local function collectAssetIds(): { string }
	local seen: { [string]: boolean } = {}
	local ids: { string } = {}
	local function add(value: any)
		local id = cleanAssetId(value)
		if id and not seen[id] then
			seen[id] = true
			table.insert(ids, id)
		end
	end
	local roots: { Instance } = { Workspace, ReplicatedStorage, StarterGui, playerGui, SoundService, Lighting }
	for _, root in ipairs(roots) do
		for _, d in ipairs(root:GetDescendants()) do
			if d:IsA("MeshPart") then
				add(d.MeshId)
				add(d.TextureID)
			elseif d:IsA("SpecialMesh") then
				add(d.MeshId)
				add(d.TextureId)
			elseif d:IsA("Decal") then
				add(d.Texture)
			elseif d:IsA("Texture") then
				add(d.Texture)
			elseif d:IsA("Sound") then
				add(d.SoundId)
			elseif d:IsA("ImageLabel") or d:IsA("ImageButton") then
				add(d.Image)
			elseif d:IsA("Sky") then
				add(d.SkyboxBk)
				add(d.SkyboxDn)
				add(d.SkyboxFt)
				add(d.SkyboxLf)
				add(d.SkyboxRt)
				add(d.SkyboxUp)
			elseif d:IsA("Shirt") then
				add(d.ShirtTemplate)
			elseif d:IsA("Pants") then
				add(d.PantsTemplate)
			elseif d:IsA("ShirtGraphic") then
				add(d.Graphic)
			elseif d:IsA("SurfaceAppearance") then
				add(d.ColorMap)
				add(d.NormalMap)
				add(d.MetalnessMap)
				add(d.RoughnessMap)
			elseif d:IsA("ParticleEmitter") or d:IsA("Beam") or d:IsA("Trail") then
				add((d :: any).Texture)
			end
		end
	end
	-- AudioManifest: uploaded SoundIds (slots left "" are skipped)
	local shared = ReplicatedStorage:FindFirstChild("Shared")
	local manifestModule = if shared then shared:FindFirstChild("AudioManifest") else nil
	if manifestModule and manifestModule:IsA("ModuleScript") then
		local ok, manifest = pcall(require, manifestModule)
		if ok and type(manifest) == "table" then
			local function walk(t: any, depth: number)
				if depth > 4 or type(t) ~= "table" then
					return
				end
				for key, value in pairs(t) do
					if key == "SoundId" then
						add(value)
					elseif type(value) == "table" then
						walk(value, depth + 1)
					end
				end
			end
			walk(manifest, 0)
		end
	end
	-- Branding images (logo + opening key art), if uploaded
	add(BrandConfig.LogoWhiteId)
	for _, s in ipairs(slides) do
		add(s.ImageId)
	end
	table.sort(ids)
	return ids
end

type LoadReport = {
	milestones: number,
	missing: { string },
	replicated: number,
	expected: number,
	totalAssets: number,
	loadedAssets: number,
	failedAssets: number,
	checkedAssets: number,
	failSafe: boolean,
}

task.spawn(function()
	local startedAt = os.clock()
	local report: LoadReport = {
		milestones = 0,
		missing = {},
		replicated = 0,
		expected = 0,
		totalAssets = 0,
		loadedAssets = 0,
		failedAssets = 0,
		checkedAssets = 0,
		failSafe = false,
	}

	--------------------------------------------------------------------------
	-- Stage 1: core engine & character (0% -> 15%)
	--------------------------------------------------------------------------
	local stageStart = os.clock()
	while true do
		local engineLoaded = game:IsLoaded()
		local char = player.Character
		local hasCharacter = char ~= nil and char:FindFirstChild("HumanoidRootPart") ~= nil
		local hasRemotes = ReplicatedStorage:FindFirstChild("Remotes") ~= nil
		local done = (if engineLoaded then 1 else 0) + (if hasCharacter then 1 else 0) + (if hasRemotes then 1 else 0)
		local waitingFor = if not engineLoaded
			then "Starting engine..."
			elseif not hasRemotes then "Connecting to server..."
			else "Loading your character..."
		setProgress(0.15 * done / 3, if done == 3 then "Core systems ready" else waitingFor)
		if done == 3 then
			break
		end
		if os.clock() - stageStart > STAGE1_TIMEOUT then
			report.failSafe = true
			break
		end
		task.wait(0.1)
	end

	--------------------------------------------------------------------------
	-- Stage 2: server world build & replication (15% -> 60%)
	--------------------------------------------------------------------------
	stageStart = os.clock()
	local lastCount = -1
	local stableSince = os.clock()
	while true do
		local doneCount = 0
		local missing: { string } = {}
		for _, m in ipairs(MILESTONES) do
			if Workspace:GetAttribute(m.attr) == true then
				doneCount += 1
			else
				table.insert(missing, m.label)
			end
		end
		report.milestones = doneCount
		report.missing = missing

		local expected = (Workspace:GetAttribute("TradesCityPartCount") :: number?) or 0
		local replicated = countWorkspaceParts()
		if replicated ~= lastCount then
			lastCount = replicated
			stableSince = os.clock()
		end
		report.expected = expected
		report.replicated = replicated

		local ratio = if expected > 0 then math.clamp(replicated / expected, 0, 1) else 0
		local cityReady = Workspace:GetAttribute("TradesCityReady") == true
		local status: string
		if not cityReady then
			local serverStage = ReplicatedStorage:GetAttribute("WorldLoadStage")
			status = if type(serverStage) == "string" and serverStage ~= "Ready"
				then "Building town geometry (" .. serverStage .. ")..."
				else "Building town geometry..."
		elseif ratio < PART_RATIO_REQUIRED then
			status = "Replicating world..."
		else
			status = "Verifying world systems..."
		end
		local detail = string.format(
			"World parts %s / %s   ·   Systems %d / %d",
			comma(replicated),
			if expected > 0 then comma(expected) else "…",
			doneCount,
			#MILESTONES
		)
		setProgress(0.15 + 0.25 * (doneCount / #MILESTONES) + 0.20 * ratio, status, detail)

		local verified = doneCount == #MILESTONES
			and expected > 0
			and replicated >= expected * PART_RATIO_REQUIRED
			and os.clock() - stableSince >= PART_SETTLE_SECONDS
		if verified then
			break
		end
		if os.clock() - stageStart > STAGE2_TIMEOUT then
			report.failSafe = true
			break
		end
		task.wait(0.1)
	end

	--------------------------------------------------------------------------
	-- Stage 3: real asset inventory & ContentProvider:PreloadAsync (60% -> 100%)
	--------------------------------------------------------------------------
	local assetIds = collectAssetIds()
	report.totalAssets = #assetIds
	local preloadDone = #assetIds == 0
	if #assetIds > 0 then
		task.spawn(function()
			pcall(function()
				ContentProvider:PreloadAsync(assetIds, function(_assetId: string, status: Enum.AssetFetchStatus)
					report.checkedAssets += 1
					if status == Enum.AssetFetchStatus.Success then
						report.loadedAssets += 1
					else
						report.failedAssets += 1 -- Failure / TimedOut / None
					end
				end)
			end)
			preloadDone = true
		end)
	end
	local preloadStart = os.clock()
	while not preloadDone do
		setProgress(
			0.60 + 0.36 * (if report.totalAssets > 0 then report.checkedAssets / report.totalAssets else 1),
			"Preloading assets...",
			string.format("Assets %d / %d checked", report.checkedAssets, report.totalAssets)
		)
		if os.clock() - preloadStart > PRELOAD_TIMEOUT then
			report.failSafe = true
			break
		end
		task.wait(0.05)
	end
	-- Assets that never reported back (timeout) count as failed for an honest summary
	if report.checkedAssets < report.totalAssets then
		report.failedAssets += report.totalAssets - report.checkedAssets
	end

	-- Let Roblox's own content request queue drain (bounded)
	local queueStart = os.clock()
	while ContentProvider.RequestQueueSize > 0 and os.clock() - queueStart < QUEUE_TIMEOUT do
		setProgress(0.97, "Finishing asset requests...", string.format("%d requests remaining", ContentProvider.RequestQueueSize))
		task.wait(0.1)
	end

	-- A few rendered frames behind the cover so the first visible frame is complete
	for _ = 1, 3 do
		RunService.RenderStepped:Wait()
	end

	--------------------------------------------------------------------------
	-- Finish: reveal the title screen and unlock PLAY
	--------------------------------------------------------------------------
	barFill.Size = UDim2.fromScale(1, 1)
	shownProgress = 1
	stageLabel.Text = if report.failSafe then "READY  ·  100%" else "WORLD VERIFIED — READY  ·  100%"
	detailLabel.Text = string.format(
		"Systems %d / %d   ·   World parts %s / %s   ·   Assets %d / %d",
		report.milestones,
		#MILESTONES,
		comma(report.replicated),
		comma(report.expected),
		report.loadedAssets,
		report.totalAssets
	)
	worldLoaded = true
	playButton.Active = true
	playButton.Text = "PLAY"
	TweenService:Create(playButton, TweenInfo.new(0.4), { BackgroundTransparency = 0.02, TextTransparency = 0 }):Play()

	print(string.format(
		"[TradesLoader] Ready in %.1fs | Milestones: %d/%d%s | Replicated Parts: %s/%s | Assets: %d/%d (failed: %d)%s",
		os.clock() - startedAt,
		report.milestones,
		#MILESTONES,
		if #report.missing > 0 then " (missing: " .. table.concat(report.missing, ", ") .. ")" else "",
		comma(report.replicated),
		comma(report.expected),
		report.loadedAssets,
		report.totalAssets,
		report.failedAssets,
		if report.failSafe then " | fail-safe timeout used" else ""
	))

	local fade = TweenInfo.new(0.9, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)
	for _, d in ipairs(cover:GetDescendants()) do
		if d:IsA("TextLabel") then
			TweenService:Create(d, fade, { TextTransparency = 1 }):Play()
		elseif d:IsA("ImageLabel") then
			TweenService:Create(d, fade, { ImageTransparency = 1 }):Play()
		elseif d:IsA("Frame") then
			TweenService:Create(d, fade, { BackgroundTransparency = 1 }):Play()
		end
	end
	local out = TweenService:Create(cover, fade, { BackgroundTransparency = 1 })
	out:Play()
	out.Completed:Wait()
	coverGui:Destroy()
end)

--------------------------------------------------------------------------------
-- Entrance
--------------------------------------------------------------------------------

showArtInstant(1)
setCaption(1, false)
captionPill.GroupTransparency = 0

TweenService:Create(bootFade, TweenInfo.new(1.4, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), { BackgroundTransparency = 1 }):Play()
task.delay(0.5, function()
	TweenService:Create(fg, TweenInfo.new(1.1, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), { GroupTransparency = 0 }):Play()
end)

--------------------------------------------------------------------------------
-- PLAY -> fade overlay + GTA-style camera drop-in
--------------------------------------------------------------------------------

local started = false

local function play()
	if started or not worldLoaded then
		return
	end
	started = true
	ContextActionService:UnbindAction(INTRO_ACTION)
	playButton.Active = false
	controlsButton.Active = false

	-- Fade the title overlay (foreground + artwork + vignette) away
	local fadeInfo = TweenInfo.new(0.55, Enum.EasingStyle.Quart, Enum.EasingDirection.InOut)
	TweenService:Create(fg, fadeInfo, { GroupTransparency = 1 }):Play()
	TweenService:Create(artA, fadeInfo, { ImageTransparency = 1 }):Play()
	TweenService:Create(artB, fadeInfo, { ImageTransparency = 1 }):Play()
	TweenService:Create(dip, fadeInfo, { BackgroundTransparency = 1 }):Play()
	for _, child in ipairs(gui:GetChildren()) do
		if child:IsA("Frame") and string.sub(child.Name, 1, 8) == "Vignette" then
			TweenService:Create(child, fadeInfo, { BackgroundTransparency = 1 }):Play()
		end
	end
	catcher.Active = false

	-- Start the drop from wherever the cinematic camera is now, lifted to an elevated aerial view
	playing = false
	local cam = Workspace.CurrentCamera
	local fromCF = if cam then cam.CFrame else lastCF
	local gameplayCF = gameplayCameraPose()
	local aerialPos = gameplayCF.Position + Vector3.new(0, 46, 0) + gameplayCF.LookVector * -18
	local lookTarget = gameplayCF.Position + gameplayCF.LookVector * 30
	-- Blend a little of the current shot's heading so the lift to the aerial feels continuous
	local aerialCF = CFrame.lookAt(aerialPos, lookTarget)
	dropFromCF = fromCF:Lerp(aerialCF, 0.85)
	dropFromFov = math.max(lastFov, 64)
	dropStart = os.clock()
	dropping = true

	-- Safety net in case render stepping is interrupted
	task.delay(DROP_SECONDS + 1.5, function()
		finishIntro()
		if gui.Parent then
			gui:Destroy()
		end
	end)
end

playButton.Activated:Connect(play)

-- Fallback: once PLAY has been pressed, TradesIntroOpen can never stay stuck true.
task.spawn(function()
	while not started do
		task.wait(0.25)
	end
	task.wait(DROP_SECONDS + 3)
	if not finished then
		finishIntro()
	end
	player:SetAttribute("TradesIntroOpen", false)
end)

ContextActionService:BindActionAtPriority(INTRO_ACTION, function(_name: string, state: Enum.UserInputState)
	if started then
		return Enum.ContextActionResult.Pass
	end
	if state == Enum.UserInputState.Begin then
		play()
	end
	return Enum.ContextActionResult.Sink
end, false, Enum.ContextActionPriority.High.Value + 100, Enum.KeyCode.Return, Enum.KeyCode.KeypadEnter, Enum.KeyCode.Space)

player.CharacterAdded:Connect(function()
	if not finished then
		player:SetAttribute("TradesIntroOpen", true)
	end
end)

print(string.format("[Trades] Opening title screen ready (%d shots). PLAY / [Enter] / [Space] to drop into the city.", #slides))

return nil
