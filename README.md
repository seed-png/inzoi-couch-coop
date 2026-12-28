# inZOI Couch Co-op

![inZOI Couch Co-op: split screen with two controllers on one PC](docs/cover.jpg)

Split-screen for two players on one PC, each with their own controller, in the same household and the same city.

**Status: early test version (0.1.0).** It was tested on one PC (Ryzen 7 7800X3D, Radeon RX 7900 GRE, 32 GB RAM) with inZOI 20261215.18070.W from Steam and **simulated** Xbox controllers. Nobody has reported on real controllers yet, so please tell us how it goes. Played mostly at 2560x1440, where it ran at about 55 pictures a second; the main screen was also checked at 1920x1080, 1920x1200 and 2560x1080.

![Two players in different parts of the city](docs/apart.jpg)

| | |
|---|---|
| ![Both at home](docs/together.jpg) | ![Player 2's wheel menu](docs/wheel.jpg) |
| ![Player 2's actions](docs/actions.jpg) | ![Player 2 at the library](docs/library.jpg) |

## What it does

- Left half for player 1, right half for player 2. Each half follows its own Zoi, together at home or in different parts of the city.
- Both players have their own panel: needs, moods, action queue, free will.
- The game's own menus (schedule, map, wardrobe, phone, business, build mode) open for the player who asked for them, and that player's controller drives them.
- Two players can never control the same Zoi.
- With only one player, the second view is off.

## What you need

- inZOI on Windows
- Two controllers
- A household with at least two Zois
- A PC that runs inZOI with room to spare: the city is drawn twice

## Setup

1. **Back up your saves.** Copy the folder `Documents\inZOI\SaveGames` somewhere safe. If your Documents folder is in OneDrive, look there.
2. Close inZOI.
3. Download the newest zip from the Releases page and unpack it.
4. Copy the folder `CouchProbe_C0C0C001` into `Documents\inZOI\Mods\InGame\`. Create that folder if it is missing. You should end up with `Documents\inZOI\Mods\InGame\CouchProbe_C0C0C001\mod_manifest.json`.
5. Connect both controllers, then start the game and load your household.
6. **Player 2 presses Menu (≡) to join.** A small sign at the top right reminds you for a few seconds; the button works after that too.

**To remove it:** close the game and delete the folder `CouchProbe_C0C0C001`.

**To update it:** delete the old folder first, then copy the new one in.

## Controls

Button names are for Xbox controllers.

### Player 1 (left)

These are the game's own controls.

| Button | What it does |
|---|---|
| Left stick / right stick | Walk / look |
| A | Interact, choose |
| B | Back |
| X | Move through the on-screen buttons (UI Focus) |
| Y | Radial menu |
| LB | Switch interaction target (shoulder view) |
| RB | Run |
| Right stick press | Top view or shoulder view |
| D-pad down | Personal actions |
| D-pad up | Smartphone |
| D-pad left / right | Game speed |
| View | Cursor mode |
| Menu | Game menu |

### Player 2 (right)

| Button | What it does |
|---|---|
| Left stick | Look around the place |
| Right stick / triggers | Turn the camera / zoom |
| Right stick press | Back to your own Zoi |
| A | Actions with what you look at, or everything around your Zoi |
| B | Back |
| X | Cancel the current action |
| Y | Wheel: schedule, map, profile, people, phone, bag, car, photo, business, build mode, wardrobe, free will |
| LB | Next Zoi that nobody is playing |
| D-pad down | Personal actions |
| D-pad up | Phone |
| D-pad left / right | Game speed |
| Menu | Join. Once you are in: game menu |
| View, held for a second | Leave. Player 1 gets the whole screen back; press Menu to join again |
| Left stick press, held for a second | Switch the signs on screen between Xbox and PlayStation (remembered) |

The list of buttons fades after about 12 seconds.

### Good to know

- **Full-screen menus** (map, wardrobe, build mode, game menu) take the whole screen for whoever opened them. The other player waits until they close.
- **While player 1 has a game menu open,** the game keeps B and the D-pad for itself. Player 2 can use Y to go back instead.
- **At school or work** the panel says where your Zoi is. You can still plan actions, or press LB to play someone else.
- **Creating a character** is one full screen for player 1. Player 2 joins in the game.
- **After loading a save** player 2 comes back in by themselves.
- **Smart Zoi** is off while two people play, and your own setting is kept.

## Known problems

- When the players are far apart, a full-screen menu of player 2 can show a short loading screen, and the panels come back a few seconds later.
- While player 2 has a full-screen menu open, B on player 1's controller can close it.
- A stray highlight frame sometimes stays in player 1's menus. X or B makes it go away.
- PlayStation controllers have not been tried. The signs can be switched by hand.
- Households with more than three Zois, and working a job with both players, are barely tested.
- If a controller is unplugged, that half stays on screen. Plug it back in to go on.

## Something is wrong?

Open an issue and include: what you did, what happened, your inZOI version, your screen size, and the file `%LOCALAPPDATA%\BlueClient\Saved\inzoi_lua.log`. Read through that file first, because it can contain your Zois' names and folder paths.

inZOI updates often. If the mod stops working after an update, remove it and check here for a new version.

## Helping

Improvements are welcome, see [CONTRIBUTING.md](CONTRIBUTING.md). If you work with an AI agent, let it read [AGENTS.md](AGENTS.md) first.

This is a fan project, not connected to the makers of inZOI. It contains no game files.

---

From the maker of [PortalOwl](https://portalowl.com), a remote play app for Android.
