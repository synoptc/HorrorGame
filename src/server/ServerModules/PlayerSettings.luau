--[=[
	PlayerSettings
	Job: Saves what a player picks in the settings menu. The client's values are never trusted: they go through
	SettingsRules.Clean, so only known, valid values reach their profile.
	Public: PlayerSettings.Start()
]=]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local SettingsRules = require(Shared:WaitForChild("SharedModules"):WaitForChild("SettingsRules"))
local SaveSettings = require(Shared:WaitForChild("Events"):WaitForChild("ServerIncoming"):WaitForChild("SaveSettings")):Server()

local serverModules = ServerScriptService:WaitForChild("Server"):WaitForChild("ServerModules")
local DataServer = require(serverModules:WaitForChild("DataServer"))

-- The client already waits between saves, so this only stops someone flooding it.
local MIN_GAP = 0.5

-- Profiles keep a copy of the defaults, so a changed default never reaches them by itself.
-- Version 1: everyone's Volume was the old default of 100, from before the menu could change it, so it moves to the new one.
-- Version 2: the Sensitivity setting was removed, so its saved value goes. Clean keeps only the settings that exist.
local SETTINGS_VERSION = 2

local PlayerSettings = {}

local lastSave: { [Player]: number } = setmetatable({}, { __mode = "k" }) :: any
local waiting: { [Player]: any } = {}

local function save(player: Player, raw: any)
	lastSave[player] = os.clock()
	local profile = DataServer.GetProfile(player)
	if profile then
		-- ProfileStore saves it with its next auto-save, or when they leave.
		profile.Data.Settings = SettingsRules.Clean(raw)
	end
end

function PlayerSettings.Start()
	-- Runs before their client gets the data, so it only ever sees cleaned settings.
	DataServer.Loaded:Connect(function(_player: Player, profile: any)
		if profile.Data.SettingsVersion < SETTINGS_VERSION then
			if profile.Data.SettingsVersion < 1 then
				profile.Data.Settings.Volume = SettingsRules.Defaults.Volume
			end
			profile.Data.Settings = SettingsRules.Clean(profile.Data.Settings)
			profile.Data.SettingsVersion = SETTINGS_VERSION
		end
	end)

	SaveSettings:On(function(player: Player, raw: any)
		-- Too soon after the last one: keep only the newest, and save it when the gap's up, so a change is never lost.
		local wait = MIN_GAP - (os.clock() - (lastSave[player] or 0))
		if wait <= 0 then
			save(player, raw)
			return
		end
		local alreadyWaiting = waiting[player] ~= nil
		waiting[player] = raw
		if not alreadyWaiting then
			task.delay(wait, function()
				local newest = waiting[player]
				waiting[player] = nil
				save(player, newest)
			end)
		end
	end)
end

return PlayerSettings
