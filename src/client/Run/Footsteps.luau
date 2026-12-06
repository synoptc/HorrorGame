--[=[
	Footsteps
	Job: Every player's footsteps, on every screen: the owner's step sound (Sounds.Footstep), from each character's
	root part, so you hear your teammates where they are. Each character has just two step sounds, a left and a right,
	made once and played again for every step: never a new sound per step, and never more than one pair per player.
	A step plays the moment the character's walk or run animation puts a foot down (owner, 2026-12-06: they were so
	slow they "occur every like 3-4 steps ... make it match"), so the sound lands on every step you see, at any speed:
	about 4 a second walking and 5 running, measured. Running, each step is also quicker, higher and louder; crouched
	or slowed, lower and quieter. Each step is a touch higher or lower than the last, so it never sounds like a loop.
	A character without those animations steps at a rate worked out from its speed instead.
	Landing from a jump or a fall thuds with the same sound, both feet at once, lower and louder the harder the fall.
	Roblox's own running and landing sounds are silenced, so nothing plays twice.
	Numbers are in GameSettings.Sound.Footsteps.
	Public: Footsteps.Init()
]=]

local ContentProvider = game:GetService("ContentProvider")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local SharedModules = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("SharedModules")
local GameSettings = require(SharedModules:WaitForChild("GameSettings"))
local QuickFunctions = require(SharedModules:WaitForChild("QuickFunctions"))
local Sounds = require(SharedModules:WaitForChild("Sounds"))

local STEPS = GameSettings.Sound.Footsteps
local PLAYER = GameSettings.Player
local STEP = Sounds.Footstep

local Footsteps = {}

-- Roblox's own character sounds (RbxCharacterSounds) that these replace, by name.
local REPLACED = { Running = true, Landing = true }

-- Standing on something: a step can land.
local GROUNDED = {
	[Enum.HumanoidStateType.Running] = true,
	[Enum.HumanoidStateType.RunningNoPhysics] = true,
	[Enum.HumanoidStateType.Landed] = true,
}

-- The walk and run animations, whose feet the steps follow.
local LOCOMOTION: { [string]: boolean } = {}
for _, name in STEPS.Animations do
	LOCOMOTION[name] = true
end

type Walker = {
	Humanoid: Humanoid,
	Root: BasePart,
	Feet: { Sound },
	Next: number, -- Which foot steps next.
	Speed: number, -- Smoothed speed along the ground, in studs a second.
	FallSpeed: number, -- The fastest it's fallen since it left the ground.
	Tracks: { AnimationTrack }, -- Its walk and run animations now playing.
	LastTrack: AnimationTrack?, -- The one leading last frame,
	LastPhase: number?, -- and how far through its cycle it was, from 0 to 1.
	Phase: number, -- Without the animations: counts steps, one each time it passes a whole number.
}

local walkers: { [Model]: Walker } = {}

local function lerp(a: number, b: number, k: number): number
	return a + (b - a) * k
end

-- Pitch and loudness at a speed: quicker and louder running, lower and quieter crouched.
local function feel(speed: number): (number, number)
	if speed >= PLAYER.WalkSpeed then
		local k = math.clamp((speed - PLAYER.WalkSpeed) / (PLAYER.SprintSpeed - PLAYER.WalkSpeed), 0, 1)
		return lerp(STEPS.WalkPitch, STEPS.SprintPitch, k), lerp(1, STEPS.SprintVolume, k)
	end
	local k = math.clamp((speed - PLAYER.CrouchSpeed) / (PLAYER.WalkSpeed - PLAYER.CrouchSpeed), 0, 1)
	return lerp(STEPS.CrouchPitch, STEPS.WalkPitch, k), lerp(STEPS.CrouchVolume, 1, k)
end

local function newFoot(root: BasePart, name: string): Sound
	local sound = Instance.new("Sound")
	sound.Name = name
	sound.SoundId = STEP.Id
	sound.Volume = STEP.Volume
	sound.RollOffMode = Enum.RollOffMode.InverseTapered
	sound.RollOffMinDistance = STEPS.RollOffMin
	sound.RollOffMaxDistance = STEPS.RollOffMax
	sound.Parent = root
	return sound
end

local function step(walker: Walker)
	local pitch, volume = feel(walker.Speed)
	local sound = walker.Feet[walker.Next]
	walker.Next = 3 - walker.Next
	sound.PlaybackSpeed = pitch * (1 + STEPS.PitchJitter * (QuickFunctions.RandomFloat() * 2 - 1))
	sound.Volume = STEP.Volume * volume
	sound.TimePosition = 0
	sound:Play()
end

-- Both feet at once, lower and louder the harder the fall.
local function land(walker: Walker, fallSpeed: number)
	local LAND = STEPS.Land
	if fallSpeed < LAND.MinFall then
		return
	end
	local k = math.clamp((fallSpeed - LAND.MinFall) / (LAND.MaxFall - LAND.MinFall), 0, 1)
	local volume = lerp(LAND.MinVolume, LAND.MaxVolume, k)
	for index, sound in walker.Feet do
		sound.PlaybackSpeed = LAND.Pitch * (if index == 1 then 1 else 0.88)
		sound.Volume = STEP.Volume * volume
		sound.TimePosition = 0
		sound:Play()
	end
end

-- Whether going from one point of a cycle to another passed a foot coming down, allowing for the cycle starting over.
local function passed(from: number, to: number, footfall: number): boolean
	if to >= from then
		return from < footfall and footfall <= to
	end
	return from < footfall or footfall <= to
end

-- Roblox's own sound, silenced for good: kept, so its script carries on happily, just never heard.
local function silence(item: Instance)
	if item:IsA("Sound") and REPLACED[item.Name] then
		item.Volume = 0
		item:GetPropertyChangedSignal("Volume"):Connect(function()
			if item.Volume ~= 0 then
				item.Volume = 0
			end
		end)
	end
end

-- A walk or run animation starting: followed until it stops. Roblox's animation script makes new ones as it switches,
-- so stopped ones are let go.
local function follow(walker: Walker, animation: AnimationTrack)
	local name = animation.Name
	if not (LOCOMOTION[name] or (animation.Animation and LOCOMOTION[animation.Animation.Name])) then
		return
	end
	if table.find(walker.Tracks, animation) then
		return
	end
	table.insert(walker.Tracks, animation)
	animation.Stopped:Once(function()
		local index = table.find(walker.Tracks, animation)
		if index then
			table.remove(walker.Tracks, index)
		end
	end)
end

local function track(character: Model)
	local humanoid = character:WaitForChild("Humanoid", 10) :: Humanoid?
	local root = character:WaitForChild("HumanoidRootPart", 10) :: BasePart?
	if not humanoid or not root or walkers[character] then
		return
	end
	for _, item in root:GetChildren() do
		silence(item)
	end
	root.ChildAdded:Connect(silence)
	local walker: Walker = {
		Humanoid = humanoid,
		Root = root,
		Feet = { newFoot(root, "StepLeft"), newFoot(root, "StepRight") },
		Next = 1,
		Speed = 0,
		FallSpeed = 0,
		Tracks = {},
		LastTrack = nil,
		LastPhase = nil,
		Phase = STEPS.FirstStep,
	}
	walkers[character] = walker
	humanoid.StateChanged:Connect(function(old: Enum.HumanoidStateType, new: Enum.HumanoidStateType)
		if new == Enum.HumanoidStateType.Freefall then
			walker.FallSpeed = 0
		elseif old == Enum.HumanoidStateType.Freefall and GROUNDED[new] then
			land(walker, walker.FallSpeed)
			walker.FallSpeed = 0
		end
	end)
	local animator = humanoid:FindFirstChildOfClass("Animator") or humanoid:WaitForChild("Animator", 5)
	if animator and animator:IsA("Animator") then
		animator.AnimationPlayed:Connect(function(playing: AnimationTrack)
			follow(walker, playing)
		end)
		for _, playing in animator:GetPlayingAnimationTracks() do
			follow(walker, playing)
		end
	end
	character.AncestryChanged:Connect(function()
		if not character:IsDescendantOf(workspace) then
			walkers[character] = nil
		end
	end)
end

local function watchPlayer(player: Player)
	player.CharacterAdded:Connect(track)
	if player.Character then
		task.spawn(track, player.Character)
	end
end

local function update(dt: number)
	local smooth = math.clamp(dt * 10, 0, 1)
	for _, walker in walkers do
		local humanoid = walker.Humanoid
		if humanoid.Health <= 0 then
			continue
		end
		local velocity = walker.Root.AssemblyLinearVelocity
		walker.Speed += (Vector2.new(velocity.X, velocity.Z).Magnitude - walker.Speed) * smooth
		local state = humanoid:GetState()
		if state == Enum.HumanoidStateType.Freefall then
			walker.FallSpeed = math.max(walker.FallSpeed, -velocity.Y)
		end
		local moving = GROUNDED[state] and walker.Speed > STEPS.MinSpeed
		-- The walk or run animation that's showing most: a step each time it puts a foot down. It's followed even while
		-- the character's too slow or off the ground to step, so the very first step after setting off isn't missed.
		local lead: AnimationTrack? = nil
		local weight = STEPS.MinWeight
		for _, playing in walker.Tracks do
			if playing.IsPlaying and playing.Length > 0 and playing.WeightCurrent >= weight then
				lead, weight = playing, playing.WeightCurrent
			end
		end
		if lead then
			local phase = lead.TimePosition / lead.Length
			if moving and walker.LastTrack == lead and walker.LastPhase then
				for _, footfall in STEPS.Footfalls do
					if passed(walker.LastPhase, phase, footfall) then
						step(walker)
					end
				end
			end
			walker.LastTrack, walker.LastPhase = lead, phase
		elseif not moving then
			walker.LastPhase = nil
			walker.Phase = STEPS.FirstStep
		else
			-- No walk animation to follow: a rate from its speed, about what the animation does.
			walker.LastPhase = nil
			local before = walker.Phase
			walker.Phase += STEPS.StepsPerStud * walker.Speed * dt
			if math.floor(walker.Phase) > math.floor(before) then
				step(walker)
			end
		end
	end
end

function Footsteps.Init()
	-- Loaded now, so the first step isn't silent. Through a Sound: a bare id would be fetched as a picture.
	task.spawn(function()
		local probe = Instance.new("Sound")
		probe.SoundId = STEP.Id
		pcall(ContentProvider.PreloadAsync, ContentProvider, { probe })
		probe:Destroy()
	end)
	Players.PlayerAdded:Connect(watchPlayer)
	for _, player in Players:GetPlayers() do
		watchPlayer(player)
	end
	RunService.Heartbeat:Connect(update)
end

return Footsteps
