--[=[
	TouchButtons
	Job: Puts the phone buttons that ContextActionService makes right beside Roblox's jump button, where a thumb finds
	them: RUN above it, DUCK to its left, and LIGHT, when there's no toolbar, in the corner between them. Roblox's own
	spots can overlap the jump button on a phone.
	Only on a touch screen, and only once Roblox's jump button is found. Until then the buttons stay where Roblox put them.
	Public: TouchButtons.Arrange({ Above = actionName, Left = actionName, Corner = actionName }), any of the three
]=]

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")

local Screen = require(script.Parent:WaitForChild("Foundation"):WaitForChild("Screen"))

local TouchButtons = {}

-- The space between a button and the jump button, in pixels.
local GAP = 10
-- Roblox makes the jump button a little after the game starts, and again for each new character, so it's looked for
-- again after each of these.
local LOOK_AGAIN = { 0.5, 1.5, 4 }

local function findJump(): GuiObject?
	local playerGui = Players.LocalPlayer:FindFirstChildOfClass("PlayerGui")
	local touchGui = playerGui and playerGui:FindFirstChild("TouchGui")
	local frame = touchGui and touchGui:FindFirstChild("TouchControlFrame")
	local jump = frame and frame:FindFirstChild("JumpButton")
	return if jump and jump:IsA("GuiObject") then jump else nil
end

local function place(action: string, side: string, jump: GuiObject)
	local button = ContextActionService:GetButton(action)
	local frame = button and button.Parent
	if not button or not frame or not frame:IsA("GuiObject") then
		return
	end
	local size = button.AbsoluteSize
	local jumpAt, jumpSize = jump.AbsolutePosition, jump.AbsoluteSize
	local corner = if side == "Above"
		then Vector2.new(jumpAt.X + (jumpSize.X - size.X) / 2, jumpAt.Y - GAP - size.Y)
		elseif side == "Left" then Vector2.new(jumpAt.X - GAP - size.X, jumpAt.Y + (jumpSize.Y - size.Y) / 2)
		else Vector2.new(jumpAt.X - GAP - size.X, jumpAt.Y - GAP - size.Y)
	-- Every GUI measures from the same corner of the screen, so this is the spot inside the button's own frame.
	local spot = corner - frame.AbsolutePosition + button.AnchorPoint * size
	ContextActionService:SetPosition(action, UDim2.fromOffset(math.round(spot.X), math.round(spot.Y)))
end

function TouchButtons.Arrange(sides: { [string]: string })
	if not Screen.Touch() then
		return
	end
	local function arrange()
		local jump = findJump()
		if not jump or jump.AbsoluteSize.X < 1 then
			return
		end
		for side, action in sides do
			pcall(place, action, side, jump)
		end
	end
	local function lookAgain()
		for _, seconds in LOOK_AGAIN do
			task.delay(seconds, arrange)
		end
	end
	Screen.Watch(arrange)
	lookAgain()
	Players.LocalPlayer.CharacterAdded:Connect(lookAgain)
end

return TouchButtons
