# Start here (for AI agents and new contributors)

Split-screen couch co-op for inZOI, written as an ordinary Lua + UI mod. No injected code, no changed game files. Everything marked "seen" was observed in the running game, not taken from documentation.

## Layout

| Path (under `mod/CouchProbe_C0C0C001/`) | Role |
|---|---|
| `lua/B1/Main.lua` | Nearly everything: second view, camera, input, menus, moving the game's widgets into halves |
| `lua/B1/Zoi.lua` | Small per-Zoi script on the picture side |
| `lua/B2/Zoi.lua` | Simulation side: answers questions such as "who is near" |
| `ui/Couch/` | The overlay page (panels, wheel, lists): `index.html`, `app.js` |

## How it fits together

- **B1 is the picture thread, B2 the simulation.** B1 may not touch B2 types. `ask(line, callback, zoi)` sends a command to B2 and answers later; without `zoi`, player 1's Zoi answers. `here(line, callback)` runs a command on B1 at once.
- **The game's own commands** (`inzoi.cli.execute("name key=value")`) do most of the gameplay work. The installed game documents them in `BlueClient/Content/Data/CLI`, and its Lua types in `BlueClient/Content/Data/Lua/luals-defs`.
- **Player 2 is a second local player** with a camera of their own. Their Zoi is not possessed.
- **Player 2's turn:** for full-screen menus the controllers are swapped with `SetPlayerControllerID` and the menu opens as if player 1 had asked. `shared.turn` is set while that lasts.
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
- **Camera:** an invisible ball is moved from the Zoi to the camera's place and stops at walls. Building fronts and unvisited floors have no collision, so `shared.harden` and the "gets a shape" part give them one that only the ball meets (channel 7).
- **Buildings:** `shared.inside_building()` decides whether the camera must stay below the ceiling. Homes are seen from above instead.
- **Widgets:** the game animates the outer part of messages and lists itself. Move or fade the inner `WidgetTree.RootWidget`.
- **Shops and streets** have floor level 0, homes 1 and up.
- **`interaction.get_queue`:** `queue_count` leaves out the action in progress.

## Testing

- Reload Lua without a restart: `luamod.remount {"mod_id":"CouchProbe_C0C0C001"}`. For the overlay page: `uimod.remount`.
- Log: `%LOCALAPPDATA%\BlueClient\Saved\inzoi_lua.log`. Lines start with `[couch]`.
- **Look at a screenshot of every change.** Many faults (blocked views, cards across both halves) leave no trace in the log.
- Test with the players apart, on different floors, in shops, outdoors, and while cards appear.
- Always work on a copy of a save.

## Known gaps

- Player 2 joins automatically. Joining with the Menu button is planned.
- No PlayStation button signs.
- Other screen sizes and bigger families are untested.
- No startup check yet for things a game update may have renamed.
