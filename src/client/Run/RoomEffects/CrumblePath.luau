--[=[
	CrumblePath
	Job: Room 4's tiles on this client.
	- Every tile heaves up and down on its own, from the grid's MotionStart on the shared clock, as its Motion attribute
	  says (shared/SharedModules/TileMotion works out its height, the same way the server does). From SettleAt, once
	  solved, they all ease back. Tiles are only moved while the room is near enough to draw. Shaking, dropping and
	  rising all happen on top of that height, and standing on a tile is measured from where it is now.
	- The path (tag CrumbleGrid on the Tiles folder): from ShowStart on the shared clock, the tiles with Path set light
	  up for ShowFor seconds every ShowEvery seconds, with a blip. Once Solved, the path stays lit. As the builder set
	  it up: a lit tile's NeonPiece2 strip turns neon bright cyan and the light in it comes on.
	- A crumbling tile (tag CrumbleTile): when the server sets FallAt, it shakes until then with a crack, then drops
	  into the pit. Its collisions go off here at that moment too, so you fall exactly as it does on your screen. When
	  FallAt goes, it rises back into place.
	- Your own step on a wrong tile doesn't wait for the server: the moment you land on it here, it cracks and drops
	  CrumbleDelay later, too soon to jump back off. The server sees you there a moment later and drops it for everyone
	  else. If it never does (you fell through first), it comes back up here on its own after ReturnTime.
	The server side is ServerModules/PuzzleRooms/CrumblePath. Numbers and colours are in GameSettings.PuzzleRooms.
	Public: CrumblePath.Init()
]=]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local SharedModules = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("SharedModules")
local GameSettings = require(SharedModules:WaitForChild("GameSettings"))

local Players = game:GetService("Players")

local Common = require(script.Parent:WaitForChild("Common"))
local TileMotion = require(SharedModules:WaitForChild("TileMotion"))

local CRUMBLE = GameSettings.PuzzleRooms.CrumblePath

local CrumblePath = {}

-- Grids further than this from the camera aren't drawn, in studs.
local DRAW_DISTANCE = 220

type Phase = "Still" | "Shaking" | "Fallen" | "Rising"

type TileState = {
	Model: Instance,
	Parts: { BasePart },
	Homes: { CFrame }, -- Where each part sits in place. The server never moves them, so where they are at first.
	Strip: BasePart?, -- NeonPiece2, which turns neon cyan while lit.
	StripMaterial: Enum.Material,
	StripColor: Color3,
	Light: Light?, -- The builder's light in the strip.
	OnPath: boolean,
	Lit: boolean,
	Phase: Phase,
	FallAt: number,
	RiseStart: number,
	Top: CFrame, -- The middle of its top where the builder put it, which standing on it is measured from, as on the server.
	Half: number, -- Half its width, in studs.
	ReturnAt: number?, -- Dropped here by your own step: when it comes back up if the server never dropped it.
	Motion: TileMotion.Track?, -- How it heaves up and down.
}

local tiles: { [Instance]: TileState } = {}
-- Each grid: whether its path was showing last frame, and whether it's near enough to draw this frame.
local grids: { [Instance]: { Showing: boolean, Near: boolean } } = {}

-- Every part moved this frame and where to, so they all move in one go.
local moveParts: { BasePart } = {}
local moveFrames: { CFrame } = {}

local function setLit(state: TileState, lit: boolean)
	if state.Lit == lit then
		return
	end
	state.Lit = lit
	local strip = state.Strip
	if strip then
		strip.Material = if lit then Enum.Material.Neon else state.StripMaterial
		strip.Color = if lit then CRUMBLE.PathColor else state.StripColor
	end
	if state.Light then
		state.Light.Enabled = lit
	end
end

local function setCollide(state: TileState, solid: boolean)
	for _, part in state.Parts do
		part.CanCollide = solid
	end
end

local function place(state: TileState, offset: Vector3)
	for index, part in state.Parts do
		table.insert(moveParts, part)
		table.insert(moveFrames, state.Homes[index] + offset)
	end
end

local function onFallAt(state: TileState)
	local fallAt = state.Model:GetAttribute("FallAt")
	if type(fallAt) == "number" then
		state.ReturnAt = nil
		if state.Phase == "Shaking" or state.Phase == "Fallen" then
			-- Already dropping from your own step: the earlier time stands.
			state.FallAt = math.min(state.FallAt, fallAt)
			return
		end
		state.FallAt = fallAt
		state.Phase = "Shaking"
		Common.PlayAt("Crack", state.Parts[1], 1.15, 0.45)
	elseif state.Phase ~= "Still" then
		state.Phase = "Rising"
		state.RiseStart = os.clock()
		setCollide(state, true)
	end
end

-- The box round a tile's parts, lined up with its room (the tile models themselves lie on their side): its middle
-- and its size, as the server's room:Bounds works it out.
local function upright(tile: Instance, parts: { BasePart }): (CFrame, Vector3)
	local logic = tile.Parent and tile.Parent.Parent
	local entrance = logic and logic:FindFirstChild("Entrance")
	local turn = if entrance and entrance:IsA("BasePart") then entrance.CFrame.Rotation else CFrame.identity
	local low, high = Vector3.one * math.huge, -Vector3.one * math.huge
	for _, part in parts do
		local half = part.Size / 2
		for x = -1, 1, 2 do
			for y = -1, 1, 2 do
				for z = -1, 1, 2 do
					local point = turn:PointToObjectSpace(part.CFrame * (half * Vector3.new(x, y, z)))
					low, high = low:Min(point), high:Max(point)
				end
			end
		end
	end
	return turn * CFrame.new((low + high) / 2), high - low
end

local function watchTile(tile: Instance): { RBXScriptConnection }?
	local parts, homes = {}, {}
	for _, part in tile:GetDescendants() do
		if part:IsA("BasePart") then
			table.insert(parts, part)
			table.insert(homes, part.CFrame)
		end
	end
	local strip = tile:FindFirstChild("NeonPiece2", true) :: BasePart?
	local frame, size = upright(tile, parts)
	local state: TileState = {
		Model = tile,
		Parts = parts,
		Homes = homes,
		Strip = strip,
		StripMaterial = if strip then strip.Material else Enum.Material.Metal,
		StripColor = if strip then strip.Color else Color3.new(),
		Light = if strip then strip:FindFirstChildWhichIsA("Light", true) else nil,
		OnPath = tile:GetAttribute("Path") == true,
		Lit = false,
		Phase = "Still",
		FallAt = 0,
		RiseStart = 0,
		Top = frame * CFrame.new(0, size.Y / 2, 0),
		Half = math.min(size.X, size.Z) / 2,
		ReturnAt = nil,
		Motion = TileMotion.Decode(tile:GetAttribute("Motion")),
	}
	tiles[tile] = state
	onFallAt(state)
	return {
		tile:GetAttributeChangedSignal("FallAt"):Connect(function()
			onFallAt(state)
		end),
	}
end

local function watchGrid(grid: Instance): { RBXScriptConnection }?
	grids[grid] = { Showing = false, Near = false }
	return nil
end

-- Whether a grid's path is lit right now.
local function showing(grid: Instance, now: number): boolean
	if grid:GetAttribute("Solved") == true then
		return true
	end
	local start = grid:GetAttribute("ShowStart")
	if type(start) ~= "number" or now < start then
		return false
	end
	return (now - start) % CRUMBLE.ShowEvery < CRUMBLE.ShowFor
end

local function update()
	local now = Common.Now()
	for grid, gridState in grids do
		local firstTile = grid:FindFirstChildWhichIsA("Model")
		local near = firstTile ~= nil and Common.Near(firstTile:GetPivot().Position, DRAW_DISTANCE)
		gridState.Near = near
		local lit = near and showing(grid, now)
		if lit and not gridState.Showing and grid:GetAttribute("Solved") ~= true then
			-- The blip comes from the middle of the path's first row, near where you're standing.
			for _, state in tiles do
				if state.OnPath and state.Model.Parent == grid and state.Model:GetAttribute("Row") == 1 then
					Common.PlayAt("Blink", state.Parts[1], 1, 0.8)
					break
				end
			end
		end
		gridState.Showing = lit
	end

	-- Your own character, standing (not high in a jump) on a wrong tile that's in place: it goes at once.
	local character = Players.LocalPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local standing = root ~= nil and humanoid ~= nil and humanoid.Health > 0

	table.clear(moveParts)
	table.clear(moveFrames)
	for _, state in tiles do
		local grid = state.Model.Parent :: Instance
		local gridState = grids[grid]
		setLit(state, state.OnPath and gridState ~= nil and gridState.Showing)
		if not (gridState and gridState.Near) then
			continue
		end
		local height = TileMotion.Height(
			state.Motion,
			grid:GetAttribute("MotionStart"),
			grid:GetAttribute("SettleAt"),
			CRUMBLE.SettleTime,
			now
		)

		if standing and not state.OnPath and (state.Phase == "Still" or state.Phase == "Rising") then
			local offset = state.Top:PointToObjectSpace((root :: BasePart).Position)
			local above = offset.Y - height
			local reach = state.Half + CRUMBLE.EdgeSlack
			if
				math.abs(offset.X) <= reach
				and math.abs(offset.Z) <= reach
				and above >= CRUMBLE.StandMin
				and above <= CRUMBLE.StandMax
			then
				state.Phase = "Shaking"
				state.FallAt = now + CRUMBLE.CrumbleDelay
				state.ReturnAt = state.FallAt + CRUMBLE.ReturnTime
				Common.PlayAt("Crack", state.Parts[1], 1.15, 0.45)
			end
		end
		if state.ReturnAt and now >= state.ReturnAt and state.Model:GetAttribute("FallAt") == nil then
			-- Dropped by your own step, and the server never saw: back up by itself.
			state.ReturnAt = nil
			state.Phase = "Rising"
			state.RiseStart = os.clock()
			setCollide(state, true)
		end

		-- Where it is: its height, plus a shake, a drop or a rise.
		local offset = Vector3.new(0, height, 0)
		if state.Phase == "Shaking" then
			if now >= state.FallAt then
				state.Phase = "Fallen"
				setCollide(state, false)
			else
				local t = os.clock()
				local size = CRUMBLE.ShakeSize
				offset += Vector3.new(math.sin(t * 91) * size, 0, math.cos(t * 77) * size)
			end
		end
		if state.Phase == "Fallen" then
			local t = now - state.FallAt
			offset -= Vector3.yAxis * math.min(0.5 * CRUMBLE.FallGravity * t * t, CRUMBLE.FallDepth)
		elseif state.Phase == "Rising" then
			local k = math.clamp((os.clock() - state.RiseStart) / CRUMBLE.RiseTime, 0, 1)
			local eased = TweenService:GetValue(k, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
			offset -= Vector3.yAxis * (CRUMBLE.RiseFrom * (1 - eased))
			if k >= 1 then
				state.Phase = "Still"
			end
		end
		place(state, offset)
	end
	if #moveParts > 0 then
		workspace:BulkMoveTo(moveParts, moveFrames, Enum.BulkMoveMode.FireCFrameChanged)
	end
end

function CrumblePath.Init()
	Common.Follow("CrumbleGrid", watchGrid, function(grid)
		grids[grid] = nil
	end)
	Common.Follow("CrumbleTile", watchTile, function(tile)
		tiles[tile] = nil
	end)
	RunService.RenderStepped:Connect(function()
		if next(tiles) ~= nil then
			update()
		end
	end)
end

return CrumblePath
