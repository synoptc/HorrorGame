--[=[
	DeathPanel
	Job: Makes the "It got you" screen work. It only draws and takes input. What's on it and what the choice does are
	decided by Caught, which tells it through Show and Update.
	The arrival is one slow sequence: out of black, the title flickers on like a failing bulb, your distance counts up,
	then the choices arrive. Choices can't be pressed until they've arrived, so a key or tap still going from the jump
	scare can't choose anything. While it's up, the figure and the film drift very slightly.
	On a touch screen each choice is at least TOUCH_ROW tall, and on a phone the title moves down just clear of Roblox's
	top bar.
	Public: DeathPanel.new(root, opts) returns a panel with .Show(info), .Update(info), .Hide(), .IsOpen(),
	.SetHintShown(on), .OnInput(input) returns true if it used the key, .Destroy().
	info: Meters (the number that counts up: rooms cleared), Best, Note, Primary ("Spectate", "PlayAgain" or "None"),
	PrimaryHelp
	opts: Touch (boolean), Format(number), OnChoose(name) with "Spectate", "PlayAgain" or "Options",
	OnOpenChanged(open), Sound(name)
]=]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Packages = ReplicatedStorage:WaitForChild("Packages")
local SharedModules = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("SharedModules")
local Fusion = require(Packages:WaitForChild("Fusion"))
local Theme = require(SharedModules:WaitForChild("UITheme"))

local Foundation = script.Parent.Parent.Foundation
local Motion = require(Foundation.Motion)
local FadeGroup = require(Foundation.FadeGroup)
local Screen = require(Foundation.Screen)

local OnEvent = Fusion.OnEvent
local peek = Fusion.peek

local DeathPanel = {}

-- On a touch screen, no choice is shorter than this, in pixels.
local TOUCH_ROW = 44

-- The timeline, in seconds after the panel opens.
local TITLE_AT = 0.25
local STATS_AT = 0.75
local OPTIONS_AT = 1.0
local OPTION_GAP = 0.06
local FOOTER_AT = 1.35
-- Longer than the options take to arrive, so nothing can be pressed before you can read it.
local ARMED_AT = 1.5

-- The title coming on: how bright, then for how long.
local FLICKER = {
	{ 0.35, 0.06 },
	{ 0.05, 0.05 },
	{ 0.6, 0.07 },
	{ 0.2, 0.05 },
	{ 0.85, 0.08 },
	{ 0.55, 0.05 },
	{ 1, 0 },
}

-- The small movements behind the text. They update less often than the screen, which also suits old film.
local IDLE_STEP = 1 / 24
local FIGURE_DRIFT = 0.008
local DUST_JITTER = 2
local LIGHT_WAVER = 0.12
local PRISM_WAVER = 0.35
local TITLE_DIP_ABOVE = 0.42
local TITLE_DIP_TO = 0.82

local SLIDE_UP = Vector2.new(0, 6)

function DeathPanel.new(root: Frame, opts: any)
	local scope = Fusion.scoped(Fusion)
	local panel = {}
	local connections: { RBXScriptConnection } = {}

	local title = root.Title
	local stats = root.Stats
	local options = root.Options
	local footer = root.Footer
	local focusBar = options.Focus
	local backdrop = root.Backdrop

	local open = false
	local armed = false
	local showToken = 0
	local current: any = nil

	local function sound(name: string)
		if opts.Sound then
			opts.Sound(name)
		end
	end

	-----------------------------------------------------------------------------------------------
	-- Set up the fades while everything still looks like its design
	-----------------------------------------------------------------------------------------------
	local titleGroup = FadeGroup.new(title.Text)
	local statsGroup = FadeGroup.new(stats)
	local footerGroup = FadeGroup.new(footer)
	local focusGroup = FadeGroup.new(focusBar)
	-- The design has rows for going back to a lobby and a paid revive too. This game has neither, so only the first
	-- row is used, for Spectate or Play Again.
	options.Lobby.Visible = false
	options.Revive.Visible = false
	local rows = {
		{ Frame = options.Spectate, Id = "Primary" },
	}
	for _, row in rows do
		row.Group = FadeGroup.new(row.Frame)
		row.Label = scope:Value(row.Frame.Label.Text)
		row.Enabled = scope:Value(true)
		row.Height = row.Frame.Position.Y.Scale
		row.Help = ""
	end

	-- A black sheet over everything, so one fade covers the whole panel on the way in and out.
	local cover = Instance.new("Frame")
	cover.Name = "Cover"
	cover.Size = UDim2.fromScale(1, 1)
	cover.BackgroundColor3 = Color3.new(0, 0, 0)
	cover.BorderSizePixel = 0
	cover.ZIndex = 10
	cover.Parent = root

	-- While you're spectating, a small way back to these choices. It's built from the design's own legend.
	local hint = Instance.new("TextButton")
	hint.Name = "DeathOptionsHint"
	hint.Text = ""
	hint.BackgroundTransparency = 1
	hint.AutoButtonColor = false
	hint.AnchorPoint = Vector2.new(0.5, 1)
	hint.Position = UDim2.new(0.5, 0, 1, -26)
	hint.Size = UDim2.fromScale(0.3, 0.036)
	hint.ZIndex = 24
	hint.Visible = false
	local hintSize = Instance.new("UISizeConstraint")
	hintSize.MinSize = Vector2.new(200, 26)
	hintSize.Parent = hint
	local hintLegend = footer.Legend:Clone()
	hintLegend.AnchorPoint = Vector2.new(0, 0)
	hintLegend.Position = UDim2.fromScale(0, 0)
	hintLegend.Size = UDim2.fromScale(1, 1)
	hintLegend.ChipW:Destroy()
	hintLegend.ChipS:Destroy()
	hintLegend.WordChoose:Destroy()
	hintLegend.WordConfirm.Text = "Options"
	hintLegend.WordConfirm.Size = UDim2.fromScale(0.4, 0.86)
	hintLegend.Parent = hint
	hint.Parent = root.Parent

	-----------------------------------------------------------------------------------------------
	-- Phones and tablets. This comes before anything remembers where the title is.
	-----------------------------------------------------------------------------------------------
	Screen.Watch(function(edges)
		footer.Position = UDim2.new(0.5, 0, 1, -edges.Bottom)
		hint.Position = UDim2.new(0.5, 0, 1, -edges.Bottom)
	end)
	local optionsShape = options:FindFirstChildOfClass("UIAspectRatioConstraint")
	local optionsMinimum = options:FindFirstChildOfClass("UISizeConstraint")
	if opts.Touch and optionsShape and optionsMinimum then
		-- Each choice is a share of the frame's height, so the frame grows until a choice is TOUCH_ROW tall.
		local height = math.round(TOUCH_ROW / options.Spectate.Size.Y.Scale)
		optionsMinimum.MinSize = Vector2.new(math.ceil(height * optionsShape.AspectRatio), height)
	end
	if Screen.Phone() then
		-- The top of the title's frame is empty line space, but its letters start just below, so the frame clears the bar.
		local top = title.Position.Y.Scale * root.AbsoluteSize.Y - title.AnchorPoint.Y * title.AbsoluteSize.Y
		title.Position += UDim2.fromOffset(0, math.ceil(math.max(0, Screen.Bar() - top)))
	end

	local dividerSize = stats.Divider.Size
	local titleHome = title.Position

	-----------------------------------------------------------------------------------------------
	-- The choices
	-----------------------------------------------------------------------------------------------
	local focus = scope:Value(1)

	local function usable(index: number): boolean
		local row = rows[index]
		return row.Frame.Visible and peek(row.Enabled)
	end

	local function firstUsable(): number?
		for i = 1, #rows do
			if usable(i) then
				return i
			end
		end
		return nil
	end

	scope:Hydrate(focusBar)({
		Position = scope:Tween(
			scope:Computed(function(use)
				return UDim2.fromScale(0, rows[use(focus)].Height)
			end),
			Motion.Glide
		),
	})

	local function showHelp()
		footer.Help.Text = rows[peek(focus)].Help
	end

	local function setFocus(index: number)
		if peek(focus) ~= index then
			focus:set(index)
			showHelp()
			if open then
				footer.Help.TextTransparency = 0.55
				Motion.Play(footer.Help, Motion.Settle, { TextTransparency = 0 })
				sound("UIMove")
			end
		end
	end

	local function moveFocus(direction: number)
		local index = peek(focus)
		for _ = 1, #rows do
			index = (index - 1 + direction) % #rows + 1
			if usable(index) then
				setFocus(index)
				return
			end
		end
	end

	local function choose(index: number)
		if not armed or not usable(index) then
			return
		end
		sound("UIConfirm")
		local id = rows[index].Id
		if id == "Primary" then
			id = current.Primary
		end
		if opts.OnChoose then
			opts.OnChoose(id)
		end
	end

	for index, row in rows do
		local labelColor = scope:Tween(
			scope:Computed(function(use)
				if not use(row.Enabled) then
					return Theme.Graphite
				end
				return if use(focus) == index then Theme.White else Theme.Silver
			end),
			Motion.Quick
		)
		scope:Hydrate(row.Frame.Label)({
			Text = row.Label,
			TextColor3 = labelColor,
		})
		scope:Hydrate(row.Frame)({
			[OnEvent("Activated")] = function()
				if usable(index) then
					setFocus(index)
				end
				choose(index)
			end,
			[OnEvent("MouseEnter")] = function()
				if open and armed and usable(index) then
					setFocus(index)
				end
			end,
		})
	end

	-----------------------------------------------------------------------------------------------
	-- What's on it
	-----------------------------------------------------------------------------------------------
	local countStop: (() -> ())? = nil
	local counting = false

	function panel.Update(info: any)
		current = info
		if not counting then
			stats.Distance.Value.Text = opts.Format(info.Meters)
		end
		stats.Best.Value.Text = opts.Format(info.Best)
		stats.Note.Text = info.Note or ""

		rows[1].Label:set(if info.Primary == "PlayAgain" then "Play Again" else "Spectate")
		rows[1].Enabled:set(info.Primary ~= "None")
		rows[1].Help = info.PrimaryHelp or ""

		-- If the focused choice has just gone away, move to one that's still there.
		if not usable(peek(focus)) then
			local index = firstUsable()
			if index then
				setFocus(index)
			end
		end
		local anyone = firstUsable() ~= nil
		focusBar.Visible = anyone
		footer.Help.Text = if anyone then rows[peek(focus)].Help else (info.PrimaryHelp or "")
	end

	-----------------------------------------------------------------------------------------------
	-- The drift behind the text
	-----------------------------------------------------------------------------------------------
	local figure = backdrop.Figure
	local dust = backdrop.Dust
	local lightRight = backdrop.LightRight
	local lightLeft = backdrop.LightTopLeft
	local prismRight = backdrop.PrismRight
	local prismLeft = backdrop.PrismLeft
	local lightRightHome = lightRight.GroupTransparency
	local lightLeftHome = lightLeft.GroupTransparency

	local idle: RBXScriptConnection? = nil
	local titleSteady = false
	local titleDipped = false

	local function stopIdle()
		if idle then
			idle:Disconnect()
			idle = nil
		end
	end

	local function startIdle()
		stopIdle()
		local clock, gap = 0, 0
		idle = RunService.Heartbeat:Connect(function(dt: number)
			clock += dt
			gap += dt
			if gap < IDLE_STEP then
				return
			end
			gap = 0
			figure.Position = UDim2.fromScale(
				math.noise(clock * 0.16, 3.7) * FIGURE_DRIFT,
				math.noise(clock * 0.12, 9.1) * FIGURE_DRIFT
			)
			dust.Position = UDim2.fromOffset(
				math.round(math.noise(clock * 7, 1.3) * DUST_JITTER),
				math.round(math.noise(clock * 7, 7.7) * DUST_JITTER)
			)
			lightRight.GroupTransparency = math.clamp(lightRightHome + math.noise(clock * 0.4, 5.5) * LIGHT_WAVER, 0, 1)
			lightLeft.GroupTransparency = math.clamp(lightLeftHome + math.noise(clock * 0.3, 2.4) * LIGHT_WAVER, 0, 1)
			prismRight.GroupTransparency = math.clamp(math.abs(math.noise(clock * 0.3, 1.9)) * PRISM_WAVER, 0, 1)
			prismLeft.GroupTransparency = math.clamp(math.abs(math.noise(clock * 0.25, 6.2)) * PRISM_WAVER, 0, 1)
			-- Now and then the title dips, like a bulb that's nearly gone.
			if titleSteady then
				local dipped = math.noise(clock * 2.1, 2.2) > TITLE_DIP_ABOVE
				if dipped ~= titleDipped then
					titleDipped = dipped
					titleGroup:Set(if dipped then TITLE_DIP_TO else 1)
				end
			end
		end)
	end

	-----------------------------------------------------------------------------------------------
	-- Arriving and leaving
	-----------------------------------------------------------------------------------------------
	function panel.IsOpen(): boolean
		return open
	end

	function panel.Show(info: any)
		if open then
			panel.Update(info)
			return
		end
		open = true
		armed = false
		titleSteady = false
		titleDipped = false
		counting = true
		showToken += 1
		local token = showToken

		panel.Update(info)
		local start = firstUsable()
		if start then
			focus:set(start)
			showHelp()
		end

		root.Visible = true
		-- While this button can be seen, Roblox leaves the mouse free in first person.
		options.Spectate.Modal = true
		panel.SetHintShown(false)
		startIdle()

		cover.Visible = true
		cover.BackgroundTransparency = 0
		Motion.Play(cover, Motion.Cinematic, { BackgroundTransparency = 1 })
		task.delay(Motion.Cinematic.Time, function()
			if showToken == token then
				cover.Visible = false
			end
		end)

		titleGroup:Stop()
		titleGroup:Set(0)
		title.Wear.Visible = false
		title.Position = titleHome + UDim2.fromOffset(0, 6)
		Motion.Play(title, Motion.Cinematic, { Position = titleHome })
		task.delay(TITLE_AT, function()
			for _, step in FLICKER do
				if showToken ~= token then
					return
				end
				titleGroup:Set(step[1])
				if step[2] > 0 then
					task.wait(step[2])
				end
			end
			title.Wear.Visible = true
			titleSteady = true
		end)

		statsGroup:Reveal(STATS_AT, SLIDE_UP, Motion.Settle)
		stats.Distance.Value.Text = opts.Format(0)
		stats.Divider.Size = UDim2.new(0, 1, 0, 0)
		task.delay(STATS_AT, function()
			if showToken ~= token then
				return
			end
			Motion.Play(stats.Divider, Motion.Draw, { Size = dividerSize })
			if countStop then
				countStop()
			end
			countStop = Motion.Drive(Motion.Count, function(k: number)
				stats.Distance.Value.Text = opts.Format(math.round(current.Meters * k))
			end, function()
				counting = false
				stats.Distance.Value.Text = opts.Format(current.Meters)
			end)
		end)

		for i, row in rows do
			row.Group:Reveal(OPTIONS_AT + (i - 1) * OPTION_GAP, SLIDE_UP, Motion.Settle)
		end
		focusGroup:Reveal(OPTIONS_AT, nil, Motion.Settle)
		footerGroup:Reveal(FOOTER_AT, nil, Motion.Settle)

		task.delay(ARMED_AT, function()
			if showToken == token then
				armed = true
			end
		end)

		if opts.OnOpenChanged then
			opts.OnOpenChanged(true)
		end
	end

	function panel.Hide()
		if not open then
			return
		end
		open = false
		armed = false
		titleSteady = false
		counting = false
		showToken += 1
		options.Spectate.Modal = false
		if countStop then
			countStop()
			countStop = nil
		end
		cover.Visible = true
		Motion.Play(cover, Motion.Exit, { BackgroundTransparency = 0 })
		task.delay(Motion.Exit.Time, function()
			if not open then
				root.Visible = false
				stopIdle()
			end
		end)
		if opts.OnOpenChanged then
			opts.OnOpenChanged(false)
		end
	end

	function panel.SetHintShown(on: boolean)
		hint.Visible = on
	end

	local function backToOptions()
		if opts.OnChoose then
			opts.OnChoose("Options")
		end
	end
	table.insert(connections, hint.Activated:Connect(backToOptions))
	local hintArea = Screen.Hit(hint)
	if hintArea then
		table.insert(connections, hintArea.Activated:Connect(backToOptions))
	end

	function panel.OnInput(input: any): boolean
		local code = input.KeyCode
		local isConfirm = code == Enum.KeyCode.E or code == Enum.KeyCode.Return or code == Enum.KeyCode.ButtonA
		if not open then
			if hint.Visible and isConfirm then
				if opts.OnChoose then
					opts.OnChoose("Options")
				end
				return true
			end
			return false
		end
		if not armed then
			-- Eaten, so it can't reach anything underneath while the panel arrives.
			return true
		end
		if code == Enum.KeyCode.W or code == Enum.KeyCode.Up or code == Enum.KeyCode.DPadUp then
			moveFocus(-1)
		elseif code == Enum.KeyCode.S or code == Enum.KeyCode.Down or code == Enum.KeyCode.DPadDown then
			moveFocus(1)
		elseif isConfirm then
			choose(peek(focus))
		else
			return false
		end
		return true
	end

	function panel.Destroy()
		showToken += 1
		stopIdle()
		if countStop then
			countStop()
		end
		for _, connection in connections do
			connection:Disconnect()
		end
		for _, row in rows do
			row.Group:Stop()
		end
		titleGroup:Stop()
		statsGroup:Stop()
		focusGroup:Stop()
		footerGroup:Stop()
		hint:Destroy()
		scope:doCleanup()
	end

	-----------------------------------------------------------------------------------------------
	-- Starting state
	-----------------------------------------------------------------------------------------------
	if opts.Touch then
		-- Nobody on a touch screen has keys. The help line takes the legend's place, which also gives the options
		-- more room on the smallest phones.
		footer.Legend.Visible = false
		footer.Help.Position = UDim2.fromScale(0, 0.54)
		hintLegend.ChipE.Visible = false
	end
	root.Visible = false

	return panel
end

return DeathPanel
