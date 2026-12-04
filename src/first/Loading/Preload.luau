--[=[
	Preload
	Job: Loads pictures and sounds before the game needs them, most important first, and can never get stuck.
	- Everything goes in at a level: Core (the loading screen waits for these), Soon, then Later. Workers always take
	  the most important thing left, so Core is never stuck behind something nobody's looking at.
	- Each picture or sound is loaded once, however many places use it. Anything already loaded, and Roblox's own
	  files that ship with the app (rbxasset://), are skipped.
	- Each is loaded through a small unparented ImageLabel or Sound holding it. Roblox reports a bare id string as
	  failed for pictures (measured in Studio, 2026-11-15), so ids are never passed on their own.
	- Each one gets its own short wait (AssetTimeout). A slow one only stops being waited for: Roblox keeps fetching it,
	  and the rest carry on. One that fails outright gets one more try, at the back of the queue.
	- Fewer workers can be set at any time, so once the screen lifts it keeps going quietly without competing with play.
	Public: Preload.new(options) returns a loader. options: AssetTimeout (seconds)
	loader:Add(level, source, kind?): level is "Core", "Soon" or "Later". source is an Instance (it and everything
	inside it), a content id string, or a table of those, nested any way. kind says what bare ids are: "Image" (the
	default) or "Sound". Ids found in instances know their own kind.
	loader:Start(workers), loader:SetWorkers(workers), loader:Progress(level) returns (finished, total),
	loader:Finished(level) is true once that level and every level above it is done, loader:Report() is a summary
]=]

local ContentProvider = game:GetService("ContentProvider")

local Preload = {}

local LEVELS = { "Core", "Soon", "Later" }
local RANK = { Core = 1, Soon = 2, Later = 3 }

-- How deep to look into nested tables, like ControlIcons' devices, then keys.
local MAX_TABLE_DEPTH = 4

type Item = {
	Id: string,
	Kind: string, -- "Image" or "Sound"
	Level: string,
	State: string, -- "Waiting", "Loading" or "Done"
	Result: string?, -- "Success", "Failure", "TimedOut" or "Skipped"
	Retried: boolean,
}

-- Only pictures and sounds from Roblox's servers need loading. rbxasset:// files ship with the app.
local function worthLoading(id: string): boolean
	if id == "" or string.sub(id, 1, 11) == "rbxasset://" then
		return false
	end
	local ok, status = pcall(ContentProvider.GetAssetFetchStatus, ContentProvider, id)
	return not (ok and status == Enum.AssetFetchStatus.Success)
end

type Found = { Id: string, Kind: string }

-- Every content id an instance shows or plays, including ids kept in attributes, like a button's pressed picture.
local function idsOf(instance: Instance, into: { Found })
	local function add(id: string, kind: string)
		table.insert(into, { Id = id, Kind = kind })
	end
	if instance:IsA("ImageLabel") then
		add(instance.Image, "Image")
	elseif instance:IsA("ImageButton") then
		add(instance.Image, "Image")
		add(instance.HoverImage, "Image")
		add(instance.PressedImage, "Image")
	elseif instance:IsA("Decal") then -- Texture is a kind of Decal.
		add(instance.Texture, "Image")
	elseif instance:IsA("Sound") then
		add(instance.SoundId, "Sound")
	end
	for _, value in instance:GetAttributes() do
		if type(value) == "string" and string.sub(value, 1, 13) == "rbxassetid://" then
			add(value, "Image")
		end
	end
end

local function gather(source: any, kind: string, into: { Found }, depth: number)
	if typeof(source) == "Instance" then
		idsOf(source, into)
		for _, descendant in source:GetDescendants() do
			idsOf(descendant, into)
		end
	elseif type(source) == "string" then
		table.insert(into, { Id = source, Kind = kind })
	elseif type(source) == "table" and depth < MAX_TABLE_DEPTH then
		for _, value in source do
			gather(value, kind, into, depth + 1)
		end
	end
end

-- Something Roblox will preload properly: a bare id string reports failure for a picture.
local function holderFor(item: Item): Instance
	if item.Kind == "Sound" then
		local sound = Instance.new("Sound")
		sound.SoundId = item.Id
		return sound
	end
	local image = Instance.new("ImageLabel")
	image.Image = item.Id
	return image
end

-- Loads one item, waiting at most timeout seconds. Returns what happened.
local function loadOne(item: Item, timeout: number): string
	local thread = coroutine.running()
	local result: string? = nil
	local waiting = false
	local function answer(what: string)
		if result then
			return
		end
		result = what
		if waiting then
			task.spawn(thread, what)
		end
	end
	task.spawn(function()
		local status: Enum.AssetFetchStatus? = nil
		local holder = holderFor(item)
		local ok = pcall(ContentProvider.PreloadAsync, ContentProvider, { holder }, function(_, fetched)
			status = fetched
		end)
		holder:Destroy()
		if not ok or status == Enum.AssetFetchStatus.Failure then
			answer("Failure")
		elseif status == Enum.AssetFetchStatus.TimedOut then
			answer("TimedOut")
		else
			answer("Success")
		end
	end)
	-- Something already loaded can answer straight away, before there's anything to wake.
	if result then
		return result
	end
	task.delay(timeout, answer, "TimedOut")
	waiting = true
	return coroutine.yield()
end

function Preload.new(options: { AssetTimeout: number })
	local loader = {}
	local items: { [string]: Item } = {}
	local queues: { [string]: { Item } } = { Core = {}, Soon = {}, Later = {}, Retry = {} }
	local heads = { Core = 1, Soon = 1, Later = 1, Retry = 1 }
	local counts = {}
	for _, level in LEVELS do
		counts[level] = { Total = 0, Finished = 0, Failed = 0, TimedOut = 0 }
	end
	local wanted = 0 -- How many workers there should be.
	local running = 0 -- How many there are.
	local startedAt: number? = nil
	local finishedAt: { [string]: number } = {}

	local function noteFinished(level: string)
		if startedAt and not finishedAt[level] and counts[level].Finished >= counts[level].Total then
			finishedAt[level] = os.clock()
		end
	end

	-- The most important thing still waiting, or nil.
	local function take(): Item?
		for _, level in { "Core", "Soon", "Later", "Retry" } do
			local queue = queues[level]
			while heads[level] <= #queue do
				local item = queue[heads[level]]
				heads[level] += 1
				-- An item moved up a level is still in its old queue too. Only take it from the one it's in now.
				if item.State == "Waiting" and (item.Level == level or level == "Retry") then
					return item
				end
			end
		end
		return nil
	end

	local function work()
		while running <= wanted do
			local item = take()
			if not item then
				break
			end
			item.State = "Loading"
			local result = loadOne(item, options.AssetTimeout)
			item.State = "Done"
			if item.Result == nil then
				-- First try: it counts towards its level, whatever happened.
				item.Result = result
				local count = counts[item.Level]
				count.Finished += 1
				if result == "Failure" then
					count.Failed += 1
				elseif result == "TimedOut" then
					count.TimedOut += 1
				end
				noteFinished(item.Level)
				if result == "Failure" and not item.Retried then
					item.Retried = true
					item.State = "Waiting"
					table.insert(queues.Retry, item)
				end
			end
		end
		running -= 1
	end

	local function spawnWorkers()
		while running < wanted and startedAt do
			local before = running
			running += 1
			task.spawn(work)
			-- A worker that found nothing to load has already finished. Starting another would only do the same, forever,
			-- until Roblox stops the script for running too long, with the loading screen still up.
			if running <= before then
				break
			end
		end
	end

	function loader:Add(level: string, source: any, kind: string?)
		assert(RANK[level], "level must be Core, Soon or Later")
		local found = {}
		gather(source, kind or "Image", found, 0)
		for _, entry in found do
			local id = entry.Id
			local item = items[id]
			if item then
				-- Already queued. Something more important needs it, so move it up if it hasn't started.
				if RANK[level] < RANK[item.Level] and item.State == "Waiting" then
					counts[item.Level].Total -= 1
					item.Level = level
					counts[level].Total += 1
					table.insert(queues[level], item)
				end
			elseif worthLoading(id) then
				item = { Id = id, Kind = entry.Kind, Level = level, State = "Waiting", Result = nil, Retried = false }
				items[id] = item
				counts[level].Total += 1
				table.insert(queues[level], item)
			end
		end
		for _, name in LEVELS do
			noteFinished(name)
		end
		spawnWorkers()
	end

	function loader:Start(workers: number)
		startedAt = os.clock()
		for _, level in LEVELS do
			noteFinished(level)
		end
		loader:SetWorkers(workers)
	end

	function loader:SetWorkers(workers: number)
		wanted = math.max(1, workers)
		spawnWorkers()
	end

	function loader:Progress(level: string): (number, number)
		local count = counts[level]
		return count.Finished, count.Total
	end

	function loader:Finished(level: string): boolean
		for _, name in LEVELS do
			if counts[name].Finished < counts[name].Total then
				return false
			end
			if name == level then
				return true
			end
		end
		return true
	end

	function loader:Report(): string
		local parts = {}
		for _, level in LEVELS do
			local count = counts[level]
			local took = if finishedAt[level] and startedAt then string.format(" in %.2f s", finishedAt[level] - startedAt) else ""
			local trouble = ""
			if count.Failed > 0 or count.TimedOut > 0 then
				trouble = string.format(" (%d failed, %d timed out)", count.Failed, count.TimedOut)
			end
			table.insert(parts, string.format("%s %d/%d%s%s", level, count.Finished, count.Total, took, trouble))
		end
		return table.concat(parts, " · ")
	end

	return loader
end

return Preload
