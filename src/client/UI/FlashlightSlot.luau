--[=[
	FlashlightSlot
	Job: Puts the flashlight in the toolbar's first slot. The slot lights up while it's in your hand, and its rays show
	while it's on. Pressing the slot takes it out or puts it away.
	Public: FlashlightSlot.OnPress(slot), .Connect(toolbar)
]=]

local Flashlight = require(script.Parent.Parent:WaitForChild("Run"):WaitForChild("Flashlight"))

local FlashlightSlot = {}

function FlashlightSlot.OnPress(slot: number)
	if slot == 1 then
		Flashlight.ToggleHeld()
	end
end

function FlashlightSlot.Connect(toolbar: any)
	local function show()
		toolbar.SetItem(1, { Name = "Flashlight", On = Flashlight.Held, Lit = Flashlight.Lit })
	end
	Flashlight.OnChanged = show
	show()
end

return FlashlightSlot
