--[=[
	ShellGame
	Job: Shell Game on this client (tag ShellGame on its Logic.Crates).
	- The crates: at their slots, each lifted and dropped by slot (the Up and Down attributes, on the shared clock), and
	  during a shuffle wherever shared/SharedModules/ShellShuffle says: sliding along the table, or flying over in an
	  arc and turning half round, never through each other. A whoosh as one goes over, a thunk as one lands.
	- The key: at KeySlot (sliding over from KeyFrom, from KeyMoveAt), shown with its glow only while the crate over it
	  is up and nothing's shuffling. It floats halfway between the table and the lifted crate, stood on its edge, turning
	  and bobbing (owner, 2026-12-06: "make it more obvious where the key starts ... floating between the table and the
	  lifted box"), and sinks as the crate comes back down, going out of sight before the crate reaches it. When someone
	  takes it (KeyTakenAt, KeyHolder), it rises, turns and flies to them, and it's gone.
	- Each pick: a chime if it's right, a buzz if it's wrong.
	- The keyhole, in the exit door's panel: its Unlock prompt only shows on your screen while you hold the key (your
	  RoomItem attribute is "Key"). At UnlockAt a key goes into it and turns with a clunk, and its ring turns green.
	  The key stays in the panel, so it rises with the door.
	The server side is ServerModules/PuzzleRooms/ShellGame. Numbers are in GameSettings.PuzzleRooms.ShellGame.
	Public: ShellGame.Init()
]=]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local SharedModules = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("SharedModules")
local GameSettings = require(SharedModules:WaitForChild("GameSettings"))
local ShellShuffle = require(SharedModules:WaitForChild("ShellShuffle"))

local Common = require(script.Parent:WaitForChild("Common"))

local GAME = GameSettings.PuzzleRooms.ShellGame

local ShellGame = {}

-- Rooms further than this from the camera aren't drawn, in studs.
local DRAW_DISTANCE = 180
-- The key, flying to whoever took it: up this far first, and turning this many times on the way.
local TAKE_RISE, TAKE_TURNS = 1.8, 1.5
-- Going into the keyhole: from this far out, to this far, then a quarter turn.
local INSERT_FROM, INSERT_TO = 1.4, 0.2
local INSERT_TIME, TURN_START, TURN_TIME = 0.25, 0.3, 0.3

local localPlayer = Players.LocalPlayer

type Crate = {
	Parts: { BasePart },
	Offsets: { CFrame }, -- Each part from the crate's middle as it rests.
}

type Room = {
	Folder: Instance,
	Crates: { [number]: Crate },
	Slots: { [number]: BasePart },
	Key: BasePart?,
	KeyOffset: CFrame, -- The key from its slot's middle, lying on the table as the builder put it.
	KeyUpright: CFrame, -- Its turn stood on its edge, for floating.
	KeyHalf: number, -- Half its height stood on its edge, in studs, at its own size.
	KeySize: Vector3, -- Its own size. It's shown bigger while it floats (KeyScale).
	KeyGlow: Light?,
	Shuffle: ShellShuffle.Shuffle?,
	MoveIndex: number, -- The shuffle's move drawn last frame, 0 for none, for its sounds.
	Heights: { [number]: number }, -- Each slot's lift last frame, for the lift and land sounds.
	TakenSound: boolean,
	Keyhole: Instance?,
	UnlockPrompt: ProximityPrompt?,
	Unlocking: Unlocking?,
}

type Unlocking = {
	Key: BasePart, -- A copy of the key, in the keyhole.
	Ring: BasePart?, -- The keyhole's neon ring.
	Light: Light?,
	Face: Vector3, -- The middle of the keyhole's front.
	Inward: Vector3, -- From the room into the door.
	Done: boolean,
}

local rooms: { [Instance]: Room } = {}

local function clamp01(x: number): number
	return math.clamp(x, 0, 1)
end

local function outQuad(x: number): number
	return 1 - (1 - x) * (1 - x)
end

local function inQuad(x: number): number
	return x * x
end

local function inOutSine(x: number): number
	return -(math.cos(math.pi * x) - 1) / 2
end

-- The middle of a crate resting at a slot, or part way between two.
local function slotPoint(room: Room, slot: number): Vector3
	local low = math.clamp(math.floor(slot), 1, 2)
	local k = slot - low
	return room.Slots[low].Position:Lerp(room.Slots[low + 1].Position, k)
end

-- How high the crate at a slot is lifted, from that slot's Up and Down times.
local function liftHeight(room: Room, slot: number, now: number): number
	local folder = room.Folder
	local upAt = folder:GetAttribute(`Up{slot}`)
	local downAt = folder:GetAttribute(`Down{slot}`)
	if type(upAt) ~= "number" or now < upAt then
		return 0
	end
	local share = outQuad(clamp01((now - upAt) / GAME.LiftTime))
	if type(downAt) == "number" and downAt >= upAt and now >= downAt then
		share *= 1 - inQuad(clamp01((now - downAt) / GAME.DropTime))
	end
	return share * (folder:GetAttribute("LaneHeight") or 3.7)
end

-- Whether a shuffle move sends any crate over the top.
local function flies(move: ShellShuffle.Move): boolean
	return move.Lanes[1] > 0 or move.Lanes[2] > 0 or move.Lanes[3] > 0
end

local function setLocalPrompt(room: Room)
	if room.UnlockPrompt then
		room.UnlockPrompt.Enabled = localPlayer:GetAttribute("RoomItem") == "Key" and room.Folder:GetAttribute("UnlockAt") == nil
	end
end

local function watchRoom(folder: Instance): { RBXScriptConnection }?
	local logic = folder.Parent :: Instance
	local model = logic.Parent :: Instance
	local slotsFolder = logic:WaitForChild("Slots", 10)
	if not slotsFolder then
		return nil
	end
	local room: Room = {
		Folder = folder,
		Crates = {},
		Slots = {},
		Key = nil,
		KeyOffset = CFrame.identity,
		KeyUpright = CFrame.identity,
		KeyHalf = 0.4,
		KeySize = Vector3.one,
		KeyGlow = nil,
		Shuffle = nil,
		MoveIndex = 0,
		Heights = { 0, 0, 0 },
		TakenSound = false,
		Keyhole = nil,
		UnlockPrompt = nil,
		Unlocking = nil,
	}
	for index = 1, 3 do
		room.Slots[index] = slotsFolder:WaitForChild(`Slot{index}`, 10) :: BasePart
		local crate = folder:WaitForChild(`Crate{index}`, 10)
		if not crate or not room.Slots[index] then
			return nil
		end
		-- The server never moves a crate, so each one's first place is resting at its own slot.
		local rest = room.Slots[index].CFrame
		local parts, offsets = {}, {}
		for _, part in crate:GetDescendants() do
			if part:IsA("BasePart") then
				table.insert(parts, part)
				table.insert(offsets, rest:ToObjectSpace(part.CFrame))
			end
		end
		room.Crates[index] = { Parts = parts, Offsets = offsets }
	end
	local key = logic:WaitForChild("Key", 10) :: BasePart?
	if key then
		room.Key = key
		room.KeyOffset = room.Slots[2].CFrame:ToObjectSpace(key.CFrame)
		-- Turned a quarter about its long side, so its flat face stands upright.
		room.KeyUpright = room.KeyOffset.Rotation * CFrame.Angles(math.rad(90), 0, 0)
		room.KeyHalf = key.Size.Z / 2
		room.KeySize = key.Size
		room.KeyGlow = key:FindFirstChild("Glow") :: Light?
		key.Transparency = 1
	end
	local door = model:WaitForChild("ExitDoor", 10)
	room.Keyhole = door and door:FindFirstChild("Keyhole", true)
	room.UnlockPrompt = room.Keyhole and room.Keyhole:FindFirstChildWhichIsA("ProximityPrompt", true)
	room.Shuffle = ShellShuffle.Decode(folder:GetAttribute("Shuffle"))
	rooms[folder] = room
	setLocalPrompt(room)

	return {
		folder:GetAttributeChangedSignal("Shuffle"):Connect(function()
			room.Shuffle = ShellShuffle.Decode(folder:GetAttribute("Shuffle"))
			room.MoveIndex = 0
		end),
		folder:GetAttributeChangedSignal("PickedAt"):Connect(function()
			local slot = room.Slots[folder:GetAttribute("Picked") or 0]
			if folder:GetAttribute("Result") == "Right" then
				Common.PlayAt("Correct", slot, 1, 0.8)
			else
				Common.PlayAt("Wrong", slot, 1, 0.6)
			end
		end),
		folder:GetAttributeChangedSignal("UnlockAt"):Connect(function()
			setLocalPrompt(room)
		end),
		localPlayer:GetAttributeChangedSignal("RoomItem"):Connect(function()
			setLocalPrompt(room)
		end),
	}
end

-- The key going into the keyhole and turning. A copy of the key, in the keyhole, which is in the door's panel.
local function drawUnlock(room: Room, now: number)
	local unlockAt = room.Folder:GetAttribute("UnlockAt")
	local keyhole = room.Keyhole
	local prompt = room.UnlockPrompt
	local spot = prompt and prompt.Parent
	if type(unlockAt) ~= "number" or not keyhole or not room.Key or not (spot and spot:IsA("Attachment")) then
		return
	end
	local t = now - unlockAt
	if t < 0 then
		return
	end
	local state = room.Unlocking
	if not state then
		-- The keyhole's middle, before the copy goes in. Its prompt sits out from it, on the room's side.
		local middle, count = Vector3.zero, 0
		local ring: BasePart? = nil
		for _, part in keyhole:GetDescendants() do
			if part:IsA("BasePart") then
				middle += part.Position
				count += 1
				if part.Material == Enum.Material.Neon then
					ring = part
				end
			end
		end
		middle /= math.max(count, 1)
		local inward = (middle - (spot :: Attachment).WorldPosition).Unit
		local copy = room.Key:Clone()
		copy:ClearAllChildren()
		copy.Size = room.KeySize
		copy.Transparency = 0
		copy.Anchored = true
		copy.CanCollide = false
		copy.CanQuery = false
		copy.Parent = keyhole
		state = {
			Key = copy,
			Ring = ring,
			Light = keyhole:FindFirstChildWhichIsA("Light", true),
			Face = middle - inward * 0.05,
			Inward = inward,
			Done = false,
		}
		room.Unlocking = state
	end
	local unlocking = state :: Unlocking
	if unlocking.Done then
		return
	end
	-- Its long side points into the door, its flat side upright, then it turns a quarter round.
	local inward = unlocking.Inward
	local depth = INSERT_FROM + (INSERT_TO - INSERT_FROM) * outQuad(clamp01(t / INSERT_TIME))
	local turn = math.rad(90) * inOutSine(clamp01((t - TURN_START) / TURN_TIME))
	local sideways = inward:Cross(Vector3.yAxis).Unit
	unlocking.Key.CFrame = CFrame.fromMatrix(unlocking.Face - inward * depth, inward, sideways) * CFrame.Angles(turn, 0, 0)
	if t >= TURN_START + TURN_TIME then
		unlocking.Done = true
		Common.PlayAt("LeverPull", unlocking.Key, 1.5, 0.6)
		Common.PlayAt("Correct", unlocking.Key, 1.2, 0.7)
		if unlocking.Ring then
			unlocking.Ring.Color = GAME.KeyholeOpen
		end
		if unlocking.Light then
			unlocking.Light.Color = GAME.KeyholeOpen
		end
	end
end

local moveParts: { BasePart } = {}
local moveFrames: { CFrame } = {}

local function draw(room: Room, now: number)
	local folder = room.Folder
	local laneHeight = folder:GetAttribute("LaneHeight") or 3.7

	-- Where each crate is: in a shuffle, or resting at its slot, lifted or not.
	local poses: { [number]: ShellShuffle.Pose }, running = {}, false
	local shuffle = room.Shuffle
	if shuffle then
		poses, running = ShellShuffle.Poses(shuffle, now, laneHeight)
	else
		for slot = 1, 3 do
			poses[slot] = { Slot = slot, Height = 0, Spin = 0 }
		end
	end

	-- The shuffle's sounds: a whoosh as a move with a crate going over starts, a thunk as it lands.
	local moveIndex = 0
	if running and shuffle then
		local elapsed = now - shuffle.StartAt
		for index, start in shuffle.Starts do
			if start <= elapsed then
				moveIndex = index
			end
		end
	end
	if moveIndex ~= room.MoveIndex and shuffle then
		local finished = shuffle.Moves[room.MoveIndex]
		if finished and flies(finished) then
			Common.PlayAt("ButtonClick", room.Slots[2], 0.55, 0.5)
		end
		local starting = shuffle.Moves[moveIndex]
		if starting and flies(starting) then
			Common.PlayAt("Hiss", room.Slots[2], 2.4, 0.12)
		end
		room.MoveIndex = moveIndex
	end

	for crate, pose in poses do
		if not running then
			-- Resting: lifted by its slot's Up and Down.
			pose.Height = liftHeight(room, math.round(pose.Slot), now)
		end
		local crateState = room.Crates[crate]
		if crateState then
			local frame = CFrame.new(slotPoint(room, pose.Slot) + Vector3.yAxis * pose.Height)
				* CFrame.Angles(0, pose.Spin, 0)
			for index, part in crateState.Parts do
				table.insert(moveParts, part)
				table.insert(moveFrames, frame * crateState.Offsets[index])
			end
		end
	end

	-- A creak as a crate starts up, a thunk as it lands back on the table.
	if not running then
		for slot = 1, 3 do
			local height = liftHeight(room, slot, now)
			local was = room.Heights[slot]
			if was <= 0 and height > 0 then
				Common.PlayAt("Hiss", room.Slots[slot], 1.6, 0.18)
			elseif was > 0 and height <= 0 then
				Common.PlayAt("ButtonClick", room.Slots[slot], 0.55, 0.5)
			end
			room.Heights[slot] = height
		end
	else
		room.Heights = { 0, 0, 0 }
	end

	-- The key.
	local key = room.Key
	if key then
		local keySlot = folder:GetAttribute("KeySlot") or 2
		local holder = folder:GetAttribute("KeyHolder") or 0
		local takenAt = folder:GetAttribute("KeyTakenAt")
		local slot: number = keySlot
		local moveAt = folder:GetAttribute("KeyMoveAt")
		local from = folder:GetAttribute("KeyFrom")
		if type(moveAt) == "number" and type(from) == "number" and now >= moveAt and now < moveAt + GAME.SlideTime then
			slot = from + (keySlot - from) * inOutSine((now - moveAt) / GAME.SlideTime)
		end
		-- How high the crate over it is: any crate, while it slides along under them all.
		local over = if slot ~= math.round(slot) then laneHeight else room.Heights[math.round(slot)] or 0
		-- Floating between the table and that crate, its middle KeyFloat of the way up the gap, turning and bobbing,
		-- and shown KeyScale times its size, so it's plain to see from anywhere at the table.
		local scale = GAME.KeyScale
		local keyHalf = room.KeyHalf * scale
		local tableHeight = room.KeyOffset.Position.Y - room.KeySize.Y / 2
		local bob = GAME.KeyBob * math.sin(now * 2.4) * clamp01(over / laneHeight)
		local onTable = CFrame.new(slotPoint(room, slot) + Vector3.yAxis * (tableHeight + keyHalf + over * GAME.KeyFloat + bob))
			* CFrame.Angles(0, now * GAME.KeySpin, 0)
			* room.KeyUpright
		local shown, frame, glow = false, onTable, 1
		local taking = holder ~= 0 and type(takenAt) == "number" and now >= takenAt
		if taking then
			-- Up off the table, turning, then off to whoever took it, fading as it reaches them.
			local t = clamp01((now - (takenAt :: number)) / GAME.TakeTime)
			local taker = Players:GetPlayerByUserId(holder)
			local character = taker and taker.Character
			local head = character and character:FindFirstChild("Head") :: BasePart?
			local target = if taker == localPlayer and workspace.CurrentCamera
				then workspace.CurrentCamera.CFrame.Position - Vector3.yAxis * 0.6
				elseif head then head.Position
				else onTable.Position + Vector3.yAxis * 4
			local rise = onTable.Position + Vector3.yAxis * TAKE_RISE
			local position = if t < 0.35
				then onTable.Position:Lerp(rise, outQuad(t / 0.35))
				else rise:Lerp(target, inQuad((t - 0.35) / 0.65))
			frame = CFrame.new(position) * CFrame.Angles(0, TAKE_TURNS * 2 * math.pi * t, 0) * onTable.Rotation
			-- Back to its own size as it reaches them.
			scale = GAME.KeyScale + (1 - GAME.KeyScale) * t
			shown = t < 1
			glow = 1 + 1.5 * (1 - t)
			if not room.TakenSound then
				room.TakenSound = true
				Common.PlayAt("Pickup", room.Slots[math.clamp(math.round(keySlot), 1, 3)], 1, 1)
			end
		elseif holder == 0 and not running and folder:GetAttribute("UnlockAt") == nil then
			room.TakenSound = false
			-- Showing while the crate over it is up, and out of sight just before the crate coming down would touch it.
			shown = over > (2 * keyHalf) / (1 - GAME.KeyFloat) + 0.1
			-- A soft pulse, so it catches the eye.
			glow = 1 + 0.25 * math.sin(now * 6)
		end
		key.Transparency = if shown then 0 else 1
		local size = room.KeySize * (if shown then scale else 1)
		if key.Size ~= size then
			key.Size = size
		end
		if room.KeyGlow then
			room.KeyGlow.Enabled = shown
			room.KeyGlow.Brightness = 1.4 * glow
		end
		if shown and frame then
			key.CFrame = frame
		end
	end

	drawUnlock(room, now)
end

function ShellGame.Init()
	Common.Follow("ShellGame", watchRoom, function(folder)
		rooms[folder] = nil
	end)
	RunService.RenderStepped:Connect(function()
		local now = Common.Now()
		table.clear(moveParts)
		table.clear(moveFrames)
		for _, room in rooms do
			local middle = room.Slots[2]
			if middle and Common.Near(middle.Position, DRAW_DISTANCE) then
				draw(room, now)
			end
		end
		if #moveParts > 0 then
			workspace:BulkMoveTo(moveParts, moveFrames, Enum.BulkMoveMode.FireCFrameChanged)
		end
	end)
end

return ShellGame
