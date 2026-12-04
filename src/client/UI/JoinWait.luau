--[=[
	JoinWait
	Job: Someone who joins after the team has set off waits on the waiting-for-players screen, with the team's names,
	until everyone's past the next door and it shuts. The server says when, with this player's WaitingToJoin attribute,
	and puts them past that door as the screen goes (EndlessCorridor).
	Public: JoinWait.Start(gui, onChanged), where onChanged(waiting) says when the screen comes up or goes
]=]

local Players = game:GetService("Players")

local WaitingForPlayers = require(script.Parent:WaitForChild("Panels"):WaitForChild("WaitingForPlayers"))

local HELP = "You'll join your team when everyone reaches the next room."

local JoinWait = {}

function JoinWait.Start(gui: ScreenGui, onChanged: (waiting: boolean) -> ())
	local root = gui:FindFirstChild("WaitingForPlayers") :: any
	if not root then
		return
	end
	local panel = WaitingForPlayers.new(root)
	local player = Players.LocalPlayer
	local waiting = false

	-- Everyone already playing: the team they'll join.
	local function playing(): { any }
		local list = {}
		for _, other in Players:GetPlayers() do
			if other ~= player and not other:GetAttribute("WaitingToJoin") then
				table.insert(list, { Id = other.UserId, Name = other.DisplayName })
			end
		end
		return list
	end

	local function refresh()
		local now = player:GetAttribute("WaitingToJoin") == true
		if now then
			local list = playing()
			panel.Show(#list)
			panel.SetHelp(HELP)
			panel.SetCountdown(nil)
			panel.SetPlayers(list)
		elseif waiting then
			panel.Hide()
		end
		if now ~= waiting then
			waiting = now
			onChanged(now)
		end
	end

	local function watch(other: Player)
		other:GetAttributeChangedSignal("WaitingToJoin"):Connect(refresh)
	end
	for _, other in Players:GetPlayers() do
		watch(other)
	end
	Players.PlayerAdded:Connect(function(other: Player)
		watch(other)
		refresh()
	end)
	Players.PlayerRemoving:Connect(function()
		task.defer(refresh)
	end)
	refresh()
end

return JoinWait
