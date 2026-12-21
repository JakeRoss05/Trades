--!strict
-- TutorialService.server.luau
-- First-Login Circuit Board Tutorial Mission (server side).
--
-- What this script does:
--   1. Builds a clean "Tutorial Circuit Board" wall panel inside the Starter House,
--      on the inside of the front wall just right of the front doorway (a few steps
--      from the SpawnLocation), with a ProximityPrompt "[E] Wire Circuit Board".
--   2. Decides for every player whether they still need the tutorial:
--        * TradeBoardService owns the saved profile (DataStore "TradesPlayerData_v1",
--          key "u_<UserId>", field "completedTutorial"). We read/complete it through
--          ServerStorage/TradesTutorialAPI so cash + XP stay server-authoritative.
--        * A small backup DataStore "TradesTutorial_v1" (key "u_<UserId>") also records
--          completion, so the flag survives even if the profile save is lost.
--   3. Publishes Player attribute "CompletedTutorial" (boolean) and
--      "TutorialDataLoaded" (boolean) so client scripts know the state immediately.
--   4. Handles the client's completion request: validates the 4 wire connections,
--      marks CompletedTutorial = true, saves, awards £75 + 50 XP (once only).
--
-- Remotes (ReplicatedStorage/Remotes):
--   TutorialStateChanged    (server -> client)  { action = "State" | "OpenBoard" | "Completed" | "Rejected", ... }
--   TutorialCompleteRequest (client -> server)  connections: { [sourceId]: padId }

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local DataStoreService = game:GetService("DataStoreService")
local Workspace = game:GetService("Workspace")

--------------------------------------------------------------------------------
-- Config
--------------------------------------------------------------------------------
-- Starter House geometry (must match CityBuilder.server.luau: STARTER_HOUSE_X/Z, w = 28).
local HOUSE_X, HOUSE_Z = -46, 54
-- Board position in Starter House local space: inside face of the front wall (+X) is x = 12.8,
-- front-right wall segment spans local z 3 .. 12. Local z = 6.3 sits clear of the doorway
-- (z -3 .. 3) and of the kitchen counter (local x <= 6.35).
local BOARD_LOCAL_X = 12.45
local BOARD_LOCAL_Z = 6.3
local BOARD_HEIGHT_ABOVE_FLOOR = 5.3
local PROMPT_MAX_DISTANCE = 10
local COMPLETE_MAX_DISTANCE = 16 -- generous: the player stands at the board while wiring

-- Correct wiring: every source terminal must land on the PCB pad with the same id.
local REQUIRED_TERMINALS = { "L", "N", "E", "SW" }

--------------------------------------------------------------------------------
-- Remotes (same get-or-create pattern as the other server services)
--------------------------------------------------------------------------------
local function getOrCreateFolder(parent: Instance, name: string): Folder
	local f = parent:FindFirstChild(name)
	if f and f:IsA("Folder") then
		return f
	end
	local created = Instance.new("Folder")
	created.Name = name
	created.Parent = parent
	return created
end

local function ensureRemoteEvent(parent: Instance, name: string): RemoteEvent
	local ex = parent:FindFirstChild(name)
	if ex and ex:IsA("RemoteEvent") then
		return ex
	end
	local ev = Instance.new("RemoteEvent")
	ev.Name = name
	ev.Parent = parent
	return ev
end

local Remotes = getOrCreateFolder(ReplicatedStorage, "Remotes")
local TutorialStateChanged = ensureRemoteEvent(Remotes, "TutorialStateChanged")
local TutorialCompleteRequest = ensureRemoteEvent(Remotes, "TutorialCompleteRequest")

--------------------------------------------------------------------------------
-- Backup DataStore (Studio without API access: every call is pcall-protected)
--------------------------------------------------------------------------------
local backupStore: DataStore? = nil
do
	local ok, ds = pcall(function()
		return DataStoreService:GetDataStore("TradesTutorial_v1")
	end)
	if ok then
		backupStore = ds
	end
end

local function backupKey(player: Player): string
	return "u_" .. tostring(player.UserId)
end

local function readBackupCompleted(player: Player): boolean
	if not backupStore or player.UserId <= 0 then
		return false
	end
	local ok, saved = pcall(function()
		return (backupStore :: DataStore):GetAsync(backupKey(player))
	end)
	return ok and type(saved) == "table" and saved.completedTutorial == true
end

local function writeBackupCompleted(player: Player)
	if not backupStore or player.UserId <= 0 then
		return
	end
	pcall(function()
		(backupStore :: DataStore):SetAsync(backupKey(player), {
			completedTutorial = true,
			completedAt = os.time(),
		})
	end)
end

--------------------------------------------------------------------------------
-- TradeBoardService profile API (waits for it to exist)
--------------------------------------------------------------------------------
local tutorialApi = ServerStorage:WaitForChild("TradesTutorialAPI", 30) :: BindableFunction?

local function profileCall(action: string, player: Player): ...any
	if not tutorialApi then
		return nil
	end
	local ok, a, b, c = pcall(function()
		return (tutorialApi :: BindableFunction):Invoke(action, player)
	end)
	if not ok then
		warn("[Trades Tutorial] Profile API call failed: " .. tostring(a))
		return nil
	end
	return a, b, c
end

--------------------------------------------------------------------------------
-- Build the Tutorial Circuit Board prop
--------------------------------------------------------------------------------
local COL_STEEL = Color3.fromRGB(176, 181, 188)
local COL_STEEL_DARK = Color3.fromRGB(92, 98, 106)
local COL_PCB = Color3.fromRGB(24, 104, 66)
local COL_COPPER = Color3.fromRGB(196, 124, 72)
local COL_AMBER = Color3.fromRGB(232, 168, 64)
local COL_BROWN = Color3.fromRGB(122, 78, 46)
local COL_BLUE = Color3.fromRGB(38, 92, 176)
local COL_EARTH_GREEN = Color3.fromRGB(46, 150, 78)
local COL_EARTH_YELLOW = Color3.fromRGB(226, 206, 62)

local boardModel: Model? = nil
local boardPrompt: ProximityPrompt? = nil
local boardAnchor: BasePart? = nil

-- Small helper: anchored, named part inside the board model.
local function boardPart(parent: Instance, name: string, size: Vector3, cf: CFrame, col: Color3, mat: Enum.Material, collide: boolean?): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = cf
	p.Color = col
	p.Material = mat
	p.Anchored = true
	p.CanCollide = collide == true
	p.CanTouch = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

-- Finds the Starter House floor height. SpawnLocation sits at floorY + 0.45 inside the house.
local function findFloorY(): number
	local spawn = Workspace:FindFirstChildOfClass("SpawnLocation")
	local t0 = os.clock()
	while not spawn and os.clock() - t0 < 60 do
		task.wait(0.5)
		spawn = Workspace:FindFirstChildOfClass("SpawnLocation")
	end
	-- Wait until CityBuilder has moved the spawn inside the Starter House.
	t0 = os.clock()
	while spawn and (Vector3.new(spawn.Position.X, 0, spawn.Position.Z) - Vector3.new(HOUSE_X, 0, HOUSE_Z)).Magnitude > 3 and os.clock() - t0 < 60 do
		task.wait(0.5)
	end
	if spawn then
		return spawn.Position.Y - 0.25 -- interior floor top = floorY + 0.2
	end
	return 0.2
end

local function buildTutorialBoard()
	if Workspace:FindFirstChild("TutorialCircuitBoard") then
		boardModel = Workspace:FindFirstChild("TutorialCircuitBoard") :: Model
		return
	end
	local floorY = findFloorY()
	-- Board faces -X (into the room). Local axes of baseCF: +Z points into the room? We use
	-- CFrame.lookAt so the front face (LookVector) points toward the room centre (-X world).
	local pos = Vector3.new(HOUSE_X + BOARD_LOCAL_X, floorY + BOARD_HEIGHT_ABOVE_FLOOR, HOUSE_Z + BOARD_LOCAL_Z)
	local baseCF = CFrame.lookAt(pos, pos + Vector3.new(-1, 0, 0))

	local model = Instance.new("Model")
	model.Name = "TutorialCircuitBoard"

	-- Brushed-steel enclosure + slightly inset back plate
	local enclosure = boardPart(model, "Enclosure", Vector3.new(5.2, 4.4, 0.5), baseCF, COL_STEEL, Enum.Material.Metal, true)
	boardPart(model, "EnclosureFrame", Vector3.new(5.5, 4.7, 0.25), baseCF * CFrame.new(0, 0, 0.2), COL_STEEL_DARK, Enum.Material.Metal, false)
	-- Four corner screws
	for _, sx in ipairs({ -1, 1 }) do
		for _, sy in ipairs({ -1, 1 }) do
			local screw = boardPart(model, "CornerScrew", Vector3.new(0.12, 0.22, 0.22), baseCF * CFrame.new(sx * 2.4, sy * 2.0, -0.27) * CFrame.Angles(0, math.rad(90), 0), COL_STEEL_DARK, Enum.Material.Metal)
			screw.Shape = Enum.PartType.Cylinder
		end
	end

	-- Green PCB board on the front face (front face is local -Z of baseCF because LookVector = -Z)
	local pcb = boardPart(model, "PCB", Vector3.new(4.6, 3.2, 0.08), baseCF * CFrame.new(0, -0.25, -0.29), COL_PCB, Enum.Material.SmoothPlastic)

	-- Copper trace strips running across the PCB
	for i, ty in ipairs({ 0.55, 0.05, -0.45, -0.95 }) do
		boardPart(model, "CopperTrace" .. i, Vector3.new(2.2, 0.07, 0.02), baseCF * CFrame.new(-0.1, ty - 0.25 + 0.25, -0.345), COL_COPPER, Enum.Material.Metal)
	end

	-- Colour-coded screw terminals along the bottom of the PCB: L Brown, N Blue, E Green/Yellow, SW Amber
	local terminals = {
		{ id = "L", col = COL_BROWN },
		{ id = "N", col = COL_BLUE },
		{ id = "E", col = COL_EARTH_GREEN },
		{ id = "SW", col = COL_AMBER },
	}
	for i, t in ipairs(terminals) do
		local tx = -1.65 + (i - 1) * 1.1
		boardPart(model, "Terminal_" .. t.id, Vector3.new(0.7, 0.55, 0.18), baseCF * CFrame.new(tx, -1.35, -0.38), Color3.fromRGB(236, 236, 232), Enum.Material.SmoothPlastic)
		boardPart(model, "TerminalColour_" .. t.id, Vector3.new(0.7, 0.14, 0.2), baseCF * CFrame.new(tx, -1.1, -0.39), t.col, Enum.Material.SmoothPlastic)
		if t.id == "E" then
			-- Green/Yellow earth: add yellow stripes beside the green band
			boardPart(model, "TerminalEarthStripe", Vector3.new(0.16, 0.14, 0.21), baseCF * CFrame.new(tx, -1.1, -0.395), COL_EARTH_YELLOW, Enum.Material.SmoothPlastic)
		end
		local screw = boardPart(model, "TerminalScrew_" .. t.id, Vector3.new(0.1, 0.2, 0.2), baseCF * CFrame.new(tx, -1.42, -0.49) * CFrame.Angles(0, math.rad(90), 0), COL_STEEL, Enum.Material.Metal)
		screw.Shape = Enum.PartType.Cylinder
	end

	-- Status LED (top-right of the enclosure): soft amber until wired, emerald green after.
	local led = boardPart(model, "StatusLED", Vector3.new(0.26, 0.26, 0.26), baseCF * CFrame.new(2.0, 1.8, -0.36), COL_AMBER, Enum.Material.Neon)
	led.Shape = Enum.PartType.Ball
	local ledLight = Instance.new("PointLight")
	ledLight.Name = "StatusLEDLight"
	ledLight.Color = COL_AMBER
	ledLight.Brightness = 0.6
	ledLight.Range = 5
	ledLight.Shadows = false
	ledLight.Parent = led

	-- Small engraved title plate (top-left)
	local plate = boardPart(model, "TitlePlate", Vector3.new(2.6, 0.42, 0.04), baseCF * CFrame.new(-0.8, 1.8, -0.28), COL_STEEL_DARK, Enum.Material.Metal)
	local sg = Instance.new("SurfaceGui")
	sg.Name = "TitleGui"
	sg.Face = Enum.NormalId.Front -- Front = local -Z = facing the room
	sg.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	sg.PixelsPerStud = 50
	sg.Parent = plate
	local title = Instance.new("TextLabel")
	title.Size = UDim2.fromScale(1, 1)
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBold
	title.TextScaled = true
	title.TextColor3 = Color3.fromRGB(232, 236, 242)
	title.Text = "TRAINING BOARD · BS 7671"
	title.Parent = sg

	-- ProximityPrompt: [E] Wire Circuit Board
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "WireCircuitPrompt"
	prompt.ActionText = "Wire Circuit Board"
	prompt.ObjectText = "Tutorial Circuit Board"
	prompt.KeyboardKeyCode = Enum.KeyCode.E
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = PROMPT_MAX_DISTANCE
	prompt.RequiresLineOfSight = false
	prompt.Parent = pcb

	model.PrimaryPart = enclosure
	model.Parent = Workspace
	model:SetAttribute("BoardPosition", pos)

	boardModel = model
	boardPrompt = prompt
	boardAnchor = pcb
end

buildTutorialBoard()

--------------------------------------------------------------------------------
-- Per-player tutorial state
--------------------------------------------------------------------------------
local playerCompleted: { [Player]: boolean } = {}
local lastRequestAt: { [Player]: number } = {}

local function setCompletedAttribute(player: Player, completed: boolean)
	player:SetAttribute("CompletedTutorial", completed)
	playerCompleted[player] = completed
end

local function sendState(player: Player)
	TutorialStateChanged:FireClient(player, {
		action = "State",
		completed = playerCompleted[player] == true,
		boardPosition = if boardAnchor then boardAnchor.Position else nil,
	})
end

local function initPlayerTutorial(player: Player)
	player:SetAttribute("TutorialDataLoaded", false)
	player:SetAttribute("CompletedTutorial", false)

	-- Wait for TradeBoardService to finish loading the saved profile (max 20 s).
	local t0 = os.clock()
	while player.Parent == Players and profileCall("IsLoaded", player) ~= true and os.clock() - t0 < 20 do
		task.wait(0.25)
	end
	if player.Parent ~= Players then
		return
	end

	local completed = profileCall("Get", player) == true
	if not completed and readBackupCompleted(player) then
		completed = true
	end
	setCompletedAttribute(player, completed)
	player:SetAttribute("TutorialDataLoaded", true)
	sendState(player)
end

Players.PlayerAdded:Connect(function(player: Player)
	task.spawn(initPlayerTutorial, player)
end)
for _, p in ipairs(Players:GetPlayers()) do
	task.spawn(initPlayerTutorial, p)
end
Players.PlayerRemoving:Connect(function(player: Player)
	playerCompleted[player] = nil
	lastRequestAt[player] = nil
end)

--------------------------------------------------------------------------------
-- Prompt: open the wiring UI for this player only (if they still need the tutorial)
--------------------------------------------------------------------------------
if boardPrompt then
	(boardPrompt :: ProximityPrompt).Triggered:Connect(function(player: Player)
		if player:GetAttribute("TutorialDataLoaded") ~= true then
			return
		end
		if playerCompleted[player] == true then
			return
		end
		TutorialStateChanged:FireClient(player, { action = "OpenBoard" })
	end)
end

--------------------------------------------------------------------------------
-- Completion request: validate, save, reward
--------------------------------------------------------------------------------
local function isNearBoard(player: Player): boolean
	local char = player.Character
	local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
	if not hrp or not hrp:IsA("BasePart") or not boardAnchor then
		return false
	end
	return (hrp.Position - boardAnchor.Position).Magnitude <= COMPLETE_MAX_DISTANCE
end

local function wiringIsCorrect(connections: any): boolean
	if type(connections) ~= "table" then
		return false
	end
	for _, id in ipairs(REQUIRED_TERMINALS) do
		if connections[id] ~= id then
			return false
		end
	end
	return true
end

TutorialCompleteRequest.OnServerEvent:Connect(function(player: Player, connections: any)
	-- Basic anti-spam
	local now = os.clock()
	if lastRequestAt[player] and now - lastRequestAt[player] < 1 then
		return
	end
	lastRequestAt[player] = now

	if player:GetAttribute("TutorialDataLoaded") ~= true or playerCompleted[player] == true then
		return
	end
	if not wiringIsCorrect(connections) or not isNearBoard(player) then
		TutorialStateChanged:FireClient(player, { action = "Rejected" })
		return
	end

	local newly, cash, xp = profileCall("Complete", player)
	if newly == nil then
		-- Profile API missing: still complete the tutorial for this session.
		newly, cash, xp = true, 0, 0
	end
	setCompletedAttribute(player, true)
	task.spawn(writeBackupCompleted, player)

	TutorialStateChanged:FireClient(player, {
		action = "Completed",
		cash = cash or 0,
		xp = xp or 0,
	})
end)

-- MOD-28 loading-screen milestone: tutorial circuit board + remotes are built
Workspace:SetAttribute("TradesTutorialReady", true)

print("[Trades] TutorialService ready (first-login Circuit Board tutorial).")
