--[=[
	CorridorDoors
	Job: Moves the corridor's doors on this client, so they move smoothly, with their sounds and lamps. The server only
	sets each door's State: Closed, Open, Shut, or Broken when the creature smashes through. Only the door's moving part
	moves. It rises steadily and slams back down. Broken, it's knocked off its runners and falls flat, away from the
	creature (the door's FallTo), tipping over its bottom edge faster and faster, and bounces as it hits the floor. A puzzle room's doors move
	the same way, by each moving model's OpenOffset attribute instead (see moveDoor). Each new BangAt from the creature
	plays a bang and shakes the panel.
	A door that shuts slams (Sounds.DoorSlam), never at quite the same pitch. The creature's bangs are the owner's bang
	(Sounds.DoorBang), different every time: its pitch and weight change, now and then it's the old metal bang
	instead, and sometimes the door's metal groans under it too (GameSettings.Sound.DoorBang).
	The lamps over a room door (parts with a Signal attribute, Go or Stop) show red while it's shut and green while it's
	open. On the room side of an exit (lamps whose GateLights model says Facing = Room), they show the room's progress
	instead, from the door's Progress attribute: all red at first, turning green from the left as the room is solved.
	A door built while the game runs can reach this client a moment before its lamps do, so the lamps are looked up
	each time they're drawn, and drawn again when a late one arrives.
	Public: CorridorDoors.Init()
]=]

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local SharedModules = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("SharedModules")
local GameSettings = require(SharedModules:WaitForChild("GameSettings"))
local QuickFunctions = require(SharedModules:WaitForChild("QuickFunctions"))

local Common = require(script.Parent:WaitForChild("RoomEffects"):WaitForChild("Common"))

local SETTINGS = GameSettings.EndlessCorridor
local LAMPS = SETTINGS.DoorLamps
local RISE = Vector3.new(0, SETTINGS.DoorRise, 0)
local OPEN_MOTION = TweenInfo.new(SETTINGS.DoorOpenTime, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut)
local SLAM_MOTION = TweenInfo.new(SETTINGS.DoorSlamTime, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
local FALL_TIME = 0.5 -- Seconds for a broken panel to fall flat,
local FALL_ANGLE = math.rad(88) -- how far over it goes,
local FALL_BOUNCE, BOUNCE_TIME = math.rad(7), 0.22 -- and how far it bounces back up off the floor, and for how long.
local BANG_SHAKE, BANG_TIME = 0.35, 0.16 -- A bang pushes the panel this far, in studs, for this long.

local CorridorDoors = {}

local SOUND = GameSettings.Sound

local function between(range: NumberRange): number
	return range.Min + (range.Max - range.Min) * QuickFunctions.RandomFloat()
end

-- The creature hitting a door: never quite the same bang twice (owner, 2026-12-06: "use a variation of a few sounds").
local function playBang(spot: Instance?)
	local BANG = SOUND.DoorBang
	if QuickFunctions.RandomFloat() < BANG.OldChance then
		Common.PlayAt("Bang", spot, between(BANG.OldPitch), BANG.OldVolume)
	else
		Common.PlayAt("DoorBang", spot, between(BANG.Pitch), between(BANG.Volume))
	end
	if QuickFunctions.RandomFloat() < BANG.GroanChance then
		Common.PlayAt("BendingMetal", spot, between(BANG.GroanPitch), BANG.GroanVolume)
	end
end

type Lamp = { Part: BasePart, Signal: string, Facing: string, Light: Light? }

-- Where each door's moving parts sit closed. The server never moves them, so a part's first position is always closed.
local closedAt: { [Instance]: { [BasePart]: CFrame } } = {}

-- A broken door's moving part falls flat: it tips over its bottom edge on the side it falls to, faster and faster like
-- something heavy, hits the floor and bounces once. Every part turns about the same edge, so the panel stays whole.
local function fall(door: Model, group: Instance, closed: { [BasePart]: CFrame }, instantly: boolean)
	local frame = door.PrimaryPart
	local toward = door:GetAttribute("FallTo")
	local away = if typeof(toward) == "Vector3" and toward.Magnitude > 0.1
		then toward.Unit
		elseif frame then frame.CFrame.LookVector
		else Vector3.zAxis
	local parts: { BasePart } = {}
	local lowest, furthest, middle = math.huge, -math.huge, Vector3.zero
	for _, part in group:GetDescendants() do
		if part:IsA("BasePart") then
			local home = closed[part] or part.CFrame
			closed[part] = home
			table.insert(parts, part)
			middle += home.Position
			local half = part.Size / 2
			for _, x in { -1, 1 } do
				for _, y in { -1, 1 } do
					for _, z in { -1, 1 } do
						local corner = home * Vector3.new(half.X * x, half.Y * y, half.Z * z)
						lowest = math.min(lowest, corner.Y)
						furthest = math.max(furthest, corner:Dot(away))
					end
				end
			end
		end
	end
	if #parts == 0 then
		return
	end
	middle /= #parts
	-- The bottom edge on the side it falls to.
	local hinge = middle + away * (furthest - middle:Dot(away))
	hinge = Vector3.new(hinge.X, lowest, hinge.Z)
	local axis = Vector3.yAxis:Cross(away).Unit
	local function lean(angle: number)
		local turn = CFrame.new(hinge) * CFrame.fromAxisAngle(axis, angle) * CFrame.new(-hinge)
		for _, part in parts do
			part.CFrame = turn * closed[part]
		end
	end
	if instantly then
		lean(FALL_ANGLE)
		return
	end
	local started = os.clock()
	local connection
	connection = RunService.RenderStepped:Connect(function()
		local t = os.clock() - started
		if t < FALL_TIME then
			-- Like falling: slow to start, fastest as it lands.
			local k = t / FALL_TIME
			lean(FALL_ANGLE * k * k)
		elseif t < FALL_TIME + BOUNCE_TIME then
			local k = (t - FALL_TIME) / BOUNCE_TIME
			lean(FALL_ANGLE - FALL_BOUNCE * math.sin(math.pi * k))
		else
			lean(FALL_ANGLE)
			connection:Disconnect()
		end
	end)
end

local function moveDoor(door: Model, instantly: boolean)
	local closed = closedAt[door]
	if not closed then
		return
	end
	local state = door:GetAttribute("State")
	local broken = state == "Broken"
	local open = state == "Open"
	local frame = door.PrimaryPart
	local function move(group: Instance, offset: Vector3)
		if broken then
			fall(door, group, closed, instantly)
			return
		end
		for _, part in group:GetDescendants() do
			if part:IsA("BasePart") then
				local home = closed[part] or part.CFrame
				closed[part] = home
				local goal = if open then home + offset else home
				if instantly then
					part.CFrame = goal
				else
					TweenService:Create(part, if open then OPEN_MOTION else SLAM_MOTION, { CFrame = goal }):Play()
				end
			end
		end
	end
	-- The corridor's metal door: its moving part goes straight up.
	local moving = door:FindFirstChild("the MOVING part model")
	if moving then
		move(moving, RISE)
	end
	-- The rooms' doors: each model with an OpenOffset moves by it, in the directions of the door's PrimaryPart, so a
	-- garage panel can rise into the wall and a pair of sliding doors can part.
	if frame then
		for _, group in door:GetDescendants() do
			local offset = group:GetAttribute("OpenOffset")
			if group:IsA("Model") and typeof(offset) == "Vector3" then
				move(group, frame.CFrame:VectorToWorldSpace(offset))
			end
		end
	end
end

-- A door's lamps, each face sorted left to right as seen by someone looking at that face.
local function collectLamps(door: Model): { Lamp }
	local lamps: { Lamp } = {}
	local faces: { [Instance]: { Lamp } } = {}
	for _, part in door:GetDescendants() do
		local signal = part:GetAttribute("Signal")
		if part:IsA("BasePart") and (signal == "Go" or signal == "Stop") then
			local face = part.Parent :: Instance
			local lamp: Lamp = {
				Part = part,
				Signal = signal,
				Facing = face:GetAttribute("Facing") or "Corridor",
				Light = part:FindFirstChildWhichIsA("Light", true),
			}
			faces[face] = faces[face] or {}
			table.insert(faces[face], lamp)
		end
	end
	local middle = door:GetPivot().Position
	for _, faceLamps in faces do
		-- Someone looking at this face looks towards the door's middle; their right is across that.
		local centre = Vector3.zero
		for _, lamp in faceLamps do
			centre += lamp.Part.Position
		end
		centre /= #faceLamps
		local looking = middle - centre
		looking = Vector3.new(looking.X, 0, looking.Z)
		local right = if looking.Magnitude > 0.01 then looking.Unit:Cross(Vector3.yAxis) else Vector3.xAxis
		table.sort(faceLamps, function(a, b)
			return a.Part.Position:Dot(right) < b.Part.Position:Dot(right)
		end)
		for _, lamp in faceLamps do
			table.insert(lamps, lamp)
		end
	end
	return lamps
end

local function setLamp(lamp: Lamp, color: Color3?)
	lamp.Part.Color = color or LAMPS.Off
	if lamp.Light then
		lamp.Light.Enabled = color ~= nil
		if color then
			lamp.Light.Color = color
		end
	end
end

local function showLamps(door: Model)
	local lamps = collectLamps(door)
	if #lamps == 0 then
		return
	end
	local state = door:GetAttribute("State")
	local open = state == "Open" or state == "Broken"
	local progress = door:GetAttribute("Progress")
	local roomLamps = {}
	for _, lamp in lamps do
		if lamp.Facing == "Room" then
			table.insert(roomLamps, lamp)
		end
	end
	local filled = if type(progress) == "number" then math.round(progress * #roomLamps) else 0
	for _, lamp in lamps do
		if open then
			setLamp(lamp, if lamp.Signal == "Go" then LAMPS.Go else nil)
		elseif lamp.Facing == "Room" and type(progress) == "number" then
			setLamp(lamp, if (table.find(roomLamps, lamp) :: number) <= filled then LAMPS.Go else LAMPS.Stop)
		else
			setLamp(lamp, if lamp.Signal == "Stop" then LAMPS.Stop else nil)
		end
	end
end

local function watch(door: Instance)
	if not door:IsA("Model") then
		return
	end
	closedAt[door] = {}
	-- A lamp arriving after the door: draw them all again once the rest have had a moment to arrive too.
	local redrawing = false
	door.DescendantAdded:Connect(function(item: Instance)
		if redrawing or not item:GetAttribute("Signal") then
			return
		end
		redrawing = true
		task.defer(function()
			redrawing = false
			showLamps(door)
		end)
	end)
	door:GetAttributeChangedSignal("State"):Connect(function()
		local state = door:GetAttribute("State")
		moveDoor(door, false)
		showLamps(door)
		local soundSpot = door.PrimaryPart or door:FindFirstChildWhichIsA("BasePart", true)
		if state == "Open" then
			Common.PlayAt("DoorGrind", soundSpot)
		elseif state == "Shut" then
			Common.PlayAt("DoorSlam", soundSpot, between(SOUND.DoorSlamPitch))
		elseif state == "Broken" then
			Common.PlayAt("DoorBurst", soundSpot)
			Common.PlayAt("BendingMetal", soundSpot)
		end
	end)
	-- The creature banging: a bang, and the panel jolts and settles back.
	local jolt = 1
	door:GetAttributeChangedSignal("BangAt"):Connect(function()
		local soundSpot = door.PrimaryPart or door:FindFirstChildWhichIsA("BasePart", true)
		playBang(soundSpot)
		local closed = closedAt[door]
		local frame = door.PrimaryPart
		local state = door:GetAttribute("State")
		if not closed or not frame or state == "Open" or state == "Broken" then
			return
		end
		jolt = -jolt
		local push = frame.CFrame.RightVector * BANG_SHAKE * jolt
		for _, group in door:GetDescendants() do
			if group:IsA("Model") and (group:GetAttribute("OpenOffset") or group.Name == "the MOVING part model") then
				for _, part in group:GetDescendants() do
					if part:IsA("BasePart") then
						local home = closed[part] or part.CFrame
						closed[part] = home
						part.CFrame = home + push
						TweenService:Create(part, TweenInfo.new(BANG_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { CFrame = home }):Play()
					end
				end
			end
		end
	end)
	door:GetAttributeChangedSignal("Progress"):Connect(function()
		showLamps(door)
	end)
	-- Someone joining late finds this door already up.
	local state = door:GetAttribute("State")
	if state == "Open" or state == "Broken" then
		moveDoor(door, true)
	end
	showLamps(door)
end

function CorridorDoors.Init()
	local tag = SETTINGS.DoorTag
	CollectionService:GetInstanceAddedSignal(tag):Connect(watch)
	CollectionService:GetInstanceRemovedSignal(tag):Connect(function(door: Instance)
		closedAt[door] = nil
	end)
	for _, door in CollectionService:GetTagged(tag) do
		watch(door)
	end
end

return CorridorDoors
