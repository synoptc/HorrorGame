--[=[
	ProximityPrompts
	Job: Draws every ProximityPrompt in the game with our own look. They're still normal Roblox prompts, so Roblox decides
	when one shows, which is closest, and whether a wall is in the way. This only changes how they look: a clone of the
	template at ServerStorage.UI.ProximityPrompt, which the server shares with clients as ReplicatedStorage.UITemplates.
	If the template is missing, prompts stay Roblox's own, so the game still works.
	Public: ProximityPrompts.Init(), ProximityPrompts.Dress(gui, prompt, device) returns a look with
	.Show(), .Hide(onGone), .SetProgress(seconds), .ClearProgress(), .PressDown(), .PressUp(), .Pulse(), .Pose(k), .Fit(), .SetDevice(device),
	.Refresh()
]=]

local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local SharedModules = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("SharedModules")
local GameSettings = require(SharedModules:WaitForChild("GameSettings"))
local ControlIcons = require(SharedModules:WaitForChild("ControlIcons"))

local Foundation = script.Parent.Parent:WaitForChild("Foundation")
local Motion = require(Foundation:WaitForChild("Motion"))
local FadeGroup = require(Foundation:WaitForChild("FadeGroup"))
local InputDevice = require(Foundation:WaitForChild("InputDevice"))

local SETTINGS = GameSettings.Prompts

-- Which of the template's three images each device uses.
local DEVICE_SLOTS = { Keyboard = "Keyboard", Xbox = "Gamepad", PlayStation = "Gamepad", Touch = "Touch" }

local ProximityPrompts = {}

-- "Pick up" and "lever" become "Pick Up Lever".
local function titleCase(text: string): string
	return (string.gsub(text, "(%a)([%w']*)", function(first: string, rest: string)
		return string.upper(first) .. rest
	end))
end

local function promptText(prompt: ProximityPrompt): string
	local words = if prompt.ObjectText ~= "" then `{prompt.ActionText} {prompt.ObjectText}` else prompt.ActionText
	return titleCase(words)
end

-- Fills in a clone of the template for one prompt, and returns how to move it. Takes no input, so it can be tried alone.
function ProximityPrompts.Dress(gui: any, prompt: any, device: string): any
	local content = gui.Content
	local rule = content.Rule
	local key = content.Key
	local label = content.Band.Label
	local templateSize = gui.Size

	label.Text = promptText(prompt)

	local fade = FadeGroup.new(content)
	local home = content.Position
	local ruleHeight = rule.Size.Y
	local baseSize = templateSize
	local baseOffset = gui.StudsOffset
	local stopShow: (() -> ())? = nil
	local look = {}

	-- A billboard's size is in studs, so it would fill the screen up close and shrink away from afar. Between these two
	-- distances it grows a little as you walk up. Outside them it holds its size on screen. Roblox's own
	-- DistanceLowerLimit and DistanceUpperLimit measured as doing nothing, so this does it.
	function look.Fit()
		local distance = gui.CurrentDistance
		if distance <= 0 then
			return
		end
		local factor = if distance < SETTINGS.HoldNear
			then distance / SETTINGS.HoldNear
			elseif distance > SETTINGS.HoldFar then distance / SETTINGS.HoldFar
			else 1
		gui.Size = UDim2.fromScale(baseSize.X.Scale * factor, baseSize.Y.Scale * factor)
		gui.StudsOffset = baseOffset * factor
	end

	-- k is how far in it is: 0 not there, 1 settled. It rises a little and settles, and the rule draws out from the middle.
	function look.Pose(k: number)
		fade:Set(k)
		content.Position = home + UDim2.fromScale(0, SETTINGS.Rise * (1 - k))
		content.Scale.Scale = SETTINGS.StartScale + (1 - SETTINGS.StartScale) * k
		rule.Size = UDim2.new(SETTINGS.RuleFrom + (1 - SETTINGS.RuleFrom) * k, 0, ruleHeight.Scale, ruleHeight.Offset)
	end

	function look.Show()
		look.Pose(0)
		stopShow = Motion.Drive(Motion.Settle, look.Pose)
	end

	-- Quicker than it arrived, and it never holds anything up. It's only a look: the prompt has already gone.
	function look.Hide(onGone: (() -> ())?)
		if stopShow then
			stopShow()
			stopShow = nil
		end
		local from = fade.Alpha
		Motion.Drive(Motion.Exit, function(k: number)
			look.Pose(from * (1 - k))
		end, onGone)
	end

	-- A prompt you hold: the rule fills out from the middle, over exactly as long as the hold takes.
	function look.SetProgress(seconds: number)
		Motion.Play(rule.Fill, TweenInfo.new(seconds, Enum.EasingStyle.Linear), { Size = UDim2.fromScale(1, 1) })
	end

	function look.ClearProgress()
		Motion.Play(rule.Fill, Motion.Quick, { Size = UDim2.fromScale(0, 1) })
	end

	-- The key goes down like a real key and comes back up, dimming as it goes, or catching the light if it's a plain key.
	local PRESS_DOWN = TweenInfo.new(SETTINGS.PressDownTime, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

	function look.PressDown()
		Motion.Play(key.Press, PRESS_DOWN, { Scale = SETTINGS.PressScale })
		Motion.Play(key.Chip, PRESS_DOWN, { BackgroundColor3 = SETTINGS.PressColor })
		for _, name in DEVICE_SLOTS do
			Motion.Play(key[name], PRESS_DOWN, { ImageColor3 = SETTINGS.PressIconColor })
		end
	end

	function look.PressUp()
		Motion.Play(key.Press, Motion.Glide, { Scale = 1 })
		Motion.Play(key.Chip, Motion.Glide, { BackgroundColor3 = SETTINGS.KeyColor })
		for _, name in DEVICE_SLOTS do
			Motion.Play(key[name], Motion.Glide, { ImageColor3 = Color3.new(1, 1, 1) })
		end
	end

	-- A whole press, for a prompt with no hold. Returns how long it takes, so a vanishing prompt can wait for it.
	function look.Pulse(): number
		look.PressDown()
		task.delay(SETTINGS.PressDownTime, look.PressUp)
		return SETTINGS.PressDownTime + Motion.Glide.Time
	end

	-- Shows the icon for this device and this prompt's key. It's called again whenever the player switches device, so a
	-- controller going off mid-prompt swaps to the keyboard's icon on the spot.
	function look.SetDevice(newDevice: string)
		device = newDevice
		local slot = DEVICE_SLOTS[device]
		-- A touch screen has no keys: every prompt shows the same tap icon.
		local keyName = if slot == "Gamepad"
			then prompt.GamepadKeyCode.Name
			elseif slot == "Keyboard" then prompt.KeyboardKeyCode.Name
			else "Tap"
		local image = (ControlIcons :: any)[device][keyName] or ""
		for _, name in DEVICE_SLOTS do
			key[name].Visible = name == slot
		end
		key[slot].Image = image
		-- The icons are drawn as a whole key. With no icon, a plain key stands in.
		key.Chip.Visible = image == ""
		-- A phone's screen is small, and this is also the button.
		local size = if device == "Touch" then SETTINGS.TouchScale else 1
		baseSize = UDim2.fromScale(templateSize.X.Scale * size, templateSize.Y.Scale * size)
		gui.Size = baseSize
		gui.Tap.Visible = device == "Touch"
		look.Fit()
	end

	function look.Refresh()
		label.Text = promptText(prompt)
		look.SetDevice(device)
	end

	look.SetDevice(device)

	return look
end

local function showPrompt(template: BillboardGui, prompt: ProximityPrompt)
	local gui = template:Clone() :: any
	gui.Name = "Prompt"
	gui.Adornee = prompt.Parent
	local look = ProximityPrompts.Dress(gui, prompt, InputDevice.Current())

	local connections = {
		RunService.RenderStepped:Connect(look.Fit),
		InputDevice.Changed:Connect(look.SetDevice),
		prompt.Changed:Connect(look.Refresh),
		prompt.PromptButtonHoldEnded:Connect(function()
			look.ClearProgress()
			look.PressUp()
		end),
	}
	-- Someone holding a key can see it stay down. With no hold, a press is over at once, so it plays a whole press.
	local pressEnds = 0
	if prompt.HoldDuration > 0 then
		table.insert(
			connections,
			prompt.PromptButtonHoldBegan:Connect(function()
				look.SetProgress(prompt.HoldDuration)
				look.PressDown()
			end)
		)
	else
		table.insert(
			connections,
			prompt.Triggered:Connect(function()
				pressEnds = os.clock() + look.Pulse()
			end)
		)
	end

	-- Only a phone can tap it, because SetDevice only shows this button there. On a computer a click belongs to the flashlight.
	local tap = gui.Tap
	local down = false
	table.insert(
		connections,
		tap.InputBegan:Connect(function(input: InputObject)
			if input.UserInputType == Enum.UserInputType.Touch and input.UserInputState == Enum.UserInputState.Begin then
				down = true
				prompt:InputHoldBegin()
			end
		end)
	)
	table.insert(
		connections,
		tap.InputEnded:Connect(function(input: InputObject)
			if down and input.UserInputType == Enum.UserInputType.Touch then
				down = false
				prompt:InputHoldEnd()
			end
		end)
	)

	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	look.Show()

	-- Rooms get deleted behind the players, so a prompt can vanish while it's showing.
	local finished = false
	local function finish()
		if finished then
			return
		end
		finished = true
		for _, connection in connections do
			connection:Disconnect()
		end
		-- A press often makes its prompt go away, so the key finishes coming back up first.
		task.delay(math.max(pressEnds - os.clock(), 0), function()
			look.Hide(function()
				gui:Destroy()
			end)
		end)
	end
	prompt.PromptHidden:Once(finish)
	prompt.Destroying:Once(finish)
end

local function useOurLook(item: Instance)
	if item:IsA("ProximityPrompt") then
		item.Style = Enum.ProximityPromptStyle.Custom
	end
end

function ProximityPrompts.Init()
	if not GameSettings.UI.Prompts then
		return
	end
	task.spawn(function()
		local templates = ReplicatedStorage:WaitForChild("UITemplates", SETTINGS.TemplateWait)
		local template = templates and templates:FindFirstChild("ProximityPrompt")
		if not template then
			warn("[ProximityPrompts] No template at ServerStorage.UI.ProximityPrompt, so prompts keep Roblox's own look.")
			return
		end
		ProximityPromptService.PromptShown:Connect(function(prompt: ProximityPrompt)
			if prompt.Style == Enum.ProximityPromptStyle.Custom then
				showPrompt(template, prompt)
			end
		end)
		workspace.DescendantAdded:Connect(useOurLook)
		for _, item in workspace:GetDescendants() do
			useOurLook(item)
		end
	end)
end

return ProximityPrompts
