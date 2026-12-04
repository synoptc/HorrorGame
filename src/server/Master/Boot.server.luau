--[=[
	Boot
	Job: The one server script. Starts everything in order: the world's settings, saved data, then the game itself (the
	endless corridor with its puzzle rooms, the creature, and the loop that starts a new run once everyone's caught).
]=]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local serverModules = ServerScriptService:WaitForChild("Server"):WaitForChild("ServerModules")

local GameSettings = require(ReplicatedStorage.Shared.SharedModules.GameSettings)

-- Every character Roblox makes, first join and respawns alike, copies its jump from StarterPlayer, so it's set before
-- anyone spawns.
game:GetService("StarterPlayer").CharacterJumpHeight = GameSettings.Player.JumpHeight

local WorldSetup = require(serverModules.WorldSetup)
WorldSetup.RegisterCollisionGroups()
WorldSetup.ShareUITemplates()

require(serverModules.DataServer).Start()
require(serverModules.PlayerSettings).Start()
require(serverModules.Flashlight).Start()
require(serverModules.EndlessCorridor).Start()
require(serverModules.Creature).Start()
require(serverModules.RunLoop).Start()
