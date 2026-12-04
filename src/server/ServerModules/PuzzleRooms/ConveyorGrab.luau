--[=[
	ConveyorGrab
	Job: Puzzle room 3. A dropper drops a box onto a belt every second or so (a random gap from SpawnGap), and the belt
	carries it into a hole at a speed picked each time the room comes up. About one in four glows. Grab a glowing box,
	carry it to the chute by the exit and drop it in. BoxesNeeded in the chute opens the exit; the counter over the exit
	and the exit's lamps count them. You carry one at a time; a glowing box that reaches the hole is gone, but more keep
	coming.
	Boxes move on the shared clock (shared/SharedModules/ConveyorBelt): the server gives each box its path and the time it
	left the dropper, and every client moves it smoothly (client/Run/RoomEffects/ConveyorGrab). The server also moves its
	own copy ten times a second, so a box is where the server thinks when someone grabs it. A carried box is welded to
	the carrier's root part, in front of them, and the player's CarryingBox attribute says so.
	The model is ServerStorage.Rooms.ConveyorGrab: Logic.BeltStart (on the belt under the dropper, with a MouthHeight
	attribute: how far above the belt the dropper's mouth is), Logic.BeltEnd (inside the hole), Logic.BoxTemplates
	(Glowing, and plain boxes), Logic.Chute with a PromptSpot, and Logic.Counter with its Display.
	Public: ConveyorGrab.Setup(room)
]=]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ConveyorBelt = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("SharedModules"):WaitForChild("ConveyorBelt"))

local ConveyorGrab = {}

function ConveyorGrab.Setup(room: any)
	local S = room.Settings
	local beltStart = room:Get("BeltStart") :: BasePart
	local beltEnd = room:Get("BeltEnd") :: BasePart
	local chute = room:Get("Chute")
	local counter = room:Get("Counter")
	local display = counter:FindFirstChild("Count", true) :: TextLabel?

	-- The templates leave the room, so they're never seen. Each one's pivot moves to its middle, turned like the room,
	-- so a box is placed by its middle, sits flat on the belt and only ever turns about the vertical.
	local templates = room:Get("BoxTemplates")
	templates.Parent = nil
	local glowing: Model? = nil
	local plain: { Model } = {}
	local heights: { [Model]: number } = {}
	for _, template in templates:GetChildren() do
		if template:IsA("Model") and template.PrimaryPart then
			local middle, size = room:Bounds(template)
			-- A model with a PrimaryPart ignores WorldPivot: its pivot is the PrimaryPart's PivotOffset.
			local primary = template.PrimaryPart :: BasePart
			primary.PivotOffset = primary.CFrame:ToObjectSpace(middle)
			heights[template] = size.Y
			if template.Name == "Glowing" then
				glowing = template
			else
				table.insert(plain, template)
			end
		end
	end
	if not glowing or #plain == 0 then
		error("ConveyorGrab needs Logic.BoxTemplates with Glowing and at least one plain box")
	end

	local belt = Instance.new("Folder")
	belt.Name = "Belt"
	belt.Parent = room.Model

	local mouthHeight = beltStart:GetAttribute("MouthHeight")
	local up = beltStart.CFrame.UpVector
	local speed = room:Between(S.Speed)
	local nextSpawnAt: number? = nil -- When the next box leaves the dropper. Nil until the belt starts.
	-- Boxes on the belt, and boxes being carried, by who's carrying them.
	local onBelt: { [Model]: { Path: ConveyorBelt.Path, SpawnAt: number, Turn: CFrame } } = {}
	local carried: { [Player]: Model } = {}
	local count = 0
	local plainRun = 0

	counter:AddTag("BoxCounter")
	counter:SetAttribute("Count", 0)
	if display then
		display.TextColor3 = S.CounterText
	end

	local function show()
		if display then
			display.Text = `{count}/{S.BoxesNeeded}`
		end
		room:SetProgress(count / S.BoxesNeeded)
		room:SetObjective(`{S.Objective}\n{count}/{S.BoxesNeeded}`)
	end

	local function release(player: Player)
		local box = carried[player]
		carried[player] = nil
		if box then
			box:Destroy()
		end
		if player.Parent then
			player:SetAttribute("CarryingBox", nil)
		end
	end

	local function grab(player: Player, box: Model)
		local info = onBelt[box]
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if room.Solved or carried[player] or not info or not root then
			return
		end
		local position = ConveyorBelt.Position(info.Path, room:Now() - info.SpawnAt)
		if (position - root.Position).Magnitude > S.GrabDistance + S.ReachSlack then
			return
		end
		onBelt[box] = nil
		box:RemoveTag("BeltBox")
		local prompt = box:FindFirstChildWhichIsA("ProximityPrompt", true)
		if prompt then
			prompt:Destroy()
		end
		-- Held low in front of you, welded to your root part, so it goes where you go on every screen.
		box:PivotTo(root.CFrame * CFrame.new(S.CarryOffset))
		local primary = box.PrimaryPart :: BasePart
		for _, part in box:GetDescendants() do
			if part:IsA("BasePart") and part ~= primary then
				local weld = Instance.new("WeldConstraint")
				weld.Part0 = primary
				weld.Part1 = part
				weld.Parent = part
			end
		end
		local hold = Instance.new("WeldConstraint")
		hold.Part0 = root
		hold.Part1 = primary
		hold.Parent = primary
		for _, part in box:GetDescendants() do
			if part:IsA("BasePart") then
				part.CanQuery = false
				part.Massless = true
				part.Anchored = false
			end
		end
		carried[player] = box
		player:SetAttribute("CarryingBox", true)
	end

	-- A new box, age seconds after it left the dropper. Glowing about GlowChance of the time, and never more than
	-- MaxPlainRun plain ones in a row.
	local function spawnBox(age: number)
		local glow = plainRun >= S.MaxPlainRun or room:Float() < S.GlowChance
		plainRun = if glow then 0 else plainRun + 1
		local template = if glow then glowing :: Model else room:Pick(plain)
		local box = template:Clone()
		local height = heights[template]
		local lift = up * (height / 2)
		local path: ConveyorBelt.Path = {
			From = beltStart.Position + lift,
			To = beltEnd.Position + lift,
			Drop = math.max(mouthHeight - height + S.DropInside, 0),
			DropTime = S.DropTime,
			Speed = speed,
		}
		local spawnAt = room:Now() - age
		local degrees = room:Int(0, S.TurnRange * 2) - S.TurnRange
		local turn = template:GetPivot().Rotation * CFrame.Angles(0, math.rad(degrees), 0)
		for _, part in box:GetDescendants() do
			if part:IsA("BasePart") then
				part.Anchored = true
				part.CanCollide = false
				part.CanTouch = false
			end
		end
		box:SetAttribute("SpawnAt", spawnAt)
		box:SetAttribute("From", path.From)
		box:SetAttribute("To", path.To)
		box:SetAttribute("Drop", path.Drop)
		box:SetAttribute("DropTime", path.DropTime)
		box:SetAttribute("Speed", path.Speed)
		box:SetAttribute("Glowing", glow)
		box:PivotTo(CFrame.new((ConveyorBelt.Position(path, age))) * turn)
		box:AddTag("BeltBox")
		if glow and not room.Solved then
			local prompt = room:Prompt(box.PrimaryPart :: BasePart, "Grab", "Box", function(player: Player)
				grab(player, box)
			end)
			prompt.MaxActivationDistance = S.GrabDistance
			-- The box's own parts would hide its prompt.
			prompt.RequiresLineOfSight = false
			prompt:AddTag("BoxGrabPrompt")
		end
		box.Parent = belt
		onBelt[box] = { Path = path, SpawnAt = spawnAt, Turn = turn }
	end

	local dropPrompt = room:Prompt(chute:FindFirstChild("PromptSpot", true) :: Instance, "Drop", "Box", function(player: Player)
		if room.Solved or not carried[player] then
			return
		end
		release(player)
		count += 1
		counter:SetAttribute("Count", count)
		show()
		if count >= S.BoxesNeeded then
			room:Solve()
			-- Nothing left to carry: put down any other boxes, and the glowing ones on the belt can't be grabbed.
			for other in carried do
				release(other)
			end
			for _, prompt in belt:GetDescendants() do
				if prompt:IsA("ProximityPrompt") then
					prompt:Destroy()
				end
			end
		end
	end)
	-- The chute is up on the wall, so it reaches a little further than a box on the belt.
	dropPrompt.MaxActivationDistance = S.DropDistance
	dropPrompt:AddTag("BoxDropPrompt")

	-- The belt runs as the entrance opens, already full, as if it had been running all along.
	room:OnEnter(function()
		local travelTime = S.DropTime + (beltEnd.Position - beltStart.Position).Magnitude / speed
		local ages = {}
		local age = 0
		while age <= travelTime do
			table.insert(ages, age)
			age += room:Between(S.SpawnGap)
		end
		-- Oldest first, so the glowing boxes are spread the same way they would have come.
		for index = #ages, 1, -1 do
			spawnBox(ages[index])
		end
		nextSpawnAt = room:Now() + room:Between(S.SpawnGap)
	end)

	room:Every(0.1, function()
		local now = room:Now()
		-- Each box leaves the dropper at exactly its time, so every screen agrees where it is.
		while nextSpawnAt and now >= nextSpawnAt do
			spawnBox(now - nextSpawnAt)
			nextSpawnAt += room:Between(S.SpawnGap)
		end
		for box, info in onBelt do
			local position, done = ConveyorBelt.Position(info.Path, now - info.SpawnAt)
			if done then
				onBelt[box] = nil
				box:Destroy()
			else
				box:PivotTo(CFrame.new(position) * info.Turn)
			end
		end
		-- A box goes with anyone who dies or leaves while carrying it.
		for player, box in carried do
			local character = player.Character
			local humanoid = character and character:FindFirstChildOfClass("Humanoid")
			if not player.Parent or not humanoid or humanoid.Health <= 0 or not box.Parent then
				release(player)
			end
		end
	end)

	show()
end

return ConveyorGrab
