# It's Right Behind You

A first-person co-op horror game for Roblox, for 1 to 4 players. You're in an endless industrial corridor, and something is hunting you. Every stretch of corridor ends in a puzzle room. The door shuts behind you, and the creature starts trying to break it down. Solve the room before it gets in, run on to the next one, and see how many rooms your team clears.

This repository is the game's code, for review. As Cinnamon asked, it holds no place files.

## Running it

The code alone doesn't make a playable game. The corridor pieces, the puzzle rooms, the creature model, the flashlight and the UI layouts were built in Roblox Studio and live in the place file, which isn't included. The video shows the game running.

To read it in Studio or sync it into a place of your own:

```bash
aftman install          # Rojo 7.7.1 and Wally 0.3.2, pinned in aftman.toml
wally install           # third-party packages into Packages/ and ServerPackages/
rojo serve default.project.json
```

## Where things are

| Folder | In Studio | What's there |
| --- | --- | --- |
| `src/server` | `ServerScriptService.Server` | `Master/Boot.server.luau` starts everything in order. |
| `src/server/ServerModules/EndlessCorridor.luau` | | Builds the corridor ahead of the players and clears it behind them. It places the doors and the puzzle rooms, handles late joiners and respawns. |
| `src/server/ServerModules/PuzzleRooms/` | | The room framework (`init.luau`) and one module per room. |
| `src/server/ServerModules/Blackout.luau` | | Puts the lights out in a dark stretch of corridor or a dark room, before it goes into the world. |
| `src/server/ServerModules/Creature/` | | The creature's mind (`init.luau`: hunting, doors, break-ins, catching) and its body (`Body.luau`: crawling over floors, walls and ceilings, leaping). |
| `src/server/ServerModules/RunLoop.luau` | | Being caught, the run ending once everyone is caught, and Play Again. |
| `src/client` | `StarterPlayerScripts.Client` | `ClientStartup.client.luau` starts everything, then tells the server it's ready. |
| `src/client/Run/` | | First-person camera and body, the flashlight, doors and lights, the creature as each player sees it. `RoomEffects/` has one module per room. |
| `src/client/UI/` | | `UIController` puts the UI on screen. `Panels/` holds one module per piece of UI, and `Foundation/` holds the shared motion, fading and screen-edge helpers. |
| `src/first` | `ReplicatedFirst.Loading` | The loading screen and the preloader behind it: the UI, every sound, and the world's meshes and textures, in batches. |
| `src/shared` | `ReplicatedStorage.Shared` | `GameSettings` (every tuning number), `Sounds`, `UITheme`, `QuickFunctions`, and `Events/`, one file per network event. |

## How it fits together

**The server decides, each client animates.** The server sets state as attributes: a door's `State`, the lit button on a panel, the creature's `Mode`. Each client moves, lights and sounds its own copy from them. Doors, levers, buttons and the creature stay smooth on every screen, and nothing is sent over the network while they move. Players can't change attributes, so the server stays the authority.

**Puzzle rooms.** The framework places a room, fits its doors and hands its module a `room` object with helpers: prompts, timers, the shared clock, randomness, progress and solving. A room module only describes what makes that room different. Its state lives in locals inside `Setup`, so when the room is cleared away, everything goes with it. Each room has a matching client module in `client/Run/RoomEffects/`. Rooms that judge reaction time (Whack Panel, Stop the Light) allow for the player's ping (`room:Lag`), so a laggy player isn't punished for a hit that was on time on their screen.

**The rooms.** Seven of them, dealt from a bag so each comes up once before any repeats. Each time a room comes up, it rolls new numbers:

1. **Spring Levers.** Six levers that spring back up on their own timers. Get them all down at once.
2. **Stop the Light.** A light races round a ring of lamps. Stop it on the green one, again and again as it speeds up.
3. **Conveyor Grab.** Grab the glowing boxes off a belt and carry them to a chute.
4. **Crumble Path.** A safe path across a pit lights up for a moment. Remember it and cross, while every tile heaves up and down on its own, sometimes out of reach.
5. **Whack Panel.** Nine buttons. Hit the lit one before it goes dark.
6. **Color Call.** Four coloured pads swap colours round the room, faster, then slower, then stop. A lamp calls one of the colours, and everyone has 2.5 seconds to get onto the pad that has it now, five rounds in a row. The server sends each spin once as a schedule on the shared clock, so every screen spins in step.
7. **Shell Game.** Three crates on a table and a key under one. Watch it through the shuffle, as crates slide under and fly over each other, then pick the right crate. Three rounds in a row, each shuffle longer and faster; a wrong pick starts it over. The key goes in your toolbar, and you unlock the exit door with it. Crates that pass each other always travel at different heights, so they never meet, and the server sends each shuffle once, as a schedule on the shared clock.

**Lights out.** Any room after the first can come up pitch dark (30%), and so can any whole stretch of corridor after the first (25%). Nothing announces it. A room keeps its lighting in its `Art` and the puzzle's own lights in its `Logic`, so `Blackout` switches off only `Art`: the puzzle still lights itself, and your flashlight shows the rest.

**The creature.** It's one model, animated entirely by code: no animation clips. The server's `Body` keeps it on real geometry with raycasts, so it can crawl over walls and the ceiling and leap. The client (`client/Run/Creature.luau`) builds its gait, leg IK and tentacles on top of that. It's never faster than a sprinting player in a corridor, so a player running flat out can hold their distance, and a player who slows down gets caught. It bangs on a room's door while the team solves the room, and breaking in is game over for everyone who was inside.

**Networking.** All of it goes through [Red](https://github.com/red-blox/Red). There are six events, one file each, and every one checks what it receives. Red drops an event that arrives before its listener exists. So the client sets every listener first, then fires `ClientReady`, and the server only sends saved data after that.

**Saving.** [ProfileStore](https://github.com/lm-loleris/ProfileStore) holds each player's settings. The server never trusts what the client sends: `SettingsRules.Clean` rebuilds it from known keys and valid ranges.

**UI.** The layouts were designed in Studio (`StarterGui.RunHUD`), and code clones them and brings them to life. The toolbar, settings menu and caught screen use [Fusion](https://elttob.uk/Fusion/) for their state. The UI keeps clear of a phone's notch and Roblox's top bar, has bigger touch targets on phones, and shows key icons for keyboard, Xbox or PlayStation, whichever was used last.

**Randomness.** Everything random goes through `QuickFunctions`, which uses the Cryptography package's secure generator. Nothing calls `math.random` or `Random.new`.

**Sound.** Every player's footsteps play on every screen from two sounds per character, made once and replayed each time their walk animation puts a foot down, quicker and higher when running. A quiet ambience loop runs from the start room on, through everything; doors slam, and the creature's bangs on a door vary every time. All of it is client-side, with every ID in `Sounds` and the mix in `GameSettings.Sound`.

**Tuning.** Every number a designer might change is in `GameSettings`, with a comment saying what it does and which way to turn it.

## Third-party code and assets

Packages, installed with Wally and not ours to review: Red, Guard, Fusion, GoodSignal, Cryptography, ProfileStore.

| Asset | Source | What we did with it |
| --- | --- | --- |
| The creature's model ("Scylla") | A rigged model from Sketchfab, via the Creator Store | Scaled up, and moved entirely by our own code |
| Corridor, rooms, doors, props, start room | Made for this game by a hired builder | Placed and wired up by code |
| Sound effects | Free Creator Store sounds (IDs in `Sounds.luau`) | Volumes and pitches set per use |
| Control and mobile button icons | Drawn for this game with small Python scripts | |

## How AI was used

Most of the Luau was written with Claude Code (Anthropic), working inside Studio through Roblox's Studio MCP. The game design, every rule and every decision came from the game's owner. The owner played each change, rejected what didn't feel right and set the rules it had to follow, for example:

- The original monster, a wall of darkness, was dropped for the creature.
- The creature must never outrun a sprinting player.
- The objective panel mustn't replay its animation when only its words change.
- No `math.random`.

The rooms are the owner's designs, built by the builder. AI wrote their code from those specs and tested each one by driving the game in Studio: pressing keys, moving the character and measuring timings. Its first versions often had bugs, which were found that way and fixed. The video goes into this in more detail.
