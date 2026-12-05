--[=[
	Blackout
	Job: Puts the lights out in part of the world: a dark stretch of corridor, or a dark puzzle room. Every light and
	light shaft in it goes off, and everything that glows goes dark, so only a flashlight shows the way. Its ceiling
	lights look just like broken ones. It works on a copy before it goes into the world, so nobody sees it lit, and its
	lights lose the flicker tag, so no client brings them back. It only changes lights inside the builder's models. It
	never touches the Lighting service.
	Public: Blackout.Darken(container), Blackout.BreakFitting(fitting)
]=]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local SharedModules = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("SharedModules")
local GameSettings = require(SharedModules.GameSettings)

local CORRIDOR = GameSettings.EndlessCorridor
local LIGHTS = CORRIDOR.BrokenLights
local BLACK = Color3.new(0, 0, 0)

local Blackout = {}

-- A ceiling light that's out: its glowing strip is plain glass and its panels are dark.
function Blackout.BreakFitting(fitting: Instance)
	for _, item in fitting:GetDescendants() do
		if item:IsA("BasePart") and item.Material == Enum.Material.Neon then
			item.Material = Enum.Material.Glass
			item.Color = LIGHTS.GlassColor
		elseif item:IsA("Decal") then
			item.Color3 = LIGHTS.PanelColor
		end
	end
end

-- Everything in container goes dark: lights and light shafts off, ceiling lights broken, and anything else that
-- glows (lamp bulbs, strips, machine lights) turned to unlit glass of its own colour, darker.
function Blackout.Darken(container: Instance)
	for _, item in container:GetDescendants() do
		if item:IsA("Model") and item.Name == LIGHTS.Name then
			Blackout.BreakFitting(item)
		elseif item:IsA("Light") or item:IsA("Beam") then
			item.Enabled = false
			item:RemoveTag(CORRIDOR.Flicker.Tag)
		end
	end
	-- After the ceiling lights, so their strips get the broken look, not this one.
	for _, item in container:GetDescendants() do
		if item:IsA("BasePart") and item.Material == Enum.Material.Neon then
			item.Material = Enum.Material.Glass
			item.Color = item.Color:Lerp(BLACK, CORRIDOR.Blackout.Unlit)
		end
	end
end

return Blackout
