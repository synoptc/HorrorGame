--[=[
	InputDevice
	Job: Works out what the player is using right now, and says when that changes: "Keyboard", "Xbox", "PlayStation" or
	"Touch". PreferredInput follows the most recent device touched. A controller switched off mid-game doesn't count as
	touching anything, so with no controller left this falls back by itself. Which controller it is comes from what
	Roblox calls its A button. Anything Roblox doesn't recognise as PlayStation gets Xbox icons, the common layout.
	Public: InputDevice.Current(), InputDevice.Changed (fires with the new device)
]=]

local UserInputService = game:GetService("UserInputService")

local InputDevice = {}

local changedEvent = Instance.new("BindableEvent")
InputDevice.Changed = changedEvent.Event

local function withoutController(): string
	if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then
		return "Touch"
	end
	return "Keyboard"
end

local function controllerType(): string
	if UserInputService:GetStringForKeyCode(Enum.KeyCode.ButtonA) == "ButtonCross" then
		return "PlayStation"
	end
	return "Xbox"
end

function InputDevice.Current(): string
	local preferred = UserInputService.PreferredInput
	if preferred == Enum.PreferredInput.Gamepad then
		if #UserInputService:GetConnectedGamepads() == 0 then
			return withoutController()
		end
		return controllerType()
	elseif preferred == Enum.PreferredInput.Touch then
		return "Touch"
	end
	return "Keyboard"
end

local last = InputDevice.Current()
local function check()
	local now = InputDevice.Current()
	if now ~= last then
		last = now
		changedEvent:Fire(now)
	end
end

UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(check)
UserInputService.LastInputTypeChanged:Connect(check)
UserInputService.GamepadConnected:Connect(check)
UserInputService.GamepadDisconnected:Connect(check)

return InputDevice
