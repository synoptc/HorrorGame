--[=[
	Caught
	Job: Being caught, on the caught player's screen, as GameSettings.Creature.KillScene says. "Grab": the view whips
	round to face the creature, which lunges right into your face (Creature.Scare). As it hits, the view jolts, the
	field of view kicks out and the screen flashes red. Then you're dragged down and over while it worries at you, and
	the screen goes black. "Lunge", the earlier one: the view freezes, level, and shakes while it lunges and stops
	short. Either way it then cuts to "It got you" (DeathPanel), with the rooms they got through and their best this
	session. While a teammate's still going, the first choice watches them; once everyone's caught it's
	Play Again, which starts a new run for the whole team. When the new run starts, the panel goes and the view is
	theirs again.
	The server says all of this with attributes: this player's Caught, RoomsCleared and BestRooms, and Workspace's
	RunOver (server/ServerModules/RunLoop).
	Public: Caught.Start(gui, onChanged), where onChanged(caught) says when it takes the screen and when it gives it back
]=]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local SharedModules = Shared:WaitForChild("SharedModules")
local GameSettings = require(SharedModules:WaitForChild("GameSettings"))
local Sounds = require(SharedModules:WaitForChild("Sounds"))
local PlayAgain = require(Shared:WaitForChild("Events"):WaitForChild("ServerIncoming"):WaitForChild("PlayAgain")):Client()

local Run = script.Parent.Parent:WaitForChild("Run")
local Creature = require(Run:WaitForChild("Creature"))
local FirstPerson = require(Run:WaitForChild("FirstPerson"))
local DeathPanel = require(script.Parent:WaitForChild("Panels"):WaitForChild("DeathPanel"))
local Screen = require(script.Parent:WaitForChild("Foundation"):WaitForChild("Screen"))

local GRAB = GameSettings.Creature.KillScene ~= "Lunge"
local SCARE_HOLD = if GRAB then 1.35 else 1.3 -- Seconds of jump scare before the panel comes up.
local SHAKE = math.rad(3.5) -- Lunge: how far the view shakes as it lunges. It fades out over the scare.
local SHAKE_SPEED = 22
local CAMERA_STEP = "CaughtCamera"
-- Grab. The view whips round to face it over WHIP_TIME. When it hits, the view jolts by HIT_SHAKE, dying away over
-- HIT_FADE, and keeps shaking by HOLD_SHAKE, the field of view kicks out HIT_FOV degrees, and the screen flashes red
-- (FLASH transparency, settling to FLASH_HOLD). From DRAG_FROM you're dragged down and over, by DRAG_PITCH and
-- DRAG_ROLL by the time the panel comes up. From BLACK_FROM the screen goes black.
local WHIP_TIME = 0.11
local HIT_SHAKE, HIT_FADE, HOLD_SHAKE = math.rad(6), 0.4, math.rad(1.4)
local HIT_FOV = 14
local FLASH, FLASH_HOLD, FLASH_COLOR = 0.5, 0.9, Color3.fromRGB(120, 0, 6)
local DRAG_FROM, DRAG_PITCH, DRAG_ROLL = 0.3, math.rad(-22), math.rad(15)
local BLACK_FROM = 1.02

-- 0 below `low`, 1 above `high`, easing in between.
local function smoothstep(low: number, high: number, x: number): number
	local t = math.clamp((x - low) / (high - low), 0, 1)
	return t * t * (3 - 2 * t)
end

local Caught = {}

function Caught.Start(gui: ScreenGui, onChanged: (caught: boolean) -> ())
	local root = gui:FindFirstChild("DeathPanel") :: any
	if not root then
		return
	end
	local player = Players.LocalPlayer
	local touch = Screen.Touch()

	-- A run here is counted in rooms, not metres.
	root.Stats.Distance.Label.Text = "ROOMS"

	local caught = false
	local spectating = false
	local watching: Player? = nil
	local bestBefore = player:GetAttribute("BestRooms") or 0
	local heldView: CFrame? = nil
	local caughtView: CFrame? = nil -- Where the view was looking when it was caught, before it whips round.
	local scareAt = 0
	local punched = false
	local cameraBound = false
	local savedMode = player.CameraMode
	local savedMin, savedMax = player.CameraMinZoomDistance, player.CameraMaxZoomDistance

	local lastSound = 0
	local function uiSound(name: string)
		local info = Sounds[name]
		local now = os.clock()
		if not info or now - lastSound < 0.05 then
			return
		end
		lastSound = now
		local sound = Instance.new("Sound")
		sound.SoundId = info.Id
		sound.Volume = info.Volume
		sound.SoundGroup = SoundService:FindFirstChild("Master") :: SoundGroup?
		sound.Parent = SoundService
		sound:Play()
		sound.Ended:Once(function()
			sound:Destroy()
		end)
	end

	-- Teammates still going, who can be watched.
	local function teammates(): { Player }
		local list = {}
		for _, other in Players:GetPlayers() do
			local going = not other:GetAttribute("Caught") and not other:GetAttribute("WaitingToJoin")
			if other ~= player and going and other.Character then
				table.insert(list, other)
			end
		end
		return list
	end

	local function build(): any
		local cleared = player:GetAttribute("RoomsCleared") or 0
		local over = workspace:GetAttribute("RunOver") == true
		local others = #teammates() > 0
		local primary, help = "None", ""
		if over then
			primary, help = "PlayAgain", "Start a new run from the start room."
		elseif others then
			primary, help = "Spectate", "Watch your team until it gets them too."
		end
		local note = if cleared > bestBefore
			then "New best"
			elseif others and not over then "Your team is still going"
			else ""
		return {
			Meters = cleared,
			Best = player:GetAttribute("BestRooms") or cleared,
			Note = note,
			Primary = primary,
			PrimaryHelp = help,
		}
	end

	-- Grab: the screen flashes red as it hits and goes black before the panel comes up. Above the rest of the HUD,
	-- and hidden the moment the panel's own black cover is up.
	local overlay = Instance.new("ScreenGui")
	overlay.Name = "CaughtScreen"
	overlay.IgnoreGuiInset = true
	overlay.ResetOnSpawn = false
	overlay.DisplayOrder = gui.DisplayOrder + 1
	overlay.Enabled = false
	local function cover(name: string, color: Color3): Frame
		local frame = Instance.new("Frame")
		frame.Name = name
		frame.Size = UDim2.fromScale(1, 1)
		frame.BackgroundColor3 = color
		frame.BackgroundTransparency = 1
		frame.BorderSizePixel = 0
		frame.Parent = overlay
		return frame
	end
	local flash = cover("Flash", FLASH_COLOR)
	local black = cover("Black", Color3.new(0, 0, 0))
	overlay.Parent = player:WaitForChild("PlayerGui")

	-- Lunge: the view stays where it was caught, level, shaking as the creature lunges at it. Grab: it whips round to
	-- face it, jolts as it hits, then is dragged down and over, shaking, while the screen flashes red and goes black.
	local function holdCamera()
		local camera = workspace.CurrentCamera
		if not camera or not heldView then
			return
		end
		camera.CameraType = Enum.CameraType.Scriptable
		local since = os.clock() - scareAt
		local t = os.clock() * SHAKE_SPEED
		if not GRAB then
			local amount = SHAKE * math.clamp(1 - since / SCARE_HOLD, 0, 1)
			camera.CFrame = heldView
				* CFrame.Angles(math.noise(t, 1.7) * amount, math.noise(t, 5.3) * amount, math.noise(t, 9.1) * amount * 1.5)
			return
		end
		local whip = 1 - (1 - math.clamp(since / WHIP_TIME, 0, 1)) ^ 3
		local base = (caughtView or heldView):Lerp(heldView, whip)
		local drag = smoothstep(DRAG_FROM, SCARE_HOLD, since)
		base = base * CFrame.Angles(DRAG_PITCH * drag, 0, DRAG_ROLL * drag)
		Creature.SetScareView(base)
		local hitAt = Creature.ScareHitTime()
		local landed = since >= hitAt
		local jolt = if landed then math.clamp(1 - (since - hitAt) / HIT_FADE, 0, 1) ^ 2 else 0
		local amount = (if landed then HOLD_SHAKE else 0) + HIT_SHAKE * jolt
		camera.CFrame = base
			* CFrame.Angles(math.noise(t, 1.7) * amount, math.noise(t, 5.3) * amount, math.noise(t, 9.1) * amount * 1.5)
		if landed and not punched then
			punched = true
			FirstPerson.Punch(HIT_FOV)
		end
		if overlay.Enabled then
			flash.BackgroundTransparency = if landed
				then FLASH + (FLASH_HOLD - FLASH) * math.clamp((since - hitAt) / 0.22, 0, 1)
					- math.max(math.sin(since * 9), 0) * 0.06
				else 1
			black.BackgroundTransparency = 1 - smoothstep(BLACK_FROM, SCARE_HOLD, since)
		end
	end

	local function bindCamera()
		if not cameraBound then
			cameraBound = true
			RunService:BindToRenderStep(CAMERA_STEP, Enum.RenderPriority.Camera.Value + 2, holdCamera)
		end
	end

	local function unbindCamera()
		if cameraBound then
			cameraBound = false
			RunService:UnbindFromRenderStep(CAMERA_STEP)
		end
	end

	local function restoreView()
		player.CameraMode = savedMode
		player.CameraMinZoomDistance, player.CameraMaxZoomDistance = savedMin, savedMax
		FirstPerson.SetEnabled(true)
	end

	local panel: any = nil

	-- Watching a teammate: the camera follows them from behind.
	local function watch()
		local list = teammates()
		if not (watching and table.find(list, watching)) then
			watching = list[1]
		end
		local camera = workspace.CurrentCamera
		local humanoid = watching and watching.Character and watching.Character:FindFirstChildOfClass("Humanoid")
		if camera and humanoid then
			camera.CameraType = Enum.CameraType.Custom
			camera.CameraSubject = humanoid
		end
	end

	local function startSpectating()
		spectating = true
		unbindCamera()
		FirstPerson.SetEnabled(false)
		player.CameraMode = Enum.CameraMode.Classic
		player.CameraMinZoomDistance = GameSettings.Camera.SpectateZoom
		player.CameraMaxZoomDistance = GameSettings.Camera.SpectateZoom
		panel.Hide()
		panel.SetHintShown(true)
		watch()
	end

	local function stopSpectating()
		spectating = false
		watching = nil
		panel.SetHintShown(false)
		player.CameraMode = savedMode
		player.CameraMinZoomDistance, player.CameraMaxZoomDistance = savedMin, savedMax
		bindCamera()
	end

	panel = DeathPanel.new(root, {
		Touch = touch,
		Sound = uiSound,
		Format = function(rooms: number): string
			return tostring(math.round(rooms))
		end,
		OnChoose = function(name: string)
			if name == "PlayAgain" then
				PlayAgain:Fire()
			elseif name == "Spectate" then
				startSpectating()
			elseif name == "Options" and spectating then
				stopSpectating()
				panel.Show(build())
			end
		end,
	})

	local function onCaught()
		caught = true
		onChanged(true)
		-- The view whips round, level, to face the creature, which lunges from there.
		local camera = workspace.CurrentCamera
		heldView, caughtView, punched = nil, nil, false
		if camera then
			caughtView = camera.CFrame
			local from = camera.CFrame.Position
			local look = camera.CFrame.LookVector
			local creature = workspace:FindFirstChild("Creature")
			local creatureRoot = creature and creature:FindFirstChild("RootPart") :: BasePart?
			if creatureRoot and (creatureRoot.Position - from).Magnitude > 0.5 then
				look = creatureRoot.Position - from
			end
			look = Vector3.new(look.X, 0, look.Z)
			heldView = if look.Magnitude > 0.01 then CFrame.lookAt(from, from + look) else camera.CFrame
		end
		scareAt = os.clock()
		overlay.Enabled = GRAB
		flash.BackgroundTransparency, black.BackgroundTransparency = 1, 1
		bindCamera()
		Creature.Scare(if GRAB then caughtView else nil)
		task.delay(SCARE_HOLD, function()
			if caught and not spectating then
				panel.Show(build())
			end
			-- The panel comes up behind its own black cover, so this can go.
			overlay.Enabled = false
			Creature.SetScareView(nil)
		end)
	end

	-- A new run: the panel goes, and the view comes back to this player's new body in the start room.
	local function release()
		caught = false
		spectating = false
		watching = nil
		overlay.Enabled = false
		unbindCamera()
		panel.SetHintShown(false)
		panel.Hide()
		heldView = nil
		restoreView()
		local camera = workspace.CurrentCamera
		if camera then
			camera.CameraType = Enum.CameraType.Custom
			local humanoid = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
			if humanoid then
				camera.CameraSubject = humanoid
			end
		end
		bestBefore = player:GetAttribute("BestRooms") or 0
		onChanged(false)
	end

	-- Teammates caught, leaving or joining, and the run ending, change what's offered.
	local function refresh()
		if not caught then
			return
		end
		if spectating then
			if workspace:GetAttribute("RunOver") == true or #teammates() == 0 then
				stopSpectating()
				panel.Show(build())
			else
				watch()
			end
		elseif panel.IsOpen() then
			panel.Update(build())
		end
	end

	player:GetAttributeChangedSignal("Caught"):Connect(function()
		local now = player:GetAttribute("Caught") == true
		if now and not caught then
			onCaught()
		elseif not now and caught then
			release()
		end
	end)
	player:GetAttributeChangedSignal("RoomsCleared"):Connect(refresh)
	player:GetAttributeChangedSignal("BestRooms"):Connect(refresh)
	workspace:GetAttributeChangedSignal("RunOver"):Connect(refresh)
	local function follow(other: Player)
		if other == player then
			return
		end
		other:GetAttributeChangedSignal("Caught"):Connect(refresh)
		other:GetAttributeChangedSignal("WaitingToJoin"):Connect(refresh)
		other.CharacterAdded:Connect(function()
			task.defer(refresh)
		end)
	end
	for _, other in Players:GetPlayers() do
		follow(other)
	end
	Players.PlayerAdded:Connect(follow)
	Players.PlayerRemoving:Connect(function()
		task.defer(refresh)
	end)

	UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
		if not processed then
			panel.OnInput(input)
		end
	end)

	if player:GetAttribute("Caught") == true then
		onCaught()
	end
end

return Caught
