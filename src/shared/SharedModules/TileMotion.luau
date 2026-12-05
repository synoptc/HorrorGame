--!strict
--[=[
	TileMotion
	Job: How high each Crumble Path tile is at any moment, as it heaves up and down. Every tile has its own run of moves
	(a "track"): glides, jolts, overshoots and pauses, each to a new height, which the server picks once when the room
	is set up and writes on the tile as a short string. The server and every client read that string the same way and
	work out the height from the shared clock, so every screen moves the tiles in step with no network traffic, and the
	server knows where a tile's top is when it checks who's standing on it. A track loops; it starts and ends at 0.
	Heights are in studs above where the builder put the tile.
	Public: TileMotion.Encode(moves) returns the string, TileMotion.Decode(text) returns a track (or nil),
	TileMotion.Height(track, startAt, settleAt, settleTime, now) returns the height at now on the shared clock.
	Styles: TileMotion.Smooth and TileMotion.Sharp list the style numbers a move can use. Pausing is a move to the
	height it's already at. TileMotion.PeakSlope[style] is how much faster than steady that style gets at its fastest,
	so a move can be given enough time never to rise faster than a set speed.
]=]

local TweenService = game:GetService("TweenService")

-- One move: over Time seconds, from wherever the last move ended to To, eased by Style (an index into STYLES).
export type Move = {
	Time: number,
	To: number,
	Style: number,
}

export type Track = {
	Starts: { number },
	Times: { number },
	Froms: { number },
	Tos: { number },
	Styles: { number },
	Length: number,
}

local STYLES: { { Style: Enum.EasingStyle, Direction: Enum.EasingDirection } } = {
	-- Smooth: a slow heave.
	{ Style = Enum.EasingStyle.Sine, Direction = Enum.EasingDirection.InOut },
	{ Style = Enum.EasingStyle.Quad, Direction = Enum.EasingDirection.InOut },
	{ Style = Enum.EasingStyle.Cubic, Direction = Enum.EasingDirection.InOut },
	-- Sharp: a jolt, a snap, an overshoot, a mechanical shove.
	{ Style = Enum.EasingStyle.Quad, Direction = Enum.EasingDirection.Out },
	{ Style = Enum.EasingStyle.Exponential, Direction = Enum.EasingDirection.Out },
	{ Style = Enum.EasingStyle.Back, Direction = Enum.EasingDirection.Out },
	{ Style = Enum.EasingStyle.Linear, Direction = Enum.EasingDirection.InOut },
}

local TileMotion = {}

TileMotion.Smooth = { 1, 2, 3 }
TileMotion.Sharp = { 4, 5, 6, 7 }

-- Each style's steepest point, as a multiple of a steady move's speed: a move of d studs over t seconds is at most
-- PeakSlope * d / t studs a second. Measured from the easing itself, so it's right for whatever Roblox's curves are.
TileMotion.PeakSlope = {}
for index, style in STYLES do
	local steepest, previous = 0, 0
	for step = 1, 400 do
		local value = TweenService:GetValue(step / 400, style.Style, style.Direction)
		steepest = math.max(steepest, (value - previous) * 400)
		previous = value
	end
	TileMotion.PeakSlope[index] = steepest
end

-- "time,to,style" for each move, joined by ";". Two decimals is plenty, and the server reads its own string back so
-- it uses exactly the numbers the clients do.
function TileMotion.Encode(moves: { Move }): string
	local parts = table.create(#moves)
	for index, move in moves do
		parts[index] = string.format("%.2f,%.2f,%d", move.Time, move.To, move.Style)
	end
	return table.concat(parts, ";")
end

function TileMotion.Decode(text: any): Track?
	if type(text) ~= "string" or text == "" then
		return nil
	end
	local track: Track = { Starts = {}, Times = {}, Froms = {}, Tos = {}, Styles = {}, Length = 0 }
	local at, height = 0, 0
	for time, to, style in string.gmatch(text, "([%d%.]+),(%-?[%d%.]+),(%d+)") do
		local seconds = tonumber(time) or 0
		local target = tonumber(to) or 0
		if seconds > 0 then
			table.insert(track.Starts, at)
			table.insert(track.Times, seconds)
			table.insert(track.Froms, height)
			table.insert(track.Tos, target)
			table.insert(track.Styles, math.clamp(tonumber(style) or 1, 1, #STYLES))
			at += seconds
			height = target
		end
	end
	if #track.Starts == 0 then
		return nil
	end
	track.Length = at
	return track
end

-- The height t seconds into the track, looping.
local function raw(track: Track, t: number): number
	t %= track.Length
	-- The move playing at t: the last one that started at or before it.
	local low, high = 1, #track.Starts
	while low < high do
		local middle = (low + high + 1) // 2
		if track.Starts[middle] <= t then
			low = middle
		else
			high = middle - 1
		end
	end
	local from, to = track.Froms[low], track.Tos[low]
	if from == to then
		return to
	end
	local style = STYLES[track.Styles[low]]
	local alpha = math.clamp((t - track.Starts[low]) / track.Times[low], 0, 1)
	return from + (to - from) * TweenService:GetValue(alpha, style.Style, style.Direction)
end

-- Where a tile is at now on the shared clock. Still (0) until startAt, or with no track. From settleAt (once the room
-- is solved) it eases back to 0 over settleTime seconds and stays there.
function TileMotion.Height(track: Track?, startAt: number?, settleAt: number?, settleTime: number, now: number): number
	if not track or type(startAt) ~= "number" or now <= startAt then
		return 0
	end
	if type(settleAt) == "number" and now >= settleAt then
		local from = raw(track, settleAt - startAt)
		local k = math.clamp((now - settleAt) / math.max(settleTime, 0.01), 0, 1)
		return from * (1 - TweenService:GetValue(k, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut))
	end
	return raw(track, now - startAt)
end

return TileMotion
