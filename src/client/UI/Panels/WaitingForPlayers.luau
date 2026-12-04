--[=[
	WaitingForPlayers
	Job: The quiet screen while you wait to join your team. One row per player: a faint empty line until they're here,
	then their name slides in. It only draws. JoinWait decides when it shows and what it says. The page stays
	under Roblox's top bar, and fills a phone's height (Screen.FitPage).
	Public: WaitingForPlayers.new(root) returns a panel with .Show(expected), .SetPlayers(list), .SetHelp(text),
	.SetCountdown(seconds), .Hide(). A list entry is { Id = number, Name = string }. SetCountdown(nil) hides the small
	countdown at the bottom.
]=]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local SharedModules = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("SharedModules")
local Theme = require(SharedModules:WaitForChild("UITheme"))

local Foundation = script.Parent.Parent.Foundation
local Motion = require(Foundation.Motion)
local FadeGroup = require(Foundation.FadeGroup)
local Screen = require(Foundation.Screen)

local SLOT_COUNT = 6
local SLIDE_PIXELS = 10

local WaitingForPlayers = {}

function WaitingForPlayers.new(root: Frame)
	local panel = {}
	local slots = {}
	local showing = false
	local expected = 0

	Screen.FitPage((root :: any).Content)

	for i = 1, SLOT_COUNT do
		local frame = (root :: any).Content.Slots[`Slot{i}`]
		slots[i] = { Frame = frame, Label = frame.PlayerName, Line = frame.Line, Home = frame.PlayerName.Position, Id = nil }
	end

	local function clearSlot(slot: any, animate: boolean)
		slot.Id = nil
		if animate then
			Motion.Play(slot.Label, Motion.Quick, { TextTransparency = 1 })
			Motion.Play(slot.Line, Motion.Glide, { BackgroundColor3 = Theme.Graphite })
		else
			slot.Label.TextTransparency = 1
			slot.Line.BackgroundColor3 = Theme.Graphite
		end
	end

	local function fillSlot(slot: any, entry: any)
		slot.Id = entry.Id
		slot.Label.Text = entry.Name
		slot.Label.TextTransparency = 1
		slot.Label.Position = slot.Home + UDim2.fromOffset(-SLIDE_PIXELS, 0)
		Motion.Play(slot.Label, Motion.Settle, { TextTransparency = 0, Position = slot.Home })
		Motion.Play(slot.Line, Motion.Settle, { BackgroundColor3 = Theme.Steel })
	end

	local function showRows(count: number)
		for i, slot in slots do
			slot.Frame.Visible = i <= count
		end
	end

	-- Comes straight up with no fade: a player arriving has nothing on screen yet, and a black screen is what they expect.
	function panel.Show(count: number)
		expected = count
		showRows(expected)
		if not showing then
			showing = true
			for _, slot in slots do
				clearSlot(slot, false)
			end
			root.Visible = true
		end
	end

	-- Players keep the row they arrived on, so nobody's name jumps as others join.
	function panel.SetPlayers(list: { any })
		local here = {}
		for _, entry in list do
			here[entry.Id] = true
		end
		for _, slot in slots do
			if slot.Id and not here[slot.Id] then
				clearSlot(slot, true)
			end
		end
		for _, entry in list do
			local placed = false
			for _, slot in slots do
				if slot.Id == entry.Id then
					placed = true
					break
				end
			end
			if not placed then
				for _, slot in slots do
					if not slot.Id then
						fillSlot(slot, entry)
						break
					end
				end
			end
		end
		showRows(math.clamp(math.max(expected, #list), 0, SLOT_COUNT))
	end

	function panel.SetHelp(text: string)
		root.Content.Help.Text = text
	end

	local countdown = (root :: any).Content:FindFirstChild("Countdown") :: TextLabel?
	function panel.SetCountdown(seconds: number?)
		if not countdown then
			return
		end
		countdown.Visible = seconds ~= nil
		if seconds then
			local whole = math.max(0, math.ceil(seconds))
			countdown.Text = string.format("%d:%02d", whole // 60, whole % 60)
		end
	end

	function panel.Hide()
		if not showing then
			return
		end
		showing = false
		local fade = FadeGroup.new(root)
		fade:To(0, Motion.Settle, function()
			root.Visible = false
			fade:Set(1)
		end)
	end

	return panel
end

return WaitingForPlayers
