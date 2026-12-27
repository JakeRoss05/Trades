--!strict
-- TutorialController.client.luau
-- First-Login Circuit Board Tutorial Mission (client side).
--
-- Shows, only while Player attribute "CompletedTutorial" == false (and the saved
-- data has loaded, and the intro title screen has finished):
--   * a minimal top-centre Tutorial Objective Pill (Steps 1 -> 3),
--   * a subtle world waypoint beacon above the Tutorial Circuit Board,
--   * the frosted iOS-style Circuit Board Wiring modal when the player presses
--     [E] on the board (server fires TutorialStateChanged "OpenBoard").
--
-- Mouse / camera rule:
--   CameraController frees the cursor while Player attribute "UIOverlayOpen" == true.
--   We set it true ONLY while the wiring modal is open and restore it on close.
--   No GuiButton in this GUI ever uses Modal = true.
--
-- Remotes (ReplicatedStorage/Remotes):
--   TutorialStateChanged    (server -> client)
--   TutorialCompleteRequest (client -> server)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local TutorialStateChanged = Remotes:WaitForChild("TutorialStateChanged") :: RemoteEvent
local TutorialCompleteRequest = Remotes:WaitForChild("TutorialCompleteRequest") :: RemoteEvent

--------------------------------------------------------------------------------
-- Palette (restrained dark frosted glass, matching the Phone / map)
--------------------------------------------------------------------------------
local GLASS_BG = Color3.fromRGB(18, 22, 30) -- #12161E
local CARD_BG = Color3.fromRGB(26, 32, 44)
local TEXT_MAIN = Color3.fromRGB(244, 247, 252)
local TEXT_MUTED = Color3.fromRGB(166, 176, 192)
local EMERALD = Color3.fromRGB(52, 199, 123)
local AMBER = Color3.fromRGB(232, 168, 64)
local DISABLED_BG = Color3.fromRGB(40, 46, 58)

-- UK BS 7671 terminal colours
type TerminalDef = { id: string, short: string, name: string, colour: Color3, stripe: Color3? }
local TERMINALS: { TerminalDef } = {
	{ id = "L", short = "L", name = "Live (Brown)", colour = Color3.fromRGB(140, 90, 52) },
	{ id = "N", short = "N", name = "Neutral (Blue)", colour = Color3.fromRGB(52, 110, 200) },
	{ id = "E", short = "E", name = "Earth (Green/Yellow)", colour = Color3.fromRGB(52, 160, 86), stripe = Color3.fromRGB(226, 206, 62) },
	{ id = "SW", short = "SW", name = "Load (Amber)", colour = Color3.fromRGB(232, 168, 64) },
}
-- Right-hand PCB pads in a shuffled order so the player has to match them.
local PAD_ORDER = { "N", "SW", "L", "E" }

local function terminalById(id: string): TerminalDef
	for _, t in ipairs(TERMINALS) do
		if t.id == id then
			return t
		end
	end
	return TERMINALS[1]
end

--------------------------------------------------------------------------------
-- Small UI helpers
--------------------------------------------------------------------------------
local function corner(parent: Instance, radius: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = parent
end

local function stroke(parent: Instance, transparency: number?, col: Color3?): UIStroke
	local s = Instance.new("UIStroke")
	s.Color = col or Color3.fromRGB(255, 255, 255)
	s.Transparency = transparency or 0.86
	s.Thickness = 1
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
	return s
end

local function label(parent: Instance, name: string, text: string, size: UDim2, pos: UDim2, font: Enum.Font, textSize: number, col: Color3): TextLabel
	local l = Instance.new("TextLabel")
	l.Name = name
	l.BackgroundTransparency = 1
	l.Size = size
	l.Position = pos
	l.Font = font
	l.TextSize = textSize
	l.TextColor3 = col
	l.Text = text
	l.Parent = parent
	return l
end

local clickSound = Instance.new("Sound")
clickSound.Name = "TutorialClick"
clickSound.SoundId = "rbxasset://sounds/clickfast.wav"
clickSound.Volume = 0.35
clickSound.Parent = playerGui

local function playClick(pitch: number?)
	clickSound.PlaybackSpeed = pitch or 1
	clickSound:Play()
end

--------------------------------------------------------------------------------
-- Root GUI
--------------------------------------------------------------------------------
local gui = Instance.new("ScreenGui")
gui.Name = "TradesTutorialGui"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 40
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.Parent = playerGui

-- Objective pill (top-centre) ---------------------------------------------------
local pill = Instance.new("Frame")
pill.Name = "ObjectivePill"
pill.AnchorPoint = Vector2.new(0.5, 0)
pill.Position = UDim2.new(0.5, 0, 0, 58) -- UG-4: sits below the Music toast (y 18..50)
pill.Size = UDim2.fromOffset(420, 40)
pill.BackgroundColor3 = GLASS_BG
pill.BackgroundTransparency = 0.18
pill.BorderSizePixel = 0
pill.Visible = false
pill.Parent = gui
corner(pill, 20)
stroke(pill, 0.84)

local pillDot = Instance.new("Frame")
pillDot.Name = "StepDot"
pillDot.AnchorPoint = Vector2.new(0, 0.5)
pillDot.Position = UDim2.new(0, 16, 0.5, 0)
pillDot.Size = UDim2.fromOffset(8, 8)
pillDot.BackgroundColor3 = AMBER
pillDot.BorderSizePixel = 0
pillDot.Parent = pill
corner(pillDot, 4)

local pillText = label(pill, "ObjectiveText", "Step 1: Walk to the Workshop Circuit Board", UDim2.new(1, -44, 1, 0), UDim2.fromOffset(34, 0), Enum.Font.GothamMedium, 14, TEXT_MAIN)
pillText.TextXAlignment = Enum.TextXAlignment.Left

-- Completion toast -------------------------------------------------------------
local toast = Instance.new("Frame")
toast.Name = "CompletionToast"
toast.AnchorPoint = Vector2.new(0.5, 0)
toast.Position = UDim2.new(0.5, 0, 0, -80)
toast.Size = UDim2.fromOffset(520, 64)
toast.BackgroundColor3 = GLASS_BG
toast.BackgroundTransparency = 0.12
toast.BorderSizePixel = 0
toast.Visible = false
toast.Parent = gui
corner(toast, 16)
stroke(toast, 0.82)

local toastBar = Instance.new("Frame")
toastBar.Name = "Accent"
toastBar.Position = UDim2.fromOffset(14, 16)
toastBar.Size = UDim2.fromOffset(3, 32)
toastBar.BackgroundColor3 = EMERALD
toastBar.BorderSizePixel = 0
toastBar.Parent = toast
corner(toastBar, 2)

local toastTitle = label(toast, "Title", "Tutorial Complete — Free Play Unlocked", UDim2.new(1, -44, 0, 22), UDim2.fromOffset(30, 10), Enum.Font.GothamBold, 15, TEXT_MAIN)
toastTitle.TextXAlignment = Enum.TextXAlignment.Left
local toastBody = label(toast, "Body", "Open your Phone [P] for your first callouts.", UDim2.new(1, -44, 0, 20), UDim2.fromOffset(30, 33), Enum.Font.Gotham, 13, TEXT_MUTED)
toastBody.TextXAlignment = Enum.TextXAlignment.Left

--------------------------------------------------------------------------------
-- Wiring modal
--------------------------------------------------------------------------------
local backdrop = Instance.new("TextButton") -- dim layer; plain TextButton, Modal stays false
backdrop.Name = "WiringBackdrop"
backdrop.Size = UDim2.fromScale(1, 1)
backdrop.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
backdrop.BackgroundTransparency = 1
backdrop.Text = ""
backdrop.AutoButtonColor = false
backdrop.Modal = false
backdrop.Visible = false
backdrop.Active = true -- swallow clicks behind the panel
backdrop.Parent = gui

local modal = Instance.new("Frame")
modal.Name = "CircuitBoardWiring"
modal.AnchorPoint = Vector2.new(0.5, 0.5)
modal.Position = UDim2.fromScale(0.5, 0.5)
modal.Size = UDim2.fromOffset(640, 440)
modal.BackgroundColor3 = GLASS_BG
modal.BackgroundTransparency = 0.08
modal.BorderSizePixel = 0
modal.Visible = false
modal.Parent = gui
corner(modal, 20)
stroke(modal, 0.82)
local modalScale = Instance.new("UIScale")
modalScale.Parent = modal

-- Scale the panel down on small screens (phones) so it always fits.
local function fitModal()
	local cam = Workspace.CurrentCamera
	if not cam then
		return
	end
	local vp = cam.ViewportSize
	modalScale.Scale = math.min(1, (vp.X - 24) / 640, (vp.Y - 24) / 440)
end
fitModal()

label(modal, "Title", "Circuit Board Wiring", UDim2.new(1, -120, 0, 26), UDim2.fromOffset(24, 18), Enum.Font.GothamBold, 20, TEXT_MAIN).TextXAlignment = Enum.TextXAlignment.Left
label(modal, "Subtitle", "Connect each supply terminal to the matching PCB pad. UK colours to BS 7671.", UDim2.new(1, -48, 0, 18), UDim2.fromOffset(24, 46), Enum.Font.Gotham, 13, TEXT_MUTED).TextXAlignment = Enum.TextXAlignment.Left

local closeBtn = Instance.new("TextButton")
closeBtn.Name = "CloseButton"
closeBtn.AnchorPoint = Vector2.new(1, 0)
closeBtn.Position = UDim2.new(1, -18, 0, 18)
closeBtn.Size = UDim2.fromOffset(30, 30)
closeBtn.BackgroundColor3 = CARD_BG
closeBtn.BackgroundTransparency = 0.2
closeBtn.Text = "×"
closeBtn.Font = Enum.Font.GothamMedium
closeBtn.TextSize = 20
closeBtn.TextColor3 = TEXT_MUTED
closeBtn.AutoButtonColor = false
closeBtn.Modal = false
closeBtn.Parent = modal
corner(closeBtn, 15)

-- Board area (the "diagram")
local board = Instance.new("Frame")
board.Name = "BoardDiagram"
board.Position = UDim2.fromOffset(24, 78)
board.Size = UDim2.new(1, -48, 0, 284)
board.BackgroundColor3 = Color3.fromRGB(20, 78, 52)
board.BackgroundTransparency = 0.15
board.BorderSizePixel = 0
board.ClipsDescendants = false
board.Parent = modal
corner(board, 14)
stroke(board, 0.8)

-- faint copper traces on the PCB
for i = 0, 3 do
	local trace = Instance.new("Frame")
	trace.Name = "Trace" .. i
	trace.AnchorPoint = Vector2.new(0.5, 0.5)
	trace.Position = UDim2.new(0.5, 0, 0, 44 + i * 66)
	trace.Size = UDim2.new(0, 150, 0, 2)
	trace.BackgroundColor3 = Color3.fromRGB(196, 124, 72)
	trace.BackgroundTransparency = 0.55
	trace.BorderSizePixel = 0
	trace.ZIndex = 1
	trace.Parent = board
end

label(board, "LeftHeader", "SUPPLY", UDim2.fromOffset(170, 16), UDim2.fromOffset(16, 8), Enum.Font.GothamBold, 11, Color3.fromRGB(206, 226, 214)).TextXAlignment = Enum.TextXAlignment.Left
label(board, "RightHeader", "PCB PADS", UDim2.fromOffset(170, 16), UDim2.new(1, -186, 0, 8), Enum.Font.GothamBold, 11, Color3.fromRGB(206, 226, 214)).TextXAlignment = Enum.TextXAlignment.Right

local wireLayer = Instance.new("Frame")
wireLayer.Name = "WireLayer"
wireLayer.Size = UDim2.fromScale(1, 1)
wireLayer.BackgroundTransparency = 1
wireLayer.ZIndex = 2
wireLayer.Parent = board

type Node = { id: string, button: TextButton, ring: UIStroke, connected: boolean }
local leftNodes: { [string]: Node } = {}
local rightNodes: { [string]: Node } = {}
local connections: { [string]: string } = {} -- sourceId -> padId
local wireFrames: { [string]: Frame } = {}
local selectedSource: string? = nil
local modalOpen = false
local testing = false
local completedLocally = false

local NODE_W, NODE_H = 216, 48 -- UG-4: wider so "E  —  Earth (Green/Yellow)" fits (~172px text in 174px)

local function makeNode(id: string, side: "Left" | "Right", row: number): Node
	local def = terminalById(id)
	local b = Instance.new("TextButton")
	b.Name = side .. "_" .. id
	b.Size = UDim2.fromOffset(NODE_W, NODE_H)
	b.Position = if side == "Left" then UDim2.fromOffset(16, 32 + row * 62) else UDim2.new(1, -(NODE_W + 16), 0, 32 + row * 62)
	b.BackgroundColor3 = CARD_BG
	b.BackgroundTransparency = 0.1
	b.AutoButtonColor = false
	b.Modal = false
	b.Text = ""
	b.ZIndex = 3
	b.Parent = board
	corner(b, 12)
	local ring = stroke(b, 0.8)

	-- colour chip
	local chip = Instance.new("Frame")
	chip.Name = "ColourChip"
	chip.AnchorPoint = Vector2.new(0, 0.5)
	chip.Position = if side == "Left" then UDim2.new(0, 12, 0.5, 0) else UDim2.new(1, -26, 0.5, 0)
	chip.Size = UDim2.fromOffset(14, 26)
	chip.BackgroundColor3 = def.colour
	chip.BorderSizePixel = 0
	chip.ZIndex = 4
	chip.Parent = b
	corner(chip, 4)
	if def.stripe then
		local st = Instance.new("Frame")
		st.Name = "EarthStripe"
		st.AnchorPoint = Vector2.new(0.5, 0.5)
		st.Position = UDim2.fromScale(0.5, 0.5)
		st.Size = UDim2.new(0, 4, 1, 0)
		st.BackgroundColor3 = def.stripe
		st.BorderSizePixel = 0
		st.ZIndex = 5
		st.Parent = chip
	end

	local txt = label(b, "Label", def.short .. "  —  " .. def.name, UDim2.new(1, -42, 1, 0), if side == "Left" then UDim2.fromOffset(36, 0) else UDim2.fromOffset(10, 0), Enum.Font.GothamMedium, 13, TEXT_MAIN)
	txt.TextXAlignment = if side == "Left" then Enum.TextXAlignment.Left else Enum.TextXAlignment.Right
	txt.TextTruncate = Enum.TextTruncate.AtEnd -- UG-4: never spill outside the terminal button
	txt.ZIndex = 4

	-- connection point (small dot on the inner edge)
	local dot = Instance.new("Frame")
	dot.Name = "Pin"
	dot.AnchorPoint = Vector2.new(0.5, 0.5)
	dot.Position = if side == "Left" then UDim2.new(1, 0, 0.5, 0) else UDim2.new(0, 0, 0.5, 0)
	dot.Size = UDim2.fromOffset(10, 10)
	dot.BackgroundColor3 = Color3.fromRGB(210, 214, 220)
	dot.BorderSizePixel = 0
	dot.ZIndex = 6
	dot.Parent = b
	corner(dot, 5)

	return { id = id, button = b, ring = ring, connected = false }
end

for row, def in ipairs(TERMINALS) do
	leftNodes[def.id] = makeNode(def.id, "Left", row - 1)
end
for row, id in ipairs(PAD_ORDER) do
	rightNodes[id] = makeNode(id, "Right", row - 1)
end

-- Status line + Energise button
-- UG-4: fixed 356px width ends at x 380, clear of the action button (starts x 386); wraps long messages
local statusText = label(modal, "Status", "0 / 4 connected", UDim2.fromOffset(356, 44), UDim2.fromOffset(24, 378), Enum.Font.GothamMedium, 14, TEXT_MUTED)
statusText.TextXAlignment = Enum.TextXAlignment.Left
statusText.TextWrapped = true

local energiseBtn = Instance.new("TextButton")
energiseBtn.Name = "EnergiseButton"
energiseBtn.AnchorPoint = Vector2.new(1, 0)
energiseBtn.Position = UDim2.new(1, -24, 0, 380)
energiseBtn.Size = UDim2.fromOffset(230, 42)
energiseBtn.BackgroundColor3 = DISABLED_BG
energiseBtn.Text = "Power Test & Complete"
energiseBtn.Font = Enum.Font.GothamBold
energiseBtn.TextSize = 15
energiseBtn.TextColor3 = TEXT_MUTED
energiseBtn.AutoButtonColor = false
energiseBtn.Modal = false
energiseBtn.Parent = modal
corner(energiseBtn, 12)

--------------------------------------------------------------------------------
-- World board helpers (LED + prompt), applied locally per player
--------------------------------------------------------------------------------
local function getWorldBoard(): Model?
	return Workspace:FindFirstChild("TutorialCircuitBoard") :: Model?
end

local function setWorldLedGreen(green: boolean)
	local m = getWorldBoard()
	local led = if m then m:FindFirstChild("StatusLED") else nil
	if led and led:IsA("BasePart") then
		led.Color = if green then EMERALD else AMBER
		local light = led:FindFirstChild("StatusLEDLight")
		if light and light:IsA("PointLight") then
			light.Color = led.Color
		end
	end
end

local function setPromptEnabled(enabled: boolean)
	local m = getWorldBoard()
	local prompt = if m then m:FindFirstChild("WireCircuitPrompt", true) else nil
	if prompt and prompt:IsA("ProximityPrompt") then
		prompt.Enabled = enabled
	end
end

--------------------------------------------------------------------------------
-- Waypoint beacon (local-only, subtle)
--------------------------------------------------------------------------------
local beacon: BasePart? = nil

local function ensureBeacon()
	if beacon and beacon.Parent then
		return
	end
	local m = getWorldBoard()
	local pcb = if m then m:FindFirstChild("PCB") else nil
	if not pcb or not pcb:IsA("BasePart") then
		return
	end
	local b = Instance.new("Part")
	b.Name = "TutorialWaypointBeacon"
	b.Shape = Enum.PartType.Cylinder
	b.Size = Vector3.new(7, 0.35, 0.35)
	-- Cylinder axis is X; rotate so it stands vertically. Sits just in front of the board.
	local p = pcb.Position + pcb.CFrame.LookVector * 1.6
	b.CFrame = CFrame.new(p.X, pcb.Position.Y + 1.2, p.Z) * CFrame.Angles(0, 0, math.rad(90))
	b.Anchored = true
	b.CanCollide = false
	b.CanQuery = false
	b.CanTouch = false
	b.CastShadow = false
	b.Material = Enum.Material.Neon
	b.Color = Color3.fromRGB(236, 214, 160)
	b.Transparency = 0.7
	b.Parent = Workspace
	beacon = b
end

local function removeBeacon()
	if beacon then
		beacon:Destroy()
		beacon = nil
	end
end

--------------------------------------------------------------------------------
-- Tutorial state
--------------------------------------------------------------------------------
local function introFinished(): boolean
	return player:GetAttribute("TradesIntroSeen") == true and player:GetAttribute("TradesIntroOpen") ~= true
end

local function tutorialActive(): boolean
	return player:GetAttribute("TutorialDataLoaded") == true
		and player:GetAttribute("CompletedTutorial") ~= true
		and not completedLocally
end

local boardOpenedOnce = false

local function refreshObjective()
	if not tutorialActive() or not introFinished() then
		pill.Visible = false
		if not tutorialActive() then
			removeBeacon()
		end
		return
	end
	pill.Visible = true
	ensureBeacon()
	local near = false
	local m = getWorldBoard()
	local pcb = if m then m:FindFirstChild("PCB") else nil
	local char = player.Character
	local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
	if pcb and pcb:IsA("BasePart") and hrp and hrp:IsA("BasePart") then
		near = (hrp.Position - pcb.Position).Magnitude <= 10
	end
	if modalOpen then
		pillText.Text = "Step 3: Connect all 4 terminals & run Power Test"
	elseif near or boardOpenedOnce then
		pillText.Text = "Step 2: Press [E] to wire the circuit board"
	else
		pillText.Text = "Step 1: Walk to the Workshop Circuit Board"
	end
end

--------------------------------------------------------------------------------
-- Wire drawing
--------------------------------------------------------------------------------
-- Returns the pin position (inner edge centre) of a node, relative to the board.
local function pinPosition(node: Node, side: "Left" | "Right"): Vector2
	local b = node.button
	local rel = b.AbsolutePosition - board.AbsolutePosition
	local scale = modalScale.Scale
	local x = if side == "Left" then rel.X + b.AbsoluteSize.X else rel.X
	return Vector2.new(x / scale, (rel.Y + b.AbsoluteSize.Y * 0.5) / scale)
end

local function drawWire(sourceId: string, padId: string, colour: Color3): Frame
	local a = pinPosition(leftNodes[sourceId], "Left")
	local b = pinPosition(rightNodes[padId], "Right")
	local mid = (a + b) * 0.5
	local len = (b - a).Magnitude
	local angle = math.atan2(b.Y - a.Y, b.X - a.X)

	local wire = Instance.new("Frame")
	wire.Name = "Wire_" .. sourceId
	wire.AnchorPoint = Vector2.new(0.5, 0.5)
	wire.Position = UDim2.fromOffset(mid.X, mid.Y)
	wire.Size = UDim2.fromOffset(0, 4)
	wire.Rotation = math.deg(angle)
	wire.BackgroundColor3 = colour
	wire.BorderSizePixel = 0
	wire.ZIndex = 2
	wire.Parent = wireLayer
	corner(wire, 2)
	-- smooth snap-in
	TweenService:Create(wire, TweenInfo.new(0.22, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), { Size = UDim2.fromOffset(len, 4) }):Play()
	return wire
end

local function connectedCount(): number
	local n = 0
	for _ in pairs(connections) do
		n += 1
	end
	return n
end

local function refreshProgress()
	local n = connectedCount()
	if n >= 4 then
		statusText.Text = "4 / 4 connected — ready to test"
		statusText.TextColor3 = TEXT_MAIN
		energiseBtn.Text = "Power Test & Complete"
		TweenService:Create(energiseBtn, TweenInfo.new(0.25), { BackgroundColor3 = EMERALD }):Play()
		energiseBtn.TextColor3 = Color3.fromRGB(10, 28, 18)
	else
		statusText.Text = string.format("%d / 4 connected", n)
		statusText.TextColor3 = TEXT_MUTED
		energiseBtn.BackgroundColor3 = DISABLED_BG
		energiseBtn.TextColor3 = TEXT_MUTED
	end
end

local function setSelected(id: string?)
	if selectedSource and leftNodes[selectedSource] then
		leftNodes[selectedSource].ring.Transparency = 0.8
		leftNodes[selectedSource].ring.Color = Color3.fromRGB(255, 255, 255)
	end
	selectedSource = id
	if id and leftNodes[id] then
		leftNodes[id].ring.Transparency = 0
		leftNodes[id].ring.Color = terminalById(id).colour
	end
end

-- Gentle shake + amber hint on a mismatched pad.
local function hintMismatch(node: Node)
	local b = node.button
	local base = b.Position
	node.ring.Color = AMBER
	node.ring.Transparency = 0
	playClick(0.7)
	task.spawn(function()
		for i = 1, 4 do
			local dx = if i % 2 == 0 then 4 else -4
			TweenService:Create(b, TweenInfo.new(0.05), { Position = base + UDim2.fromOffset(dx, 0) }):Play()
			task.wait(0.05)
		end
		b.Position = base
		task.wait(0.35)
		if not node.connected then
			node.ring.Transparency = 0.8
			node.ring.Color = Color3.fromRGB(255, 255, 255)
		end
	end)
	statusText.Text = "That pad doesn't match — check the colours."
	statusText.TextColor3 = AMBER
end

local function resetWiring()
	for _, w in pairs(wireFrames) do
		w:Destroy()
	end
	table.clear(wireFrames)
	table.clear(connections)
	for _, n in pairs(leftNodes) do
		n.connected = false
		n.ring.Transparency = 0.8
		n.ring.Color = Color3.fromRGB(255, 255, 255)
	end
	for _, n in pairs(rightNodes) do
		n.connected = false
		n.ring.Transparency = 0.8
		n.ring.Color = Color3.fromRGB(255, 255, 255)
	end
	selectedSource = nil
	refreshProgress()
end

for id, node in pairs(leftNodes) do
	node.button.MouseButton1Click:Connect(function()
		if testing or node.connected then
			return
		end
		playClick(1)
		setSelected(if selectedSource == id then nil else id)
	end)
end

for id, node in pairs(rightNodes) do
	node.button.MouseButton1Click:Connect(function()
		if testing or node.connected then
			return
		end
		local src = selectedSource
		if not src then
			statusText.Text = "Pick a supply terminal on the left first."
			statusText.TextColor3 = TEXT_MUTED
			return
		end
		if src ~= id then
			hintMismatch(node)
			return
		end
		-- Correct match: snap a colour-coded wire.
		connections[src] = id
		wireFrames[src] = drawWire(src, id, terminalById(src).colour)
		leftNodes[src].connected = true
		node.connected = true
		leftNodes[src].ring.Transparency = 0.35
		node.ring.Color = terminalById(src).colour
		node.ring.Transparency = 0.35
		playClick(1.15)
		setSelected(nil)
		refreshProgress()
	end)
end

--------------------------------------------------------------------------------
-- Open / close modal (cursor overlay attribute handled here only)
--------------------------------------------------------------------------------

local function setOverlay(open: boolean)
	if open then
		player:SetAttribute("TutorialWiringOpen", true)
		player:SetAttribute("UIOverlayOpen", true)
	else
		player:SetAttribute("TutorialWiringOpen", false)
		-- Only clear the overlay if nothing else (Phone / map / repair) needs it.
		local otherOpen = player:GetAttribute("PhoneOpen") == true
			or player:GetAttribute("RepairModalOpen") == true
			or player:GetAttribute("MapOpen") == true
		player:SetAttribute("UIOverlayOpen", otherOpen)
	end
end

-- If another UI script rewrites UIOverlayOpen while our modal is open, keep the cursor free.
player:GetAttributeChangedSignal("UIOverlayOpen"):Connect(function()
	if modalOpen and player:GetAttribute("UIOverlayOpen") ~= true then
		player:SetAttribute("UIOverlayOpen", true)
	end
end)

local function openModal()
	if modalOpen or not tutorialActive() then
		return
	end
	modalOpen = true
	boardOpenedOnce = true
	testing = false
	resetWiring()
	fitModal()
	setOverlay(true)
	backdrop.Visible = true
	modal.Visible = true
	modalScale.Scale = modalScale.Scale * 0.96
	TweenService:Create(backdrop, TweenInfo.new(0.2), { BackgroundTransparency = 0.45 }):Play()
	fitModal()
	refreshObjective() -- pill switches to Step 3 while the modal is open
	playClick(1)
end

local function closeModal()
	if not modalOpen then
		return
	end
	modalOpen = false
	setOverlay(false) -- ALWAYS release the cursor overlay on close
	TweenService:Create(backdrop, TweenInfo.new(0.18), { BackgroundTransparency = 1 }):Play()
	task.delay(0.18, function()
		if not modalOpen then
			backdrop.Visible = false
			modal.Visible = false
		end
	end)
	refreshObjective()
end

closeBtn.MouseButton1Click:Connect(function()
	if not testing then
		closeModal()
	end
end)

--------------------------------------------------------------------------------
-- Completion toast
--------------------------------------------------------------------------------
local function showCompletionToast(cash: number, xp: number)
	if cash > 0 or xp > 0 then
		toastBody.Text = string.format("Starter bonus: +£%d  ·  +%d XP.  Open your Phone [P] for your first callouts.", cash, xp)
	end
	toast.Visible = true
	toast.Position = UDim2.new(0.5, 0, 0, -80)
	TweenService:Create(toast, TweenInfo.new(0.35, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), { Position = UDim2.new(0.5, 0, 0, 58) }):Play() -- UG-4: rests below the Music toast
	task.delay(4, function()
		TweenService:Create(toast, TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { Position = UDim2.new(0.5, 0, 0, -80) }):Play()
		task.wait(0.32)
		toast.Visible = false
	end)
end

--------------------------------------------------------------------------------
-- Energise & Test -> server validation
--------------------------------------------------------------------------------
energiseBtn.MouseButton1Click:Connect(function()
	if testing or connectedCount() < 4 then
		return
	end
	testing = true
	playClick(1.2)
	energiseBtn.Text = "Testing…"
	statusText.Text = "Running continuity test…"
	statusText.TextColor3 = TEXT_MUTED
	-- 0.6 s power-up pulse on the button
	local pulse = TweenService:Create(energiseBtn, TweenInfo.new(0.3, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, 1, true), { BackgroundTransparency = 0.35 })
	pulse:Play()
	task.wait(0.6)
	statusText.Text = "Circuit Continuity: PASS — 230V Nominal"
	statusText.TextColor3 = EMERALD
	TutorialCompleteRequest:FireServer(connections)
	-- Safety: if the server never answers, let the player try again.
	task.delay(5, function()
		if testing and modalOpen then
			testing = false
			energiseBtn.Text = "Power Test & Complete"
		end
	end)
end)

--------------------------------------------------------------------------------
-- Server messages
--------------------------------------------------------------------------------
TutorialStateChanged.OnClientEvent:Connect(function(payload: any)
	if type(payload) ~= "table" then
		return
	end
	if payload.action == "State" then
		refreshObjective()
	elseif payload.action == "OpenBoard" then
		openModal()
	elseif payload.action == "Completed" then
		completedLocally = true
		setWorldLedGreen(true)
		setPromptEnabled(false)
		removeBeacon()
		task.delay(0.5, function()
			closeModal()
			testing = false
			showCompletionToast(tonumber(payload.cash) or 0, tonumber(payload.xp) or 0)
		end)
	elseif payload.action == "Rejected" then
		testing = false
		statusText.Text = "Test could not be verified — stand at the board and try again."
		statusText.TextColor3 = AMBER
		energiseBtn.Text = "Power Test & Complete"
	end
end)

--------------------------------------------------------------------------------
-- Attribute-driven refresh (covers return visits: completed players see nothing)
--------------------------------------------------------------------------------
local function refreshCompletedVisuals()
	if player:GetAttribute("TutorialDataLoaded") ~= true then
		return
	end
	local done = player:GetAttribute("CompletedTutorial") == true or completedLocally
	setWorldLedGreen(done)
	setPromptEnabled(not done)
	if done and modalOpen then
		closeModal()
	end
	refreshObjective()
end

for _, attr in ipairs({ "CompletedTutorial", "TutorialDataLoaded", "TradesIntroSeen", "TradesIntroOpen" }) do
	player:GetAttributeChangedSignal(attr):Connect(refreshCompletedVisuals)
end

-- The board may be created slightly after the client starts; re-apply visuals when it appears.
Workspace.ChildAdded:Connect(function(child)
	if child.Name == "TutorialCircuitBoard" then
		task.wait(0.2)
		refreshCompletedVisuals()
	end
end)

-- Lightweight poll for step 1 -> step 2 (distance to the board) and late board creation.
local accum = 0
RunService.Heartbeat:Connect(function(dt)
	accum += dt
	if accum < 0.3 then
		return
	end
	accum = 0
	if tutorialActive() then
		refreshObjective()
	end
end)

player:SetAttribute("TutorialWiringOpen", false)
refreshCompletedVisuals()
