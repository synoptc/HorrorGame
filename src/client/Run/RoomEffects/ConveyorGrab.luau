--[=[
	ConveyorGrab
	Job: Room 3's belt, prompts and counter on this client.
	- Boxes on the belt (tag BeltBox): moved every frame from the path and SpawnAt the server gave each one
	  (shared/SharedModules/ConveyorBelt), so they drop out of the dropper and ride the belt smoothly.
	- Prompts: a glowing box's Grab prompt (tag BoxGrabPrompt) shows only while your hands are empty, and the chute's
	  Drop prompt (tag BoxDropPrompt) only while you're carrying, from your CarryingBox attribute. This only changes
	  what you see: the server checks every press anyway.
	- The counter (tag BoxCounter): a box going down the chute plays a sound there.
	The server side is ServerModules/PuzzleRooms/ConveyorGrab. Numbers are in GameSettings.PuzzleRooms.
	Public: ConveyorGrab.Init()
]=]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local SharedModules = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("SharedModules")
local ConveyorBelt = require(SharedModules:WaitForChild("ConveyorBelt"))

local Common = require(script.Parent:WaitForChild("Common"))

local ConveyorGrab = {}

-- Boxes further than this from the camera aren't moved, in studs.
local DRAW_DISTANCE = 200

local localPlayer = Players.LocalPlayer

local boxes: { [Instance]: { Path: ConveyorBelt.Path, SpawnAt: number, Turn: CFrame } } = {}

local function watchBox(box: Instance): { RBXScriptConnection }?
	local path = ConveyorBelt.FromAttributes(box)
	local spawnAt = box:GetAttribute("SpawnAt")
	if not box:IsA("Model") or not path or type(spawnAt) ~= "number" then
		return nil
	end
	-- The server never turns a box on the belt, so how it's turned now is how it stays.
	boxes[box] = { Path = path, SpawnAt = spawnAt, Turn = box:GetPivot().Rotation }
	return nil
end

local function carrying(): boolean
	return localPlayer:GetAttribute("CarryingBox") == true
end

local function fitPrompt(prompt: Instance)
	if not prompt:IsA("ProximityPrompt") then
		return
	end
	if prompt:HasTag("BoxGrabPrompt") then
		prompt.Enabled = not carrying()
	elseif prompt:HasTag("BoxDropPrompt") then
		prompt.Enabled = carrying()
	end
end

local function fitAllPrompts()
	for _, tag in { "BoxGrabPrompt", "BoxDropPrompt" } do
		for _, prompt in CollectionService:GetTagged(tag) do
			fitPrompt(prompt)
		end
	end
end

local function watchPrompt(prompt: Instance): { RBXScriptConnection }?
	fitPrompt(prompt)
	return nil
end

local function watchCounter(counter: Instance): { RBXScriptConnection }?
	local chute = counter.Parent and counter.Parent:FindFirstChild("Chute")
	local spot = chute and (chute:FindFirstChild("Dropoff") or chute:FindFirstChildWhichIsA("BasePart", true))
	local last = counter:GetAttribute("Count") or 0
	return {
		counter:GetAttributeChangedSignal("Count"):Connect(function()
			local count = counter:GetAttribute("Count") or 0
			if count > last then
				Common.PlayAt("Correct", spot)
			end
			last = count
		end),
	}
end

function ConveyorGrab.Init()
	Common.Follow("BeltBox", watchBox, function(box)
		boxes[box] = nil
	end)
	Common.Follow("BoxGrabPrompt", watchPrompt)
	Common.Follow("BoxDropPrompt", watchPrompt)
	Common.Follow("BoxCounter", watchCounter)

	localPlayer:GetAttributeChangedSignal("CarryingBox"):Connect(function()
		fitAllPrompts()
		local character = localPlayer.Character
		if carrying() and character then
			Common.PlayAt("Pickup", character:FindFirstChild("HumanoidRootPart"))
		end
	end)

	RunService.RenderStepped:Connect(function()
		if next(boxes) == nil then
			return
		end
		local now = Common.Now()
		for box, info in boxes do
			local position = ConveyorBelt.Position(info.Path, now - info.SpawnAt)
			if Common.Near(position, DRAW_DISTANCE) then
				(box :: Model):PivotTo(CFrame.new(position) * info.Turn)
			end
		end
	end)
end

return ConveyorGrab
