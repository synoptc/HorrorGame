--[=[
	ColorCall
	Job: A puzzle room with four coloured pads in the floor (red, blue, green, yellow), a big lamp over the exit and a
	row of five small lamps under it. It starts StartDelay seconds after someone gets into the room (room:OnArrive).
	Each round starts with a spin: the pads' colours turn round the room, now and then two swapping places, fast at
	first, then slowing to a stop somewhere new, so nobody can wait on the right pad. As they stop, the big lamp turns
	one of the four colours, never the one it just showed, and the team has RoundTime seconds to get onto the pad that
	has it now. Everyone still in the game has to be on it when time's up: then a small lamp lights. Anyone off it and
	every small lamp goes out: back to 0. Then the lamp rests, plain white, for RestTime seconds, so everyone can see
	the round is over, before the next spin. RoundsNeeded in a row opens the exit. The exit's lamps and the objective
	show the count.
	The server only sets attributes. On Logic.Lamp: Spin and SpinAt (the spin, step by step, see makeSpin), Color (the
	called colour's name, or ""), RoundAt and RoundEnd (on the shared clock), Wins, Result ("Win" or "Lose"),
	ResultColor, ResultAt and Solved. On each pad, Slot: its place in Spin, numbered round the room. Every client
	lights the lamps, colours the pads and fills the screen itself (client/Run/RoomEffects/ColorCall), so the spin is
	smooth and in step on every screen.
	The model is ServerStorage.Rooms.ColorCall: Logic.Pads (four pad models, each with a Color attribute: the colour
	it starts with), Logic.Lamp (the builder's big lamp), Logic.RoundLamps (b1 to b5, Index 1 to 5 from the left as
	you face the exit) and Logic.Cue (the screen over the entrance, which shows the colour's name and the time left).
	Public: ColorCall.Setup(room)
]=]

local Players = game:GetService("Players")

local ColorCall = {}

type Pad = {
	Model: Model,
	Top: CFrame, -- The middle of its top.
	Half: Vector3, -- Half its size.
	Start: string, -- The colour it starts with, as the builder made it.
	Angle: number, -- Where it is round the room, seen from above.
}

-- A colour's letter in Spin: its first. Red, Blue, Green and Yellow all start differently.
local function letter(name: string): string
	return string.sub(name, 1, 1)
end

function ColorCall.Setup(room: any)
	local S = room.Settings
	local SPIN = S.Spin
	local lamp = room:Get("Lamp")

	-- The pads in order round the room, so a spin moves each colour to the pad beside it. colors[slot] is the colour
	-- on that pad now.
	local pads: { Pad } = {}
	local middle = Vector3.zero
	for _, model in room:Get("Pads"):GetChildren() do
		local name = model:GetAttribute("Color")
		if type(name) == "string" and model:IsA("Model") then
			local frame, size = room:Bounds(model)
			local top = frame * CFrame.new(0, size.Y / 2, 0)
			table.insert(pads, { Model = model, Top = top, Half = size / 2, Start = name, Angle = 0 })
			middle += top.Position
		end
	end
	if #pads > 0 then
		middle /= #pads
	end
	local facing = room:Get("Entrance").CFrame
	for _, pad in pads do
		local offset = facing:VectorToObjectSpace(pad.Top.Position - middle)
		pad.Angle = math.atan2(offset.Z, offset.X)
	end
	table.sort(pads, function(a, b)
		return a.Angle < b.Angle
	end)
	local colors: { string } = {}
	for slot, pad in pads do
		colors[slot] = pad.Start
		pad.Model:SetAttribute("Slot", slot)
	end

	local wins = 0
	local called: number? = nil -- The slot whose colour the lamp shows.
	local lastName = ""

	-- The colours on every pad, as Spin writes them: a letter per slot.
	local function code(): string
		local letters = {}
		for slot, name in colors do
			letters[slot] = letter(name)
		end
		return table.concat(letters)
	end

	lamp:AddTag("ColorCall")
	lamp:SetAttribute("Color", "")
	lamp:SetAttribute("Wins", 0)
	lamp:SetAttribute("Result", "")
	lamp:SetAttribute("ResultColor", "")
	lamp:SetAttribute("Spin", `0:{code()}`)
	lamp:SetAttribute("SpinAt", 0)

	local function show()
		lamp:SetAttribute("Wins", wins)
		room:SetProgress(wins / S.RoundsNeeded)
		room:SetObjective(`{S.Objective}\n{wins}/{S.RoundsNeeded}`)
	end

	-- Every colour moves one pad round the room, one way or the other.
	local function turn(way: number)
		local before = table.clone(colors)
		for slot = 1, #colors do
			colors[(slot - 1 + way) % #colors + 1] = before[slot]
		end
	end

	-- Two pads, picked at random, swap colours.
	local function swap()
		local a = room:Int(1, #colors)
		local b = room:Int(1, #colors - 1)
		if b >= a then
			b += 1
		end
		colors[a], colors[b] = colors[b], colors[a]
	end

	-- A new spin from the colours as they are. Each step turns every colour one pad round (the same way all spin), or
	-- swaps two pads (SwapChance), and the gaps between steps grow from Fast to Slow seconds, like a wheel slowing
	-- down. It never stops where it started. Returns the Spin attribute, "seconds after SpinAt:a letter per slot",
	-- one entry per step, the first the colours before it starts, and how long it takes.
	local function makeSpin(): (string, number)
		local start = code()
		local steps = { `0:{start}` }
		if #colors < 2 then
			return steps[1], 0
		end
		local count = room:Int(SPIN.Steps.Min, SPIN.Steps.Max)
		local way = if room:Float() < 0.5 then 1 else -1
		local at = 0
		for step = 1, count do
			local share = (step - 1) / math.max(count - 1, 1)
			at += SPIN.Fast + (SPIN.Slow - SPIN.Fast) * share * share
			if room:Float() < SPIN.SwapChance then
				swap()
			else
				turn(way)
			end
			if step == count and code() == start then
				swap()
			end
			table.insert(steps, string.format("%.3f:%s", at, code()))
		end
		return table.concat(steps, ","), at
	end

	-- Whether a spot is standing on a pad: over its top, and not far above it. A little past its edge still counts.
	local function onPad(pad: Pad, position: Vector3): boolean
		local offset = pad.Top:PointToObjectSpace(position)
		return math.abs(offset.X) <= pad.Half.X + S.EdgeSlack
			and math.abs(offset.Z) <= pad.Half.Z + S.EdgeSlack
			and offset.Y >= 0
			and offset.Y <= S.StandMax
	end

	-- Whether everyone still in the game is on this pad (owner: "if not all players are on it then reset"). Anyone
	-- caught by the creature, or waiting to join, doesn't count; anyone else does, wherever they are.
	local function everyoneOn(pad: Pad): boolean
		local anyone = false
		for _, player in Players:GetPlayers() do
			local character = player.Character
			local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
			local humanoid = character and character:FindFirstChildOfClass("Humanoid")
			local playing = not player:GetAttribute("Caught") and not player:GetAttribute("WaitingToJoin")
			if root and humanoid and humanoid.Health > 0 and playing then
				if not onPad(pad, root.Position) then
					return false
				end
				anyone = true
			end
		end
		return anyone
	end

	local nextRound: () -> ()

	-- Time's up: is everyone on it?
	local function judge()
		local slot = called
		if not slot or room.Solved or room.Destroyed then
			return
		end
		local won = everyoneOn(pads[slot])
		wins = if won then wins + 1 else 0
		called = nil
		lamp:SetAttribute("Color", "")
		lamp:SetAttribute("ResultColor", colors[slot])
		lamp:SetAttribute("ResultAt", room:Now())
		lamp:SetAttribute("Result", if won then "Win" else "Lose")
		show()
		if wins >= S.RoundsNeeded then
			lamp:SetAttribute("Solved", true)
			room:Solve()
			return
		end
		-- The owner: you need to know when to get off. A white lamp between colours says the round is over.
		room:After(S.RestTime, nextRound)
	end

	-- The spin has stopped: the lamp turns one of the colours, never the last one.
	local function call()
		if room.Solved or room.Destroyed then
			return
		end
		local choices = {}
		for _, name in colors do
			if name ~= lastName then
				table.insert(choices, name)
			end
		end
		local name = room:Pick(choices) :: string
		called, lastName = table.find(colors, name), name
		local now = room:Now()
		lamp:SetAttribute("RoundAt", now)
		lamp:SetAttribute("RoundEnd", now + S.RoundTime)
		lamp:SetAttribute("Color", name)
		-- Positions reach the server a little late, so it waits Grace before it looks.
		room:After(S.RoundTime + S.Grace, judge)
	end

	function nextRound()
		if room.Solved or room.Destroyed or #pads == 0 then
			return
		end
		local spin, length = makeSpin()
		lamp:SetAttribute("SpinAt", room:Now())
		lamp:SetAttribute("Spin", spin)
		room:After(length, call)
	end

	room:OnArrive(function()
		room:After(S.StartDelay, nextRound)
	end)

	show()
end

return ColorCall
