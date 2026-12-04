--[=[
	MobileControls
	Job: The phone and tablet buttons for sprint and crouch, beside Roblox's own jump button. The preset is
	RunHUD.MobileControls: a frame the size of Roblox's jump button, with Sprint and Crouch placed and sized as a share of
	it. Code only lays that frame exactly over Roblox's jump button, so the buttons move and grow with it on every device.
	If Roblox's jump button can't be found, the frame goes where Roblox's own formula puts it.
	Sprint toggles, like a gamepad's stick click. Crouch toggles or holds, as the Crouch setting says. Each button has
	two pictures in the style of Roblox's jump button, set as its IdleImage and PressedImage attributes in Studio: the
	pressed one shows while a finger is on it and while its move is on. A button with no pictures set is dim while
	off and solid while on instead.
	They show whenever Roblox's own jump button does, since that's exactly when they belong beside it, even on a
	touch screen that also has a keyboard (an iPad with one, or Studio's phone emulator). Without Roblox's jump
	button, only on a touch screen with no keyboard. Never without a touch screen at all. They hide whenever Roblox's
	touch controls do, such as behind a menu, and while you're dead.
	Public: MobileControls.Start(gui, force?), force is for tests: it runs even without a touch screen
]=]

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Foundation = script.Parent.Parent:WaitForChild("Foundation")
local Motion = require(Foundation:WaitForChild("Motion"))
local Screen = require(Foundation:WaitForChild("Screen"))

local FirstPerson = require(script.Parent.Parent.Parent:WaitForChild("Run"):WaitForChild("FirstPerson"))

local MobileControls = {}

-- How see-through a button's picture is while it's off. On is fully solid.
local OFF_TRANSPARENCY = 0.35

-- Roblox's jump button, from its touch controls. Nil before Roblox has made it, or if it ever moves.
local function findJump(): GuiObject?
	local playerGui = Players.LocalPlayer:FindFirstChildOfClass("PlayerGui")
	local touchGui = playerGui and playerGui:FindFirstChild("TouchGui")
	local frame = touchGui and touchGui:FindFirstChild("TouchControlFrame")
	local jump = frame and frame:FindFirstChild("JumpButton")
	return if jump and jump:IsA("GuiObject") then jump else nil
end

-- Whether the jump button is really on screen: it and everything above it is showing.
local function jumpShowing(jump: GuiObject): boolean
	local at: Instance? = jump
	while at do
		if at:IsA("GuiObject") and not at.Visible then
			return false
		elseif at:IsA("LayerCollector") then
			return at.Enabled
		end
		at = at.Parent
	end
	return false
end

-- Roblox's own formula for its jump button (TouchJump in the PlayerModule), used only if the real one isn't found. It
-- sits in the area Roblox keeps clear for its controls, below the top bar and inside a phone's notch.
local function formulaSpot(): (Vector2, number)
	local ok, area = pcall(function()
		return GuiService:GetInsetArea(Enum.ScreenInsets.CoreUISafeInsets)
	end)
	if not ok or area.Width < 1 then
		local camera = workspace.CurrentCamera
		local size = if camera then camera.ViewportSize else Vector2.new(1920, 1080)
		local inset = GuiService:GetGuiInset()
		area = Rect.new(Vector2.zero, size - inset)
	end
	local small = math.min(area.Width, area.Height) <= 500
	local size = if small then 70 else 120
	local x = area.Max.X - (size * 1.5 - 10)
	local y = area.Max.Y + (if small then -size - 20 else -size * 1.75)
	return Vector2.new(x, y), size
end

-- A button runs onPress(true) when a finger lands on it and onPress(false) when that finger lifts, even off the button.
local function watchPress(button: GuiButton, onPress: (boolean) -> ())
	button.InputBegan:Connect(function(input: InputObject)
		local kind = input.UserInputType
		if kind ~= Enum.UserInputType.Touch and kind ~= Enum.UserInputType.MouseButton1 then
			return
		end
		onPress(true)
		local connection
		connection = input:GetPropertyChangedSignal("UserInputState"):Connect(function()
			local state = input.UserInputState
			if state == Enum.UserInputState.End or state == Enum.UserInputState.Cancel then
				connection:Disconnect()
				onPress(false)
			end
		end)
	end)
end

function MobileControls.Start(gui: ScreenGui, force: boolean?)
	local root = gui:FindFirstChild("MobileControls") :: Frame?
	if not root then
		return
	end
	if not (force or UserInputService.TouchEnabled) then
		root:Destroy()
		return
	end
	-- Only shows Roblox's jump button in Studio's edit view, to design around. The real one is Roblox's.
	local preview = root:FindFirstChild("JumpPreview")
	if preview then
		preview:Destroy()
	end
	root.Visible = false

	local sprint = root:FindFirstChild("Sprint") :: ImageButton?
	local crouch = root:FindFirstChild("Crouch") :: ImageButton?
	-- Whether a finger is on each button right now.
	local held: { [ImageButton]: boolean } = {}
	local function watch(button: ImageButton?, onPress: (boolean) -> ())
		if not button then
			return
		end
		watchPress(button, function(down: boolean)
			held[button] = down
			onPress(down)
		end)
	end
	watch(sprint, FirstPerson.TouchSprint)
	watch(crouch, FirstPerson.TouchCrouch)

	-- Each button's look follows whether its move is on, or a finger is on it.
	local shownOn: { [ImageButton]: boolean } = {}
	local function look(button: ImageButton?, on: boolean)
		if not button then
			return
		end
		on = on or held[button] == true
		if shownOn[button] == on then
			return
		end
		shownOn[button] = on
		local idle, pressed = button:GetAttribute("IdleImage"), button:GetAttribute("PressedImage")
		if type(idle) == "string" and type(pressed) == "string" and idle ~= "" and pressed ~= "" then
			-- Roblox's own jump button swaps straight to its pressed picture, so these do too.
			button.Image = if on then pressed else idle
			return
		end
		local goal = { ImageTransparency = if on then 0 else OFF_TRANSPARENCY }
		Motion.Play(button, Motion.Quick, goal)
		local icon = button:FindFirstChild("Icon")
		if icon and icon:IsA("ImageLabel") then
			Motion.Play(icon, Motion.Quick, goal)
		end
	end

	local lastSpot, lastSize = nil, nil
	RunService.RenderStepped:Connect(function()
		local character = Players.LocalPlayer.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local alive = humanoid ~= nil and humanoid.Health > 0
		local jump = findJump()

		local corner, size
		if jump and jump.AbsoluteSize.X >= 1 then
			corner, size = jump.AbsolutePosition, jump.AbsoluteSize
		else
			local at, side = formulaSpot()
			corner, size = at, Vector2.new(side, side)
		end
		-- Every GUI measures from the same corner of the screen, so this is the spot inside our own ScreenGui.
		local spot = corner - gui.AbsolutePosition
		if spot ~= lastSpot or size ~= lastSize then
			lastSpot, lastSize = spot, size
			root.Position = UDim2.fromOffset(math.round(spot.X), math.round(spot.Y))
			root.Size = UDim2.fromOffset(math.round(size.X), math.round(size.Y))
		end

		local jumpShown = if jump then jumpShowing(jump) else (force or Screen.Touch())
		root.Visible = alive and (force or GuiService.TouchControlsEnabled) and jumpShown
		look(sprint, FirstPerson.SprintOn())
		look(crouch, FirstPerson.CrouchOn())
	end)
end

return MobileControls
