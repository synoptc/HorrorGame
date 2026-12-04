--[=[
	Body
	Job: How the creature moves, kept apart from what it decides (Creature/init). The server moves an invisible frame,
	the model's RootPart, held exactly where it's told by a rigid AlignPosition and AlignOrientation, and every client
	draws and animates the creature on it (client/Run/Creature). Nothing about the model is solid.
	It crawls over any surface it's given, floor, wall or ceiling, turning on the spot first if it faces well away, and
	swings onto a wall or ceiling it meets. It leaps in an arc from any surface to any other, which is how it crosses a
	corridor from wall to wall, bounds across rooms and pounces. Every distance here grows with the model's scale.
	Public: Body.new(model, root, scale), then body:SetSurfaces(parts), body:Cast(from, direction), body:Frame(),
	body:Place(point, up, front), body:Crawl(target, speed, dt) returns "Moving", "Arrived" or "Lost",
	body:Face(target, dt) turns on the spot,
	body:Swing(point, up, front, seconds) walks it round onto another surface, turning about the middle of its body,
	body:Leap(point, up, front, seconds, height, windup?, landSpeed?) lands already moving at landSpeed, body:Visible(from),
	body:Clear(point, up) whether there's room for it to stand there, body:TakeOwnership().
	Fields: Point (on the surface under it), Up (that surface's normal), Front, Speed, Scale. Body.Stride is the widest
	gap it walks straight over, at scale 1.
]=]

local RunService = game:GetService("RunService")

local Body = {}
Body.__index = Body

-- At scale 1. Distances in studs, speeds in studs a second.
local FEEL_HEIGHT, FEEL_AHEAD = 2, 4.5 -- It feels this far ahead, this high up, for a wall or ceiling to climb onto.
local EDGE_TIME = 0.32 -- Seconds to turn onto a wall or ceiling it meets.
local ARRIVE = 1.5
local TURN_SPEED = 6.5 -- Radians a second, at most.
local TURN_EASE = 9 -- It turns this many times the angle it's off by, each second, so it eases into a new heading.
-- From a standstill, facing further off than this, it turns on the spot before it moves. Moving, it slows into the
-- turn instead, down to TURN_SLOW of its speed for a turn right round, and never stops dead.
local TURN_FIRST, TURN_SLOW = 1.3, 0.3
-- Studs a second, each second: it gathers speed and sheds it with some weight, and sheds it faster than it gathers it.
local SPEED_UP, SLOW_DOWN = 40, 90
local BODY_HEIGHT, BODY_ROOM = 5, 2.4 -- Its body is about this far off the surface it stands on, and needs this much room.
-- The middle of its body is this far off its feet. In a leap it's what flies the arc, and turning onto another surface
-- it's what stays put, so its body turns where it is while its feet go round.
local LEAP_MIDDLE = 4.5
local UNDER = 2.5 -- How far below its feet it looks for the surface it's on.
local FLAT = 0.998 -- Off the floor, a surface has to face this nearly the same way as the one it's on.
-- It's big: it strides straight over a gap up to this wide, at scale 1 (7.6 studs at 1.35). That covers the gaps
-- between Crumble Path's tiles, 4.55 studs, or 6.4 from corner to corner, but not a hole where a tile has dropped.
Body.Stride = 5.6
-- With nothing under it, how far along it looks for the surface carrying on.
local GAP_STEPS = { 1.2, 2.4, 3.6, 4.8, Body.Stride, -1.2 }
-- And how far to each side, for a gap it's walking along: surface on both sides within this, and it straddles it.
local STRADDLE_STEPS = { 1.2, 2.4, Body.Stride / 2 }

export type Body = typeof(setmetatable(
	{} :: {
		Model: Model,
		Root: BasePart,
		Scale: number,
		Point: Vector3,
		Up: Vector3,
		Front: Vector3,
		Speed: number,
		Swings: number, -- How many times it has swung onto a new surface, for tests.
		RootHeight: number,
		Params: RaycastParams,
		Slabs: RaycastParams,
		Solid: OverlapParams,
		_hold: AlignPosition,
		_turn: AlignOrientation,
	},
	Body
))

local function onPlane(vector: Vector3, normal: Vector3): Vector3
	return vector - normal * vector:Dot(normal)
end

function Body.new(model: Model, root: BasePart, scale: number): Body
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	-- A part that isn't solid right now, like a dropped tile, can't be stood on.
	params.RespectCanCollide = true
	local slabs = RaycastParams.new()
	slabs.FilterType = Enum.RaycastFilterType.Include
	slabs.RespectCanCollide = true
	local self = setmetatable({
		Model = model,
		Root = root,
		Scale = scale,
		Point = root.Position,
		Up = Vector3.yAxis,
		Front = -Vector3.zAxis,
		Speed = 0,
		Swings = 0,
		RootHeight = 0.33 * scale,
		Params = params,
		Slabs = slabs,
		Solid = OverlapParams.new(),
	}, Body) :: any
	self.Solid.FilterType = Enum.RaycastFilterType.Exclude
	self.Solid.RespectCanCollide = true
	self.Solid.MaxParts = 1

	-- Nothing about it is solid: players, doors and walls pass through it, and it never pushes against what it holds.
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			part.Anchored = false
			part.CanCollide, part.CanTouch, part.CanQuery = false, false, false
			part.Massless = part ~= root
		end
	end

	-- Held exactly where it's told, on walls and ceilings too.
	local center = Instance.new("Attachment")
	center.Name = "CreatureCenter"
	center.Parent = root
	local turn = Instance.new("AlignOrientation")
	turn.Name = "CreatureTurn"
	turn.Mode = Enum.OrientationAlignmentMode.OneAttachment
	turn.Attachment0 = center
	turn.RigidityEnabled = true
	turn.Parent = root
	local hold = Instance.new("AlignPosition")
	hold.Name = "CreatureHold"
	hold.Mode = Enum.PositionAlignmentMode.OneAttachment
	hold.Attachment0 = center
	hold.RigidityEnabled = true
	hold.Parent = root
	self._hold, self._turn = hold, turn
	return self
end

-- The parts it can stand on. Anything else, it passes through. `slabs` are the ones among them it can climb: flat
-- plates like a wall or a ceiling. A big mesh, like a machine or a curved trim, can be solid well beyond what's seen
-- of it, and standing on that looks like standing on air.
function Body:SetSurfaces(parts: { Instance }, slabs: { Instance })
	self.Params.FilterDescendantsInstances = parts
	self.Slabs.FilterDescendantsInstances = slabs
end

function Body:CastSlab(from: Vector3, direction: Vector3): RaycastResult?
	return workspace:Raycast(from, direction, self.Slabs)
end

function Body:Cast(from: Vector3, direction: Vector3): RaycastResult?
	return workspace:Raycast(from, direction, self.Params)
end

-- Whether a straight line from a spot to the creature is clear of every surface.
function Body:Visible(from: Vector3): boolean
	local body = self.Point + self.Up * (self.RootHeight + self.Scale)
	return self:Cast(from, body - from) == nil
end

-- Whether there's room for its body above a spot on a surface: nothing solid where it would stand, like a machine or a
-- stack of crates. Its legs straddle anything lower. `ignore` is what doesn't count: players, and the creature itself.
function Body:Clear(point: Vector3, up: Vector3, ignore: { Instance }): boolean
	self.Solid.FilterDescendantsInstances = ignore
	local middle = point + up * BODY_HEIGHT * self.Scale
	return #workspace:GetPartBoundsInRadius(middle, BODY_ROOM * self.Scale, self.Solid) == 0
end

function Body:Frame(): CFrame
	return CFrame.fromMatrix(self.Point + self.Up * self.RootHeight, self.Front:Cross(self.Up), self.Up, -self.Front)
end

function Body:_holdAt(where: CFrame)
	self._hold.Position = where.Position
	self._turn.CFrame = where.Rotation
end

-- Straight there: on `point` of a surface whose normal is `up`, facing `front` along it. Every client draws a move
-- this far as a jump.
function Body:Place(point: Vector3, up: Vector3, front: Vector3)
	self.Point, self.Up = point, up.Unit
	local flat = onPlane(front, self.Up)
	self.Front = if flat.Magnitude > 0.05 then flat.Unit else onPlane(-Vector3.zAxis, self.Up).Unit
	self.Speed = 0
	self:_holdAt(self:Frame())
	self.Root.CFrame = self:Frame()
end

-- Turns from one frame on one surface to another frame on another, about the middle of its body: the middle goes
-- straight from where it was to where it'll be, and its feet swing round it. Its claws walk round on every client.
function Body:_turnOnto(from: CFrame, fromUp: Vector3, to: CFrame, toUp: Vector3, seconds: number)
	local off = LEAP_MIDDLE * self.Scale
	local start, finish = from.Position + fromUp * off, to.Position + toUp * off
	local spent = 0
	while spent < seconds and self.Model.Parent do
		spent += RunService.Heartbeat:Wait()
		local t = math.min(spent / seconds, 1)
		local eased = t * t * (3 - 2 * t)
		local turn = from.Rotation:Lerp(to.Rotation, eased)
		self:_holdAt(CFrame.new(start:Lerp(finish, t) - turn.UpVector * off) * turn)
	end
	self:_holdAt(to)
end

-- Walks round onto `point` of another surface, whose normal is `up`, facing `front` along it, over `seconds`. Used to
-- go from the floor of a corridor to a wall or the ceiling without stopping: its body turns where it is.
function Body:Swing(point: Vector3, up: Vector3, front: Vector3, seconds: number)
	local from, fromUp = self:Frame(), self.Up
	self.Point, self.Up = point, up.Unit
	local flat = onPlane(front, self.Up)
	self.Front = if flat.Magnitude > 0.05 then flat.Unit else self.Front
	self.Swings += 1
	self:_turnOnto(from, fromUp, self:Frame(), self.Up, seconds)
end

-- Stays where it is and turns on the spot to face a point. Right on top of the point, it stays as it is.
function Body:Face(target: Vector3, dt: number)
	self.Speed = 0
	local toward = onPlane(target - self.Point, self.Up)
	if toward.Magnitude > 2 * self.Scale then
		local want = toward.Unit
		local off = math.atan2(self.Up:Dot(self.Front:Cross(want)), self.Front:Dot(want))
		local step = math.clamp(off * math.min(TURN_EASE * dt, 1), -TURN_SPEED * dt, TURN_SPEED * dt)
		self.Front = CFrame.fromAxisAngle(self.Up, step):VectorToWorldSpace(self.Front)
	end
	self:_holdAt(self:Frame())
end

-- One frame of crawling toward `target` at up to `wanted` studs a second, over whatever surfaces are in the way. It
-- eases into a new heading and slows into a sharp turn (from a standstill it turns first), gathers and sheds speed
-- with some weight, and swings onto a wall or ceiling it meets, which takes a moment. "Lost" means it ran out of
-- surface, like the edge of a pit: it stops, and the caller chooses again.
function Body:Crawl(target: Vector3, wanted: number, dt: number): string
	local scale = self.Scale
	local toTarget = target - self.Point
	if toTarget.Magnitude < ARRIVE * scale then
		self.Speed = 0
		return "Arrived"
	end

	local toward = onPlane(toTarget, self.Up)
	local off = 0
	if toward.Magnitude > 0.05 then
		local want = toward.Unit
		off = math.atan2(self.Up:Dot(self.Front:Cross(want)), self.Front:Dot(want))
		local step = math.clamp(off * math.min(TURN_EASE * dt, 1), -TURN_SPEED * dt, TURN_SPEED * dt)
		self.Front = CFrame.fromAxisAngle(self.Up, step):VectorToWorldSpace(self.Front)
	end
	local turning = math.abs(off)
	if turning > TURN_FIRST and self.Speed < 4 * scale then
		wanted = 0
	else
		-- The sharper the turn, the slower it takes it: full speed dead ahead, TURN_SLOW of it at 90 degrees and past.
		local facing = math.cos(math.min(turning, math.pi / 2))
		wanted *= TURN_SLOW + (1 - TURN_SLOW) * facing
	end
	wanted = math.min(wanted, toTarget.Magnitude * 3)
	self.Speed += math.clamp(wanted - self.Speed, -SLOW_DOWN * dt, SPEED_UP * dt)

	if self.Speed > 0.01 then
		local distance = math.min(self.Speed * dt, toTarget.Magnitude)
		local ahead = self:CastSlab(self.Point + self.Up * FEEL_HEIGHT * scale, self.Front * (FEEL_AHEAD * scale + distance))
		-- A wall or ceiling ahead, if it stands as high as its body. Anything lower it just walks over. It turns onto
		-- the wall where the middle of its body already is, so its body turns where it is and it's never crammed into
		-- the corner.
		local wall = nil
		if ahead and ahead.Normal:Dot(self.Up) < 0.7 and ahead.Distance < toTarget.Magnitude then
			local rise = (LEAP_MIDDLE - FEEL_HEIGHT) * scale
			wall = self:CastSlab(ahead.Position + ahead.Normal * scale + self.Up * rise, -ahead.Normal * 2 * scale)
			if wall and wall.Normal:Dot(ahead.Normal) < 0.9 then
				wall = nil
			end
		end
		if wall then
			local from, fromUp = self:Frame(), self.Up
			local newFront = onPlane(self.Up, wall.Normal)
			self.Swings += 1
			self.Point, self.Up = wall.Position, wall.Normal
			self.Front = if newFront.Magnitude > 0.05 then newFront.Unit else self.Front
			self:_turnOnto(from, fromUp, self:Frame(), self.Up, EDGE_TIME)
			return "Moving"
		else
			self.Point += self.Front * distance
		end
	end

	-- What's under it now. On the floor that's anything big; on a wall or ceiling, only a flat plate.
	local onFloor = self.Up.Y > 0.7
	local function below(point: Vector3): RaycastResult?
		local from, reach = point + self.Up * scale, -self.Up * UNDER * scale
		return if onFloor then self:Cast(from, reach) else self:CastSlab(from, reach)
	end
	local under = below(self.Point)
	-- Walls and ceilings are flat. Anything under it there that faces another way, like a sloped trim or the edge of
	-- a lowered panel, isn't one, and it doesn't creep round onto it.
	if under and not onFloor and under.Normal:Dot(self.Up) < FLAT then
		under = nil
	end
	if not under then
		-- Nothing right under it. If the surface carries on a little further, it's only a gap, like the sill of a
		-- doorway, the join between two pieces of wall or the gap between two tiles, and it strides straight over.
		local function solid(point: Vector3): boolean
			local beyond = below(point)
			return beyond ~= nil and beyond.Normal:Dot(self.Up) > (if onFloor then 0.9 else FLAT)
		end
		for _, step in GAP_STEPS do
			if solid(self.Point + self.Front * step * scale) then
				self:_holdAt(self:Frame())
				return "Moving"
			end
		end
		-- Or it's going along a narrow gap, like the one between two columns of tiles, with surface close on both
		-- sides: it straddles it.
		local right = self.Front:Cross(self.Up)
		local function beside(side: number): boolean
			for _, step in STRADDLE_STEPS do
				if solid(self.Point + right * side * step * scale) then
					return true
				end
			end
			return false
		end
		if beside(1) and beside(-1) then
			self:_holdAt(self:Frame())
			return "Moving"
		end
		self.Speed = 0
		self:_holdAt(self:Frame())
		return "Lost"
	end
	self.Point = under.Position
	-- It leans with a slope, but not onto the bevelled edge of a trim.
	local lean = under.Normal:Dot(self.Up)
	if lean < 0.9999 and lean > 0.8 then
		self.Up = under.Normal
		local flat = onPlane(self.Front, self.Up)
		self.Front = if flat.Magnitude > 0.05 then flat.Unit else self.Front
	end
	self:_holdAt(self:Frame())
	return "Moving"
end

-- An arc through the air onto `point` of another surface, over `seconds`, peaking `height` studs off the straight line.
-- It's the middle of its body that flies the arc, from where it stood to where it'll stand, and it turns about that.
-- So between two facing walls its feet swing round its body, rather than its body swinging up through the ceiling.
-- With a `windup`, it first crouches that many seconds where it is: LeapAt says when it'll go, so clients can show it
-- gathering itself. With a `landSpeed`, it lands already moving at that speed, so it runs on from a leap. While it's in the air the model's Airborne attribute is on and LeapTime says for how long, so
-- clients can move its legs through the jump.
function Body:Leap(
	point: Vector3,
	up: Vector3,
	front: Vector3,
	seconds: number,
	height: number,
	windup: number?,
	landSpeed: number?
)
	self.Model:SetAttribute("LeapTime", seconds)
	if windup and windup > 0 then
		self.Speed = 0
		self.Model:SetAttribute("LeapAt", workspace:GetServerTimeNow() + windup)
		local stopAt = os.clock() + windup
		while os.clock() < stopAt and self.Model.Parent do
			RunService.Heartbeat:Wait()
		end
	end
	local from = self:Frame()
	local fromUp = self.Up
	self.Point, self.Up = point, up.Unit
	local flat = onPlane(front, self.Up)
	self.Front = if flat.Magnitude > 0.05 then flat.Unit else self.Front
	local to = self:Frame()
	local off = LEAP_MIDDLE * self.Scale
	local start, finish = from.Position + fromUp * off, to.Position + self.Up * off
	-- The arc bows out along the surfaces' normals, or upwards between opposite walls.
	local bow = fromUp + self.Up
	bow = if bow.Magnitude > 0.3 then bow.Unit else Vector3.yAxis
	local middle = (start + finish) / 2 + bow * height
	self.Model:SetAttribute("Airborne", true)
	local spent = 0
	while spent < seconds and self.Model.Parent do
		spent += RunService.Heartbeat:Wait()
		local t = math.min(spent / seconds, 1)
		local a = start:Lerp(middle, t)
		local b = middle:Lerp(finish, t)
		local turn = from.Rotation:Lerp(to.Rotation, t * t * (3 - 2 * t))
		self:_holdAt(CFrame.new(a:Lerp(b, t) - turn.UpVector * off) * turn)
	end
	self.Model:SetAttribute("Airborne", false)
	self.Speed = landSpeed or 0
	self:_holdAt(to)
end

-- The server moves it, so it must own its physics. Roblox hands ownership to a nearby player when joints change, so
-- this takes it back. Call it now and then.
function Body:TakeOwnership()
	if self.Root:GetNetworkOwnershipAuto() or self.Root:GetNetworkOwner() ~= nil then
		pcall(self.Root.SetNetworkOwner, self.Root, nil)
	end
end

return Body
