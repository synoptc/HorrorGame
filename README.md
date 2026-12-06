# It's Right Behind You

A first-person co-op horror game for Roblox, for 1 to 4 players. You run an endless industrial corridor while something hunts you. Every stretch ends in a puzzle room: the door shuts behind you, the creature starts breaking it down, and you have to solve the room before it gets in.

This is the game's code, for review. The place file (the models, rooms and UI layouts) isn't included, as Cinnamon asked; the video shows the game running.

## Running it

```bash
aftman install                    # Rojo and Wally
wally install                     # the packages
rojo serve default.project.json
```

## Where things are

- `src/server`: starts everything (`Master/Boot.server.luau`), builds the corridor (`EndlessCorridor`), runs the puzzle rooms (`PuzzleRooms/`, one module each) and the creature (`Creature/`).
- `src/client`: the first-person camera, flashlight, footsteps and sound, each room's effects (`Run/RoomEffects/`) and the UI (`UI/`).
- `src/shared`: `GameSettings` (every number worth tuning), the sounds and the network events.
- `src/first`: the loading screen.

## How it works

- **The server decides, every client animates.** The server only sets state, like a door's state or a shuffle's timing, and each client moves and sounds its own copy. It's smooth on every screen, and nothing is sent over the network while things move.
- **Puzzle rooms** share one framework, so each room's module only says what makes it different. Seven rooms come from a bag, roll new numbers every time, and some come up pitch dark.
- **The creature** is animated entirely by code, with no animation clips. It crawls over floors, walls and ceilings, bangs on doors and breaks in.
- Networking uses Red, saving uses ProfileStore, the UI uses Fusion, and all randomness goes through one secure generator.

## Tools, assets and AI

The game's design is mine: the idea, the puzzle rooms, and what goes where. The monster model came from the Roblox Toolbox, and most of the corridor and room models I already had from an earlier project; putting them together into this game and its rooms was my idea. All of the sound design is new for this game. The saving code and the Rojo setup come from a starter template I wrote myself and reuse for new projects, and the open-source packages (Red, Fusion, ProfileStore and a few others) are installed with Wally. Everything else was made by me or with Claude Code, an AI tool that wrote much of the code while I directed it, played every change and decided what stayed.

## License

Copyright © 2026 karbon. All rights reserved. See `LICENSE`.
