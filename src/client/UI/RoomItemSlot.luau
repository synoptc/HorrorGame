--[=[
	RoomItemSlot
	Job: Puts what a puzzle room has given you in the toolbar's second slot, like Shell Game's key. The server says what
	you're holding with your RoomItem attribute ("Key"), and takes it away when it's used or lost. The slot lights up
	and shows the item's name as it arrives.
	Public: RoomItemSlot.Connect(toolbar)
]=]

local Players = game:GetService("Players")

local RoomItemSlot = {}

local SLOT = 2

function RoomItemSlot.Connect(toolbar: any)
	local player = Players.LocalPlayer
	local function show()
		local item = player:GetAttribute("RoomItem")
		if type(item) == "string" and item ~= "" then
			toolbar.SetItem(SLOT, { Name = item, On = true, Icon = item })
		else
			toolbar.SetItem(SLOT, nil)
		end
	end
	player:GetAttributeChangedSignal("RoomItem"):Connect(show)
	show()
end

return RoomItemSlot
