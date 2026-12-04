--[=[
	Flashlight
	Job: Gives every player the flashlight when they join, from ServerStorage.Items. A respawn empties the Backpack, so
	if theirs ever goes away they get another. It also remembers whether it's on, for everyone else's view. The light
	itself is drawn by each client (client/Run/Flashlight), so it can fade in smoothly.
	Public: Flashlight.Start()
]=]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameSettings = require(Shared:WaitForChild("SharedModules").GameSettings)
local SetFlashlight = require(Shared:WaitForChild("Events").ServerIncoming.SetFlashlight):Server()

local SETTINGS = GameSettings.Flashlight

-- Well under the client's own gap, so a fair press never gets dropped.
local SERVER_GAP = 0.05

local Flashlight = {}

local template: Tool? = nil
local states: { [Player]: any } = {}

local function flashlightIn(home: Instance?): Tool?
	if not home then
		return nil
	end
	for _, child in home:GetChildren() do
		if child:IsA("Tool") and child:HasTag(SETTINGS.Tag) then
			return child
		end
	end
	return nil
end

local function findTool(player: Player): Tool?
	return flashlightIn(player.Character) or flashlightIn(player:FindFirstChildOfClass("Backpack"))
end

local function makeTool(state: any): Tool
	local tool = (template :: Tool):Clone()
	tool.CanBeDropped = false
	tool:AddTag(SETTINGS.Tag)
	tool:SetAttribute("On", state.On)
	for _, item in tool:GetDescendants() do
		if item:IsA("BasePart") then
			-- It's only there to be seen: no weight, and nothing in the world can notice it.
			item.CanCollide = false
			item.CanTouch = false
			item.CanQuery = false
			item.Massless = true
			item.CastShadow = false
		elseif item:IsA("Light") then
			item.Enabled = false
		elseif item:IsA("Sound") then
			item.RollOffMaxDistance = SETTINGS.ClickHearDistance
		end
	end
	local source = tool:FindFirstChild("Light")
	for name, numbers in { Beam = SETTINGS.Beam, Spill = SETTINGS.Spill } do
		local light = source and source:FindFirstChild(name)
		if light then
			light.Range = numbers.Range
			light.Angle = numbers.Angle
			light.Brightness = numbers.Brightness
		end
	end
	return tool
end

local function ensure(player: Player)
	local state = states[player]
	local backpack = player:FindFirstChildOfClass("Backpack")
	if not state or not template or not backpack or player.Parent ~= Players or findTool(player) then
		return
	end
	local tool = makeTool(state)
	tool.AncestryChanged:Connect(function()
		if not tool:IsDescendantOf(game) then
			task.defer(ensure, player)
		end
	end)
	tool.Parent = backpack
end

local function onPlayerAdded(player: Player)
	if states[player] then
		return
	end
	states[player] = { On = false, LastPress = 0 }
	-- A new character can leave the old one holding the last flashlight, and a death replaces the Backpack.
	player.CharacterAdded:Connect(function()
		task.defer(ensure, player)
	end)
	player.ChildAdded:Connect(function(child: Instance)
		if child:IsA("Backpack") then
			ensure(player)
		end
	end)
	ensure(player)
end

function Flashlight.Start()
	local items = ServerStorage:FindFirstChild("Items")
	local found = items and items:FindFirstChild("Flashlight")
	if found and found:IsA("Tool") then
		template = found
	else
		warn("[Flashlight] No Tool at ServerStorage.Items.Flashlight, so nobody gets a flashlight.")
	end

	SetFlashlight:On(function(player: Player, on: boolean)
		local state = states[player]
		if not state then
			return
		end
		local t = os.clock()
		if t - state.LastPress < SERVER_GAP then
			return
		end
		state.LastPress = t
		state.On = on
		local tool = findTool(player)
		if tool then
			tool:SetAttribute("On", on)
		end
	end)

	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(function(player: Player)
		states[player] = nil
	end)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end
end

return Flashlight
