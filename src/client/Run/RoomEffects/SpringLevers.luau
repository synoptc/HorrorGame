--[=[
	SpringLevers
	Job: Room 1's levers on this client. The server only sets each lever's Down and UpAt (when it springs back, on the
	shared clock). Down swings the handle down round its Hinge with a clunk, and it snaps back up when Down goes. The
	sign above is green while it's down, and blinks for the last WarnTime seconds before UpAt.
	The server side is ServerModules/PuzzleRooms/SpringLevers. Numbers and colours are in GameSettings.PuzzleRooms.
	Public: SpringLevers.Init()
]=]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local SharedModules = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("SharedModules")
local GameSettings = require(SharedModules:WaitForChild("GameSettings"))

local Common = require(script.Parent:WaitForChild("Common"))

local LEVERS = GameSettings.PuzzleRooms.SpringLevers

local SpringLevers = {}

type Sign = { Glow: BasePart?, Light: Light? }

-- The levers that are down, with their signs, for the blinking.
local activeLevers: { [Model]: Sign } = {}

local function setSign(sign: Sign, color: Color3)
	if sign.Glow and sign.Glow.Color ~= color then
		sign.Glow.Color = color
	end
	if sign.Light and sign.Light.Color ~= color then
		sign.Light.Color = color
	end
end

local function watchLever(lever: Instance): { RBXScriptConnection }?
	if not lever:IsA("Model") then
		return nil
	end
	local handle = lever:WaitForChild("Handle", 10) :: BasePart?
	local hinge = lever:FindFirstChild("Hinge", true) :: Attachment?
	if not handle or not hinge then
		return nil
	end
	-- The server never moves the handle, so where it is now is up.
	local home = handle.CFrame
	local pivot = hinge.WorldCFrame
	local relative = pivot:Inverse() * home
	local fullAngle = math.rad(LEVERS.PullAngle)
	local angle = 0
	local stop: (() -> ())? = nil
	local sign: Sign = {
		Glow = lever:FindFirstChild("Glow", true) :: BasePart?,
		Light = lever:FindFirstChild("SignLight", true) :: Light?,
	}

	local function setAngle(value: number)
		angle = value
		handle.CFrame = pivot * CFrame.fromAxisAngle(Vector3.xAxis, value) * relative
	end

	local function update(instantly: boolean)
		local down = lever:GetAttribute("Down") == true
		local goal = if down then fullAngle else 0
		if stop then
			stop()
			stop = nil
		end
		if down then
			activeLevers[lever] = sign
		else
			activeLevers[lever] = nil
			setSign(sign, LEVERS.SignUp)
		end
		if instantly or angle == goal then
			setAngle(goal)
			return
		end
		local from = angle
		if down then
			Common.PlayAt("LeverPull", handle)
			stop = Common.Animate(LEVERS.PullTime, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, function(alpha)
				setAngle(from + (goal - from) * alpha)
			end)
		else
			Common.PlayAt("LeverPull", handle, 1.35, 0.6)
			stop = Common.Animate(LEVERS.SpringTime, Enum.EasingStyle.Quad, Enum.EasingDirection.In, function(alpha)
				setAngle(from + (goal - from) * alpha)
			end)
		end
	end

	update(true)
	return {
		lever:GetAttributeChangedSignal("Down"):Connect(function()
			update(false)
		end),
	}
end

-- Green while down, blinking for the last WarnTime seconds before it springs back.
local function updateSigns()
	if next(activeLevers) == nil then
		return
	end
	local time = Common.Now()
	local blinkOn = math.floor(os.clock() * 6) % 2 == 0
	for lever, sign in activeLevers do
		local upAt = lever:GetAttribute("UpAt")
		local warning = type(upAt) == "number" and upAt - time < LEVERS.WarnTime
		setSign(sign, if warning and not blinkOn then LEVERS.SignUp else LEVERS.SignDown)
	end
end

function SpringLevers.Init()
	Common.Follow("RoomLever", watchLever, function(lever)
		activeLevers[lever :: Model] = nil
	end)
	RunService.RenderStepped:Connect(updateSigns)
end

return SpringLevers
