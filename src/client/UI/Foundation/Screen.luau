--[=[
	Screen
	Job: Knows which parts of the screen Roblox and the device keep for themselves, so our UI stays clear of them:
	Roblox's top bar, a phone's notch and the iPhone's home bar. The ScreenGui has every inset off, so nothing else keeps
	UI out of those places. It also says whether this is a touch screen or a phone, fits menu pages between the top bar
	and the bottom, and gives small buttons a bigger area to tap.
	Edges are the least room to leave at each side of the screen, in pixels. Top is just under the top bar. The others
	clear the notch and the home bar, and are never less than the design's own margins.
	Public: Screen.Touch(), Screen.Phone(), Screen.Bar(), Screen.Edges(), Screen.Watch(onChange) returns stop(),
	Screen.FitPage(page) returns stop(), Screen.Hit(button, opts) returns the tap area, or nil off a touch screen
]=]

local GuiService = game:GetService("GuiService")
local UserInputService = game:GetService("UserInputService")

local Screen = {}

-- The design's margins, from the style guide. Each edge gets at least this much.
local SIDE = 62 -- clears an iPhone's notch
local BOTTOM = 26 -- clears an iPhone's home bar
local BELOW_BAR = 8 -- the gap under Roblox's top bar
-- Roblox's top bar is this tall on a computer. Used until Roblox says how tall it is here.
local BAR = 58
-- The room left past a device's own safe area.
local PAST_SAFE = 4
-- Apple's smallest comfortable tap, in pixels.
local MIN_TAP = 44
-- A touch screen whose short side is under this is a phone. The game is always held sideways.
local PHONE_BELOW = 500

local function viewport(): Vector2
	local camera = workspace.CurrentCamera
	return if camera then camera.ViewportSize else Vector2.new(1920, 1080)
end

-- Very early on, the camera can report a tiny screen. Wait a moment for the real one, so a tablet isn't taken for a phone.
local waitedFrom = os.clock()
while math.min(viewport().X, viewport().Y) < 100 and os.clock() - waitedFrom < 5 do
	task.wait()
end

-- A phone or tablet with no keyboard.
function Screen.Touch(): boolean
	return UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
end

function Screen.Phone(): boolean
	local size = viewport()
	return Screen.Touch() and math.min(size.X, size.Y) < PHONE_BELOW
end

-- How far down Roblox's top bar reaches. It reads 0 until Roblox has set it up.
function Screen.Bar(): number
	local bottom = GuiService.TopbarInset.Max.Y
	return if bottom > 0 then bottom else BAR
end

-- How far in the device's safe area starts from the left, right and bottom: the notch and the home bar. Roblox measures
-- the area from just under its top bar, so it's moved down by the bar to match our full-screen UI.
local function safeInsets(): (number, number, number)
	local size = viewport()
	local ok, area = pcall(function()
		return GuiService:GetInsetArea(Enum.ScreenInsets.DeviceSafeInsets)
	end)
	-- Early on it can come back empty. A real safe area covers most of the screen.
	if not ok or area.Width < size.X / 2 or area.Height < size.Y / 2 then
		return 0, 0, 0
	end
	local offset = GuiService:GetGuiInset()
	local left = area.Min.X + offset.X
	local right = size.X - (area.Max.X + offset.X)
	local bottom = size.Y - (area.Max.Y + offset.Y)
	return math.max(left, 0), math.max(right, 0), math.max(bottom, 0)
end

function Screen.Edges(): { Top: number, Left: number, Right: number, Bottom: number }
	local left, right, bottom = safeInsets()
	-- Both sides match, because turning a phone round moves the notch to the other side.
	local side = math.max(SIDE, left + PAST_SAFE, right + PAST_SAFE)
	return {
		Top = Screen.Bar() + BELOW_BAR,
		Left = side,
		Right = side,
		Bottom = math.max(BOTTOM, bottom + PAST_SAFE),
	}
end

-----------------------------------------------------------------------------------------------
-- Anything that can move the edges: the screen's size, the top bar, and the camera being replaced
-----------------------------------------------------------------------------------------------
local changed = Instance.new("BindableEvent")
local queued = false
local function queue()
	-- Several of these arrive together when a phone turns, so they're handled once.
	if queued then
		return
	end
	queued = true
	task.defer(function()
		queued = false
		changed:Fire()
	end)
end

local cameraWatch: RBXScriptConnection? = nil
local function watchCamera()
	if cameraWatch then
		cameraWatch:Disconnect()
	end
	local camera = workspace.CurrentCamera
	cameraWatch = if camera then camera:GetPropertyChangedSignal("ViewportSize"):Connect(queue) else nil
	queue()
end
workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(watchCamera)
watchCamera()
GuiService:GetPropertyChangedSignal("TopbarInset"):Connect(queue)

-- Calls onChange with the edges now, and again whenever they might have moved.
function Screen.Watch(onChange: (edges: any) -> ()): () -> ()
	onChange(Screen.Edges())
	local connection = changed.Event:Connect(function()
		onChange(Screen.Edges())
	end)
	return function()
		connection:Disconnect()
	end
end

-----------------------------------------------------------------------------------------------
-- Pages and buttons
-----------------------------------------------------------------------------------------------

-- A menu page stays below the top bar and above the bottom edge. A phone has little height to spare, so there the page
-- grows to fill all of it, which makes every row and button on it as big as it can be. Anywhere else it keeps its
-- design size and place, unless that would put it under the bar. The page's parent must fill the screen.
function Screen.FitPage(page: GuiObject): () -> ()
	local designSize, designPosition = page.Size, page.Position
	local minimum = page:FindFirstChildOfClass("UISizeConstraint")
	local designMinimum = if minimum then minimum.MinSize else Vector2.zero
	return Screen.Watch(function(edges)
		local parent = page.Parent
		local view = if parent and parent:IsA("GuiBase2d") then parent.AbsoluteSize else viewport()
		page.Size = designSize
		if minimum then
			minimum.MinSize = designMinimum
		end
		if Screen.Phone() then
			-- Its shape stays the same, so filling the height decides its width too.
			if minimum then
				minimum.MinSize = Vector2.zero
			end
			page.Size = UDim2.new(designSize.X.Scale, designSize.X.Offset, 0, view.Y - edges.Top - edges.Bottom)
		end
		local size = page.AbsoluteSize
		local anchor = page.AnchorPoint
		local left = designPosition.X.Scale * view.X + designPosition.X.Offset - anchor.X * size.X
		local top = designPosition.Y.Scale * view.Y + designPosition.Y.Offset - anchor.Y * size.Y
		left = math.max(left, edges.Left)
		top = math.clamp(top, edges.Top, math.max(edges.Top, view.Y - edges.Bottom - size.Y))
		page.Position = UDim2.fromOffset(math.round(left + anchor.X * size.X), math.round(top + anchor.Y * size.Y))
	end)
end

-- On a touch screen, gives a small button an invisible area to tap that's at least MIN_TAP pixels each way, without
-- changing how it looks. Taps on the area don't reach the button, so connect the area to the same thing.
-- opts: Side ("Left" or "Right" grows it that way only, to keep off a neighbour), Cap (it grows no taller than this,
-- such as its row, so it never takes a tap meant for the next row).
function Screen.Hit(button: GuiObject, opts: { Side: string?, Cap: GuiObject? }?): TextButton?
	if not Screen.Touch() then
		return nil
	end
	local side = opts and opts.Side
	local cap = opts and opts.Cap
	local area = Instance.new("TextButton")
	area.Name = "TapArea"
	area.Text = ""
	area.BackgroundTransparency = 1
	area.AutoButtonColor = false
	area.Selectable = false
	area.ZIndex = 100
	local across = if side == "Left" then 1 elseif side == "Right" then 0 else 0.5
	area.AnchorPoint = Vector2.new(across, 0.5)
	area.Position = UDim2.fromScale(across, 0.5)
	local function fit()
		local size = button.AbsoluteSize
		local height = math.max(size.Y, MIN_TAP)
		if cap then
			height = math.clamp(cap.AbsoluteSize.Y, size.Y, height)
		end
		area.Size = UDim2.new(1, math.max(MIN_TAP - size.X, 0), 0, height)
	end
	fit()
	button:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
	if cap then
		cap:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
	end
	area.Parent = button
	return area
end

return Screen
