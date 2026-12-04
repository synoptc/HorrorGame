--[=[
	StopTheLight
	Job: Room 2's button and light clock on this client.
	- The button (tag RoomButton): each new Presses pushes the Cap in and out with a click. Your own press moves at once.
	- The light clock (tag LightClock): works out the lit lamp from Target, Step, StartAt, Origin, Direction and
	  StoppedOn on the shared clock, the same sum as the server's, so every player sees the same lamp. Your own press
	  freezes the light at once, until the server's answer.
	The server side is ServerModules/PuzzleRooms/StopTheLight. Numbers and colours are in GameSettings.PuzzleRooms.
	Public: StopTheLight.Init()
]=]

local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local SharedModules = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("SharedModules")
local GameSettings = require(SharedModules:WaitForChild("GameSettings"))

local Common = require(script.Parent:WaitForChild("Common"))

local CLOCK = GameSettings.PuzzleRooms.StopTheLight

local StopTheLight = {}

-- Clocks further than this from the camera aren't drawn, in studs.
local CLOCK_DRAW_DISTANCE = 160
-- Your own press freezes the light for at most this long while the server's answer comes, in seconds.
local LOCAL_FREEZE = 0.6

---------------------------------------------------------------------------------------------------
-- The button
---------------------------------------------------------------------------------------------------

-- Pushes a button's cap in and out. Set by watchButton.
local pressButton: { [Instance]: () -> () } = {}
-- Your own press already moved the cap, so the server's matching Presses is skipped.
local skipPress: { [Instance]: number } = {}

local function watchButton(button: Instance): { RBXScriptConnection }?
	local cap = button:WaitForChild("Cap", 10) :: BasePart?
	if not cap then
		return nil
	end
	local home = cap.CFrame
	local depth = CLOCK.PressDepth
	local stop: (() -> ())? = nil

	local function setDepth(value: number)
		cap.CFrame = home - Vector3.yAxis * value
	end

	pressButton[button] = function()
		if stop then
			stop()
		end
		Common.PlayAt("ButtonClick", cap)
		stop = Common.Animate(CLOCK.PressTime, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, function(alpha)
			setDepth(depth * alpha)
			if alpha >= 1 then
				stop = Common.Animate(CLOCK.PressTime * 2, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut, function(back)
					setDepth(depth * (1 - back))
				end)
			end
		end)
	end

	return {
		button:GetAttributeChangedSignal("Presses"):Connect(function()
			local skipUntil = skipPress[button]
			if skipUntil and os.clock() < skipUntil then
				skipPress[button] = nil
				return
			end
			pressButton[button]()
		end),
	}
end

---------------------------------------------------------------------------------------------------
-- The light clock
---------------------------------------------------------------------------------------------------

type ClockState = {
	Model: Instance,
	Lamps: { { Bulbs: { BasePart }, Housing: BasePart?, Color: Color3? } },
	Glow: Attachment?,
	Light: Light?,
	Button: Instance?,
	LocalStop: { Lamp: number, At: number }?,
}

local clocks: { [Instance]: ClockState } = {}

-- The lamp lit right now, or 0 for none.
local function litLamp(state: ClockState): number
	local clock = state.Model
	local count = #state.Lamps
	local stoppedOn = clock:GetAttribute("StoppedOn")
	if type(stoppedOn) == "number" and stoppedOn > 0 then
		state.LocalStop = nil
		return stoppedOn
	end
	local localStop = state.LocalStop
	if localStop then
		if os.clock() - localStop.At < LOCAL_FREEZE then
			return localStop.Lamp
		end
		state.LocalStop = nil
	end
	local startAt = clock:GetAttribute("StartAt")
	local step = clock:GetAttribute("Step")
	if type(startAt) ~= "number" or type(step) ~= "number" or step <= 0 or count == 0 then
		return 0
	end
	local origin = clock:GetAttribute("Origin") or 1
	local direction = clock:GetAttribute("Direction") or 1
	return (origin - 1 + direction * math.floor((Common.Now() - startAt) / step)) % count + 1
end

local function drawClock(state: ClockState)
	local clock = state.Model
	local target = clock:GetAttribute("Target")
	local solved = clock:GetAttribute("Solved") == true
	local stopped = (clock:GetAttribute("StoppedOn") or 0) > 0
	local result = clock:GetAttribute("Result")
	local lit = litLamp(state)
	local glowColor: Color3? = nil
	for index, lamp in state.Lamps do
		local color
		if solved then
			color = CLOCK.LampHit
		elseif index == lit then
			if stopped then
				-- Stopped: it blinks green for a hit or red for a miss.
				local blinkOn = math.floor(os.clock() * 8) % 2 == 0
				local resultColor = if result == "Hit" then CLOCK.LampHit else CLOCK.LampMiss
				color = if blinkOn then resultColor else CLOCK.LampOff
			else
				color = CLOCK.LampLit
			end
			glowColor = color
		elseif index == target then
			color = CLOCK.LampTarget
		else
			color = CLOCK.LampOff
		end
		if lamp.Color ~= color then
			lamp.Color = color
			for _, bulb in lamp.Bulbs do
				bulb.Color = color
			end
		end
	end
	-- One light follows the lit lamp, so it lights the room round it.
	local glow, light = state.Glow, state.Light
	if glow and light then
		local litLampParts = state.Lamps[lit]
		if glowColor and litLampParts and litLampParts.Housing then
			glow.WorldPosition = litLampParts.Housing.Position
			light.Color = glowColor
			light.Enabled = true
		else
			light.Enabled = false
		end
	end
end

local function watchClock(clock: Instance): { RBXScriptConnection }?
	local lamps = {}
	local index = 1
	while true do
		local lamp = clock:WaitForChild(`Lamp{index}`, if index == 1 then 10 else 0.5)
		if not lamp then
			break
		end
		local bulbs = {}
		for _, part in lamp:GetChildren() do
			if part:IsA("BasePart") and part.Name == "Bulb" then
				table.insert(bulbs, part)
			end
		end
		table.insert(lamps, { Bulbs = bulbs, Housing = lamp:FindFirstChild("Housing") :: BasePart?, Color = nil })
		index += 1
	end
	local glow = clock:FindFirstChild("GlowSpot", true) :: Attachment?
	local room = clock.Parent and clock.Parent.Parent
	local state: ClockState = {
		Model = clock,
		Lamps = lamps,
		Glow = glow,
		Light = if glow then glow:FindFirstChildWhichIsA("Light") else nil,
		Button = room and room:FindFirstChild("Button", true),
		LocalStop = nil,
	}
	clocks[clock] = state
	-- A sound needs a part to come from, or it plays everywhere.
	local soundSpot = clock:FindFirstChild("Back") or clock
	drawClock(state)
	return {
		clock:GetAttributeChangedSignal("Result"):Connect(function()
			local result = clock:GetAttribute("Result")
			if result == "Hit" then
				Common.PlayAt("Correct", soundSpot)
			elseif result == "Miss" then
				Common.PlayAt("Wrong", soundSpot)
			end
		end),
	}
end

-- Your own press: the button moves and the light stops at once, before the server answers.
local function onPromptTriggered(prompt: ProximityPrompt)
	for button, press in pressButton do
		if prompt:IsDescendantOf(button) then
			skipPress[button] = os.clock() + 1
			press()
			for _, state in clocks do
				local stopped = (state.Model:GetAttribute("StoppedOn") or 0) > 0
				if state.Button == button and not stopped and not state.Model:GetAttribute("Solved") then
					local lamp = litLamp(state)
					if lamp > 0 then
						state.LocalStop = { Lamp = lamp, At = os.clock() }
					end
				end
			end
		end
	end
end

function StopTheLight.Init()
	Common.Follow("RoomButton", watchButton, function(button)
		pressButton[button] = nil
		skipPress[button] = nil
	end)
	Common.Follow("LightClock", watchClock, function(clock)
		clocks[clock] = nil
	end)
	ProximityPromptService.PromptTriggered:Connect(onPromptTriggered)
	RunService.RenderStepped:Connect(function()
		for _, state in clocks do
			local housing = state.Lamps[1] and state.Lamps[1].Housing
			if housing and Common.Near(housing.Position, CLOCK_DRAW_DISTANCE) then
				drawClock(state)
			end
		end
	end)
end

return StopTheLight
