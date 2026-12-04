--[=[
	DataServer
	Job: Each player's saved data, with ProfileStore. A session starts when they join and ends when they leave. Their
	client gets a copy (SendPlayerData) once both the data has loaded and the client is ready for it (ClientReady).
	A slow load never kicks anyone; only a real failure does, as ProfileStore's docs recommend.
	Public: DataServer.Start(), DataServer.GetProfile(player) the loaded profile or nil,
	DataServer.Loaded (a signal: player, profile), fired before the client gets its copy
]=]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Events = Shared:WaitForChild("Events")
local GoodSignal = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("GoodSignal"))
local ProfileStore = require(ServerScriptService:WaitForChild("Server"):WaitForChild("ServerPackages"):WaitForChild("ProfileStore"))
local DataTemplate = require(Shared:WaitForChild("SharedModules"):WaitForChild("DataTemplate"))
local SendPlayerData = require(Events:WaitForChild("ClientReceivers"):WaitForChild("SendPlayerData")):Server()
local ClientReady = require(Events:WaitForChild("ServerIncoming"):WaitForChild("ClientReady")):Server()

local store = ProfileStore.New("PlayerData[V1]", DataTemplate)

local DataServer = {}
DataServer.Loaded = GoodSignal.new()

local profiles: { [Player]: any } = {}
local ready: { [Player]: boolean } = {}
local joinedAt: { [Player]: number } = {}

-- Sends their data if it's loaded and their client is listening. Whichever comes second sends it.
local function send(player: Player)
	local profile = profiles[player]
	if profile and ready[player] then
		SendPlayerData:Fire(player, profile.Data)
	end
end

local function onPlayerAdded(player: Player)
	joinedAt[player] = os.time()
	local profile = store:StartSessionAsync(`player_{player.UserId}`, {
		Cancel = function()
			return player.Parent ~= Players
		end,
	})
	if not profile then
		if player.Parent == Players then
			player:Kick("Your saved data couldn't load. Please rejoin!")
		end
		return
	end
	profile:AddUserId(player.UserId)
	profile:Reconcile()
	profile.OnSessionEnd:Connect(function()
		profiles[player] = nil
		if player.Parent == Players then
			player:Kick("Your data session ended. Please rejoin!")
		end
	end)
	-- They left while it loaded.
	if player.Parent ~= Players then
		profile:EndSession()
		return
	end
	profiles[player] = profile
	DataServer.Loaded:Fire(player, profile)
	send(player)
end

local function onPlayerRemoving(player: Player)
	local profile = profiles[player]
	if profile then
		local now = os.time()
		profile.Data.TimePlayed += now - (joinedAt[player] or now)
		profile.Data.LastPlayed = now
		profile:EndSession()
	end
	profiles[player] = nil
	ready[player] = nil
	joinedAt[player] = nil
end

function DataServer.Start()
	ClientReady:On(function(player: Player)
		if ready[player] then
			return
		end
		ready[player] = true
		send(player)
	end)
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end
end

function DataServer.GetProfile(player: Player): any
	return profiles[player]
end

return DataServer
