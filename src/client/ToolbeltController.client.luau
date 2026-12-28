--!strict
-- ToolbeltController.client.luau
-- MOD-30: frosted iOS 2-slot toolbelt HUD (bottom centre) + handheld tools.
--
--  * Shows the two tools currently on the toolbelt (slot 1 and slot 2). Tools are put on /
--    taken off the belt at the Starter House pegboard (PegboardController) or added when
--    bought on the Phone [P] Tools tab.
--  * Press 1 / 2, or click a slot, to hold that tool in your right hand. Press the same
--    slot again to holster it. The server (TradeBoardService) checks the tool is on the
--    belt, builds the tool model and welds it to the hand.
--  * The slot of the tool in your hand gets a subtle highlight.
--
-- Visibility (strict, nil-safe):
--  * never on the main menu: needs Player attribute TradesIntroOpen == false AND TradesIntroSeen == true
--  * hidden while seated / driving (Humanoid.SeatPart ~= nil)
--  * hidden while an overlay is open (Player attribute UIOverlayOpen == true: Phone, repair modal,
--    pegboard, tutorial)
--
-- Remotes (ReplicatedStorage/Remotes):
--   SyncPlayerState (server -> client) includes equippedTools
--   PegboardState   (server -> client) includes equippedTools
--   ToolbeltHold    (client -> server) toolId: string?  (same id again = holster)
-- Player attribute:
--   TradesHeldTool  tool id in hand, or "" when holstered

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")


local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui
local Shared = ReplicatedStorage:WaitForChild("Shared")
local TradeJobsCatalog = require(Shared:WaitForChild("TradeJobsCatalog"))

local SoundService = game:GetService("SoundService")
local AudioManifest = require(Shared:WaitForChild("AudioManifest"))

-- MOD-31: one-shot manifest SFX. Silent (no warnings) while SoundId is "".
local function playManifestSfx(entry: any)
	if not entry or type(entry.SoundId) ~= "string" or entry.SoundId == "" then
		return
	end
	pcall(function()
		local s = Instance.new("Sound")
		s.Name = "TradesSFX_" .. tostring(entry.Name or "Toolbelt")
		s.SoundId = entry.SoundId
		s.Volume = if type(entry.Volume) == "number" then entry.Volume else 0.8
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

local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local SyncPlayerStateEvent = Remotes:WaitForChild("SyncPlayerState") :: RemoteEvent
local PegboardStateEvent = Remotes:WaitForChild("PegboardState") :: RemoteEvent
local ToolbeltHoldEvent = Remotes:WaitForChild("ToolbeltHold") :: RemoteEvent

--------------------------------------------------------------------------------
-- Palette (same frosted glass as PhoneController / PegboardController)
--------------------------------------------------------------------------------
local GLASS_BG = Color3.fromRGB(16, 20, 28)
local SLOT_BG = Color3.fromRGB(24, 30, 42)
local SLOT_BG_HELD = Color3.fromRGB(36, 46, 64)
local TEXT_MAIN = Color3.fromRGB(244, 247, 252)
local TEXT_MUTED = Color3.fromRGB(166, 176, 192)
local ACCENT = Color3.fromRGB(232, 236, 244)

local SLOT_COUNT = TradeJobsCatalog.TOOLBELT_SLOTS -- 2
local SLOT_W, SLOT_H, SLOT_GAP, PAD = 132, 52, 8, 8

--------------------------------------------------------------------------------
-- State
--------------------------------------------------------------------------------
local equippedTools: { string } = {}

-- Copies the toolbelt list from a server payload, ignoring anything that isn't a string.
local function readBelt(list: any)
	if type(list) ~= "table" then
		return
	end
	local clean: { string } = {}
	for _, id in ipairs(list) do
		if type(id) == "string" then
			table.insert(clean, id)
		end
	end
	equippedTools = clean
end

-- Short label for a slot: the tool's icon + a trimmed name.
local function toolIcon(toolId: string): string
	local shop = TradeJobsCatalog.GetTool(toolId)
	if shop then
		return shop.icon
	end
	local peg = TradeJobsCatalog.GetPegboardTool(toolId)
	return if peg then peg.icon else "🛠"
end

local SHORT_NAMES: { [string]: string } = {
	voltage_tester = "Voltage Tester",
	insulated_screwdrivers = "Screwdrivers",
	wire_stripper = "Wire Stripper",
	digital_multimeter = "Multimeter",
	apprentice_tester = "Continuity Tester",
	site_level = "Site Level",
	manifold_gauge = "Manifold Gauge",
	pipe_wrench = "Pipe Wrench",
}

local function shortName(toolId: string): string
	return SHORT_NAMES[toolId] or TradeJobsCatalog.GetAnyToolName(toolId)
end

--------------------------------------------------------------------------------
-- GUI
--------------------------------------------------------------------------------
local gui = Instance.new("ScreenGui")
gui.Name = "TradesToolbeltGui"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 8 -- below the Phone / pegboard / map panels
gui.Enabled = false
gui.Parent = playerGui

local dock = Instance.new("Frame")
dock.Name = "ToolbeltDock"
dock.AnchorPoint = Vector2.new(0.5, 1)
dock.Position = UDim2.new(0.5, 0, 1, -18)
dock.Size = UDim2.fromOffset(PAD * 2 + SLOT_W * SLOT_COUNT + SLOT_GAP * (SLOT_COUNT - 1), SLOT_H + PAD * 2)
dock.BackgroundColor3 = GLASS_BG
dock.BackgroundTransparency = 0.22
dock.BorderSizePixel = 0
dock.Parent = gui
local dockCorner = Instance.new("UICorner")
dockCorner.CornerRadius = UDim.new(0, 16)
dockCorner.Parent = dock
local dockStroke = Instance.new("UIStroke")
dockStroke.Color = Color3.fromRGB(255, 255, 255)
dockStroke.Transparency = 0.86
dockStroke.Thickness = 1
dockStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
dockStroke.Parent = dock

type SlotUi = {
	button: TextButton,
	stroke: UIStroke,
	keycap: TextLabel,
	icon: TextLabel,
	name: TextLabel,
}

local slots: { SlotUi } = {}

-- Asks the server to hold the tool in this slot (or holster it if it is already held).
local function requestSlot(index: number)
	local toolId = equippedTools[index]
	if not toolId then
		return -- empty slot: nothing to hold
	end
	ToolbeltHoldEvent:FireServer(toolId)
end

for i = 1, SLOT_COUNT do
	local b = Instance.new("TextButton")
	b.Name = "Slot" .. i
	b.Position = UDim2.fromOffset(PAD + (i - 1) * (SLOT_W + SLOT_GAP), PAD)
	b.Size = UDim2.fromOffset(SLOT_W, SLOT_H)
	b.BackgroundColor3 = SLOT_BG
	b.BackgroundTransparency = 0.15
	b.BorderSizePixel = 0
	b.AutoButtonColor = false
	b.Text = ""
	b.Modal = false -- never set Modal = true (it would unlock the mouse)
	b.Parent = dock
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, 11)
	c.Parent = b
	local st = Instance.new("UIStroke")
	st.Color = Color3.fromRGB(255, 255, 255)
	st.Transparency = 0.9
	st.Thickness = 1
	st.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	st.Parent = b

	-- Keycap badge "1" / "2"
	local key = Instance.new("TextLabel")
	key.Name = "Keycap"
	key.Position = UDim2.fromOffset(8, 8)
	key.Size = UDim2.fromOffset(18, 18)
	key.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	key.BackgroundTransparency = 0.88
	key.Font = Enum.Font.GothamBold
	key.TextSize = 11
	key.TextColor3 = TEXT_MAIN
	key.Text = tostring(i)
	key.Parent = b
	local kc = Instance.new("UICorner")
	kc.CornerRadius = UDim.new(0, 5)
	kc.Parent = key

	local icon = Instance.new("TextLabel")
	icon.Name = "Icon"
	icon.BackgroundTransparency = 1
	icon.Position = UDim2.fromOffset(30, 6)
	icon.Size = UDim2.new(1, -36, 0, 22)
	icon.Font = Enum.Font.GothamMedium
	icon.TextSize = 16
	icon.TextColor3 = TEXT_MAIN
	icon.TextXAlignment = Enum.TextXAlignment.Left
	icon.Text = ""
	icon.Parent = b

	local name = Instance.new("TextLabel")
	name.Name = "ToolName"
	name.BackgroundTransparency = 1
	name.Position = UDim2.fromOffset(10, 28)
	name.Size = UDim2.new(1, -18, 0, 18)
	name.Font = Enum.Font.GothamMedium
	name.TextSize = 12
	name.TextColor3 = TEXT_MUTED
	name.TextXAlignment = Enum.TextXAlignment.Left
	name.TextTruncate = Enum.TextTruncate.AtEnd
	name.Text = "Empty"
	name.Parent = b

	local index = i
	b.MouseButton1Click:Connect(function()
		if gui.Enabled then
			requestSlot(index)
		end
	end)

	slots[i] = { button = b, stroke = st, keycap = key, icon = icon, name = name }
end

--------------------------------------------------------------------------------
-- Rendering
--------------------------------------------------------------------------------
local function heldToolId(): string
	local v = player:GetAttribute("TradesHeldTool")
	return if type(v) == "string" then v else ""
end

local function renderSlots()
	local held = heldToolId()
	for i, ui in ipairs(slots) do
		local toolId = equippedTools[i]
		if toolId then
			ui.icon.Text = toolIcon(toolId)
			ui.name.Text = shortName(toolId)
			local isHeld = held ~= "" and held == toolId
			ui.button.BackgroundColor3 = if isHeld then SLOT_BG_HELD else SLOT_BG
			ui.stroke.Color = if isHeld then ACCENT else Color3.fromRGB(255, 255, 255)
			ui.stroke.Transparency = if isHeld then 0.35 else 0.9
			ui.name.TextColor3 = if isHeld then TEXT_MAIN else TEXT_MUTED
			ui.keycap.BackgroundTransparency = if isHeld then 0.72 else 0.88
		else
			ui.icon.Text = ""
			ui.name.Text = "Empty"
			ui.button.BackgroundColor3 = SLOT_BG
			ui.stroke.Color = Color3.fromRGB(255, 255, 255)
			ui.stroke.Transparency = 0.93
			ui.name.TextColor3 = TEXT_MUTED
			ui.keycap.BackgroundTransparency = 0.92
		end
	end
end

--------------------------------------------------------------------------------
-- Visibility gating
--------------------------------------------------------------------------------
local seatedConn: RBXScriptConnection? = nil

local function isSeated(): boolean
	local char = player.Character
	local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
	return hum ~= nil and hum.SeatPart ~= nil
end

local function shouldShow(): boolean
	local introDone = player:GetAttribute("TradesIntroOpen") == false and player:GetAttribute("TradesIntroSeen") == true
	if not introDone then
		return false
	end
	if player:GetAttribute("UIOverlayOpen") == true then
		return false
	end
	if isSeated() then
		return false
	end
	return true
end

local function refreshVisibility()
	local show = shouldShow()
	if gui.Enabled ~= show then
		gui.Enabled = show
	end
end

-- Watch the current character's Humanoid for sitting down / standing up.
local function watchCharacter(char: Model)
	if seatedConn then
		seatedConn:Disconnect()
		seatedConn = nil
	end
	task.spawn(function()
		local hum = char:WaitForChild("Humanoid", 10)
		if hum and hum:IsA("Humanoid") and player.Character == char then
			seatedConn = hum.Seated:Connect(function()
				refreshVisibility()
			end)
		end
		refreshVisibility()
	end)
	refreshVisibility()
end

player:GetAttributeChangedSignal("TradesIntroOpen"):Connect(refreshVisibility)
player:GetAttributeChangedSignal("TradesIntroSeen"):Connect(refreshVisibility)
player:GetAttributeChangedSignal("UIOverlayOpen"):Connect(refreshVisibility)
local lastHeldTool = heldToolId()
player:GetAttributeChangedSignal("TradesHeldTool"):Connect(function()
	local nowHeld = heldToolId()
	if nowHeld ~= lastHeldTool then
		local belt = AudioManifest.Toolbelt
		if nowHeld == "" then
			playManifestSfx(if belt then belt.Holster else nil)
		else
			playManifestSfx(if belt then belt.Equip else nil)
		end
		lastHeldTool = nowHeld
	end
	renderSlots()
end)
player.CharacterAdded:Connect(watchCharacter)
if player.Character then
	watchCharacter(player.Character)
end

--------------------------------------------------------------------------------
-- Keyboard: 1 / 2
--------------------------------------------------------------------------------
UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
	if gameProcessed then
		return
	end
	if input.UserInputType ~= Enum.UserInputType.Keyboard then
		return
	end
	if not shouldShow() then
		return -- intro open, driving, or an overlay is open
	end
	if input.KeyCode == Enum.KeyCode.One then
		requestSlot(1)
	elseif input.KeyCode == Enum.KeyCode.Two then
		requestSlot(2)
	end
end)

--------------------------------------------------------------------------------
-- Sync from the server
--------------------------------------------------------------------------------
SyncPlayerStateEvent.OnClientEvent:Connect(function(payload: any)
	if type(payload) == "table" and payload.equippedTools ~= nil then
		readBelt(payload.equippedTools)
		renderSlots()
	end
end)

PegboardStateEvent.OnClientEvent:Connect(function(payload: any)
	if type(payload) == "table" and payload.equippedTools ~= nil then
		readBelt(payload.equippedTools)
		renderSlots()
	end
end)

renderSlots()
refreshVisibility()
-- Ask for a fresh state in case the server pushed it before this script connected.
SyncPlayerStateEvent:FireServer("Init")

print("[Trades] ToolbeltController ready (2-slot frosted toolbelt HUD, keys 1 / 2 hold or holster handheld tools).")
