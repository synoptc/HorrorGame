--[=[
	CrumblePath
	Job: Puzzle room 4. A grid of tiles over a deep pit, with solid floor at each end. One safe path of tiles winds from
	the entrance side to the exit side, different every time: a random walk that goes on, or one tile sideways and then
	on at least two rows, so every jump is straight to the next tile and none reads as a diagonal. The first and last
	rows have one path tile each. From FirstShow seconds after someone gets into the room (room:OnArrive), every
	ShowEvery seconds it lights up for ShowFor seconds. A tile that isn't
	on the path shakes for CrumbleDelay seconds when someone stands on it, then drops into the pit, and comes back
	ReturnTime seconds later. Anyone who falls is put back at the entrance. Inside the room, until it's solved, nobody
	can sprint and everyone walks at Pace (the RoomPace attribute on their character, which client/Run/FirstPerson
	reads): slow enough that a jump only just clears the gap to the next tile, never a diagonal or a whole tile, and a
	wrong tile drops before you can run off it. The exit's lamps show the furthest row
	anyone has reached on the path. Reaching the far side opens the exit.
	From the moment the entrance opens, every tile heaves up and down on its own (owner, 2026-12-04: "pure chaos"):
	glides, jolts, overshoots and pauses to random heights in MotionRange (the first and last rows no higher than
	EdgeRowTop, under the roof truss), each tile with its own share of sharp moves
	and its own speed, so you time your jumps as well as remember the path. Once solved, they all settle back.
	The server picks the path and every tile's moves, and sets each tile's Path and Motion attributes, the grid's
	MotionStart and ShowStart (when the tiles start moving and the path first lights, on the shared clock), SettleAt
	and Solved, and a crumbling tile's FallAt (when it drops). Every client moves the tiles, lights the path, shakes and
	drops tiles itself (client/Run/RoomEffects/CrumblePath), working heights out with shared/SharedModules/TileMotion.
	The server only switches a dropped tile's collisions off and on, and checks where everyone is ten times a second,
	against each tile's height at the moment that player was there.
	The model is ServerStorage.Rooms.CrumblePath: Logic.Tiles (25 tiles, each with Row and Column attributes, row 1 by the
	entrance, column 1 on the left as you walk in), Logic.StartSpot (where a fallen player is put back), Logic.Finish
	(the exit side's floor: standing in it solves the room) and Logic.Pit (anyone inside it has fallen).
	Public: CrumblePath.Setup(room)
]=]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local TileMotion = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("SharedModules"):WaitForChild("TileMotion"))

local CrumblePath = {}

type Tile = {
	Model: Model,
	Parts: { BasePart },
	Top: CFrame, -- The middle of its top, which every check is measured from.
	Half: number, -- Half its width, in studs.
	Row: number,
	OnPath: boolean,
	Falling: boolean,
	Motion: TileMotion.Track?, -- How it heaves up and down.
}

local function key(row: number, column: number): string
	return `{row},{column}`
end

-- One random walk from row 1 to the last row. Each step goes on a row, and on a row in between it may then go (by
-- SideChance) one tile sideways. The first and last rows never do: you step onto the grid at one tile and off it at
-- one. After a sideways step come at least two steps on, and it never steps back a row. So no row ever has more than
-- two path tiles side by side, and it never makes a staircase (sideways, on, sideways), which reads as a diagonal line
-- of tiles: a jump nobody can make at the room's pace. Every jump along it is straight to the next tile, and the path
-- never touches itself. On 5 rows that's a sideways step on rows 2 and 4, each either way.
local function walk(room: any, rows: number, columns: number): { [string]: boolean }
	local S = room.Settings
	local row, column = 1, room:Int(1, columns)
	local path = { [key(row, column)] = true }
	-- Steps on since the last sideways one. It starts as if there had been plenty, so row 2 can go sideways.
	local sinceSide = 2

	local function trySide(): boolean
		if sinceSide < 2 or room:Float() >= S.SideChance then
			return false
		end
		local first = room:Pick({ -1, 1 })
		for _, side in { first, -first } do
			local next = column + side
			if next >= 1 and next <= columns then
				column = next
				path[key(row, column)] = true
				sinceSide = 0
				return true
			end
		end
		return false
	end

	while row < rows do
		row += 1
		path[key(row, column)] = true
		sinceSide += 1
		if row < rows then
			trySide()
		end
	end
	return path
end

local function count(path: { [string]: boolean }): number
	local length = 0
	for _ in path do
		length += 1
	end
	return length
end

-- A path for this room. Walks until one fits PathLength, which takes a few tries at most. If none does, a straight
-- line down one column, so the room always works.
local function drawPath(room: any, rows: number, columns: number): { [string]: boolean }
	local S = room.Settings
	for _ = 1, 200 do
		local path = walk(room, rows, columns)
		local length = count(path)
		if length >= S.PathLength.Min and length <= S.PathLength.Max then
			return path
		end
	end
	local column = room:Int(1, columns)
	local path = {}
	for row = 1, rows do
		path[key(row, column)] = true
	end
	return path
end

-- One tile's moves, for MotionLoop seconds, ending back where it started so the loop is seamless. Each tile has its
-- own temper: a share of sharp moves (some mostly glide, some mostly jolt) and its own speed. top: the highest it may
-- go, lower than MotionRange's for a tile under the roof truss.
local function makeMoves(room: any, top: number): { TileMotion.Move }
	local S = room.Settings
	local range = NumberRange.new(S.MotionRange.Min, math.min(top, S.MotionRange.Max))
	local sharpShare = room:Between(S.SharpShare)
	local timeScale = room:Between(S.TimeScale)
	local moves: { TileMotion.Move } = {}
	local at, height = 0, 0
	while at < S.MotionLoop do
		local move: TileMotion.Move
		if room:Float() < S.HoldChance then
			move = { Time = room:Between(S.HoldTime) * timeScale, To = height, Style = 1 }
		else
			local target = room:Between(range)
			for _ = 1, 8 do
				if math.abs(target - height) >= S.MinStep then
					break
				end
				target = room:Between(range)
			end
			local sharp = room:Float() < sharpShare
			local style = room:Pick(if sharp then TileMotion.Sharp else TileMotion.Smooth)
			local time = room:Between(if sharp then S.SharpTime else S.SmoothTime) * timeScale
			-- Going up, never faster than MaxRiseSpeed at its steepest, or a jolt could shoot the tile up through
			-- someone's feet in one frame. Dropping away can be as sudden as it likes.
			if target > height then
				time = math.max(time, TileMotion.PeakSlope[style] * (target - height) / S.MaxRiseSpeed)
			end
			move = { Time = time, To = target, Style = style }
		end
		table.insert(moves, move)
		at += move.Time
		height = move.To
	end
	table.insert(moves, { Time = room:Between(S.SmoothTime), To = 0, Style = 1 })
	return moves
end

-- Whether a point is inside a part's box.
local function inside(part: BasePart, point: Vector3): boolean
	local offset = part.CFrame:PointToObjectSpace(point)
	local half = part.Size / 2
	return math.abs(offset.X) <= half.X and math.abs(offset.Y) <= half.Y and math.abs(offset.Z) <= half.Z
end

function CrumblePath.Setup(room: any)
	local S = room.Settings
	local grid = room:Get("Tiles")
	local startSpot = room:Get("StartSpot") :: BasePart
	local finish = room:Get("Finish") :: BasePart
	local pit = room:Get("Pit") :: BasePart

	local rows, columns = 0, 0
	for _, model in grid:GetChildren() do
		rows = math.max(rows, model:GetAttribute("Row") or 0)
		columns = math.max(columns, model:GetAttribute("Column") or 0)
	end

	local path = drawPath(room, rows, columns)

	local tiles: { Tile } = {}
	for _, model in grid:GetChildren() do
		local frame, size = room:Bounds(model)
		local parts = {}
		for _, part in model:GetDescendants() do
			if part:IsA("BasePart") then
				table.insert(parts, part)
			end
		end
		local onPath = path[key(model:GetAttribute("Row"), model:GetAttribute("Column"))] == true
		local row = model:GetAttribute("Row")
		local top = if row == 1 or row == rows then S.EdgeRowTop else S.MotionRange.Max
		local motion = TileMotion.Encode(makeMoves(room, top))
		model:SetAttribute("Path", onPath)
		model:SetAttribute("Motion", motion)
		model:AddTag("CrumbleTile")
		table.insert(tiles, {
			Model = model,
			Parts = parts,
			Top = frame * CFrame.new(0, size.Y / 2, 0),
			Half = math.min(size.X, size.Z) / 2,
			Row = model:GetAttribute("Row"),
			OnPath = onPath,
			Falling = false,
			-- Read back from the string, so it's exactly what every client has.
			Motion = TileMotion.Decode(motion),
		})
	end
	grid:AddTag("CrumbleGrid")

	local function setSolid(tile: Tile, solid: boolean)
		for _, part in tile.Parts do
			part.CanCollide = solid
		end
	end

	local function crumble(tile: Tile)
		tile.Falling = true
		tile.Model:SetAttribute("FallAt", room:Now() + S.CrumbleDelay)
		room:After(S.CrumbleDelay, function()
			setSolid(tile, false)
			room:After(S.ReturnTime, function()
				setSolid(tile, true)
				tile.Model:SetAttribute("FallAt", nil)
				tile.Falling = false
			end)
		end)
	end

	-- How high a tile is, in studs above where the builder put it, at this moment on the shared clock.
	local function height(tile: Tile, at: number): number
		return TileMotion.Height(tile.Motion, grid:GetAttribute("MotionStart"), grid:GetAttribute("SettleAt"), S.SettleTime, at)
	end

	-- The tile someone is standing on, if any. Not while they're high in a jump. at is when they were there, so a
	-- tile's height then is what counts.
	local function tileUnder(position: Vector3, at: number): Tile?
		for _, tile in tiles do
			local offset = tile.Top:PointToObjectSpace(position)
			local above = offset.Y - height(tile, at)
			local reach = tile.Half + S.EdgeSlack
			if math.abs(offset.X) <= reach and math.abs(offset.Z) <= reach and above >= S.StandMin and above <= S.StandMax then
				return tile
			end
		end
		return nil
	end

	-- Whether a spot is in this room: between the outer faces of its entrance and exit walls.
	local entrance = room:Get("Entrance") :: BasePart
	local length = -entrance.CFrame:PointToObjectSpace((room:Get("Exit") :: BasePart).Position).Z
	local function inRoom(position: Vector3): boolean
		local along = -entrance.CFrame:PointToObjectSpace(position).Z
		return along > 0 and along < length
	end

	-- Slows someone to the room's pace, or lets them go again. Only this room lets go of a pace it set.
	local function pace(character: Model, on: boolean)
		if on then
			character:SetAttribute("RoomPace", S.Pace)
			character:SetAttribute("PaceRoom", room.Number)
		elseif character:GetAttribute("PaceRoom") == room.Number then
			character:SetAttribute("RoomPace", nil)
			character:SetAttribute("PaceRoom", nil)
		end
	end

	local entered = false
	local backAt: { [Player]: number } = {}
	local furthestRow = 0

	room:OnEnter(function()
		entered = true
		-- The tiles start heaving as the door opens, so you see the chaos from the doorway.
		grid:SetAttribute("MotionStart", room:Now())
	end)
	-- The path first shows once someone's inside looking at it. Timed from the door opening, the first showing came
	-- while everyone was still in the corridor, and inside nothing lit for the whole wait to the next one.
	room:OnArrive(function()
		grid:SetAttribute("ShowStart", room:Now() + S.FirstShow)
	end)

	room:Every(0.1, function()
		if not entered then
			return
		end
		local now = room:Now()
		for _, player in Players:GetPlayers() do
			local character = player.Character
			local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
			local humanoid = character and character:FindFirstChildOfClass("Humanoid")
			if not root or not humanoid or humanoid.Health <= 0 then
				continue
			end
			local position = root.Position
			pace(character :: Model, inRoom(position) and not room.Solved)
			if inside(pit, position) then
				-- Fell: back to the entrance. A short wait, so the old position still arriving from their screen
				-- doesn't send them back twice.
				if now >= (backAt[player] or 0) then
					backAt[player] = now + S.BackCooldown
					character:PivotTo(startSpot.CFrame)
				end
			elseif inside(finish, position) then
				if not room.Solved then
					grid:SetAttribute("SettleAt", room:Now())
					grid:SetAttribute("Solved", true)
					room:Solve()
				end
			else
				local tile = tileUnder(position, now - room:Lag(player))
				if tile and not tile.OnPath and not tile.Falling then
					crumble(tile)
				elseif tile and tile.OnPath and tile.Row > furthestRow and not room.Solved then
					furthestRow = tile.Row
					room:SetProgress(furthestRow / (rows + 1))
				end
			end
		end
	end)

	room:SetObjective(S.Objective)
end

return CrumblePath
