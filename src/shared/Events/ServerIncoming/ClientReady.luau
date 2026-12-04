--[=[
	ClientReady (client to server)
	Job: This client has set every listener, so it's ready for events. Red drops an event that arrives before its
	listener exists, so the server sends saved data only after this.
	Checks: carries nothing. The server ignores repeats.
]=]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Packages = ReplicatedStorage.Packages

local red = require(Packages.Red)

return red.Event("ClientReady", function(...)
	-- Red ignores what a check returns, so it throws on anything it shouldn't carry.
	assert(select("#", ...) == 0, "ClientReady carries nothing")
end)
