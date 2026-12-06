--[=[
	UIController
	Job: Puts the UI on screen and connects its parts. It draws a live copy of RunHUD, the design in StarterGui, with only
	the parts it uses that are switched on (GameSettings.UI): the toolbar with the flashlight in it (FlashlightSlot) and
	whatever a puzzle room has given you (RoomItemSlot), the
	objective, the cursor, a phone's sprint and crouch buttons, settings (MouseUnlock), the screen for joining late
	(JoinWait) and being caught (Caught). The live copy is the client's own, so it stays up through respawns, and for
	someone caught, who has no character.
	The toolbar hides behind settings, while you're waiting to join, and once you're caught. So do a phone's stick and
	jump button, which would sit on top of a menu and catch taps meant for it.
	Public: UIController.Start(playerGui)
]=]

local GuiService = game:GetService("GuiService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")

local GameSettings = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("SharedModules"):WaitForChild("GameSettings"))
local Screen = require(script.Parent:WaitForChild("Foundation"):WaitForChild("Screen"))

local Panels = script.Parent:WaitForChild("Panels")

local UIController = {}

-- The parts of RunHUD the game uses, each with the switch in GameSettings.UI that covers it (true: always shown).
-- Anything else in RunHUD is left out.
local PARTS = {
	Cursor = true,
	Objective = true,
	Toolbar = "Toolbar",
	MobileControls = "MobileControls",
	SettingsButton = "Settings",
	SettingsMenu = "Settings",
	MouseHint = "Settings",
	WaitingForPlayers = "WaitingForPlayers",
	DeathPanel = "DeathPanel",
}

function UIController.Start(playerGui: PlayerGui)
	local switches = GameSettings.UI :: any
	local gui = StarterGui:WaitForChild("RunHUD"):Clone()
	for _, child in gui:GetChildren() do
		local switch = PARTS[child.Name]
		if not (switch == true or (switch and switches[switch])) then
			child:Destroy()
		end
	end
	gui.Name = "RunHUDLive"
	gui.Enabled = true
	gui.ResetOnSpawn = false
	gui.Parent = playerGui

	require(Panels:WaitForChild("Cursor")).Start(gui)
	require(Panels:WaitForChild("Objective")).Start(gui)
	if gui:FindFirstChild("MobileControls") then
		require(Panels:WaitForChild("MobileControls")).Start(gui)
	end

	local touch = Screen.Touch()
	local toolbar: any = nil
	if gui:FindFirstChild("Toolbar") then
		local FlashlightSlot = require(script.Parent:WaitForChild("FlashlightSlot"))
		toolbar = require(Panels:WaitForChild("Toolbar")).new(gui.Toolbar, {
			Touch = touch,
			OnPress = FlashlightSlot.OnPress,
		})
		toolbar.SetShown(true)
		FlashlightSlot.Connect(toolbar)
		-- What a puzzle room gives you, like Shell Game's key, goes in the second slot.
		require(script.Parent:WaitForChild("RoomItemSlot")).Connect(toolbar)
	end

	local menuOpen, waiting, caught = false, false, false
	local function showToolbar()
		local shown = not menuOpen and not waiting and not caught
		if toolbar then
			toolbar.SetShown(shown)
		end
		if touch then
			GuiService.TouchControlsEnabled = shown
		end
	end
	require(script.Parent:WaitForChild("MouseUnlock")).Start(gui, function(open: boolean)
		menuOpen = open
		showToolbar()
	end)
	if gui:FindFirstChild("WaitingForPlayers") then
		require(script.Parent:WaitForChild("JoinWait")).Start(gui, function(on: boolean)
			waiting = on
			showToolbar()
		end)
	end
	-- The jump scare and "It got you" when the creature catches you.
	if gui:FindFirstChild("DeathPanel") then
		require(script.Parent:WaitForChild("Caught")).Start(gui, function(on: boolean)
			caught = on
			showToolbar()
		end)
	end
end

return UIController
