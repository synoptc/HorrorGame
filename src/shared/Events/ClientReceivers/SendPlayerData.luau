--[=[
	SendPlayerData (server to client)
	Job: Sends the player's saved data to their client, once it has loaded and the client is ready (ClientReady).
]=]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Packages = ReplicatedStorage.Packages

local red = require(Packages.Red)

return red.Event("SendPlayerData", function(...)
	return ...
end)
