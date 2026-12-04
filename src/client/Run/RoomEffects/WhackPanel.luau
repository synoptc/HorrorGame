--[=[
	WhackPanel
	Job: Room 5's panel on this client (tag WhackPanel on its Buttons folder).
	- Hitting: a click, a tap or a gamepad's right trigger hits the button you're aiming at (the middle of the screen,
	  or where you tapped), if you're within ClickDistance of it. The aim is forgiving: within AimHelp studs of a
	  button's middle counts, and LitAimHelp for the lit one, so a near miss on the lit button still hits it. The
	  button goes in at once, with a click, and HitButton tells the server, which judges it. This replaces
	  ClickDetectors, which Roblox ignores while a Tool is held: with the flashlight out, the panel did nothing. A
	  click aimed at a button is the panel's, so it doesn't switch the flashlight too (Flashlight.ClickClaimed).
	- Lights: the button whose Index is Lit glows until LitUntil on the shared clock, with a blip from it as it lights. A hit flashes green and a miss red
	  on ResultButton for FlashTime seconds after ResultAt, with a sound. Once Solved, every button stays green.
	The server side is ServerModules/PuzzleRooms/WhackPanel. Numbers and colours are in GameSettings.PuzzleRooms.
	Public: WhackPanel.Init()
]=]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local SharedModules = Shared:WaitForChild("SharedModules")
local GameSettings = require(SharedModules:WaitForChild("GameSettings"))
local HitButton = require(Shared:WaitForChild("Events"):WaitForChild("ServerIncoming"):WaitForChild("HitButton")):Client()

local Common = require(script.Parent:WaitForChild("Common"))
local Flashlight = require(script.Parent.Parent:WaitForChild("Flashlight"))

local PANEL = GameSettings.PuzzleRooms.WhackPanel

local WhackPanel = {}

-- Panels further than this from the camera aren't drawn, in studs.
local DRAW_DISTANCE = 160
-- A button further along the aim than whatever the aim hits first, by more than this, is behind it and can't be hit.
local BEHIND = 1.5

type ButtonState = {
	Lens: BasePart,
	Light: Light?,
	Halo: Decal?,
	HaloColor: Color3,
	OffColor: Color3,
	Parts: { BasePart },
	Homes: { CFrame },
	Inward: Vector3, -- Which way the button goes in when pressed.
	Color: Color3?, -- What it's showing now, so it's only changed when it needs to be.
	Glow: boolean, -- Whether its light is on now.
	StopPress: (() -> ())?,
}

local panels: { [Instance]: { [number]: ButtonState } } = {}

local function press(button: ButtonState)
	if button.StopPress then
		button.StopPress()
	end
	Common.PlayAt("ButtonClick", button.Lens, 1.1, 0.8)
	local function setDepth(depth: number)
		for index, part in button.Parts do
			part.CFrame = button.Homes[index] + button.Inward * depth
		end
	end
	button.StopPress = Common.Animate(PANEL.PressTime, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, function(alpha)
		setDepth(PANEL.PressDepth * alpha)
		if alpha >= 1 then
			button.StopPress = Common.Animate(PANEL.PressTime * 2, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut, function(back)
				setDepth(PANEL.PressDepth * (1 - back))
			end)
		end
	end)
end

-- Shows a colour on a button's lens, or its own dark lens for nil. glow also switches its light on.
local function setColor(button: ButtonState, color: Color3?, glow: boolean)
	if button.Color == color and button.Glow == glow then
		return
	end
	button.Color = color
	button.Glow = glow
	button.Lens.Color = color or button.OffColor
	if button.Light then
		button.Light.Enabled = glow and color ~= nil
		if color then
			button.Light.Color = color
		end
	end
	if button.Halo then
		button.Halo.Color3 = color or button.HaloColor
	end
end

-- Where this press is aimed: where a finger touched, or else the mouse, which is the middle of the screen in first
-- person. A gamepad aims with the middle of the screen.
local function aimRay(input: InputObject?): Ray?
	local camera = workspace.CurrentCamera
	if not camera then
		return nil
	end
	if input and input.UserInputType == Enum.UserInputType.Touch then
		return camera:ScreenPointToRay(input.Position.X, input.Position.Y)
	end
	if input and input.KeyCode == Enum.KeyCode.ButtonR2 then
		local middle = camera.ViewportSize / 2
		return camera:ViewportPointToRay(middle.X, middle.Y)
	end
	local mouse = UserInputService:GetMouseLocation()
	return camera:ViewportPointToRay(mouse.X, mouse.Y)
end

local blockParams = RaycastParams.new()
blockParams.FilterType = Enum.RaycastFilterType.Exclude

-- The button this aim is on, of a panel within reach: the one whose middle is nearest the aim, as a share of how far
-- off it may be. Nil if the aim isn't near enough any button, or it's behind something.
local function aimedButton(ray: Ray?): (number?, ButtonState?)
	local character = Players.LocalPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not (ray and root) then
		return nil, nil
	end
	local direction = ray.Direction.Unit
	local near = false
	for _, buttons in panels do
		local first = next(buttons)
		if first and (buttons[first].Lens.Position - root.Position).Magnitude < PANEL.ClickDistance + 6 then
			near = true
		end
	end
	if not near then
		return nil, nil
	end
	local ignore: { Instance } = { character :: Instance }
	for _, name in { "CreatureVisual", "Creature" } do
		local item = workspace:FindFirstChild(name)
		if item then
			table.insert(ignore, item)
		end
	end
	blockParams.FilterDescendantsInstances = ignore
	local first = workspace:Raycast(ray.Origin, direction * 80, blockParams)
	local limit = if first then first.Distance + BEHIND else 80
	local bestIndex, bestButton, bestScore = nil, nil, math.huge
	for panel, buttons in panels do
		local lit = panel:GetAttribute("Lit") or 0
		for index, button in buttons do
			local middle = button.Lens.Position
			if (middle - root.Position).Magnitude <= PANEL.ClickDistance then
				local along = (middle - ray.Origin):Dot(direction)
				if along > 0 and along <= limit then
					local off = (ray.Origin + direction * along - middle).Magnitude
					local score = off / (if index == lit then PANEL.LitAimHelp else PANEL.AimHelp)
					if score <= 1 and score < bestScore then
						bestIndex, bestButton, bestScore = index, button, score
					end
				end
			end
		end
	end
	return bestIndex, bestButton
end

local function alive(): boolean
	local character = Players.LocalPlayer.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	return humanoid ~= nil and humanoid.Health > 0 and not Players.LocalPlayer:GetAttribute("Caught")
end

local function onInput(input: InputObject, processed: boolean)
	if processed or not alive() then
		return
	end
	local kind = input.UserInputType
	local pressed = kind == Enum.UserInputType.MouseButton1
		or kind == Enum.UserInputType.Touch
		or input.KeyCode == Enum.KeyCode.ButtonR2
	if not pressed then
		return
	end
	local index, button = aimedButton(aimRay(input))
	if index and button then
		press(button)
		HitButton:Fire(index)
	end
end

local function watchPanel(panel: Instance): { RBXScriptConnection }?
	local buttons: { [number]: ButtonState } = {}
	local connections: { RBXScriptConnection } = {}
	for _, model in panel:GetChildren() do
		local index = model:GetAttribute("Index")
		local lens = model:WaitForChild("Lens", 10) :: BasePart?
		local rim = model:WaitForChild("Rim", 10) :: BasePart?
		if type(index) ~= "number" or not lens or not rim then
			continue
		end
		local parts, homes = {}, {}
		for _, part in model:GetDescendants() do
			if part:IsA("BasePart") then
				table.insert(parts, part)
				table.insert(homes, part.CFrame)
			end
		end
		local halo = model:FindFirstChildWhichIsA("Decal", true)
		local button: ButtonState = {
			Lens = lens,
			Light = lens:FindFirstChildWhichIsA("Light"),
			Halo = halo,
			HaloColor = if halo then halo.Color3 else Color3.new(1, 1, 1),
			-- Every lens goes dark the same: the builder's middle lens is a pinkish Neon, which glows like it's lit.
			OffColor = PANEL.LensOff,
			Parts = parts,
			Homes = homes,
			-- The button faces into the room along its rim's up, so pressing goes the other way.
			Inward = -rim.CFrame.UpVector,
			Color = nil,
			Glow = false,
			StopPress = nil,
		}
		lens.Color = PANEL.LensOff
		buttons[index] = button
	end
	panels[panel] = buttons

	-- A soft blip from each button as it lights, so you hear where to look.
	table.insert(connections, panel:GetAttributeChangedSignal("Lit"):Connect(function()
		local button = buttons[panel:GetAttribute("Lit") or 0]
		if button then
			Common.PlayAt("Blink", button.Lens, 1.5, 0.9)
		end
	end))
	table.insert(connections, panel:GetAttributeChangedSignal("ResultAt"):Connect(function()
		local button = buttons[panel:GetAttribute("ResultButton") or 0]
		local result = panel:GetAttribute("Result")
		if button and result == "Hit" then
			Common.PlayAt("Correct", button.Lens, 1.1, 0.7)
		elseif button and result == "Miss" then
			Common.PlayAt("Wrong", button.Lens, 1, 0.45)
		end
	end))
	return connections
end

local function draw(panel: Instance, buttons: { [number]: ButtonState })
	local now = Common.Now()
	local solved = panel:GetAttribute("Solved") == true
	local lit = panel:GetAttribute("Lit") or 0
	local litUntil = panel:GetAttribute("LitUntil") or 0
	local resultButton = panel:GetAttribute("ResultButton") or 0
	local resultAt = panel:GetAttribute("ResultAt") or 0
	local result = panel:GetAttribute("Result")
	for index, button in buttons do
		-- Solved, every lens stays green, but with no lights, or nine of them flood the wall.
		if solved then
			setColor(button, PANEL.LensHit, false)
		elseif index == resultButton and now - resultAt < PANEL.FlashTime then
			setColor(button, if result == "Hit" then PANEL.LensHit else PANEL.LensMiss, true)
		elseif index == lit and now < litUntil then
			setColor(button, PANEL.LensLit, true)
		else
			setColor(button, nil, false)
		end
	end
end

function WhackPanel.Init()
	Common.Follow("WhackPanel", watchPanel, function(panel)
		panels[panel] = nil
	end)
	UserInputService.InputBegan:Connect(onInput)
	-- A click aimed at a button presses it, and leaves the flashlight as it is.
	Flashlight.ClickClaimed = function(): boolean
		local index = aimedButton(aimRay(nil))
		return index ~= nil
	end
	RunService.RenderStepped:Connect(function()
		for panel, buttons in panels do
			local first = next(buttons)
			local anyButton = first and buttons[first]
			if anyButton and Common.Near(anyButton.Lens.Position, DRAW_DISTANCE) then
				draw(panel, buttons)
			end
		end
	end)
end

return WhackPanel
