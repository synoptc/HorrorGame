--[=[
	StopTheLight
	Job: Puzzle room 2. A light races round a ring of 12 lamps on the wall, and one lamp is green. Press the button as
	the light reaches the green lamp: that's a hit, the light gets faster, and the green lamp moves somewhere else. A
	miss sets the hits back to 0. HitsNeeded hits in a row opens the exit. The three lamps on the button stand, and the
	lamps over the exit, count the hits. Each time the room comes up it picks a starting speed and which way round the
	light runs.
	The light runs from the shared clock: the server only sets the clock's Target, Step (seconds per lamp), StartAt
	(when the light was on lamp Origin), Origin, Direction (1 clockwise, -1 anticlockwise), StoppedOn (the lamp it
	stopped on, or 0 while it runs), Result ("Hit", "Miss" or "") and Solved attributes, and every client works out
	which lamp is lit (client/Run/RoomEffects/StopTheLight). A press is judged at the moment the player saw it, half
	their ping ago (room:Lag), so a bit of lag doesn't cost a hit.
	The model is ServerStorage.Rooms.StopTheLight: Logic.Clock with Lamp1 to Lamp12, clockwise from the top as you face
	it, Logic.Button with its Cap and a PromptSpot, and Logic.HitLamps with Lamp1 to Lamp3.
	Public: StopTheLight.Setup(room)
]=]

local StopTheLight = {}

-- The lamp lit at time t, from where the light was at startAt. Shared with the clients' copy of this sum.
local function lampAt(t: number, startAt: number, origin: number, step: number, direction: number, count: number): number
	return (origin - 1 + direction * math.floor((t - startAt) / step)) % count + 1
end

function StopTheLight.Setup(room: any)
	local S = room.Settings
	local clock = room:Get("Clock")
	local button = room:Get("Button")
	local hitLamps = room:Get("HitLamps")

	local count = 0
	while clock:FindFirstChild(`Lamp{count + 1}`) do
		count += 1
	end
	local startStep = room:Between(S.StartStep)
	local direction = if room:Float() < S.ReverseChance then -1 else 1
	local target = room:Int(1, count)
	local hits = 0
	local step = startStep
	local startAt: number? = nil -- Nil until someone comes in.
	local origin = 1
	local pausedUntil = 0

	clock:AddTag("LightClock")
	button:AddTag("RoomButton")
	clock:SetAttribute("Lamps", count)
	clock:SetAttribute("Target", target)
	clock:SetAttribute("Step", step)
	clock:SetAttribute("Direction", direction)
	clock:SetAttribute("StoppedOn", 0)
	clock:SetAttribute("Result", "")
	button:SetAttribute("Presses", 0)

	local function showHits()
		for lampIndex = 1, S.HitsNeeded do
			local lamp = hitLamps:FindFirstChild(`Lamp{lampIndex}`)
			for _, part in if lamp then lamp:GetChildren() else {} do
				if part:IsA("BasePart") and part.Name == "Bulb" then
					part.Color = if lampIndex <= hits then S.HitOn else S.HitOff
				end
			end
		end
		room:SetProgress(hits / S.HitsNeeded)
		room:SetObjective(`{S.Objective}\n{hits}/{S.HitsNeeded}`)
	end

	-- A new green lamp, at least MoveTargetBy lamps round from the old one either way.
	local function moveTarget()
		local choices = {}
		for lamp = 1, count do
			local apart = math.abs(lamp - target)
			if math.min(apart, count - apart) >= S.MoveTargetBy then
				table.insert(choices, lamp)
			end
		end
		if #choices > 0 then
			target = room:Pick(choices)
			clock:SetAttribute("Target", target)
		end
	end

	-- The light carries on from the lamp after fromLamp, the way it runs, at the current speed.
	local function run(fromLamp: number)
		if room.Solved then
			return
		end
		origin = (fromLamp - 1 + direction) % count + 1
		startAt = room:Now()
		clock:SetAttribute("Step", step)
		clock:SetAttribute("Origin", origin)
		clock:SetAttribute("StartAt", startAt)
		clock:SetAttribute("Result", "")
		clock:SetAttribute("StoppedOn", 0)
	end

	room:OnEnter(function()
		run(room:Int(1, count))
	end)

	room:Prompt(button:FindFirstChild("PromptSpot", true) :: Instance, "Press", "Button", function(player: Player)
		-- The button always goes in, even while the light is stopped.
		button:SetAttribute("Presses", (button:GetAttribute("Presses") or 0) + 1)
		if room.Solved or not startAt or room:Now() < pausedUntil then
			return
		end
		local seen = room:Now() - room:Lag(player)
		local function at(t: number): number
			return lampAt(t, startAt :: number, origin, step, direction, count)
		end
		local lamp = at(seen)
		local hit = lamp == target or at(seen - S.Grace) == target or at(seen + S.Grace) == target
		if hit then
			lamp = target
			hits += 1
			step *= S.SpeedUp
		else
			hits = 0
			step = startStep
		end
		pausedUntil = room:Now() + S.PauseTime
		clock:SetAttribute("Result", if hit then "Hit" else "Miss")
		clock:SetAttribute("StoppedOn", lamp)
		showHits()
		if hits >= S.HitsNeeded then
			clock:SetAttribute("Solved", true)
			room:Solve()
			return
		end
		room:After(S.PauseTime, function()
			if hit then
				moveTarget()
			end
			run(lamp)
		end)
	end)

	showHits()
end

return StopTheLight
