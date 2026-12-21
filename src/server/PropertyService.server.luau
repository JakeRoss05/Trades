--!strict
-- PropertyService.server.luau
-- Server-authoritative property purchases, tier unlocks, passive maintenance retainers,
-- DataStore persistence, and visitable 3D owner/company nameplate signage in the shared city.

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapCatalog = require(Shared:WaitForChild("MapCatalog"))
local PropertyCatalog = require(Shared:WaitForChild("PropertyCatalog"))
local TradeJobsCatalog = require(Shared:WaitForChild("TradeJobsCatalog"))

local RETAINER_INTERVAL_SECONDS = 120 -- Pays passive maintenance retainers every 2 minutes of play

local ownedByUserId: { [number]: { [string]: boolean } } = {}

local propDataStore: DataStore? = nil
do
	local ok, ds = pcall(function()
		return DataStoreService:GetDataStore("TradesPlayerProperties_v1")
	end)
	if ok then
		propDataStore = ds
	end
end

local function getOrCreateRemotes(): Folder
	local existing = ReplicatedStorage:FindFirstChild("Remotes")
	if existing and existing:IsA("Folder") then
		return existing
	end
	local folder = Instance.new("Folder")
	folder.Name = "Remotes"
	folder.Parent = ReplicatedStorage
	return folder
end

local function ensureRemote<T>(parent: Instance, className: string, name: string): T
	local found = parent:FindFirstChild(name)
	if found and found:IsA(className) then
		return found :: any
	end
	local inst = Instance.new(className)
	inst.Name = name
	inst.Parent = parent
	return inst :: any
end

local Remotes = getOrCreateRemotes()
local PurchaseProperty = ensureRemote(Remotes, "RemoteFunction", "PurchaseProperty") :: RemoteFunction
local GetOwnedProperties = ensureRemote(Remotes, "RemoteFunction", "GetOwnedProperties") :: RemoteFunction
local PropertyUpdated = ensureRemote(Remotes, "RemoteEvent", "PropertyUpdated") :: RemoteEvent

local function getHighestOwnedTier(userId: number): number
	local owned = ownedByUserId[userId]
	if not owned then
		return 1
	end
	local highest = 1
	for propId, isOwned in pairs(owned) do
		if isOwned then
			local def = PropertyCatalog.GetById(propId)
			if def and def.tier > highest then
				highest = def.tier
			end
		end
	end
	return highest
end

local function formatPlayerSubtitle(player: Player): string
	local lv = tonumber(player:GetAttribute("TradesLevel")) or 1
	local rank = tostring(player:GetAttribute("TradesRank") or TradeJobsCatalog.GetRankForLevel(lv))
	local branchId = player:GetAttribute("SelectedBranch")
	if type(branchId) == "string" and branchId ~= "" then
		local b = TradeJobsCatalog.GetBranch(branchId)
		if b then
			return string.format("Lv. %d · %s · %s", lv, rank, b.name)
		end
	end
	return string.format("Lv. %d · %s", lv, rank)
end

--------------------------------------------------------------------------------
-- 3D Owner / Company Nameplate Signage & Visitable Property Plots
--------------------------------------------------------------------------------
type SignageHandles = {
	titleLabels: { TextLabel },
	subLabels: { TextLabel },
	accentFrames: { Frame },
	prompt: ProximityPrompt?,
}

local starterSignage: SignageHandles? = nil
local plotSignage: { [string]: SignageHandles } = {}

local PLOT_LOCATIONS: { { id: string, pos: Vector3, yawDeg: number } } = {
	{ id = "lockup_garage", pos = Vector3.new(-46, 0, 88), yawDeg = 90 },
	{ id = "workshop_office", pos = Vector3.new(44, 0, 48), yawDeg = -90 },
	{ id = "commercial_depot", pos = Vector3.new(-126, 0, 142), yawDeg = 90 },
	{ id = "engineering_hq", pos = Vector3.new(-190, 0, 96), yawDeg = 90 },
}

local function makeSignFace(parent: Instance, face: Enum.NormalId, titleText: string, subText: string): (TextLabel, TextLabel, Frame)
	local gui = Instance.new("SurfaceGui")
	gui.Name = "SignGui_" .. face.Name
	gui.Face = face
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 36
	gui.LightInfluence = 0.25
	gui.Parent = parent

	local bg = Instance.new("Frame")
	bg.Size = UDim2.fromScale(1, 1)
	bg.BackgroundColor3 = Color3.fromRGB(16, 20, 28)
	bg.BorderSizePixel = 0
	bg.Parent = gui

	local bar = Instance.new("Frame")
	bar.Name = "Accent"
	bar.Size = UDim2.new(1, 0, 0, 10)
	bar.BackgroundColor3 = Color3.fromRGB(245, 184, 46)
	bar.BorderSizePixel = 0
	bar.Parent = bg

	local title = Instance.new("TextLabel")
	title.Name = "Title"
	title.BackgroundTransparency = 1
	title.Position = UDim2.new(0, 14, 0, 16)
	title.Size = UDim2.new(1, -28, 0.48, -10)
	title.Font = Enum.Font.GothamBlack
	title.TextScaled = true
	title.TextColor3 = Color3.fromRGB(244, 247, 252)
	title.Text = titleText
	title.Parent = bg

	local sub = Instance.new("TextLabel")
	sub.Name = "Sub"
	sub.BackgroundTransparency = 1
	sub.Position = UDim2.new(0, 14, 0.56, 0)
	sub.Size = UDim2.new(1, -28, 0.36, 0)
	sub.Font = Enum.Font.GothamBold
	sub.TextScaled = true
	sub.TextColor3 = Color3.fromRGB(245, 184, 46)
	sub.Text = subText
	sub.Parent = bg

	return title, sub, bar
end

local function makeSignBillboard(adornee: BasePart, titleText: string, subText: string): (TextLabel, TextLabel, Frame)
	local bb = Instance.new("BillboardGui")
	bb.Name = "PropertyBillboard"
	bb.Adornee = adornee
	bb.Size = UDim2.fromOffset(230, 50)
	bb.StudsOffset = Vector3.new(0, 3.0, 0)
	bb.MaxDistance = 80
	bb.AlwaysOnTop = false
	bb.LightInfluence = 0
	bb.Parent = adornee

	local pill = Instance.new("Frame")
	pill.Size = UDim2.fromScale(1, 1)
	pill.BackgroundColor3 = Color3.fromRGB(14, 18, 26)
	pill.BackgroundTransparency = 0.16
	pill.BorderSizePixel = 0
	pill.Parent = bb

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 10)
	corner.Parent = pill

	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(255, 255, 255)
	stroke.Transparency = 0.78
	stroke.Thickness = 1
	stroke.Parent = pill

	local accent = Instance.new("Frame")
	accent.Size = UDim2.new(0, 4, 1, -12)
	accent.Position = UDim2.fromOffset(6, 6)
	accent.BackgroundColor3 = Color3.fromRGB(245, 184, 46)
	accent.BorderSizePixel = 0
	accent.Parent = pill
	local ac = Instance.new("UICorner")
	ac.CornerRadius = UDim.new(0, 2)
	ac.Parent = accent

	local title = Instance.new("TextLabel")
	title.BackgroundTransparency = 1
	title.Position = UDim2.fromOffset(16, 5)
	title.Size = UDim2.new(1, -22, 0, 20)
	title.Font = Enum.Font.GothamBold
	title.TextSize = 13
	title.TextColor3 = Color3.fromRGB(244, 247, 252)
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextTruncate = Enum.TextTruncate.AtEnd
	title.Text = titleText
	title.Parent = pill

	local sub = Instance.new("TextLabel")
	sub.BackgroundTransparency = 1
	sub.Position = UDim2.fromOffset(16, 25)
	sub.Size = UDim2.new(1, -22, 0, 18)
	sub.Font = Enum.Font.GothamMedium
	sub.TextSize = 11
	sub.TextColor3 = Color3.fromRGB(245, 184, 46)
	sub.TextXAlignment = Enum.TextXAlignment.Left
	sub.TextTruncate = Enum.TextTruncate.AtEnd
	sub.Text = subText
	sub.Parent = pill

	return title, sub, accent
end

local function applySignText(handles: SignageHandles, titleText: string, subText: string, accentCol: Color3)
	for _, lbl in ipairs(handles.titleLabels) do
		lbl.Text = titleText
	end
	for _, lbl in ipairs(handles.subLabels) do
		lbl.Text = subText
	end
	for _, f in ipairs(handles.accentFrames) do
		f.BackgroundColor3 = accentCol
	end
end

local function findPropertyOwnerInLobby(propId: string): Player?
	for _, p in ipairs(Players:GetPlayers()) do
		local owned = ownedByUserId[p.UserId]
		if owned and owned[propId] then
			return p
		end
	end
	return nil
end

local function refreshAllPropertySignage()
	local livePlayers = Players:GetPlayers()
	if starterSignage then
		if #livePlayers == 0 then
			applySignText(starterSignage, "Oakwood Starter Flat", "Open to Visitors", Color3.fromRGB(245, 184, 46))
		elseif #livePlayers == 1 then
			local p = livePlayers[1]
			applySignText(
				starterSignage,
				p.DisplayName .. "'s Flat",
				formatPlayerSubtitle(p) .. " · Open to Visitors",
				Color3.fromRGB(64, 198, 128)
			)
		else
			local lead = livePlayers[1]
			applySignText(
				starterSignage,
				string.format("%s's Flat (+%d)", lead.DisplayName, #livePlayers - 1),
				formatPlayerSubtitle(lead) .. " · Open to Visitors",
				Color3.fromRGB(64, 198, 128)
			)
		end
	end

	for propId, handles in pairs(plotSignage) do
		local def = PropertyCatalog.GetById(propId)
		if not def then
			continue
		end
		local owner = findPropertyOwnerInLobby(propId)
		if owner then
			applySignText(
				handles,
				owner.DisplayName .. "'s " .. def.name,
				formatPlayerSubtitle(owner) .. " · Open to Visitors",
				Color3.fromRGB(64, 198, 128)
			)
			if handles.prompt then
				handles.prompt.ActionText = "Visit " .. owner.DisplayName .. "'s Property"
				handles.prompt.ObjectText = def.name
			end
		else
			applySignText(
				handles,
				def.name,
				string.format("For Sale · £%d · Open Plot", def.cost),
				Color3.fromRGB(245, 184, 46)
			)
			if handles.prompt then
				handles.prompt.ActionText = "Inspect Property Plot"
				handles.prompt.ObjectText = def.name
			end
		end
	end
end

-- Verify a property plot coordinate is clear of city buildings and road asphalt;
-- if an obstacle is within the 18-stud pad radius, spiral outward to the nearest open lot.
local function findClearPlotPosition(preferred: Vector3): Vector3
	local city = Workspace:FindFirstChild("TradesCity")
	local buildings = city and city:FindFirstChild("Buildings")
	local function isClear(x: number, z: number): boolean
		local centreDist, roadHalfW = MapCatalog.GetNearestRoadInfo(x, z)
		if (centreDist - roadHalfW) < 16 then
			return false
		end
		if buildings then
			local y = MapCatalog.GetTerrainHeight(x, z)
			local op = OverlapParams.new()
			op.FilterType = Enum.RaycastFilterType.Include
			op.FilterDescendantsInstances = { buildings }
			local hits = Workspace:GetPartBoundsInBox(CFrame.new(x, y + 10, z), Vector3.new(30, 36, 30), op)
			if #hits > 0 then
				return false
			end
		end
		return true
	end
	if isClear(preferred.X, preferred.Z) then
		return preferred
	end
	for radius = 24, 120, 16 do
		for step = 0, 11 do
			local angle = (step / 12) * math.pi * 2
			local cx = preferred.X + math.cos(angle) * radius
			local cz = preferred.Z + math.sin(angle) * radius
			if isClear(cx, cz) then
				return Vector3.new(cx, 0, cz)
			end
		end
	end
	return preferred
end

local function setupVisitableProperties()
	local waited = 0
	while ReplicatedStorage:GetAttribute("CityReady") ~= true and waited < 120 do
		waited += task.wait(0.1)
	end

	-- 1. Starter House: ensure open walk-in doorway & attach 3D Owner Nameplate over front door
	local buildings = Workspace:FindFirstChild("CityBuildings")
	local starterHouse = (if buildings then buildings:FindFirstChild("StarterHouse") else nil)
		or Workspace:FindFirstChild("StarterHouse")
	if starterHouse and starterHouse:IsA("Model") then
		for _, partName in ipairs({ "OpenDoorLeaf", "DoorFrameTop" }) do
			local p = starterHouse:FindFirstChild(partName)
			if p and p:IsA("BasePart") then
				p.CanCollide = false
			end
		end

		local header = starterHouse:FindFirstChild("FrontDoorHeader")
		if header and header:IsA("BasePart") then
			local oldPlate = starterHouse:FindFirstChild("OwnerNameplate")
			if oldPlate then
				oldPlate:Destroy()
			end
			local plate = Instance.new("Part")
			plate.Name = "OwnerNameplate"
			plate.Size = Vector3.new(0.25, 2.2, 7.6)
			plate.CFrame = header.CFrame * CFrame.new(0.75, 0, 0)
			plate.Color = Color3.fromRGB(22, 26, 34)
			plate.Material = Enum.Material.Metal
			plate.Anchored = true
			plate.CanCollide = false
			plate.Parent = starterHouse

			local t1, s1, a1 = makeSignFace(plate, Enum.NormalId.Right, "Oakwood Starter Flat", "Open to Visitors")
			local t2, s2, a2 = makeSignBillboard(plate, "Oakwood Starter Flat", "Open to Visitors")
			starterSignage = {
				titleLabels = { t1, t2 },
				subLabels = { s1, s2 },
				accentFrames = { a1, a2 },
				prompt = nil,
			}
		end
	end

	-- 2. Visitable City Property Plots for Tier 2..5 business premises
	local oldPlots = Workspace:FindFirstChild("TradesPropertyPlots")
	if oldPlots then
		oldPlots:Destroy()
	end
	local plotsFolder = Instance.new("Folder")
	plotsFolder.Name = "TradesPropertyPlots"
	plotsFolder.Parent = Workspace

	for _, spec in ipairs(PLOT_LOCATIONS) do
		local def = PropertyCatalog.GetById(spec.id)
		if not def then
			continue
		end
		local clearPos = findClearPlotPosition(spec.pos)
		local x, z = clearPos.X, clearPos.Z
		local groundY = math.max(MapCatalog.GetTerrainHeight(x, z), MapCatalog.GetRoadSurfaceY(x, z))
		local plotModel = Instance.new("Model")
		plotModel.Name = "PropertyPlot_" .. spec.id
		plotModel:SetAttribute("PropertyId", spec.id)
		plotModel:SetAttribute("VisitableProperty", true)
		plotModel.Parent = plotsFolder

		local cf = CFrame.new(x, groundY, z) * CFrame.Angles(0, math.rad(spec.yawDeg), 0)

		-- Open walk-in welcome pad (no locked doors; any player can drive/walk right in)
		local pad = Instance.new("Part")
		pad.Name = "VisitorPad"
		pad.Size = Vector3.new(12, 0.5, 10)
		pad.CFrame = cf * CFrame.new(0, 0.25, 0)
		pad.Color = Color3.fromRGB(162, 158, 150)
		pad.Material = Enum.Material.Concrete
		pad.Anchored = true
		pad.CanCollide = true
		pad.Parent = plotModel
		plotModel.PrimaryPart = pad

		-- Twin steel signpost legs + double-sided 3D owner nameplate
		for _, sx in ipairs({ -3.2, 3.2 }) do
			local post = Instance.new("Part")
			post.Name = "SignPost"
			post.Size = Vector3.new(0.45, 7.2, 0.45)
			post.CFrame = cf * CFrame.new(sx, 3.6, -4.0)
			post.Color = Color3.fromRGB(48, 54, 64)
			post.Material = Enum.Material.Metal
			post.Anchored = true
			post.CanCollide = true
			post.Parent = plotModel
		end

		local board = Instance.new("Part")
		board.Name = "OwnerSignboard"
		board.Size = Vector3.new(8.2, 3.2, 0.35)
		board.CFrame = cf * CFrame.new(0, 6.2, -4.0)
		board.Color = Color3.fromRGB(20, 24, 32)
		board.Material = Enum.Material.Metal
		board.Anchored = true
		board.CanCollide = false
		board.Parent = plotModel

		local tf, sf, af = makeSignFace(board, Enum.NormalId.Front, def.name, string.format("For Sale · £%d", def.cost))
		local tb, sb, ab = makeSignFace(board, Enum.NormalId.Back, def.name, string.format("For Sale · £%d", def.cost))
		local tbb, sbb, abb = makeSignBillboard(board, def.name, string.format("For Sale · £%d · Open Plot", def.cost))

		local prompt = Instance.new("ProximityPrompt")
		prompt.Name = "VisitPropertyPrompt"
		prompt.ActionText = "Inspect Property Plot"
		prompt.ObjectText = def.name
		prompt.KeyboardKeyCode = Enum.KeyCode.E
		prompt.HoldDuration = 0
		prompt.MaxActivationDistance = 14
		prompt.RequiresLineOfSight = false
		prompt.Parent = board

		prompt.Triggered:Connect(function(visitor: Player)
			local owner = findPropertyOwnerInLobby(spec.id)
			PropertyUpdated:FireClient(visitor, {
				event = "PropertyVisited",
				property = def,
				ownerName = if owner then owner.DisplayName else nil,
				ownerSubtitle = if owner then formatPlayerSubtitle(owner) else nil,
			})
		end)

		plotSignage[spec.id] = {
			titleLabels = { tf, tb, tbb },
			subLabels = { sf, sb, sbb },
			accentFrames = { af, ab, abb },
			prompt = prompt,
		}
	end

	refreshAllPropertySignage()
	print("[Trades] PropertyService visitable property signage ready (Starter House + 4 city plots).")
end

task.spawn(setupVisitableProperties)

--------------------------------------------------------------------------------
-- Persistence & Player Lifecycle
--------------------------------------------------------------------------------
local function savePlayerProperties(player: Player)
	if not propDataStore or player.UserId <= 0 then
		return
	end
	local owned = ownedByUserId[player.UserId]
	if not owned then
		return
	end
	local list: { string } = {}
	for propId, isOwned in pairs(owned) do
		if isOwned then
			table.insert(list, propId)
		end
	end
	pcall(function()
		(propDataStore :: DataStore):SetAsync("props_" .. tostring(player.UserId), list)
	end)
end

local function loadPlayerProperties(player: Player)
	if not propDataStore or player.UserId <= 0 then
		return
	end
	local ok, saved = pcall(function()
		return (propDataStore :: DataStore):GetAsync("props_" .. tostring(player.UserId))
	end)
	if not ok or type(saved) ~= "table" or player.Parent ~= Players then
		return
	end
	local owned = ownedByUserId[player.UserId]
	if not owned then
		owned = { oakwood_rented_flat = true }
		ownedByUserId[player.UserId] = owned
	end
	for _, propId in ipairs(saved) do
		if type(propId) == "string" and PropertyCatalog.GetById(propId) then
			owned[propId] = true
		end
	end
	player:SetAttribute("BusinessTier", getHighestOwnedTier(player.UserId))
	refreshAllPropertySignage()
end

local function initPlayerProperties(player: Player)
	if not ownedByUserId[player.UserId] then
		ownedByUserId[player.UserId] = {
			oakwood_rented_flat = true,
		}
	end
	player:SetAttribute("BusinessTier", getHighestOwnedTier(player.UserId))
	if player:GetAttribute("HomeName") == nil then
		player:SetAttribute("HomeName", "Oakwood Rented Flat")
		player:SetAttribute("RentPerWeek", 180)
		player:SetAttribute("HomeIsRented", true)
		player:SetAttribute("HomeGarageCapacity", 1)
	end

	-- Refresh 3D property signage whenever the player's rank, level, or firm branch updates
	player:GetAttributeChangedSignal("TradesLevel"):Connect(refreshAllPropertySignage)
	player:GetAttributeChangedSignal("TradesRank"):Connect(refreshAllPropertySignage)
	player:GetAttributeChangedSignal("SelectedBranch"):Connect(refreshAllPropertySignage)

	task.spawn(loadPlayerProperties, player)
	refreshAllPropertySignage()
end

Players.PlayerAdded:Connect(initPlayerProperties)
Players.PlayerRemoving:Connect(function(player: Player)
	savePlayerProperties(player)
	ownedByUserId[player.UserId] = nil
	task.defer(refreshAllPropertySignage)
end)

game:BindToClose(function()
	for _, p in ipairs(Players:GetPlayers()) do
		savePlayerProperties(p)
	end
end)

for _, player in ipairs(Players:GetPlayers()) do
	initPlayerProperties(player)
end

GetOwnedProperties.OnServerInvoke = function(player: Player)
	local owned = ownedByUserId[player.UserId] or { oakwood_rented_flat = true }
	local list: { string } = {}
	for propId, isOwned in pairs(owned) do
		if isOwned then
			table.insert(list, propId)
		end
	end
	return list
end

PurchaseProperty.OnServerInvoke = function(player: Player, propertyId: unknown)
	if typeof(propertyId) ~= "string" then
		return { ok = false, reason = "Invalid property identifier." }
	end

	local prop = PropertyCatalog.GetById(propertyId)
	if not prop then
		return { ok = false, reason = "Property not found in catalogue." }
	end

	local owned = ownedByUserId[player.UserId]
	if not owned then
		initPlayerProperties(player)
		owned = ownedByUserId[player.UserId]
	end

	if owned[prop.id] then
		return { ok = false, reason = "You already own this property." }
	end

	local leaderstats = player:FindFirstChild("leaderstats")
	local cash = if leaderstats then leaderstats:FindFirstChild("Cash") :: IntValue? else nil
	local rep = if leaderstats then leaderstats:FindFirstChild("Reputation") :: IntValue? else nil

	if not cash or not rep then
		return { ok = false, reason = "Player stats are still initialising." }
	end

	if rep.Value < prop.requiredReputation then
		return {
			ok = false,
			reason = string.format("Requires %d Reputation (you have %d).", prop.requiredReputation, rep.Value),
		}
	end

	if cash.Value < prop.cost then
		return {
			ok = false,
			reason = string.format("Insufficient funds: requires £%d (you have £%d).", prop.cost, cash.Value),
		}
	end

	cash.Value -= prop.cost
	player:SetAttribute("Cash", cash.Value)
	owned[prop.id] = true

	local newTier = getHighestOwnedTier(player.UserId)
	player:SetAttribute("BusinessTier", newTier)
	task.spawn(savePlayerProperties, player)
	refreshAllPropertySignage()

	PropertyUpdated:FireClient(player, {
		event = "PropertyPurchased",
		property = prop,
		businessTier = newTier,
	})

	return {
		ok = true,
		property = prop,
		businessTier = newTier,
	}
end

-- Passive maintenance retainer loop for players who own Tier 2+ premises
task.spawn(function()
	while true do
		task.wait(RETAINER_INTERVAL_SECONDS)
		for _, player in ipairs(Players:GetPlayers()) do
			local owned = ownedByUserId[player.UserId]
			local leaderstats = player:FindFirstChild("leaderstats")
			local cash = if leaderstats then leaderstats:FindFirstChild("Cash") :: IntValue? else nil
			if owned and cash then
				local totalRetainer = 0
				for propId, isOwned in pairs(owned) do
					if isOwned then
						local def = PropertyCatalog.GetById(propId)
						if def then
							totalRetainer += def.passiveRetainerPerCycle
						end
					end
				end
				if totalRetainer > 0 then
					cash.Value += totalRetainer
					player:SetAttribute("Cash", cash.Value)
					PropertyUpdated:FireClient(player, {
						event = "RetainerPaid",
						amount = totalRetainer,
					})
				end
			end
		end
	end
end)
