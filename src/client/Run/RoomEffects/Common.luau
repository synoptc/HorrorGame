--[=[
	Common
	Job: What every puzzle room's effects share: the shared clock, a sound from a spot in the world, a smooth eased
	animation, a check for things too far away to bother drawing, and following tagged things in and out of the world.
	Public: Common.Now(), Common.PlayAt(name, parent, speed?, volumeScale?), Common.Animate(duration, style, direction,
	step) returns a function that stops it, Common.Near(position, distance), Common.Follow(tag, watch, unwatch?)
]=]

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local SharedModules = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("SharedModules")
local Sounds = require(SharedModules:WaitForChild("Sounds"))

local Common = {}

-- The server's clock, which every client shares, so timed things line up on every screen.
function Common.Now(): number
	return workspace:GetServerTimeNow()
end

-- A sound from a spot in the world, which tidies itself away.
function Common.PlayAt(name: string, parent: Instance?, speed: number?, volumeScale: number?)
	local info = Sounds[name]
	if not info or not parent then
		return
	end
	local sound = Instance.new("Sound")
	sound.Name = name
	sound.SoundId = info.Id
	sound.Volume = info.Volume * (volumeScale or 1)
	sound.PlaybackSpeed = speed or 1
	sound.RollOffMinDistance = 10
	sound.RollOffMaxDistance = 90
	sound.Parent = parent
	sound:Play()
	sound.Ended:Once(function()
		sound:Destroy()
	end)
	task.delay(10, function()
		if sound.Parent then
			sound:Destroy()
		end
	end)
end

-- Runs step(alpha) every frame for duration seconds, alpha eased from 0 to 1.
function Common.Animate(
	duration: number,
	style: Enum.EasingStyle,
	direction: Enum.EasingDirection,
	step: (number) -> ()
): () -> ()
	local started = os.clock()
	local connection: RBXScriptConnection
	connection = RunService.RenderStepped:Connect(function()
		local t = math.clamp((os.clock() - started) / duration, 0, 1)
		step(TweenService:GetValue(t, style, direction))
		if t >= 1 then
			connection:Disconnect()
		end
	end)
	return function()
		connection:Disconnect()
	end
end

-- Whether a spot is close enough to the camera to be worth drawing this frame.
function Common.Near(position: Vector3, distance: number): boolean
	local camera = workspace.CurrentCamera
	return camera ~= nil and (position - camera.CFrame.Position).Magnitude < distance
end

-- Calls watch(item) for everything with this tag, now and as more arrive. watch can return connections, which are
-- disconnected when the item loses the tag or leaves the world. Then unwatch(item) runs, if given.
function Common.Follow(
	tag: string,
	watch: (Instance) -> { RBXScriptConnection }?,
	unwatch: ((Instance) -> ())?
)
	local watching: { [Instance]: { RBXScriptConnection } } = {}

	local function drop(item: Instance)
		for _, connection in watching[item] or {} do
			connection:Disconnect()
		end
		watching[item] = nil
		if unwatch then
			unwatch(item)
		end
	end

	local function add(item: Instance)
		task.spawn(function()
			local connections = watch(item)
			-- watch may have waited for parts to arrive. If the item went meanwhile, undo it at once.
			local stillHere = item:IsDescendantOf(game) and item:HasTag(tag)
			if connections then
				watching[item] = connections
			end
			if not stillHere then
				drop(item)
			end
		end)
	end

	CollectionService:GetInstanceAddedSignal(tag):Connect(add)
	CollectionService:GetInstanceRemovedSignal(tag):Connect(drop)
	for _, item in CollectionService:GetTagged(tag) do
		add(item)
	end
end

return Common
