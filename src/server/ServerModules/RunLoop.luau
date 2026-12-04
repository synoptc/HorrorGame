--[=[
	RunLoop
	Job: A run, from the start room until everyone's caught, and the next one. When the creature catches someone
	(Creature.OnCatch), they're Caught: their screen plays the jump scare and shows "It got you" (client/UI/Caught),
	with the rooms they cleared and their best this session, and their body is taken away once the scare's over. When
	everyone in the game is caught, the run is over (Workspace's RunOver attribute), and Play Again from anyone starts a
	new one: the corridor is built again from the start room, the creature sleeps until the first door shuts, and
	everyone appears in the start room. A new run also starts when the last player leaves, and when someone joins a
	run that's over.
	Player attributes: Caught, RoomsCleared (when caught), BestRooms.
	Public: RunLoop.Start()
]=]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Events = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Events")
local PlayAgain = require(Events:WaitForChild("ServerIncoming"):WaitForChild("PlayAgain")):Server()

local EndlessCorridor = require(script.Parent.EndlessCorridor)
local Creature = require(script.Parent.Creature)

local RunLoop = {}

-- How long the caught body stays, frozen where it was caught, while the jump scare plays on its player's screen.
local BODY_STAYS = 3
-- Play Again can't be pressed twice in quick succession.
local AGAIN_COOLDOWN = 1.5

local lastAgain = 0

local function everyoneCaught(): boolean
	for _, player in Players:GetPlayers() do
		if not player:GetAttribute("Caught") and not player:GetAttribute("WaitingToJoin") then
			return false
		end
	end
	return true
end

local function checkOver()
	if #Players:GetPlayers() > 0 and everyoneCaught() then
		workspace:SetAttribute("RunOver", true)
	end
end

local function catch(player: Player)
	if player:GetAttribute("Caught") or player.Parent ~= Players then
		return
	end
	local cleared = EndlessCorridor.RoomsCleared()
	player:SetAttribute("RoomsCleared", cleared)
	player:SetAttribute("BestRooms", math.max(player:GetAttribute("BestRooms") or 0, cleared))
	player:SetAttribute("Caught", true)

	-- Held still where it was caught, then taken away.
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if root then
		root.Anchored = true
	end
	task.delay(BODY_STAYS, function()
		if character and character.Parent and player:GetAttribute("Caught") then
			character:Destroy()
		end
	end)
	checkOver()
end

local function newRun()
	workspace:SetAttribute("RunOver", false)
	for _, player in Players:GetPlayers() do
		player:SetAttribute("Caught", nil)
		player:SetAttribute("RoomsCleared", nil)
	end
	Creature.Reset()
	EndlessCorridor.Reset()
end

function RunLoop.Start()
	workspace:SetAttribute("RunOver", false)
	Creature.OnCatch = catch
	PlayAgain:On(function(player: Player)
		local now = os.clock()
		if not workspace:GetAttribute("RunOver") or not player:GetAttribute("Caught") or now - lastAgain < AGAIN_COOLDOWN then
			return
		end
		lastAgain = now
		newRun()
	end)
	Players.PlayerRemoving:Connect(function()
		task.defer(function()
			if #Players:GetPlayers() == 0 then
				-- Nobody left: the next person to join gets a fresh run.
				newRun()
			else
				checkOver()
			end
		end)
	end)
	-- Someone joining once everyone's been caught would have nothing to join, so the run starts again for everyone.
	Players.PlayerAdded:Connect(function()
		if workspace:GetAttribute("RunOver") then
			newRun()
		end
	end)
end

return RunLoop
