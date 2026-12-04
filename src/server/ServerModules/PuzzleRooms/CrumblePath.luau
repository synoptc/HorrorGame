--[=[
	CrumblePath
	Job: Puzzle room 4. A grid of tiles over a deep pit, with solid floor at each end. One safe path of tiles winds from
	the entrance side to the exit side, different every time: a random walk that goes on, or one tile sideways and then
	on at least two rows, so every jump is straight to the next tile and none reads as a diagonal. The first and last
	rows have one path tile each. Every ShowEvery seconds it lights up for ShowFor seconds. A tile that isn't
	on the path shakes for CrumbleDelay seconds when someone stands on it, then drops into the pit, and comes back
	ReturnTime seconds later. Anyone who falls is put back at the entrance. Inside the room, until it's solved, nobody
	can sprint and everyone walks at Pace (the RoomPace attribute on their character, which client/Run/FirstPerson
	reads): slow enough that a jump only just clears the gap to the next tile, never a diagonal or a whole tile, and a
	wrong tile drops before you can run off it. The exit's lamps show the furthest row
	anyone has reached on the path. Reaching the far side opens the exit.
	The server picks the path and sets each tile's Path attribute, the grid's ShowStart (when the path first lights, on
	the shared clock) and Solved, and a crumbling tile's FallAt (when it drops). Every client lights the path, shakes and
	drops tiles itself (client/Run/RoomEffects/CrumblePath). The server only switches a dropped tile's collisions off
	and on, and checks where everyone is ten times a second.
	The model is ServerStorage.Rooms.CrumblePath: Logic.Tiles (25 tiles, each with Row and Column attributes, row 1 by the
	entrance, column 1 on the left as you walk in), Logic.StartSpot (where a fallen player is put back), Logic.Finish
	(the exit side's floor: standing in it solves the room) and Logic.Pit (anyone inside it has fallen).
	Public: CrumblePath.Setup(room)
]=]

local Players = game:GetService("Players")

local CrumblePath = {}

type Tile = {
	Model: Model,
	Parts: { BasePart },
	Top: CFrame, -- The middle of its top, which every check is measured from.
	Half: number, -- Half its width, in studs.
	Row: number,
	OnPath: boolean,
	Falling: boolean,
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
		model:SetAttribute("Path", onPath)
		model:AddTag("CrumbleTile")
		table.insert(tiles, {
			Model = model,
			Parts = parts,
			Top = frame * CFrame.new(0, size.Y / 2, 0),
			Half = math.min(size.X, size.Z) / 2,
			Row = model:GetAttribute("Row"),
			OnPath = onPath,
			Falling = false,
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

	-- The tile someone is standing on, if any. Not while they're high in a jump.
	local function tileUnder(position: Vector3): Tile?
		for _, tile in tiles do
			local offset = tile.Top:PointToObjectSpace(position)
			local reach = tile.Half + S.EdgeSlack
			if math.abs(offset.X) <= reach and math.abs(offset.Z) <= reach and offset.Y >= S.StandMin and offset.Y <= S.StandMax then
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
					grid:SetAttribute("Solved", true)
					room:Solve()
				end
			else
				local tile = tileUnder(position)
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
