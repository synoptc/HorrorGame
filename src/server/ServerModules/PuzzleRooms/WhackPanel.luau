--[=[
	WhackPanel
	Job: Puzzle room 5. Nine buttons on a panel, in three rows of three. It starts StartDelay seconds after someone gets
	into the room (room:OnArrive). One lights up at a time, never the same one twice running. Click or tap it before it
	goes dark and the count goes up by one; let it go dark and the count goes
	down by MissCost (0 now: the owner found losing a point a miss made it impossible), never below 0. A button stays lit for StartLitTime seconds at first, getting quicker as the count nears
	HitsNeeded, which opens the exit. Every light lasts a little more or less than that (LitJitter), and the gap before
	the next is random (GapTime), so the rhythm can't be learned. The counter and the exit's lamps show the count.
	Clicking a dark button does nothing.
	Buttons are hit through the HitButton event: each client works out which button its player aimed at, with a
	click, a tap or a gamepad trigger, and sends its Index. ClickDetectors can't be used: Roblox ignores them while a
	Tool is held, and the flashlight nearly always is. The server checks the player is alive and close enough to that
	button. A hit is judged at the moment the player saw it, half their ping ago (room:Lag), so a bit of lag doesn't
	cost a hit. The server only sets the panel's Lit (the lit button's Index, or 0), LitAt and LitUntil (on the shared
	clock), Result ("Hit" or "Miss"), ResultButton, ResultAt and Solved attributes. Every client lights and presses
	the buttons itself (client/Run/RoomEffects/WhackPanel).
	The model is ServerStorage.Rooms.WhackPanel: Logic.Buttons with nine Button models (Index 1 to 9, left to right from
	the top row as you face the panel), each with a Lens, and Logic.Counter with its Display.
	Public: WhackPanel.Setup(room)
]=]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Incoming = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Events"):WaitForChild("ServerIncoming")
local HitButton = require(Incoming:WaitForChild("HitButton")):Server()

local WhackPanel = {}

-- Every panel in the world, and what a hit on one of its buttons does. An event has only one listener, so this one
-- serves every panel, and each panel only takes hits from players beside it. A room adds its panel as it's set up,
-- and it's dropped once the room's gone.
local panels: { [Instance]: { Room: any, Hit: (Player, number) -> () } } = {}
local listening = false

local function listen()
	if listening then
		return
	end
	listening = true
	HitButton:On(function(player: Player, index: number)
		for panel, entry in panels do
			if entry.Room.Destroyed then
				panels[panel] = nil
			else
				entry.Hit(player, index)
			end
		end
	end)
end

function WhackPanel.Setup(room: any)
	local S = room.Settings
	local panel = room:Get("Buttons")
	local counter = room:Get("Counter")
	local display = counter:FindFirstChild("Count", true) :: TextLabel?

	local buttons: { [number]: Model } = {}
	for _, button in panel:GetChildren() do
		local index = button:GetAttribute("Index")
		if type(index) == "number" then
			buttons[index] = button
		end
	end

	local count = 0
	local lit = 0 -- The lit button's index, or 0 for none.
	local lastLit = 0
	local litAt, litUntil = 0, 0
	local round = 0 -- Goes up every time a light ends, so a timer from an earlier one can't end a later one.

	panel:AddTag("WhackPanel")
	panel:SetAttribute("Lit", 0)
	panel:SetAttribute("Result", "")
	panel:SetAttribute("ResultButton", 0)
	if display then
		display.TextColor3 = S.CounterText
	end

	local function show()
		if display then
			display.Text = `{count}/{S.HitsNeeded}`
		end
		room:SetProgress(count / S.HitsNeeded)
		room:SetObjective(`{S.Objective}\n{count}/{S.HitsNeeded}`)
	end

	local lightNext: () -> ()

	local function endLight(result: string)
		round += 1
		local index = lit
		lit = 0
		panel:SetAttribute("Lit", 0)
		panel:SetAttribute("ResultButton", index)
		panel:SetAttribute("ResultAt", room:Now())
		panel:SetAttribute("Result", result)
		show()
		if count >= S.HitsNeeded then
			panel:SetAttribute("Solved", true)
			room:Solve()
			return
		end
		room:After(room:Between(S.GapTime), lightNext)
	end

	function lightNext()
		if room.Solved then
			return
		end
		local choices = {}
		for index in buttons do
			if index ~= lastLit then
				table.insert(choices, index)
			end
		end
		local index = room:Pick(choices)
		local progress = math.clamp(count / S.HitsNeeded, 0, 1)
		local jitter = 1 + S.LitJitter * (room:Float() * 2 - 1)
		local window = (S.StartLitTime + (S.EndLitTime - S.StartLitTime) * progress) * jitter
		lit, lastLit = index, index
		litAt = room:Now()
		litUntil = litAt + window
		panel:SetAttribute("LitAt", litAt)
		panel:SetAttribute("LitUntil", litUntil)
		panel:SetAttribute("Lit", index)
		-- Gone dark without a hit. Waits out the grace too, so a late click that was really in time still counts.
		local thisRound = round
		room:After(window + S.Grace, function()
			if round == thisRound and lit == index then
				count = math.max(count - S.MissCost, 0)
				endLight("Miss")
			end
		end)
	end

	-- A player hit a button. Only the lit one counts, only while it's lit, and only from beside the panel. A little
	-- further than the client allows, since they may have moved while the hit was on its way.
	local function hit(player: Player, index: number)
		local button = buttons[index]
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if not (button and humanoid and root) or humanoid.Health <= 0 or player:GetAttribute("Caught") then
			return
		end
		if room.Solved or room.Destroyed or lit ~= index then
			return
		end
		if (button:GetPivot().Position - root.Position).Magnitude > S.ClickDistance + 4 then
			return
		end
		local seen = room:Now() - room:Lag(player)
		if seen < litAt - S.Grace or seen > litUntil + S.Grace then
			return
		end
		count += 1
		endLight("Hit")
	end
	panels[panel] = { Room = room, Hit = hit }
	listen()

	-- It starts once someone's in the room, not when the door opens for them while they're still in the corridor.
	room:OnArrive(function()
		room:After(S.StartDelay, lightNext)
	end)

	show()
end

return WhackPanel
