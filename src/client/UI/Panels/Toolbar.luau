--[=[
	Toolbar
	Job: Makes the item toolbar work. It stays out of the way: it rests dim after a few seconds and wakes when it's
	used. A selected slot lights up: the underline sweeps out from the middle and a soft glow rises off it. An item's
	name appears above for a moment, then fades. It only draws and takes input. What an item does is up to whoever
	made the toolbar, through OnPress. It sits just above the bottom edge, and on a touch screen it's bigger, so each
	slot is easy to tap. Only slots with something in them show: the toolbar narrows to fit them and stays centred, and
	it widens again when an item comes.
	Public: Toolbar.new(root, opts) returns a toolbar with .SetItem(slot, item), .SetShown(on), .Wake(), .Press(slot),
	.OnInput(input) returns true if it used the key, .Destroy().
	An item is { Name = string, On = boolean, Lit = boolean?, Icon = string? } or nil for an empty slot. On selects the
	slot. Lit shows the flashlight icon's rays, and follows On if it's left out. Icon picks the drawing in slots 2 and 3:
	"Key", or a plain box for anything else.
	opts: Touch (boolean), OnPress(slot, item), Sound(name)
]=]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Packages = ReplicatedStorage:WaitForChild("Packages")
local SharedModules = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("SharedModules")
local Fusion = require(Packages:WaitForChild("Fusion"))
local Theme = require(SharedModules:WaitForChild("UITheme"))

local Foundation = script.Parent.Parent.Foundation
local Motion = require(Foundation.Motion)
local FadeGroup = require(Foundation.FadeGroup)
local Screen = require(Foundation.Screen)

local OnEvent = Fusion.OnEvent
local peek = Fusion.peek

local Toolbar = {}

local SLOT_COUNT = 3
local LINE_WIDTH = 0.86
local LINE_SWEEP_FROM = 0.3
-- On a touch screen the toolbar is never shorter than this, which makes each slot a comfortable tap.
local TOUCH_HEIGHT = 56

local KEYS = {
	[Enum.KeyCode.One] = 1,
	[Enum.KeyCode.Two] = 2,
	[Enum.KeyCode.Three] = 3,
	[Enum.KeyCode.ButtonY] = 1,
}

-- One line of an icon, from points in the icon's own space (0 to 1 each way). Its IconName says which icon it's part
-- of, so a slot can draw any of them.
local function addIconPath(frame: Instance, icon: string, points: { Vector2 }, closed: boolean)
	local path = Instance.new("Path2D")
	path.Thickness = 2
	path.Closed = closed
	path.Color3 = Theme.White
	local controls = {}
	for _, point in points do
		table.insert(controls, Path2DControlPoint.new(UDim2.fromScale(point.X, point.Y)))
	end
	path:SetControlPoints(controls)
	path:SetAttribute("IconName", icon)
	path.Parent = frame
end

-- A plain box, for anything without its own icon yet. Slot 1's flashlight is drawn in the design.
local function addBoxIcon(frame: Instance)
	addIconPath(frame, "Box", {
		Vector2.new(0.22, 0.32),
		Vector2.new(0.78, 0.32),
		Vector2.new(0.78, 0.86),
		Vector2.new(0.22, 0.86),
	}, true)
end

-- A key: a round bow on the left, the shaft, and two teeth hanging down near its end.
local function addKeyIcon(frame: Instance)
	local ring = {}
	for step = 0, 11 do
		local angle = step / 12 * 2 * math.pi
		table.insert(ring, Vector2.new(0.33 + 0.13 * math.cos(angle), 0.58 + 0.13 * math.sin(angle)))
	end
	addIconPath(frame, "Key", ring, true)
	addIconPath(frame, "Key", { Vector2.new(0.46, 0.58), Vector2.new(0.82, 0.58) }, false)
	addIconPath(frame, "Key", { Vector2.new(0.7, 0.58), Vector2.new(0.7, 0.72) }, false)
	addIconPath(frame, "Key", { Vector2.new(0.79, 0.58), Vector2.new(0.79, 0.69) }, false)
end

-- The flashlight's rays are the short strokes at the top of its icon. They only show while it's lit.
local function isRay(path: Path2D): boolean
	local points = path:GetControlPoints()
	return #points == 2 and points[1].Position.Y.Scale < 0.25
end

function Toolbar.new(root: Frame, opts: any)
	local scope = Fusion.scoped(Fusion)
	local toolbar = {}
	local slots = {}

	local function sound(name: string)
		if opts.Sound then
			opts.Sound(name)
		end
	end

	Screen.Watch(function(edges)
		root.Position = UDim2.new(0.5, 0, 1, -edges.Bottom)
	end)
	local shape = root:FindFirstChildOfClass("UIAspectRatioConstraint")
	local minimum = root:FindFirstChildOfClass("UISizeConstraint")
	local minHeight = if minimum then minimum.MinSize.Y else 0
	if opts.Touch then
		minHeight = math.max(minHeight, TOUCH_HEIGHT)
	end

	-- The design's sizes, for all three slots. Widths below are in toolbar heights, so they don't change as it narrows.
	local fullRatio = if shape then shape.AspectRatio else 3.2
	local layout = root.Slots:FindFirstChildOfClass("UIListLayout")
	local slotWidth = root.Slots.Slot1.Size.X.Scale * fullRatio
	local gapWidth = (if layout then layout.Padding.Scale else 0) * fullRatio
	local fullSize = root.Size
	local shadeSize = root.Shade.Size
	local tagSize = root.ItemName.Size

	-----------------------------------------------------------------------------------------------
	-- Parts: only slot 1 has a glow and an icon in the design, so the others get copies
	-----------------------------------------------------------------------------------------------
	local slotFrames = root.Slots
	local first = slotFrames.Slot1
	local cornerChip = { Anchor = first.Chip.AnchorPoint, Position = first.Chip.Position, Size = first.Chip.Size }
	local middleChip = {
		Anchor = slotFrames.Slot2.Chip.AnchorPoint,
		Position = slotFrames.Slot2.Chip.Position,
		Size = slotFrames.Slot2.Chip.Size,
	}
	for i = 2, SLOT_COUNT do
		local frame = slotFrames[`Slot{i}`]
		first.Glow:Clone().Parent = frame
		local icon = first.Icon:Clone()
		icon:ClearAllChildren()
		addBoxIcon(icon)
		addKeyIcon(icon)
		icon.Parent = frame
	end

	-----------------------------------------------------------------------------------------------
	-- Overall opacity: hidden, resting or awake
	-----------------------------------------------------------------------------------------------
	local shown = scope:Value(false)
	local awake = scope:Value(true)
	local opacity = scope:Tween(
		scope:Computed(function(use)
			if not use(shown) then
				return 0
			end
			return if use(awake) then 1 else Motion.RestOpacity
		end),
		Motion.Settle
	)
	scope:Hydrate(root)({
		Visible = scope:Computed(function(use)
			return use(opacity) > 0.01
		end),
	})
	scope:Hydrate(root.Shade)({
		GroupTransparency = scope:Computed(function(use)
			return 1 - use(opacity)
		end),
	})

	-----------------------------------------------------------------------------------------------
	-- The name above the toolbar
	-----------------------------------------------------------------------------------------------
	local tag = root.ItemName
	local tagGroup = FadeGroup.new(tag)
	local tagRule = tag.Rule
	-- Centred, so it can draw outwards from the middle. It looks the same at rest.
	tagRule.AnchorPoint = Vector2.new(0.5, 1)
	tagRule.Position = UDim2.fromScale(0.5, 1)
	tagGroup:Set(0)
	local tagToken = 0

	local function showTag(text: string)
		tagToken += 1
		local token = tagToken
		tag.Label.Text = text
		tagGroup:Reveal(0, Vector2.new(0, 4), Motion.Glide)
		tagRule.Size = UDim2.new(0.2, 0, 0, 1)
		Motion.Play(tagRule, Motion.Settle, { Size = UDim2.new(1, 0, 0, 1) })
		task.delay(Motion.TagSeconds, function()
			if tagToken == token then
				tagGroup:To(0, Motion.Settle)
			end
		end)
	end

	-----------------------------------------------------------------------------------------------
	-- Each slot
	-----------------------------------------------------------------------------------------------
	for i = 1, SLOT_COUNT do
		local frame = slotFrames[`Slot{i}`]
		local item = scope:Value(nil :: any)
		local hasItem = scope:Computed(function(use)
			return use(item) ~= nil
		end)
		local isOn = scope:Computed(function(use)
			local current = use(item)
			return current ~= nil and current.On == true
		end)
		local isLit = scope:Computed(function(use)
			local current = use(item)
			if current == nil then
				return false
			end
			return if current.Lit ~= nil then current.Lit else current.On == true
		end)
		slots[i] = { Item = item, Frame = frame }

		local glow = scope:Tween(
			scope:Computed(function(use)
				return if use(isOn) then 1 else 0
			end),
			Motion.Settle
		)
		scope:Hydrate(frame.Glow)({
			GroupTransparency = scope:Computed(function(use)
				return 1 - use(glow) * use(opacity)
			end),
		})

		-- A Path2D can't fade, so while the toolbar rests its icon dims to a darker color instead.
		local iconColor = scope:Tween(
			scope:Computed(function(use)
				if not use(isOn) then
					return Theme.Silver
				end
				return if use(awake) then Theme.White else Theme.Silver
			end),
			Motion.Settle
		)
		for _, path in frame.Icon:GetChildren() do
			if path:IsA("Path2D") then
				local ray = isRay(path)
				local iconName = path:GetAttribute("IconName")
				scope:Hydrate(path)({
					Color3 = iconColor,
					Visible = scope:Computed(function(use)
						if not use(hasItem) or use(opacity) < 0.05 then
							return false
						end
						-- Slots 2 and 3 hold every icon; only the item's own shows.
						if iconName and iconName ~= (use(item).Icon or "Box") then
							return false
						end
						return if ray then use(isLit) else true
					end),
				})
			end
		end

		-- The key number sits in the slot's middle while it's empty, and moves up to the corner when it's filled.
		local chip = frame.Chip
		local chipPlace = function(field: string)
			return scope:Tween(
				scope:Computed(function(use)
					return (if use(hasItem) then cornerChip else middleChip)[field]
				end),
				Motion.Glide
			)
		end
		local chipFill = scope:Tween(
			scope:Computed(function(use)
				return if use(isOn) then 1 else 0
			end),
			Motion.Quick
		)
		scope:Hydrate(chip)({
			AnchorPoint = chipPlace("Anchor"),
			Position = chipPlace("Position"),
			Size = chipPlace("Size"),
			BackgroundColor3 = Theme.Chip,
			BackgroundTransparency = scope:Computed(function(use)
				return 1 - use(chipFill) * use(opacity)
			end),
			-- Nobody on a touch screen has number keys, but an empty slot still needs something to show.
			Visible = scope:Computed(function(use)
				return not (opts.Touch and use(hasItem))
			end),
		})
		scope:Hydrate(chip.Key)({
			TextColor3 = scope:Tween(
				scope:Computed(function(use)
					return if use(isOn) then Theme.Ink else Theme.Silver
				end),
				Motion.Quick
			),
			TextTransparency = scope:Computed(function(use)
				return 1 - use(opacity)
			end),
		})

		local line = frame.Line
		local sweepStop: (() -> ())? = nil
		local function setLineWidth(width: number)
			line.Size = UDim2.new(width, 0, 0, if peek(isOn) then 2 else 1)
		end
		scope:Hydrate(line)({
			BackgroundColor3 = scope:Tween(
				scope:Computed(function(use)
					return if use(isOn) then Theme.White else Theme.Steel
				end),
				Motion.Quick
			),
			BackgroundTransparency = scope:Computed(function(use)
				return 1 - use(opacity)
			end),
		})
		setLineWidth(LINE_WIDTH)
		scope:Observer(isOn):onChange(function()
			if sweepStop then
				sweepStop()
				sweepStop = nil
			end
			if peek(isOn) then
				sweepStop = Motion.Drive(Motion.Glide, function(k: number)
					setLineWidth(LINE_SWEEP_FROM + (LINE_WIDTH - LINE_SWEEP_FROM) * k)
				end)
			else
				setLineWidth(LINE_WIDTH)
			end
		end)

		scope:Hydrate(frame)({
			[OnEvent("Activated")] = function()
				toolbar.Press(i)
			end,
			[OnEvent("MouseEnter")] = function()
				toolbar.Wake()
			end,
		})
	end

	-----------------------------------------------------------------------------------------------
	-- Width: only as wide as the slots that are showing. The shade and the name above keep their size.
	-----------------------------------------------------------------------------------------------
	local ratio = scope:Tween(
		scope:Computed(function(use)
			local count = 0
			for _, state in slots do
				if use(state.Item) ~= nil then
					count += 1
				end
			end
			count = math.max(count, 1)
			return count * slotWidth + (count - 1) * gapWidth
		end),
		Motion.Glide
	)
	local function share(use: any, scale: number): number
		return scale * fullRatio / use(ratio)
	end
	if shape then
		scope:Hydrate(shape)({ AspectRatio = ratio })
	end
	if minimum then
		scope:Hydrate(minimum)({
			MinSize = scope:Computed(function(use)
				return Vector2.new(math.ceil(minHeight * use(ratio)), minHeight)
			end),
		})
	end
	scope:Hydrate(root)({
		Size = scope:Computed(function(use)
			return UDim2.new(fullSize.X.Scale * use(ratio) / fullRatio, fullSize.X.Offset, fullSize.Y.Scale, fullSize.Y.Offset)
		end),
	})
	scope:Hydrate(root.Shade)({
		Size = scope:Computed(function(use)
			return UDim2.new(share(use, shadeSize.X.Scale), shadeSize.X.Offset, shadeSize.Y.Scale, shadeSize.Y.Offset)
		end),
	})
	scope:Hydrate(root.ItemName)({
		Size = scope:Computed(function(use)
			return UDim2.new(share(use, tagSize.X.Scale), tagSize.X.Offset, tagSize.Y.Scale, tagSize.Y.Offset)
		end),
	})
	if layout then
		scope:Hydrate(layout)({
			Padding = scope:Computed(function(use)
				return UDim.new(gapWidth / use(ratio), 0)
			end),
		})
	end
	for _, state in slots do
		local height = state.Frame.Size.Y
		scope:Hydrate(state.Frame)({
			Visible = scope:Computed(function(use)
				return use(state.Item) ~= nil
			end),
			Size = scope:Computed(function(use)
				return UDim2.new(slotWidth / use(ratio), 0, height.Scale, height.Offset)
			end),
		})
	end

	-----------------------------------------------------------------------------------------------
	-- Public
	-----------------------------------------------------------------------------------------------
	local restToken = 0

	function toolbar.Wake()
		awake:set(true)
		restToken += 1
		local token = restToken
		task.delay(Motion.RestAfter, function()
			if restToken == token then
				awake:set(false)
			end
		end)
	end

	function toolbar.SetShown(on: boolean)
		if peek(shown) == on then
			return
		end
		shown:set(on)
		if on then
			toolbar.Wake()
		else
			tagToken += 1
			tagGroup:Stop()
			tagGroup:Set(0)
		end
	end

	-- Shows its name when an item arrives or is selected. Quiet when it's put away or simply emptied.
	function toolbar.SetItem(slot: number, newItem: any)
		local state = slots[slot]
		if not state then
			return
		end
		local old = peek(state.Item)
		state.Item:set(newItem)
		if not newItem or not peek(shown) then
			return
		end
		if not old or old.On ~= newItem.On or old.Lit ~= newItem.Lit or old.Name ~= newItem.Name then
			toolbar.Wake()
		end
		if newItem.On and (not old or not old.On or old.Name ~= newItem.Name) then
			showTag(newItem.Name)
		end
	end

	function toolbar.Press(slot: number)
		local state = slots[slot]
		if not state or not peek(shown) then
			return
		end
		toolbar.Wake()
		local current = peek(state.Item)
		if not current then
			return
		end
		sound("UIMove")
		if opts.OnPress then
			opts.OnPress(slot, current)
		end
	end

	function toolbar.OnInput(input: any): boolean
		local slot = KEYS[input.KeyCode]
		if slot then
			toolbar.Press(slot)
			return true
		end
		return false
	end

	function toolbar.Destroy()
		tagToken += 1
		restToken += 1
		tagGroup:Stop()
		scope:doCleanup()
	end

	return toolbar
end

return Toolbar
