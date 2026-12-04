--[=[
	FadeGroup
	Job: Fades a whole block of UI as one thing. Roblox has no opacity for a frame and its children, so this remembers
	how see-through each part is by design, then scales all of them together. A faded block looks exactly like its
	design at full opacity. CanvasGroup can do this too, but it softens text on phones.
	Set this up while the block still looks like its design. A Path2D can't fade, so it just hides near the end.
	Public: FadeGroup.new(root), :Set(alpha), :To(alpha, info, onDone), :Reveal(delay, offset, info), :Stop(),
	:SetHome(position)
]=]

local Motion = require(script.Parent.Motion)

local FadeGroup = {}
FadeGroup.__index = FadeGroup

local PATH_HIDES_BELOW = 0.35

local function remember(entries: { any }, paths: { any }, instance: Instance)
	if instance:IsA("GuiObject") then
		if instance:IsA("CanvasGroup") then
			-- Everything inside it fades with it.
			table.insert(entries, { instance, "GroupTransparency", instance.GroupTransparency })
			return
		end
		if instance.BackgroundTransparency < 1 then
			table.insert(entries, { instance, "BackgroundTransparency", instance.BackgroundTransparency })
		end
		if (instance:IsA("TextLabel") or instance:IsA("TextButton")) and instance.Text ~= "" then
			table.insert(entries, { instance, "TextTransparency", instance.TextTransparency })
		end
		if instance:IsA("ImageLabel") then
			table.insert(entries, { instance, "ImageTransparency", instance.ImageTransparency })
		end
	elseif instance:IsA("UIStroke") then
		table.insert(entries, { instance, "Transparency", instance.Transparency })
	elseif instance:IsA("Path2D") then
		table.insert(paths, instance)
	end
	for _, child in instance:GetChildren() do
		remember(entries, paths, child)
	end
end

function FadeGroup.new(root: GuiObject)
	local entries, paths = {}, {}
	remember(entries, paths, root)
	return setmetatable({
		Root = root,
		Entries = entries,
		Paths = paths,
		Alpha = 1,
		Home = root.Position,
		_token = 0,
		_stop = nil,
	}, FadeGroup)
end

function FadeGroup:Set(alpha: number)
	self.Alpha = alpha
	for _, entry in self.Entries do
		entry[1][entry[2]] = 1 - (1 - entry[3]) * alpha
	end
	for _, path in self.Paths do
		path.Visible = alpha >= PATH_HIDES_BELOW
	end
end

-- Stops any fade under way, including one still waiting to start.
function FadeGroup:Stop()
	self._token += 1
	if self._stop then
		self._stop()
		self._stop = nil
	end
end

-- Fades from wherever it is now.
function FadeGroup:To(alpha: number, info: TweenInfo, onDone: (() -> ())?)
	self:Stop()
	local from = self.Alpha
	self._stop = Motion.Drive(info, function(k: number)
		self:Set(from + (alpha - from) * k)
	end, onDone)
end

-- Hides the block, waits, then brings it in. With an offset, it also slides in from that many pixels away.
-- Leave offset out for anything whose position something else is controlling.
function FadeGroup:Reveal(delaySeconds: number, offset: Vector2?, info: TweenInfo)
	self:Stop()
	self:Set(0)
	local root = self.Root
	if offset then
		root.Position = self.Home + UDim2.fromOffset(offset.X, offset.Y)
	end
	local token = self._token
	task.delay(delaySeconds, function()
		if self._token ~= token then
			return
		end
		self._stop = Motion.Drive(info, function(k: number)
			self:Set(k)
			if offset then
				root.Position = self.Home + UDim2.fromOffset(offset.X * (1 - k), offset.Y * (1 - k))
			end
		end)
	end)
end

-- Moves the block to rest somewhere new, for one whose place is worked out in code, such as to keep it clear of the
-- screen's edges. A reveal already under way ends there.
function FadeGroup:SetHome(position: UDim2)
	self.Home = position
	self.Root.Position = position
end

return FadeGroup
