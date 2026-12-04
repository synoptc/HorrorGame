--[=[
	SettingsMenu
	Job: Makes the settings menu and its button work. It only draws and takes input. The values live in the
	model it's given (PlayerSettings), so this file has no idea what "Volume" actually does.
	Opening: the dark fades in, then the rows arrive one after another and the header line draws itself across.
	Closing is quicker, so it never holds you up, because the run doesn't pause behind it.
	Back is outlined, unlike the other rows.
	On a phone the page fills the height between Roblox's top bar and the bottom, and its title is smaller, with a gap
	above the header line. On any touch screen the small buttons take taps on a bigger area around them (Screen).
	Public: SettingsMenu.new(root, button, model, opts) returns a menu with .Open(), .Close(), .Toggle(), .IsOpen(),
	.OnInput(input) returns true if it used the key, .IsConfirming(), .SetButtonShown(on), .Destroy().
	opts: Touch (boolean), OnOpenChanged(open), Sound(name)
]=]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Packages = ReplicatedStorage:WaitForChild("Packages")
local SharedModules = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("SharedModules")
local Fusion = require(Packages:WaitForChild("Fusion"))
local SettingsRules = require(SharedModules:WaitForChild("SettingsRules"))
local Theme = require(SharedModules:WaitForChild("UITheme"))

local Foundation = script.Parent.Parent.Foundation
local Motion = require(Foundation.Motion)
local FadeGroup = require(Foundation.FadeGroup)
local Screen = require(Foundation.Screen)

local OnEvent = Fusion.OnEvent

local SettingsMenu = {}

local ROWS = {
	{ Frame = "Volume", Key = "Volume", Kind = "Slider" },
	{ Frame = "Mute", Key = "Muted", Kind = "Toggle" },
	{ Frame = "FieldOfView", Key = "Fov", Kind = "Slider", Min = SettingsRules.FovMin, Max = SettingsRules.FovMax },
	{ Frame = "CameraShake", Key = "CameraShake", Kind = "Toggle" },
	-- Crouch: false is Toggle, a press crouches and the next stands. True is Hold.
	{ Frame = "Crouch", Key = "CrouchHold", Kind = "Toggle", Words = { On = "Hold", Off = "Toggle" } },
}

-- The order things arrive in when the menu opens.
local REVEAL_ORDER = {
	"Title",
	"SoundTab",
	"Volume",
	"Mute",
	"ViewTab",
	"FieldOfView",
	"CameraShake",
	"ControlsTab",
	"Crouch",
	"Back",
	"Reset",
}

-- Where the light sits on the focus bar for each row. It shifts a little as the bar moves, like light on glass.
local SHEEN_X = { 0.03, 0.1, 0.05, 0.07, 0.11 }

-- How far each tick slides on the settings button when you hover over it.
local BUTTON_TICK_SHIFT = 0.1

local SLIDE_IN = Vector2.new(-10, 0)

-- Where the title's letters sit in its frame, measured in Studio: they end this far down, and are this share of its
-- height. Oswald's line box is far taller than its capitals.
local TITLE_BASELINE = 0.8
local TITLE_CAPS = 0.54
-- The gap between the title's letters and the header line, as a share of the letters' height. The shop's title has
-- the same gap, measured in Studio.
local TITLE_GAP = 0.53
-- On a phone the title is at most this share of its design size, and smaller if it needs to be to keep its letters
-- inside the page, which starts just under Roblox's top bar. TITLE_TOP is how far down the page they can start.
local PHONE_TITLE_SCALE = 0.75
local TITLE_TOP = 0.01
-- Reset To Default's word ends this share of its box above the box's bottom, so the box sits this far below the letters.
local RESET_BELOW_WORD = 0.2

function SettingsMenu.new(root: Frame, button: GuiButton, model: any, opts: any)
	local scope = Fusion.scoped(Fusion)
	local connections: { RBXScriptConnection } = {}
	local content = root.Content
	local focusBar = content.Focus

	local menu = {}
	local open = false
	local dragging: any = nil
	local confirm = root.ConfirmReset
	local confirming = false

	Screen.FitPage(content)
	Screen.FitPage(confirm.Body)
	if Screen.Phone() then
		-- The page starts right under the top bar, so the title is smaller, to fit its gap above the header line. The
		-- reset question's title shrinks the same, so it never looks bigger than the page behind it.
		local fits = (content.HeaderRule.Position.Y.Scale - TITLE_TOP)
			/ ((1 + TITLE_GAP) * TITLE_CAPS * content.Title.Size.Y.Scale)
		local scale = math.min(PHONE_TITLE_SCALE, fits)
		for _, title in { content.Title, confirm.Body.Title } do
			title.Size = UDim2.fromScale(title.Size.X.Scale, title.Size.Y.Scale * scale)
		end
	end
	-- The button sits in the top bar's row, at the far right.
	Screen.Watch(function(edges)
		button.Position = UDim2.new(1, -edges.Right, 0, Screen.Bar() / 2)
	end)

	local function sound(name: string)
		if opts.Sound then
			opts.Sound(name)
		end
	end

	-- A click or tap on a button. On a touch screen a small one also takes taps on a bigger area around it.
	local function onPress(target: GuiObject, action: () -> (), area: any?)
		scope:Hydrate(target)({ [OnEvent("Activated")] = action })
		local hit = Screen.Hit(target, area)
		if hit then
			scope:Hydrate(hit)({ [OnEvent("Activated")] = action })
		end
	end

	-----------------------------------------------------------------------------------------------
	-- Set up the fades while everything still looks like its design
	-----------------------------------------------------------------------------------------------
	local scrimGroup = FadeGroup.new(root.Scrim)
	local focusGroup = FadeGroup.new(focusBar)
	local headerGroup = FadeGroup.new(content.HeaderRule)
	local revealGroups = {}
	for i, name in REVEAL_ORDER do
		revealGroups[i] = FadeGroup.new(content[name])
	end
	local buttonGroup = FadeGroup.new(button)
	local headerSize = content.HeaderRule.Size

	-- The title's letters end a gap above the header line, the same as the shop's, and Reset To Default sits on the same
	-- line as the letters. It's worked out from the text Roblox actually draws, because scaled text stops growing at
	-- 100 px on a big screen, and done again whenever the page changes size.
	-- Across, they keep the design's place. Their position mid-arrival would include the slide.
	local titleAcross, resetAcross = content.Title.Position.X, content.Reset.Position.X
	local function placeTitle()
		local title, reset = content.Title, content.Reset
		local frame = title.AbsoluteSize.Y
		local drawn = math.min(title.TextBounds.Y, frame)
		if drawn <= 0 then
			return
		end
		local line = content.HeaderRule.AbsolutePosition.Y - content.AbsolutePosition.Y
		local letters = line - TITLE_GAP * TITLE_CAPS * drawn
		local top = letters - (frame - drawn) / 2 - TITLE_BASELINE * drawn
		revealGroups[table.find(REVEAL_ORDER, "Title")]:SetHome(UDim2.new(titleAcross, UDim.new(0, math.round(top))))
		local resetBottom = letters + RESET_BELOW_WORD * reset.AbsoluteSize.Y
		revealGroups[table.find(REVEAL_ORDER, "Reset")]:SetHome(UDim2.new(resetAcross, UDim.new(0, math.round(resetBottom))))
	end
	placeTitle()
	table.insert(connections, content:GetPropertyChangedSignal("AbsoluteSize"):Connect(placeTitle))
	table.insert(connections, content.Title:GetPropertyChangedSignal("TextBounds"):Connect(placeTitle))

	-- The reset question's title keeps the same gap above its line as the page's title.
	local confirmTitleAcross = confirm.Body.Title.Position.X
	local function placeConfirmTitle()
		local body = confirm.Body
		local title = body.Title
		local frame = title.AbsoluteSize.Y
		local drawn = math.min(title.TextBounds.Y, frame)
		if drawn <= 0 then
			return
		end
		local line = body.HeaderRule.AbsolutePosition.Y - body.AbsolutePosition.Y
		local letters = line - TITLE_GAP * TITLE_CAPS * drawn
		local top = letters - (frame - drawn) / 2 - TITLE_BASELINE * drawn
		title.Position = UDim2.new(confirmTitleAcross, UDim.new(0, math.round(top)))
	end
	placeConfirmTitle()
	table.insert(connections, confirm.Body:GetPropertyChangedSignal("AbsoluteSize"):Connect(placeConfirmTitle))
	table.insert(connections, confirm.Body.Title:GetPropertyChangedSignal("TextBounds"):Connect(placeConfirmTitle))

	-----------------------------------------------------------------------------------------------
	-- State
	-----------------------------------------------------------------------------------------------
	local focus = scope:Value(1)
	local values = {}
	for _, row in ROWS do
		values[row.Key] = scope:Value(model.Get(row.Key))
	end
	table.insert(
		connections,
		model.Changed:Connect(function(key: string, value: any)
			if values[key] then
				values[key]:set(value)
			end
		end)
	)

	-- A color that eases between two others as a state flips.
	local function tone(state: any, whenOn: Color3, whenOff: Color3)
		return scope:Tween(
			scope:Computed(function(use)
				return if use(state) then whenOn else whenOff
			end),
			Motion.Quick
		)
	end

	local function setFocus(index: number)
		if Fusion.peek(focus) ~= index then
			focus:set(index)
			sound("UIMove")
		end
	end

	-----------------------------------------------------------------------------------------------
	-- The focus bar
	-----------------------------------------------------------------------------------------------
	local rowHeights = {}
	for i, row in ROWS do
		rowHeights[i] = content[row.Frame].Position.Y.Scale
	end
	scope:Hydrate(focusBar)({
		Position = scope:Tween(
			scope:Computed(function(use)
				return UDim2.fromScale(0, rowHeights[use(focus)])
			end),
			Motion.Glide
		),
	})
	scope:Hydrate(focusBar.Sheen)({
		Position = scope:Tween(
			scope:Computed(function(use)
				return UDim2.fromScale(SHEEN_X[use(focus)], 1)
			end),
			Motion.Settle
		),
	})

	-----------------------------------------------------------------------------------------------
	-- Rows
	-----------------------------------------------------------------------------------------------
	local function step(row: any, direction: number)
		if row.Kind == "Toggle" then
			model.Set(row.Key, not model.Get(row.Key))
		else
			model.Set(row.Key, model.Get(row.Key) + direction * SettingsRules.Step)
		end
		sound("UIMove")
	end

	local function wireSlider(row: any, index: number, frame: any)
		local value = values[row.Key]
		local low = row.Min or 0
		local high = row.Max or 100
		local focused = scope:Computed(function(use)
			return use(focus) == index
		end)
		local smooth = scope:Spring(value, Motion.NeedleSpeed, Motion.NoBounce)
		local share = scope:Computed(function(use)
			return math.clamp((use(smooth) - low) / (high - low), 0, 1)
		end)
		local ruler = frame.Ruler
		scope:Hydrate(ruler.Needle)({
			Position = scope:Computed(function(use)
				return UDim2.fromScale(use(share), 0.5)
			end),
			BackgroundColor3 = Theme.White,
		})
		scope:Hydrate(ruler.Fill)({
			Size = scope:Computed(function(use)
				return UDim2.new(use(share), 0, 0, 2)
			end),
			BackgroundColor3 = tone(focused, Theme.Silver, Theme.Steel),
		})
		scope:Hydrate(frame.Value)({
			Text = scope:Computed(function(use)
				return tostring(use(value))
			end),
			TextColor3 = tone(focused, Theme.White, Theme.Silver),
		})
		scope:Hydrate(frame.Minus.Dash)({ BackgroundColor3 = tone(focused, Theme.White, Theme.Steel) })
		scope:Hydrate(frame.Plus.Dash)({ BackgroundColor3 = tone(focused, Theme.White, Theme.Steel) })
		scope:Hydrate(frame.Plus.Stem)({ BackgroundColor3 = tone(focused, Theme.White, Theme.Steel) })
		-- Their tap areas grow away from the ruler, so a tap on the ruler always sets the value.
		onPress(frame.Minus, function()
			setFocus(index)
			step(row, -1)
		end, { Side = "Left", Cap = frame })
		onPress(frame.Plus, function()
			setFocus(index)
			step(row, 1)
		end, { Side = "Right", Cap = frame })
		table.insert(
			connections,
			ruler.InputBegan:Connect(function(input: InputObject)
				local kind = input.UserInputType
				if kind == Enum.UserInputType.MouseButton1 or kind == Enum.UserInputType.Touch then
					setFocus(index)
					dragging = { Row = row, Ruler = ruler, Input = input, Low = low, High = high }
					local width = ruler.AbsoluteSize.X
					if width > 0 then
						local along = (input.Position.X - ruler.AbsolutePosition.X) / width
						model.Set(row.Key, math.round(low + math.clamp(along, 0, 1) * (high - low)))
					end
				end
			end)
		)
	end

	local function wireToggle(row: any, index: number, frame: any)
		local value = values[row.Key]
		local focused = scope:Computed(function(use)
			return use(focus) == index
		end)
		local isOn = scope:Computed(function(use)
			return use(value) == true
		end)
		local isOff = scope:Computed(function(use)
			return use(value) ~= true
		end)
		local choice = frame.Choice
		local choiceHome = choice.Position
		scope:Hydrate(choice)({
			Text = scope:Computed(function(use)
				local words = row.Words or { On = "On", Off = "Off" }
				return if use(value) then words.On else words.Off
			end),
			TextColor3 = tone(focused, Theme.White, Theme.Silver),
		})
		scope:Observer(value):onChange(function()
			-- The new word slides in from the side it's moving towards.
			local from = if Fusion.peek(value) then 6 else -6
			choice.Position = choiceHome + UDim2.fromOffset(from, 0)
			choice.TextTransparency = 0.6
			Motion.Play(choice, Motion.Glide, { Position = choiceHome, TextTransparency = 0 })
		end)
		scope:Hydrate(frame.Pips.Pip1)({ BackgroundColor3 = tone(isOn, Theme.Silver, Theme.Graphite) })
		scope:Hydrate(frame.Pips.Pip2)({ BackgroundColor3 = tone(isOff, Theme.Silver, Theme.Graphite) })
		for _, name in { "Prev", "Next" } do
			local arrow = frame[name]
			scope:Hydrate(arrow.Icon:FindFirstChildOfClass("Path2D"))({
				Color3 = tone(focused, Theme.White, Theme.Steel),
			})
			onPress(arrow, function()
				setFocus(index)
				step(row, 1)
			end, { Side = if name == "Prev" then "Left" else "Right", Cap = frame })
		end
		-- A tap anywhere between the arrows counts too. It sits under them, so they still get their own taps.
		local hit = Instance.new("TextButton")
		hit.Name = "Hit"
		hit.Text = ""
		hit.BackgroundTransparency = 1
		hit.AutoButtonColor = false
		hit.Position = UDim2.fromScale(0.4, 0)
		hit.Size = UDim2.fromScale(0.455, 1)
		hit.ZIndex = 0
		hit.Parent = frame
		table.insert(
			connections,
			hit.Activated:Connect(function()
				setFocus(index)
				step(row, 1)
			end)
		)
	end

	for index, row in ROWS do
		local frame = content[row.Frame]
		local focused = scope:Computed(function(use)
			return use(focus) == index
		end)
		scope:Hydrate(frame.Label)({
			TextColor3 = tone(focused, Theme.White, Theme.Silver),
		})
		table.insert(
			connections,
			frame.MouseEnter:Connect(function()
				if open then
					setFocus(index)
				end
			end)
		)
		if row.Kind == "Slider" then
			wireSlider(row, index, frame)
		else
			wireToggle(row, index, frame)
		end
	end

	table.insert(
		connections,
		UserInputService.InputChanged:Connect(function(input: InputObject)
			if not dragging then
				return
			end
			local moved = input.UserInputType == Enum.UserInputType.MouseMovement
				or (input.UserInputType == Enum.UserInputType.Touch and input == dragging.Input)
			local width = dragging.Ruler.AbsoluteSize.X
			if moved and width > 0 then
				local along = (input.Position.X - dragging.Ruler.AbsolutePosition.X) / width
				model.Set(dragging.Row.Key, math.round(dragging.Low + math.clamp(along, 0, 1) * (dragging.High - dragging.Low)))
			end
		end)
	)
	table.insert(
		connections,
		UserInputService.InputEnded:Connect(function(input: InputObject)
			if not dragging then
				return
			end
			local kind = input.UserInputType
			if kind == Enum.UserInputType.MouseButton1 or (kind == Enum.UserInputType.Touch and input == dragging.Input) then
				dragging = nil
				sound("UIMove")
			end
		end)
	)

	-----------------------------------------------------------------------------------------------
	-- Back, Reset and opening
	-----------------------------------------------------------------------------------------------
	local function flashChip(chip: any)
		chip.BackgroundColor3 = Theme.White
		Motion.Play(chip, Motion.Settle, { BackgroundColor3 = Theme.Chip })
	end

	function menu.IsOpen(): boolean
		return open
	end

	function menu.Open()
		if open then
			return
		end
		open = true
		root.Visible = true
		-- While this button can be seen, Roblox leaves the mouse free in first person.
		content.Back.Modal = true
		-- A hover that was under way when it last closed doesn't carry over.
		content.Back.Word.TextColor3 = Theme.Silver
		content.Back.Outline.Color = Theme.Graphite
		scrimGroup:Stop()
		scrimGroup:Set(0)
		scrimGroup:To(1, Motion.Settle)
		for i, group in revealGroups do
			group:Reveal((i - 1) * Motion.Stagger, SLIDE_IN, Motion.Settle)
		end
		focusGroup:Reveal(2 * Motion.Stagger, nil, Motion.Settle)
		headerGroup:Stop()
		headerGroup:Set(1)
		content.HeaderRule.Size = UDim2.new(0, 0, headerSize.Y.Scale, headerSize.Y.Offset)
		Motion.Play(content.HeaderRule, Motion.Draw, { Size = headerSize })
		sound("UIConfirm")
		if opts.OnOpenChanged then
			opts.OnOpenChanged(true)
		end
	end

	function menu.Close()
		if not open then
			return
		end
		open = false
		dragging = nil
		confirming = false
		confirm.Visible = false
		content.Back.Modal = false
		for _, group in revealGroups do
			group:To(0, Motion.Exit)
		end
		focusGroup:To(0, Motion.Exit)
		headerGroup:To(0, Motion.Exit)
		scrimGroup:To(0, Motion.Exit, function()
			if not open then
				root.Visible = false
			end
		end)
		model.Flush()
		sound("UIBack")
		if opts.OnOpenChanged then
			opts.OnOpenChanged(false)
		end
	end

	function menu.Toggle()
		if open then
			menu.Close()
		else
			menu.Open()
		end
	end

	-- Reset asks first. This covers the whole screen and takes every click and key, so it has to be answered.
	local confirmBody = confirm.Body
	local confirmGroup = FadeGroup.new(confirm)

	local function askReset()
		if confirming then
			return
		end
		confirming = true
		confirm.Visible = true
		placeConfirmTitle()
		confirmGroup:Stop()
		confirmGroup:Set(0)
		confirmGroup:To(1, Motion.Settle)
		sound("UIMove")
	end

	local function answerReset(yes: boolean)
		if not confirming then
			return
		end
		confirming = false
		confirmGroup:To(0, Motion.Exit, function()
			if not confirming then
				confirm.Visible = false
			end
		end)
		if yes then
			model.Reset()
			flashChip(content.Reset.Chip)
			sound("UIConfirm")
		else
			sound("UIBack")
		end
	end

	function menu.IsConfirming(): boolean
		return confirming
	end

	onPress(content.Back, menu.Close)
	-- Back is outlined: on hover, its word turns White and its outline Silver.
	scope:Hydrate(content.Back)({
		[OnEvent("MouseEnter")] = function()
			Motion.Play(content.Back.Word, Motion.Quick, { TextColor3 = Theme.White })
			Motion.Play(content.Back.Outline, Motion.Quick, { Color = Theme.Silver })
		end,
		[OnEvent("MouseLeave")] = function()
			Motion.Play(content.Back.Word, Motion.Quick, { TextColor3 = Theme.Silver })
			Motion.Play(content.Back.Outline, Motion.Quick, { Color = Theme.Graphite })
		end,
	})
	onPress(content.Reset, askReset)
	onPress(confirmBody.Yes, function()
		answerReset(true)
	end)
	onPress(confirmBody.No, function()
		answerReset(false)
	end)
	scope:Hydrate(confirmBody.No)({
		[OnEvent("MouseEnter")] = function()
			Motion.Play(confirmBody.No.Word, Motion.Quick, { TextColor3 = Theme.White })
		end,
		[OnEvent("MouseLeave")] = function()
			Motion.Play(confirmBody.No.Word, Motion.Quick, { TextColor3 = Theme.Silver })
		end,
	})

	-- The right of the screen is open, so a tap out there closes the menu.
	table.insert(
		connections,
		root.Scrim.InputBegan:Connect(function(input: InputObject)
			local kind = input.UserInputType
			if open and (kind == Enum.UserInputType.MouseButton1 or kind == Enum.UserInputType.Touch) then
				if input.Position.X > content.AbsolutePosition.X + content.AbsoluteSize.X + 24 then
					menu.Close()
				end
			end
		end)
	)

	-- Arrow keys and the gamepad, not WASD: you can still walk while the menu is open.
	function menu.OnInput(input: any): boolean
		if not open then
			return false
		end
		local code = input.KeyCode
		if confirming then
			if code == Enum.KeyCode.Return or code == Enum.KeyCode.ButtonA then
				answerReset(true)
			elseif code == Enum.KeyCode.ButtonB then
				answerReset(false)
			end
			return true
		end
		local count = #ROWS
		if code == Enum.KeyCode.Up or code == Enum.KeyCode.DPadUp then
			setFocus((Fusion.peek(focus) - 2) % count + 1)
		elseif code == Enum.KeyCode.Down or code == Enum.KeyCode.DPadDown then
			setFocus(Fusion.peek(focus) % count + 1)
		elseif code == Enum.KeyCode.Left or code == Enum.KeyCode.DPadLeft then
			step(ROWS[Fusion.peek(focus)], -1)
		elseif code == Enum.KeyCode.Right or code == Enum.KeyCode.DPadRight then
			step(ROWS[Fusion.peek(focus)], 1)
		elseif code == Enum.KeyCode.Return or code == Enum.KeyCode.ButtonA then
			local row = ROWS[Fusion.peek(focus)]
			if row.Kind == "Toggle" then
				step(row, 1)
			end
		elseif code == Enum.KeyCode.R or code == Enum.KeyCode.ButtonX then
			askReset()
		elseif code == Enum.KeyCode.ButtonB then
			menu.Close()
		else
			return false
		end
		return true
	end

	-----------------------------------------------------------------------------------------------
	-- The button
	-----------------------------------------------------------------------------------------------
	local icon = button.Icon
	local ticks = {}
	local bars = {}
	for _, child in icon:GetChildren() do
		if child.Name == "Tick" then
			table.insert(ticks, { Frame = child, Home = child.Position })
		elseif child.Name == "Bar" then
			table.insert(bars, child)
		end
	end
	-- Each tick slides the opposite way to the one before it, like sliders being adjusted.
	local function moveTicks(hovering: boolean)
		for i, entry in ticks do
			local shift = if hovering then BUTTON_TICK_SHIFT * (if i % 2 == 0 then -1 else 1) else 0
			Motion.Play(entry.Frame, Motion.Glide, { Position = entry.Home + UDim2.fromScale(shift, 0) })
		end
		for _, bar in bars do
			Motion.Play(bar, Motion.Quick, { BackgroundColor3 = if hovering then Theme.Silver else Theme.Steel })
		end
	end
	scope:Hydrate(button)({
		[OnEvent("Activated")] = menu.Toggle,
		[OnEvent("MouseEnter")] = function()
			moveTicks(true)
		end,
		[OnEvent("MouseLeave")] = function()
			moveTicks(false)
		end,
	})

	function menu.SetButtonShown(on: boolean)
		if on then
			button.Visible = true
			buttonGroup:To(1, Motion.Settle)
		else
			buttonGroup:To(0, Motion.Exit, function()
				button.Visible = false
			end)
		end
	end

	function menu.Destroy()
		for _, connection in connections do
			connection:Disconnect()
		end
		for _, group in revealGroups do
			group:Stop()
		end
		scrimGroup:Stop()
		focusGroup:Stop()
		headerGroup:Stop()
		buttonGroup:Stop()
		confirmGroup:Stop()
		scope:doCleanup()
	end

	-----------------------------------------------------------------------------------------------
	-- Starting state
	-----------------------------------------------------------------------------------------------
	-- Settings has no key for now, so Back and the button show none, and Back's word stays in the middle of its
	-- outline. Nobody on a touch screen has an R key either, so there Reset's word moves into its chip's place.
	content.Back.Chip.Visible = false
	if opts.Touch then
		content.Reset.Chip.Visible = false
		content.Reset.Word.Position = UDim2.fromScale(0, content.Reset.Word.Position.Y.Scale)
	end
	button.Chip.Visible = false
	for _, bar in bars do
		bar.BackgroundColor3 = Theme.Steel
	end
	root.Visible = false
	confirm.Visible = false

	return menu
end

return SettingsMenu
