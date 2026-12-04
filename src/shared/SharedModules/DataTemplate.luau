--!strict
--[=[
	DataTemplate
	Job: What a new player's saved data looks like. ProfileStore fills in anything missing from an older save.
	Public: the table below
]=]

local SettingsRules = require(script.Parent.SettingsRules)

return {
	LastPlayed = 0, -- Unix time.
	TimePlayed = 0, -- Seconds, over every session.

	-- The settings menu.
	Settings = SettingsRules.Defaults,
	-- Which one-time fixes these settings have had. See server PlayerSettings.
	SettingsVersion = 0,
}
