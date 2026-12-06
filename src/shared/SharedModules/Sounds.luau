--!strict
--[=[
	Sounds
	Job: Every sound ID in one place, so any one is easy to swap. All are free Creator Store sounds.
	Public: the table below. Id, Volume, Loop.
]=]

local function sound(id: number, volume: number, loop: boolean?)
	return { Id = `rbxassetid://{id}`, Volume = volume, Loop = loop == true }
end

return {
	-- Players (owner's picks, 2026-12-06)
	Footstep = sound(79005288283137, 0.38), -- One step. client/Run/Footsteps plays it for every player, on every step.
	-- The world (owner's pick, 2026-12-06): from the start room on, looped and quiet, through everything.
	Ambience = sound(134959834418523, 0.22, true),

	-- The creature
	Breathing = sound(9120494643, 0.7, true),
	Heartbeat = sound(9043365842, 0.8, true),
	Roar = sound(133651202885353, 0.9),
	Footsteps = sound(9116770610, 0.5, true),

	-- Rooms
	Correct = sound(134977735956899, 0.6),
	Wrong = sound(9119592127, 0.6),
	DoorGrind = sound(127577867898756, 0.6),
	Pickup = sound(134977735956899, 0.35),
	Blink = sound(9125959352, 0.4),
	LeverPull = sound(9116260154, 0.6), -- Pro Sound Effects, "Lever Two Large Metal Pulls 2". Also plays faster as it springs back.
	ButtonClick = sound(135388655505998, 0.7), -- "heavy_mechanical_button_click_in_02".

	-- Doors and break-ins
	Bang = sound(9113431334, 1),
	BendingMetal = sound(9125666321, 0.7),
	Crack = sound(9116887564, 1),
	Hiss = sound(9114244841, 0.5),
	DoorBurst = sound(9114204396, 1),
	DoorSlam = sound(3908308607, 0.8), -- Owner's pick, 2026-12-06 (was 9113431334, the same as Bang).
	DoorBang = sound(17671161311, 1), -- The creature hitting a door. Owner's pick, 2026-12-06. Played with variations.

	-- Caught
	Scream = sound(9043345732, 0.7),

	-- The UI
	UIMove = sound(9113650982, 0.08),
	UIConfirm = sound(9113650981, 0.14),
	UIBack = sound(9113650982, 0.1),
}
