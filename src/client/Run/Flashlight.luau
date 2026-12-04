--[=[
	Flashlight
	Job: The flashlight in your hand. The Tool comes from the server (ServerModules/Flashlight). 1 takes it out and puts
	it away, and a click switches it on and off. Putting it away switches it off, straight away, with no click.

	On your own screen you never see that Tool. It's welded to a hand that moves with physics, so it would shake against
	the eye (rule 3 in First Person). What you see is a copy of the flashlight in a copy of your hand, moved with the
	camera every frame. Everyone else sees the real Tool, with its light faded in on their own screen.

	Public: Flashlight.Init(touchButton), .ToggleHeld(), .SetBusy(on), .SetMouseFree(on), .Held, .Lit, .OnChanged,
	.ClickClaimed (set by something in the world a click can be aimed at, like Whack Panel's buttons: while it says
	yes, a click is for that and leaves the light as it is)
]=]

local CollectionService = game:GetService("CollectionService")
local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local SharedModules = Shared:WaitForChild("SharedModules")
local Incoming = Shared:WaitForChild("Events"):WaitForChild("ServerIncoming")
local GameSettings = require(SharedModules:WaitForChild("GameSettings"))

local Body = require(script.Parent.FirstPersonBody)
local FirstPerson = require(script.Parent.FirstPerson)

local player = Players.LocalPlayer
local SETTINGS = GameSettings.Flashlight
local HOLD, LOWERED, SPRINT, CROUCH, WALL = SETTINGS.Hold, SETTINGS.Lowered, SETTINGS.Sprint, SETTINGS.Crouch, SETTINGS.Wall

local Flashlight = {
	Held = false, -- It's in your hand.
	Lit = false, -- It's switched on. Putting it away switches it off.
	OnChanged = nil :: (() -> ())?,
	-- Whether a click right now is aimed at something else in the world, which takes it instead.
	ClickClaimed = nil :: (() -> boolean)?,
}

local SetFlashlight: any = nil
local mouseFree = false

---------------------------------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------------------------------

-- The same easing at 30 fps and 240 fps.
local function damp(speed: number, dt: number): number
	return 1 - math.exp(-speed * dt)
end

-- Runs out of room gradually. A hard clamp stops dead, and that kink is visible.
local function softLimit(value: number, limit: number): number
	return limit * math.tanh(value / limit)
end

local function moveToward(value: number, goal: number, step: number): number
	if value < goal then
		return math.min(value + step, goal)
	end
	return math.max(value - step, goal)
end

local function degrees(angles: Vector3): CFrame
	return CFrame.Angles(math.rad(angles.X), math.rad(angles.Y), math.rad(angles.Z))
end

-- Positions shrink with the copy. Rotations don't.
local function scaled(cframe: CFrame): CFrame
	return CFrame.new(cframe.Position * SETTINGS.Scale) * cframe.Rotation
end

---------------------------------------------------------------------------------------------------
-- What you see: the copy in your hand. Built around the point the hand grips, then moved as one piece.
---------------------------------------------------------------------------------------------------

local view: any = nil
local wallCast = RaycastParams.new()
wallCast.FilterType = Enum.RaycastFilterType.Exclude
wallCast.RespectCanCollide = true
wallCast.CollisionGroup = "RunPlayers" -- So other players, who you walk through, don't push it around.

local function settle(part: BasePart)
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Massless = true
	part.LocalTransparencyModifier = 1
end

-- Everything but the invisible part the light comes from. Returns where the light comes from.
local function addFlashlightCopy(parts: { BasePart }, model: Model, tool: Tool, handle: BasePart, source: BasePart): Vector3
	local handleAt = scaled(tool.Grip):Inverse()
	for _, item in tool:GetChildren() do
		if item:IsA("BasePart") and item ~= source then
			local part = item:Clone()
			for _, inner in part:GetDescendants() do
				if inner:IsA("JointInstance") then
					inner:Destroy()
				elseif inner:IsA("SpecialMesh") and inner.MeshType == Enum.MeshType.FileMesh then
					inner.Scale *= SETTINGS.Scale
				end
			end
			part.Size *= SETTINGS.Scale
			part.CFrame = handleAt * scaled(handle.CFrame:ToObjectSpace(item.CFrame))
			settle(part)
			part.Parent = model
			table.insert(parts, part)
		end
	end
	return (handleAt * scaled(handle.CFrame:ToObjectSpace(source.CFrame))).Position
end

local function attachmentOn(part: Instance, name: string): CFrame?
	local attachment = part:FindFirstChild(name)
	return if attachment and attachment:IsA("Attachment") then scaled(attachment.CFrame) else nil
end

local function addLimb(parts: { BasePart }, model: Model, limb: BasePart, at: CFrame)
	local wasArchivable = limb.Archivable
	limb.Archivable = true
	local part = limb:Clone()
	limb.Archivable = wasArchivable
	-- Its joints and the cages layered clothing fits to would all try to do something on a copy.
	for _, child in part:GetChildren() do
		if not child:IsA("SurfaceAppearance") then
			child:Destroy()
		end
	end
	part.Size *= SETTINGS.Scale
	part.CFrame = at
	settle(part)
	part.Parent = model
	table.insert(parts, part)
end

-- Your own arm, in the shape the real joints would make, from the hand back up to the elbow and beyond. It runs off the
-- bottom of the screen. An avatar without the usual R15 arm just shows the flashlight.
local function addArmCopy(parts: { BasePart }, model: Model, character: Model)
	local hand = character:FindFirstChild("RightHand") :: BasePart?
	local lower = character:FindFirstChild("RightLowerArm") :: BasePart?
	local upper = character:FindFirstChild("RightUpperArm") :: BasePart?
	if not (hand and lower and upper) then
		return
	end
	local grip = attachmentOn(hand, "RightGripAttachment")
	local wristOnHand = attachmentOn(hand, "RightWristRigAttachment")
	local wristOnLower = attachmentOn(lower, "RightWristRigAttachment")
	local elbowOnLower = attachmentOn(lower, "RightElbowRigAttachment")
	local elbowOnUpper = attachmentOn(upper, "RightElbowRigAttachment")
	if not (grip and wristOnHand and wristOnLower and elbowOnLower and elbowOnUpper) then
		return
	end
	local handAt = grip:Inverse()
	local lowerAt = handAt * wristOnHand * degrees(SETTINGS.WristBend) * wristOnLower:Inverse()
	local upperAt = lowerAt * elbowOnLower * degrees(SETTINGS.ElbowBend) * elbowOnUpper:Inverse()
	addLimb(parts, model, hand, handAt)
	addLimb(parts, model, lower, lowerAt)
	addLimb(parts, model, upper, upperAt)

	-- Roblox only draws a shirt on parts next to a Humanoid.
	local shirt = character:FindFirstChildOfClass("Shirt")
	if shirt then
		local humanoid = Instance.new("Humanoid")
		humanoid.RigType = Enum.HumanoidRigType.R15
		humanoid.EvaluateStateMachine = false
		humanoid.AutomaticScalingEnabled = false
		humanoid.RequiresNeck = false
		humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
		humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
		humanoid.Parent = model
		shirt:Clone().Parent = model
	end
end

local function addLight(parent: Instance, class: string, name: string, numbers: any): any
	local light = Instance.new(class) :: any
	light.Name = name
	light.Range = numbers.Range
	light.Brightness = 0
	light.Enabled = false
	light.Parent = parent
	return light
end

-- The light has its own part, because the beam mostly follows the view rather than the hand.
local function makeCarrier(source: BasePart): Part
	local carrier = Instance.new("Part")
	carrier.Name = "FlashlightLight"
	carrier.Size = Vector3.new(0.2, 0.2, 0.2)
	carrier.Transparency = 1
	settle(carrier)
	for name, numbers in { Beam = SETTINGS.Beam, Spill = SETTINGS.Spill } do
		local light = addLight(carrier, "SpotLight", name, numbers)
		light.Face = Enum.NormalId.Front
		light.Angle = numbers.Angle
		light.Shadows = name == "Beam"
	end
	addLight(carrier, "PointLight", "HandGlow", SETTINGS.HandGlow)
	for _, name in { "ClickOn", "ClickOff" } do
		local click = source:FindFirstChild(name)
		if click then
			click:Clone().Parent = carrier
		end
	end
	carrier.Parent = workspace.CurrentCamera
	return carrier
end

local function buildView(tool: Tool, character: Model): any
	local handle = tool:FindFirstChild("Handle") :: BasePart?
	local source = tool:FindFirstChild("Light") :: BasePart?
	if not handle or not source then
		return nil
	end
	local model = Instance.new("Model")
	model.Name = "FlashlightView"
	local parts: { BasePart } = {}
	local lensAt = addFlashlightCopy(parts, model, tool, handle, source)
	addArmCopy(parts, model, character)
	model.WorldPivot = CFrame.identity
	model.Parent = workspace.CurrentCamera
	wallCast.FilterDescendantsInstances = { character }

	local front = model:FindFirstChild("Front")
	local lens = front and front:FindFirstChildOfClass("SurfaceLight")
	local shirt = character:FindFirstChildOfClass("Shirt")
	return {
		Character = character,
		Hand = character:FindFirstChild("RightHand"),
		LowerArm = character:FindFirstChild("RightLowerArm"),
		UpperArm = character:FindFirstChild("RightUpperArm"),
		ShirtTemplate = shirt and shirt.ShirtTemplate,
		Model = model,
		Parts = parts,
		Shown = false,
		Ring = model:FindFirstChild("Ring"),
		Lens = lens,
		LensBrightness = if lens then lens.Brightness else 0,
		LensAt = lensAt,
		-- Where the front of the flashlight is at rest. If a wall is in the way of this, it has to pull in.
		Reach = CFrame.new(HOLD.Position) * degrees(HOLD.Angles) * lensAt,
		Carrier = makeCarrier(source),
	}
end

local function destroyView()
	if view then
		view.Model:Destroy()
		view.Carrier:Destroy()
		view = nil
	end
end

local function setShown(on: boolean)
	if view and view.Shown ~= on then
		view.Shown = on
		for _, part in view.Parts do
			part.LocalTransparencyModifier = if on then 0 else 1
		end
	end
end

---------------------------------------------------------------------------------------------------
-- Your Tool, and taking it out
---------------------------------------------------------------------------------------------------

local tool: Tool? = nil
local wantHeld = false -- Carried across a respawn, so coming back doesn't take the flashlight out of your hand.
local busy = false
local lastPress = 0
local clickGoal = 0
local litTime = 0 -- 0 is off and 1 is fully on, moving at a steady rate. The curve is applied afterwards.

local function changed()
	if Flashlight.OnChanged then
		Flashlight.OnChanged()
	end
end

local function liveHumanoid(): Humanoid?
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	return if humanoid and humanoid.Health > 0 then humanoid else nil
end

local function holdIfWanted()
	local humanoid = liveHumanoid()
	if wantHeld and tool and not Flashlight.Held and humanoid then
		humanoid:EquipTool(tool)
	end
end

-- Takes it out or puts it away. The 1 key, gamepad Y, the phone button and the toolbar's first slot all end up here.
function Flashlight.ToggleHeld()
	local humanoid = liveHumanoid()
	if busy or not tool or not humanoid or not FirstPerson.Feel.Active then
		return
	end
	if Flashlight.Held then
		wantHeld = false
		humanoid:UnequipTools()
	else
		wantHeld = true
		humanoid:EquipTool(tool)
	end
end

-- While a full-screen menu is open, a click or the 1 key shouldn't touch the flashlight.
function Flashlight.SetBusy(on: boolean)
	busy = on
end

-- With the mouse unlocked, a click is for the screen. The 1 key still works.
function Flashlight.SetMouseFree(on: boolean)
	mouseFree = on
end

local function onActivated()
	local now = os.clock()
	if busy or mouseFree or not Flashlight.Held or not FirstPerson.Feel.Active or now - lastPress < SETTINGS.PressGap then
		return
	end
	if Flashlight.ClickClaimed and Flashlight.ClickClaimed() then
		return
	end
	lastPress = now
	Flashlight.Lit = not Flashlight.Lit
	clickGoal = 1
	if view then
		local click = view.Carrier:FindFirstChild(if Flashlight.Lit then "ClickOn" else "ClickOff")
		if click then
			click:Play()
		end
	end
	SetFlashlight:Fire(Flashlight.Lit)
	changed()
end

-- You see the copy, so the real one stays hidden on your own screen. Its lights are never switched on here.
local function hideOnMyScreen(item: Instance)
	if item:IsA("BasePart") then
		item.LocalTransparencyModifier = 1
	end
end

local function bindMine(newTool: Tool)
	tool = newTool
	for _, item in newTool:GetDescendants() do
		hideOnMyScreen(item)
	end
	newTool.DescendantAdded:Connect(hideOnMyScreen)
	newTool.Activated:Connect(onActivated)

	local function refresh()
		if tool ~= newTool then
			return
		end
		local inGame = newTool:IsDescendantOf(game)
		if not inGame then
			tool = nil
		end
		local held = inGame and newTool.Parent ~= nil and newTool.Parent == player.Character
		if Flashlight.Held ~= held then
			Flashlight.Held = held
			-- Put away, or gone with a respawn: it goes off straight away, with no click and no fade.
			if not held and Flashlight.Lit then
				Flashlight.Lit = false
				litTime = 0
				SetFlashlight:Fire(false)
			end
			changed()
		end
	end
	newTool.AncestryChanged:Connect(refresh)
	refresh()
	holdIfWanted()
end

local function onCharacter(character: Model)
	local humanoid = character:WaitForChild("Humanoid", 5)
	if humanoid and player.Character == character then
		holdIfWanted()
	end
end

---------------------------------------------------------------------------------------------------
-- The light
---------------------------------------------------------------------------------------------------

local CARRIER_LIGHTS = { Beam = SETTINGS.Beam, Spill = SETTINGS.Spill, HandGlow = SETTINGS.HandGlow }

local function updateLight(dt: number, wantLit: boolean)
	litTime = moveToward(litTime, if wantLit then 1 else 0, dt / (if wantLit then SETTINGS.OnSeconds else SETTINGS.OffSeconds))

	-- Quick to catch, then settling. Going off it holds for a moment, then drops away.
	local amount = 1 - (1 - litTime) ^ 3
	local color = SETTINGS.WarmColor:Lerp(SETTINGS.Color, litTime)
	local carrier = view.Carrier
	for name, numbers in CARRIER_LIGHTS do
		local light = carrier:FindFirstChild(name)
		light.Brightness = numbers.Brightness * amount
		light.Color = color
		light.Enabled = amount > 0.001
	end
	if view.Ring then
		view.Ring.Color = SETTINGS.DarkRingColor:Lerp(color, amount)
	end
	if view.Lens then
		view.Lens.Brightness = view.LensBrightness * amount
		view.Lens.Color = color
		view.Lens.Enabled = amount > 0.001
	end
end

---------------------------------------------------------------------------------------------------
-- Where it goes each frame
---------------------------------------------------------------------------------------------------

local raiseTime = 0 -- 0 is put away and 1 is in position, moving at a steady rate.
local lagRotation: CFrame? = nil
local pull = 0
local clickAmount = 0
local breathClock = 0

-- How far the view has swung away from a slower copy of itself. X is up and down, Y is side to side, in radians.
local function updateLag(camera: Camera, dt: number): (number, number)
	local rotation = camera.CFrame.Rotation
	local lag = if lagRotation then lagRotation:Lerp(rotation, damp(SETTINGS.LagSpeed, dt)) else rotation
	lagRotation = lag
	local x, y = rotation:ToObjectSpace(lag):ToEulerAnglesYXZ()
	local limit = math.rad(SETTINGS.LagMax)
	return softLimit(x, limit), softLimit(y, limit)
end

-- Pulls in the moment a wall is in the way of the front of the flashlight, and comes back gently.
local function updatePull(camera: Camera, dt: number)
	local eye = camera.CFrame.Position
	local toFront = camera.CFrame:VectorToWorldSpace(view.Reach)
	local reach = toFront.Magnitude + SETTINGS.WallMargin
	local hit = workspace:Spherecast(eye, SETTINGS.WallRadius, toFront.Unit * reach, wallCast)
	local goal = if hit then math.clamp((reach - hit.Distance) / (reach - SETTINGS.WallNear), 0, 1) else 0
	pull += (goal - pull) * damp(if goal > pull then SETTINGS.WallIn else SETTINGS.WallOut, dt)
end

local function poseInHand(camera: Camera, dt: number)
	local feel = FirstPerson.Feel
	local sprint, crouch = feel.SprintBlend, feel.CrouchBlend
	local raised = raiseTime * raiseTime * (3 - 2 * raiseTime)
	local down = 1 - raised

	local lagX, lagY = updateLag(camera, dt)
	updatePull(camera, dt)
	local pullSquared = pull * pull

	clickGoal -= clickGoal * damp(SETTINGS.ClickOut, dt)
	clickAmount += (clickGoal - clickAmount) * damp(SETTINGS.ClickIn, dt)

	-- The poses. Near a wall it comes back towards you first, and only drops once it's nearly out of room.
	local poseAt = LOWERED.Position * down
		+ SPRINT.Position * sprint
		+ CROUCH.Position * crouch
		+ WALL.Position * Vector3.new(pullSquared, pullSquared, pull)
		+ Vector3.new(0, 0, clickAmount * SETTINGS.ClickPush)
	local poseAngles = LOWERED.Angles * down
		+ SPRINT.Angles * sprint
		+ CROUCH.Angles * crouch
		+ WALL.Angles * pullSquared
		- Vector3.new(clickAmount * SETTINGS.ClickTip, 0, 0)

	-- The reactions. Bob runs a little behind the camera's, which is what makes it feel held rather than stuck on.
	local calm = 0.35 + 0.65 * FirstPerson.ShakeScale
	local bob = SETTINGS.BobAmount * feel.BobWeight * (1 + (SETTINGS.BobSprintScale - 1) * sprint) * calm
	local stepAngle = feel.BobPhase * math.pi * 2 - SETTINGS.BobLag
	local bobSide = math.sin(stepAngle * 0.5)

	breathClock += dt * SETTINGS.BreathSpeed
	local rest = 1 - feel.BobWeight
	local breath = math.sin(breathClock)

	local move = feel.Velocity
	local limit = SETTINGS.MoveLagMax
	local reaction = Vector3.new(
		-lagY * SETTINGS.LagShift + softLimit(-move.X * SETTINGS.MoveLag, limit) + bobSide * bob * SETTINGS.BobSideways,
		lagX * SETTINGS.LagShift
			+ softLimit(-move.Y * SETTINGS.MoveLag, limit)
			+ math.sin(stepAngle) * bob
			+ breath * SETTINGS.BreathAmount * rest,
		softLimit(-move.Z * SETTINGS.MoveLag, limit)
	)
	local bobRoll = bobSide * SETTINGS.BobRoll * feel.BobWeight * calm
	local breathTip = math.sin(breathClock - 0.6) * SETTINGS.BreathTip * rest

	local angles = HOLD.Angles + poseAngles + Vector3.new(breathTip, 0, bobRoll)
	local inHand = CFrame.new(HOLD.Position + poseAt + reaction)
		* CFrame.Angles(math.rad(angles.X) + lagX, math.rad(angles.Y) + lagY, math.rad(angles.Z))
	local hand = camera.CFrame * inHand
	view.Model:PivotTo(hand)

	-- The beam leaves the front of the flashlight and points where the view points, so it never hides a jump you're
	-- looking at. It's clamped to this side of a wall, because a light behind one lights up nothing you can see.
	local lightAt = hand * view.LensAt
	if pull > 0.01 then
		local eye = camera.CFrame.Position
		local toLight = lightAt - eye
		local hit = workspace:Spherecast(eye, SETTINGS.WallRadius, toLight, wallCast)
		if hit then
			lightAt = eye + toLight.Unit * math.max(hit.Distance - 0.05, 0.05)
		end
	end
	local aim = HOLD.Angles + poseAngles * SETTINGS.BeamFollowsHand
	view.Carrier.CFrame = CFrame.new(lightAt)
		* camera.CFrame.Rotation
		* CFrame.Angles(math.rad(aim.X) + lagX, math.rad(aim.Y) + lagY, math.rad(aim.Z))
end

-- Avatars load in bits, and the server re-applies the body size, so the arm and shirt can still change after spawning.
local function viewIsCurrent(character: Model): boolean
	local shirt = character:FindFirstChildOfClass("Shirt")
	return view ~= nil
		and view.Character == character
		and view.Hand == character:FindFirstChild("RightHand")
		and view.LowerArm == character:FindFirstChild("RightLowerArm")
		and view.UpperArm == character:FindFirstChild("RightUpperArm")
		and view.ShirtTemplate == (shirt and shirt.ShirtTemplate)
end

local function ensureView(): any
	local character = player.Character
	if not character or not tool or viewIsCurrent(character) then
		return view
	end
	destroyView()
	view = buildView(tool, character)
	return view
end

local function update(dt: number)
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	local active = FirstPerson.Feel.Active
	if active then
		local step = dt / (if Flashlight.Held then SETTINGS.RaiseSeconds else SETTINGS.LowerSeconds)
		raiseTime = moveToward(raiseTime, if Flashlight.Held then 1 else 0, step)
	else
		-- The jump scare or spectating took the camera. There's nothing to lower, it's just gone.
		raiseTime = 0
	end
	Body.SetHolding(raiseTime > 0)

	-- A light that's on stays on through the jump scare, so the scare looks as it always has. Spectating puts it out.
	local wantLit = Flashlight.Lit and Flashlight.Held and FirstPerson.Enabled
	if raiseTime <= 0 and litTime <= 0 and not wantLit then
		setShown(false)
		lagRotation = nil
		pull = 0
		return
	end

	if not ensureView() then
		return
	end
	updateLight(dt, wantLit)
	setShown(raiseTime > 0)
	if raiseTime > 0 then
		poseInHand(camera, dt)
	else
		lagRotation = nil
		view.Carrier.CFrame = camera.CFrame
	end
end

---------------------------------------------------------------------------------------------------
-- Everyone else's flashlights: the real Tool, with its light faded in on this screen
---------------------------------------------------------------------------------------------------

local watched: { [Instance]: boolean } = setmetatable({}, { __mode = "k" }) :: any

local function fadeLight(light: Light, brightness: number, info: TweenInfo)
	light.Enabled = true
	local tween = TweenService:Create(light, info, { Brightness = brightness })
	tween.Completed:Once(function(state: Enum.PlaybackState)
		if state == Enum.PlaybackState.Completed and brightness == 0 then
			light.Enabled = false
		end
	end)
	tween:Play()
end

local function watchOther(other: Tool)
	if watched[other] then
		return
	end
	watched[other] = true
	local source = other:WaitForChild("Light", 5)
	local beam = source and source:WaitForChild("Beam", 5) :: SpotLight?
	local spill = source and source:WaitForChild("Spill", 5) :: SpotLight?
	if not beam or not spill then
		return
	end
	local ring = other:FindFirstChild("Ring") :: BasePart?
	local front = other:FindFirstChild("Front")
	local lens = front and front:FindFirstChildOfClass("SurfaceLight")
	local lensBrightness = if lens then lens.Brightness else 0

	local function show(on: boolean, seconds: number)
		local info = TweenInfo.new(
			seconds,
			Enum.EasingStyle.Quad,
			if on then Enum.EasingDirection.Out else Enum.EasingDirection.In
		)
		fadeLight(beam, if on then SETTINGS.Beam.Brightness else 0, info)
		fadeLight(spill, if on then SETTINGS.Spill.Brightness else 0, info)
		if lens then
			fadeLight(lens, if on then lensBrightness else 0, info)
		end
		if ring then
			local color = if on then beam.Color else SETTINGS.DarkRingColor
			TweenService:Create(ring, info, { Color = color }):Play()
		end
	end

	show(other:GetAttribute("On") == true, 0)
	other:GetAttributeChangedSignal("On"):Connect(function()
		local on = other:GetAttribute("On") == true
		-- Put away: it just goes off, with no click.
		local inHand = other.Parent ~= nil and other.Parent:FindFirstChildOfClass("Humanoid") ~= nil
		if not on and not inHand then
			show(false, 0)
			return
		end
		show(on, if on then SETTINGS.OnSeconds else SETTINGS.OffSeconds)
		local click = source:FindFirstChild(if on then "ClickOn" else "ClickOff")
		if click then
			click:Play()
		end
	end)
end

local function onTagged(item: Instance)
	if not item:IsA("Tool") then
		return
	end
	local character = player.Character
	if item:IsDescendantOf(player) or (character and item:IsDescendantOf(character)) then
		bindMine(item)
	else
		watchOther(item)
	end
end

---------------------------------------------------------------------------------------------------
-- Setup
---------------------------------------------------------------------------------------------------

local function onHoldAction(_: string, inputState: Enum.UserInputState, _input: InputObject)
	if inputState == Enum.UserInputState.Begin then
		Flashlight.ToggleHeld()
	end
	return Enum.ContextActionResult.Pass
end

-- touchButton: a phone button to take it out, for when there's no toolbar on screen to tap.
function Flashlight.Init(touchButton: boolean)
	SetFlashlight = require(Incoming:WaitForChild("SetFlashlight")):Client()

	-- One place covers keyboard, gamepad and the phone button, and it stays quiet while typing.
	ContextActionService:BindAction("FlashlightHold", onHoldAction, touchButton, Enum.KeyCode.One, Enum.KeyCode.ButtonY)
	if touchButton then
		ContextActionService:SetTitle("FlashlightHold", "LIGHT")
		require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("TouchButtons")).Arrange({ Corner = "FlashlightHold" })
	end

	RunService:BindToRenderStep("FlashlightView", Enum.RenderPriority.Camera.Value + 2, update)

	player.CharacterAdded:Connect(onCharacter)
	if player.Character then
		task.spawn(onCharacter, player.Character)
	end

	CollectionService:GetInstanceAddedSignal(SETTINGS.Tag):Connect(onTagged)
	for _, item in CollectionService:GetTagged(SETTINGS.Tag) do
		task.spawn(onTagged, item)
	end
end

return Flashlight
