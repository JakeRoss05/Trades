--!strict
-- MinimapController.client.luau
-- GTA-style corner minimap HUD, [M] full-screen interactive map, crosshair GPS waypoints (Space),
-- road-snapped A* routes (via MapCatalog.FindRoadPath) drawn on the 2D minimap and full map,
-- and auto-clear when the player arrives.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")
local Workspace = game:GetService("Workspace")
local Lighting = game:GetService("Lighting")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapCatalog = require(Shared:WaitForChild("MapCatalog"))
local BrandConfig = require(Shared:WaitForChild("BrandConfig"))

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

--------------------------------------------------------------------------------
-- Tuning
--------------------------------------------------------------------------------

local MINIMAP_WIDTH = 252 -- px, flat horizontal-rectangle iOS minimap in the bottom-left corner
local MINIMAP_HEIGHT = 154 -- px
local MINIMAP_VIEW_NEAR = 320 -- studs across the minimap when stationary
local MINIMAP_VIEW_FAR = 740 -- studs across the minimap at top speed
local SPEED_FOR_MAX_ZOOM = 90 -- studs/second at which the minimap is fully zoomed out
local FULLMAP_MIN_ZOOM = 1
local FULLMAP_MAX_ZOOM = 10
local GPS_COLOUR = Color3.fromRGB(152, 98, 255) -- vibrant purple GPS route
local WAYPOINT_COLOUR = Color3.fromRGB(156, 102, 255) -- solid purple waypoint dot
local WAYPOINT_DOT_FULL = 14 -- px, solid dot on the full map
local WAYPOINT_DOT_MINI = 11 -- px, solid dot on the minimap
local ROAD_SNAP_TOLERANCE = 3 -- studs; a route end further than this from a road is off-road
local PLAYER_COLOUR = Color3.fromRGB(116, 224, 152) -- mint-green player arrow
local GLASS_COLOUR = Color3.fromRGB(16, 18, 24) -- dark frosted iOS glass
local GLASS_TRANSPARENCY = 0.36
local HAIRLINE_TRANSPARENCY = 0.86
local MINI_ROAD_COLOUR = Color3.fromRGB(224, 228, 235)
local PANEL_COLOUR = Color3.fromRGB(18, 22, 28)
local ROAD_COLOUR = Color3.fromRGB(128, 134, 144)
local GROUND_COLOUR = Color3.fromRGB(58, 64, 60)
local BLOCK_COLOUR = Color3.fromRGB(80, 88, 82)
local TEXT_COLOUR = Color3.fromRGB(245, 247, 250)
local ARRIVE_RADIUS = MapCatalog.ARRIVAL_RADIUS_STUDS

--------------------------------------------------------------------------------
-- State
--------------------------------------------------------------------------------

type Waypoint = {
	position: Vector3,
	label: string,
	poiId: string?,
}

local waypoint: Waypoint? = nil
local route: MapCatalog.RoadPath? = nil
local lastRouteOrigin: Vector3? = nil

local rotateWithHeading = true -- false = north-up
-- Single-select filter: nil means no pill is selected and every POI is shown.
local selectedCategory: string? = nil

local function categoryVisible(category: string): boolean
	return selectedCategory == nil or selectedCategory == category
end

local fullMapOpen = false
local fullMapZoom = 1 -- currently displayed zoom (glides toward targetZoom)
local targetZoom = 1
local fullMapPan = Vector2.zero -- studs, currently displayed pan
local targetPan = Vector2.zero -- studs

--------------------------------------------------------------------------------
-- Player helpers
--------------------------------------------------------------------------------

local function getTrackedPart(): BasePart?
	local character = player.Character
	if not character then
		return nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local seat = humanoid and humanoid.SeatPart
	if seat then
		return seat -- follow the van while driving
	end
	return character:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function getPlayerPosition(): Vector3
	local part = getTrackedPart()
	return if part then part.Position else Vector3.zero
end

--- Camera heading in radians, 0 = looking north (-Z), increasing clockwise.
--- Uses where the player is LOOKING (the camera), not where the character model faces.
local function getCameraHeading(): number
	local camera = Workspace.CurrentCamera
	if not camera then
		return 0
	end
	local look = camera.CFrame.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	if flat.Magnitude < 1e-3 then
		-- Looking straight up or down: fall back to the camera's up vector projected on XZ.
		local up = camera.CFrame.UpVector
		flat = Vector3.new(up.X, 0, up.Z) * (if look.Y > 0 then -1 else 1)
	end
	return math.atan2(flat.X, -flat.Z)
end

--- Direction the character model (or vehicle) is facing, for the player arrow.
local function getCharacterHeading(): number
	local part = getTrackedPart()
	if not part then
		return 0
	end
	local look = part.CFrame.LookVector
	return math.atan2(look.X, -look.Z)
end

--------------------------------------------------------------------------------
-- GUI helpers
--------------------------------------------------------------------------------

local function corner(parent: Instance, radius: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = parent
end

local function stroke(parent: Instance, colour: Color3, thickness: number): UIStroke
	local s = Instance.new("UIStroke")
	s.Color = colour
	s.Thickness = thickness
	s.Parent = parent
	return s
end

local function thinStrokeSafe(parent: Instance)
	local s = Instance.new("UIStroke")
	s.Color = Color3.fromRGB(255, 255, 255)
	s.Transparency = HAIRLINE_TRANSPARENCY
	s.Thickness = 1
	s.Parent = parent
end

local function makeLabel(parent: Instance, text: string, size: number): TextLabel
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBold
	label.TextSize = size
	label.TextColor3 = TEXT_COLOUR
	label.Text = text
	label.Parent = parent
	return label
end

local gui = Instance.new("ScreenGui")
gui.Name = "TradesMapGui"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 30
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.Parent = playerGui

--------------------------------------------------------------------------------
-- Corner minimap HUD
--------------------------------------------------------------------------------

local minimapFrame = Instance.new("CanvasGroup") -- clips children to the rounded radar shape
minimapFrame.Name = "Minimap"
minimapFrame.AnchorPoint = Vector2.new(0, 1)
minimapFrame.Position = UDim2.new(0, 16, 1, -16)
minimapFrame.Size = UDim2.fromOffset(MINIMAP_WIDTH, MINIMAP_HEIGHT)
minimapFrame.BackgroundColor3 = Color3.fromRGB(16, 18, 24)
minimapFrame.BackgroundTransparency = 0.30
minimapFrame.BorderSizePixel = 0
minimapFrame.ClipsDescendants = true
minimapFrame.Parent = gui
minimapFrame.Visible = false -- MOD-28: hidden until gameplay starts
corner(minimapFrame, 18)
local minimapStroke = stroke(minimapFrame, Color3.fromRGB(255, 255, 255), 1)
minimapStroke.Transparency = 0.84

-- Flat 2D GTA VI-style radar: centred rotating Pivot + UIScale + single flat world MapLayer.
-- Eliminates all globe/edge-clamping distortion completely!
local MINI_BASE_PX = 0.55 -- base flat pixels per world stud inside MapLayer
local minimapPivot = Instance.new("Frame")
minimapPivot.Name = "Pivot"
minimapPivot.AnchorPoint = Vector2.new(0.5, 0.5)
minimapPivot.Position = UDim2.fromScale(0.5, 0.5)
minimapPivot.Size = UDim2.fromOffset(0, 0)
minimapPivot.BackgroundTransparency = 1
minimapPivot.Parent = minimapFrame

local minimapScale = Instance.new("UIScale")
minimapScale.Scale = 1
minimapScale.Parent = minimapPivot

local minimapLayer = Instance.new("Frame")
minimapLayer.Name = "MapLayer"
minimapLayer.BackgroundTransparency = 1
minimapLayer.Size = UDim2.fromOffset(0, 0)
minimapLayer.ClipsDescendants = false
minimapLayer.Parent = minimapPivot

local playerArrow = makeLabel(minimapFrame, "▲", 20)
playerArrow.Name = "PlayerArrow"
playerArrow.AnchorPoint = Vector2.new(0.5, 0.5)
playerArrow.Position = UDim2.fromScale(0.5, 0.5)
playerArrow.Size = UDim2.fromOffset(24, 24)
playerArrow.TextColor3 = PLAYER_COLOUR
playerArrow.TextStrokeColor3 = Color3.fromRGB(8, 10, 14)
playerArrow.TextStrokeTransparency = 0.4
playerArrow.ZIndex = 10

local minimapInfo = makeLabel(gui, "", 13)
minimapInfo.Name = "MinimapInfo"
minimapInfo.AnchorPoint = Vector2.new(0, 1)
minimapInfo.Position = UDim2.new(0, 16, 1, -(MINIMAP_HEIGHT + 22))
minimapInfo.Size = UDim2.fromOffset(MINIMAP_WIDTH + 120, 18)
minimapInfo.TextXAlignment = Enum.TextXAlignment.Left
minimapInfo.Visible = false -- MOD-28: bottom-left GPS / location line hidden until gameplay starts

local modeButton = Instance.new("TextButton")
modeButton.Name = "CompassMode"
modeButton.AnchorPoint = Vector2.new(0, 1)
modeButton.Position = UDim2.new(0, MINIMAP_WIDTH + 24, 1, -16)
modeButton.Size = UDim2.fromOffset(96, 26)
modeButton.BackgroundColor3 = GLASS_COLOUR
modeButton.BackgroundTransparency = GLASS_TRANSPARENCY
modeButton.Font = Enum.Font.GothamMedium
modeButton.TextColor3 = TEXT_COLOUR
modeButton.Font = Enum.Font.GothamBold
modeButton.TextSize = 12
modeButton.Text = "Heading-up"
modeButton.Visible = false -- removed from HUD; [N] still toggles North-Up silently
corner(modeButton, 10)
thinStrokeSafe(modeButton)

local mapButton = Instance.new("TextButton")
mapButton.Name = "OpenMap"
mapButton.AnchorPoint = Vector2.new(1, 1)
mapButton.Position = UDim2.new(1, -18, 1, -18) -- bottom-right corner
mapButton.Size = UDim2.fromOffset(96, 26)
mapButton.BackgroundColor3 = GLASS_COLOUR
mapButton.BackgroundTransparency = GLASS_TRANSPARENCY
mapButton.Font = Enum.Font.GothamMedium
mapButton.TextColor3 = TEXT_COLOUR
mapButton.Font = Enum.Font.GothamBold
mapButton.TextSize = 12
mapButton.Text = "Map [M]"
mapButton.Parent = gui
mapButton.Visible = false -- MOD-28: hidden until gameplay starts
corner(mapButton, 10)
thinStrokeSafe(mapButton)

-- MOD-28: gameplay HUD (bottom-left minimap + GPS / location line + "Map [M]") stays hidden until
-- gameplay has actually started: TradesIntroOpen must be false AND the intro must have been seen.
-- Treating a missing attribute as "intro" also covers the first frames before IntroController runs.
local function introScreenActive(): boolean
	return player:GetAttribute("TradesIntroOpen") ~= false or player:GetAttribute("TradesIntroSeen") ~= true
end

local function refreshHudVisibility()
	local hide = introScreenActive() or fullMapOpen
	-- SETTINGS: Phone > Settings > Minimap ("TradesSetting_Minimap", default true) hides only the
	-- corner minimap + GPS info line; the [M] full map and the "Map [M]" pill keep working.
	local minimapOff = player:GetAttribute("TradesSetting_Minimap") == false
	minimapFrame.Visible = (not hide) and (not minimapOff)
	mapButton.Visible = not hide
	minimapInfo.Visible = (not hide) and (not minimapOff)
end
player:GetAttributeChangedSignal("TradesIntroOpen"):Connect(refreshHudVisibility)
player:GetAttributeChangedSignal("TradesIntroSeen"):Connect(refreshHudVisibility)
player:GetAttributeChangedSignal("TradesSetting_Minimap"):Connect(refreshHudVisibility)
refreshHudVisibility()

--------------------------------------------------------------------------------
-- HUD-FIX: lift bottom-right pills above the Driving HUD while driving
--   on foot: y -18 · driving: y -108 (8px above speedometer) · driving + damage pill: y -170
--------------------------------------------------------------------------------
local PILL_SLOT_TWEEN = TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local pillSlotTween: Tween? = nil
local pillSlotY: number? = nil

local function drivingHudBlockingModal(): boolean
	return player:GetAttribute("TradesIntroOpen") == true
		or player:GetAttribute("MapOpen") == true
		or player:GetAttribute("PhoneOpen") == true
		or player:GetAttribute("RepairModalOpen") == true
end

local function refreshPillSlot()
	local y = -18
	-- Only lift while the Driving HUD is actually on screen (it hides under modals).
	if player:GetAttribute("TradesDriving") == true and not drivingHudBlockingModal() then
		y = if player:GetAttribute("TradesDamagePillVisible") == true then -170 else -108
	end
	if y == pillSlotY then
		return
	end
	pillSlotY = y
	if pillSlotTween then
		pillSlotTween:Cancel()
	end
	pillSlotTween = TweenService:Create(mapButton, PILL_SLOT_TWEEN, { Position = UDim2.new(1, -18, 1, y) })
	;(pillSlotTween :: Tween):Play()
end

for _, attr in ipairs({ "TradesDriving", "TradesDamagePillVisible", "TradesIntroOpen", "MapOpen", "PhoneOpen", "RepairModalOpen" }) do
	player:GetAttributeChangedSignal(attr):Connect(refreshPillSlot)
end
refreshPillSlot()

--------------------------------------------------------------------------------
-- Full-screen map: dark frosted iOS glass over the blurred live 3D world
--------------------------------------------------------------------------------

local function thinStroke(parent: Instance, colour: Color3, transparency: number): UIStroke
	local s = Instance.new("UIStroke")
	s.Color = colour
	s.Transparency = transparency
	s.Thickness = 1
	s.Parent = parent
	return s
end

local function glass(frame: GuiObject, radius: number, transparency: number?)
	frame.BackgroundColor3 = GLASS_COLOUR
	frame.BackgroundTransparency = transparency or GLASS_TRANSPARENCY
	frame.BorderSizePixel = 0
	corner(frame, radius)
	thinStroke(frame, Color3.fromRGB(255, 255, 255), HAIRLINE_TRANSPARENCY)
end

local mapTransitionToken = 0

-- World blur while the map is open
-- Photographic colour grading while the map is open (GTA V / RDR2 camera-shot feel)
local mapCC = Lighting:FindFirstChild("TradesMapCC") :: ColorCorrectionEffect?
if not mapCC then
	local cc = Instance.new("ColorCorrectionEffect")
	cc.Name = "TradesMapCC"
	cc.Saturation = 0
	cc.Contrast = 0
	cc.Brightness = 0
	cc.Enabled = false
	cc.Parent = Lighting
	mapCC = cc
end
local ccTweens: { Tween } = {}
local function setMapColorCorrection(open: boolean, info: TweenInfo, token: number)
	local cc = mapCC :: ColorCorrectionEffect
	for _, t in ipairs(ccTweens) do
		t:Cancel()
	end
	table.clear(ccTweens)
	if open then
		cc.Enabled = true
		cc.Brightness = 0.10
		local tGrade = TweenService:Create(cc, info, { Saturation = -0.22, Contrast = 0.08 })
		local tBright = TweenService:Create(cc, TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Brightness = 0 })
		table.insert(ccTweens, tGrade)
		table.insert(ccTweens, tBright)
		tGrade:Play()
		tBright:Play()
	else
		local tReset = TweenService:Create(cc, info, { Saturation = 0, Contrast = 0, Brightness = 0 })
		table.insert(ccTweens, tReset)
		tReset:Play()
		task.delay(info.Time + 0.02, function()
			if token == mapTransitionToken and not fullMapOpen then
				cc.Saturation = 0
				cc.Contrast = 0
				cc.Brightness = 0
				cc.Enabled = false
			end
		end)
	end
end

local mapBlur = Lighting:FindFirstChild("TradesMapBlur") :: BlurEffect?
if not mapBlur then
	local b = Instance.new("BlurEffect")
	b.Name = "TradesMapBlur"
	b.Size = 0
	b.Enabled = false
	b.Parent = Lighting
	mapBlur = b
end
local blurTween: Tween? = nil
local function setMapBlur(open: boolean, info: TweenInfo?, token: number?)
	local blur = mapBlur :: BlurEffect
	if blurTween then
		blurTween:Cancel()
	end
	if open then
		blur.Enabled = true
	end
	local tween = TweenService:Create(blur, info or TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Size = if open then 38 else 0,
	})
	blurTween = tween
	tween:Play()
	if not open then
		tween.Completed:Connect(function(state: Enum.PlaybackState)
			if state == Enum.PlaybackState.Completed and not fullMapOpen and (token == nil or token == mapTransitionToken) then
				blur.Enabled = false
			end
		end)
	end
end

-- Dark translucent scrim so the blurred 3D world glows through
local fullMapRoot = Instance.new("Frame")
fullMapRoot.Name = "FullMap"
fullMapRoot.Size = UDim2.fromScale(1, 1)
fullMapRoot.BackgroundColor3 = Color3.fromRGB(8, 10, 14)
fullMapRoot.BackgroundTransparency = 0.56
fullMapRoot.BorderSizePixel = 0
fullMapRoot.Visible = false
fullMapRoot.Active = false
fullMapRoot.Parent = gui

-- Subtle cool-white shutter flash on map open (above scrim, below floating pills)
local shutterFlash = Instance.new("Frame")
shutterFlash.Name = "ShutterFlash"
shutterFlash.Size = UDim2.fromScale(1, 1)
shutterFlash.BackgroundColor3 = Color3.fromRGB(235, 240, 250)
shutterFlash.BackgroundTransparency = 1
shutterFlash.BorderSizePixel = 0
shutterFlash.Active = false
shutterFlash.ZIndex = 3
shutterFlash.Parent = fullMapRoot

-- The viewport fills the whole screen and clips the pannable/zoomable map canvas.
local mapViewport = Instance.new("CanvasGroup") -- lets the whole map fade as one layer
mapViewport.Name = "Viewport"
mapViewport.Size = UDim2.fromScale(1, 1)
mapViewport.BackgroundTransparency = 1
mapViewport.BorderSizePixel = 0
mapViewport.ClipsDescendants = true
mapViewport.Active = false
mapViewport.Parent = fullMapRoot

local mapCanvas = Instance.new("Frame")
mapCanvas.Name = "Canvas"
mapCanvas.BackgroundTransparency = 1
mapCanvas.Parent = mapViewport

-- Top-centre floating glass capsule: title + live GPS distance/ETA
local topBar = Instance.new("Frame")
topBar.Name = "TopBar"
topBar.AnchorPoint = Vector2.new(0.5, 0)
topBar.Position = UDim2.new(0.5, 0, 0, 14)
topBar.Size = UDim2.new(0.6, 0, 0, 44)
topBar.Parent = fullMapRoot
glass(topBar, 22)
local topBarLimit = Instance.new("UISizeConstraint")
topBarLimit.MaxSize = Vector2.new(620, 44)
topBarLimit.MinSize = Vector2.new(260, 44)
topBarLimit.Parent = topBar

local topLayout = Instance.new("UIListLayout")
topLayout.FillDirection = Enum.FillDirection.Horizontal
topLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
topLayout.VerticalAlignment = Enum.VerticalAlignment.Center
topLayout.Padding = UDim.new(0, 12)
topLayout.SortOrder = Enum.SortOrder.LayoutOrder
topLayout.Parent = topBar

local mapTitle = makeLabel(topBar, "City Map", 15)
mapTitle.LayoutOrder = 1
mapTitle.AutomaticSize = Enum.AutomaticSize.X
mapTitle.Size = UDim2.new(0, 0, 1, 0)

local topDivider = Instance.new("Frame")
topDivider.LayoutOrder = 2
topDivider.Size = UDim2.fromOffset(1, 18)
topDivider.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
topDivider.BackgroundTransparency = 0.75
topDivider.BorderSizePixel = 0
topDivider.Parent = topBar

local routeInfo = makeLabel(topBar, "Centre the crosshair on a place, then press Space to set a GPS waypoint.", 13)
routeInfo.LayoutOrder = 3
routeInfo.Font = Enum.Font.GothamMedium
routeInfo.TextTransparency = 0.08
routeInfo.AutomaticSize = Enum.AutomaticSize.X
routeInfo.Size = UDim2.new(0, 0, 1, 0)
routeInfo.TextTruncate = Enum.TextTruncate.AtEnd

-- Top-left floating TRADES brand pill on the full-screen [M] map
local brandPill = Instance.new("Frame")
brandPill.Name = "BrandPill"
brandPill.AnchorPoint = Vector2.new(0, 0)
brandPill.Position = UDim2.new(0, 18, 0, 14)
brandPill.Size = UDim2.fromOffset(132, 44)
brandPill.Parent = fullMapRoot
glass(brandPill, 22)
local brandLogo = BrandConfig.BuildLogo(brandPill, { variant = "white", name = "TradesLogo" })
brandLogo.AnchorPoint = Vector2.new(0.5, 0.5)
brandLogo.Position = UDim2.fromScale(0.5, 0.5)
brandLogo.Size = UDim2.new(1, -26, 1, -16)

-- Right-side floating filter pills (label left, coloured badge right)
local filterColumn = Instance.new("Frame")
filterColumn.Name = "Filters"
filterColumn.AnchorPoint = Vector2.new(1, 0.5)
filterColumn.Position = UDim2.new(1, -18, 0.5, 0)
filterColumn.Size = UDim2.fromOffset(196, 0)
filterColumn.AutomaticSize = Enum.AutomaticSize.Y
filterColumn.BackgroundTransparency = 1
filterColumn.Parent = fullMapRoot

local filterLayout = Instance.new("UIListLayout")
filterLayout.Padding = UDim.new(0, 7)
filterLayout.HorizontalAlignment = Enum.HorizontalAlignment.Right
filterLayout.SortOrder = Enum.SortOrder.LayoutOrder
filterLayout.Parent = filterColumn

type FilterPill = { button: TextButton, dot: TextLabel, label: TextLabel, outline: UIStroke, colour: Color3 }
local filterButtons: { [string]: FilterPill } = {}
for index, meta in ipairs(MapCatalog.Categories) do
	local button = Instance.new("TextButton")
	button.Name = "Filter_" .. meta.category
	button.LayoutOrder = index
	button.AutomaticSize = Enum.AutomaticSize.X
	button.Size = UDim2.fromOffset(0, 28)
	button.AutoButtonColor = false
	button.Text = ""
	button.Parent = filterColumn
	glass(button, 10)

	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 12)
	pad.PaddingRight = UDim.new(0, 10)
	pad.Parent = button

	local row = Instance.new("UIListLayout")
	row.FillDirection = Enum.FillDirection.Horizontal
	row.VerticalAlignment = Enum.VerticalAlignment.Center
	row.Padding = UDim.new(0, 8)
	row.SortOrder = Enum.SortOrder.LayoutOrder
	row.Parent = button

	local label = makeLabel(button, meta.label, 13)
	label.LayoutOrder = 1
	label.Font = Enum.Font.GothamMedium
	label.AutomaticSize = Enum.AutomaticSize.X
	label.Size = UDim2.new(0, 0, 1, 0)

	local dot = Instance.new("TextLabel")
	dot.Name = "Dot"
	dot.LayoutOrder = 2
	dot.Size = UDim2.fromOffset(16, 16)
	dot.BackgroundColor3 = meta.colour
	dot.BorderSizePixel = 0
	dot.Font = Enum.Font.GothamBlack
	dot.TextSize = 10
	dot.TextColor3 = Color3.fromRGB(16, 18, 24)
	dot.Text = meta.icon
	dot.Parent = button
	corner(dot, 8)

	local outline = button:FindFirstChildOfClass("UIStroke") :: UIStroke
	filterButtons[meta.category] = { button = button, dot = dot, label = label, outline = outline, colour = meta.colour }
end

-- Bottom-right minimalist controls legend pill
local bottomBar = Instance.new("Frame")
bottomBar.Name = "BottomBar"
bottomBar.AnchorPoint = Vector2.new(1, 1)
bottomBar.Position = UDim2.new(1, -18, 1, -16)
bottomBar.Size = UDim2.fromOffset(0, 36)
bottomBar.AutomaticSize = Enum.AutomaticSize.X
bottomBar.Parent = fullMapRoot
glass(bottomBar, 12, 0.34)

local bottomPad = Instance.new("UIPadding")
bottomPad.PaddingLeft = UDim.new(0, 12)
bottomPad.PaddingRight = UDim.new(0, 8)
bottomPad.Parent = bottomBar

local bottomLayout = Instance.new("UIListLayout")
bottomLayout.FillDirection = Enum.FillDirection.Horizontal
bottomLayout.VerticalAlignment = Enum.VerticalAlignment.Center
bottomLayout.Padding = UDim.new(0, 6)
bottomLayout.SortOrder = Enum.SortOrder.LayoutOrder
bottomLayout.Parent = bottomBar

local legendOrder = 0
local function legendLabel(text: string, dim: boolean?): TextLabel
	legendOrder += 1
	local l = makeLabel(bottomBar, text, 12)
	l.LayoutOrder = legendOrder
	l.Font = Enum.Font.GothamMedium
	l.TextTransparency = if dim then 0.35 else 0.05
	l.AutomaticSize = Enum.AutomaticSize.X
	l.Size = UDim2.new(0, 0, 1, 0)
	return l
end

local function keycap(text: string): TextLabel
	legendOrder += 1
	local k = Instance.new("TextLabel")
	k.LayoutOrder = legendOrder
	k.AutomaticSize = Enum.AutomaticSize.X
	k.Size = UDim2.fromOffset(0, 20)
	k.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	k.BackgroundTransparency = 0.88
	k.Font = Enum.Font.GothamBold
	k.TextSize = 11
	k.TextColor3 = Color3.fromRGB(245, 247, 250)
	k.Text = text
	k.Parent = bottomBar
	corner(k, 5)
	local kp = Instance.new("UIPadding")
	kp.PaddingLeft = UDim.new(0, 6)
	kp.PaddingRight = UDim.new(0, 6)
	kp.Parent = k
	thinStroke(k, Color3.fromRGB(255, 255, 255), 0.8)
	return k
end

local function legendGap()
	legendOrder += 1
	local g = Instance.new("Frame")
	g.LayoutOrder = legendOrder
	g.Size = UDim2.fromOffset(6, 1)
	g.BackgroundTransparency = 1
	g.Parent = bottomBar
end

local function legendChip(name: string, text: string): TextButton
	legendOrder += 1
	local b = Instance.new("TextButton")
	b.Name = name
	b.LayoutOrder = legendOrder
	b.AutomaticSize = Enum.AutomaticSize.X
	b.Size = UDim2.fromOffset(0, 24)
	b.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	b.BackgroundTransparency = 0.92
	b.AutoButtonColor = true
	b.Font = Enum.Font.GothamMedium
	b.TextSize = 12
	b.TextColor3 = Color3.fromRGB(245, 247, 250)
	b.Text = text
	b.Parent = bottomBar
	corner(b, 7)
	local p = Instance.new("UIPadding")
	p.PaddingLeft = UDim.new(0, 8)
	p.PaddingRight = UDim.new(0, 8)
	p.Parent = b
	return b
end

local touchOnlyDevice = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
-- Mobile: lift the minimap to the top-left so the bottom-left thumbstick never covers it (desktop stays bottom-left)
if touchOnlyDevice then
	minimapFrame.AnchorPoint = Vector2.new(0, 0)
	minimapFrame.Position = UDim2.new(0, 14, 0, 56)
	minimapInfo.AnchorPoint = Vector2.new(0, 0)
	minimapInfo.Position = UDim2.new(0, 14, 0, 56 + MINIMAP_HEIGHT + 4)
end

legendLabel("Zoom", true)
keycap(if touchOnlyDevice then "Pinch" else "Scroll")
legendGap()
legendLabel("Waypoint", true)
keycap(if touchOnlyDevice then "Tap" else "Space")
legendGap()

local mobileSetButton: TextButton? = nil
if touchOnlyDevice then
	mobileSetButton = legendChip("SetWaypoint", "Set Waypoint")
end
local clearButton = legendChip("ClearWaypoint", "Clear")
keycap("Backspace")
legendGap()
local closeButton = legendChip("CloseMap", "Close")
keycap("M")

-- Sleek long fading hairline centre crosshair
local crosshair = Instance.new("Frame")
crosshair.Name = "CentreCrosshair"
crosshair.AnchorPoint = Vector2.new(0.5, 0.5)
crosshair.Position = UDim2.fromScale(0.5, 0.5)
crosshair.Size = UDim2.fromOffset(280, 280)
crosshair.BackgroundTransparency = 1
crosshair.ZIndex = 15
crosshair.Parent = fullMapRoot

local function expSmooth(speed: number, dt: number): number
	return 1 - math.exp(-speed * dt)
end

local CROSSHAIR_GAP = 7 -- px from dead centre; leaves a crisp 14px open centre gap with NO middle circle
local CROSSHAIR_ARM_LENGTH = 24 -- longer bold GTA V-style arm length
local CROSSHAIR_ARM_THICKNESS = 3 -- thicker, crisp GTA V-style arms
local CROSSHAIR_ARM_TRANSPARENCY = 0.0
local crosshairArms: { Frame } = {}

local function crosshairArm(vertical: boolean, positive: boolean)
	local arm = Instance.new("Frame")
	arm.AnchorPoint = Vector2.new(0.5, 0.5)
	local offset = CROSSHAIR_GAP + CROSSHAIR_ARM_LENGTH / 2
	if vertical then
		arm.Size = UDim2.fromOffset(CROSSHAIR_ARM_THICKNESS, CROSSHAIR_ARM_LENGTH)
		arm.Position = UDim2.new(0.5, 0, 0.5, if positive then offset else -offset)
	else
		arm.Size = UDim2.fromOffset(CROSSHAIR_ARM_LENGTH, CROSSHAIR_ARM_THICKNESS)
		arm.Position = UDim2.new(0.5, if positive then offset else -offset, 0.5, 0)
	end
	arm.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	arm.BackgroundTransparency = CROSSHAIR_ARM_TRANSPARENCY
	arm.BorderSizePixel = 0
	arm.ZIndex = 16
	arm.Parent = crosshair
	corner(arm, 1)

	-- Subtle 1px dark outline so the white GTA V crosshair reads effortlessly over roads and terrain
	local outline = Instance.new("UIStroke")
	outline.Color = Color3.fromRGB(8, 10, 14)
	outline.Transparency = 0.30
	outline.Thickness = 1
	outline.Parent = arm

	table.insert(crosshairArms, arm)
end
crosshairArm(true, false)
crosshairArm(true, true)
crosshairArm(false, false)
crosshairArm(false, true)


-- Highlight ring drawn around the pin under the crosshair
local highlightRing = Instance.new("Frame")
highlightRing.Name = "HighlightRing"
highlightRing.AnchorPoint = Vector2.new(0.5, 0.5)
highlightRing.Size = UDim2.fromOffset(36, 36)
highlightRing.BackgroundTransparency = 1
highlightRing.Visible = false
highlightRing.ZIndex = 6
highlightRing.Parent = mapCanvas
corner(highlightRing, 18)
local highlightStroke = thinStroke(highlightRing, Color3.fromRGB(255, 255, 255), 0)
highlightStroke.Thickness = 2.5

-- Bottom-left frosted readout pill for whatever the crosshair is over
local crosshairPill = Instance.new("Frame") -- display only; never sets a waypoint
crosshairPill.Name = "CrosshairReadout"
crosshairPill.AnchorPoint = Vector2.new(0, 1)
crosshairPill.Position = UDim2.new(0, 16, 1, -16)
crosshairPill.Size = UDim2.fromOffset(320, 54)
crosshairPill.Parent = fullMapRoot
glass(crosshairPill, 12)

local crosshairDot = Instance.new("Frame")
crosshairDot.AnchorPoint = Vector2.new(0, 0.5)
crosshairDot.Position = UDim2.new(0, 14, 0, 19)
crosshairDot.Size = UDim2.fromOffset(11, 11)
crosshairDot.BackgroundColor3 = GPS_COLOUR
crosshairDot.BorderSizePixel = 0
crosshairDot.Parent = crosshairPill
corner(crosshairDot, 6)

local crosshairName = makeLabel(crosshairPill, "", 14)
crosshairName.Font = Enum.Font.GothamBold
crosshairName.Position = UDim2.fromOffset(33, 7)
crosshairName.Size = UDim2.new(1, -45, 0, 20)
crosshairName.TextXAlignment = Enum.TextXAlignment.Left
crosshairName.TextTruncate = Enum.TextTruncate.AtEnd

local crosshairDetail = makeLabel(crosshairPill, "", 12)
crosshairDetail.Font = Enum.Font.GothamMedium
crosshairDetail.TextTransparency = 0.3
crosshairDetail.Position = UDim2.fromOffset(33, 28)
crosshairDetail.Size = UDim2.new(1, -45, 0, 18)
crosshairDetail.TextXAlignment = Enum.TextXAlignment.Left
crosshairDetail.TextTruncate = Enum.TextTruncate.AtEnd

--------------------------------------------------------------------------------
-- Map item pools (roads, blips, route segments) for each map surface
--------------------------------------------------------------------------------

type MapItem = {
	poi: MapCatalog.PointOfInterest?,
	frame: GuiObject,
	edge: { from: string, to: string }?,
	routeIndex: number?,
}

local minimapItems: { MapItem } = {}
local fullMapItems: { MapItem } = {}

local function addRoad(parent: Instance, pool: { MapItem }, edge: { from: string, to: string })
	local line = Instance.new("Frame")
	line.Name = "Road"
	line.AnchorPoint = Vector2.new(0.5, 0.5)
	line.BackgroundColor3 = MINI_ROAD_COLOUR
	line.BackgroundTransparency = 0.2
	line.BorderSizePixel = 0
	line.ZIndex = 2
	line.Parent = parent
	table.insert(pool, { frame = line, edge = edge })
end

local function addBlip(parent: Instance, pool: { MapItem }, p: MapCatalog.PointOfInterest, size: number)
	local blip = Instance.new("TextLabel")
	blip.Name = "Blip_" .. p.id
	blip.AnchorPoint = Vector2.new(0.5, 0.5)
	blip.Size = UDim2.fromOffset(size, size)
	blip.BackgroundColor3 = p.colour
	blip.Font = Enum.Font.GothamBlack
	blip.TextSize = math.floor(size * 0.62)
	blip.TextColor3 = Color3.fromRGB(20, 20, 20)
	blip.Text = p.icon
	blip.ZIndex = 5
	blip.Parent = parent
	corner(blip, size / 2)
	table.insert(pool, { frame = blip, poi = p })
end

local function addRouteSegment(parent: Instance, pool: { MapItem }, index: number)
	local seg = Instance.new("Frame")
	seg.Name = "Route"
	seg.AnchorPoint = Vector2.new(0.5, 0.5)
	seg.BackgroundColor3 = GPS_COLOUR
	seg.BorderSizePixel = 0
	seg.Visible = false
	seg.ZIndex = 4
	seg.Parent = parent
	table.insert(pool, { frame = seg, routeIndex = index })
end

local MAX_ROUTE_SEGMENTS = 128

-- Helper to draw a flat 2D segment directly in world-scaled coordinates on minimapLayer
local function placeFlatMiniSeg(parent: Instance, a: Vector3, b: Vector3, thickness: number, colour: Color3, trans: number, zIndex: number): Frame
	local ax, az = a.X * MINI_BASE_PX, a.Z * MINI_BASE_PX
	local bx, bz = b.X * MINI_BASE_PX, b.Z * MINI_BASE_PX
	local dx, dz = bx - ax, bz - az
	local len = math.sqrt(dx * dx + dz * dz) + thickness * 0.45
	local f = Instance.new("Frame")
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.Position = UDim2.fromOffset((ax + bx) * 0.5, (az + bz) * 0.5)
	f.Size = UDim2.fromOffset(len, thickness)
	f.Rotation = math.deg(math.atan2(dz, dx))
	f.BackgroundColor3 = colour
	f.BackgroundTransparency = trans
	f.BorderSizePixel = 0
	f.ZIndex = zIndex
	f.Parent = parent
	corner(f, thickness * 0.5)
	return f
end

-- Flat 2D Victoria Park & Creek overlays on minimapLayer (drawn ONCE in pure world X/Z!)
do
	local pb = MapCatalog.ParkBounds
	local park = Instance.new("Frame")
	park.Name = "VictoriaPark"
	park.Position = UDim2.fromOffset(pb.minX * MINI_BASE_PX, pb.minZ * MINI_BASE_PX)
	park.Size = UDim2.fromOffset((pb.maxX - pb.minX) * MINI_BASE_PX, (pb.maxZ - pb.minZ) * MINI_BASE_PX)
	park.BackgroundColor3 = Color3.fromRGB(58, 146, 92)
	park.BackgroundTransparency = 0.68
	park.BorderSizePixel = 0
	park.ZIndex = 1
	park.Parent = minimapLayer
	corner(park, 16)

	local creek = MapCatalog.CreekPoints
	for i = 1, #creek - 1 do
		placeFlatMiniSeg(minimapLayer, creek[i], creek[i + 1], 18 * MINI_BASE_PX, Color3.fromRGB(48, 114, 164), 0.42, 1)
	end

	-- Flat 2D GTA VI-style roads: dark casing underneath + crisp light-grey asphalt on top
	for _, seg in ipairs(MapCatalog.RoadSegments) do
		local wPx = math.max(3.5, seg.width * MINI_BASE_PX * 0.32)
		placeFlatMiniSeg(minimapLayer, seg.startPos, seg.endPos, wPx + 2.2, Color3.fromRGB(22, 26, 34), 0.25, 2)
		placeFlatMiniSeg(minimapLayer, seg.startPos, seg.endPos, wPx, MINI_ROAD_COLOUR, 0.12, 3)
	end
end

-- Flat 2D minimap GPS route pool & upright POI badges
local minimapRouteFrames: { Frame } = {}
for i = 1, MAX_ROUTE_SEGMENTS do
	local seg = Instance.new("Frame")
	seg.Name = "MiniRoute_" .. tostring(i)
	seg.AnchorPoint = Vector2.new(0.5, 0.5)
	seg.BackgroundColor3 = GPS_COLOUR
	seg.BorderSizePixel = 0
	seg.Visible = false
	seg.ZIndex = 5
	seg.Parent = minimapLayer
	corner(seg, 2)
	table.insert(minimapRouteFrames, seg)
end

type MiniPoiBadge = { frame: TextLabel, poi: MapCatalog.PointOfInterest }
local minimapPoiBadges: { MiniPoiBadge } = {}
for _, p in ipairs(MapCatalog.GetAllPOIs()) do
	local blip = Instance.new("TextLabel")
	blip.Name = "MiniBlip_" .. p.id
	blip.AnchorPoint = Vector2.new(0.5, 0.5)
	blip.Position = UDim2.fromOffset(p.position.X * MINI_BASE_PX, p.position.Z * MINI_BASE_PX)
	blip.Size = UDim2.fromOffset(15, 15)
	blip.BackgroundColor3 = p.colour
	blip.Font = Enum.Font.GothamBlack
	blip.TextSize = 9
	blip.TextColor3 = Color3.fromRGB(20, 20, 20)
	blip.Text = p.icon
	blip.ZIndex = 6
	blip.Parent = minimapLayer
	corner(blip, 8)
	table.insert(minimapPoiBadges, { frame = blip, poi = p })
end

-- Keep BlockPart type empty for compatibility (curved organic world uses Park + Creek overlays)
type BlockPart = { frame: Frame, centre: Vector3, span: number }
local minimapBlocks: { BlockPart } = {}
local fullMapBlocks: { BlockPart } = {}

-- Full-map Victoria Park & Creek overlays
do
	local pb = MapCatalog.ParkBounds
	local park = Instance.new("Frame")
	park.Name = "FullPark"
	park.AnchorPoint = Vector2.new(0.5, 0.5)
	park.BackgroundColor3 = Color3.fromRGB(64, 156, 100)
	park.BackgroundTransparency = 0.74
	park.BorderSizePixel = 0
	park.ZIndex = 1
	park.Parent = mapCanvas
	corner(park, 12)
	table.insert(fullMapBlocks, {
		frame = park,
		centre = Vector3.new((pb.minX + pb.maxX) * 0.5, 0, (pb.minZ + pb.maxZ) * 0.5),
		span = pb.maxX - pb.minX,
	})
end

for _, edge in ipairs(MapCatalog.RoadEdges) do
	addRoad(mapCanvas, fullMapItems, edge)
end
for _, item in ipairs(fullMapItems) do
	if item.edge then
		local isArterial = (item.edge :: any).roadType == "Arterial" or (item.edge :: any).roadType == "Highway"
		item.frame.BackgroundColor3 = Color3.fromRGB(224, 228, 235)
		item.frame.BackgroundTransparency = if isArterial then 0.16 else 0.30
		item.frame:SetAttribute("RoadThickness", if isArterial then 3.2 else 2.2)
	end
end
for i = 1, MAX_ROUTE_SEGMENTS do
	addRouteSegment(mapCanvas, fullMapItems, i)
end
for _, p in ipairs(MapCatalog.GetAllPOIs()) do
	addBlip(mapCanvas, fullMapItems, p, 24)
end

-- Solid purple waypoint dots (no hollow ring), drawn above the route line so it never pokes through.
local minimapWaypointPin = Instance.new("Frame")
minimapWaypointPin.Name = "MinimapWaypoint"
minimapWaypointPin.AnchorPoint = Vector2.new(0.5, 0.5)
minimapWaypointPin.Size = UDim2.fromOffset(WAYPOINT_DOT_MINI, WAYPOINT_DOT_MINI)
minimapWaypointPin.BackgroundColor3 = WAYPOINT_COLOUR
minimapWaypointPin.BackgroundTransparency = 0
minimapWaypointPin.BorderSizePixel = 0
minimapWaypointPin.Visible = false
minimapWaypointPin.ZIndex = 8
minimapWaypointPin.Parent = minimapLayer
corner(minimapWaypointPin, WAYPOINT_DOT_MINI / 2)

local waypointPin = Instance.new("Frame")
waypointPin.Name = "WaypointPin"
waypointPin.AnchorPoint = Vector2.new(0.5, 0.5)
waypointPin.Size = UDim2.fromOffset(WAYPOINT_DOT_FULL, WAYPOINT_DOT_FULL)
waypointPin.BackgroundColor3 = WAYPOINT_COLOUR
waypointPin.BackgroundTransparency = 0
waypointPin.BorderSizePixel = 0
waypointPin.Visible = false
waypointPin.ZIndex = 8
waypointPin.Parent = mapCanvas
corner(waypointPin, WAYPOINT_DOT_FULL / 2)

local playerMarkerFull = makeLabel(mapCanvas, "▲", 22)

-- Player vehicle (starter van) markers: live position on the minimap and the [M] full map
local function findPlayerVan(): Model?
	for _, child in ipairs(Workspace:GetChildren()) do
		if child:IsA("Model") and (child:GetAttribute("IsPlayerVehicle") == true or child.Name == "ElectriciansTradeVan") then
			return child
		end
	end
	return nil
end
local function vanPosition(): Vector3?
	local van = findPlayerVan()
	if not van then
		return nil
	end
	local chassis = van:FindFirstChild("Chassis")
	if chassis and chassis:IsA("BasePart") then
		return chassis.Position
	end
	return van:GetPivot().Position
end
local VAN_MARKER_COLOUR = Color3.fromRGB(255, 184, 64)

local vanBlipMini = Instance.new("Frame")
vanBlipMini.Name = "PlayerVanBlip"
vanBlipMini.AnchorPoint = Vector2.new(0.5, 0.5)
vanBlipMini.Size = UDim2.fromOffset(18, 18)
vanBlipMini.BackgroundColor3 = Color3.fromRGB(14, 16, 22)
vanBlipMini.BackgroundTransparency = 0.15
vanBlipMini.BorderSizePixel = 0
vanBlipMini.ZIndex = 20
vanBlipMini.Visible = false
vanBlipMini.Parent = minimapFrame
corner(vanBlipMini, 9)
local vanBlipStroke = stroke(vanBlipMini, VAN_MARKER_COLOUR, 1.5)
vanBlipStroke.Transparency = 0
local vanBlipIcon = makeLabel(vanBlipMini, "▰", 11)
vanBlipIcon.Size = UDim2.fromScale(1, 1)
vanBlipIcon.TextColor3 = VAN_MARKER_COLOUR
vanBlipIcon.ZIndex = 21

local vanBadgeFull = Instance.new("Frame")
vanBadgeFull.Name = "PlayerVanMarker"
vanBadgeFull.AnchorPoint = Vector2.new(0.5, 0.5)
vanBadgeFull.Size = UDim2.fromOffset(52, 20)
vanBadgeFull.BackgroundColor3 = Color3.fromRGB(14, 16, 22)
vanBadgeFull.BackgroundTransparency = 0.12
vanBadgeFull.BorderSizePixel = 0
vanBadgeFull.ZIndex = 9
vanBadgeFull.Visible = false
vanBadgeFull.Parent = mapCanvas
corner(vanBadgeFull, 10)
local vanBadgeStroke = stroke(vanBadgeFull, VAN_MARKER_COLOUR, 1.5)
vanBadgeStroke.Transparency = 0
local vanBadgeLabel = makeLabel(vanBadgeFull, "▰ VAN", 11)
vanBadgeLabel.Size = UDim2.fromScale(1, 1)
vanBadgeLabel.Font = Enum.Font.GothamBold
vanBadgeLabel.TextColor3 = VAN_MARKER_COLOUR
vanBadgeLabel.ZIndex = 10
playerMarkerFull.TextColor3 = PLAYER_COLOUR
playerMarkerFull.TextStrokeColor3 = Color3.fromRGB(8, 10, 14)
playerMarkerFull.TextStrokeTransparency = 0.35
playerMarkerFull.Name = "PlayerMarker"
playerMarkerFull.AnchorPoint = Vector2.new(0.5, 0.5)
playerMarkerFull.Size = UDim2.fromOffset(24, 24)
playerMarkerFull.ZIndex = 9

-- GPS guidance is shown only on the 2D minimap and full map (no 3D world markers).

--------------------------------------------------------------------------------
-- Waypoint lifecycle
--------------------------------------------------------------------------------

local function updateRouteInfo()
	local wp = waypoint
	local r = route
	if wp and r then
		local distance = MapCatalog.FormatDistance(r.lengthMetres)
		local eta = MapCatalog.FormatDuration(MapCatalog.EstimateDriveSeconds(r.lengthMetres))
		routeInfo.Text = string.format("GPS: %s · %s · about %s drive", wp.label, distance, eta)
		minimapInfo.Text = string.format("GPS %s · %s · %s", wp.label, distance, eta)
	else
		routeInfo.Text = "Centre the crosshair on a place, then press Space to set a GPS waypoint."
		minimapInfo.Text = "No GPS waypoint · press [M] for the map"
	end
end

local function recomputeRoute(force: boolean)
	local wp = waypoint
	if not wp then
		route = nil
		return
	end
	local origin = getPlayerPosition()
	if not force and lastRouteOrigin and MapCatalog.FlatDistance(origin, lastRouteOrigin) < 12 then
		return
	end
	lastRouteOrigin = origin
	route = MapCatalog.FindRoadPath(origin, wp.position)
	updateRouteInfo()
end

local function clearWaypoint()
	waypoint = nil
	route = nil
	lastRouteOrigin = nil
	waypointPin.Visible = false
	updateRouteInfo()
end

local function setWaypoint(position: Vector3, label: string, poiId: string?)
	waypoint = { position = position, label = label, poiId = poiId }
	recomputeRoute(true)
	print(string.format("[Trades] GPS waypoint set: %s", label))
end

--------------------------------------------------------------------------------
-- Projection: world studs -> pixels on each map surface
--------------------------------------------------------------------------------

type Projection = {
	centre: Vector2, -- world X/Z at the centre of the surface
	pixelsPerStud: number,
	size: Vector2, -- surface size in px
	rotation: number, -- radians; rotates the world so "up" follows heading
	clampToEdge: boolean,
}

local function project(proj: Projection, world: Vector3): (Vector2, boolean)
	local dx = world.X - proj.centre.X
	local dz = world.Z - proj.centre.Y
	-- Screen y grows downwards, and north (-Z) should be up.
	local sx = dx
	local sy = dz
	if proj.rotation ~= 0 then
		local c, s = math.cos(proj.rotation), math.sin(proj.rotation)
		sx, sy = dx * c - dz * s, dx * s + dz * c
	end
	local px = proj.size.X / 2 + sx * proj.pixelsPerStud
	local py = proj.size.Y / 2 + sy * proj.pixelsPerStud
	local inside = px >= 0 and px <= proj.size.X and py >= 0 and py <= proj.size.Y
	if proj.clampToEdge then
		-- Rectangular minimap: "inside" means within the rectangle, and off-screen blips clamp to its perimeter.
		local inset = 12
		inside = px >= inset and px <= proj.size.X - inset and py >= inset and py <= proj.size.Y - inset
		if not inside then
			local cx, cy = proj.size.X / 2, proj.size.Y / 2
			local ox, oy = px - cx, py - cy
			local halfW = math.max(1, cx - inset)
			local halfH = math.max(1, cy - inset)
			local tx = if math.abs(ox) > 1e-4 then halfW / math.abs(ox) else math.huge
			local ty = if math.abs(oy) > 1e-4 then halfH / math.abs(oy) else math.huge
			local t = math.min(tx, ty)
			if t < math.huge then
				px = cx + ox * t
				py = cy + oy * t
			end
		end
	end
	return Vector2.new(px, py), inside
end

local function placeSegment(frame: GuiObject, a: Vector2, b: Vector2, thickness: number)
	local delta = b - a
	local length = delta.Magnitude
	frame.Position = UDim2.fromOffset((a.X + b.X) / 2, (a.Y + b.Y) / 2)
	frame.Size = UDim2.fromOffset(length, thickness)
	frame.Rotation = math.deg(math.atan2(delta.Y, delta.X))
end

local function layoutBlocks(blocks: { BlockPart }, proj: Projection)
	for _, b in ipairs(blocks) do
		local pos = project(proj, b.centre)
		local margin = 14 * proj.pixelsPerStud
		local size = math.max(0, b.span * proj.pixelsPerStud - margin * 2)
		b.frame.Position = UDim2.fromOffset(pos.X, pos.Y)
		b.frame.Size = UDim2.fromOffset(size, size)
		b.frame.Rotation = math.deg(proj.rotation)
	end
end

--- Number of route segments to draw. The A* path ends with a short spur from the nearest road
--- point to the target; when the waypoint sits off-road that spur is not drawn, so the purple
--- line stops cleanly on the road and the solid waypoint dot marks the destination.
local function drawnRouteSegments(points: { Vector3 }): number
	local segments = math.max(0, #points - 1)
	if segments >= 2 then
		local last = points[#points]
		local beforeLast = points[#points - 1]
		local lastOffRoad = MapCatalog.FlatDistance(last, MapCatalog.SnapToRoad(last).point) > ROAD_SNAP_TOLERANCE
		local beforeOnRoad = MapCatalog.FlatDistance(beforeLast, MapCatalog.SnapToRoad(beforeLast).point) <= ROAD_SNAP_TOLERANCE
		if lastOffRoad and beforeOnRoad then
			segments -= 1
		end
	end
	return segments
end

local function layoutSurface(pool: { MapItem }, proj: Projection, isMinimap: boolean)
	local currentRoute = route
	local routeSegments = if currentRoute then drawnRouteSegments(currentRoute.points) else 0
	for _, item in ipairs(pool) do
		local frame = item.frame
		frame:SetAttribute("EdgeClamped", false)
		if item.edge then
			local a = MapCatalog.RoadNodes[item.edge.from].position
			local b = MapCatalog.RoadNodes[item.edge.to].position
			local pa = project(proj, a)
			local pb = project(proj, b)
			local thickness = if isMinimap then 2.5 else ((frame:GetAttribute("RoadThickness") :: number?) or 3)
			placeSegment(frame, pa, pb, thickness)
			frame.Visible = true
		elseif item.routeIndex then
			local idx = item.routeIndex
			if currentRoute and idx <= routeSegments then
				local pa = project(proj, currentRoute.points[idx])
				local pb = project(proj, currentRoute.points[idx + 1])
				placeSegment(frame, pa, pb, if isMinimap then 3.5 else 4.5)
				frame.Visible = true
			else
				frame.Visible = false
			end
		elseif item.poi then
			local p = item.poi
			local visible = categoryVisible(p.category)
			local pos, inside = project(proj, p.position)
			if isMinimap and not inside then
				-- Only edge-clamp active call-outs; other off-screen blips hide on the minimap.
				visible = visible and p.category == "Job"
				frame:SetAttribute("EdgeClamped", visible)
			end
			frame.Visible = visible
			frame.Position = UDim2.fromOffset(pos.X, pos.Y)
		end
	end
end

--------------------------------------------------------------------------------
-- Full map canvas sizing, smooth zoom and pan
--------------------------------------------------------------------------------

local SPAN_X = MapCatalog.Bounds.maxX - MapCatalog.Bounds.minX
local SPAN_Z = MapCatalog.Bounds.maxZ - MapCatalog.Bounds.minZ
local ZOOM_LERP_SPEED = 14
local PAN_LERP_SPEED = 18

local function fullMapBaseSize(): number
	local vp = mapViewport.AbsoluteSize
	return math.max(50, math.min(vp.X, vp.Y))
end

local function clampPanVector(pan: Vector2, zoom: number): Vector2
	-- Allow panning until any map edge can sit under the centre crosshair, at any zoom level.
	local limitX = SPAN_X / 2
	local limitZ = SPAN_Z / 2
	return Vector2.new(math.clamp(pan.X, -limitX, limitX), math.clamp(pan.Y, -limitZ, limitZ))
end

local function studsPerPixel(zoom: number): number
	return SPAN_X / math.max(1, fullMapBaseSize() * zoom)
end

-- Screen position (same space as InputObject.Position) -> viewport-local pixels
local function toViewportLocal(screenPos: Vector2): Vector2
	return screenPos - mapViewport.AbsolutePosition
end

local function viewportCentre(): Vector2
	return mapViewport.AbsoluteSize / 2
end

--- Pan value that keeps world point `world` under viewport-local pixel `localPos` at `zoom`.
local function panForAnchor(world: Vector2, localPos: Vector2, zoom: number): Vector2
	local vp = mapViewport.AbsoluteSize
	local canvasSize = fullMapBaseSize() * zoom
	local u = (world.X - MapCatalog.Bounds.minX) / SPAN_X
	local v = (world.Y - MapCatalog.Bounds.minZ) / SPAN_Z
	local offsetX = localPos.X - u * canvasSize
	local offsetY = localPos.Y - v * canvasSize
	return Vector2.new(
		((vp.X - canvasSize) / 2 - offsetX) / canvasSize * SPAN_X,
		((vp.Y - canvasSize) / 2 - offsetY) / canvasSize * SPAN_Z
	)
end

local function worldAtLocal(localPos: Vector2, pan: Vector2, zoom: number): Vector2
	local vp = mapViewport.AbsoluteSize
	local canvasSize = fullMapBaseSize() * zoom
	local offsetX = (vp.X - canvasSize) / 2 - pan.X / SPAN_X * canvasSize
	local offsetY = (vp.Y - canvasSize) / 2 - pan.Y / SPAN_Z * canvasSize
	return Vector2.new(
		MapCatalog.Bounds.minX + (localPos.X - offsetX) / canvasSize * SPAN_X,
		MapCatalog.Bounds.minZ + (localPos.Y - offsetY) / canvasSize * SPAN_Z
	)
end

-- While zooming, keep this world point under this viewport-local pixel.
local zoomAnchorWorld: Vector2? = nil
local zoomAnchorLocal: Vector2? = nil

local function zoomToward(newTarget: number, anchorScreen: Vector2?)
	local clamped = math.clamp(newTarget, FULLMAP_MIN_ZOOM, FULLMAP_MAX_ZOOM)
	local anchorLocal = if anchorScreen then toViewportLocal(anchorScreen) else viewportCentre()
	zoomAnchorWorld = worldAtLocal(anchorLocal, fullMapPan, fullMapZoom)
	zoomAnchorLocal = anchorLocal
	targetZoom = clamped
end

local function stepFullMapView(dt: number)
	local za = expSmooth(ZOOM_LERP_SPEED, dt)
	local pa = expSmooth(PAN_LERP_SPEED, dt)
	fullMapZoom += (targetZoom - fullMapZoom) * za
	if math.abs(targetZoom - fullMapZoom) < 0.001 then
		fullMapZoom = targetZoom
	end
	local world = zoomAnchorWorld
	local anchorLocal = zoomAnchorLocal
	if world and anchorLocal and math.abs(targetZoom - fullMapZoom) > 0 then
		targetPan = panForAnchor(world, anchorLocal, targetZoom)
	end
	targetPan = clampPanVector(targetPan, targetZoom)
	if world and anchorLocal then
		fullMapPan = panForAnchor(world, anchorLocal, fullMapZoom)
		if fullMapZoom == targetZoom then
			zoomAnchorWorld = nil
			zoomAnchorLocal = nil
			fullMapPan = targetPan
		end
	else
		fullMapPan = fullMapPan:Lerp(targetPan, pa)
	end
	fullMapPan = clampPanVector(fullMapPan, fullMapZoom)
end

local function fullMapProjection(): Projection
	local base = fullMapBaseSize()
	local canvasSize = base * fullMapZoom
	mapCanvas.Size = UDim2.fromOffset(canvasSize, canvasSize)
	local vp = mapViewport.AbsoluteSize
	mapCanvas.Position = UDim2.fromOffset(
		(vp.X - canvasSize) / 2 - fullMapPan.X / SPAN_X * canvasSize,
		(vp.Y - canvasSize) / 2 - fullMapPan.Y / SPAN_Z * canvasSize
	)
	local bounds = MapCatalog.Bounds
	return {
		centre = Vector2.new((bounds.minX + bounds.maxX) / 2, (bounds.minZ + bounds.maxZ) / 2),
		pixelsPerStud = canvasSize / SPAN_X,
		size = Vector2.new(canvasSize, canvasSize),
		rotation = 0,
		clampToEdge = false,
	}
end

local function fullMapPixelToWorld(screenPos: Vector2): Vector3
	local w = worldAtLocal(toViewportLocal(screenPos), fullMapPan, fullMapZoom)
	local bounds = MapCatalog.Bounds
	return Vector3.new(
		math.clamp(w.X, bounds.minX, bounds.maxX),
		0,
		math.clamp(w.Y, bounds.minZ, bounds.maxZ)
	)
end

local function crosshairWorld(): Vector3
	local w = worldAtLocal(viewportCentre(), fullMapPan, fullMapZoom)
	local bounds = MapCatalog.Bounds
	return Vector3.new(
		math.clamp(w.X, bounds.minX, bounds.maxX),
		0,
		math.clamp(w.Y, bounds.minZ, bounds.maxZ)
	)
end

--------------------------------------------------------------------------------
-- Crosshair highlight
--------------------------------------------------------------------------------

local CROSSHAIR_SNAP_PX = 26
local highlightedPoi: MapCatalog.PointOfInterest? = nil
local highlightedFrame: GuiObject? = nil
local poiFrames: { [string]: GuiObject } = {}
for _, item in ipairs(fullMapItems) do
	if item.poi then
		poiFrames[item.poi.id] = item.frame
	end
end

local function categoryLabel(category: string): string
	for _, meta in ipairs(MapCatalog.Categories) do
		if meta.category == category then
			return meta.label
		end
	end
	return category
end

local function updateCrosshairHighlight(proj: Projection)
	local centreWorld = crosshairWorld()
	local best: MapCatalog.PointOfInterest? = nil
	local bestDist = math.huge
	local centreLocal = viewportCentre()
	local vpAbs = mapViewport.AbsolutePosition
	for _, p in ipairs(MapCatalog.GetAllPOIs()) do
		if categoryVisible(p.category) then
			local pos = project(proj, p.position)
			-- project() returns canvas-local pixels; convert to viewport-local.
			local screen = mapCanvas.AbsolutePosition - vpAbs + pos
			local d = (screen - centreLocal).Magnitude
			if d <= CROSSHAIR_SNAP_PX and d < bestDist then
				bestDist = d
				best = p
			end
		end
	end

	local previous = highlightedPoi
	if previous and previous ~= best then
		local frame = poiFrames[previous.id]
		if frame then
			frame.Size = UDim2.fromOffset(24, 24)
		end
	end
	highlightedPoi = best

	if best then
		local frame = poiFrames[best.id]
		highlightedFrame = frame
		if frame then
			frame.Size = UDim2.fromOffset(29, 29)
			highlightRing.Position = frame.Position
		end
		highlightRing.Visible = true
		highlightStroke.Color = best.colour
		crosshairDot.BackgroundColor3 = best.colour
		crosshairName.Text = best.name
		crosshairDetail.Text = categoryLabel(best.category) .. " · " .. best.district .. "   —   Space: Set Waypoint"
	else
		highlightedFrame = nil
		highlightRing.Visible = false
		crosshairDot.BackgroundColor3 = GPS_COLOUR
		crosshairName.Text = "Map point"
		crosshairDetail.Text = string.format(
			"X %d · Z %d   —   Space: Set Waypoint",
			math.floor(centreWorld.X + 0.5),
			math.floor(centreWorld.Z + 0.5)
		)
	end
end

local function setWaypointFromCrosshair()
	local p = highlightedPoi
	if p then
		setWaypoint(p.position, p.name, p.id)
	else
		setWaypoint(crosshairWorld(), "Custom Waypoint", nil)
	end
end

--------------------------------------------------------------------------------
-- Full map interaction: click/tap waypoint, drag pan, wheel & pinch zoom
--------------------------------------------------------------------------------

local DRAG_THRESHOLD = 6

local dragging = false
local dragMoved = 0
local dragLast = Vector2.zero
local dragInput: InputObject? = nil
local activeTouches: { [InputObject]: Vector2 } = {}
local touchCount = 0
local pinching = false
local pinchStartZoom = 1

-- Left-click / single-finger drag only pans the map. Clicking or tapping never sets a waypoint.

-- Dragging is tracked through UserInputService rather than GuiObject.InputBegan, so overlay
-- frames can never swallow the press. Deltas are sampled every frame in RenderStepped.
local function pointerOverButton(screenPos: Vector2): boolean
	for _, obj in ipairs(playerGui:GetGuiObjectsAtPosition(screenPos.X, screenPos.Y)) do
		if obj:IsA("GuiButton") and obj.Visible and (obj:IsDescendantOf(fullMapRoot) or obj == mapButton or obj == modeButton) then
			return true
		end
	end
	return false
end

local function mouseScreenPos(): Vector2
	-- InputObject positions for mouse are in the same space as AbsolutePosition for an inset-ignoring ScreenGui,
	-- but GetMouseLocation excludes the inset, so add it back for hit-testing GUI buttons.
	local m = UserInputService:GetMouseLocation()
	local inset = game:GetService("GuiService"):GetGuiInset()
	return m + inset
end

UserInputService.InputBegan:Connect(function(input: InputObject, _processed: boolean)
	if not fullMapOpen then
		return
	end
	if input.UserInputType == Enum.UserInputType.Touch then
		activeTouches[input] = Vector2.new(input.Position.X, input.Position.Y)
		touchCount += 1
		if touchCount >= 2 then
			pinching = true
			dragging = false
			dragInput = nil
			return
		end
		if pointerOverButton(Vector2.new(input.Position.X, input.Position.Y)) then
			return
		end
		dragging = true
		dragInput = input
		dragLast = Vector2.new(input.Position.X, input.Position.Y)
	elseif input.UserInputType == Enum.UserInputType.MouseButton1 then
		-- Do not discard the press just because a GUI layer marked it processed.
		if pointerOverButton(Vector2.new(input.Position.X, input.Position.Y)) then
			return
		end
		dragging = true
		dragInput = input
		dragLast = mouseScreenPos()
	end
end)

UserInputService.InputChanged:Connect(function(input: InputObject)
	if not fullMapOpen then
		return
	end
	if input.UserInputType == Enum.UserInputType.Touch and activeTouches[input] then
		activeTouches[input] = Vector2.new(input.Position.X, input.Position.Y)
		if dragging and not pinching and input == dragInput then
			local now = Vector2.new(input.Position.X, input.Position.Y)
			local delta = now - dragLast
			dragLast = now
			if delta.Magnitude > 0 then
				zoomAnchorWorld = nil
				zoomAnchorLocal = nil
				targetPan = clampPanVector(targetPan - delta * studsPerPixel(fullMapZoom), targetZoom)
			end
		end
	elseif input.UserInputType == Enum.UserInputType.MouseWheel then
		local cursor = Vector2.new(input.Position.X, input.Position.Y)
		zoomToward(targetZoom * (if input.Position.Z > 0 then 1.22 else 1 / 1.22), cursor)
	end
end)

UserInputService.InputEnded:Connect(function(input: InputObject)
	if input.UserInputType == Enum.UserInputType.Touch and activeTouches[input] then
		activeTouches[input] = nil
		touchCount = math.max(0, touchCount - 1)
		if touchCount < 2 then
			pinching = false
		end
	end
	if (input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch) and input == dragInput then
		dragging = false
		dragInput = nil
	end
end)

-- Mouse drag: sample the cursor every frame so panning stays smooth and never misses movement.
local function stepMouseDrag()
	if not dragging or pinching or not fullMapOpen then
		return
	end
	if not dragInput or dragInput.UserInputType ~= Enum.UserInputType.MouseButton1 then
		return
	end
	if not UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) then
		dragging = false
		dragInput = nil
		return
	end
	local now = mouseScreenPos()
	local delta = now - dragLast
	dragLast = now
	if delta.Magnitude > 0 then
		zoomAnchorWorld = nil
		zoomAnchorLocal = nil
		-- Move the map with the cursor; the crosshair stays locked at the centre.
		targetPan = clampPanVector(targetPan - delta * studsPerPixel(fullMapZoom), targetZoom)
		fullMapPan = clampPanVector(fullMapPan - delta * studsPerPixel(fullMapZoom), fullMapZoom)
	end
end

UserInputService.TouchPinch:Connect(function(touchPositions: { Vector2 }, scale: number, _velocity: number, state: Enum.UserInputState, _processed: boolean)
	if not fullMapOpen then
		return
	end
	if state == Enum.UserInputState.Begin then
		pinchStartZoom = targetZoom
		pinching = true
		dragging = false
	elseif state == Enum.UserInputState.Change then
		local centre = viewportCentre() + mapViewport.AbsolutePosition
		if #touchPositions >= 2 then
			centre = (touchPositions[1] + touchPositions[2]) / 2
		end
		zoomToward(pinchStartZoom * scale, centre)
	else
		pinching = touchCount >= 2
	end
end)

local function refreshFilterPills()
	for category, pill in pairs(filterButtons) do
		local active = selectedCategory == category
		-- Active pill: brighter glass with a crisp border in its category colour.
		pill.button.BackgroundTransparency = if active then 0.14 else GLASS_TRANSPARENCY
		pill.outline.Color = if active then pill.colour else Color3.fromRGB(255, 255, 255)
		pill.outline.Transparency = if active then 0.05 else HAIRLINE_TRANSPARENCY
		pill.outline.Thickness = if active then 1.5 else 1
		pill.dot.BackgroundTransparency = 0
		pill.label.TextTransparency = if active or selectedCategory == nil then 0 else 0.3
	end
end

for category, pill in pairs(filterButtons) do
	pill.button.Activated:Connect(function()
		if selectedCategory == category then
			selectedCategory = nil -- clicking the active pill again shows everything
		else
			selectedCategory = category
		end
		refreshFilterPills()
	end)
end
refreshFilterPills()

clearButton.Activated:Connect(clearWaypoint)

local SPACE_ACTION = "TradesMapSetWaypoint"
if mobileSetButton then
	mobileSetButton.Activated:Connect(function()
		if fullMapOpen then
			setWaypointFromCrosshair()
		end
	end)
end

--------------------------------------------------------------------------------
-- Rockstar-style open/close transition
--------------------------------------------------------------------------------

local OPEN_INFO = TweenInfo.new(0.26, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
local CLOSE_INFO = TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
local SCRIM_SHOWN = 0.56

local function ensureScale(parent: Instance): UIScale
	local s = parent:FindFirstChildOfClass("UIScale")
	if not s then
		s = Instance.new("UIScale")
		s.Parent = parent
	end
	return s
end

local mapScale = ensureScale(mapViewport)
local crosshairScale = ensureScale(crosshair)

local TOP_REST = topBar.Position
local TOP_HIDDEN = TOP_REST + UDim2.fromOffset(0, -14)
local FILTERS_REST = filterColumn.Position
local FILTERS_HIDDEN = FILTERS_REST + UDim2.fromOffset(18, 0)
local READOUT_REST = crosshairPill.Position
local READOUT_HIDDEN = READOUT_REST + UDim2.fromOffset(0, 12)
local CONTROLS_REST = bottomBar.Position
local CONTROLS_HIDDEN = CONTROLS_REST + UDim2.fromOffset(0, 12)

type FadeRecord = { inst: Instance, prop: string, shown: number }
local fadeRecords: { [Instance]: { FadeRecord } } = {}

local function collectFades(root: Instance)
	local list: { FadeRecord } = {}
	local all: { Instance } = root:GetDescendants()
	table.insert(all, root)
	for _, d in ipairs(all) do
		if d:IsA("GuiObject") then
			table.insert(list, { inst = d, prop = "BackgroundTransparency", shown = d.BackgroundTransparency })
		end
		if d:IsA("TextLabel") or d:IsA("TextButton") or d:IsA("TextBox") then
			table.insert(list, { inst = d, prop = "TextTransparency", shown = d.TextTransparency })
			table.insert(list, { inst = d, prop = "TextStrokeTransparency", shown = d.TextStrokeTransparency })
		end
		if d:IsA("ImageLabel") or d:IsA("ImageButton") then
			table.insert(list, { inst = d, prop = "ImageTransparency", shown = d.ImageTransparency })
		end
		if d:IsA("UIStroke") then
			table.insert(list, { inst = d, prop = "Transparency", shown = d.Transparency })
		end
	end
	fadeRecords[root] = list
end

for _, root in ipairs({ topBar, crosshairPill, bottomBar, crosshair } :: { Instance }) do
	collectFades(root)
end
for _, pill in pairs(filterButtons) do
	collectFades(pill.button)
end

local transitionTweens: { Tween } = {}

local function track(tween: Tween)
	table.insert(transitionTweens, tween)
	tween:Play()
end

local function cancelTransitionTweens()
	for _, t in ipairs(transitionTweens) do
		t:Cancel()
	end
	table.clear(transitionTweens)
end

local function fadeTo(root: Instance, hidden: boolean, info: TweenInfo, delayTime: number)
	local records = fadeRecords[root]
	if not records then
		return
	end
	local tweenInfo = if delayTime > 0
		then TweenInfo.new(info.Time, info.EasingStyle, info.EasingDirection, 0, false, delayTime)
		else info
	for _, r in ipairs(records) do
		local goal = if hidden then 1 else r.shown
		track(TweenService:Create(r.inst, tweenInfo, { [r.prop] = goal }))
	end
end

local function setFadeInstant(root: Instance, hidden: boolean)
	local records = fadeRecords[root]
	if not records then
		return
	end
	for _, r in ipairs(records) do
		(r.inst :: any)[r.prop] = if hidden then 1 else r.shown
	end
end

local function snapFullMapVisible()
	fullMapRoot.Visible = true
	fullMapRoot.BackgroundTransparency = SCRIM_SHOWN
	shutterFlash.BackgroundTransparency = 1
	mapViewport.Visible = true
	mapViewport.GroupTransparency = 0
	mapScale.Scale = 1
	crosshair.Visible = true
	crosshairScale.Scale = 1
	for _, arm in ipairs(crosshairArms) do
		arm.Visible = true
		arm.BackgroundTransparency = CROSSHAIR_ARM_TRANSPARENCY
	end
	topBar.Position = TOP_REST
	filterColumn.Position = FILTERS_REST
	crosshairPill.Position = READOUT_REST
	bottomBar.Position = CONTROLS_REST
	for _, root in ipairs({ topBar, crosshairPill, bottomBar } :: { Instance }) do
		setFadeInstant(root, false)
	end
	for _, pill in pairs(filterButtons) do
		setFadeInstant(pill.button, false)
	end
	refreshFilterPills()
end

local function bindMapSpaceAction()
	ContextActionService:UnbindAction(SPACE_ACTION)
	-- High priority so Space sets the crosshair waypoint instead of making the character jump or triggering handbrake.
	ContextActionService:BindActionAtPriority(SPACE_ACTION, function(_name: string, state: Enum.UserInputState)
		if state == Enum.UserInputState.Begin and fullMapOpen then
			setWaypointFromCrosshair()
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value + 50, Enum.KeyCode.Space)
end

local function playMapTransition(open: boolean)
	mapTransitionToken += 1
	local token = mapTransitionToken
	cancelTransitionTweens()

	local pills: { Instance } = {}
	for _, pill in pairs(filterButtons) do
		table.insert(pills, pill.button)
	end
	table.sort(pills, function(a, b)
		return (a :: GuiObject).LayoutOrder < (b :: GuiObject).LayoutOrder
	end)

	if open then
		fullMapRoot.Visible = true
		mapViewport.Visible = true
		crosshair.Visible = true
		for _, arm in ipairs(crosshairArms) do
			arm.Visible = true
			arm.BackgroundTransparency = 1
		end

		-- Reset starting positions, scales and transparencies cleanly before playing open tweens.
		fullMapRoot.BackgroundTransparency = 1
		mapViewport.GroupTransparency = 1
		mapScale.Scale = 1.06
		crosshairScale.Scale = 0.85
		topBar.Position = TOP_HIDDEN
		filterColumn.Position = FILTERS_HIDDEN
		crosshairPill.Position = READOUT_HIDDEN
		bottomBar.Position = CONTROLS_HIDDEN
		for _, root in ipairs({ topBar, crosshairPill, bottomBar } :: { Instance }) do
			setFadeInstant(root, true)
		end
		for _, p in ipairs(pills) do
			setFadeInstant(p, true)
		end

		setMapBlur(true, OPEN_INFO, token)
		setMapColorCorrection(true, OPEN_INFO, token)
		shutterFlash.Visible = true
		shutterFlash.BackgroundTransparency = 0.80
		track(TweenService:Create(shutterFlash, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { BackgroundTransparency = 1 }))
		player:SetAttribute("MapFovPunch", -5)
		track(TweenService:Create(fullMapRoot, OPEN_INFO, { BackgroundTransparency = SCRIM_SHOWN }))
		track(TweenService:Create(mapViewport, OPEN_INFO, { GroupTransparency = 0 }))
		track(TweenService:Create(mapScale, OPEN_INFO, { Scale = 1 }))
		track(TweenService:Create(crosshairScale, OPEN_INFO, { Scale = 1 }))
		for _, arm in ipairs(crosshairArms) do
			track(TweenService:Create(arm, OPEN_INFO, { BackgroundTransparency = CROSSHAIR_ARM_TRANSPARENCY }))
		end
		track(TweenService:Create(topBar, OPEN_INFO, { Position = TOP_REST }))
		track(TweenService:Create(filterColumn, OPEN_INFO, { Position = FILTERS_REST }))
		track(TweenService:Create(crosshairPill, OPEN_INFO, { Position = READOUT_REST }))
		track(TweenService:Create(bottomBar, OPEN_INFO, { Position = CONTROLS_REST }))
		for _, root in ipairs({ topBar, crosshairPill, bottomBar } :: { Instance }) do
			fadeTo(root, false, OPEN_INFO, 0)
		end
		for i, p in ipairs(pills) do
			fadeTo(p, false, OPEN_INFO, (i - 1) * 0.025)
		end

		-- Guarded snap at the end of the open tween so no element can ever remain invisible or offset.
		task.delay(OPEN_INFO.Time + 0.08, function()
			if token == mapTransitionToken and fullMapOpen then
				snapFullMapVisible()
			end
		end)
	else
		dragging = false
		dragInput = nil
		pinching = false
		setMapBlur(false, CLOSE_INFO, token)
		setMapColorCorrection(false, CLOSE_INFO, token)
		shutterFlash.BackgroundTransparency = 1
		track(TweenService:Create(fullMapRoot, CLOSE_INFO, { BackgroundTransparency = 1 }))
		track(TweenService:Create(mapViewport, CLOSE_INFO, { GroupTransparency = 1 }))
		track(TweenService:Create(mapScale, CLOSE_INFO, { Scale = 1.03 }))
		track(TweenService:Create(crosshairScale, CLOSE_INFO, { Scale = 0.9 }))
		for _, arm in ipairs(crosshairArms) do
			track(TweenService:Create(arm, CLOSE_INFO, { BackgroundTransparency = 1 }))
		end
		track(TweenService:Create(topBar, CLOSE_INFO, { Position = TOP_HIDDEN }))
		track(TweenService:Create(filterColumn, CLOSE_INFO, { Position = FILTERS_HIDDEN }))
		track(TweenService:Create(crosshairPill, CLOSE_INFO, { Position = READOUT_HIDDEN }))
		track(TweenService:Create(bottomBar, CLOSE_INFO, { Position = CONTROLS_HIDDEN }))
		for _, root in ipairs({ topBar, crosshairPill, bottomBar } :: { Instance }) do
			fadeTo(root, true, CLOSE_INFO, 0)
		end
		for _, p in ipairs(pills) do
			fadeTo(p, true, CLOSE_INFO, 0)
		end
		task.delay(CLOSE_INFO.Time + 0.02, function()
			if token == mapTransitionToken and not fullMapOpen then
				fullMapRoot.Visible = false
				local blur = mapBlur :: BlurEffect
				blur.Size = 0
				blur.Enabled = false
			end
		end)
	end
end

-- 4-District music quadrant labels on the [M] full map (NE, NW, SE, SW)
type QuadrantLabelEntry = { label: TextLabel, worldPos: Vector3 }
local quadrantLabels: { QuadrantLabelEntry } = {}
do
	local specs = {
		{ title = "NE · BUSTLING TOWN", pos = Vector3.new(720, 0, -720) },
		{ title = "NW · OAKWOOD HILLS", pos = Vector3.new(-720, 0, -720) },
		{ title = "SE · INDUSTRIAL WORK-YARD", pos = Vector3.new(720, 0, 720) },
		{ title = "SW · REDWOOD CREEK", pos = Vector3.new(-720, 0, 720) },
	}
	for _, sp in ipairs(specs) do
		local lbl = Instance.new("TextLabel")
		lbl.Name = "QuadrantLabel"
		lbl.AnchorPoint = Vector2.new(0.5, 0.5)
		lbl.Size = UDim2.fromOffset(220, 22)
		lbl.BackgroundColor3 = Color3.fromRGB(16, 20, 28)
		lbl.BackgroundTransparency = 0.52
		lbl.BorderSizePixel = 0
		lbl.Font = Enum.Font.GothamBlack
		lbl.TextSize = 11
		lbl.TextColor3 = Color3.fromRGB(228, 234, 244)
		lbl.TextTransparency = 0.12
		lbl.Text = sp.title
		lbl.ZIndex = 4
		lbl.Parent = mapCanvas
		corner(lbl, 8)
		table.insert(quadrantLabels, { label = lbl, worldPos = sp.pos })
	end
end

local function setFullMapOpen(open: boolean)
	fullMapOpen = open
	playMapTransition(open)
	-- CameraController reads this to free the mouse cursor while the map is open.
	player:SetAttribute("MapOpen", open)
	player:SetAttribute("TradesMapOpen", open) -- HUD-FIX alias
	player:SetAttribute(
		"UIOverlayOpen",
		open or player:GetAttribute("PhoneOpen") == true or player:GetAttribute("RepairModalOpen") == true
	)
	refreshHudVisibility()
	if open then
		bindMapSpaceAction()
	else
		ContextActionService:UnbindAction(SPACE_ACTION)
	end
end

-- Recover cleanly after alt-tabbing or losing Roblox Studio window focus.
UserInputService.WindowFocusReleased:Connect(function()
	dragging = false
	dragInput = nil
	pinching = false
	table.clear(activeTouches)
	touchCount = 0
end)

UserInputService.WindowFocused:Connect(function()
	dragging = false
	dragInput = nil
	pinching = false
	if fullMapOpen then
		cancelTransitionTweens()
		snapFullMapVisible()
		player:SetAttribute("MapOpen", true)
		player:SetAttribute("TradesMapOpen", true)
		bindMapSpaceAction()
	end
end)

closeButton.Activated:Connect(function()
	setFullMapOpen(false)
end)

mapButton.Activated:Connect(function()
	if (player:GetAttribute("TradesIntroOpen") ~= false or player:GetAttribute("TradesIntroSeen") ~= true) then
		return
	end
	setFullMapOpen(not fullMapOpen)
end)

modeButton.Activated:Connect(function()
	rotateWithHeading = not rotateWithHeading
end)

UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
	-- Escape may be flagged as processed by the core GUI, so handle closing the map first.
	if input.KeyCode == Enum.KeyCode.Escape and fullMapOpen then
		setFullMapOpen(false)
		return
	end
	if processed then
		return
	end
	if input.KeyCode == Enum.KeyCode.M then
		if (player:GetAttribute("TradesIntroOpen") ~= false or player:GetAttribute("TradesIntroSeen") ~= true) then
			return -- welcome window is still open
		end
		setFullMapOpen(not fullMapOpen)

	elseif input.KeyCode == Enum.KeyCode.N then
		rotateWithHeading = not rotateWithHeading
	elseif input.KeyCode == Enum.KeyCode.Backspace and waypoint then
		clearWaypoint()
	end
end)

--------------------------------------------------------------------------------
-- Per-frame update
--------------------------------------------------------------------------------

local updateTimer = 0

RunService.RenderStepped:Connect(function(dt: number)
	updateTimer += dt
	local position = getPlayerPosition()
	local heading = getCameraHeading()
	local characterHeading = getCharacterHeading()

	-- Arrival check
	local wp = waypoint
	if wp and MapCatalog.FlatDistance(position, wp.position) <= ARRIVE_RADIUS then
		print(string.format("[Trades] Arrived at %s. GPS cleared.", wp.label))
		clearWaypoint()
	elseif wp then
		recomputeRoute(false)
	end

	-- Corner minimap: true flat 2D GTA VI-style top-down radar (ZERO globe warping!)
	local tracked = getTrackedPart()
	local speed = if tracked then tracked.AssemblyLinearVelocity.Magnitude else 0
	local zoomT = math.clamp(speed / SPEED_FOR_MAX_ZOOM, 0, 1)
	local viewStuds = MINIMAP_VIEW_NEAR + (MINIMAP_VIEW_FAR - MINIMAP_VIEW_NEAR) * zoomT

	local pivotDeg = if rotateWithHeading then -math.deg(heading) else 0
	minimapPivot.Rotation = pivotDeg
	minimapLayer.Position = UDim2.fromOffset(-position.X * MINI_BASE_PX, -position.Z * MINI_BASE_PX)
	minimapScale.Scale = (MINIMAP_HEIGHT / viewStuds) / MINI_BASE_PX

	-- Keep player arrow dead-centre pointing UP in Heading-Up mode (or rotating in North-Up mode)
	playerArrow.Rotation = if rotateWithHeading then math.deg(characterHeading - heading) else math.deg(characterHeading)

	-- Player van blip (clamped to the minimap edge when the van is far away)
	local vanPos = vanPosition()
	if vanPos then
		local pxPerStud = MINIMAP_HEIGHT / viewStuds
		local dx = (vanPos.X - position.X) * pxPerStud
		local dz = (vanPos.Z - position.Z) * pxPerStud
		local rad = math.rad(pivotDeg)
		local sx = dx * math.cos(rad) - dz * math.sin(rad)
		local sy = dx * math.sin(rad) + dz * math.cos(rad)
		local limX, limY = MINIMAP_WIDTH / 2 - 12, MINIMAP_HEIGHT / 2 - 12
		local k = math.max(math.abs(sx) / limX, math.abs(sy) / limY, 1)
		vanBlipMini.Position = UDim2.new(0.5, sx / k, 0.5, sy / k)
		vanBlipMini:SetAttribute("Clamped", k > 1)
		vanBlipMini.Visible = true
	else
		vanBlipMini.Visible = false
	end

	-- Update flat 2D purple GPS route line directly in MapLayer coordinates
	local currentRoute = route
	local routeSegs = if currentRoute then drawnRouteSegments(currentRoute.points) else 0
	for i = 1, MAX_ROUTE_SEGMENTS do
		local rf = minimapRouteFrames[i]
		if currentRoute and i <= routeSegs then
			local a = currentRoute.points[i]
			local b = currentRoute.points[i + 1]
			local ax, az = a.X * MINI_BASE_PX, a.Z * MINI_BASE_PX
			local bx, bz = b.X * MINI_BASE_PX, b.Z * MINI_BASE_PX
			local dx, dz = bx - ax, bz - az
			local len = math.sqrt(dx * dx + dz * dz) + 2
			rf.Position = UDim2.fromOffset((ax + bx) * 0.5, (az + bz) * 0.5)
			rf.Size = UDim2.fromOffset(len, 4.2)
			rf.Rotation = math.deg(math.atan2(dz, dx))
			rf.Visible = true
		else
			rf.Visible = false
		end
	end

	-- Keep POI badges upright by counter-rotating against the flat Pivot
	for _, badge in ipairs(minimapPoiBadges) do
		badge.frame.Visible = categoryVisible(badge.poi.category)
		badge.frame.Rotation = -pivotDeg
	end

	local wpNow = waypoint
	if wpNow then
		minimapWaypointPin.Position = UDim2.fromOffset(wpNow.position.X * MINI_BASE_PX, wpNow.position.Z * MINI_BASE_PX)
		minimapWaypointPin.Visible = true
	else
		minimapWaypointPin.Visible = false
	end

	-- Full map
	stepMouseDrag()
	stepFullMapView(dt)
	if fullMapOpen then
		local proj = fullMapProjection()
		layoutSurface(fullMapItems, proj, false)
		layoutBlocks(fullMapBlocks, proj)
		for _, q in ipairs(quadrantLabels) do
			local qp = project(proj, q.worldPos)
			q.label.Position = UDim2.fromOffset(qp.X, qp.Y)
		end
		updateCrosshairHighlight(proj)
		local pm = project(proj, position)
		playerMarkerFull.Position = UDim2.fromOffset(pm.X, pm.Y)
		playerMarkerFull.Rotation = math.deg(characterHeading)
		local vanPosFull = vanPosition()
		if vanPosFull then
			local vp = project(proj, vanPosFull)
			vanBadgeFull.Position = UDim2.fromOffset(vp.X, vp.Y - 18)
			vanBadgeFull.Visible = true
		else
			vanBadgeFull.Visible = false
		end
		local current = waypoint
		if current then
			local wpPos = project(proj, current.position)
			waypointPin.Position = UDim2.fromOffset(wpPos.X, wpPos.Y)
			waypointPin.Visible = true
		else
			waypointPin.Visible = false
		end
	end

	-- Refresh the distance readout about twice a second
	if updateTimer > 0.5 then
		updateTimer = 0
		if waypoint and route then
			updateRouteInfo()
		end
	end
end)

--------------------------------------------------------------------------------
-- Cash pill (top-right): tiny dark frosted iOS pill showing £Cash + weekly rent
--------------------------------------------------------------------------------

do
	local cashGui = Instance.new("ScreenGui")
	cashGui.Name = "TradesCashGui"
	cashGui.ResetOnSpawn = false
	cashGui.IgnoreGuiInset = true
	cashGui.DisplayOrder = 20
	cashGui.Parent = playerGui

	local pill = Instance.new("Frame")
	pill.Name = "CashPill"
	pill.AnchorPoint = Vector2.new(1, 0)
	pill.Position = UDim2.new(1, -18, 0, 18)
	pill.Size = UDim2.fromOffset(118, 46)
	pill.BackgroundColor3 = Color3.fromRGB(18, 22, 30)
	pill.BackgroundTransparency = 0.22
	pill.BorderSizePixel = 0
	pill.Parent = cashGui
	corner(pill, 14)
	local st = Instance.new("UIStroke")
	st.Color = Color3.fromRGB(255, 255, 255)
	st.Transparency = 0.82
	st.Thickness = 1
	st.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	st.Parent = pill

	local cashLabel = Instance.new("TextLabel")
	cashLabel.Name = "Cash"
	cashLabel.BackgroundTransparency = 1
	cashLabel.Position = UDim2.fromOffset(12, 5)
	cashLabel.Size = UDim2.new(1, -24, 0, 22)
	cashLabel.Font = Enum.Font.GothamBold
	cashLabel.TextSize = 17
	cashLabel.TextColor3 = Color3.fromRGB(245, 247, 250)
	cashLabel.TextXAlignment = Enum.TextXAlignment.Right
	cashLabel.Text = "£650"
	cashLabel.Parent = pill

	local rentLabel = Instance.new("TextLabel")
	rentLabel.Name = "Rent"
	rentLabel.BackgroundTransparency = 1
	rentLabel.Position = UDim2.fromOffset(12, 26)
	rentLabel.Size = UDim2.new(1, -24, 0, 14)
	rentLabel.Font = Enum.Font.GothamMedium
	rentLabel.TextSize = 11
	rentLabel.TextColor3 = Color3.fromRGB(170, 178, 192)
	rentLabel.TextXAlignment = Enum.TextXAlignment.Right
	rentLabel.Text = "Rent: £180/wk"
	rentLabel.Parent = pill

	local notice = Instance.new("TextLabel")
	notice.Name = "RepairNotice"
	notice.AnchorPoint = Vector2.new(1, 0)
	notice.Position = UDim2.new(1, -18, 0, 70)
	notice.Size = UDim2.fromOffset(220, 26)
	notice.BackgroundColor3 = Color3.fromRGB(18, 22, 30)
	notice.BackgroundTransparency = 0.22
	notice.BorderSizePixel = 0
	notice.Font = Enum.Font.GothamMedium
	notice.TextSize = 12
	notice.TextColor3 = Color3.fromRGB(255, 206, 120)
	notice.Visible = false
	notice.Parent = cashGui
	corner(notice, 999)

	local function formatCash(n: number): string
		local str = tostring(math.floor(n))
		local out = str:reverse():gsub("(%d%d%d)", "%1,"):reverse()
		if out:sub(1, 1) == "," then
			out = out:sub(2)
		end
		return "£" .. out
	end

	local function refreshCash()
		local leaderstats = player:FindFirstChild("leaderstats")
		local cash = if leaderstats then leaderstats:FindFirstChild("Cash") else nil
		local value = if cash and cash:IsA("IntValue") then cash.Value else ((player:GetAttribute("Cash") :: number?) or 650)
		cashLabel.Text = formatCash(value)
		local rent = (player:GetAttribute("RentPerWeek") :: number?) or 180
		rentLabel.Text = if player:GetAttribute("HomeIsRented") == false then "Owned home" else string.format("Rent: £%d/wk", rent)
	end

	local function refreshVisibility()
		-- MOD-28: cash pill hidden until gameplay starts (intro seen and closed)
		local introActive = player:GetAttribute("TradesIntroOpen") ~= false or player:GetAttribute("TradesIntroSeen") ~= true
		local hidden = introActive or player:GetAttribute("MapOpen") == true
		cashGui.Enabled = not hidden
	end

	local function hookCash()
		local leaderstats = player:FindFirstChild("leaderstats")
		local cash = if leaderstats then leaderstats:FindFirstChild("Cash") else nil
		if cash and cash:IsA("IntValue") then
			cash.Changed:Connect(refreshCash)
		end
		refreshCash()
	end
	hookCash()
	player.ChildAdded:Connect(function(child)
		if child.Name == "leaderstats" then
			child.ChildAdded:Connect(hookCash)
			hookCash()
		end
	end)
	local ls = player:FindFirstChild("leaderstats")
	if ls then
		ls.ChildAdded:Connect(hookCash)
	end
	player:GetAttributeChangedSignal("Cash"):Connect(refreshCash)
	player:GetAttributeChangedSignal("RentPerWeek"):Connect(refreshCash)
	player:GetAttributeChangedSignal("HomeIsRented"):Connect(refreshCash)
	player:GetAttributeChangedSignal("TradesIntroOpen"):Connect(refreshVisibility)
	player:GetAttributeChangedSignal("TradesIntroSeen"):Connect(refreshVisibility) -- MOD-28
	player:GetAttributeChangedSignal("MapOpen"):Connect(refreshVisibility)
	refreshVisibility()

	player:GetAttributeChangedSignal("RepairNoticeAt"):Connect(function()
		local text = player:GetAttribute("RepairNotice")
		if typeof(text) == "string" then
			notice.Text = text
			notice.Visible = true
			local token = os.clock()
			notice:SetAttribute("Token", token)
			task.delay(2.6, function()
				if notice:GetAttribute("Token") == token then
					notice.Visible = false
				end
			end)
		end
	end)
end

updateRouteInfo()
-- Bridge PhoneController [P] <-> MinimapController [M] waypoints & mutual exclusion
player:GetAttributeChangedSignal("JobWaypointTrigger"):Connect(function()
	local pos = player:GetAttribute("JobWaypointPos")
	local lbl = player:GetAttribute("JobWaypointLabel")
	if typeof(pos) == "Vector3" and typeof(lbl) == "string" then
		setWaypoint(pos, lbl, nil)
	end
end)

player:GetAttributeChangedSignal("JobWaypointClear"):Connect(function()
	clearWaypoint()
end)

player:GetAttributeChangedSignal("RequestCloseMap"):Connect(function()
	if fullMapOpen then
		setFullMapOpen(false)
	end
end)

-- Phone "See & Mark on Map": open the [M] full map so the player sees the pinned job location.
player:GetAttributeChangedSignal("RequestOpenMap"):Connect(function()
	if player:GetAttribute("TradesIntroOpen") == true then
		return
	end
	if not fullMapOpen then
		setFullMapOpen(true)
	end
end)

player:SetAttribute("MapOpen", false)
player:SetAttribute("TradesMapOpen", false)
print("[Trades] Minimap ready. [M] full map · [N] north-up/heading-up · [Backspace] clear GPS.")

return nil
