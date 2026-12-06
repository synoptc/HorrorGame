--[=[
	PuzzleRoomEffects
	Job: Starts every puzzle room's effects on this client. A room's server script (ServerModules/PuzzleRooms) only sets
	attributes on the room's parts, and its module in RoomEffects, with the same name, moves, lights and sounds them, so
	everything is smooth on every screen with no network traffic while it moves. RoomEffects/Common holds what they share.
	Public: PuzzleRoomEffects.Init()
]=]

local PuzzleRoomEffects = {}

-- One module per room in RoomEffects, named like the room's server script.
local ROOMS = { "SpringLevers", "StopTheLight", "ConveyorGrab", "CrumblePath", "WhackPanel", "ColorCall", "ShellGame" }

function PuzzleRoomEffects.Init()
	local folder = script.Parent:WaitForChild("RoomEffects")
	for _, name in ROOMS do
		require(folder:WaitForChild(name)).Init()
	end
end

return PuzzleRoomEffects
