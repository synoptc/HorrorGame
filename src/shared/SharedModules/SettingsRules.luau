--!strict
--[=[
	SettingsRules
	Job: What a player's settings are, what's allowed, and what each one means as a number. The client and the
	server both use this, so a bad value can't be saved or applied. It makes no Roblox calls, so it can be tested
	outside Roblox.
	Public: .Defaults, .Step, .FovMin, .FovMax, .Clean(raw), .VolumeScale(volume, muted), .BrightnessOffset(value)
]=]

local SettingsRules = {}

SettingsRules.Defaults = {
	Volume = 50, -- Half of the game's full mix.
	Muted = false,
	Brightness = 50, -- 50 changes nothing.
	Fov = 70, -- In degrees. Roblox's default.
	CameraShake = true,
	CrouchHold = false, -- False: a press crouches and the next stands. True: crouch only while it's held.
}

-- How far one press of - or + moves a slider.
SettingsRules.Step = 5

-- A field of view runs from Roblox's default up to this.
SettingsRules.FovMin = 70
SettingsRules.FovMax = 100

-- Small on purpose: turning the brightness right up shouldn't make the dark less scary.
local MAX_BRIGHTNESS_OFFSET = 0.08

local function cleanNumber(value: any, fallback: number): number
	if type(value) ~= "number" or value ~= value then
		return fallback
	end
	return math.clamp(math.round(value), 0, 100)
end

local function cleanBoolean(value: any, fallback: boolean): boolean
	return if type(value) == "boolean" then value else fallback
end

-- Always returns a complete, valid set. Anything missing or wrong becomes its default.
function SettingsRules.Clean(raw: any)
	local source = if type(raw) == "table" then raw else {}
	local defaults = SettingsRules.Defaults
	return {
		Volume = cleanNumber(source.Volume, defaults.Volume),
		Muted = cleanBoolean(source.Muted, defaults.Muted),
		Brightness = cleanNumber(source.Brightness, defaults.Brightness),
		Fov = math.clamp(cleanNumber(source.Fov, defaults.Fov), SettingsRules.FovMin, SettingsRules.FovMax),
		CameraShake = cleanBoolean(source.CameraShake, defaults.CameraShake),
		CrouchHold = cleanBoolean(source.CrouchHold, defaults.CrouchHold),
	}
end

function SettingsRules.VolumeScale(volume: number, muted: boolean): number
	return if muted then 0 else volume / 100
end

function SettingsRules.BrightnessOffset(value: number): number
	return (value - 50) / 50 * MAX_BRIGHTNESS_OFFSET
end

return SettingsRules
