--[=[
	Creature
	Job: The monster's mind. It sleeps until a run's first door shuts behind the team, then wakes in the start room,
	smashes through that door and hunts them. How it moves is Creature/Body; this decides where and how.
	- It only ever crawls to get about, over floors, walls and ceilings. It jumps only to attack, or to come down off
	  a wall or ceiling.
	- Doors: only two kinds stop it. The first door, which it wakes behind: a few bangs and it bursts through. And a
	  puzzle room's entrance until the room's solved: it can't follow the team in. If they're still going in, it waits
	  right outside until the door shuts (or DoorWait, if they hang about in the doorway), then rams it, faster and
	  faster, until it bursts through (the door's State becomes Broken). That holds for the room's BreakIn seconds,
	  less a little for every room cleared. Every other door it bursts through at a run, without stopping.
	- A solved room: the corridor opens the room's entrance again a moment after its exit (EndlessCorridor.RoomSolved).
	  Wherever it was, it's behind that door by then, ramming it, and comes under it with a roar as it rises. The exit
	  stays open until it has come through (EndlessCorridor.HoldOpen), so the chase carries straight on.
	- Corridors: it always wants you. It comes at its prey's own pace plus however far behind it is, and it never
	  lingers: never slower than MinSpeed while it hunts, so stand still and it's on you. But it's never faster than a
	  sprint (ChaseShare): run flat out and it can't gain on you, and it doesn't spring at someone running away at full
	  speed (FullSpeedShare). Slow down and it closes in and has you. It only goes faster to catch up from more than
	  CatchUpGap back with nobody looking. It snarls and hisses as it comes. It keeps to one surface (floor, a wall,
	  the ceiling) for a while, then walks round onto another.
	- Breaking into a room is game over for whoever's in it: the door falls flat, it creeps in through the doorway,
	  low and slow (emerge), stares at them, roars, and charges: straight at them, faster than they can run
	  (DoomSpeed), and has them the moment it's within DoomReach. No dodging. Then the next, until it has everyone who
	  was in the room. They stay its prey wherever they run, back out the way they came included (doomed.Marked).
	- Breaking in, or chasing through a room after a solve, it thinks about how to come at its prey (pickRoute), and
	  again after each spring or when its way turns out blocked: straight along the floor cutting them off, out to one
	  side and round, zigzagging, up a side wall to spring from it, over the ceiling to drop on them, corkscrewing
	  round the room, or over to the far wall. Never along the floor across a hole wider than it strides over (it's
	  big: the gaps between Crumble Path's tiles it walks over); there it bounds across or goes round by the walls.
	- Corridors: every so often it changes how it comes, straight along a surface, weaving, or corkscrewing round.
	- Catching: the moment its prey's in range and in sight, it screeches and sinks low and charges (the tell), then
	  flies at where they're heading, about as fast as a leap can look. Again and again, a moment apart. Step aside and it misses: it skids
	  round and comes straight back on. Landing within KillRange catches them (Creature.OnCatch), and it stays on them
	  a moment. It also catches anyone it simply reaches (GrabRange).
	- If it's ever stuck, it's put back on the floor behind its prey.
	- It's never inside a room it hasn't broken into: a spring never carries it over an entrance that holds it, and if
	  it's ever found past one, it's put back outside it (barredBy).
	Every client draws it from its model's attributes: Mode, Airborne, Banging and BangAt, Coil (sunk low: about to
	spring, or waiting at a door), Shout and ShoutAt.
	Numbers are in GameSettings.Creature.
	Public: Creature.Start(), Creature.Reset() puts it to sleep for a new run, Creature.OnCatch (called with each player
	it catches; RunLoop sets it).
]=]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")

local SharedModules = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("SharedModules")
local GameSettings = require(SharedModules.GameSettings)
local QuickFunctions = require(SharedModules.QuickFunctions)

local EndlessCorridor = require(script.Parent.EndlessCorridor)
local Body = require(script.Body)

local SETTINGS = GameSettings.Creature
local DOOR_TAG = GameSettings.EndlessCorridor.DoorTag

-- Big parts it can crawl on: their two largest sides are at least this long. Rails, lights and trims aren't. Every
-- client's claws stand on the same parts (client/Run/Creature).
local SURFACE_SIZE = SETTINGS.SurfaceSize
local SURFACES = { "Floor", "Left", "Right", "Ceiling" }
local OPPOSITE = { Floor = "Ceiling", Ceiling = "Floor", Left = "Right", Right = "Left" }
-- How far back from a door it stands to ram it, at scale 1: far enough that its body, thrown forward, stays this side.
local DOOR_STAND = 4.2
-- A door that doesn't hold it bursts open when its front is this close, at scale 1.
local BURST_REACH = 6
-- Anything solid, for checking what's really in the way. Itself and players are left out each time it's used.
local solidParams = RaycastParams.new()
solidParams.FilterType = Enum.RaycastFilterType.Exclude
solidParams.RespectCanCollide = true
-- What it can climb: flat plates no thicker than SLAB_THICK and at least SLAB_SIZE across, like walls and ceilings.
local SLAB_THICK, SLAB_SIZE = 3, 10

local Creature = {}
Creature.OnCatch = nil :: ((Player) -> ())?

local template: Model? = nil
local model: Model? = nil
local body: any = nil
-- Goes up every time it's put to sleep, so a brain from an earlier run stops.
local life = 0
-- Studio only, for watching it hunt: it pounces but never catches (see addTestHook).
local harmless = false
local paused = false
local status = { Surface = "", Phase = "", Route = "", Leg = 0, Thought = "", Lost = 0, Rescues = 0, Leaps = 0, Ejected = 0, LostAt = nil :: Vector3?, Watched = false, FlatOut = false, Charging = false }
-- Studio only: a test can make it take one way through rooms (see addTestHook).
local forcedRoute: string? = nil
-- Set when a test changes forcedRoute, so it thinks again at once.
local rethink = false
-- A solved room's entrance, about to open again: it has to be behind that door when it does.
local summoned: any = nil
-- A room it has broken into, as where it starts and ends along the corridor, and everyone who was in it (Marked):
-- they're done for, wherever they run.
local doomed: { First: number, Last: number, Room: any, Marked: { [Player]: boolean } }? = nil

type Prey = { Player: Player, Root: BasePart, Head: BasePart, Along: number }
-- A leg of a way across a room: a spot on a surface ("Floor", "Ceiling", "Left" or "Right"), so far along the
-- corridor, and so far across (on the floor or ceiling, sideways from the middle; on a wall, height off the floor).
type Leg = { Surface: string, Along: number, Across: number }

-- The ways it can come at its prey in a room, and how each finishes: along the floor at them, on a side wall to
-- spring from, or over them on the ceiling to drop. Direct: straight along the floor, cutting them off. Flank: out to
-- one side and round at them. Zigzag: side to side as it comes. Wall: up the near wall to spring from it. Ceiling: up
-- the near wall and over the ceiling to drop on them. Spiral: round the room like a corkscrew, up one wall, over the
-- ceiling and down the other. Across: up one wall and over the ceiling to come at them from the far wall.
local WAYS = {
	Direct = "Floor",
	Flank = "Floor",
	Zigzag = "Floor",
	Wall = "Wall",
	Ceiling = "Ceiling",
	Spiral = "Wall",
	Across = "Wall",
}
local WAY_NAMES = { "Direct", "Flank", "Zigzag", "Wall", "Ceiling", "Spiral", "Across" }
-- How it gets along a corridor: straight along its surface, weaving side to side, or corkscrewing round the walls.
local STYLE_NAMES = { "Straight", "Weave", "Spiral" }
-- The corridor's surfaces in order round it, for a corkscrew.
local RING = { "Floor", "Right", "Ceiling", "Left" }

local function between(range: NumberRange): number
	return range.Min + (range.Max - range.Min) * QuickFunctions.RandomFloat()
end

-- One of `names`, picked at random by its weight in `weights`. Nil if they all weigh nothing.
local function pickWeighted(weights: { [string]: number }, names: { string }): string?
	local total = 0
	for _, name in names do
		total += weights[name] or 0
	end
	if total <= 0 then
		return nil
	end
	local roll = QuickFunctions.RandomFloat() * total
	for _, name in names do
		local weight = weights[name] or 0
		roll -= weight
		if weight > 0 and roll < 0 then
			return name
		end
	end
	return nil
end

---------------------------------------------------------------------------------------------------
-- Where things are, along the corridor
---------------------------------------------------------------------------------------------------

-- The corridor runs straight from the start room's doorway. Distances along it, and spots on its middle line.
local function axis(): CFrame
	return EndlessCorridor.StartSeam()
end

local function along(position: Vector3): number
	return -axis():PointToObjectSpace(position).Z
end

local function onAxis(distance: number, sideways: number?, height: number?): Vector3
	return axis() * Vector3.new(sideways or 0, height or 0, -distance)
end

local function doorAlong(door: any): number
	return along(door.Seam.Position)
end

-- Doors that stop it: the first door, which it wakes behind, and a puzzle room's entrance until the room's solved.
-- Every other door it bursts through at a run.
local function holds(door: any): boolean
	if door.Index == 1 then
		return true
	end
	return door.Kind == "RoomEntrance" and door.Room ~= nil and not door.Room.Solved
end

-- Whether it can go through a door now. An unsolved room's entrance, open for the team to go in, still stops it: it
-- can't follow them in, unless they hung about in the doorway too long (door.LetIn).
local function passable(door: any): boolean
	local state = door.Model:GetAttribute("State")
	if state == "Broken" then
		return true
	elseif state == "Open" then
		return door.Index == 1 or not holds(door) or door.LetIn == true
	end
	return false
end

-- The nearest door between two distances along the corridor: one it can't get through, or any.
local function doorBetween(from: number, to: number, onlyBlocking: boolean): any?
	local best, bestAt = nil, math.huge
	for _, door in EndlessCorridor.Doors() do
		local at = doorAlong(door)
		if at > from + 0.5 and at < to and at < bestAt and (not onlyBlocking or not passable(door)) then
			best, bestAt = door, at
		end
	end
	return best
end

-- The nearest door going back from a distance to another, nearer one: the first it would reach going back.
local function doorBehind(from: number, to: number): any?
	local best, bestAt = nil, -math.huge
	for _, door in EndlessCorridor.Doors() do
		local at = doorAlong(door)
		if at < from - 0.5 and at > to and at > bestAt then
			best, bestAt = door, at
		end
	end
	return best
end

-- The entrance of a room this distance is inside that it isn't allowed in: a room that isn't solved, whose entrance
-- it hasn't broken through or been let in by. Nil if it may be there.
local function barredBy(distance: number): any?
	local doors = EndlessCorridor.Doors()
	for _, door in doors do
		if door.Kind == "RoomEntrance" and holds(door) and not passable(door) then
			local exit = doors[door.Index + 1]
			if distance > doorAlong(door) and (not exit or distance < doorAlong(exit)) then
				return door
			end
		end
	end
	return nil
end

-- The fastest it goes when it's chasing: no faster than a sprint.
local function chaseSpeed(): number
	return GameSettings.Player.SprintSpeed * SETTINGS.ChaseShare
end

-- Whether a distance is inside a room (or the start room): somewhere to bound across rather than crawl.
local function inRoom(distance: number): boolean
	if distance < 0 then
		return true
	end
	for _, door in EndlessCorridor.Doors() do
		if door.Kind == "RoomEntrance" then
			local exit = EndlessCorridor.Doors()[door.Index + 1]
			if exit and distance > doorAlong(door) and distance < doorAlong(exit) then
				return true
			end
		end
	end
	return false
end

-- The room a distance is inside, as where it starts and ends along the corridor. The start room is the first.
local function roomSpan(distance: number): (number?, number?)
	if distance < 0 then
		return -62, 0
	end
	for _, door in EndlessCorridor.Doors() do
		if door.Kind == "RoomEntrance" then
			local exit = EndlessCorridor.Doors()[door.Index + 1]
			if exit and distance > doorAlong(door) and distance < doorAlong(exit) then
				return doorAlong(door), doorAlong(exit)
			end
		end
	end
	return nil, nil
end

-- The players it can hunt: in the game, alive, not caught, not waiting to join.
local function allPrey(): { Prey }
	local list = {}
	for _, player in Players:GetPlayers() do
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
		local head = character and character:FindFirstChild("Head") :: BasePart?
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if
			root
			and head
			and humanoid
			and humanoid.Health > 0
			and not player:GetAttribute("Caught")
			and not player:GetAttribute("WaitingToJoin")
		then
			table.insert(list, { Player = player, Root = root, Head = head, Along = along(root.Position) })
		end
	end
	return list
end

local function nearest(): Prey?
	local best, bestDistance = nil, math.huge
	for _, prey in allPrey() do
		local distance = (prey.Root.Position - body.Point).Magnitude
		if distance < bestDistance then
			best, bestDistance = prey, distance
		end
	end
	return best
end

-- Broken into a room: everyone in there is marked as its prey until it has them, wherever they run.
local function markDoomed()
	if not doomed then
		return
	end
	for _, prey in allPrey() do
		if prey.Along > doomed.First and prey.Along < doomed.Last then
			doomed.Marked[prey.Player] = true
		end
	end
end

-- The nearest of those it hasn't caught yet. Nil once it has them all.
local function nearestDoomed(): Prey?
	if not doomed then
		return nil
	end
	local best, bestDistance = nil, math.huge
	for _, prey in allPrey() do
		if doomed.Marked[prey.Player] then
			local distance = (prey.Root.Position - body.Point).Magnitude
			if distance < bestDistance then
				best, bestDistance = prey, distance
			end
		end
	end
	return best
end

-- Whether anyone it hunts is looking at it: facing it, with nothing in the way.
local function anyoneWatching(): boolean
	for _, prey in allPrey() do
		local toIt = body.Point + body.Up * 4 * body.Scale - prey.Head.Position
		local facing = toIt.Magnitude > 1 and prey.Root.CFrame.LookVector:Dot(toIt.Unit) > SETTINGS.WatchCone
		if facing and body:Visible(prey.Head.Position) then
			return true
		end
	end
	return false
end

-- Whether its prey is running away from it flat out, along the corridor, at FullSpeedShare of a sprint or more. Then
-- it doesn't spring: it can't outrun them, so it stays on their heels until they slow.
local function flatOut(prey: Prey): boolean
	local going = prey.Root.AssemblyLinearVelocity
	local forwardFlat = axis().LookVector * Vector3.new(1, 0, 1)
	if forwardFlat.Magnitude < 0.1 then
		return false
	end
	local rate = Vector3.new(going.X, 0, going.Z):Dot(forwardFlat.Unit)
	local away = if prey.Along >= along(body.Point) then rate else -rate
	return away >= GameSettings.Player.SprintSpeed * SETTINGS.FullSpeedShare
end

---------------------------------------------------------------------------------------------------
-- Surfaces
---------------------------------------------------------------------------------------------------

local function isSurface(part: BasePart): boolean
	if not part.CanCollide then
		return false
	end
	local sides = { part.Size.X, part.Size.Y, part.Size.Z }
	table.sort(sides)
	return sides[2] >= SURFACE_SIZE
end

-- Everything it can stand on: the start room, and the corridor's pieces and rooms, but never a door.
local function gatherSurfaces(): ({ Instance }, { Instance })
	local list, slabs = {}, {}
	local function add(place: Instance)
		for _, child in place:GetChildren() do
			if not CollectionService:HasTag(child, DOOR_TAG) then
				if child:IsA("BasePart") and isSurface(child) then
					table.insert(list, child)
					-- A flat plate, like a wall or a ceiling: something it can climb.
					local sides = { child.Size.X, child.Size.Y, child.Size.Z }
					table.sort(sides)
					if sides[1] <= SLAB_THICK and sides[2] >= SLAB_SIZE then
						table.insert(slabs, child)
					end
				end
				add(child)
			end
		end
	end
	add(EndlessCorridor.StartRoom())
	local home = workspace:FindFirstChild("LiveCorridor")
	if home then
		add(home)
	end
	return list, slabs
end

-- What doesn't count as in its way: itself, and anyone's character.
local function notInTheWay(): { Instance }
	local list: { Instance } = { model :: Model }
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(list, player.Character)
		end
	end
	return list
end

-- A spot on one surface of the corridor or room at `distance` along it: "Floor", "Ceiling", "Left" or "Right".
local function surfaceAt(distance: number, which: string, sideways: number?): (Vector3?, Vector3?)
	local frame = axis()
	local direction = if which == "Floor"
		then -frame.UpVector
		elseif which == "Ceiling" then frame.UpVector
		elseif which == "Left" then -frame.RightVector
		else frame.RightVector
	-- Walls and ceilings have to be flat plates. A floor can be anything big.
	local from = onAxis(distance, sideways)
	local hit = if which == "Floor" then body:Cast(from, direction * 45) else body:CastSlab(from, direction * 45)
	if not hit then
		return nil, nil
	end
	-- And it has to be the first solid thing that way: a plate behind a room's real wall (a thick wall isn't a
	-- plate) would have it walk through that wall and out of the room.
	if which ~= "Floor" then
		solidParams.FilterDescendantsInstances = notInTheWay()
		local first = workspace:Raycast(from, direction * 45, solidParams)
		if first and first.Distance < hit.Distance - 2 then
			return nil, nil
		end
	end
	return hit.Position, hit.Normal
end

-- A spot on the floor at `distance`, at or near the middle line, never down in a pit. In a room, one with room for it
-- to stand, clear of the room's machines, if there is one.
local function floorAt(distance: number, preferSideways: number?): (Vector3?, Vector3?)
	local level = axis().Position.Y - 7.31 -- The seam is this high above a room's floor.
	local tries = { preferSideways or 0, 0, 6, -6, 12, -12, 18, -18 }
	local ignore = if inRoom(distance) then notInTheWay() else nil
	local firstSpot, firstNormal = nil, nil
	for _, sideways in tries do
		local spot, normal = surfaceAt(distance, "Floor", sideways)
		if spot and normal and normal.Y > 0.7 and math.abs(spot.Y - level) < 3 then
			if not ignore or body:Clear(spot, normal, ignore) then
				return spot, normal
			end
			if not firstSpot then
				firstSpot, firstNormal = spot, normal
			end
		end
	end
	return firstSpot, firstNormal
end

---------------------------------------------------------------------------------------------------
-- What it does
---------------------------------------------------------------------------------------------------

local function shout(kind: string)
	if model then
		model:SetAttribute("ShoutAt", workspace:GetServerTimeNow())
		model:SetAttribute("Shout", kind)
	end
end

local function setMode(mode: string)
	if model then
		model:SetAttribute("Mode", mode)
	end
end

local function alive(myLife: number): boolean
	return life == myLife and model ~= nil and model.Parent ~= nil
end

-- Waits, but stops early if it's been put to sleep.
local function hold(seconds: number, myLife: number)
	local stopAt = os.clock() + seconds
	while os.clock() < stopAt and alive(myLife) do
		RunService.Heartbeat:Wait()
	end
end

-- Faces along the corridor, the way its prey went.
local function forward(): Vector3
	return axis().LookVector
end

-- Which surface it's on now.
local function standingOn(): string
	local up = body.Up
	if up.Y > 0.7 then
		return "Floor"
	elseif up.Y < -0.7 then
		return "Ceiling"
	end
	return if up:Dot(axis().RightVector) > 0 then "Left" else "Right"
end

-- Down off a wall or ceiling onto a spot on the floor: it gathers itself, then jumps.
local function dropTo(spot: Vector3, normal: Vector3)
	local away = (spot - body.Point).Magnitude
	local seconds = math.clamp(away / SETTINGS.LeapSpeed, SETTINGS.DropTime.Min, SETTINGS.DropTime.Max)
	status.Leaps += 1
	body:Leap(spot, normal, forward(), seconds, 0.4 * body.Scale, SETTINGS.Windup)
end

-- Whether something tall stands between it and a spot, where its body would have to go: a machine, a pillar.
local function blockedTo(target: Vector3): boolean
	local from = body.Point + body.Up * 5 * body.Scale
	local to = Vector3.new(target.X, from.Y, target.Z)
	if (to - from).Magnitude < 4 then
		return false
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.RespectCanCollide = true
	params.FilterDescendantsInstances = notInTheWay()
	return workspace:Spherecast(from, 2 * body.Scale, to - from, params) ~= nil
end

-- The floor's height in the room or corridor it's in: the seam is this high above it.
local function floorLevel(): number
	return axis().Position.Y - 7.31
end

-- Whether it can get from one spot to another along the floor in a straight line: no hole on the way wider than it
-- strides over (Body.Stride). The gaps between Crumble Path's tiles it walks straight over; its pit, or a hole where a
-- tile has dropped, it can't.
local function floorRun(from: Vector3, to: Vector3): boolean
	local level = floorLevel()
	local flat = Vector3.new(to.X - from.X, 0, to.Z - from.Z)
	local length = flat.Magnitude
	if length < 2 then
		return true
	end
	local stride = Body.Stride * body.Scale
	local step = 1.5
	local missing = 0
	local across = flat.Unit:Cross(Vector3.yAxis)
	local function floorUnder(point: Vector3): boolean
		local hit = body:Cast(point + Vector3.yAxis * 3, -Vector3.yAxis * 8)
		return hit ~= nil and hit.Normal.Y > 0.7 and math.abs(hit.Position.Y - level) < 3
	end
	-- Floor close on both sides: a narrow gap it's going along, which it straddles (as Body:Crawl does).
	local function straddled(point: Vector3): boolean
		local left, right = false, false
		for _, out in { 1.2, 2.4, stride / 2 } do
			left = left or floorUnder(point - across * out)
			right = right or floorUnder(point + across * out)
		end
		return left and right
	end
	for i = 0, math.floor(length / step) do
		local point = Vector3.new(from.X, level, from.Z) + flat.Unit * step * i
		if floorUnder(point) or straddled(point) then
			missing = 0
		else
			missing += step
			if missing > stride then
				return false
			end
		end
	end
	return true
end

-- Half the room's width at a distance along it: from its middle line to a side wall.
local function halfWidth(distance: number): number
	local spot = surfaceAt(distance, "Right")
	return if spot then math.abs(axis():PointToObjectSpace(spot).X) else 12
end

local function wallName(side: number): string
	return if side > 0 then "Right" else "Left"
end

-- On the floor at the edge of a hole too wide to stride over, like a dropped tile: it bounds across, onto the first
-- floor on the far side toward `toward`, if there's any within BoundReach. Returns whether it did.
local function bound(toward: Vector3): boolean
	local level = floorLevel()
	local flat = Vector3.new(toward.X - body.Point.X, 0, toward.Z - body.Point.Z)
	if flat.Magnitude < 3 then
		return false
	end
	local direction = flat.Unit
	local function floorAtStep(distance: number): RaycastResult?
		local point = Vector3.new(body.Point.X, level, body.Point.Z) + direction * distance
		local hit = body:Cast(point + Vector3.yAxis * 3, -Vector3.yAxis * 8)
		if hit and hit.Normal.Y > 0.7 and math.abs(hit.Position.Y - level) < 3 then
			return hit
		end
		return nil
	end
	local crossed = false
	local distance = 1.5
	while distance <= math.min(SETTINGS.BoundReach, flat.Magnitude + 6) do
		local hit = floorAtStep(distance)
		if not hit then
			crossed = true
		elseif crossed then
			-- A little further in if it can, so its whole body lands on it.
			local landing = floorAtStep(distance + 2.5 * body.Scale) or hit
			local away = (landing.Position - body.Point).Magnitude
			status.Leaps += 1
			body:Leap(
				landing.Position,
				landing.Normal,
				direction,
				math.clamp(away / SETTINGS.LeapSpeed, SETTINGS.LeapTime.Min, SETTINGS.LeapTime.Max),
				2.5 * body.Scale,
				SETTINGS.Windup,
				SETTINGS.RecoverSpeed
			)
			return true
		end
		distance += 1.5
	end
	return false
end

-- Its last way out, on the floor with no footing ahead and nothing to bound onto, like walking along a gap between
-- tiles that's too wide to straddle: it hops onto the best footing within 12 studs, the one nearest where it's going.
-- Returns whether it did.
local function regain(toward: Vector3): boolean
	local level = floorLevel()
	local best, bestScore = nil, math.huge
	for radius = 3, 12, 3 do
		for step = 0, 15 do
			local angle = step * math.pi / 8
			local point = Vector3.new(body.Point.X + math.cos(angle) * radius, level, body.Point.Z + math.sin(angle) * radius)
			local hit = body:Cast(point + Vector3.yAxis * 3, -Vector3.yAxis * 8)
			if hit and hit.Normal.Y > 0.7 and math.abs(hit.Position.Y - level) < 3 then
				local score = (hit.Position - toward).Magnitude
				if score < bestScore then
					best, bestScore = hit, score
				end
			end
		end
	end
	if not best then
		return false
	end
	local landing = best :: RaycastResult
	local away = (landing.Position - body.Point).Magnitude
	status.Leaps += 1
	body:Leap(
		landing.Position,
		landing.Normal,
		landing.Position - body.Point,
		math.clamp(away / SETTINGS.LeapSpeed, 0.2, SETTINGS.LeapTime.Max),
		1.5 * body.Scale,
		nil,
		SETTINGS.RecoverSpeed
	)
	return true
end

-- Crawls to a spot for up to `seconds`. Returns whether it got there.
local function crawlTo(spot: Vector3, speed: number, seconds: number, myLife: number): boolean
	local giveUp = os.clock() + seconds
	while os.clock() < giveUp and alive(myLife) do
		local dt = RunService.Heartbeat:Wait()
		if not alive(myLife) then
			return false
		end
		local result = body:Crawl(spot, speed, dt)
		if result == "Arrived" then
			return true
		elseif result == "Lost" then
			return false
		end
	end
	return false
end

-- Stays where it is for `seconds`, turning to face a spot.
local function faceFor(spot: () -> Vector3?, seconds: number, myLife: number)
	local stopAt = os.clock() + seconds
	while os.clock() < stopAt and alive(myLife) do
		local dt = RunService.Heartbeat:Wait()
		if not alive(myLife) then
			return
		end
		local at = spot()
		if at then
			body:Face(at, dt)
		end
	end
end

-- Somewhere safe on the floor a little behind its prey, on its prey's side of every door. Used when it's stuck.
-- Where to put it, `back` studs behind its prey, when it has to be moved: never on the far side of a door that holds
-- it (a room's entrance before the room's solved), which would put it in the room with them. It goes outside that door
-- instead, and rams it as usual. Past any other shut door, it goes on its prey's side.
local function behind(prey: Prey, back: number): number
	local at = prey.Along - back
	local door = doorBetween(at, prey.Along, true)
	while door do
		if holds(door) then
			return math.min(at, doorAlong(door) - DOOR_STAND * body.Scale)
		end
		at = math.max(at, doorAlong(door) + 4)
		door = doorBetween(at, prey.Along, true)
	end
	return at
end

local function rescue(prey: Prey)
	-- Already in the room with them: back onto that room's floor, a little way from them, never out past its door.
	local first, last = roomSpan(prey.Along)
	local here = along(body.Point)
	local at
	if first and last and here > first and here < last then
		local away = if prey.Along - first > last - prey.Along then -18 else 18
		at = math.clamp(prey.Along + away, first + 6, last - 6)
	elseif prey.Along < here then
		-- Its prey went back the way it came: between them, on its own side, never past them out of sight.
		at = prey.Along + math.min(30, here - prey.Along)
	else
		at = behind(prey, 30)
	end
	local spot, normal = floorAt(at)
	if spot and normal then
		body:Place(spot, normal, forward())
	end
end

-- How long a door holds once it starts banging.
local function breakTime(door: any): number
	if door.Kind == "RoomEntrance" and door.Room then
		if door.Room.Solved then
			return between(SETTINGS.QuickBreak)
		end
		local seconds = door.Room.Settings.BreakIn or SETTINGS.BreakIn
		local ramp = math.max(1 - SETTINGS.BreakInRamp * EndlessCorridor.RoomsCleared(), SETTINGS.BreakInFloor)
		return seconds * ramp
	end
	return between(SETTINGS.QuickBreak)
end

-- A door it breaks is knocked off its runners and falls flat, away from it (FallTo, which every client reads), with
-- a bang.
local function smash(door: any)
	local look = door.Seam.LookVector
	local away = if (door.Seam.Position - body.Point):Dot(look) >= 0 then look else -look
	door.Model:SetAttribute("FallTo", Vector3.new(away.X, 0, away.Z).Unit)
	door.Model:SetAttribute("BangAt", workspace:GetServerTimeNow())
	door.Model:SetAttribute("State", "Broken")
end

-- Breaking into a room with the team in it: they're done for.
local function doom(door: any)
	local exit = EndlessCorridor.Doors()[door.Index + 1]
	if door.Kind == "RoomEntrance" and door.Room and not door.Room.Solved and exit then
		doomed = { First = doorAlong(door), Last = doorAlong(exit), Room = door.Room, Marked = {} }
		markDoomed()
	end
end

-- Into a room it has just broken into: it creeps through the doorway, low and slow, to EmergeTo, stares at them for
-- EmergeStare, and roars. The hunt then charges them (dooming). Anyone right in front of it cuts the creeping short.
local function emerge(door: any, myLife: number)
	local spot = floorAt(doorAlong(door) + SETTINGS.EmergeTo * body.Scale, 0)
	setMode("Emerge")
	model:SetAttribute("Coil", true)
	shout("Hiss")
	local giveUp = os.clock() + 8
	local cornered = false
	while spot and alive(myLife) and os.clock() < giveUp do
		local dt = RunService.Heartbeat:Wait()
		if not alive(myLife) then
			return
		end
		-- Someone right in front of it, or trying to get past: no more creeping, no stare, it's on them.
		local close = nearestDoomed() or nearest()
		if close and (close.Root.Position - body.Point).Magnitude <= SETTINGS.GrabRange * 2 then
			cornered = true
			break
		end
		if body:Crawl(spot, SETTINGS.EmergeSpeed, dt) ~= "Moving" then
			break
		end
	end
	if not alive(myLife) then
		return
	end
	model:SetAttribute("Coil", false)
	if not cornered then
		faceFor(function()
			local prey = nearestDoomed() or nearest()
			return prey and prey.Root.Position
		end, SETTINGS.EmergeStare, myLife)
	end
	if alive(myLife) then
		setMode("Hunt")
		shout("Roar")
	end
end

-- Up to the door, ramming it, faster and faster, until it bursts through. Then through the doorway. A solved room's
-- entrance is opened by the corridor instead (door.ReopenAt): it rams that one frantically until it rises, waits low
-- for a moment as it does, then comes under it with a roar.
local function besiege(door: any, myLife: number)
	local at = doorAlong(door)
	local scale = body.Scale
	setMode("Hunt")
	-- To the floor in front of it, in the middle, facing it.
	local spot = floorAt(at - DOOR_STAND * scale, 0)
	if spot then
		local away = (spot - body.Point).Magnitude
		if away > 3 * scale or body.Up.Y < 0.7 then
			if summoned == door then
				-- Nobody can see behind this door, and it has to be there now.
				body:Place(spot, Vector3.yAxis, forward())
			elseif body.Up.Y < 0.7 then
				-- On a wall or the ceiling. Close by, it walks round onto the floor; from further, it jumps down.
				if away < 14 * scale then
					body:Swing(spot, Vector3.yAxis, forward(), SETTINGS.SwingTime * (if body.Up.Y < -0.7 then 2 else 1))
				else
					dropTo(spot, Vector3.yAxis)
				end
			elseif not crawlTo(spot, chaseSpeed(), 5, myLife) and alive(myLife) then
				body:Place(spot, Vector3.yAxis, forward())
			end
		end
		if not alive(myLife) then
			return
		end
		local ahead = body.Point + forward() * 20
		faceFor(function()
			return ahead
		end, 0.25, myLife)
	end
	if summoned == door then
		summoned = nil
	end
	if not alive(myLife) then
		return
	end

	-- The team's still going in through an unsolved room's open entrance. It waits right there, low, until the door
	-- shuts, as it will once they're through. If they come back out, it's after them. If they hang about in the
	-- doorway past DoorWait, in it comes.
	if door.Model:GetAttribute("State") == "Open" and not passable(door) then
		setMode("Besiege")
		model:SetAttribute("Coil", true)
		shout("Hiss")
		local giveUp = os.clock() + SETTINGS.DoorWait
		local cameOut = false
		while alive(myLife) and door.Model:GetAttribute("State") == "Open" and os.clock() < giveUp do
			local dt = RunService.Heartbeat:Wait()
			local prey = nearest()
			if not prey or prey.Along < at then
				cameOut = true
				break
			end
			body:Face(prey.Root.Position, dt)
		end
		if model then
			model:SetAttribute("Coil", false)
		end
		if not alive(myLife) or cameOut then
			return
		end
		if door.Model:GetAttribute("State") == "Open" then
			door.LetIn = true
			doom(door)
			emerge(door, myLife)
			return
		end
	end

	setMode("Besiege")
	model:SetAttribute("Banging", true)
	local started = workspace:GetServerTimeNow()
	local breakAt = started + breakTime(door)
	while alive(myLife) and not passable(door) do
		-- Called to another door: this one gives way at once.
		if summoned and summoned ~= door then
			break
		end
		local now = workspace:GetServerTimeNow()
		local gap
		if door.ReopenAt then
			-- The corridor's about to open it. If it somehow doesn't, it breaks through a moment after.
			breakAt = door.ReopenAt + 1
			gap = SETTINGS.FranticGap
		else
			local progress = math.clamp((now - started) / math.max(breakAt - started, 0.01), 0, 1)
			gap = SETTINGS.BangGap.Max + (SETTINGS.BangGap.Min - SETTINGS.BangGap.Max) * progress
		end
		if now >= breakAt then
			break
		end
		door.Model:SetAttribute("BangAt", now)
		model:SetAttribute("BangAt", now)
		hold(math.min(gap, math.max(breakAt - now, 0.05)), myLife)
	end
	if not alive(myLife) then
		return
	end
	model:SetAttribute("Banging", false)
	if not passable(door) then
		smash(door)
		doom(door)
		if doomed and door.Room and doomed.Room == door.Room then
			-- Into the room it broke into: slowly, then it charges.
			emerge(door, myLife)
			return
		end
		shout("Roar")
		if summoned and summoned ~= door then
			return
		end
	elseif door.Model:GetAttribute("State") == "Open" then
		-- It rose in front of it. Low and still while there's room to come under, then it comes.
		model:SetAttribute("Coil", true)
		shout("Hiss")
		hold(SETTINGS.ReopenCharge, myLife)
		if not alive(myLife) then
			return
		end
		model:SetAttribute("Coil", false)
		shout("Roar")
	end
	-- Through the doorway at a run, onto the floor beyond.
	local beyond = floorAt(at + 6 * scale, 0)
	if beyond then
		crawlTo(beyond, chaseSpeed(), 2.5, myLife)
	end
end

-- Any door that doesn't hold it, it bursts through at a run, as it reaches it: a bang, the door falls, a roar.
local function burst(door: any)
	smash(door)
	shout("Roar")
end

-- It has them: it's on them at once, and stays a moment.
local function catch(other: Prey, myLife: number)
	setMode("Feed")
	shout("Kill")
	if Creature.OnCatch then
		task.spawn(Creature.OnCatch, other.Player)
	end
	-- Onto them: its head over where they fell.
	local under = body:Cast(other.Root.Position + Vector3.yAxis, -Vector3.yAxis * 10)
	if under then
		local toward = Vector3.new(other.Root.Position.X - body.Point.X, 0, other.Root.Position.Z - body.Point.Z)
		local facing = if toward.Magnitude > 0.5 then toward.Unit else body.Front
		body:Leap(under.Position - facing * 1.2 * body.Scale, under.Normal, facing, 0.14, 0.4 * body.Scale)
	end
	-- Broken into a room with others still to get: only a moment on each, then the next.
	local others = false
	if doomed then
		for _, prey in allPrey() do
			if doomed.Marked[prey.Player] and prey.Player ~= other.Player then
				others = true
			end
		end
	end
	hold(if others then SETTINGS.DoomFeedTime else SETTINGS.FeedTime, myLife)
end

-- Whether a spring now could land on its prey if they keep going as they are: where they'll be after the tell and
-- the leap is within a leap's reach (a drop's, off a wall or the ceiling). Against someone running away it keeps
-- charging until it is, rather than springing at a spot it can't reach.
local function canReach(prey: Prey): boolean
	local offFloor = body.Up.Y < 0.7
	local times = if offFloor then SETTINGS.DropTime else SETTINGS.LeapTime
	-- Falling off a wall or the ceiling it can go further in its time, up to DropRange.
	local leapSpeed = if offFloor then math.max(SETTINGS.LeapSpeed, SETTINGS.DropRange / times.Max) else SETTINGS.LeapSpeed
	local toPrey = prey.Root.Position - body.Point
	if toPrey.Magnitude < 1 then
		return true
	end
	local going = prey.Root.AssemblyLinearVelocity
	-- How fast they're getting away from it.
	local away = math.max(Vector3.new(going.X, 0, going.Z):Dot(toPrey.Unit), 0)
	if leapSpeed <= away then
		return false
	end
	-- The tell: it charges, they run. Then it has to fly the rest of the gap faster than they open it.
	local tell = (SETTINGS.Tell.Min + SETTINGS.Tell.Max) / 2
	local gap = math.max(toPrey.Magnitude - (body.Speed * SETTINGS.TellCharge - away) * tell, 0)
	return gap / (leapSpeed - away) <= times.Max
end

-- Springs at its prey. First the tell: a screech, and it sinks low and charges (Coil), closing in, for a
-- different length every time. Then it flies at where they're heading, at about LeapSpeed: from the floor in a low
-- arc, off a wall in a shallower one, off the ceiling straight down. Never further than a leap can go: past that it
-- lands short. It lands running. Returns "Caught" or "Missed".
local function pounce(prey: Prey, myLife: number, speed: number): string
	setMode("Pounce")
	shout("Screech")
	model:SetAttribute("Coil", true)
	-- It commits as it screeches: it'll fly at where they'd be if they kept going as they are now. Keep running
	-- straight and it has you; change course when you hear it and it misses.
	local tellStart = os.clock()
	local from = prey.Root.Position
	local going = prey.Root.AssemblyLinearVelocity
	going = Vector3.new(going.X, 0, going.Z) * SETTINGS.PounceLead
	local tellUntil = tellStart + between(SETTINGS.Tell)
	while os.clock() < tellUntil and alive(myLife) and prey.Root.Parent do
		local dt = RunService.Heartbeat:Wait()
		if not alive(myLife) then
			break
		end
		if body:Crawl(prey.Root.Position, math.max(speed, 12) * SETTINGS.TellCharge, dt) ~= "Moving" then
			body:Face(prey.Root.Position, dt)
		end
	end
	if model then
		model:SetAttribute("Coil", false)
	end
	if not alive(myLife) or not prey.Root.Parent then
		return "Missed"
	end
	local offFloor = body.Up.Y < 0.7
	local told = os.clock() - tellStart
	-- Off a wall or the ceiling it's falling, so it can go further and take longer.
	local times = if offFloor then SETTINGS.DropTime else SETTINGS.LeapTime
	local reach = if offFloor then SETTINGS.DropRange else SETTINGS.LeapSpeed * SETTINGS.LeapTime.Max
	-- How long it's in the air depends on how far it goes, which depends on how long it's in the air. Two guesses
	-- settle it.
	local seconds = times.Min
	local aim = from
	for _ = 1, 2 do
		aim = from + going * (told + seconds)
		local away = (aim - body.Point).Magnitude
		seconds = math.clamp(away / SETTINGS.LeapSpeed, times.Min, times.Max)
	end
	if (aim - body.Point).Magnitude > reach then
		aim = body.Point + (aim - body.Point).Unit * reach
	end
	-- Never over a room's entrance that holds it, even if its prey ducked in during the tell: it lands short, outside.
	local wall = doorBetween(along(body.Point), along(aim), true)
	if wall and holds(wall) then
		local over = along(aim) - (doorAlong(wall) - DOOR_STAND * body.Scale)
		if over > 0 then
			aim -= axis().LookVector * over
		end
	end
	local hit = body:Cast(aim + Vector3.yAxis * 3, -Vector3.yAxis * 14)
	local landing = if hit then hit.Position else aim - Vector3.yAxis * 3
	local normal = if hit then hit.Normal else Vector3.yAxis
	-- From the floor it arcs up a little. Off a wall, less. Off the ceiling it comes straight down.
	local height = if not offFloor then 1.6 * body.Scale elseif body.Up.Y < -0.7 then 0 else 1 * body.Scale
	status.Leaps += 1
	local across = Vector3.new(landing.X - body.Point.X, 0, landing.Z - body.Point.Z).Magnitude
	body:Leap(landing, normal, aim - body.Point, seconds, height, nil, math.min(across / seconds, SETTINGS.RecoverSpeed))
	if not alive(myLife) then
		return "Missed"
	end
	local center = body.Point + body.Up * body.RootHeight
	for _, other in allPrey() do
		if (other.Root.Position - center).Magnitude <= SETTINGS.KillRange and not harmless then
			catch(other, myLife)
			return "Caught"
		end
	end
	return "Missed"
end

---------------------------------------------------------------------------------------------------
-- The hunt
---------------------------------------------------------------------------------------------------

local function hunt(myLife: number)
	local scale = body.Scale
	local surfacesAt, ownedAt = 0, 0
	local watched: Instance? = nil
	local surfacesDirty = true
	local connections: { RBXScriptConnection } = {}
	local progressPoint, progressAt = body.Point, os.clock()
	local pounceReadyAt, recoverUntil = 0, 0
	local snarlAt = os.clock() + between(SETTINGS.SnarlGap)
	local surfaceUntil = os.clock() + between(SETTINGS.SurfaceTime)
	-- How fast its prey is getting away along the corridor, smoothed, and where they were last time.
	local preyRate, lastPrey, lastAlong = 0, nil :: Player?, 0
	-- In a room: the way it's coming at its prey (one of WAYS), the legs of that way still to go, and how it finishes
	-- ("Floor", "Wall" or "Ceiling"). Then the side wall it's using (1 is the right), and since when it has sat on
	-- that wall with its prey out of reach.
	local route: string? = nil
	-- Charging someone in a room it broke into: it takes the straight way.
	local charging = false
	local finish = "Floor"
	local legs: { Leg } = {}
	local legAt, legSince = 1, 0
	local routeSide = 1
	local perchedAt: number? = nil
	-- In place to spring from above or from a wall: when it will.
	local lurkUntil: number? = nil
	-- In a corridor: how it's getting along ("Straight", "Weave" or "Spiral"), and for a spiral, which way round it
	-- turns and how many quarter turns it has left.
	local style = "Straight"
	local spiralTurn, spiralLeft = 1, 0

	local function progressed()
		progressPoint, progressAt = body.Point, os.clock()
	end

	-- Thinks about how to get at its prey in a room, and picks a way. It weighs each way by RoomWays, and leaves out
	-- what can't work from here: no floor way if there's a hole it can't stride over, or something tall, between it
	-- and its prey (or if it's up a wall already); nothing that goes round the room if they're close. Someone running
	-- round the room on an open floor gets chased straight down, to cut them off. `noFloor` says it has just found
	-- the floor way blocked.
	local function pickRoute(prey: Prey, noFloor: boolean?)
		local here = along(body.Point)
		local gap = prey.Along - here
		local span = math.abs(gap)
		local half = halfWidth(prey.Along)
		local onFloor = body.Up.Y > 0.7
		-- Why it can't go along the floor, if it can't: for tests (Status.Thought).
		local why = if noFloor
			then "floor way failed"
			elseif not onFloor then "off the floor"
			elseif blockedTo(prey.Root.Position) then "something tall in the way"
			elseif not floorRun(body.Point, prey.Root.Position) then "hole in the floor"
			else nil
		local floorOk = why == nil
		local going = prey.Root.AssemblyLinearVelocity
		local running = Vector3.new(going.X, 0, going.Z).Magnitude > 12

		local weights = {}
		for _, name in WAY_NAMES do
			local weight = SETTINGS.RoomWays[name] or 0
			local floorWay = WAYS[name] == "Floor"
			if floorWay and not floorOk then
				weight = 0
			elseif (name == "Flank" or name == "Zigzag") and span < SETTINGS.LongWay / 2 then
				weight = 0
			elseif (name == "Spiral" or name == "Across") and span < SETTINGS.LongWay then
				weight = 0
			elseif running and floorOk and not floorWay then
				weight = 0
			end
			weights[name] = weight
		end
		route = pickWeighted(weights, WAY_NAMES) or (if floorOk then "Direct" else "Ceiling")
		-- Charging someone it broke in on: straight at them, or over the ceiling and down on them if the floor's no good.
		if charging then
			route = if floorOk then "Direct" else "Ceiling"
		end
		-- A test can make it take one way, as long as that way can work from here.
		if forcedRoute and WAYS[forcedRoute] and (floorOk or WAYS[forcedRoute] ~= "Floor") then
			route = forcedRoute
		end

		-- The side wall nearer its prey, or either if they're in the middle. Ways round the room end on the far one.
		local sideways = axis():PointToObjectSpace(prey.Root.Position).X
		local near = if math.abs(sideways) > 4 then math.sign(sideways) elseif QuickFunctions.Chance(0.5) then 1 else -1
		local either = if QuickFunctions.Chance(0.5) then 1 else -1
		local function at(share: number): number
			return here + gap * share
		end
		finish = WAYS[route :: string]
		routeSide = near
		legs = {}
		if route == "Flank" then
			-- Out to one side and round at them, never straight.
			legs = { { Surface = "Floor", Along = at(0.5), Across = either * half * 0.6 } }
		elseif route == "Zigzag" then
			legs = {
				{ Surface = "Floor", Along = at(0.3), Across = either * half * 0.5 },
				{ Surface = "Floor", Along = at(0.62), Across = -either * half * 0.5 },
			}
		elseif route == "Spiral" then
			-- Round the room as it comes, like a corkscrew: up one side wall, over the ceiling, down the other, and it
			-- springs from that wall.
			legs = {
				{ Surface = wallName(either), Along = at(0.2), Across = 6 },
				{ Surface = "Ceiling", Along = at(0.45), Across = 0 },
				{ Surface = wallName(-either), Along = at(0.7), Across = SETTINGS.PerchHeight },
			}
			routeSide = -either
		elseif route == "Across" then
			-- Up the near wall and across the ceiling, to come at them from the far wall.
			legs = {
				{ Surface = wallName(either), Along = at(0.15), Across = SETTINGS.PerchHeight + 3 },
				{ Surface = "Ceiling", Along = at(0.4), Across = -either * half * 0.5 },
			}
			routeSide = -either
		end
		legAt, legSince = 1, os.clock()
		perchedAt, lurkUntil = nil, nil
		status.Thought = `{route}: {why or "floor clear"}`
	end

	-- Where a leg of the way goes: a spot on the floor or ceiling, so far across; or on a side wall, so high up.
	local function legSpot(leg: Leg): Vector3?
		if leg.Surface == "Floor" then
			return (floorAt(leg.Along, leg.Across))
		elseif leg.Surface == "Ceiling" then
			return (surfaceAt(leg.Along, "Ceiling", leg.Across))
		end
		local spot = surfaceAt(leg.Along, leg.Surface)
		return if spot then Vector3.new(spot.X, floorLevel() + leg.Across, spot.Z) else nil
	end

	-- A spring is over. It can't spring again for a moment. If it missed, it skids round for a moment and comes
	-- straight back on. In a room it picks a new way to come at them.
	local function sprang(result: string)
		pounceReadyAt = os.clock() + between(SETTINGS.PounceCooldown)
		if result == "Missed" then
			recoverUntil = os.clock() + SETTINGS.Recover
		end
		route, lurkUntil, perchedAt = nil, nil, nil
		progressed()
	end

	while alive(myLife) do
		local dt = RunService.Heartbeat:Wait()
		-- It may have been put to sleep while this waited.
		if not alive(myLife) then
			break
		end
		local clock = os.clock()

		-- Keep what it can stand on up to date as the corridor is built and cleared.
		local home = workspace:FindFirstChild("LiveCorridor")
		if home ~= watched then
			for _, connection in connections do
				connection:Disconnect()
			end
			table.clear(connections)
			watched = home
			surfacesDirty = true
			if home then
				local function dirty()
					surfacesDirty = true
				end
				table.insert(connections, home.ChildAdded:Connect(dirty))
				table.insert(connections, home.ChildRemoved:Connect(dirty))
			end
		end
		if surfacesDirty and clock - surfacesAt > 0.5 then
			surfacesDirty, surfacesAt = false, clock
			body:SetSurfaces(gatherSurfaces())
		end
		if clock - ownedAt > 1 then
			ownedAt = clock
			body:TakeOwnership()
		end
		if paused then
			continue
		end

		-- Broken into a room: everyone who was in there is its prey until it has them all, wherever they run.
		if doomed and doomed.Room.Destroyed then
			doomed = nil
		end
		markDoomed()
		local prey = nearestDoomed()
		if doomed and not prey then
			doomed = nil
		end
		prey = prey or nearest()
		if not prey then
			setMode("Wait")
			continue
		end
		if rethink then
			rethink, route = false, nil
		end
		local here = along(body.Point)

		-- How fast its prey is getting away along the corridor.
		if lastPrey ~= prey.Player then
			lastPrey, lastAlong, preyRate = prey.Player, prey.Along, 0
		end
		local rate = (prey.Along - lastAlong) / math.max(dt, 1 / 240)
		lastAlong = prey.Along
		preyRate += (math.clamp(rate, -20, 60) - preyRate) * (1 - math.exp(-5 * dt))

		-- A room was solved and its entrance is about to open again. It's behind a shut door, where nobody can see it,
		-- so wherever it was, it's at that door now. Any door on the way gave out.
		if summoned then
			local door = summoned
			if passable(door) or not door.Model.Parent or doorAlong(door) < here then
				summoned = nil
			else
				for _, other in EndlessCorridor.Doors() do
					local at = doorAlong(other)
					if at > here + 0.5 and at < doorAlong(door) - 0.5 and not passable(other) then
						smash(other)
					end
				end
				besiege(door, myLife)
				if not alive(myLife) then
					break
				end
				summoned, route = nil, nil
				progressed()
				continue
			end
		end

		local distance = (prey.Root.Position - body.Point).Magnitude
		local seen = body:Visible(prey.Head.Position)
		-- Its prey's looking at it: facing it, with nothing in the way.
		local toIt = body.Point + body.Up * 4 * scale - prey.Head.Position
		local watched = seen
			and toIt.Magnitude > 1
			and prey.Root.CFrame.LookVector:Dot(toIt.Unit) > SETTINGS.WatchCone
		status.Watched = watched

		-- Getting anywhere? If not, for too long, it's put back behind its prey.
		if (body.Point - progressPoint).Magnitude > 3 or distance < SETTINGS.PounceRange * 1.5 then
			progressed()
		elseif clock - progressAt > SETTINGS.StuckTime then
			status.Rescues += 1
			rescue(prey)
			route = nil
			progressed()
			continue
		end

		-- Inside a room it hasn't broken into: however it got there, it's put back outside the entrance, where it rams
		-- the door as usual. Nobody inside can be caught by a creature that was never let in.
		local barred = barredBy(here)
		if barred then
			status.Ejected += 1
			local spot, normal = floorAt(doorAlong(barred) - DOOR_STAND * scale, 0)
			if spot and normal then
				body:Place(spot, normal, forward())
			end
			route = nil
			progressed()
			continue
		end

		-- A door in the way. The first door, or a puzzle room's entrance before the room's solved: it rams it until it
		-- gives. Any other door it bursts through at a run.
		local door = doorBetween(here, prey.Along, true)
		if door and holds(door) then
			besiege(door, myLife)
			if not alive(myLife) then
				break
			end
			route = nil
			progressed()
			continue
		elseif door and doorAlong(door) - here < BURST_REACH * scale then
			burst(door)
		end

		-- It has simply reached them, measured from the middle of its body: caught, with no spring needed. Not while it
		-- skids round after a miss, so a dodge counts. Made harmless for a test, it stops short and faces them instead.
		local reached = (prey.Root.Position - (body.Point + body.Up * 2 * scale)).Magnitude
		if reached <= SETTINGS.GrabRange and not harmless and clock >= recoverUntil then
			catch(prey, myLife)
			if not alive(myLife) then
				break
			end
			route = nil
			progressed()
			continue
		end
		if harmless and distance <= SETTINGS.StandOff and clock < pounceReadyAt then
			body:Face(prey.Root.Position, dt)
			continue
		end

		setMode("Hunt")
		local first, last = roomSpan(here)

		-- It's broken into the room they're in: it comes for them faster than they can run, by whatever way it picks,
		-- and has them the moment it's close. No spring to dodge: from a wall or the ceiling it drops straight on them.
		local dooming = doomed ~= nil and doomed.Marked[prey.Player] == true
		charging = dooming
		status.Charging = dooming
		if dooming then
			if distance <= SETTINGS.DoomReach and not harmless then
				catch(prey, myLife)
				if not alive(myLife) then
					break
				end
				route = nil
				progressed()
				continue
			end
			local inside = prey.Along > doomed.First and prey.Along < doomed.Last
			if not first and inside and here > doomed.First - 10 * scale then
				-- Still in the doorway, with them in the room: it's in the room all the same.
				first, last = doomed.First, doomed.Last
			end
		end

		local onFloor = body.Up.Y > 0.7
		-- It springs whenever it can: in sight, and ready again since the last. Never into a room the team's going
		-- into: the entrance holds it until it breaks in. Someone standing in front of that door is fair game; someone
		-- running into the room isn't, since it would land where they're going.
		local heading = math.max(preyRate, 0) * (SETTINGS.Tell.Max + SETTINGS.LeapTime.Max)
		local holdingDoor = doorBetween(here, prey.Along + heading + 1, true)
		local canPounce = seen and clock >= pounceReadyAt and not (holdingDoor and holds(holdingDoor))
		-- The next doorway on the way, which it goes through on the floor, in the middle: ahead, or behind it if its prey
		-- has gone back the way it came (out of a room it broke into, say).
		local back = prey.Along < here - 1
		local doorway = if back then doorBehind(here, prey.Along) else doorBetween(here, prey.Along, false)
		local through = if back then -1 else 1
		local goalAlong = if doorway then doorAlong(doorway) + through * 6 * scale else prey.Along

		-- How fast. In a corridor: its prey's own pace, plus however far behind it is, so it closes on anyone not
		-- running flat out. In a room: the further from its prey, the faster. It never lingers (MinSpeed), and chasing
		-- it's never faster than a sprint, so someone running flat out keeps their lead. Only from far back
		-- (CatchUpGap), with nobody looking, does it catch up faster.
		local farBack = prey.Along - here > SETTINGS.CatchUpGap
		local top = if farBack and not watched and not anyoneWatching() then SETTINGS.UnseenSpeed else chaseSpeed()
		-- Running away flat out: it doesn't spring at them, since it couldn't catch them.
		local fleeing = flatOut(prey)
		status.FlatOut = fleeing
		local speed
		if first then
			-- In a room it has them cornered: no holding back while they watch.
			speed = math.clamp(distance * SETTINGS.RoomGain, SETTINGS.MinSpeed, SETTINGS.RoomSpeed)
		else
			local behind = prey.Along - here
			speed = math.clamp(math.max(preyRate, 0) + behind * SETTINGS.GapGain, SETTINGS.MinSpeed, top)
		end
		if clock < recoverUntil then
			speed = math.min(speed, SETTINGS.RecoverSpeed)
		end
		status.Phase = if clock >= pounceReadyAt then "ready" else string.format("%.1f", pounceReadyAt - clock)

		local target: Vector3? = nil
		local spring = false
		if dooming and not (first and last) then
			-----------------------------------------------------------------------------------------
			-- Charging someone it broke in on, out of the room (they ran back out the way they came, or on): straight
			-- along the floor at them, through the middle of any doorway on the way. No weaving, no walls.
			route = nil
			status.Route = "Charge"
			if not onFloor then
				local below = floorAt(here)
				if below then
					dropTo(below, Vector3.yAxis)
					if not alive(myLife) then
						break
					end
					progressed()
					continue
				end
			end
			if doorway then
				target = floorAt(goalAlong, 0)
			else
				-- Where they're heading, a moment on, so it never eases off as it closes: it would settle at their pace.
				local going = prey.Root.AssemblyLinearVelocity
				local ahead = prey.Root.Position + Vector3.new(going.X, 0, going.Z) * 0.6
				local under = body:Cast(ahead + Vector3.yAxis * 2, -Vector3.yAxis * 14)
					or body:Cast(prey.Root.Position, -Vector3.yAxis * 12)
				target = if under then under.Position else floorAt(prey.Along)
			end
		elseif first and last then
			-----------------------------------------------------------------------------------------
			-- In a room.
			if doorway then
				-- Its prey has left the room. Down onto the floor in front of the doorway, then through the middle.
				route = nil
				speed = top
				local approach = floorAt(doorAlong(doorway) - through * 3 * scale, 0)
				if not onFloor then
					local below = approach or floorAt(here)
					if below then
						dropTo(below, Vector3.yAxis)
						if not alive(myLife) then
							break
						end
						progressed()
						continue
					end
				else
					local sideways = math.abs(axis():PointToObjectSpace(body.Point).X)
					target = if sideways > 2.5 * scale and approach then approach else floorAt(goalAlong, 0)
					spring = distance <= SETTINGS.PounceRange
				end
			else
				if not route then
					pickRoute(prey)
				end
				local level = floorLevel()
				local inside = math.clamp(here, first + 5 * scale, last - 5 * scale)
				local wall = wallName(routeSide)
				-- Getting round the walls and into place is quick: it scuttles.
				if finish ~= "Floor" or legAt <= #legs then
					speed = SETTINGS.RoomSpeed
				end
				-- Through the legs of its way, one after another. A leg it can't find, or can't reach in LegTime, it
				-- gives up on and goes on to the next.
				local leg = legs[legAt]
				while leg do
					local spot = legSpot(leg)
					if spot and (body.Point - spot).Magnitude > 4 * scale and clock - legSince < SETTINGS.LegTime then
						break
					end
					legAt, legSince = legAt + 1, clock
					leg = legs[legAt]
				end
				if leg then
					local spot = legSpot(leg) :: Vector3
					if leg.Surface == "Floor" and not onFloor then
						-- A leg on the floor, from up a wall: down onto it.
						dropTo(spot, Vector3.yAxis)
						if not alive(myLife) then
							break
						end
						progressed()
						continue
					end
					target = spot
					if onFloor and leg.Surface ~= "Floor" and not floorRun(body.Point, spot) then
						-- Up onto a wall, but the floor between is no good, like Crumble Path's tiles: the wall right
						-- beside it instead, if it can walk there.
						local side = if leg.Surface == "Left" then -1 elseif leg.Surface == "Right" then 1 else 0
						if side == 0 then
							side = if axis():PointToObjectSpace(body.Point).X >= 0 then 1 else -1
						end
						local beside = surfaceAt(here, wallName(side))
						if beside and floorRun(body.Point, beside) then
							target = Vector3.new(beside.X, body.Point.Y, beside.Z)
						end
					end
					-- On its way it still springs if they come close.
					spring = distance <= SETTINGS.PounceRange
				elseif finish == "Floor" then
					if not onFloor then
						-- Already up there: it carries on over the top.
						finish = "Ceiling"
					elseif blockedTo(prey.Root.Position) then
						-- Something tall in the way now: it thinks again.
						pickRoute(prey, true)
					else
						-- Where they're heading, not where they are, so it cuts them off as they run round the room.
						local going = prey.Root.AssemblyLinearVelocity
						local lead = math.clamp(distance / math.max(speed, 10), 0, 0.7)
						local ahead = prey.Root.Position + Vector3.new(going.X, 0, going.Z) * lead
						local under = body:Cast(ahead + Vector3.yAxis * 2, -Vector3.yAxis * 14)
							or body:Cast(prey.Root.Position, -Vector3.yAxis * 12)
						target = if under then under.Position else prey.Root.Position
						spring = distance <= SETTINGS.PounceRange
					end
				elseif onFloor then
					-- Straight to the side wall, to climb it. It still springs if they come close.
					target = surfaceAt(inside, wall)
					spring = distance <= SETTINGS.PounceRange
				elseif body.Up.Y < -0.7 then
					-- On the ceiling: over them, then it drops.
					local above = body:CastSlab(prey.Root.Position + Vector3.yAxis * 2, Vector3.yAxis * 60)
					if above then
						target = above.Position
						local flat = Vector3.new(above.Position.X - body.Point.X, 0, above.Position.Z - body.Point.Z).Magnitude
						if flat <= SETTINGS.DropAbove and distance <= SETTINGS.DropRange then
							-- Over them. It hangs there a moment, a different length every time, then drops.
							lurkUntil = lurkUntil or clock + between(SETTINGS.Lurk)
							spring = clock >= lurkUntil
						else
							lurkUntil = nil
						end
					else
						-- No ceiling right over them: level with them on the ceiling, and it drops from there.
						target = surfaceAt(math.clamp(prey.Along, first + 5 * scale, last - 5 * scale), "Ceiling")
						spring = distance <= SETTINGS.DropRange
					end
				elseif finish == "Wall" then
					-- On the wall: along it to level with them, part way up, and it springs from there. If they're
					-- too far across the room, it gives that up and goes over the ceiling.
					local alongWall = math.clamp(prey.Along, first + 5 * scale, last - 5 * scale)
					local spot = surfaceAt(alongWall, wall)
					local perch = level + SETTINGS.PerchHeight
					if spot then
						target = Vector3.new(spot.X, perch, spot.Z)
					end
					if math.abs(prey.Along - here) < 5 * scale and math.abs(body.Point.Y - perch) < 4 then
						perchedAt = perchedAt or clock
						if distance <= SETTINGS.DropRange then
							lurkUntil = lurkUntil or clock + between(SETTINGS.Lurk)
							spring = clock >= lurkUntil
						elseif clock - perchedAt > SETTINGS.PerchWait then
							finish, perchedAt, lurkUntil = "Ceiling", nil, nil
						end
					else
						perchedAt = nil
					end
				else
					-- On the wall, on its way to the ceiling: straight up.
					target = body.Point + Vector3.yAxis * 40
				end
			end
			status.Surface, status.Route, status.Leg = standingOn(), route or "", legAt
		else
			-----------------------------------------------------------------------------------------
			-- In a corridor.
			route = nil
			status.Route = ""
			-- Far back, with nobody looking: put a little way behind instead, so it never has to race to catch up.
			if prey.Along - here > SETTINGS.LeashGap and not anyoneWatching() then
				local spot, normal = floorAt(behind(prey, SETTINGS.LeashTo))
				if spot and normal then
					body:Place(spot, normal, forward())
					progressed()
					continue
				end
			end

			-- Which surface to chase along. Near a doorway it needs the floor, to get through. To change, it walks
			-- round onto the other surface as it goes: its body turns where it is, its claws going round the walls.
			-- Every so often it also changes how it comes: straight along its surface, weaving side to side, or
			-- corkscrewing round the corridor, a quarter turn every SpiralGap seconds (CorridorStyles).
			local current = standingOn()
			local nearDoorway = doorway ~= nil and math.abs(doorAlong(doorway) - here) < 16 * scale
			local wanted = current
			local function turnFrom(surface: string): string
				local index = table.find(RING, surface) or 1
				return RING[(index - 1 + spiralTurn) % #RING + 1]
			end
			if nearDoorway then
				wanted = "Floor"
				spiralLeft = 0
			elseif clock >= surfaceUntil and clock >= recoverUntil then
				if spiralLeft > 0 then
					-- Corkscrewing: on round to the next surface.
					spiralLeft -= 1
					wanted = turnFrom(current)
					surfaceUntil = clock + between(SETTINGS.SpiralGap)
				else
					style = pickWeighted(SETTINGS.CorridorStyles, STYLE_NAMES) or "Straight"
					if style == "Spiral" then
						spiralTurn = if QuickFunctions.Chance(0.5) then 1 else -1
						spiralLeft = math.round(between(SETTINGS.SpiralTurns)) - 1
						wanted = turnFrom(current)
						surfaceUntil = clock + between(SETTINGS.SpiralGap)
					else
						surfaceUntil = clock + between(SETTINGS.SurfaceTime)
						local choices = {}
						for _, name in SURFACES do
							if name ~= current then
								table.insert(choices, name)
							end
						end
						wanted = QuickFunctions.Pick(choices)
					end
				end
			end
			if wanted ~= current then
				local seconds = SETTINGS.SwingTime * (if OPPOSITE[current] == wanted then 2 else 1)
				local ahead = here + math.max(body.Speed, 10) * seconds
				if doorway then
					ahead = math.min(ahead, doorAlong(doorway) - 4 * scale)
				end
				ahead = math.min(ahead, math.max(prey.Along - 4, here))
				local spot, normal
				if wanted == "Floor" then
					spot, normal = floorAt(ahead, 0)
				else
					spot, normal = surfaceAt(ahead, wanted)
				end
				if spot and normal and not inRoom(ahead) then
					body:Swing(spot, normal, forward(), seconds)
					if not alive(myLife) then
						break
					end
					progressed()
					continue
				end
			end
			status.Surface, status.Route = current, style
			local goal = if nearDoorway then goalAlong else math.min(goalAlong, prey.Along - 2)
			local across = 0
			if style == "Weave" and not nearDoorway and prey.Along - here > SETTINGS.PounceRange then
				-- Weaving: side to side (up and down a wall) as it comes, aiming a short way ahead so it shows.
				across = SETTINGS.WeaveSize * math.sin(clock * 2 * math.pi / SETTINGS.WeavePeriod)
				goal = math.min(goal, here + math.max(body.Speed, 12) * 0.6 + 6)
			end
			if nearDoorway or current == "Floor" then
				target = floorAt(goal, across)
			elseif current == "Ceiling" then
				target = surfaceAt(goal, current, across)
			else
				local spot = surfaceAt(goal, current)
				target = if spot then spot + Vector3.yAxis * across else nil
			end
			if not target then
				target = floorAt(goalAlong)
			end
			-- Close, with nothing between, it goes for them: right where they stand, not a spot behind them.
			if onFloor and not doorway and distance < SETTINGS.PounceRange then
				local under = body:Cast(prey.Root.Position, -Vector3.yAxis * 12)
				target = if under then under.Position else target
			end
			spring = distance <= (if onFloor then SETTINGS.PounceRange else SETTINGS.PounceRange * 1.3)
		end

		-- Chasing, never faster than a sprint, in a corridor or a room. Only breaking in is it faster.
		if not dooming then
			speed = math.min(speed, top)
		end

		if dooming then
			-- Broken in, it's fast, and from a wall or the ceiling it drops straight onto them, with no tell to dodge.
			speed = math.max(speed, SETTINGS.DoomSpeed)
			if spring and not onFloor and seen and distance <= SETTINGS.DropRange then
				local under = body:Cast(prey.Root.Position + Vector3.yAxis * 2, -Vector3.yAxis * 12)
				if under then
					shout("Screech")
					dropTo(under.Position, under.Normal)
					if not alive(myLife) then
						break
					end
					route = nil
					progressed()
					continue
				end
			end
		elseif spring and canPounce and not fleeing and canReach(prey) then
			-- Close enough, in sight, ready, a spring could land, and they're not running flat out: it springs.
			local result = pounce(prey, myLife, speed)
			if not alive(myLife) then
				break
			end
			sprang(result)
			continue
		end

		-- It sounds hungry: close by, it snarls or hisses every so often as it comes. Not as it springs, whose screech
		-- would drown it.
		if clock >= snarlAt then
			snarlAt = clock + between(SETTINGS.SnarlGap)
			if distance <= SETTINGS.SnarlRange then
				shout(if QuickFunctions.Chance(0.6) then "Snarl" else "Hiss")
			end
		end

		if target then
			local result = body:Crawl(target, speed, dt)
			if result == "Lost" then
				status.Lost += 1
				status.LostAt = body.Point
				if body.Up.Y > 0.7 then
					-- No more floor this way: the edge of a pit, or a hole where a tile has dropped, too wide to stride
					-- over. It thinks again. On its way along the floor, it either bounds across (BoundChance) or picks
					-- a way round by the walls and ceiling. On its way to a wall, it bounds across, or failing that hops
					-- onto the best footing near it, toward where it's going.
					local leg = legs[legAt]
					local floorWay = if leg then leg.Surface == "Floor" else finish == "Floor"
					if first and floorWay and not QuickFunctions.Chance(SETTINGS.BoundChance) then
						pickRoute(prey, true)
					elseif bound(target) or regain(target) then
						if not alive(myLife) then
							break
						end
						progressed()
					elseif first and floorWay then
						pickRoute(prey, true)
					end
				elseif seen and distance <= SETTINGS.DropRange and clock >= pounceReadyAt and not fleeing and canPounce then
					-- Ran out of wall or ceiling with its prey in reach, and they're not running flat out: it drops at them.
					local sprung = pounce(prey, myLife, speed)
					if not alive(myLife) then
						break
					end
					sprang(sprung)
					route = nil
				else
					-- Ran out of wall or ceiling: down onto the floor below, or if there's none to stand on there,
					-- like a pit, onto the nearest floor that's safe.
					local below = body:Cast(body.Point + body.Up * 2 * scale, -Vector3.yAxis * 60)
					local level = axis().Position.Y - 7.31
					local spot, normal
					if below and below.Normal.Y > 0.7 and math.abs(below.Position.Y - level) < 4 then
						spot, normal = below.Position, below.Normal
					else
						spot, normal = floorAt(here)
					end
					if spot and normal then
						dropTo(spot, normal)
						if not alive(myLife) then
							break
						end
						route = nil
						progressed()
					end
				end
			end
		end
	end
	for _, connection in connections do
		connection:Disconnect()
	end
end

---------------------------------------------------------------------------------------------------
-- Waking and sleeping
---------------------------------------------------------------------------------------------------

local function wake()
	if model or not template then
		return
	end
	life += 1
	local myLife = life
	task.spawn(function()
		task.wait(between(SETTINGS.WakeDelay))
		if life ~= myLife then
			return
		end
		local creature = (template :: Model):Clone()
		creature.Name = "Creature"
		-- The importer's saved poses: hundreds of values nothing uses, which every client would otherwise be sent.
		local poses = creature:FindFirstChild("InitialPoses")
		if poses then
			poses:Destroy()
		end
		creature:ScaleTo((template :: Model):GetScale() * SETTINGS.Scale)
		local root = creature:FindFirstChild("RootPart") :: BasePart
		model = creature
		body = Body.new(creature, root, SETTINGS.Scale)
		-- How high its root stands off the surface it's on: 0.36 studs at the model's own size, measured standing.
		body.RootHeight = 0.36 * SETTINGS.Scale
		creature:SetAttribute("RootHeight", body.RootHeight)
		creature:SetAttribute("Scale", SETTINGS.Scale)
		creature:SetAttribute("Mode", "Hunt")
		body:SetSurfaces(gatherSurfaces())
		-- At the back of the start room, facing the door the team just went through.
		local spot, normal = floorAt(-45)
		body:Place(spot or onAxis(-45, 0, -7.3), normal or Vector3.yAxis, forward())
		-- Every client gets all of it at once, wherever it is, and can tell when it has (client/Run/Creature).
		creature.ModelStreamingMode = Enum.ModelStreamingMode.Persistent
		creature:SetAttribute("Descendants", #creature:GetDescendants())
		creature.Parent = workspace
		body:TakeOwnership()
		shout("Roar")
		hunt(myLife)
	end)
end

-- Studio only: a test can make it harmless, so it hunts and pounces but never catches, move it by hand, solve the
-- room the team is in, or read what it's doing.
local function addTestHook()
	if not RunService:IsStudio() then
		return
	end
	local hook = Instance.new("BindableFunction")
	hook.Name = "CreatureTest"
	hook.OnInvoke = function(command: string, value: any)
		if command == "Harmless" then
			harmless = value == true
			return harmless
		elseif command == "Pause" then
			-- Its mind stops, so a test can move it with the commands below.
			paused = value == true
			return paused
		elseif command == "Place" and body then
			local spot, normal = surfaceAt(value.Along, value.Surface or "Floor", value.Sideways)
			if spot and normal then
				body:Place(spot, normal, if value.Back then -forward() else forward())
			end
			return spot ~= nil
		elseif command == "Crawl" and body then
			local spot = surfaceAt(value.Along, value.Surface or "Floor", value.Sideways)
			if spot then
				task.spawn(function()
					local giveUp = os.clock() + 20
					while body and os.clock() < giveUp do
						local dt = RunService.Heartbeat:Wait()
						if body:Crawl(spot, value.Speed or 12, dt) ~= "Moving" then
							break
						end
					end
				end)
			end
			return spot ~= nil
		elseif command == "Leap" and body then
			local spot, normal = surfaceAt(value.Along, value.Surface or "Floor", value.Sideways)
			if spot and normal then
				task.spawn(function()
					model:SetAttribute("Coil", true)
					task.wait(between(SETTINGS.Tell))
					model:SetAttribute("Coil", false)
					body:Leap(spot, normal, forward(), value.Time or SETTINGS.LeapTime.Min, (value.Height or 2) * body.Scale)
				end)
			end
			return spot ~= nil
		elseif command == "Swing" and body then
			-- Walks it round onto another surface, as it does in a corridor.
			local spot, normal
			if (value.Surface or "Floor") == "Floor" then
				spot, normal = floorAt(value.Along, 0)
			else
				spot, normal = surfaceAt(value.Along, value.Surface)
			end
			if spot and normal then
				task.spawn(function()
					body:Swing(spot, normal, forward(), value.Time or SETTINGS.SwingTime)
				end)
			end
			return spot ~= nil
		elseif command == "Route" then
			-- Makes it take one way through rooms, one of WAY_NAMES ("Direct", "Spiral" ...), whenever that way can
			-- work from where it is. Nil lets it choose again.
			forcedRoute = value
			rethink = true
			return forcedRoute
		elseif command == "Solve" then
			-- Solves the room the team has reached, as if they'd done its puzzle.
			for _, door in EndlessCorridor.Doors() do
				local reached = door.Model:GetAttribute("State") ~= "Closed"
				if door.Kind == "RoomEntrance" and door.Room and not door.Room.Solved and reached then
					door.Room:Solve()
					return true
				end
			end
			return false
		elseif command == "Status" and body then
			local prey = nearest()
			return {
				Mode = model and model:GetAttribute("Mode"),
				Along = along(body.Point),
				Point = body.Point,
				Up = body.Up,
				Surface = status.Surface,
				Phase = status.Phase,
				Lost = status.Lost,
				Rescues = status.Rescues,
				Leaps = status.Leaps,
				Ejected = status.Ejected,
				Charging = status.Charging,
				Doomed = doomed and (function()
					local count = 0
					for _ in doomed.Marked do
						count += 1
					end
					return count
				end)(),
				FlatOut = status.FlatOut,
				Route = status.Route,
				Leg = status.Leg,
				Thought = status.Thought,
				Speed = body.Speed,
				LostAt = status.LostAt,
				Watched = status.Watched,
				Swings = body.Swings,
				PreyAlong = prey and prey.Along,
				Distance = prey and (prey.Root.Position - body.Point).Magnitude,
			}
		end
		return nil
	end
	hook.Parent = ServerStorage
end

function Creature.Reset()
	life += 1
	summoned, doomed = nil, nil
	if model then
		model:Destroy()
	end
	model, body = nil, nil
end

function Creature.Start()
	template = ServerStorage:FindFirstChild("Creature") :: Model?
	if not template then
		warn("[Creature] ServerStorage.Creature is missing, so there's no monster.")
		return
	end
	EndlessCorridor.DoorShut:Connect(function(door)
		if door.Index == 1 then
			wake()
		end
	end)
	EndlessCorridor.RunStarted:Connect(Creature.Reset)
	EndlessCorridor.RoomSolved:Connect(function(door)
		if not (model and body) then
			return
		end
		if along(body.Point) > doorAlong(door) then
			-- It's already in the room with them, so that door stays shut. They leave by the exit, with it after them.
			door.StayShut = true
		else
			summoned = door
		end
	end)
	-- A solved room's exit stays open until it has come through, so the chase carries on.
	EndlessCorridor.HoldOpen = function(door: any): boolean
		if not (model and body) then
			return false
		end
		return along(body.Point) < doorAlong(door) + 4 * body.Scale
	end
	addTestHook()
end

return Creature
