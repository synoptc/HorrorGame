--[=[
	PlayAgain (client to server)
	Job: A caught player pressed Play Again on "It got you".
	Checks: carries nothing. The server only listens once the run's over (RunLoop), with a short cooldown.
]=]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Packages = ReplicatedStorage.Packages

local red = require(Packages.Red)

return red.Event("PlayAgain", function(...)
	-- Red ignores what a check returns, so it throws on anything it shouldn't carry.
	assert(select("#", ...) == 0, "PlayAgain carries nothing")
end)
