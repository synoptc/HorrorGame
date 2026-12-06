--!strict
--[=[
	ShellShuffle
	Job: Where each of Shell Game's three crates is at any moment of a shuffle. The server picks the moves and writes the
	whole shuffle on the room as one string; the server and every client read it the same way and work out every
	crate's place from the shared clock, so the shuffle is smooth and the same on every screen, with no network traffic
	while it runs. The server also uses it to follow the key.

	A move sends the crate at each slot (1 to 3, left to right as you face the exit) to a slot, in a lane: 0 slides it
	along the table, 1 lifts it over a crate in lane 0, 2 lifts it higher still, over a crate in lane 1. A lane is the
	crates' height plus a gap, so a crate in a higher lane always clears one in a lower lane. Every move goes up in its
	first RISE of its time, across in the middle (from ACROSS_FROM to ACROSS_TO) and down in the last; crates that pass
	each other are in different lanes, so they never meet. A crate that goes over also turns half round on the way.
	The server's moves keep to that rule; ShellShuffle.Overlap checks it.

	Public: ShellShuffle.Encode(order, startAt, moves) returns the string, ShellShuffle.Decode(text) a shuffle (or nil),
	ShellShuffle.Poses(shuffle, now, laneHeight) each crate's pose, by crate, and whether it's still going,
	ShellShuffle.FinalOrder(shuffle), ShellShuffle.Follow(shuffle, slot) where whatever was at slot ends up,
	ShellShuffle.Overlap(shuffle, laneHeight, crateSize, spacing, samples) for checking: the worst overlap of any two
	crates, in studs (0 means they never touch).
	A crate's pose: Slot (a number from 1 to 3, between slots while it moves), Height (studs above the table) and
	Spin (radians about the vertical).
]=]

export type Move = {
	Dest: { number }, -- Where the crate at each slot goes.
	Lanes: { number }, -- And in which lane.
	Time: number, -- Seconds.
}

export type Shuffle = {
	Order: { number }, -- The crate at each slot as it starts.
	StartAt: number, -- On the shared clock.
	Moves: { Move },
	Starts: { number }, -- When each move starts, in seconds from StartAt.
	Orders: { { number } }, -- The crate at each slot as each move starts.
	Final: { number }, -- And once it's over.
	Length: number,
}

export type Pose = {
	Slot: number,
	Height: number,
	Spin: number,
}

local ShellShuffle = {}

local RISE = 0.3 -- Share of a move spent going up, and the same at the end coming down.
local ACROSS_FROM, ACROSS_TO = 0.2, 0.8 -- The share of a move spent going across.

local function clamp01(x: number): number
	return math.clamp(x, 0, 1)
end

local function inOutSine(x: number): number
	return -(math.cos(math.pi * x) - 1) / 2
end

local function outQuad(x: number): number
	return 1 - (1 - x) * (1 - x)
end

local function inQuad(x: number): number
	return x * x
end

-- "1,2,3|startAt|dest1,dest2,dest3,lane1,lane2,lane3,time;..." One string, so a shuffle arrives whole.
function ShellShuffle.Encode(order: { number }, startAt: number, moves: { Move }): string
	local parts = table.create(#moves)
	for index, move in moves do
		parts[index] = string.format(
			"%d,%d,%d,%d,%d,%d,%.3f",
			move.Dest[1],
			move.Dest[2],
			move.Dest[3],
			move.Lanes[1],
			move.Lanes[2],
			move.Lanes[3],
			move.Time
		)
	end
	return `{order[1]},{order[2]},{order[3]}|{string.format("%.3f", startAt)}|{table.concat(parts, ";")}`
end

local function apply(order: { number }, move: Move): { number }
	local after = table.create(3, 0)
	for slot = 1, 3 do
		after[move.Dest[slot]] = order[slot]
	end
	return after
end

function ShellShuffle.Decode(text: any): Shuffle?
	if type(text) ~= "string" then
		return nil
	end
	local orderText, startText, movesText = string.match(text, "^([^|]*)|([^|]*)|(.*)$")
	if not orderText then
		return nil
	end
	local order = {}
	for crate in string.gmatch(orderText :: string, "%d+") do
		table.insert(order, tonumber(crate) :: number)
	end
	local startAt = tonumber(startText)
	if #order ~= 3 or not startAt then
		return nil
	end
	local shuffle: Shuffle = {
		Order = order,
		StartAt = startAt,
		Moves = {},
		Starts = {},
		Orders = {},
		Final = order,
		Length = 0,
	}
	local at = 0
	local current = order
	for d1, d2, d3, l1, l2, l3, time in
		string.gmatch(movesText :: string, "(%d),(%d),(%d),(%d),(%d),(%d),([%d%.]+)")
	do
		local move: Move = {
			Dest = { tonumber(d1) :: number, tonumber(d2) :: number, tonumber(d3) :: number },
			Lanes = { tonumber(l1) :: number, tonumber(l2) :: number, tonumber(l3) :: number },
			Time = tonumber(time) :: number,
		}
		if move.Time > 0 then
			table.insert(shuffle.Moves, move)
			table.insert(shuffle.Starts, at)
			table.insert(shuffle.Orders, current)
			at += move.Time
			current = apply(current, move)
		end
	end
	shuffle.Final = current
	shuffle.Length = at
	return shuffle
end

function ShellShuffle.FinalOrder(shuffle: Shuffle): { number }
	return shuffle.Final
end

-- Where whatever was at this slot as the shuffle started (the key, under its crate) is once it's over.
function ShellShuffle.Follow(shuffle: Shuffle, slot: number): number
	for _, move in shuffle.Moves do
		slot = move.Dest[slot]
	end
	return slot
end

-- One crate's pose t (0 to 1) of the way through a move, going from one slot to another in a lane.
local function movePose(from: number, to: number, lane: number, t: number, laneHeight: number): Pose
	local across = inOutSine(clamp01((t - ACROSS_FROM) / (ACROSS_TO - ACROSS_FROM)))
	local height = 0
	local spin = 0
	if lane > 0 then
		local up = outQuad(clamp01(t / RISE))
		local down = inQuad(clamp01((t - (1 - RISE)) / RISE))
		height = lane * laneHeight * up * (1 - down)
		-- Over the top it turns half round, the way it's going. A hop on the spot turns too, to catch the eye.
		local way = if to < from then -1 else 1
		spin = way * math.pi * across
	end
	return { Slot = from + (to - from) * across, Height = height, Spin = spin }
end

-- Every crate's pose at now, by crate, and whether the shuffle is still going. Before it starts the crates are at
-- their slots in Order; once it's over, in Final.
function ShellShuffle.Poses(shuffle: Shuffle, now: number, laneHeight: number): ({ [number]: Pose }, boolean)
	local poses: { [number]: Pose } = {}
	local elapsed = now - shuffle.StartAt
	if elapsed < 0 or elapsed >= shuffle.Length or #shuffle.Moves == 0 then
		local order = if elapsed < 0 then shuffle.Order else shuffle.Final
		for slot = 1, 3 do
			poses[order[slot]] = { Slot = slot, Height = 0, Spin = 0 }
		end
		return poses, false
	end
	-- The move playing now: the last one that started at or before it.
	local low, high = 1, #shuffle.Starts
	while low < high do
		local middle = (low + high + 1) // 2
		if shuffle.Starts[middle] <= elapsed then
			low = middle
		else
			high = middle - 1
		end
	end
	local move = shuffle.Moves[low]
	local order = shuffle.Orders[low]
	local t = clamp01((elapsed - shuffle.Starts[low]) / move.Time)
	for slot = 1, 3 do
		poses[order[slot]] = movePose(slot, move.Dest[slot], move.Lanes[slot], t, laneHeight)
	end
	return poses, true
end

-- For checking the moves: steps through the whole shuffle and returns the deepest any two crates ever overlap, in
-- studs (0: they never touch). crateSize is the crate's box (X along the row of slots, Y up, Z across), spacing the
-- studs between slots.
function ShellShuffle.Overlap(shuffle: Shuffle, laneHeight: number, crateSize: Vector3, spacing: number, samples: number): number
	local worst = 0
	for _, move in shuffle.Moves do
		for step = 0, samples do
			local t = step / samples
			local poses = {}
			for slot = 1, 3 do
				poses[slot] = movePose(slot, move.Dest[slot], move.Lanes[slot], t, laneHeight)
			end
			for a = 1, 2 do
				for b = a + 1, 3 do
					local pa, pb = poses[a], poses[b]
					-- Each crate's reach along the row, turned by its spin.
					local reachA = math.abs(math.cos(pa.Spin)) * crateSize.X / 2 + math.abs(math.sin(pa.Spin)) * crateSize.Z / 2
					local reachB = math.abs(math.cos(pb.Spin)) * crateSize.X / 2 + math.abs(math.sin(pb.Spin)) * crateSize.Z / 2
					local alongGap = reachA + reachB - math.abs(pa.Slot - pb.Slot) * spacing
					local upGap = crateSize.Y - math.abs(pa.Height - pb.Height)
					if alongGap > 0 and upGap > 0 then
						worst = math.max(worst, math.min(alongGap, upGap))
					end
				end
			end
		end
	end
	return worst
end

return ShellShuffle
