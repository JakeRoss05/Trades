--!strict
-- PhoneController.client.luau
-- Sleek transparent frosted-glass in-game Phone UI ([P] / bottom-right "Phone [P]" pill),
-- matching the dark frosted glass aesthetic of the [M] full map.
--  * Apprentice Career / Business Split-Off status strip (Dave's Engineering -> launch your own firm).
--  * 3 clean tabs: Jobs (TradeBoard), Tools (Shop), Messages.
--  * ~2.5 s post-PLAY Dave intro toast + notification ping + unread badge dot.
--  * 3-step translucent Mini-Repair Modal wired to AudioManifest.Electrical SFX.
--  * MOD-17: mouse cursor unlock (ModalUnlocker + UIOverlayOpen) while Phone / Repair Modal is open.
--  * MOD-17: Jobs list -> Job Detail -> Apply -> customer text -> "See & Mark on Map" -> [M] full map.
--  * MOD-17: minimalist on-foot centre dot crosshair (hidden while driving / any menu open).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local TradeJobsCatalog = require(Shared:WaitForChild("TradeJobsCatalog"))
local AudioManifest = require(Shared:WaitForChild("AudioManifest"))

local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local BuyToolEvent = Remotes:WaitForChild("BuyTool") :: RemoteEvent
local AcceptJobEvent = Remotes:WaitForChild("AcceptJob") :: RemoteEvent
local CompleteJobEvent = Remotes:WaitForChild("CompleteJob") :: RemoteEvent
local SelectBranchEvent = Remotes:WaitForChild("SelectBranch") :: RemoteEvent
local SyncPlayerStateEvent = Remotes:WaitForChild("SyncPlayerState") :: RemoteEvent

--------------------------------------------------------------------------------
-- Palette (matches MinimapController dark frosted iOS glass)
--------------------------------------------------------------------------------
local GLASS_BG = Color3.fromRGB(16, 20, 28)
local CARD_BG = Color3.fromRGB(24, 30, 42)
local CARD_BG_ACTIVE = Color3.fromRGB(30, 38, 54)
local TEXT_MAIN = Color3.fromRGB(244, 247, 252)
local TEXT_MUTED = Color3.fromRGB(166, 176, 192)
local ACCENT_AMBER = Color3.fromRGB(245, 184, 46)
local ACCENT_GREEN = Color3.fromRGB(64, 198, 128)
local ACCENT_BLUE = Color3.fromRGB(78, 156, 246)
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
	s.Parent = parent
end

--------------------------------------------------------------------------------
-- Local State synced from TradeBoardService
--------------------------------------------------------------------------------
type MessageItem = {
	id: string,
	sender: string,
	time: string,
	body: string,
	unread: boolean,
	jobId: string?, -- customer location text for an applied job (unlocks "See & Mark on Map")
}

local state = {
	cash = TradeJobsCatalog.STARTING_CASH,
	reputation = 0,
	level = 1,
	xp = 0,
	xpToNext = TradeJobsCatalog.XPForNextLevel(1),
	totalXp = 0,
	rank = TradeJobsCatalog.GetRankForLevel(1),
	ownedTools = {} :: { [string]: boolean },
	equippedTools = {} :: { string }, -- MOD-30: 2-slot toolbelt, synced from TradeBoardState (SyncPlayerState)
	completedJobs = {} :: { [string]: boolean },
	jobsCompletedCount = 0,
	activeJobId = nil :: string?,
	appliedJobs = {} :: { [string]: boolean },
	textDeliveredJobs = {} :: { [string]: boolean },
	selectedBranch = nil :: string?,
	messages = {
		{
			id = TradeJobsCatalog.DAVE_INTRO_MESSAGE.id,
			sender = TradeJobsCatalog.DAVE_INTRO_MESSAGE.sender,
			time = TradeJobsCatalog.DAVE_INTRO_MESSAGE.time,
			body = TradeJobsCatalog.DAVE_INTRO_MESSAGE.body,
			unread = true,
		},
	} :: { MessageItem },
}

local phoneOpen = false
local activeTab: "Jobs" | "Tools" | "Messages" = "Jobs"
local branchesExpanded = false
local repairModalOpen = false
local currentRepairJob: TradeJobsCatalog.TradeJobDef? = nil
local currentRepairStep = 1
local selectedJobId: string? = nil -- Jobs tab: nil = list view, otherwise Job Detail view
local trackedJobId: string? = nil -- job whose location the player marked on the map
local ensureScale: (obj: GuiObject) -> UIScale -- LAUNCHER forward declaration
local playTween: (obj: Instance, channel: string, info: TweenInfo, goal: { [string]: any }) -> Tween
local toastScale: UIScale
local toastOpensMessages = false
local openPhoneToMessages = false
local setOverlayVisible: (open: boolean) -> () -- LAUNCHER: animated phone show/hide
local switchView: (view: PhoneView, animate: boolean?) -> () -- LAUNCHER forward declaration
local renderLauncher: () -> () -- LAUNCHER forward declaration
local renderLauncherSettings: () -> () -- SETTINGS forward declaration

--------------------------------------------------------------------------------
-- SETTINGS: Phone Settings app toggles. Each is a LocalPlayer attribute, On (true)
-- by default. Only initialised when nil so a value set earlier is never overwritten.
--------------------------------------------------------------------------------
local SETTING_ATTRS = {
	"TradesSetting_Crosshair",
	"TradesSetting_MotionBlur",
	"TradesSetting_Minimap",
	"TradesSetting_UiSounds",
	"TradesSetting_Footsteps",
}
for _, attr in ipairs(SETTING_ATTRS) do
	if player:GetAttribute(attr) == nil then
		player:SetAttribute(attr, true)
	end
end
local function settingOn(attr: string): boolean
	return player:GetAttribute(attr) ~= false
end

--------------------------------------------------------------------------------
-- UI TAP SOUND: short iOS-like click for Phone buttons / navigation.
-- Uses AudioManifest ui_click when a real asset id is set, otherwise the built-in
-- rbxasset://sounds/clickfast.wav. A small pool of Sounds under SoundService is
-- reused round-robin so rapid taps never clip each other or leak instances.
--------------------------------------------------------------------------------
local SoundService = game:GetService("SoundService")
local TAP_POOL_SIZE = 4
local tapPool: { Sound } = {}
local tapPoolIndex = 0
local TAP_PITCH: { [string]: number } = { tap = 1.18, open = 1.08, back = 0.94 }

local function resolveTapSoundId(): string
	local id = "rbxasset://sounds/clickfast.wav"
	pcall(function()
		local ui = (AudioManifest :: any).UI
		local entry = ui and (ui.UiClick or ui.ui_click or ui.Click)
		if entry and type(entry.SoundId) == "string" and string.find(entry.SoundId, "rbxassetid://", 1, true) and entry.SoundId ~= "rbxassetid://" then
			id = entry.SoundId
		end
	end)
	return id
end

local function playUiTap(kind: string?, force: boolean?)
	if not force and player:GetAttribute("TradesSetting_UiSounds") == false then
		return -- SETTINGS: UI Tap Sounds Off
	end
	pcall(function()
		if #tapPool == 0 then
			local id = resolveTapSoundId()
			for i = 1, TAP_POOL_SIZE do
				local s = Instance.new("Sound")
				s.Name = "TradesPhoneTap" .. i
				s.Volume = 0.25
				s.SoundId = id
				s.Parent = SoundService
				tapPool[i] = s
			end
		end
		tapPoolIndex = tapPoolIndex % TAP_POOL_SIZE + 1
		local s = tapPool[tapPoolIndex]
		s:Stop()
		s.PlaybackSpeed = TAP_PITCH[kind or "tap"] or 1.18
		SoundService:PlayLocalSound(s)
	end)
end

--------------------------------------------------------------------------------
-- ScreenGui
--------------------------------------------------------------------------------
local gui = Instance.new("ScreenGui")
gui.Name = "TradesPhoneGui"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 32
gui.Parent = playerGui

-- Full-screen invisible modal button: Roblox frees the mouse cursor while any visible GuiButton
-- with Modal = true is on screen, so the Phone and Mini-Repair Modal are always clickable
-- (even in first-person / camera-lock). Visible only while the Phone OR Repair Modal is open.
local modalUnlocker = Instance.new("TextButton")
modalUnlocker.Name = "ModalUnlocker"
modalUnlocker.Size = UDim2.fromScale(1, 1)
modalUnlocker.Position = UDim2.fromScale(0, 0)
modalUnlocker.BackgroundTransparency = 1
modalUnlocker.Text = ""
modalUnlocker.Modal = false -- enabled only while the Phone or Repair Modal is open
modalUnlocker.AutoButtonColor = false
modalUnlocker.Active = false
modalUnlocker.Selectable = false
modalUnlocker.ZIndex = 0
modalUnlocker.Visible = false
modalUnlocker.Parent = gui

--------------------------------------------------------------------------------
-- Bottom-right frosted pill: "Phone [P]" neatly beside "Map [M]"
--------------------------------------------------------------------------------
local phonePill = Instance.new("TextButton")
phonePill.Name = "OpenPhone"
phonePill.AnchorPoint = Vector2.new(1, 1)
phonePill.Position = UDim2.new(1, -122, 1, -18) -- sits cleanly left of Map [M] at (-18, -18)
phonePill.Size = UDim2.fromOffset(102, 26)
phonePill.BackgroundColor3 = GLASS_BG
phonePill.BackgroundTransparency = 0.22
phonePill.BorderSizePixel = 0
phonePill.Font = Enum.Font.GothamBold
phonePill.TextSize = 12
phonePill.TextColor3 = TEXT_MAIN
phonePill.Text = "Phone [P]"
phonePill.Parent = gui
corner(phonePill, 10)
stroke(phonePill, 0.82)

local unreadDot = Instance.new("Frame")
unreadDot.Name = "UnreadDot"
unreadDot.AnchorPoint = Vector2.new(1, 0)
unreadDot.Position = UDim2.new(1, 3, 0, -3)
unreadDot.Size = UDim2.fromOffset(10, 10)
unreadDot.BackgroundColor3 = Color3.fromRGB(245, 86, 86)
unreadDot.BorderSizePixel = 0
unreadDot.Visible = false
unreadDot.Parent = phonePill
corner(unreadDot, 99)

--------------------------------------------------------------------------------
-- Sleek Notification Toast Banner (top-centre)
--------------------------------------------------------------------------------
local toastFrame = Instance.new("Frame")
toastFrame.Name = "PhoneToast"
toastFrame.AnchorPoint = Vector2.new(0.5, 0)
toastFrame.Position = UDim2.new(0.5, 0, 0, -90)
toastFrame.Size = UDim2.fromOffset(440, 62)
toastFrame.BackgroundColor3 = GLASS_BG
toastFrame.BackgroundTransparency = 0.16
toastFrame.BorderSizePixel = 0
toastFrame.Visible = false
toastFrame.Parent = gui
corner(toastFrame, 16)
stroke(toastFrame, 0.78, ACCENT_AMBER)

local toastTitle = Instance.new("TextLabel")
toastTitle.BackgroundTransparency = 1
toastTitle.Position = UDim2.fromOffset(16, 8)
toastTitle.Size = UDim2.new(1, -32, 0, 18)
toastTitle.Font = Enum.Font.GothamBold
toastTitle.TextSize = 12
toastTitle.TextColor3 = ACCENT_AMBER
toastTitle.TextXAlignment = Enum.TextXAlignment.Left
toastTitle.Text = "Dave (Dave's Engineering)"
toastTitle.Parent = toastFrame

local toastBody = Instance.new("TextLabel")
toastBody.BackgroundTransparency = 1
toastBody.Position = UDim2.fromOffset(16, 26)
toastBody.Size = UDim2.new(1, -32, 0, 28)
toastBody.Font = Enum.Font.GothamMedium
toastBody.TextSize = 12
toastBody.TextColor3 = TEXT_MAIN
toastBody.TextWrapped = true
toastTitle.TextTruncate = Enum.TextTruncate.AtEnd
toastBody.TextXAlignment = Enum.TextXAlignment.Left
toastBody.TextTruncate = Enum.TextTruncate.AtEnd
toastBody.TextWrapped = true
toastBody.Text = ""
toastBody.Parent = toastFrame

-- HUD-FIX: rest 8px below the music toast (y 18..50); narrow/touch viewports clamp width to 300
local PHONE_TOAST_REST_Y = 58

local function fitPhoneToast()
	local cam = Workspace.CurrentCamera
	local narrow = cam ~= nil and cam.ViewportSize.X < 920
	local touchOnly = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
	toastFrame.Size = UDim2.fromOffset(if narrow or touchOnly then 300 else 440, 62)
end
fitPhoneToast()
do
	local cam = Workspace.CurrentCamera
	if cam then
		cam:GetPropertyChangedSignal("ViewportSize"):Connect(fitPhoneToast)
	end
end
Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
	local cam = Workspace.CurrentCamera
	if cam then
		cam:GetPropertyChangedSignal("ViewportSize"):Connect(fitPhoneToast)
		fitPhoneToast()
	end
end)

local toastToken = 0
local function showToast(title: string, body: string, accent: Color3?, duration: number?)
	toastToken += 1
	local token = toastToken
	toastTitle.Text = title
	toastTitle.TextColor3 = accent or ACCENT_AMBER
	toastBody.Text = body
	local st = toastFrame:FindFirstChildOfClass("UIStroke")
	if st then
		st.Color = accent or ACCENT_AMBER
	end
	toastFrame.Visible = true
	fitPhoneToast()
	toastOpensMessages = string.find(title, "New Text", 1, true) ~= nil
	toastScale.Scale = 0.86
	playTween(toastScale, "toast", TweenInfo.new(0.3, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 })
	toastFrame.Position = UDim2.new(0.5, 0, 0, -84)
	TweenService:Create(toastFrame, TweenInfo.new(0.28, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
		Position = UDim2.new(0.5, 0, 0, PHONE_TOAST_REST_Y),
	}):Play()

	task.delay(duration or 4.8, function()
		if toastToken ~= token then
			return
		end
		local tw = TweenService:Create(toastFrame, TweenInfo.new(0.24, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
			Position = UDim2.new(0.5, 0, 0, -90),
		})
		tw:Play()
		tw.Completed:Connect(function()
			if toastToken == token then
				toastFrame.Visible = false
			end
		end)
	end)
end

--------------------------------------------------------------------------------
-- Translucent Frosted-Glass Phone Overlay Panel
--------------------------------------------------------------------------------
local overlay = Instance.new("Frame")
overlay.Name = "PhoneOverlay"
overlay.AnchorPoint = Vector2.new(0.5, 0.5)
overlay.Position = UDim2.fromScale(0.5, 0.5)
overlay.Size = UDim2.fromOffset(540, 560)
overlay.BackgroundColor3 = GLASS_BG
overlay.BackgroundTransparency = 0.20
overlay.BorderSizePixel = 0
overlay.Visible = false
overlay.Parent = gui
corner(overlay, 20)
stroke(overlay, 0.80)

-- Header
local header = Instance.new("Frame")
header.BackgroundTransparency = 1
header.Position = UDim2.fromOffset(20, 16)
header.Size = UDim2.new(1, -40, 0, 34)
header.Parent = overlay

local headerTitle = Instance.new("TextLabel")
headerTitle.BackgroundTransparency = 1
headerTitle.Size = UDim2.new(0.55, 0, 1, 0)
headerTitle.Font = Enum.Font.GothamBlack
headerTitle.TextSize = 18
headerTitle.TextColor3 = TEXT_MAIN
headerTitle.TextXAlignment = Enum.TextXAlignment.Left
headerTitle.Text = "TRADEBOARD"
headerTitle.Parent = header

local cashBadge = Instance.new("TextLabel")
cashBadge.AnchorPoint = Vector2.new(1, 0.5)
cashBadge.Position = UDim2.new(1, -38, 0.5, 0)
cashBadge.Size = UDim2.fromOffset(104, 26)
cashBadge.BackgroundColor3 = CARD_BG
cashBadge.BackgroundTransparency = 0.15
cashBadge.Font = Enum.Font.GothamBold
cashBadge.TextSize = 13
cashBadge.TextColor3 = ACCENT_GREEN
cashBadge.Text = "£650"
cashBadge.Parent = header
corner(cashBadge, 10)
stroke(cashBadge, 0.82, ACCENT_GREEN)

local closeBtn = Instance.new("TextButton")
closeBtn.AnchorPoint = Vector2.new(1, 0.5)
closeBtn.Position = UDim2.new(1, 0, 0.5, 0)
closeBtn.Size = UDim2.fromOffset(28, 28)
closeBtn.BackgroundColor3 = CARD_BG
closeBtn.BackgroundTransparency = 0.18
closeBtn.Font = Enum.Font.GothamBold
closeBtn.TextSize = 13
closeBtn.TextColor3 = TEXT_MUTED
closeBtn.Text = "✕"
closeBtn.Parent = header
-- MOD-23: Modal removed (hidden Modal buttons kept the mouse unlocked; ModalUnlocker handles it)
corner(closeBtn, 10)

--------------------------------------------------------------------------------
-- Compact Apprentice Career / Business Split-Off Status Strip
--------------------------------------------------------------------------------
local careerStrip = Instance.new("Frame")
careerStrip.Name = "CareerStrip"
careerStrip.Position = UDim2.fromOffset(20, 56)
careerStrip.Size = UDim2.new(1, -40, 0, 52)
careerStrip.BackgroundColor3 = CARD_BG
careerStrip.BackgroundTransparency = 0.22
careerStrip.BorderSizePixel = 0
careerStrip.Parent = overlay
corner(careerStrip, 12)
stroke(careerStrip, 0.84)

local careerRankLabel = Instance.new("TextLabel")
careerRankLabel.BackgroundTransparency = 1
careerRankLabel.Position = UDim2.fromOffset(12, 6)
careerRankLabel.Size = UDim2.new(0.68, 0, 0, 18)
careerRankLabel.Font = Enum.Font.GothamBold
careerRankLabel.TextSize = 12
careerRankLabel.TextColor3 = TEXT_MAIN
careerRankLabel.TextXAlignment = Enum.TextXAlignment.Left
careerRankLabel.Text = "Apprentice · Dave's Engineering"
careerRankLabel.Parent = careerStrip

local careerProgLabel = Instance.new("TextLabel")
careerProgLabel.BackgroundTransparency = 1
careerProgLabel.Position = UDim2.fromOffset(12, 24)
careerProgLabel.Size = UDim2.new(0.68, 0, 0, 16)
careerProgLabel.Font = Enum.Font.GothamMedium
careerProgLabel.TextSize = 11
careerProgLabel.TextColor3 = TEXT_MUTED
careerProgLabel.TextXAlignment = Enum.TextXAlignment.Left
careerProgLabel.Text = "Split off to own firm: 0 / 4 Jobs"
careerProgLabel.Parent = careerStrip

local branchToggleBtn = Instance.new("TextButton")
branchToggleBtn.AnchorPoint = Vector2.new(1, 0.5)
branchToggleBtn.Position = UDim2.new(1, -10, 0.5, 0)
branchToggleBtn.Size = UDim2.fromOffset(108, 28)
branchToggleBtn.BackgroundColor3 = GLASS_BG
branchToggleBtn.BackgroundTransparency = 0.15
branchToggleBtn.Font = Enum.Font.GothamBold
branchToggleBtn.TextSize = 11
branchToggleBtn.TextColor3 = ACCENT_AMBER
branchToggleBtn.Text = "Branches ▾"
branchToggleBtn.Parent = careerStrip
-- MOD-23: Modal removed (hidden Modal buttons kept the mouse unlocked; ModalUnlocker handles it)
corner(branchToggleBtn, 8)
stroke(branchToggleBtn, 0.78, ACCENT_AMBER)

-- Mini progress bar along bottom edge of career strip
local progTrack = Instance.new("Frame")
progTrack.Position = UDim2.new(0, 12, 1, -6)
progTrack.Size = UDim2.new(1, -24, 0, 3)
progTrack.BackgroundColor3 = Color3.fromRGB(48, 56, 72)
progTrack.BorderSizePixel = 0
progTrack.Parent = careerStrip
corner(progTrack, 4)

local progFill = Instance.new("Frame")
progFill.Size = UDim2.fromScale(0, 1)
progFill.BackgroundColor3 = ACCENT_AMBER
progFill.BorderSizePixel = 0
progFill.Parent = progTrack
corner(progFill, 4)

-- Expandable 4-branch picker drawer
local branchDrawer = Instance.new("Frame")
branchDrawer.Name = "BranchDrawer"
branchDrawer.Position = UDim2.fromOffset(20, 114)
branchDrawer.Size = UDim2.new(1, -40, 0, 134)
branchDrawer.BackgroundColor3 = Color3.fromRGB(20, 25, 36)
branchDrawer.BackgroundTransparency = 0.08
branchDrawer.BorderSizePixel = 0
branchDrawer.Visible = false
branchDrawer.ZIndex = 10
branchDrawer.Parent = overlay
corner(branchDrawer, 12)
stroke(branchDrawer, 0.76, ACCENT_AMBER)

local branchGrid = Instance.new("UIGridLayout")
branchGrid.CellSize = UDim2.new(0.5, -10, 0, 72) -- UG-4: taller cells for 12px wrapped summaries
branchGrid.CellPadding = UDim2.fromOffset(8, 8)
branchGrid.Parent = branchDrawer
local branchPad = Instance.new("UIPadding")
branchPad.PaddingTop = UDim.new(0, 32) -- UG-5: room for Qualifying Sign-Off line
branchPad.PaddingLeft = UDim.new(0, 8)
branchPad.PaddingRight = UDim.new(0, 8)
branchPad.Parent = branchDrawer

--------------------------------------------------------------------------------
-- 3 Tab Bar: Jobs | Tools | Messages
--------------------------------------------------------------------------------
local tabBar = Instance.new("Frame")
tabBar.Position = UDim2.fromOffset(20, 116)
tabBar.Size = UDim2.new(1, -40, 0, 34)
tabBar.BackgroundColor3 = CARD_BG
tabBar.BackgroundTransparency = 0.25
tabBar.BorderSizePixel = 0
tabBar.Parent = overlay
corner(tabBar, 10)

local tabLayout = Instance.new("UIListLayout")
tabLayout.FillDirection = Enum.FillDirection.Horizontal
tabLayout.Padding = UDim.new(0, 4)
tabLayout.Parent = tabBar

local tabButtons: { [string]: TextButton } = {}
local function makeTabBtn(tabName: "Jobs" | "Tools" | "Messages", label: string)
	local b = Instance.new("TextButton")
	b.Name = "Tab_" .. tabName
	b.Size = UDim2.new(1 / 3, -3, 1, -6)
	b.Position = UDim2.fromOffset(0, 3)
	b.BackgroundColor3 = CARD_BG_ACTIVE
	b.BackgroundTransparency = 0.1
	b.BorderSizePixel = 0
	b.Font = Enum.Font.GothamBold
	b.TextSize = 12
	b.TextColor3 = TEXT_MAIN
	b.Text = label
	b.Parent = tabBar
	corner(b, 8)
	-- MOD-23: Modal removed (hidden Modal buttons kept the mouse unlocked; ModalUnlocker handles it)
	tabButtons[tabName] = b
	return b
end

local jobsTabBtn = makeTabBtn("Jobs", "Jobs (TradeBoard)")
local toolsTabBtn = makeTabBtn("Tools", "Tools (Shop)")
local msgsTabBtn = makeTabBtn("Messages", "Messages")

-- Scrollable content area
local contentScroll = Instance.new("ScrollingFrame")
contentScroll.Name = "ContentScroll"
contentScroll.Position = UDim2.fromOffset(20, 158)
contentScroll.Size = UDim2.new(1, -40, 1, -176)
contentScroll.BackgroundTransparency = 1
contentScroll.BorderSizePixel = 0
contentScroll.ScrollBarThickness = 4
contentScroll.ScrollBarImageColor3 = Color3.fromRGB(160, 172, 194)
contentScroll.CanvasSize = UDim2.fromOffset(0, 0)
contentScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
contentScroll.Parent = overlay

local contentList = Instance.new("UIListLayout")
contentList.Padding = UDim.new(0, 10)
contentList.SortOrder = Enum.SortOrder.LayoutOrder
contentList.Parent = contentScroll

--------------------------------------------------------------------------------
-- 3-Step Translucent Mini-Repair Modal
--------------------------------------------------------------------------------
local repairModal = Instance.new("Frame")
repairModal.Name = "RepairModal"
repairModal.AnchorPoint = Vector2.new(0.5, 0.5)
repairModal.Position = UDim2.fromScale(0.5, 0.5)
repairModal.Size = UDim2.fromOffset(420, 268)
repairModal.BackgroundColor3 = GLASS_BG
repairModal.BackgroundTransparency = 0.16
repairModal.BorderSizePixel = 0
repairModal.Visible = false
repairModal.Parent = gui
corner(repairModal, 18)
stroke(repairModal, 0.72, ACCENT_AMBER)

local rmHeader = Instance.new("TextLabel")
rmHeader.BackgroundTransparency = 1
rmHeader.Position = UDim2.fromOffset(20, 16)
rmHeader.Size = UDim2.new(1, -60, 0, 22)
rmHeader.Font = Enum.Font.GothamBlack
rmHeader.TextSize = 15
rmHeader.TextColor3 = ACCENT_AMBER
rmHeader.TextXAlignment = Enum.TextXAlignment.Left
rmHeader.Text = "ON-SITE ELECTRICAL REPAIR"
rmHeader.Parent = repairModal

local rmClose = Instance.new("TextButton")
rmClose.AnchorPoint = Vector2.new(1, 0)
rmClose.Position = UDim2.new(1, -16, 0, 14)
rmClose.Size = UDim2.fromOffset(26, 26)
rmClose.BackgroundColor3 = CARD_BG
rmClose.BackgroundTransparency = 0.15
rmClose.Font = Enum.Font.GothamBold
rmClose.TextSize = 12
rmClose.TextColor3 = TEXT_MUTED
rmClose.Text = "✕"
rmClose.Parent = repairModal
-- MOD-23: Modal removed (hidden Modal buttons kept the mouse unlocked; ModalUnlocker handles it)
corner(rmClose, 8)

local rmJobName = Instance.new("TextLabel")
rmJobName.BackgroundTransparency = 1
rmJobName.Position = UDim2.fromOffset(20, 42)
rmJobName.Size = UDim2.new(1, -40, 0, 20)
rmJobName.Font = Enum.Font.GothamBold
rmJobName.TextSize = 14
rmJobName.TextColor3 = TEXT_MAIN
rmJobName.TextXAlignment = Enum.TextXAlignment.Left
rmJobName.Text = ""
rmJobName.Parent = repairModal

local rmStepTitle = Instance.new("TextLabel")
rmStepTitle.BackgroundTransparency = 1
rmStepTitle.Position = UDim2.fromOffset(20, 74)
rmStepTitle.Size = UDim2.new(1, -40, 0, 20)
rmStepTitle.Font = Enum.Font.GothamBold
rmStepTitle.TextSize = 13
rmStepTitle.TextColor3 = ACCENT_BLUE
rmStepTitle.TextXAlignment = Enum.TextXAlignment.Left
rmStepTitle.Text = ""
rmStepTitle.Parent = repairModal

local rmStepDetail = Instance.new("TextLabel")
rmStepDetail.BackgroundTransparency = 1
rmStepDetail.Position = UDim2.fromOffset(20, 98)
rmStepDetail.Size = UDim2.new(1, -40, 0, 44)
rmStepDetail.Font = Enum.Font.GothamMedium
rmStepDetail.TextSize = 12
rmStepDetail.TextColor3 = TEXT_MUTED
rmStepDetail.TextXAlignment = Enum.TextXAlignment.Left
rmStepDetail.TextYAlignment = Enum.TextYAlignment.Top
rmStepDetail.TextWrapped = true
rmStepDetail.Text = ""
rmStepDetail.Parent = repairModal

local rmProgTrack = Instance.new("Frame")
rmProgTrack.Position = UDim2.fromOffset(20, 156)
rmProgTrack.Size = UDim2.new(1, -40, 0, 6)
rmProgTrack.BackgroundColor3 = Color3.fromRGB(44, 52, 68)
rmProgTrack.BorderSizePixel = 0
rmProgTrack.Parent = repairModal
corner(rmProgTrack, 4)

local rmProgFill = Instance.new("Frame")
rmProgFill.Size = UDim2.fromScale(0, 1)
rmProgFill.BackgroundColor3 = ACCENT_GREEN
rmProgFill.BorderSizePixel = 0
rmProgFill.Parent = rmProgTrack
corner(rmProgFill, 4)

local rmActionBtn = Instance.new("TextButton")
rmActionBtn.Position = UDim2.fromOffset(20, 184)
rmActionBtn.Size = UDim2.new(1, -40, 0, 44)
rmActionBtn.BackgroundColor3 = ACCENT_AMBER
rmActionBtn.BackgroundTransparency = 0.08
rmActionBtn.Font = Enum.Font.GothamBlack
rmActionBtn.TextSize = 14
rmActionBtn.TextColor3 = Color3.fromRGB(16, 20, 28)
rmActionBtn.Text = "Perform Step"
rmActionBtn.Parent = repairModal
-- MOD-23: Modal removed (hidden Modal buttons kept the mouse unlocked; ModalUnlocker handles it)
corner(rmActionBtn, 12)

local rmStepHint = Instance.new("TextLabel")
rmStepHint.BackgroundTransparency = 1
rmStepHint.Position = UDim2.fromOffset(20, 236)
rmStepHint.Size = UDim2.new(1, -40, 0, 18)
rmStepHint.Font = Enum.Font.GothamMedium
rmStepHint.TextSize = 11
rmStepHint.TextColor3 = TEXT_MUTED
rmStepHint.Text = "Step 1 of 3"
rmStepHint.Parent = repairModal

--------------------------------------------------------------------------------
-- Render Helpers
--------------------------------------------------------------------------------
local function updateUnreadBadge()
	local unread = 0
	for _, m in ipairs(state.messages) do
		if m.unread then
			unread += 1
		end
	end
	unreadDot.Visible = unread > 0
	msgsTabBtn.Text = if unread > 0 then string.format("Messages (%d)", unread) else "Messages"
end

local function updateBeacons()
	local folder = Workspace:FindFirstChild("TradesJobPanels")
	if not folder then
		return
	end
	for _, m in ipairs(folder:GetChildren()) do
		if m:IsA("Model") then
			local jid = m:GetAttribute("JobId")
			local isActive = (jid ~= nil and jid == state.activeJobId)
			local beam = m:FindFirstChild("BeaconBeam") :: BasePart?
			local ring = m:FindFirstChild("BeaconRing") :: BasePart?
			if beam then
				beam.Transparency = if isActive then 0.62 else 0.94
			end
			if ring then
				ring.Transparency = if isActive then 0.25 else 0.72
			end
		end
	end
end

-- UG-5: Qualifying Sign-Off + Startup Grant readiness line (sits in the drawer's top padding)
local QUALIFYING_TARGET = 4
local qualLabel = Instance.new("TextLabel")
qualLabel.Name = "QualifyingSignOff"
qualLabel.BackgroundTransparency = 1
qualLabel.Font = Enum.Font.GothamBold
qualLabel.TextSize = 12
qualLabel.TextXAlignment = Enum.TextXAlignment.Left
qualLabel.TextTruncate = Enum.TextTruncate.AtEnd
qualLabel.ZIndex = 12
qualLabel.Visible = false
local function qualifyingCount(): number
	local s = state :: any
	if typeof(s.qualifyingCount) == "number" then
		return s.qualifyingCount
	end
	local cq = s.completedQualifying
	if typeof(cq) == "number" then
		return cq
	elseif typeof(cq) == "table" then
		local n = 0
		for _, v in pairs(cq) do
			if v then
				n += 1
			end
		end
		return n
	end
	return 0
end
local function renderQualifying()
	local n = math.clamp(math.floor(qualifyingCount()), 0, QUALIFYING_TARGET)
	local ready = n >= QUALIFYING_TARGET
	qualLabel.Text = string.format("Qualifying Sign-Off: %d/%d · +£1,500 Startup Grant %s", n, QUALIFYING_TARGET, if ready then "Ready" else "at 4/4")
	qualLabel.TextColor3 = if ready then ACCENT_GREEN else Color3.fromRGB(214, 178, 112)
end
branchDrawer:GetPropertyChangedSignal("Visible"):Connect(function()
	qualLabel.Visible = branchDrawer.Visible
end)

local function renderBranchDrawer()
	renderQualifying()
	for _, child in ipairs(branchDrawer:GetChildren()) do
		if child:IsA("TextButton") then
			child:Destroy()
		end
	end
	local unlocked = state.jobsCompletedCount >= TradeJobsCatalog.SPLIT_OFF_TARGET_JOBS
	for _, b in ipairs(TradeJobsCatalog.Branches) do
		local btn = Instance.new("TextButton")
		btn.BackgroundColor3 = if state.selectedBranch == b.id then CARD_BG_ACTIVE else CARD_BG
		btn.BackgroundTransparency = 0.12
		btn.BorderSizePixel = 0
		btn.Text = ""
		btn.ZIndex = 11
		btn.Parent = branchDrawer
		corner(btn, 10)
		stroke(btn, if state.selectedBranch == b.id then 0.2 else 0.82, b.accent)

		local title = Instance.new("TextLabel")
		title.BackgroundTransparency = 1
		title.Position = UDim2.fromOffset(10, 6)
		title.Size = UDim2.new(1, -20, 0, 16)
		title.Font = Enum.Font.GothamBold
		title.TextSize = 11
		title.TextColor3 = b.accent
		title.TextXAlignment = Enum.TextXAlignment.Left
		title.Text = b.name .. (if state.selectedBranch == b.id then " ✓" else "")
		title.ZIndex = 12
		title.Parent = btn

		local sub = Instance.new("TextLabel")
		sub.BackgroundTransparency = 1
		sub.Position = UDim2.fromOffset(10, 22)
		sub.Size = UDim2.new(1, -20, 0, 46) -- UG-4: room for up to 3 wrapped lines at 12px
		sub.Font = Enum.Font.GothamMedium
		sub.TextSize = 12 -- UG-4: was 10 (unreadable at 0.571 phone scale on mobile)
		sub.TextColor3 = TEXT_MUTED
		sub.TextXAlignment = Enum.TextXAlignment.Left
		sub.TextWrapped = true
		sub.Text = if unlocked then b.summary else ("Unlocks at " .. tostring(TradeJobsCatalog.SPLIT_OFF_TARGET_JOBS) .. " jobs · " .. b.summary)
		sub.ZIndex = 12
		sub.Parent = btn

		btn.MouseButton1Click:Connect(function()
			playUiTap("tap")
			if unlocked then
				SelectBranchEvent:FireServer(b.id)
				branchesExpanded = false
				branchDrawer.Visible = false
			else
				showToast("Career Split-Off", string.format("Complete %d apprentice jobs to found %s.", TradeJobsCatalog.SPLIT_OFF_TARGET_JOBS, b.name), ACCENT_AMBER, 3.2)
			end
		end)
	end
end

local function renderCareerStrip()
	local target = TradeJobsCatalog.SPLIT_OFF_TARGET_JOBS
	local count = state.jobsCompletedCount
	local ratio = math.clamp(count / target, 0, 1)
	progFill.Size = UDim2.fromScale(ratio, 1)

	if state.selectedBranch then
		local b = TradeJobsCatalog.GetBranch(state.selectedBranch)
		careerRankLabel.Text = "Founder · " .. (if b then b.name else "Independent Firm")
		careerProgLabel.Text = string.format("%d Jobs Completed · %d Rep", count, state.reputation)
		progFill.BackgroundColor3 = ACCENT_GREEN
		branchToggleBtn.Text = "Firm Branch ▾"
	elseif count >= target then
		careerRankLabel.Text = "Senior Apprentice · Ready to Split Off!"
		careerProgLabel.Text = string.format("%d / %d Jobs — Pick your engineering branch", count, target)
		progFill.BackgroundColor3 = ACCENT_GREEN
		branchToggleBtn.Text = "Launch Firm ▾"
	else
		careerRankLabel.Text = "Apprentice · Dave's Engineering"
		careerProgLabel.Text = string.format("Own Firm Progress: %d / %d Jobs", count, target)
		progFill.BackgroundColor3 = ACCENT_AMBER
		branchToggleBtn.Text = "Branches ▾"
	end
	renderBranchDrawer()
end

local renderContent: () -> ()
local function clearContent()
	for _, child in ipairs(contentScroll:GetChildren()) do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
end

--------------------------------------------------------------------------------
-- MOD-17 Jobs Flow: List -> Detail -> Apply -> Customer Text -> See & Mark on Map
--------------------------------------------------------------------------------
type JobStatus = {
	text: string,
	color: Color3,
	done: boolean,
	unlocked: boolean,
	applied: boolean,
	textArrived: boolean,
	tracking: boolean,
}

local function getJobStatus(job: TradeJobsCatalog.TradeJobDef): JobStatus
	local unlocked = (job.unlockAfter == nil) or (state.completedJobs[job.unlockAfter] == true)
	local done = (not job.repeatable) and (state.completedJobs[job.id] == true)
	local isActive = state.activeJobId == job.id
	local applied = isActive and (state.appliedJobs[job.id] == true or state.activeJobId == job.id)
	local textArrived = applied and state.textDeliveredJobs[job.id] == true
	local tracking = textArrived and trackedJobId == job.id
	local text = "Available"
	local color = ACCENT_BLUE
	if done then
		text, color = "Completed ✓", ACCENT_GREEN
	elseif not unlocked then
		text, color = "Locked", TEXT_MUTED
	elseif tracking then
		text, color = "Tracking", ACCENT_AMBER
	elseif textArrived then
		text, color = "Applied · Text received", ACCENT_GREEN
	elseif applied then
		text, color = "Applied · Awaiting text", ACCENT_AMBER
	elseif job.repeatable and state.completedJobs[job.id] == true then
		text, color = "Available · Repeatable", ACCENT_BLUE
	end
	return {
		text = text,
		color = color,
		done = done,
		unlocked = unlocked,
		applied = applied,
		textArrived = textArrived,
		tracking = tracking,
	}
end

-- Forward declarations (defined after the open/close helpers further down)
local seeAndMarkOnMap: (jobId: string) -> ()

local function makeTrackButton(jobId: string, layoutOrder: number?): TextButton
	local b = Instance.new("TextButton")
	b.Name = "SeeAndMarkOnMap"
	b.Size = UDim2.fromOffset(190, 34)
	b.BackgroundColor3 = ACCENT_AMBER
	b.BackgroundTransparency = 0.06
	b.BorderSizePixel = 0
	b.AutoButtonColor = true
	-- MOD-23: Modal removed (hidden Modal buttons kept the mouse unlocked; ModalUnlocker handles it)
	b.Font = Enum.Font.GothamBlack
	b.TextSize = 12
	b.TextColor3 = Color3.fromRGB(16, 20, 28)
	b.Text = if trackedJobId == jobId then "Marked on Map ✓ · See Again" else "See & Mark on Map"
	b.LayoutOrder = layoutOrder or 0
	corner(b, 10)
	b.MouseButton1Click:Connect(function()
		playUiTap("tap")
		seeAndMarkOnMap(jobId)
	end)
	return b
end

local function makeStatusBadge(status: JobStatus): TextLabel
	local badge = Instance.new("TextLabel")
	badge.Name = "StatusBadge"
	badge.AutomaticSize = Enum.AutomaticSize.X
	badge.Size = UDim2.fromOffset(0, 20)
	badge.BackgroundColor3 = GLASS_BG
	badge.BackgroundTransparency = 0.2
	badge.Font = Enum.Font.GothamBold
	badge.TextSize = 12
	badge.TextColor3 = status.color
	badge.Text = "  " .. status.text .. "  "
	corner(badge, 7)
	stroke(badge, 0.7, status.color)
	return badge
end

local function renderJobList()
	for idx, job in ipairs(TradeJobsCatalog.Jobs) do
		local status = getJobStatus(job)

		local row = Instance.new("TextButton")
		row.Name = "JobRow_" .. job.id
		row.LayoutOrder = idx
		row.Size = UDim2.new(1, -6, 0, 74)
		row.BackgroundColor3 = if status.applied then CARD_BG_ACTIVE else CARD_BG
		row.BackgroundTransparency = if status.unlocked then 0.16 else 0.45
		row.BorderSizePixel = 0
		row.AutoButtonColor = true
		-- MOD-23: Modal removed (hidden Modal buttons kept the mouse unlocked; ModalUnlocker handles it)
		row.Text = ""
		row.Parent = contentScroll
		corner(row, 14)
		stroke(row, if status.applied then 0.25 else 0.84, if status.applied then ACCENT_AMBER else STROKE_COL)

		local title = Instance.new("TextLabel")
		title.BackgroundTransparency = 1
		title.Position = UDim2.fromOffset(14, 9)
		title.Size = UDim2.new(1, -120, 0, 20)
		title.Font = Enum.Font.GothamBold
		title.TextSize = 13
		title.TextColor3 = if status.unlocked then TEXT_MAIN else TEXT_MUTED
		title.TextXAlignment = Enum.TextXAlignment.Left
		title.TextTruncate = Enum.TextTruncate.AtEnd
		title.Text = job.title
		title.Parent = row

		local pay = Instance.new("TextLabel")
		pay.AnchorPoint = Vector2.new(1, 0)
		pay.Position = UDim2.new(1, -32, 0, 9)
		pay.Size = UDim2.fromOffset(72, 22)
		pay.BackgroundColor3 = GLASS_BG
		pay.BackgroundTransparency = 0.2
		pay.Font = Enum.Font.GothamBlack
		pay.TextSize = 13
		pay.TextColor3 = ACCENT_GREEN
		pay.Text = string.format("£%d", job.payout)
		pay.Parent = row
		corner(pay, 8)

		local sub = Instance.new("TextLabel")
		sub.BackgroundTransparency = 1
		sub.Position = UDim2.fromOffset(14, 30)
		sub.Size = UDim2.new(1, -120, 0, 16)
		sub.Font = Enum.Font.GothamMedium
		sub.TextSize = 11
		sub.TextColor3 = TEXT_MUTED
		sub.TextXAlignment = Enum.TextXAlignment.Left
		sub.TextTruncate = Enum.TextTruncate.AtEnd
		sub.Text = string.format("%s · %s", job.customer, job.district)
		sub.Parent = row

		local badge = makeStatusBadge(status)
		badge.Position = UDim2.fromOffset(14, 49)
		badge.Parent = row

		local chevron = Instance.new("TextLabel")
		chevron.AnchorPoint = Vector2.new(1, 0.5)
		chevron.Position = UDim2.new(1, -12, 0.5, 0)
		chevron.Size = UDim2.fromOffset(14, 24)
		chevron.BackgroundTransparency = 1
		chevron.Font = Enum.Font.GothamBold
		chevron.TextSize = 18
		chevron.TextColor3 = TEXT_MUTED
		chevron.Text = "›"
		chevron.Parent = row

		row.MouseButton1Click:Connect(function()
			playUiTap("tap")
			selectedJobId = job.id
			contentScroll.CanvasPosition = Vector2.new(0, 0)
			renderContent()
		end)
	end
end

local function detailLabel(parent: Instance, order: number, text: string, size: number, font: Enum.Font, col: Color3, wrap: boolean?): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Size = UDim2.new(1, -6, 0, 0)
	l.AutomaticSize = Enum.AutomaticSize.Y
	l.Font = font
	l.TextSize = size
	l.TextColor3 = col
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.TextWrapped = wrap ~= false
	l.Text = text
	l.LayoutOrder = order
	l.Parent = parent
	return l
end

local function renderJobDetail(job: TradeJobsCatalog.TradeJobDef)
	local status = getJobStatus(job)

	local back = Instance.new("TextButton")
	back.Name = "JobDetailBack"
	back.LayoutOrder = 1
	back.Size = UDim2.fromOffset(96, 28)
	back.BackgroundColor3 = CARD_BG
	back.BackgroundTransparency = 0.18
	back.BorderSizePixel = 0
	-- MOD-23: Modal removed (hidden Modal buttons kept the mouse unlocked; ModalUnlocker handles it)
	back.Font = Enum.Font.GothamBold
	back.TextSize = 12
	back.TextColor3 = ACCENT_BLUE
	back.Text = "← Back"
	back.Parent = contentScroll
	corner(back, 9)
	stroke(back, 0.8)
	back.MouseButton1Click:Connect(function()
		playUiTap("tap")
		selectedJobId = nil
		renderContent()
	end)

	local card = Instance.new("Frame")
	card.Name = "JobDetail"
	card.LayoutOrder = 2
	card.Size = UDim2.new(1, -6, 0, 0)
	card.AutomaticSize = Enum.AutomaticSize.Y
	card.BackgroundColor3 = if status.applied then CARD_BG_ACTIVE else CARD_BG
	card.BackgroundTransparency = 0.14
	card.BorderSizePixel = 0
	card.Parent = contentScroll
	corner(card, 14)
	stroke(card, if status.applied then 0.3 else 0.84, if status.applied then ACCENT_AMBER else STROKE_COL)

	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, 12)
	pad.PaddingBottom = UDim.new(0, 14)
	pad.PaddingLeft = UDim.new(0, 14)
	pad.PaddingRight = UDim.new(0, 14)
	pad.Parent = card

	local list = Instance.new("UIListLayout")
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, 7)
	list.Parent = card

	detailLabel(card, 1, job.title, 15, Enum.Font.GothamBlack, if status.unlocked then TEXT_MAIN else TEXT_MUTED)

	local metaRow = Instance.new("Frame")
	metaRow.BackgroundTransparency = 1
	metaRow.Size = UDim2.new(1, 0, 0, 22)
	metaRow.LayoutOrder = 2
	metaRow.Parent = card

	local badge = makeStatusBadge(status)
	badge.Parent = metaRow

	local pay = Instance.new("TextLabel")
	pay.AnchorPoint = Vector2.new(1, 0)
	pay.Position = UDim2.fromScale(1, 0)
	pay.Size = UDim2.fromOffset(76, 22)
	pay.BackgroundColor3 = GLASS_BG
	pay.BackgroundTransparency = 0.2
	pay.Font = Enum.Font.GothamBlack
	pay.TextSize = 13
	pay.TextColor3 = ACCENT_GREEN
	pay.Text = string.format("£%d", job.payout)
	pay.Parent = metaRow
	corner(pay, 8)

	local locationText: string
	if status.textArrived then
		locationText = string.format("Customer: %s\nLocation: %s · %s", job.customer, job.address, job.district)
	elseif status.applied then
		locationText = string.format("Customer: %s · %s\nLocation: waiting for %s's text…", job.customer, job.district, job.customer)
	else
		locationText = string.format("Customer: %s · %s\nLocation: revealed by the customer's text after you apply", job.customer, job.district)
	end
	detailLabel(card, 3, locationText, 11, Enum.Font.GothamMedium, TEXT_MUTED)

	detailLabel(card, 4, "“" .. job.customerNote .. "”", 12, Enum.Font.GothamMedium, Color3.fromRGB(205, 214, 228))

	detailLabel(card, 5, "Required tools", 11, Enum.Font.GothamBold, TEXT_MAIN)
	local order = 6
	for _, tid in ipairs(job.requiredTools) do
		local td = TradeJobsCatalog.GetTool(tid)
		local owned = state.ownedTools[tid] == true
		-- MOD-30: a job only counts required tools that are owned AND on the 2-slot toolbelt.
		local onBelt = owned and table.find(state.equippedTools, tid) ~= nil
		local toolText: string
		if onBelt then
			toolText = "✓  " .. (if td then td.name else tid) .. "  (on belt)"
		elseif owned then
			toolText = "◫  " .. (if td then td.name else tid) .. "  (on pegboard — swap in at the Starter House)"
		else
			toolText = "✕  Missing · " .. (if td then td.name else tid) .. "  — buy on Tools tab"
		end
		detailLabel(
			card,
			order,
			toolText,
			11,
			Enum.Font.GothamBold,
			if onBelt then ACCENT_GREEN else ACCENT_AMBER
		)
		order += 1
	end

	-- Action area
	if status.done then
		detailLabel(card, order, "Completed ✓  — thanks for sorting this one.", 12, Enum.Font.GothamBold, ACCENT_GREEN)
	elseif not status.unlocked then
		detailLabel(card, order, "Locked — finish the previous callout to unlock this job.", 12, Enum.Font.GothamBold, TEXT_MUTED)
	elseif not status.applied then
		local apply = Instance.new("TextButton")
		apply.Name = "ApplyForJob"
		apply.LayoutOrder = order
		apply.Size = UDim2.new(1, 0, 0, 38)
		apply.BackgroundColor3 = ACCENT_BLUE
		apply.BackgroundTransparency = 0.06
		apply.BorderSizePixel = 0
		-- MOD-23: Modal removed (hidden Modal buttons kept the mouse unlocked; ModalUnlocker handles it)
		apply.Font = Enum.Font.GothamBlack
		apply.TextSize = 13
		apply.TextColor3 = TEXT_MAIN
		apply.Text = "Apply for Job"
		apply.Parent = card
		corner(apply, 11)
		apply.MouseButton1Click:Connect(function()
			playUiTap("tap")
			AcceptJobEvent:FireServer(job.id)
		end)
	elseif not status.textArrived then
		local waiting = Instance.new("TextLabel")
		waiting.LayoutOrder = order
		waiting.Size = UDim2.new(1, 0, 0, 38)
		waiting.BackgroundColor3 = GLASS_BG
		waiting.BackgroundTransparency = 0.25
		waiting.Font = Enum.Font.GothamBold
		waiting.TextSize = 12
		waiting.TextColor3 = ACCENT_AMBER
		waiting.Text = "Applied ✓  ·  Waiting for " .. job.customer .. "'s text…"
		waiting.Parent = card
		corner(waiting, 11)
		stroke(waiting, 0.7, ACCENT_AMBER)
	else
		local track = makeTrackButton(job.id, order)
		track.Size = UDim2.new(1, 0, 0, 38)
		track.Parent = card
		detailLabel(card, order + 1, "Or tap the button inside " .. job.customer .. "'s text in Messages.", 12, Enum.Font.GothamMedium, TEXT_MUTED)
	end
end

renderContent = function()
	if renderLauncher then
		renderLauncher()
		return
	end
	cashBadge.Text = string.format("£%d", state.cash)
	updateUnreadBadge()
	renderCareerStrip()
	careerExtras.refresh(false)
	updateBeacons()

	for name, btn in pairs(tabButtons) do
		local selected = (name == activeTab)
		btn.BackgroundTransparency = if selected then 0.08 else 0.72
		btn.TextColor3 = if selected then TEXT_MAIN else TEXT_MUTED
	end

	clearContent()

	if activeTab == "Jobs" then
		local detailJob = if selectedJobId then TradeJobsCatalog.GetJob(selectedJobId) else nil
		if detailJob then
			renderJobDetail(detailJob)
		else
			selectedJobId = nil
			renderJobList()
		end
	elseif activeTab == "Tools" then
		for idx, tool in ipairs(TradeJobsCatalog.Tools) do
			local owned = state.ownedTools[tool.id] == true
			local canAfford = state.cash >= tool.price

			local card = Instance.new("Frame")
			card.LayoutOrder = idx
			card.Size = UDim2.new(1, -6, 0, 76)
			card.BackgroundColor3 = CARD_BG
			card.BackgroundTransparency = 0.16
			card.BorderSizePixel = 0
			card.Parent = contentScroll
			corner(card, 14)
			stroke(card, if owned then 0.45 else 0.84, if owned then ACCENT_GREEN else STROKE_COL)

			local title = Instance.new("TextLabel")
			title.BackgroundTransparency = 1
			title.Position = UDim2.fromOffset(14, 12)
			title.Size = UDim2.new(1, -135, 0, 20)
			title.Font = Enum.Font.GothamBold
			title.TextSize = 14
			title.TextColor3 = TEXT_MAIN
			title.TextXAlignment = Enum.TextXAlignment.Left
			title.Text = string.format("%s  %s", tool.icon, tool.name)
			title.Parent = card

			local desc = Instance.new("TextLabel")
			desc.BackgroundTransparency = 1
			desc.Position = UDim2.fromOffset(14, 34)
			desc.Size = UDim2.new(1, -135, 0, 32)
			desc.Font = Enum.Font.GothamMedium
			desc.TextSize = 11
			desc.TextColor3 = TEXT_MUTED
			desc.TextXAlignment = Enum.TextXAlignment.Left
			desc.TextYAlignment = Enum.TextYAlignment.Top
			desc.TextWrapped = true
			desc.Text = tool.description
			desc.Parent = card

			local buyBtn = Instance.new("TextButton")
			buyBtn.AnchorPoint = Vector2.new(1, 0.5)
			buyBtn.Position = UDim2.new(1, -14, 0.5, 0)
			buyBtn.Size = UDim2.fromOffset(108, 34)
			buyBtn.BorderSizePixel = 0
			buyBtn.Font = Enum.Font.GothamBold
			buyBtn.TextSize = 12
			buyBtn.Parent = card
			-- MOD-23: Modal removed (hidden Modal buttons kept the mouse unlocked; ModalUnlocker handles it)
			corner(buyBtn, 10)

			if owned then
				buyBtn.BackgroundColor3 = Color3.fromRGB(32, 54, 44)
				buyBtn.TextColor3 = ACCENT_GREEN
				buyBtn.Text = "Owned ✓"
			elseif canAfford then
				buyBtn.BackgroundColor3 = ACCENT_GREEN
				buyBtn.TextColor3 = Color3.fromRGB(16, 20, 28)
				buyBtn.Text = string.format("Buy · £%d", tool.price)
			else
				buyBtn.BackgroundColor3 = Color3.fromRGB(48, 52, 62)
				buyBtn.TextColor3 = TEXT_MUTED
				buyBtn.Text = string.format("£%d", tool.price)
			end

			buyBtn.MouseButton1Click:Connect(function()
				if owned then
					return
				end
				playUiTap("tap")
				BuyToolEvent:FireServer(tool.id)
			end)
		end
	elseif activeTab == "Messages" then
		for idx, msg in ipairs(state.messages) do
			local card = Instance.new("Frame")
			card.LayoutOrder = idx
			card.Size = UDim2.new(1, -6, 0, 106)
			card.AutomaticSize = Enum.AutomaticSize.Y
			card.BackgroundColor3 = CARD_BG
			card.BackgroundTransparency = 0.16
			card.BorderSizePixel = 0
			card.Parent = contentScroll
			corner(card, 14)
			stroke(card, 0.82, if msg.unread then ACCENT_AMBER else STROKE_COL)

			local pad = Instance.new("UIPadding")
			pad.PaddingTop = UDim.new(0, 10)
			pad.PaddingBottom = UDim.new(0, 12)
			pad.PaddingLeft = UDim.new(0, 14)
			pad.PaddingRight = UDim.new(0, 14)
			pad.Parent = card

			local msgLayout = Instance.new("UIListLayout")
			msgLayout.SortOrder = Enum.SortOrder.LayoutOrder
			msgLayout.Padding = UDim.new(0, 2)
			msgLayout.Parent = card

			local msgHeader = Instance.new("Frame")
			msgHeader.Name = "Header"
			msgHeader.BackgroundTransparency = 1
			msgHeader.Size = UDim2.new(1, 0, 0, 18)
			msgHeader.LayoutOrder = 0
			msgHeader.Parent = card

			local sender = Instance.new("TextLabel")
			sender.BackgroundTransparency = 1
			sender.Size = UDim2.new(0.75, 0, 0, 18)
			sender.Font = Enum.Font.GothamBold
			sender.TextSize = 12
			sender.TextColor3 = ACCENT_AMBER
			sender.TextXAlignment = Enum.TextXAlignment.Left
			sender.Text = msg.sender
			sender.LayoutOrder = 0
			sender.Parent = msgHeader

			local timeLbl = Instance.new("TextLabel")
			timeLbl.AnchorPoint = Vector2.new(1, 0)
			timeLbl.Position = UDim2.fromScale(1, 0)
			timeLbl.Size = UDim2.fromOffset(60, 18)
			timeLbl.BackgroundTransparency = 1
			timeLbl.Font = Enum.Font.GothamMedium
			timeLbl.TextSize = 11
			timeLbl.TextColor3 = TEXT_MUTED
			timeLbl.TextXAlignment = Enum.TextXAlignment.Right
			timeLbl.Text = msg.time
			timeLbl.Parent = msgHeader

			local body = Instance.new("TextLabel")
			body.BackgroundTransparency = 1
			body.Size = UDim2.new(1, 0, 0, 0)
			body.LayoutOrder = 1
			body.AutomaticSize = Enum.AutomaticSize.Y
			body.Font = Enum.Font.GothamMedium
			body.TextSize = 12
			body.TextColor3 = TEXT_MAIN
			body.TextXAlignment = Enum.TextXAlignment.Left
			body.TextYAlignment = Enum.TextYAlignment.Top
			body.TextWrapped = true
			body.Text = msg.body
			body.Parent = card

			-- Customer location text: offer "See & Mark on Map" once it has arrived
			local msgJobId = msg.jobId
			if type(msgJobId) == "string" and state.textDeliveredJobs[msgJobId] == true and state.activeJobId == msgJobId then
				local spacer = Instance.new("Frame")
				spacer.BackgroundTransparency = 1
				spacer.Size = UDim2.new(1, 0, 0, 6)
				spacer.LayoutOrder = 2
				spacer.Parent = card

				local trackBtn = makeTrackButton(msgJobId, 3)
				trackBtn.Size = UDim2.new(1, 0, 0, 32)
				trackBtn.Parent = card
			end
		end
	end
end

--------------------------------------------------------------------------------
-- Mini-Repair Modal Logic
--------------------------------------------------------------------------------
local function renderRepairStep()
	local job = currentRepairJob
	if not job then
		return
	end
	local step = job.steps[currentRepairStep]
	if not step then
		return
	end
	rmJobName.Text = string.format("%s (£%d)", job.title, job.payout)
	rmStepTitle.Text = step.title
	rmStepDetail.Text = step.detail
	rmActionBtn.Text = step.actionLabel
	rmStepHint.Text = string.format("Step %d of %d", currentRepairStep, #job.steps)
	rmProgFill.Size = UDim2.fromScale((currentRepairStep - 1) / #job.steps, 1)
end

local function openRepairModal(jobId: string)
	local job = TradeJobsCatalog.GetJob(jobId)
	if not job then
		return
	end
	if phoneOpen then
		phoneOpen = false
		setOverlayVisible(false)
		player:SetAttribute("PhoneOpen", false)
	end
	currentRepairJob = job
	currentRepairStep = 1
	repairModalOpen = true
	repairModal.Visible = true
	local rmScale = ensureScale(repairModal)
	rmScale.Scale = 0.86
	playTween(rmScale, "repair", TweenInfo.new(0.28, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 })
	renderRepairStep()
	refreshOverlayCursor()
end

local function closeRepairModal()
	repairModalOpen = false
	repairModal.Visible = false
	currentRepairJob = nil
	refreshOverlayCursor()
end

rmClose.MouseButton1Click:Connect(closeRepairModal)

rmActionBtn.MouseButton1Click:Connect(function()
	local job = currentRepairJob
	if not job then
		return
	end
	local step = job.steps[currentRepairStep]
	if step then
		local sfx = (AudioManifest.Electrical :: { [string]: AudioManifest.AudioEntry })[step.sfxKey]
		AudioManifest.Play2D(sfx)
	end

	if currentRepairStep < #job.steps then
		currentRepairStep += 1
		renderRepairStep()
	else
		rmProgFill.Size = UDim2.fromScale(1, 1)
		local completedId = job.id
		closeRepairModal()
		CompleteJobEvent:FireServer(completedId)
	end
end)

--------------------------------------------------------------------------------
-- MOD-17 Cursor Unlock: Phone [P] overlay + 3-step Mini-Repair Modal
--------------------------------------------------------------------------------
local cursorGuardActive = false
local savedMouseBehavior: Enum.MouseBehavior? = nil
local savedMouseIconEnabled: boolean? = nil

function refreshOverlayCursor()
	local want = phoneOpen or repairModalOpen
	modalUnlocker.Visible = want
	modalUnlocker.Modal = want -- released immediately on close (not after the close tween)
	player:SetAttribute("RepairModalOpen", repairModalOpen)
	player:SetAttribute("TradesPhoneOpen", phoneOpen) -- HUD-FIX alias
	player:SetAttribute("TradesRepairModalOpen", repairModalOpen)
	-- CameraController checks UIOverlayOpen every frame and leaves the cursor free while true.
	local mapOpen = player:GetAttribute("MapOpen") == true
	player:SetAttribute("UIOverlayOpen", want or mapOpen)
	if want then
		if not cursorGuardActive then
			cursorGuardActive = true
			savedMouseBehavior = UserInputService.MouseBehavior
			savedMouseIconEnabled = UserInputService.MouseIconEnabled
		end
		UserInputService.MouseIconEnabled = true
		UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	elseif cursorGuardActive then
		cursorGuardActive = false
		-- Restore the previous mouse state; the camera controller re-applies its own rule next frame.
		if not mapOpen and savedMouseBehavior ~= nil then
			UserInputService.MouseBehavior = savedMouseBehavior :: Enum.MouseBehavior
			UserInputService.MouseIconEnabled = savedMouseIconEnabled == true
		end
		savedMouseBehavior = nil
		savedMouseIconEnabled = nil
	end
end

RunService.RenderStepped:Connect(function()
	if phoneOpen or repairModalOpen then
		if not modalUnlocker.Visible then
			modalUnlocker.Visible = true
		end
		if not modalUnlocker.Modal then
			modalUnlocker.Modal = true
		end
		if UserInputService.MouseBehavior ~= Enum.MouseBehavior.Default then
			UserInputService.MouseBehavior = Enum.MouseBehavior.Default
		end
		if not UserInputService.MouseIconEnabled then
			UserInputService.MouseIconEnabled = true
		end
	end
end)

--------------------------------------------------------------------------------
-- Open / Close Phone & Mutual Exclusion with [M] Map
--------------------------------------------------------------------------------
local function refreshPillVisibility()
	-- MOD-28: also hidden until the intro has been seen (covers frames before IntroController sets the attribute)
	local introOpen = player:GetAttribute("TradesIntroOpen") ~= false or player:GetAttribute("TradesIntroSeen") ~= true
	local mapOpen = player:GetAttribute("MapOpen") == true
	local pegboardOpen = player:GetAttribute("PegboardOpen") == true -- UG-4: hide under the pegboard panel
	phonePill.Visible = (not introOpen) and (not mapOpen) and (not phoneOpen) and (not repairModalOpen) and (not pegboardOpen) -- HUD-FIX
	if (introOpen or mapOpen) and phoneOpen then
		phoneOpen = false
		setOverlayVisible(false)
		branchesExpanded = false
		branchDrawer.Visible = false
		player:SetAttribute("PhoneOpen", false)
	end
	refreshOverlayCursor()
end

local function setPhoneOpen(open: boolean)
	if (player:GetAttribute("TradesIntroOpen") ~= false or player:GetAttribute("TradesIntroSeen") ~= true) then
		return
	end
	if open and player:GetAttribute("MapOpen") == true then
		-- Ask MinimapController to close full map cleanly
		player:SetAttribute("RequestCloseMap", os.clock())
	end
	phoneOpen = open
	setOverlayVisible(open)
	refreshPillVisibility()
	branchesExpanded = false
	branchDrawer.Visible = false
	player:SetAttribute("PhoneOpen", open)
	refreshOverlayCursor()
	playUiTap(if open then "open" else "back")
	if open then
		-- LAUNCHER: Phone [P] always opens on the Home launcher (toast tap -> Messages)
		switchView(if openPhoneToMessages then "Messages" else "Home", false)
		openPhoneToMessages = false
	end
end

phonePill.MouseButton1Click:Connect(function()
	setPhoneOpen(not phoneOpen)
end)

closeBtn.MouseButton1Click:Connect(function()
	setPhoneOpen(false)
end)

branchToggleBtn.MouseButton1Click:Connect(function()
	playUiTap("tap")
	branchesExpanded = not branchesExpanded
	branchDrawer.Visible = branchesExpanded
end)

jobsTabBtn.MouseButton1Click:Connect(function()
	activeTab = "Jobs"
	selectedJobId = nil
	playUiTap("tap")
	renderContent()
end)

toolsTabBtn.MouseButton1Click:Connect(function()
	activeTab = "Tools"
	playUiTap("tap")
	renderContent()
end)

msgsTabBtn.MouseButton1Click:Connect(function()
	activeTab = "Messages"
	playUiTap("tap")
	SyncPlayerStateEvent:FireServer("MarkMessagesRead")
	for _, m in ipairs(state.messages) do
		m.unread = false
	end
	renderContent()
end)

UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
	if gameProcessed then
		return
	end
	if input.KeyCode == Enum.KeyCode.P then
		setPhoneOpen(not phoneOpen)
	elseif input.KeyCode == Enum.KeyCode.Escape then
		if repairModalOpen then
			closeRepairModal()
		elseif phoneOpen then
			setPhoneOpen(false)
		end
	end
end)

player:GetAttributeChangedSignal("TradesIntroOpen"):Connect(refreshPillVisibility)
player:GetAttributeChangedSignal("TradesIntroSeen"):Connect(refreshPillVisibility) -- MOD-28
player:GetAttributeChangedSignal("MapOpen"):Connect(refreshPillVisibility)
player:GetAttributeChangedSignal("RepairModalOpen"):Connect(refreshPillVisibility)
player:GetAttributeChangedSignal("PegboardOpen"):Connect(refreshPillVisibility) -- UG-4
refreshPillVisibility()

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
	pillSlotTween = TweenService:Create(phonePill, PILL_SLOT_TWEEN, { Position = UDim2.new(1, -122, 1, y) })
	;(pillSlotTween :: Tween):Play()
end

for _, attr in ipairs({ "TradesDriving", "TradesDamagePillVisible", "TradesIntroOpen", "MapOpen", "PhoneOpen", "RepairModalOpen" }) do
	player:GetAttributeChangedSignal(attr):Connect(refreshPillSlot)
end
refreshPillSlot()


--------------------------------------------------------------------------------
-- LAUNCHER: iOS Dark Frosted / Liquid-Glass Phone [P] App Launcher
--   Home launcher (Jobs · Messages · Tools · Career) <-> app views, responsive UIScale,
--   springy bubble TweenService animations (open/close, hover/press, app transitions).
--------------------------------------------------------------------------------
local PHONE_W = 392
local PHONE_H = 620

type PhoneView = "Home" | "Jobs" | "Messages" | "Tools" | "Career" | "Settings"
local currentView: PhoneView = "Home"
local jobFilter = "All"

function ensureScale(obj: GuiObject): UIScale
	local s = obj:FindFirstChildOfClass("UIScale")
	if not s then
		s = Instance.new("UIScale")
		s.Parent = obj
	end
	return s
end

-- Cancelable tween registry: one active tween per (object, channel)
local activeTweens: { [Instance]: { [string]: Tween } } = setmetatable({}, { __mode = "k" }) :: any
function playTween(obj: Instance, channel: string, info: TweenInfo, goal: { [string]: any }): Tween
	local bag = activeTweens[obj]
	if not bag then
		bag = {}
		activeTweens[obj] = bag
	end
	local prev = bag[channel]
	if prev then
		prev:Cancel()
	end
	local tw = TweenService:Create(obj, info, goal)
	bag[channel] = tw
	tw:Play()
	return tw
end

local BUBBLE_BACK = TweenInfo.new(0.18, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local function addBubble(btn: GuiButton, hoverScale: number?)
	if btn:GetAttribute("BubbleFX") then
		return
	end
	btn:SetAttribute("BubbleFX", true)
	local s = ensureScale(btn)
	local hover = hoverScale or 1.06
	local pressed = false
	local hovering = false
	local function settle()
		playTween(s, "bubble", BUBBLE_BACK, { Scale = if hovering then hover else 1 })
	end
	btn.MouseEnter:Connect(function()
		hovering = true
		if not pressed then
			settle()
		end
	end)
	btn.MouseLeave:Connect(function()
		hovering = false
		pressed = false
		settle()
	end)
	btn.MouseButton1Down:Connect(function()
		pressed = true
		playTween(s, "bubble", TweenInfo.new(0.08, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Scale = 0.94 })
	end)
	btn.MouseButton1Up:Connect(function()
		pressed = false
		settle()
	end)
end

-- Restyle shell: liquid glass
overlay.Size = UDim2.fromOffset(PHONE_W, PHONE_H)
overlay.BackgroundColor3 = Color3.fromRGB(14, 18, 26)
overlay.BackgroundTransparency = 0.16
overlay.ClipsDescendants = true
local overlayCorner = overlay:FindFirstChildOfClass("UICorner")
if overlayCorner then
	overlayCorner.CornerRadius = UDim.new(0, 28)
end
local overlayStroke = overlay:FindFirstChildOfClass("UIStroke")
if overlayStroke then
	overlayStroke.Color = Color3.fromRGB(200, 220, 255)
	overlayStroke.Transparency = 0.78
end
local sheen = Instance.new("UIGradient")
sheen.Rotation = 90
sheen.Color = ColorSequence.new(Color3.fromRGB(255, 255, 255), Color3.fromRGB(190, 200, 220))
sheen.Transparency = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 0),
	NumberSequenceKeypoint.new(0.18, 0.25),
	NumberSequenceKeypoint.new(1, 0.3),
})
sheen.Parent = overlay

local phoneScale = ensureScale(overlay)
local phoneTargetScale = 1

-- Subtle backdrop scrim behind the phone
local backdrop = Instance.new("Frame")
backdrop.Name = "PhoneBackdrop"
backdrop.Size = UDim2.fromScale(1, 1)
backdrop.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
backdrop.BackgroundTransparency = 1
backdrop.BorderSizePixel = 0
backdrop.ZIndex = 0
backdrop.Visible = false
backdrop.Parent = gui
overlay.ZIndex = 1

-- Hide legacy tabbed chrome (kept alive so existing references stay valid)
header.Visible = false
tabBar.Visible = false

local function mkLabel(parent: Instance, text: string, size: number, font: Enum.Font, col: Color3): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Font = font
	l.TextSize = size
	l.TextColor3 = col
	l.Text = text
	return l
end

-- Top status bar
local statusBar = Instance.new("Frame")
statusBar.Name = "StatusBar"
statusBar.Position = UDim2.fromOffset(0, 0)
statusBar.Size = UDim2.new(1, 0, 0, 50)
statusBar.BackgroundTransparency = 1
statusBar.Parent = overlay

local osLabel = mkLabel(statusBar, "Trades OS", 13, Enum.Font.GothamBold, TEXT_MAIN)
osLabel.Position = UDim2.fromOffset(22, 16)
osLabel.Size = UDim2.fromOffset(110, 20)
osLabel.TextXAlignment = Enum.TextXAlignment.Left
osLabel.Parent = statusBar

local phoneCash = mkLabel(statusBar, "£650", 12, Enum.Font.GothamBlack, ACCENT_GREEN)
phoneCash.Name = "CashPill"
phoneCash.AnchorPoint = Vector2.new(1, 0)
phoneCash.Position = UDim2.new(1, -96, 0, 14)
phoneCash.Size = UDim2.fromOffset(84, 24)
phoneCash.BackgroundTransparency = 0.25
phoneCash.BackgroundColor3 = Color3.fromRGB(20, 40, 32)
phoneCash.Parent = statusBar
corner(phoneCash, 12)
stroke(phoneCash, 0.7, ACCENT_GREEN)

-- Top-right hint instead of an X button: [P] toggles the Phone, the home bar closes it too.
local phoneCloseHint = mkLabel(statusBar, "P to close", 11, Enum.Font.GothamMedium, TEXT_MUTED)
phoneCloseHint.Name = "CloseHint"
phoneCloseHint.AnchorPoint = Vector2.new(1, 0)
phoneCloseHint.Position = UDim2.new(1, -18, 0, 14)
phoneCloseHint.Size = UDim2.fromOffset(70, 24)
phoneCloseHint.TextXAlignment = Enum.TextXAlignment.Right
phoneCloseHint.Parent = statusBar

-- Home screen
local homeScreen = Instance.new("Frame")
homeScreen.Name = "HomeScreen"
homeScreen.Position = UDim2.fromOffset(0, 50)
homeScreen.Size = UDim2.new(1, 0, 1, -86)
homeScreen.BackgroundTransparency = 1
homeScreen.Parent = overlay
local homeScale = ensureScale(homeScreen)

--------------------------------------------------------------------------------
-- LEVEL / TRADE RANK / XP hero card (Phone Home Screen). Bound to the real
-- server progression fields synced by TradeBoardService: state.level, state.rank,
-- state.xp, state.xpToNext. Updated from renderHome() via refreshHomeXp().
--------------------------------------------------------------------------------
local homeXpCard = Instance.new("Frame")
homeXpCard.Name = "HomeLevelCard"
homeXpCard.Position = UDim2.fromOffset(18, 34)
homeXpCard.Size = UDim2.new(1, -36, 0, 62)
homeXpCard.BackgroundColor3 = Color3.fromRGB(28, 34, 52)
homeXpCard.BackgroundTransparency = 0.14
homeXpCard.BorderSizePixel = 0
homeXpCard.Parent = homeScreen
corner(homeXpCard, 18)
stroke(homeXpCard, 0.62, ACCENT_AMBER)
local homeXpGradient = Instance.new("UIGradient")
homeXpGradient.Color = ColorSequence.new(Color3.fromRGB(255, 255, 255), Color3.fromRGB(190, 200, 230))
homeXpGradient.Rotation = 20
homeXpGradient.Parent = homeXpCard

local homeLevelBadge = mkLabel(homeXpCard, "1", 20, Enum.Font.GothamBlack, Color3.fromRGB(20, 18, 12))
homeLevelBadge.Name = "LevelBadge"
homeLevelBadge.Position = UDim2.fromOffset(12, 11)
homeLevelBadge.Size = UDim2.fromOffset(40, 40)
homeLevelBadge.BackgroundColor3 = ACCENT_AMBER
homeLevelBadge.BackgroundTransparency = 0.04
homeLevelBadge.Parent = homeXpCard
corner(homeLevelBadge, 12)

local homeRankLabel = mkLabel(homeXpCard, "Lv. 1 · Apprentice", 15, Enum.Font.GothamBlack, TEXT_MAIN)
homeRankLabel.Position = UDim2.fromOffset(62, 8)
homeRankLabel.Size = UDim2.new(1, -160, 0, 20)
homeRankLabel.TextXAlignment = Enum.TextXAlignment.Left
homeRankLabel.TextTruncate = Enum.TextTruncate.AtEnd
homeRankLabel.Parent = homeXpCard

local homeXpNums = mkLabel(homeXpCard, "0 / 100 XP", 11, Enum.Font.GothamBold, ACCENT_AMBER)
homeXpNums.AnchorPoint = Vector2.new(1, 0)
homeXpNums.Position = UDim2.new(1, -14, 0, 10)
homeXpNums.Size = UDim2.fromOffset(96, 18)
homeXpNums.TextXAlignment = Enum.TextXAlignment.Right
homeXpNums.Parent = homeXpCard

local homeXpTrack = Instance.new("Frame")
homeXpTrack.Position = UDim2.fromOffset(62, 36)
homeXpTrack.Size = UDim2.new(1, -76, 0, 10)
homeXpTrack.BackgroundColor3 = Color3.fromRGB(12, 14, 20)
homeXpTrack.BackgroundTransparency = 0.2
homeXpTrack.BorderSizePixel = 0
homeXpTrack.Parent = homeXpCard
corner(homeXpTrack, 5)
local homeXpFill = Instance.new("Frame")
homeXpFill.Size = UDim2.fromScale(0, 1)
homeXpFill.BackgroundColor3 = ACCENT_AMBER
homeXpFill.BorderSizePixel = 0
homeXpFill.Parent = homeXpTrack
corner(homeXpFill, 5)
local homeXpFillGradient = Instance.new("UIGradient")
homeXpFillGradient.Color = ColorSequence.new(ACCENT_AMBER, Color3.fromRGB(255, 222, 130))
homeXpFillGradient.Parent = homeXpFill

local function refreshHomeXp()
	local need = math.max(1, state.xpToNext)
	homeLevelBadge.Text = tostring(state.level)
	homeRankLabel.Text = string.format("Lv. %d · %s", state.level, state.rank)
	homeXpNums.Text = string.format("%d / %d XP", state.xp, need)
	homeXpFill.Size = UDim2.fromScale(math.clamp(state.xp / need, 0, 1), 1)
end

local greet = mkLabel(homeScreen, "TradeBoard", 22, Enum.Font.GothamBlack, TEXT_MAIN)
greet.Position = UDim2.fromOffset(22, 4)
greet.Size = UDim2.new(1, -44, 0, 28)
greet.TextXAlignment = Enum.TextXAlignment.Left
greet.Parent = homeScreen

local widget = Instance.new("TextButton")
widget.Name = "SummaryWidget"
widget.Position = UDim2.fromOffset(18, 104)
widget.Size = UDim2.new(1, -36, 0, 80)
widget.BackgroundColor3 = CARD_BG
widget.BackgroundTransparency = 0.22
widget.BorderSizePixel = 0
widget.Text = ""
widget.AutoButtonColor = false
-- MOD-23: Modal removed (hidden Modal buttons kept the mouse unlocked; ModalUnlocker handles it)
widget.Parent = homeScreen
corner(widget, 20)
stroke(widget, 0.8)
addBubble(widget, 1.02)

local widgetEyebrow = mkLabel(widget, "ACTIVE JOB", 12, Enum.Font.GothamBold, ACCENT_AMBER) -- UG-4: was 10
widgetEyebrow.Position = UDim2.fromOffset(16, 10)
widgetEyebrow.Size = UDim2.new(1, -32, 0, 16)
widgetEyebrow.TextXAlignment = Enum.TextXAlignment.Left
widgetEyebrow.Parent = widget

local widgetTitle = mkLabel(widget, "", 14, Enum.Font.GothamBold, TEXT_MAIN)
widgetTitle.Position = UDim2.fromOffset(16, 26)
widgetTitle.Size = UDim2.new(1, -32, 0, 20)
widgetTitle.TextXAlignment = Enum.TextXAlignment.Left
widgetTitle.TextTruncate = Enum.TextTruncate.AtEnd
widgetTitle.Parent = widget

local widgetSub = mkLabel(widget, "", 11, Enum.Font.GothamMedium, TEXT_MUTED)
widgetSub.Position = UDim2.fromOffset(16, 48)
widgetSub.Size = UDim2.new(1, -32, 0, 36)
widgetSub.TextXAlignment = Enum.TextXAlignment.Left
widgetSub.TextYAlignment = Enum.TextYAlignment.Top
widgetSub.TextWrapped = true
widgetSub.Parent = widget

local appGrid = Instance.new("Frame")
appGrid.Name = "AppGrid"
appGrid.Position = UDim2.fromOffset(18, 196)
appGrid.Size = UDim2.new(1, -36, 0, 232)
appGrid.BackgroundTransparency = 1
appGrid.Parent = homeScreen
local gridLayout = Instance.new("UIGridLayout")
gridLayout.CellSize = UDim2.fromOffset(104, 110) -- UG-4: wider cells fit 12px tile subtitles ("Firm founder") -- SETTINGS: 2 rows of 5 tiles (3 + 2)
gridLayout.CellPadding = UDim2.fromOffset(10, 10)
gridLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
gridLayout.SortOrder = Enum.SortOrder.LayoutOrder
gridLayout.Parent = appGrid

type AppTile = { button: TextButton, badge: TextLabel, sub: TextLabel }
local appTiles: { [string]: AppTile } = {}

local function makeAppTile(view: PhoneView, label: string, glyph: string, top: Color3, bottom: Color3, order: number): AppTile
	local cell = Instance.new("Frame")
	cell.Name = "App_" .. view
	cell.BackgroundTransparency = 1
	cell.LayoutOrder = order
	cell.Parent = appGrid

	local btn = Instance.new("TextButton")
	btn.Name = "Icon"
	btn.AnchorPoint = Vector2.new(0.5, 0)
	btn.Position = UDim2.new(0.5, 0, 0, 4)
	btn.Size = UDim2.fromOffset(68, 68)
	btn.BackgroundColor3 = top
	btn.BackgroundTransparency = 0.08
	btn.BorderSizePixel = 0
	btn.Text = ""
	-- MOD-23: Modal removed (hidden Modal buttons kept the mouse unlocked; ModalUnlocker handles it)
	btn.Parent = cell
	corner(btn, 18)
	stroke(btn, 0.62, Color3.fromRGB(255, 255, 255))
	local g = Instance.new("UIGradient")
	g.Rotation = 90
	g.Color = ColorSequence.new(top, bottom)
	g.Parent = btn
	addBubble(btn)

	local gl = mkLabel(btn, glyph, 22, Enum.Font.GothamBlack, Color3.fromRGB(255, 255, 255))
	gl.Size = UDim2.fromScale(1, 1)
	gl.Parent = btn

	local badge = mkLabel(btn, "", 11, Enum.Font.GothamBlack, Color3.fromRGB(255, 255, 255))
	badge.Name = "Badge"
	badge.AnchorPoint = Vector2.new(0.5, 0.5)
	badge.Position = UDim2.new(1, -2, 0, 2)
	badge.Size = UDim2.fromOffset(22, 22)
	badge.BackgroundColor3 = Color3.fromRGB(245, 70, 70)
	badge.BackgroundTransparency = 0
	badge.Visible = false
	badge.ZIndex = 3
	badge.Parent = btn
	corner(badge, 11)
	stroke(badge, 0.4, Color3.fromRGB(255, 255, 255))

	local name = mkLabel(cell, label, 12, Enum.Font.GothamMedium, TEXT_MAIN)
	name.Position = UDim2.fromOffset(0, 76)
	name.Size = UDim2.new(1, 0, 0, 16)
	name.Parent = cell

	local sub = mkLabel(cell, "", 12, Enum.Font.GothamMedium, TEXT_MUTED) -- UG-4: was 10
	sub.Position = UDim2.fromOffset(0, 92)
	sub.Size = UDim2.new(1, 0, 0, 16)
	sub.TextTruncate = Enum.TextTruncate.AtEnd
	sub.Parent = cell

	local tile = { button = btn, badge = badge, sub = sub }
	appTiles[view] = tile
	return tile
end

makeAppTile("Jobs", "Jobs", "JB", Color3.fromRGB(78, 156, 246), Color3.fromRGB(36, 92, 196), 1)
makeAppTile("Messages", "Messages", "MSG", Color3.fromRGB(86, 214, 122), Color3.fromRGB(30, 150, 78), 2)
makeAppTile("Tools", "Tools", "TL", Color3.fromRGB(245, 184, 46), Color3.fromRGB(120, 118, 130), 3)
makeAppTile("Career", "Career", "CV", Color3.fromRGB(128, 112, 240), Color3.fromRGB(36, 150, 128), 4)
makeAppTile("Settings", "Settings", "SET", Color3.fromRGB(142, 150, 164), Color3.fromRGB(62, 68, 80), 5)
gridLayout.FillDirectionMaxCells = 3 -- 3 tiles on row 1, 2 centred on row 2

-- App view (header + content)
local appScreen = Instance.new("Frame")
appScreen.Name = "AppScreen"
appScreen.Position = UDim2.fromOffset(0, 50)
appScreen.Size = UDim2.new(1, 0, 1, -86)
appScreen.BackgroundTransparency = 1
appScreen.Visible = false
appScreen.Parent = overlay
local appScale = ensureScale(appScreen)

local appHeader = Instance.new("Frame")
appHeader.Name = "AppHeader"
appHeader.Size = UDim2.new(1, 0, 0, 40)
appHeader.BackgroundTransparency = 1
appHeader.Parent = appScreen

local homeBack = Instance.new("TextButton")
homeBack.Name = "BackHome"
homeBack.Position = UDim2.fromOffset(14, 6)
homeBack.Size = UDim2.fromOffset(84, 28)
homeBack.BackgroundColor3 = CARD_BG
homeBack.BackgroundTransparency = 0.3
homeBack.BorderSizePixel = 0
homeBack.Font = Enum.Font.GothamBold
homeBack.TextSize = 12
homeBack.TextColor3 = ACCENT_BLUE
homeBack.Text = "‹ Home"
-- MOD-23: Modal removed (hidden Modal buttons kept the mouse unlocked; ModalUnlocker handles it)
homeBack.Parent = appHeader
corner(homeBack, 14)
stroke(homeBack, 0.82)
addBubble(homeBack)

local appTitle = mkLabel(appHeader, "Jobs", 17, Enum.Font.GothamBlack, TEXT_MAIN)
appTitle.AnchorPoint = Vector2.new(1, 0)
appTitle.Position = UDim2.new(1, -20, 0, 6)
appTitle.Size = UDim2.fromOffset(200, 28)
appTitle.TextXAlignment = Enum.TextXAlignment.Right
appTitle.Parent = appHeader

contentScroll.Parent = appScreen
contentScroll.Position = UDim2.fromOffset(16, 44)
-- EMPTY-APP FIX: explicit pixel height (appScreen is PHONE_H-86 tall; header takes 44)
-- instead of Scale-Y, and a manual CanvasSize driven by the UIListLayout below.
contentScroll.Size = UDim2.new(1, -32, 0, PHONE_H - 86 - 50)
contentScroll.AutomaticCanvasSize = Enum.AutomaticSize.None
contentScroll.ScrollingDirection = Enum.ScrollingDirection.Y
contentScroll.ZIndex = 2
local function refreshContentCanvas()
	contentScroll.CanvasSize = UDim2.fromOffset(0, contentList.AbsoluteContentSize.Y + 8)
end
contentList:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(refreshContentCanvas)

-- Career app hosts the existing career strip + branch drawer
careerStrip.Parent = appScreen
careerStrip.Position = UDim2.fromOffset(16, 122)
careerStrip.Size = UDim2.new(1, -32, 0, 64)
branchDrawer.Parent = appScreen
branchDrawer.Position = UDim2.fromOffset(16, 192)
branchDrawer.Size = UDim2.new(1, -32, 0, 178) -- UG-5: 2 rows of 72px cells + 24px qualifying line
qualLabel.Parent = appScreen
qualLabel.Position = UDim2.fromOffset(26, 198)
qualLabel.Size = UDim2.new(1, -52, 0, 20)
branchDrawer.Visible = false
careerStrip.Visible = false

-- Career app extras: XP/Rank progress, Roadside Recovery, and Live Global Leaderboard
-- Wrapped in do..end so PhoneController stays well below Luau's local register limit.
local careerExtras: { setVisible: (boolean) -> (), refresh: (boolean?) -> () }
do
	local extraScroll = Instance.new("ScrollingFrame")
	extraScroll.Name = "CareerExtraScroll"
	extraScroll.Position = UDim2.fromOffset(16, 372) -- UG-5: below taller drawer (192..370)
	extraScroll.Size = UDim2.new(1, -32, 1, -378)
	extraScroll.BackgroundTransparency = 1
	extraScroll.BorderSizePixel = 0
	extraScroll.ScrollBarThickness = 3
	extraScroll.ScrollBarImageColor3 = Color3.fromRGB(255, 255, 255)
	extraScroll.ScrollBarImageTransparency = 0.65
	extraScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	extraScroll.CanvasSize = UDim2.fromOffset(0, 0)
	extraScroll.Visible = false
	extraScroll.Parent = appScreen

	local extraList = Instance.new("UIListLayout")
	extraList.Padding = UDim.new(0, 10)
	extraList.SortOrder = Enum.SortOrder.LayoutOrder
	extraList.Parent = extraScroll

	-- 1) Level, UK Trade Rank & XP Progress Card
	local xpCard = Instance.new("Frame")
	xpCard.Name = "XPRankCard"
	xpCard.LayoutOrder = 1
	xpCard.Size = UDim2.new(1, -6, 0, 66)
	xpCard.BackgroundColor3 = CARD_BG
	xpCard.BackgroundTransparency = 0.16
	xpCard.BorderSizePixel = 0
	xpCard.Parent = extraScroll
	corner(xpCard, 14)
	stroke(xpCard, 0.82)

	local rankTitleLbl = Instance.new("TextLabel")
	rankTitleLbl.BackgroundTransparency = 1
	rankTitleLbl.Position = UDim2.fromOffset(12, 10)
	rankTitleLbl.Size = UDim2.new(0.64, -12, 0, 20)
	rankTitleLbl.Font = Enum.Font.GothamBlack
	rankTitleLbl.TextSize = 13
	rankTitleLbl.TextColor3 = TEXT_MAIN
	rankTitleLbl.TextXAlignment = Enum.TextXAlignment.Left
	rankTitleLbl.TextTruncate = Enum.TextTruncate.AtEnd
	rankTitleLbl.Text = "Lv. 1 · Apprentice"
	rankTitleLbl.Parent = xpCard

	local xpNumsLbl = Instance.new("TextLabel")
	xpNumsLbl.BackgroundTransparency = 1
	xpNumsLbl.Position = UDim2.new(0.64, 0, 0, 11)
	xpNumsLbl.Size = UDim2.new(0.36, -12, 0, 18)
	xpNumsLbl.Font = Enum.Font.GothamBold
	xpNumsLbl.TextSize = 11
	xpNumsLbl.TextColor3 = ACCENT_AMBER
	xpNumsLbl.TextXAlignment = Enum.TextXAlignment.Right
	xpNumsLbl.Text = "0 / 100 XP"
	xpNumsLbl.Parent = xpCard

	local xpTrack = Instance.new("Frame")
	xpTrack.Position = UDim2.new(0, 12, 0, 40)
	xpTrack.Size = UDim2.new(1, -24, 0, 10)
	xpTrack.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	xpTrack.BackgroundTransparency = 0.88
	xpTrack.BorderSizePixel = 0
	xpTrack.Parent = xpCard
	corner(xpTrack, 5)

	local xpFill = Instance.new("Frame")
	xpFill.Size = UDim2.fromScale(0, 1)
	xpFill.BackgroundColor3 = ACCENT_AMBER
	xpFill.BorderSizePixel = 0
	xpFill.Parent = xpTrack
	corner(xpFill, 5)

	-- 2) Roadside Recovery Card (Reset Van to Road + Unstuck Me)
	local recCard = Instance.new("Frame")
	recCard.Name = "RoadsideRecoveryCard"
	recCard.LayoutOrder = 2
	recCard.Size = UDim2.new(1, -6, 0, 72)
	recCard.BackgroundColor3 = CARD_BG
	recCard.BackgroundTransparency = 0.16
	recCard.BorderSizePixel = 0
	recCard.Parent = extraScroll
	corner(recCard, 14)
	stroke(recCard, 0.82)

	local recHead = Instance.new("TextLabel")
	recHead.BackgroundTransparency = 1
	recHead.Position = UDim2.fromOffset(12, 8)
	recHead.Size = UDim2.new(1, -24, 0, 16)
	recHead.Font = Enum.Font.GothamBold
	recHead.TextSize = 12 -- UG-4: was 10
	recHead.TextColor3 = TEXT_MUTED
	recHead.TextXAlignment = Enum.TextXAlignment.Left
	recHead.Text = "ROADSIDE RECOVERY"
	recHead.Parent = recCard

	local resetVanBtn = Instance.new("TextButton")
	resetVanBtn.Name = "ResetVanBtn"
	resetVanBtn.Position = UDim2.fromOffset(12, 30)
	resetVanBtn.Size = UDim2.new(0.5, -16, 0, 32)
	resetVanBtn.BackgroundColor3 = ACCENT_AMBER
	resetVanBtn.BackgroundTransparency = 0.1
	resetVanBtn.BorderSizePixel = 0
	-- MOD-23: Modal removed (hidden Modal buttons kept the mouse unlocked; ModalUnlocker handles it)
	resetVanBtn.Font = Enum.Font.GothamBlack
	resetVanBtn.TextSize = 11
	resetVanBtn.TextColor3 = Color3.fromRGB(18, 20, 26)
	resetVanBtn.Text = "Reset Van to Road"
	resetVanBtn.Parent = recCard
	corner(resetVanBtn, 10)
	addBubble(resetVanBtn, 1.04)

	local unstuckBtn = Instance.new("TextButton")
	unstuckBtn.Name = "UnstuckMeBtn"
	unstuckBtn.Position = UDim2.new(0.5, 4, 0, 30)
	unstuckBtn.Size = UDim2.new(0.5, -16, 0, 32)
	unstuckBtn.BackgroundColor3 = ACCENT_BLUE
	unstuckBtn.BackgroundTransparency = 0.12
	unstuckBtn.BorderSizePixel = 0
	-- MOD-23: Modal removed (hidden Modal buttons kept the mouse unlocked; ModalUnlocker handles it)
	unstuckBtn.Font = Enum.Font.GothamBlack
	unstuckBtn.TextSize = 11
	unstuckBtn.TextColor3 = TEXT_MAIN
	unstuckBtn.Text = "Unstuck Me"
	unstuckBtn.Parent = recCard
	corner(unstuckBtn, 10)
	addBubble(unstuckBtn, 1.04)

	resetVanBtn.MouseButton1Click:Connect(function()
		playUiTap("tap")
		local ev = Remotes:FindFirstChild("RecoverVan")
		if ev and ev:IsA("RemoteEvent") then
			ev:FireServer()
			showToast("Roadside Recovery", "Resetting your Trade Van to the nearest road.", ACCENT_GREEN, 3.0)
		end
	end)

	unstuckBtn.MouseButton1Click:Connect(function()
		playUiTap("tap")
		local ev = Remotes:FindFirstChild("RecoverPlayer")
		if ev and ev:IsA("RemoteEvent") then
			ev:FireServer()
		end
	end)

	-- 3) Live Global Leaderboard Card
	local lbCard = Instance.new("Frame")
	lbCard.Name = "GlobalLeaderboardCard"
	lbCard.LayoutOrder = 3
	lbCard.Size = UDim2.new(1, -6, 0, 0)
	lbCard.AutomaticSize = Enum.AutomaticSize.Y
	lbCard.BackgroundColor3 = CARD_BG
	lbCard.BackgroundTransparency = 0.16
	lbCard.BorderSizePixel = 0
	lbCard.Parent = extraScroll
	corner(lbCard, 14)
	stroke(lbCard, 0.82)

	local lbPad = Instance.new("UIPadding")
	lbPad.PaddingTop = UDim.new(0, 10)
	lbPad.PaddingBottom = UDim.new(0, 10)
	lbPad.PaddingLeft = UDim.new(0, 12)
	lbPad.PaddingRight = UDim.new(0, 12)
	lbPad.Parent = lbCard

	local lbLayout = Instance.new("UIListLayout")
	lbLayout.Padding = UDim.new(0, 6)
	lbLayout.SortOrder = Enum.SortOrder.LayoutOrder
	lbLayout.Parent = lbCard

	local lbHeader = Instance.new("Frame")
	lbHeader.LayoutOrder = 0
	lbHeader.Size = UDim2.new(1, 0, 0, 22)
	lbHeader.BackgroundTransparency = 1
	lbHeader.Parent = lbCard

	local lbTitle = Instance.new("TextLabel")
	lbTitle.BackgroundTransparency = 1
	lbTitle.Size = UDim2.new(0.62, 0, 1, 0)
	lbTitle.Font = Enum.Font.GothamBlack
	lbTitle.TextSize = 11
	lbTitle.TextColor3 = TEXT_MAIN
	lbTitle.TextXAlignment = Enum.TextXAlignment.Left
	lbTitle.Text = "GLOBAL LEADERBOARD"
	lbTitle.Parent = lbHeader

	local lbModeBadge = Instance.new("TextLabel")
	lbModeBadge.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	lbModeBadge.BackgroundTransparency = 0.88
	lbModeBadge.Position = UDim2.new(0.62, 0, 0, 2)
	lbModeBadge.Size = UDim2.new(0.24, -4, 0, 18)
	lbModeBadge.Font = Enum.Font.GothamBold
	lbModeBadge.TextSize = 12 -- UG-4: was 9
	lbModeBadge.TextColor3 = ACCENT_AMBER
	lbModeBadge.Text = "LIVE"
	lbModeBadge.Parent = lbHeader
	corner(lbModeBadge, 6)

	local lbRefreshBtn = Instance.new("TextButton")
	lbRefreshBtn.Position = UDim2.new(0.86, 2, 0, 0)
	lbRefreshBtn.Size = UDim2.new(0.14, -2, 0, 22)
	lbRefreshBtn.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	lbRefreshBtn.BackgroundTransparency = 0.88
	lbRefreshBtn.BorderSizePixel = 0
	-- MOD-23: Modal removed (hidden Modal buttons kept the mouse unlocked; ModalUnlocker handles it)
	lbRefreshBtn.Font = Enum.Font.GothamBold
	lbRefreshBtn.TextSize = 12
	lbRefreshBtn.TextColor3 = TEXT_MAIN
	lbRefreshBtn.Text = "↻"
	lbRefreshBtn.Parent = lbHeader
	corner(lbRefreshBtn, 6)

	local lbRows = Instance.new("Frame")
	lbRows.Name = "Rows"
	lbRows.LayoutOrder = 1
	lbRows.Size = UDim2.new(1, 0, 0, 0)
	lbRows.AutomaticSize = Enum.AutomaticSize.Y
	lbRows.BackgroundTransparency = 1
	lbRows.Parent = lbCard

	local rowsLayout = Instance.new("UIListLayout")
	rowsLayout.Padding = UDim.new(0, 4)
	rowsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	rowsLayout.Parent = lbRows

	local lbFetching = false
	local function fetchLeaderboard()
		if lbFetching then
			return
		end
		lbFetching = true
		task.spawn(function()
			local tbRemotes = ReplicatedStorage:FindFirstChild("TradeBoardRemotes")
			local fn = if tbRemotes then tbRemotes:FindFirstChild("GetGlobalLeaderboard") else nil
			local ok, res = pcall(function()
				if fn and fn:IsA("RemoteFunction") then
					return fn:InvokeServer()
				end
				return nil
			end)
			lbFetching = false
			if not ok or type(res) ~= "table" then
				return
			end
			for _, child in ipairs(lbRows:GetChildren()) do
				if child:IsA("GuiObject") then
					child:Destroy()
				end
			end
			lbModeBadge.Text = if res.mode == "global" then "GLOBAL" else "LOBBY"
			local entries = res.byLevel
			if type(entries) ~= "table" or #entries == 0 then
				local empty = Instance.new("TextLabel")
				empty.Size = UDim2.new(1, 0, 0, 22)
				empty.BackgroundTransparency = 1
				empty.Font = Enum.Font.GothamMedium
				empty.TextSize = 11
				empty.TextColor3 = TEXT_MUTED
				empty.Text = "Complete jobs to climb the rankings."
				empty.Parent = lbRows
				return
			end
			local maxRows = math.min(#entries, 8)
			for i = 1, maxRows do
				local e = entries[i]
				local isMe = e.userId == player.UserId
				local row = Instance.new("Frame")
				row.LayoutOrder = i
				row.Size = UDim2.new(1, 0, 0, 26)
				row.BackgroundColor3 = if isMe then ACCENT_AMBER else Color3.fromRGB(255, 255, 255)
				row.BackgroundTransparency = if isMe then 0.82 else 0.93
				row.BorderSizePixel = 0
				row.Parent = lbRows
				corner(row, 8)

				local leftLbl = Instance.new("TextLabel")
				leftLbl.BackgroundTransparency = 1
				leftLbl.Position = UDim2.fromOffset(8, 0)
				leftLbl.Size = UDim2.new(0.72, -8, 1, 0)
				leftLbl.Font = if isMe then Enum.Font.GothamBlack else Enum.Font.GothamBold
				leftLbl.TextSize = 11
				leftLbl.TextColor3 = TEXT_MAIN
				leftLbl.TextXAlignment = Enum.TextXAlignment.Left
				leftLbl.TextTruncate = Enum.TextTruncate.AtEnd
				leftLbl.Text = string.format("#%d  %s · Lv.%d %s", i, tostring(e.name), tonumber(e.level) or 1, tostring(e.rank or "Apprentice"))
				leftLbl.Parent = row

				local rightLbl = Instance.new("TextLabel")
				rightLbl.BackgroundTransparency = 1
				rightLbl.Position = UDim2.new(0.72, 0, 0, 0)
				rightLbl.Size = UDim2.new(0.28, -8, 1, 0)
				rightLbl.Font = Enum.Font.GothamBold
				rightLbl.TextSize = 11
				rightLbl.TextColor3 = ACCENT_GREEN
				rightLbl.TextXAlignment = Enum.TextXAlignment.Right
				rightLbl.Text = string.format("£%d", tonumber(e.cash) or 0)
				rightLbl.Parent = row
			end
		end)
	end

	lbRefreshBtn.MouseButton1Click:Connect(function()
		playUiTap("tap")
		fetchLeaderboard()
	end)

	careerExtras = {
		setVisible = function(vis: boolean)
			extraScroll.Visible = vis
			local hero = appScreen:FindFirstChild("XPRankCard")
			if hero and hero:IsA("GuiObject") then
				hero.Visible = vis
			end
		end,
		refresh = function(alsoFetchLeaderboard: boolean?)
			local need = math.max(1, state.xpToNext)
			local frac = math.clamp(state.xp / need, 0, 1)
			rankTitleLbl.Text = string.format("Lv. %d · %s", state.level, state.rank)
			xpNumsLbl.Text = string.format("%d / %d XP", state.xp, need)
			xpFill.Size = UDim2.fromScale(frac, 1)
			if alsoFetchLeaderboard then
				fetchLeaderboard()
			end
		end,
	}
end

-- LEVEL-UP: promote the Career XP/Rank card to a hero card at the top of the Career app.
do
	local hero = appScreen:FindFirstChild("XPRankCard", true)
	if hero and hero:IsA("GuiObject") then
		hero.Parent = appScreen
		hero.LayoutOrder = 0
		hero.Position = UDim2.fromOffset(16, 44)
		hero.Size = UDim2.new(1, -32, 0, 70)
		hero.Visible = false
		local heroStroke = hero:FindFirstChildOfClass("UIStroke")
		if heroStroke then
			heroStroke.Color = ACCENT_AMBER
			heroStroke.Transparency = 0.62
		end
	end
end

-- Bottom home indicator
local homeIndicator = Instance.new("TextButton")
homeIndicator.Name = "HomeIndicator"
homeIndicator.AnchorPoint = Vector2.new(0.5, 1)
homeIndicator.Position = UDim2.new(0.5, 0, 1, -6)
homeIndicator.Size = UDim2.fromOffset(160, 26)
homeIndicator.BackgroundTransparency = 1
homeIndicator.Text = ""
-- MOD-23: Modal removed (hidden Modal buttons kept the mouse unlocked; ModalUnlocker handles it)
homeIndicator.Parent = overlay
local indicatorBar = Instance.new("Frame")
indicatorBar.AnchorPoint = Vector2.new(0.5, 0.5)
indicatorBar.Position = UDim2.fromScale(0.5, 0.5)
indicatorBar.Size = UDim2.fromOffset(120, 5)
indicatorBar.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
indicatorBar.BackgroundTransparency = 0.35
indicatorBar.BorderSizePixel = 0
indicatorBar.Parent = homeIndicator
corner(indicatorBar, 3)
addBubble(homeIndicator, 1.04)

-- Responsive scale
local function computePhoneScale()
	local cam = Workspace.CurrentCamera
	local vp = if cam then cam.ViewportSize else Vector2.new(1280, 720)
	phoneTargetScale = math.clamp(math.min(1, (vp.Y - 36) / PHONE_H, (vp.X - 36) / PHONE_W), 0.3, 1)
	if phoneOpen then
		phoneScale.Scale = phoneTargetScale
	end
end
computePhoneScale()
local function hookViewport()
	local cam = Workspace.CurrentCamera
	if cam then
		cam:GetPropertyChangedSignal("ViewportSize"):Connect(computePhoneScale)
	end
end
hookViewport()
Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
	hookViewport()
	computePhoneScale()
end)

local phoneAnimToken = 0
local function animatePhoneOpen()
	phoneAnimToken += 1
	computePhoneScale()
	overlay.Visible = true
	backdrop.Visible = true
	phoneScale.Scale = phoneTargetScale * 0.88
	playTween(phoneScale, "phone", TweenInfo.new(0.28, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = phoneTargetScale })
	playTween(backdrop, "fade", TweenInfo.new(0.24, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { BackgroundTransparency = 0.55 })
end

local function animatePhoneClose()
	phoneAnimToken += 1
	local token = phoneAnimToken
	playTween(backdrop, "fade", TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { BackgroundTransparency = 1 })
	local tw = playTween(phoneScale, "phone", TweenInfo.new(0.16, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), { Scale = phoneTargetScale * 0.86 })
	tw.Completed:Connect(function()
		if token == phoneAnimToken and not phoneOpen then
			overlay.Visible = false
			backdrop.Visible = false
		end
	end)
end

function setOverlayVisible(open: boolean)
	if open then
		animatePhoneOpen()
	elseif overlay.Visible then
		animatePhoneClose()
	end
end

-- App transitions: zoom + glide, cancels prior tweens
local function transitionIn(frame: GuiObject, scale: UIScale, fromX: number)
	frame.Visible = true
	scale.Scale = 0.93
	frame.Position = UDim2.new(0, fromX, 0, 58)
	local info = TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
	playTween(scale, "view", info, { Scale = 1 })
	playTween(frame, "view", TweenInfo.new(0.22, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), { Position = UDim2.fromOffset(0, 50) })
end


switchView = function(view: PhoneView, animate: boolean?)
	local wasHome = currentView == "Home"
	currentView = view
	selectedJobId = nil
	contentScroll.CanvasPosition = Vector2.new(0, 0)
	if view == "Messages" then
		SyncPlayerStateEvent:FireServer("MarkMessagesRead")
		for _, m in ipairs(state.messages) do
			m.unread = false
		end
	end
	if view == "Career" then
		branchesExpanded = true
		branchDrawer.Visible = true
	end
	if view == "Home" then
		appScreen.Visible = false
		careerStrip.Visible = false
		careerExtras.setVisible(false)
		if animate ~= false and not wasHome then
			transitionIn(homeScreen, homeScale, -18)
		else
			homeScreen.Visible = true
		end
	else
		homeScreen.Visible = false
		appTitle.Text = view
		careerStrip.Visible = view == "Career"
		branchDrawer.Visible = view == "Career"
		careerExtras.setVisible(view == "Career")
		contentScroll.Visible = view ~= "Career"
		appScreen.Position = UDim2.fromOffset(0, 50)
		if view == "Career" then
			careerExtras.refresh(true)
		end
		if animate ~= false then
			transitionIn(appScreen, appScale, 18)
		else
			appScreen.Visible = true
		end
	end
	renderLauncher()
	refreshContentCanvas()
	task.defer(refreshContentCanvas)
end

for view, tile in pairs(appTiles) do
	local v = view :: PhoneView
	tile.button.MouseButton1Click:Connect(function()
		playUiTap("open")
		switchView(v)
	end)
end

homeBack.MouseButton1Click:Connect(function()
	playUiTap("back")
	switchView("Home")
end)

homeIndicator.MouseButton1Click:Connect(function()
	if currentView ~= "Home" then
		playUiTap("back")
		switchView("Home")
	else
		setPhoneOpen(false)
	end
end)


addBubble(phonePill, 1.05)


--------------------------------------------------------------------------------
-- LAUNCHER rendering
--------------------------------------------------------------------------------
local function countUnread(): number
	local n = 0
	for _, m in ipairs(state.messages) do
		if m.unread then
			n += 1
		end
	end
	return n
end

local function setBadge(badge: TextLabel, n: number)
	badge.Visible = n > 0
	badge.Text = if n > 9 then "9+" else tostring(n)
end

local function launcherButton(parent: Instance, name: string, text: string, bg: Color3, fg: Color3, transparency: number?): TextButton
	local b = Instance.new("TextButton")
	b.Name = name
	b.BackgroundColor3 = bg
	b.BackgroundTransparency = transparency or 0.06
	b.BorderSizePixel = 0
	b.AutoButtonColor = true
	-- MOD-23: Modal removed (hidden Modal buttons kept the mouse unlocked; ModalUnlocker handles it)
	b.Font = Enum.Font.GothamBlack
	b.TextSize = 12
	b.TextColor3 = fg
	b.Text = text
	b.Parent = parent
	corner(b, 10)
	return b
end

local function glassCard(name: string, order: number, height: number, active: boolean?): Frame
	local card = Instance.new("Frame")
	card.Name = name
	card.LayoutOrder = order
	card.Size = UDim2.new(1, -6, 0, height)
	card.BackgroundColor3 = if active then CARD_BG_ACTIVE else CARD_BG
	card.BackgroundTransparency = 0.16
	card.BorderSizePixel = 0
	card.Parent = contentScroll
	corner(card, 16)
	stroke(card, if active then 0.35 else 0.84, if active then ACCENT_AMBER else STROKE_COL)
	return card
end

local function placeLabel(parent: Instance, text: string, pos: UDim2, size: UDim2, ts: number, font: Enum.Font, col: Color3): TextLabel
	local l = mkLabel(parent, text, ts, font, col)
	l.Position = pos
	l.Size = size
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.TextTruncate = Enum.TextTruncate.AtEnd
	l.Parent = parent
	return l
end

local function jobBucket(job: TradeJobsCatalog.TradeJobDef): string
	local s = getJobStatus(job)
	if s.done then
		return "Done"
	elseif s.applied then
		return "Applied"
	end
	return "Available"
end

local function renderLauncherJobs()
	-- Header
	local head = Instance.new("Frame")
	head.Name = "JobsHeader"
	head.LayoutOrder = 0
	head.Size = UDim2.new(1, -6, 0, 74)
	head.BackgroundTransparency = 1
	head.Parent = contentScroll
	placeLabel(head, "Jobs", UDim2.fromOffset(0, 0), UDim2.new(1, 0, 0, 24), 20, Enum.Font.GothamBlack, TEXT_MAIN).Size = UDim2.new(1, 0, 0, 24)
	-- UG-4 P0: pass all 7 placeLabel args (pos + size were missing, which errored and left the app empty)
	local subL = placeLabel(head, "Local trade gigs • Apply to hear from customers", UDim2.fromOffset(0, 25), UDim2.new(1, 0, 0, 16), 11, Enum.Font.GothamMedium, TEXT_MUTED)
	subL.Position = UDim2.fromOffset(0, 25)
	subL.Size = UDim2.new(1, 0, 0, 16)

	local filters = { "All", "Available", "Applied", "Done" }
	for i, f in ipairs(filters) do
		local sel = jobFilter == f
		local fb = launcherButton(head, "Filter_" .. f, f, if sel then ACCENT_BLUE else CARD_BG, if sel then TEXT_MAIN else TEXT_MUTED, if sel then 0.08 else 0.3)
		fb.Position = UDim2.fromOffset((i - 1) * 82, 46)
		fb.Size = UDim2.fromOffset(76, 24)
		fb.TextSize = 11
		corner(fb, 12)
		stroke(fb, 0.82)
		fb.MouseButton1Click:Connect(function()
			playUiTap("tap")
			jobFilter = f
			renderLauncher()
		end)
	end

	local order = 1
	for _, job in ipairs(TradeJobsCatalog.Jobs) do
		if jobFilter ~= "All" and jobBucket(job) ~= jobFilter then
			continue
		end
		order += 1
		local status = getJobStatus(job)
		-- UG-4: taller card leaves room for a second row of tool chips (see chips below)
		local card = glassCard("Job_" .. job.id, order, 156, status.applied and not status.done)
		if not status.unlocked then
			card.BackgroundTransparency = 0.45
		end

		local t = placeLabel(card, job.title, UDim2.fromOffset(14, 10), UDim2.new(1, -100, 0, 20), 13, Enum.Font.GothamBold, if status.unlocked then TEXT_MAIN else TEXT_MUTED)
		t.TextWrapped = false
		local pay = mkLabel(card, string.format("£%d", job.payout), 13, Enum.Font.GothamBlack, ACCENT_GREEN)
		pay.AnchorPoint = Vector2.new(1, 0)
		pay.Position = UDim2.new(1, -12, 0, 9)
		pay.Size = UDim2.fromOffset(70, 22)
		pay.BackgroundColor3 = GLASS_BG
		pay.BackgroundTransparency = 0.2
		pay.Parent = card
		corner(pay, 8)

		placeLabel(card, string.format("%s · %s", job.customer, job.district), UDim2.fromOffset(14, 31), UDim2.new(1, -28, 0, 16), 11, Enum.Font.GothamMedium, TEXT_MUTED)

		-- Required tool chips
		local chips = Instance.new("Frame")
		chips.BackgroundTransparency = 1
		chips.Position = UDim2.fromOffset(14, 52)
		-- UG-4: chips wrap onto a second row instead of being clipped horizontally
		chips.Size = UDim2.new(1, -28, 0, 0)
		chips.AutomaticSize = Enum.AutomaticSize.Y
		chips.ClipsDescendants = false
		chips.Parent = card
		local cl = Instance.new("UIListLayout")
		cl.FillDirection = Enum.FillDirection.Horizontal
		cl.Wraps = true
		cl.Padding = UDim.new(0, 6)
		cl.SortOrder = Enum.SortOrder.LayoutOrder
		cl.Parent = chips
		for i, tid in ipairs(job.requiredTools) do
			local td = TradeJobsCatalog.GetTool(tid)
			local owned = state.ownedTools[tid] == true
			local onBelt = owned and table.find(state.equippedTools, tid) ~= nil -- MOD-30
			-- UG-4: shorter location suffixes keep two-tool jobs compact
			local chipText = (if td then td.name else tid) .. (if onBelt then " · belt" elseif owned then " · board" else "")
			local chip = mkLabel(chips, (if onBelt then "✓ " elseif owned then "◫ " else "🔒 ") .. chipText, 12, Enum.Font.GothamBold, if onBelt then ACCENT_GREEN else ACCENT_AMBER)
			chip.AutomaticSize = Enum.AutomaticSize.X
			chip.Size = UDim2.fromOffset(0, 22)
			chip.BackgroundColor3 = GLASS_BG
			chip.BackgroundTransparency = 0.25
			chip.LayoutOrder = i
			chip.Parent = chips
			local cp = Instance.new("UIPadding")
			cp.PaddingLeft = UDim.new(0, 7)
			cp.PaddingRight = UDim.new(0, 7)
			cp.Parent = chip
			corner(chip, 7)
			stroke(chip, 0.7, if onBelt then ACCENT_GREEN else ACCENT_AMBER)
		end

		-- Action
		-- UG-4: action sits below the (up to) two chip rows: chips y 52..100, action y 108..144, card 156
		local actionPos = UDim2.fromOffset(14, 108)
		local actionSize = UDim2.new(1, -28, 0, 36)
		if status.done then
			local b = launcherButton(card, "Completed", "Completed ✓", Color3.fromRGB(32, 54, 44), ACCENT_GREEN, 0.1)
			b.Position = actionPos
			b.Size = actionSize
			b.AutoButtonColor = false
		elseif not status.unlocked then
			local b = launcherButton(card, "Locked", "🔒 Locked · finish the previous callout", Color3.fromRGB(48, 52, 62), TEXT_MUTED, 0.2)
			b.Position = actionPos
			b.Size = actionSize
			b.AutoButtonColor = false
		elseif not status.applied then
			local b = launcherButton(card, "ApplyForJob", "Apply", ACCENT_BLUE, TEXT_MAIN)
			b.Position = actionPos
			b.Size = actionSize
			addBubble(b, 1.03)
			b.MouseButton1Click:Connect(function()
				playUiTap("tap")
				AcceptJobEvent:FireServer(job.id) -- does NOT pin GPS; customer text arrives in Messages
			end)
		elseif not status.textArrived then
			local b = launcherButton(card, "Waiting", "Applied • Waiting for text...", GLASS_BG, ACCENT_AMBER, 0.25)
			b.Position = actionPos
			b.Size = actionSize
			b.AutoButtonColor = false
			stroke(b, 0.7, ACCENT_AMBER)
		else
			local b = launcherButton(card, "OpenMessages", "Accepted • Open Messages →", ACCENT_GREEN, Color3.fromRGB(14, 22, 18))
			b.Position = actionPos
			b.Size = actionSize
			addBubble(b, 1.03)
			b.MouseButton1Click:Connect(function()
				playUiTap("tap")
				switchView("Messages")
			end)
		end
	end
	if order == 1 then
		local empty = detailLabel(contentScroll, 2, "No jobs in this filter.", 12, Enum.Font.GothamMedium, TEXT_MUTED)
		empty.TextXAlignment = Enum.TextXAlignment.Center
	end
end

local function initials(name: string): string
	local out = ""
	for word in string.gmatch(name, "%a+") do
		out ..= string.upper(string.sub(word, 1, 1))
		if #out >= 2 then
			break
		end
	end
	return if out == "" then "?" else out
end

local function renderLauncherMessages()
	local unread = countUnread()
	local head = Instance.new("Frame")
	head.LayoutOrder = 0
	head.Size = UDim2.new(1, -6, 0, 44)
	head.BackgroundTransparency = 1
	head.Parent = contentScroll
	placeLabel(head, "Messages", UDim2.fromOffset(0, 0), UDim2.new(1, 0, 0, 24), 20, Enum.Font.GothamBlack, TEXT_MAIN).Size = UDim2.new(1, 0, 0, 24)
	-- UG-4 P0: pass all 7 placeLabel args
	local s = placeLabel(head, if unread > 0 then string.format("%d unread", unread) else "Customer texts · pin jobs from here", UDim2.fromOffset(0, 25), UDim2.new(1, 0, 0, 16), 11, Enum.Font.GothamMedium, TEXT_MUTED)
	s.Position = UDim2.fromOffset(0, 25)
	s.Size = UDim2.new(1, 0, 0, 16)

	for idx, msg in ipairs(state.messages) do -- server inserts newest at index 1
		local card = Instance.new("Frame")
		card.Name = "Message_" .. tostring(msg.id)
		card.LayoutOrder = idx
		card.Size = UDim2.new(1, -6, 0, 0)
		card.AutomaticSize = Enum.AutomaticSize.Y
		card.BackgroundColor3 = CARD_BG
		card.BackgroundTransparency = 0.16
		card.BorderSizePixel = 0
		card.Parent = contentScroll
		corner(card, 16)
		stroke(card, if msg.unread then 0.35 else 0.84, if msg.unread then ACCENT_GREEN else STROKE_COL)
		local pad = Instance.new("UIPadding")
		pad.PaddingTop = UDim.new(0, 12)
		pad.PaddingBottom = UDim.new(0, 12)
		pad.PaddingLeft = UDim.new(0, 12)
		pad.PaddingRight = UDim.new(0, 12)
		pad.Parent = card
		local list = Instance.new("UIListLayout")
		list.SortOrder = Enum.SortOrder.LayoutOrder
		list.Padding = UDim.new(0, 6)
		list.Parent = card

		local row = Instance.new("Frame")
		row.BackgroundTransparency = 1
		row.Size = UDim2.new(1, 0, 0, 38)
		row.LayoutOrder = 0
		row.Parent = card

		local avatar = mkLabel(row, initials(msg.sender), 13, Enum.Font.GothamBlack, TEXT_MAIN)
		avatar.Size = UDim2.fromOffset(36, 36)
		avatar.BackgroundColor3 = Color3.fromRGB(52, 120, 92)
		avatar.BackgroundTransparency = 0.1
		avatar.Parent = row
		corner(avatar, 18)
		stroke(avatar, 0.7)

		local job = if type(msg.jobId) == "string" then TradeJobsCatalog.GetJob(msg.jobId) else nil
		local sender = placeLabel(row, msg.sender, UDim2.fromOffset(46, 1), UDim2.new(1, -110, 0, 18), 13, Enum.Font.GothamBold, TEXT_MAIN)
		sender.Text = msg.sender
		placeLabel(row, if job then job.title else "Dave's Engineering", UDim2.fromOffset(46, 19), UDim2.new(1, -110, 0, 16), 11, Enum.Font.GothamMedium, TEXT_MUTED)
		local tm = mkLabel(row, msg.time, 11, Enum.Font.GothamMedium, TEXT_MUTED)
		tm.AnchorPoint = Vector2.new(1, 0)
		tm.Position = UDim2.new(1, if msg.unread then -14 else 0, 0, 1)
		tm.Size = UDim2.fromOffset(60, 16)
		tm.TextXAlignment = Enum.TextXAlignment.Right
		tm.Parent = row
		if msg.unread then
			local dot = Instance.new("Frame")
			dot.AnchorPoint = Vector2.new(1, 0)
			dot.Position = UDim2.new(1, 0, 0, 5)
			dot.Size = UDim2.fromOffset(9, 9)
			dot.BackgroundColor3 = ACCENT_BLUE
			dot.BorderSizePixel = 0
			dot.Parent = row
			corner(dot, 5)
		end

		local bubbleMsg = Instance.new("TextLabel")
		bubbleMsg.BackgroundColor3 = Color3.fromRGB(34, 42, 58)
		bubbleMsg.BackgroundTransparency = 0.18
		bubbleMsg.Size = UDim2.new(1, 0, 0, 0)
		bubbleMsg.AutomaticSize = Enum.AutomaticSize.Y
		bubbleMsg.LayoutOrder = 1
		bubbleMsg.Font = Enum.Font.GothamMedium
		bubbleMsg.TextSize = 12
		bubbleMsg.TextColor3 = TEXT_MAIN
		bubbleMsg.TextXAlignment = Enum.TextXAlignment.Left
		bubbleMsg.TextWrapped = true
		bubbleMsg.Text = msg.body
		bubbleMsg.Parent = card
		corner(bubbleMsg, 14)
		local bp = Instance.new("UIPadding")
		bp.PaddingTop = UDim.new(0, 8)
		bp.PaddingBottom = UDim.new(0, 8)
		bp.PaddingLeft = UDim.new(0, 10)
		bp.PaddingRight = UDim.new(0, 10)
		bp.Parent = bubbleMsg

		local msgJobId = msg.jobId
		if type(msgJobId) == "string" and state.textDeliveredJobs[msgJobId] == true and state.activeJobId == msgJobId then
			local pinned = trackedJobId == msgJobId
			local pin = launcherButton(
				card,
				"PinLocationOnMap",
				if pinned then "Pinned on Map ✓ · Track on Map" else "Pin Location on Map",
				ACCENT_AMBER,
				Color3.fromRGB(16, 20, 28)
			)
			pin.Size = UDim2.new(1, 0, 0, 34)
			pin.LayoutOrder = 2
			addBubble(pin, 1.03)
			pin.MouseButton1Click:Connect(function()
				playUiTap("tap")
				seeAndMarkOnMap(msgJobId)
			end)
		end
	end

	-- Friendly empty state (e.g. before Dave's intro text arrives) instead of a blank list
	if #state.messages == 0 then
		local empty = Instance.new("Frame")
		empty.Name = "MessagesEmpty"
		empty.LayoutOrder = 1
		empty.Size = UDim2.new(1, -6, 0, 96)
		empty.BackgroundColor3 = CARD_BG
		empty.BackgroundTransparency = 0.2
		empty.BorderSizePixel = 0
		empty.Parent = contentScroll
		corner(empty, 16)
		stroke(empty, 0.84)
		local t = mkLabel(empty, "No messages yet", 14, Enum.Font.GothamBold, TEXT_MAIN)
		t.Position = UDim2.fromOffset(16, 16)
		t.Size = UDim2.new(1, -32, 0, 20)
		t.TextXAlignment = Enum.TextXAlignment.Left
		t.Parent = empty
		local b = mkLabel(empty, "Apply to a gig in the Jobs app and customers will text you here.", 12, Enum.Font.GothamMedium, TEXT_MUTED)
		b.Position = UDim2.fromOffset(16, 40)
		b.Size = UDim2.new(1, -32, 0, 40)
		b.TextXAlignment = Enum.TextXAlignment.Left
		b.TextYAlignment = Enum.TextYAlignment.Top
		b.TextWrapped = true
		b.Parent = empty
	end
end

local function renderLauncherTools()
	local owned = 0
	for _, tool in ipairs(TradeJobsCatalog.Tools) do
		if state.ownedTools[tool.id] == true then
			owned += 1
		end
	end
	local head = Instance.new("Frame")
	head.LayoutOrder = 0
	head.Size = UDim2.new(1, -6, 0, 44)
	head.BackgroundTransparency = 1
	head.Parent = contentScroll
	placeLabel(head, "Tools", UDim2.fromOffset(0, 0), UDim2.new(1, 0, 0, 24), 20, Enum.Font.GothamBlack, TEXT_MAIN).Size = UDim2.new(1, 0, 0, 24)
	-- UG-4 P0: pass all 7 placeLabel args
	local s = placeLabel(head, string.format("Kit: %d / %d owned · Balance £%d", owned, #TradeJobsCatalog.Tools, state.cash), UDim2.fromOffset(0, 25), UDim2.new(1, 0, 0, 16), 11, Enum.Font.GothamMedium, TEXT_MUTED)
	s.Position = UDim2.fromOffset(0, 25)
	s.Size = UDim2.new(1, 0, 0, 16)

	for idx, tool in ipairs(TradeJobsCatalog.Tools) do
		local isOwned = state.ownedTools[tool.id] == true
		local canAfford = state.cash >= tool.price
		local card = glassCard("Tool_" .. tool.id, idx, 76, false)
		stroke(card, if isOwned then 0.45 else 0.84, if isOwned then ACCENT_GREEN else STROKE_COL)
		placeLabel(card, string.format("%s  %s", tool.icon, tool.name), UDim2.fromOffset(14, 12), UDim2.new(1, -135, 0, 20), 14, Enum.Font.GothamBold, TEXT_MAIN)
		local d = placeLabel(card, tool.description, UDim2.fromOffset(14, 34), UDim2.new(1, -135, 0, 32), 11, Enum.Font.GothamMedium, TEXT_MUTED)
		d.TextWrapped = true
		d.TextTruncate = Enum.TextTruncate.None
		d.TextYAlignment = Enum.TextYAlignment.Top

		local buyBtn: TextButton
		if isOwned then
			buyBtn = launcherButton(card, "Owned", "Owned ✓", Color3.fromRGB(32, 54, 44), ACCENT_GREEN, 0.1)
		elseif canAfford then
			buyBtn = launcherButton(card, "BuyTool", string.format("Buy · £%d", tool.price), ACCENT_GREEN, Color3.fromRGB(16, 20, 28))
			addBubble(buyBtn, 1.05)
		else
			buyBtn = launcherButton(card, "TooExpensive", string.format("£%d", tool.price), Color3.fromRGB(48, 52, 62), TEXT_MUTED, 0.1)
		end
		buyBtn.AnchorPoint = Vector2.new(1, 0.5)
		buyBtn.Position = UDim2.new(1, -14, 0.5, 0)
		buyBtn.Size = UDim2.fromOffset(108, 34)
		buyBtn.MouseButton1Click:Connect(function()
			if isOwned then
				return
			end
			playUiTap("tap")
			BuyToolEvent:FireServer(tool.id)
		end)
	end
end

local function renderHome()
	local unread = countUnread()
	local available = 0
	for _, job in ipairs(TradeJobsCatalog.Jobs) do
		local s = getJobStatus(job)
		if s.unlocked and not s.done and not s.applied then
			available += 1
		end
	end
	local owned = 0
	for _, tool in ipairs(TradeJobsCatalog.Tools) do
		if state.ownedTools[tool.id] == true then
			owned += 1
		end
	end
	setBadge(appTiles.Jobs.badge, available)
	appTiles.Jobs.badge.BackgroundColor3 = ACCENT_BLUE
	setBadge(appTiles.Messages.badge, unread)
	appTiles.Messages.sub.Text = if unread > 0 then "New text" else ""
	appTiles.Tools.sub.Text = string.format("%d/%d owned", owned, #TradeJobsCatalog.Tools)
	local target = TradeJobsCatalog.SPLIT_OFF_TARGET_JOBS
	appTiles.Career.sub.Text = if state.selectedBranch then "Firm founder" else string.format("%d/%d jobs", math.min(state.jobsCompletedCount, target), target)

	-- Summary widget
	local activeId = state.activeJobId
	local activeJob = if activeId then TradeJobsCatalog.GetJob(activeId) else nil
	local targetView: PhoneView = "Jobs"
	if activeJob and trackedJobId == activeJob.id then
		widgetEyebrow.Text = "PINNED ON MAP"
		widgetEyebrow.TextColor3 = ACCENT_AMBER
		widgetTitle.Text = activeJob.title
		widgetSub.Text = string.format("%s · %s — tracked on the [M] map.", activeJob.customer, activeJob.address)
	elseif activeJob and state.textDeliveredJobs[activeJob.id] == true then
		widgetEyebrow.Text = "CUSTOMER TEXT RECEIVED"
		widgetEyebrow.TextColor3 = ACCENT_GREEN
		widgetTitle.Text = activeJob.title
		widgetSub.Text = "Check Messages to pin your job — " .. activeJob.customer .. " sent the address."
		targetView = "Messages"
	elseif activeJob then
		widgetEyebrow.Text = "APPLIED"
		widgetEyebrow.TextColor3 = ACCENT_AMBER
		widgetTitle.Text = activeJob.title
		widgetSub.Text = "Waiting for " .. activeJob.customer .. "'s text with the address…"
	else
		widgetEyebrow.Text = "CAREER"
		widgetEyebrow.TextColor3 = ACCENT_BLUE
		widgetTitle.Text = string.format("%d job%s available nearby", available, if available == 1 then "" else "s")
		widgetSub.Text = string.format("Apprentice progress: %d / %d jobs · Open Jobs to apply.", state.jobsCompletedCount, target)
	end
	widget:SetAttribute("TargetView", targetView)
end

widget.MouseButton1Click:Connect(function()
	playUiTap("tap")
	local tv = widget:GetAttribute("TargetView")
	switchView(if tv == "Messages" then "Messages" else "Jobs")
end)

--------------------------------------------------------------------------------
-- SETTINGS app: iOS grouped glass list with animated toggle switches.
-- Wrapped in do..end to stay well below Luau's local register limit.
--------------------------------------------------------------------------------
do
	type SettingDef = { attr: string, label: string, sub: string }
	local SETTINGS: { SettingDef } = {
		{ attr = "TradesSetting_Crosshair", label = "Center Crosshair", sub = "5px center aim dot on foot" },
		{ attr = "TradesSetting_MotionBlur", label = "Motion Blur", sub = "Subtle camera turn blur" },
		{ attr = "TradesSetting_Minimap", label = "Minimap", sub = "Corner GPS radar while exploring" },
		{ attr = "TradesSetting_UiSounds", label = "UI Tap Sounds", sub = "Subtle iOS clicks on Phone menus" },
		{ attr = "TradesSetting_Footsteps", label = "Footsteps", sub = "Surface footsteps while walking" },
	}
	local TRACK_ON = Color3.fromRGB(52, 199, 89) -- iOS emerald green
	local TRACK_OFF = Color3.fromRGB(58, 64, 76) -- dark frosted glass
	local SWITCH_TWEEN = TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

	-- Builds one 46x26 iOS switch inside `parent`; returns a function that animates it to a state.
	local function makeSwitch(parent: Instance): (boolean, boolean) -> ()
		local track = Instance.new("Frame")
		track.Name = "SwitchTrack"
		track.AnchorPoint = Vector2.new(1, 0.5)
		track.Position = UDim2.new(1, -14, 0.5, 0)
		track.Size = UDim2.fromOffset(46, 26)
		track.BackgroundColor3 = TRACK_OFF
		track.BorderSizePixel = 0
		track.Parent = parent
		corner(track, 13)
		stroke(track, 0.78)

		local knob = Instance.new("Frame")
		knob.Name = "SwitchKnob"
		knob.AnchorPoint = Vector2.new(0, 0.5)
		knob.Position = UDim2.new(0, 2, 0.5, 0)
		knob.Size = UDim2.fromOffset(22, 22)
		knob.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
		knob.BorderSizePixel = 0
		knob.ZIndex = 2
		knob.Parent = track
		corner(knob, 11)

		return function(on: boolean, animate: boolean)
			local knobGoal = if on then UDim2.new(1, -24, 0.5, 0) else UDim2.new(0, 2, 0.5, 0)
			local trackGoal = if on then TRACK_ON else TRACK_OFF
			if animate then
				playTween(knob, "switch", SWITCH_TWEEN, { Position = knobGoal })
				playTween(track, "switch", SWITCH_TWEEN, { BackgroundColor3 = trackGoal })
			else
				knob.Position = knobGoal
				track.BackgroundColor3 = trackGoal
			end
		end
	end

	renderLauncherSettings = function()
		local head = Instance.new("Frame")
		head.Name = "SettingsHeader"
		head.LayoutOrder = 0
		head.Size = UDim2.new(1, -6, 0, 44)
		head.BackgroundTransparency = 1
		head.Parent = contentScroll
		placeLabel(head, "Settings", UDim2.fromOffset(0, 0), UDim2.new(1, 0, 0, 24), 20, Enum.Font.GothamBlack, TEXT_MAIN)
		local subL = placeLabel(head, "Changes apply immediately", UDim2.fromOffset(0, 25), UDim2.new(1, 0, 0, 16), 11, Enum.Font.GothamMedium, TEXT_MUTED)
		subL.Text = "Changes apply immediately"

		-- One grouped card holding all rows, separated by hairlines.
		local group = Instance.new("Frame")
		group.Name = "SettingsGroup"
		group.LayoutOrder = 1
		group.Size = UDim2.new(1, -6, 0, #SETTINGS * 58)
		group.BackgroundColor3 = CARD_BG
		group.BackgroundTransparency = 0.16
		group.BorderSizePixel = 0
		group.ClipsDescendants = true
		group.Parent = contentScroll
		corner(group, 16)
		stroke(group, 0.84)

		for i, def in ipairs(SETTINGS) do
			local row = Instance.new("TextButton")
			row.Name = "Setting_" .. def.attr
			row.Position = UDim2.fromOffset(0, (i - 1) * 58)
			row.Size = UDim2.new(1, 0, 0, 58)
			row.BackgroundTransparency = 1
			row.BorderSizePixel = 0
			row.AutoButtonColor = false
			row.Text = ""
			row.Parent = group

			placeLabel(row, def.label, UDim2.fromOffset(16, 10), UDim2.new(1, -86, 0, 20), 14, Enum.Font.GothamBold, TEXT_MAIN)
			placeLabel(row, def.sub, UDim2.fromOffset(16, 31), UDim2.new(1, -86, 0, 16), 11, Enum.Font.GothamMedium, TEXT_MUTED)

			if i < #SETTINGS then
				local sep = Instance.new("Frame")
				sep.Name = "Separator"
				sep.AnchorPoint = Vector2.new(0, 1)
				sep.Position = UDim2.new(0, 16, 1, 0)
				sep.Size = UDim2.new(1, -16, 0, 1)
				sep.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
				sep.BackgroundTransparency = 0.9
				sep.BorderSizePixel = 0
				sep.Parent = row
			end

			local setSwitch = makeSwitch(row)
			setSwitch(settingOn(def.attr), false)

			-- Keep the switch in sync if the attribute changes elsewhere.
			local conn = player:GetAttributeChangedSignal(def.attr):Connect(function()
				if row.Parent then
					setSwitch(settingOn(def.attr), true)
				end
			end)
			row.Destroying:Connect(function()
				conn:Disconnect()
			end)

			-- Clicking the row (the switch sits inside it) toggles the attribute immediately.
			row.MouseButton1Click:Connect(function()
				local newValue = not settingOn(def.attr)
				player:SetAttribute(def.attr, newValue)
				setSwitch(newValue, true)
				if def.attr == "TradesSetting_UiSounds" and newValue then
					playUiTap("tap", true) -- crisp confirmation when turning sounds back On
				else
					playUiTap("tap")
				end
			end)
		end
	end
end

renderLauncher = function()
	phoneCash.Text = string.format("£%d", state.cash)
	cashBadge.Text = string.format("£%d", state.cash)
	updateUnreadBadge()
	renderCareerStrip()
	updateBeacons()
	renderHome()
	refreshHomeXp()
	careerExtras.refresh(false)

	if currentView ~= "Home" and currentView ~= "Career" then
		clearContent()
		if currentView == "Jobs" then
			renderLauncherJobs()
		elseif currentView == "Settings" then
			renderLauncherSettings()
		elseif currentView == "Messages" then
			renderLauncherMessages()
		elseif currentView == "Tools" then
			renderLauncherTools()
		end
	end
end

-- Clicking a customer-text toast opens the phone straight into Messages
local toastHit = Instance.new("TextButton")
toastHit.Name = "ToastTap"
toastHit.Size = UDim2.fromScale(1, 1)
toastHit.BackgroundTransparency = 1
toastHit.Text = ""
toastHit.Parent = toastFrame
toastHit.MouseButton1Click:Connect(function()
	if not toastOpensMessages then
		return
	end
	if (player:GetAttribute("TradesIntroOpen") ~= false or player:GetAttribute("TradesIntroSeen") ~= true) then
		return
	end
	toastFrame.Visible = false
	if phoneOpen then
		switchView("Messages")
	else
		openPhoneToMessages = true
		setPhoneOpen(true)
	end
end)

toastScale = ensureScale(toastFrame)

--------------------------------------------------------------------------------
-- Server State Sync Listener
--------------------------------------------------------------------------------
SyncPlayerStateEvent.OnClientEvent:Connect(function(payload: { [string]: any })
	if type(payload) ~= "table" then
		return
	end
	if type(payload.cash) == "number" then
		state.cash = payload.cash
	end
	if type(payload.reputation) == "number" then
		state.reputation = payload.reputation
	end
	if type(payload.level) == "number" then
		state.level = payload.level
	end
	if type(payload.xp) == "number" then
		state.xp = payload.xp
	end
	if type(payload.xpToNext) == "number" then
		state.xpToNext = payload.xpToNext
	end
	if type(payload.totalXp) == "number" then
		state.totalXp = payload.totalXp
	end
	if type(payload.rank) == "string" then
		state.rank = payload.rank
	end
	if type(payload.ownedTools) == "table" then
		state.ownedTools = payload.ownedTools
	end
	if type(payload.equippedTools) == "table" then
		state.equippedTools = payload.equippedTools -- MOD-30
	end
	if type(payload.completedJobs) == "table" then
		state.completedJobs = payload.completedJobs
	end
	if type(payload.jobsCompletedCount) == "number" then
		state.jobsCompletedCount = payload.jobsCompletedCount
	end
	state.activeJobId = payload.activeJobId
	if type(payload.appliedJobs) == "table" then
		state.appliedJobs = payload.appliedJobs
	end
	if type(payload.textDeliveredJobs) == "table" then
		state.textDeliveredJobs = payload.textDeliveredJobs
	end
	if trackedJobId and state.activeJobId ~= trackedJobId then
		trackedJobId = nil
	end
	state.selectedBranch = payload.selectedBranch
	if type(payload.messages) == "table" then
		state.messages = payload.messages
	end

	if payload.purchasedToolId then
		AudioManifest.Play2D(AudioManifest.UI.Purchase)
	end
	if payload.completedJobId then
		AudioManifest.Play2D(AudioManifest.UI.JobComplete)
	end
	if payload.pinnedPosition and payload.pinnedLabel then
		player:SetAttribute("JobWaypointPos", payload.pinnedPosition)
		player:SetAttribute("JobWaypointLabel", payload.pinnedLabel)
		player:SetAttribute("JobWaypointTrigger", os.clock())
	end
	if payload.clearWaypoint then
		player:SetAttribute("JobWaypointClear", os.clock())
	end
	if type(payload.lastLevelUp) == "table" then
		AudioManifest.Play2D(AudioManifest.UI.JobComplete)
		showToast("Level Up!", string.format("Reached Lv. %d · %s!", tonumber(payload.lastLevelUp.level) or state.level, tostring(payload.lastLevelUp.rank or state.rank)), ACCENT_GREEN, 5.2)
	elseif type(payload.toast) == "string" then
		local col = if payload.toastTone == "green" then ACCENT_GREEN else ACCENT_AMBER
		showToast("TradeBoard", payload.toast, col, 4.2)
	end
	if type(payload.newMessage) == "table" then
		local nm = payload.newMessage
		if type(nm.jobId) == "string" then
			-- Customer location text (server already waited ~1.2 s after Apply): toast + chime now
			AudioManifest.Play2D(AudioManifest.UI.PhoneNotif)
			unreadDot.Visible = true
			showToast("New Text · " .. tostring(nm.sender) .. "  ([P] Phone → Messages)", tostring(nm.body), ACCENT_AMBER, 7.0)
		else
			task.delay(1.8, function()
				AudioManifest.Play2D(AudioManifest.UI.PhoneNotif)
				showToast(nm.sender, nm.body, ACCENT_AMBER, 6.0)
			end)
		end
	end
	if type(payload.openRepairJobId) == "string" then
		openRepairModal(payload.openRepairJobId)
	end

	renderContent()
end)

-- Initial sync request
SyncPlayerStateEvent:FireServer("Init")

--------------------------------------------------------------------------------
-- GTA Online-Style Apprentice Opening Beat (~2.5 s after clicking PLAY)
--------------------------------------------------------------------------------
local introBeatFired = false
local function scheduleIntroBeat()
	if introBeatFired then
		return
	end
	if player:GetAttribute("TradesIntroOpen") == true then
		return
	end
	introBeatFired = true
	task.delay(2.5, function()
		if player:GetAttribute("TradesIntroOpen") == true then
			return
		end
		AudioManifest.Play2D(AudioManifest.UI.PhoneNotif)
		unreadDot.Visible = true
		showToast(
			"New Text · " .. TradeJobsCatalog.DAVE_INTRO_MESSAGE.sender .. "  ([P] Phone)",
			TradeJobsCatalog.DAVE_INTRO_MESSAGE.body,
			ACCENT_AMBER,
			7.5
		)
	end)
end

player:GetAttributeChangedSignal("TradesIntroOpen"):Connect(scheduleIntroBeat)
task.delay(0.6, scheduleIntroBeat)

--------------------------------------------------------------------------------
-- MOD-17 "See & Mark on Map": pin amber job waypoint, close Phone, open [M] full map
--------------------------------------------------------------------------------
seeAndMarkOnMap = function(jobId: string)
	local job = TradeJobsCatalog.GetJob(jobId)
	if not job then
		return
	end
	if state.textDeliveredJobs[jobId] ~= true then
		return -- location stays locked until the customer's text has arrived
	end
	trackedJobId = jobId
	player:SetAttribute("JobWaypointPos", job.position)
	player:SetAttribute("JobWaypointLabel", job.customer .. " · " .. job.address)
	player:SetAttribute("JobWaypointTrigger", os.clock())
	if phoneOpen then
		setPhoneOpen(false)
	end
	player:SetAttribute("RequestOpenMap", os.clock())
end

--------------------------------------------------------------------------------
-- MOD-17 On-foot centre dot crosshair
--------------------------------------------------------------------------------
local crosshairGui = Instance.new("ScreenGui")
crosshairGui.Name = "TradesCrosshairGui"
crosshairGui.ResetOnSpawn = false
crosshairGui.IgnoreGuiInset = true
crosshairGui.DisplayOrder = 5
crosshairGui.Parent = playerGui

local centerDot = Instance.new("Frame")
centerDot.Name = "CenterDot"
centerDot.AnchorPoint = Vector2.new(0.5, 0.5)
centerDot.Position = UDim2.fromScale(0.5, 0.5)
centerDot.Size = UDim2.fromOffset(5, 5)
centerDot.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
centerDot.BackgroundTransparency = 0.12
centerDot.BorderSizePixel = 0
centerDot.Visible = false
centerDot.Parent = crosshairGui
local dotCorner = Instance.new("UICorner")
dotCorner.CornerRadius = UDim.new(1, 0)
dotCorner.Parent = centerDot
-- MOD-23: no UIStroke / outline around the centre dot; Jake wants a clean plain dot.

local function refreshCenterDot()
	local show = player:GetAttribute("TradesIntroSeen") == true
		and player:GetAttribute("TradesIntroOpen") ~= true
		and not phoneOpen
		and not repairModalOpen
		and player:GetAttribute("MapOpen") ~= true
		and player:GetAttribute("PegboardOpen") ~= true -- UG-4: hide behind the pegboard panel
		and player:GetAttribute("TutorialWiringOpen") ~= true -- UG-4: hide behind the tutorial wiring modal
		and player:GetAttribute("TradesSetting_Crosshair") ~= false -- SETTINGS
	if show then
		local char = player.Character
		local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
		if not hum or hum.Health <= 0 or hum.SeatPart ~= nil then
			show = false
		end
	end
	if centerDot.Visible ~= show then
		centerDot.Visible = show
	end
end

RunService.RenderStepped:Connect(refreshCenterDot)
player:GetAttributeChangedSignal("TradesSetting_Crosshair"):Connect(refreshCenterDot)
player:GetAttributeChangedSignal("PegboardOpen"):Connect(refreshCenterDot) -- UG-4
player:GetAttributeChangedSignal("TutorialWiringOpen"):Connect(refreshCenterDot) -- UG-4
refreshCenterDot()

--------------------------------------------------------------------------------
-- MOD-23 Camera / mouse-lock fix
-- Roblox bug: a GuiButton with Modal = true keeps unlocking the mouse even when an ancestor
-- Frame is hidden, if the same ScreenGui contains a ScrollingFrame (this Phone has two:
-- ContentScroll and CareerExtraScroll). The iOS launcher set Modal = true on the Phone's
-- buttons, which all live inside PhoneOverlay (Visible = false while the Phone is closed),
-- so the mouse stayed unlocked from spawn and the camera could not look around.
-- Fix: only the dedicated ModalUnlocker (a direct child of TradesPhoneGui, Visible only while
-- the Phone or the Mini-Repair Modal is open) may be Modal. Every other button in this GUI
-- has Modal forced off, including buttons created later by the launcher renderers.
--------------------------------------------------------------------------------
local function enforceSingleModalUnlocker(inst: Instance)
	if inst:IsA("GuiButton") and inst ~= modalUnlocker and inst.Modal then
		inst.Modal = false
	end
end
for _, d in ipairs(gui:GetDescendants()) do
	enforceSingleModalUnlocker(d)
end
gui.DescendantAdded:Connect(enforceSingleModalUnlocker)

player:SetAttribute("PhoneOpen", false)
player:SetAttribute("TradesPhoneOpen", false)
player:SetAttribute("TradesRepairModalOpen", false)
print("[Trades] PhoneController ready ([P] TradeBoard list/detail/apply/customer-text/track flow, Tool Shop, Career split-off, 3-step repair modal, cursor unlock, centre dot).")

return nil
