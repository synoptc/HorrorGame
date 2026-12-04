--[=[
	FirstPersonBody
	Job: Your own body as you see it in first person. R15 only, and it works with both Motor6D and the newer
	AnimationConstraint rigs. Only this player ever sees any of this.

	The body is drawn behind the eye by offsetting the Root joint, so the camera can't end up inside it. Animation
	packs lean and lift the torso however they like, so what's placed is the torso itself: every avatar ends up
	with its chest the same distance from the eye, whatever its animations are doing.

	Don't write the HumanoidRootPart's CFrame to do any of this, even if it's put straight back. Every write
	breaks the physics contacts, and the character shakes whenever it's touching a wall or a door.

	Public: Body.Bind(character), .Place(root, right, back, drop, dt), .Release(), .UpdateVisibility(character, eye),
	.SetHolding(on)
]=]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local SharedModules = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("SharedModules")
local GameSettings = require(SharedModules:WaitForChild("GameSettings"))

local CAMERA = GameSettings.Camera

-- Moving the torso back moves its collision back too, so only the root collides. See WorldSetup.
local BODY_GROUP = "FirstPersonBody"

local Body = {}

---------------------------------------------------------------------------------------------------
-- Posing. The Animator rewrites every joint just before PreSimulation, so what's set here goes on top of
-- what it wrote, and the walk animation keeps playing.
---------------------------------------------------------------------------------------------------

type Leg = { Hip: any, Knee: any, Ankle: any, Thigh: number, Shin: number }

local rootJoint: any = nil
local legs: { Leg } = {}
local armJoints: { any } = {}
local holding = false
local lastAnimated: { [any]: CFrame } = {}
local lastResult: { [any]: CFrame } = {}

local active = false
local shift = Vector3.zero -- How far the torso is drawn from where the animation put it, in the root's frame.
local crouchDrop = 0

local function setJoint(joint: any, offset: CFrame)
	local animated = joint.Transform
	-- If the Animator left this joint alone, it's still holding our last offset. Don't stack on top of it.
	if lastResult[joint] == animated then
		animated = lastAnimated[joint]
	end
	local result = offset * animated
	joint.Transform = result
	lastAnimated[joint] = animated
	lastResult[joint] = result
end

local function releaseJoints()
	for joint, result in lastResult do
		if joint.Transform == result then
			joint.Transform = lastAnimated[joint]
		end
	end
	table.clear(lastAnimated)
	table.clear(lastResult)
end

-- Crouching lowers the whole body, so the legs bend to keep the feet on the floor. It's two-bone IK with the
-- ankle kept straight below the hip.
local function poseLegs()
	for _, leg in legs do
		local thigh, shin = leg.Thigh, leg.Shin
		local reach = math.max(thigh + shin - crouchDrop, math.abs(thigh - shin) + 0.05)
		local thighAngle = math.acos(math.clamp((thigh * thigh + reach * reach - shin * shin) / (2 * thigh * reach), -1, 1))
		local shinAngle = math.acos(math.clamp((shin * shin + reach * reach - thigh * thigh) / (2 * shin * reach), -1, 1))
		setJoint(leg.Hip, CFrame.Angles(thighAngle, 0, 0))
		setJoint(leg.Knee, CFrame.Angles(-(thighAngle + shinAngle), 0, 0))
		setJoint(leg.Ankle, CFrame.Angles(shinAngle, 0, 0))
	end
end

local function poseBody()
	if not active then
		if next(lastResult) then
			releaseJoints()
		end
		return
	end
	if rootJoint then
		setJoint(rootJoint, CFrame.new(shift.X, -crouchDrop, shift.Z))
	end
	if crouchDrop > 0.01 then
		poseLegs()
	end
	-- Holding a Tool raises the real arm, which would poke in front of the camera. Only this screen hangs it back down,
	-- so everyone else still sees you holding the flashlight out.
	if holding then
		for _, joint in armJoints do
			joint.Transform = CFrame.identity
		end
	end
end

local upperTorso: BasePart? = nil

-- `right` and `back` are where the middle of the torso should be, in studs from the root, on the root's own axes.
-- `drop` is how far the whole body is lowered.
function Body.Place(root: BasePart, right: number, back: number, drop: number, dt: number)
	active = true
	crouchDrop = drop
	if upperTorso and upperTorso.Parent then
		local here = root.CFrame:PointToObjectSpace(upperTorso.Position)
		local correction = Vector3.new(right - here.X, 0, back - here.Z) * (1 - math.exp(-CAMERA.BodyLeanFollow * dt))
		shift += correction
	end
end

-- Gives the body back to the Animator, for when the camera has left it.
function Body.Release()
	active = false
	crouchDrop = 0
end

-- While you're holding the flashlight, your hand on screen is a copy (Flashlight), so the real arm stays hidden.
function Body.SetHolding(on: boolean)
	holding = on
end

---------------------------------------------------------------------------------------------------
-- What's shown and what's hidden. Roblox hides the whole character in first person by pushing
-- LocalTransparencyModifier to 1. This undoes that for the body, and holds it at 1 for the head and
-- anything worn on it, which would fill the screen.
---------------------------------------------------------------------------------------------------

local shownParts: { BasePart } = {}
local hiddenParts: { BasePart } = {}
local torsoParts: { BasePart } = {}
local bodyDirty = false

local RIGHT_ARM = { RightUpperArm = true, RightLowerArm = true, RightHand = true }
local ARM_JOINTS = { "RightShoulder", "RightElbow", "RightWrist" }

-- A Tool looks after itself, and neither it nor its grip change anything about the body. Taking one out mustn't make
-- the body rebuild, because that lets go of the joints for a frame.
local function isToolPiece(item: Instance): boolean
	return item.Name == "RightGrip" or item:IsA("Tool") or item:FindFirstAncestorOfClass("Tool") ~= nil
end

-- The attachments an accessory uses to sit on the head, or right under the camera.
local HEAD_ATTACHMENTS = {
	HatAttachment = true,
	HairAttachment = true,
	FaceFrontAttachment = true,
	FaceCenterAttachment = true,
	NeckAttachment = true,
}

local function isHeadAccessory(accessory: Instance, head: Instance?): boolean
	local handle = accessory:FindFirstChild("Handle")
	if not handle then
		return false
	end
	for _, child in handle:GetChildren() do
		if child:IsA("Attachment") and HEAD_ATTACHMENTS[child.Name] then
			return true
		elseif child:IsA("JointInstance") and head and (child.Part0 == head or child.Part1 == head) then
			return true
		elseif child:IsA("RigidConstraint") and head then
			local a0, a1 = child.Attachment0, child.Attachment1
			if (a0 and a0.Parent == head) or (a1 and a1.Parent == head) then
				return true
			end
		end
	end
	return false
end

-- Hidden parts still emit: sparks from a horn would play right in front of the camera.
local function silenceEffects(part: BasePart)
	for _, item in part:GetDescendants() do
		if item:IsA("ParticleEmitter") then
			item.Enabled = false
			item:Clear()
		elseif item:IsA("Trail") or item:IsA("Beam") or item:IsA("Fire") or item:IsA("Smoke") or item:IsA("Sparkles") then
			item.Enabled = false
		end
	end
end

local function collectLeg(character: Instance, side: string): Leg?
	local hip = character:FindFirstChild(side .. "Hip", true)
	local knee = character:FindFirstChild(side .. "Knee", true)
	local ankle = character:FindFirstChild(side .. "Ankle", true)
	local upper = character:FindFirstChild(side .. "UpperLeg")
	local lower = character:FindFirstChild(side .. "LowerLeg")
	if not (hip and knee and ankle and upper and lower) then
		return nil
	end
	local hipPoint = upper:FindFirstChild(side .. "HipRigAttachment") :: Attachment?
	local kneeTop = upper:FindFirstChild(side .. "KneeRigAttachment") :: Attachment?
	local kneeBottom = lower:FindFirstChild(side .. "KneeRigAttachment") :: Attachment?
	local anklePoint = lower:FindFirstChild(side .. "AnkleRigAttachment") :: Attachment?
	if not (hipPoint and kneeTop and kneeBottom and anklePoint) then
		return nil
	end
	return {
		Hip = hip,
		Knee = knee,
		Ankle = ankle,
		Thigh = (hipPoint.Position - kneeTop.Position).Magnitude,
		Shin = (kneeBottom.Position - anklePoint.Position).Magnitude,
	}
end

local function collect(character: Model)
	releaseJoints()
	table.clear(shownParts)
	table.clear(hiddenParts)
	table.clear(torsoParts)
	table.clear(legs)
	table.clear(armJoints)
	local head = character:FindFirstChild("Head")
	rootJoint = character:FindFirstChild("Root", true)
	upperTorso = character:FindFirstChild("UpperTorso") :: BasePart?
	for _, name in ARM_JOINTS do
		local joint = character:FindFirstChild(name, true)
		if joint then
			table.insert(armJoints, joint)
		end
	end
	for _, name in { "UpperTorso", "LowerTorso" } do
		local part = character:FindFirstChild(name)
		if part and part:IsA("BasePart") then
			table.insert(torsoParts, part)
		end
	end
	for _, item in character:GetDescendants() do
		if item:IsA("BasePart") and item.Name ~= "HumanoidRootPart" and not isToolPiece(item) then
			local accessory = item:FindFirstAncestorOfClass("Accessory")
			if item == head or (accessory and isHeadAccessory(accessory, head)) then
				table.insert(hiddenParts, item)
				silenceEffects(item)
			else
				table.insert(shownParts, item)
			end
		end
	end
	for _, side in { "Left", "Right" } do
		local leg = collectLeg(character, side)
		if leg then
			table.insert(legs, leg)
		end
	end
	bodyDirty = false
end

-- How far a point is from a part's box, in studs. Below 0 means inside it.
local function clearance(part: BasePart, point: Vector3): number
	local here = part.CFrame:PointToObjectSpace(point)
	local half = part.Size / 2
	local x, y, z = math.abs(here.X) - half.X, math.abs(here.Y) - half.Y, math.abs(here.Z) - half.Z
	local outside = Vector3.new(math.max(x, 0), math.max(y, 0), math.max(z, 0)).Magnitude
	return outside + math.min(math.max(x, y, z), 0)
end

-- Anything that gets near the eye fades out instead of cutting through the view. This is the safety net
-- for whatever an avatar's animation pack or accessories might do.
function Body.UpdateVisibility(character: Model?, eye: Vector3)
	if bodyDirty and character then
		collect(character)
	end
	for _, part in torsoParts do
		-- The server sets every part's group when it arrives, which can land after we've set ours.
		if part.CollisionGroup ~= BODY_GROUP then
			part.CollisionGroup = BODY_GROUP
		end
	end
	local near, far = CAMERA.BodyFadeNear, CAMERA.BodyFadeFar
	for _, part in shownParts do
		local fade = if CAMERA.BodyVisible then 1 - math.clamp((clearance(part, eye) - near) / (far - near), 0, 1) else 1
		if holding and RIGHT_ARM[part.Name] then
			fade = 1
		end
		if part.LocalTransparencyModifier ~= fade then
			part.LocalTransparencyModifier = fade
		end
	end
	for _, part in hiddenParts do
		if part.LocalTransparencyModifier ~= 1 then
			part.LocalTransparencyModifier = 1
		end
	end
end

function Body.Bind(character: Model)
	active = false
	crouchDrop = 0
	-- Starts already behind the eye, so a new character doesn't slide into place.
	shift = Vector3.new(0, 0, CAMERA.BodyBehind)
	collect(character)
	-- Accessories load in after the character, and the server re-applies the body size, so the lists
	-- are rebuilt whenever anything arrives or leaves.
	local function onBodyChanged(item: Instance)
		if not isToolPiece(item) then
			bodyDirty = true
		end
	end
	character.DescendantAdded:Connect(onBodyChanged)
	character.DescendantRemoving:Connect(onBodyChanged)
end

function Body.Init()
	RunService.PreSimulation:Connect(poseBody)
end

return Body
