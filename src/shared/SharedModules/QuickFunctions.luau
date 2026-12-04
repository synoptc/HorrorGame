--[=[
	QuickFunctions
	Job: Small helpers used everywhere. All randomness in the game comes through here, from the
	Cryptography package's secure generator. Never use math.random or Random.new.
	Public: RandomInt, RandomFloat, Chance, Pick, Shuffle, FormatDistance, FormatTime,
	AbbreviateNumber, FormatNumber
]=]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Packages = ReplicatedStorage.Packages

local cryptography = require(Packages.Cryptography)
local cryptoUtil = cryptography.Utilities
local CSPRNG = cryptoUtil.CSPRNG

local QuickFunctions = {}

-- CSPRNG.RandomInt throws when min equals max, which would crash on a one-item list.
function QuickFunctions.RandomInt(min: number, max: number?): number
	if max == nil then
		return CSPRNG.RandomInt(min)
	end
	if min >= (max :: number) then
		return min
	end
	return CSPRNG.RandomInt(min, max)
end

function QuickFunctions.RandomFloat(): number
	return CSPRNG.Random()
end

function QuickFunctions.Chance(probability: number): boolean
	if probability <= 0 then
		return false
	elseif probability >= 1 then
		return true
	end
	return CSPRNG.Random() < probability
end

function QuickFunctions.Pick<T>(list: { T }): T
	return list[QuickFunctions.RandomInt(1, #list)]
end

-- Returns a new shuffled list. The original is left alone.
function QuickFunctions.Shuffle<T>(list: { T }): { T }
	local copy = table.clone(list)
	for i = #copy, 2, -1 do
		local j = QuickFunctions.RandomInt(1, i)
		copy[i], copy[j] = copy[j], copy[i]
	end
	return copy
end

-- 438 m, then 1.24 km once past 1,000 m.
function QuickFunctions.FormatDistance(meters: number): string
	local m = math.floor(meters)
	if m < 1000 then
		return `{m} m`
	end
	return string.format("%.2f km", m / 1000)
end

function QuickFunctions.FormatTime(seconds: number): string
	seconds = math.floor(seconds)

	local days = math.floor(seconds / 86400)
	local hours = math.floor((seconds % 86400) / 3600)
	local minutes = math.floor((seconds % 3600) / 60)
	local remainingSeconds = seconds % 60

	if days > 0 then
		return string.format("%02d:%02d:%02d:%02d", days, hours, minutes, remainingSeconds)
	elseif hours > 0 then
		return string.format("%02d:%02d:%02d", hours, minutes, remainingSeconds)
	else
		return string.format("%02d:%02d", minutes, remainingSeconds)
	end
end

local SUFFIXES = { "K", "M", "B", "T", "Qd", "Qn", "Sx", "Sp", "Oc", "No", "De" }

function QuickFunctions.AbbreviateNumber(number: number): string
	if not number or number == 0 then
		return "0"
	end

	local absNum = math.abs(number)
	local isNegative = number < 0

	if absNum < 1000 then
		local formatted = string.format("%.2f", number):gsub("(%..-)0+$", "%1"):gsub("%.$", "")
		return formatted
	end

	local index = math.floor(math.log10(absNum) / 3)

	if index > #SUFFIXES then
		index = #SUFFIXES
	end

	local shortNum = absNum / (10 ^ (index * 3))
	local formatted = string.format("%.2f", shortNum):gsub("(%..-)0+$", "%1"):gsub("%.$", "")

	return (isNegative and "-" or "") .. formatted .. SUFFIXES[index]
end

function QuickFunctions.FormatNumber(number: number): string
	local formatted = tostring(number)
	local replacements

	while true do
		formatted, replacements = string.gsub(formatted, "^(-?%d+)(%d%d%d)", "%1,%2")
		if replacements == 0 then
			break
		end
	end

	return formatted
end

return QuickFunctions
