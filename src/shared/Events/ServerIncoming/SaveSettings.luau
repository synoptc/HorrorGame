--[=[
	SaveSettings (client to server)
	Job: The player changed something in the settings menu.
	Checks: must be a table; the server rebuilds it through SettingsRules.Clean, so only known, valid values are saved.
]=]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Packages = ReplicatedStorage.Packages

local red = require(Packages.Red)

return red.Event("SaveSettings", function(settings: any)
	assert(type(settings) == "table", "Settings must be a table")
	return settings
end)
