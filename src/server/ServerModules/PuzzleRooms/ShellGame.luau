--[=[
	ShellGame
	Job: Puzzle room design 8, built by the owner as "PuzzleRoom7". Three upside-down crates on a long table, and a key.
	It starts StartDelay seconds after someone gets into the room (room:OnArrive). The crates lift to show the key on
	the table under one of them, drop over it, and shuffle: they swap places, slide under each other and fly over the
	top. Then everyone picks: press the crate you think the key is under, and it lifts. Right, and the next round
	shuffles from there, a little harder (more moves, a little faster, and in later rounds swaps across the whole
	table and all three moving at once; decoy hops too, if a round's Weights ask for them). Wrong, and the crate with the key lifts too, so you see where it went; then the key
	slides to a random crate and it all starts again from round 1 (owner, 2026-12-06: "if you get it wrong, you start
	over"). Rounds rounds in a row, and whoever picked last takes the key: it flies to them and sits in their toolbar
	(their RoomItem attribute). They unlock the exit door with it at the keyhole, which opens both doors.
	If the key's holder dies, is caught or leaves, the key goes back on the table, with the crates up, for anyone to
	take. The exit's lamps show the rounds won.
	The shuffle is worked out by shared/SharedModules/ShellShuffle: the server writes each whole shuffle on the room as
	one string, and every client moves the crates from it on the shared clock (client/Run/RoomEffects/ShellGame). The
	server never moves a crate itself: it only says which slot is lifted when (Up1 to Up3, Down1 to Down3), where the
	key is when it shows (KeySlot, and KeyFrom and KeyMoveAt while it slides), each pick (Picked, PickedAt, Result),
	who has the key (KeyHolder, KeyTakenAt) and when it's used (UnlockAt), all on Logic.Crates, which is tagged ShellGame.
	The model is ServerStorage.Rooms.ShellGame: Logic.Crates (Crate1 to Crate3, Index 1 to 3 left to right as you face
	the exit), Logic.Slots (Slot1 to Slot3, where each crate rests, with a PromptSpot over it), Logic.Key (on the
	table under the middle crate, with a Glow light), Logic.Keyhole (on the exit door's panel; it's moved into the
	door's Panel as the room is set up, so it rises with the door) and Logic.Table.
	Public: ShellGame.Setup(room)
]=]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ShellShuffle = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("SharedModules"):WaitForChild("ShellShuffle"))

local ShellGame = {}

-- The kinds of move a shuffle is made of. Each says where the crate at each slot goes and in which lane, so two
-- crates that pass each other are always in different lanes (see ShellShuffle) and never touch.

-- Two crates next to each other swap: one slides along the table, the other goes over it.
local function adjacentSwap(room: any): ({ number }, { number })
	local left = room:Int(1, 2)
	local dest, lanes = { 1, 2, 3 }, { 0, 0, 0 }
	dest[left], dest[left + 1] = left + 1, left
	lanes[if room:Float() < 0.5 then left else left + 1] = 1
	return dest, lanes
end

-- The two end crates swap across the whole table, over the middle one, one higher than the other.
local function outerSwap(room: any): ({ number }, { number })
	local high = room:Float() < 0.5
	return { 3, 2, 1 }, { if high then 2 else 1, 0, if high then 1 else 2 }
end

-- All three move at once: two step along together, and the third goes the long way round, over or under them.
local function rotate(room: any): ({ number }, { number })
	local right = room:Float() < 0.5
	local dest = if right then { 2, 3, 1 } else { 3, 1, 2 }
	local long = if right then 3 else 1
	local pairLane = if room:Float() < 0.5 then 0 else 1
	local lanes = { pairLane, pairLane, pairLane }
	lanes[long] = 1 - pairLane
	return dest, lanes
end

-- One crate hops on the spot and turns. Nothing changes places: it's there to catch your eye.
local function hop(room: any): ({ number }, { number })
	local lanes = { 0, 0, 0 }
	lanes[room:Int(1, 3)] = 1
	return { 1, 2, 3 }, lanes
end

local KINDS: { [string]: (any) -> ({ number }, { number }) } = {
	Adjacent = adjacentSwap,
	Outer = outerSwap,
	Rotate = rotate,
	Hop = hop,
}

-- Whether doing this move straight after that one puts everything back as it was.
local function undoes(previous: { number }, dest: { number }): boolean
	for slot = 1, 3 do
		if dest[previous[slot]] ~= slot then
			return false
		end
	end
	return true
end

function ShellGame.Setup(room: any)
	local S = room.Settings
	local crates = room:Get("Crates")
	local key = room:Get("Key") :: BasePart
	local keyhole = room:Get("Keyhole")

	local slots: { [number]: BasePart } = {}
	for _, slot in room:Get("Slots"):GetChildren() do
		slots[slot:GetAttribute("Index")] = slot :: BasePart
	end
	local _, crateSize = room:Bounds(crates:FindFirstChild("Crate1") :: Instance)
	local laneHeight = crateSize.Y + S.LaneGap

	-- The keyhole is on the exit door's panel, so it goes up with the door.
	local exitSeam = (room:Get("Exit") :: BasePart).CFrame
	local panel = room.ExitDoor and room.ExitDoor:FindFirstChild("Panel")
	local keyholeMiddle = room:Bounds(keyhole)
	if panel then
		keyhole.Parent = panel
	end

	crates:AddTag("ShellGame")
	crates:SetAttribute("LaneHeight", laneHeight)
	crates:SetAttribute("KeyHolder", 0)

	local phase = "Waiting" -- Waiting, Reveal, Shuffle, Pick, Result, Unlock, Dropped, Done
	local round = 1
	local order = { 1, 2, 3 } -- The crate at each slot.
	local keySlot = room:Int(1, 3)
	local up: { [number]: boolean } = { false, false, false } -- Which slots are lifted (or on their way up).
	local holder: Player? = nil

	crates:SetAttribute("KeySlot", keySlot)

	local function objective(text: string, withRound: boolean)
		room:SetObjective(if withRound then `{text}\nRound {round}/{S.Rounds}` else text)
	end

	-- Lifting and dropping, by slot. Times are on the shared clock, so a drop can be set to come a little later.
	local function lift(slot: number, at: number)
		up[slot] = true
		crates:SetAttribute(`Up{slot}`, at)
		crates:SetAttribute(`Down{slot}`, nil)
	end
	local function drop(slot: number, at: number)
		up[slot] = false
		crates:SetAttribute(`Down{slot}`, at)
	end

	-- A crate prompt over each slot, only on while it's time to pick.
	local cratePrompts: { ProximityPrompt } = {}
	local pick: (Player, number) -> ()
	for index, slot in slots do
		local prompt = room:Prompt(slot:FindFirstChild("PromptSpot") :: Instance, "Lift", "Crate", function(player: Player)
			pick(player, index)
		end)
		prompt.MaxActivationDistance = S.CrateReach
		-- The crates themselves would hide it.
		prompt.RequiresLineOfSight = false
		prompt.Enabled = false
		cratePrompts[index] = prompt
	end
	local function setPicking(on: boolean)
		for _, prompt in cratePrompts do
			prompt.Enabled = on
		end
	end

	-- A shuffle for this round: Moves moves, each a little quicker than the last, of the kinds this round uses. The key's
	-- crate always moves in at least KeyMoveShare of them, and no move ever just undoes the one before.
	local function makeMoves(): { ShellShuffle.Move }
		local tier = S.RoundSettings[math.clamp(round, 1, #S.RoundSettings)]
		local kinds, total = {}, 0
		for name, weight in tier.Weights do
			if weight > 0 and KINDS[name] then
				table.insert(kinds, { Name = name, Weight = weight })
				total += weight
			end
		end
		table.sort(kinds, function(a, b)
			return a.Name < b.Name
		end)
		local best: { ShellShuffle.Move } = {}
		for _ = 1, 40 do
			local count = room:Int(tier.Moves.Min, tier.Moves.Max)
			local moves: { ShellShuffle.Move } = {}
			local slot, keyMoves = keySlot, 0
			for index = 1, count do
				local dest, lanes
				for _ = 1, 8 do
					local roll = room:Float() * total
					local chosen = kinds[#kinds].Name
					for _, kind in kinds do
						roll -= kind.Weight
						if roll <= 0 then
							chosen = kind.Name
							break
						end
					end
					dest, lanes = KINDS[chosen](room)
					if index == 1 or not undoes(moves[index - 1].Dest, dest) then
						break
					end
				end
				local share = if count > 1 then (index - 1) / (count - 1) else 0
				table.insert(moves, {
					Dest = dest,
					Lanes = lanes,
					Time = tier.StartTime + (tier.EndTime - tier.StartTime) * share,
				})
				if dest[slot] ~= slot then
					keyMoves += 1
				end
				slot = dest[slot]
			end
			best = moves
			if keyMoves >= math.ceil(count * S.KeyMoveShare) then
				break
			end
		end
		return best
	end

	local function startShuffle()
		if room.Solved or room.Destroyed then
			return
		end
		phase = "Shuffle"
		objective(S.WatchObjective, true)
		local text = ShellShuffle.Encode(order, room:Now(), makeMoves())
		-- Read back from the string, so the server follows exactly the shuffle every client draws.
		local shuffle = ShellShuffle.Decode(text) :: ShellShuffle.Shuffle
		crates:SetAttribute("Shuffle", text)
		keySlot = ShellShuffle.Follow(shuffle, keySlot)
		order = ShellShuffle.FinalOrder(shuffle)
		room:After(shuffle.Length + S.SettleTime, function()
			if room.Solved or room.Destroyed then
				return
			end
			phase = "Pick"
			objective(S.PickObjective, true)
			setPicking(true)
		end)
	end

	-- Every crate up, the key shown (sliding to newSlot if it's moving), every crate down, then a shuffle.
	local function reveal(newSlot: number)
		phase = "Reveal"
		objective(S.WatchObjective, true)
		local now = room:Now()
		local hold = S.LiftTime + S.ShowTime
		if newSlot ~= keySlot then
			crates:SetAttribute("KeyFrom", keySlot)
			crates:SetAttribute("KeyMoveAt", now + S.LiftTime)
			hold += S.SlideTime
		end
		keySlot = newSlot
		crates:SetAttribute("KeySlot", keySlot)
		for slot = 1, 3 do
			if not up[slot] then
				lift(slot, now)
			end
			drop(slot, now + hold)
		end
		room:After(hold + S.DropTime + S.Pause, startShuffle)
	end

	-- The key, to this player: it flies to them at at, and from then on it's in their toolbar.
	local takePrompt: ProximityPrompt
	local function giveKey(player: Player, at: number)
		holder = player
		phase = "Unlock"
		takePrompt.Enabled = false
		crates:SetAttribute("KeyTakenAt", at)
		crates:SetAttribute("KeyHolder", player.UserId)
		objective(S.UnlockObjective, false)
		local now = room:Now()
		room:After(math.max(at - now, 0) + S.TakeTime, function()
			if holder == player and player.Parent then
				player:SetAttribute("RoomItem", "Key")
			end
		end)
		for slot = 1, 3 do
			if up[slot] then
				drop(slot, at + S.TakeTime)
			end
		end
	end

	function pick(player: Player, index: number)
		if phase ~= "Pick" or room.Solved then
			return
		end
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
		local spot = slots[index]:FindFirstChild("PromptSpot") :: Attachment
		if not root or player:GetAttribute("Caught") then
			return
		end
		-- A little further than the prompt reaches, since they may have moved while the press was on its way.
		if (root.Position - spot.WorldPosition).Magnitude > S.CrateReach + S.ReachSlack then
			return
		end
		phase = "Result"
		setPicking(false)
		local now = room:Now()
		local right = index == keySlot
		crates:SetAttribute("KeySlot", keySlot)
		crates:SetAttribute("Picked", index)
		crates:SetAttribute("Result", if right then "Right" else "Wrong")
		crates:SetAttribute("PickedAt", now)
		lift(index, now)
		if right then
			room:SetProgress(round / (S.Rounds + 1))
			if round >= S.Rounds then
				giveKey(player, now + S.LiftTime + S.TakeDelay)
			else
				round += 1
				objective(S.WatchObjective, true)
				drop(index, now + S.RightShow)
				room:After(S.RightShow + S.DropTime + S.Pause, startShuffle)
			end
		else
			-- Show where it really was, then start again from round 1 with the key under a random crate.
			lift(keySlot, now + S.WrongKeyDelay)
			round = 1
			objective(S.WatchObjective, true)
			room:SetProgress(0)
			room:After(S.WrongShow, function()
				if not room.Solved and not room.Destroyed then
					reveal(room:Int(1, 3))
				end
			end)
		end
	end

	-- Taking the key back off the table, after its holder was lost.
	takePrompt = room:Prompt(key, "Take", "Key", function(player: Player)
		if phase ~= "Dropped" or player:GetAttribute("Caught") then
			return
		end
		giveKey(player, room:Now())
	end)
	takePrompt.RequiresLineOfSight = false
	takePrompt.MaxActivationDistance = S.CrateReach
	takePrompt.Enabled = false

	-- The key goes back on the table, under the middle crate's slot, with every crate up, for anyone to take.
	local function dropKey()
		local lost = holder
		holder = nil
		if lost and lost.Parent then
			lost:SetAttribute("RoomItem", nil)
		end
		phase = "Dropped"
		keySlot = 2
		crates:SetAttribute("KeySlot", keySlot)
		crates:SetAttribute("KeyHolder", 0)
		local now = room:Now()
		for slot = 1, 3 do
			if not up[slot] then
				lift(slot, now)
			end
		end
		takePrompt.Enabled = true
		objective(S.TakeObjective, false)
	end

	-- The keyhole: only the key's holder can use it (each client also hides its prompt from everyone else).
	local spot = Instance.new("Attachment")
	spot.Name = "PromptSpot"
	local plate = keyhole:FindFirstChildWhichIsA("BasePart", true) :: BasePart
	spot.Parent = plate
	spot.WorldPosition = keyholeMiddle.Position - exitSeam.LookVector * S.KeyholeOut
	local unlockPrompt = room:Prompt(spot, "Unlock", "Door", function(player: Player)
		if phase ~= "Unlock" or player ~= holder or room.Solved then
			return
		end
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if not root or (root.Position - spot.WorldPosition).Magnitude > S.KeyholeReach + S.ReachSlack then
			return
		end
		phase = "Done"
		holder = nil
		player:SetAttribute("RoomItem", nil)
		crates:SetAttribute("UnlockAt", room:Now())
		room:After(S.UnlockTime, function()
			crates:SetAttribute("Solved", true)
			room:Solve()
		end)
	end)
	unlockPrompt.HoldDuration = S.UnlockHold
	unlockPrompt.MaxActivationDistance = S.KeyholeReach
	unlockPrompt.RequiresLineOfSight = false
	unlockPrompt:AddTag("ShellUnlockPrompt")

	-- A holder who dies, is caught or leaves loses the key.
	room:Every(0.25, function()
		if phase ~= "Unlock" or not holder then
			return
		end
		local player = holder :: Player
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if not player.Parent or player:GetAttribute("Caught") or not humanoid or humanoid.Health <= 0 then
			dropKey()
		end
	end)
	room:Connect(Players.PlayerRemoving, function(player: Player)
		if player == holder then
			dropKey()
		end
	end)
	-- A key never outlives its room, even if the room's cleared away with someone still holding it.
	room.Model.Destroying:Connect(function()
		if holder and holder.Parent then
			holder:SetAttribute("RoomItem", nil)
		end
	end)

	room:OnArrive(function()
		room:After(S.StartDelay, function()
			if phase == "Waiting" and not room.Solved then
				reveal(keySlot)
			end
		end)
	end)

	objective(S.WatchObjective, true)
end

return ShellGame
