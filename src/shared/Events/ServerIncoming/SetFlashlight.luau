--[=[
	SetFlashlight (client to server)
	Job: The player switched their flashlight on or off, so teammates see the same thing.
	Checks: must be a boolean; the server checks they're in the run.
]=]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Packages = ReplicatedStorage.Packages

local red = require(Packages.Red)
local Guard = require(Packages.Guard)

return red.Event("SetFlashlight", function(on: boolean)
	return Guard.Boolean(on)
end)
