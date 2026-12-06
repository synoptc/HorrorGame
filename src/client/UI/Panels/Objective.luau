--[=[
	Objective
	Job: The small panel on the left that says what to do right now, in one or two short lines. The server writes them
	to the player's Objective attribute, one line each, with nothing meaning there's no objective. Q, the d-pad's left, a
	tap or a click collapses it to the left and brings it back. A new objective while it's collapsed lights up the tab.
	It only animates when it appears, goes, or a line comes or goes. When only the words change (a count going up, a new
	room's objective), they're swapped in place, with no fade and nothing moving.
	On a phone or tablet it sits at the top left, its place coming from the screen's edges, so it's always under Roblox's
	top bar and clear of a notch. On a computer or a console it sits halfway down the left side (owner, 2026-12-06:
	"move game objectives to the middle of the screen, still left side"), nearer the edge, where it's easier to glance
	at mid-run.
	Public: Objective.Start(gui)
]=]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local SharedModules = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("SharedModules")
local ControlIcons = require(SharedModules:WaitForChild("ControlIcons"))
local Theme = require(SharedModules:WaitForChild("UITheme"))

local Foundation = script.Parent.Parent:WaitForChild("Foundation")
local Motion = require(Foundation:WaitForChild("Motion"))
local FadeGroup = require(Foundation:WaitForChild("FadeGroup"))
local InputDevice = require(Foundation:WaitForChild("InputDevice"))
local Screen = require(Foundation:WaitForChild("Screen"))

local Objective = {}

local OUT_OF_SIGHT = UDim2.fromScale(-1.02, 0)
local KEY_FOR_DEVICE = { Keyboard = "Q", Xbox = "DPadLeft", PlayStation = "DPadLeft" }
-- On a computer or console: pixels from the screen's left. It's halfway down.
local DESKTOP_LEFT = 40

function Objective.Start(gui: ScreenGui)
	local root = gui:FindFirstChild("Objective") :: any
	if not root then
		return
	end
	local head = root.Head
	local inner = root.Body.Inner
	local rows = { inner.Step1, inner.Step2 }

	Screen.Watch(function(edges)
		if Screen.Touch() then
			root.AnchorPoint = Vector2.zero
			root.Position = UDim2.fromOffset(edges.Left, edges.Top)
		else
			-- On a computer or console there's no notch, so it sits nearer the left, its middle halfway down.
			root.AnchorPoint = Vector2.new(0, 0.5)
			root.Position = UDim2.new(0, DESKTOP_LEFT, 0.5, 0)
		end
	end)

	local headGroup = FadeGroup.new(head)
	local panelGroups = { FadeGroup.new(inner.Band), FadeGroup.new(inner.Blade) }
	local rowGroups = { FadeGroup.new(rows[1]), FadeGroup.new(rows[2]) }

	local collapsed = false
	local current = ""
	local changeToken = 0
	-- Which rows are showing a line, or coming in to.
	local rowShown = { false, false }

	local function shownCount(): number
		return (if rowShown[1] then 1 else 0) + (if rowShown[2] then 1 else 0)
	end

	local function fit(count: number)
		-- The band only runs as deep as the lines it holds.
		local depth = if count >= 2 then 1 else 0.52
		inner.Band.Size = UDim2.fromScale(1, depth)
		inner.Blade.Size = UDim2.new(0, 2, depth, 0)
	end

	-- The panel's first showing: each row comes in, a little after the one above.
	local function showLines(lines: { string })
		fit(#lines)
		for i, row in rows do
			row.Visible = lines[i] ~= nil
			rowShown[i] = lines[i] ~= nil
			if lines[i] then
				row.Text.Text = lines[i]
				rowGroups[i]:Reveal((i - 1) * Motion.Stagger * 3, Vector2.new(-8, 0), Motion.Settle)
			end
		end
	end

	-- Already showing: the words are swapped in place, with no animation. Only a row that wasn't there comes in, and
	-- one that's no longer needed goes, and the band shrinks once it has.
	local function updateLines(lines: { string })
		if #lines >= shownCount() then
			fit(#lines)
		end
		for i, row in rows do
			local line = lines[i]
			if line then
				row.Text.Text = line
				if not rowShown[i] then
					rowShown[i] = true
					row.Visible = true
					rowGroups[i]:Reveal(0, Vector2.new(-8, 0), Motion.Settle)
				end
			elseif rowShown[i] then
				rowShown[i] = false
				rowGroups[i]:To(0, Motion.Exit, function()
					if not rowShown[i] then
						row.Visible = false
						fit(shownCount())
					end
				end)
			end
		end
	end

	local function setObjective(text: string)
		if text == current then
			return
		end
		local wasShowing = current ~= ""
		current = text
		changeToken += 1
		local token = changeToken

		local lines = {}
		for line in string.gmatch(text, "[^\n]+") do
			if #lines < 2 then
				table.insert(lines, line)
			end
		end

		if #lines == 0 then
			headGroup:To(0, Motion.Exit, function()
				if token == changeToken then
					root.Visible = false
				end
			end)
			for _, group in panelGroups do
				group:To(0, Motion.Exit)
			end
			for _, group in rowGroups do
				group:To(0, Motion.Exit)
			end
			rowShown[1], rowShown[2] = false, false
			return
		end

		root.Visible = true
		if collapsed then
			-- It stays closed, as they chose, but the tab says something changed.
			updateLines(lines)
			head.Tab.Label.TextColor3 = Theme.White
			Motion.Play(head.Tab.Label, Motion.Cinematic, { TextColor3 = Theme.Silver })
		elseif wasShowing then
			updateLines(lines)
		else
			headGroup:Set(0)
			headGroup:To(1, Motion.Settle)
			for _, group in panelGroups do
				group:Reveal(Motion.Stagger, Vector2.new(-8, 0), Motion.Settle)
			end
			showLines(lines)
		end
	end

	local function toggle()
		if current == "" then
			return
		end
		collapsed = not collapsed
		Motion.Play(inner, if collapsed then Motion.Glide else Motion.Settle, {
			Position = if collapsed then OUT_OF_SIGHT else UDim2.fromScale(0, 0),
		})
		Motion.Play(head.Arrow, Motion.Glide, { Rotation = if collapsed then 180 else 0 })
	end

	local function showKey(device: string)
		local name = KEY_FOR_DEVICE[device]
		local image = name and (ControlIcons :: any)[device][name]
		head.Key.Visible = image ~= nil
		head.Key.Image = image or ""
	end
	showKey(InputDevice.Current())
	InputDevice.Changed:Connect(showKey)

	head.Hit.Activated:Connect(toggle)
	UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
		if not processed and (input.KeyCode == Enum.KeyCode.Q or input.KeyCode == Enum.KeyCode.DPadLeft) then
			toggle()
		end
	end)

	headGroup:Set(0)
	for _, group in panelGroups do
		group:Set(0)
	end
	for _, group in rowGroups do
		group:Set(0)
	end
	local player = Players.LocalPlayer
	local function read()
		setObjective(player:GetAttribute("Objective") or "")
	end
	player:GetAttributeChangedSignal("Objective"):Connect(read)
	read()
end

return Objective
