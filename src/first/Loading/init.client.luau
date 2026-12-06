--[=[
	Loading
	Job: The first thing a player sees. Puts up our loading screen in place of Roblox's, preloads the UI they're about to
	see, every game sound, and the world's meshes, textures and animations (the start room, the corridor, the rooms and
	the creature), then lifts once they can see something (owner, 2026-12-06: "add loading screen when u join the
	game so it preloads assets and sounds"). It's laid out like the waiting screen, so going from one to the other
	only changes the words.
	It can never hold anyone for long. Every wait has a ceiling in GameSettings.Loading: the game loading, the core UI
	(CoreTimeout), and the whole screen (MaxScreenTime). Past one, it carries on with whatever's ready.
	The screen is the preset ReplicatedFirst.LoadingScreen, the one ScreenGui outside RunHUD, because only
	ReplicatedFirst is there in time. Without it, Roblox's own screen shows and the preloading still happens.
]=]

local Players = game:GetService("Players")
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local StarterGui = game:GetService("StarterGui")
local UserInputService = game:GetService("UserInputService")

local Preload = require(script:WaitForChild("Preload"))

local player = Players.LocalPlayer
local startedAt = os.clock()

-- Used until GameSettings can be read, which is once the game has loaded. Same as GameSettings.Loading.
local settings: { [string]: any } = {
	LoadedTimeout = 30,
	SlowAfter = 8,
	SlowText = "Still loading. This can take a moment",
}

---------------------------------------------------------------------------------------------------
-- The screen
---------------------------------------------------------------------------------------------------

local playerGui = player:WaitForChild("PlayerGui")

-- Everything in ReplicatedFirst arrives together, but not always in order, so give the preset a moment.
local screen = ReplicatedFirst:WaitForChild("LoadingScreen", 2) :: ScreenGui?
if screen then
	screen.Parent = playerGui
	ReplicatedFirst:RemoveDefaultLoadingScreen()
end

local root = screen and screen:FindFirstChild("Root") :: any
local content = root and root:FindFirstChild("Content")
local help = content and content:FindFirstChild("Help") :: TextLabel?
local percent = content and content:FindFirstChild("Percent") :: TextLabel?
local rule = content and content:FindFirstChild("HeaderRule") :: Frame?
local fill = rule and rule:FindFirstChild("Fill") :: Frame?
local sheen = rule and rule:FindFirstChild("Sheen") :: Frame?

-- The game's shared UI pieces, from the client's scripts. They arrive a moment after this script starts, so this
-- waits for them, up to 10 seconds, unless told not to.
local function foundation(name: string, noWait: boolean?): any?
	local ok, found = pcall(function()
		local function step(parent: Instance, childName: string): Instance
			return if noWait then parent:FindFirstChild(childName) :: Instance else parent:WaitForChild(childName, 10) :: Instance
		end
		local folder = step(step(step(player, "PlayerScripts"), "Client"), "UI")
		return require(step(step(folder, "Foundation"), name) :: ModuleScript)
	end)
	return if ok then found else nil
end

local Motion: any = nil
local lifting = false

-- A short light runs along the header's line while it works.
local function runSheen(sheen: Frame?)
	if not (sheen and Motion) then
		return
	end
	sheen.Visible = true
	while not lifting and sheen.Parent and sheen:IsDescendantOf(playerGui) do
		sheen.Position = UDim2.fromScale(-sheen.Size.X.Scale, 0)
		local tween = Motion.Play(sheen, Motion.Draw, { Position = UDim2.fromScale(1, 0) })
		tween.Completed:Wait()
		task.wait(0.45)
	end
end

local shownProgress = -1
-- Shows how much of the core UI has loaded, from 0 to 1. The line fills in white, fading right like the line itself.
local function showProgress(progress: number)
	progress = math.clamp(progress, 0, 1)
	if math.abs(progress - shownProgress) < 0.005 then
		return
	end
	shownProgress = progress
	if percent then
		percent.Visible = true
		percent.Text = `{math.floor(progress * 100)}%`
	end
	if fill then
		local gradient = fill:FindFirstChildOfClass("UIGradient")
		if gradient then
			-- The line under it fades from solid to clear across its width, so the fill does too, up to where it's got.
			gradient.Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0),
				NumberSequenceKeypoint.new(0.9, 0.9 * progress),
				NumberSequenceKeypoint.new(1, 1),
			})
		end
		if Motion then
			Motion.Play(fill, Motion.Glide, { Size = UDim2.new(progress, 0, 1, 0) })
		else
			fill.Size = UDim2.new(progress, 0, 1, 0)
		end
	end
end

local function setHelp(text: string)
	if help and not lifting and help.Text ~= text then
		help.Text = text
	end
end

local function lift()
	lifting = true
	local FadeGroup = foundation("FadeGroup", true)
	if not screen then
		return
	end
	if root and FadeGroup and Motion then
		FadeGroup.new(root):To(0, Motion.Settle, function()
			screen:Destroy()
		end)
	else
		screen:Destroy()
	end
end

-- Waits until check() is true or seconds have passed, keeping the screen up to date. True if check() came true.
local function waitUntil(check: () -> boolean, seconds: number, onStep: (() -> ())?): boolean
	local deadline = os.clock() + math.max(0, seconds)
	while true do
		if check() then
			return true
		end
		if os.clock() >= deadline then
			return false
		end
		if os.clock() - startedAt >= settings.SlowAfter then
			setHelp(settings.SlowText)
		end
		if onStep then
			onStep()
		end
		task.wait()
	end
end

task.spawn(function()
	Motion = foundation("Motion")
	local Screen = foundation("Screen")
	if Screen and content then
		-- Below Roblox's top bar, and filling a phone's height, like every menu page.
		Screen.FitPage(content)
	end
	runSheen(sheen)
end)

---------------------------------------------------------------------------------------------------
-- What to preload, most important first
---------------------------------------------------------------------------------------------------

local function child(parent: Instance?, name: string): Instance?
	return if parent then parent:FindFirstChild(name) else nil
end

local function iconSets(): ({ string }, { string })
	-- The key icons for what they're using now, then for anything else they could pick up.
	local now, maybe = {}, {}
	local hasPad = UserInputService.GamepadEnabled and #UserInputService:GetConnectedGamepads() > 0
	local touchOnly = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
	if hasPad and UserInputService.PreferredInput == Enum.PreferredInput.Gamepad then
		local playStation = UserInputService:GetStringForKeyCode(Enum.KeyCode.ButtonA) == "ButtonCross"
		table.insert(now, if playStation then "PlayStation" else "Xbox")
		table.insert(maybe, if playStation then "Xbox" else "PlayStation")
	elseif not touchOnly then
		table.insert(now, "Keyboard")
	end
	if UserInputService.KeyboardEnabled and now[1] ~= "Keyboard" then
		table.insert(maybe, "Keyboard")
	end
	if UserInputService.GamepadEnabled and not hasPad then
		table.insert(maybe, "Xbox")
		table.insert(maybe, "PlayStation")
	end
	return now, maybe
end

local function queueEverything(loader: any)
	local design = StarterGui:FindFirstChild("RunHUD")
	local templates = ReplicatedStorage:WaitForChild("UITemplates", 5)
	local sharedModules = ReplicatedStorage:FindFirstChild("Shared")
	sharedModules = sharedModules and sharedModules:FindFirstChild("SharedModules")
	local iconsModule = child(sharedModules, "ControlIcons")
	local soundsModule = child(sharedModules, "Sounds")
	local icons = if iconsModule then require(iconsModule) :: any else {}
	local sounds = if soundsModule then require(soundsModule) :: any else {}
	-- Any touch screen might show the phone buttons, even one with a keyboard.
	local touch = UserInputService.TouchEnabled

	-- Core: what's on screen the moment it lifts.
	for _, name in settings.Core or {} do
		local skip = (name == "MobileControls" and not touch) or (name == "Cursor" and not UserInputService.MouseEnabled)
		local part = child(design, name)
		if part and not skip then
			loader:Add("Core", part)
		end
	end
	for _, name in settings.CoreTemplates or {} do
		local template = child(templates, name)
		if template then
			loader:Add("Core", template)
		end
	end
	local now, maybe = iconSets()
	for _, device in now do
		loader:Add("Core", icons[device])
	end
	-- Every game sound, so none plays late the first time: footsteps, doors, the creature, the background loop.
	for name, sound in sounds do
		if type(name) == "string" and string.sub(name, 1, 2) ~= "UI" and type(sound) == "table" and sound.Id then
			loader:Add("Core", sound.Id, "Sound")
		end
	end
	-- The world's meshes, textures and animations: what's already in Workspace (the start room, the corridor and its
	-- first rooms), the builder's originals of every room, which share theirs with the rooms dealt out later, and Misc,
	-- which holds a copy of the creature's.
	for _, name in settings.CoreWorld or {} do
		local place = workspace:FindFirstChild(name) or workspace:WaitForChild(name, 3)
		if place then
			loader:Add("Core", place)
		end
	end

	-- Soon: what they'll likely open or hear in the first minute.
	for _, name in settings.Soon or {} do
		local part = child(design, name)
		if part then
			loader:Add("Soon", part)
		end
	end
	for name, sound in sounds do
		if type(name) == "string" and string.sub(name, 1, 2) == "UI" and type(sound) == "table" then
			loader:Add("Soon", sound.Id, "Sound")
		end
	end
	for _, device in maybe do
		loader:Add("Soon", icons[device])
	end

	-- Later: the rest of the UI, quietly, after the screen has lifted.
	if design then
		loader:Add("Later", design)
	end
	if templates then
		loader:Add("Later", templates)
	end
	loader:Add("Later", icons)
end

---------------------------------------------------------------------------------------------------
-- Loading in
---------------------------------------------------------------------------------------------------

-- 1. Roblox loads the place.
waitUntil(function()
	return game:IsLoaded()
end, settings.LoadedTimeout)

local GameSettings: any = nil
pcall(function()
	local shared = ReplicatedStorage:WaitForChild("Shared", 10)
	GameSettings = require(shared:WaitForChild("SharedModules"):WaitForChild("GameSettings"))
end)
if GameSettings and GameSettings.Loading then
	for key, value in GameSettings.Loading do
		settings[key] = value
	end
end
local loadedAt = os.clock()

-- 2. The UI they'll see first, then the rest in the background.
local loader = Preload.new({ AssetTimeout = settings.AssetTimeout or 6, BatchSize = settings.BatchSize or 1 })
pcall(queueEverything, loader)
loader:Start(settings.Workers or 4)
showProgress(0)
local function coreProgress()
	local finished, total = loader:Progress("Core")
	showProgress(if total == 0 then 1 else finished / total)
end
waitUntil(function()
	return loader:Finished("Core")
end, settings.CoreTimeout or 12, coreProgress)
coreProgress()

-- 3. Something to see: a character in the start room, or the screen for joining late. And the game's own UI built
-- underneath, unless it doesn't make one.
local placedAt: number? = nil
local hasDesign = StarterGui:FindFirstChild("RunHUD") ~= nil
local maxLeft = (settings.MaxScreenTime or 25) - (os.clock() - loadedAt)
waitUntil(function()
	local placed = player.Character ~= nil or player:GetAttribute("WaitingToJoin") == true
	if not placed then
		return false
	end
	placedAt = placedAt or os.clock()
	local built = playerGui:FindFirstChild("RunHUDLive") ~= nil or not hasDesign
	return built or os.clock() - (placedAt :: number) > 3
end, maxLeft)
-- A frame for the camera to settle into first person, and never a flicker.
task.wait()
waitUntil(function()
	return os.clock() - startedAt >= (settings.MinScreenTime or 0.6)
end, settings.MinScreenTime or 0.6)

-- 4. Lift the screen, and keep loading the rest quietly.
loader:SetWorkers(settings.BackgroundWorkers or 2)
lift()

if RunService:IsStudio() then
	print(string.format("[Loading] Lifted after %.2f s. %s", os.clock() - startedAt, loader:Report()))
	task.spawn(function()
		waitUntil(function()
			return loader:Finished("Later")
		end, 120)
		print("[Loading] Background:", loader:Report())
	end)
end
