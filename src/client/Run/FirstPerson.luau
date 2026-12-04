--[=[
	FirstPerson
	Job: Everything about being in first person except drawing your body (FirstPersonBody) and the flashlight in your
	hand (Flashlight). Movement states (walk, sprint, crouch) and the camera.

	Four rules this is built around:
	1. The mouse movement comes from the default camera, and every bit of it counts, so sensitivity never changes.
	   The view eases towards where the mouse has put it, with a very small delay. Roll goes on top, because it
	   turns the view around the axis you're already looking down.
	2. The camera's position is ours. It sits at a fixed eye point on the character's axis, so turning never
	   swings it around. The default camera sits behind the neck, which is how you end up seeing your own back.
	3. The eye moves on time, not on physics. Physics advances in whole steps, and some frames get more steps
	   than others, which reads as a stutter if the camera copies it. So the eye moves by velocity × frame time
	   and only leans gently towards the true position.
	4. Nothing writes the root's CFrame. Every write breaks the physics contacts, and the character shakes
	   whenever it's touching a wall or a door. A physics constraint turns the body instead.

	Public: FirstPerson.Init(), .SetEnabled(on), .Tremor (camera shake, set by Run/Creature when the creature's close), .Punch(degrees) kicks the field of view out for a moment, .State,
	.ShakeScale (1 normal, 0 calm, from the Camera Shake setting), .Feel (how the camera's moving, for the flashlight)
]=]

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local SharedModules = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("SharedModules")
local GameSettings = require(SharedModules:WaitForChild("GameSettings"))

local Body = require(script.Parent.FirstPersonBody)

local player = Players.LocalPlayer
local PLAYER = GameSettings.Player
local CAMERA = GameSettings.Camera

local FirstPerson = {
	Tremor = 0,
	BaseFov = CAMERA.BaseFov, -- The player's chosen field of view, from the settings menu.
	-- Camera Shake off is 0: no shake or roll, and a small bob remains so walking still reads as walking.
	ShakeScale = 1,
	Enabled = true,
	State = "Idle", -- "Idle", "Walking", "Sprinting" or "Crouching"
	-- Updated every frame. Active means the camera is first person right now. Velocity is level with the ground, relative
	-- to where you're looking: X is right, Y is up, Z is backwards.
	Feel = { Active = false, SprintBlend = 0, CrouchBlend = 0, BobPhase = 0, BobWeight = 0, Velocity = Vector3.zero },
}

local CALM_BOB = 0.35

---------------------------------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------------------------------

-- The same easing at 30 fps and 240 fps.
local function damp(speed: number, dt: number): number
	return 1 - math.exp(-speed * dt)
end

-- Shortest signed distance between two angles.
local function angleDifference(a: number, b: number): number
	return (a - b + math.pi) % (math.pi * 2) - math.pi
end

-- Runs out of room gradually. A hard clamp stops dead, and that kink is visible.
local function softLimit(value: number, limit: number): number
	return limit * math.tanh(value / limit)
end

-- A damped spring, stepped at a fixed rate so an uneven frame can't change how it behaves.
local Spring = {}
Spring.__index = Spring

local FIXED_STEP = 1 / 240
local MAX_CATCHUP = 0.1

function Spring.new(speed: number, damping: number)
	return setmetatable({
		Position = Vector3.zero,
		Velocity = Vector3.zero,
		Goal = Vector3.zero,
		Accumulator = 0,
		Speed = speed,
		Damping = damping,
	}, Spring)
end

-- Makes the spring peak `peak` studs away, then settle. Moves the velocity rather than the position,
-- because a position jump reads as a cut on screen, not as movement.
function Spring:Kick(peak: Vector3)
	local zeta = math.clamp(self.Damping, 0, 0.999)
	self.Velocity += peak * self.Speed * math.exp(zeta * math.acos(zeta) / math.sqrt(1 - zeta * zeta))
end

function Spring:Update(dt: number): Vector3
	self.Accumulator = math.min(self.Accumulator + dt, MAX_CATCHUP)
	while self.Accumulator >= FIXED_STEP do
		self.Accumulator -= FIXED_STEP
		local displacement = self.Position - self.Goal
		local acceleration = -self.Speed * self.Speed * displacement - 2 * self.Damping * self.Speed * self.Velocity
		self.Velocity += acceleration * FIXED_STEP
		self.Position += self.Velocity * FIXED_STEP
	end
	return self.Position
end

function Spring:Reset()
	self.Position = Vector3.zero
	self.Velocity = Vector3.zero
	self.Goal = Vector3.zero
end

---------------------------------------------------------------------------------------------------
-- State
---------------------------------------------------------------------------------------------------

local humanoid: Humanoid? = nil
local moveDirection = Vector3.zero
local forwardMove = 0
local grounded = true
local climbing = false
local airTime = 0
local peakFall = 0
local launched = false
local lastPosition: Vector3? = nil
local sprintHeld = false
local crouchHeld = false
local exertion = 0

local inertiaSpring = Spring.new(CAMERA.InertiaSpeed, CAMERA.InertiaDamping)
local tiltSpring = Spring.new(CAMERA.StrafeRollSpeed, CAMERA.StrafeRollDamping)
local jumpSpring = Spring.new(CAMERA.LandSpringSpeed, CAMERA.LandSpringDamping)

local eyeBase = Vector3.zero
local hasEyeBase = false
local pacedDt = 1 / 60
local eyePull = 0
local smoothVelocity = Vector3.zero
local hasVelocity = false
local flatLook = Vector3.new(0, 0, -1)
local lagYaw, lagPitch, hasLag = 0, 0, false
local shownYaw, shownPitch, goalYaw, goalPitch, hasLook = 0, 0, 0, 0, false
local groundSpeed = 0
local bobPhase, bobWeight = 0, 0
local idlePhase, breathPhase = 0, 0
local crouchBlend = 0
local alignUntil = 0 -- Until this time, point the camera where a new character faces.
local airFloat = 0
local fovPunch = 0

local yawAlign: AlignOrientation? = nil

local eyeCast = RaycastParams.new()
eyeCast.FilterType = Enum.RaycastFilterType.Exclude
eyeCast.RespectCanCollide = true
eyeCast.CollisionGroup = "RunPlayers" -- So other players, who you walk through, don't push the camera around.

-- Drops everything that trails, so a respawn doesn't read as very fast movement.
local function resetFeel()
	hasEyeBase = false
	hasVelocity = false
	hasLag = false
	hasLook = false
	bobWeight = 0
	groundSpeed = 0
	airFloat = 0
	fovPunch = 0
	eyePull = 0
	inertiaSpring:Reset()
	tiltSpring:Reset()
	jumpSpring:Reset()
end

---------------------------------------------------------------------------------------------------
-- Movement
---------------------------------------------------------------------------------------------------

-- A room can slow everyone down while they're in it (Crumble Path does): its pace, from the RoomPace attribute the
-- server puts on your character. No sprinting there, and walking at that pace.
local function roomPace(): number?
	local character = Players.LocalPlayer.Character
	local pace = character and character:GetAttribute("RoomPace")
	return if type(pace) == "number" then pace else nil
end

local function canSprint(): boolean
	if not sprintHeld or crouchHeld or moveDirection.Magnitude < 0.1 or roomPace() then
		return false
	end
	return not PLAYER.SprintNeedsForward or forwardMove >= PLAYER.SprintMinForward
end

local function resolveState(): string
	if crouchHeld then
		return "Crouching"
	elseif canSprint() then
		return "Sprinting"
	elseif moveDirection.Magnitude > 0.1 then
		return "Walking"
	end
	return "Idle"
end

local function targetSpeed(character: Instance): number
	-- For testing: a SpeedOverride attribute on the character wins until the next respawn.
	local override = character:GetAttribute("SpeedOverride")
	if override then
		return override
	elseif FirstPerson.State == "Crouching" then
		return PLAYER.CrouchSpeed
	elseif roomPace() and FirstPerson.State ~= "Idle" then
		return math.min(roomPace() :: number, PLAYER.WalkSpeed)
	elseif launched then
		return PLAYER.WalkSpeed
	elseif FirstPerson.State == "Sprinting" then
		return PLAYER.SprintSpeed
	elseif FirstPerson.State == "Walking" then
		return PLAYER.WalkSpeed
	end
	-- Resting here is what gives a first step some weight. Stopping stays instant, for precise platforming.
	return PLAYER.StartSpeed
end

local function onLanded(strength: number)
	jumpSpring:Kick(Vector3.new(0, -CAMERA.LandDip * strength, 0))
	fovPunch += CAMERA.LandFov * strength
	-- A little roll, to whichever side the last step was on, so no two landings look the same.
	local side = if math.floor(bobPhase) % 2 == 0 then 1 else -1
	tiltSpring:Kick(Vector3.new(0, 0, side * CAMERA.LandRoll * strength))
end

-- Roblox's Animate script plays the legs faster the faster you go, which looks frantic at a sprint. It sets the speed in
-- the physics step, so doing this after that step means the capped speed is the one that gets drawn.
local function capRunAnimation(humanoid: Humanoid)
	local animator = humanoid:FindFirstChildOfClass("Animator")
	if not animator then
		return
	end
	for _, track in animator:GetPlayingAnimationTracks() do
		if (track.Name == "RunAnim" or track.Name == "WalkAnim") and track.Speed > PLAYER.RunAnimationMax then
			track:AdjustSpeed(PLAYER.RunAnimationMax)
		end
	end
end

local function updateMovement(dt: number)
	local current = humanoid
	local root = current and current.RootPart
	if not current or not root or not FirstPerson.Enabled then
		FirstPerson.State = "Idle"
		moveDirection = Vector3.zero
		forwardMove = 0
		lastPosition = nil
		return
	end
	local position = root.Position
	local velocity = root.AssemblyLinearVelocity

	-- A teleport isn't a landing, however fast the fall before it was.
	if lastPosition and (position - lastPosition).Magnitude > CAMERA.EyeSnapDistance + velocity.Magnitude * dt then
		airTime = 0
		peakFall = 0
	end
	lastPosition = position

	-- Landing is read from the floor here, not from the Landed state. That state can arrive after the
	-- floor is back, by when the fall has already been forgotten.
	local wasGrounded = grounded
	climbing = current:GetState() == Enum.HumanoidStateType.Climbing
	grounded = current.FloorMaterial ~= Enum.Material.Air or climbing
	if grounded then
		if not wasGrounded and airTime >= CAMERA.LandMinAirTime then
			local range = CAMERA.LandMaxFallSpeed - CAMERA.LandMinFallSpeed
			local strength = math.clamp((peakFall - CAMERA.LandMinFallSpeed) / range, 0, 1)
			if strength > 0 then
				onLanded(strength)
			end
		end
		airTime = 0
		peakFall = 0
		launched = false
	else
		airTime += dt
		peakFall = math.max(peakFall, -velocity.Y)
		-- Faster upwards than any jump: a bounce pad. A launch carries you walking distance, so the
		-- pads stay as far apart as they should be.
		if velocity.Y > math.sqrt(2 * workspace.Gravity * PLAYER.JumpHeight) * 1.15 then
			launched = true
		end
	end

	moveDirection = current.MoveDirection
	forwardMove = if moveDirection.Magnitude > 0.1 then moveDirection:Dot(flatLook) else 0
	FirstPerson.State = resolveState()

	-- Eased rather than set, so a sprint has weight to it.
	local character = current.Parent :: Instance
	current.WalkSpeed += (targetSpeed(character) - current.WalkSpeed) * damp(PLAYER.SpeedEase, dt)
	capRunAnimation(current)

	-- A long sprint leaves you breathing harder for a while.
	if FirstPerson.State == "Sprinting" then
		exertion = math.min(exertion + dt * CAMERA.ExertionRise, 1)
	else
		exertion = math.max(exertion - dt * CAMERA.ExertionFall, 0)
	end
end

---------------------------------------------------------------------------------------------------
-- Camera
---------------------------------------------------------------------------------------------------

-- A yaw-only copy of the camera, level with the ground. Every physical reaction is measured in here.
-- In the camera's own frame, looking up would leak forward speed into the vertical axis.
local function flatFrame(camera: Camera): CFrame
	local look = camera.CFrame.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	-- Looking straight up or down leaves nothing to flatten, so hold the last good heading.
	if flat.Magnitude > 1e-3 then
		flatLook = flat.Unit
	end
	return CFrame.lookAt(Vector3.zero, flatLook)
end

-- The smooth path the eye rides on: rule 3 at the top of this file. On the ground, height ignores velocity
-- and simply eases, which rounds off small steps and floor seams. In the air and on ladders it tracks velocity
-- like the rest.
local function updateEyeBase(root: BasePart, lookY: number, dt: number): Vector3
	local position = root.Position
	if not hasEyeBase or (position - eyeBase).Magnitude > CAMERA.EyeSnapDistance then
		hasEyeBase = true
		eyeBase = position
		return eyeBase
	end
	local onFloor = grounded and not climbing
	local velocity = root.AssemblyLinearVelocity
	local predicted = eyeBase + Vector3.new(velocity.X, if onFloor then 0 else velocity.Y, velocity.Z) * pacedDt
	local follow = damp(CAMERA.EyeFollow, dt)
	local followY = damp(if onFloor then CAMERA.EyeStepFollow else CAMERA.EyeAirFollow, dt)
	local gap = position - predicted
	eyeBase = predicted + Vector3.new(gap.X * follow, gap.Y * followY, gap.Z * follow)

	-- However uneven things get, the eye never strays far from the body.
	local lag = eyeBase - position
	if lag.Magnitude > CAMERA.EyeMaxLag then
		eyeBase = position + lag.Unit * CAMERA.EyeMaxLag
	end

	-- Your body moves with physics, so it would shake against a smooth eye. It's right below you and the floor is
	-- far away, so once you look down far enough to see it, the eye locks to the body instead.
	local lock = math.clamp((-lookY - CAMERA.EyeLockStart) / (CAMERA.EyeLockFull - CAMERA.EyeLockStart), 0, 1)
	if lock > 0 then
		eyeBase = eyeBase:Lerp(position, lock * lock * (3 - 2 * lock))
	end
	return eyeBase
end

-- The eye can sit above the character's collision box, so it could otherwise poke through a ceiling or a low
-- beam. It pulls in the moment something is in the way, and eases back out once it's clear.
local function clearOfWorld(root: BasePart, eye: Vector3, dt: number): Vector3
	local origin = root.Position + Vector3.new(0, 0.5, 0)
	local toEye = eye - origin
	local distance = toEye.Magnitude
	if distance < 1e-3 then
		return eye
	end
	local hit = workspace:Spherecast(origin, CAMERA.EyeRadius, toEye, eyeCast)
	local needed = if hit then distance - hit.Distance else 0
	eyePull = math.max(needed, eyePull * (1 - damp(CAMERA.EyePullRelease, dt)))
	if eyePull <= 1e-3 then
		return eye
	end
	return origin + toEye.Unit * math.max(distance - eyePull, 0)
end

-- Eases the view towards where the mouse has put it. The default camera starts each frame from what was shown last frame
-- and adds the mouse to that, so the difference is this frame's mouse movement. It's added to a goal rather than thrown
-- away, so a full swipe always turns the same amount and only arrives a moment later.
local function smoothLook(camera: Camera, snap: boolean, dt: number)
	local look = camera.CFrame.LookVector
	local yaw = math.atan2(-look.X, -look.Z)
	local pitch = math.asin(math.clamp(look.Y, -1, 1))
	if snap or not hasLook then
		hasLook = true
		shownYaw, shownPitch, goalYaw, goalPitch = yaw, pitch, yaw, pitch
		return
	end
	local limit = math.rad(CAMERA.LookPitchLimit)
	goalYaw += angleDifference(yaw, shownYaw)
	goalPitch = math.clamp(goalPitch + pitch - shownPitch, -limit, limit)
	local alpha = damp(CAMERA.LookFollow, dt)
	shownYaw += angleDifference(goalYaw, shownYaw) * alpha
	shownPitch += (goalPitch - shownPitch) * alpha
	camera.CFrame = CFrame.new(camera.CFrame.Position) * CFrame.fromEulerAnglesYXZ(shownPitch, shownYaw, 0)
end

-- Velocity in the flat frame, filtered. X is right, Y is up, Z is backwards.
local function updateVelocity(frame: CFrame, root: BasePart, dt: number): Vector3
	local localVelocity = frame:VectorToObjectSpace(root.AssemblyLinearVelocity)
	if not hasVelocity then
		hasVelocity = true
		smoothVelocity = localVelocity
		return localVelocity
	end
	smoothVelocity = smoothVelocity:Lerp(localVelocity, damp(CAMERA.VelocitySmoothing, dt))
	return smoothVelocity
end

-- How far a lagged copy of the look direction trails the real one, used as a small position offset.
-- A trailing value is smooth by nature. Mouse deltas arrive in uneven chunks and would jitter.
local function updateSway(camera: Camera, dt: number): Vector2
	local look = camera.CFrame.LookVector
	local yaw = math.atan2(look.X, look.Z)
	local pitch = math.asin(math.clamp(look.Y, -1, 1))
	if not hasLag then
		hasLag = true
		lagYaw, lagPitch = yaw, pitch
		return Vector2.zero
	end
	local alpha = damp(CAMERA.SwayLagSpeed, dt)
	lagYaw += angleDifference(yaw, lagYaw) * alpha
	lagPitch += (pitch - lagPitch) * alpha
	return Vector2.new(
		softLimit(-angleDifference(yaw, lagYaw) * CAMERA.SwayStrength, CAMERA.SwayMax),
		softLimit(-(pitch - lagPitch) * CAMERA.SwayStrength, CAMERA.SwayMax)
	)
end

-- Footsteps per second. Sub-linear on purpose: a sprint is a longer stride more than a faster one.
local function cadenceFor(speed: number): number
	local ratio = math.max(speed, 0) / PLAYER.WalkSpeed
	return math.min(CAMERA.BobWalkCadence * ratio ^ CAMERA.BobCadenceCurve, CAMERA.BobMaxCadence)
end

local function updateBob(localVelocity: Vector3, dt: number)
	local rawSpeed = Vector2.new(localVelocity.X, localVelocity.Z).Magnitude
	groundSpeed += (rawSpeed - groundSpeed) * damp(10, dt)

	local wantsBob = grounded and moveDirection.Magnitude > 0.1 and groundSpeed > 1
	local weightGoal = if wantsBob then math.clamp(groundSpeed / PLAYER.WalkSpeed, 0, 1) else 0
	bobWeight += (weightGoal - bobWeight) * damp(CAMERA.BobBlendSpeed, dt)

	if wantsBob then
		-- Counted in whole footsteps, so changing speed never jumps the bob's position.
		bobPhase += cadenceFor(groundSpeed) * dt
	end
	idlePhase += dt * CAMERA.IdleFrequency
	breathPhase += dt * CAMERA.BreathFrequency * (1 + CAMERA.ExertionBreathRate * exertion)
end

-- The shudder while the creature's close. math.noise keeps it smooth instead of a per-frame buzz.
local function shakeOffset(): Vector3
	local shake = FirstPerson.Tremor * FirstPerson.ShakeScale
	if shake <= 0 then
		return Vector3.zero
	end
	local t = os.clock() * CAMERA.ShakeSpeed
	return Vector3.new(math.noise(t, 0.5) * shake, math.noise(0.5, t) * shake, 0)
end

local function updateFeel(camera: Camera, current: Humanoid, root: BasePart, dt: number)
	-- Frame times wobble by a millisecond or two even when the screen is steady, so the eye advances by an
	-- averaged one.
	pacedDt += (dt - pacedDt) * CAMERA.FramePacing

	-- On spawn the camera has whatever heading it last had. So for a moment it runs the other way round
	-- and the camera is pointed where the character faces. The default camera carries on from there.
	local aligning = os.clock() < alignUntil
	if aligning then
		local facing = root.CFrame.LookVector * Vector3.new(1, 0, 1)
		if facing.Magnitude > 1e-3 then
			local position = camera.CFrame.Position
			camera.CFrame = CFrame.lookAt(position, position + facing.Unit)
		end
	end

	smoothLook(camera, aligning, dt)

	local frame = flatFrame(camera)
	local rotation = camera.CFrame.Rotation

	-- The body turns to face the camera. Yaw only. Not on a ladder, because the humanoid has to keep facing it.
	if yawAlign then
		yawAlign.Enabled = not aligning and not climbing and not root.Anchored
		yawAlign.CFrame = CFrame.lookAt(Vector3.zero, flatLook)
	end

	local base = updateEyeBase(root, rotation.LookVector.Y, dt)
	local localVelocity = updateVelocity(frame, root, dt)

	local crouchGoal = if FirstPerson.State == "Crouching" then 1 else 0
	crouchBlend += (crouchGoal - crouchBlend) * damp(CAMERA.CrouchEase, dt)
	local crouchDrop = crouchBlend * CAMERA.CrouchDrop

	-- Inertia: the camera trails the velocity, which gives starting and stopping some weight.
	inertiaSpring.Goal = Vector3.new(
		softLimit(-localVelocity.X * CAMERA.InertiaAmount, CAMERA.InertiaMax),
		0,
		softLimit(-localVelocity.Z * CAMERA.InertiaAmount, CAMERA.InertiaMax)
	)

	-- Lean into a strafe.
	local lateral = math.clamp(localVelocity.X / PLAYER.WalkSpeed, -1, 1)
	tiltSpring.Goal = Vector3.new(0, 0, -lateral * CAMERA.StrafeRoll)

	-- The weightless part of a jump: low as you rise, floating up as the fall builds.
	local floatGoal = 0
	if not grounded then
		floatGoal = softLimit(-localVelocity.Y * CAMERA.AirFloat, CAMERA.AirFloatMax)
	end
	airFloat += (floatGoal - airFloat) * damp(CAMERA.AirFloatSpeed, dt)

	fovPunch -= fovPunch * damp(CAMERA.FovPunchDecay, dt)

	local inertia = inertiaSpring:Update(dt)
	local tilt = tiltSpring:Update(dt)
	local jump = jumpSpring:Update(dt)

	updateBob(localVelocity, dt)

	local sprintBlend = math.clamp((groundSpeed - PLAYER.WalkSpeed) / (PLAYER.SprintSpeed - PLAYER.WalkSpeed), 0, 1)
	local moveBlend = math.clamp(groundSpeed / PLAYER.WalkSpeed, 0, 1)

	-- Field of view follows your real speed rather than snapping between states.
	local fovGoal = FirstPerson.BaseFov
		+ CAMERA.MoveFov * moveBlend
		+ CAMERA.SprintFov * sprintBlend
		+ CAMERA.CrouchFov * crouchBlend
		+ fovPunch
	camera.FieldOfView += (fovGoal - camera.FieldOfView) * damp(CAMERA.FovEase, dt)

	-- Bob. Up and down once per step, side to side once per stride, which is what reads as walking.
	local amplitude = CAMERA.BobAmplitude
		* bobWeight
		* (1 + (CAMERA.BobSprintScale - 1) * sprintBlend)
		* (CALM_BOB + (1 - CALM_BOB) * FirstPerson.ShakeScale)
	local stepAngle = bobPhase * math.pi * 2
	local bobY = math.sin(stepAngle) * amplitude
	local bobX = math.sin(stepAngle * 0.5) * amplitude * CAMERA.BobLateralScale

	-- Idle figure eight, faded in as the bob fades out.
	local idleWeight = math.max(1 - bobWeight, 0)
	local idleAngle = idlePhase * math.pi * 2
	local idleX = math.sin(idleAngle) * CAMERA.IdleSway * idleWeight
	local idleY = math.sin(idleAngle * 2) * CAMERA.IdleBob * idleWeight
	local idleRoll = math.sin(idleAngle * 0.5) * CAMERA.IdleRoll * idleWeight

	-- Breathing. The second harmonic makes the rise quicker than the fall, so it doesn't feel mechanical.
	local breathAngle = breathPhase * math.pi * 2
	local breathWave = math.sin(breathAngle) + 0.22 * math.sin(breathAngle * 2)
	local breathDepth = idleWeight * (1 + CAMERA.ExertionBreathDepth * exertion)
	local breathY = breathWave * CAMERA.BreathAmplitude * breathDepth
	local breathX = math.sin(breathAngle - 0.6) * CAMERA.BreathSway * breathDepth

	local sway = updateSway(camera, dt)

	-- Built in the flat frame and converted once, so eye height stays vertical and inertia stays
	-- horizontal wherever you look. Sway and shake belong to the view, so they're added after.
	local flatOffset = Vector3.new(
		inertia.X + bobX + idleX + breathX,
		CAMERA.EyeHeight - crouchDrop - CAMERA.SprintEyeDrop * sprintBlend + bobY + idleY + breathY + jump.Y + airFloat,
		inertia.Z
	)
	local viewOffset = Vector3.new(sway.X, sway.Y, 0) + shakeOffset()
	local eye = base + frame:VectorToWorldSpace(flatOffset) + rotation:VectorToWorldSpace(viewOffset)
	eye = clearOfWorld(root, eye, dt)

	local roll = (tilt.Z - bobX * CAMERA.BobRoll + idleRoll - sway.X * CAMERA.TurnRoll) * FirstPerson.ShakeScale
	camera.CFrame = CFrame.new(eye) * rotation * CFrame.Angles(0, 0, math.rad(roll))

	-- The body hangs behind the eye and moves with it across the ground. Only a crouch moves it up and down: a
	-- landing dips your view, not your feet.
	local torsoAt = root.CFrame:VectorToObjectSpace(
		frame:VectorToWorldSpace(Vector3.new(flatOffset.X, 0, flatOffset.Z + CAMERA.BodyBehind))
	)
	Body.Place(root, torsoAt.X, torsoAt.Z, crouchDrop, dt)
	Body.UpdateVisibility(current.Parent :: Model, eye)

	local feel = FirstPerson.Feel
	feel.Active = true
	feel.SprintBlend = sprintBlend
	feel.CrouchBlend = crouchBlend
	feel.BobPhase = bobPhase
	feel.BobWeight = bobWeight
	feel.Velocity = localVelocity
end

---------------------------------------------------------------------------------------------------
-- Setup
---------------------------------------------------------------------------------------------------

local function onRender(dt: number)
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	local current = humanoid
	local root = current and current.RootPart
	if FirstPerson.Enabled and camera.CameraType == Enum.CameraType.Custom and current and root and current.Health > 0 then
		updateFeel(camera, current, root, dt)
	else
		FirstPerson.Feel.Active = false
		hasLook = false
		Body.Release()
		if yawAlign then
			yawAlign.Enabled = false
		end
		camera.FieldOfView += (FirstPerson.BaseFov - camera.FieldOfView) * damp(CAMERA.FovEase, dt)
	end
end

local function onCharacter(character: Model)
	resetFeel()
	alignUntil = os.clock() + CAMERA.SpawnAlignSeconds
	crouchHeld = false
	sprintHeld = false
	crouchBlend = 0
	exertion = 0
	grounded = true
	climbing = false
	launched = false
	airTime = 0
	peakFall = 0
	lastPosition = nil

	Body.Bind(character)
	eyeCast.FilterDescendantsInstances = { character }

	local newHumanoid = character:WaitForChild("Humanoid", 5) :: Humanoid?
	if not newHumanoid or player.Character ~= character then
		return
	end
	humanoid = newHumanoid
	newHumanoid.CameraOffset = Vector3.zero
	-- Otherwise the humanoid turns towards the way it moves, which fights the camera heading.
	newHumanoid.AutoRotate = false

	local root = character:WaitForChild("HumanoidRootPart", 5)
	if root then
		local attachment = Instance.new("Attachment")
		attachment.Name = "FirstPersonYaw"
		attachment.Parent = root
		local align = Instance.new("AlignOrientation")
		align.Name = "FirstPersonYaw"
		align.Mode = Enum.OrientationAlignmentMode.OneAttachment
		align.Attachment0 = attachment
		align.RigidityEnabled = true
		align.Enabled = false
		align.Parent = root
		yawAlign = align
	end

	newHumanoid.StateChanged:Connect(function(_, new: Enum.HumanoidStateType)
		if new == Enum.HumanoidStateType.Jumping then
			jumpSpring:Kick(Vector3.new(0, -CAMERA.JumpDip, 0))
			fovPunch += CAMERA.JumpFov
		end
	end)
	newHumanoid.Died:Connect(function()
		if humanoid == newHumanoid then
			humanoid = nil
		end
	end)
end

-- A sprint press. Sprinting from a crouch stands you up and sprints, on every device, at the owner's request.
-- A toggle press otherwise switches sprint on or off.
local function pressSprint(toggle: boolean)
	if crouchHeld then
		crouchHeld = false
		sprintHeld = true
	elseif toggle then
		sprintHeld = not sprintHeld
	else
		sprintHeld = true
	end
end

-- Left Shift is held. A gamepad stick click and the phone button toggle, because holding them
-- ties up a thumb that's needed for steering.
local function onSprintAction(_: string, inputState: Enum.UserInputState, input: InputObject)
	local isShift = input.KeyCode == Enum.KeyCode.LeftShift
	if inputState == Enum.UserInputState.Begin then
		pressSprint(not isShift)
	elseif isShift then
		sprintHeld = false
	end
	return Enum.ContextActionResult.Pass
end

-- The Crouch setting picks: each press crouches or stands, or it crouches only while held. Crouching switches sprint
-- off, on every device, at the owner's request, just as sprinting stands you up.
local function pressCrouch(down: boolean)
	if FirstPerson.CrouchHold then
		crouchHeld = down
	elseif down then
		crouchHeld = not crouchHeld
	end
	if crouchHeld then
		sprintHeld = false
	end
end

local function onCrouchAction(_: string, inputState: Enum.UserInputState, _input: InputObject)
	pressCrouch(inputState == Enum.UserInputState.Begin)
	return Enum.ContextActionResult.Pass
end

-- The phone buttons in MobileControls. Sprint toggles, like the stick click, and
-- crouch follows the Crouch setting, like C.
function FirstPerson.TouchSprint(down: boolean)
	if down then
		pressSprint(true)
	end
end

function FirstPerson.TouchCrouch(down: boolean)
	pressCrouch(down)
end

-- Whether sprint and crouch are switched on, for the phone buttons to show.
function FirstPerson.SprintOn(): boolean
	return sprintHeld
end

function FirstPerson.CrouchOn(): boolean
	return crouchHeld
end

-- Changing it stands you up, so a crouch from the other way never sticks.
function FirstPerson.SetCrouchHold(on: boolean)
	FirstPerson.CrouchHold = on
	crouchHeld = false
end

-- Kicks the field of view wider by this many degrees. It eases back on its own.
function FirstPerson.Punch(degrees: number)
	fovPunch = math.min(fovPunch + degrees, 12)
end

function FirstPerson.SetEnabled(on: boolean)
	if on and not FirstPerson.Enabled then
		resetFeel()
	end
	FirstPerson.Enabled = on
end

function FirstPerson.Init()
	-- One place covers keyboard and gamepad, and it stays quiet while typing. The phone buttons are our own
	-- (UI/Panels/MobileControls) while that switch is on. Off, Roblox's standard action buttons come back.
	local robloxButtons = not GameSettings.UI.MobileControls
	ContextActionService:BindAction("FirstPersonSprint", onSprintAction, robloxButtons, Enum.KeyCode.LeftShift, Enum.KeyCode.ButtonL3)
	ContextActionService:BindAction("FirstPersonCrouch", onCrouchAction, robloxButtons, Enum.KeyCode.C, Enum.KeyCode.ButtonB)
	if robloxButtons then
		ContextActionService:SetTitle("FirstPersonSprint", "RUN")
		ContextActionService:SetTitle("FirstPersonCrouch", "DUCK")
		require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("TouchButtons")).Arrange({
			Above = "FirstPersonSprint",
			Left = "FirstPersonCrouch",
		})
	end
	UserInputService.WindowFocusReleased:Connect(function()
		-- The key-up never arrives if the window lost focus, so sprint would stick.
		if not UserInputService.TouchEnabled then
			sprintHeld = false
		end
	end)

	Body.Init()
	RunService.Heartbeat:Connect(updateMovement)
	RunService:BindToRenderStep("FirstPersonFeel", Enum.RenderPriority.Camera.Value + 1, onRender)

	player.CharacterAdded:Connect(onCharacter)
	if player.Character then
		task.spawn(onCharacter, player.Character)
	end
end

return FirstPerson
