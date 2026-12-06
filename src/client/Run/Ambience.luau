--[=[
	Ambience
	Job: The sound of the place, on this screen.
	- The background: the owner's loop (Sounds.Ambience) starts quietly as you first stand in the start room, fades in,
	  and plays forever after (owner, 2026-12-06: "constantly forever even on end screen but quietly"): through every
	  room and corridor, the caught screen and the next run. It's never stopped, and it follows the volume setting.
	- Echo: every sound gets a little of the metal corridors' echo (SoundService.AmbientReverb, from
	  GameSettings.Sound.Reverb). This is the sound service, not lighting.
	- Distant noises: every so often, while you're in the game, a groan or a clank of metal comes from somewhere in the
	  walls, a random way off and never the same twice (GameSettings.Sound.DistantNoises).
	Public: Ambience.Init()
]=]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")

local SharedModules = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("SharedModules")
local GameSettings = require(SharedModules:WaitForChild("GameSettings"))
local QuickFunctions = require(SharedModules:WaitForChild("QuickFunctions"))
local Sounds = require(SharedModules:WaitForChild("Sounds"))

local Common = require(script.Parent:WaitForChild("RoomEffects"):WaitForChild("Common"))
local MasterVolume = require(script.Parent:WaitForChild("MasterVolume"))

local SOUND = GameSettings.Sound

local Ambience = {}

local function between(range: NumberRange): number
	return range.Min + (range.Max - range.Min) * QuickFunctions.RandomFloat()
end

local started = false

-- The loop, from the first time you stand in the start room, forever.
local function startLoop()
	if started then
		return
	end
	started = true
	local info = Sounds.Ambience
	local loop = Instance.new("Sound")
	loop.Name = "Ambience"
	loop.SoundId = info.Id
	loop.Looped = true
	loop.Volume = 0
	loop.Parent = SoundService
	MasterVolume.Join(loop)
	loop:Play()
	TweenService:Create(loop, TweenInfo.new(SOUND.AmbienceFadeIn, Enum.EasingStyle.Sine), { Volume = info.Volume }):Play()
end

-- One noise, a random way off round the camera, from a spot in the world, so it comes from the walls.
local function distantNoise()
	local camera = workspace.CurrentCamera
	local character = Players.LocalPlayer.Character
	if not camera or not character or Players.LocalPlayer:GetAttribute("Caught") then
		return
	end
	local choices = SOUND.DistantNoises.Choices
	local choice = choices[QuickFunctions.RandomInt(1, #choices)]
	local angle = QuickFunctions.RandomFloat() * 2 * math.pi
	local offset = Vector3.new(math.cos(angle), between(SOUND.DistantNoises.Rise), math.sin(angle))
	local spot = Instance.new("Attachment")
	spot.Name = "DistantNoise"
	spot.Parent = workspace.Terrain
	spot.WorldPosition = camera.CFrame.Position + offset * between(SOUND.DistantNoises.Distance)
	Common.PlayAt(choice.Sound, spot, between(choice.Pitch), choice.Volume)
	task.delay(12, function()
		spot:Destroy()
	end)
end

function Ambience.Init()
	local reverb = (Enum.ReverbType :: any)[SOUND.Reverb]
	if reverb then
		SoundService.AmbientReverb = reverb
	end
	-- You first stand in the start room when your character arrives.
	local player = Players.LocalPlayer
	if player.Character then
		startLoop()
	else
		player.CharacterAdded:Once(startLoop)
	end
	if SOUND.DistantNoises.On then
		task.spawn(function()
			while true do
				task.wait(between(SOUND.DistantNoises.Every))
				distantNoise()
			end
		end)
	end
end

return Ambience
