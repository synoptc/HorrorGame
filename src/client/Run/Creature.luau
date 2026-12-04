--[=[
	Creature
	Job: Draws and animates the creature, a six-legged thing with a face of tentacles, on this client, with no animation
	files. The server only moves an invisible frame over the floors, walls and ceilings and through the air
	(server/ServerModules/Creature), and says what it's doing in the model's attributes.
	- Each client draws its own copy and moves its bones just before the frame is drawn. The server's model is hidden.
	  The copy follows the server's frame on a spring, so uneven updates never show.
	- Six legs walk in two alternating tripods. Each claw stays planted until the body has moved on, then steps in an
	  arc to a spot ahead, which can be on the next wall or the ceiling. Three-bone IK bends each leg, knee high and a
	  little out to the side, claw pointing into the surface. A knee never folds backwards: if a wall's in its way it
	  turns only a little, and a leg too cramped to fold keeps its foot straight.
	- It stands on what's really there. A claw's spot is found on the big surfaces the server crawls over, then moved
	  onto anything smaller in the way that's low enough to stand on: a pipe, a trim, a ledge. A shut door is solid to
	  its legs, so it stands against a door it's ramming. No claw is ever drawn through a wall.
	- The body leans toward where its feet are, into its speed and its turns, sways with its stride, bobs and breathes.
	- The head and eyes follow the nearest player, with small quick twitches and a slow tilt.
	- Every tentacle is simulated: it trails behind as the body moves, hangs with gravity, and writhes. The ones on its
	  face open out and reach forward when it's about to spring, feeding, or close to someone.
	- All six claws stay down unless it's stepping or in the air. Ramming a door (Banging), it draws back and throws
	  its whole body at it on each BangAt. On its prey (Mode is Feed) it's low over them, jerking.
	- It jumps like a spider. First it sinks right down and back, legs bent, trembling (Coil). As it goes (Airborne)
	  its back and middle claws stay on the ground until those legs are straight, pushing it off, while the front
	  pair is thrown forward at its prey. In the air the legs behind tuck up under it. Coming in, each claw reaches
	  for the surface and takes hold of it, and its body sinks onto its legs as it lands.
	- Sound: skittering that follows its speed, a low breath you hear when it's near, its shouts (Shout and ShoutAt), a
	  thud as it lands, and your heartbeat, louder and faster the closer it is. Close by, its weight shakes your view.
	- Creature.Scare() is the jump scare on the caught player's screen (GameSettings.Creature.KillScene). "Grab": it
	  lunges right into your face, its face opening out at you and its front claws coming round both sides of your
	  view, and worries at you while you're dragged down (UI/Caught moves the view and tells it where with
	  Creature.SetScareView). "Lunge": the earlier one, which stops short of you, its front claws swiping.
	Every distance grows with the model's Scale attribute. A new creature appears each run, as Workspace.Creature.
	Public: Creature.Init(), Creature.Scare()
]=]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")

local SharedModules = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("SharedModules")
local GameSettings = require(SharedModules:WaitForChild("GameSettings"))
local QuickFunctions = require(SharedModules:WaitForChild("QuickFunctions"))
local Sounds = require(SharedModules:WaitForChild("Sounds"))
local FirstPerson = require(script.Parent:WaitForChild("FirstPerson"))

local SURFACE_SIZE = GameSettings.Creature.SurfaceSize
local DOOR_TAG = GameSettings.EndlessCorridor.DoorTag

local Creature = {}

-- The rig. Bones are found by the start of their name, since the importer adds numbers. A new rig only needs these
-- changed. Every other chain of bones off the pelvis, spine or head is treated as a tentacle.
local RIG = {
	Root = "RootPart",
	Pelvis = "bip_pelvis",
	Spine = "bip_spine_0",
	Neck = "bip_neck",
	Head = "bip_head",
	Eyes = { "bip_eye_l", "bip_eye_r" },
	NotTentacles = { "eyelid", "eye" },
	-- Pair 1 is the front. Legs in the same group step together: two tripods, which take turns.
	Legs = {
		{ Side = -1, Pair = 1, Group = 1, Bones = { "bip_upperarm_l", "bip_lowerarm_l", "bip_hand_l", "bip_middle_0_l" } },
		{ Side = 1, Pair = 1, Group = 2, Bones = { "bip_upperarm_r", "bip_lowerarm_r", "bip_hand_r", "bip_middle_0_r" } },
		{ Side = -1, Pair = 2, Group = 2, Bones = { "CATRigLLegA_1", "CATRigLLegA_2", "CATRigLLegA_3", "CATRigLLegA_4" } },
		{ Side = 1, Pair = 2, Group = 1, Bones = { "CATRigRLegA_1", "CATRigRLegA_2", "CATRigRLegA_3", "CATRigRLegA_4" } },
		{ Side = -1, Pair = 3, Group = 1, Bones = { "bip_hip_l", "bip_knee_l", "bip_foot_l", "bip_toe_l" } },
		{ Side = 1, Pair = 3, Group = 2, Bones = { "bip_hip_r", "bip_knee_r", "bip_foot_r", "bip_toe_r" } },
	},
}

-- Tuning. Distances are in studs, angles in radians, times in seconds, speeds in studs a second.
local FOLLOW = 20 -- How closely the drawn body follows the server's. Higher follows closer.
local TURN_FOLLOW = 14
local SNAP_DISTANCE = 12 -- A jump this far, like being put past a shut door, is drawn as a jump.

local MOVING = 0.4 -- Slower than this counts as still.
local STRIDE_MIN, STRIDE_PER_SPEED, STRIDE_MAX = 1, 0.2, 3.2 -- How far a claw falls behind its spot before it steps.
local REACH_AHEAD = 0.75 -- A step lands this share of the stride ahead of the claw's spot.
local LEAD_MAX = 2.6
local LOCK_AT = 0.55 -- Partway through a step its landing spot stops following the body, so the claw lands still.
local TARGET_FOLLOW = 18 -- Until then, how quickly the landing spot follows.
local STEP_TIME_SLOW, STEP_TIME_FAST, FAST = 0.3, 0.17, 11 -- Time in the air, slow and at speed FAST.
-- Faster than CYCLE_SPEED, the two tripods step in turn on a clock: one swings, then the other, so no more than three
-- claws are ever up. A swing takes SWING_SHARE of the clock's period, which is as long as it can be (up to PERIOD_MAX)
-- while every claw stays in reach for as long as it's down, and never shorter than PERIOD_MIN. Slower, each claw steps on
-- its own once it has fallen behind, which suits turning on the spot and settling.
local CYCLE_SPEED = 2.5
local SWING_SHARE, PERIOD_MIN, PERIOD_MAX = 0.4, 0.13, 0.7
local SWEEP_WANT = 4 -- At speed, a claw sweeps back about this far while it's down, if its leg can reach that far.
local REACH_SHARE = 0.75 -- Of each leg's reach ahead and behind, the share a step plans to use.
local SLOPE_STAND = 0.65 -- A surface this close to level with the body is stood on as if it were flat.
local LIFT_MIN, LIFT_PER_SPEED, LIFT_MAX = 0.9, 0.06, 1.5
-- The model rests its claws at full stretch, which leaves a front leg no room to reach ahead and a back leg no room to
-- trail. Each claw's spot is pulled this share of the way in toward its hip, and each leg works out how far ahead and
-- behind it can then reach, which sets its own stride.
local STANCE_IN = 0.8
local SETTLE, SETTLE_TIME, SETTLE_LIFT = 0.45, 0.3, 0.6 -- Still, a claw this far off its spot steps back.
local MIN_STANCE = 0.12 -- A claw stays down this long before it steps again, unless it's out of reach.
local REACH_USE = 0.86 -- Claws land within this share of a leg's length, so its knee always stays bent.
local REACH_STEP = 0.96 -- A leg stretched past this share of its length steps, whatever the other legs are doing.
local BEND_RATE = 12 -- How quickly a knee turns to a new way of bending.
-- A knee bends up off the surface its body's on, and this much out to its own side, like a spider's.
local KNEE_OUT = 0.45
-- A knee that would go through a wall tries bending these far round instead, in radians, nearest first. Never far
-- enough to look folded backwards.
local KNEE_TRIES = { 0.45, -0.45, 0.9, -0.9 }
-- Something smaller than a wall in a claw's way, like a pipe, is stood on if it's no higher than this off the wall.
-- Anything higher is reached past: those are mostly thin things, like hanging wires, with big invisible edges.
local STEP_UP = 1.7
-- Parts with these in their names are never stood on or reached round: thin things whose solid shape is a big box.
local REACH_PAST = { "wire" }

local HUG = 0.72 -- On walls and ceilings the body sits at this share of its standing height.
local LOW_PER_SPEED, LOW_MAX = 0.025, 0.5 -- It crouches a little as it speeds up, up to LOW_MAX lower.
local SPLAY = 0.12 -- Hugging a surface, its claws reach this share further out.
local BOB = 0.14 -- The body rises this much while a tripod's in the air.
local FEET_TILT = 0.55 -- The body leans this share of the way toward the slope its claws are on.
local TILT_MAX = 0.7
-- The body rises this share of how high its claws stand above the surface under it, within RIDE_MIN and RIDE_MAX.
local RIDE, RIDE_MIN, RIDE_MAX = 0.8, -0.5, 3
local LEAN, LEAN_MAX = 0.016, 0.16 -- Per stud a second of change in speed, it tips back, and into turns.
local SWAY = 0.012 -- And is carried this far by it.
local BREATH, BREATH_SPEED = 0.05, 1.3
local BODY_RATE = 7
-- Going through a doorway it tucks its legs in: its stance narrows to DOOR_TUCK, and in the air its claws spread
-- DOOR_AIR as wide. Fully tucked within DOOR_NEAR studs of a door, not at all beyond DOOR_FAR, at scale 1.
local DOOR_TUCK, DOOR_AIR, DOOR_NEAR, DOOR_FAR = 0.72, 0.25, 5, 9
local GAIT_YAW = 0.07 -- At speed its body swings this far, in radians, side to side with its stride.

local LOOK_RANGE = 55
local LOOK_LIMIT = math.rad(140) -- How far the head turns from the body's front. Further than any animal's.
local NECK_SHARE = 0.4 -- The neck turns this share of the way, the head the rest.
local HEAD_RATE = 6
local HEAD_TILT = math.rad(32) -- The slow tilt of the head.
local TWITCH_ANGLE = math.rad(9)
local TWITCH_MIN, TWITCH_EXTRA = 0.6, 1.8 -- The head holds still this long between twitches.
local TWITCH_SPRING = 32 -- How quick each twitch is. It's a spring, so it never snaps.
local EYE_LIMIT = math.rad(35)

-- Sunk low, about to spring: this much lower and this far back, so its legs are bent right up, nose down this far,
-- trembling this much.
local COIL_LOW, COIL_BACK, COIL_PITCH, COIL_SHAKE = 2.3, 0.8, 0.12, 0.05
local COIL_RUNNING = 0.55 -- Coming on at a run, it sinks this share as low.
-- On its prey: this much lower, nose down.
local FEED_LOW, FEED_PITCH = 1.3, 0.3
-- Coming for someone: within this far (at scale 1) its face opens and reaches for them, and at a run it hunches,
-- nose down by up to HUNCH, head first.
local HUNGRY_RANGE, HUNCH = 34, 0.1

local TENTACLE_GRAVITY = 18
local TENTACLE_DAMPING = 0.9 -- Of the speed kept each 60th of a second.
local TENTACLE_HOLD_ROOT, TENTACLE_HOLD_TIP = 22, 4 -- How firmly each joint keeps its shape, at the root and the tip.
local WRITHE, WRITHE_SPEED = math.rad(12), 2.4
-- The face's tentacles open out like a flower by up to this, in radians, and each joint past the first few curls a
-- little more.
local FLARE, FLARE_CURL = 1.05, 0.045
local DETAIL_RANGE = 75 -- Further from the camera than this, tentacles update a third as often.
local HIDE_RANGE = 250 -- Further than this, only the body is placed.

-- Jumping. Each row is one pair of legs, front to back, and where its claws reach from the hip through a jump: just
-- off the ground (Trail), in the air (Tuck), and coming in to land (Land). Each is how far along the way it's flying,
-- out to its own side, and up from its body, then the share of the leg's length it reaches. The front pair is thrown
-- forward at its prey and held there. The others stretch out behind as they push off, tuck up under it, then reach
-- out and down.
local AIR_POSES = {
	{ Trail = { 0.9, 0.3, 0.25, 0.95 }, Tuck = { 0.8, 0.45, 0, 0.85 }, Land = { 0.55, 0.55, -0.7, 0.9 } },
	{ Trail = { -0.6, 0.6, -0.5, 0.97 }, Tuck = { 0.05, 0.8, -0.45, 0.6 }, Land = { 0.15, 0.85, -0.7, 0.85 } },
	{ Trail = { -0.9, 0.3, -0.35, 0.98 }, Tuck = { -0.35, 0.55, -0.6, 0.62 }, Land = { -0.35, 0.7, -0.75, 0.85 } },
}
local AIR_REACH = { 0.75, 0.45, 0.2 } -- In the jump scare, each pair of claws reaches this share of a leg ahead.
local AIR_FOLLOW = 20 -- How quickly the claws move between the poses of a jump.
local AIR_TILT = 0.35 -- Radians, nose up at take-off, nose down at landing.
-- Pushing off: the back and middle claws stay down until the leg's this share of straight, or this many seconds for
-- each pair back from the front.
local PUSH_REACH, PUSH_TIME = 0.97, 0.06
-- Coming in, a claw takes hold of a surface once it's within this far past its reach, at scale 1.
local LAND_REACH = 1.5
-- How far it crouches before a jump the server winds up, how far it sinks on landing, and how quickly it rises again.
local GATHER_LOW, LAND_DIP, LAND_RISE = 1.8, 1.4, 7
local AIR_SPRING = 3 -- In the air, the drawn body follows the server's this many times as closely.
-- Ramming a door: between bangs it's drawn back DRAW_BACK, and each bang throws its body STRIKE forward, over this long.
local STRIKE, STRIKE_TIME, DRAW_BACK = 1.5, 0.22, 0.8
-- Sound.
local SKITTER_SPEED = 26 -- At this speed the skittering is at full volume.
local HEART_RANGE = 70 -- Your heartbeat starts this close to it, in studs, and is loudest right next to it.
local BREATH_RANGE = 75 -- Its own breath is heard from this far.
-- Close by, its weight shakes your view: up to TREMOR within TREMOR_RANGE, more the faster it's moving. Its roars,
-- landings and bangs each add a jolt that dies away.
local TREMOR, TREMOR_RANGE = 0.07, 34
local JOLT_RANGE, JOLT_FADE = 70, 4
-- The jump scare, by GameSettings.Creature.KillScene. Time: seconds it's drawn at the camera. Start, Lunge: it holds
-- Start seconds where it first appears, then lunges at the camera over Lunge seconds. From, To: how far in front of
-- the camera it starts and ends up (Grab: to its head, in studs; Lunge: to its root, at scale 1). Pitch, Raise: its
-- front tips up this far and rises this much as it comes. Open, Reach: how far its face opens out, and reaches at you.
local SCARES = {
	Grab = { Time = 1.45, Start = 0.05, Lunge = 0.13, From = 5.5, To = 1.9, Pitch = 0.2, Raise = 0, Open = 1.1, Reach = 0 },
	Lunge = { Time = 1.1, Start = 0, Lunge = 0.28, From = 9, To = 2.2, Pitch = 0.24, Raise = 0.5, Open = 0, Reach = 0 },
}
local SCARE = SCARES[GameSettings.Creature.KillScene] or SCARES.Grab
local GRAB = SCARE == SCARES.Grab
local SCARE_TIME, SCARE_RATE = SCARE.Time, 7.5
local SCARE_PITCH, SCARE_RAISE = SCARE.Pitch, SCARE.Raise
-- Grabbing: its head sits this far below the middle of your view, and once it's on you it worries at you, jerking in
-- and out by up to WORRY studs.
local GRAB_DROP, WORRY = 0.12, 0.32
-- Grabbing, its head tips back to look this far above your view, so the underside of its face, where its tentacles
-- grow, opens out at you, rather than the top of its head.
local GRAB_GAZE = 2.6

local FRONT, UP = -Vector3.zAxis, Vector3.yAxis

-- Each shout the server sends (the model's Shout attribute), and the sound it makes.
local SHOUTS = {
	Roar = { Sound = "Roar", Speed = 1, Volume = 1.3, Jolt = 0.3 },
	Screech = { Sound = "Scream", Speed = 1.6, Volume = 1, Jolt = 0.15 },
	Hiss = { Sound = "Breathing", Speed = 0.7, Volume = 1.5, Seconds = 1.6 },
	-- Snarling as it comes after you: a short, higher growl.
	Snarl = { Sound = "Roar", Speed = 1.3, Volume = 0.6, Seconds = 1.1 },
	Kill = { Sound = "Roar", Speed = 0.8, Volume = 1.5, Jolt = 0.3 },
}

-- The jump scare: when it started, or nil. And the view it's in front of, while the caught screen moves it.
local scareStart: number? = nil
local scareView: CFrame? = nil
-- Where each creature is drawn this frame, and how fast it's going, for the heartbeat and the shake.
local drawnAt: { [Model]: Vector3 } = {}
local drawnSpeed: { [Model]: number } = {}
-- The jolt its roars, landings and bangs give this player's view, dying away.
local kick = 0

local function jolt(from: Vector3, strength: number)
	local camera = workspace.CurrentCamera
	if camera then
		local near = math.clamp(1 - (camera.CFrame.Position - from).Magnitude / JOLT_RANGE, 0, 1)
		kick = math.max(kick, strength * near * near)
	end
end

-- A sound from a part, which tidies itself away. Heard further off than a room's sounds.
local function playFrom(part: BasePart, name: string, speed: number, volume: number, seconds: number?)
	local info = Sounds[name]
	if not info then
		return
	end
	local sound = Instance.new("Sound")
	sound.Name = name
	sound.SoundId = info.Id
	sound.Volume = info.Volume * volume
	sound.PlaybackSpeed = speed
	sound.RollOffMinDistance = 12
	sound.RollOffMaxDistance = 220
	sound.Parent = part
	sound:Play()
	sound.Ended:Once(function()
		sound:Destroy()
	end)
	task.delay(seconds or 10, function()
		if sound.Parent then
			sound:Destroy()
		end
	end)
end

-- A sound with no place, as loud wherever you are. Cut off after `seconds`, if given.
local function playFlat(name: string, speed: number, volume: number, seconds: number?)
	local info = Sounds[name]
	if not info then
		return
	end
	local sound = Instance.new("Sound")
	sound.Name = name
	sound.SoundId = info.Id
	sound.Volume = info.Volume * volume
	sound.PlaybackSpeed = speed
	sound.Parent = SoundService
	sound:Play()
	sound.Ended:Once(function()
		sound:Destroy()
	end)
	task.delay(seconds or 10, function()
		if sound.Parent then
			sound:Destroy()
		end
	end)
end

-- A little different each time.
local function vary(amount: number): number
	return 1 - amount + 2 * amount * QuickFunctions.RandomFloat()
end

type Leg = {
	Side: number,
	Pair: number,
	Group: number,
	Bones: { Bone },
	L1: number,
	L2: number,
	Reach: number,
	Shortest: number,
	Aim1: CFrame, -- Each bone's rest aim in its own frame: Y to the next joint, Z across the plane the leg bends in.
	Aim2: CFrame,
	Aim3: CFrame,
	Spot: Vector3, -- The claw at rest, relative to the root, flat on the surface.
	Ahead: number, -- How far ahead of its spot the claw can land, and how far behind it can trail, standing.
	Trail: number,
	Rise: number, -- The ankle sits this far above the claw,
	Inward: number, -- and this far in toward the hip.
	Sole: number, -- The claw joint sits this far off the surface.
	Point: Vector3, -- The claw joint now.
	Normal: Vector3, -- The surface it's on.
	Stepping: boolean,
	From: Vector3,
	FromNormal: Vector3,
	To: Vector3,
	ToNormal: Vector3,
	T: number,
	Duration: number,
	Lift: number,
	Landed: number,
	Bend: Vector3,
	Lean: number, -- The way its knee last had to bend round a wall: 1, -1, or 0 for not at all.
	Held: boolean, -- In a jump, still on the ground, pushing off.
	Down: Vector3?, -- In a jump, the spot this claw has taken hold of to land on, and the way that surface faces.
	DownNormal: Vector3,
	Shift: Vector3, -- How far a stepping claw is drawn off its arc, to keep it this side of a wall.
	Air: Vector3, -- In the air, where the claw is reaching, from the hip.
}

type Tentacle = {
	Bones: { Bone },
	Child: { Vector3 }, -- Each bone's next joint, in its own frame.
	Lengths: { number },
	Axes: { Vector3 }, -- Each bone writhes about this axis, in its own frame.
	Points: { Vector3 },
	Previous: { Vector3 },
	Phase: number,
	Face: boolean, -- On its face, so it can open out and reach.
	Flare: { Vector3 }, -- The axis each bone turns about to open out, and to reach forward, in its own frame.
	Reach: { Vector3 },
}

local function smooth(rate: number, dt: number): number
	return 1 - math.exp(-rate * dt)
end

local function lerp(a: number, b: number, t: number): number
	return a + (b - a) * t
end

-- 0 below `low`, 1 above `high`, easing in between.
local function smoothstep(low: number, high: number, x: number): number
	local t = math.clamp((x - low) / (high - low), 0, 1)
	return t * t * (3 - 2 * t)
end

local function onPlane(vector: Vector3, normal: Vector3): Vector3
	return vector - normal * vector:Dot(normal)
end

local function unit(vector: Vector3, fallback: Vector3): Vector3
	return if vector.Magnitude > 1e-4 then vector.Unit else fallback
end

-- Where a leg's ankle sits for a claw: above it, and a little in toward the hip. The lean in fades out as the hip comes
-- right over the claw, as it does rounding a corner, so the ankle never flips from one side to the other.
local function ankleFor(claw: Vector3, normal: Vector3, hip: Vector3, rise: number, inward: number, scale: number): Vector3
	local flat = onPlane(claw - hip, normal)
	return claw + normal * rise - flat / math.max(flat.Magnitude, 1.5 * scale) * inward
end

-- A turn whose Y points along `along`, with Z as close to `toward` as it can be.
local function aim(along: Vector3, toward: Vector3): CFrame
	local y = along.Unit
	local z = toward - y * toward:Dot(y)
	if z.Magnitude < 1e-4 then
		z = y:Cross(if math.abs(y.X) < 0.9 then Vector3.xAxis else Vector3.zAxis)
	end
	z = z.Unit
	return CFrame.fromMatrix(Vector3.zero, y:Cross(z), y, z)
end

-- The smallest turn taking direction `from` to direction `to`.
local function turnBetween(from: Vector3, to: Vector3): CFrame
	local a, b = from.Unit, to.Unit
	local axis = a:Cross(b)
	local sine, cosine = axis.Magnitude, a:Dot(b)
	if sine < 1e-6 then
		if cosine > 0 then
			return CFrame.identity
		end
		return CFrame.fromAxisAngle(a:Cross(if math.abs(a.X) < 0.9 then Vector3.xAxis else Vector3.yAxis).Unit, math.pi)
	end
	return CFrame.fromAxisAngle(axis / sine, math.atan2(sine, cosine))
end

local function animate(monster: Model)
	-- A model made while the game runs can reach this client before all of its parts do. The server says how many.
	local expected = monster:GetAttribute("Descendants")
	local waited = 0
	while type(expected) == "number" and #monster:GetDescendants() < expected and waited < 5 and monster.Parent do
		waited += task.wait(0.1)
	end
	local root = monster:WaitForChild(RIG.Root, 10)
	if not (root and root:IsA("BasePart")) then
		return
	end
	local rootHeight = monster:GetAttribute("RootHeight")
	for _ = 1, 50 do
		if rootHeight then
			break
		end
		task.wait(0.1)
		rootHeight = monster:GetAttribute("RootHeight")
	end
	rootHeight = rootHeight or 0.33

	-- Every distance grows with the creature's size. Speeds and times don't.
	local S = monster:GetAttribute("Scale") or 1
	local SNAP_DISTANCE = SNAP_DISTANCE * S
	local MOVING = MOVING * S
	local STRIDE_MIN, STRIDE_MAX = STRIDE_MIN * S, STRIDE_MAX * S
	local LEAD_MAX = LEAD_MAX * S
	local LIFT_MIN, LIFT_PER_SPEED, LIFT_MAX = LIFT_MIN * S, LIFT_PER_SPEED * S, LIFT_MAX * S
	local SETTLE, SETTLE_LIFT = SETTLE * S, SETTLE_LIFT * S
	local BOB, SWAY, BREATH = BOB * S, SWAY * S, BREATH * S
	local LOOK_RANGE = LOOK_RANGE * S
	local STRIKE, DRAW_BACK = STRIKE * S, DRAW_BACK * S
	local SCARE_RAISE = SCARE_RAISE * S
	local LAND_REACH = LAND_REACH * S
	local STEP_UP = STEP_UP * S
	local DOOR_NEAR, DOOR_FAR = DOOR_NEAR * S, DOOR_FAR * S
	local SWEEP_WANT = SWEEP_WANT * S

	-- Each client draws its own copy and places it, and moves its bones, just before the frame is drawn. Roblox moves a
	-- model the server holds during its physics steps, so anything posed from it lands a step out. The server's model
	-- stays, hidden here, and says where the body is.
	local copy = monster:Clone()
	for _, item in copy:GetDescendants() do
		if item:IsA("Constraint") or item:IsA("LuaSourceContainer") or (item:IsA("Folder") and item.Name == "InitialPoses") then
			item:Destroy()
		end
	end
	local body = copy:FindFirstChild(RIG.Root) :: BasePart
	for _, part in copy:GetDescendants() do
		if part:IsA("BasePart") then
			part.CanCollide, part.CanQuery, part.CanTouch = false, false, false
			part.Anchored = part == body
		end
	end
	copy.Name = "CreatureVisual"
	body.CFrame = root.CFrame

	local bonesByName: { [string]: Bone } = {}
	for _, item in copy:GetDescendants() do
		if item:IsA("Bone") then
			bonesByName[item.Name] = item
		end
	end
	local function bone(prefix: string): Bone?
		local exact = bonesByName[prefix]
		if exact then
			return exact
		end
		for name, item in bonesByName do
			if string.sub(name, 1, #prefix + 1) == prefix .. "_" then
				return item
			end
		end
		return nil
	end

	-- Every bone's rest frame, relative to the root, with no turns applied.
	local rest: { [Instance]: CFrame } = { [body] = CFrame.identity }
	local function restOf(item: Instance): CFrame
		local found = rest[item]
		if found then
			return found
		end
		local parent = item.Parent :: Instance
		local base = if parent:IsA("Bone") then restOf(parent) else body.CFrame:ToObjectSpace((parent :: BasePart).CFrame)
		found = base * (item :: Bone).CFrame
		rest[item] = found
		return found
	end

	local pelvis, spine, neck, head = bone(RIG.Pelvis), bone(RIG.Spine), bone(RIG.Neck), bone(RIG.Head)
	if not (pelvis and spine and neck and head) then
		warn("[Creature] The model's bones don't match RIG in client/Run/Creature")
		copy:Destroy()
		return
	end

	-- What a claw can stand on: the same big, solid surfaces the server moves it over (floors, walls, ceilings), never
	-- a door. Pipes, rails and trims are left out: a claw on one, right beside its hip, leaves the leg no room to bend.
	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Include
	rayParams.RespectCanCollide = true
	-- A shut door is solid to its legs: its claws stand against one it's ramming, and never reach through it. Once a
	-- door's open or broken it isn't in the way. `doorStates` is every door and the state it was last seen in.
	local bigParts: { Instance } = {}
	local doorStates: { [Instance]: any } = {}
	local function shut(door: Instance): boolean
		local state = door:GetAttribute("State")
		return state ~= "Open" and state ~= "Broken"
	end
	local function applyFilter()
		local list = table.clone(bigParts)
		table.clear(doorStates)
		for _, door in CollectionService:GetTagged(DOOR_TAG) do
			doorStates[door] = door:GetAttribute("State")
			if shut(door) then
				-- Its moving parts: where they are is where the doorway's blocked.
				for _, group in door:GetDescendants() do
					if group:IsA("Model") and (group:GetAttribute("OpenOffset") or group.Name == "the MOVING part model") then
						table.insert(list, group)
					end
				end
			end
		end
		rayParams.FilterDescendantsInstances = list
	end
	local function refreshFilter()
		local list: { Instance } = {}
		local function add(place: Instance)
			for _, child in place:GetChildren() do
				if not CollectionService:HasTag(child, DOOR_TAG) then
					if child:IsA("BasePart") and child.CanCollide then
						local sides = { child.Size.X, child.Size.Y, child.Size.Z }
						table.sort(sides)
						if sides[2] >= SURFACE_SIZE then
							table.insert(list, child)
						end
					end
					add(child)
				end
			end
		end
		for _, name in { "StartRoom", "LiveCorridor" } do
			local place = workspace:FindFirstChild(name)
			if place then
				add(place)
			end
		end
		bigParts = list
		applyFilter()
	end
	-- Gathered again, now and then, while the corridor is being built and cleared.
	local filterDirty = true
	local watchedCorridor: Instance? = nil
	local corridorWatch: { RBXScriptConnection } = {}
	local function watchCorridor()
		local corridor = workspace:FindFirstChild("LiveCorridor")
		if corridor == watchedCorridor then
			return
		end
		for _, connection in corridorWatch do
			connection:Disconnect()
		end
		table.clear(corridorWatch)
		watchedCorridor, filterDirty = corridor, true
		if corridor then
			local function changed()
				filterDirty = true
			end
			table.insert(corridorWatch, corridor.DescendantAdded:Connect(changed))
			table.insert(corridorWatch, corridor.DescendantRemoving:Connect(changed))
		end
	end
	watchCorridor()
	refreshFilter()
	filterDirty = false

	-- Everything seen, for finding what's in a claw's way: all of the above and the smaller things too. Not open
	-- doors, players or itself. A part that can't be seen is left out the first time one's hit.
	local solidParams = RaycastParams.new()
	solidParams.FilterType = Enum.RaycastFilterType.Exclude
	-- Whether a part is solid doesn't matter here, only whether it's seen: rooms have panels and vents that stand
	-- off their walls and aren't solid, and a claw on the wall behind one would be buried in it.
	solidParams.RespectCanCollide = false
	local unseen: { Instance } = {}
	local doorways: { Vector3 } = {} -- Where every door is, to tuck its legs in going through.
	local function refreshSolids()
		local list: { Instance } = { copy, monster }
		table.clear(doorways)
		for _, door in CollectionService:GetTagged(DOOR_TAG) do
			if not shut(door) then
				table.insert(list, door)
			end
			if door:IsA("PVInstance") then
				table.insert(doorways, door:GetPivot().Position)
			end
		end
		for _, player in Players:GetPlayers() do
			if player.Character then
				table.insert(list, player.Character)
			end
		end
		local kept = {}
		for _, part in unseen do
			if part.Parent then
				table.insert(kept, part)
				table.insert(list, part)
			end
		end
		unseen = kept
		solidParams.FilterDescendantsInstances = list
	end
	refreshSolids()
	local function castSolid(from: Vector3, direction: Vector3): RaycastResult?
		for _ = 1, 3 do
			local hit = workspace:Raycast(from, direction, solidParams)
			if not hit then
				return nil
			end
			local part = hit.Instance
			local skipped = part.Transparency >= 0.9
			if not skipped then
				local name = string.lower(part.Name)
				for _, word in REACH_PAST do
					if string.find(name, word, 1, true) then
						skipped = true
					end
				end
			end
			if not skipped then
				return hit
			end
			table.insert(unseen, part)
			solidParams:AddToFilter(part)
		end
		return nil
	end
	local knownBig: { [Instance]: boolean } = setmetatable({}, { __mode = "k" }) :: any
	local function isBig(part: BasePart): boolean
		local known = knownBig[part]
		if known == nil then
			local sides = { part.Size.X, part.Size.Y, part.Size.Z }
			table.sort(sides)
			known = sides[2] >= SURFACE_SIZE
			knownBig[part] = known
		end
		return known
	end

	-- The way a claw stands on a surface. On anything near level with the body, like a ramp or the edge of a ledge, it
	-- stands straight up from it as on the flat; standing out along a slope's tilt would push it in under the hip, where
	-- the leg can't fold. Walls and ceilings it grips along their own normal.
	local function footing(normal: Vector3, up: Vector3): Vector3
		return if normal:Dot(up) > SLOPE_STAND then up else normal
	end

	-- Where a claw reaching from `from` (its hip) toward `spot` lands. First on the big surfaces: from the hip toward
	-- the spot, so one reaching for a corner lands on the wall, or straight down onto it. Then, if something smaller is
	-- in the way between the hip and there, like a pipe along the wall, it lands on that instead, so the leg doesn't go
	-- through it. Only if it's low enough to stand on (STEP_UP); anything higher off the surface is reached past.
	local function land(from: Vector3, spot: Vector3, up: Vector3): (Vector3, Vector3)
		local toward = spot - from
		local hit = workspace:Raycast(from, unit(toward, -up) * (toward.Magnitude + 2 * S), rayParams)
			or workspace:Raycast(spot + up * 3 * S, -up * 7 * S, rayParams)
		if not hit then
			return spot, up
		end
		local base, baseNormal = hit.Position, hit.Normal
		local start = from
		local direction = unit(base - from, -up)
		for _ = 1, 3 do
			local left = (base - start).Magnitude - 0.15
			if left < 0.3 then
				break
			end
			local over = castSolid(start, direction * left)
			if not over then
				break
			end
			local part = over.Instance :: BasePart
			if isBig(part) then
				-- A wall between the hip and the spot: that's where it lands.
				return over.Position, footing(over.Normal, up)
			end
			local height = (over.Position - base):Dot(baseNormal)
			if height <= STEP_UP and height > -0.5 * S then
				local normal = if over.Normal:Dot(baseNormal) > 0.5 then baseNormal else unit(over.Normal + baseNormal, baseNormal)
				return over.Position, footing(normal, up)
			end
			start = over.Position + direction * 0.05
		end
		return base, footing(baseNormal, up)
	end

	-- Legs.
	local skip: { [Bone]: boolean } = { [pelvis] = true, [spine] = true, [neck] = true, [head] = true }
	local legs: { Leg } = {}
	for _, spec in RIG.Legs do
		local chain: { Bone } = {}
		for index, prefix in spec.Bones do
			local found = bone(prefix)
			if not found then
				break
			end
			chain[index] = found
			skip[found] = true
		end
		if #chain < 4 then
			warn("[Creature] Missing a leg bone: " .. table.concat(spec.Bones, ", "))
			continue
		end
		local h, k, a, t = restOf(chain[1]).Position, restOf(chain[2]).Position, restOf(chain[3]).Position, restOf(chain[4]).Position
		local along = (a - h).Unit
		local across = along:Cross(unit(onPlane(k - h, along), UP))
		local out = unit(Vector3.new(t.X - h.X, 0, t.Z - h.Z), Vector3.xAxis)
		local fromClaw = a - t
		local rise, inward = fromClaw.Y, -Vector3.new(fromClaw.X, 0, fromClaw.Z):Dot(out)
		local reach = (k - h).Magnitude + (a - k).Magnitude
		local shortest = math.abs((k - h).Magnitude - (a - k).Magnitude)
		local hipFlat = Vector3.new(h.X, 0, h.Z)
		local spot = hipFlat + (Vector3.new(t.X, 0, t.Z) - hipFlat) * STANCE_IN
		-- Every claw stands far enough out to the side that its ankle passes beside its hip as it sweeps back, never
		-- under it, where the leg's too short to fold. This matters most for the front pair, which the model rests
		-- almost straight ahead.
		local drop = math.max(h.Y - LOW_MAX * S - a.Y, 0)
		local tightest = math.sqrt(math.max((shortest + 0.15) ^ 2 - drop ^ 2, 0)) + math.max(inward, 0) + 0.4 * S
		if math.abs(spot.X - h.X) < tightest then
			spot = Vector3.new(h.X + spec.Side * tightest, 0, spot.Z)
		end
		-- How far the claw can go from its spot, ahead (-Z) or behind (+Z), before the leg's too long or too short, standing
		-- or crouched at speed. Crouched, a front claw passing under its hip leaves the leg too short to fold.
		local crouched = h - Vector3.new(0, LOW_MAX * S, 0)
		local function room(direction: number, longest: number): number
			local step = 0.1 * S
			local distance = 0
			while distance < 12 * S do
				local claw = Vector3.new(spot.X, t.Y, spot.Z + direction * (distance + step))
				local standingSpan = (ankleFor(claw, UP, h, rise, inward, S) - h).Magnitude
				local crouchedSpan = (ankleFor(claw, UP, crouched, rise, inward, S) - crouched).Magnitude
				local longer, shorter = math.max(standingSpan, crouchedSpan), math.min(standingSpan, crouchedSpan)
				if longer > longest or shorter < shortest + 0.15 then
					break
				end
				distance += step
			end
			return distance
		end
		local leg: Leg = {
			Side = spec.Side,
			Pair = spec.Pair,
			Group = spec.Group,
			Bones = chain,
			L1 = (k - h).Magnitude,
			L2 = (a - k).Magnitude,
			Reach = (k - h).Magnitude + (a - k).Magnitude,
			Shortest = math.abs((k - h).Magnitude - (a - k).Magnitude),
			Aim1 = aim(chain[2].CFrame.Position, restOf(chain[1]):Orthonormalize():VectorToObjectSpace(across)),
			Aim2 = aim(chain[3].CFrame.Position, restOf(chain[2]):Orthonormalize():VectorToObjectSpace(across)),
			Aim3 = aim(chain[4].CFrame.Position, restOf(chain[3]):Orthonormalize():VectorToObjectSpace(across)),
			Spot = spot,
			Ahead = room(-1, reach * REACH_USE),
			Trail = room(1, reach * REACH_STEP),
			Rise = rise,
			Inward = inward,
			Sole = t.Y + rootHeight,
			Point = root.CFrame * t,
			Normal = root.CFrame.UpVector,
			Stepping = false,
			From = Vector3.zero,
			FromNormal = UP,
			To = Vector3.zero,
			ToNormal = UP,
			T = 0,
			Duration = 1,
			Lift = 0,
			Landed = 0,
			Bend = Vector3.zero,
			Lean = 0,
			Held = false,
			Down = nil,
			DownNormal = UP,
			Shift = Vector3.zero,
			Air = Vector3.zero,
		}
		table.insert(legs, leg)
	end
	if #legs == 0 then
		copy:Destroy()
		return
	end

	-- Eyes, and every other chain of bones off the body: tentacles.
	local eyes: { Bone } = {}
	for _, prefix in RIG.Eyes do
		local eye = bone(prefix)
		if eye then
			table.insert(eyes, eye)
			skip[eye] = true
		end
	end
	local tentacles: { Tentacle } = {}
	for _, item in copy:GetDescendants() do
		local isTentacle = item:IsA("Bone") and not skip[item] and item.Parent:IsA("Bone") and skip[item.Parent :: Bone]
		if isTentacle then
			for _, word in RIG.NotTentacles do
				if string.find(string.lower(item.Name), word, 1, true) then
					isTentacle = false
				end
			end
		end
		if isTentacle then
			local chain: { Bone } = { item :: Bone }
			while true do
				local next: Bone? = nil
				local count = 0
				for _, child in chain[#chain]:GetChildren() do
					if child:IsA("Bone") then
						next, count = child, count + 1
					end
				end
				if count ~= 1 or not next then
					break
				end
				table.insert(chain, next)
			end
			if #chain >= 2 then
				local tentacle: Tentacle = {
					Bones = chain,
					Child = {},
					Lengths = {},
					Axes = {},
					Points = {},
					Previous = {},
					Phase = (#tentacles + 1) * 2.39,
					Face = item.Parent == head,
					Flare = {},
					Reach = {},
				}
				for index, link in chain do
					local child = chain[index + 1]
					local offset = if child then child.CFrame.Position else Vector3.zero
					tentacle.Child[index] = offset
					tentacle.Lengths[index] = offset.Magnitude
					local sideways = Vector3.new(math.cos(tentacle.Phase), 0.4, math.sin(tentacle.Phase))
					tentacle.Axes[index] = unit(offset:Cross(sideways), Vector3.xAxis)
					local position = (root.CFrame * restOf(link)).Position
					tentacle.Points[index] = position
					tentacle.Previous[index] = position
				end
				table.insert(tentacles, tentacle)
			end
		end
	end

	-- The face's tentacles hang from it. Opening out, each turns away from the middle of the bunch; reaching, they all
	-- turn from the way they hang toward the front. Each bone's axis for both, in its own frame.
	local reachAngle = 0
	do
		local middle, hang, count = Vector3.zero, Vector3.zero, 0
		for _, tentacle in tentacles do
			if tentacle.Face then
				local first, last = restOf(tentacle.Bones[1]).Position, restOf(tentacle.Bones[#tentacle.Bones]).Position
				middle += first
				hang += last - first
				count += 1
			end
		end
		if count > 0 then
			middle /= count
			local down = unit(hang, -UP)
			local reachAxis = unit(down:Cross(FRONT), Vector3.xAxis)
			reachAngle = math.acos(math.clamp(down:Dot(FRONT), -1, 1))
			for _, tentacle in tentacles do
				if tentacle.Face then
					local first, last = restOf(tentacle.Bones[1]).Position, restOf(tentacle.Bones[#tentacle.Bones]).Position
					local out = onPlane(first - middle, down)
					if out.Magnitude < 0.04 * S then
						out = onPlane(last - first, down)
					end
					local flareAxis = down:Cross(unit(out, Vector3.xAxis))
					for index, link in tentacle.Bones do
						local pure = restOf(link):Orthonormalize()
						tentacle.Flare[index] = pure:VectorToObjectSpace(flareAxis)
						tentacle.Reach[index] = pure:VectorToObjectSpace(reachAxis)
					end
				end
			end
		end
	end

	-- The head's rest look, in its own frame.
	local headRest = restOf(head)
	local headLocal = CFrame.lookAt(
		Vector3.zero,
		headRest:Orthonormalize():VectorToObjectSpace(FRONT),
		headRest:Orthonormalize():VectorToObjectSpace(UP)
	)
	local pelvisRest = restOf(pelvis)
	-- This rig's bone frames carry a slight scale from the importer. A CFrame's inverse assumes there's none, and down a
	-- long tentacle the error compounds until it runs off to infinity. So every frame is made a pure turn before it's
	-- turned around.
	local pelvisPure = pelvisRest:Orthonormalize()

	-- Hide the server's model, and show the copy.
	for _, part in monster:GetDescendants() do
		if part:IsA("BasePart") then
			part.LocalTransparencyModifier = 1
		end
	end
	copy.Parent = workspace

	-- Per frame.
	local turns: { [Bone]: CFrame } = {}
	local frames: { [Instance]: CFrame } = {}
	local function world(item: Bone): CFrame
		local found = frames[item]
		if found then
			return found
		end
		local parent = item.Parent :: Instance
		local base = if parent:IsA("Bone") then world(parent) else (frames[parent] or (parent :: BasePart).CFrame)
		found = base * item.CFrame * (turns[item] or CFrame.identity)
		frames[item] = found
		return found
	end

	local shownPosition, shownVelocity, shownTurn = root.Position, Vector3.zero, root.CFrame.Rotation
	local velocity, acceleration = Vector3.zero, Vector3.zero
	local lastShown = root.Position
	local hug, bob, pitch, roll, leanPitch, leanRoll, ride, yaw = 0, 0, 0, 0, 0, 0, 0, 0
	local coil, drawn, slam, feed, tuck, lunge = 0, 0, 0, 0, 0, 0
	local faceOpen, faceReach = 0, 0 -- How far its face's tentacles are opened out, and reaching forward.
	local sway = Vector3.zero
	local stillFor = 0
	local headTurn: CFrame? = nil
	local twitchLeft, twitchCount = 0, 0
	local twitch, twitchSpeed, twitchGoal = Vector2.zero, Vector2.zero, Vector2.zero
	local clock, filterAge, detailAge = 0, 0, 0
	local planted = false
	local wasInAir, wasAirborne, wasScaring = false, false, false
	local gaitPhase = 0 -- The tripods' clock: the first steps as it comes round to 0, the second at 0.5.

	-- Each bang on a door: when its raised claws struck.
	local strikeAt = -math.huge
	monster:GetAttributeChangedSignal("BangAt"):Connect(function()
		strikeAt = os.clock()
		jolt(body.Position, 0.1)
	end)

	-- Jumps: when this one left the surface, how crouched it is gathering itself, how deep its landing dip still is, and
	-- how far its body's tipped.
	local airStart = os.clock()
	local gather, landDip, airTilt = 0, 0, 0
	monster:GetAttributeChangedSignal("Airborne"):Connect(function()
		if monster:GetAttribute("Airborne") then
			airStart = os.clock()
		end
	end)

	-- Its skittering, louder and quicker the faster it goes.
	local skitter = Instance.new("Sound")
	skitter.Name = "Skitter"
	skitter.SoundId = Sounds.Footsteps.Id
	skitter.Looped = true
	skitter.Volume = 0
	skitter.RollOffMinDistance = 8
	skitter.RollOffMaxDistance = 140
	skitter.Parent = body
	skitter:Play()

	-- Its breath: low, wet, and always there when it's near.
	local breath = Instance.new("Sound")
	breath.Name = "Breath"
	breath.SoundId = Sounds.Breathing.Id
	breath.Looped = true
	breath.Volume = Sounds.Breathing.Volume * 1.6
	breath.PlaybackSpeed = 0.62
	breath.RollOffMode = Enum.RollOffMode.InverseTapered
	breath.RollOffMinDistance = 10
	breath.RollOffMaxDistance = BREATH_RANGE
	breath.Parent = body
	breath:Play()

	-- Its shouts. The server sets ShoutAt and then Shout, so the kind is read once both have arrived.
	monster:GetAttributeChangedSignal("ShoutAt"):Connect(function()
		task.defer(function()
			local shout = SHOUTS[monster:GetAttribute("Shout") or ""]
			if shout and body.Parent then
				playFrom(body, shout.Sound, shout.Speed * vary(0.06), shout.Volume, shout.Seconds)
				if shout.Jolt then
					jolt(body.Position, shout.Jolt)
					local camera = workspace.CurrentCamera
					if camera and (camera.CFrame.Position - body.Position).Magnitude < 45 then
						FirstPerson.Punch(shout.Jolt * 12)
					end
				end
			end
		end)
	end)

	-- The jump scare: right in front of the camera, lunging at it. Lunge: its head about level with the camera's.
	-- Grab: placed so its head ends up just in front of the view and a little below the middle, facing back along it,
	-- then worrying at you in quick jerks.
	local headLift = math.max(restOf(head).Position.Y, 0) + SCARE_RAISE
	-- Where its head ends up once its body has tipped up by the scare's pitch, about its pelvis.
	local pelvisAt = restOf(pelvis).Position
	local headRest = pelvisAt + CFrame.Angles(SCARE_PITCH, 0, 0):VectorToWorldSpace(restOf(head).Position - pelvisAt)
	local function scareFrame(camera: Camera): CFrame
		local since = os.clock() - (scareStart :: number)
		local t = math.clamp((since - SCARE.Start) / SCARE.Lunge, 0, 1)
		local eased = 1 - (1 - t) ^ 3
		if GRAB then
			local view = scareView or camera.CFrame
			local worry = if t >= 1
				then (math.noise(since * 7, 2.2) * 0.8 + math.sin(since * 23) * 0.35) * WORRY
				else 0
			local headAt = view.Position
				+ view.LookVector * (lerp(SCARE.From, SCARE.To, eased) + worry)
				- view.UpVector * GRAB_DROP
			local facing = CFrame.lookAt(Vector3.zero, -view.LookVector, view.UpVector)
			return CFrame.new(headAt) * facing * CFrame.new(-headRest)
		end
		local look = camera.CFrame.LookVector
		local flat = unit(Vector3.new(look.X, 0, look.Z), FRONT)
		local position = camera.CFrame.Position + flat * lerp(SCARE.From, SCARE.To, eased) * S - UP * headLift
		return CFrame.lookAt(position, position - flat)
	end

	local function plantAll(ground: CFrame, origin: Vector3, pelvisFrame: CFrame)
		for _, leg in legs do
			local hip = (pelvisFrame * leg.Bones[1].CFrame).Position
			local position, normal = land(hip, origin + ground:VectorToWorldSpace(leg.Spot), ground.UpVector)
			leg.Point, leg.Normal = position + normal * leg.Sole, normal
			leg.Stepping, leg.Bend, leg.Lean = false, Vector3.zero, 0
		end
	end

	local function resetTentacles()
		for _, tentacle in tentacles do
			local frame = world(tentacle.Bones[1].Parent :: Bone)
			for index, link in tentacle.Bones do
				frame = frame * link.CFrame
				tentacle.Points[index] = frame.Position
				tentacle.Previous[index] = frame.Position
			end
		end
	end

	-- Three-bone IK for one leg: the claw on its point, the ankle above it and a little in, and the hip and knee
	-- reaching the ankle, with the knee bending away from the surface the body is on.
	local function solveLeg(leg: Leg, bodyUp: Vector3, bodyFront: Vector3, dt: number)
		local b1, b2, b3, b4 = leg.Bones[1], leg.Bones[2], leg.Bones[3], leg.Bones[4]
		local base1 = world(b1.Parent :: Bone) * b1.CFrame
		local hip = base1.Position
		local claw = leg.Point
		local ankle = ankleFor(claw, leg.Normal, hip, leg.Rise, leg.Inward, S)
		local toAnkle = ankle - hip
		local along = unit(toAnkle, -bodyUp)
		local reach = math.clamp(toAnkle.Magnitude, leg.Shortest + 0.05, leg.Reach - 0.01)
		-- A leg too cramped to fold, its claw closer in than it can bend to: the whole foot moves out with the ankle.
		-- Left where it was, the foot would fold back on itself to reach its claw.
		if reach > toAnkle.Magnitude then
			claw += along * (reach - toAnkle.Magnitude)
		end
		ankle = hip + along * reach

		-- The knee bends away from the body's surface. If that would put it, or the shin, through a wall, it bends round
		-- the leg instead, as little as clears the wall, and to the side it last went if it can.
		local cos = (leg.L1 ^ 2 + reach ^ 2 - leg.L2 ^ 2) / (2 * leg.L1 * reach)
		local sin = math.sqrt(math.max(0, 1 - cos * cos))
		local want = onPlane(bodyUp + bodyFront:Cross(bodyUp) * leg.Side * KNEE_OUT, along)
		want = if want.Magnitude > 0.2
			then want.Unit
			else unit(onPlane(leg.Bend, along), unit(onPlane(-leg.Normal, along), bodyFront))
		local function blockedBy(direction: Vector3): RaycastResult?
			local trial = hip + along * (cos * leg.L1) + direction * (sin * leg.L1)
			return workspace:Raycast(hip, trial - hip, rayParams) or workspace:Raycast(trial, (ankle - trial) * 0.85, rayParams)
		end
		local blocked = blockedBy(want)
		if blocked then
			local found = false
			local first = if leg.Lean < 0 then -1 else 1
			for index = 1, #KNEE_TRIES, 2 do
				for _, side in { first, -first } do
					local candidate = CFrame.fromAxisAngle(along, KNEE_TRIES[index] * side):VectorToWorldSpace(want)
					if not found and not blockedBy(candidate) then
						want, found, leg.Lean = candidate, true, side
					end
				end
				if found then
					break
				end
			end
			if not found then
				want = unit(onPlane(want + blocked.Normal * 1.5, along), want)
			end
		else
			leg.Lean = 0
		end
		local last = onPlane(leg.Bend, along)
		local bend = if last.Magnitude > 0.25
			then unit(onPlane(last.Unit:Lerp(want, smooth(BEND_RATE, dt)), along), want)
			else want
		leg.Bend = bend
		local knee = hip + along * (cos * leg.L1) + bend * (sin * leg.L1)
		local across = along:Cross(bend)

		local turn1 = base1.Rotation:Orthonormalize():Inverse() * aim(knee - hip, across) * leg.Aim1:Inverse()
		turns[b1] = turn1
		local base2 = base1 * turn1 * b2.CFrame
		local turn2 = base2.Rotation:Orthonormalize():Inverse() * aim(ankle - base2.Position, across) * leg.Aim2:Inverse()
		turns[b2] = turn2
		local base3 = base2 * turn2 * b3.CFrame
		turns[b3] = base3.Rotation:Orthonormalize():Inverse() * aim(claw - base3.Position, across) * leg.Aim3:Inverse()
		turns[b4] = CFrame.identity
	end

	local function simulateTentacle(tentacle: Tentacle, dt: number, firm: number)
		local chain = tentacle.Bones
		local count = #chain
		local parent = world(chain[1].Parent :: Bone)
		-- Where each joint would be in its writhing rest shape, carried by the body.
		local goals = table.create(count)
		local shape = parent
		local spread = math.min(count, 4)
		for index, link in chain do
			local wave = WRITHE * math.sin(clock * WRITHE_SPEED + tentacle.Phase - index * 0.55) * math.sqrt(index / count)
			local turn = CFrame.fromAxisAngle(tentacle.Axes[index], wave)
			if tentacle.Face and (math.abs(faceOpen) > 0.01 or math.abs(faceReach) > 0.01) then
				-- Opening out and reaching forward, over its first few joints. Past those it curls a little more.
				local share = if index <= spread then 1 / spread else 0
				local open = faceOpen * (FLARE * share + (if index > spread then FLARE_CURL else 0))
				turn = CFrame.fromAxisAngle(tentacle.Reach[index], faceReach * reachAngle * share)
					* CFrame.fromAxisAngle(tentacle.Flare[index], open)
					* turn
			end
			shape = shape * link.CFrame * turn
			goals[index] = shape.Position
		end
		local points, previous = tentacle.Points, tentacle.Previous
		points[1], previous[1] = goals[1], goals[1]
		-- A bad number anywhere starts the tentacle over from its shape.
		local tip = points[count]
		if tip.X ~= tip.X or tip.Y ~= tip.Y or tip.Z ~= tip.Z then
			for index = 1, count do
				points[index], previous[index] = goals[index], goals[index]
			end
		end
		local keep = TENTACLE_DAMPING ^ (dt * 60)
		local gravity = Vector3.new(0, -TENTACLE_GRAVITY * dt * dt, 0)
		for index = 2, count do
			local position = points[index]
			local moved = (position - previous[index]) * keep
			previous[index] = position
			local firmness = lerp(TENTACLE_HOLD_ROOT, TENTACLE_HOLD_TIP, (index - 1) / math.max(count - 1, 1)) * firm
			position += moved + gravity
			points[index] = position + (goals[index] - position) * smooth(firmness, dt)
		end
		for _ = 1, 2 do
			for index = 2, count do
				local length = tentacle.Lengths[index - 1]
				points[index] = points[index - 1]
					+ unit(points[index] - points[index - 1], goals[index] - goals[index - 1]) * length
			end
		end
		-- Turn each bone to point at the next simulated joint.
		local frame = parent
		for index = 1, count do
			local link = chain[index]
			local base = frame * link.CFrame
			local turn = CFrame.identity
			if index < count and tentacle.Lengths[index] > 1e-4 then
				local now = base:VectorToWorldSpace(tentacle.Child[index])
				local wanted = points[index + 1] - base.Position
				if wanted.Magnitude > 1e-4 then
					local pure = base.Rotation:Orthonormalize()
					turn = pure:Inverse() * turnBetween(now, wanted) * pure
				end
			end
			turns[link] = turn
			frame = base * turn
			frames[link] = frame
			if index < count then
				points[index + 1] = frame * tentacle.Child[index]
			end
		end
	end

	local connection
	connection = RunService.PreRender:Connect(function(dt: number)
		if not (monster.Parent and root.Parent) then
			connection:Disconnect()
			drawnAt[monster], drawnSpeed[monster] = nil, nil
			for _, watch in corridorWatch do
				watch:Disconnect()
			end
			copy:Destroy()
			return
		end
		dt = math.clamp(dt, 1 / 240, 0.1)
		clock += dt
		table.clear(turns)
		table.clear(frames)

		filterAge += dt
		if filterAge > 0.5 then
			filterAge = 0
			watchCorridor()
			if filterDirty then
				filterDirty = false
				refreshFilter()
			end
			refreshSolids()
		end

		local camera = workspace.CurrentCamera
		local airborne = monster:GetAttribute("Airborne") == true
		local scaring = camera ~= nil and scareStart ~= nil and os.clock() - scareStart < SCARE_TIME

		-- The ground frame drawn this frame: a critically damped spring after the server's, and a smooth turn after it.
		-- The jump scare draws it in front of the camera instead, and when that's over it's straight back where it is.
		local goal = if scaring then scareFrame(camera :: Camera) else root.CFrame
		local jumped = (goal.Position - shownPosition).Magnitude > SNAP_DISTANCE or (wasScaring and not scaring)
		wasScaring = scaring
		if jumped or scaring then
			shownPosition, shownVelocity, shownTurn = goal.Position, Vector3.zero, goal.Rotation
		else
			local offset = shownPosition - goal.Position
			local follow = if airborne then FOLLOW * AIR_SPRING else FOLLOW
			local decay = math.exp(-follow * dt)
			shownPosition = goal.Position + (offset + (shownVelocity + follow * offset) * dt) * decay
			shownVelocity = (shownVelocity - follow * (shownVelocity + follow * offset) * dt) * decay
			shownTurn = shownTurn:Lerp(goal.Rotation, smooth(TURN_FOLLOW, dt))
		end
		local ground = CFrame.new(shownPosition) * shownTurn
		body.CFrame = ground
		frames[body] = ground
		local up, right = ground.UpVector, ground.RightVector
		local origin = shownPosition - up * rootHeight
		drawnAt[monster] = shownPosition

		local away = if camera then (camera.CFrame.Position - shownPosition).Magnitude else 0
		if away > HIDE_RANGE then
			skitter.Volume = 0
			return
		end

		-- Speed and its change, along the surface.
		local moved = onPlane(shownPosition - lastShown, up) / dt
		lastShown = shownPosition
		local lastVelocity = velocity
		velocity = if jumped then Vector3.zero else velocity:Lerp(moved, smooth(12, dt))
		acceleration = acceleration:Lerp((velocity - lastVelocity) / dt, smooth(6, dt))
		local speed = velocity.Magnitude
		local moving = speed > MOVING
		stillFor = if moving then 0 else stillFor + dt
		drawnSpeed[monster] = if airborne then SKITTER_SPEED else speed

		-- Skittering, louder and quicker with speed. None in the air.
		local pace = if airborne or scaring then 0 else math.clamp(speed / SKITTER_SPEED, 0, 1)
		skitter.Volume += (Sounds.Footsteps.Volume * 1.8 * pace - skitter.Volume) * smooth(10, dt)
		skitter.PlaybackSpeed = 1.15 + 0.6 * pace

		-- The nearest player, for the head, the eyes and rearing. In the jump scare, the camera.
		local target: Vector3? = nil
		local nearest = LOOK_RANGE
		for _, player in Players:GetPlayers() do
			local character = player.Character
			local playerHead = character and character:FindFirstChild("Head") :: BasePart?
			if playerHead and (playerHead.Position - shownPosition).Magnitude < nearest then
				nearest = (playerHead.Position - shownPosition).Magnitude
				target = playerHead.Position
			end
		end
		-- Its eyes are on you; grabbing, its head tips back above you so its face opens out at you.
		local eyeTarget = target
		if scaring then
			local view = scareView or (camera :: Camera).CFrame
			eyeTarget, nearest = view.Position, 0
			target = if GRAB then view.Position + view.UpVector * GRAB_GAZE else view.Position
		end
		-- Sunk low and still, about to spring: when the server says (staring, before a pounce, under a rising door).
		local coiled = monster:GetAttribute("Coil") == true and not airborne and not scaring
		coil += ((if coiled then 1 else 0) - coil) * smooth(if coiled then 16 else 9, dt)
		-- Ramming a door: drawn back between bangs, and thrown at it on each one.
		local banging = monster:GetAttribute("Banging") == true and not scaring
		drawn += ((if banging then 1 else 0) - drawn) * smooth(6, dt)
		local strike = math.clamp(1 - (os.clock() - strikeAt) / STRIKE_TIME, 0, 1)
		slam += (STRIKE * strike ^ 1.5 - slam) * smooth(45, dt)
		-- On its prey: low over them, jerking.
		local feeding = monster:GetAttribute("Mode") == "Feed" and not scaring
		feed += ((if feeding then 1 else 0) - feed) * smooth(8, dt)
		-- Near a doorway its legs tuck in.
		local narrow = 0
		for _, doorway in doorways do
			local apart = Vector3.new(doorway.X - shownPosition.X, 0, doorway.Z - shownPosition.Z).Magnitude
			narrow = math.max(narrow, 1 - smoothstep(DOOR_NEAR, DOOR_FAR, apart))
		end
		tuck += ((if scaring then 0 else narrow) - tuck) * smooth(10, dt)
		-- Lunging at the camera, its front comes up.
		lunge += ((if scaring then 1 else 0) - lunge) * smooth(SCARE_RATE, dt)
		-- Leaping, or lunging at the camera: no claw is on anything.
		local inAir = airborne or scaring
		-- A door opened, shut or broke: what's solid to its legs has changed.
		for door, state in doorStates do
			if door:GetAttribute("State") ~= state then
				applyFilter()
				refreshSolids()
				break
			end
		end

		-- Body. It hugs walls and ceilings, crouches with speed, leans toward the slope its claws are on, tips back as
		-- it speeds up and into its turns, is carried a little by its own weight, bobs with each tripod, breathes, and
		-- rears.
		hug += (math.clamp(1 - up.Y, 0, 1) - hug) * smooth(4, dt)
		local frontHeight, hindHeight, leftHeight, rightHeight = 0, 0, 0, 0
		local frontCount, hindCount, leftCount, rightCount = 0, 0, 0, 0
		local allHeight, allCount = 0, 0
		local air = 0
		for _, leg in legs do
			if not inAir then
				local h = (leg.Point - origin):Dot(up) - leg.Sole
				allHeight, allCount = allHeight + h, allCount + 1
				if leg.Pair == 1 then
					frontHeight, frontCount = frontHeight + h, frontCount + 1
				elseif leg.Pair == #RIG.Legs / 2 then
					hindHeight, hindCount = hindHeight + h, hindCount + 1
				end
				if leg.Side < 0 then
					leftHeight, leftCount = leftHeight + h, leftCount + 1
				else
					rightHeight, rightCount = rightHeight + h, rightCount + 1
				end
			end
			if leg.Stepping then
				air = math.max(air, math.sin(math.pi * leg.T))
			end
		end
		local wantPitch, wantRoll = 0, 0
		if frontCount > 0 and hindCount > 0 then
			wantPitch = math.atan2(frontHeight / frontCount - hindHeight / hindCount, 6.8 * S) * FEET_TILT
		end
		if leftCount > 0 and rightCount > 0 then
			wantRoll = math.atan2(rightHeight / rightCount - leftHeight / leftCount, 7 * S) * FEET_TILT
		end
		pitch += (math.clamp(wantPitch, -TILT_MAX, TILT_MAX) - pitch) * smooth(BODY_RATE, dt)
		roll += (math.clamp(wantRoll, -TILT_MAX, TILT_MAX) - roll) * smooth(BODY_RATE, dt)
		-- It rides up over whatever its claws are on, like pipes along a wall or a ledge, so its legs keep room to bend.
		local wantRide = if allCount > 0 then math.clamp(allHeight / allCount * RIDE, RIDE_MIN * S, RIDE_MAX * S) else 0
		ride += (wantRide - ride) * smooth(BODY_RATE, dt)
		local localAcceleration = ground:VectorToObjectSpace(acceleration)
		leanPitch += (math.clamp(-localAcceleration.Z * LEAN, -LEAN_MAX, LEAN_MAX) - leanPitch) * smooth(BODY_RATE, dt)
		leanRoll += (math.clamp(-localAcceleration.X * LEAN, -LEAN_MAX, LEAN_MAX) - leanRoll) * smooth(BODY_RATE, dt)
		local wantSway = Vector3.new(-localAcceleration.X, 0, -localAcceleration.Z) * SWAY
		if wantSway.Magnitude > 0.35 * S then
			wantSway = wantSway.Unit * 0.35 * S
		end
		sway = sway:Lerp(wantSway, smooth(BODY_RATE, dt))
		bob += (BOB * air * math.min(speed / 4, 1) - bob) * smooth(BODY_RATE * 2, dt)
		local standing = pelvisRest.Position.Y * lerp(1, HUG, hug) - math.min(speed * LOW_PER_SPEED * S, LOW_MAX * S)
		-- Jumps: crouched while it gathers itself, tipped through the air, and a dip as it lands.
		local leapAt = monster:GetAttribute("LeapAt")
		local untilLeap = if type(leapAt) == "number" then leapAt - workspace:GetServerTimeNow() else -1
		local gathering = not airborne and untilLeap > 0 and untilLeap < 0.5
		gather += ((if gathering then 1 else 0) - gather) * smooth(if gathering then 22 else 10, dt)
		local leapTime = monster:GetAttribute("LeapTime") or 0.45
		local flight = math.clamp((os.clock() - airStart) / math.max(leapTime, 0.05), 0, 1)
		airTilt += ((if airborne then lerp(AIR_TILT, -AIR_TILT, flight) else 0) - airTilt) * smooth(14, dt)
		landDip *= math.exp(-LAND_RISE * dt)
		-- Sunk low to spring while it's still coming on (the tell before a pounce), it crouches less: at a run, a
		-- full crouch folds its legs flat.
		local coilDepth = lerp(1, COIL_RUNNING, math.clamp(speed / 15, 0, 1))
		local lift = standing - pelvisRest.Position.Y + ride + bob + math.sin(clock * BREATH_SPEED) * BREATH
			+ lunge * SCARE_RAISE
			- (gather * GATHER_LOW + landDip * LAND_DIP + coil * coilDepth * COIL_LOW + feed * FEED_LOW) * S
		local jerk = math.noise(clock * 11, 3.3) * feed
		-- Its body swings side to side with its stride, is thrown at a door it's ramming, and sits back, trembling,
		-- when it's about to spring.
		local swing = if moving and not inAir then math.sin(gaitPhase * 2 * math.pi) * GAIT_YAW * math.min(speed / 12, 1) else 0
		yaw += (swing - yaw) * smooth(18, dt)
		local thrust = slam - drawn * DRAW_BACK - (coil * coilDepth * COIL_BACK + gather * COIL_BACK * 0.6) * S
		local tremble = Vector3.new(math.noise(clock * 37, 1.9), math.noise(clock * 37, 6.3), 0) * coil * COIL_SHAKE * S
		local pivot = pelvisRest.Position
		local placement = CFrame.new(pivot + Vector3.new(0, lift, -thrust) + sway + tremble)
			* CFrame.Angles(
				pitch + leanPitch + airTilt + lunge * SCARE_PITCH
					- gather * 0.12 - coil * COIL_PITCH - feed * (FEED_PITCH + jerk * 0.3)
					- (if inAir then 0 else HUNCH * math.clamp(speed / 25, 0, 1)),
				yaw,
				roll + leanRoll + jerk * 0.15
			)
			* CFrame.new(-pivot)
		turns[pelvis] = pelvisPure:Inverse() * placement * pelvisPure
		local pelvisFrame = world(pelvis)
		local bodyTurn = ground.Rotation * placement.Rotation
		local bodyUp, bodyFront = bodyTurn.UpVector, bodyTurn.LookVector

		local fresh = jumped or not planted
		if fresh then
			planted = true
			plantAll(ground, origin, pelvisFrame)
		end

		if inAir then
			if scaring and GRAB then
				-- Grabbing: its front claws come round both sides of your view, past its edges, its middle pair spreads
				-- wide at the edges of sight, and its back pair hangs behind it, all scrabbling.
				local view = scareView or (camera :: Camera).CFrame
				local since = os.clock() - (scareStart :: number)
				for _, leg in legs do
					local hip = (pelvisFrame * leg.Bones[1].CFrame).Position
					if not wasInAir then
						leg.Air = leg.Point - hip
					end
					leg.Stepping, leg.Held, leg.Down = false, false, nil
					local out = right * leg.Side
					local scrabble = math.noise(clock * 8, leg.Pair * 3.7 + leg.Side) * 0.35
					local wanted
					if leg.Pair == 1 then
						local clutch = math.sin(since * 14 + leg.Side) * 0.25
						local spot = view.Position
							+ out * (2.1 + clutch)
							+ view.UpVector * (0.55 + scrabble)
							+ view.LookVector * (0.9 + scrabble * 0.5)
						wanted = spot - hip
					elseif leg.Pair == 2 then
						local spot = view.Position
							+ out * (3.8 + scrabble)
							- view.UpVector * (0.9 - scrabble)
							+ view.LookVector * 2.6
						wanted = spot - hip
					else
						wanted = unit(out * 0.8 - bodyUp * 0.6 - bodyFront * 0.3 + bodyUp * scrabble, out) * leg.Reach
					end
					if wanted.Magnitude > leg.Reach * 0.97 then
						wanted = wanted.Unit * leg.Reach * 0.97
					end
					leg.Air = leg.Air:Lerp(wanted, smooth(22, dt))
					leg.Point = hip + leg.Air
					leg.Normal = bodyUp
				end
			elseif scaring then
				-- Lunging at the camera: its front pair swipes at it, the rest spread wide. Each reach is kept from the
				-- hip, so the claws never trail behind.
				for _, leg in legs do
					local hip = (pelvisFrame * leg.Bones[1].CFrame).Position
					if not wasInAir then
						leg.Air = leg.Point - hip
					end
					leg.Stepping, leg.Held, leg.Down = false, false, nil
					local wanted
					if leg.Pair == 1 then
						local swipe = math.abs(math.sin((os.clock() - (scareStart :: number)) * 9))
						wanted = bodyUp * 1.8 * S + bodyFront * (1.2 + 2.6 * swipe) * S + right * leg.Side * (1.8 - swipe) * S
					else
						local out = right * leg.Side
						local scrabble = math.noise(clock * 7, leg.Pair * 3.7 + leg.Side) * 0.3
						local ahead = AIR_REACH[leg.Pair] or 0.3
						local direction = bodyFront * ahead + out * 0.9 + bodyUp * (0.15 + scrabble) + bodyFront * scrabble * 0.4
						wanted = unit(direction, out) * leg.Reach * 0.92
					end
					leg.Air = leg.Air:Lerp(wanted, smooth(18, dt))
					leg.Point = hip + leg.Air
					leg.Normal = bodyUp
				end
			else
				-- A jump. Its back and middle claws stay on the ground until those legs are straight: that's what
				-- pushes it off. The front pair is thrown forward at its prey. In the air the legs behind tuck up
				-- under it. Coming in, each claw reaches for the surface and takes hold of it, so its legs are down
				-- before its body is and bend as it lands.
				local travel = unit(onPlane(shownVelocity, bodyUp), bodyFront)
				local sinceAir = os.clock() - airStart
				for _, leg in legs do
					local hip = (pelvisFrame * leg.Bones[1].CFrame).Position
					if not wasInAir then
						leg.Air = leg.Point - hip
						leg.Held, leg.Down = leg.Pair > 1, nil
					end
					leg.Stepping = false
					if leg.Held then
						local span = (ankleFor(leg.Point, leg.Normal, hip, leg.Rise, leg.Inward, S) - hip).Magnitude
						if span > leg.Reach * PUSH_REACH or sinceAir > PUSH_TIME * (leg.Pair - 1) then
							leg.Held = false
							leg.Air = leg.Point - hip
						end
					end
					if not leg.Held then
						local side = right * leg.Side
						local out = side * lerp(1, DOOR_AIR, tuck)
						local pose = AIR_POSES[leg.Pair] or AIR_POSES[#AIR_POSES]
						local trailing = 1 - smoothstep(0.08, 0.4, flight)
						local landing = smoothstep(0.45 + 0.07 * (leg.Pair - 1), 0.9, flight)
						local tucked = math.max(1 - trailing - landing, 0)
						local flutter = math.noise(clock * 6, leg.Pair * 3.7 + leg.Side) * 0.15 * tucked
						local direction = (travel * pose.Trail[1] + out * pose.Trail[2] + bodyUp * pose.Trail[3]) * trailing
							+ (travel * pose.Tuck[1] + out * pose.Tuck[2] + bodyUp * (pose.Tuck[3] + flutter)) * tucked
							+ (travel * pose.Land[1] + out * pose.Land[2] + bodyUp * pose.Land[3]) * landing
						local share = pose.Trail[4] * trailing + pose.Tuck[4] * tucked + pose.Land[4] * landing
						local wanted = unit(direction, side) * leg.Reach * share * lerp(1, 0.85, tuck)
						local follow = AIR_FOLLOW
						if landing > 0.3 and not leg.Down then
							-- Something to land on within reach: it takes hold of it.
							local floor = workspace:Raycast(hip, wanted.Unit * (wanted.Magnitude + LAND_REACH), rayParams)
							if floor then
								leg.DownNormal = footing(floor.Normal, up)
								leg.Down = floor.Position + leg.DownNormal * leg.Sole
							end
						end
						if leg.Down then
							wanted, follow = leg.Down - hip, AIR_FOLLOW * 1.6
						else
							-- Never through a wall, floor or ceiling: a claw that would be reaches for this side of it.
							local wall = castSolid(hip, wanted)
							if wall then
								wanted = wall.Position + wall.Normal * leg.Sole - hip
							end
						end
						leg.Air = leg.Air:Lerp(wanted, smooth(follow, dt))
						leg.Point = hip + leg.Air
						leg.Normal = if leg.Down then leg.DownNormal else bodyUp
					end
				end
			end
		else
			-- Claws. Each has a spot: where it rests, splayed wider on walls and ceilings. Moving, it lands ahead of the
			-- spot, where the body is going, as far as that leg can reach.
			local cyclic = speed > CYCLE_SPEED
			local stride = math.clamp(STRIDE_MIN + speed * STRIDE_PER_SPEED, STRIDE_MIN, STRIDE_MAX)
			local stepTime = lerp(STEP_TIME_SLOW, STEP_TIME_FAST, math.clamp(speed / FAST, 0, 1))
			local period = PERIOD_MAX
			local strides, aheads = {}, {}
			if cyclic then
				-- The clock's period: as long as it can be while every claw stays in reach the whole time it's down.
				-- In one period the body covers a claw's sweep while it's down, and the carry while it's landing.
				local travel = (1 - SWING_SHARE) + SWING_SHARE * (1 - LOCK_AT)
				period = math.min(period, SWEEP_WANT / (travel * speed))
				for _, leg in legs do
					period = math.min(period, (leg.Ahead + leg.Trail) * REACH_SHARE / (travel * speed))
				end
				period = math.max(period, PERIOD_MIN)
				stepTime = SWING_SHARE * period
				-- Down, a claw sweeps back this far, so it lands about half of that ahead of its spot, as far as it can
				-- reach once the carry's added.
				local sweep = speed * (1 - SWING_SHARE) * period
				local carried = speed * stepTime * (1 - LOCK_AT)
				for index, leg in legs do
					local most = math.max(leg.Ahead * REACH_SHARE - carried, 0)
					aheads[index] = math.clamp(sweep * 0.5, math.min(sweep - leg.Trail * REACH_SHARE, most), most)
				end
			else
				for index, leg in legs do
					strides[index] = math.min(stride, leg.Trail * 0.9)
					aheads[index] = if moving then math.min(stride * REACH_AHEAD, LEAD_MAX, leg.Ahead * 0.9) else 0
				end
			end
			local stepLift = math.min(LIFT_MIN + speed * LIFT_PER_SPEED, LIFT_MAX)
			local splay = (1 + SPLAY * hug) * lerp(1, DOOR_TUCK, tuck)
			local heading = if moving then velocity.Unit else Vector3.zero
			-- The body moves on after a landing spot stops following it (LOCK_AT), so the spot leads by that much more.
			local carry = if moving then velocity * stepTime * (1 - LOCK_AT) else Vector3.zero
			local hips, targets, targetNormals, behind, due, outOfReach = {}, {}, {}, {}, {}, {}
			for index, leg in legs do
				local hip = (pelvisFrame * leg.Bones[1].CFrame).Position
				hips[index] = hip
				local home = origin + ground:VectorToWorldSpace(leg.Spot * Vector3.new(splay, 1, splay))
				local legLead = heading * aheads[index] + carry
				-- As far ahead as the leg can reach: the most of the lead it can take, found by halving.
				local function landing(share: number): (Vector3, Vector3, boolean)
					local aimAt = home + legLead * share
					local position, normal = land(hip, aimAt, up)
					local claw = position + normal * leg.Sole
					local ankle = ankleFor(claw, normal, hip, leg.Rise, leg.Inward, S)
					-- Something between the ankle and the claw, like a ceiling light: it lands on that instead.
					local inWay = workspace:Raycast(ankle, claw - ankle, rayParams)
					if inWay then
						normal = footing(inWay.Normal, up)
						claw = inWay.Position + normal * leg.Sole
						ankle = ankleFor(claw, normal, hip, leg.Rise, leg.Inward, S)
					end
					-- Too close in to fold the leg, as on a ledge beside it: it reaches further out instead.
					local span = (ankle - hip).Magnitude
					local closest = leg.Shortest + 0.3
					if span < closest then
						local outward = unit(onPlane(claw - hip, up), right * leg.Side)
						position, normal = land(hip, aimAt + outward * (closest - span + 0.4 * S), up)
						claw = position + normal * leg.Sole
						ankle = ankleFor(claw, normal, hip, leg.Rise, leg.Inward, S)
						span = (ankle - hip).Magnitude
					end
					return claw, normal, span <= leg.Reach * REACH_USE and span >= leg.Shortest + 0.15
				end
				local claw, normal, fits = landing(1)
				if not fits then
					local low, high = 0, 1
					for _ = 1, 5 do
						local middle = (low + high) / 2
						local _, _, middleFits = landing(middle)
						if middleFits then
							low = middle
						else
							high = middle
						end
					end
					claw, normal = landing(low)
				end
				targets[index], targetNormals[index] = claw, normal
				-- How far the claw is from where it would land now. Measured from the landing, not the ideal spot, so a claw
				-- on the best foothold there is, like a pipe or a ledge, is where it belongs and doesn't keep stepping.
				behind[index] = onPlane(leg.Point - targets[index], up).Magnitude
				local span = (ankleFor(leg.Point, leg.Normal, hip, leg.Rise, leg.Inward, S) - hip).Magnitude
				outOfReach[index] = span > leg.Reach * REACH_STEP or span < leg.Shortest + 0.1
				due[index] = behind[index] > (if moving and strides[index] then strides[index] else SETTLE)
			end

			if wasInAir then
				-- Just landed: every claw comes down quickly where it belongs.
				for index, leg in legs do
					leg.Held, leg.Down = false, nil
					leg.Stepping, leg.From, leg.FromNormal, leg.T = true, leg.Point, leg.Normal, 0
					leg.To, leg.ToNormal = targets[index], targetNormals[index]
					leg.Duration, leg.Lift = 0.07 + 0.03 * leg.Pair, 0
				end
			end

			local function step(index: number, duration: number, lift: number)
				local leg = legs[index]
				leg.Stepping, leg.From, leg.FromNormal, leg.T = true, leg.Point, leg.Normal, 0
				leg.To, leg.ToNormal = targets[index], targetNormals[index]
				leg.Duration, leg.Lift = duration, lift
			end
			if cyclic then
				-- At speed: each tripod steps when its turn comes round, unless a claw's already where it belongs.
				local before = gaitPhase
				gaitPhase = (gaitPhase + dt / period) % 1
				local firstTurn = gaitPhase < before
				local secondTurn = before < 0.5 and gaitPhase >= 0.5
				for index, leg in legs do
					if not leg.Stepping then
						local turn = if leg.Group == 1 then firstTurn else secondTurn
						if outOfReach[index] or (turn and behind[index] > SETTLE * 0.5) then
							step(index, stepTime, stepLift)
						end
					end
				end
			else
				-- Slow: the claw furthest from its spot goes first. A claw waits while the other tripod has one in the
				-- air, unless it's out of reach, and stays down a moment after landing.
				gaitPhase = 0
				local order = {}
				for index in legs do
					table.insert(order, index)
				end
				table.sort(order, function(a, b)
					return behind[a] > behind[b]
				end)
				for _, index in order do
					local leg = legs[index]
					if not leg.Stepping then
						local otherInAir = false
						for _, other in legs do
							if other.Stepping and other.Group ~= leg.Group then
								otherInAir = true
							end
						end
						local rested = clock - leg.Landed > MIN_STANCE
						if outOfReach[index] or (due[index] and rested and not otherInAir) then
							step(index, if moving then stepTime else SETTLE_TIME, if moving then stepLift else SETTLE_LIFT)
						end
					end
				end
			end
			for index, leg in legs do
				if leg.Stepping then
					leg.T = math.min(1, leg.T + dt / leg.Duration)
					if leg.T < LOCK_AT then
						-- It glides after the body's spot, rather than jumping, if that spot moves to another surface.
						local follow = smooth(TARGET_FOLLOW, dt)
						leg.To = leg.To:Lerp(targets[index], follow)
						leg.ToNormal = unit(leg.ToNormal:Lerp(targetNormals[index], follow), targetNormals[index])
					end
					local t = leg.T * leg.T * (3 - 2 * leg.T)
					local raise = unit(leg.FromNormal + leg.ToNormal + bodyUp, bodyUp)
					leg.Point = leg.From:Lerp(leg.To, t) + raise * math.sin(math.pi * leg.T) * leg.Lift
					leg.Normal = unit(leg.FromNormal:Lerp(leg.ToNormal, t), bodyUp)
					if leg.T >= 1 then
						leg.Stepping, leg.Point, leg.Normal, leg.Landed = false, leg.To, leg.ToNormal, clock
					end
				end
			end
		end
		-- A stepping claw whose arc would take it through a wall, floor or ceiling is drawn on this side of it. It's
		-- eased over, and back, so it never jumps.
		if not inAir then
			for _, leg in legs do
				local shift = Vector3.zero
				if leg.Stepping then
					local hip = (pelvisFrame * leg.Bones[1].CFrame).Position
					local wall = workspace:Raycast(hip, leg.Point - hip, rayParams)
					if wall then
						shift = wall.Position + wall.Normal * leg.Sole - leg.Point
					end
				end
				leg.Shift = if leg.Stepping then leg.Shift:Lerp(shift, smooth(45, dt)) else Vector3.zero
				leg.Point += leg.Shift
			end
		end
		wasInAir = inAir
		-- A thud as it lands from a leap.
		if wasAirborne and not airborne then
			playFrom(body, "Bang", 1.5 * vary(0.1), 0.3)
			landDip = 1
			jolt(shownPosition, 0.14)
		end
		wasAirborne = airborne
		for _, leg in legs do
			solveLeg(leg, bodyUp, bodyFront, dt)
		end

		-- Head: it looks at the nearest player, or ahead with a slow drift. The look holds, then twitches to a new
		-- angle on a quick spring. A slow tilt rolls it. The neck takes part of the turn.
		local neckBase = world(spine) * neck.CFrame
		local headPosition = (neckBase * head.CFrame).Position
		local look = unit(
			bodyFront + right * math.noise(clock * 0.2, 1.3) * 0.7 + bodyUp * (math.noise(clock * 0.2, 2.7) * 0.4 - 0.25),
			bodyFront
		)
		if target then
			look = unit(target - headPosition, look)
		end
		local angle = math.acos(math.clamp(look:Dot(bodyFront), -1, 1))
		if angle > LOOK_LIMIT then
			look = turnBetween(bodyFront, look):Lerp(CFrame.identity, 1 - LOOK_LIMIT / angle):VectorToWorldSpace(bodyFront)
		end
		twitchLeft -= dt
		if twitchLeft <= 0 then
			twitchCount += 1
			twitchLeft = TWITCH_MIN + (math.noise(twitchCount * 0.37, 4.1) + 0.5) * TWITCH_EXTRA
			twitchGoal = Vector2.new(math.noise(twitchCount * 0.71, 5.3), math.noise(twitchCount * 0.53, 6.7)) * 2 * TWITCH_ANGLE
		end
		-- A critically damped spring: quick, but never a jump.
		local twitchOffset = twitch - twitchGoal
		local twitchDecay = math.exp(-TWITCH_SPRING * dt)
		twitch = twitchGoal + (twitchOffset + (twitchSpeed + twitchOffset * TWITCH_SPRING) * dt) * twitchDecay
		twitchSpeed = (twitchSpeed - (twitchSpeed + twitchOffset * TWITCH_SPRING) * TWITCH_SPRING * dt) * twitchDecay
		local lookRight = unit(look:Cross(bodyUp), right)
		look = CFrame.fromAxisAngle(bodyUp, twitch.X):VectorToWorldSpace(CFrame.fromAxisAngle(lookRight, twitch.Y):VectorToWorldSpace(look))
		local tilt = math.noise(clock * 0.23, 8.9) * 2 * HEAD_TILT
		-- Looking straight along the body's up, as at a player right under it on the ceiling, its up can't come from
		-- there, so it comes from the body's back instead.
		local headUp = unit(onPlane(bodyUp, look), unit(onPlane(-bodyFront, look), unit(onPlane(right, look), up)))
		headUp = CFrame.fromAxisAngle(look, tilt):VectorToWorldSpace(headUp)
		local wantHead = CFrame.lookAt(Vector3.zero, look, headUp) * headLocal:Inverse()
		local finalHead = if headTurn then headTurn:Lerp(wantHead, smooth(HEAD_RATE, dt)) else wantHead
		if finalHead.XVector.X ~= finalHead.XVector.X or finalHead.YVector.Y ~= finalHead.YVector.Y then
			finalHead = wantHead -- Never let a bad number through.
		end
		headTurn = finalHead
		local restHead = (neckBase * head.CFrame).Rotation:Orthonormalize()
		local share = CFrame.identity:Lerp(finalHead * restHead:Inverse(), NECK_SHARE)
		local neckPure = neckBase.Rotation:Orthonormalize()
		turns[neck] = neckPure:Inverse() * share * neckPure
		turns[head] = (world(neck) * head.CFrame).Rotation:Orthonormalize():Inverse() * finalHead
		local headFrame = world(head)

		-- Eyes: on the player, within what an eye can turn.
		local headForward = headFrame:VectorToWorldSpace(headLocal.LookVector)
		for _, eye in eyes do
			local eyeBase = headFrame * eye.CFrame
			local eyeTurn = CFrame.identity
			if eyeTarget then
				local wanted = eyeTarget - eyeBase.Position
				local eyeAngle = math.acos(math.clamp(unit(wanted, headForward):Dot(headForward), -1, 1))
				local towards = turnBetween(headForward, wanted)
				if eyeAngle > EYE_LIMIT then
					towards = CFrame.identity:Lerp(towards, EYE_LIMIT / eyeAngle)
				end
				local eyePure = eyeBase.Rotation:Orthonormalize()
				eyeTurn = eyePure:Inverse() * towards * eyePure
			end
			turns[eye] = eyeTurn
		end

		-- Its face opens and reaches: in the kill, about to spring, on its prey, and a little whenever someone's close.
		local wantOpen, wantReach = 0, 0
		if scaring then
			-- Grab: it opens right out as it hits, and reaches at you, twitching.
			local since = os.clock() - (scareStart :: number)
			local hit = smoothstep(SCARE.Start, SCARE.Start + SCARE.Lunge, since)
			wantOpen = SCARE.Open * hit + math.noise(clock * 9, 4.4) * 0.15 * hit
			wantReach = SCARE.Reach * hit
		elseif coiled then
			wantOpen, wantReach = 0.85, 0.3
		elseif feeding then
			wantOpen, wantReach = 0.5 + jerk * 0.4, 0.5
		elseif target then
			-- Coming for someone, its face opens and reaches for them, more the closer it gets.
			local close = math.clamp(1 - nearest / (HUNGRY_RANGE * S), 0, 1)
			wantOpen, wantReach = 0.75 * close, 0.45 * close
		end
		local faceRate = smooth(if scaring then 16 else 5, dt)
		faceOpen += (wantOpen - faceOpen) * faceRate
		faceReach += (wantReach - faceReach) * faceRate
		local firm = 1

		-- Tentacles: further away, a third as often.
		if fresh then
			resetTentacles()
		end
		detailAge += dt
		if away < DETAIL_RANGE or detailAge > 0.05 then
			local step = math.min(detailAge, 0.1)
			detailAge = 0
			for _, tentacle in tentacles do
				simulateTentacle(tentacle, step, firm)
			end
		else
			for _, tentacle in tentacles do
				for _, link in tentacle.Bones do
					turns[link] = link.Transform
				end
			end
		end

		for item, turn in turns do
			item.Transform = turn
		end
	end)
end

-- Your heartbeat: one for this client, from whichever creature is closest. Silent once you're caught. And the shake
-- its weight gives your view when it's close, more the faster it's moving.
local function startHeartbeat()
	local info = Sounds.Heartbeat
	local heartbeat = Instance.new("Sound")
	heartbeat.Name = "CreatureHeartbeat"
	heartbeat.SoundId = info.Id
	heartbeat.Looped = true
	heartbeat.Volume = 0
	heartbeat.Parent = SoundService
	heartbeat:Play()
	local player = Players.LocalPlayer
	RunService.Heartbeat:Connect(function(dt: number)
		local camera = workspace.CurrentCamera
		local closest, pace = math.huge, 0
		if camera then
			for monster, position in drawnAt do
				local distance = (position - camera.CFrame.Position).Magnitude
				if distance < closest then
					closest, pace = distance, math.clamp((drawnSpeed[monster] or 0) / SKITTER_SPEED, 0, 1)
				end
			end
		end
		local near = math.clamp(1 - closest / HEART_RANGE, 0, 1)
		local caught = player:GetAttribute("Caught") == true
		if caught then
			near = 0
		end
		heartbeat.Volume += (info.Volume * 1.4 * near ^ 1.4 - heartbeat.Volume) * smooth(3, dt)
		heartbeat.PlaybackSpeed += (0.85 + 0.75 * near - heartbeat.PlaybackSpeed) * smooth(2, dt)

		kick *= math.exp(-JOLT_FADE * dt)
		local weight = math.clamp(1 - closest / TREMOR_RANGE, 0, 1)
		FirstPerson.Tremor = if caught then 0 else TREMOR * weight * weight * (0.35 + 0.65 * pace) + kick
	end)
end

function Creature.Init()
	startHeartbeat()
	-- The server makes a new one each run, as Workspace.Creature.
	local function found(item: Instance)
		if item:IsA("Model") and item.Name == "Creature" then
			task.spawn(animate, item)
		end
	end
	workspace.ChildAdded:Connect(found)
	for _, item in workspace:GetChildren() do
		found(item)
	end
end

-- The jump scare on this screen: it lunges at the camera with a scream. Grabbing, a crack and a thud as it hits.
-- view is the view it's in front of, if the caught screen holds one.
function Creature.Scare(view: CFrame?)
	scareStart = os.clock()
	scareView = view
	playFlat("Scream", vary(0.05), 1.4)
	playFlat("Roar", 0.9 * vary(0.05), 1.3)
	if GRAB then
		task.delay(SCARE.Start + SCARE.Lunge, function()
			playFlat("Crack", 0.75 * vary(0.05), 1.2)
			playFlat("Bang", 0.55 * vary(0.05), 0.8)
		end)
	end
end

-- While the caught screen moves the view (whipping round, dragged down), where the grab stays in front of. The shake
-- on top isn't in it, so the view shakes and it holds on.
function Creature.SetScareView(view: CFrame?)
	scareView = view
end

-- When its lunge lands, in seconds after the scare starts, for the caught screen's jolt.
function Creature.ScareHitTime(): number
	return SCARE.Start + SCARE.Lunge
end

return Creature
