--[=[
	HitButton (client to server)
	Job: The player hit one of Whack Panel's buttons (puzzle room 5), by its Index. Their own client works out which
	button they aimed at. A ClickDetector can't do it: Roblox ignores them while a Tool is held, and the flashlight
	nearly always is.
	Checks: a whole number from 1 to 9. The room checks the rest (ServerModules/PuzzleRooms/WhackPanel): alive, close
	enough to the panel, and the button was lit when they saw it.
]=]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Packages = ReplicatedStorage.Packages

local red = require(Packages.Red)
local Guard = require(Packages.Guard)

local isButton = Guard.NumberMinMax(0, 10)

return red.Event("HitButton", function(index: number)
	return isButton(Guard.Integer(index))
end)
