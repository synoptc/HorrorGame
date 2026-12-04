--[=[
	CorridorLights
	Job: Makes the corridor's lights flicker now and then, and sometimes end on a bright flash. Each light keeps its own
	time, and each client runs its own, so it costs the server nothing. When a piece's light flickers, its working
	ceiling strips flicker with it, and sometimes the pieces either side join in, in time or a little out of time.
	This only changes the lights inside corridor pieces. It never touches the Lighting service.
	Public: CorridorLights.Init()
]=]

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local SharedModules = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("SharedModules")
local GameSettings = require(SharedModules:WaitForChild("GameSettings"))
local QuickFunctions = require(SharedModules:WaitForChild("QuickFunctions"))

local FLICKER = GameSettings.EndlessCorridor.Flicker
local FITTINGS = GameSettings.EndlessCorridor.BrokenLights -- The names of a piece's ceiling lights and its own light.
local OFF_COLOR = Color3.new(0, 0, 0)

local CorridorLights = {}

-- Every light being watched. A piece's own light (the one that lights the piece) is a "piece light": it brings its
-- ceiling strips along, and its neighbours may join its flickers.
type Unit = {
	Light: any,
	Part: BasePart,
	Normal: number,
	Color: Color3,
	IsPiece: boolean,
	Strips: { { Part: BasePart, Color: Color3 } }?,
	Busy: boolean,
}
local units: { [Instance]: Unit } = {}

local function between(low: number, high: number): number
	return low + QuickFunctions.RandomFloat() * (high - low)
end

-- The glowing strips of the piece's working ceiling lights. Broken ones aren't Neon any more, so they stay dark.
local function stripsOf(unit: Unit): { { Part: BasePart, Color: Color3 } }
	if unit.Strips then
		return unit.Strips
	end
	local strips = {}
	local piece = unit.Part.Parent
	for _, fitting in if piece then piece:GetDescendants() else {} do
		if fitting.Name == FITTINGS.Name and fitting:IsA("Model") then
			for _, item in fitting:GetDescendants() do
				if item:IsA("BasePart") and item.Material == Enum.Material.Neon then
					table.insert(strips, { Part = item, Color = item.Color })
				end
			end
		end
	end
	unit.Strips = strips
	return strips
end

-- level is how bright it is: 0 is off, 1 is as it was built, and above 1 is a flash.
local function setLevel(unit: Unit, level: number)
	local dim = math.clamp(1 - level, 0, 1)
	unit.Light.Brightness = unit.Normal * level
	unit.Part.Color = unit.Color:Lerp(OFF_COLOR, dim)
	if unit.IsPiece then
		for _, strip in stripsOf(unit) do
			strip.Part.Color = strip.Color:Lerp(OFF_COLOR, dim)
		end
	end
end

-- One flicker, as a list of steps: how bright, and for how long.
local function makePattern(): { { number } }
	local steps = {}
	for _ = 1, QuickFunctions.RandomInt(FLICKER.BlinksMin, FLICKER.BlinksMax) do
		table.insert(steps, { between(0, FLICKER.DimLevel), between(FLICKER.OffMin, FLICKER.OffMax) })
		table.insert(steps, { 1, between(FLICKER.OnMin, FLICKER.OnMax) })
	end
	if QuickFunctions.Chance(FLICKER.FlashChance) then
		table.insert(steps, { FLICKER.FlashLevel, FLICKER.FlashTime })
	end
	return steps
end

local function play(unit: Unit, steps: { { number } })
	unit.Busy = true
	for _, step in steps do
		if not unit.Light.Parent then
			break
		end
		setLevel(unit, step[1])
		task.wait(step[2])
	end
	if unit.Light.Parent then
		setLevel(unit, 1)
	end
	unit.Busy = false
end

-- The piece lights either side of this one: the nearest ones, one piece away. A fully broken piece has none.
local function neighboursOf(unit: Unit): { Unit }
	local list = {}
	for light, other in units do
		if
			other ~= unit
			and other.IsPiece
			and not other.Busy
			and light.Parent
			and (other.Part.Position - unit.Part.Position).Magnitude < FLICKER.NeighbourDistance
		then
			table.insert(list, other)
		end
	end
	return list
end

-- Sometimes the pieces either side join in: each one either copies this flicker exactly, or runs its own, starting a
-- moment later.
local function flicker(unit: Unit)
	local steps = makePattern()
	if unit.IsPiece and QuickFunctions.Chance(FLICKER.NeighbourChance) then
		for _, other in neighboursOf(unit) do
			if QuickFunctions.Chance(FLICKER.NeighbourSyncChance) then
				task.spawn(play, other, steps)
			else
				other.Busy = true
				task.delay(between(0, FLICKER.NeighbourDelayMax), play, other, makePattern())
			end
		end
	end
	play(unit, steps)
end

local function watch(light: Instance)
	local part = light.Parent
	if not light:IsA("Light") or not part or not part:IsA("BasePart") or units[light] then
		return
	end
	local unit: Unit = {
		Light = light,
		Part = part,
		Normal = light.Brightness,
		Color = part.Color,
		IsPiece = part.Name == FITTINGS.PieceLight,
		Strips = nil,
		Busy = false,
	}
	units[light] = unit
	task.spawn(function()
		while light.Parent do
			task.wait(between(FLICKER.GapMin, FLICKER.GapMax))
			-- Nobody can see one this far away, so it saves the work. A neighbour may already be flickering it.
			if
				light.Parent
				and not unit.Busy
				and (workspace.CurrentCamera.CFrame.Position - part.Position).Magnitude < FLICKER.SeeDistance
			then
				flicker(unit)
			end
		end
		units[light] = nil
	end)
end

function CorridorLights.Init()
	CollectionService:GetInstanceAddedSignal(FLICKER.Tag):Connect(watch)
	for _, light in CollectionService:GetTagged(FLICKER.Tag) do
		watch(light)
	end
end

return CorridorLights
