# Start here (for AI agents and new contributors)

Split-screen couch co-op for inZOI, written as an ordinary Lua + UI mod. No injected code, no changed game files. Everything marked "seen" was observed in the running game, not taken from documentation.

## Layout

| Path (under `mod/CouchProbe_C0C0C001/`) | Role |
|---|---|
| `lua/B1/Main.lua` | Nearly everything: second view, camera, input, menus, moving the game's widgets into halves |
| `lua/B1/Game.lua` | Every game command the mod needs, per part, plus the log switch. **After a game update, start here** |
| `lua/B1/Zoi.lua` | Small per-Zoi script on the picture side |
| `lua/B2/Zoi.lua` | Simulation side: answers questions such as "who is near" |
| `ui/Couch/` | The overlay page (panels, wheel, lists): `index.html`, `app.js` |

## How it fits together

- **B1 is the picture thread, B2 the simulation.** B1 may not touch B2 types. `ask(line, callback, zoi)` sends a command to B2 and answers later; without `zoi`, player 1's Zoi answers. `here(line, callback)` runs a command on B1 at once.
- **The game's own commands** (`inzoi.cli.execute("name key=value")`) do most of the gameplay work. The installed game documents them in `BlueClient/Content/Data/CLI`, and its Lua types in `BlueClient/Content/Data/Lua/luals-defs`.
- **Player 2 is a second local player** with a camera of their own. Their Zoi is not possessed.
- **Player 2's turn:** for full-screen menus the controllers are swapped with `SetPlayerControllerID` and the menu opens as if player 1 had asked. `shared.turn` is set while that lasts.
- **Pages opened by an action** (crafting, bouquets): `shared.theirs` decides whether player 2's order opened it, `shared.takepage` hands it to them. The controller must be put on the page's own button after the swap, and `leaf` has to know every kind of list to find that button.
- **Joining:** `shared.invite` seats a second local player without a picture as soon as a second controller is connected, and `shared.knock` waits for its Menu button. Holding View calls `shared.goodbye`. Loading a save starts the mod anew; the engine's side-by-side setting survives that and tells whether player 2 was in.
- **After game updates:** `shared.checkup` asks `cli.help` about every command in `Game.lua`. A missing one switches off its part and shows a message. `try(name, f)` does the same for anything that keeps failing for 15 seconds, so wrap new features in `try` with a name players understand. If an engine type disappears, inZOI refuses the whole mod and says so itself.
- **`shared`** holds state and functions. Lua allows 200 locals per function, so new things go there. Search for a name before using it.

## Rules learned the hard way

1. **Never possess, unpossess or destroy a body for player 2.** That crashes the game.
2. Never call `entity.possess` while a place is loading. That hangs the game.
3. Never switch ray tracing, Lumen hardware ray tracing, volumetric clouds or MegaLights live.
4. The mod checker refuses some classes. Do not look for ways around it.
5. A function or local must be defined above its first use, or the checker rejects the file.
6. `%d` in `string.format` needs a whole number.
7. The game writes its live picture settings into the player's settings file. `shared.writefile` puts the player's own values back. Keep that working.
8. Restore everything in `leave()`: widgets, picture settings, collision, visibility.

## Facts that save time

- **Places far from player 1:** the contents exist but are hidden (`bHidden`). `shared.empty` and `shared.litfloor` show them, only while player 2 is in.
- **Camera:** an invisible ball is moved from the Zoi to the camera's place and stops at walls. Building fronts and unvisited floors have no collision, so `shared.harden` and the "gets a shape" part give them one that only the ball meets (channel 7). Some fronts have nothing behind them the ball could meet: `shared.blocks` hardens every city building the camera would stand in.
- **Buildings:** `shared.inside_building()` decides whether the camera must stay below the ceiling. Homes are seen from above instead.
- **Widgets:** the game animates the outer part of messages and lists itself. Move or fade the inner `WidgetTree.RootWidget`.
- **Screen positions** are written as on a 2560x1440 picture. Divide by `shared.unit()`, and use `shared.mid2` and `shared.quarter` for anything that belongs to the middle or to a half.
- **Shops and streets** have floor level 0, homes 1 and up.
- **`interaction.get_queue`:** `queue_count` leaves out the action in progress.

## Testing

- Reload Lua without a restart: `luamod.remount {"mod_id":"CouchProbe_C0C0C001"}`. For the overlay page: `uimod.remount`.
- Log: `%LOCALAPPDATA%\BlueClient\Saved\inzoi_lua.log`. Lines start with `[couch]`.
- **Look at a screenshot of every change.** Many faults (blocked views, cards across both halves) leave no trace in the log.
- Test with the players apart, on different floors, in shops, outdoors, and while cards appear.
- Always work on a copy of a save.
- `python tools/release.py` builds the zip for a release and checks the file list in `mod_manifest.json`.

## Known gaps

- The mod cannot see which kind of controller is connected (`GetInputDeviceHardwareIdentifier` is not available), so players switch the signs by hand. Tested with simulated Xbox controllers only.
- Bigger families (more than three Zois) are untested. Other screen sizes were only checked for the main screen and player 1's wheel.
- Renamed widgets are only noticed when the part using them fails, not at the start.
