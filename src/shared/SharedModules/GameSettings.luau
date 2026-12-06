--!strict
--[=[
	GameSettings
	Job: Every tuning number for the game, in one place. Change a number here and the game follows.
	Public: the table below
]=]

local GameSettings = {}

-- The endless corridor. Its models are in ServerStorage.Corridor, and it starts from Workspace.StartRoom.Logic.
GameSettings.EndlessCorridor = {
	-- A section is a door and the pieces after it, up to the next door. One piece is about 17 studs long.
	MinPieces = 3,
	MaxPieces = 15,
	RoomsAhead = 3, -- Sections built ahead of whoever's furthest along.
	RoomsBehind = 7, -- Sections kept behind whoever's furthest back. Keep this bigger than RoomsAhead.
	CheckEvery = 0.1, -- How often the server looks at where everyone is, in seconds.
	-- Pieces with the Lamp attribute (the red lamps) are spread out: at least LampMinGap pieces without one between
	-- them, so they never bunch up, and at most LampMaxGap, so one always comes along.
	LampMinGap = 3,
	LampMaxGap = 5,
	-- A one-lamp piece (LampSide attribute) on the same side as the last one counts this much of its Weight, so the
	-- side usually switches but sometimes doesn't. Never more than LampSameSideMax on one side in a row.
	LampSameSide = 0.25,
	LampSameSideMax = 2,
	-- Runs of pieces are turned round 180 degrees, so their pipes are on the other wall. Each way round lasts at
	-- least FlipMinRun pieces in a row. After that, each new piece has a FlipChance of ending the run. FlipEndChance
	-- of the turns are bookended by the piece with the FlipEnd attribute (Corridor3): it ends the run and starts the
	-- next, so its end frames hide the change. The rest just turn, and the pipes stop at the join.
	FlipMinRun = 3,
	FlipChance = 0.2,
	FlipEndChance = 0.5,
	-- Each ceiling light in a piece has a Chance of being broken: its strip and panels go dark. The piece's light
	-- (the PointLight in its PieceLight part) dims by the share broken, and goes off if they all are.
	BrokenLights = {
		Chance = 0.35,
		Name = "ceiling l", -- The builder's name for a ceiling light model.
		PieceLight = "InvisibleLight", -- The part holding the light that lights the piece.
		GlassColor = Color3.fromRGB(94, 96, 101), -- The broken strip (in c light), no longer Neon.
		PanelColor = Color3.fromRGB(25, 25, 28), -- Tints the broken light's panels dark.
	},
	-- Some whole stretches of corridor are pitch dark: every light in them is out (ServerModules/Blackout), and only
	-- a flashlight shows the way. The first stretch never is, so a new player starts in the light.
	Blackout = {
		Chance = 0.25, -- The share of stretches that are dark. 0 turns it off.
		From = 2, -- The first stretch that can be dark. The one after the start room is 1.
		Unlit = 0.75, -- How much darker an unlit lamp bulb or glowing strip is than its own colour. 1 is black.
	},

	DoorTag = "CorridorDoor", -- How clients recognise a door.
	DoorOffset = Vector3.new(0.15, -0.278, 0.13), -- Where a door sits from the middle of a seam, from the builder's layout.
	DoorPromptDistance = 8, -- How close you need to be to press E on the first door.
	-- Where that prompt shows, from the middle of the seam: just below eye height, in front of the start room's garage door.
	DoorPromptSpot = Vector3.new(0, -4.2, 2.2),
	DoorOpenDistance = 26, -- Every other door opens when someone's this many studs away.
	DoorShutDistance = 8, -- And shuts for good when everyone's this many studs past it.
	-- A puzzle room's entrance shuts sooner: once everyone's this far in, just past the door's frame (its moving panel
	-- is 0.6 studs in, the frame 1.8). Any further and someone who stops just inside holds it open, and after DoorWait
	-- the creature comes in: at 4.5, stopping 2.5 studs in did exactly that.
	RoomShutDistance = 1.8,
	RoomArriveDistance = 1.5, -- Someone this far in has got into the room: its puzzle starts (room:OnArrive).
	DoorRise = 12.5, -- How far the moving part goes up, in studs.
	DoorOpenTime = 0.9, -- In seconds.
	DoorSlamTime = 0.2, -- In seconds.
	-- The lamps over a room's doors: red while shut, green while open. On the room side of an exit they fill up green
	-- as the room is solved instead.
	DoorLamps = {
		Go = Color3.fromRGB(80, 255, 120),
		Stop = Color3.fromRGB(255, 50, 40),
		Off = BrickColor.new("Dark grey metallic").Color, -- The builder's unlit lamp.
	},

	-- What the objective panel says. A second line goes after a \n. Keep them short: the player's under pressure.
	StartObjective = "Open the door",
	CorridorObjective = "Keep moving",

	-- After the first door shuts, anyone who respawns appears past the last shut door. Someone who joins once the team
	-- has set off waits on a screen until everyone's past the next door and it shuts, then appears past it.
	RespawnPast = 6, -- This many studs past it.
	RespawnHeight = -4.1, -- This far from the middle of the seam, which is just above the floor.

	Flicker = {
		Tag = "CorridorLight", -- How clients recognise a light.
		GapMin = 20, -- Seconds between one light's flickers.
		GapMax = 90,
		SeeDistance = 120, -- A light further than this from the camera skips its flicker, in studs.
		BlinksMin = 2, -- How many blinks in one flicker.
		BlinksMax = 6,
		DimLevel = 0.3, -- The brightest a blink can be, as a share of normal. 0 is fully off.
		OffMin = 0.03, -- How long a blink stays dim, in seconds.
		OffMax = 0.14,
		OnMin = 0.02, -- How long it comes back between blinks, in seconds.
		OnMax = 0.16,
		FlashChance = 0.3, -- The share of flickers that end on a bright flash.
		FlashLevel = 1.9, -- How bright the flash is, as a share of normal.
		FlashTime = 0.07, -- How long it lasts, in seconds.
		-- When a piece's light flickers, the share of times the pieces either side join in. Each one copies the
		-- flicker exactly NeighbourSyncChance of the time, or else runs its own, up to NeighbourDelayMax seconds later.
		NeighbourChance = 0.5,
		NeighbourSyncChance = 0.5,
		NeighbourDelayMax = 0.4,
		NeighbourDistance = 25, -- In studs. Pieces' lights are about 19.5 apart.
	},
}

-- The builder's puzzle rooms, between stretches of corridor. Their models are in ServerStorage.Rooms, and each one's
-- script is the module named by its Room attribute, in ServerModules/PuzzleRooms.
GameSettings.PuzzleRooms = {
	-- The share of corridor stretches that end in a room instead of a plain door. 1 is every one, as in the plan:
	-- corridor, room, corridor, room. Rooms come from a bag, so every room shows up before any comes again.
	Chance = 1,
	-- A new bag never starts with any of this many rooms that came last, so a room never comes back soon after itself.
	RecentRooms = 2,
	-- Some rooms are pitch dark: every light in the room's Art is out. The puzzle's own lights (in its Logic) and the
	-- doors' lamps still work, so the room can be solved by them and a flashlight.
	Blackout = {
		Chance = 0.3, -- The share of rooms that are dark. 0 turns it off.
		From = 2, -- The first room that can be dark, so the first room always teaches its puzzle in the light.
	},
	PromptDistance = 7, -- How close you need to be to use a lever or button, in studs.
	-- A press reaches the server about half a ping after the player saw what they reacted to, so timed rooms look that
	-- far back. Never further than this, in seconds, so a laggy player can't reach back too far.
	MaxLag = 0.25,

	-- Spring Levers: pull all six down at once. Each one springs back up after HoldTime. The lamps over the exit count
	-- the levers that are down.
	SpringLevers = {
		Objective = "Pull every lever down",
		BreakIn = 40, -- Seconds the creature bangs on the entrance before it's through.
		-- Each lever stays down for its own time, so the order you pull them in matters. Every time the room comes up it
		-- picks a route round the walls (a random lever to start at, a random way round) and gives each lever the time
		-- that route needs, plus HoldMargin. So the lever to start at stays down longest, and the last one springs
		-- back quickest.
		HoldMargin = NumberRange.new(2, 4.5), -- Seconds to spare on each lever, on top of what the route needs.
		MinHold = 4, -- No lever springs back quicker than this, in seconds.
		RouteSlack = 1.4, -- The route is timed this much slower than a perfect run, so a player has room for mistakes.
		UseTime = 0.35, -- Seconds a player takes to use a lever's prompt, for that timing.
		-- One or two levers are heavy: you hold the key for HeavyHold seconds to pull them.
		HeavyCount = NumberRange.new(1, 2),
		HeavyHold = 1,
		WarnTime = 2.5, -- Its sign blinks for this long before it springs back.
		PullAngle = 170, -- How far the handle swings down, in degrees.
		PullTime = 0.22, -- Seconds to swing down.
		SpringTime = 0.3, -- Seconds to snap back up.
		SignUp = Color3.fromRGB(145, 136, 121), -- The sign over a lever that's up: the builder's colour.
		SignDown = Color3.fromRGB(110, 230, 120), -- And one that's down.
	},

	-- Stop the Light: a light races round a ring of 12 lamps. Press the button as it reaches the green one.
	StopTheLight = {
		Objective = "Stop the light on the green lamp",
		BreakIn = 35,
		HitsNeeded = 3, -- Hits in a row to open the door. A miss sets it back to 0.
		StartStep = NumberRange.new(0.16, 0.2), -- Seconds the light spends on each lamp at first, picked per room.
		ReverseChance = 0.5, -- The share of rooms where the light runs anticlockwise.
		-- After each hit the green lamp moves to a new place at least this many lamps away, so it's never the same rhythm.
		MoveTargetBy = 3,
		SpeedUp = 0.8, -- Each hit multiplies that by this, so it gets faster.
		PauseTime = 1.1, -- Seconds the light stays stopped after a press, showing hit or miss.
		Grace = 0.04, -- A press this many seconds either side of the green lamp still counts.
		PressDepth = 0.3, -- How far the button goes in, in studs.
		PressTime = 0.07, -- Seconds to go in. It comes back out in twice that.
		LampOff = Color3.fromRGB(45, 18, 18),
		LampTarget = Color3.fromRGB(70, 200, 90), -- The green lamp to stop on.
		LampLit = Color3.fromRGB(255, 236, 210), -- The racing light.
		LampHit = Color3.fromRGB(110, 255, 130),
		LampMiss = Color3.fromRGB(255, 60, 50),
		HitOff = Color3.fromRGB(32, 27, 20), -- The three hit lamps on the button stand. Neon, so off has to be near black.
		HitOn = Color3.fromRGB(255, 190, 90),
	},

	-- Conveyor Grab: boxes ride a belt from a dropper to a hole. Grab a glowing one, carry it to the chute, drop it in.
	ConveyorGrab = {
		Objective = "Drop glowing boxes in the chute",
		BreakIn = 45,
		BoxesNeeded = 5,
		SpawnGap = NumberRange.new(0.9, 1.5), -- Seconds between boxes leaving the dropper, different every time.
		GlowChance = 0.25, -- The share of boxes that glow.
		MaxPlainRun = 4, -- Never more plain boxes than this in a row, so a glowing one is always on its way.
		Speed = NumberRange.new(5.5, 7), -- Studs a second along the belt, picked each time the room comes up.
		DropTime = 0.35, -- Seconds a box takes to fall from the dropper onto the belt.
		DropInside = 1, -- A new box starts this far up inside the dropper, in studs, so it drops out of the dark.
		TurnRange = 12, -- Each box sits up to this many degrees either way off straight, so the belt looks loaded by hand.
		GrabDistance = 8, -- How close you need to be to grab a box, in studs.
		DropDistance = 9, -- And to drop one in the chute, which is up on the wall.
		ReachSlack = 4, -- The server allows this much more, in studs, for lag between where you saw the box and where it is.
		CarryOffset = Vector3.new(0, -1, -2.6), -- Where a carried box sits from your root part: low, in front of you.
		CounterText = Color3.fromRGB(110, 235, 240), -- The count over the exit, matching the glowing boxes.
	},

	-- Crumble Path: a grid of tiles over a pit. The safe path lights up now and then; any other tile drops away.
	CrumblePath = {
		Objective = "Cross on the tiles that light up",
		-- Less time than the other rooms (owner, 2026-12-04: "less time overall"). Was 45.
		BreakIn = 30,
		-- Seconds after someone gets into the room (RoomArriveDistance past the door) before the path first lights up.
		FirstShow = 0.6,
		ShowEvery = 4, -- Seconds from one showing to the next. Was 5.5; shorter, since there's less time overall.
		ShowFor = 0.5, -- Seconds the path stays lit each time: a blink, so you have to remember it. Was 0.9.
		-- The path is a random walk from the entrance row to the exit row. Each step goes on, or one tile sideways, and
		-- after a sideways step it goes on at least two rows. So no row has three path tiles side by side, and it never
		-- staircases into what looks like a diagonal. The first and last rows never go sideways: one tile each. Paths
		-- outside PathLength are drawn again.
		PathLength = NumberRange.new(7, 7), -- Tiles in the path. 5 rows, so 2 sideways steps: on rows 2 and 4.
		-- The chance a step goes sideways, when it may. Always, or it reads as a straight line (owner, 2026-12-04).
		SideChance = 1,
		-- Seconds a wrong tile shakes before it drops: too short to jump back off. Your own screen starts it the moment
		-- you land (client/Run/RoomEffects/CrumblePath), without waiting for the server.
		CrumbleDelay = 0.06,
		-- Walking speed in this room, with no sprinting. Tiles are 9.5 studs across with 4.55-stud gaps. A running jump
		-- at 12 carries you 4.25 studs (measured); with your feet over both edges the next tile needs about 3.5 and a
		-- diagonal (6.4 between corners) about 5. So at 13 you clear the next tile with room to spare and never a
		-- diagonal or a whole tile (18.5). Sprinting (32) cleared anything.
		Pace = 13,
		ReturnTime = 4, -- Seconds before a dropped tile comes back up.
		StandMin = 1.2, -- You're standing on a tile when your root part is this far above its top, in studs...
		StandMax = 4.6, -- ...and no further, so jumping over a tile doesn't count.
		EdgeSlack = 0.4, -- And within this much of its edge, in studs.
		BackCooldown = 1, -- Seconds after being put back at the start before the pit can do it again.
		-- As the builder set it up: a path tile's NeonPiece2 strip turns neon bright cyan, and its own light comes on.
		PathColor = Color3.fromRGB(0, 255, 255),
		ShakeSize = 0.12, -- How far a crumbling tile shakes, in studs.
		FallGravity = 70, -- How fast a dropped tile speeds up, in studs a second, every second.
		FallDepth = 45, -- How far it drops, in studs.
		RiseFrom = 14, -- A returning tile rises from this far down, in studs...
		RiseTime = 0.6, -- ...over this many seconds.
		-- Every tile heaves up and down on its own from the moment the entrance opens (owner, 2026-12-04: "pure chaos, to
		-- make it hard"). Each move goes to a random height in MotionRange, smooth or sharp, sometimes with a pause.
		-- Studs above where the builder put the tile. A jump rises 3.6 studs, and at this pace one only reaches the next
		-- tile if it's no more than about 2.5 above yours. So, often, the next tile is out of reach and you have to wait
		-- for it to come down, or for yours to come up: luck (owner, 2026-12-04: "a lot more ... sometimes u cant jump
		-- and need to wait"). Was -2.2 to 1.4, then -4 to 3.5; the top raised 6.5 for more variety (owner, 2026-12-05:
		-- "go up higher, like + another 5-7"). A middle-row tile has 17.4 studs or more over it, so at 10, plus a big
		-- move's overshoot (about a tenth of the move) and a player's 5.2-stud height, nobody's head reaches the roof.
		MotionRange = NumberRange.new(-4, 10),
		-- The first and last rows sit under a roof truss only 14.6 studs above them, so their tiles go no higher than
		-- this. Never above 7, or a player on one would be pushed into the truss.
		EdgeRowTop = 6,
		MinStep = 1.2, -- A move goes at least this far, in studs, so it never just twitches.
		-- Studs a second a tile can rise at its fastest. Faster, and it moves more than a stride's height in a frame and
		-- can push up through a player's feet (1.5 studs a frame at 30 frames a second).
		MaxRiseSpeed = 45,
		SmoothTime = NumberRange.new(0.9, 2.4), -- Seconds for a smooth move (a heave)...
		SharpTime = NumberRange.new(0.12, 0.35), -- ...and a sharp one (a jolt, a snap, an overshoot).
		HoldChance = 0.25, -- The share of moves that are a pause instead,
		HoldTime = NumberRange.new(0.15, 1.1), -- this many seconds long.
		SharpShare = NumberRange.new(0.15, 0.7), -- Each tile's own share of sharp moves: some mostly glide, some jolt.
		TimeScale = NumberRange.new(0.7, 1.4), -- Each tile's own speed: all its times are multiplied by this.
		MotionLoop = 45, -- Seconds of moves made for each tile before they start over. The break-in comes well before.
		SettleTime = 1.2, -- Once solved, seconds for every tile to ease back to where it started.
	},

	-- Whack Panel: one of nine buttons lights up at a time. Hit it before it goes dark. A miss takes one off.
	WhackPanel = {
		Objective = "Hit the buttons as they light up",
		BreakIn = 40,
		HitsNeeded = 10,
		-- Seconds after someone gets into the room (RoomArriveDistance past the door) before the first button lights.
		StartDelay = 0.6,
		StartLitTime = 1.4, -- Seconds a button stays lit at first...
		EndLitTime = 0.9, -- ...shrinking to this as the count nears HitsNeeded.
		MissCost = 0, -- A light that goes dark without a hit takes this many off the count. 1 is the original spec.
		LitJitter = 0.1, -- Each light lasts up to this share longer or shorter, so the rhythm can't be learned.
		-- Seconds between one light ending and the next, different every time. With the longest light (1.54 s) and
		-- Grace, one light coming on to the next is never more than 1.9 s.
		GapTime = NumberRange.new(0.2, 0.3),
		Grace = 0.06, -- A hit this many seconds either side of the window still counts.
		ClickDistance = 16, -- How far away you can hit a button from, in studs.
		AimHelp = 1.1, -- Aimed this close to a button's middle, in studs, a press hits it,
		LitAimHelp = 1.5, -- and this close to the lit one, so a near miss on it still counts.
		PressDepth = 0.2, -- How far a button goes in, in studs.
		PressTime = 0.05, -- Seconds to go in. It comes back out in twice that.
		FlashTime = 0.35, -- Seconds a hit or miss shows on its button.
		LensOff = Color3.fromRGB(77, 77, 77), -- The builder's dark lens.
		LensLit = Color3.fromRGB(255, 176, 20), -- Bold amber: the dark lenses glow grey, so pale colours don't stand out.
		LensHit = Color3.fromRGB(110, 255, 130),
		LensMiss = Color3.fromRGB(255, 60, 50),
		CounterText = Color3.fromRGB(255, 215, 150),
	},

	-- Color Call: the four pads' colours spin and stop, then the big lamp over the exit turns one of them. Everyone has
	-- to get onto that pad in time.
	ColorCall = {
		Objective = "Everyone on the colour the lamp shows",
		-- Every round spins before its colour, so five in a row take about 26 s at best. 55 leaves room for a few
		-- misses early in a run, and still time for a clean run once the break-in has shortened (to 60%, 33 s).
		BreakIn = 55,
		RoundsNeeded = 5, -- Rounds won in a row to open the exit. A lost round sets it back to 0.
		-- Seconds to get onto the pad once the lamp shows its colour (owner, 2026-12-05: "a few seconds"; the spec had
		-- 2, when you could wait by the right pad). Every pad is about 9 studs from the middle of the room.
		RoundTime = 2.5,
		-- Seconds after someone gets into the room (RoomArriveDistance past the door) before the first spin.
		StartDelay = 1,
		Grace = 0.15, -- The server looks this long after time's up, since positions reach it a little late.
		EdgeSlack = 0.5, -- Standing this far past a pad's edge, in studs, still counts.
		StandMax = 6, -- Your root part this far above the pad, in studs, still counts: a hop on the spot isn't a miss.
		-- Before every colour the pads' colours spin round the room and stop somewhere new (owner, 2026-12-05: "rotate
		-- colours rapidly before the chosen one is selected"), so nobody can wait on the right pad. Each step moves
		-- every colour one pad round, or swaps two pads (SwapChance). The gaps between steps grow from Fast to Slow
		-- seconds, like a wheel slowing down: 1.6 to 2 s in all.
		Spin = {
			Steps = NumberRange.new(10, 13),
			Fast = 0.08, -- Seconds between the first steps. Much faster and the pads strobe.
			Slow = 0.3, -- Seconds between the last.
			SwapChance = 0.3,
		},
		-- The colours the lamp shows, matched to the builder's pads. Bright, since the lamp is neon in a dark room.
		Colors = {
			Red = Color3.fromRGB(255, 60, 50),
			Blue = Color3.fromRGB(60, 120, 255),
			Green = Color3.fromRGB(60, 235, 80),
			Yellow = Color3.fromRGB(255, 205, 40),
		},
		-- Seconds the lamp rests, white, after a round and before the next spin, so everyone sees the round is over
		-- (owner, 2026-12-04: "have a default colour for the lamp ... so u know when to get off"). It stays white
		-- through the spin too. The spec had none.
		RestTime = 0.8,
		-- Nothing but the called colour uses a pad's colour, so a red flash can't be mistaken for "go to red" (owner).
		LampRest = Color3.fromRGB(235, 230, 220), -- The big lamp when no colour is called: before, between, after.
		RestGlow = 0.5, -- Its light's brightness then, against 1.6 for a colour.
		RoundOff = Color3.fromRGB(45, 45, 45), -- A small lamp not yet won. Neon, so off has to be near black.
		RoundOn = Color3.fromRGB(255, 244, 220), -- Warm white, not green, which is a pad colour.
		FlashTime = 0.45, -- Seconds a won pad flashes, and a lost round's small lamps blink before going dark.
	},

	-- Shell Game: three crates on a table, the key under one. Watch it through the shuffle, pick the right crate,
	-- Rounds times in a row, then take the key to the exit door's keyhole.
	ShellGame = {
		WatchObjective = "Watch the crate with the key",
		PickObjective = "Pick the crate with the key",
		UnlockObjective = "Unlock the exit door with the key",
		TakeObjective = "Take the key and unlock the exit door",
		-- A clean run takes about 26 s (three reveals and shuffles, the picks, the walk to the door); a wrong pick
		-- starts it over. 60 leaves room for a miss or two, and still about 36 s once the break-in has shortened.
		BreakIn = 60,
		Rounds = 3, -- Right picks in a row for the key (owner, 2026-12-06: "shuffle, pick, shuffle, pick, shuffle, pick").
		-- Each round's shuffle: how many moves, the seconds the first and last moves take (each a little quicker than the
		-- one before, so it speeds up towards the end), and how often each kind of move comes up. Adjacent: two crates
		-- next to each other swap. Outer: the end two swap over the middle one. Rotate: all three move at once. Hop: one
		-- hops and turns on the spot, a decoy. Harder every round (owner: "harder and harder each time"), but the owner
		-- found the first numbers "WAY too hard" (2026-12-06; they were 5-6, 8-9 and 11-13 moves, down to 0.29 s each,
		-- with hops), so these are about half as many moves and nearly twice as slow.
		RoundSettings = {
			{ Moves = NumberRange.new(3, 4), StartTime = 0.95, EndTime = 0.85, Weights = { Adjacent = 1 } },
			{
				Moves = NumberRange.new(4, 5),
				StartTime = 0.85,
				EndTime = 0.72,
				Weights = { Adjacent = 0.7, Outer = 0.3 },
			},
			{
				Moves = NumberRange.new(5, 6),
				StartTime = 0.78,
				EndTime = 0.62,
				Weights = { Adjacent = 0.55, Outer = 0.25, Rotate = 0.2 },
			},
		},
		KeyMoveShare = 0.4, -- The key's crate moves in at least this share of a shuffle's moves.
		-- A crate going over another is lifted the crates' height plus this, in studs, so it always clears the one under.
		LaneGap = 0.5,
		-- Seconds after someone gets into the room (RoomArriveDistance past the door) before the crates first lift.
		StartDelay = 0.8,
		LiftTime = 0.3, -- Seconds for a crate to lift, to show what's under it...
		DropTime = 0.25, -- ...and to drop back.
		ShowTime = 1.6, -- Seconds the key shows before the crates drop over it. Was 1.3.
		-- While its crate is up, the key floats in the gap under it (owner, 2026-12-06: "floating between the table and
		-- the lifted box", not lying on the table): its middle this share of the way up the gap, turning this many
		-- radians a second, bobbing this many studs up and down.
		KeyFloat = 0.5,
		KeySpin = 1.8,
		KeyBob = 0.12,
		KeyScale = 1.5, -- And it's shown this much bigger while it floats, so it's plain to see from anywhere at the table.
		SlideTime = 0.5, -- Seconds the key takes to slide to another crate, after a wrong pick.
		Pause = 0.35, -- Seconds between the crates landing and the shuffle starting.
		SettleTime = 0.1, -- Seconds after a shuffle before the crates can be picked.
		RightShow = 1, -- Seconds a right pick shows the key before the next round.
		WrongKeyDelay = 0.45, -- After a wrong pick, the crate with the key lifts this many seconds later,
		WrongShow = 1.8, -- and this many seconds after the pick the key moves and it all starts again.
		TakeDelay = 0.2, -- After the last right pick, seconds before the key flies to whoever picked it,
		TakeTime = 0.6, -- and how long it takes to reach them.
		CrateReach = 8.5, -- How close you need to be to a crate to lift it, in studs (crates are 11 apart).
		ReachSlack = 4, -- The server allows this much further, for a player who moved while the press was on its way.
		KeyholeOut = 0.35, -- The keyhole's prompt sits this far out from the door, in studs.
		KeyholeReach = 7,
		UnlockHold = 0.5, -- Seconds to hold the key to turn it.
		UnlockTime = 1.1, -- Seconds from turning the key to the doors opening, while the key goes in and turns.
		KeyholeLocked = Color3.fromRGB(167, 138, 81), -- The keyhole's neon ring: the builder's gold...
		KeyholeOpen = Color3.fromRGB(110, 255, 130), -- ...and once unlocked.
	},
}

-- Switches for parts of the UI. Off takes a part out of the game.
GameSettings.UI = {
	Settings = true, -- The settings menu and its button.
	Toolbar = true,
	DeathPanel = true, -- The "It got you" screen when the creature catches you.
	-- Off puts Roblox's own prompts back. Every prompt keeps working either way.
	Prompts = true,
	-- The screen for someone who joins once the team has set off, until they can join it.
	WaitingForPlayers = true,
	-- Our own sprint and crouch buttons beside Roblox's jump button, on a touch screen. Off brings back Roblox's RUN and
	-- DUCK action buttons.
	MobileControls = true,
}

-- Loading in: the loading screen in ReplicatedFirst, and the UI it preloads (client/first/Loading).
GameSettings.Loading = {
	-- The UI that has to be ready before the loading screen lifts, by name in RunHUD. MobileControls only counts on a
	-- touch screen, and Cursor only with a mouse. The key icons for this player's device count too, as do these
	-- templates from ReplicatedStorage.UITemplates. Everything else in the UI loads afterwards, quietly.
	Core = { "Toolbar", "Objective", "Cursor", "MobileControls", "MouseHint", "SettingsButton", "WaitingForPlayers" },
	CoreTemplates = { "ProximityPrompt" },
	-- Every game sound waits too, and so does everything in these, by name in Workspace: their meshes, textures and
	-- animations (owner, 2026-12-06: "preloads assets and sounds"). HelloChat holds the builder's originals of every
	-- room, which share theirs with the rooms dealt out later; Misc holds a copy of the creature's.
	CoreWorld = { "StartRoom", "LiveCorridor", "HelloChat", "Misc" },
	-- Next, what they'll likely open in the first minute, with the UI's sounds and the key icons for any other device
	-- they have. Then the rest of RunHUD, every template and every key icon.
	Soon = { "SettingsMenu", "DeathPanel" },
	Workers = 4, -- How many batches load at once while the screen is up,
	BatchSize = 20, -- and how many things are in each. Roblox fetches a batch side by side, so 30 take about as long as 1.
	BackgroundWorkers = 2, -- And afterwards, so it never competes with the game.
	AssetTimeout = 6, -- Stop waiting for any one picture after this many seconds. Roblox keeps fetching it anyway.
	CoreTimeout = 20, -- The screen lifts after this long preloading, whatever's left. Was 12, before the world waited.
	MaxScreenTime = 30, -- And never stays longer than this once the game has loaded, whatever it's waiting for.
	LoadedTimeout = 30, -- If Roblox hasn't finished loading the game after this long, carry on regardless.
	MinScreenTime = 1.2, -- Never shorter than this, so it doesn't flicker, even with everything already loaded.
	SlowAfter = 8, -- After this long the help line says it can take a moment.
	SlowText = "Still loading. This can take a moment",
}

-- How world prompts move. How they look is the template, ServerStorage.UI.ProximityPrompt.
GameSettings.Prompts = {
	Rise = 0.05, -- How far it rises as it arrives, as a share of its height.
	StartScale = 0.94, -- It grows from this size as it arrives.
	RuleFrom = 0.3, -- The rule draws out from this share of its width.
	PressScale = 0.82, -- How far the key shrinks when pressed.
	PressDownTime = 0.07, -- How long it takes to go down, in seconds.
	KeyColor = Color3.fromRGB(168, 175, 184), -- The key at rest, the same as the template.
	PressColor = Color3.fromRGB(241, 246, 250), -- The plain key catching the light when pressed.
	PressIconColor = Color3.fromRGB(150, 150, 155), -- An icon dims for a moment when pressed, because it's already white.
	TouchScale = 1.35, -- Bigger on a phone, where it's also the button.
	HoldNear = 4.5, -- Closer than this many studs, it stops growing on screen.
	HoldFar = 6.5, -- Further than this many studs, it stops shrinking on screen.
	TemplateWait = 15, -- How long a client waits for the template before giving up, in seconds.
}

-- The creature: the one monster. It wakes when a run's first door shuts behind the team, smashes through it, and hunts
-- them down the corridor, over the floor, walls and ceiling. Every door behind the team, it has to break. Distances are
-- in studs, speeds in studs a second, times in seconds. A NumberRange is picked from afresh each time.
GameSettings.Creature = {
	Scale = 1.35, -- How much bigger than the model as it came, which was about 7.8 studs across. 1.6 filled the corridor.
	-- What it can crawl on and stand on: parts whose two largest sides are at least this long. Pipes and rails aren't.
	SurfaceSize = 5,
	WakeDelay = NumberRange.new(2, 3.5), -- After the first door shuts, before it comes for the door.

	-- Chasing. It only ever crawls to get about: it never leaps along, and it never lingers or hangs back. It always
	-- wants you: it comes at its prey's own pace plus however far behind it is, so it's always closing, and it springs
	-- the moment you're in range and in sight (PounceRange), again and again, with only PounceCooldown between.
	GapGain = 1, -- Each stud it's behind its prey adds this many studs a second to its prey's own pace.
	MinSpeed = 10, -- It never goes slower than this while hunting: stand still and it comes for you.
	-- How fast it can go. Chasing, it's never faster than a sprint (ChaseShare of Player.SprintSpeed): run flat out and
	-- it can't gain on you; slow down (a corner, a look back, walking) and it closes in. It only goes faster
	-- (UnseenSpeed) to catch up from more than CatchUpGap studs back with nobody looking at it. Looking at it means
	-- facing within WatchCone of it (1 is dead on, 0 is sideways) with nothing in the way.
	ChaseShare = 1,
	CatchUpGap = 40,
	UnseenSpeed = 46,
	WatchCone = 0.5,
	-- Someone running away from it at FullSpeedShare of a sprint or more is at full speed: it doesn't spring at them,
	-- it keeps on their heels. Only once they slow does it spring.
	FullSpeedShare = 0.9,
	-- In a room, where it has them cornered, whether they're looking or not. Chasing through a solved room it's still
	-- no faster than a sprint; only breaking in (DoomSpeed) is it faster.
	RoomSpeed = 38,
	RoomGain = 2, -- In a room, each stud away from its prey adds this many studs a second.
	LeashGap = 90, -- Further back than this with nobody looking, it's simply put LeashTo behind.
	LeashTo = 45,
	-- In a corridor it keeps to one surface (floor, a wall, the ceiling) for a while, then walks round onto another:
	-- its body turns where it is while its claws walk round the walls, SwingTime seconds for each quarter turn.
	SurfaceTime = NumberRange.new(4, 8),
	SwingTime = 0.45,
	-- And each time it changes surface it picks how it comes, by these weights: straight along that surface, weaving
	-- side to side on it (WeaveSize studs either way, once every WeavePeriod seconds), or corkscrewing round the
	-- corridor, floor to wall to ceiling to wall, SpiralTurns quarter turns with SpiralGap seconds between.
	CorridorStyles = { Straight = 3, Weave = 2, Spiral = 2 },
	WeaveSize = 2.5,
	WeavePeriod = 1.6,
	SpiralTurns = NumberRange.new(3, 6),
	SpiralGap = NumberRange.new(0.3, 0.6),

	-- In a puzzle room it thinks about how to come at its prey, and thinks again after every pounce, or when the way
	-- it picked turns out blocked. These are the chances of each way, as weights (Creature/init has what each does).
	-- Floor ways (Direct, Flank, Zigzag) only when nothing's in the way along the floor: no hole wider than it strides
	-- over, like Crumble Path's pit. Spiral and Across go round the room, so only when its prey is LongWay studs or
	-- more along the room; Flank and Zigzag when they're half that. Each leg of a way it gives up on after LegTime.
	RoomWays = { Direct = 4, Flank = 3, Zigzag = 2, Wall = 1, Ceiling = 2, Spiral = 2, Across = 2 },
	LongWay = 30,
	LegTime = 4,
	-- Coming to a hole in the floor too wide to stride over, like a tile that's dropped, on a floor way it bounds
	-- across with this chance, or else takes a way round by the walls. It can bound up to BoundReach studs.
	BoundChance = 0.4,
	BoundReach = 22,
	PerchHeight = 11, -- How high up a wall it goes to spring from, in studs off the floor.
	DropAbove = 9, -- On the ceiling, it drops once it's this close to straight above its prey.
	DropRange = 40, -- From a wall or the ceiling it can spring this far, since it's falling: rooms are tall.
	PerchWait = 1.2, -- On a wall with its prey out of reach, it waits this long, then goes over the ceiling instead.
	-- In place above its prey, or on a wall beside them, it waits a moment, a different length every time, and springs.
	Lurk = NumberRange.new(0.1, 0.35),

	-- Catching. It springs from PounceRange (further off a wall or the ceiling), if it can see you. First the tell: a
	-- screech, and it sinks low as it comes, still closing in, for Tell seconds. Then it flies at where you're heading
	-- at about LeapSpeed, which takes LeapTime. Step aside when you hear it.
	PounceRange = 16,
	Tell = NumberRange.new(0.3, 0.42),
	TellCharge = 1.15, -- During the tell it charges, this many times as fast as it was coming.
	LeapSpeed = 52,
	LeapTime = NumberRange.new(0.26, 0.5),
	DropTime = NumberRange.new(0.3, 0.62), -- Off a wall or the ceiling, falling, it can be in the air this long.
	PounceLead = 1, -- It aims at where you'd be when it lands if you kept going as you were when it screeched.
	KillRange = 5.5, -- Landing this close catches you.
	GrabRange = 5, -- It doesn't have to pounce. If the middle of its body gets this close to you, you're caught.
	StandOff = 8, -- Made harmless for a test, it stops this close and faces its prey instead of walking over them.
	Windup = 0.2, -- Before any other jump, like down off a ceiling, it crouches this many seconds.
	Recover = 0.25, -- A miss: for this long it skids round, no faster than RecoverSpeed, then it's straight back on.
	RecoverSpeed = 12,
	PounceCooldown = NumberRange.new(0.9, 1.4), -- And it can't spring again for this long.
	-- It sounds hungry: within SnarlRange of its prey it snarls or hisses every SnarlGap seconds while it hunts.
	SnarlRange = 45,
	SnarlGap = NumberRange.new(1.8, 3.5),
	FeedTime = 3.4, -- After a catch, it stays on its prey this long. Longer than the kill plays on the caught screen.
	-- What being caught looks like on your screen. "Grab": the view whips round, it lunges right into your face, its
	-- face opening out at you and its front claws coming round both sides of your view, and you're dragged down while
	-- the screen pulses red and goes black. "Lunge": the earlier one, where it lunges and stops short, claws swiping.
	KillScene = "Grab",
	-- Breaking into a puzzle room is game over for whoever's in it. The door falls and it creeps in through the doorway,
	-- low, at EmergeSpeed, until it's EmergeTo studs in (at scale 1), stares at them for EmergeStare seconds, roars, and
	-- charges: straight at them at DoomSpeed, faster than anyone can run, and has them the moment it's within
	-- DoomReach. Then the next, after DoomFeedTime on each, until it has everyone who was in the room. Running back out
	-- the way you came doesn't help: whoever was in there stays its prey, wherever they go.
	EmergeSpeed = 5,
	EmergeTo = 7,
	EmergeStare = 0.6,
	DoomSpeed = 48,
	DoomReach = 16,
	DoomFeedTime = 1.2,

	-- Doors. Only two kinds stop it. The first door, which it wakes behind: a few bangs (QuickBreak) and it bursts
	-- through. And a puzzle room's entrance until the room's solved: it can't follow the team in. If they're still
	-- going in, it waits right outside until the door shuts (or DoorWait, if they hang about in the doorway, and then
	-- in it comes), then bangs on it, faster and faster, until it breaks in. Every other door it bursts through at a
	-- run, without stopping.
	BreakIn = 35, -- Seconds of banging on a room's entrance before it's through, unless the room says otherwise.
	BreakInRamp = 0.04, -- Each room cleared takes this share off, down to BreakInFloor of it.
	BreakInFloor = 0.6,
	QuickBreak = NumberRange.new(1.2, 1.8),
	DoorWait = 2.5,
	BangGap = NumberRange.new(0.5, 1.3), -- Seconds between bangs: the long end at first, the short end near the break.
	-- A solved room: the exit opens, and this many seconds later the entrance opens too, with it right behind. If it
	-- wasn't at that door yet, it is by then: nobody can see behind a shut door.
	ReopenDelay = NumberRange.new(1.5, 2),
	FranticGap = 0.2, -- Seconds between bangs while it waits for that.
	ReopenCharge = 0.5, -- Once the door starts to rise, it waits this long, low, then comes under it with a roar.

	StuckTime = 4, -- No progress for this long while chasing, and it's put back on the floor behind its prey.
}

GameSettings.Player = {
	WalkSpeed = 16,
	SprintSpeed = 32,
	RunAnimationMax = 1.5, -- The legs never play faster than this. Walking is about 1.23, and an uncapped sprint would be about 2.5.
	CrouchSpeed = 9,
	StartSpeed = 10, -- The speed a first step starts from, which gives it some weight. Stopping stays instant.
	SpeedEase = 14, -- How quickly the speed eases between those.
	SprintNeedsForward = true, -- You can't sprint backwards, so you can't run and watch the creature.
	SprintMinForward = 0.4, -- How "forwards" the move direction has to be.
	JumpHeight = 3.6, -- Half of Roblox's 7.2. Boot copies it onto StarterPlayer, so every spawn and respawn gets it.
}

-- How the game sounds, beyond each sound's own volume in SharedModules/Sounds. Pitch is a playback speed: 1 as recorded,
-- higher is faster and higher. Distances are in studs, times in seconds. A NumberRange is picked from afresh each time.
GameSettings.Sound = {
	-- Every player's footsteps, on every screen (client/Run/Footsteps), on every step their walk animation takes.
	Footsteps = {
		MinSpeed = 2, -- Slower than this, in studs a second, makes no steps.
		-- The animations the steps follow (Roblox's R15 walk and run), and where in each one's cycle a foot comes down,
		-- from 0 to 1: measured from the feet in Studio (2026-12-06), left at 0.31 and right at 0.77, the same at every
		-- speed. That's about 4 steps a second walking and 5 sprinting (owner: they were "every like 3-4 steps").
		Animations = { "RunAnim", "WalkAnim" },
		Footfalls = { 0.31, 0.77 },
		MinWeight = 0.3, -- An animation showing less than this much doesn't count.
		-- Without those animations: steps per stud walked, about what the walk animation does, and how far into a step
		-- it starts, so the first step comes quickly.
		StepsPerStud = 0.24,
		FirstStep = 0.6,
		WalkPitch = 1.05, -- Each step a little quick, so they don't run into each other.
		SprintPitch = 1.3, -- At a full sprint each step plays this much faster and higher (owner: "speed up for running"),
		SprintVolume = 1.3, -- and this much louder.
		CrouchPitch = 0.92, -- At crouching speed, lower,
		CrouchVolume = 0.45, -- and much quieter: sneaking.
		PitchJitter = 0.05, -- Each step up to this share higher or lower than the last, so it never sounds like a loop.
		RollOffMin = 6, -- Full volume this close,
		RollOffMax = 70, -- and gone this far away.
		-- Landing from a jump or fall: both feet at once, from MinFall (studs a second down) to full weight at MaxFall.
		Land = { MinFall = 20, MaxFall = 70, Pitch = 0.72, MinVolume = 0.8, MaxVolume = 1.8 },
	},
	AmbienceFadeIn = 3, -- The background loop (Sounds.Ambience) fades in over this long, then never stops.
	-- The echo on every sound, a Roblox reverb preset name ("NoReverb" turns it off). Hallway is a short metal echo.
	Reverb = "Hallway",
	DoorSlamPitch = NumberRange.new(0.94, 1.06), -- A door shutting, never quite the same.
	-- The creature hitting a door (owner: "use a variation of a few sounds"): the owner's bang at a random pitch and
	-- weight; OldChance of the time the old metal bang instead; and GroanChance of the time the door groans as well.
	DoorBang = {
		Pitch = NumberRange.new(0.85, 1.12),
		Volume = NumberRange.new(0.8, 1.1),
		OldChance = 0.25,
		OldPitch = NumberRange.new(0.85, 1.15),
		OldVolume = 0.8,
		GroanChance = 0.3,
		GroanPitch = NumberRange.new(0.8, 1.05),
		GroanVolume = 0.35,
	},
	-- Every so often a noise comes from somewhere in the walls, a random way off: metal groaning, a pipe hissing, a
	-- far-off clank. Low and slow, so it's never mistaken for the creature.
	DistantNoises = {
		On = true,
		Every = NumberRange.new(20, 40),
		Distance = NumberRange.new(35, 70),
		Rise = NumberRange.new(-0.2, 0.4), -- How far up or down it can be, as a share of the distance.
		Choices = {
			{ Sound = "BendingMetal", Pitch = NumberRange.new(0.5, 0.7), Volume = 0.4 },
			{ Sound = "Hiss", Pitch = NumberRange.new(0.5, 0.7), Volume = 0.25 },
			{ Sound = "Bang", Pitch = NumberRange.new(0.45, 0.6), Volume = 0.3 },
		},
	},
}

-- The flashlight you hold. Where it sits is in studs and degrees from the camera. Position: X is right, Y is up, Z is
-- backwards. Angles: X tips the front up, Y turns it left, Z rolls it. Every pose below Hold is added on top of Hold.
GameSettings.Flashlight = {
	Tag = "Flashlight", -- How clients recognise the Tool.

	-- The light. All of it fades in with the switch.
	-- Wider and shorter than it was (owner, 2026-12-05: "width a bit bigger and range a lil lower"). Was 38 / 52 and
	-- 20 / 85.
	Beam = { Range = 30, Angle = 64, Brightness = 1.15 }, -- The bright middle, which casts shadows.
	Spill = { Range = 16, Angle = 95, Brightness = 0.25 }, -- The soft, wide edge around it.
	HandGlow = { Range = 3.5, Brightness = 0.3 }, -- Light bouncing back, so your hand isn't a black shape.
	Color = Color3.fromRGB(255, 244, 225), -- A warm white.
	WarmColor = Color3.fromRGB(255, 190, 130), -- It starts at this color and warms up to its own, like a filament.
	DarkRingColor = Color3.fromRGB(46, 46, 48), -- The glowing ring while it's off.
	OnSeconds = 0.28,
	OffSeconds = 0.14,
	PressGap = 0.12, -- Clicks closer together than this count once.
	ClickHearDistance = 60, -- How far away other players hear the switch, in studs.

	-- How it sits in your hand, on your own screen. Everyone else sees the real Tool at full size.
	Scale = 0.5, -- Your hand and the flashlight. At full size they'd fill the view.
	Hold = { Position = Vector3.new(0.72, -0.66, -1.3), Angles = Vector3.new(2, 2, -3) },
	WristBend = Vector3.new(18, 0, -14), -- How your forearm leaves the hand, towards the bottom right of the screen.
	ElbowBend = Vector3.new(30, 0, -10),

	-- Taking it out and putting it away.
	RaiseSeconds = 0.34,
	LowerSeconds = 0.22,
	Lowered = { Position = Vector3.new(0.1, -0.85, 0.4), Angles = Vector3.new(-40, 8, -10) },

	Sprint = { Position = Vector3.new(0.06, -0.1, 0.1), Angles = Vector3.new(-7, 6, -4) },
	Crouch = { Position = Vector3.new(-0.04, 0.03, -0.04), Angles = Vector3.new(1, 0, 1) },

	-- Near a wall it pulls in, so it can't poke through.
	Wall = { Position = Vector3.new(0, -0.5, 1.7), Angles = Vector3.new(-30, 6, -6) },
	WallNear = 0.6, -- Fully pulled in when a wall is this close, in studs.
	WallMargin = 0.15, -- Starts pulling in this far before the front would touch.
	WallRadius = 0.12,
	WallIn = 18, -- How quickly it pulls in.
	WallOut = 8, -- How quickly it comes back.

	-- How it reacts to looking around.
	LagSpeed = 16, -- How tightly it follows the view. Lower trails more.
	LagMax = 8, -- The most it can trail the view, in degrees.
	LagShift = 0.5, -- How far it drifts while trailing, in studs per radian.
	BeamFollowsHand = 0.3, -- How much of the hand's poses reach the beam, so a sprint doesn't point it at the floor.

	-- How it reacts to moving.
	MoveLag = 0.012, -- Studs of trail per stud per second.
	MoveLagMax = 0.12,
	BobAmount = 0.02, -- On top of the camera's own bob.
	BobSideways = 1.3,
	BobRoll = 0.5, -- Degrees.
	BobSprintScale = 1.6,
	BobLag = 0.6, -- How far behind the camera's bob it runs, in radians.
	BreathAmount = 0.007,
	BreathTip = 0.25, -- Degrees.
	BreathSpeed = 1.3,

	-- The thumb pressing the switch.
	ClickPush = 0.02,
	ClickTip = 1.4, -- Degrees.
	ClickIn = 40, -- How quickly the press lands.
	ClickOut = 12, -- How quickly it lets go.
}

-- Spring values come in pairs: speed is how quickly it moves, damping is how it settles.
-- Damping below 1 overshoots and springs back, 1 arrives without a bounce.
GameSettings.Camera = {
	-- Field of view follows your real speed.
	BaseFov = 70,
	MoveFov = 2, -- Added at walking speed.
	SprintFov = 14, -- Added on top of that at sprint speed.
	CrouchFov = -2,
	FovEase = 12,
	FovPunchDecay = 4.5,

	-- Looking around.
	LookFollow = 20, -- How tightly the view follows the mouse. Higher is snappier, lower is smoother and later.
	LookPitchLimit = 80, -- How far up or down you can look, in degrees. The same as Roblox's default camera.

	-- The eye: a fixed point on the character's axis, moved on time rather than on physics steps.
	EyeHeight = 1.6, -- Studs above the root. About where the eyes are on an R15 head.
	FramePacing = 0.08, -- How quickly the frame time the eye moves by follows the real one. Lower is steadier.
	EyeFollow = 10, -- How firmly the eye leans towards the true position, across the ground.
	EyeStepFollow = 18, -- The same for height on the ground. Lower rounds off steps and seams more.
	EyeAirFollow = 20, -- The same for height in the air.
	EyeMaxLag = 0.6, -- The eye never strays further than this from the true position.
	EyeSnapDistance = 6, -- A jump this big is a teleport: the eye goes straight there, and it isn't a landing.
	EyeRadius = 0.2, -- How much room the eye keeps from ceilings and walls.
	EyePullRelease = 10, -- How quickly the eye eases back out once it's clear of them.
	EyeLockStart = 0.35, -- How far down you look (0 level, 1 straight down) before the eye starts locking to the body.
	EyeLockFull = 0.7, -- How far down it's fully locked, so your body doesn't shake against a smooth eye.
	SpawnAlignSeconds = 0.25, -- How long the camera is held to a new character's facing.

	-- Your body. Head and hats stay hidden. It only shows when you really look down.
	BodyVisible = true,
	BodyBehind = 0.9, -- Studs from the eye back to the middle of the torso.
	BodyLeanFollow = 16, -- How quickly that follows an animation's lean. Fast enough to keep up, slow enough not to shake.
	BodyFadeNear = 0.02, -- A part this close to the eye is fully faded out.
	BodyFadeFar = 0.18, -- A part this far from the eye is fully visible.

	-- Crouching: the eye and the body go down together, and the legs bend.
	CrouchDrop = 1.1,
	CrouchEase = 9,

	SprintEyeDrop = 0.08, -- You run a little lower than you walk.

	-- Lean into a strafe.
	StrafeRoll = 1.6, -- Degrees at full sideways speed.
	StrafeRollSpeed = 11,
	StrafeRollDamping = 0.8,

	-- The camera trailing changes in velocity.
	InertiaAmount = 0.011, -- Studs of trail per stud per second.
	InertiaMax = 0.5,
	InertiaSpeed = 7,
	InertiaDamping = 0.85,
	VelocitySmoothing = 14,

	-- Jump and landing.
	JumpDip = 0.45,
	JumpFov = 2.5,
	AirFloat = 0.011,
	AirFloatMax = 0.3,
	AirFloatSpeed = 8,
	LandMinFallSpeed = 6, -- Below this, a landing is ignored.
	LandMaxFallSpeed = 70, -- At this, the landing is full strength.
	LandMinAirTime = 0.12, -- So stairs and seams can't punch the camera.
	LandDip = 1.15,
	LandFov = -6,
	LandRoll = 0.8, -- Degrees, to the side of the last footstep.
	LandSpringSpeed = 9,
	LandSpringDamping = 0.6,

	-- Walking bob, counted in footsteps per second.
	BobWalkCadence = 1.7,
	BobCadenceCurve = 0.5, -- How much speed raises the cadence. 1 is linear.
	BobMaxCadence = 2.3,
	BobAmplitude = 0.045,
	BobSprintScale = 1.5,
	BobLateralScale = 0.6,
	BobRoll = 0.4,
	BobBlendSpeed = 4,

	-- Look sway: a position offset, so it can't change sensitivity.
	SwayLagSpeed = 9,
	SwayStrength = 0.34,
	SwayMax = 0.16,
	TurnRoll = 3, -- Degrees of lean into a turn per stud of sway.

	-- Standing still.
	IdleFrequency = 0.11,
	IdleSway = 0.035,
	IdleBob = 0.014,
	IdleRoll = 0.12,
	BreathFrequency = 0.23,
	BreathAmplitude = 0.038,
	BreathSway = 0.009,

	-- A long sprint leaves you breathing harder for a while.
	ExertionRise = 0.12, -- Per second of sprinting, up to 1.
	ExertionFall = 0.08, -- Per second of not sprinting.
	ExertionBreathDepth = 2.2, -- Added to the depth of a breath at full exertion. 2.2 is 3.2 times as deep.
	ExertionBreathRate = 1.4, -- Added to the rate of breathing at full exertion.

	ShakeSpeed = 18,
	SpectateZoom = 11,
}

return GameSettings
