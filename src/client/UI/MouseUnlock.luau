--[=[
	MouseUnlock
	Job: M frees the mouse, and M again locks it back. On a keyboard, the bottom left of the screen always says so. While
	it's free, the settings button shows, and a click no longer touches the flashlight. On a touch screen there's no mouse
	to free, so the button just stays up.
	Roblox leaves the mouse free in first person while a visible button has Modal on, so that's how this works.
	Settings save to the player's data (SaveSettings), and their saved ones arrive with it (SendPlayerData).
	Public: MouseUnlock.Start(gui, onMenuChanged), where onMenuChanged(open) says when the settings menu opens or closes
]=]

local UserInputService = game:GetService("UserInputService")

local Core = script.Parent.Parent:WaitForChild("Core")
local Run = script.Parent.Parent:WaitForChild("Run")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Events = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Events")
local SaveSettings = require(Events:WaitForChild("ServerIncoming"):WaitForChild("SaveSettings")):Client()
local SendPlayerData = require(Events:WaitForChild("ClientReceivers"):WaitForChild("SendPlayerData")):Client()
local InputDevice = require(script.Parent:WaitForChild("Foundation"):WaitForChild("InputDevice"))
local Screen = require(script.Parent:WaitForChild("Foundation"):WaitForChild("Screen"))
local PlayerSettings = require(Core:WaitForChild("PlayerSettings"))
local FirstPerson = require(Run:WaitForChild("FirstPerson"))
local Flashlight = require(Run:WaitForChild("Flashlight"))
local MasterVolume = require(Run:WaitForChild("MasterVolume"))

local MouseUnlock = {}

function MouseUnlock.Start(gui: ScreenGui, onMenuChanged: (open: boolean) -> ())
	local button = gui:FindFirstChild("SettingsButton") :: TextButton?
	local root = gui:FindFirstChild("SettingsMenu") :: Frame?
	if not button or not root then
		return
	end

	PlayerSettings.Init({
		SetVolume = MasterVolume.Set,
		SetFov = function(degrees: number)
			FirstPerson.BaseFov = degrees
		end,
		SetCameraShake = function(on: boolean)
			FirstPerson.ShakeScale = if on then 1 else 0
		end,
		SetCrouchHold = FirstPerson.SetCrouchHold,
		Save = function(settings: any)
			SaveSettings:Fire(settings)
		end,
	})

	local touch = Screen.Touch()
	local free = false
	local menuOpen = false
	local menu: any = nil
	local hint = gui:FindFirstChild("MouseHint") :: any
	if hint then
		Screen.Watch(function(edges)
			hint.Position = UDim2.new(0, edges.Left, 1, -edges.Bottom)
		end)
	end

	local function refresh()
		menu.SetButtonShown((free or touch) and not menuOpen)
		;(button :: TextButton).Modal = free
		Flashlight.SetMouseFree(free)
		Flashlight.SetBusy(menuOpen)
		if hint then
			hint.Label.Text = if free then "Lock Mouse" else "Unlock Mouse"
			hint.Visible = InputDevice.Current() == "Keyboard"
		end
	end

	local Panels = script.Parent:WaitForChild("Panels")
	menu = require(Panels:WaitForChild("SettingsMenu")).new(root, button, PlayerSettings, {
		Touch = touch,
		OnOpenChanged = function(open: boolean)
			menuOpen = open
			refresh()
			onMenuChanged(open)
		end,
	})

	-- It starts hidden, with no fade showing on the way.
	button.Visible = touch
	refresh()
	InputDevice.Changed:Connect(refresh)

	-- Their saved settings. The server sends them once ClientStartup says every listener, this one too, is set.
	SendPlayerData:On(function(data: any)
		if type(data) == "table" and data.Settings then
			PlayerSettings.Load(data.Settings)
		end
	end)

	UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
		if processed then
			return
		end
		if menu.IsConfirming() then
			menu.OnInput(input)
		elseif input.KeyCode == Enum.KeyCode.M and not touch then
			free = not free
			if not free then
				menu.Close()
			end
			refresh()
		else
			menu.OnInput(input)
		end
	end)
end

return MouseUnlock
