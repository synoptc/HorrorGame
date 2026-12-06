--[=[
	ClientStartup
	Job: The one client script. Starts first person, the flashlight, footsteps and the background sound, the corridor and
	rooms' effects, the creature and the UI, so every listener is set. Then it tells the server this client is ready (ClientReady), because Red drops events
	that arrive before a listener exists.
]=]

if not game:IsLoaded() then
	game.Loaded:Wait()
end

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")

local client = script.Parent
local Run = client:WaitForChild("Run")
local UI = client:WaitForChild("UI")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameSettings = require(Shared:WaitForChild("SharedModules"):WaitForChild("GameSettings"))

local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")

-- RunHUD in StarterGui is the UI's design. Roblox copies it in on every spawn, but the game draws its own live copy
-- (UIController), so Roblox's copy stays hidden. So does Roblox's backpack bar: the toolbar takes its place.
local function hideDesign(child: Instance)
	if child.Name == "RunHUD" and child:IsA("ScreenGui") then
		child.Enabled = false
	end
end
playerGui.ChildAdded:Connect(hideDesign)
for _, child in playerGui:GetChildren() do
	hideDesign(child)
end
StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false)

require(Run:WaitForChild("FirstPerson")).Init()
require(Run:WaitForChild("Flashlight")).Init(not GameSettings.UI.Toolbar)
require(Run:WaitForChild("Footsteps")).Init()
require(Run:WaitForChild("Ambience")).Init()
require(Run:WaitForChild("CorridorDoors")).Init()
require(Run:WaitForChild("CorridorLights")).Init()
require(Run:WaitForChild("PuzzleRoomEffects")).Init()
require(Run:WaitForChild("Creature")).Init()
require(UI:WaitForChild("Panels"):WaitForChild("ProximityPrompts")).Init()
require(UI:WaitForChild("UIController")).Start(playerGui)

-- Everything is listening. Tell the server.
require(Shared:WaitForChild("Events"):WaitForChild("ServerIncoming"):WaitForChild("ClientReady")):Client():Fire()
