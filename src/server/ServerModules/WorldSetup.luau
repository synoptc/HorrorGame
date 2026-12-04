--[=[
	WorldSetup
	Job: World settings that code owns: player collision groups, and sharing the UI templates with clients. The Lighting
	service isn't one of them: only the owner and builders change that, and no script may touch it.
	Public: WorldSetup.RegisterCollisionGroups(), WorldSetup.ShareUITemplates(), WorldSetup.SetupCharacterCollisions(character)
]=]

local PhysicsService = game:GetService("PhysicsService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local WorldSetup = {}

local PLAYER_GROUP = "RunPlayers"
local BODY_GROUP = "FirstPersonBody"

function WorldSetup.RegisterCollisionGroups()
	-- Nobody can body-block a corridor or door, in a friend group or a public match.
	PhysicsService:RegisterCollisionGroup(PLAYER_GROUP)
	PhysicsService:CollisionGroupSetCollidable(PLAYER_GROUP, PLAYER_GROUP, false)

	-- Each client draws its own torso behind its camera, so its torso must not collide. The root still does.
	PhysicsService:RegisterCollisionGroup(BODY_GROUP)
	PhysicsService:CollisionGroupSetCollidable(BODY_GROUP, "Default", false)
	PhysicsService:CollisionGroupSetCollidable(BODY_GROUP, PLAYER_GROUP, false)
	PhysicsService:CollisionGroupSetCollidable(BODY_GROUP, BODY_GROUP, false)
end

-- UI templates live in ServerStorage.UI, but clients can't see ServerStorage and they're the ones that draw them.
function WorldSetup.ShareUITemplates()
	local templates = ServerStorage:FindFirstChild("UI")
	if templates then
		local copy = templates:Clone()
		copy.Name = "UITemplates"
		copy.Parent = ReplicatedStorage
	end
end

function WorldSetup.SetupCharacterCollisions(character: Model)
	local function apply(part: Instance)
		if part:IsA("BasePart") then
			part.CollisionGroup = PLAYER_GROUP
		end
	end
	for _, part in character:GetDescendants() do
		apply(part)
	end
	character.DescendantAdded:Connect(apply)
end

return WorldSetup
