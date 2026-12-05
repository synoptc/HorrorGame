--[=[
	ColorCall
	Job: The Color Call room on this client (tag ColorCall on its Logic.Lamp).
	- The pads follow the lamp's Spin on the shared clock: each pad (by its Slot) shows the colour that step gives it,
	  in the builder's own colours for that pad, so the spin is smooth and in step on every screen. Every step ticks.
	- The big lamp glows the called Color until RoundEnd on the shared clock, and its light washes the room in it. A
	  blip plays as each colour comes. With no colour called (before the first, in the rest and the spin between
	  rounds, once solved) it's plain white, so you can see when a round is over.
	- The screen over the entrance (Logic.Cue) shows the colour's name, so nobody has to tell the colours apart by eye,
	  and a bar running down to RoundEnd, both above the builder's cone that covers its lower half. Its small light
	  takes the colour too. In the rest it says NICE or MISSED, and it's blank while the pads spin. The count is on the
	  small lamps, the exit's lamps and the objective.
	- The five small lamps (Logic.RoundLamps) light white, one per round won. A lost round blinks them all, then dark.
	  Nothing but the pads and the called colour uses a pad's colour, so no flash reads as "go to red".
	- A won round flashes its pad bright, with a chime; a lost one plays a buzz.
	The server side is ServerModules/PuzzleRooms/ColorCall. Numbers and colours are in GameSettings.PuzzleRooms.
	Public: ColorCall.Init()
]=]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local SharedModules = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("SharedModules")
local GameSettings = require(SharedModules:WaitForChild("GameSettings"))

local Common = require(script.Parent:WaitForChild("Common"))

local ROOM = GameSettings.PuzzleRooms.ColorCall

local ColorCall = {}

-- Rooms further than this from the camera aren't drawn, in studs.
local DRAW_DISTANCE = 160
local WHITE = Color3.new(1, 1, 1)

-- A colour's letter in the Spin attribute is its first.
local NAMES: { [string]: string } = {}
for name in ROOM.Colors do
	NAMES[string.sub(name, 1, 1)] = name
end

-- One step of a spin: when it starts, in seconds after SpinAt, and the colour on each slot.
type Step = { At: number, Colors: { string } }

-- A colour's pad as the builder made it: its glowing edge and its floor.
type Look = { Edge: Color3, Floor: Color3? }

type RoomState = {
	Lamp: Instance,
	Big: BasePart,
	Glow: PointLight?,
	CueLight: PointLight?,
	Word: TextLabel?,
	Bar: Frame?,
	Rounds: { [number]: BasePart },
	Pads: { [number]: { Edge: BasePart, Floor: BasePart? } }, -- By Slot.
	Looks: { [string]: Look }, -- By colour.
	SpinText: string, -- The Spin attribute Steps came from.
	Steps: { Step },
	Step: number, -- The step drawn last, so each new one ticks once.
}

local rooms: { [Instance]: RoomState } = {}

-- The lamp's Spin attribute as steps: "seconds after SpinAt:a letter per slot", one per step, comma separated.
local function readSpin(text: string): { Step }
	local steps = {}
	for _, entry in string.split(text, ",") do
		local at, letters = string.match(entry, "^([%d%.]+):(%a+)$")
		if at and letters then
			local colors = {}
			for slot = 1, #letters do
				colors[slot] = NAMES[string.sub(letters, slot, slot)]
			end
			table.insert(steps, { At = tonumber(at) :: number, Colors = colors })
		end
	end
	return steps
end

local function watchRoom(lamp: Instance): { RBXScriptConnection }?
	local logic = lamp.Parent
	local big = lamp:WaitForChild("BigLight", 10) :: BasePart?
	local padsFolder = logic and logic:WaitForChild("Pads", 10)
	local roundsModel = logic and logic:WaitForChild("RoundLamps", 10)
	local cue = logic and logic:WaitForChild("Cue", 10)
	if not (big and padsFolder and roundsModel) then
		return nil
	end

	local rounds = {}
	for _, part in roundsModel:GetChildren() do
		local index = part:GetAttribute("Index")
		if type(index) == "number" and part:IsA("BasePart") then
			rounds[index] = part
		end
	end

	-- Each pad's colour as the builder made it is that colour's look, wherever the colour goes in a spin.
	local pads, looks = {}, {}
	for _, model in padsFolder:GetChildren() do
		local name = model:GetAttribute("Color")
		local slot = model:GetAttribute("Slot")
		local edge = model:WaitForChild("NeonPad", 10) :: BasePart?
		local floor = model:WaitForChild("Pad", 10) :: BasePart?
		if type(name) == "string" and type(slot) == "number" and edge then
			pads[slot] = { Edge = edge, Floor = floor }
			looks[name] = { Edge = edge.Color, Floor = if floor then floor.Color else nil }
		end
	end

	local screen = cue and cue:FindFirstChild("Scre")
	local display = screen and screen:FindFirstChild("Display")
	local cueLamp = cue and cue:FindFirstChild("Cue")
	local state: RoomState = {
		Lamp = lamp,
		Big = big,
		Glow = big:FindFirstChild("Glow") :: PointLight?,
		CueLight = cueLamp and cueLamp:FindFirstChildWhichIsA("PointLight", true) :: PointLight?,
		Word = display and display:FindFirstChild("Word", true) :: TextLabel?,
		Bar = display and display:FindFirstChild("Bar", true) :: Frame?,
		Rounds = rounds,
		Pads = pads,
		Looks = looks,
		SpinText = "",
		Steps = {},
		Step = 0,
	}
	rooms[lamp] = state

	return {
		lamp:GetAttributeChangedSignal("RoundAt"):Connect(function()
			Common.PlayAt("Blink", big, 1.2, 1)
		end),
		lamp:GetAttributeChangedSignal("ResultAt"):Connect(function()
			if lamp:GetAttribute("Result") == "Win" then
				Common.PlayAt("Correct", big, 1, 0.8)
			else
				Common.PlayAt("Wrong", big, 1, 0.6)
			end
		end),
	}
end

local function draw(state: RoomState)
	local lamp = state.Lamp
	local now = Common.Now()
	local solved = lamp:GetAttribute("Solved") == true
	local calledName = lamp:GetAttribute("Color") or ""
	local roundAt = lamp:GetAttribute("RoundAt") or 0
	local roundEnd = lamp:GetAttribute("RoundEnd") or 0
	local wins = lamp:GetAttribute("Wins") or 0
	local result = lamp:GetAttribute("Result")
	local resultAt = lamp:GetAttribute("ResultAt") or 0
	local resultColor = lamp:GetAttribute("ResultColor") or ""
	local flashing = now - resultAt < ROOM.FlashTime

	-- Where the spin has got to on the shared clock. Each new step ticks, like a wheel slowing down.
	local spinText = lamp:GetAttribute("Spin") or ""
	if spinText ~= state.SpinText then
		state.SpinText = spinText
		state.Steps = readSpin(spinText)
		state.Step = 0
	end
	local since = now - (lamp:GetAttribute("SpinAt") or 0)
	local step = 1
	for index, entry in state.Steps do
		if since >= entry.At then
			step = index
		end
	end
	local lastStep = state.Steps[#state.Steps]
	local spinning = lastStep ~= nil and since >= 0 and since < lastStep.At
	if step ~= state.Step then
		if state.Step ~= 0 then
			Common.PlayAt("ButtonClick", state.Big, 1.5, 0.3)
		end
		state.Step = step
	end
	local arrangement = if state.Steps[step] then state.Steps[step].Colors else {}

	-- The colour being called, if a round is on.
	local color = if not solved and calledName ~= "" then ROOM.Colors[calledName] else nil

	state.Big.Color = color or ROOM.LampRest
	if state.Glow then
		state.Glow.Enabled = true
		state.Glow.Color = color or ROOM.LampRest
		state.Glow.Brightness = if color then 1.6 else ROOM.RestGlow
	end
	if state.CueLight then
		state.CueLight.Color = color or ROOM.LampRest
	end

	local left = if roundEnd > roundAt then math.clamp((roundEnd - now) / (roundEnd - roundAt), 0, 1) else 0
	if state.Word then
		local resting = if result == "Win" then "NICE" elseif result == "Lose" then "MISSED" else ""
		state.Word.Text = if solved then "OPEN"
			elseif color then string.upper(calledName)
			elseif spinning then ""
			else resting
		state.Word.TextColor3 = color or ROOM.LampRest
	end
	if state.Bar then
		state.Bar.Size = UDim2.fromScale(if color then left else 0, 1)
		state.Bar.BackgroundColor3 = color or WHITE
	end

	-- A lost round: every small lamp blinks a few times, then they're all dark.
	local lost = flashing and result == "Lose" and not solved
	local blinkOn = math.floor((now - resultAt) * 9) % 2 == 0
	for index, part in state.Rounds do
		part.Color = if lost then (if blinkOn then ROOM.RoundOn else ROOM.RoundOff)
			elseif index <= wins then ROOM.RoundOn
			else ROOM.RoundOff
	end

	-- Each pad in the colour it has now. The pad of a won round flashes.
	for slot, pad in state.Pads do
		local padColor = arrangement[slot]
		local look = padColor and state.Looks[padColor]
		if look then
			local glow = 0
			if flashing and result == "Win" and padColor == resultColor then
				glow = 1 - (now - resultAt) / ROOM.FlashTime
			end
			pad.Edge.Color = look.Edge:Lerp(WHITE, glow * 0.7)
			if pad.Floor and look.Floor then
				pad.Floor.Color = look.Floor
			end
		end
	end
end

function ColorCall.Init()
	Common.Follow("ColorCall", watchRoom, function(lamp)
		rooms[lamp] = nil
	end)
	RunService.RenderStepped:Connect(function()
		for _, state in rooms do
			if Common.Near(state.Big.Position, DRAW_DISTANCE) then
				draw(state)
			end
		end
	end)
end

return ColorCall
