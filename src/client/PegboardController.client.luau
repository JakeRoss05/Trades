--!strict
-- PegboardController.client.luau
-- MOD-29: Starter House Tool Pegboard panel (client side).
--
--  * The server (TradeBoardService) builds the pegboard on the Starter House back wall with a
--    ProximityPrompt "[E] Use Tool Pegboard" and fires Remotes/PegboardState "Open" to this player.
--  * This panel lets the player:
--      - view every tool stored on the pegboard (Phone shop tools + 4 free discipline loan tools),
--      - swap owned tools onto / off the toolbelt (max TradeJobsCatalog.TOOLBELT_SLOTS),
--      - run the 4 apprentice taster jobs (Electrical, Civil, Mechanical & HVAC, Plumbing & Utilities)
--        as 3 short bench steps; the server validates and pays out once per taster.
--  * Cursor: sets Player attribute "UIOverlayOpen" while open (CameraController frees the mouse),
--    and never sets any GuiButton.Modal = true.
--
-- Remotes (ReplicatedStorage/Remotes):
--   PegboardState  (server -> client)
--   PegboardAction (client -> server) "Equip" | "Unequip" | "CompleteTaster" | "Refresh", id

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")


local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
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
local PegboardStateEvent = Remotes:WaitForChild("PegboardState") :: RemoteEvent
local PegboardActionEvent = Remotes:WaitForChild("PegboardAction") :: RemoteEvent

--------------------------------------------------------------------------------
-- Palette (matches the Phone / tutorial dark frosted glass)
--------------------------------------------------------------------------------
local GLASS_BG = Color3.fromRGB(16, 20, 28)
local CARD_BG = Color3.fromRGB(24, 30, 42)
local CARD_BG_ACTIVE = Color3.fromRGB(30, 38, 54)
local TEXT_MAIN = Color3.fromRGB(244, 247, 252)
local TEXT_MUTED = Color3.fromRGB(166, 176, 192)
local ACCENT_AMBER = Color3.fromRGB(245, 184, 46)
local ACCENT_GREEN = Color3.fromRGB(64, 198, 128)
local STROKE_COL = Color3.fromRGB(255, 255, 255)

local function corner(parent: Instance, radius: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = parent
end

local function stroke(parent: Instance, transparency: number?, col: Color3?)
	local s = Instance.new("UIStroke")
	s.Color = col or STROKE_COL
	s.Transparency = transparency or 0.84
	s.Thickness = 1
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
end

local function label(parent: Instance, name: string, text: string, size: UDim2, pos: UDim2, font: Enum.Font, ts: number, col: Color3): TextLabel
	local l = Instance.new("TextLabel")
	l.Name = name
	l.BackgroundTransparency = 1
	l.Size = size
	l.Position = pos
	l.Font = font
	l.TextSize = ts
	l.TextColor3 = col
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.Text = text
	l.Parent = parent
	return l
end

local function button(parent: Instance, name: string, text: string, size: UDim2, pos: UDim2, bg: Color3, fg: Color3): TextButton
	local b = Instance.new("TextButton")
	b.Name = name
	b.Size = size
	b.Position = pos
	b.AnchorPoint = Vector2.new(1, 0.5)
	b.BackgroundColor3 = bg
	b.BorderSizePixel = 0
	b.AutoButtonColor = true
	b.Font = Enum.Font.GothamBold
	b.TextSize = 12
	b.TextColor3 = fg
	b.Text = text
	b.Modal = false -- never leak Modal = true (keeps the mouse locked after closing)
	b.Parent = parent
	corner(b, 8)
	return b
end

--------------------------------------------------------------------------------
-- GUI
--------------------------------------------------------------------------------
local gui = Instance.new("ScreenGui")
gui.Name = "TradesPegboardGui"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 45 -- UG-4: above Minimap (30) and Phone (32) so HUD pills never draw over the panel
gui.Enabled = false
gui.Parent = playerGui

local backdrop = Instance.new("TextButton") -- dim layer; plain TextButton, Modal stays false
backdrop.Name = "Backdrop"
backdrop.Size = UDim2.fromScale(1, 1)
backdrop.BackgroundColor3 = Color3.fromRGB(4, 6, 10)
backdrop.BackgroundTransparency = 0.45
backdrop.Text = ""
backdrop.AutoButtonColor = false
backdrop.Modal = false
backdrop.Parent = gui

local panel = Instance.new("Frame")
panel.Name = "PegboardPanel"
panel.AnchorPoint = Vector2.new(0.5, 0.5)
panel.Position = UDim2.fromScale(0.5, 0.5)
panel.Size = UDim2.fromOffset(760, 470)
panel.BackgroundColor3 = GLASS_BG
panel.BackgroundTransparency = 0.08
panel.BorderSizePixel = 0
panel.Parent = gui
corner(panel, 18)
stroke(panel, 0.8)

local panelScale = Instance.new("UIScale")
panelScale.Parent = panel

local titleLbl = label(panel, "Title", "Tool Pegboard", UDim2.new(1, -120, 0, 26), UDim2.fromOffset(22, 16), Enum.Font.GothamBlack, 20, TEXT_MAIN)
local subLbl = label(panel, "Subtitle", "Starter House workshop · store, view and swap tools onto your toolbelt", UDim2.new(1, -120, 0, 18), UDim2.fromOffset(22, 44), Enum.Font.GothamMedium, 12, TEXT_MUTED)
local _ = titleLbl
local _2 = subLbl

local closeBtn = button(panel, "Close", "Close", UDim2.fromOffset(72, 30), UDim2.new(1, -18, 0, 31), CARD_BG, TEXT_MAIN)
stroke(closeBtn, 0.8)

local beltLbl = label(panel, "BeltStatus", "", UDim2.new(1, -44, 0, 18), UDim2.fromOffset(22, 68), Enum.Font.GothamBold, 13, ACCENT_AMBER)

-- Left column: stored tools
label(panel, "ToolsHeader", "STORED TOOLS", UDim2.fromOffset(200, 16), UDim2.fromOffset(22, 94), Enum.Font.GothamBold, 11, TEXT_MUTED)
local toolsList = Instance.new("ScrollingFrame")
toolsList.Name = "ToolsList"
toolsList.Position = UDim2.fromOffset(22, 114)
toolsList.Size = UDim2.new(0.5, -30, 1, -160)
toolsList.BackgroundTransparency = 1
toolsList.BorderSizePixel = 0
toolsList.ScrollBarThickness = 3
toolsList.ScrollBarImageColor3 = TEXT_MUTED
toolsList.CanvasSize = UDim2.new()
toolsList.AutomaticCanvasSize = Enum.AutomaticSize.Y
toolsList.Parent = panel
local toolsLayout = Instance.new("UIListLayout")
toolsLayout.Padding = UDim.new(0, 6)
toolsLayout.SortOrder = Enum.SortOrder.LayoutOrder
toolsLayout.Parent = toolsList

-- Right column: taster jobs
label(panel, "TasterHeader", "APPRENTICE TASTER JOBS", UDim2.new(0.5, -30, 0, 16), UDim2.new(0.5, 8, 0, 94), Enum.Font.GothamBold, 11, TEXT_MUTED)
local tasterList = Instance.new("Frame")
tasterList.Name = "TasterList"
tasterList.Position = UDim2.new(0.5, 8, 0, 114)
tasterList.Size = UDim2.new(0.5, -30, 1, -160)
tasterList.BackgroundTransparency = 1
tasterList.Parent = panel
local tasterLayout = Instance.new("UIListLayout")
tasterLayout.Padding = UDim.new(0, 6)
tasterLayout.SortOrder = Enum.SortOrder.LayoutOrder
tasterLayout.Parent = tasterList

local statusLbl = label(panel, "Status", "", UDim2.new(1, -44, 0, 18), UDim2.new(0, 22, 1, -32), Enum.Font.GothamMedium, 12, TEXT_MUTED)

local function fitPanel()
	local cam = workspace.CurrentCamera
	if not cam then
		return
	end
	local vp = cam.ViewportSize
	panelScale.Scale = math.clamp(math.min((vp.X - 32) / 760, (vp.Y - 32) / 470), 0.45, 1)
end
fitPanel()
if workspace.CurrentCamera then
	workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(fitPanel)
end

--------------------------------------------------------------------------------
-- State
--------------------------------------------------------------------------------
type PegState = {
	equippedTools: { string },
	completedTasters: { [string]: boolean },
	ownedTools: { [string]: boolean },
	beltSlots: number,
}

local peg: PegState = { equippedTools = {}, completedTasters = {}, ownedTools = {}, beltSlots = TradeJobsCatalog.TOOLBELT_SLOTS }
local panelOpen = false
-- Active taster walkthrough: taster id + next step index (1-based). nil when browsing.
local activeTasterId: string? = nil
local activeStep = 1

local function introBlocking(): boolean
	-- Same nil-safe rule as the HUD: blocked until the intro is closed AND has been seen.
	return player:GetAttribute("TradesIntroOpen") ~= false or player:GetAttribute("TradesIntroSeen") ~= true
end

local function onBelt(toolId: string): boolean
	return table.find(peg.equippedTools, toolId) ~= nil
end

--------------------------------------------------------------------------------
-- Cursor overlay (attribute only; no Modal buttons)
--------------------------------------------------------------------------------
local function otherOverlayOpen(): boolean
	return player:GetAttribute("PhoneOpen") == true
		or player:GetAttribute("RepairModalOpen") == true
		or player:GetAttribute("MapOpen") == true
		or player:GetAttribute("TutorialWiringOpen") == true
end

local function setOverlay(open: boolean)
	if open then
		player:SetAttribute("PegboardOpen", true)
		player:SetAttribute("UIOverlayOpen", true)
	else
		player:SetAttribute("PegboardOpen", false)
		player:SetAttribute("UIOverlayOpen", otherOverlayOpen())
	end
end

player:GetAttributeChangedSignal("UIOverlayOpen"):Connect(function()
	if panelOpen and player:GetAttribute("UIOverlayOpen") ~= true then
		player:SetAttribute("UIOverlayOpen", true)
	end
end)

--------------------------------------------------------------------------------
-- Rendering
--------------------------------------------------------------------------------
local render: () -> ()

local function clearChildren(parent: Instance)
	for _, c in ipairs(parent:GetChildren()) do
		if not c:IsA("UIListLayout") then
			c:Destroy()
		end
	end
end

local function setStatus(text: string, tone: string?)
	statusLbl.Text = text
	statusLbl.TextColor3 = if tone == "amber" then ACCENT_AMBER elseif tone == "green" then ACCENT_GREEN else TEXT_MUTED
end

local function renderTools()
	clearChildren(toolsList)
	local order = 0
	local function addTool(id: string, name: string, desc: string, loan: boolean)
		order += 1
		local owned = peg.ownedTools[id] == true
		local equipped = onBelt(id)
		local row = Instance.new("Frame")
		row.Name = "Tool_" .. id
		row.LayoutOrder = order
		row.Size = UDim2.new(1, -6, 0, 54)
		row.BackgroundColor3 = if equipped then CARD_BG_ACTIVE else CARD_BG
		row.BackgroundTransparency = if owned then 0.1 else 0.45
		row.BorderSizePixel = 0
		row.Parent = toolsList
		corner(row, 10)
		stroke(row, if equipped then 0.45 else 0.88, if equipped then ACCENT_AMBER else STROKE_COL)

		local n = label(row, "Name", name, UDim2.new(1, -110, 0, 18), UDim2.fromOffset(12, 7), Enum.Font.GothamBold, 13, if owned then TEXT_MAIN else TEXT_MUTED)
		n.TextTruncate = Enum.TextTruncate.AtEnd
		local stateText = if equipped then "On toolbelt" elseif owned then (if loan then "Stored · apprentice loan" else "Stored") else "Not owned · Phone [P] Tools"
		local d = label(row, "State", stateText, UDim2.new(1, -110, 0, 16), UDim2.fromOffset(12, 28), Enum.Font.GothamMedium, 11, if equipped then ACCENT_AMBER else TEXT_MUTED)
		d.TextTruncate = Enum.TextTruncate.AtEnd
		local _desc = desc

		if owned then
			local b = button(row, "Swap", if equipped then "Store" else "Equip", UDim2.fromOffset(76, 28), UDim2.new(1, -10, 0.5, 0), if equipped then CARD_BG else ACCENT_GREEN, if equipped then TEXT_MAIN else Color3.fromRGB(12, 20, 16))
			if equipped then
				stroke(b, 0.75)
			end
			b.Activated:Connect(function()
				PegboardActionEvent:FireServer(if equipped then "Unequip" else "Equip", id)
			end)
		end
	end
	for _, t in ipairs(TradeJobsCatalog.Tools) do
		addTool(t.id, t.name, t.description, false)
	end
	for _, t in ipairs(TradeJobsCatalog.PegboardTools) do
		addTool(t.id, t.name, t.description, true)
	end
end

local function branchAccent(discipline: string): Color3
	local b = TradeJobsCatalog.GetBranch(discipline)
	return if b then b.accent else ACCENT_AMBER
end

local function renderTasters()
	clearChildren(tasterList)
	local active = if activeTasterId then TradeJobsCatalog.GetTaster(activeTasterId) else nil
	if active then
		-- Walkthrough view for one taster
		local card = Instance.new("Frame")
		card.Name = "TasterActive"
		card.Size = UDim2.new(1, 0, 1, 0)
		card.BackgroundColor3 = CARD_BG
		card.BackgroundTransparency = 0.1
		card.BorderSizePixel = 0
		card.Parent = tasterList
		corner(card, 12)
		stroke(card, 0.6, branchAccent(active.discipline))

		local t = label(card, "Title", active.title, UDim2.new(1, -24, 0, 20), UDim2.fromOffset(12, 10), Enum.Font.GothamBold, 14, TEXT_MAIN)
		t.TextTruncate = Enum.TextTruncate.AtEnd
		local toolName = TradeJobsCatalog.GetAnyToolName(active.toolId)
		local ready = onBelt(active.toolId)
		label(card, "Tool", "Toolbelt: " .. toolName .. (if ready then " ✓" else " (equip it on the left)"), UDim2.new(1, -24, 0, 16), UDim2.fromOffset(12, 32), Enum.Font.GothamMedium, 11, if ready then ACCENT_GREEN else ACCENT_AMBER)

		for i, stepText in ipairs(active.steps) do
			local done = i < activeStep
			local current = i == activeStep
			local s = label(card, "Step" .. i, string.format("%d. %s", i, stepText), UDim2.new(1, -24, 0, 32), UDim2.fromOffset(12, 56 + (i - 1) * 34), Enum.Font.GothamMedium, 12, if done then ACCENT_GREEN elseif current then TEXT_MAIN else TEXT_MUTED)
			s.TextWrapped = true
			s.TextYAlignment = Enum.TextYAlignment.Top
		end

		local back = button(card, "Back", "Back", UDim2.fromOffset(70, 30), UDim2.new(0, 82, 1, -26), CARD_BG_ACTIVE, TEXT_MAIN)
		stroke(back, 0.8)
		back.Activated:Connect(function()
			activeTasterId = nil
			activeStep = 1
			render()
		end)

		local last = activeStep >= #active.steps
		local nextBtn = button(card, "Next", if last then "Sign Off" else "Do Step " .. tostring(activeStep), UDim2.fromOffset(120, 30), UDim2.new(1, -12, 1, -26), if ready then ACCENT_GREEN else CARD_BG_ACTIVE, if ready then Color3.fromRGB(12, 20, 16) else TEXT_MUTED)
		nextBtn.Activated:Connect(function()
			if not onBelt(active.toolId) then
				setStatus("Equip the " .. toolName .. " onto your toolbelt first.", "amber")
				return
			end
			if activeStep < #active.steps then
				activeStep += 1
				render()
			else
				PegboardActionEvent:FireServer("CompleteTaster", active.id)
			end
		end)
		return
	end

	for i, taster in ipairs(TradeJobsCatalog.TasterJobs) do
		local done = peg.completedTasters[taster.id] == true
		local card = Instance.new("Frame")
		card.Name = "Taster_" .. taster.id
		card.LayoutOrder = i
		card.Size = UDim2.new(1, 0, 0, 72)
		card.BackgroundColor3 = CARD_BG
		card.BackgroundTransparency = 0.1
		card.BorderSizePixel = 0
		card.Parent = tasterList
		corner(card, 12)
		stroke(card, 0.86)

		local bar = Instance.new("Frame")
		bar.Name = "Accent"
		bar.Size = UDim2.fromOffset(3, 44)
		bar.Position = UDim2.fromOffset(8, 14)
		bar.BackgroundColor3 = branchAccent(taster.discipline)
		bar.BorderSizePixel = 0
		bar.Parent = card
		corner(bar, 2)

		local t = label(card, "Title", taster.title, UDim2.new(1, -120, 0, 18), UDim2.fromOffset(20, 8), Enum.Font.GothamBold, 13, TEXT_MAIN)
		t.TextTruncate = Enum.TextTruncate.AtEnd
		local s = label(card, "Summary", taster.summary, UDim2.new(1, -120, 0, 30), UDim2.fromOffset(20, 28), Enum.Font.GothamMedium, 11, TEXT_MUTED)
		s.TextWrapped = true
		s.TextYAlignment = Enum.TextYAlignment.Top

		if done then
			local d = label(card, "Done", "Done ✓", UDim2.fromOffset(70, 20), UDim2.new(1, -80, 0.5, -10), Enum.Font.GothamBold, 12, ACCENT_GREEN)
			d.TextXAlignment = Enum.TextXAlignment.Right
		else
			local b = button(card, "Start", string.format("Start · £%d", taster.payout), UDim2.fromOffset(84, 28), UDim2.new(1, -10, 0.5, 0), ACCENT_AMBER, Color3.fromRGB(20, 16, 8))
			b.Activated:Connect(function()
				activeTasterId = taster.id
				activeStep = 1
				setStatus("")
				render()
			end)
		end
	end
end

render = function()
	local names = {}
	for _, id in ipairs(peg.equippedTools) do
		table.insert(names, TradeJobsCatalog.GetAnyToolName(id))
	end
	beltLbl.Text = string.format("Toolbelt  %d / %d   ·   %s", #peg.equippedTools, peg.beltSlots, if #names > 0 then table.concat(names, "  +  ") else "empty")
	renderTools()
	renderTasters()
end

--------------------------------------------------------------------------------
-- Open / close
--------------------------------------------------------------------------------
local function closePanel()
	if not panelOpen then
		return
	end
	panelOpen = false
	gui.Enabled = false
	activeTasterId = nil
	activeStep = 1
	setOverlay(false)
end

local function openPanel()
	if introBlocking() then
		return
	end
	panelOpen = true
	gui.Enabled = true
	setStatus("")
	fitPanel()
	setOverlay(true)
	render()
end

closeBtn.Activated:Connect(closePanel)
backdrop.Activated:Connect(closePanel)

UserInputService.InputBegan:Connect(function(input: InputObject, _processed: boolean)
	if panelOpen and (input.KeyCode == Enum.KeyCode.Escape or input.KeyCode == Enum.KeyCode.ButtonB) then
		closePanel()
	end
end)

-- Close if another full-screen UI opens, or the intro somehow re-opens.
for _, attr in ipairs({ "PhoneOpen", "MapOpen", "RepairModalOpen", "TutorialWiringOpen" }) do
	player:GetAttributeChangedSignal(attr):Connect(function()
		if panelOpen and player:GetAttribute(attr) == true then
			panelOpen = false
			gui.Enabled = false
			player:SetAttribute("PegboardOpen", false)
		end
	end)
end

-- Close if the player walks away from the pegboard or respawns.
task.spawn(function()
	while true do
		task.wait(0.5)
		if panelOpen then
			local board = workspace:FindFirstChild("StarterToolPegboard")
			local anchor = if board and board:IsA("Model") then board.PrimaryPart else nil
			local char = player.Character
			local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
			if anchor and hrp and hrp:IsA("BasePart") and (hrp.Position - anchor.Position).Magnitude > 18 then
				closePanel()
			end
		end
	end
end)

player.CharacterAdded:Connect(function()
	closePanel()
end)

--------------------------------------------------------------------------------
-- Server updates
--------------------------------------------------------------------------------
local beltSfxReady = false
local lastBeltKey = ""

local function beltKey(list: { string }): string
	return table.concat(list, ",")
end

PegboardStateEvent.OnClientEvent:Connect(function(payload: any)
	if type(payload) ~= "table" then
		return
	end
	if type(payload.equippedTools) == "table" then
		local nextKey = beltKey(payload.equippedTools)
		-- MOD-31: play the pegboard swap only when the belt actually changed after the first sync.
		if beltSfxReady and nextKey ~= lastBeltKey then
			local belt = AudioManifest.Toolbelt
			playManifestSfx(if belt then belt.PegboardSwap else nil)
		end
		lastBeltKey = nextKey
		beltSfxReady = true
		peg.equippedTools = payload.equippedTools
	end
	if type(payload.completedTasters) == "table" then
		peg.completedTasters = payload.completedTasters
	end
	if type(payload.ownedTools) == "table" then
		peg.ownedTools = payload.ownedTools
	end
	if type(payload.beltSlots) == "number" then
		peg.beltSlots = payload.beltSlots
	end
	if payload.action == "Open" then
		openPanel()
	elseif panelOpen then
		if type(payload.completedTasterId) == "string" or (type(payload.toast) == "string" and string.find(payload.toast, "Taster Complete") ~= nil) then
			activeTasterId = nil
			activeStep = 1
		end
		render()
	end
	if type(payload.toast) == "string" and panelOpen then
		setStatus(payload.toast, payload.toastTone)
	end
end)

player:SetAttribute("PegboardOpen", false)
print("[Trades] PegboardController ready (Starter House tool pegboard, toolbelt swapping, 4 apprentice tasters).")
