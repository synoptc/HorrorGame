--[=[
	EndlessCorridor
	Job: The run's world: the start room, then an endless corridor with a door every so often. It builds ahead of the
	players and clears up behind them. The first door, the start room's garage door, opens with a prompt. The rest open
	when someone gets close, and shut for good once everyone's past. Someone who joins after the first door opens waits
	on a screen until the next door shuts behind everyone, then appears past it. Every stretch of corridor ends in one of
	the builder's puzzle rooms (PuzzleRooms). Its entrance door opens like any other, and its exit door stays locked
	until the room is solved. A moment after that (GameSettings.Creature.ReopenDelay) the room's entrance, if it's
	shut, opens again too: the creature is right behind it (RoomSolved tells it so), unless it's already inside. And
	the room's exit doesn't shut until the creature has come through it (HoldOpen), so the chase carries straight on.
	Some ceiling lights are broken, and now and then a whole stretch is pitch dark (Blackout): every piece in it has a
	Blackout attribute.
	This only sets each door's State. Every client moves its own doors (client/Run/CorridorDoors), so they move smoothly.
	Caught players (their Caught attribute) are left alone: they don't respawn until the next run.
	Public: EndlessCorridor.Start(), EndlessCorridor.Reset() starts a new run from the start room,
	EndlessCorridor.Doors() the doors so far, by number (the first is 1; cleared ones are gone), each
	{ Index, Model, Seam, Kind ("RoomEntrance", "RoomExit" or nil), Room, Locked },
	EndlessCorridor.StartSeam() where the corridor starts, looking down it, EndlessCorridor.StartRoom(),
	EndlessCorridor.RoomsCleared(), EndlessCorridor.DoorShut (a signal: door), EndlessCorridor.RunStarted (a signal),
	EndlessCorridor.RoomSolved (a signal: the room's entrance door, which is about to open again, unless whoever's
	listening sets the door's StayShut)
]=]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local SharedModules = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("SharedModules")
local GameSettings = require(SharedModules.GameSettings)
local QuickFunctions = require(SharedModules.QuickFunctions)
local GoodSignal = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("GoodSignal"))

local WorldSetup = require(script.Parent.WorldSetup)
local PuzzleRooms = require(script.Parent.PuzzleRooms)
local Blackout = require(script.Parent.Blackout)

local SETTINGS = GameSettings.EndlessCorridor
local ROOMS = GameSettings.PuzzleRooms

local EndlessCorridor = {}
EndlessCorridor.DoorShut = GoodSignal.new()
EndlessCorridor.RunStarted = GoodSignal.new()
-- A room was solved with its entrance shut: fired with that door, which opens again at door.ReopenAt.
EndlessCorridor.RoomSolved = GoodSignal.new()
-- Set by the creature: whether a room's open exit has to stay open for now (door.OpenedAt is when it opened). It
-- holds a solved room's exit until it has come through, so the chase carries on.
EndlessCorridor.HoldOpen = nil :: ((door: any) -> boolean)?

local home: Folder
local startRoom: Model
local startSeam = CFrame.identity
-- The start room's garage door goes on its ExitDoorSpot, as the shared ServerStorage.Corridor.RoomDoor.
local roomDoorTemplate: Model? = nil
local firstDoorSpot: BasePart? = nil
-- Goes up with every new run, so building still going from the last one stops.
local generation = 0
local roomsCleared = 0
-- The builder's corridor pieces, from ServerStorage.Corridor.Pieces. Each piece is picked at random by its Weight,
-- never the same one twice in a row unless it has Repeats ticked, with lamp pieces spread out (LampMinGap,
-- LampMaxGap). A piece with BeforeDoor only ever goes last in a section, right in front of the next door. A one-lamp
-- piece usually has its lamp on the other side from the last one (LampSide, LampSameSide). Length is each one's
-- length along its pivot's Z.
local pieceTemplates: {
	{
		Model: Model,
		Length: number,
		Weight: number,
		Lamp: boolean,
		BeforeDoor: boolean,
		Repeats: boolean,
		FlipEnd: boolean,
		Side: string?,
	}
} = {}
local lastLampSide: string? = nil -- The side of the last one-lamp piece.
local sameSideRun = 0 -- How many one-lamp pieces in a row have been on that side.
local lastPiece: any = nil
local sinceLamp = math.huge -- Pieces without a lamp since the last one with a lamp. None yet, so a lamp is allowed.
-- Pieces are sometimes turned round (180 degrees), which swaps their walls, so the pipes are on the other side. They
-- turn in runs: each way lasts at least FlipMinRun pieces, so the pipes don't hop from wall to wall. Where the turn
-- changes, the piece with FlipEnd ticked goes on both sides of the join, so its end frames hide where the pipes stop.
local flipped = false
local flipRun = 0 -- Pieces placed the current way round, in a row.
local turnNext = false -- The last piece ended a run, so the next one turns the other way.
local flipEnd: any = nil -- The piece with FlipEnd ticked, if there is one.
local doorTemplate: Model
local spawnArea: BasePart

-- Where the next thing gets built: the middle of the seam at the end of the corridor so far, looking down the corridor.
local seam = CFrame.identity

-- doors[n] is the nth door, with the pieces straight after it. Together they're a section. A puzzle room is two doors:
-- its entrance, whose piece is the room (Kind "RoomEntrance"), and its exit (Kind "RoomExit"), which stays Locked until
-- the room is solved.
local doors: { [number]: any } = {}
local built = 0 -- Doors built so far.
local opened = 0 -- Doors opened so far.
local furthest = 0 -- The last door anyone has walked through.
local shut = 0 -- Doors shut so far.
local cleared = 0 -- Sections cleared away so far.
local hasRooms = false -- ServerStorage.Rooms has rooms the corridor can use.
local roomsBuilt = 0
local stretches = 0 -- Stretches of corridor built so far. The one after the start room is 1.
local activeRoom: any = nil -- The room the team's in: its entrance is open and its exit isn't yet. Its objective shows.
local activeEntrance: any = nil -- That room's entrance door, until someone has got into the room.

-- Defined with the doors, further down.
local openDoor: (door: any) -> ()
local tellObjective: () -> ()

-- Joined after the first door opened. They have no character until the next door shuts behind everyone.
local waitingToJoin: { [Player]: boolean } = {}

---------------------------------------------------------------------------------------------------
-- Building and clearing
---------------------------------------------------------------------------------------------------

-- A model keeps the turn it has in ServerStorage, so a corridor piece's long side stays along its pivot's Z. prepare
-- runs on the copy before it goes into the world, so players never see it change.
local function place(template: Model, where: CFrame, prepare: ((Model) -> ())?): Model
	local model = template:Clone()
	model:PivotTo(where * template:GetPivot().Rotation)
	if prepare then
		prepare(model)
	end
	model.Parent = home
	return model
end

-- Some ceiling lights are broken: their glowing strip and panels go dark. The light that lights the piece (in its
-- BrokenLights.PieceLight part) dims by the share that broke, and switches off, with no flicker, if they all did.
local function breakLights(model: Model)
	local LIGHTS = SETTINGS.BrokenLights
	local total, broken = 0, 0
	for _, fitting in model:GetDescendants() do
		if fitting.Name == LIGHTS.Name and fitting:IsA("Model") then
			total += 1
			if QuickFunctions.RandomFloat() < LIGHTS.Chance then
				broken += 1
				Blackout.BreakFitting(fitting)
			end
		end
	end
	if broken == 0 then
		return
	end
	for _, item in model:GetDescendants() do
		if item:IsA("Light") and not item:FindFirstAncestor(LIGHTS.Name) and item.Parent.Name == LIGHTS.PieceLight then
			if broken == total then
				item.Enabled = false
				item:RemoveTag(SETTINGS.Flicker.Tag)
			else
				item.Brightness *= 1 - broken / total
			end
		end
	end
end

-- A piece in a dark stretch: every light in it is out, not just some.
local function darken(model: Model)
	Blackout.Darken(model)
	model:SetAttribute("Blackout", true)
end

local function addDoor(): any
	built += 1
	local model = place(doorTemplate, seam * CFrame.new(SETTINGS.DoorOffset))
	model.Name = `Door{built}`
	local door = { Index = built, Model = model, Seam = seam, Pieces = {} }
	doors[built] = door
	return door
end

-- The first door: the start room's garage door, or a plain metal door if the start room has no spot for one.
local function addFirstDoor(): any
	if not (roomDoorTemplate and firstDoorSpot) then
		return addDoor()
	end
	built += 1
	local model = roomDoorTemplate:Clone()
	model.Name = `Door{built}`
	model:AddTag(SETTINGS.DoorTag)
	model:SetAttribute("State", "Closed")
	model:PivotTo(firstDoorSpot.CFrame)
	model.Parent = home
	local door = { Index = built, Model = model, Seam = seam, Pieces = {} }
	doors[built] = door
	return door
end

-- One of the builder's puzzle rooms, from the bag, with its entrance on the seam. The corridor carries on from its exit.
local function addRoom()
	roomsBuilt += 1
	local room = PuzzleRooms.Place(seam, home, roomsBuilt)
	built += 1
	doors[built] = {
		Index = built,
		Model = room.EntranceDoor,
		Seam = seam,
		Pieces = { room.Model },
		Room = room,
		Kind = "RoomEntrance",
	}
	built += 1
	local exitIndex = built
	local exit = {
		Index = exitIndex,
		Model = room.ExitDoor,
		Seam = room.ExitSeam,
		Pieces = {},
		Room = room,
		Kind = "RoomExit",
		Locked = true,
	}
	doors[exitIndex] = exit
	seam = room.ExitSeam
	room.OnSolved = function()
		roomsCleared += 1
		exit.Locked = false
		-- The exit opens at once, wherever the team is in the room.
		if opened == exitIndex - 1 then
			openDoor(exit)
		end
		-- A moment later the entrance opens again too, if it's shut and still standing. The creature hears of it now
		-- (RoomSolved), so it's right behind that door when it rises.
		local entrance = doors[exitIndex - 1]
		if entrance and entrance.Model:GetAttribute("State") == "Shut" then
			local myGeneration = generation
			local range = GameSettings.Creature.ReopenDelay
			local wait = range.Min + (range.Max - range.Min) * QuickFunctions.RandomFloat()
			entrance.ReopenAt = workspace:GetServerTimeNow() + wait
			EndlessCorridor.RoomSolved:Fire(entrance)
			if entrance.StayShut then
				-- The creature's already in the room: the team leaves by the exit, with it after them.
				entrance.ReopenAt = nil
				return
			end
			task.delay(wait, function()
				if generation == myGeneration and entrance.Model.Parent and entrance.Model:GetAttribute("State") == "Shut" then
					entrance.Model:SetAttribute("State", "Open")
				end
			end)
		end
	end
	room.OnObjective = function()
		if activeRoom == room then
			tellObjective()
		end
	end
end

-- The wall a one-lamp piece's lamp ends up on, after any turn.
local function sideOf(piece): string?
	if piece.Side and flipped then
		return if piece.Side == "Left" then "Right" else "Left"
	end
	return piece.Side
end

-- The pieces that may come next, each with its weight, and the weights added up. lampRule true means only lamp
-- pieces, false only plain ones, nil either. atDoor is whether this piece is the last before a door. Never the piece
-- just placed, unless it has Repeats ticked or it's the only one.
local function gatherPieces(lampRule: boolean?, atDoor: boolean): ({ any }, { number }, number)
	local list, weights, sum = {}, {}, 0
	for _, piece in pieceTemplates do
		local fits = (lampRule == nil or piece.Lamp == lampRule) and (atDoor or not piece.BeforeDoor)
		if fits and (piece ~= lastPiece or piece.Repeats or #pieceTemplates == 1) then
			local weight = piece.Weight
			if piece.Side and sideOf(piece) == lastLampSide then
				weight *= if sameSideRun >= SETTINGS.LampSameSideMax then 0 else SETTINGS.LampSameSide
			end
			if weight > 0 then
				table.insert(list, piece)
				table.insert(weights, weight)
				sum += weight
			end
		end
	end
	return list, weights, sum
end

-- The pieces after the last door, then the next door at their far end. One piece a frame, so it never hitches. A new
-- run starting part way through stops it.
local function addSection()
	local myGeneration = generation
	local door = doors[built]
	local count = QuickFunctions.RandomInt(SETTINGS.MinPieces, SETTINGS.MaxPieces)
	stretches += 1
	local dark = stretches >= SETTINGS.Blackout.From and QuickFunctions.Chance(SETTINGS.Blackout.Chance)
	for index = 1, count do
		local atDoor = index == count
		-- Once this way round is long enough, each new piece may end it. A FlipEndChance of turns are bookended: this
		-- piece and the next are both the FlipEnd piece, this one ending the run and the next one, turned the other
		-- way, starting a new one. The rest just turn, with no bookends.
		local forced = nil
		local bookend = flipEnd ~= nil and QuickFunctions.RandomFloat() < SETTINGS.FlipEndChance
		if turnNext then
			turnNext = false
			flipped = not flipped
			flipRun = 0
			forced = flipEnd
		elseif
			-- A bookend counts towards the run it ends, so it can come one piece sooner.
			flipRun >= SETTINGS.FlipMinRun - (if bookend then 1 else 0)
			-- Not straight after a FlipEnd piece picked at random, or there'd be three of it in a row.
			and (flipEnd == nil or lastPiece ~= flipEnd)
			and QuickFunctions.RandomFloat() < SETTINGS.FlipChance
		then
			if bookend then
				turnNext = true
				forced = flipEnd
			else
				flipped = not flipped
				flipRun = 0
			end
		end
		flipRun += 1
		-- A piece with Weight 5 comes up five times as often as one with Weight 1. Lamp pieces wait until there have
		-- been LampMinGap without one, and once there have been LampMaxGap, a lamp piece is next.
		local needLamp = if sinceLamp >= SETTINGS.LampMaxGap then true elseif sinceLamp < SETTINGS.LampMinGap then false else nil
		local choices, weights, total = gatherPieces(needLamp, atDoor)
		if #choices == 0 then
			-- Only possible if the folder has no lamp pieces, or no plain ones. Then the spacing can't apply.
			choices, weights, total = gatherPieces(nil, atDoor)
		end
		if #choices == 0 then
			-- Only possible if every piece is BeforeDoor. Better a piece in the wrong place than a hole.
			choices, weights, total = gatherPieces(nil, true)
		end
		local roll = QuickFunctions.RandomFloat() * total
		local piece = forced or choices[#choices]
		for i, choice in if forced then {} else choices do
			roll -= weights[i]
			if roll < 0 then
				piece = choice
				break
			end
		end
		lastPiece = piece
		local side = sideOf(piece)
		if side then
			sameSideRun = if side == lastLampSide then sameSideRun + 1 else 1
			lastLampSide = side
		end
		sinceLamp = if piece.Lamp then 0 else sinceLamp + 1
		local turn = if flipped then CFrame.Angles(0, math.pi, 0) else CFrame.identity
		local prepare = if dark then darken else breakLights
		table.insert(door.Pieces, place(piece.Model, seam * CFrame.new(0, 0, -piece.Length / 2) * turn, prepare))
		seam *= CFrame.new(0, 0, -piece.Length)
		task.wait()
		if generation ~= myGeneration then
			return
		end
	end
	if hasRooms and QuickFunctions.RandomFloat() < ROOMS.Chance then
		addRoom()
	else
		addDoor()
	end
end

-- Keeps the sections behind the last shut door, up to RoomsBehind of them. Anything older goes.
local function clearBehind()
	local myGeneration = generation
	while shut - (cleared + 1) > SETTINGS.RoomsBehind do
		cleared += 1
		local door = doors[cleared]
		doors[cleared] = nil
		door.Model:Destroy()
		for _, piece in door.Pieces do
			piece:Destroy()
			task.wait()
			if generation ~= myGeneration then
				return
			end
		end
	end
end

---------------------------------------------------------------------------------------------------
-- Doors
---------------------------------------------------------------------------------------------------

local function currentObjective(): string
	if activeRoom then
		return activeRoom.Objective
	end
	if opened > 0 then
		return SETTINGS.CorridorObjective
	end
	return SETTINGS.StartObjective
end

-- Everyone in the game gets the new objective, apart from anyone still waiting to join, whose panel stays empty.
function tellObjective()
	for _, player in Players:GetPlayers() do
		if not waitingToJoin[player] then
			player:SetAttribute("Objective", currentObjective())
		end
	end
end

function openDoor(door: any)
	opened += 1
	door.OpenedAt = os.clock()
	door.Model:SetAttribute("State", "Open")
	if door.Kind == "RoomEntrance" then
		activeRoom = door.Room
		activeEntrance = door
		door.Room:Enter()
	elseif door.Kind == "RoomExit" and activeRoom == door.Room then
		activeRoom = nil
		activeEntrance = nil
	end
	tellObjective()
end

local function addFirstDoorPrompt(door: any)
	-- Just below eye height in front of the door, since the middle of the door is above your head.
	local spot = Instance.new("Attachment")
	spot.Name = "PromptSpot"
	-- On the frame, which stays put, so the prompt's still there for its press to finish while the door goes up.
	spot.Parent = door.Model:FindFirstChild("fixed") or door.Model.PrimaryPart
	spot.WorldCFrame = door.Seam * CFrame.new(SETTINGS.DoorPromptSpot)

	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = "Open"
	prompt.ObjectText = "Door"
	prompt.MaxActivationDistance = SETTINGS.DoorPromptDistance
	prompt.RequiresLineOfSight = true
	prompt.Triggered:Once(function()
		prompt:Destroy()
		openDoor(door)
		task.delay(1, function()
			spot:Destroy()
		end)
	end)
	prompt.Parent = spot
end

local function playerPositions(): { Vector3 }
	local positions = {}
	for _, player in Players:GetPlayers() do
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if root and humanoid and humanoid.Health > 0 then
			table.insert(positions, (root :: BasePart).Position)
		end
	end
	return positions
end

-- How far the furthest and the last of these positions are past a door, in studs. Before the door is negative.
local function pastDoor(door: any, positions: { Vector3 }): (number, number)
	local most, least = -math.huge, math.huge
	for _, position in positions do
		local past = -door.Seam:PointToObjectSpace(position).Z
		most = math.max(most, past)
		least = math.min(least, past)
	end
	return most, least
end

-- Returns true if a door shut, so anyone waiting to join can come in.
local function updateDoors(): boolean
	local positions = playerPositions()
	if #positions == 0 then
		return false
	end
	local shutBefore = shut

	-- The first door waits for its prompt. After that, each one opens when anyone gets close, apart from a room's exit,
	-- which waits for the room to be solved.
	while opened > 0 and doors[opened + 1] and not doors[opened + 1].Locked do
		local most = pastDoor(doors[opened + 1], positions)
		if most < -SETTINGS.DoorOpenDistance then
			break
		end
		openDoor(doors[opened + 1])
	end

	-- Someone has got into the room past its entrance: its puzzle starts now, not when the door opened for them.
	if activeEntrance then
		local most = pastDoor(activeEntrance, positions)
		if most >= SETTINGS.RoomArriveDistance then
			activeEntrance.Room:Arrive()
			activeEntrance = nil
		end
	end

	while furthest < opened do
		local most = pastDoor(doors[furthest + 1], positions)
		if most <= 0 then
			break
		end
		furthest += 1
	end

	-- Only once everyone's through, so nobody gets locked out behind their friends.
	while shut < opened do
		local door = doors[shut + 1]
		local _, least = pastDoor(door, positions)
		-- A puzzle room's entrance shuts sooner, once everyone's just inside, since the creature's right behind them.
		local shutPast = if door.Kind == "RoomEntrance" then SETTINGS.RoomShutDistance else SETTINGS.DoorShutDistance
		if least <= shutPast then
			break
		end
		-- A room's exit waits for the creature to come through first.
		if door.Kind == "RoomExit" and EndlessCorridor.HoldOpen and EndlessCorridor.HoldOpen(door) then
			break
		end
		shut += 1
		doors[shut].Model:SetAttribute("State", "Shut")
		EndlessCorridor.DoorShut:Fire(doors[shut])
	end
	return shut > shutBefore
end

---------------------------------------------------------------------------------------------------
-- Players
---------------------------------------------------------------------------------------------------

-- The start room, until its door has shut. After that, just past the last shut door, so nobody's ever sealed in behind one.
local function spawnCFrame(): CFrame
	if shut > 0 then
		return doors[shut].Seam * CFrame.new(0, SETTINGS.RespawnHeight, -SETTINGS.RespawnPast)
	end
	local size = spawnArea.Size
	local x = (QuickFunctions.RandomFloat() - 0.5) * size.X
	local z = (QuickFunctions.RandomFloat() - 0.5) * size.Z
	return spawnArea.CFrame * CFrame.new(x, 0, z)
end

local function spawnPlayer(player: Player)
	if player.Parent ~= Players or player:GetAttribute("Caught") then
		return
	end
	player:SetAttribute("Objective", currentObjective())
	player:LoadCharacter()
	local character = player.Character
	if character then
		character:PivotTo(spawnCFrame())
	end
end

local function onCharacter(player: Player, character: Model)
	WorldSetup.SetupCharacterCollisions(character)
	local humanoid = character:WaitForChild("Humanoid", 5) :: Humanoid?
	if humanoid then
		humanoid.Died:Once(function()
			task.wait(Players.RespawnTime)
			spawnPlayer(player)
		end)
	end
end

-- Anyone in the game who isn't waiting to join, apart from this player.
local function someonePlaying(except: Player?): boolean
	for _, player in Players:GetPlayers() do
		if player ~= except and not waitingToJoin[player] then
			return true
		end
	end
	return false
end

local function letWaitersIn()
	for player in table.clone(waitingToJoin) do
		waitingToJoin[player] = nil
		player:SetAttribute("WaitingToJoin", nil)
		spawnPlayer(player)
	end
end

local function onPlayerAdded(player: Player)
	player.CharacterAdded:Connect(function(character: Model)
		onCharacter(player, character)
	end)
	-- Once the team has set off, a newcomer waits on a screen until everyone reaches the next room.
	if opened > 0 and someonePlaying(player) then
		waitingToJoin[player] = true
		player:SetAttribute("Objective", "")
		player:SetAttribute("WaitingToJoin", true)
		return
	end
	spawnPlayer(player)
end

---------------------------------------------------------------------------------------------------
-- Starting up
---------------------------------------------------------------------------------------------------

function EndlessCorridor.Start()
	local models = ServerStorage:FindFirstChild("Corridor")
	local room = workspace:FindFirstChild("StartRoom")
	local logic = room and room:FindFirstChild("Logic")
	local start = logic and logic:FindFirstChild("CorridorStart")
	local pieceFolder = models and models:FindFirstChild("Pieces")
	for _, piece in if pieceFolder then pieceFolder:GetChildren() else {} do
		if piece:IsA("Model") then
			-- A Length attribute wins, for pieces with a bit poking past their ends. Otherwise it's measured.
			local _, size = piece:GetBoundingBox()
			-- No Weight attribute counts as 1.
			local weight = piece:GetAttribute("Weight")
			table.insert(pieceTemplates, {
				Model = piece,
				Length = piece:GetAttribute("Length") or size.Z,
				Weight = if type(weight) == "number" and weight > 0 then weight else 1,
				Lamp = piece:GetAttribute("Lamp") == true,
				BeforeDoor = piece:GetAttribute("BeforeDoor") == true,
				-- May come twice in a row, like the plain hallway that most of the corridor is made of.
				Repeats = piece:GetAttribute("Repeats") == true,
				-- Goes on both sides of every join where the turn changes (see flipped).
				FlipEnd = piece:GetAttribute("FlipEnd") == true,
				-- "Left" or "Right", as you walk, for a piece with one lamp. Nil for none or both.
				Side = if type(piece:GetAttribute("LampSide")) == "string" then piece:GetAttribute("LampSide") else nil,
			})
		end
	end
	for _, piece in pieceTemplates do
		if piece.FlipEnd then
			flipEnd = piece
		end
	end
	hasRooms = PuzzleRooms.Load()
	doorTemplate = models and models:FindFirstChild("MetalDoor")
	roomDoorTemplate = models and models:FindFirstChild("RoomDoor") :: Model?
	firstDoorSpot = logic and logic:FindFirstChild("ExitDoorSpot") :: BasePart?
	spawnArea = logic and logic:FindFirstChild("PlayerSpawn")
	if not (#pieceTemplates > 0 and doorTemplate and spawnArea and start) then
		warn(
			"[EndlessCorridor] Needs models in ServerStorage.Corridor.Pieces, and MetalDoor, and Workspace.StartRoom.Logic.PlayerSpawn"
				.. " and CorridorStart. Without them there's no corridor, and players spawn as Roblox normally would."
		)
		Players.CharacterAutoLoads = true
		for _, player in Players:GetPlayers() do
			player:LoadCharacter()
		end
		return
	end

	startRoom = room :: Model
	startSeam = start.CFrame
	seam = startSeam

	-- Clones keep tags and attributes, so every door and light has them from the moment it reaches a client.
	doorTemplate:AddTag(SETTINGS.DoorTag)
	doorTemplate:SetAttribute("State", "Closed")
	for _, piece in pieceTemplates do
		for _, item in piece.Model:GetDescendants() do
			if item:IsA("Light") then
				item:AddTag(SETTINGS.Flicker.Tag)
			end
		end
	end

	home = Instance.new("Folder")
	home.Name = "LiveCorridor"
	home.Parent = workspace
	addFirstDoorPrompt(addFirstDoor())

	task.spawn(function()
		while true do
			if built < furthest + 1 + SETTINGS.RoomsAhead then
				addSection()
			else
				clearBehind()
				task.wait(SETTINGS.CheckEvery)
			end
		end
	end)

	task.spawn(function()
		while true do
			task.wait(SETTINGS.CheckEvery)
			-- A door shutting behind everyone lets newcomers in, and so does nobody being left to wait for.
			if updateDoors() or (next(waitingToJoin) and not someonePlaying(nil)) then
				letWaitersIn()
			end
		end
	end)

	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(function(player: Player)
		waitingToJoin[player] = nil
	end)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end
end

-- A new run: the corridor goes, everything's as it was before the first door opened, and everyone who's in the game
-- appears in the start room. Building still going from the last run stops at its next step.
function EndlessCorridor.Reset()
	generation += 1
	if home then
		home:Destroy()
	end
	lastLampSide, sameSideRun, lastPiece, sinceLamp = nil, 0, nil, math.huge
	flipped, flipRun, turnNext = false, 0, false
	seam = startSeam
	doors = {}
	built, opened, furthest, shut, cleared, roomsBuilt, roomsCleared, stretches = 0, 0, 0, 0, 0, 0, 0, 0
	activeRoom = nil
	activeEntrance = nil
	for player in waitingToJoin do
		player:SetAttribute("WaitingToJoin", nil)
	end
	table.clear(waitingToJoin)

	home = Instance.new("Folder")
	home.Name = "LiveCorridor"
	home.Parent = workspace
	addFirstDoorPrompt(addFirstDoor())
	for _, player in Players:GetPlayers() do
		task.spawn(spawnPlayer, player)
	end
	EndlessCorridor.RunStarted:Fire()
end

function EndlessCorridor.Doors(): { [number]: any }
	return doors
end

function EndlessCorridor.StartSeam(): CFrame
	return startSeam
end

function EndlessCorridor.StartRoom(): Model
	return startRoom
end

function EndlessCorridor.RoomsCleared(): number
	return roomsCleared
end

return EndlessCorridor
