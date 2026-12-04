--[=[
	MasterVolume
	Job: The one volume control for every sound, which the settings menu uses.
	Public: MasterVolume.Set(scale)
]=]

local SoundService = game:GetService("SoundService")

local MasterVolume = {}

-- Only exists once something has asked to change the volume. Until then, every sound plays as it always has.
local master: SoundGroup? = nil

local function joinMaster(sound: Instance)
	if sound:IsA("Sound") and sound.SoundGroup == nil then
		sound.SoundGroup = master
	end
end

-- 1 is the game's normal mix and 0 is silent. A Sound only follows a group it's been told to join, so this picks up
-- every sound already playing, and any that appears later, such as Roblox's own footsteps.
function MasterVolume.Set(scale: number)
	if not master then
		local group = Instance.new("SoundGroup")
		group.Name = "Master"
		group.Parent = SoundService
		master = group
		for _, home in { SoundService, workspace } do
			for _, descendant in home:GetDescendants() do
				joinMaster(descendant)
			end
		end
		workspace.DescendantAdded:Connect(joinMaster)
	end
	(master :: SoundGroup).Volume = scale
end

return MasterVolume
