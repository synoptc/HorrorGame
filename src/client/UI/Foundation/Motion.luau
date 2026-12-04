--[=[
	Motion
	Job: How the new UI moves. Every duration and easing is here, so everything moves the same way. Quiet and quick:
	things ease out and settle. Nothing bounces or goes past its goal, because that would look like a cartoon.
	Public: the timings below, Motion.Play(instance, info, goal), Motion.Drive(info, onStep, onDone) returns stop()
]=]

local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local function out(seconds: number, style: Enum.EasingStyle): TweenInfo
	return TweenInfo.new(seconds, style, Enum.EasingDirection.Out)
end

local Motion = {
	-- Colors and small state changes.
	Quick = out(0.12, Enum.EasingStyle.Quad),
	-- The focus bar moving between rows.
	Glide = out(0.2, Enum.EasingStyle.Quint),
	-- Things arriving on screen.
	Settle = out(0.34, Enum.EasingStyle.Quint),
	-- A thin line drawing itself across.
	Draw = out(0.55, Enum.EasingStyle.Quint),
	-- A number counting up.
	Count = out(0.85, Enum.EasingStyle.Quart),
	-- The slow moves on the death screen.
	Cinematic = out(0.9, Enum.EasingStyle.Sine),
	-- A slow glide between two states. It eases in and out, so it never jerks into motion.
	CameraGlide = TweenInfo.new(0.5, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut),
	-- Things leaving. Quicker than they arrived, so a closing menu never holds you up.
	Exit = TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.In),

	-- The gap between rows arriving one after another. Short, so it reads as one move.
	Stagger = 0.022,
	-- How fast a slider's needle catches up.
	NeedleSpeed = 28,
	-- Damping for every spring. 1 is the highest that never goes past its goal: anything lower bounces.
	NoBounce = 1,

	-- The toolbar rests dim after this many seconds without being used, and wakes when it is.
	RestAfter = 4,
	RestOpacity = 0.75,
	-- How long an item's name stays up.
	TagSeconds = 2,
}

-- A one-shot move on one instance.
function Motion.Play(instance: Instance, info: TweenInfo, goal: { [string]: any }): Tween
	local tween = TweenService:Create(instance, info, goal)
	tween:Play()
	return tween
end

-- Calls onStep with an eased 0 to 1 each frame, for anything a plain tween can't move. Returns a function that stops it.
function Motion.Drive(info: TweenInfo, onStep: (number) -> (), onDone: (() -> ())?): () -> ()
	local began = os.clock()
	local connection: RBXScriptConnection? = nil
	local function stop()
		if connection then
			connection:Disconnect()
			connection = nil
		end
	end
	onStep(0)
	connection = RunService.Heartbeat:Connect(function()
		local raw = if info.Time > 0 then math.clamp((os.clock() - began) / info.Time, 0, 1) else 1
		onStep(TweenService:GetValue(raw, info.EasingStyle, info.EasingDirection))
		if raw >= 1 then
			stop()
			if onDone then
				onDone()
			end
		end
	end)
	return stop
end

return Motion
