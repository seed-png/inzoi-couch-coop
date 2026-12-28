-- What this mod uses of the game, in one place. After an inZOI update, start here.
-- When player 2 joins, the mod asks the game about every command below. A missing one switches off only the part it belongs to,
-- and a message on screen asks the players to report it.
return {
    report = "github.com/seed-png/inzoi-couch-coop/issues",
    tested = "20261215.18070.W",      -- the game version this was last played on
    log = true,      -- write every step to the log (for working on the mod; off in releases)
    -- part of the mod (as the players read it), must it work for two players at all, the game commands it needs
    commands = {
        { "Joining", true, "game.get_state", "household.get_members", "world.get_loaded_sites", "entity.scan_objects" },
        { "Action menus", true, "interaction.list_available", "interaction.execute", "interaction.cancel", "interaction.get_queue", "interaction.search", "entity.get_info" },
        { "Needs, moods and wishes", false, "stat.get_all", "emotion.get_current", "emotion.list_all", "hope.list" },
        { "Clock and speed", false, "environment.get_time", "environment.get_simulation" },
        { "Player 2's full-screen menus", false, "ui.get_tree", "ui.click", "ui.scroll", "ui.list_windows", "entity.possess" },
        { "Phone", false, "phone.open" },
        { "Build mode", false, "build.enter_mode", "build.get_mode_state", "build.scan_objects", "build.get_customize_info", "build.set_color", "building.move_object", "building.place_object", "building.undo" },
        { "Picture settings", false, "graphics.set_cvar" },
        { "Smart Zoi pause", false, "settings.set" },
        { "Panels", true, "uimod.list", "uimod.mount" },
    },
}
