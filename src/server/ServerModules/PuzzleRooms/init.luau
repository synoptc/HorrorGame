--[=[
	PuzzleRooms
	Job: The builder's puzzle rooms in the endless corridor. Loads the room models from ServerStorage.Rooms, deals them
	out from a bag so every room comes up before any comes again, places one at a seam, fits its doors and runs its
	script. A room's script is the module here named by the model's Room attribute. It only says what makes that room
	special. This gives it the helpers below, and stops its timers and prompts when the room is deleted.

	A room model has Logic.Entrance and Logic.Exit (invisible parts in the middle of each doorway, at the outer face of
	the wall, 7.31 studs above the floor, looking the way you walk), Art, and the rest of Logic for its script.
	Some rooms are dark (GameSettings.PuzzleRooms.Blackout): every light in their Art goes out (ServerModules/Blackout)
	and the model gets a Blackout attribute. So a light the puzzle needs, like a lamp that shows the answer, belongs
	in Logic, where it keeps working.
	Doors: every room uses the one shared garage door, ServerStorage.Corridor.RoomDoor, placed on its
	Logic.EntranceDoorSpot and Logic.ExitDoorSpot. A room with a door of its own keeps it as an EntranceDoor or ExitDoor
	model instead. Each client moves the doors (client/Run/CorridorDoors). The lamps over a door show its state, and the
	exit's lamps on the room side show the room's progress, from room:SetProgress.

	A room script returns { Setup = function(room) }, which runs once, as the room is placed. The room it gets:
		room.Model, room.Logic, room.Settings (its table in GameSettings.PuzzleRooms), room.Number, room.Solved
		room:Get(name) a child of Logic, or an error
		room:Prompt(parent, action, object, onUse) a ProximityPrompt. onUse(player) runs for a living player
		room:Connect(signal, fn), room:Every(seconds, fn), room:After(seconds, fn), room:OnEnter(fn) (when its entrance
		door opens), room:OnArrive(fn) (when someone has got into the room, RoomArriveDistance past its entrance)
		room:Now() the shared clock, which clients read too
		room:Lag(player) how long ago this player saw what they just reacted to, in seconds
		room:Int(a, b), room:Float(), room:Between(range), room:Pick(list), room:Shuffle(list)
		room:Bounds(instance) the box round an instance's parts, lined up with the room: its middle and its size
		room:SetObjective(text), room:SetProgress(share), room:Solve()
	Rooms keep their state in locals inside Setup, never at the top of their module.

	Public: PuzzleRooms.Load() returns whether there are any, PuzzleRooms.Place(cframe, parent, number) returns a room.
	The corridor sets the room's OnSolved and OnObjective, calls room:Enter() when its entrance door opens, and
	room:Arrive() when someone has got into the room.
]=]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local SharedModules = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("SharedModules")
local GameSettings = require(SharedModules.GameSettings)
local QuickFunctions = require(SharedModules.QuickFunctions)

local Blackout = require(script.Parent.Blackout)

local SETTINGS = GameSettings.PuzzleRooms
local DOOR_TAG = GameSettings.EndlessCorridor.DoorTag

local PuzzleRooms = {}

-- Every room model that has what it needs, with its script.
local templates: { { Model: Model, Script: any, Weight: number } } = {}
-- The rooms still to come before the bag is refilled, and the last few dealt, newest last.
local bag: { any } = {}
local recent: { any } = {}
-- The shared garage door, ServerStorage.Corridor.RoomDoor.
local roomDoor: Model? = nil

local Room = {}
Room.__index = Room

---------------------------------------------------------------------------------------------------
-- The helpers a room script uses
---------------------------------------------------------------------------------------------------

function Room:Get(name: string): any
	local child = self.Logic:FindFirstChild(name)
	if not child then
		error(`[PuzzleRooms] {self.Model.Name} has no Logic.{name}`, 2)
	end
	return child
end

function Room:Now(): number
	return workspace:GetServerTimeNow()
end

-- Half the player's round trip: how long their press took to get here. A timed room looks back this far, so what
-- they saw is what counts.
function Room:Lag(player: Player): number
	local ok, ping = pcall(function()
		return player:GetNetworkPing()
	end)
	if not ok or type(ping) ~= "number" then
		return 0
	end
	return math.clamp(ping / 2, 0, SETTINGS.MaxLag)
end

function Room:Int(a: number, b: number): number
	return QuickFunctions.RandomInt(a, b)
end

function Room:Float(): number
	return QuickFunctions.RandomFloat()
end

-- A random number in a NumberRange, so a room can vary a little every time it comes up.
function Room:Between(range: NumberRange): number
	return range.Min + (range.Max - range.Min) * QuickFunctions.RandomFloat()
end

function Room:Pick(list: { any }): any
	return QuickFunctions.Pick(list)
end

function Room:Shuffle(list: { any }): { any }
	return QuickFunctions.Shuffle(list)
end

-- The eight corners of a part, as shares of half its size.
local CORNERS = {}
for _, x in { -1, 1 } do
	for _, y in { -1, 1 } do
		for _, z in { -1, 1 } do
			table.insert(CORNERS, Vector3.new(x, y, z))
		end
	end
end

-- The box round all of an instance's parts, lined up with the room. GetBoundingBox lines it up with the model's
-- pivot instead, and imported meshes often have their pivots turned on their side. Returns the box's middle, turned
-- like the room, and its size, so Y is always up.
function Room:Bounds(instance: Instance): (CFrame, Vector3)
	local turn = (self.Logic:FindFirstChild("Entrance") :: BasePart).CFrame.Rotation
	local low, high = Vector3.one * math.huge, -Vector3.one * math.huge
	local parts = if instance:IsA("BasePart") then { instance } else {}
	for _, part in instance:GetDescendants() do
		if part:IsA("BasePart") then
			table.insert(parts, part)
		end
	end
	for _, part in parts do
		local half = part.Size / 2
		for _, corner in CORNERS do
			local point = turn:PointToObjectSpace(part.CFrame * (half * corner))
			low = low:Min(point)
			high = high:Max(point)
		end
	end
	return turn * CFrame.new((low + high) / 2), high - low
end

function Room:Connect(signal: RBXScriptSignal, callback: (...any) -> ()): RBXScriptConnection
	local connection = signal:Connect(callback)
	table.insert(self._connections, connection)
	return connection
end

-- Runs callback every so many seconds until the room is deleted. An error is reported but doesn't stop it.
function Room:Every(seconds: number, callback: () -> ())
	table.insert(
		self._threads,
		task.spawn(function()
			while true do
				task.wait(seconds)
				local ok, problem = pcall(callback)
				if not ok then
					warn(`[PuzzleRooms] {self.Model.Name}: {problem}`)
				end
			end
		end)
	)
end

function Room:After(seconds: number, callback: () -> ())
	table.insert(self._threads, task.delay(seconds, callback))
end

-- Runs callback when the room's entrance door opens, or straight away if it already has.
function Room:OnEnter(callback: () -> ())
	if self.Entered then
		task.spawn(callback)
	else
		table.insert(self._onEnter, callback)
	end
end

-- Runs callback when someone has got into the room, past its entrance, or straight away if someone has. For a puzzle
-- that should start the moment you're in, not while you're still walking up to the door.
function Room:OnArrive(callback: () -> ())
	if self.Arrived then
		task.spawn(callback)
	else
		table.insert(self._onArrive, callback)
	end
end

-- A world prompt: "Pull" and "Lever" show as Pull Lever. Pressed, not held. It needs a clear view of its parent.
function Room:Prompt(parent: Instance, action: string, object: string, onUse: (Player) -> ()): ProximityPrompt
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = action
	prompt.ObjectText = object
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = SETTINGS.PromptDistance
	prompt.RequiresLineOfSight = true
	prompt.Parent = parent
	self:Connect(prompt.Triggered, function(player: Player)
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if self.Destroyed or not humanoid or humanoid.Health <= 0 then
			return
		end
		onUse(player)
	end)
	return prompt
end

-- What the objective panel says while the team's in this room. A second line goes after a \n.
function Room:SetObjective(text: string)
	self.Objective = text
	if self.OnObjective then
		self.OnObjective()
	end
end

-- How far through the room the team is, from 0 to 1. The lamps over the exit, on the room's side, fill up to match.
function Room:SetProgress(share: number)
	if self.ExitDoor then
		self.ExitDoor:SetAttribute("Progress", math.clamp(share, 0, 1))
	end
end

-- Done: the corridor opens the exit door. Only counts once.
function Room:Solve()
	if self.Solved or self.Destroyed then
		return
	end
	self.Solved = true
	self.Model:SetAttribute("Solved", true)
	self:SetProgress(1)
	if self.OnSolved then
		self.OnSolved()
	end
end

---------------------------------------------------------------------------------------------------
-- Used by the corridor
---------------------------------------------------------------------------------------------------

function Room:Enter()
	if self.Entered then
		return
	end
	self.Entered = true
	for _, callback in self._onEnter do
		task.spawn(callback)
	end
	table.clear(self._onEnter)
end

function Room:Arrive()
	if self.Arrived or self.Destroyed then
		return
	end
	self.Arrived = true
	for _, callback in self._onArrive do
		task.spawn(callback)
	end
	table.clear(self._onArrive)
end

function Room:_cleanUp()
	self.Destroyed = true
	for _, thread in self._threads do
		pcall(task.cancel, thread)
	end
	for _, connection in self._connections do
		connection:Disconnect()
	end
	table.clear(self._threads)
	table.clear(self._connections)
end

---------------------------------------------------------------------------------------------------
-- Dealing and placing
---------------------------------------------------------------------------------------------------

-- Every room comes up before any comes again. A room's Weight attribute puts it in the bag that many times. A new
-- bag never starts with one of the last RecentRooms rooms dealt, so a room never comes back soon after itself, even
-- across bags.
local function nextTemplate(): any
	if #bag == 0 then
		local fresh = {}
		for _, template in templates do
			for _ = 1, template.Weight do
				table.insert(fresh, template)
			end
		end
		bag = QuickFunctions.Shuffle(fresh)
		-- Rooms are taken from the end. Swap recent ones away from it, as far as there are other rooms to swap in.
		local keepAway = math.min(SETTINGS.RecentRooms, #templates - 1)
		for position = #bag, math.max(#bag - keepAway + 1, 1), -1 do
			if table.find(recent, bag[position]) then
				for other = position - 1, 1, -1 do
					if not table.find(recent, bag[other]) then
						bag[position], bag[other] = bag[other], bag[position]
						break
					end
				end
			end
		end
	end
	local template = table.remove(bag)
	table.insert(recent, template)
	while #recent > SETTINGS.RecentRooms do
		table.remove(recent, 1)
	end
	return template
end

-- A door for one side of a room: the room's own, if it has one, or the shared door on the room's spot.
local function fitDoor(model: Model, logic: Instance, side: string): Model?
	local own = model:FindFirstChild(side .. "Door")
	if own then
		return own :: Model
	end
	local spot = logic:FindFirstChild(side .. "DoorSpot") :: BasePart?
	if not spot or not roomDoor then
		return nil
	end
	local door = roomDoor:Clone()
	door.Name = side .. "Door"
	door:PivotTo(spot.CFrame)
	door.Parent = model
	return door
end

-- Each face of a door's lamps says whether it faces into the room or out to the corridor, so the room side of the
-- exit can show the room's progress.
local function markLampFaces(door: Model, inward: Vector3)
	local middle = door:GetPivot().Position
	for _, lamps in door:GetChildren() do
		if lamps.Name == "GateLights" and lamps:IsA("Model") then
			local facing = (lamps:GetBoundingBox().Position - middle):Dot(inward)
			lamps:SetAttribute("Facing", if facing > 0 then "Room" else "Corridor")
		end
	end
end

function PuzzleRooms.Load(): boolean
	-- Every room script is loaded, whether its room is in ServerStorage.Rooms or not, so the events they serve (like
	-- Whack Panel's HitButton) always exist and no client is left waiting for one.
	for _, module in script:GetChildren() do
		if module:IsA("ModuleScript") then
			local ok, problem = pcall(require, module)
			if not ok then
				warn(`[PuzzleRooms] {module.Name} failed to load: {problem}`)
			end
		end
	end
	local corridor = ServerStorage:FindFirstChild("Corridor")
	roomDoor = corridor and corridor:FindFirstChild("RoomDoor") :: Model?
	if roomDoor then
		-- Clones keep tags and attributes, so every door is a corridor door from the moment it reaches a client.
		roomDoor:AddTag(DOOR_TAG)
		roomDoor:SetAttribute("State", "Closed")
	end
	local folder = ServerStorage:FindFirstChild("Rooms")
	for _, model in if folder then folder:GetChildren() else {} do
		local name = model:GetAttribute("Room")
		local source = if type(name) == "string" then script:FindFirstChild(name) else nil
		local logic = model:FindFirstChild("Logic")
		local function hasDoor(side: string): boolean
			return model:FindFirstChild(side .. "Door") ~= nil
				or (roomDoor ~= nil and logic ~= nil and logic:FindFirstChild(side .. "DoorSpot") ~= nil)
		end
		local ready = model:IsA("Model")
			and source ~= nil
			and source:IsA("ModuleScript")
			and logic ~= nil
			and logic:FindFirstChild("Entrance") ~= nil
			and logic:FindFirstChild("Exit") ~= nil
			and hasDoor("Entrance")
			and hasDoor("Exit")
		if not ready then
			warn(
				`[PuzzleRooms] Skipping ServerStorage.Rooms.{model.Name}: it needs a Room attribute naming a script in`
					.. " ServerModules.PuzzleRooms, Logic.Entrance, Logic.Exit, and for each side a door spot (with"
					.. " ServerStorage.Corridor.RoomDoor) or a door of its own."
			)
			continue
		end
		local roomModel = model :: Model
		roomModel.PrimaryPart = (logic :: Instance):FindFirstChild("Entrance") :: BasePart
		for _, side in { "Entrance", "Exit" } do
			local own = roomModel:FindFirstChild(side .. "Door")
			if own then
				own:AddTag(DOOR_TAG)
				own:SetAttribute("State", "Closed")
			end
		end
		local weight = roomModel:GetAttribute("Weight")
		table.insert(templates, {
			Model = roomModel,
			Script = require(source :: ModuleScript) :: any,
			Weight = if type(weight) == "number" and weight >= 1 then math.floor(weight) else 1,
		})
	end
	return #templates > 0
end

-- The next room from the bag, its entrance on this seam, with its doors, set up and in the world.
function PuzzleRooms.Place(where: CFrame, parent: Instance, number: number): any
	local template = nextTemplate()
	local model = template.Model:Clone()
	model:PivotTo(where)
	model:SetAttribute("Number", number)
	local logic = model:FindFirstChild("Logic") :: Instance
	local entrance = logic:FindFirstChild("Entrance") :: BasePart
	local exit = logic:FindFirstChild("Exit") :: BasePart
	local entranceDoor = fitDoor(model, logic, "Entrance") :: Model
	local exitDoor = fitDoor(model, logic, "Exit") :: Model
	markLampFaces(entranceDoor, entrance.CFrame.LookVector)
	markLampFaces(exitDoor, -exit.CFrame.LookVector)
	-- Every room starts at no progress, so the lamps over its exit start all red. Its script moves them on.
	exitDoor:SetAttribute("Progress", 0)
	local name = model:GetAttribute("Room")
	local settings = SETTINGS[name] or {}
	local room = setmetatable({
		Model = model,
		Logic = logic,
		Settings = settings,
		Number = number,
		Objective = settings.Objective or "",
		EntranceDoor = entranceDoor,
		ExitDoor = exitDoor,
		ExitSeam = exit.CFrame,
		Entered = false,
		Arrived = false,
		Solved = false,
		Destroyed = false,
		OnSolved = nil,
		OnObjective = nil,
		_threads = {},
		_connections = {},
		_onEnter = {},
		_onArrive = {},
	}, Room)
	model.Destroying:Once(function()
		room:_cleanUp()
	end)
	-- Set up before it's in the world, so players never see it change.
	local ok, problem = pcall(template.Script.Setup, room)
	if not ok then
		warn(`[PuzzleRooms] {model.Name} failed to set up: {problem}`)
	end
	local art = model:FindFirstChild("Art")
	if art and number >= SETTINGS.Blackout.From and QuickFunctions.Chance(SETTINGS.Blackout.Chance) then
		Blackout.Darken(art)
		model:SetAttribute("Blackout", true)
	end
	model.Parent = parent
	return room
end

return PuzzleRooms
