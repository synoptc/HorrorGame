--[=[
	SpringLevers
	Job: Puzzle room 1. Six levers on the walls. Pull one and it stays down for a while, then springs back up. All six
	down at the same moment opens the exit. The six lamps over the exit, on the room's side, light one for each lever
	that's down (room:SetProgress).
	Every time the room comes up, each lever gets its own time down, so the order matters. The room picks a route round
	the walls, from a random lever, either way round, times it as a slower-than-perfect player would walk it
	(RouteSlack), and gives each lever the time that route needs plus a little (HoldMargin). So the lever to start at
	stays down longest and the last springs back quickest, and you find out which is which by watching them. One or
	two levers are heavy: you hold the key to pull them.
	The server only sets each lever's Down and UpAt (the server time it springs back) attributes. Every client swings
	its own handles and blinks the signs (client/Run/RoomEffects/SpringLevers), so they move smoothly.
	The model is ServerStorage.Rooms.SpringLevers: Logic.Lever1 to Lever6, each with a Handle, a Hinge and a PromptSpot
	in its lever base.
	Public: SpringLevers.Setup(room)
]=]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local GameSettings = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("SharedModules"):WaitForChild("GameSettings"))

local SpringLevers = {}

-- Each lever's time down: what a route round the walls needs, plus a margin. spots are the levers' prompt spots,
-- heavy says which take longer to pull.
local function holdTimes(room: any, spots: { Attachment }, heavy: { [number]: boolean }): { number }
	local S = room.Settings
	local count = #spots

	-- The levers in order round the walls, by their angle about the room's middle.
	local middle = Vector3.zero
	for _, spot in spots do
		middle += spot.WorldPosition
	end
	middle /= count
	local ring = {}
	for leverIndex in spots do
		table.insert(ring, leverIndex)
	end
	local function angle(leverIndex: number): number
		local offset = spots[leverIndex].WorldPosition - middle
		return math.atan2(offset.Z, offset.X)
	end
	table.sort(ring, function(a, b)
		return angle(a) < angle(b)
	end)

	-- A route: from a random lever, a random way round.
	local start = room:Int(1, count)
	local direction = room:Pick({ 1, -1 })
	local route = {}
	for position = 1, count do
		route[position] = ring[(start - 1 + direction * (position - 1)) % count + 1]
	end

	-- When each lever goes down on that route, walking at a slowed pace.
	local reach = GameSettings.PuzzleRooms.PromptDistance
	local speed = GameSettings.Player.WalkSpeed
	local downAt = {}
	local time = 0
	for position, leverIndex in route do
		if position > 1 then
			local gap = spots[leverIndex].WorldPosition - spots[route[position - 1]].WorldPosition
			time += math.max(Vector3.new(gap.X, 0, gap.Z).Magnitude - reach, 0) / speed * S.RouteSlack
		end
		time += (S.UseTime + (if heavy[leverIndex] then S.HeavyHold else 0)) * S.RouteSlack
		downAt[position] = time
	end

	-- Each lever must still be down when the last one goes down, with some to spare.
	local holds = {}
	for position, leverIndex in route do
		local needed = downAt[count] - downAt[position]
		holds[leverIndex] = math.max(math.round((needed + room:Between(S.HoldMargin)) * 10) / 10, S.MinHold)
	end
	return holds
end

function SpringLevers.Setup(room: any)
	local S = room.Settings
	local levers: { Model } = {}
	local prompts: { ProximityPrompt } = {}
	local index = 1
	while room.Logic:FindFirstChild(`Lever{index}`) do
		table.insert(levers, room:Get(`Lever{index}`))
		index += 1
	end
	local spots: { Attachment } = {}
	for leverIndex, lever in levers do
		spots[leverIndex] = lever:FindFirstChild("PromptSpot", true) :: Attachment
	end

	-- Which levers are heavy.
	local heavy: { [number]: boolean } = {}
	local shuffled = {}
	for leverIndex in levers do
		table.insert(shuffled, leverIndex)
	end
	shuffled = room:Shuffle(shuffled)
	for position = 1, math.min(room:Int(S.HeavyCount.Min, S.HeavyCount.Max), #levers) do
		heavy[shuffled[position]] = true
	end

	local holds = holdTimes(room, spots, heavy)

	-- Shows how many levers are down, on the exit's lamps and the objective, and returns it.
	local function showCount(): number
		local down = 0
		for _, lever in levers do
			if lever:GetAttribute("Down") then
				down += 1
			end
		end
		room:SetProgress(down / #levers)
		room:SetObjective(`{S.Objective}\n{down}/{#levers} down`)
		return down
	end

	local function springUp(leverIndex: number)
		local lever = levers[leverIndex]
		lever:SetAttribute("Down", false)
		lever:SetAttribute("UpAt", nil)
		prompts[leverIndex].Enabled = true
	end

	for leverIndex, lever in levers do
		lever:AddTag("RoomLever")
		lever:SetAttribute("Down", false)
		local object = if heavy[leverIndex] then "Heavy Lever" else "Lever"
		prompts[leverIndex] = room:Prompt(spots[leverIndex], "Pull", object, function()
			if room.Solved or lever:GetAttribute("Down") then
				return
			end
			lever:SetAttribute("Down", true)
			lever:SetAttribute("UpAt", room:Now() + holds[leverIndex])
			prompts[leverIndex].Enabled = false
			if showCount() == #levers then
				-- All down together: they stay down for good.
				for _, each in levers do
					each:SetAttribute("UpAt", nil)
				end
				room:Solve()
			end
		end)
		if heavy[leverIndex] then
			prompts[leverIndex].HoldDuration = S.HeavyHold
		end
	end

	room:Every(0.1, function()
		if room.Solved then
			return
		end
		local now = room:Now()
		local changed = false
		for leverIndex, lever in levers do
			local upAt = lever:GetAttribute("UpAt")
			if lever:GetAttribute("Down") and type(upAt) == "number" and now >= upAt then
				springUp(leverIndex)
				changed = true
			end
		end
		if changed then
			showCount()
		end
	end)

	showCount()
end

return SpringLevers
