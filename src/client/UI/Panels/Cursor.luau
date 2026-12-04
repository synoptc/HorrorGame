--[=[
	Cursor
	Job: The small circle cursor. Roblox draws a mouse icon at its image's full size, with no way to scale it, so Roblox's
	is hidden and this image follows the mouse instead. Its size is the Cursor image in RunHUD. Only with a mouse: a phone
	or console has no cursor.
	Public: Cursor.Start(gui)
]=]

local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Cursor = {}

function Cursor.Start(gui: ScreenGui)
	local image = gui:FindFirstChild("Cursor") :: ImageLabel?
	if not image or not UserInputService.MouseEnabled then
		return
	end
	UserInputService.MouseIconEnabled = false
	image.Visible = true
	RunService.RenderStepped:Connect(function()
		local at = UserInputService:GetMouseLocation()
		image.Position = UDim2.fromOffset(at.X, at.Y)
	end)
end

return Cursor
