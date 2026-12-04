--[=[
	PlayerSettings
	Job: Holds this player's settings on the client, puts them into effect, and saves them. The menu reads and writes
	these through Get and Set, and has no idea what any of them actually does.
	It loads from the saved data once. After that this copy is the newest one, so a later sync from the server can't
	undo a change that's still waiting to be saved.
	Public: PlayerSettings.Init(deps), .Get(key), .Set(key, value), .Reset(), .Flush(), .Load(raw), .Changed(key, value)
	deps, each optional: SetVolume(scale), SetFov(degrees), SetCameraShake(on), SetCrouchHold(on), Save(settings)
]=]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Packages = ReplicatedStorage:WaitForChild("Packages")
local SharedModules = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("SharedModules")
local Signal = require(Packages:WaitForChild("GoodSignal"))
local SettingsRules = require(SharedModules:WaitForChild("SettingsRules"))

-- Long enough that dragging a slider saves once, when you've finished.
local SAVE_AFTER = 1.5

local PlayerSettings = {
	Changed = Signal.new(),
	Defaults = SettingsRules.Defaults,
}

local current = SettingsRules.Clean(nil)
local deps: any = {}
local loaded = false
local dirty = false
local saveToken = 0

-- Brightness is saved but does nothing for now, because it worked through the Lighting service, which code can't touch.
local function apply(key: string)
	if key == "Volume" or key == "Muted" then
		if deps.SetVolume then
			deps.SetVolume(SettingsRules.VolumeScale(current.Volume, current.Muted))
		end
	elseif key == "Fov" then
		if deps.SetFov then
			deps.SetFov(current.Fov)
		end
	elseif key == "CameraShake" then
		if deps.SetCameraShake then
			deps.SetCameraShake(current.CameraShake)
		end
	elseif key == "CrouchHold" then
		if deps.SetCrouchHold then
			deps.SetCrouchHold(current.CrouchHold)
		end
	end
end

function PlayerSettings.Flush()
	saveToken += 1
	if dirty and deps.Save then
		dirty = false
		deps.Save(table.clone(current))
	end
end

local function saveSoon()
	dirty = true
	saveToken += 1
	local token = saveToken
	task.delay(SAVE_AFTER, function()
		if saveToken == token then
			PlayerSettings.Flush()
		end
	end)
end

function PlayerSettings.Get(key: string): any
	return (current :: any)[key]
end

function PlayerSettings.Set(key: string, value: any)
	local changed = table.clone(current) :: any
	changed[key] = value
	local cleaned = SettingsRules.Clean(changed) :: any
	if cleaned[key] == (current :: any)[key] then
		return
	end
	current = cleaned
	apply(key)
	PlayerSettings.Changed:Fire(key, cleaned[key])
	saveSoon()
end

function PlayerSettings.Reset()
	for key, value in SettingsRules.Defaults do
		PlayerSettings.Set(key, value)
	end
end

-- The saved settings, the first time they arrive.
function PlayerSettings.Load(raw: any)
	if loaded then
		return
	end
	loaded = true
	current = SettingsRules.Clean(raw)
	for key, value in current do
		apply(key)
		PlayerSettings.Changed:Fire(key, value)
	end
end

function PlayerSettings.Init(newDeps: any)
	deps = newDeps or {}
	-- Nothing has loaded yet, so these are the defaults. They put a game with no saved settings in a known state.
	for key in current do
		apply(key)
	end
end

return PlayerSettings
